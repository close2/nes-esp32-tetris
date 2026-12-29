// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'access.dart';

/// Keeps the codes where the phone keeps passwords.
///
/// If that place does not work, the app asks for the code each time.
class SecureCodeStore implements CodeStore {
  static const _storage = FlutterSecureStorage();

  static String _key(String cartridge) => 'code $cartridge';

  @override
  Future<AccessCode?> read(String cartridge) async {
    try {
      final text = await _storage.read(key: _key(cartridge));
      return text == null ? null : AccessCode.parse(text);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String cartridge, AccessCode code) async {
    try {
      await _storage.write(key: _key(cartridge), value: code.characters);
    } catch (_) {}
  }

  @override
  Future<void> remove(String cartridge) async {
    try {
      await _storage.delete(key: _key(cartridge));
    } catch (_) {}
  }
}
