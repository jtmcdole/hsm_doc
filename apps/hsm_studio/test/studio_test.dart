import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:hsm_studio/main.dart';
import 'package:hsm_studio/src/data/export_service.dart';
import 'package:hsm_studio/src/data/sample_repository.dart';
import 'package:hsm_studio/src/view/hit_test.dart';
import 'package:hsm_studio/src/view/scene_painter.dart';
import 'package:hsm_studio/src/viewmodel/studio_view_model.dart';

final class _FakeExportService implements FileExportService {
  final List<({String filename, Uint8List bytes, String mimeType})> downloads =
      [];

  @override
  Future<void> downloadBytes({
    required String filename,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    downloads.add((filename: filename, bytes: bytes, mimeType: mimeType));
  }
}

void main() {
  group('StudioViewModel', () {
    late _FakeExportService exporter;
    late StudioViewModel viewModel;

    setUp(() {
      exporter = _FakeExportService();
      viewModel = StudioViewModel(
        samples: const SampleRepository(),
        exportService: exporter,
      );
    });

    tearDown(() {
      viewModel.dispose();
    });

    test('loads DeploymentWorkflow preset cleanly on startup', () {
      expect(viewModel.activePresetId, 'deployment_workflow');
      expect(viewModel.parseError, isNull);
      expect(viewModel.diagnostics, isEmpty);
      expect(viewModel.scene, isNotNull);
      expect(viewModel.scene!.title, 'DeploymentWorkflow');
    });

    test('switches presets, toggles collapse, and preserves last valid scene on parse error', () {
      viewModel.selectPreset('media_session');
      expect(viewModel.scene!.title, 'MediaSession');
      expect(viewModel.diagnostics, isEmpty);

      viewModel.selectPreset('order_pipeline');
      expect(viewModel.scene!.title, 'OrderPipeline');

      viewModel.toggleCollapseCard('fulfillment');
      expect(viewModel.collapsedCardIds, contains('fulfillment'));
      final collapsedIds = {for (final c in viewModel.scene!.cards) c.id};
      expect(collapsedIds, isNot(contains('chargeCard')));

      viewModel.toggleCollapseCard('fulfillment');
      expect(viewModel.collapsedCardIds, isEmpty);

      // Invalid edit sets parseError without blanking the last valid canvas.
      viewModel.updateYaml('machine: [broken');
      expect(viewModel.parseError, isNotNull);
      expect(viewModel.scene, isNotNull);
    });

    test('exports SVG and PNG bytes through FileExportService', () async {
      await viewModel.exportSvg();
      expect(exporter.downloads, hasLength(1));
      expect(exporter.downloads.single.filename, 'DeploymentWorkflow.svg');
      expect(exporter.downloads.single.mimeType, contains('image/svg+xml'));
      expect(utf8.decode(exporter.downloads.single.bytes), startsWith('<svg'));

      await viewModel.exportPng(
        (scene, {required showGrid}) async => Uint8List.fromList([137, 80, 78, 71]),
      );
      expect(exporter.downloads, hasLength(2));
      expect(exporter.downloads.last.filename, 'DeploymentWorkflow.png');
      expect(exporter.downloads.last.mimeType, 'image/png');
    });
  });

  group('Hit testing and ScenePainter', () {
    test('detects wire hits and topmost card header hits', () {
      final viewModel = StudioViewModel(
        samples: const SampleRepository(),
        exportService: _FakeExportService(),
      );
      addTearDown(viewModel.dispose);

      final scene = viewModel.scene!;
      final sampleWire = scene.wires.first;
      final midpoint = sampleWire.segments.first.pointAt(0.5);
      final hitWire = hitTestWire(scene, midpoint);
      expect(hitWire, isNotNull);
      expect(hitWire!.chainGroupId, sampleWire.chainGroupId);

      final sessionCard = scene.cards.firstWhere((c) => c.id == 'session');
      final headerPoint = Vec2(
        sessionCard.rect.left + 20,
        sessionCard.rect.top + 12,
      );
      expect(hitTestCardHeader(scene, headerPoint)?.id, 'session');
      expect(hitTestCard(scene, sessionCard.rect.center), isNotNull);
    });

    testWidgets('renders StudioPage, toggles editor/grid, and paints cleanly', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final exporter = _FakeExportService();
      final viewModel = StudioViewModel(
        samples: const SampleRepository(),
        exportService: exporter,
      );
      addTearDown(viewModel.dispose);

      await tester.pumpWidget(HsmStudioApp(viewModel: viewModel));
      await tester.pumpAndSettle();

      expect(find.text('HSM Studio'), findsOneWidget);
      expect(find.text('SOURCE (.hsm.yaml)'), findsOneWidget);
      expect(find.text('Valid .hsm.yaml (0 errors)'), findsOneWidget);

      await tester.tap(find.text('Hide YAML'));
      await tester.pump();
      expect(find.text('SOURCE (.hsm.yaml)'), findsNothing);

      await tester.tap(find.text('SVG'));
      await tester.pump();
      expect(exporter.downloads, hasLength(1));
    });

    testWidgets('rasterizeSceneToPng produces valid PNG header bytes', (
      tester,
    ) async {
      final viewModel = StudioViewModel(
        samples: const SampleRepository(),
        exportService: _FakeExportService(),
      );
      addTearDown(viewModel.dispose);

      final pngBytes = await tester.runAsync(
        () => rasterizeSceneToPng(
          viewModel.scene!,
          showGrid: true,
          pixelRatio: 1.0,
        ),
      );
      expect(pngBytes, isNotNull);
      expect(pngBytes!.length, greaterThan(100));
      // PNG magic signature: 0x89 P N G
      expect(pngBytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
    });
  });
}
