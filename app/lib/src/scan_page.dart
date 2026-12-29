// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'cartridge.dart';
import 'cartridge_page.dart';
import 'demo.dart';
import 'model.dart';
import 'scanner.dart';

/// The first screen: the cartridges in range.
class ScanPage extends StatefulWidget {
  final Services services;
  const ScanPage({super.key, required this.services});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  StreamSubscription<List<FoundCartridge>>? _scan;
  List<FoundCartridge> _found = const [];
  String? _problem;
  String? _connecting;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _scan?.cancel();
    super.dispose();
  }

  void _start() {
    _scan?.cancel();
    setState(() {
      _found = const [];
      _problem = null;
    });
    _scan = widget.services.scanner.scan().listen(
      (found) => setState(() => _found = found),
      onError: (Object error) => setState(() => _problem = '$error'),
    );
  }

  Future<void> _open(CartridgeScanner scanner, FoundCartridge found) async {
    if (_connecting != null) return;
    setState(() => _connecting = found.id);
    // Searching and a connection at the same time get in each other's way.
    // Not for ever, though: a search that will not stop must not keep the
    // person from the cartridge.
    await _scan?.cancel().timeout(const Duration(seconds: 2), onTimeout: () {});
    _scan = null;
    Cartridge? cartridge;
    String? lost;
    try {
      final transport = await scanner.connect(found);
      cartridge = Cartridge(transport);
      await cartridge.open();
      if (!mounted) return;
      final code = found.code ?? await widget.services.codes.read(found.name);
      if (code != null) await cartridge.unlock(code);
      if (!mounted) return;
      final model = CartridgeModel(cartridge, found.name);
      lost = await Navigator.of(context).push<String>(MaterialPageRoute(
        settings: const RouteSettings(name: CartridgePage.routeName),
        builder: (_) => CartridgePage(
          model: model,
          services: widget.services,
          whenDisconnected: transport.whenDisconnected,
        ),
      ));
      model.dispose();
    } catch (error) {
      lost = error is CartridgeError || error is BluetoothProblem
          ? '$error'
          : 'Could not connect to ${found.name}.';
    } finally {
      await cartridge?.close();
    }
    if (!mounted) return;
    setState(() => _connecting = null);
    if (lost != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(lost)));
    }
    _start();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cartridges'),
        actions: [
          PopupMenuButton<void>(
            itemBuilder: (_) => [
              PopupMenuItem(
                onTap: () => _open(DemoScanner(), DemoScanner.cartridge),
                child: const Text('Try without a cartridge'),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          if (_problem == null) const LinearProgressIndicator(),
          Expanded(child: _body(theme)),
        ],
      ),
    );
  }

  Widget _body(ThemeData theme) {
    final problem = _problem;
    if (problem != null) {
      return _Message(
        icon: Icons.bluetooth_disabled,
        text: problem,
        action: FilledButton(onPressed: _start, child: const Text('Search again')),
      );
    }
    if (_found.isEmpty) {
      return const _Message(
        icon: Icons.bluetooth_searching,
        text: 'Searching for cartridges.\n'
            'A cartridge is found while its console is switched on.',
      );
    }
    return ListView(
      children: [
        for (final found in _found)
          ListTile(
            leading: const Icon(Icons.videogame_asset_outlined),
            title: Text(found.name),
            subtitle: found.rssi == null ? null : Text('${found.rssi} dBm'),
            trailing: _connecting == found.id
                ? const SizedBox.square(
                    dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.chevron_right),
            enabled: _connecting == null,
            onTap: () => _open(widget.services.scanner, found),
          ),
      ],
    );
  }
}

class _Message extends StatelessWidget {
  final IconData icon;
  final String text;
  final Widget? action;
  const _Message({required this.icon, required this.text, this.action});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 16),
            Text(text, textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
            if (action != null) ...[const SizedBox(height: 24), action!],
          ],
        ),
      ),
    );
  }
}
