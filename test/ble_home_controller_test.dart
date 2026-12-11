import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:mirs_ble_app/controllers/ble_home_controller.dart';
import 'package:mirs_ble_app/models/app_notice.dart';
import 'package:mirs_ble_app/models/cleaning_zone.dart';
import 'package:mirs_ble_app/models/map_config.dart';
import 'package:mirs_ble_app/models/robot_map.dart';
import 'package:mirs_ble_app/models/schedule_entry.dart';
import 'package:mirs_ble_app/models/send_button_state.dart';
import 'package:mirs_ble_app/models/shape_template.dart';
import 'package:mirs_ble_app/services/ble_connection.dart';
import 'package:mirs_ble_app/services/permission_gateway.dart';
import 'package:mirs_ble_app/services/permission_service.dart';
import 'package:mirs_ble_app/services/map_config_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class FakeBleConnection implements RobotLink {
  FakeBleConnection({required this.onLog, required this.onStatusChanged});

  void Function(String message) onLog;
  void Function(BleStatus status) onStatusChanged;

  @override
  BleStatus status = BleStatus.connected;

  int startAutoCalls = 0;
  int scanCalls = 0;
  int sendCalls = 0;
  int disposeCalls = 0;
  bool sendResult = true;

  @override
  void startAutoConnect() => startAutoCalls++;

  @override
  void stopAutoConnect() {}

  @override
  Future<void> scanAndConnect() async {
    scanCalls++;
  }

  @override
  Future<bool> sendCleaningZone(CleaningZoneMission zone) async {
    sendCalls++;
    return sendResult;
  }

  /// ロボットが持つ予定（pullSchedules が返す）。null なら取得失敗。
  List<ScheduleEntry>? remoteSchedules = [];
  final List<ScheduleEntry> pushed = [];
  bool pushResult = true;

  @override
  Future<List<ScheduleEntry>?> pullSchedules() async => remoteSchedules;

  @override
  Future<bool> pushSchedule(ScheduleEntry entry) async {
    pushed.add(entry);
    return pushResult;
  }

  /// ロボットの地図（pullMapInfo / pullMapData が返す）。null なら取得失敗。
  RobotMapInfo? mapInfo;
  Uint8List? mapData;

  @override
  Future<RobotMapInfo?> pullMapInfo() async => mapInfo;

  @override
  Future<Uint8List?> pullMapData(
    RobotMapInfo info, {
    void Function(int received, int total)? onProgress,
  }) async {
    final data = mapData;
    if (data != null) onProgress?.call(data.length, info.size);
    return data;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
  }

  void emit(BleStatus next) {
    status = next;
    onStatusChanged(next);
  }
}

class FakePermissions implements PermissionGateway {
  FakePermissions.granted()
    : granted = true,
      permanentlyDenied = false,
      deniedNames = const [];

  FakePermissions.denied()
    : granted = false,
      permanentlyDenied = true,
      deniedNames = const ['Permission.bluetoothScan'];

  final bool granted;
  final bool permanentlyDenied;
  final List<String> deniedNames;
  bool settingsResult = true;

  @override
  Future<PermissionRequestResult> requestBlePermissions() async {
    return PermissionRequestResult(
      isGranted: granted,
      permanentlyDenied: permanentlyDenied,
      deniedNames: deniedNames,
    );
  }

  @override
  Future<bool> openSettings() async => settingsResult;
}

BleHomeController buildController({
  FakeBleConnection? connection,
  FakePermissions? permissions,
}) {
  final conn =
      connection ?? FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});
  final perms = permissions ?? FakePermissions.granted();
  return BleHomeController(
    connectionFactory: ({required onLog, required onStatusChanged}) {
      conn.onLog = onLog;
      conn.onStatusChanged = onStatusChanged;
      return conn;
    },
    permissionGateway: perms,
  );
}

