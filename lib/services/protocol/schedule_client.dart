import 'dart:math';

import '../../models/schedule_entry.dart';
import '../ble_request_channel.dart';
import 'json_reply.dart';

/// ロボットとの予定のやり取りの窓口。
abstract class ScheduleTransport {
  /// ロボットが持つ予定を全件（削除済みを含む）取得する。失敗は null。
  Future<List<ScheduleEntry>?> pullSchedules();

  /// 予定1件（削除済みを含む）をロボットへ送る。
  Future<bool> pushSchedule(ScheduleEntry entry);
}

/// 機体が直近の書き込みに返した確定情報と競合状態。
abstract interface class ScheduleConfirmation {
  ScheduleReceipt? get confirmed;
  bool get conflict;
}

/// 予定の取得・反映の手順（`schedule_pull` / `schedule_upsert`）だけを担う。
/// 契約は docs/schedule-contract.md。
class ScheduleClient implements ScheduleTransport, ScheduleConfirmation {
  ScheduleClient({
    required this._channel,
    required void Function(String message) onLog,
  }) : _log = onLog;

  final BleRequestChannel _channel;
  final void Function(String message) _log;

  final _random = Random.secure();
  String _activeMap = '';
  @override
  ScheduleReceipt? confirmed;
  @override
  bool conflict = false;

  Future<BleReply> _request(Map<String, dynamic> body) {
    final id = List.generate(
      8,
      (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return _channel.request(
      {...body, 'request_id': id},
      label: '定時清掃',
      quiet: true,
      pageId: id,
    );
  }

  @override
  Future<bool> pushSchedule(ScheduleEntry entry) async {
    confirmed = null;
    conflict = false;
    if (!entry.isValid) return false;
    final reply = await _request({
      'type': 'schedule_upsert',
      ...entry.toJson(),
      'expected_revision': entry.receipt?.revision ?? 0,
      if (!entry.deleted)
        'map_revision': entry.receipt?.mapRevision ?? _activeMap,
    });
    if (!reply.received) return false;
    if (BleResponse.isAccepted(reply.bytes)) return true;
    final data = decodeJsonObject(reply.bytes);
    conflict = data?['status'] == 'conflict';
    final item = data?['item'];
    if (data?['status'] != 'ok' ||
        item is! Map<String, dynamic> ||
        item['id'] != entry.id ||
        item['revision'] != entry.revision ||
        item['deleted'] != entry.deleted ||
        data?['map_revision'] is! String) {
      _log('予約の反映を確認できませんでした。');
      return false;
    }
    if (!entry.deleted) {
      try {
        confirmed = ScheduleReceipt.parse(item, data!['map_revision']);
      } on FormatException {
        return false;
      }
    }
    return true;
  }

  /// 予定を1件ずつ取得する。要求（`schedule_pull`）を書き込み、
  /// Response Characteristic に置かれた1件分の JSON を読む。
  @override
  Future<List<ScheduleEntry>?> pullSchedules() async {
    _activeMap = '';
    final entries = <ScheduleEntry>[];
    int? expectedCount;
    var count = 1;
    for (var index = 0; index < count; index++) {
      final reply = await _request({'type': 'schedule_pull', 'index': index});
      final page = reply.received ? decodeJsonObject(reply.bytes) : null;
      if (page == null) {
        if (reply.received) {
          _log('❌ ロボット側で予定の取得が拒否されました: ${describeResponse(reply.bytes)}');
        }
        _log('❌ 予定を取得できませんでした。');
        return null;
      }
      if (page.containsKey('status') && page['status'] != 'ok') return null;
      final active = page['map_revision'] ?? '';
      if (active is! String || (index > 0 && active != _activeMap)) return null;
      _activeMap = active;
      final total = page['count'];
      final pageIndex = page['index'];
      if (total is! int || total < 0 || total > ScheduleEntry.maxEntries) {
        _log('❌ 予定の件数が不正です。');
        return null;
      }
      if (pageIndex is! int || pageIndex != index) {
        _log('❌ 予定の応答インデックスが一致しません (要求 $index / 応答 $pageIndex)。');
        return null;
      }
      if (expectedCount == null) {
        expectedCount = total;
        count = total;
      } else if (total != expectedCount) {
        _log('❌ 取得中に予定件数が変化しました ($expectedCount → $total)。');
        return null;
      }
      if (count == 0) break;
      final item = page['item'];
      if (item is! Map) {
        _log('❌ 予定データ($index件目)が欠落しています。');
        return null;
      }
      try {
        final row = Map<String, dynamic>.from(item);
        final receipt = row.containsKey('map_revision')
            ? ScheduleReceipt.parse(row, _activeMap)
            : null;
        final entry = ScheduleEntry.fromJson(row, receipt: receipt);
        if (entries.any((e) => e.id == entry.id)) return null;
        entries.add(entry);
      } on FormatException catch (e) {
        if (page.containsKey('status')) return null;
        _log('⚠️ 不正な予定を読み飛ばしました: ${e.message}');
      }
    }
    return entries;
  }
}
