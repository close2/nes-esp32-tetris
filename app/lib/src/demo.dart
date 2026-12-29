// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import 'access.dart';
import 'fake_cartridge.dart';
import 'scanner.dart';
import 'transport.dart';

/// A cartridge that only exists in the app, to try the app without one.
class DemoScanner implements CartridgeScanner {
  static final cartridge = FoundCartridge(
      id: 'demo', name: 'NES-Tetris-DEMO', code: AccessCode.parse(FakeCartridge.defaultCode));

  /// The cartridge keeps its content while the app runs.
  FakeCartridge? _last;

  @override
  Stream<List<FoundCartridge>> scan() => Stream.value([cartridge]);

  @override
  Future<CartridgeTransport> connect(FoundCartridge cartridge) async {
    final fake = FakeCartridge(workTime: const Duration(seconds: 2));
    final before = _last;
    if (before != null) {
      fake.slots.addAll(before.slots);
      fake.selected = before.selected;
    }
    return _last = fake;
  }
}
