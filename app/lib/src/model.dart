// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'access.dart';
import 'cartridge.dart';
import 'nes_file.dart';
import 'protocol.dart';

/// What the app is doing with the cartridge right now.
class Activity {
  final String label;

  /// 0 to 1, or null if unknown.
  final double? fraction;
  const Activity(this.label, [this.fraction]);
}

/// The state of the cartridge screen.
class CartridgeModel extends ChangeNotifier {
  final Cartridge cartridge;
  final String name;

  /// What the slots hold; index 0 is slot 1. Null until read.
  List<SlotDescription?>? slots;
  Status? status;
  Activity? activity;

  StreamSubscription<Status>? _subscription;
  bool _disposed = false;

  CartridgeModel(this.cartridge, this.name) {
    status = cartridge.lastStatus;
    _subscription = cartridge.status.listen((s) {
      status = s;
      final current = activity;
      // While the cartridge works, its own progress is the best there is.
      if (current != null && s.busy && s.state != CartridgeState.idle &&
          s.state != CartridgeState.receiving) {
        activity = Activity(current.label, s.progress / 100);
      }
      _changed();
    });
  }

  int? get selectedSlot => status?.selectedSlot;
  bool get busy => activity != null;
  bool get unlocked => cartridge.unlocked;

  /// Tries [code]; returns whether it is right.
  Future<bool> unlock(AccessCode code) async {
    final right = await cartridge.unlock(code);
    _changed();
    return right;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _subscription?.cancel();
    super.dispose();
  }

  /// Reads what the slots hold.
  Future<void> load() => _during('Reading the cartridge', () async {
        slots = await cartridge.describeAll();
      });

  Future<void> _during(String label, Future<void> Function() action) async {
    if (busy) throw const CartridgeError('Wait until the current step is done.');
    activity = Activity(label);
    _changed();
    try {
      await action();
    } finally {
      activity = null;
      _changed();
    }
  }

  Future<void> _refresh(int slot) async {
    final list = slots;
    if (list == null) return;
    list[slot - 1] = await cartridge.describe(slot);
  }

  Future<void> uploadGame(int slot, NesFile file, String name) =>
      _during('Sending $name', () async {
        try {
          await cartridge.upload(
            slot: slot,
            bytes: file.bytes,
            sha256: file.sha256,
            name: name,
            onProgress: (phase, fraction) {
              activity = Activity(
                  phase == UploadPhase.sending ? 'Sending $name' : 'Writing slot $slot',
                  fraction);
              _changed();
            },
          );
        } finally {
          // Also after a failure: the slot may be empty now.
          await _refresh(slot);
        }
      });

  /// Sends the loader ([loaderSlot]) or the program of the mapper chip
  /// ([mapperSlot]).
  Future<void> uploadSpecial(int slot, Uint8List bytes, String name) =>
      _during('Sending $name', () => cartridge.upload(
            slot: slot,
            bytes: bytes,
            sha256: sha256Of(bytes),
            name: name,
            onProgress: (phase, fraction) {
              activity = Activity(
                  phase == UploadPhase.sending ? 'Sending $name' : 'Writing $name', fraction);
              _changed();
            },
          ));

  Future<void> select(int slot) =>
      _during('Starting slot $slot', () => cartridge.select(slot));

  Future<void> verify(int slot) =>
      _during('Checking slot $slot', () => cartridge.verify(slot));

  Future<void> erase(int slot) => _during('Erasing slot $slot', () async {
        try {
          await cartridge.erase(slot);
        } finally {
          await _refresh(slot);
        }
      });

  Future<void> restart() => _during('Restarting the game', cartridge.restart);
}
