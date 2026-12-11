import 'cleaning_zone.dart';

/// 定時清掃ミッション定義モデル。
///
/// 「毎週 [weekdays] の [hour]:[minute] に [zone] を清掃する」という予定を
/// ロボットへ預ける。時刻の判定と開始はロボット側のスケジューラが担い、
/// アプリを閉じていても、スマホが圏外でも動く。
class CleaningScheduleMission {
  static const String wireType = 'cleaning_schedule';

  final int hour;
  final int minute;

  /// 実行する曜日。DateTime.monday(1)〜DateTime.sunday(7)。
  final Set<int> weekdays;
  final CleaningZoneMission zone;

  const CleaningScheduleMission({
    required this.hour,
    required this.minute,
    required this.weekdays,
    required this.zone,
  });

  /// BLEの保存済み予約から時刻・曜日と範囲 [m] を復元する。
  factory CleaningScheduleMission.fromJson(Map<String, dynamic> json) {
    final time = (json['time'] as String).split(':');
    final mission = CleaningScheduleMission(
      hour: int.parse(time[0]),
      minute: int.parse(time[1]),
      weekdays: (json['weekdays'] as List).cast<int>().toSet(),
      zone: CleaningZoneMission(
        frameId: json['frame_id'] as String,
        polygon: (json['polygon'] as List)
            .map((point) => MapPoint.fromJson(point as Map<String, dynamic>))
            .toList(),
      ),
    );
    if (!mission.isValid) throw const FormatException('invalid schedule');
    return mission;
  }

  /// 毎日実行する曜日の集合。
  static const Set<int> everyDay = {1, 2, 3, 4, 5, 6, 7};

  String get timeText =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  Map<String, dynamic> toJson() {
    final days = weekdays.toList()..sort();
    return {
      'type': wireType,
      'frame_id': zone.frameId,
      'time': timeText,
      'weekdays': days,
      'polygon': zone.toJson()['polygon'],
    };
  }

  bool get isValid =>
      hour >= 0 &&
      hour <= 23 &&
      minute >= 0 &&
      minute <= 59 &&
      weekdays.isNotEmpty &&
      weekdays.every((d) => d >= DateTime.monday && d <= DateTime.sunday) &&
      zone.isValid;
}

/// ロボットに預けた定時清掃の予定を解除するミッション。
class CleaningScheduleCancel {
  static const String wireType = 'cleaning_schedule_cancel';

  const CleaningScheduleCancel();

  Map<String, dynamic> toJson() => {'type': wireType};
}

/// ロボットで確定した予約と更新番号。予約が空の場合も更新番号を保持する。
class CleaningScheduleState {
  final String status;
  final int revision;
  final String mapRevision;
  final String timezone;
  final String nextRun;

  /// 次回予定の地方日付から数えた、機体確定の実行日 [日]。
  final List<int> upcomingDays;
  final String lastResult;
  final String? reservedMapRevision;
  final CleaningScheduleMission? schedule;

  const CleaningScheduleState({
    required this.status,
    required this.revision,
    required this.mapRevision,
    required this.timezone,
    this.nextRun = '',
    this.upcomingDays = const [],
    this.lastResult = '',
    this.reservedMapRevision,
    this.schedule,
  });

  factory CleaningScheduleState.fromJson(Map<String, dynamic> json) {
    final data = json['schedule'] as Map<String, dynamic>?;
    return CleaningScheduleState(
      status: json['status'] as String,
      revision: json['revision'] as int,
      mapRevision: json['map_revision'] as String,
      timezone: json['timezone'] as String,
      nextRun: json['next_run'] as String,
      upcomingDays: (json['upcoming_days'] as List? ?? const [])
          .whereType<int>()
          .where((day) => day >= 0 && day < DateTime.daysPerWeek)
          .toList(),
      lastResult: json['last_result'] as String,
      reservedMapRevision: data?['map_revision'] as String?,
      schedule: data == null ? null : CleaningScheduleMission.fromJson(data),
    );
  }

  Map<String, dynamic> toJson() => {
    'status': status,
    'revision': revision,
    'map_revision': mapRevision,
    'timezone': timezone,
    'next_run': nextRun,
    'upcoming_days': upcomingDays,
    'last_result': lastResult,
    'schedule': schedule == null
        ? null
        : {...schedule!.toJson(), 'map_revision': reservedMapRevision},
  };
}

/// 一覧を取得した機体と表示時刻。キャッシュから復元した一覧は編集に使わない。
class ScheduleView {
  final String deviceId;
  final DateTime syncedAt;
  final CleaningScheduleState state;
  final bool isLive;

  const ScheduleView({
    required this.deviceId,
    required this.syncedAt,
    required this.state,
    required this.isLive,
  });

  ScheduleView get cached => ScheduleView(
    deviceId: deviceId,
    syncedAt: syncedAt,
    state: state,
    isLive: false,
  );
}
