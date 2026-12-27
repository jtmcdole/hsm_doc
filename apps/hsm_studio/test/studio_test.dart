import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:hsm_studio/src/data/export_service.dart';
import 'package:hsm_studio/src/data/gzip_codec.dart';
import 'package:hsm_studio/src/data/sample_repository.dart';
import 'package:hsm_studio/src/data/studio_storage_stub.dart';
import 'package:hsm_studio/src/view/hit_test.dart';
import 'package:hsm_studio/src/view/scene_canvas_view.dart';
import 'package:hsm_studio/src/view/scene_painter.dart';
import 'package:hsm_studio/src/view/studio_page.dart';
import 'package:hsm_studio/src/viewmodel/studio_view_model.dart';
import 'package:material_ui/material_ui.dart';

final class _FakeExportService implements FileExportService {
  final List<({String filename, Uint8List bytes, String mimeType})> downloads =
      [];
  final List<Uint8List> copiedPngs = [];
  Object? copyPngError;

  @override
  Future<void> downloadBytes({
    required String filename,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    downloads.add((filename: filename, bytes: bytes, mimeType: mimeType));
  }

  @override
  Future<void> copyPngToClipboard(
    Future<Uint8List> Function() encodePng,
  ) async {
    if (copyPngError case final err?) {
      throw err;
    }
    copiedPngs.add(await encodePng());
  }
}

void main() {
  group('Native GZip codec & #code= share link round-trip', () {
    test(
      'round-trips arbitrary YAML through gzipCompress / gzipDecompress and #code= fragment',
      () async {
        final sample = const SampleRepository().findById('kitchen_sink').yaml;
        final rawBytes = Uint8List.fromList(utf8.encode(sample));
        final compressed = await gzipCompress(rawBytes);
        expect(compressed.length, lessThan(rawBytes.length));
        final decompressed = await gzipDecompress(compressed);
        expect(utf8.decode(decompressed), sample);

        final fragment = await encodeShareFragment(sample);
        expect(fragment, startsWith('code='));
        expect(
          fragment.substring(shareHashPrefix.length),
          isNot(contains('=')),
        );
        expect(await decodeShareFragment('#$fragment'), sample);
        expect(await decodeShareFragment(fragment), sample);
        expect(await decodeShareFragment('#other=123'), isNull);
        expect(await decodeShareFragment('#code=!!!not-gzip!!!'), isNull);
      },
    );
  });

  group('StudioViewModel live HSM 4.0 linting, persistence, and exports', () {
    late _FakeExportService exporter;
    late MemoryStudioStorage storage;
    late List<String> copied;
    late StudioViewModel viewModel;

    setUp(() {
      exporter = _FakeExportService();
      storage = MemoryStudioStorage();
      copied = [];
      viewModel = StudioViewModel(
        samples: const SampleRepository(),
        exportService: exporter,
        storage: storage,
        clipboardWriter: (text) async => copied.add(text),
        draftSaveDebounce: const Duration(milliseconds: 20),
      );
    });

    tearDown(() {
      viewModel.dispose();
    });

    test(
      'loads DeploymentWorkflow preset cleanly with all 8 golden presets available',
      () {
        expect(viewModel.presets, hasLength(8));
        expect(viewModel.activePresetId, 'deployment_workflow');
        expect(viewModel.hasErrors, isFalse);
        expect(viewModel.diagnostics, isEmpty);
        expect(viewModel.scene, isNotNull);
        expect(viewModel.scene!.title, 'DeploymentWorkflow');
      },
    );

    test(
      'boots from #code= share link first, then localStorage draft, else default',
      () async {
        final forkYaml = const SampleRepository()
            .findById('fork_and_join')
            .yaml;
        final fragment = await encodeShareFragment(forkYaml);

        final hashStorage = MemoryStudioStorage(
          draft: 'machine: IgnoredDraft\nstates:\n  a:',
          hash: '#$fragment',
        );
        final vmFromHash = StudioViewModel(
          samples: const SampleRepository(),
          exportService: exporter,
          storage: hashStorage,
        );
        addTearDown(vmFromHash.dispose);
        await vmFromHash.bootstrap();
        expect(vmFromHash.scene!.title, 'ForkAndJoin');

        final draftStorage = MemoryStudioStorage(
          draft: 'machine: RestoredDraft\ninitial: a\nstates:\n  a:',
        );
        final vmFromDraft = StudioViewModel(
          samples: const SampleRepository(),
          exportService: exporter,
          storage: draftStorage,
        );
        addTearDown(vmFromDraft.dispose);
        await vmFromDraft.bootstrap();
        expect(vmFromDraft.scene!.title, 'RestoredDraft');
      },
    );

    test(
      'updates live scene on warning-only case-drift typo, but retains last valid scene on HSM 4.0 error',
      () {
        // 1. Warning-only typo (EventName vs eventName) STILL updates the scene!
        const warningYaml = '''
machine: TypoWarningDemo
initial: alpha
states:
  alpha:
    on:
      eventName: beta
  beta:
    on:
      EventName: alpha
''';
        viewModel.updateYaml(warningYaml);
        expect(viewModel.hasErrors, isFalse);
        expect(viewModel.warningCount, greaterThanOrEqualTo(1));
        expect(viewModel.showingStaleScene, isFalse);
        expect(viewModel.scene!.title, 'TypoWarningDemo');
        expect(
          viewModel.diagnostics.any(
            (d) =>
                d.severity == .warning &&
                d.message.contains("'EventName'") &&
                d.message.contains("'eventName'"),
          ),
          isTrue,
        );

        final lastGoodScene = viewModel.scene!;

        // 2. Real HSM 4.0 Fork semantic error retains last valid scene!
        const badForkYaml = '''
machine: BrokenFork
initial: s0
states:
  s0:
    on:
      go: badFork
  badFork:
    type: fork
    targets:
      - a1
      - a2
  par:
    type: parallel
    regions:
      r1:
        initial: a1
        states:
          a1:
          a2:
      r2:
        initial: b1
        states:
          b1:
''';
        viewModel.updateYaml(badForkYaml);
        expect(viewModel.hasErrors, isTrue);
        expect(viewModel.showingStaleScene, isTrue);
        expect(identical(viewModel.scene, lastGoodScene), isTrue);
        expect(viewModel.scene!.title, 'TypoWarningDemo');
      },
    );

    test(
      'toggles LR/TB live, copies share link & SVG, and downloads SVG/PNG',
      () async {
        expect(viewModel.effectiveDirection, LayoutDirection.lr);
        viewModel.setDirection(.tb);
        expect(viewModel.effectiveDirection, LayoutDirection.tb);
        expect(
          viewModel.scene!.canvas.height,
          greaterThan(viewModel.scene!.canvas.width),
        );

        final shareUrl = await viewModel.copyShareLink();
        expect(shareUrl, contains('#code='));
        expect(copied.last, shareUrl);

        await viewModel.copySvg();
        expect(copied.last, startsWith('<svg'));

        await viewModel.exportSvg();
        expect(exporter.downloads, hasLength(1));
        expect(exporter.downloads.single.filename, 'DeploymentWorkflow.svg');

        await viewModel.exportPng(
          (scene, {required showGrid}) async =>
              Uint8List.fromList([137, 80, 78, 71]),
        );
        expect(exporter.downloads, hasLength(2));
        expect(exporter.downloads.last.filename, 'DeploymentWorkflow.png');

        // Debounced draft write fires after 20ms.
        viewModel.updateYaml('machine: SavedDraft\ninitial: a\nstates:\n  a:');
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(storage.readDraft(), contains('SavedDraft'));
      },
    );
  });

  group('Spotlight rules, priority hit-testing, and fixed-zoom auto-pan', () {
    test(
      'state/lifecycle spotlight uses rim-only glow at 100% opacity; transition dims unrelated wires to 0.28',
      () {
        final viewModel = StudioViewModel(
          samples: const SampleRepository(),
          exportService: _FakeExportService(),
          storage: MemoryStudioStorage(),
        );
        addTearDown(viewModel.dispose);
        final scene = viewModel.scene!;

        // State & lifecycle keys keep ALL wires at 100% opacity and glow only that card's rim.
        for (final key in ['state:session', 'state:session#entry']) {
          final stateSpot = SpotlightState.resolve(scene, key);
          expect(stateSpot.isStateRimMode, isTrue);
          expect(stateSpot.dimUnrelatedWires, isFalse);
          for (final wire in scene.wires) {
            expect(stateSpot.wireOpacity(wire), 1.0);
          }
          final sessionCard = scene.cards.firstWhere((c) => c.id == 'session');
          final idleCard = scene.cards.firstWhere((c) => c.id == 'idle');
          expect(stateSpot.glowsCardRim(sessionCard), isTrue);
          expect(stateSpot.glowsCardRim(idleCard), isFalse);
        }

        // Single-segment transition dims unrelated wires to 0.28 and glows ONLY that exact segment.
        final coldStartSpot = SpotlightState.resolve(
          scene,
          'state:idle#on:coldStart',
        );
        expect(coldStartSpot.isStateRimMode, isFalse);
        expect(coldStartSpot.dimUnrelatedWires, isTrue);
        expect(coldStartSpot.highlightedWireIds, hasLength(1));

        final coldWire = scene.wires.firstWhere(
          (w) => w.sourceKey == 'state:idle#on:coldStart',
        );
        final coldBranch0Wire = scene.wires.firstWhere(
          (w) => w.sourceKey == 'state:session#entryPoint:cold#0',
        );
        expect(coldStartSpot.wireOpacity(coldWire), 1.0);
        expect(coldStartSpot.glowsWire(coldWire), isTrue);
        // Strict 1:1: next hop across the port is dimmed to 0.28!
        expect(coldStartSpot.wireOpacity(coldBranch0Wire), 0.28);
        expect(coldStartSpot.glowsWire(coldBranch0Wire), isFalse);
      },
    );

    test(
      'hitTestScene prioritizes pills/ports -> wires -> innermost card and computes fixed-zoom auto-pan',
      () {
        final viewModel = StudioViewModel(
          samples: const SampleRepository(),
          exportService: _FakeExportService(),
          storage: MemoryStudioStorage(),
        );
        addTearDown(viewModel.dispose);
        final scene = viewModel.scene!;

        // Pill priority inside idle card.
        final idleCard = scene.cards.firstWhere((c) => c.id == 'idle');
        final warmRow = idleCard.handlerRows.firstWhere(
          (r) => r.sourceKey == 'state:idle#on:warmStart',
        );
        final pillHit = hitTestScene(scene, warmRow.rect.center);
        expect(pillHit?.kind, CanvasHitKind.pillOrPort);
        expect(pillHit?.sourceKey, 'state:idle#on:warmStart');

        // Fixed-zoom auto-pan brings an off-screen card into the 48px safe margin without changing scale.
        final viewport = CanvasViewportController()
          ..setViewportSize(const Size(600, 400))
          ..setTransform(scale: 1.25, translation: Offset.zero);
        final deployedBounds = boundsForSourceKey(scene, 'state:deployed')!;
        final delta = viewport.computeAutoPanDelta(deployedBounds);
        expect(delta, isNotNull);
        viewport.panBy(delta!);
        expect(viewport.scale, 1.25);
        expect(viewport.computeAutoPanDelta(deployedBounds), isNull);
      },
    );
  });

  group('StudioPage widget interactions & Ctrl+Click / Double-Click jump-and-fade', () {
    testWidgets(
      'renders two-pane IDE, switches LR/TB, and jumps to editor on Ctrl+Click and Double-Click',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final exporter = _FakeExportService();
        final viewport = CanvasViewportController();
        final viewModel = StudioViewModel(
          samples: const SampleRepository(),
          exportService: exporter,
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

        expect(find.text('HSM Studio'), findsOneWidget);
        expect(find.text('YAML SOURCE'), findsOneWidget);
        expect(
          find.text('HSM 4.0 Valid (0 errors, 0 warnings)'),
          findsOneWidget,
        );

        // Position canvas at 1:1 origin so scene coordinates == canvas local coordinates.
        viewport.setTransform(scale: 1.0, translation: Offset.zero);
        await tester.pump();

        final canvasTopLeft = tester.getTopLeft(
          find.byKey(const Key('hsm_scene_canvas')),
        );
        final idleCard = viewModel.scene!.cards.firstWhere(
          (c) => c.id == 'idle',
        );
        final idleHeaderGlobal =
            canvasTopLeft +
            Offset(idleCard.rect.left + 24, idleCard.rect.top + 14);

        // Plain single click pins selection without triggering editor jump.
        await tester.tapAt(idleHeaderGlobal);
        await tester.pump();
        expect(viewModel.pinnedSourceKey, 'state:idle');
        expect(viewModel.pendingJump, isNull);

        // Ctrl+Click triggers jump-and-fade directly to state:idle!
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.tapAt(idleHeaderGlobal);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump(const Duration(milliseconds: 250));
        expect(viewModel.pendingJump, isNotNull);
        final ctrlJumpSeq = viewModel.pendingJump!.sequence;
        expect(
          viewModel.pendingJump!.keyLine,
          viewModel.spanIndex.lookup('state:idle')!.keyLine,
        );

        // Double-Click on a handler pill jumps directly to that handler line!
        final warmRow = idleCard.handlerRows.firstWhere(
          (r) => r.sourceKey == 'state:idle#on:warmStart',
        );
        final warmGlobal =
            canvasTopLeft + Offset(warmRow.rect.centerX, warmRow.rect.centerY);
        await tester.tapAt(warmGlobal);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(warmGlobal);
        await tester.pumpAndSettle();
        expect(viewModel.pendingJump!.sequence, greaterThan(ctrlJumpSeq));
        expect(
          viewModel.pendingJump!.keyLine,
          viewModel.spanIndex.lookup('state:idle#on:warmStart')!.keyLine,
        );

        // Toggle TB direction via toolbar.
        await tester.tap(find.byKey(const Key('hsm_dir_tb')));
        await tester.pumpAndSettle();
        expect(viewModel.effectiveDirection, LayoutDirection.tb);

        // Download SVG button triggers FileExportService.
        await tester.tap(find.byKey(const Key('hsm_download_svg')));
        await tester.pump();
        expect(exporter.downloads, hasLength(1));
      },
    );

    testWidgets(
      'rasterizeSceneToPng produces full-bounds 2x PNG and clamps tall diagrams within 8192px',
      (tester) async {
        final viewModel = StudioViewModel(
          samples: const SampleRepository(),
          exportService: _FakeExportService(),
          storage: MemoryStudioStorage(),
        );
        addTearDown(viewModel.dispose);

        final standardScene = viewModel.scene!;
        expect(computeEffectivePngPixelRatio(standardScene), 2.0);

        final pngBytes = await tester.runAsync(
          () => rasterizeSceneToPng(standardScene, showGrid: true),
        );
        expect(pngBytes, isNotNull);
        expect(pngBytes!.length, greaterThan(100));
        expect(pngBytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);

        // Verify decoded PNG matches full 2x scene bounds (never viewport-clipped).
        final decoded = await tester.runAsync(() async {
          final codec = await ui.instantiateImageCodec(pngBytes);
          final frame = await codec.getNextFrame();
          final img = frame.image;
          final dims = (img.width, img.height);
          img.dispose();
          codec.dispose();
          return dims;
        });
        expect(decoded!.$1, (standardScene.canvas.width * 2.0).round());
        expect(decoded.$2, (standardScene.canvas.height * 2.0).round());

        // Synthetic tall scene exceeding 8192px at 2.0x scales down proportionally.
        final tallScene = PositionedScene(
          title: 'TallCasterConnection',
          canvas: const SceneCanvas(width: 1400, height: 6500),
          cards: standardScene.cards,
          wires: standardScene.wires,
          sockets: standardScene.sockets,
        );
        final clampedRatio = computeEffectivePngPixelRatio(tallScene);
        expect(clampedRatio, lessThan(2.0));
        expect(
          (tallScene.canvas.height * clampedRatio).round(),
          lessThanOrEqualTo(kMaxPngDimensionPx),
        );

        // Rasterize with a tight maxDimensionPx cap to verify clamping end-to-end.
        final cappedBytes = await tester.runAsync(
          () => rasterizeSceneToPng(
            standardScene,
            showGrid: true,
            pixelRatio: 2.0,
            maxDimensionPx: 512,
          ),
        );
        expect(cappedBytes!.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
        final cappedDims = await tester.runAsync(() async {
          final codec = await ui.instantiateImageCodec(cappedBytes);
          final frame = await codec.getNextFrame();
          final img = frame.image;
          final dims = (img.width, img.height);
          img.dispose();
          codec.dispose();
          return dims;
        });
        expect(cappedDims!.$1, lessThanOrEqualTo(512));
        expect(cappedDims.$2, lessThanOrEqualTo(512));
      },
    );

    testWidgets(
      'Copy PNG button writes valid PNG bytes to clipboard and shows snackbar confirmation and error fallback',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final exporter = _FakeExportService();
        final viewport = CanvasViewportController();
        final viewModel = StudioViewModel(
          samples: const SampleRepository(),
          exportService: exporter,
          storage: MemoryStudioStorage(),
        );
        addTearDown(() {
          viewport.dispose();
          viewModel.dispose();
        });

        // Pre-encode real full-diagram PNG bytes via rasterizeSceneToPng so
        // the widget test validates authentic PNG output cleanly under fakeAsync.
        final realPng = (await tester.runAsync(
          () => rasterizeSceneToPng(viewModel.scene!, showGrid: true),
        ))!;
        expect(realPng.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);

        await tester.pumpWidget(
          MaterialApp(
            home: StudioPage(
              viewModel: viewModel,
              viewportController: viewport,
              pngRasterizer: (scene, {required showGrid}) async => realPng,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Copy PNG button is icon-only (no toolbar text label) and matches
        // Copy SVG's exact dimensions at 1440px.
        final copyPngFinder = find.byTooltip('Copy PNG');
        final copySvgFinder = find.byTooltip('Copy SVG');
        expect(copyPngFinder, findsOneWidget);
        expect(copySvgFinder, findsOneWidget);
        expect(find.text('Copy PNG'), findsNothing);
        expect(tester.getSize(copyPngFinder), tester.getSize(copySvgFinder));

        await tester.tap(copyPngFinder);
        await tester.pumpAndSettle();

        expect(exporter.copiedPngs, hasLength(1));
        expect(exporter.copiedPngs.single.sublist(0, 4), [
          0x89,
          0x50,
          0x4E,
          0x47,
        ]);
        expect(find.byKey(const Key('hsm_copy_png_snackbar')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('hsm_copy_png_snackbar')),
            matching: find.textContaining('Copied PNG to clipboard'),
          ),
          findsOneWidget,
        );

        // When clipboard image write is blocked, surface a clear snackbar.
        exporter.copyPngError = const ClipboardExportException(
          'Browser blocked clipboard image access.',
        );
        await tester.tap(copyPngFinder);
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(const Key('hsm_copy_png_snackbar')),
            matching: find.textContaining(
              'Browser blocked clipboard image access.',
            ),
          ),
          findsOneWidget,
        );
      },
    );
  });
}
