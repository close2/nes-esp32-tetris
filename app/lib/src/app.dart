// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'access.dart';
import 'scan_page.dart';
import 'scanner.dart';

/// A file the person chose.
class PickedFile {
  final String name;
  final Uint8List bytes;
  const PickedFile(this.name, this.bytes);
}

/// Lets the person choose a file. Returns null if they did not.
typedef FilePicker = Future<PickedFile?> Function();

/// What the screens need from outside, so that tests can replace it.
class Services {
  final CartridgeScanner scanner;
  final FilePicker pickFile;
  final CodeStore codes;
  const Services({required this.scanner, required this.pickFile, required this.codes});
}

class CartridgeApp extends StatelessWidget {
  final Services services;
  const CartridgeApp({super.key, required this.services});

  static const _seed = Color(0xFFC62828);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tetris Cartridge',
      theme: ThemeData(colorSchemeSeed: _seed, brightness: Brightness.light),
      darkTheme: ThemeData(colorSchemeSeed: _seed, brightness: Brightness.dark),
      home: ScanPage(services: services),
    );
  }
}
