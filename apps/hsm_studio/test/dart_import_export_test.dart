import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hsm_blueprint_export/hsm_blueprint_export.dart';
import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:hsm_studio/src/data/dart_blueprint_importer.dart';
import 'package:hsm_studio/src/data/dart_blueprint_preprocessor.dart';
import 'package:hsm_studio/src/data/export_service.dart';
import 'package:hsm_studio/src/data/hsm_yaml_shim_source.dart';
import 'package:hsm_studio/src/data/sample_repository.dart';
import 'package:hsm_studio/src/data/studio_storage_stub.dart';
import 'package:hsm_studio/src/view/scene_canvas_view.dart';
import 'package:hsm_studio/src/view/studio_page.dart';
import 'package:hsm_studio/src/viewmodel/studio_view_model.dart';
import 'package:material_ui/material_ui.dart';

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

final class _FakeDartBlueprintImporter implements DartBlueprintImporter {
  final List<String> receivedSources = [];
  DartBlueprintImportResult nextResult;
  int disposeCount = 0;

  _FakeDartBlueprintImporter(this.nextResult);

  @override
  bool get isSupported => true;

  @override
  bool get isInitialized => receivedSources.isNotEmpty;

  @override
  Future<DartBlueprintImportResult> importDart(
    String dartSource, {
    DartImportProgressCallback? onProgress,
  }) async {
    receivedSources.add(dartSource);
    onProgress?.call('Compiling Dart blueprint (Pass 1)...');
    return nextResult;
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
  }
}

