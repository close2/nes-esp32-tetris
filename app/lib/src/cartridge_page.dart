// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0


import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'access.dart';
import 'app.dart';
import 'cartridge.dart';
import 'model.dart';
import 'nes_file.dart';
import 'protocol.dart';

/// The screen of a connected cartridge: its slots.
///
/// Pops with a text if the connection is lost.
class CartridgePage extends StatefulWidget {
  final CartridgeModel model;
  final Services services;
  final Future<void> whenDisconnected;

  static const routeName = 'cartridge';

  const CartridgePage({
    super.key,
    required this.model,
    required this.services,
    required this.whenDisconnected,
  });

  @override
  State<CartridgePage> createState() => _CartridgePageState();
}

class _CartridgePageState extends State<CartridgePage> {
  CartridgeModel get model => widget.model;

  @override
  void initState() {
    super.initState();
    widget.whenDisconnected.then((_) {
      if (!mounted) return;
      // Dialogs and sheets go first, then this screen with the reason.
      Navigator.of(context)
        ..popUntil((route) => route.settings.name == CartridgePage.routeName)
        ..pop('The connection to ${model.name} was lost.');
    });
    _try(model.load);
  }

  /// Runs [action] and shows what went wrong, or [done] if nothing did.
  Future<void> _try(Future<void> Function() action, {String? done}) async {
    String text;
    try {
      await action();
      if (done == null) return;
      text = done;
    } on CartridgeError catch (error) {
      text = error.message;
    } on UnsuitableFile catch (error) {
      text = error.message;
    } catch (error) {
      text = 'The connection to the cartridge failed.';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// Asks for the code of the cartridge unless it is known already. Returns
  /// whether the cartridge can be changed now.
  Future<bool> _unlock() async {
    if (model.unlocked) return true;
    final code = await showDialog<AccessCode>(
      context: context,
      builder: (_) => _CodeDialog(model),
    );
    if (code == null) return false;
    await widget.services.codes.write(model.name, code);
    return mounted;
  }

  Future<void> _sendGame(int slot) async {
    if (!await _unlock()) return;
    final picked = await widget.services.pickFile();
    if (picked == null || !mounted) return;
    await _try(() async {
      final file = NesFile(picked.bytes);
      await model.uploadGame(slot, file, _title(picked.name));
    }, done: 'Slot $slot holds ${_title(picked.name)}.');
  }

  /// Like [_try], for what needs the code.
  Future<void> _locked(Future<void> Function() action, {String? done}) async {
    if (await _unlock()) await _try(action, done: done);
  }

  static String _title(String fileName) {
    final dot = fileName.lastIndexOf('.');
    return dot > 0 ? fileName.substring(0, dot) : fileName;
  }

  Future<void> _sendSpecial(int slot) async {
    if (!await _unlock() || !mounted) return;
    final loader = slot == loaderSlot;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(loader ? 'Install the loader' : 'Program the mapper chip'),
        content: Text(loader
            ? 'The loader is the small program on the cartridge that writes the games. '
                'A new cartridge needs it once.\n\n'
                'Take the cartridge out of the console, close jumper JP1 and power it '
                'through the serial header. Then choose loader.bin.\n\n'
                'Open JP1 again afterwards.'
            : 'The mapper chip is the logic between the console and the memory. '
                'A new cartridge needs its program once.\n\n'
                'Choose mapper.svf. Programming takes about half a minute. A running game '
                'stops; press Reset on the console afterwards.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true), child: const Text('Choose file')),
        ],
      ),
    );
    if (go != true) return;
    final picked = await widget.services.pickFile();
    if (picked == null || !mounted) return;
    await _try(() async {
      final bytes = picked.bytes;
      if (loader && bytes.length != loaderSize) {
        throw const UnsuitableFile('A loader file has exactly 65536 bytes. This is another file.');
      }
      if (!loader && !_looksLikeSvf(bytes)) {
        throw const UnsuitableFile('This is not an SVF file for the mapper chip.');
      }
      await model.uploadSpecial(slot, bytes, picked.name);
    }, done: loader ? 'The loader is written.' : 'The mapper chip is programmed.');
  }

