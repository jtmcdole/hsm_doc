import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:material_ui/material_ui.dart';

import '../viewmodel/studio_view_model.dart';
import 'hit_test.dart';
import 'scene_painter.dart';

/// Minimum and maximum allowed canvas zoom scale.
const double kMinCanvasScale = 0.15;
const double kMaxCanvasScale = 4.0;
const double _kAutoPanMargin = 48.0;

/// Programmatic pan & zoom controller for [SceneCanvasView].
final class CanvasViewportController extends ChangeNotifier {
  double _scale = 1.0;
  Offset _translation = Offset.zero;
  Size _viewportSize = Size.zero;
  bool _hasManualZoom = false;

  /// Current zoom scale (`0.15..4.0`).
  double get scale => _scale;

  /// Current canvas translation in viewport pixels.
  Offset get translation => _translation;

  /// Latest measured viewport dimensions.
  Size get viewportSize => _viewportSize;

  /// Whether the user has explicitly set a custom zoom level (via pinch,
  /// wheel, `+`/`-`, or `100%`) that should be preserved across rotations
  /// until [fitToScene] is invoked again.
  bool get hasManualZoom => _hasManualZoom;

  /// Updates the measured viewport size without triggering listeners.
  void setViewportSize(Size size) {
    _viewportSize = size;
  }

  /// Directly sets [scale] and [translation].
  ///
  /// Pass [manualZoom] to explicitly mark or clear [hasManualZoom]; omit to
  /// leave the existing manual-zoom state unchanged.
  void setTransform({
    required double scale,
    required Offset translation,
    bool? manualZoom,
  }) {
    final clamped = scale.clamp(kMinCanvasScale, kMaxCanvasScale);
    if (manualZoom != null) _hasManualZoom = manualZoom;
    if ((clamped - _scale).abs() < 1e-5 &&
        (translation - _translation).distance < 0.05) {
      return;
    }
    _scale = clamped;
    _translation = translation;
    notifyListeners();
  }

  /// Translates the viewport by [delta] viewport pixels.
  void panBy(Offset delta) {
    if (delta == Offset.zero) return;
    _translation += delta;
    notifyListeners();
  }

  /// Zooms by [factor] keeping [focalViewportPoint] anchored under the cursor.
  void zoomByFactor(double factor, {Offset? focalViewportPoint}) {
    final anchor =
        focalViewportPoint ??
        Offset(_viewportSize.width / 2, _viewportSize.height / 2);
    final nextScale = (_scale * factor).clamp(kMinCanvasScale, kMaxCanvasScale);
    if ((nextScale - _scale).abs() < 1e-5) return;
    final scenePoint = viewportToScene(anchor);
    _scale = nextScale;
    _translation = anchor - scenePoint * nextScale;
    _hasManualZoom = true;
    notifyListeners();
  }

  /// Resets zoom to `100%` centered on [scene] when available.
  void resetTo100(PositionedScene? scene) {
    _hasManualZoom = true;
    if (scene == null || _viewportSize.isEmpty) {
      setTransform(scale: 1.0, translation: Offset.zero);
      return;
    }
    final dx = math.max(24.0, (_viewportSize.width - scene.canvas.width) / 2);
    final dy = math.max(24.0, (_viewportSize.height - scene.canvas.height) / 2);
    setTransform(scale: 1.0, translation: Offset(dx, dy));
  }

  /// Fits the entire [scene] inside the current viewport with `32px` padding.
  void fitToScene(PositionedScene? scene) {
    if (scene == null || _viewportSize.isEmpty) return;
    const pad = 32.0;
    final availW = math.max(80.0, _viewportSize.width - pad * 2);
    final availH = math.max(80.0, _viewportSize.height - pad * 2);
    final sx = availW / math.max(1.0, scene.canvas.width);
    final sy = availH / math.max(1.0, scene.canvas.height);
    final targetScale = math
        .min(1.0, math.min(sx, sy))
        .clamp(kMinCanvasScale, kMaxCanvasScale);
    final dx = (_viewportSize.width - scene.canvas.width * targetScale) / 2;
    final dy = (_viewportSize.height - scene.canvas.height * targetScale) / 2;
    setTransform(
      scale: targetScale,
      translation: Offset(dx, dy),
      manualZoom: false,
    );
  }

