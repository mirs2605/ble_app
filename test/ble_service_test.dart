import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:mirs_ble_app/models/cleaning_zone.dart';
import 'package:mirs_ble_app/services/ble_adapter.dart';
import 'package:mirs_ble_app/services/ble_service.dart';

const _quad = [
  MapPoint(x: 1, y: 1),
  MapPoint(x: 4, y: 1),
  MapPoint(x: 4, y: 3),
  MapPoint(x: 1, y: 3),
];

class FakeBleAdapter implements BleAdapter {
  bool poweredOn = true;
  BleFoundDevice? findResult = const BleFoundDevice(
    remoteId: 'remote-1',
    name: 'MIRS-Robot',
  );
  BleAdapterException? findError;
  BleAdapterException? connectError;
  BleMtuInfo mtu = const BleMtuInfo(
    mtu: 23,
    payloadSize: 20,
    requested: false,
    requestFailed: false,
  );
  Object? findRawError;
  Object? negotiateMtuError;
  Completer<void>? gatePowerCheck;
  Completer<void>? gateMtu;
  bool payloadSizeFails = false;
  List<List<int>>? written;
  Completer<void>? gateWrite;
  Object? writeError;
  List<int> response = const [65, 67, 75];

  /// 空でなければ、readResponse が先頭から順に返す（取得系のテスト用）。
  final List<List<int>> responseQueue = [];
  BleAdapterException? readError;

  @override
  bool hasReadableResponse = true;

  final linkLossController = StreamController<void>.broadcast();

  int findCalls = 0;
  int connectCalls = 0;
  int writeCalls = 0;
  int readCalls = 0;
  int disconnectCalls = 0;

  @override
  Future<void> ensurePoweredOn() async {
    if (gatePowerCheck != null) await gatePowerCheck!.future;
    if (!poweredOn) {
      throw const BleAdapterException(BleAdapterFailure.bluetoothOff);
    }
  }

  @override
  Future<BleFoundDevice?> findTarget({
    required Duration timeout,
    BleAdvertisementCallback? onAdvertisement,
  }) async {
    findCalls++;
    if (findRawError != null) throw findRawError!;
    if (findError != null) throw findError!;
    return findResult;
  }

  @override
  Future<void> connect(String remoteId, {required Duration timeout}) async {
    connectCalls++;
    if (connectError != null) throw connectError!;
  }

  @override
  Future<BleMtuInfo> negotiateMtu() async {
    if (gateMtu != null) await gateMtu!.future;
    if (negotiateMtuError != null) throw negotiateMtuError!;
    return mtu;
  }

  @override
  Future<int> currentPayloadSize() async {
    if (payloadSizeFails) {
      throw const BleAdapterException(BleAdapterFailure.mtuUnavailable);
    }
    return mtu.payloadSize;
  }

  @override
  Future<void> writeChunks(List<List<int>> chunks) async {
    writeCalls++;
    if (gateWrite != null) await gateWrite!.future;
    if (writeError != null) throw writeError!;
    written = chunks;
  }

  @override
  Future<List<int>> readResponse({required Duration timeout}) async {
    readCalls++;
    if (readError != null) throw readError!;
    if (responseQueue.isNotEmpty) return responseQueue.removeAt(0);
    return response;
  }

  @override
  Stream<void> get linkLoss => linkLossController.stream;

  @override
  Future<void> disconnect() async {
    disconnectCalls++;
  }

  @override
  Future<void> dispose() async {
    await linkLossController.close();
  }

  void emitLinkLoss() => linkLossController.add(null);
}

BleRobotLink buildService(
  FakeBleAdapter adapter,
  List<String> logs,
  List<BleStatus> statuses,
) {
  return BleRobotLink(
    onLog: logs.add,
    onStatusChanged: statuses.add,
    adapter: adapter,
  );
}

Future<void> flushAsync() => Future<void>.delayed(const Duration(milliseconds: 10));

