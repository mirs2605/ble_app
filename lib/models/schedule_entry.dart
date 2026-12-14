import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'cleaning_zone.dart';

/// 同期で機体から取得した予約の状態。日時は機体の地方時で表示する。
class ScheduleReceipt {
  final int revision;
  final String mapRevision;
  final bool mapChanged;
  final String nextRun;
  final String lastResult;
  final List<int> days;

  const ScheduleReceipt(
    this.revision,
    this.mapRevision,
    this.mapChanged,
    this.nextRun,
    this.lastResult,
    this.days,
  );

  /// 予約本体と機体の現在の地図識別子を照合する。
  factory ScheduleReceipt.parse(Map<String, dynamic> item, String activeMap) {
    final days = item['upcoming_days'];
    final map = item['map_revision'];
    if (map is! String ||
        item['revision'] is! int ||
        item['next_run'] is! String ||
        item['last_result'] is! String ||
        days is! List ||
        days.any((d) => d is! int || d < 0 || d > 6)) {
      throw const FormatException('invalid schedule receipt');
    }
    return ScheduleReceipt(
      item['revision'],
      map,
      map != activeMap,
      item['next_run'],
      item['last_result'],
      List<int>.from(days),
    );
  }

  /// SQLite保存用。予約の内容比較と送信サイズ判定からは除外する。
  String encode() => jsonEncode([
    revision,
    mapRevision,
    mapChanged,
    nextRun,
    lastResult,
    days,
  ]);

  /// SQLiteに保存した機体の状態を復元する。
  factory ScheduleReceipt.decode(String value) {
    final row = jsonDecode(value) as List;
    return ScheduleReceipt(
      row[0],
      row[1],
      row[2],
      row[3],
      row[4],
      List<int>.from(row[5]),
    );
  }
}

/// 定時清掃の予定1件。スマホとロボットの DB が同じ形で持つ。
///
/// 「毎週 [weekdays] の [hour]:[minute] に [zone] を清掃する」という内容に、
/// 同期のための [id]・[revision]・[deleted] を足したもの。
/// 時刻の判定と開始はロボット側のスケジューラが担う。
///
/// 削除は行を消さず [deleted] を立てる（墓標）。そうしないと、
/// 相手側に残った古い行が次の同期で復活してしまう。
class ScheduleEntry {
  static const int maxIdLength = 64;
  static const int maxEntries = 32;
  static const int maxWireBytes = 500;

  final ScheduleReceipt? receipt;
  final String id;

  /// 編集のたびに 1 ずつ増える更新番号。同期では大きい方を採用する。
  final int revision;
  final bool deleted;
  final bool enabled;
  final int hour;
  final int minute;

  /// 実行する曜日。DateTime.monday(1)〜DateTime.sunday(7)。
  final Set<int> weekdays;

  /// 清掃範囲。頂点は開路（末尾=始点の重複なし）で保持する。
  final CleaningZoneMission zone;

  const ScheduleEntry({
    this.receipt,
    required this.id,
    required this.revision,
    this.deleted = false,
    this.enabled = true,
    required this.hour,
    required this.minute,
    required this.weekdays,
    required this.zone,
  });

  static const Set<int> everyDay = {1, 2, 3, 4, 5, 6, 7};

  static double _roundCoord(double v) =>
      v.isFinite ? (v * 1000).roundToDouble() / 1000 : v;

  /// 新しい予定を作る（更新番号 1）。
  /// BLE の 1 件 500 bytes 制限に収まるよう、座標は mm 精度（小数3桁）に丸める。
  factory ScheduleEntry.create({
    required String id,
    required int hour,
    required int minute,
    required Set<int> weekdays,
    required List<MapPoint> polygon,
    bool enabled = true,
  }) => ScheduleEntry(
    id: id,
    revision: 1,
    enabled: enabled,
    hour: hour,
    minute: minute,
    weekdays: Set.unmodifiable(weekdays),
    zone: CleaningZoneMission(
      polygon: [
        for (final p in openRing(polygon))
          MapPoint(x: _roundCoord(p.x), y: _roundCoord(p.y)),
      ],
    ),
  );

