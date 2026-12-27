import 'dart:async';
import 'dart:math' as math;

import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:material_ui/material_ui.dart';

import '../viewmodel/studio_view_model.dart';
import 'about_dialog.dart';
import 'code_editor_pane.dart';
import 'dart_roundtrip_dialogs.dart';
import 'hit_test.dart';
import 'scene_canvas_view.dart';
import 'scene_painter.dart';

/// Responsive width breakpoint separating desktop two-pane IDE (`>= 768px`)
/// from mobile canvas-first mode with slide-out YAML drawer (`< 768px`).
const double kCompactBreakpoint = 768.0;

enum _MobileOverflowAction {
  importDart,
  exportDart,
  shareLink,
  copySvg,
  copyPng,
  downloadSvg,
  downloadPng,
  toggleGrid,
  reset100,
  about,
}

/// Top-level responsive HSM Studio shell:
/// - Desktop (`>= 768px`): `#141518` full toolbar, draggable `38%/62%` split
///   `#1b1d21` YAML code editor, `#18191c` Blender canvas, and status bar.
/// - Mobile (`< 768px`): `SafeArea` compact header, full-bleed touch pan/zoom
///   diagram canvas, and an exclusive left-edge slide-out YAML editor drawer.
final class StudioPage extends StatefulWidget {
  /// ViewModel driving all studio state, linting, and export actions.
  final StudioViewModel viewModel;

  /// Optional external viewport controller (useful for tests).
  final CanvasViewportController? viewportController;

  /// PNG rasterizer used by Copy PNG and Download PNG (injectable for tests).
  final ScenePngRasterizer pngRasterizer;

  /// Creates a [StudioPage].
  const StudioPage({
    super.key,
    required this.viewModel,
    this.viewportController,
    this.pngRasterizer = rasterizeSceneToPng,
  });

  @override
  State<StudioPage> createState() => _StudioPageState();
}

