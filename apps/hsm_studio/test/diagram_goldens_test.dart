import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:hsm_studio/src/view/scene_painter.dart';

const _goldenNames = <String>[
  '01_transition_kinds',
  '02_choice_and_junction',
  '03_fork_and_join',
  '04_history_shallow_deep',
  '05_timers_and_completion',
  '06_composite_border_ports',
  '07_parallel_sync_barriers',
  '08_corridor_loopbacks',
  '09_deployment_workflow',
  '10_kitchen_sink',
  '11_corridor_loopbacks_tb',
  '12_deployment_workflow_tb',
  '13_fork_and_join_tb',
];

Future<void> _loadBundledFonts() async {
  Future<ByteData> readFont(String filename) async {
    final bytes = await File('fonts/$filename').readAsBytes();
    return ByteData.sublistView(bytes);
  }

  final sans = FontLoader(ScenePainter.sansFontFamily)
    ..addFont(readFont('DejaVuSans.ttf'))
    ..addFont(readFont('DejaVuSans-Bold.ttf'));
  final mono = FontLoader(ScenePainter.monoFontFamily)
    ..addFont(readFont('DejaVuSansMono.ttf'))
    ..addFont(readFont('DejaVuSansMono-Bold.ttf'));
  await [sans.load(), mono.load()].wait;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await _loadBundledFonts();
  });

  const fixturesDir = '../../packages/hsm_diagram/test/goldens';

  group('Deterministic PNG Diagram Goldens', () {
    for (final name in _goldenNames) {
      testWidgets('matches PNG golden for $name', (tester) async {
        final yamlFile = File('$fixturesDir/$name.hsm.yaml');
        expect(yamlFile.existsSync(), isTrue);

        final doc = parseHsmYaml(
          yamlFile.readAsStringSync(),
          sourceUrl: yamlFile.uri,
        );
        expect(const HsmValidator().validate(doc), isEmpty);
        final scene = const SceneLayouter().layout(doc);

        final size = Size(scene.canvas.width, scene.canvas.height);
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final boundaryKey = GlobalKey();
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: RepaintBoundary(
                key: boundaryKey,
                child: SizedBox(
                  width: size.width,
                  height: size.height,
                  child: CustomPaint(
                    painter: ScenePainter(scene: scene, showGrid: true),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        await expectLater(
          find.byKey(boundaryKey),
          matchesGoldenFile('goldens/png/$name.png'),
        );
      });
    }
  });
}