  static bool _looksLikeSvf(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > 128 * 1024) return false;
    final start = String.fromCharCodes(bytes.take(4096));
    return start.contains('SIR ') && start.contains(';');
  }

  Future<void> _erase(SlotDescription slot) async {
    if (!await _unlock() || !mounted) return;
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Erase slot ${slot.slot}?'),
        content: Text('${slot.name} is removed from the cartridge.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true), child: const Text('Erase')),
        ],
      ),
    );
    if (go == true) await _try(() => model.erase(slot.slot), done: 'Slot ${slot.slot} is empty.');
  }

  void _showSlot(SlotDescription slot) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) {
        void act(Future<void> Function() action) {
          Navigator.pop(sheet);
          action();
        }

        final theme = Theme.of(sheet);
        final running = model.selectedSlot == slot.slot;
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(slot.name, style: theme.textTheme.titleLarge),
                      const SizedBox(height: 4),
                      Text(
                          'Slot ${slot.slot} · ${slot.prgKb} KB program, ${slot.chrKb} KB graphics',
                          style: theme.textTheme.bodyMedium),
                      const SizedBox(height: 12),
                      Text('SHA-256 of the file', style: theme.textTheme.labelMedium),
                      const SizedBox(height: 2),
                      InkWell(
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: slot.sha256Hex));
                          ScaffoldMessenger.of(context)
                            ..hideCurrentSnackBar()
                            ..showSnackBar(const SnackBar(content: Text('SHA-256 copied.')));
                        },
                        child: Text(
                          _grouped(slot.sha256Hex),
                          style: theme.textTheme.bodyMedium?.copyWith(
                              fontFamily: 'monospace',
                              fontFeatures: const [FontFeature.tabularFigures()]),
                        ),
                      ),
                    ],
                  ),
                ),
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.play_arrow),
                  title: Text(running ? 'Start again' : 'Run this game'),
                  subtitle: running
                      ? null
                      : const Text('Now, and whenever the console is switched on'),
                  onTap: () => act(() => _locked(
                      running ? model.restart : () => model.select(slot.slot))),
                ),
                ListTile(
                  leading: const Icon(Icons.verified_outlined),
                  title: const Text('Check'),
                  subtitle: const Text('Reads the slot back and compares it with the SHA-256'),
                  onTap: () => act(() => _locked(() => model.verify(slot.slot),
                      done: 'Slot ${slot.slot} holds exactly this file.')),
                ),
                ListTile(
                  leading: const Icon(Icons.upload_file),
                  title: const Text('Replace'),
                  onTap: () => act(() => _sendGame(slot.slot)),
                ),
                ListTile(
                  leading: const Icon(Icons.delete_outline),
                  title: const Text('Erase'),
                  onTap: () => act(() => _erase(slot)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Four groups of digits per line read better than 64 in a row.
  static String _grouped(String hex) {
    final groups = [for (var i = 0; i < hex.length; i += 8) hex.substring(i, i + 8)];
    return '${groups.sublist(0, 4).join(' ')}\n${groups.sublist(4).join(' ')}';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final activity = model.activity;
        final slots = model.slots;
        return PopScope(
          // Leaving in the middle of a transfer would leave half a game.
          canPop: !model.busy,
          child: Scaffold(
            appBar: AppBar(
              title: Text(model.name),
              actions: [
                if (!model.unlocked)
                  IconButton(
                    tooltip: 'Enter the code of the cartridge',
                    icon: const Icon(Icons.lock_outline),
                    onPressed: model.busy ? null : _unlock,
                  ),
                IconButton(
                  tooltip: 'Start the game again',
                  icon: const Icon(Icons.restart_alt),
                  onPressed: model.busy || model.selectedSlot == null
                      ? null
                      : () => _locked(model.restart),
                ),
                PopupMenuButton<int>(
                  enabled: !model.busy,
                  onSelected: _sendSpecial,
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: loaderSlot, child: Text('Install the loader…')),
                    PopupMenuItem(value: mapperSlot, child: Text('Program the mapper chip…')),
                  ],
                ),
              ],
              bottom: PreferredSize(
                preferredSize: Size.fromHeight(activity == null ? 0 : 44),
                child: activity == null ? const SizedBox.shrink() : _ActivityBar(activity),
              ),
            ),
            body: slots == null
                ? (model.busy
                    ? const SizedBox.shrink()
                    : Center(
                        child: FilledButton(
                            onPressed: () => _try(model.load),
                            child: const Text('Read the cartridge again'))))
                : ListView.builder(
                    itemCount: slotCount,
                    itemBuilder: (context, index) => _SlotTile(
                      number: index + 1,
                      slot: slots[index],
                      running: model.selectedSlot == index + 1,
                      enabled: !model.busy,
                      onTap: () {
                        final slot = slots[index];
                        slot == null ? _sendGame(index + 1) : _showSlot(slot);
                      },
                    ),
                  ),
          ),
        );
      },
    );
  }
}