  /// 閉路表現（末尾が始点と一致）なら末尾を除いた開路にする。
  static List<MapPoint> openRing(List<MapPoint> polygon) {
    final points = List<MapPoint>.of(polygon);
    if (points.length > 1 && points.first == points.last) {
      points.removeLast();
    }
    return points;
  }

  String get timeText =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  /// 内容を変えずに更新番号だけ進めた写し。編集・削除はこれで作る。
  ScheduleEntry edited({bool? enabled, bool? deleted}) => ScheduleEntry(
    id: id,
    revision: revision + 1,
    receipt: receipt,
    deleted: deleted ?? this.deleted,
    enabled: enabled ?? this.enabled,
    hour: hour,
    minute: minute,
    weekdays: weekdays,
    zone: zone,
  );

  bool get isValid {
    if (id.isEmpty || id.length > maxIdLength || revision < 1) return false;
    if (deleted) return true;
    final hasDuplicateClosing =
        zone.polygon.length > 1 && zone.polygon.first == zone.polygon.last;
    if (hasDuplicateClosing) return false;
    final validFields =
        hour >= 0 &&
        hour <= 23 &&
        minute >= 0 &&
        minute <= 59 &&
        weekdays.isNotEmpty &&
        weekdays.every((d) => d >= DateTime.monday && d <= DateTime.sunday) &&
        zone.isValid;
    if (!validFields) return false;
    return utf8.encode(jsonEncode(toJson())).length < maxWireBytes;
  }

  /// 有線形式（ロボットとの契約）。ポリゴンは閉路で送る。
  /// 墓標（deleted: true）は時刻・曜日・ポリゴンを省略する。
  Map<String, dynamic> toJson() {
    if (deleted) {
      return {
        'id': id,
        'revision': revision,
        'deleted': true,
        'enabled': enabled,
      };
    }
    final days = weekdays.toList()..sort();
    return {
      'id': id,
      'revision': revision,
      'deleted': false,
      'enabled': enabled,
      'frame_id': zone.frameId,
      'time': timeText,
      'weekdays': days,
      'polygon': zone.toJson()['polygon'],
    };
  }

  /// ロボットから受け取った JSON を読む。不正なら [FormatException]。
  /// 削除済みの行は時刻・曜日・範囲が欠けていてもよい。
  factory ScheduleEntry.fromJson(
    Map<String, dynamic> json, {
    ScheduleReceipt? receipt,
  }) {
    final id = json['id'];
    final revision = json['revision'];
    if (id is! String || revision is! int) {
      throw const FormatException(
        'schedule requires string id and int revision',
      );
    }
    final rawDeleted = json['deleted'];
    if (rawDeleted != null && rawDeleted is! bool) {
      throw const FormatException('schedule deleted must be bool');
    }
    final rawEnabled = json['enabled'];
    if (rawEnabled != null && rawEnabled is! bool) {
      throw const FormatException('schedule enabled must be bool');
    }
    final deleted = rawDeleted == true;
    final enabled = rawEnabled != false;
    final entry = deleted
        ? ScheduleEntry(
            id: id,
            revision: revision,
            deleted: true,
            enabled: enabled,
            hour: 0,
            minute: 0,
            weekdays: const {},
            zone: const CleaningZoneMission(polygon: []),
          )
        : _fromLiveJson(id, revision, enabled, json, receipt);
    if (!entry.isValid) {
      throw FormatException('invalid schedule: $id');
    }
    return entry;
  }

