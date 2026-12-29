// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:typed_data';

import 'access.dart';
import 'protocol.dart';
import 'transport.dart';

/// Thrown with a text for the person using the app.
class CartridgeError implements Exception {
  final String message;
  const CartridgeError(this.message);
  @override
  String toString() => message;
}

enum UploadPhase { sending, writing }

/// A connected cartridge: what the app can ask of it.
///
/// One request runs at a time; the others wait.
class Cartridge {
  final CartridgeTransport _transport;

  /// How often the status is read while waiting for a command, in case a
  /// notification got lost.
  final Duration pollInterval;

  final _status = StreamController<Status>.broadcast();
  StreamSubscription<Uint8List>? _subscription;
  Status? _last;
  Future<void> _queue = Future.value();

  // Set while the code is known to be right.
  AccessCode? _code;
  Uint8List _challenge = Uint8List(0);
  int _counter = 0;

  Cartridge(this._transport, {this.pollInterval = const Duration(seconds: 3)});

  /// Whether commands that change the cartridge are possible.
  bool get unlocked => _code != null;

  /// Tries [code]. Returns whether it is the code of this cartridge.
  Future<bool> unlock(AccessCode code) => _exclusive(() async {
        var access = await _readAccess();
        final counter = access.counter + 1;
        try {
          await _transport
              .writeCommand(code.sign(access.challenge, counter, simpleCommand(Op.check)));
        } catch (_) {
          // A wrong code is refused like this, and so is a lost connection. The
          // next read tells which it was.
        }
        access = await _readAccess();
        if (access.counter != counter) return false;
        _code = code;
        _challenge = access.challenge;
        _counter = counter;
        return true;
      });

  Future<({Uint8List challenge, int counter})> _readAccess() async {
    final bytes = await _transport.readAccess();
    if (bytes.length != AccessCode.challengeSize + 4) {
      throw const CartridgeError('The cartridge sent a challenge this app cannot read.');
    }
    return (
      challenge: bytes.sublist(0, AccessCode.challengeSize),
      counter: ByteData.sublistView(bytes).getUint32(AccessCode.challengeSize, Endian.little),
    );
  }

  /// Every status the cartridge sends.
  Stream<Status> get status => _status.stream;

  /// The last status seen.
  Status? get lastStatus => _last;

  /// Reads the first status. Throws if the cartridge speaks another protocol.
  Future<Status> open() async {
    _subscription = _transport.statusUpdates.listen((bytes) {
      try {
        _publish(Status.parse(bytes));
      } on FormatException {
        // A cartridge with another protocol; open() reports that.
      }
    });
    final status = await _read();
    if (status.version != protocolVersion) {
      throw CartridgeError(
          'The cartridge speaks version ${status.version} of the protocol, this app version '
          '$protocolVersion. Update the older of the two.');
    }
    return status;
  }

  Future<void> close() async {
    // Nothing depends on when these two are through.
    unawaited(_subscription?.cancel());
    unawaited(_status.close());
    await _transport.disconnect();
  }

  void _publish(Status status) {
    _last = status;
    if (!_status.isClosed) _status.add(status);
  }

  Future<Status> _read() async {
    final Status status;
    try {
      status = Status.parse(await _transport.readStatus());
    } on FormatException catch (e) {
      throw CartridgeError('This is not a cartridge this app knows (${e.message}).');
    }
    _publish(status);
    return status;
  }

