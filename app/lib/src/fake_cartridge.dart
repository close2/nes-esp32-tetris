// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'access.dart';
import 'nes_file.dart';
import 'protocol.dart';
import 'transport.dart';

/// A cartridge in memory that answers like the firmware
/// (firmware/src/ble-service.toit and manager.toit), for tests and for
/// trying the app without hardware.
class FakeCartridge implements CartridgeTransport {
  /// How long a command that writes the cartridge takes.
  final Duration workTime;

  /// Notifications are not delivered: the app has to read.
  bool dropNotifications = false;

  /// The next command is not taken, as when the cartridge is out of range.
  bool ignoreNextCommand = false;

  /// Flips a bit of every data packet, as a broken transfer would.
  bool corruptData = false;

  /// The slot whose content no longer matches its description.
  int? damagedSlot;

  static const defaultCode = 'K7QF-9M2X-P4TD';
  AccessCode code = AccessCode.parse(defaultCode)!;
  Uint8List challenge =
      Uint8List.fromList(List.generate(AccessCode.challengeSize, (i) => i * 11 & 0xff));
  int _accessCounter = 0;

  /// Everything written to the command characteristic, as somebody who listens
  /// would see it.
  final recorded = <Uint8List>[];

  final slots = <int, SlotDescription>{};
  int? selected;
  Uint8List? loader;
  Uint8List? mapper;
  final commands = <int>[];
  bool disconnected = false;

  final _statusUpdates = StreamController<Uint8List>.broadcast();
  final _slotUpdates = StreamController<Uint8List>.broadcast();
  Uint8List _slotValue = Uint8List.fromList([0, 0]);

  int _state = 0;
  int _progress = 0;
  int _lastOp = 0;
  int _result = 0;
  int _count = 0;
  String _error = '';
  Future<void> _work = Future.value();

  int _uploadSlot = 0;
  String _uploadName = '';
  List<int> _uploadHash = const [];
  Uint8List _staging = Uint8List(0);
  int _received = 0;
  bool _receiving = false;

  FakeCartridge({this.workTime = const Duration(milliseconds: 20), int startCount = 0})
      : _count = startCount;

  @override
  int maxWriteLength = 244;

  @override
  Stream<Uint8List> get statusUpdates => _statusUpdates.stream;

  @override
  Stream<Uint8List> get slotUpdates => _slotUpdates.stream;

  @override
  Future<Uint8List> readStatus() async => _statusBytes();

  @override
  Future<Uint8List> readSlot() async => _slotValue;

  final _gone = Completer<void>();

  @override
  Future<void> disconnect() async {
    disconnected = true;
    if (!_gone.isCompleted) _gone.complete();
  }

  @override
  Future<void> get whenDisconnected => _gone.future;

  /// The cartridge goes out of range.
  void breakConnection() {
    if (!_gone.isCompleted) _gone.complete();
  }

  Uint8List _statusBytes() {
    final head = ByteData(11)
      ..setUint8(0, protocolVersion)
      ..setUint8(1, _state)
      ..setUint8(2, _progress)
      ..setUint8(3, selected ?? 0)
      ..setUint8(4, _lastOp)
      ..setUint8(5, _result)
      ..setUint8(6, _count & 0xff)
      ..setUint32(7, _received, Endian.little);
    return Uint8List.fromList(
        [...head.buffer.asUint8List(), if (_result == 3) ..._error.codeUnits]);
  }

  void _notify() {
    if (!dropNotifications) _statusUpdates.add(_cut(_statusBytes()));
  }

  /// Bluetooth cuts a notification off at the packet size.
  Uint8List _cut(Uint8List bytes) =>
      bytes.length <= maxWriteLength ? bytes : bytes.sublist(0, maxWriteLength);

  @override
  Future<Uint8List> readAccess() async => Uint8List.fromList([
        ...challenge,
        ...(ByteData(4)..setUint32(0, _accessCounter, Endian.little)).buffer.asUint8List(),
      ]);

  /// The command in a signed [frame], or null.
  Uint8List? _open(Uint8List frame) {
    const header = 1 + 4 + AccessCode.tagSize;
    if (frame.length <= header || frame[0] != 0) return null;
    final number = ByteData.sublistView(frame).getUint32(1, Endian.little);
    if (number <= _accessCounter) return null;
    final command = frame.sublist(header);
    if (hex(code.tag(challenge, number, command)) != hex(frame.sublist(5, header))) return null;
    _accessCounter = number;
    return command;
  }

  @override
  Future<void> writeCommand(Uint8List bytes) async {
    recorded.add(Uint8List.fromList(bytes));
    if (ignoreNextCommand) {
      ignoreNextCommand = false;
      return;
    }
    if (bytes.length == 2 && bytes[0] == Op.describe) {
      _slotValue = _describe(bytes[1]);
      if (!dropNotifications) _slotUpdates.add(_cut(_slotValue));
      return;
    }
    final copy = _open(bytes);
    if (copy == null) throw Exception('ATT error 0x80');
    if (copy[0] == Op.check) return;
    // Commands run one after the other, after the write has returned.
    _work = _work.then((_) => _execute(copy));
  }

