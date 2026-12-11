import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mirs_ble_app/models/cleaning_zone.dart';
import 'package:mirs_ble_app/models/map_config.dart';
import 'package:mirs_ble_app/models/map_geometry.dart';
import 'package:mirs_ble_app/models/polygon_transform.dart';

void main() {
  group('CleaningZoneMission boundary & simplicity checks', () {
    test('rejects T-junction vertex touching non-adjacent edge', () {
      const tJunction = CleaningZoneMission(
        polygon: [
          MapPoint(x: 0, y: 0),
          MapPoint(x: 4, y: 0),
          MapPoint(x: 4, y: 4),
          MapPoint(x: 2, y: 0),
          MapPoint(x: 0, y: 4),
        ],
      );
      expect(tJunction.isValid, isFalse);
    });

    test('rejects pinched polygon where edge passes through vertex', () {
      const pinched = CleaningZoneMission(
        polygon: [
          MapPoint(x: 0, y: 0),
          MapPoint(x: 1, y: 2),
          MapPoint(x: 3, y: 2),
          MapPoint(x: 5, y: 0),
          MapPoint(x: 5, y: 5),
          MapPoint(x: 4, y: 5),
          MapPoint(x: 2, y: 2),
          MapPoint(x: 1, y: 5),
          MapPoint(x: 0, y: 5),
        ],
      );
      expect(pinched.isValid, isFalse);
    });

    test('rejects collinear overlapping non-adjacent edges', () {
      const collinearOverlap = CleaningZoneMission(
        polygon: [
          MapPoint(x: 0, y: 0),
          MapPoint(x: 4, y: 0),
          MapPoint(x: 4, y: 4),
          MapPoint(x: 3, y: 0),
          MapPoint(x: 1, y: 0),
          MapPoint(x: 0, y: 4),
        ],
      );
      expect(collinearOverlap.isValid, isFalse);
    });

    test('rejects 180-degree adjacent edge foldback while allowing collinear subdivision', () {
      const foldback = CleaningZoneMission(
        polygon: [
          MapPoint(x: 0, y: 0),
          MapPoint(x: 4, y: 0),
          MapPoint(x: 2, y: 0),
          MapPoint(x: 4, y: 4),
          MapPoint(x: 0, y: 4),
        ],
      );
      expect(foldback.isValid, isFalse);

      // 辺上の中間頂点（resamplePolygonの増点など）は有効なまま保つ。
      const subdividedSquare = CleaningZoneMission(
        polygon: [
          MapPoint(x: 0, y: 0),
          MapPoint(x: 2, y: 0),
          MapPoint(x: 4, y: 0),
          MapPoint(x: 4, y: 4),
          MapPoint(x: 0, y: 4),
        ],
      );
      expect(subdividedSquare.isValid, isTrue);
    });

    test('rejects whitespace-only type or frameId', () {
      const blankType = CleaningZoneMission(
        type: '   ',
        polygon: [
          MapPoint(x: 0, y: 0),
          MapPoint(x: 2, y: 0),
          MapPoint(x: 1, y: 2),
        ],
      );
      const blankFrame = CleaningZoneMission(
        frameId: ' \t ',
        polygon: [
          MapPoint(x: 0, y: 0),
          MapPoint(x: 2, y: 0),
          MapPoint(x: 1, y: 2),
        ],
      );
      expect(blankType.isValid, isFalse);
      expect(blankFrame.isValid, isFalse);
    });
  });

  group('MapGeometry guards & polygon validity', () {
    test('fromLocal and fitWithin never produce NaN on zero or non-finite Size', () {
      final pt = MapGeometry.fromLocal(Offset.zero, Size.zero);
      expect(pt.x.isFinite, isTrue);
      expect(pt.y.isFinite, isTrue);

      final fitted = MapGeometry.fitWithin(const Size(double.nan, 100));
      expect(fitted, Size.zero);
      expect(MapGeometry.fitWithin(Size.infinite), Size.zero);
    });

    test('polygonFromPath rejects invalid vertexCount and never returns self-intersecting polygons', () {
      const path = [
        Offset(20, 20),
        Offset(80, 20),
        Offset(80, 80),
        Offset(20, 80),
      ];
      expect(MapGeometry.polygonFromPath(path, const Size(100, 100), null, 0), isNull);
      expect(MapGeometry.polygonFromPath(path, const Size(100, 100), null, -3), isNull);
      expect(MapGeometry.polygonFromPath(path, const Size(100, 100), null, 2), isNull);
      expect(
        MapGeometry.polygonFromPath(
          const [Offset(double.nan, 10), Offset(50, 50), Offset(10, 80)],
          const Size(100, 100),
        ),
        isNull,
      );

      // 境界付近で1.05倍クランプが自己交差を起こすケースでも不正多角形を返さない。
      final edgePoly = MapGeometry.polygonFromPath(
        const [
          Offset(30, 15),
          Offset(44.3855, 0.4),
          Offset(44.308, 0.0),
          Offset(60, 5),
          Offset(70, 25),
          Offset(30, 25),
        ],
        const Size(100, 100),
        const MapConfig(
          name: 'unit',
          assetPath: 'a.png',
          resolution: 0.1,
          originX: 0,
          originY: 0,
          imageWidth: 100,
          imageHeight: 100,
        ),
        6,
      );
      if (edgePoly != null) {
        expect(CleaningZoneMission(polygon: edgePoly).isValid, isTrue);
      }
    });

    test('resamplePolygon downsampling never turns a valid polygon into zero-area or bowtie', () {
      const zigzag = [
        MapPoint(x: 0, y: 0),
        MapPoint(x: 2, y: 4),
        MapPoint(x: 4, y: 0),
        MapPoint(x: 6, y: 4),
        MapPoint(x: 8, y: 0),
        MapPoint(x: 4, y: -2),
      ];
      expect(CleaningZoneMission(polygon: zigzag).isValid, isTrue);
      final resampled3 = MapGeometry.resamplePolygon(zigzag, 3);
      expect(CleaningZoneMission(polygon: resampled3).isValid, isTrue);

      const closedTriangle = [
        MapPoint(x: 0, y: 0),
        MapPoint(x: 4, y: 0),
        MapPoint(x: 2, y: 4),
        MapPoint(x: 0, y: 0),
      ];
      final upsampled = MapGeometry.resamplePolygon(closedTriangle, 5);
      expect(CleaningZoneMission(polygon: upsampled).isValid, isTrue);
    });
  });

  group('PolygonTransform & MapConfig safety', () {
    const unitMap = MapConfig(
      name: 'unit',
      assetPath: 'a.png',
      resolution: 0.1,
      originX: 0,
      originY: 0,
      imageWidth: 100,
      imageHeight: 100,
    );

    test('moveVertex handles out-of-range index and zero Size without crashing or NaN', () {
      const tri = [
        MapPoint(x: 1, y: 1),
        MapPoint(x: 4, y: 1),
        MapPoint(x: 2, y: 4),
      ];
      expect(
        PolygonTransform.moveVertex(tri, -1, const Offset(5, 5), const Size(100, 100), unitMap),
        tri,
      );
      expect(
        PolygonTransform.moveVertex(tri, 99, const Offset(5, 5), const Size(100, 100), unitMap),
        tri,
      );
      final zeroSizeResult = PolygonTransform.moveVertex(
        tri,
        0,
        Offset.zero,
        Size.zero,
        unitMap,
      );
      expect(zeroSizeResult.every((p) => p.x.isFinite && p.y.isFinite), isTrue);
    });

    test('scaleAround resists NaN, out-of-bounds center, and minArea collapse', () {
      const tri = [
        MapPoint(x: 1, y: 1),
        MapPoint(x: 3, y: 1),
        MapPoint(x: 2, y: 3),
      ];
      final nanScaled = PolygonTransform.scaleAround(
        tri,
        const MapPoint(x: 2, y: 2),
        double.nan,
        unitMap,
      );
      expect(nanScaled.every((p) => p.x.isFinite && p.y.isFinite), isTrue);

      final outCenter = PolygonTransform.scaleAround(
        tri,
        const MapPoint(x: 12, y: 2),
        0.1,
        unitMap,
      );
      expect(outCenter.every((p) => p.x >= 0 && p.x <= 10 && p.y >= 0 && p.y <= 10), isTrue);

      const thinRect = [
        MapPoint(x: 0, y: 5.0),
        MapPoint(x: 10, y: 5.0),
        MapPoint(x: 10, y: 5.01),
        MapPoint(x: 0, y: 5.01),
      ];
      final shrunk = PolygonTransform.scaleAround(
        thinRect,
        const MapPoint(x: 5, y: 5.005),
        0.001,
        unitMap,
      );
      expect(CleaningZoneMission(polygon: shrunk).isValid, isTrue);
    });

    test('MapConfig.isValid rejects derived overflow and fromMap throws FormatException', () {
      const overflowConfig = MapConfig(
        name: 'huge',
        assetPath: 'a.png',
        resolution: 1e200,
        originX: 0,
        originY: 0,
        imageWidth: 1e200,
        imageHeight: 100,
      );
      expect(overflowConfig.isValid, isFalse);

      expect(
        () => MapConfig.fromMap({'name': 123}),
        throwsFormatException,
      );
    });
  });
}
