// Copyright 2026 Christian Loitsch
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:typed_data';

import 'package:universal_ble/universal_ble.dart';

import 'protocol.dart';
import 'scanner.dart';
import 'transport.dart';

/// Cartridges over the Bluetooth of the phone.
class BleScanner implements CartridgeScanner {
  /// The firmware advertises as `NES-Tetris-` and four digits of its address.
  static const namePrefix = 'NES-Tetris-';

  @override
  Stream<List<FoundCartridge>> scan() {
    final found = <String, FoundCartridge>{};
    StreamSubscription<BleDevice>? results;
    late final StreamController<List<FoundCartridge>> controller;
    controller = StreamController(
      onListen: () async {
        try {
          final problem = _problem(await _availability());
          if (problem != null) throw BluetoothProblem(problem);
          results = UniversalBle.scanStream.listen((device) {
            final name = device.name;
            if (name == null || !name.startsWith(namePrefix)) return;
            found[device.deviceId] =
                FoundCartridge(id: device.deviceId, name: name, rssi: device.rssi);
            controller.add(found.values.toList()..sort((a, b) => a.name.compareTo(b.name)));
          });
          await UniversalBle.startScan(scanFilter: ScanFilter(withNamePrefix: [namePrefix]));
        } on BluetoothProblem catch (problem) {
          if (!controller.isClosed) controller.addError(problem);
        } catch (error) {
          if (!controller.isClosed) {
            controller.addError(const BluetoothProblem(
                'Searching did not start. Check that Bluetooth is on and that the app may use it.'));
          }
        }
      },
      onCancel: () async {
        await results?.cancel();
        try {
          await UniversalBle.stopScan();
        } catch (_) {
          // Nothing to stop.
        }
      },
    );
    return controller.stream;
  }

  /// Right after the start of the app the state is not known yet.
  static Future<AvailabilityState> _availability() async {
    final state = await UniversalBle.getBluetoothAvailabilityState();
    if (state != AvailabilityState.unknown && state != AvailabilityState.resetting) return state;
    return UniversalBle.availabilityStream
        .firstWhere((s) => s != AvailabilityState.unknown && s != AvailabilityState.resetting)
        .timeout(const Duration(seconds: 3), onTimeout: () => state);
  }

  static String? _problem(AvailabilityState state) => switch (state) {
        AvailabilityState.poweredOff => 'Bluetooth is switched off.',
        AvailabilityState.unauthorized =>
          'This app may not use Bluetooth. Allow it in the settings of the phone.',
        AvailabilityState.unsupported => 'This device has no Bluetooth Low Energy.',
        _ => null,
      };

  @override
  Future<CartridgeTransport> connect(FoundCartridge cartridge) async {
    final id = cartridge.id;
    try {
      await UniversalBle.connect(id, timeout: const Duration(seconds: 20));
      final services = await UniversalBle.discoverServices(id);
      if (!services.any((s) => BleUuidParser.compareStrings(s.uuid, serviceUuid))) {
        throw BluetoothProblem('${cartridge.name} does not have the service of a cartridge.');
      }
      // Larger packets make the transfer several times faster. Phones and
      // the cartridge agree on what they can; 23 always works.
      var mtu = 23;
      try {
        mtu = await UniversalBle.requestMtu(id, 247);
      } catch (_) {
        // Stay with the smallest.
      }
      await UniversalBle.subscribeNotifications(id, serviceUuid, statusUuid);
      await UniversalBle.subscribeNotifications(id, serviceUuid, slotUuid);
      return _BleTransport(id, mtu);
    } catch (error) {
      try {
        await UniversalBle.disconnect(id);
      } catch (_) {}
      if (error is BluetoothProblem) rethrow;
      throw BluetoothProblem('Could not connect to ${cartridge.name}.');
    }
  }
}

class _BleTransport implements CartridgeTransport {
  final String _id;
  final int _mtu;

  _BleTransport(this._id, this._mtu);

  /// A write carries three bytes less than the packet size, and the
  /// cartridge takes at most 244 at once.
  @override
  int get maxWriteLength => (_mtu - 3).clamp(20, 244);

  @override
  Stream<Uint8List> get statusUpdates =>
      UniversalBle.characteristicValueStream(_id, statusUuid, serviceId: serviceUuid);

  @override
  Stream<Uint8List> get slotUpdates =>
      UniversalBle.characteristicValueStream(_id, slotUuid, serviceId: serviceUuid);

  @override
  Future<Uint8List> readStatus() => UniversalBle.read(_id, serviceUuid, statusUuid);

  @override
  Future<Uint8List> readSlot() => UniversalBle.read(_id, serviceUuid, slotUuid);

  @override
  Future<Uint8List> readAccess() => UniversalBle.read(_id, serviceUuid, accessUuid);

  @override
  Future<void> writeCommand(Uint8List bytes) =>
      UniversalBle.write(_id, serviceUuid, commandUuid, bytes);

  @override
  Future<void> writeData(Uint8List bytes) =>
      UniversalBle.write(_id, serviceUuid, dataUuid, bytes);

  @override
  Future<void> disconnect() async {
    try {
      await UniversalBle.disconnect(_id);
    } catch (_) {
      // Gone already.
    }
  }

  @override
  late final Future<void> whenDisconnected =
      UniversalBle.connectionStream(_id).firstWhere((connected) => !connected);
}