final class _StudioPageState extends State<StudioPage>
    with SingleTickerProviderStateMixin {
  late final CanvasViewportController _viewportController;
  late final bool _ownsController;
  late final AnimationController _drawerController;
  late final Animation<Offset> _drawerSlide;
  late final Animation<double> _scrimFade;

  double _editorFraction = 0.38;
  bool _mobileDrawerOpen = false;
  bool? _lastViewportDesktop;
  LayoutDirection? _lastViewportAutoDir;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.viewportController == null;
    _viewportController =
        widget.viewportController ?? CanvasViewportController();
    _drawerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    final curved = CurvedAnimation(
      parent: _drawerController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _drawerSlide = Tween<Offset>(
      begin: const Offset(-1.0, 0.0),
      end: Offset.zero,
    ).animate(curved);
    _scrimFade = Tween<double>(begin: 0.0, end: 1.0).animate(curved);
  }

  @override
  void dispose() {
    _drawerController.dispose();
    if (_ownsController) _viewportController.dispose();
    super.dispose();
  }

  void _fitScene() {
    _viewportController.fitToScene(widget.viewModel.scene);
  }

  void _resetZoom100() {
    _viewportController.resetTo100(widget.viewModel.scene);
  }

  void _zoomIn() {
    _viewportController.zoomByFactor(1.18);
  }

  void _zoomOut() {
    _viewportController.zoomByFactor(1 / 1.18);
  }

  void _openMobileDrawer() {
    if (_mobileDrawerOpen) return;
    setState(() => _mobileDrawerOpen = true);
    unawaited(_drawerController.forward());
  }

  void _closeMobileDrawer() {
    if (!_mobileDrawerOpen) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _mobileDrawerOpen = false);
    unawaited(_drawerController.reverse());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.viewModel.requestCaretAutoPan();
    });
  }

  void _openImportDart() {
    unawaited(
      ImportDartDialog.show(context, viewModel: widget.viewModel).then((
        imported,
      ) {
        if (!imported || !mounted) return;
        WidgetsBinding.instance.addPostFrameCallback((_) => _fitScene());
        final warnings = widget.viewModel.importWarnings;
        if (warnings.isNotEmpty) {
          final messenger = ScaffoldMessenger.maybeOf(context);
          messenger?.hideCurrentSnackBar();
          messenger?.showSnackBar(
            SnackBar(
              key: const Key('hsm_import_warning_snackbar'),
              behavior: SnackBarBehavior.floating,
              backgroundColor: const Color(0xFF2B2416),
              duration: const Duration(seconds: 7),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: const BorderSide(color: Color(0xFF7D622D)),
              ),
              content: Row(
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    size: 18,
                    color: Color(0xFFE5C07B),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      warnings.join(' '),
                      style: const TextStyle(
                        fontSize: 12,
                        color: Color(0xFFF3DDA8),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
      }),
    );
  }

  void _openExportDart() {
    unawaited(ExportDartDialog.show(context, viewModel: widget.viewModel));
  }

  void _openAbout() {
    unawaited(AboutStudioDialog.show(context, viewModel: widget.viewModel));
  }

  void _copyPng() {
    // Call copyPng synchronously inside the click gesture so WebKit/Chromium
    // register `ClipboardItem({'image/png': Promise<Blob>})` before awaiting.
    unawaited(
      widget.viewModel.copyPng(widget.pngRasterizer).then((outcome) {
        if (!mounted) return;
        final messenger = ScaffoldMessenger.maybeOf(context);
        messenger?.hideCurrentSnackBar();
        messenger?.showSnackBar(
          SnackBar(
            key: const Key('hsm_copy_png_snackbar'),
            behavior: SnackBarBehavior.floating,
            backgroundColor: outcome.copied
                ? const Color(0xFF1F2B28)
                : const Color(0xFF2B2416),
            duration: Duration(seconds: outcome.copied ? 3 : 6),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: BorderSide(
                color: outcome.copied
                    ? const Color(0xFF3E6F62)
                    : const Color(0xFF7D622D),
              ),
            ),
            content: Row(
              children: [
                Icon(
                  outcome.copied
                      ? Icons.check_circle_outline
                      : Icons.warning_amber_rounded,
                  size: 18,
                  color: outcome.copied
                      ? const Color(0xFF56D4C0)
                      : const Color(0xFFE5C07B),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    outcome.message,
                    style: TextStyle(
                      fontSize: 12,
                      color: outcome.copied
                          ? const Color(0xFFE5F6F2)
                          : const Color(0xFFF3DDA8),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }),
    );
  }

  void _handleMobileOverflow(_MobileOverflowAction action) {
    switch (action) {
      case .importDart:
        _openImportDart();
      case .exportDart:
        _openExportDart();
      case .shareLink:
        unawaited(widget.viewModel.copyShareLink());
      case .copySvg:
        unawaited(widget.viewModel.copySvg());
      case .copyPng:
        _copyPng();
      case .downloadSvg:
        unawaited(widget.viewModel.exportSvg());
      case .downloadPng:
        unawaited(widget.viewModel.exportPng(widget.pngRasterizer));
      case .toggleGrid:
        widget.viewModel.toggleGrid();
      case .reset100:
        _resetZoom100();
      case .about:
        _openAbout();
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _syncViewportOrientation(constraints.biggest);
        final isCompact = constraints.maxWidth < kCompactBreakpoint;
        return isCompact
            ? _buildMobileShell(constraints.maxWidth)
            : _buildDesktopShell();
      },
    );
  }

  void _syncViewportOrientation(Size size) {
    if (size.isEmpty) return;
    final isDesktop = size.width >= kCompactBreakpoint;
    final autoDir = size.height > size.width
        ? LayoutDirection.tb
        : LayoutDirection.lr;
    if (_lastViewportDesktop == isDesktop && _lastViewportAutoDir == autoDir) {
      return;
    }
    _lastViewportDesktop = isDesktop;
    _lastViewportAutoDir = autoDir;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final flipped = widget.viewModel.updateViewportOrientation(
        width: size.width,
        height: size.height,
        desktopBreakpoint: kCompactBreakpoint,
      );
      if (flipped) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _applyDirectionViewport(),
        );
      }
    });
  }

  void _applyDirectionViewport() {
    if (!mounted) return;
    if (!_viewportController.hasManualZoom) {
      _fitScene();
      return;
    }
    final scene = widget.viewModel.scene;
    final spotKey = widget.viewModel.activeSpotlightKey;
    final focusBounds = scene != null && spotKey != null
        ? boundsForSourceKey(scene, spotKey)
        : null;
    _viewportController.centerAtCurrentZoom(scene, focusBounds: focusBounds);
  }

  Widget _buildDesktopShell() {
    return Scaffold(
      backgroundColor: const Color(0xFF18191C),
      body: Column(
        children: [
          _StudioToolbar(
            viewModel: widget.viewModel,
            viewportController: _viewportController,
            onFit: _fitScene,
            onDirectionChanged: _applyDirectionViewport,
            onReset100: _resetZoom100,
            onZoomIn: _zoomIn,
            onZoomOut: _zoomOut,
            onImportDart: _openImportDart,
            onExportDart: _openExportDart,
            onCopyPng: _copyPng,
            onDownloadPng: () {
              unawaited(widget.viewModel.exportPng(widget.pngRasterizer));
            },
            onAbout: _openAbout,
          ),
          _ImportWarningBanner(viewModel: widget.viewModel),
          Expanded(
            child: ListenableBuilder(
              listenable: widget.viewModel,
              builder: (context, _) => _buildSplitPanes(),
            ),
          ),
          _StudioStatusBar(viewModel: widget.viewModel),
        ],
      ),
    );
  }

  Widget _buildMobileShell(double screenWidth) {
    final drawerWidth = math.min(screenWidth * 0.92, 420.0);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Scaffold(
      backgroundColor: const Color(0xFF18191C),
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                _MobileStudioTopBar(
                  viewModel: widget.viewModel,
                  onOpenYaml: _openMobileDrawer,
                  onFit: _fitScene,
                  onDirectionChanged: _applyDirectionViewport,
                  onOverflowAction: _handleMobileOverflow,
                ),
                _ImportWarningBanner(viewModel: widget.viewModel),
                Expanded(
                  child: SceneCanvasView(
                    viewModel: widget.viewModel,
                    viewportController: _viewportController,
                    isCompact: true,
                    onOpenYamlDrawer: _openMobileDrawer,
                  ),
                ),
              ],
            ),
            AnimatedBuilder(
              animation: _drawerController,
              builder: (context, child) {
                final hidden =
                    !_mobileDrawerOpen && _drawerController.isDismissed;
                return IgnorePointer(
                  ignoring: !_mobileDrawerOpen,
                  child: Offstage(
                    offstage: hidden,
                    child: FadeTransition(
                      opacity: _scrimFade,
                      child: GestureDetector(
                        key: const Key('hsm_mobile_drawer_scrim'),
                        behavior: HitTestBehavior.opaque,
                        onTap: _closeMobileDrawer,
                        child: Container(color: const Color(0x99000000)),
                      ),
                    ),
                  ),
                );
              },
            ),
            AnimatedBuilder(
              animation: _drawerController,
              builder: (context, child) {
                final hidden =
                    !_mobileDrawerOpen && _drawerController.isDismissed;
                return Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: drawerWidth,
                  child: IgnorePointer(
                    ignoring: !_mobileDrawerOpen,
                    child: Offstage(
                      offstage: hidden,
                      child: SlideTransition(
                        position: _drawerSlide,
                        child: child,
                      ),
                    ),
                  ),
                );
              },
              child: Padding(
                padding: EdgeInsets.only(bottom: bottomInset),
                child: Material(
                  key: const Key('hsm_mobile_yaml_drawer'),
                  color: const Color(0xFF1B1D21),
                  elevation: 18,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _MobileYamlDrawerHeader(
                        viewModel: widget.viewModel,
                        onClose: _closeMobileDrawer,
                      ),
                      Expanded(
                        child: CodeEditorPane(
                          viewModel: widget.viewModel,
                          isCompact: true,
                          showTopStrip: false,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSplitPanes() {
    if (!widget.viewModel.showEditor) {
      return SceneCanvasView(
        viewModel: widget.viewModel,
        viewportController: _viewportController,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final totalW = constraints.maxWidth;
        final editorW = (totalW * _editorFraction).clamp(240.0, totalW - 260.0);
        return Row(
          children: [
            SizedBox(
              width: editorW,
              child: CodeEditorPane(viewModel: widget.viewModel),
            ),
            MouseRegion(
              cursor: SystemMouseCursors.resizeColumn,
              child: GestureDetector(
                key: const Key('hsm_split_divider'),
                behavior: HitTestBehavior.opaque,
                onHorizontalDragUpdate: (details) {
                  if (totalW <= 0) return;
                  setState(() {
                    _editorFraction =
                        (_editorFraction + details.delta.dx / totalW).clamp(
                          0.20,
                          0.65,
                        );
                  });
                },
                child: Container(
                  width: 6,
                  color: const Color(0xFF141518),
                  child: Center(
                    child: Container(
                      width: 2,
                      height: 36,
                      decoration: BoxDecoration(
                        color: const Color(0xFF39404B),
                        borderRadius: BorderRadius.circular(1),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: SceneCanvasView(
                viewModel: widget.viewModel,
                viewportController: _viewportController,
              ),
            ),
          ],
        );
      },
    );
  }
}

final class _MobileStudioTopBar extends StatelessWidget {
  final StudioViewModel viewModel;
  final VoidCallback onOpenYaml;
  final VoidCallback onFit;
  final VoidCallback onDirectionChanged;
  final ValueChanged<_MobileOverflowAction> onOverflowAction;

  const _MobileStudioTopBar({
    required this.viewModel,
    required this.onOpenYaml,
    required this.onFit,
    required this.onDirectionChanged,
    required this.onOverflowAction,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('hsm_mobile_top_bar'),
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: const BoxDecoration(
        color: Color(0xFF141518),
        border: Border(bottom: BorderSide(color: Color(0xFF282C34))),
      ),
      child: ListenableBuilder(
        listenable: viewModel,
        builder: (context, _) {
          final hasErr = viewModel.hasErrors;
          final hasWarn = viewModel.warningCount > 0;
          final badgeColor = hasErr
              ? const Color(0xFFE06C75)
              : (hasWarn ? const Color(0xFFE5C07B) : null);

          return Row(
            children: [
              _MobileYamlButton(badgeColor: badgeColor, onPressed: onOpenYaml),
              const SizedBox(width: 6),
              Expanded(
                child: _PresetDropdown(
                  viewModel: viewModel,
                  onFit: onFit,
                  isExpanded: true,
                ),
              ),
              const SizedBox(width: 6),
              _DirectionToggle(
                viewModel: viewModel,
                onChanged: onDirectionChanged,
                compact: true,
              ),
              const SizedBox(width: 4),
              _ToolbarIconButton(
                key: const Key('hsm_zoom_fit'),
                icon: Icons.fit_screen_outlined,
                tooltip: 'Fit to screen',
                onPressed: onFit,
              ),
              const SizedBox(width: 2),
              PopupMenuButton<_MobileOverflowAction>(
                key: const Key('hsm_mobile_overflow_menu'),
                tooltip: 'More actions',
                color: const Color(0xFF23262C),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 168),
                onSelected: onOverflowAction,
                icon: const Icon(
                  Icons.more_horiz,
                  size: 20,
                  color: Color(0xFFE5EAF2),
                ),
                itemBuilder: (context) => [
                  const PopupMenuItem(
                    value: .importDart,
                    child: _OverflowItem(
                      Icons.file_upload_outlined,
                      'Import Dart',
                    ),
                  ),
                  const PopupMenuItem(
                    value: .exportDart,
                    child: _OverflowItem(Icons.data_object, 'Export Dart'),
                  ),
                  const PopupMenuItem(
                    value: .shareLink,
                    child: _OverflowItem(Icons.link, 'Share Link'),
                  ),
                  const PopupMenuItem(
                    value: .copySvg,
                    child: _OverflowItem(Icons.copy_outlined, 'Copy SVG'),
                  ),
                  PopupMenuItem(
                    value: .copyPng,
                    enabled: !viewModel.isCopyingPng,
                    child: _OverflowItem(
                      Icons.photo_library_outlined,
                      viewModel.isCopyingPng ? 'Copying PNG...' : 'Copy PNG',
                    ),
                  ),
                  const PopupMenuItem(
                    value: .downloadSvg,
                    child: _OverflowItem(
                      Icons.download_outlined,
                      'Download SVG',
                    ),
                  ),
                  const PopupMenuItem(
                    value: .downloadPng,
                    child: _OverflowItem(Icons.image_outlined, 'Download PNG'),
                  ),
                  PopupMenuItem(
                    value: .toggleGrid,
                    child: _OverflowItem(
                      viewModel.showGrid ? Icons.grid_off : Icons.grid_on,
                      viewModel.showGrid ? 'Hide Grid' : 'Show Grid',
                    ),
                  ),
                  const PopupMenuItem(
                    value: .reset100,
                    child: _OverflowItem(Icons.center_focus_weak, 'Reset 100%'),
                  ),
                  const PopupMenuItem(
                    value: .about,
                    child: _OverflowItem(
                      Icons.help_outline,
                      'About / SKILL.md',
                    ),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

final class _MobileYamlButton extends StatelessWidget {
  final Color? badgeColor;
  final VoidCallback onPressed;

  const _MobileYamlButton({required this.badgeColor, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: const Key('hsm_mobile_yaml_button'),
      onTap: onPressed,
      borderRadius: BorderRadius.circular(6),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: const Color(0xFF23272E),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: const Color(0xFF343A46)),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.code, size: 15, color: Color(0xFF56D4C0)),
                SizedBox(width: 4),
                Text(
                  'YAML',
                  style: TextStyle(
                    fontFamily: 'HsmMono',
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFF1F3F6),
                  ),
                ),
              ],
            ),
          ),
          if (badgeColor case final color?)
            Positioned(
              right: -2,
              top: -2,
              child: Container(
                key: const Key('hsm_mobile_yaml_badge'),
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: color,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFF141518),
                    width: 1.5,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

final class _OverflowItem extends StatelessWidget {
  final IconData icon;
  final String label;

  const _OverflowItem(this.icon, this.label);

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 16, color: const Color(0xFFBAC4D4)),
      const SizedBox(width: 10),
      Text(
        label,
        style: const TextStyle(fontSize: 12.5, color: Color(0xFFE6ECF5)),
      ),
    ],
  );
}

final class _MobileYamlDrawerHeader extends StatelessWidget {
  final StudioViewModel viewModel;
  final VoidCallback onClose;

  const _MobileYamlDrawerHeader({
    required this.viewModel,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('hsm_mobile_drawer_header'),
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        color: Color(0xFF141518),
        border: Border(bottom: BorderSide(color: Color(0xFF2B2F37))),
      ),
      child: ListenableBuilder(
        listenable: viewModel,
        builder: (context, _) {
          final errors = viewModel.errorCount;
          final warnings = viewModel.warningCount;
          final (pillLabel, pillColor) = _diagBadge(errors, warnings);

          return Row(
            children: [
              const Icon(Icons.code, size: 16, color: Color(0xFF56D4C0)),
              const SizedBox(width: 6),
              const Flexible(
                child: Text(
                  'YAML Source',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFF1F3F6),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              InkWell(
                onTap: viewModel.toggleDiagnosticsDrawer,
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: pillColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: pillColor.withValues(alpha: 0.5),
                      width: 0.9,
                    ),
                  ),
                  child: Text(
                    pillLabel,
                    style: TextStyle(
                      fontFamily: 'HsmMono',
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: pillColor,
                    ),
                  ),
                ),
              ),
              const Spacer(),
              InkWell(
                key: const Key('hsm_mobile_drawer_close'),
                onTap: onClose,
                borderRadius: BorderRadius.circular(6),
                child: Container(
                  height: 28,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF283442),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.close, size: 14, color: Color(0xFFF1F3F6)),
                      SizedBox(width: 4),
                      Text(
                        'Done',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFF1F3F6),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  (String, Color) _diagBadge(int errors, int warnings) {
    if (errors > 0) return ('$errors err', const Color(0xFFE06C75));
    if (warnings > 0) return ('$warnings warn', const Color(0xFFE5C07B));
    return ('Valid', const Color(0xFF73C991));
  }
}

final class _StudioToolbar extends StatelessWidget {
  final StudioViewModel viewModel;
  final CanvasViewportController viewportController;
  final VoidCallback onFit;
  final VoidCallback onDirectionChanged;
  final VoidCallback onReset100;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onImportDart;
  final VoidCallback onExportDart;
  final VoidCallback onCopyPng;
  final VoidCallback onDownloadPng;
  final VoidCallback onAbout;

  const _StudioToolbar({
    required this.viewModel,
    required this.viewportController,
    required this.onFit,
    required this.onDirectionChanged,
    required this.onReset100,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onImportDart,
    required this.onExportDart,
    required this.onCopyPng,
    required this.onDownloadPng,
    required this.onAbout,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        color: Color(0xFF141518),
        border: Border(bottom: BorderSide(color: Color(0xFF282C34))),
      ),
      child: ListenableBuilder(
        listenable: Listenable.merge([viewModel, viewportController]),
        builder: (context, _) {
          final zoomPct = (viewportController.scale * 100).round();
          return Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      const Icon(
                        Icons.hub_outlined,
                        color: Color(0xFF56D4C0),
                        size: 19,
                      ),
                      const SizedBox(width: 7),
                      const Text(
                        'HSM Studio',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFF1F3F6),
                        ),
                      ),
                      const SizedBox(width: 6),
                      SizedBox(
                        width: 156,
                        child: _PresetDropdown(
                          viewModel: viewModel,
                          onFit: onFit,
                          isExpanded: true,
                        ),
                      ),
                      const SizedBox(width: 5),
                      _DirectionToggle(
                        viewModel: viewModel,
                        onChanged: onDirectionChanged,
                        compact: true,
                      ),
                      const _ToolbarSeparator(),
                      _ToolbarIconButton(
                        key: const Key('hsm_zoom_out'),
                        icon: Icons.remove,
                        tooltip: 'Zoom Out (-)',
                        onPressed: onZoomOut,
                      ),
                      const SizedBox(width: 3),
                      _ToolbarButton(
                        key: const Key('hsm_zoom_100'),
                        label: '$zoomPct%',
                        onPressed: onReset100,
                      ),
                      const SizedBox(width: 3),
                      _ToolbarIconButton(
                        key: const Key('hsm_zoom_in'),
                        icon: Icons.add,
                        tooltip: 'Zoom In (+)',
                        onPressed: onZoomIn,
                      ),
                      const SizedBox(width: 3),
                      _ToolbarIconButton(
                        key: const Key('hsm_zoom_fit'),
                        icon: Icons.fit_screen_outlined,
                        tooltip: 'Fit to Screen',
                        onPressed: onFit,
                      ),
                      const _ToolbarSeparator(),
                      _ToolbarButton(
                        icon: viewModel.showEditor
                            ? Icons.code_off
                            : Icons.code,
                        label: 'YAML',
                        tooltip: viewModel.showEditor
                            ? 'Hide YAML Editor'
                            : 'Show YAML Editor',
                        onPressed: viewModel.toggleEditor,
                      ),
                      const SizedBox(width: 3),
                      _ToolbarIconButton(
                        icon: viewModel.showGrid
                            ? Icons.grid_on
                            : Icons.grid_off,
                        tooltip: viewModel.showGrid ? 'Hide Grid' : 'Show Grid',
                        onPressed: viewModel.toggleGrid,
                      ),
                      const _ToolbarSeparator(),
                      _ToolbarButton(
                        key: const Key('hsm_import_dart'),
                        icon: Icons.file_upload_outlined,
                        label: 'Import Dart',
                        tooltip:
                            'Compile & Import Dart MachineBlueprint (Wasm)',
                        onPressed: onImportDart,
                      ),
                      const SizedBox(width: 3),
                      _ToolbarButton(
                        key: const Key('hsm_export_dart'),
                        icon: Icons.data_object,
                        label: 'Export Dart',
                        tooltip: 'Generate HSM 4.0 Dart Blueprint Skeleton',
                        onPressed: onExportDart,
                      ),
                      const _ToolbarSeparator(),
                      _ToolbarIconButton(
                        key: const Key('hsm_copy_share_link'),
                        icon: Icons.link,
                        tooltip: 'Copy Share Link',
                        onPressed: () {
                          unawaited(viewModel.copyShareLink());
                        },
                      ),
                      const SizedBox(width: 3),
                      _ToolbarIconButton(
                        key: const Key('hsm_copy_svg'),
                        icon: Icons.copy_outlined,
                        tooltip: 'Copy SVG',
                        onPressed: () {
                          unawaited(viewModel.copySvg());
                        },
                      ),
                      const SizedBox(width: 3),
                      _ToolbarIconButton(
                        key: const Key('hsm_copy_png'),
                        icon: Icons.photo_library_outlined,
                        tooltip: 'Copy PNG',
                        loading: viewModel.isCopyingPng,
                        onPressed:
                            viewModel.isCopyingPng || viewModel.scene == null
                            ? null
                            : onCopyPng,
                      ),
                      const SizedBox(width: 3),
                      _ToolbarButton(
                        key: const Key('hsm_download_svg'),
                        icon: Icons.download_outlined,
                        label: 'SVG',
                        tooltip: 'Download SVG',
                        accent: true,
                        onPressed: () {
                          unawaited(viewModel.exportSvg());
                        },
                      ),
                      const SizedBox(width: 3),
                      _ToolbarButton(
                        key: const Key('hsm_download_png'),
                        icon: Icons.image_outlined,
                        label: 'PNG',
                        tooltip: 'Download PNG',
                        accent: true,
                        onPressed: onDownloadPng,
                      ),
                    ],
                  ),
                ),
              ),
              const _ToolbarSeparator(),
              _ToolbarIconButton(
                key: const Key('hsm_about_button'),
                icon: Icons.help_outline,
                tooltip: 'About HSM Studio, Docs & Agent SKILL.md',
                onPressed: onAbout,
              ),
            ],
          );
        },
      ),
    );
  }
}

final class _PresetDropdown extends StatelessWidget {
  final StudioViewModel viewModel;
  final VoidCallback onFit;
  final bool isExpanded;

  const _PresetDropdown({
    required this.viewModel,
    required this.onFit,
    this.isExpanded = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF1F2228),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFF323741)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          key: const Key('hsm_preset_selector'),
          isExpanded: isExpanded,
          value: viewModel.activePresetId,
          dropdownColor: const Color(0xFF23262C),
          style: const TextStyle(fontSize: 12, color: Color(0xFFD8DEE9)),
          items: [
            for (final preset in viewModel.presets)
              DropdownMenuItem(
                value: preset.id,
                child: Text(preset.name, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (value) {
            if (value != null) {
              viewModel.selectPreset(value);
              WidgetsBinding.instance.addPostFrameCallback((_) => onFit());
            }
          },
        ),
      ),
    );
  }
}

final class _DirectionToggle extends StatelessWidget {
  final StudioViewModel viewModel;
  final VoidCallback onChanged;
  final bool compact;

  const _DirectionToggle({
    required this.viewModel,
    required this.onChanged,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final isLr = viewModel.effectiveDirection == .lr;
    return Container(
      height: 30,
      decoration: BoxDecoration(
        color: const Color(0xFF1F2228),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFF323741)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _segment(
            key: const Key('hsm_dir_lr'),
            label: 'LR',
            active: isLr,
            onTap: () {
              viewModel.setDirection(.lr);
              WidgetsBinding.instance.addPostFrameCallback((_) => onChanged());
            },
          ),
          _segment(
            key: const Key('hsm_dir_tb'),
            label: 'TB',
            active: !isLr,
            onTap: () {
              viewModel.setDirection(.tb);
              WidgetsBinding.instance.addPostFrameCallback((_) => onChanged());
            },
          ),
        ],
      ),
    );
  }

  Widget _segment({
    required Key key,
    required String label,
    required bool active,
    required VoidCallback onTap,
  }) => InkWell(
    key: key,
    onTap: onTap,
    borderRadius: BorderRadius.circular(5),
    child: Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 9, vertical: 5),
      decoration: BoxDecoration(
        color: active ? const Color(0xFF355D7A) : null,
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: 'HsmMono',
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: active ? const Color(0xFFF4F7FA) : const Color(0xFF939DAC),
        ),
      ),
    ),
  );
}

final class _ToolbarSeparator extends StatelessWidget {
  const _ToolbarSeparator();

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 20,
    margin: const EdgeInsets.symmetric(horizontal: 4),
    color: const Color(0xFF2D3139),
  );
}

final class _ToolbarIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool loading;

  const _ToolbarIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.loading = false,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: enabled ? const Color(0xFF23272E) : const Color(0xFF1E2228),
            borderRadius: BorderRadius.circular(6),
          ),
          child: loading
              ? const Center(
                  child: SizedBox(
                    width: 13,
                    height: 13,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.8,
                      color: Color(0xFF56D4C0),
                    ),
                  ),
                )
              : Icon(
                  icon,
                  size: 15,
                  color: enabled
                      ? const Color(0xFFE5EAF2)
                      : const Color(0xFF8B95A6),
                ),
        ),
      ),
    );
  }
}

