import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:vector_math/vector_math_64.dart' as vm;

import '../models/cleaning_zone.dart';
import '../models/map_config.dart';
import '../models/map_geometry.dart';
import '../models/polygon_transform.dart';
import '../services/map_selection_controller.dart';
import '../theme/app_colors.dart';
import '../theme/app_strings.dart';

class MapSelectionArea extends StatefulWidget {
  /// 選択状態の所有者は親（BleHomeController）。
  /// このWidgetはジェスチャーで直接操作し、確定時に [onChanged] で通知する。
  /// 値のミラーは持たない（Single Source of Truth）。
  final MapSelectionController controller;
  final ValueChanged<List<MapPoint>> onChanged;
  final ValueChanged<String>? onLog;
  final bool sendCompleted;

  /// 表示するマップの設定。nullの場合はデフォルト（gakuseigenkan）を使う。
  final MapConfig? mapConfig;

  /// フリーハンド描画中か否かの報告。通知バーの囲み促進ヒントの
  /// 表示条件（未選択かつ描画中でない）の後半に使う。
  final ValueChanged<bool>? onSelectionIdleChanged;

  const MapSelectionArea({
    super.key,
    required this.controller,
    required this.onChanged,
    this.onLog,
    this.sendCompleted = false,
    this.mapConfig,
    this.onSelectionIdleChanged,
  });

  @override
  State<MapSelectionArea> createState() => _MapSelectionAreaState();
}

class _MapSelectionAreaState extends State<MapSelectionArea> {
  MapSelectionController get _selectionController => widget.controller;
  MapConfig? get _mapConfig => widget.mapConfig;
  final TransformationController _mapTransformController =
      TransformationController();
  Offset? _lastFocalPoint;
  double _lastScale = 1.0;
  bool _wasTransforming = false;
  final List<Offset> _freehandPath = [];
  Offset? _magnifierPosition;

  @override
  void initState() {
    super.initState();
    // 初期状態（未選択・非描画）を親に伝える。build中の通知を避け次フレームで。
    WidgetsBinding.instance.addPostFrameCallback((_) => _reportIdle());
  }

  @override
  void didUpdateWidget(covariant MapSelectionArea oldWidget) {
    super.didUpdateWidget(oldWidget);
    // マップ切り替え時はズームをリセットする。
    if (oldWidget.mapConfig?.id != widget.mapConfig?.id) {
      _mapTransformController.value = Matrix4.identity();
    }
  }

  @override
  void dispose() {
    _mapTransformController.dispose();
    super.dispose();
  }

  void _reportIdle() =>
      widget.onSelectionIdleChanged?.call(_freehandPath.isEmpty);

  void _emitSelection() {
    widget.onChanged(List<MapPoint>.from(_selectionController.points));
  }

  Offset _toLocalMapPoint(Offset pointer, Size size, Offset mapOffset) {
    final inverse = vm.Matrix4.inverted(_mapTransformController.value);
    final local = inverse.transform3(vm.Vector3(pointer.dx, pointer.dy, 0));
    return Offset(
      (local.x - mapOffset.dx).clamp(0.0, size.width),
      (local.y - mapOffset.dy).clamp(0.0, size.height),
    );
  }

  void _updateViewportTransform(ScaleUpdateDetails details, Offset focalDelta) {
    _wasTransforming = true;
    final scaleDelta = details.scale / _lastScale;
    _lastScale = details.scale;
    final next = vm.Matrix4.identity()
      ..translateByDouble(
        details.localFocalPoint.dx,
        details.localFocalPoint.dy,
        0,
        1,
      )
      ..scaleByDouble(scaleDelta, scaleDelta, 1, 1)
      ..translateByDouble(
        -details.localFocalPoint.dx,
        -details.localFocalPoint.dy,
        0,
        1,
      )
      ..translateByDouble(focalDelta.dx, focalDelta.dy, 0, 1)
      ..multiply(_mapTransformController.value);
    final currentScale = next.getMaxScaleOnAxis();
    if (currentScale >= 1.0 && currentScale <= 4.0) {
      setState(() => _mapTransformController.value = next);
    }
  }

