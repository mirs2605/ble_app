# 定時清掃の BLE 契約

機体側のスケジューラが週次予約を1件保持し、機体の時計で開始時刻を判定する。
アプリは BLE で予約を取得・保存・削除する。機体側の `ble_server` は
`/cleaning_schedule/manage` にリクエストを中継する。
機体で `enable_schedule_ble` を有効にし、認証付きの Bluetooth ペアリングを設定する。

## リクエスト

予約のリクエストは `!\n` に続けて JSON と改行を送る。全体は最大 4096 bytes。
各リクエストに16桁の16進数で `request_id` を付ける。

| `type` | 用途 | `request_id` 以外の項目 |
| --- | --- | --- |
| `cleaning_schedule_get` | 予約と機体の設定を取得 | なし |
| `cleaning_schedule` | 予約を作成または上書き | `revision`、`map_revision`、`timezone`、`time`、`weekdays`、`frame_id`、`polygon` |
| `cleaning_schedule_cancel` | 予約を削除 | `revision` |

`time` は機体のタイムゾーンでの24時間表記 `HH:MM`。
`weekdays` は ISO 8601 の曜日（1=月、7=日）を昇順で1つ以上指定する。
`polygon` は `map` 座標系の清掃範囲 [m] で、末尾に始点を含む。
保存・削除には取得時の更新番号 `revision` を用いる。
保存には機体が返した現在の地図識別子 `map_revision` も必要になる。

## 応答

`@<request_id>:<offset>\n` を書き込み、応答 Characteristic から1ページを読む。
`offset` は応答先頭からの位置 [bytes] を4桁の16進数で指定する。準備中は `WAIT` が返る。
データページは `P` の1 byte、ビッグエンディアンの位置2 bytes、UTF-8のデータで構成する。
アプリはページの位置と JSON の `request_id` を照合し、末尾の改行まで最大 8192 bytes を連結する。

応答の JSON には `status`、`revision`、`map_revision`、`timezone`、`next_run`、
`last_result`、`schedule` が含まれる。`schedule` は保存済みの予約と登録時の地図識別子を持ち、
予約が空なら `null` になる。
`upcoming_days` がある場合は、`next_run` の地方日付を0日目とした実行日 [日] を表す。
`status` が `conflict` のとき、アプリは機体から返された状態を保存してユーザーに更新を通知する。
通信が切れた場合は再接続後に取得し、機体に保存された内容を確認する。

## アプリ側の実装

- 予約の内容と機体の応答を `lib/models/cleaning_schedule.dart` で扱う。
- `BleService` がリクエストを送信し、分割された応答を連結する。
- 地図タブの時計ボタンから `lib/widgets/schedule_dialog.dart` のタイムラインを開く。
- `test/cleaning_schedule_test.dart` で分割応答、更新番号、予約表示を検証する。