  static ScheduleEntry _fromLiveJson(
    String id,
    int revision,
    bool enabled,
    Map<String, dynamic> json,
    ScheduleReceipt? receipt,
  ) {
    final time = json['time'];
    final match = time is String
        ? RegExp(r'^(\d{2}):(\d{2})$').firstMatch(time)
        : null;
    final days = json['weekdays'];
    final polygon = json['polygon'];
    final rawFrameId = json['frame_id'];
    if (rawFrameId != null && rawFrameId is! String) {
      throw const FormatException('schedule frame_id must be string');
    }
    if (match == null || days is! List || polygon is! List) {
      throw const FormatException('schedule requires time, weekdays, polygon');
    }
    final parsedDays = <int>{};
    var prevDay = 0;
    for (final d in days) {
      if (d is! int || d <= prevDay) {
        throw const FormatException(
          'schedule weekdays must be strictly ascending ints',
        );
      }
      prevDay = d;
      parsedDays.add(d);
    }
    final points = <MapPoint>[];
    for (final p in polygon) {
      if (p is! Map) {
        throw const FormatException('schedule polygon point must be object');
      }
      points.add(MapPoint.fromJson(Map<String, dynamic>.from(p)));
    }
    return ScheduleEntry(
      id: id,
      revision: revision,
      enabled: enabled,
      hour: int.parse(match.group(1)!),
      minute: int.parse(match.group(2)!),
      receipt: receipt,
      weekdays: Set.unmodifiable(parsedDays),
      zone: CleaningZoneMission(
        frameId: (rawFrameId as String?) ?? 'map',
        polygon: openRing(points),
      ),
    );
  }

  /// SQLite の 1 行へ。
  Map<String, Object?> toMap() => {
    'id': id,
    'revision': revision,
    'receipt': receipt?.encode(),
    'deleted': deleted ? 1 : 0,
    'enabled': enabled ? 1 : 0,
    'hour': hour,
    'minute': minute,
    'weekdays': (weekdays.toList()..sort()).join(','),
    'frame_id': zone.frameId,
    'polygon': jsonEncode([for (final p in zone.polygon) p.toJson()]),
  };

  factory ScheduleEntry.fromMap(Map<String, Object?> map) {
    final weekdays = (map['weekdays'] as String)
        .split(',')
        .where((s) => s.isNotEmpty)
        .map(int.parse);
    final polygon = (jsonDecode(map['polygon'] as String) as List).map(
      (p) => MapPoint.fromJson(Map<String, dynamic>.from(p as Map)),
    );
    return ScheduleEntry(
      receipt: map['receipt'] == null
          ? null
          : ScheduleReceipt.decode(map['receipt'] as String),
      id: map['id'] as String,
      revision: map['revision'] as int,
      deleted: map['deleted'] == 1,
      enabled: map['enabled'] == 1,
      hour: map['hour'] as int,
      minute: map['minute'] as int,
      weekdays: Set.unmodifiable(weekdays),
      zone: CleaningZoneMission(
        frameId: map['frame_id'] as String,
        polygon: polygon.toList(),
      ),
    );
  }

  /// 同期での内容比較。更新番号が同じ行が食い違っていないかを見る。
  /// 墓標（deleted: true）同士は id と revision が一致すれば同値とする。
  @override
  bool operator ==(Object other) {
    if (other is! ScheduleEntry) return false;
    if (other.id != id ||
        other.revision != revision ||
        other.deleted != deleted) {
      return false;
    }
    if (deleted) return true;
    return other.enabled == enabled &&
        other.hour == hour &&
        other.minute == minute &&
        setEquals(other.weekdays, weekdays) &&
        other.zone.frameId == zone.frameId &&
        listEquals(other.zone.polygon, zone.polygon);
  }

  @override
  int get hashCode => deleted
      ? Object.hash(id, revision, true)
      : Object.hash(
          id,
          revision,
          false,
          enabled,
          hour,
          minute,
          Object.hashAllUnordered(weekdays),
          zone.frameId,
          Object.hashAll(zone.polygon),
        );

  @override
  String toString() =>
      'ScheduleEntry($id r$revision ${deleted ? 'deleted' : timeText})';
}