  /// Recenters [scene] (or [focusBounds] when provided) in the current
  /// viewport while preserving the current zoom [scale].
  void centerAtCurrentZoom(PositionedScene? scene, {Rect2D? focusBounds}) {
    if (scene == null || _viewportSize.isEmpty) return;
    final targetX = focusBounds?.centerX ?? (scene.canvas.width / 2);
    final targetY = focusBounds?.centerY ?? (scene.canvas.height / 2);
    final dx = _viewportSize.width / 2 - targetX * _scale;
    final dy = _viewportSize.height / 2 - targetY * _scale;
    setTransform(scale: _scale, translation: Offset(dx, dy));
  }

  /// Converts a viewport-local [point] into scene coordinates.
  Offset viewportToScene(Offset point) => (point - _translation) / _scale;

  /// Computes the minimal fixed-zoom translation delta needed to bring
  /// scene-space [bounds] inside the `48px` viewport safe margin, or `null` if
  /// it is already fully visible.
  Offset? computeAutoPanDelta(
    Rect2D bounds, {
    double margin = _kAutoPanMargin,
  }) {
    if (_viewportSize.width <= margin * 2 ||
        _viewportSize.height <= margin * 2) {
      return null;
    }
    final dx = _axisAutoPanDelta(
      bounds.left * _scale + _translation.dx,
      bounds.right * _scale + _translation.dx,
      _viewportSize.width,
      margin,
    );
    final dy = _axisAutoPanDelta(
      bounds.top * _scale + _translation.dy,
      bounds.bottom * _scale + _translation.dy,
      _viewportSize.height,
      margin,
    );
    if (dx.abs() < 0.5 && dy.abs() < 0.5) return null;
    return Offset(dx, dy);
  }

  double _axisAutoPanDelta(
    double lo,
    double hi,
    double viewportExtent,
    double margin,
  ) {
    final safeHi = viewportExtent - margin;
    if (hi - lo > safeHi - margin) {
      final center = (lo + hi) / 2;
      return center < margin || center > safeHi
          ? viewportExtent / 2 - center
          : 0.0;
    }
    if (lo < margin) return margin - lo;
    if (hi > safeHi) return safeHi - hi;
    return 0.0;
  }
}

/// Interactive pan/zoom Blender canvas with cursor-centered zoom, unified
/// touch drag + focal-point pinch zoom, fixed-zoom caret auto-pan, hover
/// preview, single-tap selection chip (on compact screens), and Ctrl/Meta+Click
/// or Double-Click/Double-Tap jump back into the YAML editor.
final class SceneCanvasView extends StatefulWidget {
  /// Studio ViewModel supplying scene, spotlight key, and jump actions.
  final StudioViewModel viewModel;

  /// Viewport pan/zoom controller shared with the top toolbar zoom buttons.
  final CanvasViewportController viewportController;

  /// Whether the studio is currently rendered in compact mobile mode.
  final bool isCompact;

  /// Optional callback invoked when a double-tap or mobile selection chip
  /// requests opening the YAML editor drawer.
  final VoidCallback? onOpenYamlDrawer;

  /// Creates a [SceneCanvasView].
  const SceneCanvasView({
    super.key,
    required this.viewModel,
    required this.viewportController,
    this.isCompact = false,
    this.onOpenYamlDrawer,
  });

  @override
  State<SceneCanvasView> createState() => _SceneCanvasViewState();
}

