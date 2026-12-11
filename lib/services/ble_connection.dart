import '../models/cleaning_schedule.dart';
import '../models/cleaning_zone.dart';

/// BLE接続の状態
enum BleStatus {
  idle,
  scanning,
  connecting,
  connected,
  sending,
  disconnected,
  error,
}

/// BLE接続の抽象。Controllerはこの型だけに依存し、実体は外から注入する。
/// 単体テストではFakeを差し替え、実機なしでControllerを検証できる。
abstract class BleConnection {
  BleStatus get status;

  void startAutoConnect();

  void stopAutoConnect();

  Future<void> scanAndConnect();

  Future<bool> sendCleaningZone(CleaningZoneMission zone);

  /// 接続中の機体のキャッシュキー。未接続ではnull。
  String? get scheduleDeviceId;

  /// 機体の予約を取得する。同期できない場合はnull。
  Future<CleaningScheduleState?> getCleaningSchedule();

  /// 表示時の更新番号と地図を条件に予約を保存する。
  Future<CleaningScheduleState?> sendCleaningSchedule(
    CleaningScheduleMission schedule, {
    required CleaningScheduleState expected,
  });

  /// 表示時の更新番号と一致した場合に予約を削除する。
  Future<CleaningScheduleState?> cancelCleaningSchedule(int revision);

  Future<void> dispose();
}

/// [BleConnection] の生成関数。コールバックをController側から渡すための型。
typedef BleConnectionFactory = BleConnection Function({
  required void Function(String message) onLog,
  required void Function(BleStatus status) onStatusChanged,
});
