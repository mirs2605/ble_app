import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:mirs_ble_app/controllers/schedule_coordinator.dart';
import 'package:mirs_ble_app/models/app_notice.dart';
import 'package:mirs_ble_app/models/cleaning_zone.dart';
import 'package:mirs_ble_app/models/schedule_entry.dart';
import 'package:mirs_ble_app/services/ble_connection.dart';
import 'package:mirs_ble_app/services/schedule_repository.dart';

import 'ble_home_controller_test.dart' show FakeBleConnection, flushAsync;

const _quad = [
  MapPoint(x: 1, y: 1),
  MapPoint(x: 4, y: 1),
  MapPoint(x: 4, y: 3),
  MapPoint(x: 1, y: 3),
];

ScheduleEntry _entry(
  String id, {
  int revision = 1,
  int hour = 9,
  int minute = 30,
}) => ScheduleEntry(
  id: id,
  revision: revision,
  hour: hour,
  minute: minute,
  weekdays: const {1, 3, 5},
  zone: const CleaningZoneMission(polygon: _quad),
);

Future<ScheduleRepository> _openRepo() => ScheduleRepository.open(
  factory: databaseFactoryFfi,
  path: inMemoryDatabasePath,
  singleInstance: false,
);

void main() {
  setUpAll(() {
    sqfliteFfiInit();
  });

  group('ScheduleCoordinator', () {
    test('DBから初期読み込みし、createDialogHost経由で操作できる', () async {
      final repo = await _openRepo();
      addTearDown(repo.close);
      await repo.save(_entry('saved', hour: 8));

      final logs = <String>[];
      final notices = <AppNotice>[];
      final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});

      final coordinator = ScheduleCoordinator(
        repository: repo,
        connection: conn,
        selectedPolygon: () => _quad,
        isConnected: () => true,
        onLog: logs.add,
        onNotice: notices.add,
      );
      addTearDown(coordinator.dispose);

      await flushAsync();

      expect(coordinator.schedules.length, 1);
      expect(coordinator.schedules.first.id, 'saved');

      final host = coordinator.createDialogHost();
      expect(host.canAdd(), isTrue);
      expect(host.canSync(), isTrue);
      expect(host.entries().map((e) => e.id), ['saved']);

      // トグル
      await host.onToggle('saved', false);
      expect(coordinator.schedules.first.enabled, isFalse);

      // 削除（墓標化）
      await host.onDelete('saved');
      expect(coordinator.schedules, isEmpty);
      final stored = await repo.get('saved');
      expect(stored!.deleted, isTrue);

      // 追加
      await host.onAdd(10, 15, {1, 2});
      expect(coordinator.schedules.length, 1);
      expect(coordinator.schedules.first.timeText, '10:15');
      expect(notices, contains(AppNotice.scheduleSynced));
    });

    test('接続確立時に自動同期がトリガーされる', () async {
      final repo = await _openRepo();
      addTearDown(repo.close);

      final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {})
        ..remoteSchedules = [_entry('remote', hour: 12)];

      var connected = false;
      final coordinator = ScheduleCoordinator(
        repository: repo,
        connection: conn,
        selectedPolygon: () => _quad,
        isConnected: () => connected,
        onLog: (_) {},
        onNotice: (_) {},
      );
      addTearDown(coordinator.dispose);
      await flushAsync();

      expect(coordinator.schedules, isEmpty);

      connected = true;
      coordinator.onLinkEstablished();
      await flushAsync();

      expect(coordinator.schedules.map((e) => e.id), ['remote']);
    });

    test('同期中のユーザー編集は古いリモート版に上書きされず、完了後に再同期でpushされる', () async {
      final repo = await _openRepo();
      addTearDown(repo.close);
      await repo.save(_entry('x', revision: 1));

      final pullGate = Completer<void>();
      var pullCalls = 0;
      final pushed = <ScheduleEntry>[];
      final conn = _GatedScheduleTransport(
        onPull: () async {
          pullCalls++;
          if (pullCalls == 1) {
            await pullGate.future;
          }
          return [_entry('x', revision: 2)];
        },
        onPush: (entry) async {
          pushed.add(entry);
          return true;
        },
      );

      final coordinator = ScheduleCoordinator(
        repository: repo,
        connection: conn,
        selectedPolygon: () => _quad,
        isConnected: () => true,
        onLog: (_) {},
        onNotice: (_) {},
      );
      addTearDown(coordinator.dispose);
      await flushAsync();

      final syncing = coordinator.syncSchedules();
      await flushAsync();

      // 同期中にユーザーが2回編集して revision=3（削除）まで進める。
      await coordinator.setScheduleEnabled('x', false);
      await coordinator.deleteSchedule('x');
      expect((await repo.get('x'))!.revision, 3);
      expect((await repo.get('x'))!.deleted, isTrue);

      pullGate.complete();
      await syncing;
      await flushAsync();

      // 古いリモート版(r2)で上書きされず、r3の削除がロボットへpushされていること。
      final stored = await repo.get('x');
      expect(stored!.revision, 3);
      expect(stored.deleted, isTrue);
      expect(pushed.any((e) => e.id == 'x' && e.revision == 3 && e.deleted), isTrue);
    });

    test('墓標を含めて32件に達すると追加できなくなる', () async {
      final repo = await _openRepo();
      addTearDown(repo.close);
      await repo.saveAll([
        for (var i = 0; i < 32; i++)
          ScheduleEntry(
            id: 'tomb-$i',
            revision: 2,
            deleted: true,
            hour: 9,
            minute: 0,
            weekdays: const {1},
            zone: const CleaningZoneMission(polygon: _quad),
          ),
      ]);
      final conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});
      final coordinator = ScheduleCoordinator(
        repository: repo,
        connection: conn,
        selectedPolygon: () => _quad,
        isConnected: () => false,
        onLog: (_) {},
        onNotice: (_) {},
      );
      addTearDown(coordinator.dispose);
      await flushAsync();

      expect(coordinator.canAdd, isFalse);
      await coordinator.addSchedule(hour: 10, minute: 0, weekdays: {1});
      expect(await repo.all(), hasLength(32));
    });
  });
}

class _GatedScheduleTransport implements ScheduleTransport {
  _GatedScheduleTransport({required this.onPull, required this.onPush});

  final Future<List<ScheduleEntry>?> Function() onPull;
  final Future<bool> Function(ScheduleEntry entry) onPush;

  @override
  Future<List<ScheduleEntry>?> pullSchedules() => onPull();

  @override
  Future<bool> pushSchedule(ScheduleEntry entry) => onPush(entry);
}