  Uint8List _describe(int slot) {
    final info = slots[slot];
    if (info == null) return Uint8List.fromList([slot, 0]);
    return Uint8List.fromList([
      slot, 1, info.control, info.prgKb, info.chrKb, ...info.sha256, ...info.name.codeUnits //
    ]);
  }

  Future<void> _execute(Uint8List bytes) async {
    await Future<void>.delayed(Duration.zero);
    _lastOp = bytes.isEmpty ? 0 : bytes[0];
    commands.add(_lastOp);
    _result = 1;
    _count++;
    _notify();
    try {
      await _command(bytes);
      _result = 2;
    } on String catch (message) {
      _error = message;
      _result = 3;
    }
    _rest();
    _notify();
  }

  /// The state while no command runs.
  void _rest() {
    _state = _receiving ? 1 : 0;
    _progress = _receiving ? _received * 100 ~/ _staging.length : 0;
  }

  Future<void> _long(int state) async {
    for (var step = 0; step <= 4; step++) {
      _state = state;
      _progress = step * 25;
      _notify();
      await Future<void>.delayed(workTime ~/ 5);
    }
  }

  void _checkSlot(int slot) {
    if (slot < 1 || slot > slotCount) throw 'slot $slot does not exist (1 to $slotCount)';
  }

  Future<void> _command(Uint8List bytes) async {
    if (bytes.isEmpty) throw 'empty command';
    final op = bytes[0];
    if (op == Op.begin) {
      if (bytes.length < 38) throw 'short command';
      _receiving = false;
      final slot = bytes[1];
      final size = ByteData.sublistView(bytes).getUint32(2, Endian.little);
      if (slot == loaderSlot) {
        if (size != loaderSize) throw 'a loader has $loaderSize bytes, not $size';
      } else if (slot == mapperSlot) {
        if (size < 1 || size > 128 * 1024) throw 'a file of $size bytes is too large';
      } else {
        _checkSlot(slot);
        if (size <= 16 || size > 16 + 65536) throw 'a file of $size bytes does not fit a slot';
      }
      _uploadSlot = slot;
      _uploadHash = bytes.sublist(6, 38);
      _uploadName = String.fromCharCodes(bytes.sublist(38));
      _staging = Uint8List(size);
      _received = 0;
      _receiving = true;
    } else if (op == Op.commit) {
      if (!_receiving) throw 'no upload was started';
      _receiving = false;
      if (_received != _staging.length) {
        throw 'only $_received of ${_staging.length} bytes arrived';
      }
      if (hex(crypto.sha256.convert(_staging).bytes) != hex(_uploadHash)) {
        throw 'the file was damaged on the way (SHA-256 differs)';
      }
      if (_uploadSlot == loaderSlot) {
        await _long(2);
        loader = _staging;
      } else if (_uploadSlot == mapperSlot) {
        await _long(2);
        mapper = _staging;
      } else {
        final NesFile file;
        try {
          file = NesFile(_staging);
        } on UnsuitableFile catch (e) {
          throw e.message;
        }
        if (_staging.length > file.bytes.length) throw 'file is longer than its header says';
        slots.remove(_uploadSlot);
        if (selected == _uploadSlot) selected = null;
        await _long(2);
        slots[_uploadSlot] = SlotDescription(
          slot: _uploadSlot,
          control: file.mapper == 1 ? 0x10 : (_staging[6] & 1 != 0 ? 2 : 3),
          prgKb: file.prgSize ~/ 1024,
          chrKb: file.chrSize ~/ 1024,
          sha256: Uint8List.fromList(_uploadHash),
          name: _uploadName,
        );
        selected ??= _uploadSlot;
      }
    } else if (op == Op.abort) {
      _receiving = false;
    } else if (op == Op.restart) {
      await _long(2);
    } else if (op == Op.select || op == Op.erase || op == Op.verify) {
      if (bytes.length < 2) throw 'short command';
      final slot = bytes[1];
      _checkSlot(slot);
      if (op == Op.erase) {
        await _long(2);
        slots.remove(slot);
        if (selected == slot) selected = null;
        return;
      }
      if (!slots.containsKey(slot)) throw 'slot $slot is empty';
      if (op == Op.select) {
        await _long(2);
        selected = slot;
      } else {
        await _long(3);
        if (damagedSlot == slot) throw 'slot $slot does not hold the file it was written from';
      }
    } else {
      throw 'unknown command $op';
    }
  }

  @override
  Future<void> writeData(Uint8List bytes) async {
    try {
      if (bytes.length < 5) throw 'short data';
      if (!_receiving) throw 'no upload was started';
      final offset = ByteData.sublistView(bytes).getUint32(0, Endian.little);
      if (offset != _received) throw 'expected the bytes from $_received, got $offset';
      if (offset + bytes.length - 4 > _staging.length) throw 'more bytes than announced';
      _staging.setRange(offset, offset + bytes.length - 4, bytes, 4);
      if (corruptData) _staging[offset] ^= 0x10;
      _received += bytes.length - 4;
    } on String catch (message) {
      _receiving = false;
      if (_result != 1) {
        _error = message;
        _lastOp = Op.begin;
        _result = 3;
      }
    }
    if (_state < 2) _rest();
    _notify();
  }
}