  void _handleScaleStart(
    ScaleStartDetails details,
    Size mapSize,
    Offset mapOffset,
  ) {
    _lastFocalPoint = details.localFocalPoint;
    _lastScale = 1.0;
    if (details.pointerCount > 1) {
      _selectionController.cancelGesture();
      _freehandPath.clear();
    } else {
      final local = _toLocalMapPoint(
        details.localFocalPoint,
        mapSize,
        mapOffset,
      );
      final zoom = _mapTransformController.value.getMaxScaleOnAxis();
      if (!_selectionController.startGesture(local, mapSize, _mapConfig, zoom)) {
        return;
      }
      setState(() {
        if (_selectionController.showsMagnifier) {
          _magnifierPosition = details.localFocalPoint;
        } else if (_selectionController.isDrawing) {
          _freehandPath
            ..clear()
            ..add(local);
        }
      });
    }
    _reportIdle();
  }

  void _handleScaleUpdate(
    ScaleUpdateDetails details,
    Size mapSize,
    Offset mapOffset,
  ) {
    final previousFocal = _lastFocalPoint ?? details.localFocalPoint;
    final focalDelta = details.localFocalPoint - previousFocal;
    _lastFocalPoint = details.localFocalPoint;

    if (details.pointerCount > 1) {
      _updateViewportTransform(details, focalDelta);
      return;
    }

    final local = _toLocalMapPoint(
      details.localFocalPoint,
      mapSize,
      mapOffset,
    );
    if (_selectionController.moveActiveSelection(local, mapSize, _mapConfig)) {
      setState(() {
        _magnifierPosition = _selectionController.showsMagnifier
            ? details.localFocalPoint
            : null;
        _emitSelection();
      });
      return;
    }
    if (_selectionController.isDrawing &&
        !_selectionController.isSelectionComplete) {
      setState(() => _freehandPath.add(local));
      _reportIdle();
    }
  }

