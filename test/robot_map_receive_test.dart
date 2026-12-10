import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mirs_ble_app/controllers/robot_map_receiver.dart';
import 'package:mirs_ble_app/models/map_config.dart';
import 'package:mirs_ble_app/models/robot_map.dart';
import 'package:mirs_ble_app/services/ble_service.dart';
import 'package:mirs_ble_app/services/pgm_codec.dart';
import 'package:mirs_ble_app/widgets/map_management_button.dart';

import 'ble_home_controller_test.dart' show FakeBleConnection;
import 'ble_service_test.dart' show FakeBleAdapter;

Map<String, dynamic> _infoJson({
  String format = 'png',
  int size = 100,
  int width = 4,
  int height = 2,
}) => {
  'name': 'slam',
  'format': format,
  'size': size,
  'width': width,
  'height': height,
  'resolution': 0.05,
  'origin_x': -10.0,
  'origin_y': -5.5,
};

/// 幅 [w] 高さ [h] の P5 (バイナリ) PGM。
Uint8List _pgm(int w, int h, {int fill = 254}) => Uint8List.fromList([
  ...ascii.encode('P5\n# slam\n$w $h\n255\n'),
  ...List.filled(w * h, fill),
]);

void main() {
  group('RobotMapInfo', () {
    test('正しいJSONを読める（nameが無ければ既定名）', () {
      final json = _infoJson()..remove('name');
      final info = RobotMapInfo.fromJson(json);

      expect(info.name, 'ロボットの地図');
      expect(info.width, 4);
      expect(info.resolution, 0.05);
      expect(info.originX, -10.0);
      expect(info.isPgm, isFalse);
      expect(info.crc32, isNull);
    });

    test('不正な項目は FormatException', () {
      for (final bad in [
        _infoJson(format: 'jpg'),
        _infoJson(size: 0),
        _infoJson(size: RobotMapInfo.maxBytes + 1),
        _infoJson(width: 0),
        _infoJson(height: RobotMapInfo.maxSide + 1),
        {..._infoJson(), 'resolution': 0},
        {..._infoJson(), 'origin_x': 'x'},
        {..._infoJson(), 'crc32': -1},
      ]) {
        expect(() => RobotMapInfo.fromJson(bad), throwsFormatException);
      }
    });

    test('crc32 は標準の値と一致する', () {
      expect(crc32(ascii.encode('123456789')), 0xCBF43926);
      expect(crc32(const []), 0);
      expect(crc32(const [-1]), crc32(const [0xFF]));
    });

    test('極端なresolutionや非Stringのnameは FormatException', () {
      expect(
        () => RobotMapInfo.fromJson({..._infoJson(), 'resolution': 1e308}),
        throwsFormatException,
      );
      expect(
        () => RobotMapInfo.fromJson({..._infoJson(), 'name': 123}),
        throwsFormatException,
      );
    });
  });

  group('pgmToPng', () {
    testWidgets('P5をPNGにして寸法を保つ', (tester) async {
      await tester.runAsync(() async {
        final png = await pgmToPng(_pgm(3, 2, fill: 0));

        expect(pngDimensions(png), (3, 2));
      });
    });

    testWidgets('P2（テキスト）も読める', (tester) async {
      await tester.runAsync(() async {
        final png = await pgmToPng(
          Uint8List.fromList(ascii.encode('P2\n2 2\n255\n0 100\n200 254\n')),
        );

        expect(pngDimensions(png), (2, 2));
      });
    });

    test('PGMでない・画素が足りない・最大値が未対応は FormatException', () async {
      await expectLater(
        pgmToPng(Uint8List.fromList(ascii.encode('P6\n1 1\n255\n'))),
        throwsFormatException,
      );
      await expectLater(
        pgmToPng(Uint8List.fromList(ascii.encode('P5\n4 4\n255\nab'))),
        throwsFormatException,
      );
      await expectLater(
        pgmToPng(Uint8List.fromList(ascii.encode('P5\n1 1\n65535\n\x00\x00'))),
        throwsFormatException,
      );
    });

    test('PNGでないデータの寸法は null', () {
      expect(pngDimensions(Uint8List.fromList([1, 2, 3])), isNull);
    });

    test('P2の負値・256以上の画素値や余分なデータは FormatException', () async {
      await expectLater(
        pgmToPng(Uint8List.fromList(ascii.encode('P2\n2 2\n255\n0 -1 2 3\n'))),
        throwsFormatException,
      );
      await expectLater(
        pgmToPng(Uint8List.fromList(ascii.encode('P2\n2 2\n255\n0 256 2 3\n'))),
        throwsFormatException,
      );
      await expectLater(
        pgmToPng(
          Uint8List.fromList(ascii.encode('P2\n2 2\n255\n0 1 2 3 99\n')),
        ),
        throwsFormatException,
      );
      await expectLater(
        pgmToPng(
          Uint8List.fromList(ascii.encode('P2\n2 2\n255\n0x0 1 2 3\n')),
        ),
        throwsFormatException,
      );
    });

    testWidgets('P5のCRLF区切りを正しく読み、余分バイトやコメント破損は拒否する', (tester) async {
      await tester.runAsync(() async {
        final crlfP5 = Uint8List.fromList([
          ...ascii.encode('P5\r\n2 2\r\n255\r\n'),
          10, 20, 30, 40,
        ]);
        final png = await pgmToPng(crlfP5);
        expect(pngDimensions(png), (2, 2));

        // 余分な末尾バイトは拒否する。
        final trailing = Uint8List.fromList([
          ...ascii.encode('P5\n2 2\n255\n'),
          10, 20, 30, 40, 50,
        ]);
        await expectLater(pgmToPng(trailing), throwsFormatException);

        // maxValue直後に空白ではなくコメントが来る破損データも画素化しない。
        final commented = Uint8List.fromList([
          ...ascii.encode('P5\n2 2\n255#comment\n'),
          10, 20, 30, 40,
        ]);
        await expectLater(pgmToPng(commented), throwsFormatException);
      });
    });
  });

  group('BleRobotLink', () {
    BleRobotLink build(FakeBleAdapter adapter, List<String> logs) =>
        BleRobotLink(onLog: logs.add, onStatusChanged: (_) {}, adapter: adapter);

    List<int> reply(Map<String, dynamic> json) => utf8.encode(jsonEncode(json));

    Map<String, dynamic> chunk(int offset, List<int> bytes) => {
      'offset': offset,
      'data': base64Encode(bytes),
    };

    test('地図情報を取得する', () async {
      final adapter = FakeBleAdapter();
      final service = build(adapter, []);
      addTearDown(service.dispose);
      adapter.responseQueue.add(reply(_infoJson()));

      await service.scanAndConnect();
      final info = await service.pullMapInfo();

      expect(info!.name, 'slam');
      expect(
        jsonDecode(utf8.decode(adapter.written!.expand((c) => c).toList())),
        {'type': 'map_info'},
      );
    });

    test('地図情報が不正なら null', () async {
      final adapter = FakeBleAdapter();
      final service = build(adapter, []);
      addTearDown(service.dispose);
      adapter.responseQueue.add(reply(_infoJson(format: 'jpg')));

      await service.scanAndConnect();

      expect(await service.pullMapInfo(), isNull);
    });

    test('地図データを256 bytesずつ受け取り、進捗とCRCを確認する', () async {
      final adapter = FakeBleAdapter();
      final service = build(adapter, []);
      addTearDown(service.dispose);
      final data = Uint8List.fromList(List.generate(600, (i) => i % 251));
      adapter.responseQueue.addAll([
        reply(chunk(0, data.sublist(0, 256))),
        reply(chunk(256, data.sublist(256, 512))),
        reply(chunk(512, data.sublist(512))),
      ]);
      final info = RobotMapInfo.fromJson({
        ..._infoJson(size: 600),
        'crc32': crc32(data),
      });
      final progress = <int>[];

      await service.scanAndConnect();
      final received = await service.pullMapData(
        info,
        onProgress: (done, total) => progress.add(done),
      );

      expect(received, data);
      expect(progress, [0, 256, 512, 600]);
      expect(
        jsonDecode(utf8.decode(adapter.written!.expand((c) => c).toList())),
        {'type': 'map_chunk', 'offset': 512, 'length': 88},
      );
    });

    test('CRCが違えば null', () async {
      final adapter = FakeBleAdapter();
      final logs = <String>[];
      final service = build(adapter, logs);
      addTearDown(service.dispose);
      adapter.responseQueue.add(reply(chunk(0, [1, 2, 3])));
      final info = RobotMapInfo.fromJson({..._infoJson(size: 3), 'crc32': 1});

      await service.scanAndConnect();

      expect(await service.pullMapData(info), isNull);
      expect(logs.any((l) => l.contains('CRC32')), isTrue);
    });

    test('offsetが違う・空・要求より長い応答は失敗する', () async {
      for (final bad in [
        chunk(8, [1, 2, 3]),
        chunk(0, []),
        chunk(0, List.filled(257, 1)),
        {'offset': 0, 'data': '***'},
        {'offset': 0},
      ]) {
        final adapter = FakeBleAdapter();
        final service = build(adapter, []);
        addTearDown(service.dispose);
        adapter.responseQueue.add(reply(bad));
        final info = RobotMapInfo.fromJson(_infoJson(size: 300));

        await service.scanAndConnect();

        expect(await service.pullMapData(info), isNull, reason: '$bad');
      }
    });
  });

  group('RobotMapReceiver', () {
    late FakeBleConnection conn;
    late List<String> logs;
    late List<MapConfig> added;
    late List<String> deleted;
    var saved = 0;
    var failAdd = false;

    RobotMapReceiver build({bool connected = true}) => RobotMapReceiver(
      connection: conn,
      saveImage: (png) async => '/maps/${saved++}.png',
      deleteImage: (path) async => deleted.add(path),
      addMap: (map) async {
        if (failAdd) throw StateError('db');
        added.add(map);
      },
      isConnected: () => connected,
      onLog: logs.add,
    );

    setUp(() {
      conn = FakeBleConnection(onLog: (_) {}, onStatusChanged: (_) {});
      logs = [];
      added = [];
      deleted = [];
      saved = 0;
      failAdd = false;
    });

    testWidgets('PGMを受け取ってPNGにし、地図として登録する', (tester) async {
      await tester.runAsync(() async {
        final pgm = _pgm(4, 2);
        conn
          ..mapInfo = RobotMapInfo.fromJson(
            _infoJson(format: 'pgm', size: pgm.length),
          )
          ..mapData = pgm;
        final receiver = build();

        expect(await receiver.receive(), isTrue);

        final map = added.single;
        expect(map.name, 'slam');
        expect(map.assetPath, '/maps/0.png');
        expect(map.imageWidth, 4);
        expect(map.imageHeight, 2);
        expect(map.resolution, 0.05);
        expect(map.originX, -10.0);
        expect(map.originY, -5.5);
        expect(receiver.busy, isFalse);
        expect(deleted, isEmpty);
      });
    });

    test('未接続なら何もしない', () async {
      final receiver = build(connected: false);

      expect(receiver.canReceive, isFalse);
      expect(await receiver.receive(), isFalse);
      expect(added, isEmpty);
    });

    test('情報や本体を取得できなければ登録しない', () async {
      final receiver = build();
      expect(await receiver.receive(), isFalse);

      conn.mapInfo = RobotMapInfo.fromJson(_infoJson());
      expect(await receiver.receive(), isFalse);
      expect(added, isEmpty);
    });

    test('PNGとして読めない・寸法が説明と違うときは登録しない', () async {
      conn
        ..mapInfo = RobotMapInfo.fromJson(_infoJson())
        ..mapData = Uint8List.fromList([1, 2, 3]);
      final receiver = build();

      expect(await receiver.receive(), isFalse);
      expect(logs.any((l) => l.contains('画像として読めません')), isTrue);
      expect(added, isEmpty);
    });

    testWidgets('寸法違いのPGMは登録しない', (tester) async {
      await tester.runAsync(() async {
        final pgm = _pgm(3, 3);
        conn
          ..mapInfo = RobotMapInfo.fromJson(
            _infoJson(format: 'pgm', size: pgm.length),
          )
          ..mapData = pgm;
        final receiver = build();

        expect(await receiver.receive(), isFalse);
        expect(logs.any((l) => l.contains('寸法が説明と違います')), isTrue);
        expect(added, isEmpty);
      });
    });

    testWidgets('登録に失敗したら保存した画像を消す', (tester) async {
      await tester.runAsync(() async {
        final pgm = _pgm(4, 2);
        conn
          ..mapInfo = RobotMapInfo.fromJson(
            _infoJson(format: 'pgm', size: pgm.length),
          )
          ..mapData = pgm;
        failAdd = true;
        final receiver = build();

        expect(await receiver.receive(), isFalse);
        expect(deleted, ['/maps/0.png']);
        expect(receiver.busy, isFalse);
      });
    });

    testWidgets('24バイトの偽装PNG（IDAT欠落）は登録を拒否する', (tester) async {
      await tester.runAsync(() async {
        final fakePng = Uint8List.fromList([
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
          0x00, 0x00, 0x00, 0x0D, // length 13
          0x49, 0x48, 0x44, 0x52, // 'IHDR'
          0x00, 0x00, 0x00, 0x04, // width = 4
          0x00, 0x00, 0x00, 0x02, // height = 2
        ]);
        conn
          ..mapInfo = RobotMapInfo.fromJson(
            _infoJson(format: 'png', size: fakePng.length, width: 4, height: 2),
          )
          ..mapData = fakePng;
        final receiver = build();

        expect(await receiver.receive(), isFalse);
        expect(added, isEmpty);
      });
    });

    testWidgets('dispose後のreceiveは保存・登録せずfalseを返し、deleteImage失敗でもbusy解除する', (tester) async {
      await tester.runAsync(() async {
        final pgm = _pgm(4, 2);
        conn
          ..mapInfo = RobotMapInfo.fromJson(
            _infoJson(format: 'pgm', size: pgm.length),
          )
          ..mapData = pgm;
        final disposedReceiver = build()..dispose();
        expect(await disposedReceiver.receive(), isFalse);
        expect(added, isEmpty);

        // deleteImageが例外を投げてもbusyが永久固着しない。
        final receiver = RobotMapReceiver(
          connection: conn,
          saveImage: (_) async => '/maps/fail.png',
          deleteImage: (_) async => throw StateError('fs error'),
          addMap: (_) async => throw StateError('db error'),
          isConnected: () => true,
          onLog: logs.add,
        );
        expect(await receiver.receive(), isFalse);
        expect(receiver.busy, isFalse);
      });
    });
  });

  group('地図管理パネルの受信ボタン', () {
    var done = false;
    setUp(() => done = false);

    Future<void> open(WidgetTester tester, MapReceiveHost? host) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MapManagementPanel(
              activeMap: BuiltinMaps.gakuseigenkan,
              maps: [BuiltinMaps.gakuseigenkan],
              onSelect: (_) async {},
              onAdd: (_) async {},
              onDelete: (_) async {},
              onDone: () => done = true,
              receiveHost: host,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    MapReceiveHost host({
      bool can = true,
      double? progress,
      Future<bool> Function()? onReceive,
    }) => MapReceiveHost(
      listenable: ValueNotifier(0),
      canReceive: () => can,
      progress: () => progress,
      onReceive: onReceive ?? () async => true,
    );

    testWidgets('窓口が無ければボタンを出さない', (tester) async {
      await open(tester, null);

      expect(find.byKey(const Key('map-receive')), findsNothing);
    });

    testWidgets('成功したら画面を離れる', (tester) async {
      var calls = 0;
      await open(
        tester,
        host(
          onReceive: () async {
            calls++;
            return true;
          },
        ),
      );

      await tester.tap(find.byKey(const Key('map-receive')));
      await tester.pumpAndSettle();

      expect(calls, 1);
      expect(done, isTrue);
    });

    testWidgets('失敗したら画面を残して知らせる', (tester) async {
      await open(tester, host(onReceive: () async => false));

      await tester.tap(find.byKey(const Key('map-receive')));
      await tester.pumpAndSettle();

      expect(done, isFalse);
      expect(find.text('地図を受信できませんでした（詳細はログ）'), findsOneWidget);
    });

    testWidgets('未接続では押せず、受信中は進捗を出す', (tester) async {
      await open(tester, host(can: false));
      expect(
        tester
            .widget<OutlinedButton>(find.byKey(const Key('map-receive')))
            .onPressed,
        isNull,
      );
      expect(find.text('ロボットに接続すると受信できます'), findsOneWidget);
    });

    testWidgets('受信中は進捗バーを出す', (tester) async {
      await open(tester, host(can: false, progress: 0.5));

      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byKey(const Key('map-receive-progress')),
            )
            .value,
        0.5,
      );
    });
  });
}
