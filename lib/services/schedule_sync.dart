import '../models/schedule_entry.dart';
import 'ble_connection.dart';
import 'schedule_repository.dart';

/// 同期で何をするかの計画。
class ScheduleSyncPlan {
  /// スマホのDBへ保存する行（ロボットの方が新しい／スマホに無い）。
  final List<ScheduleEntry> toStore;

  /// ロボットへ送る行（スマホの方が新しい／ロボットに無い）。
  final List<ScheduleEntry> toPush;

  const ScheduleSyncPlan({required this.toStore, required this.toPush});
}

/// 予定ごとの更新番号（revision）を比べて、採用する側を決める純粋関数。
///
/// - 片方にしか無い行: 無い側へ渡す。
/// - 両方にある行: 更新番号が大きい方を採用する。
/// - 更新番号が同じで内容が違う行（別のスマホが同時に編集した等）:
///   ロボットを正とし、スマホの行を置き換える。
/// 時計の差に左右されないよう、時刻は使わない。
Map<String, ScheduleEntry> _indexByHighestRevision(
  Iterable<ScheduleEntry> entries,
) {
  final map = <String, ScheduleEntry>{};
  for (final e in entries) {
    final prev = map[e.id];
    if (prev == null || e.revision > prev.revision) {
      map[e.id] = e;
    }
  }
  return map;
}

ScheduleSyncPlan planScheduleSync(
  List<ScheduleEntry> local,
  List<ScheduleEntry> remote,
) {
  final localById = _indexByHighestRevision(local);
  final remoteById = _indexByHighestRevision(remote);
  final toStore = <ScheduleEntry>[];
  final toPush = <ScheduleEntry>[];

  for (final r in remoteById.values) {
    final l = localById[r.id];
    if (l == null || r.revision > l.revision) {
      toStore.add(r);
    } else if (r.revision == l.revision && r != l) {
      toStore.add(r);
    } else if (l.revision > r.revision) {
      toPush.add(l);
    }
  }
  for (final l in localById.values) {
    if (!remoteById.containsKey(l.id)) toPush.add(l);
  }
  return ScheduleSyncPlan(toStore: toStore, toPush: toPush);
}

class ScheduleSyncResult {
  final bool ok;
  final int stored;
  final int pushed;

  const ScheduleSyncResult({
    required this.ok,
    this.stored = 0,
    this.pushed = 0,
  });
}

/// スマホのDBとロボットのDBを突き合わせる。
///
/// 手順: ロボットの全件を取得 → 計画を立てる → スマホのDBを更新 →
/// ロボットへ新しい行を送る。途中で失敗しても、スマホ側の更新は保たれ、
/// 次回の同期で続きから揃う（同じ計画になる）。
class ScheduleSyncService {
  ScheduleSyncService({required this.repository, required this.connection});

  final ScheduleRepository repository;
  final ScheduleTransport connection;

  Future<ScheduleSyncResult> sync() async {
    final remote = await connection.pullSchedules();
    if (remote == null) return const ScheduleSyncResult(ok: false);

    final plan = planScheduleSync(await repository.all(), remote);
    final stored = await repository.saveAllIfNotOlder(plan.toStore);

    var pushed = 0;
    for (final planned in plan.toPush) {
      // 送信直前に最新行を読み直し、同期中の編集・削除前の古いスナップショットを送らない。
      final entry = await repository.get(planned.id) ?? planned;
      if (!await connection.pushSchedule(entry)) {
        return ScheduleSyncResult(
          ok: false,
          stored: stored,
          pushed: pushed,
        );
      }
      pushed++;
    }
    return ScheduleSyncResult(
      ok: true,
      stored: stored,
      pushed: pushed,
    );
  }
}
