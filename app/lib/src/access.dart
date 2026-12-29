// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

/// The code printed on a cartridge, see firmware/src/access.toit.
///
/// It is never sent; commands are signed with it.
class AccessCode {
  static const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static const length = 12;
  static const challengeSize = 16;
  static const tagSize = 16;

  /// The characters without dashes.
  final String characters;

  const AccessCode._(this.characters);

  /// Reads what a person typed. Small letters, spaces and dashes do not matter,
  /// and the letters that are not in a code are taken for the digits they look
  /// like. Returns null if it cannot be a code.
  static AccessCode? parse(String text) {
    final characters = text
        .toUpperCase()
        .replaceAll(RegExp(r'[\s\-–—]'), '')
        .replaceAll('O', '0')
        .replaceAll(RegExp('[IL]'), '1');
    if (characters.length != length) return null;
    if (characters.split('').any((c) => !alphabet.contains(c))) return null;
    return AccessCode._(characters);
  }

  /// As it is printed: `K7QF-9M2X-P4TD`.
  @override
  String toString() => '${characters.substring(0, 4)}-${characters.substring(4, 8)}'
      '-${characters.substring(8)}';

  Uint8List tag(List<int> challenge, int counter, List<int> command) {
    final mac = crypto.Hmac(crypto.sha256, characters.codeUnits)
        .convert([...challenge, ..._uint32(counter), ...command]);
    return Uint8List.fromList(mac.bytes.sublist(0, tagSize));
  }

  /// The bytes to send for [command].
  Uint8List sign(List<int> challenge, int counter, List<int> command) => Uint8List.fromList(
      [0, ..._uint32(counter), ...tag(challenge, counter, command), ...command]);

  static Uint8List _uint32(int value) =>
      (ByteData(4)..setUint32(0, value, Endian.little)).buffer.asUint8List();
}

/// Keeps the codes of the cartridges this phone knows.
abstract interface class CodeStore {
  Future<AccessCode?> read(String cartridge);
  Future<void> write(String cartridge, AccessCode code);
  Future<void> remove(String cartridge);
}

/// Forgets when the app ends.
class MemoryCodeStore implements CodeStore {
  final _codes = <String, AccessCode>{};
  @override
  Future<AccessCode?> read(String cartridge) async => _codes[cartridge];
  @override
  Future<void> write(String cartridge, AccessCode code) async => _codes[cartridge] = code;
  @override
  Future<void> remove(String cartridge) async => _codes.remove(cartridge);
}