void main() {
  test('Bluetooth OFFでエラーになる', () async {
    final adapter = FakeBleAdapter()..poweredOn = false;
    final logs = <String>[];
    final statuses = <BleStatus>[];
    final service = buildService(adapter, logs, statuses);
    addTearDown(service.dispose);

    await service.scanAndConnect();

    expect(statuses, [BleStatus.error]);
    expect(logs.any((l) => l.contains('BluetoothがOFF')), isTrue);
    expect(adapter.findCalls, 0);
  });

  test('ターゲット不在でタイムアウト扱いとなりidleに戻る', () async {
    final adapter = FakeBleAdapter()..findResult = null;
    final logs = <String>[];
    final statuses = <BleStatus>[];
    final service = buildService(adapter, logs, statuses);
    addTearDown(service.dispose);

    await service.scanAndConnect();

    expect(statuses, [BleStatus.scanning, BleStatus.idle]);
    expect(logs.any((l) => l.contains('見つかりませんでした')), isTrue);
  });

  test('スキャン失敗でエラーになる', () async {
    final adapter = FakeBleAdapter()
      ..findError = const BleAdapterException(
        BleAdapterFailure.scanFailed,
        'boom',
      );
    final statuses = <BleStatus>[];
    final service = buildService(adapter, [], statuses);
    addTearDown(service.dispose);

    await service.scanAndConnect();

    expect(statuses, [BleStatus.scanning, BleStatus.error]);
  });

  test('接続成功でconnectedになりMTUが記録される', () async {
    final adapter = FakeBleAdapter();
    final logs = <String>[];
    final statuses = <BleStatus>[];
    final service = buildService(adapter, logs, statuses);
    addTearDown(service.dispose);

    await service.scanAndConnect();

    expect(statuses, [BleStatus.scanning, BleStatus.connecting, BleStatus.connected]);
    expect(logs.any((l) => l.contains('接続成功')), isTrue);
    expect(logs.any((l) => l.contains('MTU')), isTrue);
  });

  test('要件未充足でエラーになる', () async {
    final adapter = FakeBleAdapter()
      ..connectError = const BleAdapterException(
        BleAdapterFailure.requirementsUnmet,
      );
    final logs = <String>[];
    final statuses = <BleStatus>[];
    final service = buildService(adapter, logs, statuses);
    addTearDown(service.dispose);

    await service.scanAndConnect();

    expect(statuses.last, BleStatus.error);
    expect(logs.any((l) => l.contains('Mission Characteristic')), isTrue);
  });

  test('リンク断でdisconnectedになり再スキャンする', () async {
    final adapter = FakeBleAdapter();
    final statuses = <BleStatus>[];
    final service = buildService(adapter, [], statuses);
    addTearDown(service.dispose);

    await service.scanAndConnect();
    adapter.emitLinkLoss();
    await flushAsync();

    expect(statuses, [
      BleStatus.scanning,
      BleStatus.connecting,
      BleStatus.connected,
      BleStatus.disconnected,
      BleStatus.scanning,
      BleStatus.connecting,
      BleStatus.connected,
    ]);
    expect(adapter.findCalls, 2);
  });

  test('未接続の送信は拒否される', () async {
    final adapter = FakeBleAdapter();
    final service = buildService(adapter, [], []);
    addTearDown(service.dispose);

    final sent = await service.sendCleaningZone(
      const CleaningZoneMission(polygon: _quad),
    );

    expect(sent, isFalse);
    expect(adapter.writeCalls, 0);
  });

  test('送信成功でconnectedに戻りACKを確認する', () async {
    final adapter = FakeBleAdapter();
    final statuses = <BleStatus>[];
    final service = buildService(adapter, [], statuses);
    addTearDown(service.dispose);

    await service.scanAndConnect();
    final sent = await service.sendCleaningZone(
      const CleaningZoneMission(polygon: _quad),
    );

    expect(sent, isTrue);
    expect(statuses.last, BleStatus.connected);
    expect(adapter.writeCalls, 1);
    expect(adapter.readCalls, 1);
    final bytes = adapter.written!.expand((c) => c).toList();
    final decoded = utf8.decode(bytes);
    expect(decoded, contains('cleaning_zone'));
    // チャンク分割がMTUペイロードサイズを守っている。
    expect(adapter.written!.every((c) => c.length <= 20), isTrue);
  });

  test('応答特性のないサーバーには書き込みのみで成功とする', () async {
    final adapter = FakeBleAdapter()
      ..hasReadableResponse = false
      ..mtu = const BleMtuInfo(
        mtu: 517,
        payloadSize: 512,
        requested: true,
        requestFailed: false,
      );
    final statuses = <BleStatus>[];
    final service = buildService(adapter, [], statuses);
    addTearDown(service.dispose);

    await service.scanAndConnect();
    final sent = await service.sendCleaningZone(
      const CleaningZoneMission(polygon: _quad),
    );

    expect(sent, isTrue);
    expect(statuses.last, BleStatus.connected);
    expect(adapter.writeCalls, 1);
    expect(adapter.readCalls, 0);
  });

  test('応答特性のないサーバーへ分割が必要な送信は中止する', () async {
    final adapter = FakeBleAdapter()..hasReadableResponse = false;
    final service = buildService(adapter, [], []);
    addTearDown(service.dispose);

    await service.scanAndConnect();
    final sent = await service.sendCleaningZone(
      const CleaningZoneMission(polygon: _quad),
    );

    expect(sent, isFalse);
    expect(adapter.writeCalls, 0);
  });

  test('応答拒否は送信失敗だが接続は保つ', () async {
    final adapter = FakeBleAdapter()..response = const [78, 65, 67, 75];
    final logs = <String>[];
    final statuses = <BleStatus>[];
    final service = buildService(adapter, logs, statuses);
    addTearDown(service.dispose);

    await service.scanAndConnect();
    final sent = await service.sendCleaningZone(
      const CleaningZoneMission(polygon: _quad),
    );

    expect(sent, isFalse);
    expect(statuses.last, BleStatus.connected);
    expect(service.status, BleStatus.connected);
    expect(adapter.disconnectCalls, 0);
    expect(logs.any((l) => l.contains('拒否されました')), isTrue);

    // 拒否の後も同じ接続のまま送り直せる。
    adapter.response = const [65, 67, 75];
    expect(
      await service.sendCleaningZone(const CleaningZoneMission(polygon: _quad)),
      isTrue,
    );
  });

  test('書き込み失敗では応答を読まず再接続まで送信を拒否する', () async {
    final adapter = FakeBleAdapter()
      ..writeError = const BleAdapterException(BleAdapterFailure.writeFailed);
    final statuses = <BleStatus>[];
    final service = buildService(adapter, [], statuses);
    addTearDown(service.dispose);
    const mission = CleaningZoneMission(polygon: _quad);

    await service.scanAndConnect();
    expect(await service.sendCleaningZone(mission), isFalse);
    expect(statuses.last, BleStatus.error);
    expect(adapter.readCalls, 0);

    adapter.writeError = null;
    expect(await service.sendCleaningZone(mission), isFalse);
    expect(adapter.writeCalls, 1);

    await service.scanAndConnect();
    expect(await service.sendCleaningZone(mission), isTrue);
    expect(adapter.writeCalls, 2);
    expect(adapter.readCalls, 1);
  });

  test('応答タイムアウトでは回線を切ってエラーにする（再接続できるように）', () async {
    final adapter = FakeBleAdapter()
      ..readError = const BleAdapterException(
        BleAdapterFailure.responseTimeout,
      );
    final statuses = <BleStatus>[];
    final service = buildService(adapter, [], statuses);
    addTearDown(service.dispose);

    await service.scanAndConnect();
    final sent = await service.sendCleaningZone(
      const CleaningZoneMission(polygon: _quad),
    );

    expect(sent, isFalse);
    expect(statuses.last, BleStatus.error);
    expect(adapter.disconnectCalls, 1);
  });

  test('送信サイズ取得不可でエラーになる', () async {
    final adapter = FakeBleAdapter()..payloadSizeFails = true;
    final statuses = <BleStatus>[];
    final service = buildService(adapter, [], statuses);
    addTearDown(service.dispose);

    await service.scanAndConnect();
    final sent = await service.sendCleaningZone(
      const CleaningZoneMission(polygon: _quad),
    );

    expect(sent, isFalse);
    expect(statuses.last, BleStatus.error);
    expect(adapter.writeCalls, 0);
  });

  test('送信中の二重送信は抑止される', () async {
    final adapter = FakeBleAdapter()..gateWrite = Completer<void>();
    final service = buildService(adapter, [], []);
    addTearDown(() async {
      if (adapter.gateWrite != null && !adapter.gateWrite!.isCompleted) {
        adapter.gateWrite!.complete();
      }
      await service.dispose();
    });

    await service.scanAndConnect();
    final first = service.sendCleaningZone(
      const CleaningZoneMission(polygon: _quad),
    );
    await flushAsync();
    final second = await service.sendCleaningZone(
      const CleaningZoneMission(polygon: _quad),
    );

    expect(second, isFalse);
    adapter.gateWrite!.complete();
    expect(await first, isTrue);
  });

  test('不正ゾーンはAdapterに触れず拒否される', () async {
    final adapter = FakeBleAdapter();
    final service = buildService(adapter, [], []);
    addTearDown(service.dispose);

    await service.scanAndConnect();
    final sent = await service.sendCleaningZone(
      const CleaningZoneMission(
        polygon: [
          MapPoint(x: 0, y: 0),
          MapPoint(x: double.nan, y: 1),
          MapPoint(x: 1, y: 1),
        ],
      ),
    );

    expect(sent, isFalse);
    expect(adapter.writeCalls, 0);
  });

  test('negotiateMtu失敗時にconnectingで固着せずerrorへ遷移し再接続できる', () async {
    final adapter = FakeBleAdapter()
      ..negotiateMtuError = const BleAdapterException(
        BleAdapterFailure.connectFailed,
        'not connected',
      );
    final statuses = <BleStatus>[];
    final service = buildService(adapter, [], statuses);
    addTearDown(service.dispose);

    await service.scanAndConnect();

    expect(service.status, BleStatus.error);
    expect(adapter.disconnectCalls, 1);

    adapter.negotiateMtuError = null;
    await service.scanAndConnect();
    expect(service.status, BleStatus.connected);
  });

  test('negotiateMtu中にlinkLossが起きてもゾンビconnectedにならない', () async {
    final adapter = FakeBleAdapter()..gateMtu = Completer<void>();
    final service = buildService(adapter, [], []);
    addTearDown(() async {
      if (!adapter.gateMtu!.isCompleted) adapter.gateMtu!.complete();
      await service.dispose();
    });

    final connecting = service.scanAndConnect();
    await flushAsync();
    adapter.emitLinkLoss();
    adapter.gateMtu!.complete();
    await connecting;

    expect(service.status, isNot(BleStatus.connected));
  });

  test('ensurePoweredOn待機中の二重scanAndConnectや接続済みからの再スキャンを抑止する', () async {
    final adapter = FakeBleAdapter()..gatePowerCheck = Completer<void>();
    final service = buildService(adapter, [], []);
    addTearDown(() async {
      if (!adapter.gatePowerCheck!.isCompleted) {
        adapter.gatePowerCheck!.complete();
      }
      await service.dispose();
    });

    final first = service.scanAndConnect();
    final second = service.scanAndConnect();
    await flushAsync();
    adapter.gatePowerCheck!.complete();
    await Future.wait([first, second]);

    expect(adapter.findCalls, 1);
    expect(service.status, BleStatus.connected);

    await service.scanAndConnect();
    expect(adapter.findCalls, 1);
    expect(service.status, BleStatus.connected);
  });

  test('findTargetが予期せぬ例外を投げてもscanningで固着しない', () async {
    final adapter = FakeBleAdapter()..findRawError = StateError('stopScan boom');
    final service = buildService(adapter, [], []);
    addTearDown(service.dispose);

    await service.scanAndConnect();

    expect(service.status, BleStatus.error);
  });

  test('切断後に再接続した新リンクを旧要求のabandonLinkが切断しない', () async {
    final adapter = FakeBleAdapter()..gateWrite = Completer<void>();
    final service = buildService(adapter, [], []);
    addTearDown(() async {
      if (!adapter.gateWrite!.isCompleted) adapter.gateWrite!.complete();
      await service.dispose();
    });

    await service.scanAndConnect();
    expect(adapter.connectCalls, 1);

    final staleSend = service.sendCleaningZone(
      const CleaningZoneMission(polygon: _quad),
    );
    await flushAsync();

    // 送信中にリンク喪失 → 自動再接続が走って新セッションが確立する。
    adapter.emitLinkLoss();
    await flushAsync();
    expect(adapter.connectCalls, 2);
    expect(service.status, BleStatus.connected);

    // 旧セッションの write が後から失敗しても新セッションを切らない。
    adapter.writeError = const BleAdapterException(
      BleAdapterFailure.writeFailed,
      'stale link',
    );
    adapter.gateWrite!.complete();
    expect(await staleSend, isFalse);
    expect(service.status, BleStatus.connected);
    expect(adapter.disconnectCalls, 0);
  });

  test('応答タイムアウトのログにnullが出ない', () async {
    final adapter = FakeBleAdapter()
      ..readError = const BleAdapterException(
        BleAdapterFailure.responseTimeout,
      );
    final logs = <String>[];
    final service = buildService(adapter, logs, []);
    addTearDown(service.dispose);

    await service.scanAndConnect();
    await service.sendCleaningZone(const CleaningZoneMission(polygon: _quad));

    expect(logs.any((l) => l.contains('null')), isFalse);
  });

  test('ログコールバック例外で健全なBLEリンクを切断しない', () async {
    final adapter = FakeBleAdapter();
    var throwOnLog = false;
    final service = BleRobotLink(
      onLog: (_) {
        if (throwOnLog) throw StateError('log failed');
      },
      onStatusChanged: (_) {},
      adapter: adapter,
    );
    addTearDown(service.dispose);

    await service.scanAndConnect();
    throwOnLog = true;
    final sent = await service.sendCleaningZone(
      const CleaningZoneMission(polygon: _quad),
    );

    expect(sent, isTrue);
    expect(service.status, BleStatus.connected);
    expect(adapter.disconnectCalls, 0);
  });
}
