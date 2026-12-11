import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../models/robot_map.dart';

/// PGM（P5 バイナリ・P2 テキスト）の画像を PNG に変換する。
///
/// SLAM の map_saver が出す地図は PGM で、Flutter の画像表示は PGM を読めない。
/// 画素値はそのまま濃淡にする（通行可=白、障害物=黒、未知=灰）。
/// 不正なデータは [FormatException]。
Future<Uint8List> pgmToPng(Uint8List data) async {
  final pgm = _parse(data);
  final rgba = Uint8List(pgm.width * pgm.height * 4);
  for (var i = 0; i < pgm.pixels.length; i++) {
    final gray = pgm.maxValue == 255
        ? pgm.pixels[i]
        : (pgm.pixels[i] * 255 ~/ pgm.maxValue);
    rgba[i * 4] = gray;
    rgba[i * 4 + 1] = gray;
    rgba[i * 4 + 2] = gray;
    rgba[i * 4 + 3] = 255;
  }
  final image = await _decode(rgba, pgm.width, pgm.height);
  try {
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) throw const FormatException('PNG に変換できませんでした');
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } finally {
    image.dispose();
  }
}

/// PGM ヘッダだけを読んで寸法を返す（重い PNG 変換の前に寸法不一致を弾く用途）。
(int, int) pgmDimensions(Uint8List data) {
  final header = _parseHeader(data);
  return (header.width, header.height);
}

/// PNG の幅と高さ（IHDR）を返す。PNG として読めなければ null。
(int, int)? pngDimensions(Uint8List png) {
  const signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  if (png.length < 24) return null;
  for (var i = 0; i < signature.length; i++) {
    if (png[i] != signature[i]) return null;
  }
  final header = ByteData.sublistView(png, 8, 24);
  if (header.getUint32(0) != 13) return null; // IHDR length must be 13
  if (header.getUint32(4) != 0x49484452) return null; // 'IHDR'
  final width = header.getUint32(8);
  final height = header.getUint32(12);
  if (width == 0 || height == 0) return null;
  return (width, height);
}

/// PNG を実際にデコードして幅と高さを返す。破損・切り詰め PNG なら null。
Future<(int, int)?> decodePngDimensions(Uint8List png) async {
  final headerSize = pngDimensions(png);
  if (headerSize == null) return null;
  ui.Codec? codec;
  ui.FrameInfo? frame;
  try {
    codec = await ui
        .instantiateImageCodec(png)
        .timeout(const Duration(seconds: 15));
    frame = await codec.getNextFrame().timeout(const Duration(seconds: 15));
    final image = frame.image;
    if (image.width != headerSize.$1 || image.height != headerSize.$2) {
      return null;
    }
    return (image.width, image.height);
  } catch (_) {
    return null;
  } finally {
    frame?.image.dispose();
    codec?.dispose();
  }
}

Future<ui.Image> _decode(Uint8List rgba, int width, int height) {
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    rgba,
    width,
    height,
    ui.PixelFormat.rgba8888,
    (image) {
      if (!done.isCompleted) {
        done.complete(image);
      } else {
        image.dispose();
      }
    },
  );
  return done.future.timeout(
    const Duration(seconds: 15),
    onTimeout: () => throw const FormatException('PNG へのデコードがタイムアウトしました'),
  );
}

class _PgmHeader {
  const _PgmHeader(
    this.magic,
    this.width,
    this.height,
    this.maxValue,
    this.nextPos,
  );

  final String magic;
  final int width;
  final int height;
  final int maxValue;
  final int nextPos;
}

class _Pgm {
  const _Pgm(this.width, this.height, this.maxValue, this.pixels);

  final int width;
  final int height;
  final int maxValue;
  final Uint8List pixels;
}

bool _isPgmSpace(int c) => c == 0x20 || (c >= 0x09 && c <= 0x0D);

int _skipSpace(Uint8List data, int pos) {
  while (pos < data.length) {
    final c = data[pos];
    if (c == 0x23) {
      while (pos < data.length && data[pos] != 0x0A && data[pos] != 0x0D) {
        pos++;
      }
    } else if (_isPgmSpace(c)) {
      pos++;
    } else {
      break;
    }
  }
  return pos;
}

(String, int) _readToken(Uint8List data, int pos) {
  pos = _skipSpace(data, pos);
  final start = pos;
  while (pos < data.length) {
    final c = data[pos];
    if (_isPgmSpace(c) || c == 0x23) break;
    pos++;
  }
  return (String.fromCharCodes(data.sublist(start, pos)), pos);
}

(int, int) _readDecimalInt(Uint8List data, int pos, String what) {
  final (raw, nextPos) = _readToken(data, pos);
  final value = int.tryParse(raw, radix: 10);
  if (value == null) throw FormatException('PGM の$whatが読めません');
  return (value, nextPos);
}

_PgmHeader _parseHeader(Uint8List data) {
  var pos = 0;
  final (magic, pos1) = _readToken(data, pos);
  pos = pos1;
  if (magic != 'P5' && magic != 'P2') {
    throw const FormatException('PGM（P5 または P2）ではありません');
  }
  final (width, pos2) = _readDecimalInt(data, pos, '幅');
  final (height, pos3) = _readDecimalInt(data, pos2, '高さ');
  final (maxValue, pos4) = _readDecimalInt(data, pos3, '最大値');
  if (width <= 0 ||
      height <= 0 ||
      width > RobotMapInfo.maxSide ||
      height > RobotMapInfo.maxSide) {
    throw FormatException('PGM の寸法が範囲外です ($width × $height)');
  }
  if (maxValue <= 0 || maxValue > 255) {
    throw FormatException('PGM の最大値が未対応です ($maxValue)');
  }
  return _PgmHeader(magic, width, height, maxValue, pos4);
}

_Pgm _parse(Uint8List data) {
  final header = _parseHeader(data);
  var pos = header.nextPos;
  final count = header.width * header.height;

  if (header.magic == 'P5') {
    if (pos >= data.length || !_isPgmSpace(data[pos])) {
      throw const FormatException('PGM のヘッダ区切りが不正です');
    }
    if (data[pos] == 0x0D && pos + 1 < data.length && data[pos + 1] == 0x0A) {
      pos += 2; // CRLF を1つの改行区切りとして消費する
    } else {
      pos++; // 最大値の直後の空白1文字
    }
    final remaining = data.length - pos;
    if (remaining < count) {
      throw const FormatException('PGM の画素が足りません');
    }
    if (remaining > count) {
      throw const FormatException('PGM に余分なデータがあります');
    }
    final pixels = Uint8List(count);
    pixels.setRange(0, count, data, pos);
    for (final value in pixels) {
      if (value > header.maxValue) {
        throw const FormatException('PGM の画素値が範囲外です');
      }
    }
    return _Pgm(header.width, header.height, header.maxValue, pixels);
  }

  // P2（テキスト）: 確保前に最低限の残りバイト数を確認する
  if (data.length - pos < count) {
    throw const FormatException('PGM の画素が足りません');
  }
  final pixels = Uint8List(count);
  for (var i = 0; i < count; i++) {
    final (value, nextPos) = _readDecimalInt(data, pos, '画素');
    pos = nextPos;
    if (value < 0 || value > header.maxValue) {
      throw const FormatException('PGM の画素値が範囲外です');
    }
    pixels[i] = value;
  }
  pos = _skipSpace(data, pos);
  if (pos != data.length) {
    throw const FormatException('PGM に余分なデータがあります');
  }
  return _Pgm(header.width, header.height, header.maxValue, pixels);
}
