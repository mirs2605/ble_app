import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import 'ble_adapter.dart';
import 'ble_protocol.dart';

/// [BleAdapter] の実機実装。flutter_blue_plusへの依存はこのファイルに閉じる。
/// `dart:io` は使わず、プラットフォーム分岐は [defaultTargetPlatform] で行う。
class FlutterBluePlusAdapter implements BleAdapter {
  BluetoothDevice? _device;
  BluetoothCharacteristic? _missionChar;
  BluetoothCharacteristic? _responseChar;
  final Map<String, ScanResult> _seen = {};
  final StreamController<void> _linkLossController =
      StreamController<void>.broadcast();
  StreamSubscription<BluetoothConnectionState>? _connectionStateSub;
  bool _disposed = false;

  @override
  bool get hasReadableResponse =>
      _responseChar != null && _responseChar!.properties.read;

  @override
  Stream<void> get linkLoss => _linkLossController.stream;

  @override
  Future<void> ensurePoweredOn() async {
    try {
      final adapterState = await FlutterBluePlus.adapterState
          .firstWhere((state) => state != BluetoothAdapterState.unknown)
          .timeout(const Duration(seconds: 5));
      if (adapterState != BluetoothAdapterState.on) {
        throw const BleAdapterException(BleAdapterFailure.bluetoothOff);
      }
    } on TimeoutException {
      throw const BleAdapterException(BleAdapterFailure.bluetoothOff);
    } on BleAdapterException {
      rethrow;
    } catch (e) {
      throw BleAdapterException(BleAdapterFailure.scanFailed, e.toString());
    }
  }

  @override
  Future<BleFoundDevice?> findTarget({
    required Duration timeout,
    BleAdvertisementCallback? onAdvertisement,
  }) async {
    if (_disposed) return null;
    _seen.clear();
    StreamSubscription<List<ScanResult>>? sub;
    try {
      final found = Completer<ScanResult>();
      sub = FlutterBluePlus.onScanResults.listen((results) {
        if (found.isCompleted || _disposed) return;
        for (final result in results) {
          final serviceUuids = result.advertisementData.serviceUuids
              .map((uuid) => uuid.str128.toLowerCase())
              .toSet();
          if (!BleTargetMatcher.matchesServiceUuid(serviceUuids)) {
            continue;
          }
          if (_seen.length >= 200) _seen.remove(_seen.keys.first);
          _seen[result.device.remoteId.str] = result;
          onAdvertisement?.call(
            _deviceName(result),
            result.device.remoteId.str,
          );
          if (!found.isCompleted) {
            found.complete(result);
          }
          return;
        }
      });

      await FlutterBluePlus.startScan(
        withServices: [Guid(BleUuids.serviceUuid)],
        timeout: timeout,
      );

      final result = await found.future.timeout(timeout);
      return BleFoundDevice(
        remoteId: result.device.remoteId.str,
        name: _deviceName(result),
      );
    } on TimeoutException {
      return null;
    } catch (e) {
      throw BleAdapterException(BleAdapterFailure.scanFailed, e.toString());
    } finally {
      await sub?.cancel().catchError((_) {});
      if (FlutterBluePlus.isScanningNow) {
        try {
          await FlutterBluePlus.stopScan();
        } catch (_) {}
      }
    }
  }

  @override
  Future<void> connect(String remoteId, {required Duration timeout}) async {
    if (_disposed) {
      throw const BleAdapterException(
        BleAdapterFailure.connectFailed,
        'disposed',
      );
    }
    final cached = _seen[remoteId];
    if (cached == null) {
      throw BleAdapterException(
        BleAdapterFailure.connectFailed,
        'device not found in scan: $remoteId',
      );
    }
    await disconnect();
    final device = cached.device;
    try {
      await device.connect(timeout: timeout);
    } catch (e) {
      throw BleAdapterException(BleAdapterFailure.connectFailed, e.toString());
    }
    if (_disposed) {
      await device.disconnect().catchError((_) {});
      throw const BleAdapterException(
        BleAdapterFailure.connectFailed,
        'disposed',
      );
    }
    _device = device;

    try {
      final services = await device.discoverServices().timeout(timeout);
      if (_disposed) {
        await device.disconnect().catchError((_) {});
        _clearEndpoint();
        throw const BleAdapterException(
          BleAdapterFailure.connectFailed,
          'disposed',
        );
      }
      final service = services
          .where((svc) => svc.serviceUuid == Guid(BleUuids.serviceUuid))
          .firstOrNull;
      _missionChar = service?.characteristics
          .where(
            (char) =>
                char.characteristicUuid == Guid(BleUuids.missionCharUuid),
          )
          .firstOrNull;
      _responseChar = service?.characteristics
          .where(
            (char) =>
                char.characteristicUuid == Guid(BleUuids.responseCharUuid),
          )
          .firstOrNull;

      final hasWritableMission =
          _missionChar != null && _missionChar!.properties.write;
      if (!hasWritableMission) {
        await device.disconnect().catchError((_) {});
        _clearEndpoint();
        throw const BleAdapterException(
          BleAdapterFailure.requirementsUnmet,
        );
      }
      if (!hasReadableResponse) {
        debugPrint(
          'BLE server has no readable response characteristic; write completion is transport confirmation only.',
        );
      }
    } catch (e) {
      if (e is BleAdapterException) rethrow;
      await device.disconnect().catchError((_) {});
      _clearEndpoint();
      throw BleAdapterException(BleAdapterFailure.connectFailed, e.toString());
    }

    await _connectionStateSub?.cancel();
    _connectionStateSub = device.connectionState.listen((state) {
      if (state == BluetoothConnectionState.disconnected) {
        final sub = _connectionStateSub;
        _connectionStateSub = null;
        unawaited(sub?.cancel());
        _clearEndpoint();
        if (!_disposed && !_linkLossController.isClosed) {
          _linkLossController.add(null);
        }
      }
    });
  }

