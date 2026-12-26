import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../viewmodel/studio_view_model.dart';
import 'code_editor_pane.dart';
import 'scene_canvas_view.dart';
import 'scene_painter.dart';

/// Top-level two-pane HSM Studio shell pairing the `#141518` toolbar, draggable
/// `38%/62%` split `#1b1d21` YAML code editor, and `#18191c` Blender canvas.
final class StudioPage extends StatefulWidget {
  /// ViewModel driving all studio state, linting, and export actions.
  final StudioViewModel viewModel;

  /// Optional external viewport controller (useful for tests).
  final CanvasViewportController? viewportController;

  /// Creates a [StudioPage].
  const StudioPage({
    super.key,
    required this.viewModel,
    this.viewportController,
  });

  @override
  State<StudioPage> createState() => _StudioPageState();
}

final class _StudioPageState extends State<StudioPage> {
  late final CanvasViewportController _viewportController;
  late final bool _ownsController;
  double _editorFraction = 0.38;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.viewportController == null;
    _viewportController = widget.viewportController ?? CanvasViewportController();
  }

  @override
  void dispose() {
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF18191C),
      body: Column(
        children: [
          _StudioToolbar(
            viewModel: widget.viewModel,
            viewportController: _viewportController,
            onFit: _fitScene,
            onReset100: _resetZoom100,
            onZoomIn: _zoomIn,
            onZoomOut: _zoomOut,
          ),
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
                        (_editorFraction + details.delta.dx / totalW)
                            .clamp(0.20, 0.65);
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

final class _StudioToolbar extends StatelessWidget {
  final StudioViewModel viewModel;
  final CanvasViewportController viewportController;
  final VoidCallback onFit;
  final VoidCallback onReset100;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;

  const _StudioToolbar({
    required this.viewModel,
    required this.viewportController,
    required this.onFit,
    required this.onReset100,
    required this.onZoomIn,
    required this.onZoomOut,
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
          return SingleChildScrollView(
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
                const SizedBox(width: 12),
                _PresetDropdown(viewModel: viewModel, onFit: onFit),
                const SizedBox(width: 10),
                _DirectionToggle(viewModel: viewModel, onFit: onFit),
                const _ToolbarSeparator(),
                _ToolbarIconButton(
                  key: const Key('hsm_zoom_out'),
                  icon: Icons.remove,
                  tooltip: 'Zoom Out (-)',
                  onPressed: onZoomOut,
                ),
                const SizedBox(width: 4),
                _ToolbarButton(
                  key: const Key('hsm_zoom_100'),
                  label: '$zoomPct%',
                  onPressed: onReset100,
                ),
                const SizedBox(width: 4),
                _ToolbarIconButton(
                  key: const Key('hsm_zoom_in'),
                  icon: Icons.add,
                  tooltip: 'Zoom In (+)',
                  onPressed: onZoomIn,
                ),
                const SizedBox(width: 4),
                _ToolbarButton(
                  key: const Key('hsm_zoom_fit'),
                  icon: Icons.fit_screen_outlined,
                  label: 'Fit',
                  onPressed: onFit,
                ),
                const _ToolbarSeparator(),
                _ToolbarButton(
                  icon: viewModel.showEditor ? Icons.code_off : Icons.code,
                  label: viewModel.showEditor ? 'Hide YAML' : 'YAML',
                  onPressed: viewModel.toggleEditor,
                ),
                const SizedBox(width: 6),
                _ToolbarButton(
                  icon: viewModel.showGrid ? Icons.grid_on : Icons.grid_off,
                  label: 'Grid',
                  onPressed: viewModel.toggleGrid,
                ),
                const _ToolbarSeparator(),
                _ToolbarButton(
                  key: const Key('hsm_copy_share_link'),
                  icon: Icons.link,
                  label: 'Share Link',
                  tooltip: 'Copy Share Link',
                  onPressed: () {
                    unawaited(viewModel.copyShareLink());
                  },
                ),
                const SizedBox(width: 5),
                _ToolbarButton(
                  key: const Key('hsm_copy_svg'),
                  icon: Icons.copy_outlined,
                  label: 'Copy SVG',
                  tooltip: 'Copy SVG',
                  onPressed: () {
                    unawaited(viewModel.copySvg());
                  },
                ),
                const SizedBox(width: 5),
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
                const SizedBox(width: 5),
                _ToolbarButton(
                  key: const Key('hsm_download_png'),
                  icon: Icons.image_outlined,
                  label: 'PNG',
                  tooltip: 'Download PNG',
                  accent: true,
                  onPressed: () {
                    unawaited(viewModel.exportPng(rasterizeSceneToPng));
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

final class _PresetDropdown extends StatelessWidget {
  final StudioViewModel viewModel;
  final VoidCallback onFit;

  const _PresetDropdown({required this.viewModel, required this.onFit});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF1F2228),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFF323741)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          key: const Key('hsm_preset_selector'),
          value: viewModel.activePresetId,
          dropdownColor: const Color(0xFF23262C),
          style: const TextStyle(fontSize: 12, color: Color(0xFFD8DEE9)),
          items: [
            for (final preset in viewModel.presets)
              DropdownMenuItem(value: preset.id, child: Text(preset.name)),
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
  final VoidCallback onFit;

  const _DirectionToggle({required this.viewModel, required this.onFit});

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
              WidgetsBinding.instance.addPostFrameCallback((_) => onFit());
            },
          ),
          _segment(
            key: const Key('hsm_dir_tb'),
            label: 'TB',
            active: !isLr,
            onTap: () {
              viewModel.setDirection(.tb);
              WidgetsBinding.instance.addPostFrameCallback((_) => onFit());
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
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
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
    margin: const EdgeInsets.symmetric(horizontal: 8),
    color: const Color(0xFF2D3139),
  );
}

final class _ToolbarIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  const _ToolbarIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: const Color(0xFF23272E),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(icon, size: 15, color: const Color(0xFFE5EAF2)),
        ),
      ),
    );
  }
}

final class _ToolbarButton extends StatelessWidget {
  final IconData? icon;
  final String label;
  final String? tooltip;
  final VoidCallback onPressed;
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
        foregroundColor: const Color(0xFFF1F3F6),
        minimumSize: const Size(0, 28),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14),
            const SizedBox(width: 4),
          ],
          Text(label, style: const TextStyle(fontSize: 11.5)),
        ],
      ),
    );
    return tooltip == null ? button : Tooltip(message: tooltip!, child: button);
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
