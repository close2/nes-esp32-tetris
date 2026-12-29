// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import 'access.dart';
import 'transport.dart';

/// A cartridge that advertises itself.
class FoundCartridge {
  /// What the platform calls the device; not shown.
  final String id;

  /// `NES-Tetris-XXXX`.
  final String name;

  /// Signal strength in dBm, if known.
  final int? rssi;

  /// The code, if it is no secret: that of the cartridge for trying the app.
  final AccessCode? code;

  const FoundCartridge({required this.id, required this.name, this.rssi, this.code});
}

/// Thrown with a text for the person using the app.
class BluetoothProblem implements Exception {
  final String message;
  const BluetoothProblem(this.message);
  @override
  String toString() => message;
}

/// Finds cartridges and connects to them.
abstract interface class CartridgeScanner {
  /// The cartridges in range, again whenever the list changes. Searching
  /// lasts as long as somebody listens.
  ///
  /// The stream fails with a [BluetoothProblem] if Bluetooth is off or the
  /// app may not use it.
  Stream<List<FoundCartridge>> scan();

  Future<CartridgeTransport> connect(FoundCartridge cartridge);
}