class _ActivityBar extends StatelessWidget {
  final Activity activity;
  const _ActivityBar(this.activity);

  @override
  Widget build(BuildContext context) {
    final fraction = activity.fraction;
    return SizedBox(
      height: 44,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Row(
              children: [
                Expanded(child: Text(activity.label, overflow: TextOverflow.ellipsis)),
                if (fraction != null) Text('${(fraction * 100).round()} %'),
              ],
            ),
          ),
          LinearProgressIndicator(value: fraction),
        ],
      ),
    );
  }
}

class _SlotTile extends StatelessWidget {
  final int number;
  final SlotDescription? slot;
  final bool running;
  final bool enabled;
  final VoidCallback onTap;

  const _SlotTile({
    required this.number,
    required this.slot,
    required this.running,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final slot = this.slot;
    return ListTile(
      enabled: enabled,
      onTap: onTap,
      leading: CircleAvatar(
        backgroundColor: running ? colors.primary : colors.surfaceContainerHighest,
        foregroundColor: running ? colors.onPrimary : colors.onSurfaceVariant,
        child: Text('$number'),
      ),
      title: Text(slot?.name ?? 'Empty',
          style: slot == null ? TextStyle(color: colors.onSurfaceVariant) : null),
      subtitle: slot == null
          ? null
          : Text('${slot.sha256Hex.substring(0, 12)}…',
              style: const TextStyle(fontFamily: 'monospace')),
      trailing: slot == null
          ? const Icon(Icons.add)
          : running
              ? Chip(
                  label: const Text('Runs'),
                  visualDensity: VisualDensity.compact,
                  backgroundColor: colors.primaryContainer,
                  side: BorderSide.none,
                )
              : null,
    );
  }
}

/// Asks for the code printed on the cartridge. Pops with the code once the
/// cartridge has accepted it.
class _CodeDialog extends StatefulWidget {
  final CartridgeModel model;
  const _CodeDialog(this.model);

  @override
  State<_CodeDialog> createState() => _CodeDialogState();
}

class _CodeDialogState extends State<_CodeDialog> {
  final _text = TextEditingController();
  String? _error;
  bool _checking = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_checking) return;
    final code = AccessCode.parse(_text.text);
    if (code == null) {
      setState(() => _error = 'A code has 12 letters and digits.');
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
    });
    String error;
    try {
      if (await widget.model.unlock(code)) {
        if (mounted) Navigator.pop(context, code);
        return;
      }
      error = 'This is not the code of ${widget.model.name}.';
    } catch (_) {
      error = 'The cartridge did not answer.';
    }
    if (!mounted) return;
    setState(() {
      _checking = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Code of the cartridge'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('It is printed on the cartridge, maybe under a sticker. '
              'This phone remembers it.'),
          const SizedBox(height: 16),
          TextField(
            controller: _text,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            textCapitalization: TextCapitalization.characters,
            style: const TextStyle(fontFamily: 'monospace'),
            decoration: InputDecoration(
              hintText: 'XXXX-XXXX-XXXX',
              errorText: _error,
              errorMaxLines: 3,
              border: const OutlineInputBorder(),
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
            onPressed: _checking ? null : _submit,
            child: Text(_checking ? 'Checking…' : 'Unlock')),
      ],
    );
  }
}
