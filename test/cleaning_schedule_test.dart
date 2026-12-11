import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mirs_ble_app/models/app_notice.dart';
import 'package:mirs_ble_app/models/cleaning_schedule.dart';
import 'package:mirs_ble_app/models/cleaning_zone.dart';
import 'package:mirs_ble_app/services/ble_service.dart';
import 'package:mirs_ble_app/services/map_config_repository.dart';
import 'package:mirs_ble_app/widgets/schedule_dialog.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'ble_home_controller_test.dart'
    show FakeBleConnection, buildController, flushAsync;
import 'ble_service_test.dart' show FakeBleAdapter;

const _quad = [
  MapPoint(x: 1, y: 1),
  MapPoint(x: 4, y: 1),
  MapPoint(x: 4, y: 3),
  MapPoint(x: 1, y: 3),
];

CleaningScheduleMission _schedule({
  int hour = 9,
  int minute = 30,
  Set<int> weekdays = const {5, 1, 3},
  List<MapPoint> polygon = _quad,
}) => CleaningScheduleMission(
  hour: hour,
  minute: minute,
  weekdays: weekdays,
  zone: CleaningZoneMission(polygon: polygon),
);

const _state = CleaningScheduleState(
  status: 'ok',
  revision: 2,
  mapRevision: 'test-map',
  timezone: 'Asia/Tokyo',
);
final _view = ScheduleView(
  deviceId: 'robot',
  syncedAt: DateTime(2026),
  state: _state,
  isLive: true,
);

class _ScheduleAdapter extends FakeBleAdapter {
  Map<String, dynamic>? request;
  List<int> _payload = [];
  bool pending = true;
  bool corruptRequestId = false;

  @override
  Future<void> writeChunks(List<List<int>> chunks) async {
    await super.writeChunks(chunks);
    expect(chunks.every((chunk) => chunk.length <= 20), isTrue);
    final text = utf8.decode(chunks.expand((chunk) => chunk).toList());
    if (text.startsWith('!\n')) {
      request = jsonDecode(text.substring(2)) as Map<String, dynamic>;
      _payload = utf8.encode(
        '${jsonEncode({..._state.toJson(), 'request_id': corruptRequestId ? 'other' : request!['request_id']})}\n',
      );
      return;
    }
    if (pending) {
      pending = false;
      response = ascii.encode('WAIT');
      return;
    }
    final offset = int.parse(text.trim().split(':').last, radix: 16);
    response = [
      0x50,
      offset >> 8,
      offset & 0xff,
      ..._payload.skip(offset).take(18),
    ];
  }
}

