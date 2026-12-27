import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:hsm_studio/src/data/export_service.dart';
import 'package:hsm_studio/src/data/sample_repository.dart';
import 'package:hsm_studio/src/data/studio_storage_stub.dart';
import 'package:hsm_studio/src/view/hit_test.dart';
import 'package:hsm_studio/src/view/scene_canvas_view.dart';
import 'package:hsm_studio/src/view/studio_page.dart';
import 'package:hsm_studio/src/viewmodel/studio_view_model.dart';
import 'package:material_ui/material_ui.dart';

final class _FakeExportService implements FileExportService {
  final List<String> filenames = [];
  final List<Uint8List> copiedPngs = [];

  @override
  Future<void> downloadBytes({
    required String filename,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    filenames.add(filename);
  }

  @override
  Future<void> copyPngToClipboard(
    Future<Uint8List> Function() encodePng,
  ) async {
    copiedPngs.add(await encodePng());
  }
}

void main() {
  group('Mobile canvas-first StudioPage (390x844 & 360x740)', () {
    testWidgets(
      'renders compact mobile header with zero overflow, canvas-only initial view, and overflow menu',
      (tester) async {
        for (final size in const [Size(390, 844), Size(360, 740)]) {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1.0;

          final exporter = _FakeExportService();
          final viewport = CanvasViewportController();
          final viewModel = StudioViewModel(
            samples: const SampleRepository(),
            exportService: exporter,
            storage: MemoryStudioStorage(),
          );

          await tester.pumpWidget(
            MaterialApp(
              home: StudioPage(
                viewModel: viewModel,
                viewportController: viewport,
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Zero RenderFlex overflow errors.
          expect(tester.takeException(), isNull);

          // Mobile top bar and full-screen canvas are visible; desktop split
          // and YAML editor are hidden until the slide-out drawer opens.
          expect(find.byKey(const Key('hsm_mobile_top_bar')), findsOneWidget);
          expect(find.byKey(const Key('hsm_scene_canvas')), findsOneWidget);
          expect(find.byKey(const Key('hsm_split_divider')), findsNothing);
          expect(find.byKey(const Key('hsm_yaml_editor_field')), findsNothing);
          expect(find.byKey(const Key('hsm_mobile_yaml_badge')), findsNothing);

          // Overflow menu exposes secondary actions cleanly.
          await tester.tap(find.byKey(const Key('hsm_mobile_overflow_menu')));
          await tester.pumpAndSettle();
          expect(find.text('Share Link'), findsOneWidget);
          expect(find.text('Copy SVG'), findsOneWidget);
          expect(find.text('Copy PNG'), findsOneWidget);
          expect(find.text('Download SVG'), findsOneWidget);
          expect(find.text('Reset 100%'), findsOneWidget);
          await tester.tap(find.text('Download SVG'));
          await tester.pumpAndSettle();
          expect(exporter.filenames, ['DeploymentWorkflow.svg']);

          await tester.pumpWidget(const SizedBox.shrink());
          viewport.dispose();
          viewModel.dispose();
        }
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      },
    );

    testWidgets(
      'opens slide-out YAML drawer, shows mobile coding strip, preserves edits on close, and shows diagnostic badge',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final viewport = CanvasViewportController();
        final viewModel = StudioViewModel(
          samples: const SampleRepository(),
          exportService: _FakeExportService(),
          storage: MemoryStudioStorage(),
        );
        addTearDown(() {
          viewport.dispose();
          viewModel.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: StudioPage(
              viewModel: viewModel,
              viewportController: viewport,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Editor hidden initially.
        expect(find.byKey(const Key('hsm_yaml_editor_field')), findsNothing);

        // Tap YAML button -> drawer slides open.
        await tester.tap(find.byKey(const Key('hsm_mobile_yaml_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hsm_mobile_yaml_drawer')), findsOneWidget);
        expect(find.byKey(const Key('hsm_yaml_editor_field')), findsOneWidget);

        // Focus editor -> compact mobile coding symbol strip appears.
        final editorTopLeft = tester.getTopLeft(
          find.byKey(const Key('hsm_yaml_editor_field')),
        );
        await tester.tapAt(editorTopLeft + const Offset(16, 12));
        await tester.pump();
        expect(
          find.byKey(const Key('hsm_mobile_coding_strip')),
          findsOneWidget,
        );

        // Edit YAML inside the drawer.
        final field = tester.widget<TextField>(
          find.byKey(const Key('hsm_yaml_editor_field')),
        );
        const editedYaml = '''
machine: MobileEdited
initial: ready
states:
  ready:
    on:
      eventName: done
  done:
    on:
      EventName: ready
''';
        field.controller!.text = editedYaml;
        field.onChanged!(editedYaml);
        await tester.pump();

        // Close drawer via Done button -> canvas shows updated scene & warning
        // badge dot appears on the YAML button; editor hides again.
        await tester.tap(find.byKey(const Key('hsm_mobile_drawer_close')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hsm_yaml_editor_field')), findsNothing);
        expect(viewModel.scene!.title, 'MobileEdited');
        expect(viewModel.warningCount, greaterThanOrEqualTo(1));
        expect(find.byKey(const Key('hsm_mobile_yaml_badge')), findsOneWidget);

        // Re-opening drawer preserves the edited YAML text.
        await tester.tap(find.byKey(const Key('hsm_mobile_yaml_button')));
        await tester.pumpAndSettle();
        final reopenedField = tester.widget<TextField>(
          find.byKey(const Key('hsm_yaml_editor_field')),
        );
        expect(reopenedField.controller!.text, editedYaml);
      },
    );

    testWidgets(
      'single tap shows selection chip with Edit YAML and double-tap opens drawer and jumps to target line',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final viewport = CanvasViewportController();
        final viewModel = StudioViewModel(
          samples: const SampleRepository(),
          exportService: _FakeExportService(),
          storage: MemoryStudioStorage(),
        );
        addTearDown(() {
          viewport.dispose();
          viewModel.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: StudioPage(
              viewModel: viewModel,
              viewportController: viewport,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final idleCard = viewModel.scene!.cards.firstWhere(
          (c) => c.id == 'idle',
        );
        // Position `idle` squarely inside the 390x844 mobile viewport at 1:1.
        viewport.setTransform(
          scale: 1.0,
          translation: Offset(
            -idleCard.rect.left + 24,
            -idleCard.rect.top + 24,
          ),
        );
        await tester.pump();

        final canvasTopLeft = tester.getTopLeft(
          find.byKey(const Key('hsm_scene_canvas')),
        );
        final idleHeaderGlobal = canvasTopLeft + const Offset(44, 36);

        // Single tap pins selection and reveals bottom Selection Chip.
        await tester.tapAt(idleHeaderGlobal);
        await tester.pump();
        expect(viewModel.pinnedSourceKey, 'state:idle');
        expect(
          find.byKey(const Key('hsm_mobile_selection_chip')),
          findsOneWidget,
        );
        expect(find.text('State · idle'), findsOneWidget);

        // Tapping `Edit YAML` opens drawer and jumps straight to state:idle.
        await tester.tap(find.byKey(const Key('hsm_mobile_edit_yaml_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hsm_yaml_editor_field')), findsOneWidget);
        final idleSpan = viewModel.spanIndex.lookup('state:idle')!;
        expect(viewModel.pendingJump!.keyLine, idleSpan.keyLine);
        final editorField = tester.widget<TextField>(
          find.byKey(const Key('hsm_yaml_editor_field')),
        );
        expect(
          editorField.controller!.selection.baseOffset,
          idleSpan.startOffset,
        );

        // Close drawer, then double-tap a handler pill (`warmStart`).
        await tester.tap(find.byKey(const Key('hsm_mobile_drawer_close')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hsm_yaml_editor_field')), findsNothing);

        final warmRow = idleCard.handlerRows.firstWhere(
          (r) => r.sourceKey == 'state:idle#on:warmStart',
        );
        final warmGlobal =
            canvasTopLeft +
            viewport.translation +
            Offset(warmRow.rect.centerX, warmRow.rect.centerY);
        await tester.tapAt(warmGlobal);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(warmGlobal);
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('hsm_yaml_editor_field')), findsOneWidget);
        final warmSpan = viewModel.spanIndex.lookup('state:idle#on:warmStart')!;
        expect(viewModel.pendingJump!.keyLine, warmSpan.keyLine);
        expect(
          editorField.controller!.selection.baseOffset,
          warmSpan.startOffset,
        );
      },
    );

    testWidgets(
      'supports 1-finger touch pan and 2-finger pinch zoom without jump on lifting one finger',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final viewport = CanvasViewportController();
        final viewModel = StudioViewModel(
          samples: const SampleRepository(),
          exportService: _FakeExportService(),
          storage: MemoryStudioStorage(),
        );
        addTearDown(() {
          viewport.dispose();
          viewModel.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: StudioPage(
              viewModel: viewModel,
              viewportController: viewport,
            ),
          ),
        );
        await tester.pumpAndSettle();

        viewport.setTransform(scale: 1.0, translation: const Offset(40, 60));
        await tester.pump();

        // 1-finger touch pan (move past touch slop, then pan across canvas).
        final center = tester.getCenter(
          find.byKey(const Key('hsm_scene_canvas')),
        );
        final drag = await tester.startGesture(
          center,
          kind: PointerDeviceKind.touch,
        );
        await drag.moveBy(const Offset(24, 0));
        await tester.pump();
        await drag.moveBy(const Offset(50, -30));
        await tester.pump();
        await drag.up();
        await tester.pump();
        expect(viewport.scale, closeTo(1.0, 0.01));
        expect(viewport.translation.dx, greaterThan(70));
        expect(viewport.translation.dy, lessThan(45));

        // 2-finger pinch zoom + lift 1 finger without jumping camera.
        final p1 = await tester.startGesture(
          center + const Offset(-40, 0),
          kind: PointerDeviceKind.touch,
        );
        final p2 = await tester.startGesture(
          center + const Offset(40, 0),
          kind: PointerDeviceKind.touch,
        );
        await tester.pump();
        await p1.moveBy(const Offset(-40, 0));
        await p2.moveBy(const Offset(40, 0));
        await tester.pump();
        final zoomedScale = viewport.scale;
        final translationBeforeLift = viewport.translation;
        expect(zoomedScale, greaterThan(1.3));

        // Lift finger 2 and gently move finger 1 by 5px: camera must NOT snap.
        await p2.up();
        await tester.pump();
        await p1.moveBy(const Offset(5, 0));
        await tester.pump();
        await p1.up();
        await tester.pump();

        expect(viewport.scale, closeTo(zoomedScale, 0.05));
        expect(
          (viewport.translation - translationBeforeLift).distance,
          lessThan(25.0),
        );
      },
    );

    testWidgets(
      'auto-defaults to TB in portrait and flips to LR on landscape rotation without mutating YAML',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final viewport = CanvasViewportController();
        final viewModel = StudioViewModel(
          samples: const SampleRepository(),
          exportService: _FakeExportService(),
          storage: MemoryStudioStorage(),
        );
        addTearDown(() {
          viewport.dispose();
          viewModel.dispose();
        });

        final initialYaml = viewModel.yamlSource;

        await tester.pumpWidget(
          MaterialApp(
            home: StudioPage(
              viewModel: viewModel,
              viewportController: viewport,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Portrait 390x844 defaults non-destructively to TB without editing YAML.
        expect(viewModel.userDirectionOverride, isNull);
        expect(viewModel.effectiveDirection, LayoutDirection.tb);
        expect(viewModel.yamlSource, initialYaml);
        final portraitScene = viewModel.scene!;
        expect(
          portraitScene.canvas.height,
          greaterThan(portraitScene.canvas.width),
        );

        // Rotate viewport to landscape 844x390 -> automatically flips to LR & fits.
        tester.view.physicalSize = const Size(844, 390);
        await tester.pumpAndSettle();

        expect(viewModel.userDirectionOverride, isNull);
        expect(viewModel.effectiveDirection, LayoutDirection.lr);
        expect(viewModel.yamlSource, initialYaml);
        final landscapeScene = viewModel.scene!;
        expect(
          landscapeScene.canvas.width,
          greaterThan(landscapeScene.canvas.height),
        );
        expect(viewport.scale, greaterThan(0.0));
        expect(viewport.scale, lessThanOrEqualTo(1.0));

        // Explicitly tapping TB locks userDirectionOverride without mutating YAML.
        await tester.tap(find.byKey(const Key('hsm_dir_tb')));
        await tester.pumpAndSettle();
        expect(viewModel.userDirectionOverride, LayoutDirection.tb);
        expect(viewModel.effectiveDirection, LayoutDirection.tb);
        expect(viewModel.yamlSource, initialYaml);

        // Rotating portrait -> landscape keeps explicit TB override locked.
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        tester.view.physicalSize = const Size(844, 390);
        await tester.pumpAndSettle();
        expect(viewModel.userDirectionOverride, LayoutDirection.tb);
        expect(viewModel.effectiveDirection, LayoutDirection.tb);
        expect(viewModel.yamlSource, initialYaml);
      },
    );

    testWidgets(
      'preserves manual zoom level across orientation flips until Fit resets auto-fit',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final viewport = CanvasViewportController();
        final viewModel = StudioViewModel(
          samples: const SampleRepository(),
          exportService: _FakeExportService(),
          storage: MemoryStudioStorage(),
        );
        addTearDown(() {
          viewport.dispose();
          viewModel.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: StudioPage(
              viewModel: viewModel,
              viewportController: viewport,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(viewModel.effectiveDirection, LayoutDirection.tb);
        expect(viewport.hasManualZoom, isFalse);

        // User zooms in manually (e.g. pinch / zoom controls) to ~1.8x.
        viewport.setTransform(
          scale: 1.8,
          translation: viewport.translation,
          manualZoom: true,
        );
        await tester.pump();
        expect(viewport.hasManualZoom, isTrue);

        // Rotate portrait -> landscape (TB -> LR): exact 1.8x zoom is preserved!
        tester.view.physicalSize = const Size(844, 390);
        await tester.pumpAndSettle();
        expect(viewModel.effectiveDirection, LayoutDirection.lr);
        expect(viewport.scale, closeTo(1.8, 1e-4));
        expect(viewport.hasManualZoom, isTrue);

        // Rotate landscape -> portrait (LR -> TB): exact 1.8x zoom still preserved!
        tester.view.physicalSize = const Size(390, 844);
        await tester.pumpAndSettle();
        expect(viewModel.effectiveDirection, LayoutDirection.tb);
        expect(viewport.scale, closeTo(1.8, 1e-4));

        // Explicitly toggling LR <-> TB via toolbar also preserves exact 1.8x zoom!
        await tester.tap(find.byKey(const Key('hsm_dir_lr')));
        await tester.pumpAndSettle();
        expect(viewModel.effectiveDirection, LayoutDirection.lr);
        expect(viewport.scale, closeTo(1.8, 1e-4));

        await tester.tap(find.byKey(const Key('hsm_dir_tb')));
        await tester.pumpAndSettle();
        expect(viewModel.effectiveDirection, LayoutDirection.tb);
        expect(viewport.scale, closeTo(1.8, 1e-4));

        // Tapping Fit re-enables auto-fit mode so subsequent toggles/rotations fit again.
        await tester.tap(find.byKey(const Key('hsm_zoom_fit')));
        await tester.pumpAndSettle();
        expect(viewport.hasManualZoom, isFalse);
        expect(viewport.scale, lessThan(1.0));

        await tester.tap(find.byKey(const Key('hsm_dir_lr')));
        await tester.pumpAndSettle();
        expect(viewModel.effectiveDirection, LayoutDirection.lr);
        expect(viewport.scale, lessThanOrEqualTo(1.0));
        expect(viewport.hasManualZoom, isFalse);
      },
    );

    test(
      'hitTestScene applies expanded 18px touch tolerance vs 8px mouse tolerance',
      () {
        const simpleYaml = '''
machine: TwoStates
initial: a
states:
  a:
    on:
      go: b
  b:
''';
        final scene = const SceneLayouter().layout(parseHsmYaml(simpleYaml));
        final wire = scene.wires.firstWhere(
          (w) => w.sourceKey == 'state:a#on:go',
        );
        final mid = wire.segments.first.pointAt(0.5);
        final offsetPt = Vec2(mid.x, mid.y - 13.0);

        final mouseHit = hitTestScene(
          scene,
          offsetPt,
          zoomScale: 1.0,
          isTouch: false,
        );
        final touchHit = hitTestScene(
          scene,
          offsetPt,
          zoomScale: 1.0,
          isTouch: true,
        );
        expect(mouseHit, isNull);
        expect(touchHit?.wireId, wire.id);
        expect(touchHit?.sourceKey, 'state:a#on:go');
      },
    );
  });
}
