// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import 'package:file_picker/file_picker.dart' as picker;
import 'package:material_ui/material_ui.dart';

import 'src/app.dart';
import 'src/ble.dart';
import 'src/secure_code_store.dart';

void main() {
  runApp(CartridgeApp(
    services: Services(scanner: BleScanner(), pickFile: _pickFile, codes: SecureCodeStore()),
  ));
}

Future<PickedFile?> _pickFile() async {
  // Phones do not know the ending .nes, so every file can be chosen; the
  // app checks what it gets.
  final file = await picker.FilePicker.pickFile();
  if (file == null) return null;
  return PickedFile(file.name, await file.readAsBytes());
}
