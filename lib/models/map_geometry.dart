import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'cleaning_zone.dart';
import 'map_config.dart';

class MapGeometry {
  static const int freehandPolygonVertexCount = 6;
  static const int minFreehandVertexCount = CleaningZoneMission.minPoints;
  static const int maxFreehandVertexCount = 12;

  /// デフォルトマップ定数（widget_testおよびMapConfig未渡し時の後方互換用）。
  static const double resolution = BuiltinMaps.gakuseigenkanResolution;
  static const double originX = BuiltinMaps.gakuseigenkanOriginX;
  static const double originY = BuiltinMaps.gakuseigenkanOriginY;
  static const double imageWidth = BuiltinMaps.gakuseigenkanImageWidth;
  static const double imageHeight = BuiltinMaps.gakuseigenkanImageHeight;
  static const double widthMeters = imageWidth * resolution;
  static const double heightMeters = imageHeight * resolution;
  static const double imageAspectRatio = imageWidth / imageHeight;

  static double computeMapHeight(double width, [MapConfig? config]) {
    final aspect = config?.aspectRatio ?? imageAspectRatio;
    if (!width.isFinite || width <= 0 || !aspect.isFinite || aspect <= 0) {
      return 0.0;
    }
    return width / aspect;
  }

  /// Returns the largest map rectangle that fits without changing the image
  /// aspect ratio.
  static Size fitWithin(Size available, [MapConfig? config]) {
    if (!available.width.isFinite ||
        !available.height.isFinite ||
        available.width <= 0 ||
        available.height <= 0) {
      return Size.zero;
    }
    final aspect = config?.aspectRatio ?? imageAspectRatio;
    if (!aspect.isFinite || aspect <= 0) {
      return Size.zero;
    }
    final widthFromHeight = available.height * aspect;
    if (widthFromHeight <= available.width) {
      return Size(widthFromHeight, available.height);
    }
    return Size(available.width, available.width / aspect);
  }

  static Offset toScreenPoint(MapPoint point, Size size, [MapConfig? config]) {
    final ox = config?.originX ?? originX;
    final oy = config?.originY ?? originY;
    final wm = config?.widthMeters ?? widthMeters;
    final hm = config?.heightMeters ?? heightMeters;
    if (!point.x.isFinite ||
        !point.y.isFinite ||
        !size.width.isFinite ||
        !size.height.isFinite ||
        !wm.isFinite ||
        wm <= 0 ||
        !hm.isFinite ||
        hm <= 0) {
      return Offset.zero;
    }
    final x = ((point.x - ox) / wm) * size.width;
    final y = size.height - ((point.y - oy) / hm) * size.height;
    return Offset(x, y);
  }

  static MapPoint fromLocal(
    Offset localPosition,
    Size size, [
    MapConfig? config,
  ]) {
    final ox = config?.originX ?? originX;
    final oy = config?.originY ?? originY;
    final wm = config?.widthMeters ?? widthMeters;
    final hm = config?.heightMeters ?? heightMeters;
    if (!size.width.isFinite ||
        size.width <= 0 ||
        !size.height.isFinite ||
        size.height <= 0 ||
        !localPosition.dx.isFinite ||
        !localPosition.dy.isFinite ||
        !wm.isFinite ||
        wm <= 0 ||
        !hm.isFinite ||
        hm <= 0) {
      return MapPoint(x: ox, y: oy);
    }
    final xRatio = (localPosition.dx / size.width).clamp(0.0, 1.0);
    final yRatio = (localPosition.dy / size.height).clamp(0.0, 1.0);
    final x = ox + xRatio * wm;
    final y = oy + (1.0 - yRatio) * hm;
    return MapPoint(x: x, y: y);
  }

  static List<MapPoint> rectangleFrom(
    Offset start,
    Offset end,
    Size size, [
    MapConfig? config,
  ]) {
    final left = start.dx < end.dx ? start.dx : end.dx;
    final right = start.dx < end.dx ? end.dx : start.dx;
    final top = start.dy < end.dy ? start.dy : end.dy;
    final bottom = start.dy < end.dy ? end.dy : start.dy;

    return [
      fromLocal(Offset(left, top), size, config),
      fromLocal(Offset(right, top), size, config),
      fromLocal(Offset(right, bottom), size, config),
      fromLocal(Offset(left, bottom), size, config),
    ];
  }

