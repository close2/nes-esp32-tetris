// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

/// The SHA-256 of [bytes].
Uint8List sha256Of(List<int> bytes) => Uint8List.fromList(crypto.sha256.convert(bytes).bytes);

/// Thrown with a text for the person who chose the file.
class UnsuitableFile implements Exception {
  final String message;
  const UnsuitableFile(this.message);
  @override
  String toString() => message;
}

/// A game image in the iNES format (`.nes`) that the cartridge can run.
///
/// The checks are those of the cartridge (firmware/src/ines.toit), done here
/// first so that a wrong file is refused before it is sent.
class NesFile {
  static const headerSize = 16;

  /// The file without anything after the character data.
  final Uint8List bytes;
  final int prgSize;
  final int chrSize;
  final int mapper;

  /// The game expects battery-backed memory, which the cartridge lacks.
  final bool wantsBattery;

  NesFile._(this.bytes, this.prgSize, this.chrSize, this.mapper, this.wantsBattery);

  factory NesFile(Uint8List file) {
    if (file.length < headerSize) throw const UnsuitableFile('Not a .nes file: too short.');
    if (file[0] != 0x4e || file[1] != 0x45 || file[2] != 0x53 || file[3] != 0x1a) {
      throw const UnsuitableFile('Not a .nes file: it does not start with "NES".');
    }
    final prg = file[4] * 16 * 1024;
    final chr = file[5] * 8 * 1024;
    final mapper = _mapperOf(file);
    if (file[6] & 0x04 != 0) {
      throw const UnsuitableFile('Files with a trainer are not supported.');
    }
    if (mapper != 0 && mapper != 1) {
      throw UnsuitableFile(
          'This game needs mapper $mapper. The cartridge has mapper 0 (NROM) and the part of '
          'mapper 1 (MMC1) that Tetris uses.');
    }
    if (prg != 16 * 1024 && prg != 32 * 1024) {
      throw UnsuitableFile(
          'The game has ${prg ~/ 1024} KB of program. A slot holds 16 or 32 KB.');
    }
    if (chr == 0) {
      throw const UnsuitableFile(
          'The game keeps its graphics in RAM, which the cartridge does not have.');
    }
    if (chr > 32 * 1024) {
      throw UnsuitableFile(
          'The game has ${chr ~/ 1024} KB of graphics. A slot holds at most 32 KB.');
    }
    if (_isNes2(file) && file[9] != 0) {
      throw const UnsuitableFile('The game is too large for a slot.');
    }
    final size = headerSize + prg + chr;
    if (file.length < size) {
      throw const UnsuitableFile('The file is shorter than its header says.');
    }
    return NesFile._(
        Uint8List.sublistView(file, 0, size), prg, chr, mapper, file[6] & 0x02 != 0);
  }

  /// Whether the header is in the newer format NES 2.0.
  static bool _isNes2(Uint8List file) => file[7] & 0x0c == 0x08;

  static int _mapperOf(Uint8List file) {
    final low = file[6] >> 4;
    if (_isNes2(file)) return low | (file[7] & 0xf0) | ((file[8] & 0x0f) << 8);
    // Old tools wrote their name into the header, from byte 7 on ("DiskDude!").
    // The last four bytes are zero in a proper one.
    final clean = file[7] & 0x0c == 0 && file.sublist(12, headerSize).every((b) => b == 0);
    return clean ? low | (file[7] & 0xf0) : low;
  }

  /// The SHA-256 of [bytes], which the cartridge reports for the slot.
  late final Uint8List sha256 = sha256Of(bytes);
}
