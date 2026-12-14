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

地図一覧タブ（画面下の左端）から登録済み地図を切り替えたり、不要な地図を削除できます。
「スマホから地図を追加」では端末の画像を選び、地図名と解像度・原点を入力します。
解像度と原点はROSの `map.yaml` と同じ値を入力してください。画像と設定は端末内に保存され、
アプリ再起動後も選択状態が維持されます。使用中の地図は削除できません。

### 定時清掃

予定タブで、地図上の選択範囲に開始時刻と実行曜日を設定して週次予約を追加できます。
一覧から予約の有効・無効の切り替えや削除ができ、ロボットに接続すると予定を同期します。
同期時点の次回予定を開くと7日間のタイムラインを確認できます。前回の結果は開始要求の受付状況です。削除記録を含め最大32件で、地図が一致しない予約は機体が保留します。
同期の詳細は [定時清掃の BLE 契約](docs/schedule-contract.md) を参照してください。

### Android release署名

releaseビルドはdebug署名へフォールバックしません。正式配布前に
`android/key.properties.example` を `android/key.properties` としてコピーし、
実際のkeystore情報を設定してください。`key.properties` とkeystoreファイルは
リポジトリへ追加しないでください。