  void _handleScaleEnd(Size mapSize) {
    _lastFocalPoint = null;
    _lastScale = 1.0;
    final wasTransforming = _wasTransforming;
    _wasTransforming = false;
    final wasDrawing = _selectionController.isDrawing;
    setState(() {
      final completedFreehand = _selectionController.finishGesture(
        _freehandPath,
        mapSize,
        config: _mapConfig,
        wasTransforming: wasTransforming,
      );
      if (completedFreehand) {
        widget.onLog?.call(
          AppStrings.freehandSelectedLog(_selectionController.vertexCount),
        );
      }
      _freehandPath.clear();
      _magnifierPosition = null;
    });
    if (!wasTransforming && wasDrawing) {
      _emitSelection();
    }
    _reportIdle();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableSize = Size(
          constraints.maxWidth,
          constraints.hasBoundedHeight
              ? constraints.maxHeight
              : MapGeometry.computeMapHeight(constraints.maxWidth, _mapConfig),
        );
        final mapSize = MapGeometry.fitWithin(availableSize, _mapConfig);

        final mapOffset = Offset(
          (availableSize.width - mapSize.width) / 2,
          (availableSize.height - mapSize.height) / 2,
        );

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onScaleStart: (d) => _handleScaleStart(d, mapSize, mapOffset),
          onScaleUpdate: (d) => _handleScaleUpdate(d, mapSize, mapOffset),
          onScaleEnd: (_) => _handleScaleEnd(mapSize),
          child: RepaintBoundary(
            child: Stack(
              fit: StackFit.expand,
              children: [
                SizedBox(
                  width: availableSize.width,
                  height: availableSize.height,
                  child: Transform(
                    alignment: Alignment.topLeft,
                    transform: _mapTransformController.value,
                    child: Stack(
                      children: [
                        Positioned(
                          left: mapOffset.dx,
                          top: mapOffset.dy,
                          width: mapSize.width,
                          height: mapSize.height,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: _mapImage(
                                    _mapConfig?.assetPath ??
                                        BuiltinMaps.gakuseigenkan.assetPath,
                                  ),
                                ),
                                Positioned.fill(
                                  child: CustomPaint(
                                    painter: _MapSelectionPainter(
                                      _selectionController.points,
                                      mapConfig: _mapConfig,
                                      sendCompleted: widget.sendCompleted,
                                      activeHandle: _selectionController
                                          .activeHandleIndex,
                                      activeEdge: _selectionController
                                          .activeEdgeIndex,
                                      isRotating: _selectionController
                                          .isRotating,
                                      freehandPath: List<Offset>.from(
                                        _freehandPath,
                                      ),
                                      zoom: _mapTransformController.value
                                          .getMaxScaleOnAxis(),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_selectionController.showsMagnifier &&
                    _magnifierPosition != null)
                  _MapMagnifier(
                    position: _magnifierPosition!,
                    viewportSize: availableSize,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _mapImage(String path) {
    final isAsset = path.startsWith('assets/');
    Widget errorBuilder(
      BuildContext context,
      Object error,
      StackTrace? trace,
    ) => const Center(child: Text(AppStrings.mapImageLoadError));
    return isAsset
        ? Image.asset(path, fit: BoxFit.fill, errorBuilder: errorBuilder)
        : Image.file(File(path), fit: BoxFit.fill, errorBuilder: errorBuilder);
  }
}

class _MapMagnifier extends StatelessWidget {
  static const double diameter = 116;
  static const double gap = 48;

  final Offset position;
  final Size viewportSize;

  const _MapMagnifier({required this.position, required this.viewportSize});

  @override
  Widget build(BuildContext context) {
    final left = (position.dx - diameter / 2)
        .clamp(0.0, viewportSize.width - diameter)
        .toDouble();
    final top = (position.dy - diameter - gap)
        .clamp(0.0, viewportSize.height - diameter)
        .toDouble();
    final lensCenter = Offset(left + diameter / 2, top + diameter / 2);

    return Positioned(
      left: left,
      top: top,
      width: diameter,
      height: diameter,
      child: IgnorePointer(
        child: RawMagnifier(
          size: const Size(diameter, diameter),
          magnificationScale: 1.8,
          focalPointOffset: Offset(
            position.dx - lensCenter.dx,
            position.dy - lensCenter.dy,
          ),
          clipBehavior: Clip.hardEdge,
          decoration: MagnifierDecoration(
            opacity: 1,
            shape: CircleBorder(
              side: BorderSide(color: AppColors.onColor, width: 3),
            ),
            shadows: [BoxShadow(color: Colors.black54, blurRadius: 6)],
          ),
        ),
      ),
    );
  }
}

class _MapSelectionPainter extends CustomPainter {
  final List<MapPoint> points;
  final MapConfig? mapConfig;
  final bool sendCompleted;
  final int? activeHandle;
  final int? activeEdge;
  final bool isRotating;
  final List<Offset> freehandPath;

  /// 地図のズーム倍率。線や点は地図と一緒に拡大されるので、
  /// この値で割り戻して画面上の大きさを一定に保つ（虫眼鏡内も同様）。
  final double zoom;

  const _MapSelectionPainter(
    this.points, {
    this.mapConfig,
    this.sendCompleted = false,
    this.activeHandle,
    this.activeEdge,
    this.isRotating = false,
    this.freehandPath = const [],
    this.zoom = 1.0,
  });

  /// 画面上のサイズ（論理px）を地図ローカル座標系の長さに変換する。
  double _px(double screen) => screen / zoom;

  @override
  void paint(Canvas canvas, Size size) {
    if (freehandPath.length >= 2) {
      final path = Path()..moveTo(freehandPath.first.dx, freehandPath.first.dy);
      for (final point in freehandPath.skip(1)) {
        path.lineTo(point.dx, point.dy);
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = AppColors.selection.withValues(alpha: 0.9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = _px(3)
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }
    if (points.length >= 2) {
      final path = Path();
      for (int i = 0; i < points.length; i++) {
        final point = MapGeometry.toScreenPoint(points[i], size, mapConfig);
        if (i == 0) {
          path.moveTo(point.dx, point.dy);
        } else {
          path.lineTo(point.dx, point.dy);
        }
      }
      if (points.length >= 3) path.close();

      canvas.drawPath(
        path,
        Paint()
          ..color = sendCompleted ? AppColors.completed : AppColors.selection
          ..style = PaintingStyle.stroke
          ..strokeWidth = _px(3)
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );

      if (activeEdge != null &&
          activeEdge! >= 0 &&
          activeEdge! < points.length) {
        final a = MapGeometry.toScreenPoint(
          points[activeEdge!],
          size,
          mapConfig,
        );
        final b = MapGeometry.toScreenPoint(
          points[(activeEdge! + 1) % points.length],
          size,
          mapConfig,
        );
        canvas.drawLine(
          a,
          b,
          Paint()
            ..color = AppColors.danger
            ..style = PaintingStyle.stroke
            ..strokeWidth = _px(4)
            ..strokeCap = StrokeCap.round,
        );
      }

      for (int i = 0; i < points.length; i++) {
        final point = MapGeometry.toScreenPoint(points[i], size, mapConfig);
        final isEdgeEndpoint =
            activeEdge != null &&
            (i == activeEdge || i == (activeEdge! + 1) % points.length);
        final isActive = i == activeHandle || isEdgeEndpoint;
        final radius = _px(isActive ? 7.0 : 5.0);
        canvas.drawCircle(
          point,
          radius,
          Paint()
            ..color = isActive
                ? AppColors.danger
                : sendCompleted
                ? AppColors.completed
                : AppColors.selection,
        );
      }

      if (points.length >= 3) {
        final rotGeom = PolygonTransform.rotationHandleGeometry(
          points,
          size,
          config: mapConfig,
          zoom: zoom,
        );
        if (rotGeom != null) {
          final handleColor = isRotating
              ? AppColors.danger
              : sendCompleted
              ? AppColors.completed
              : AppColors.action;
          canvas.drawLine(
            rotGeom.anchor,
            rotGeom.handle,
            Paint()
              ..color = handleColor.withValues(alpha: 0.75)
              ..style = PaintingStyle.stroke
              ..strokeWidth = _px(2.0),
          );
          final knobRadius = _px(isRotating ? 11.0 : 9.0);
          canvas.drawCircle(
            rotGeom.handle,
            knobRadius,
            Paint()..color = handleColor,
          );
          canvas.drawCircle(
            rotGeom.handle,
            knobRadius,
            Paint()
              ..color = AppColors.onColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = _px(2.0),
          );
          // つまみ内に回転アイコンの弧を描画する
          final arcRect = Rect.fromCircle(
            center: rotGeom.handle,
            radius: _px(4.5),
          );
          canvas.drawArc(
            arcRect,
            -math.pi * 0.75,
            math.pi * 1.4,
            false,
            Paint()
              ..color = AppColors.onColor
              ..style = PaintingStyle.stroke
              ..strokeWidth = _px(1.6)
              ..strokeCap = StrokeCap.round,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MapSelectionPainter oldDelegate) =>
      oldDelegate.points != points ||
      oldDelegate.mapConfig?.id != mapConfig?.id ||
      oldDelegate.sendCompleted != sendCompleted ||
      oldDelegate.activeHandle != activeHandle ||
      oldDelegate.activeEdge != activeEdge ||
      oldDelegate.isRotating != isRotating ||
      oldDelegate.freehandPath != freehandPath ||
      oldDelegate.zoom != zoom;
}