final class _ToolbarButton extends StatelessWidget {
  final IconData? icon;
  final String label;
  final String? tooltip;
  final VoidCallback? onPressed;
  final bool accent;

  const _ToolbarButton({
    super.key,
    this.icon,
    required this.label,
    this.tooltip,
    required this.onPressed,
    this.accent = false,
  });

  @override
  Widget build(BuildContext context) {
    final button = TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        backgroundColor: accent
            ? const Color(0xFF2F5874)
            : const Color(0xFF23272E),
        disabledBackgroundColor: const Color(0xFF1E2228),
        foregroundColor: const Color(0xFFF1F3F6),
        disabledForegroundColor: const Color(0xFF8B95A6),
        minimumSize: const Size(0, 28),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: 14), const SizedBox(width: 4)],
          Text(label, style: const TextStyle(fontSize: 11.5)),
        ],
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
  }
}

final class _ImportWarningBanner extends StatelessWidget {
  final StudioViewModel viewModel;

  const _ImportWarningBanner({required this.viewModel});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        final warnings = viewModel.importWarnings;
        if (warnings.isEmpty) return const SizedBox.shrink();
        return Container(
          key: const Key('hsm_import_warning_banner'),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: const BoxDecoration(
            color: Color(0xFF2B2416),
            border: Border(bottom: BorderSide(color: Color(0xFF5C4720))),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                size: 16,
                color: Color(0xFFE5C07B),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  warnings.join(' '),
                  style: const TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    color: Color(0xFFF3DDA8),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                key: const Key('hsm_import_warning_dismiss'),
                onTap: viewModel.dismissImportWarnings,
                borderRadius: BorderRadius.circular(4),
                child: const Padding(
                  padding: EdgeInsets.all(2),
                  child: Icon(Icons.close, size: 15, color: Color(0xFFE5C07B)),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

final class _StudioStatusBar extends StatelessWidget {
  final StudioViewModel viewModel;

  const _StudioStatusBar({required this.viewModel});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 26,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        color: Color(0xFF141518),
        border: Border(top: BorderSide(color: Color(0xFF282C34))),
      ),
      child: ListenableBuilder(
        listenable: viewModel,
        builder: (context, _) {
          final scene = viewModel.scene;
          final stats = scene == null
              ? 'No scene'
              : '${scene.cards.length} cards · ${scene.wires.length} wires · '
                    '${scene.canvas.width.toInt()}×${scene.canvas.height.toInt()}px · '
                    '${viewModel.effectiveDirection.name.toUpperCase()}';
          final spotlight = viewModel.activeSpotlightKey;
          final info =
              viewModel.statusMessage ??
              (spotlight != null
                  ? 'Spotlight: $spotlight'
                  : 'Click to pin · Ctrl/⌘+Click or Double-Click to jump to YAML');
          return Row(
            children: [
              Text(
                stats,
                style: const TextStyle(
                  fontFamily: 'HsmMono',
                  fontSize: 10.8,
                  color: Color(0xFF8B95A6),
                ),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Text(
                  info,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'HsmMono',
                    fontSize: 10.8,
                    color: spotlight != null
                        ? const Color(0xFF56D4C0)
                        : const Color(0xFF727C8C),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