/// コンストラクタ内の非同期自動接続を流す。
Future<void> flushAsync() =>
    Future<void>.delayed(const Duration(milliseconds: 10));

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    await MapConfigRepository.init(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
  });

  test('権限許可で自動接続が開始される', () async {
    final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});
    final controller = buildController(connection: conn);
    addTearDown(controller.dispose);

    await flushAsync();
    expect(conn.startAutoCalls, 1);
    expect(conn.scanCalls, 1);
    expect(controller.activeNotice, AppNotice.autoConnectStarted);
  });

  test('権限拒否でスキャンせず通知する', () async {
    final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});
    final controller = buildController(
      connection: conn,
      permissions: FakePermissions.denied(),
    );
    addTearDown(controller.dispose);

    await flushAsync();
    expect(controller.permissionsPermanentlyDenied, isTrue);
    expect(conn.scanCalls, 0);
    expect(controller.activeNotice, AppNotice.permissionMissing);
  });

  test('空の範囲では送信せず通知する', () async {
    final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});
    final controller = buildController(connection: conn);
    addTearDown(controller.dispose);
    await flushAsync();

    // 初期選択は空。フォーム代替は数値タブ側の責務。
    await controller.sendPressed();

    expect(conn.sendCalls, 0);
    expect(controller.activeNotice, AppNotice.specifyRange);
    expect(controller.sendCompleted, isFalse);
  });

  test('不正な範囲では送信せず通知する', () async {
    final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});
    final controller = buildController(connection: conn);
    addTearDown(controller.dispose);
    await flushAsync();

    await controller.sendPolygon(const [
      MapPoint(x: 0, y: 0),
      MapPoint(x: double.nan, y: 1),
      MapPoint(x: 1, y: 1),
    ]);

    expect(conn.sendCalls, 0);
    expect(controller.activeNotice, AppNotice.invalidRange);
  });

  test('送信成功で完了状態になり完了通知を表示する', () async {
    final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});
    final controller = buildController(connection: conn);
    addTearDown(controller.dispose);
    await flushAsync();
    controller.clearNotification();

    controller.setSelectedMapPoints(const [
      MapPoint(x: 1, y: 1),
      MapPoint(x: 4, y: 1),
      MapPoint(x: 4, y: 3),
      MapPoint(x: 1, y: 3),
    ]);
    await controller.sendPressed();

    expect(conn.sendCalls, 1);
    expect(controller.sendCompleted, isTrue);
    expect(controller.sendButtonState, SendButtonState.completed);
    // 送信完了の文言表示は通知バーに任せる。
    expect(controller.activeNotice, AppNotice.sendDone);
  });

  test('送信失敗で完了にならず失敗通知になる', () async {
    final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {})
      ..sendResult = false;
    final controller = buildController(connection: conn);
    addTearDown(controller.dispose);
    await flushAsync();

    controller.setSelectedMapPoints(const [
      MapPoint(x: 1, y: 1),
      MapPoint(x: 4, y: 1),
      MapPoint(x: 4, y: 3),
      MapPoint(x: 1, y: 3),
    ]);
    await controller.sendPressed();

    expect(controller.sendCompleted, isFalse);
    expect(controller.sendButtonState, SendButtonState.ready);
    expect(controller.activeNotice, AppNotice.sendFailed);
  });

  test('sendingはBT表示に反映されない', () async {
    final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});
    final controller = buildController(connection: conn);
    addTearDown(controller.dispose);
    await flushAsync();

    conn.emit(BleStatus.sending);

    expect(controller.status, BleStatus.sending);
    expect(controller.statusAnnouncement, isNull);
    expect(controller.sendButtonState, SendButtonState.sending);
  });

  test('connected→sending→connectedの復帰で接続済みバナーを再表示しない', () async {
    final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});
    final controller = buildController(connection: conn);
    addTearDown(controller.dispose);
    await flushAsync();

    conn.emit(BleStatus.connected);
    expect(controller.statusAnnouncement, '接続済み');

    // バナーが消えた後に送信→完了しても「接続済み」は再表示しない。
    await Future<void>.delayed(const Duration(seconds: 4));
    expect(controller.statusAnnouncement, isNull);

    conn.emit(BleStatus.sending);
    conn.emit(BleStatus.connected);
    expect(controller.status, BleStatus.connected);
    expect(controller.statusAnnouncement, isNull);
  });

  test('状態変化でラベル表示される', () async {
    final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});
    final controller = buildController(connection: conn);
    addTearDown(controller.dispose);
    await flushAsync();

    conn.emit(BleStatus.scanning);

    expect(controller.status, BleStatus.scanning);
    expect(controller.statusAnnouncement, '検索中');
  });

  test('設定オープン失敗で通知する', () async {
    final permissions = FakePermissions.granted()..settingsResult = false;
    final controller = buildController(permissions: permissions);
    addTearDown(controller.dispose);
    await flushAsync();

    await controller.openPermissionSettings();

    expect(controller.activeNotice, AppNotice.settingsOpenFailed);
  });

  test('選択変更で送信進行がリセットされる', () async {
    final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});
    final controller = buildController(connection: conn);
    addTearDown(controller.dispose);
    await flushAsync();

    controller.setSelectedMapPoints(const [
      MapPoint(x: 1, y: 1),
      MapPoint(x: 4, y: 1),
      MapPoint(x: 4, y: 3),
      MapPoint(x: 1, y: 3),
    ]);
    await controller.sendPressed();
    expect(controller.sendCompleted, isTrue);

    controller.setSelectedMapPoints(const [
      MapPoint(x: 2, y: 2),
      MapPoint(x: 5, y: 2),
      MapPoint(x: 5, y: 4),
      MapPoint(x: 2, y: 4),
    ]);
    expect(controller.sendCompleted, isFalse);
    expect(controller.sendButtonState, SendButtonState.ready);
  });

  test('選択状態は共有インスタンスが唯一の所有者である', () async {
    final controller = buildController();
    addTearDown(controller.dispose);
    await flushAsync();

    const points = [
      MapPoint(x: 2, y: 2),
      MapPoint(x: 5, y: 2),
      MapPoint(x: 5, y: 4),
      MapPoint(x: 2, y: 4),
    ];
    controller.setSelectedMapPoints(points);

    // ControllerとWidgetが同じインスタンスを見る。
    expect(controller.mapSelection.points, points);
    expect(controller.selectedMapPoints, points);

    // 描画中の途中状態も含めてクリアされる。
    controller.mapSelection.selectionStart = const Offset(1, 1);
    controller.clearSelection();
    expect(controller.mapSelection.points, isEmpty);
    expect(controller.mapSelection.selectionStart, isNull);
    expect(controller.selectedMapPoints, isEmpty);
  });

  test('初期状態で囲み促進ヒントが出る', () {
    final controller = buildController();
    addTearDown(controller.dispose);

    // 自動接続の非同期処理より前に評価：一時通知なし→ヒント表示。
    expect(controller.activeNotice, AppNotice.encloseRange);
  });

  test('描画中はヒントが隠れ終了で戻る', () async {
    final controller = buildController();
    addTearDown(controller.dispose);
    await flushAsync();
    controller.clearNotification();

    controller.setSelectionIdle(false);
    expect(controller.activeNotice, isNull);

    controller.setSelectionIdle(true);
    expect(controller.activeNotice, AppNotice.encloseRange);
  });

  test('選択確定後はヒントが出ない', () async {
    final controller = buildController();
    addTearDown(controller.dispose);
    await flushAsync();
    controller.clearNotification();

    controller.setSelectedMapPoints(const [
      MapPoint(x: 1, y: 1),
      MapPoint(x: 4, y: 1),
      MapPoint(x: 4, y: 3),
      MapPoint(x: 1, y: 3),
    ]);
    expect(controller.activeNotice, isNull);
  });

  test('一時通知がヒントより優先され消去後に復帰する', () async {
    final controller = buildController();
    addTearDown(controller.dispose);
    await flushAsync();
    controller.clearNotification();
    expect(controller.activeNotice, AppNotice.encloseRange);

    controller.notifyNotice(AppNotice.sendFailed);
    expect(controller.activeNotice, AppNotice.sendFailed);

    controller.clearNotification();
    expect(controller.activeNotice, AppNotice.encloseRange);
  });

  test('地図切替で選択範囲を破棄する', () async {
    final controller = buildController();
    addTearDown(controller.dispose);
    await flushAsync();

    controller.setSelectedMapPoints(const [
      MapPoint(x: 1, y: 1),
      MapPoint(x: 4, y: 1),
      MapPoint(x: 4, y: 3),
      MapPoint(x: 1, y: 3),
    ]);
    final otherMap = controller.allMaps.firstWhere(
      (map) => map.id != controller.activeMapConfig.id,
    );

    await controller.switchMap(otherMap);

    expect(controller.activeMapConfig, otherMap);
    expect(controller.selectedMapPoints, isEmpty);
    await MapConfigRepository.instance.setActiveMap(
      controller.allMaps
          .firstWhere((map) => map.name == BuiltinMaps.gakuseigenkan.name)
          .id!,
    );
  });

  test('範囲を囲ったあとに頂点数を変更すると範囲を保ったまま点数が変わる', () async {
    final controller = buildController();
    addTearDown(controller.dispose);
    await flushAsync();

    const rectangle = [
      MapPoint(x: 1, y: 1),
      MapPoint(x: 5, y: 1),
      MapPoint(x: 5, y: 4),
      MapPoint(x: 1, y: 4),
    ];
    controller.setSelectedMapPoints(rectangle);

    controller.setVertexCount(8);
    expect(controller.mapSelection.vertexCount, 8);
    expect(controller.selectedMapPoints, hasLength(8));
    expect(
      CleaningZoneMission(polygon: controller.selectedMapPoints).isValid,
      isTrue,
    );

    controller.setVertexCount(4);
    expect(controller.selectedMapPoints, rectangle);

    controller.setVertexCount(3);
    expect(controller.selectedMapPoints, hasLength(3));
    expect(
      CleaningZoneMission(polygon: controller.selectedMapPoints).isValid,
      isTrue,
    );
  });

  test('フリーハンドで囲ったあとにスライダーで頂点数を増減できる', () async {
    final controller = buildController();
    addTearDown(controller.dispose);
    await flushAsync();

    controller.mapSelection.updatePolygonFromPath(const [
      Offset(280, 100),
      Offset(497, 225),
      Offset(497, 475),
      Offset(280, 600),
      Offset(63, 475),
      Offset(63, 225),
    ], const Size(561, 775));
    controller.setSelectedMapPoints(controller.mapSelection.points);
    expect(controller.selectedMapPoints, hasLength(6));

    controller.setVertexCount(4);
    expect(controller.selectedMapPoints, hasLength(4));
    expect(
      CleaningZoneMission(polygon: controller.selectedMapPoints).isValid,
      isTrue,
    );

    controller.setVertexCount(10);
    expect(controller.selectedMapPoints, hasLength(10));
    expect(
      CleaningZoneMission(polygon: controller.selectedMapPoints).isValid,
      isTrue,
    );
  });

  test('rotateSelectionで選択範囲を回転し送信完了状態をリセットする', () async {
    final controller = buildController();
    addTearDown(controller.dispose);
    await flushAsync();

    controller.applyShapeTemplate(ShapeTemplate.rectangle);
    final before = List<MapPoint>.from(controller.selectedMapPoints);
    await controller.sendPressed();
    expect(controller.sendCompleted, isTrue);

    controller.rotateSelection(15);

    expect(controller.selectedMapPoints, isNot(before));
    expect(controller.sendCompleted, isFalse);
    expect(
      CleaningZoneMission(polygon: controller.selectedMapPoints).isValid,
      isTrue,
    );
  });
}
