import 'package:flutter/material.dart';

import '../models/app_notice.dart';
import '../services/ble_connection.dart';

/// 画面に表示する日本語文言の集約ポイント。
/// ControllerやWidgetに文字列リテラルを散らばらせないための疎結合層。
/// 文言を変えたい・多言語化したい場合はこのファイルだけを編集する。
abstract final class AppStrings {
  // --- 通知バー ---
  static const specifyRange = '範囲を指定してください';
  static const invalidRange = '清掃範囲が不正です';
  static const sendDone = '送信完了';
  static const sendFailed = '送信に失敗しました';
  static const invalidSchedule = '定時清掃の設定が不正です';
  static const scheduleDone = '定時清掃を予約しました';
  static const scheduleConflict = '機体側で予約が更新されました。最新の予約を確認してください';
  static const scheduleCanceled = '定時清掃を解除しました';
  static const autoConnectStarted = 'BLE 自動接続を開始';
  static const permissionMissing = 'パーミッション不足';
  static const settingsOpenFailed = 'アプリ設定を開けませんでした';
  static const encloseRange = '範囲を囲ってください';

  // --- ログ（Controller経由） ---
  static const autoConnectGuide = '📡 BLE サーバーに近づくと自動で接続します';
  static String permissionMissingDetails(List<String> deniedNames) =>
      '❌ パーミッション不足: ${deniedNames.join(', ')}';

  // --- 送信ボタン ---
  static const sending = '送信中';
  static const sent = '送信完了';
  static const sendTooltip = '送信';
  static const clearTooltip = '範囲を削除';
  static const scheduleTooltip = '清掃予約を表示';
  static const scheduleTitle = '定時清掃';
  static const schedulePageTitle = '清掃予約';
  static const scheduleUpcoming = '今後の予定';
  static const scheduleCachedUpcoming = '最終同期時点の予定';
  static const scheduleLoadFailed = '機体の予約を取得できません。接続と予約機能の設定を確認してください';
  static const scheduleEmpty = '登録済みの予約はありません';
  static const scheduleNoUpcoming = '次回の予定を取得できません';
  static const scheduleNext = '次回';
  static const scheduleCreate = '予約を作成';
  static const scheduleEdit = '予約を編集';
  static String scheduleLastSync(String date, String time) =>
      '最終同期 $date $time';
  static String scheduleLastResult(String result) => '前回の受付結果 $result';
  static const scheduleHelp = 'ロボットが決まった時刻に、囲んだ範囲の清掃を始めます。予定はロボットに保存されます。';
  static const scheduleTimeLabel = '開始時刻';
  static const scheduleWeekdaysLabel = '曜日';
  static const scheduleReserve = '予約';
  static const scheduleCancelAction = '予約を解除';
  static const weekdayLabels = ['月', '火', '水', '木', '金', '土', '日'];
  static const mapsTitle = '地図管理';
  static const addMap = 'スマホから地図を追加';
  static const mapDetailsTitle = '地図情報';
  static const mapName = '地図名';
  static const mapResolution = '解像度 (m/px)';
  static const mapResolutionHelp = '地図画像の対応する map.yaml の値';
  static const mapOriginX = '原点 X (m)';
  static const mapOriginY = '原点 Y (m)';
  static const requiredField = '入力してください';
  static const positiveNumberRequired = '0より大きい数値を入力してください';
  static const numberRequired = '有効な数値を入力してください';
  static const cancel = 'キャンセル';
  static const delete = '削除';
  static const close = '閉じる';
  static const deleteMapTitle = '地図を削除';
  static const detectedMapDimensionsLabel = '画像サイズ:';
  static const mapOperationFailedLabel = '地図を変更できませんでした:';

  static String detectedMapDimensions(int width, int height) =>
      '$detectedMapDimensionsLabel $width × $height px';
  static String deleteMapConfirm(String name) => '「$name」を削除しますか？';
  static String mapOperationFailed(String message) =>
      '$mapOperationFailedLabel $message';

  // --- Bluetoothステータス ---
  static const showBluetoothStatus = 'Bluetoothステータスを表示';

  // --- タブ見出し ---
  static const cleaningAreaTitle = '清掃範囲 (map座標, m)';
  static const logsTitle = 'ログ';

  /// 接続状態の表示ラベル。
  static String bleStatusLabel(BleStatus status) => switch (status) {
    BleStatus.idle => '未接続',
    BleStatus.scanning => '検索中',
    BleStatus.connecting => '接続中',
    BleStatus.connected || BleStatus.sending => '接続済み',
    BleStatus.disconnected => '切断',
    BleStatus.error => 'エラー',
  };
}

/// [AppNotice] から表示内容への解決。文言・アイコンを返す。
/// 通知バーの色は常にグレー（深刻度による色分けなし）。
extension AppNoticePresentation on AppNotice {
  String get message => switch (this) {
    AppNotice.specifyRange => AppStrings.specifyRange,
    AppNotice.invalidRange => AppStrings.invalidRange,
    AppNotice.sendDone => AppStrings.sendDone,
    AppNotice.sendFailed => AppStrings.sendFailed,
    AppNotice.invalidSchedule => AppStrings.invalidSchedule,
    AppNotice.scheduleDone => AppStrings.scheduleDone,
    AppNotice.scheduleCanceled => AppStrings.scheduleCanceled,
    AppNotice.scheduleConflict => AppStrings.scheduleConflict,
    AppNotice.autoConnectStarted => AppStrings.autoConnectStarted,
    AppNotice.permissionMissing => AppStrings.permissionMissing,
    AppNotice.settingsOpenFailed => AppStrings.settingsOpenFailed,
    AppNotice.encloseRange => AppStrings.encloseRange,
  };

  IconData get icon => switch (this) {
    AppNotice.specifyRange ||
    AppNotice.invalidRange ||
    AppNotice.invalidSchedule ||
    AppNotice.scheduleConflict => Icons.warning_amber_rounded,
    AppNotice.sendDone ||
    AppNotice.scheduleDone ||
    AppNotice.scheduleCanceled => Icons.check_circle,
    AppNotice.sendFailed || AppNotice.settingsOpenFailed => Icons.error_outline,
    AppNotice.autoConnectStarted => Icons.bluetooth_searching,
    AppNotice.permissionMissing => Icons.settings,
    AppNotice.encloseRange => Icons.draw_outlined,
  };
}
