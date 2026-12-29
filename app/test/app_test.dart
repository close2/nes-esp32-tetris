// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nes_tetris_cartridge/cartridge.dart';
import 'package:nes_tetris_cartridge/src/app.dart';
import 'package:nes_tetris_cartridge/src/fake_cartridge.dart';
import 'package:nes_tetris_cartridge/src/scanner.dart';

import 'cartridge_test.dart' show makeRom;

class TestScanner implements CartridgeScanner {
  final fake = FakeCartridge(workTime: const Duration(milliseconds: 100));
  BluetoothProblem? problem;

  @override
  Stream<List<FoundCartridge>> scan() {
    final controller = StreamController<List<FoundCartridge>>();
    if (problem != null) {
      controller.addError(problem!);
    } else {
      controller.add(const [FoundCartridge(id: 'a', name: 'NES-Tetris-1A2B', rssi: -60)]);
    }
    return controller.stream;
  }

  @override
  Future<CartridgeTransport> connect(FoundCartridge cartridge) async => fake;
}

/// Lets time pass until [finder] finds something. The screens show running
/// progress bars, so waiting for the screen to come to rest never ends.
Future<void> pumpUntil(WidgetTester tester, Finder finder, {bool gone = false}) async {
  for (var i = 0; i < 200; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty != gone) return;
  }
  final texts = [
    for (final e in find.byType(Text).evaluate()) (e.widget as Text).data ?? '?'
  ];
  fail('Waited in vain for $finder. On the screen: $texts');
}

/// Taps [finder] once menus and sheets have stopped moving.
Future<void> tapOn(WidgetTester tester, Finder finder) async {
  await tester.pump(const Duration(milliseconds: 500));
  await tester.ensureVisible(finder.first);
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tap(finder.first);
}

void main() {
  late TestScanner scanner;
  PickedFile? nextFile;

  Future<void> start(WidgetTester tester) async {
    scanner = TestScanner();
    await tester.pumpWidget(CartridgeApp(
      services: Services(scanner: scanner, pickFile: () async => nextFile),
    ));
    await tester.pump();
  }

  Future<void> open(WidgetTester tester) async {
    await start(tester);
    await tapOn(tester, find.text('NES-Tetris-1A2B'));
    await pumpUntil(tester, find.text('Empty'));
    // The list is longer than the screen; all of it was read.
    expect(find.text('Empty'), findsWidgets);
    await pumpUntil(tester, find.byType(LinearProgressIndicator), gone: true);
  }

  testWidgets('send a game, look at it, check it, erase it', (tester) async {
    await open(tester);
    final rom = makeRom();
    nextFile = PickedFile('Tetris (training).nes', rom);

    await tapOn(tester, find.text('Empty'));
    await pumpUntil(tester, find.text('Tetris (training)'));
    await pumpUntil(tester, find.text('Runs'));
    expect(find.text('Slot 1 holds Tetris (training).'), findsOneWidget);
    expect(scanner.fake.slots[1]!.sha256, NesFile(rom).sha256);
    expect(scanner.fake.selected, 1);

    await tapOn(tester, find.text('Tetris (training)'));
    await pumpUntil(tester, find.text('Check'));
    expect(find.textContaining('32 KB program, 16 KB graphics'), findsOneWidget);
    final hash = hex(NesFile(rom).sha256);
    expect(find.textContaining(hash.substring(0, 8)), findsWidgets);
    await tapOn(tester, find.text('Check'));
    await pumpUntil(tester, find.text('Slot 1 holds exactly this file.'));

    await tapOn(tester, find.text('Tetris (training)'));
    await pumpUntil(tester, find.text('Erase'));
    await tapOn(tester, find.text('Erase'));
    await pumpUntil(tester, find.text('Erase slot 1?'));
    await tapOn(tester, find.widgetWithText(FilledButton, 'Erase'));
    await pumpUntil(tester, find.text('Slot 1 is empty.'));
    expect(scanner.fake.slots, isEmpty);
    expect(find.text('Runs'), findsNothing);
  });

  testWidgets('a file that is no game is refused with a reason', (tester) async {
    await open(tester);
    nextFile = PickedFile('holiday.jpg', Uint8List(5000));
    await tapOn(tester, find.text('Empty'));
    await pumpUntil(tester, find.text('Not a .nes file: it does not start with "NES".'));
    expect(scanner.fake.commands, isEmpty);

    nextFile = PickedFile('big.nes', makeRom(mapper: 4));
    await tapOn(tester, find.text('Empty'));
    await pumpUntil(tester, find.textContaining('needs mapper 4'));
    expect(scanner.fake.commands, isEmpty);
  });

  testWidgets('choosing no file does nothing', (tester) async {
    await open(tester);
    nextFile = null;
    await tapOn(tester, find.text('Empty'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(SnackBar), findsNothing);
    expect(scanner.fake.commands, isEmpty);
  });

  testWidgets('a second game is started from its sheet', (tester) async {
    await open(tester);
    nextFile = PickedFile('One.nes', makeRom());
    await tapOn(tester, find.text('Empty'));
    await pumpUntil(tester, find.text('Runs'));
    nextFile = PickedFile('Two.nes', makeRom(seed: 2));
    await tapOn(tester, find.text('Empty'));
    await pumpUntil(tester, find.text('Slot 2 holds Two.'));
    expect(scanner.fake.selected, 1);

    await tapOn(tester, find.text('Two'));
    await pumpUntil(tester, find.text('Run this game'));
    await tapOn(tester, find.text('Run this game'));
    await pumpUntil(tester, find.byType(LinearProgressIndicator));
    await pumpUntil(tester, find.byType(LinearProgressIndicator), gone: true);
    expect(scanner.fake.selected, 2);
  });

  testWidgets('the mapper file is checked and sent', (tester) async {
    await open(tester);
    nextFile = PickedFile('photo.png', Uint8List(300));
    await tapOn(tester, find.byType(PopupMenuButton<int>));
    await pumpUntil(tester, find.text('Program the mapper chip…'));
    await tapOn(tester, find.text('Program the mapper chip…'));
    await pumpUntil(tester, find.text('Choose file'));
    await tapOn(tester, find.text('Choose file'));
    await pumpUntil(tester, find.text('This is not an SVF file for the mapper chip.'));

    nextFile = PickedFile(
        'mapper.svf', Uint8List.fromList('SIR 10 TDI (059);\nSDR 32 TDI (ffffffff);\n'.codeUnits));
    await tapOn(tester, find.byType(PopupMenuButton<int>));
    await pumpUntil(tester, find.text('Program the mapper chip…'));
    await tapOn(tester, find.text('Program the mapper chip…'));
    await pumpUntil(tester, find.text('Choose file'));
    await tapOn(tester, find.text('Choose file'));
    await pumpUntil(tester, find.text('The mapper chip is programmed.'));
    expect(scanner.fake.mapper, nextFile!.bytes);
  });

  testWidgets('a lost connection leads back to the search', (tester) async {
    await open(tester);
    scanner.fake.breakConnection();
    await pumpUntil(tester, find.text('Cartridges'));
    await pumpUntil(tester, find.text('The connection to NES-Tetris-1A2B was lost.'));
  });

  testWidgets('Bluetooth switched off', (tester) async {
    scanner = TestScanner()..problem = const BluetoothProblem('Bluetooth is switched off.');
    await tester.pumpWidget(CartridgeApp(
      services: Services(scanner: scanner, pickFile: () async => null),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.text('Bluetooth is switched off.'), findsOneWidget);
    expect(find.text('Search again'), findsOneWidget);
  });
}
