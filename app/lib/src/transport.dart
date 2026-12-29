// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import 'dart:typed_data';

/// The five characteristics of a connected cartridge.
///
/// The Bluetooth plugin is behind this, so that everything above it can be
/// tested without a phone.
abstract interface class CartridgeTransport {
  /// The notifications of the status characteristic.
  Stream<Uint8List> get statusUpdates;
  Future<Uint8List> readStatus();

  /// The notifications of the slot characteristic.
  Stream<Uint8List> get slotUpdates;
  Future<Uint8List> readSlot();

  /// The challenge of this connection and the number of the last command.
  Future<Uint8List> readAccess();

  /// Writes with response.
  Future<void> writeCommand(Uint8List bytes);

  /// Writes with response.
  Future<void> writeData(Uint8List bytes);

  /// The number of bytes one write can carry.
  int get maxWriteLength;

  Future<void> disconnect();

  /// Completes when the connection is gone, whoever ended it.
  Future<void> get whenDisconnected;
}
