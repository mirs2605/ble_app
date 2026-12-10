import 'dart:math' as math;
import 'dart:ui';

import 'cleaning_zone.dart';
import 'map_config.dart';
import 'map_geometry.dart';

/// 多角形の当たり判定（頂点・辺・面）と幾何変換（頂点移動・辺平行移動・面平行移動・中心基準拡縮）を担う純粋関数群。
///
/// 状態やUIを持たず、[MapGeometry] の座標変換のみに依存する。
abstract final class PolygonTransform {
  static const double defaultHitTolerance = 18.0;
  static const double minRadiusMeters = 0.1;
  static const double rotationHandleOffset = 28.0;

  /// 画面上の点 [p] から線分 [a]-[b] までの最短距離を返す。
  static double distanceToSegment(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final lengthSquared = ab.dx * ab.dx + ab.dy * ab.dy;
    if (lengthSquared <= 1e-9) {
      return (p - a).distance;
    }
    final t =
        (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / lengthSquared)
            .clamp(0.0, 1.0);
    final projection = Offset(a.dx + ab.dx * t, a.dy + ab.dy * t);
    return (p - projection).distance;
  }

  static bool _isValidSize(Size size) =>
      size.width.isFinite &&
      size.width > 0 &&
      size.height.isFinite &&
      size.height > 0;

  /// [localPosition] から [tolerance] 以内にある最も近い頂点のインデックスを返す。
  static int? hitVertex(
    List<MapPoint> polygon,
    Offset localPosition,
    Size size, {
    MapConfig? config,
    double tolerance = defaultHitTolerance,
  }) {
    if (polygon.length < CleaningZoneMission.minPoints ||
        !_isValidSize(size) ||
        !tolerance.isFinite ||
        tolerance < 0 ||
        !localPosition.dx.isFinite ||
        !localPosition.dy.isFinite) {
      return null;
    }

    int? closestIndex;
    var closestDistance = tolerance;
    for (int i = 0; i < polygon.length; i++) {
      final point = MapGeometry.toScreenPoint(polygon[i], size, config);
      final distance = (point - localPosition).distance;
      if (distance <= closestDistance) {
        closestDistance = distance;
        closestIndex = i;
      }
    }
    return closestIndex;
  }

  /// [localPosition] から [tolerance] 以内にある最も近い辺の始点インデックスを返す。
  static int? hitEdge(
    List<MapPoint> polygon,
    Offset localPosition,
    Size size, {
    MapConfig? config,
    double tolerance = defaultHitTolerance,
  }) {
    if (polygon.length < CleaningZoneMission.minPoints ||
        !_isValidSize(size) ||
        !tolerance.isFinite ||
        tolerance < 0 ||
        !localPosition.dx.isFinite ||
        !localPosition.dy.isFinite) {
      return null;
    }

    int? closestEdge;
    var closestDistance = tolerance;
    final n = polygon.length;
    for (int i = 0; i < n; i++) {
      final a = MapGeometry.toScreenPoint(polygon[i], size, config);
      final b = MapGeometry.toScreenPoint(polygon[(i + 1) % n], size, config);
      final distance = distanceToSegment(localPosition, a, b);
      if (distance <= closestDistance) {
        closestDistance = distance;
        closestEdge = i;
      }
    }
    return closestEdge;
  }

  /// 画面座標 [localPosition] が多角形 [polygon] の内部にあるか判定する。
  static bool containsScreenPoint(
    List<MapPoint> polygon,
    Offset localPosition,
    Size size, [
    MapConfig? config,
  ]) {
    if (polygon.length < CleaningZoneMission.minPoints) return false;
    var inside = false;
    final n = polygon.length;
    for (int i = 0, j = n - 1; i < n; j = i++) {
      final pi = MapGeometry.toScreenPoint(polygon[i], size, config);
      final pj = MapGeometry.toScreenPoint(polygon[j], size, config);
      final intersects =
          ((pi.dy > localPosition.dy) != (pj.dy > localPosition.dy)) &&
          (localPosition.dx <
              (pj.dx - pi.dx) *
                      (localPosition.dy - pi.dy) /
                      (pj.dy - pi.dy) +
                  pi.dx);
      if (intersects) inside = !inside;
    }
    return inside;
  }

