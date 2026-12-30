// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import 'dart:typed_data';

import 'package:nes_tetris_cartridge/cartridge.dart';
import 'package:nes_tetris_cartridge/src/fake_cartridge.dart';
import 'package:test/test.dart';

/// A file with the header of a game and made-up content.
Uint8List makeRom({int prg = 2, int chr = 2, int mapper = 1, int extra = 0, int seed = 1}) {
  final rom = Uint8List(16 + prg * 16384 + chr * 8192 + extra);
  rom.setAll(0, [0x4e, 0x45, 0x53, 0x1a, prg, chr, (mapper & 15) << 4, mapper & 0xf0]);
  for (var i = 16; i < rom.length; i++) {
    rom[i] = (i * 7 + seed * 13 + (i >> 8)) & 0xff;
  }
  return rom;
}

Matcher refuses(Object message) =>
    throwsA(isA<CartridgeError>().having((e) => e.message, 'message', message));

Cartridge? connected;
Cartridge get cartridge => connected!;
set cartridge(Cartridge value) => connected = value;
late FakeCartridge fake;

void main() {

  Future<void> connect({int startCount = 0}) async {
    fake = FakeCartridge(startCount: startCount);
    cartridge = Cartridge(fake, pollInterval: const Duration(milliseconds: 50));
    await cartridge.open();
    expect(await cartridge.unlock(fake.code), isTrue);
  }

  Future<void> send(int slot, NesFile file, String name) => cartridge.upload(
      slot: slot, bytes: file.bytes, sha256: file.sha256, name: name);

  tearDown(() async {
    await connected?.close();
    connected = null;
  });

  test('the bytes of the protocol', () {
    final begin = beginCommand(
        slot: 3, size: 0x012345, sha256: List.filled(32, 0xab), name: 'Tetris');
    expect(begin.sublist(0, 6), [1, 3, 0x45, 0x23, 0x01, 0]);
    expect(begin.sublist(6, 38), everyElement(0xab));
    expect(String.fromCharCodes(begin.sublist(38)), 'Tetris');
    expect(dataPacket(0x10203, [9, 8]), [3, 2, 1, 0, 9, 8]);
    expect(slotCommand(Op.select, 7), [4, 7]);

    // A long name is cut between characters.
    final long = encodeName('é' * 40);
    expect(long.length, 64);
    expect(encodeName('${'a' * 63}é').length, 63);

    final status = Status.parse(
        [1, 2, 40, 0, 2, 3, 200, 0x10, 0x27, 0, 0, ...'slot 4 is empty'.codeUnits]);
    expect(status.state, CartridgeState.writing);
    expect(status.progress, 40);
    expect(status.selectedSlot, isNull);
    expect(status.result, CommandResult.failed);
    expect(status.count, 200);
    expect(status.received, 10000);
    expect(status.error, 'slot 4 is empty');
    expect(() => Status.parse([1, 0, 0]), throwsFormatException);

    expect(SlotDescription.parse([5, 0]), isNull);
    final slot = SlotDescription.parse(
        [5, 1, 0x10, 32, 16, ...List.filled(32, 0x0f), ...'Tetris'.codeUnits])!;
    expect(slot.prgKb, 32);
    expect(slot.sha256Hex, '0f' * 32);
    expect(slot.name, 'Tetris');
  });

  test('codes as people type them', () {
    const code = 'K7QF-9M2X-P4TD';
    expect(AccessCode.parse(code).toString(), code);
    expect(AccessCode.parse(' k7qf 9m2xp4td').toString(), code);
    expect(AccessCode.parse('OIL0-1111-0000').toString(), '0110-1111-0000');
    expect(AccessCode.parse('K7QF-9M2X-P4T'), isNull);
    expect(AccessCode.parse('K7QF-9M2X-P4TU'), isNull);
    expect(AccessCode.parse(''), isNull);
    // The same numbers are in the test of the firmware (access-test.toit).
    expect(hex(AccessCode.parse(code)!.tag(List.generate(16, (i) => i), 7, [4, 3])),
        'eeb52fd201905aa9f4d63577823d378e');
  });

  test('without the code one can look but not change', () async {
    await connect();
    final file = NesFile(makeRom());
    await send(1, file, 'Good');
    final recording = List.of(fake.recorded);

    // Another phone.
    final other = Cartridge(fake, pollInterval: const Duration(milliseconds: 50));
    await other.open();
    expect((await other.describe(1))!.name, 'Good');
    await expectLater(other.erase(1), refuses('This needs the code of the cartridge.'));
    expect(await other.unlock(AccessCode.parse('K7QF-9M2X-P4TE')!), isFalse);
    expect(other.unlocked, isFalse);

    // Unsigned commands and recorded ones are refused.
    final before = fake.commands.length;
    await expectLater(fake.writeCommand(slotCommand(Op.erase, 1)), throwsException);
    for (final frame in recording) {
      if (frame[0] == 0) await expectLater(fake.writeCommand(frame), throwsException);
    }
    // The code never appears in what was sent.
    for (final frame in recording) {
      expect(String.fromCharCodes(frame), isNot(contains(fake.code.characters)));
    }
    expect(fake.commands.length, before);
    expect(fake.slots[1]!.name, 'Good');
  });

  test('files the cartridge cannot run are refused before they are sent', () {
    expect(NesFile(makeRom()).mapper, 1);
    // What follows the character data is not sent.
    expect(NesFile(makeRom(extra: 100)).bytes.length, 16 + 32768 + 16384);
    expect(() => NesFile(Uint8List(5)), throwsA(isA<UnsuitableFile>()));
    expect(() => NesFile(Uint8List(100)), throwsA(isA<UnsuitableFile>()));
    expect(() => NesFile(makeRom(mapper: 4)), throwsA(isA<UnsuitableFile>()));
    expect(() => NesFile(makeRom(prg: 8)), throwsA(isA<UnsuitableFile>()));
    expect(() => NesFile(makeRom(chr: 0)), throwsA(isA<UnsuitableFile>()));
    expect(() => NesFile(makeRom(chr: 8)), throwsA(isA<UnsuitableFile>()));
    expect(() => NesFile(makeRom().sublist(0, 2000)), throwsA(isA<UnsuitableFile>()));
  });

  test('headers, as in firmware/tests/ines-test.toit', () {
    // An old tool wrote its name over the bytes from 7 on.
    expect(NesFile(makeRom()..setAll(7, 'DiskDude!'.codeUnits)).mapper, 1);
    expect(() => NesFile(makeRom(mapper: 65)), throwsA(isA<UnsuitableFile>()));
    // NES 2.0 has more bits for the mapper and the sizes.
    Uint8List nes2(int byte8, int byte9) =>
        makeRom()..setAll(7, [0x08, byte8, byte9, 0, 0, 1]);
    expect(NesFile(nes2(0, 0)).mapper, 1);
    expect(NesFile(nes2(0x50, 0)).mapper, 1);
    expect(() => NesFile(nes2(0x01, 0)), throwsA(isA<UnsuitableFile>()));
    expect(() => NesFile(nes2(0, 0x10)), throwsA(isA<UnsuitableFile>()));
  });

  test('upload, describe, select, verify, erase', () async {
    await connect();
    expect(await cartridge.describeAll(), everyElement(isNull));

    final tetris = NesFile(makeRom());
    final phases = <UploadPhase>{};
    var last = 0.0;
    await cartridge.upload(
        slot: 3,
        bytes: tetris.bytes,
        sha256: tetris.sha256,
        name: 'Tetris (training)',
        onProgress: (phase, fraction) {
          phases.add(phase);
          last = fraction;
        });
    expect(phases, {UploadPhase.sending, UploadPhase.writing});
    expect(last, 1.0);
    expect(cartridge.lastStatus!.selectedSlot, 3);

    final slots = await cartridge.describeAll();
    expect(slots[2]!.name, 'Tetris (training)');
    expect(slots[2]!.sha256, tetris.sha256);
    expect(slots[2]!.chrKb, 16);
    expect(slots.where((s) => s != null).length, 1);

    await send(9, NesFile(makeRom(prg: 1, chr: 1, mapper: 0, seed: 2)), 'Other');
    expect(fake.selected, 3);
    await cartridge.select(9);
    expect(fake.selected, 9);
    expect(cartridge.lastStatus!.selectedSlot, 9);

    await cartridge.verify(9);
    fake.damagedSlot = 9;
    await expectLater(cartridge.verify(9),
        refuses('Slot 9 does not hold the file it was written from.'));

    await cartridge.restart();
    await cartridge.erase(9);
    expect(await cartridge.describe(9), isNull);
    expect(fake.selected, isNull);
    await expectLater(cartridge.select(9), refuses('Slot 9 is empty.'));
    await expectLater(cartridge.select(77), refuses('Slot 77 does not exist (1 to 14).'));
  });

  test('a result is not mistaken for that of the same command before', () async {
    await connect(startCount: 254);
    final file = NesFile(makeRom());
    await send(1, file, 'A');
    await cartridge.select(1);
    // The same command again, and this time it fails; the count wraps.
    fake.slots.remove(1);
    await expectLater(cartridge.select(1), refuses('Slot 1 is empty.'));
    expect(cartridge.lastStatus!.count, lessThan(10));
  });

  test('a damaged transfer leaves the cartridge as it was', () async {
    await connect();
    final file = NesFile(makeRom());
    await send(2, file, 'Good');
    fake.corruptData = true;
    await expectLater(send(2, NesFile(makeRom(seed: 5)), 'Bad'),
        refuses('The file was damaged on the way (SHA-256 differs).'));
    fake.corruptData = false;
    final slot = (await cartridge.describe(2))!;
    expect(slot.name, 'Good');
    expect(slot.sha256, file.sha256);
    // And the next upload works.
    await send(2, NesFile(makeRom(seed: 5)), 'Second');
    expect((await cartridge.describe(2))!.name, 'Second');
  });

  test('without notifications the app reads the status itself', () async {
    await connect();
    fake.dropNotifications = true;
    await send(4, NesFile(makeRom()), 'Quiet');
    expect((await cartridge.describe(4))!.name, 'Quiet');
    await cartridge.select(4);
  });

  test('with the smallest packets nothing is cut off', () async {
    await connect();
    fake.maxWriteLength = 20;
    final file = NesFile(makeRom());
    await send(2, file, 'Tetris (training)');
    final slot = (await cartridge.describe(2))!;
    expect(slot.name, 'Tetris (training)');
    expect(slot.sha256, file.sha256);
    fake.damagedSlot = 2;
    await expectLater(cartridge.verify(2),
        refuses('Slot 2 does not hold the file it was written from.'));
  });

  test('a cartridge that does not answer', () async {
    fake = FakeCartridge();
    cartridge = Cartridge(fake, pollInterval: const Duration(milliseconds: 20));
    await cartridge.open();
    await cartridge.unlock(fake.code);
    fake.ignoreNextCommand = true;
    // The private timeout is long; this only shows that a lost command does
    // not complete with the result of an earlier one.
    var finished = false;
    final pending = cartridge.restart().then((_) => finished = true, onError: (_) => finished = true);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(finished, isFalse);
    expect(fake.commands, isEmpty);
    pending.ignore();
  });

  test('requests run one after the other', () async {
    await connect();
    final file = NesFile(makeRom());
    final results = await Future.wait([
      send(1, file, 'One'),
      send(2, NesFile(makeRom(seed: 3)), 'Two'),
      cartridge.describe(1),
    ]);
    expect((results[2] as SlotDescription).name, 'One');
    expect(fake.slots.keys, [1, 2]);
  });

  test('loader and mapper files', () async {
    await connect();
    final loader = Uint8List(loaderSize)..fillRange(0, loaderSize, 0xea);
    await cartridge.upload(
        slot: loaderSlot, bytes: loader, sha256: sha256Of(loader), name: 'loader.bin');
    expect(fake.loader, loader);
    final svf = Uint8List.fromList('SIR 10 TDI (059);\n'.codeUnits);
    await cartridge.upload(
        slot: mapperSlot, bytes: svf, sha256: sha256Of(svf), name: 'mapper.svf');
    expect(fake.mapper, svf);
    await expectLater(
        cartridge.upload(
            slot: loaderSlot, bytes: svf, sha256: sha256Of(svf), name: 'wrong'),
        refuses('A loader has 65536 bytes, not 18.'));
  });

  test('another protocol version', () async {
    fake = FakeCartridge();
    cartridge = Cartridge(_OtherVersion(fake));
    await expectLater(cartridge.open(), throwsA(isA<CartridgeError>()));
  });
}

class _OtherVersion implements CartridgeTransport {
  final FakeCartridge inner;
  _OtherVersion(this.inner);
  @override
  Future<Uint8List> readStatus() async => (await inner.readStatus())..[0] = 9;
  @override
  Stream<Uint8List> get statusUpdates => inner.statusUpdates;
  @override
  Stream<Uint8List> get slotUpdates => inner.slotUpdates;
  @override
  Future<void> disconnect() => inner.disconnect();
  @override
  Future<void> get whenDisconnected => inner.whenDisconnected;
  @override
  int get maxWriteLength => inner.maxWriteLength;
  @override
  Future<Uint8List> readSlot() => inner.readSlot();
  @override
  Future<Uint8List> readAccess() => inner.readAccess();
  @override
  Future<void> writeCommand(Uint8List bytes) => inner.writeCommand(bytes);
  @override
  Future<void> writeData(Uint8List bytes) => inner.writeData(bytes);
}
