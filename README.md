# MIRS BLE App

MIRS ロボットへ BLE 経由で清掃範囲ミッションを送信する Flutter アプリです。

## 構成

- `lib/models/cleaning_zone.dart`: 座標と清掃範囲ミッションのモデル、JSON 化、入力検証
- `lib/services/ble_service.dart`: BLE スキャン・接続・Characteristic 検出・送信・切断
- `lib/services/map_config_repository.dart`: 地図設定と選択中の地図をSQLiteに保存
- `lib/main.dart`: 権限要求と画面表示。通信や JSON の詳細はサービス・モデルに依存

## 開発資料

- [残件バックログ](docs/backlog.md)
- [構成レビューと修正記録](docs/reviews/configuration-review.md)

## 実行と検証

```sh
flutter pub get
flutter analyze
flutter test
```

接続対象は、指定されたサービスUUID
（`12345678-1234-1234-1234-123456789abc`）を広告するデバイスだけです。
デバイス名は接続対象の判定には使用しません。

ミッション送信後はResponse Characteristic
（`12345678-1234-1234-1234-123456789abe`）を読み取り、`ACK` で受信側の検証・ROS 2配信成功、
`NACK` で失敗を判定します。

### 地図の切替・追加

地図タブ右上の地図名ボタンから登録済み地図を切り替えたり、不要な地図を削除できます。
「スマホから地図を追加」では端末の画像を選び、地図名と解像度・原点を入力します。
解像度と原点はROSの `map.yaml` と同じ値を入力してください。画像と設定は端末内に保存され、
アプリ再起動後も選択状態が維持されます。使用中の地図は削除できません。

### Android release署名

releaseビルドはdebug署名へフォールバックしません。正式配布前に
`android/key.properties.example` を `android/key.properties` としてコピーし、
実際のkeystore情報を設定してください。`key.properties` とkeystoreファイルは
リポジトリへ追加しないでください。

## 定時清掃

地図タブの時計ボタンから、機体に保存された週次予約のタイムラインを開く。
次回予定から7日間に実行する予定を機体のタイムゾーンの日付・開始時刻で表示する。
実行日の一覧を返さない機体では次回の1件を表示する。
一覧から予約の作成・編集を開き、開始時刻・実行曜日・範囲の設定や予約の削除ができる。
範囲を新しく保存する場合は、機体と同じ地図であることを確認して選択範囲を適用する。

予約の正本は機体側PCにある。切断中は機体ごとの最終同期内容を参照できる。
BLE接続中に別の端末やPCから変更された場合は、変更後の内容を取得して確認する。
PC側でBLE予約を有効にするには、`coverage` の起動引数 `enable_schedule` と
`enable_schedule_ble` を有効にし、認証付きのBluetoothペアリングを設定する。
通信の詳細は [定時清掃の BLE 契約](docs/schedule-contract.md) を参照してください。

# ROS 2 PC Preview

スマートフォンから送った清掃範囲をPCで表示する手順は [ros2_ws/README.md](ros2_ws/README.md) を参照してください。