  /// 多角形の外接矩形の中心を返す。
  static MapPoint boundingCenter(List<MapPoint> polygon) {
    if (polygon.isEmpty) return const MapPoint(x: 0, y: 0);
    final minX = polygon.map((p) => p.x).reduce(math.min);
    final maxX = polygon.map((p) => p.x).reduce(math.max);
    final minY = polygon.map((p) => p.y).reduce(math.min);
    final maxY = polygon.map((p) => p.y).reduce(math.max);
    return MapPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2);
  }

  /// [points] の全頂点が地図範囲内に収まるよう平行移動量 [deltaMeters] を制限する。
  static Offset clampTranslation(
    List<MapPoint> points,
    Offset deltaMeters, [
    MapConfig? config,
  ]) {
    if (points.isEmpty ||
        !deltaMeters.dx.isFinite ||
        !deltaMeters.dy.isFinite ||
        points.any((p) => !p.x.isFinite || !p.y.isFinite)) {
      return Offset.zero;
    }
    final ox = config?.originX ?? MapGeometry.originX;
    final oy = config?.originY ?? MapGeometry.originY;
    final wm = config?.widthMeters ?? MapGeometry.widthMeters;
    final hm = config?.heightMeters ?? MapGeometry.heightMeters;
    if (!wm.isFinite || wm <= 0 || !hm.isFinite || hm <= 0) {
      return Offset.zero;
    }

    final minX = points.map((p) => p.x).reduce(math.min);
    final maxX = points.map((p) => p.x).reduce(math.max);
    final minY = points.map((p) => p.y).reduce(math.min);
    final maxY = points.map((p) => p.y).reduce(math.max);

    final lowDx = ox - minX;
    final highDx = ox + wm - maxX;
    final lowDy = oy - minY;
    final highDy = oy + hm - maxY;

    return Offset(
      lowDx <= highDx ? deltaMeters.dx.clamp(lowDx, highDx) : 0.0,
      lowDy <= highDy ? deltaMeters.dy.clamp(lowDy, highDy) : 0.0,
    );
  }

  /// 1つの頂点 [vertexIndex] を [localPosition] に移動した新しい頂点列を返す。
  static List<MapPoint> moveVertex(
    List<MapPoint> polygon,
    int vertexIndex,
    Offset localPosition,
    Size size, [
    MapConfig? config,
  ]) {
    if (vertexIndex < 0 ||
        vertexIndex >= polygon.length ||
        !_isValidSize(size) ||
        !localPosition.dx.isFinite ||
        !localPosition.dy.isFinite) {
      return List<MapPoint>.from(polygon);
    }
    final next = List<MapPoint>.from(polygon);
    next[vertexIndex] = MapGeometry.fromLocal(localPosition, size, config);
    return next;
  }

  /// 辺 [edgeIndex]（両端の2頂点）を画面上の移動量 [screenDelta] 分だけ平行移動した頂点列を返す。
  static List<MapPoint> translateEdgeByScreenDelta(
    List<MapPoint> polygon,
    int edgeIndex,
    Offset screenDelta,
    Size size, [
    MapConfig? config,
  ]) {
    if (polygon.length < CleaningZoneMission.minPoints ||
        edgeIndex < 0 ||
        edgeIndex >= polygon.length ||
        !_isValidSize(size)) {
      return List<MapPoint>.from(polygon);
    }
    final i = edgeIndex;
    final j = (i + 1) % polygon.length;
    final deltaMeters = MapGeometry.screenDeltaToMeters(
      screenDelta,
      size,
      config,
    );
    final clamped = clampTranslation(
      [polygon[i], polygon[j]],
      deltaMeters,
      config,
    );
    final next = List<MapPoint>.from(polygon);
    next[i] = MapPoint(
      x: polygon[i].x + clamped.dx,
      y: polygon[i].y + clamped.dy,
    );
    next[j] = MapPoint(
      x: polygon[j].x + clamped.dx,
      y: polygon[j].y + clamped.dy,
    );
    return next;
  }

  /// 面全体を画面上の移動量 [screenDelta] 分だけ平行移動した頂点列と適用された移動量（メートル）を返す。
  static ({List<MapPoint> points, Offset appliedDelta})
  translateFaceByScreenDelta(
    List<MapPoint> polygon,
    Offset screenDelta,
    Size size, [
    MapConfig? config,
  ]) {
    final deltaMeters = MapGeometry.screenDeltaToMeters(
      screenDelta,
      size,
      config,
    );
    final clamped = clampTranslation(polygon, deltaMeters, config);
    final points = polygon
        .map((p) => MapPoint(x: p.x + clamped.dx, y: p.y + clamped.dy))
        .toList();
    return (points: points, appliedDelta: clamped);
  }

  /// ハンドル操作の開始位置 [startLocal] と現在位置 [currentLocal] から、
  /// [center] 基準で拡大縮小した頂点列を返す。
  static List<MapPoint> scaleFromHandleDrag({
    required List<MapPoint> polygon,
    required MapPoint center,
    required int handleIndex,
    required Offset? startLocal,
    required Offset currentLocal,
    required Size size,
    MapConfig? config,
  }) {
    if (polygon.length < CleaningZoneMission.minPoints ||
        handleIndex < 0 ||
        handleIndex >= polygon.length ||
        !_isValidSize(size) ||
        !currentLocal.dx.isFinite ||
        !currentLocal.dy.isFinite) {
      return List<MapPoint>.from(polygon);
    }
    final handleVertex = polygon[handleIndex];
    final startPoint =
        startLocal != null && startLocal.dx.isFinite && startLocal.dy.isFinite
        ? MapGeometry.fromLocal(startLocal, size, config)
        : handleVertex;
    final currentPoint = MapGeometry.fromLocal(currentLocal, size, config);

    final rStart = _distance(startPoint, center);
    final rVertex = _distance(handleVertex, center);
    final rBase = rStart > 1e-6 ? rStart : rVertex;
    final rCurrent = _distance(currentPoint, center);
    final rawScale = rBase > 1e-6 ? rCurrent / rBase : 1.0;

    return scaleAround(polygon, center, rawScale, config);
  }

  /// [center] を基準に [polygon] を [rawScale] 倍した頂点列を返す。
  /// 全頂点が地図範囲内に収まり、最小サイズ・最小面積を下回らないよう倍率を制限する。
  static List<MapPoint> scaleAround(
    List<MapPoint> polygon,
    MapPoint center,
    double rawScale, [
    MapConfig? config,
  ]) {
    if (polygon.length < CleaningZoneMission.minPoints ||
        !rawScale.isFinite ||
        rawScale <= 0 ||
        !center.x.isFinite ||
        !center.y.isFinite ||
        polygon.any((p) => !p.x.isFinite || !p.y.isFinite)) {
      return List<MapPoint>.from(polygon);
    }
    final ox = config?.originX ?? MapGeometry.originX;
    final oy = config?.originY ?? MapGeometry.originY;
    final wm = config?.widthMeters ?? MapGeometry.widthMeters;
    final hm = config?.heightMeters ?? MapGeometry.heightMeters;
    if (!wm.isFinite || wm <= 0 || !hm.isFinite || hm <= 0) {
      return List<MapPoint>.from(polygon);
    }
    if (center.x < ox ||
        center.x > ox + wm ||
        center.y < oy ||
        center.y > oy + hm) {
      return List<MapPoint>.from(polygon);
    }

    var maxInitialRadius = 0.0;
    var maxScale = double.infinity;
    for (final q in polygon) {
      final dx = q.x - center.x;
      final dy = q.y - center.y;
      final r = math.sqrt(dx * dx + dy * dy);
      if (r > maxInitialRadius) maxInitialRadius = r;

      if (dx > 0) {
        maxScale = math.min(maxScale, (ox + wm - center.x) / dx);
      } else if (dx < 0) {
        maxScale = math.min(maxScale, (ox - center.x) / dx);
      }
      if (dy > 0) {
        maxScale = math.min(maxScale, (oy + hm - center.y) / dy);
      } else if (dy < 0) {
        maxScale = math.min(maxScale, (oy - center.y) / dy);
      }
    }

    if (maxInitialRadius <= 1e-9 || !maxScale.isFinite || maxScale <= 0) {
      return List<MapPoint>.from(polygon);
    }

    var minScale = math.min(1.0, minRadiusMeters / maxInitialRadius);
    final initialArea = _polygonArea(polygon);
    if (initialArea >= CleaningZoneMission.minArea) {
      final minAreaScale = math.sqrt(
        (CleaningZoneMission.minArea * 1.001) / initialArea,
      );
      minScale = math.max(minScale, math.min(1.0, minAreaScale));
    }
    final effectiveMin = math.min(minScale, maxScale);
    final scale = rawScale.clamp(effectiveMin, maxScale);

    return polygon
        .map(
          (q) => MapPoint(
            x: (center.x + (q.x - center.x) * scale).clamp(ox, ox + wm),
            y: (center.y + (q.y - center.y) * scale).clamp(oy, oy + hm),
          ),
        )
        .toList();
  }

  static double _polygonArea(List<MapPoint> pts) {
    var area = 0.0;
    for (var i = 0; i < pts.length; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % pts.length];
      area += a.x * b.y - b.x * a.y;
    }
    return (area / 2).abs();
  }

  /// 選択中ポリゴンの回転ハンドル位置（画面ローカル座標）と接続元アンカーを返す。
  /// 上端付近で枠外にはみ出す場合は下側へ反転する。
  static ({Offset anchor, Offset handle})? rotationHandleGeometry(
    List<MapPoint> polygon,
    Size size, {
    MapConfig? config,
    double zoom = 1.0,
  }) {
    if (polygon.length < CleaningZoneMission.minPoints ||
        !_isValidSize(size) ||
        !zoom.isFinite ||
        zoom <= 0) {
      return null;
    }
    var minX = double.infinity;
    var maxX = double.negativeInfinity;
    var minY = double.infinity;
    var maxY = double.negativeInfinity;
    for (final p in polygon) {
      final s = MapGeometry.toScreenPoint(p, size, config);
      if (s.dx < minX) minX = s.dx;
      if (s.dx > maxX) maxX = s.dx;
      if (s.dy < minY) minY = s.dy;
      if (s.dy > maxY) maxY = s.dy;
    }
    if (!minX.isFinite || !maxX.isFinite || !minY.isFinite || !maxY.isFinite) {
      return null;
    }
    final cx = ((minX + maxX) / 2).clamp(0.0, size.width).toDouble();
    final gap = rotationHandleOffset / zoom;
    final margin = 12.0 / zoom;
    final flipBelow = minY - gap < margin && maxY + gap <= size.height - margin;
    final anchorY = flipBelow ? maxY : minY;
    final handleY = (flipBelow ? maxY + gap : minY - gap)
        .clamp(margin.clamp(0.0, size.height), (size.height - margin).clamp(0.0, size.height))
        .toDouble();
    return (anchor: Offset(cx, anchorY), handle: Offset(cx, handleY));
  }

  /// 選択中ポリゴンの回転ハンドル位置（画面ローカル座標）を返す。
  static Offset? rotationHandlePosition(
    List<MapPoint> polygon,
    Size size, {
    MapConfig? config,
    double zoom = 1.0,
  }) => rotationHandleGeometry(polygon, size, config: config, zoom: zoom)?.handle;

  /// [localPosition] が回転ハンドルにヒットするか判定する。
  static bool hitRotationHandle(
    List<MapPoint> polygon,
    Offset localPosition,
    Size size, {
    MapConfig? config,
    double zoom = 1.0,
    double tolerance = defaultHitTolerance,
  }) {
    if (!tolerance.isFinite ||
        tolerance < 0 ||
        !zoom.isFinite ||
        zoom <= 0 ||
        !localPosition.dx.isFinite ||
        !localPosition.dy.isFinite) {
      return false;
    }
    final handle = rotationHandlePosition(
      polygon,
      size,
      config: config,
      zoom: zoom,
    );
    if (handle == null) return false;
    return (handle - localPosition).distance <= tolerance / zoom;
  }

  /// 回転ハンドルのドラッグ開始位置 [startLocal] と現在位置 [currentLocal] から、
  /// [center] 基準で回転した頂点列と中心を返す。
  static ({List<MapPoint> points, MapPoint center}) rotateFromHandleDrag({
    required List<MapPoint> polygon,
    required MapPoint center,
    required Offset startLocal,
    required Offset currentLocal,
    required Size size,
    MapConfig? config,
  }) {
    if (polygon.length < CleaningZoneMission.minPoints ||
        !_isValidSize(size) ||
        !startLocal.dx.isFinite ||
        !startLocal.dy.isFinite ||
        !currentLocal.dx.isFinite ||
        !currentLocal.dy.isFinite) {
      return (points: List<MapPoint>.from(polygon), center: center);
    }
    final startPoint = MapGeometry.fromLocal(startLocal, size, config);
    final currentPoint = MapGeometry.fromLocal(currentLocal, size, config);
    if (_distance(startPoint, center) <= 1e-6 ||
        _distance(currentPoint, center) <= 1e-6) {
      return (points: List<MapPoint>.from(polygon), center: center);
    }
    final startAngle = math.atan2(
      startPoint.y - center.y,
      startPoint.x - center.x,
    );
    final currentAngle = math.atan2(
      currentPoint.y - center.y,
      currentPoint.x - center.x,
    );
    return rotateAround(polygon, center, currentAngle - startAngle, config);
  }

  /// [center] を基準に [polygon] を反時計回り（ROS map座標系）に [radians] 回転する。
  /// 全頂点が地図範囲内に収まるよう必要に応じて剛体平行移動（さらに収まらない場合のみ均一縮小）を行う。
  static ({List<MapPoint> points, MapPoint center}) rotateAround(
    List<MapPoint> polygon,
    MapPoint center,
    double radians, [
    MapConfig? config,
  ]) {
    if (polygon.length < CleaningZoneMission.minPoints ||
        !radians.isFinite ||
        !center.x.isFinite ||
        !center.y.isFinite ||
        polygon.any((p) => !p.x.isFinite || !p.y.isFinite)) {
      return (points: List<MapPoint>.from(polygon), center: center);
    }
    final ox = config?.originX ?? MapGeometry.originX;
    final oy = config?.originY ?? MapGeometry.originY;
    final wm = config?.widthMeters ?? MapGeometry.widthMeters;
    final hm = config?.heightMeters ?? MapGeometry.heightMeters;
    if (!wm.isFinite || wm <= 0 || !hm.isFinite || hm <= 0) {
      return (points: List<MapPoint>.from(polygon), center: center);
    }

    final cosA = math.cos(radians);
    final sinA = math.sin(radians);
    var rotated = [
      for (final p in polygon)
        MapPoint(
          x: center.x + (p.x - center.x) * cosA - (p.y - center.y) * sinA,
          y: center.y + (p.x - center.x) * sinA + (p.y - center.y) * cosA,
        ),
    ];

    var minX = rotated.map((p) => p.x).reduce(math.min);
    var maxX = rotated.map((p) => p.x).reduce(math.max);
    var minY = rotated.map((p) => p.y).reduce(math.min);
    var maxY = rotated.map((p) => p.y).reduce(math.max);

    final spanX = maxX - minX;
    final spanY = maxY - minY;
    if (spanX > wm || spanY > hm) {
      final fitScale = math.min(
        spanX > 0 ? wm / spanX : 1.0,
        spanY > 0 ? hm / spanY : 1.0,
      );
      rotated = [
        for (final p in rotated)
          MapPoint(
            x: center.x + (p.x - center.x) * fitScale,
            y: center.y + (p.y - center.y) * fitScale,
          ),
      ];
      minX = rotated.map((p) => p.x).reduce(math.min);
      maxX = rotated.map((p) => p.x).reduce(math.max);
      minY = rotated.map((p) => p.y).reduce(math.min);
      maxY = rotated.map((p) => p.y).reduce(math.max);
    }

    var shiftX = 0.0;
    if (minX < ox) {
      shiftX = ox - minX;
    } else if (maxX > ox + wm) {
      shiftX = (ox + wm) - maxX;
    }
    var shiftY = 0.0;
    if (minY < oy) {
      shiftY = oy - minY;
    } else if (maxY > oy + hm) {
      shiftY = (oy + hm) - maxY;
    }

    final fitted = [
      for (final p in rotated)
        MapPoint(
          x: (p.x + shiftX).clamp(ox, ox + wm),
          y: (p.y + shiftY).clamp(oy, oy + hm),
        ),
    ];
    final nextCenter = MapPoint(
      x: (center.x + shiftX).clamp(ox, ox + wm),
      y: (center.y + shiftY).clamp(oy, oy + hm),
    );
    return (points: fitted, center: nextCenter);
  }

  static double _distance(MapPoint a, MapPoint b) {
    final dx = a.x - b.x;
    final dy = a.y - b.y;
    return math.sqrt(dx * dx + dy * dy);
  }
}