  @override
  Future<BleMtuInfo> negotiateMtu() async {
    final device = _device;
    if (device == null) {
      throw const BleAdapterException(
        BleAdapterFailure.connectFailed,
        'not connected',
      );
    }
    if (defaultTargetPlatform != TargetPlatform.android) {
      final mtu = device.mtuNow;
      return BleMtuInfo(
        mtu: mtu,
        payloadSize: math.max(0, mtu - 3),
        requested: false,
        requestFailed: false,
      );
    }
    try {
      final mtu = await device
          .requestMtu(247)
          .timeout(const Duration(seconds: 5));
      return BleMtuInfo(
        mtu: mtu,
        payloadSize: math.max(0, mtu - 3),
        requested: true,
        requestFailed: false,
      );
    } catch (_) {
      final mtu = device.mtuNow;
      return BleMtuInfo(
        mtu: mtu,
        payloadSize: math.max(0, mtu - 3),
        requested: false,
        requestFailed: true,
      );
    }
  }

  @override
  Future<int> currentPayloadSize() async {
    final device = _device;
    if (device == null) {
      throw const BleAdapterException(
        BleAdapterFailure.mtuUnavailable,
        'not connected',
      );
    }
    final size = device.mtuNow - 3;
    if (size <= 0) {
      throw const BleAdapterException(
        BleAdapterFailure.mtuUnavailable,
        'invalid mtu',
      );
    }
    return size;
  }

  @override
  Future<void> writeChunks(List<List<int>> chunks) async {
    final missionChar = _missionChar;
    if (missionChar == null) {
      throw const BleAdapterException(
        BleAdapterFailure.writeFailed,
        'mission characteristic missing',
      );
    }
    try {
      for (final chunk in chunks) {
        await missionChar
            .write(chunk, withoutResponse: false)
            .timeout(const Duration(seconds: 5));
      }
    } catch (e) {
      throw BleAdapterException(BleAdapterFailure.writeFailed, e.toString());
    }
  }

  @override
  Future<List<int>> readResponse({required Duration timeout}) async {
    final responseChar = _responseChar;
    if (responseChar == null) {
      throw const BleAdapterException(
        BleAdapterFailure.readFailed,
        'response characteristic missing',
      );
    }
    try {
      return await responseChar.read().timeout(timeout);
    } on TimeoutException {
      throw const BleAdapterException(BleAdapterFailure.responseTimeout);
    } catch (e) {
      throw BleAdapterException(BleAdapterFailure.readFailed, e.toString());
    }
  }

  @override
  Future<void> disconnect() async {
    final sub = _connectionStateSub;
    _connectionStateSub = null;
    final device = _device;
    _clearEndpoint();
    await sub?.cancel().catchError((_) {});
    await device?.disconnect().catchError((_) {});
  }

  @override
  Future<void> dispose() async {
    _disposed = true;
    if (FlutterBluePlus.isScanningNow) {
      try {
        await FlutterBluePlus.stopScan();
      } catch (_) {}
    }
    await disconnect();
    await _linkLossController.close().catchError((_) {});
  }

  void _clearEndpoint() {
    _missionChar = null;
    _responseChar = null;
    _device = null;
  }

  String _deviceName(ScanResult result) {
    final advertisedName = result.advertisementData.advName;
    final platformName = result.device.platformName;
    return (advertisedName.isNotEmpty ? advertisedName : platformName).trim();
  }
}
