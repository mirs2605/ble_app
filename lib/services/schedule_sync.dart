import '../models/schedule_entry.dart';
import 'protocol/schedule_client.dart';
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
  final bool conflict;
  final int stored;
  final int pushed;

  const ScheduleSyncResult({
    required this.ok,
    this.conflict = false,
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

    final local = await repository.all();
    final byId = {for (final entry in local) entry.id: entry};
    if ({...byId.keys, ...remote.map((e) => e.id)}.length >
        ScheduleEntry.maxEntries) {
      return const ScheduleSyncResult(ok: false);
    }
    var conflict = false;
    final resolved = <String>{};
    for (final other in remote) {
      final mine = byId[other.id];
      if (mine == null || mine == other) continue;
      final base = mine.receipt?.revision ?? 0;
      // 同じ更新元から別端末も編集した場合、機体側を採用して通知する。
      if (mine.revision > base &&
          other.revision > base &&
          (mine.receipt != null ||
              other.receipt != null ||
              other.deleted ||
              mine.revision == other.revision)) {
        conflict = true;
        if (mine.revision > other.revision) {
          // 計画を立ててから再編集された行には触れず、次の同期で再判定する。
          final saved = await repository.editEntry(
            mine.id,
            (current) => current == mine ? other : null,
          );
          if (!saved) {
            return const ScheduleSyncResult(ok: false, conflict: true);
          }
          resolved.add(mine.id);
        }
      }
    }
    final plan = planScheduleSync(local, remote);
    final stored =
        resolved.length + await repository.saveAllIfNotOlder(plan.toStore);

    for (final other in remote) {
      final receipt = other.receipt;
      if (receipt != null && byId[other.id] == other) {
        await repository.remember(other.id, receipt);
      }
    }
    final feedback = connection is ScheduleConfirmation
        ? connection as ScheduleConfirmation
        : null;
    var pushed = 0;
    for (final planned in plan.toPush) {
      if (resolved.contains(planned.id)) continue;
      // 送信直前に最新行を読み直し、同期中の編集・削除前の古いスナップショットを送らない。
      final entry = await repository.get(planned.id) ?? planned;
      final current = remote.where((e) => e.id == entry.id).firstOrNull;
      if (current != null &&
          current.revision != (entry.receipt?.revision ?? 0) &&
          (current.receipt != null ||
              entry.receipt != null ||
              current.deleted)) {
        return ScheduleSyncResult(
          ok: false,
          conflict: true,
          stored: stored,
          pushed: pushed,
        );
      }
      if (!await connection.pushSchedule(entry)) {
        return ScheduleSyncResult(
          ok: false,
          conflict: conflict || (feedback?.conflict ?? false),
          stored: stored,
          pushed: pushed,
        );
      }
      final receipt = feedback?.confirmed;
      if (receipt != null) await repository.remember(entry.id, receipt);
      pushed++;
    }
    return ScheduleSyncResult(
      ok: true,
      conflict: conflict,
      stored: stored,
      pushed: pushed,
    );
  }
}