void main() {
  setUpAll(() async {
    sqfliteFfiInit();
    await MapConfigRepository.init(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
  });

  Future<void> openTimeline(WidgetTester tester, ScheduleView view) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showScheduleTimeline(
              context,
              load: () async => view,
              mapName: 'テスト地図',
              canReplaceZone: true,
            ),
            child: const Text('予定を開く'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('予定を開く'));
    await tester.pumpAndSettle();
  }

  ScheduleView timelineView({required List<int> days, bool live = true}) =>
      ScheduleView(
        deviceId: 'robot',
        syncedAt: DateTime(2026, 12, 30),
        isLive: live,
        state: CleaningScheduleState(
          status: 'ok',
          revision: 3,
          mapRevision: 'test-map',
          reservedMapRevision: 'test-map',
          timezone: 'Asia/Tokyo',
          nextRun: '2026-12-31T00:30:00+09:00',
          upcomingDays: days,
          schedule: _schedule(hour: 0, weekdays: {4, 6}),
        ),
      );

  testWidgets('機体の地方日付で年をまたぐ予定を表示し、編集を開く', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final view = timelineView(days: [0, 2]);
    final restored = CleaningScheduleState.fromJson(view.state.toJson());
    expect(restored.upcomingDays, [0, 2]);

    await openTimeline(tester, view);
    expect(find.text('12/31'), findsOneWidget);
    expect(find.text('1/2'), findsOneWidget);
    expect(find.text('00:30'), findsNWidgets(2));
    expect(find.text('次回'), findsOneWidget);

    await tester.tap(find.byKey(const Key('schedule-edit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('schedule-cancel')), findsOneWidget);
    expect(find.text('変更を保存'), findsOneWidget);
  });

  testWidgets('一覧を含まない旧形式のキャッシュは読み取り専用で次回を表示する', (tester) async {
    final view = timelineView(days: [], live: false);
    final oldJson = view.state.toJson()..remove('upcoming_days');
    final cached = ScheduleView(
      deviceId: view.deviceId,
      syncedAt: view.syncedAt,
      state: CleaningScheduleState.fromJson(oldJson),
      isLive: false,
    );

    await openTimeline(tester, cached);
    expect(find.text('最終同期時点の予定'), findsOneWidget);
    expect(find.text('12/31'), findsOneWidget);
    expect(find.text('00:30'), findsOneWidget);
    expect(find.byKey(const Key('schedule-edit')), findsNothing);
  });

  group('CleaningScheduleMission', () {
    test('JSONは時刻のゼロ埋め・曜日の昇順・閉路のポリゴンを持つ', () {
      final json = _schedule(hour: 6, minute: 5).toJson();

      expect(json['type'], 'cleaning_schedule');
      expect(json['frame_id'], 'map');
      expect(json['time'], '06:05');
      expect(json['weekdays'], [1, 3, 5]);
      final polygon = json['polygon'] as List;
      expect(polygon.length, 5);
      expect(polygon.first, polygon.last);
    });

    test('時刻・曜日・範囲の検証', () {
      expect(_schedule().isValid, isTrue);
      expect(_schedule(hour: 24).isValid, isFalse);
      expect(_schedule(minute: 60).isValid, isFalse);
      expect(_schedule(hour: -1).isValid, isFalse);
      expect(_schedule(weekdays: const {}).isValid, isFalse);
      expect(_schedule(weekdays: const {0}).isValid, isFalse);
      expect(_schedule(weekdays: const {8}).isValid, isFalse);
      expect(_schedule(polygon: const [MapPoint(x: 0, y: 0)]).isValid, isFalse);
    });

    test('解除ミッションはtypeのみ', () {
      expect(const CleaningScheduleCancel().toJson(), {
        'type': 'cleaning_schedule_cancel',
      });
    });
  });

  group('BleService', () {
    test('小さいMTUで保存要求と分割応答を処理する', () async {
      final adapter = _ScheduleAdapter();
      final service = BleService(
        onLog: (_) {},
        onStatusChanged: (_) {},
        adapter: adapter,
      );
      addTearDown(service.dispose);

      await service.scanAndConnect();
      final result = await service.sendCleaningSchedule(
        _schedule(),
        expected: _state,
      );

      expect(result?.status, 'ok');
      expect(adapter.request?['type'], 'cleaning_schedule');
      expect(adapter.request?['revision'], 2);
      expect(adapter.request?['time'], '09:30');
    });

    test('不正な予定は書き込まない', () async {
      final adapter = _ScheduleAdapter();
      final service = BleService(
        onLog: (_) {},
        onStatusChanged: (_) {},
        adapter: adapter,
      );
      addTearDown(service.dispose);

      await service.scanAndConnect();
      final result = await service.sendCleaningSchedule(
        _schedule(weekdays: const {}),
        expected: _state,
      );

      expect(result, isNull);
      expect(adapter.writeCalls, 0);
    });

    test('削除要求に表示時の更新番号を付ける', () async {
      final adapter = _ScheduleAdapter();
      final service = BleService(
        onLog: (_) {},
        onStatusChanged: (_) {},
        adapter: adapter,
      );
      addTearDown(service.dispose);

      await service.scanAndConnect();
      final result = await service.cancelCleaningSchedule(2);

      expect(result?.revision, 2);
      expect(adapter.request?['type'], 'cleaning_schedule_cancel');
      expect(adapter.request?['revision'], 2);
    });

    test('別の要求に対する応答を受理しない', () async {
      final adapter = _ScheduleAdapter()..corruptRequestId = true;
      final service = BleService(
        onLog: (_) {},
        onStatusChanged: (_) {},
        adapter: adapter,
      );
      addTearDown(service.dispose);

      await service.scanAndConnect();
      expect(await service.getCleaningSchedule(), isNull);
    });
  });

  group('BleHomeController', () {
    test('範囲未選択の予約は送信せず通知する', () async {
      final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});
      final controller = buildController(connection: conn);
      addTearDown(controller.dispose);
      await flushAsync();
      conn.emit(BleStatus.connected);
      conn.deviceId = _view.deviceId;
      conn.scheduleState = _state;

      await controller.sendSchedule(
        hour: 9,
        minute: 0,
        weekdays: {1},
        expected: _view,
        replaceZone: true,
      );

      expect(conn.schedules, isEmpty);
      expect(controller.activeNotice, AppNotice.specifyRange);
    });

    test('曜日が空の予約は送信せず通知する', () async {
      final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});
      final controller = buildController(connection: conn);
      addTearDown(controller.dispose);
      await flushAsync();
      conn.emit(BleStatus.connected);
      conn.deviceId = _view.deviceId;
      conn.scheduleState = _state;
      controller.setSelectedMapPoints(_quad);

      await controller.sendSchedule(
        hour: 9,
        minute: 0,
        weekdays: {},
        expected: _view,
        replaceZone: true,
      );

      expect(conn.schedules, isEmpty);
      expect(controller.activeNotice, AppNotice.invalidSchedule);
    });

    test('予約成功で選択範囲が予定として送られ通知される', () async {
      final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});
      final controller = buildController(connection: conn);
      addTearDown(controller.dispose);
      await flushAsync();
      conn.emit(BleStatus.connected);
      conn.deviceId = _view.deviceId;
      conn.scheduleState = _state;
      controller.setSelectedMapPoints(_quad);

      await controller.sendSchedule(
        hour: 7,
        minute: 15,
        weekdays: {2, 4},
        expected: _view,
        replaceZone: true,
      );

      expect(conn.schedules, hasLength(1));
      expect(conn.schedules.single.timeText, '07:15');
      expect(conn.schedules.single.weekdays, {2, 4});
      expect(conn.schedules.single.zone.polygon, _quad);
      expect(controller.activeNotice, AppNotice.scheduleDone);
    });

    test('予約の送信失敗は失敗通知', () async {
      final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {})
        ..sendResult = false;
      final controller = buildController(connection: conn);
      addTearDown(controller.dispose);
      await flushAsync();
      conn.emit(BleStatus.connected);
      conn.deviceId = _view.deviceId;
      conn.scheduleState = _state;
      controller.setSelectedMapPoints(_quad);

      await controller.sendSchedule(
        hour: 7,
        minute: 15,
        weekdays: {2},
        expected: _view,
        replaceZone: true,
      );

      expect(controller.activeNotice, AppNotice.sendFailed);
    });

    test('解除で通知され、範囲の送信済み状態に予約可否は左右されない', () async {
      final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});
      final controller = buildController(connection: conn);
      addTearDown(controller.dispose);
      await flushAsync();
      conn.emit(BleStatus.connected);
      conn.deviceId = _view.deviceId;
      conn.scheduleState = _state;
      conn.emit(BleStatus.connected);
      controller.setSelectedMapPoints(_quad);
      expect(controller.canSendSelectedMap, isTrue);
      await controller.sendPressed();
      expect(controller.canSendSelectedMap, isFalse);

      expect(controller.hasValidScheduleSelection, isTrue);
      await controller.cancelSchedule(_view);

      expect(conn.cancelScheduleCalls, 1);
      expect(controller.activeNotice, AppNotice.scheduleCanceled);
    });
  });
}
