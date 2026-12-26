import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../viewmodel/studio_view_model.dart';
import 'scene_canvas_view.dart';
import 'scene_painter.dart';
import 'yaml_editor_pane.dart';

/// Top-level studio shell pairing toolbar, YAML editor, and interactive canvas.
final class StudioPage extends StatefulWidget {
  /// ViewModel driving all studio state and export actions.
  final StudioViewModel viewModel;

  /// Creates a [StudioPage].
  const StudioPage({super.key, required this.viewModel});

  @override
  State<StudioPage> createState() => _StudioPageState();
}

final class _StudioPageState extends State<StudioPage> {
  late final TransformationController _transformController;

  @override
  void initState() {
    super.initState();
    _transformController = TransformationController();
  }

  @override
  void dispose() {
    _transformController.dispose();
    super.dispose();
  }

  void _resetViewport() {
    _transformController.value = Matrix4.identity();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1B1D20),
      body: Column(
        children: [
          _StudioToolbar(
            viewModel: widget.viewModel,
            onResetView: _resetViewport,
          ),
          Expanded(
            child: ListenableBuilder(
              listenable: widget.viewModel,
              builder: (context, _) {
                return Row(
                  children: [
                    if (widget.viewModel.showEditor)
                      SizedBox(
                        width: 400,
                        child: YamlEditorPane(viewModel: widget.viewModel),
                      ),
                    Expanded(
                      child: SceneCanvasView(
                        viewModel: widget.viewModel,
                        transformationController: _transformController,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          _StudioStatusBar(viewModel: widget.viewModel),
        ],
      ),
    );
  }
}

final class _StudioToolbar extends StatelessWidget {
  final StudioViewModel viewModel;
  final VoidCallback onResetView;

  const _StudioToolbar({
    required this.viewModel,
    required this.onResetView,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: const BoxDecoration(
        color: Color(0xFF23262B),
        border: Border(bottom: BorderSide(color: Color(0xFF363B44))),
      ),
      child: ListenableBuilder(
        listenable: viewModel,
        builder: (context, _) {
          return Row(
            children: [
              const Icon(Icons.hub_outlined, color: Color(0xFF56D4C0), size: 20),
              const SizedBox(width: 8),
              const Text(
                'HSM Studio',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFF1F3F6),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        isExpanded: true,
                        value: viewModel.activePresetId,
                        dropdownColor: const Color(0xFF2A2D32),
                        style: const TextStyle(
                          fontSize: 12.5,
                          color: Color(0xFFCFD5DF),
                        ),
                        items: [
                          for (final preset in viewModel.presets)
                            DropdownMenuItem(
                              value: preset.id,
                              child: Text(
                                preset.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            viewModel.selectPreset(value);
                            onResetView();
                          }
                        },
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              _ToolbarButton(
                icon: viewModel.showEditor ? Icons.code_off : Icons.code,
                label: viewModel.showEditor ? 'Hide YAML' : 'Show YAML',
                onPressed: viewModel.toggleEditor,
              ),
              const SizedBox(width: 8),
              _ToolbarButton(
                icon: viewModel.showGrid ? Icons.grid_on : Icons.grid_off,
                label: 'Grid',
                onPressed: viewModel.toggleGrid,
              ),
              const SizedBox(width: 8),
              _ToolbarButton(
                icon: Icons.center_focus_strong,
                label: 'Reset View',
                onPressed: onResetView,
              ),
              const SizedBox(width: 12),
              _ToolbarButton(
                icon: Icons.download_outlined,
                label: 'SVG',
                accent: true,
                onPressed: () {
                  unawaited(viewModel.exportSvg());
                },
              ),
              const SizedBox(width: 8),
              _ToolbarButton(
                icon: Icons.image_outlined,
                label: 'PNG',
                accent: true,
                onPressed: () {
                  unawaited(viewModel.exportPng(rasterizeSceneToPng));
                },
              ),
            ],
          );
        },
      ),
    );
  }
}

final class _ToolbarButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool accent;

  const _ToolbarButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.accent = false,
  });

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        backgroundColor: accent
            ? const Color(0xFF355D7A)
            : const Color(0xFF2D3138),
        foregroundColor: const Color(0xFFF1F3F6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
      icon: Icon(icon, size: 15),
      label: Text(label, style: const TextStyle(fontSize: 12)),
    );
  }
}

final class _StudioStatusBar extends StatelessWidget {
  final StudioViewModel viewModel;

  const _StudioStatusBar({required this.viewModel});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: const BoxDecoration(
        color: Color(0xFF212429),
        border: Border(top: BorderSide(color: Color(0xFF333840))),
      ),
      child: ListenableBuilder(
        listenable: viewModel,
        builder: (context, _) {
          final scene = viewModel.scene;
          final stats = scene == null
              ? 'No scene'
              : '${scene.cards.length} cards · ${scene.wires.length} wires · '
                    '${scene.canvas.width.toInt()}x${scene.canvas.height.toInt()}px';
          final hoverInfo = viewModel.hoveredChainGroupId != null
              ? 'Chain highlight: ${viewModel.hoveredChainGroupId}'
              : 'Click any composite/parallel header to collapse · Hover a wire to trace PSSM chain';
          return Row(
            children: [
              Text(
                stats,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11,
                  color: Color(0xFF9AA4B2),
                ),
              ),
              const SizedBox(width: 20),
              Expanded(
                child: Text(
                  viewModel.statusMessage ?? hoverInfo,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: viewModel.hoveredChainGroupId != null
                        ? const Color(0xFF56D4C0)
                        : const Color(0xFF7D8796),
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
