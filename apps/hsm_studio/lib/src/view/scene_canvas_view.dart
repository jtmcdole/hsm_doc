import 'package:flutter/widgets.dart';
import 'package:hsm_diagram/hsm_diagram.dart';

import '../viewmodel/studio_view_model.dart';
import 'hit_test.dart';
import 'scene_painter.dart';

/// Interactive pan/zoom Blender canvas observing [StudioViewModel].
final class SceneCanvasView extends StatelessWidget {
  /// ViewModel supplying scene state and interaction callbacks.
  final StudioViewModel viewModel;

  /// Controller managing viewport pan and zoom transforms.
  final TransformationController transformationController;

  /// Creates a [SceneCanvasView].
  const SceneCanvasView({
    super.key,
    required this.viewModel,
    required this.transformationController,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF1B1D20),
      child: ListenableBuilder(
        listenable: viewModel,
        builder: (context, _) {
          final scene = viewModel.scene;
          if (scene == null) {
            return const Center(
              child: Text(
                'Enter valid .hsm.yaml to render a statechart.',
                style: TextStyle(color: Color(0xFF9AA4B2)),
              ),
            );
          }

          return InteractiveViewer(
            transformationController: transformationController,
            constrained: false,
            boundaryMargin: const EdgeInsets.all(400),
            minScale: 0.25,
            maxScale: 3.0,
            child: MouseRegion(
              cursor: viewModel.hoveredWireId != null
                  ? SystemMouseCursors.click
                  : SystemMouseCursors.grab,
              onHover: (event) {
                final pos = Vec2(
                  event.localPosition.dx,
                  event.localPosition.dy,
                );
                viewModel.setHoveredWire(hitTestWire(scene, pos));
              },
              onExit: (_) => viewModel.setHoveredWire(null),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) => _handleTap(scene, details.localPosition),
                child: SizedBox(
                  width: scene.canvas.width,
                  height: scene.canvas.height,
                  child: CustomPaint(
                    painter: ScenePainter(
                      scene: scene,
                      showGrid: viewModel.showGrid,
                      hoveredChainGroupId: viewModel.hoveredChainGroupId,
                      selectedCardId: viewModel.selectedCardId,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _handleTap(PositionedScene scene, Offset localPosition) {
    final point = Vec2(localPosition.dx, localPosition.dy);
    final headerHit = hitTestCardHeader(scene, point);
    if (headerHit != null && (!headerHit.isLeaf || headerHit.collapsed)) {
      viewModel.toggleCollapseCard(headerHit.id);
      return;
    }
    final cardHit = hitTestCard(scene, point);
    viewModel.selectCard(cardHit?.id);
  }
}
