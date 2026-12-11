import 'dart:math' as math;

/// 2次元座標モデル (メートル単位)
class MapPoint {
  final double x;
  final double y;

  const MapPoint({required this.x, required this.y});

  Map<String, double> toJson() => {'x': x, 'y': y};

  factory MapPoint.fromJson(Map<String, dynamic> json) {
    final x = json['x'];
    final y = json['y'];
    if (x is! num || y is! num) {
      throw const FormatException('MapPoint requires numeric x and y values');
    }
    return MapPoint(x: x.toDouble(), y: y.toDouble());
  }

  @override
  bool operator ==(Object other) =>
      other is MapPoint && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'MapPoint(x: $x, y: $y)';
}

/// 清掃範囲ミッション定義モデル
class CleaningZoneMission {
  static const double maxCoordinateAbs = 1000.0;
  static const double minArea = 0.0001;
  static const int minPoints = 3;

  final String type;
  final String frameId;
  final List<MapPoint> polygon;

  const CleaningZoneMission({
    this.type = 'cleaning_zone',
    this.frameId = 'map',
    required this.polygon,
  });

  /// ROS 2 ノードが期待する JSON Map にシリアライズ
  ///
  /// 有線形式は閉路（末尾が始点と一致）とする。受信側は開路・閉路の
  /// どちらも受け付けるが、Fields2Cover規約に合わせて閉路で送る。
  Map<String, dynamic> toJson() {
    final closed = List<MapPoint>.of(polygon);
    if (closed.isNotEmpty && closed.first != closed.last) {
      closed.add(closed.first);
    }
    return {
      'type': type,
      'frame_id': frameId,
      'polygon': closed.map((p) => p.toJson()).toList(),
    };
  }

  /// 任意ポリゴンとしての清掃範囲を検証する。
  ///
  /// 閉路表現（末尾のみ始点と一致）は許容し、除去して検証する。
  /// それ以外の重複点は不正とする。
  bool get isValid {
    final pts = List<MapPoint>.of(polygon);
    if (pts.isNotEmpty && pts.first == pts.last) {
      pts.removeLast();
    }
    if (!(type.trim().isNotEmpty &&
        frameId.trim().isNotEmpty &&
        pts.length >= minPoints &&
        pts.every(
          (p) =>
              p.x.isFinite &&
              p.y.isFinite &&
              p.x.abs() <= maxCoordinateAbs &&
              p.y.abs() <= maxCoordinateAbs,
        ))) {
      return false;
    }

    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        if (pts[i] == pts[j]) return false;
      }
    }

    if (_signedAreaOf(pts).abs() < minArea) return false;

    // 隣接辺の180度折り返し（同一線分上を逆戻りする重複）を拒否する。
    // 直線上の分割頂点（0度前進）は許容する。
    const eps = 1e-12;
    for (var i = 0; i < pts.length; i++) {
      final prev = pts[(i - 1 + pts.length) % pts.length];
      final curr = pts[i];
      final next = pts[(i + 1) % pts.length];
      final crossVal = _cross(prev, curr, next);
      if (crossVal.abs() <= eps) {
        final dotVal =
            (prev.x - curr.x) * (next.x - curr.x) +
            (prev.y - curr.y) * (next.y - curr.y);
        if (dotVal > 0) return false;
      }
    }

    for (var i = 0; i < pts.length; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % pts.length];
      for (var j = i + 1; j < pts.length; j++) {
        if (j == i || (j == (i + 1) % pts.length)) continue;
        if (i == 0 && j == pts.length - 1) continue;
        final c = pts[j];
        final d = pts[(j + 1) % pts.length];
        if (_segmentsIntersect(a, b, c, d)) return false;
      }
    }
    return true;
  }

  static double _signedAreaOf(List<MapPoint> pts) {
    var area = 0.0;
    for (var i = 0; i < pts.length; i++) {
      final current = pts[i];
      final next = pts[(i + 1) % pts.length];
      area += current.x * next.y - next.x * current.y;
    }
    return area / 2;
  }

  static double _cross(MapPoint p, MapPoint q, MapPoint r) =>
      (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x);

  static bool _onSegment(MapPoint p, MapPoint q, MapPoint r, double eps) =>
      q.x >= math.min(p.x, r.x) - eps &&
      q.x <= math.max(p.x, r.x) + eps &&
      q.y >= math.min(p.y, r.y) - eps &&
      q.y <= math.max(p.y, r.y) + eps;

  bool _segmentsIntersect(MapPoint a, MapPoint b, MapPoint c, MapPoint d) {
    const eps = 1e-12;
    final abC = _cross(a, b, c);
    final abD = _cross(a, b, d);
    final cdA = _cross(c, d, a);
    final cdB = _cross(c, d, b);
    if ((abC > eps && abD < -eps || abC < -eps && abD > eps) &&
        (cdA > eps && cdB < -eps || cdA < -eps && cdB > eps)) {
      return true;
    }
    if (abC.abs() <= eps && _onSegment(a, c, b, eps)) return true;
    if (abD.abs() <= eps && _onSegment(a, d, b, eps)) return true;
    if (cdA.abs() <= eps && _onSegment(c, a, d, eps)) return true;
    if (cdB.abs() <= eps && _onSegment(c, b, d, eps)) return true;
    return false;
  }
}