  Future<T> _exclusive<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (_) {});
    return result;
  }

  /// Sends [command] and waits until the cartridge has done it.
  Future<Status> _run(Uint8List command, {Duration timeout = const Duration(seconds: 90)}) async {
    final code = _code;
    if (code == null) throw const CartridgeError('This needs the code of the cartridge.');
    final before = await _read();
    if (before.busy) {
      throw const CartridgeError('The cartridge is busy with another request.');
    }
    final target = (before.count + 1) & 0xff;
    bool done(Status s) => s.count == target && !s.busy;

    final answer = _first(status, done, timeout);
    final poll = Timer.periodic(pollInterval, (_) async {
      try {
        await _read();
      } catch (_) {
        // The next round tries again; the timeout ends it.
      }
    });
    try {
      await _transport.writeCommand(code.sign(_challenge, ++_counter, command));
      var result = await answer;
      if (result == null) throw const CartridgeError('The cartridge did not answer.');
      if (result.result == CommandResult.failed) {
        // The notification may have lost the end of the reason.
        final full = await _read();
        if (done(full)) result = full;
        throw CartridgeError(result.error.isEmpty ? 'The cartridge refused.' : _sentence(result.error));
      }
      return result;
    } finally {
      poll.cancel();
    }
  }

  /// The first event of [stream] that passes [test], or null if none comes
  /// within [timeout].
  static Future<T?> _first<T>(Stream<T> stream, bool Function(T) test, Duration timeout) {
    final completer = Completer<T?>();
    late final StreamSubscription<T> subscription;
    late final Timer timer;
    void finish(T? value) {
      if (completer.isCompleted) return;
      timer.cancel();
      subscription.cancel();
      completer.complete(value);
    }

    timer = Timer(timeout, () => finish(null));
    subscription = stream.listen((event) {
      if (test(event)) finish(event);
    }, onDone: () => finish(null));
    return completer.future;
  }

  static String _sentence(String text) =>
      '${text[0].toUpperCase()}${text.substring(1)}${text.endsWith('.') ? '' : '.'}';

  /// What [slot] holds, or null if it is empty.
  Future<SlotDescription?> describe(int slot) => _exclusive(() async {
        final answer = _first(_transport.slotUpdates,
            (Uint8List bytes) => bytes.isNotEmpty && bytes[0] == slot, const Duration(seconds: 2));
        await _transport.writeCommand(slotCommand(Op.describe, slot));
        var bytes = await answer;
        // A notification is cut off at the packet size; reading is not.
        if (bytes == null || bytes.length >= _transport.maxWriteLength) {
          bytes = await _transport.readSlot();
          if (bytes.isEmpty || bytes[0] != slot) {
            throw const CartridgeError('The cartridge did not describe the slot.');
          }
        }
        try {
          return SlotDescription.parse(bytes);
        } on FormatException catch (e) {
          throw CartridgeError('The cartridge sent a description this app cannot read (${e.message}).');
        }
      });

  /// The content of slots 1 to [slotCount]; the list starts with slot 1.
  Future<List<SlotDescription?>> describeAll() async =>
      [for (var slot = 1; slot <= slotCount; slot++) await describe(slot)];

  /// Sends a file and has the cartridge write it to [slot].
  ///
  /// [onProgress] gets a number from 0 to 1 for each phase.
  Future<void> upload({
    required int slot,
    required Uint8List bytes,
    required List<int> sha256,
    required String name,
    void Function(UploadPhase phase, double fraction)? onProgress,
  }) =>
      _exclusive(() async {
        await _run(beginCommand(slot: slot, size: bytes.length, sha256: sha256, name: name));
        try {
          final step = _transport.maxWriteLength - 4;
          if (step < 1) throw const CartridgeError('The connection cannot carry data.');
          for (var offset = 0; offset < bytes.length; offset += step) {
            final end = offset + step < bytes.length ? offset + step : bytes.length;
            await _transport.writeData(dataPacket(offset, Uint8List.sublistView(bytes, offset, end)));
            onProgress?.call(UploadPhase.sending, end / bytes.length);
          }
          final after = await _read();
          if (after.received != bytes.length) {
            final reason = after.result == CommandResult.failed && after.error.isNotEmpty
                ? ' (${after.error})'
                : '';
            throw CartridgeError(
                'Only ${after.received} of ${bytes.length} bytes arrived$reason. Try again.');
          }
        } catch (_) {
          // Without this the cartridge would keep waiting for the rest.
          try {
            await _run(simpleCommand(Op.abort));
          } catch (_) {}
          rethrow;
        }
        final progress = status.listen((s) {
          if (s.state == CartridgeState.writing) {
            onProgress?.call(UploadPhase.writing, s.progress / 100);
          }
        });
        try {
          await _run(simpleCommand(Op.commit), timeout: const Duration(minutes: 5));
        } finally {
          unawaited(progress.cancel());
        }
      });

  /// Makes [slot] the game that runs, now and when the console is switched on.
  Future<void> select(int slot) => _exclusive(() => _run(slotCommand(Op.select, slot)));

  Future<void> erase(int slot) => _exclusive(() => _run(slotCommand(Op.erase, slot)));

  /// Has the cartridge read [slot] back and compare it with the file it was
  /// written from. Throws if they differ.
  Future<void> verify(int slot) => _exclusive(() => _run(slotCommand(Op.verify, slot)));

  /// Starts the selected game again, as the Reset button does.
  Future<void> restart() => _exclusive(() => _run(simpleCommand(Op.restart)));
}
