// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

/// The bytes of the cartridge's Bluetooth service, see docs/ble-protocol.md.
library;

import 'dart:convert';
import 'dart:typed_data';

const serviceUuid = '6e657300-7465-7472-6973-657370333200';
const statusUuid = '6e657301-7465-7472-6973-657370333200';
const commandUuid = '6e657302-7465-7472-6973-657370333200';
const dataUuid = '6e657303-7465-7472-6973-657370333200';
const slotUuid = '6e657304-7465-7472-6973-657370333200';
const accessUuid = '6e657305-7465-7472-6973-657370333200';

/// The protocol version this app speaks.
const protocolVersion = 2;

/// The number of game slots, numbered from 1.
const slotCount = 14;

/// The slot number that stands for the loader in an upload.
const loaderSlot = 0;

/// The slot number that stands for the mapper chip in an upload.
const mapperSlot = 255;

/// The size of a loader file (loader/build/loader.bin).
const loaderSize = 64 * 1024;

/// The name in a BEGIN command may have this many bytes.
const maxNameBytes = 64;

abstract final class Op {
  static const begin = 1;
  static const commit = 2;
  static const abort = 3;
  static const select = 4;
  static const erase = 5;
  static const verify = 6;
  static const restart = 7;
  static const describe = 8;

  /// Does nothing; tells whether the code is right.
  static const check = 9;
}

enum CartridgeState { idle, receiving, writing, verifying, unknown }

enum CommandResult { none, running, ok, failed, unknown }

/// The content of the status characteristic.
class Status {
  final int version;
  final CartridgeState state;

  /// 0 to 100.
  final int progress;

  /// The slot that starts with the console, or null if none is chosen.
  final int? selectedSlot;
  final int lastOp;
  final CommandResult result;

  /// The number of commands the cartridge has started, modulo 256.
  final int count;

  /// The bytes of the current upload that have arrived.
  final int received;

  /// Why the last command failed, or the empty string.
  final String error;

  const Status({
    required this.version,
    required this.state,
    required this.progress,
    required this.selectedSlot,
    required this.lastOp,
    required this.result,
    required this.count,
    required this.received,
    required this.error,
  });

  factory Status.parse(List<int> bytes) {
    if (bytes.length < 11) {
      throw FormatException('status of ${bytes.length} bytes, expected at least 11');
    }
    final data = ByteData.sublistView(Uint8List.fromList(bytes));
    return Status(
      version: bytes[0],
      state: bytes[1] < 4 ? CartridgeState.values[bytes[1]] : CartridgeState.unknown,
      progress: bytes[2],
      selectedSlot: bytes[3] == 0 ? null : bytes[3],
      lastOp: bytes[4],
      result: bytes[5] < 4 ? CommandResult.values[bytes[5]] : CommandResult.unknown,
      count: bytes[6],
      received: data.getUint32(7, Endian.little),
      error: utf8.decode(bytes.sublist(11), allowMalformed: true),
    );
  }

  bool get busy => result == CommandResult.running;
}

/// The content of the slot characteristic: what a slot holds.
class SlotDescription {
  final int slot;

  /// The start value of the mapper's control register.
  final int control;
  final int prgKb;
  final int chrKb;

  /// The SHA-256 of the file the slot was written from.
  final Uint8List sha256;
  final String name;

  const SlotDescription({
    required this.slot,
    required this.control,
    required this.prgKb,
    required this.chrKb,
    required this.sha256,
    required this.name,
  });

  /// Returns null for an empty slot.
  static SlotDescription? parse(List<int> bytes) {
    if (bytes.length < 2) throw const FormatException('short slot description');
    if (bytes[1] == 0) return null;
    if (bytes.length < 37) throw const FormatException('short slot description');
    return SlotDescription(
      slot: bytes[0],
      control: bytes[2],
      prgKb: bytes[3],
      chrKb: bytes[4],
      sha256: Uint8List.fromList(bytes.sublist(5, 37)),
      name: utf8.decode(bytes.sublist(37), allowMalformed: true),
    );
  }

  String get sha256Hex => hex(sha256);
}

String hex(List<int> bytes) =>
    [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();

/// Cuts [name] so that it has at most [maxNameBytes] bytes in UTF-8, without
/// cutting a character in two.
Uint8List encodeName(String name) {
  final out = BytesBuilder();
  for (final rune in name.runes) {
    final bytes = utf8.encode(String.fromCharCode(rune));
    if (out.length + bytes.length > maxNameBytes) break;
    out.add(bytes);
  }
  return out.toBytes();
}

Uint8List beginCommand({
  required int slot,
  required int size,
  required List<int> sha256,
  required String name,
}) {
  if (sha256.length != 32) throw ArgumentError('a SHA-256 has 32 bytes');
  final head = ByteData(6)
    ..setUint8(0, Op.begin)
    ..setUint8(1, slot)
    ..setUint32(2, size, Endian.little);
  return Uint8List.fromList([...head.buffer.asUint8List(), ...sha256, ...encodeName(name)]);
}

Uint8List simpleCommand(int op) => Uint8List.fromList([op]);

Uint8List slotCommand(int op, int slot) => Uint8List.fromList([op, slot]);

/// A piece of the file for the data characteristic.
Uint8List dataPacket(int offset, List<int> bytes) {
  final head = ByteData(4)..setUint32(0, offset, Endian.little);
  return Uint8List.fromList([...head.buffer.asUint8List(), ...bytes]);
}