final class _SceneCanvasViewState extends State<SceneCanvasView>
    with SingleTickerProviderStateMixin {
  late final FocusNode _focusNode;
  late final AnimationController _autoPanController;

  Offset _panAnimStart = Offset.zero;
  Offset _panAnimEnd = Offset.zero;
  double _panAnimScale = 1.0;

  int _activePointerCount = 0;
  Offset _lastFocalPoint = Offset.zero;
  double _lastRawScale = 1.0;
  PointerDeviceKind _lastPointerKind = PointerDeviceKind.mouse;
  DateTime? _lastTapTime;
  Offset? _lastTapPos;

  int _handledAutoPanSeq = 0;
  int _lastFittedSyncVersion = -1;
  bool _didInitialFit = false;

  @override
  void initState() {
    super.initState();
    _focusNode = FocusNode(onKeyEvent: _handleKeyEvent);
    _autoPanController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    )..addListener(_tickAutoPan);
    widget.viewModel.addListener(_onViewModelChanged);
  }

  @override
  void didUpdateWidget(covariant SceneCanvasView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.viewModel, widget.viewModel)) {
      oldWidget.viewModel.removeListener(_onViewModelChanged);
      widget.viewModel.addListener(_onViewModelChanged);
    }
  }

  @override
  void dispose() {
    widget.viewModel.removeListener(_onViewModelChanged);
    _autoPanController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onViewModelChanged() {
    if (widget.viewModel.editorSyncVersion != _lastFittedSyncVersion &&
        _didInitialFit &&
        widget.viewModel.scene != null) {
      _lastFittedSyncVersion = widget.viewModel.editorSyncVersion;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.viewportController.fitToScene(widget.viewModel.scene);
        }
      });
    }
    final seq = widget.viewModel.caretAutoPanSeq;
    if (seq == _handledAutoPanSeq) return;
    _handledAutoPanSeq = seq;
    final scene = widget.viewModel.scene;
    final key = widget.viewModel.caretSourceKey;
    if (scene == null || key == null) return;
    final bounds = boundsForSourceKey(scene, key);
    if (bounds == null) return;
    final delta = widget.viewportController.computeAutoPanDelta(bounds);
    if (delta == null) return;

    _panAnimScale = widget.viewportController.scale;
    _panAnimStart = widget.viewportController.translation;
    _panAnimEnd = _panAnimStart + delta;
    _autoPanController.forward(from: 0.0);
  }

  void _tickAutoPan() {
    final t = Curves.easeOutCubic.transform(_autoPanController.value);
    final next = Offset.lerp(_panAnimStart, _panAnimEnd, t)!;
    widget.viewportController.setTransform(
      scale: _panAnimScale,
      translation: next,
    );
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.equal ||
        key == LogicalKeyboardKey.add ||
        key == LogicalKeyboardKey.numpadAdd) {
      widget.viewportController.zoomByFactor(1.18);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract) {
      widget.viewportController.zoomByFactor(1 / 1.18);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.digit0 || key == LogicalKeyboardKey.numpad0) {
      widget.viewportController.resetTo100(widget.viewModel.scene);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF) {
      widget.viewportController.fitToScene(widget.viewModel.scene);
      return KeyEventResult.handled;
    }
    const step = 64.0;
    if (key == LogicalKeyboardKey.arrowLeft) {
      widget.viewportController.panBy(const Offset(step, 0));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      widget.viewportController.panBy(const Offset(-step, 0));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      widget.viewportController.panBy(const Offset(0, step));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      widget.viewportController.panBy(const Offset(0, -step));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    _autoPanController.stop();
    final dy = event.scrollDelta.dy;
    if (dy.abs() < 0.01) return;
    final factor = dy < 0 ? 1.12 : 1 / 1.12;
    widget.viewportController.zoomByFactor(
      factor,
      focalViewportPoint: event.localPosition,
    );
  }

  void _onScaleStart(ScaleStartDetails details) {
    _autoPanController.stop();
    _activePointerCount = details.pointerCount;
    _lastFocalPoint = details.localFocalPoint;
    _lastRawScale = 1.0;
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    // Re-anchor smoothly whenever a finger touches down or lifts so ending a
    // 2-finger pinch never snaps the camera to the remaining single finger.
    if (details.pointerCount != _activePointerCount) {
      _activePointerCount = details.pointerCount;
      _lastFocalPoint = details.localFocalPoint;
      _lastRawScale = details.scale;
      return;
    }

    final stepScale = _lastRawScale > 1e-4
        ? details.scale / _lastRawScale
        : 1.0;
    final currentScale = widget.viewportController.scale;
    final nextScale = (currentScale * stepScale).clamp(
      kMinCanvasScale,
      kMaxCanvasScale,
    );
    final scenePoint = widget.viewportController.viewportToScene(
      _lastFocalPoint,
    );
    final nextTranslation = details.localFocalPoint - scenePoint * nextScale;

    _lastFocalPoint = details.localFocalPoint;
    _lastRawScale = details.scale;

    final zoomed = (nextScale - currentScale).abs() > 1e-4;
    widget.viewportController.setTransform(
      scale: nextScale,
      translation: nextTranslation,
      manualZoom: zoomed ? true : null,
    );
  }

  void _onScaleEnd(ScaleEndDetails details) {
    _activePointerCount = 0;
    _lastRawScale = 1.0;
  }

  void _handleHover(PositionedScene scene, Offset viewportPos) {
    final scenePt = widget.viewportController.viewportToScene(viewportPos);
    final hit = hitTestScene(
      scene,
      Vec2(scenePt.dx, scenePt.dy),
      zoomScale: widget.viewportController.scale,
    );
    widget.viewModel.setHoveredSourceKey(hit?.sourceKey);
  }

  void _handleSingleTap(PositionedScene scene, Offset viewportPos) {
    _focusNode.requestFocus();
    final isTouch =
        _lastPointerKind == PointerDeviceKind.touch || widget.isCompact;
    final doubleTapSlop = isTouch ? 32.0 : 14.0;
    final now = DateTime.now();
    final isDoubleClick =
        _lastTapTime != null &&
        _lastTapPos != null &&
        now.difference(_lastTapTime!).inMilliseconds <= 360 &&
        (viewportPos - _lastTapPos!).distance <= doubleTapSlop;
    _lastTapTime = isDoubleClick ? null : now;
    _lastTapPos = isDoubleClick ? null : viewportPos;

    final scenePt = widget.viewportController.viewportToScene(viewportPos);
    final hit = hitTestScene(
      scene,
      Vec2(scenePt.dx, scenePt.dy),
      zoomScale: widget.viewportController.scale,
      isTouch: isTouch,
    );
    final kb = HardwareKeyboard.instance;
    if ((isDoubleClick || kb.isControlPressed || kb.isMetaPressed) &&
        hit != null) {
      widget.onOpenYamlDrawer?.call();
      widget.viewModel.jumpToSourceKey(hit.sourceKey);
      return;
    }
    widget.viewModel.pinSelection(hit?.sourceKey);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF18191C),
      child: LayoutBuilder(
        builder: (context, constraints) {
          _syncInitialFit(constraints.biggest);
          return Focus(
            focusNode: _focusNode,
            child: ListenableBuilder(
              listenable: Listenable.merge([
                widget.viewModel,
                widget.viewportController,
              ]),
              builder: (context, _) => _buildCanvasContent(),
            ),
          );
        },
      ),
    );
  }

  void _syncInitialFit(Size size) {
    widget.viewportController.setViewportSize(size);
    if (_didInitialFit || size.isEmpty || widget.viewModel.scene == null) {
      return;
    }
    _didInitialFit = true;
    _lastFittedSyncVersion = widget.viewModel.editorSyncVersion;
    if (widget.viewportController.hasManualZoom) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.viewportController.hasManualZoom) {
        widget.viewportController.fitToScene(widget.viewModel.scene);
      }
    });
  }

  Widget _buildCanvasContent() {
    final scene = widget.viewModel.scene;
    if (scene == null) {
      return const Center(
        child: Text(
          'Enter valid .hsm.yaml to render a statechart.',
          style: TextStyle(color: Color(0xFF9AA4B2)),
        ),
      );
    }

    final scale = widget.viewportController.scale;
    final trans = widget.viewportController.translation;
    final matrix = Matrix4.identity()
      ..translateByDouble(trans.dx, trans.dy, 0.0, 1.0)
      ..scaleByDouble(scale, scale, 1.0, 1.0);

    final pinnedKey = widget.viewModel.pinnedSourceKey;

    return Stack(
      children: [
        Positioned.fill(
          child: Listener(
            onPointerDown: (ev) => _lastPointerKind = ev.kind,
            onPointerSignal: _onPointerSignal,
            child: MouseRegion(
              cursor: widget.viewModel.hoveredSourceKey != null
                  ? SystemMouseCursors.click
                  : SystemMouseCursors.grab,
              onHover: (ev) => _handleHover(scene, ev.localPosition),
              onExit: (_) => widget.viewModel.setHoveredSourceKey(null),
              child: GestureDetector(
                key: const Key('hsm_scene_canvas'),
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) => _handleSingleTap(scene, d.localPosition),
                onScaleStart: _onScaleStart,
                onScaleUpdate: _onScaleUpdate,
                onScaleEnd: _onScaleEnd,
                child: ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.topLeft,
                    minWidth: 0,
                    maxWidth: double.infinity,
                    minHeight: 0,
                    maxHeight: double.infinity,
                    child: Transform(
                      transform: matrix,
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: scene.canvas.width,
                        height: scene.canvas.height,
                        child: CustomPaint(
                          painter: ScenePainter(
                            scene: scene,
                            showGrid: widget.viewModel.showGrid,
                            activeSpotlightKey:
                                widget.viewModel.activeSpotlightKey,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (widget.viewModel.showingStaleScene)
          const Positioned(top: 12, right: 12, child: _StaleSceneBadge()),
        if (widget.isCompact && pinnedKey != null)
          Positioned(
            left: 12,
            right: 12,
            bottom: 14,
            child: Center(
              child: _MobileSelectionChip(
                label: describeSourceKey(scene, pinnedKey),
                onEditYaml: () {
                  widget.onOpenYamlDrawer?.call();
                  widget.viewModel.jumpToSourceKey(pinnedKey);
                },
                onClear: () => widget.viewModel.pinSelection(null),
              ),
            ),
          ),
      ],
    );
  }
}

final class _MobileSelectionChip extends StatelessWidget {
  final String label;
  final VoidCallback onEditYaml;
  final VoidCallback onClear;

  const _MobileSelectionChip({
    required this.label,
    required this.onEditYaml,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        key: const Key('hsm_mobile_selection_chip'),
        constraints: const BoxConstraints(maxWidth: 380),
        padding: const EdgeInsets.only(left: 12, right: 6, top: 6, bottom: 6),
        decoration: BoxDecoration(
          color: const Color(0xF020242C),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFF445266)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x99000000),
              blurRadius: 14,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 8,
              height: 8,
              decoration: const BoxDecoration(
                color: Color(0xFF56D4C0),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: 'HsmMono',
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFF0F4FA),
                ),
              ),
            ),
            const SizedBox(width: 10),
            InkWell(
              key: const Key('hsm_mobile_edit_yaml_button'),
              onTap: onEditYaml,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF2E5A78),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Edit YAML',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFF4F7FA),
                      ),
                    ),
                    SizedBox(width: 3),
                    Icon(Icons.north_east, size: 13, color: Color(0xFFF4F7FA)),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 4),
            InkWell(
              key: const Key('hsm_mobile_clear_selection'),
              onTap: onClear,
              borderRadius: BorderRadius.circular(14),
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: Icon(Icons.close, size: 16, color: Color(0xFF939DAC)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final class _StaleSceneBadge extends StatelessWidget {
  const _StaleSceneBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xE62B1E21),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFFE06C75)),
      ),
      child: const Text(
        'Showing last valid diagram · Fix errors in YAML',
        style: TextStyle(
          fontFamily: 'HsmMono',
          fontSize: 11,
          color: Color(0xFFF3B3B8),
        ),
      ),
    );
  }
}