  static List<MapPoint>? polygonFromPath(
    List<Offset> path,
    Size size, [
    MapConfig? config,
    int vertexCount = freehandPolygonVertexCount,
  ]) {
    if (path.length < 2 ||
        vertexCount < CleaningZoneMission.minPoints ||
        !size.width.isFinite ||
        size.width <= 0 ||
        !size.height.isFinite ||
        size.height <= 0 ||
        path.any((p) => !p.dx.isFinite || !p.dy.isFinite)) {
      return null;
    }
    const circumscriptionScale = 1.05;

    final center =
        path.fold<Offset>(Offset.zero, (sum, point) => sum + point) /
        path.length.toDouble();
    final sectors = List<Offset?>.filled(vertexCount, null);
    final sectorDistances = List<double>.filled(vertexCount, -1);
    final sectorAngle = math.pi * 2 / vertexCount;

    void consider(Offset point) {
      final angle = math.atan2(point.dy - center.dy, point.dx - center.dx);
      final normalizedAngle = (angle + math.pi * 2) % (math.pi * 2);
      final sector = (normalizedAngle / sectorAngle).floor().clamp(
        0,
        vertexCount - 1,
      );
      final distance = (point - center).distanceSquared;
      if (distance > sectorDistances[sector]) {
        sectors[sector] = point;
        sectorDistances[sector] = distance;
      }
    }

    for (final point in path) {
      consider(point);
    }

    if (sectors.contains(null) && path.length >= 3) {
      final missing = <int>{
        for (var i = 0; i < vertexCount; i++)
          if (sectors[i] == null) i,
      };
      const stepsPerSegment = 32;
      for (var i = 0; i < path.length; i++) {
        final a = path[i];
        final b = path[(i + 1) % path.length];
        for (var s = 1; s < stepsPerSegment; s++) {
          final point = Offset.lerp(a, b, s / stepsPerSegment)!;
          final angle = math.atan2(point.dy - center.dy, point.dx - center.dx);
          final normalizedAngle = (angle + math.pi * 2) % (math.pi * 2);
          final sector = (normalizedAngle / sectorAngle).floor().clamp(
            0,
            vertexCount - 1,
          );
          if (missing.contains(sector)) {
            final distance = (point - center).distanceSquared;
            if (distance > sectorDistances[sector]) {
              sectors[sector] = point;
              sectorDistances[sector] = distance;
            }
          }
        }
      }
    }

    final vertices = <Offset>[...sectors.whereType<Offset>()];
    if (vertices.length < vertexCount ||
        vertices.map((point) => (point - center).distance).reduce(math.min) <
            4) {
      return null;
    }

    vertices.sort((a, b) {
      final angleA = math.atan2(a.dy - center.dy, a.dx - center.dx);
      final angleB = math.atan2(b.dy - center.dy, b.dx - center.dx);
      return angleA.compareTo(angleB);
    });
    final scaled = vertices
        .map(
          (point) => fromLocal(
            center + (point - center) * circumscriptionScale,
            size,
            config,
          ),
        )
        .toList();
    if (CleaningZoneMission(polygon: scaled).isValid) {
      return scaled;
    }
    // 外接拡大後のクランプで自己交差・重複が生じた場合は等倍へフォールバックし、
    // それでも不正なら null を返して不正ポリゴンを出力しない。
    final unscaled = vertices
        .map((point) => fromLocal(point, size, config))
        .toList();
    return CleaningZoneMission(polygon: unscaled).isValid ? unscaled : null;
  }

  /// 既存の多角形 [polygon] の形状を保ったまま、頂点数を [vertexCount] に変更する。
  ///
  /// 頂点数を増やす場合は既存の角を残したまま長い辺を分割して頂点を追加する。
  /// 頂点数を減らす場合は外周を等間隔にサンプリングする。
  static List<MapPoint> resamplePolygon(
    List<MapPoint> polygon,
    int vertexCount,
  ) {
    final open = List<MapPoint>.from(polygon);
    if (open.length > 1 && open.first == open.last) {
      open.removeLast();
    }
    if (open.length < CleaningZoneMission.minPoints ||
        vertexCount < CleaningZoneMission.minPoints ||
        open.length == vertexCount ||
        open.any((p) => !p.x.isFinite || !p.y.isFinite)) {
      return open;
    }

    final m = open.length;
    final lengths = List<double>.generate(m, (i) {
      final a = open[i];
      final b = open[(i + 1) % m];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      return math.sqrt(dx * dx + dy * dy);
    });

    if (vertexCount > m) {
      final extra = vertexCount - m;
      final splits = List<int>.filled(m, 0);
      for (var s = 0; s < extra; s++) {
        var bestEdge = 0;
        var bestSegLen = -1.0;
        for (var i = 0; i < m; i++) {
          final segLen = lengths[i] / (splits[i] + 1);
          if (segLen > bestSegLen) {
            bestSegLen = segLen;
            bestEdge = i;
          }
        }
        splits[bestEdge]++;
      }
      final result = <MapPoint>[];
      for (var i = 0; i < m; i++) {
        final a = open[i];
        final b = open[(i + 1) % m];
        result.add(a);
        final k = splits[i];
        for (var j = 1; j <= k; j++) {
          final t = j / (k + 1);
          result.add(
            MapPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t),
          );
        }
      }
      return result;
    }

    final perimeter = lengths.fold<double>(0, (sum, len) => sum + len);
    if (!perimeter.isFinite || perimeter <= 0) return open;

    final step = perimeter / vertexCount;
    final sampled = <MapPoint>[];
    for (var k = 0; k < vertexCount; k++) {
      var target = k * step;
      for (var i = 0; i < m; i++) {
        final len = lengths[i];
        if (target <= len || i == m - 1) {
          final a = open[i];
          final b = open[(i + 1) % m];
          final t = len > 0 ? (target / len).clamp(0.0, 1.0) : 0.0;
          sampled.add(
            MapPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t),
          );
          break;
        }
        target -= len;
      }
    }
    // 頂点削減で自己交差・面積ゼロが生じた場合は有効な元ポリゴンを維持する。
    if (CleaningZoneMission(polygon: open).isValid &&
        !CleaningZoneMission(polygon: sampled).isValid) {
      return open;
    }
    return sampled;
  }

  /// 画面上の移動量 [screenDelta] を地図座標系（メートル）の移動量に変換する。
  static Offset screenDeltaToMeters(
    Offset screenDelta,
    Size size, [
    MapConfig? config,
  ]) {
    if (!size.width.isFinite ||
        size.width <= 0 ||
        !size.height.isFinite ||
        size.height <= 0 ||
        !screenDelta.dx.isFinite ||
        !screenDelta.dy.isFinite) {
      return Offset.zero;
    }
    final wm = config?.widthMeters ?? widthMeters;
    final hm = config?.heightMeters ?? heightMeters;
    if (!wm.isFinite || wm <= 0 || !hm.isFinite || hm <= 0) {
      return Offset.zero;
    }
    return Offset(
      (screenDelta.dx / size.width) * wm,
      -(screenDelta.dy / size.height) * hm,
    );
  }
}