void main() {
  group('hsm_yaml_shim_source.dart sync', () {
    test(
      'kHsmYamlShimSource stays byte-identical to packages/hsm_blueprint_export/lib/src/hsm_yaml.dart',
      () {
        final upstream = File(
          '../../packages/hsm_blueprint_export/lib/src/hsm_yaml.dart',
        );
        expect(upstream.existsSync(), isTrue);
        expect(kHsmYamlShimSource, upstream.readAsStringSync());
      },
    );
  });

  group('DartBlueprintPreprocessor', () {
    const preprocessor = DartBlueprintPreprocessor();

    test(
      'preserves guard expressions & lifecycle names while leaving border ports untouched',
      () {
        const yaml = '''
machine: GuardPreserve
initial: idle
states:
  idle:
    entry: _onEnterIdle
    on:
      go: { to: session, entry: warm, guard: "someCount >= 3", action: startSession, kind: external }
  session:
    initial: work
    entryPoints:
      warm: { to: work, guard: "attempts < maxAttempts && isReady" }
    exitPoints:
      done: { to: idle, action: resetCounter }
    states:
      work:
        after:
          15s: { exit: done, guard: "!sensorOk", kind: external }
''';
        final generatedDart = parseHsmYaml(yaml).toDartCode();
        final prepared = preprocessor.prepare(generatedDart);

        expect(
          prepared.userLibrarySource,
          contains("hsmAction('_onEnterIdle')"),
        );
        expect(
          prepared.userLibrarySource,
          contains("hsmGuard('someCount >= 3')"),
        );
        expect(
          prepared.userLibrarySource,
          contains("hsmGuard('attempts < maxAttempts && isReady')"),
        );
        expect(prepared.userLibrarySource, contains("hsmGuard('!sensorOk')"));
        expect(
          prepared.userLibrarySource,
          contains("hsmAction('startSession')"),
        );
        expect(
          prepared.userLibrarySource,
          contains("hsmAction('resetCounter')"),
        );
        // Border port `entry:` and `exit:` inside `.to(...)` MUST remain intact.
        expect(
          prepared.userLibrarySource,
          contains('entry: SessionEntry.warm'),
        );
        expect(prepared.userLibrarySource, contains('exit: SessionExit.done'));
        expect(
          prepared.userLibrarySource,
          contains(
            'hsmResolveUserBlueprint() => createGuardPreserveBlueprint()',
          ),
        );
      },
    );

    test(
      'synthesizes Pass-2 enums for missing dot-shorthand & prefixed enums',
      () {
        const partialSnippet = '''
final blueprint = MachineBlueprint<AuthState, AuthEvent>(
  name: 'PartialAuth',
  root: .composite(
    id: .root,
    initial: .idle,
    children: [
      .composite(
        id: .idle,
        entry: _boot,
        defer: const {.ping},
        on: {
          .login: .to(target: .active, entry: SessionEntry.warm, guard: (_, _) => someCount >= 3),
        },
      ),
      .composite(
        id: .active,
        after: [
          .to(duration: kSessionTimeout, target: .idle),
        ],
      ),
    ],
  ),
);
''';
        final prepared = preprocessor.prepare(partialSnippet);
        expect(prepared.blueprintTypeArgs.state, 'AuthState');
        expect(prepared.blueprintTypeArgs.event, 'AuthEvent');
        expect(prepared.userLibrarySource, contains("hsmAction('_boot')"));
        expect(
          prepared.userLibrarySource,
          contains("hsmGuard('someCount >= 3')"),
        );

        const fakeCompilerError = '''
lib/__user_blueprint.dart:10:40: Error: 'AuthState' isn't a type.
lib/__user_blueprint.dart:10:51: Error: 'AuthEvent' isn't a type.
lib/__user_blueprint.dart:20:46: Error: Undefined name 'SessionEntry'.
lib/__user_blueprint.dart:26:26: Error: Undefined name 'kSessionTimeout'.
''';
        final stubs = preprocessor.synthesizePass2Stubs(
          prepared: prepared,
          errorLog: fakeCompilerError,
        );
        expect(stubs, isNotNull);
        expect(stubs, contains("part of '__user_blueprint.dart';"));
        expect(stubs, contains('enum AuthState {'));
        expect(stubs, contains('root'));
        expect(stubs, contains('idle'));
        expect(stubs, contains('active'));
        expect(stubs, contains('enum AuthEvent {'));
        expect(stubs, contains('login'));
        expect(stubs, contains('ping'));
        expect(stubs, contains('enum SessionEntry { warm }'));
        expect(
          stubs,
          contains('const Duration kSessionTimeout = Duration(seconds: 1);'),
        );
      },
    );

    test(
      'hoists PortMachineBlueprint from main() examples like export_yaml.dart',
      () {
        final exampleCode = File(
          '../../packages/hsm_blueprint_export/example/export_yaml.dart',
        ).readAsStringSync();
        final prepared = preprocessor.prepare(exampleCode);
        expect(prepared.userLibrarySource, isNot(contains("import 'dart:io'")));
        expect(prepared.userLibrarySource, isNot(contains('void main(')));
        expect(
          prepared.userLibrarySource,
          contains('hsmResolveUserBlueprint() => PortMachineBlueprint<'),
        );
      },
    );

    test('extracts YAML between sentinel markers cleanly', () {
      const console =
          'debug noise\n$kHsmYamlStartSentinel\nmachine: Demo\ninitial: a\n'
          'states:\n  a: {}\n$kHsmYamlEndSentinel\ntrailing';
      expect(
        preprocessor.extractYamlFromConsole(console),
        'machine: Demo\ninitial: a\nstates:\n  a: {}\n',
      );
    });
  });

  group('StudioPage Import Dart & Export Dart UI integration', () {
    testWidgets(
      'Export Dart displays HSM 4.0 skeleton with Copy & Download; Import Dart lazily initializes worker and handles diagnostics + success',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final exporter = _FakeExportService();
        final copied = <String>[];
        var factoryCalls = 0;
        final fakeImporter = _FakeDartBlueprintImporter(
          const DartBlueprintImportResult(
            yaml: null,
            diagnostics: ['lib/__user_blueprint.dart:4:1: Error: Expected ;'],
          ),
        );

        final viewport = CanvasViewportController();
        final viewModel = StudioViewModel(
          samples: const SampleRepository(),
          exportService: exporter,
          storage: MemoryStudioStorage(),
          clipboardWriter: (text) async => copied.add(text),
          dartImporterFactory: () {
            factoryCalls++;
            return fakeImporter;
          },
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

        // Worker MUST NOT initialize eagerly on startup.
        expect(factoryCalls, 0);

        // 1. Open Export Dart dialog.
        await tester.tap(find.byKey(const Key('hsm_export_dart')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hsm_export_dart_dialog')), findsOneWidget);
        final codeWidget = tester.widget<SelectableText>(
          find.byKey(const Key('hsm_export_dart_code')),
        );
        expect(codeWidget.data, contains('enum DeploymentWorkflowState'));
        expect(codeWidget.data, contains('enum SessionEntry'));
        expect(codeWidget.data, contains('enum PipelineExit'));

        // Copy & Download from Export Dart dialog.
        await tester.tap(find.byKey(const Key('hsm_export_dart_copy')));
        await tester.pump();
        expect(copied.last, contains('createDeploymentWorkflowBlueprint'));

        await tester.tap(find.byKey(const Key('hsm_export_dart_download')));
        await tester.pump();
        expect(exporter.downloads.last.filename, 'DeploymentWorkflow.dart');

        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();

        // Still zero worker initializations after Export Dart!
        expect(factoryCalls, 0);

        // 2. Open Import Dart dialog & submit failing code -> shows diagnostics.
        await tester.tap(find.byKey(const Key('hsm_import_dart')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hsm_import_dart_dialog')), findsOneWidget);
        expect(factoryCalls, 0);

        await tester.tap(find.byKey(const Key('hsm_import_dart_load_sample')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('hsm_import_dart_submit')));
        await tester.pumpAndSettle();

        // Now lazily initialized exactly once.
        expect(factoryCalls, 1);
        expect(
          find.byKey(const Key('hsm_import_dart_diagnostics')),
          findsOneWidget,
        );
        expect(find.textContaining('Expected ;'), findsOneWidget);

        // 3. Return valid YAML on retry -> modal closes and diagram updates!
        fakeImporter.nextResult = const DartBlueprintImportResult(
          yaml: '''
machine: ImportedFromDart
initial: idle
states:
  idle:
    entry: _onEnterIdle
    after:
      15s: { to: done, guard: "someCount >= 3" }
  done:
    type: final
''',
        );
        await tester.tap(find.byKey(const Key('hsm_import_dart_submit')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('hsm_import_dart_dialog')), findsNothing);
        expect(factoryCalls, 1);
        expect(viewModel.scene?.title, 'ImportedFromDart');
        expect(viewModel.yamlSource, contains('guard: "someCount >= 3"'));
      },
    );
  });
}
