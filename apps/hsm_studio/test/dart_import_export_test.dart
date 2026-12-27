import 'dart:convert';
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
import 'package:hsm_studio/src/view/editor_theme.dart';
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

  @override
  Future<void> copyPngToClipboard(
    Future<Uint8List> Function() encodePng,
  ) async {
    await encodePng();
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
          contains("hsmAction('onEnterIdle')"),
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
      'proactively synthesizes same-library blueprint enums and Pass-2 stubs for extra missing symbols',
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
        // Proactively synthesized directly inside the same library (no `part`).
        expect(
          prepared.userLibrarySource,
          isNot(contains("part '__stubs.dart'")),
        );
        expect(prepared.userLibrarySource, contains('enum AuthState {'));
        expect(prepared.userLibrarySource, contains('enum AuthEvent {'));
        expect(
          prepared.proactiveEnums['AuthState'],
          containsAll(['root', 'idle', 'active']),
        );
        expect(
          prepared.proactiveEnums['AuthEvent'],
          containsAll(['login', 'ping']),
        );

        const fakeCompilerError = '''
lib/__user_blueprint.dart:20:46: Error: Undefined name 'SessionEntry'.
lib/__user_blueprint.dart:26:26: Error: Undefined name 'kSessionTimeout'.
''';
        final stubs = preprocessor.synthesizePass2Stubs(
          prepared: prepared,
          errorLog: fakeCompilerError,
        );
        expect(stubs, isNotNull);
        expect(stubs, isNot(contains("part of '__user_blueprint.dart';")));
        expect(stubs, contains('enum AuthState {'));
        expect(stubs, contains('enum AuthEvent {'));
        expect(stubs, contains('enum SessionEntry { warm }'));
        expect(
          stubs,
          contains('const Duration kSessionTimeout = Duration(seconds: 1);'),
        );

        final pass2Source = prepared.withSameLibraryStubs(stubs!);
        expect(pass2Source, contains('enum SessionEntry { warm }'));
        expect(
          pass2Source,
          contains('const Duration kSessionTimeout = Duration(seconds: 1);'),
        );
      },
    );

    test(
      'discovers dot-shorthand enums across defer lists, exitPoints lists, and never misclassifies kind/history',
      () {
        const snippet = '''
final bp = PortMachineBlueprint<_MyState, _MyEvent, _MyEntry, _MyExit>(
  name: 'ShorthandCoverage',
  root: .composite(
    id: .root,
    initial: .alpha,
    children: [
      .composite(
        id: .alpha,
        defer: [.deferredEv],
        entryPoints: {.warm: .to(target: .beta)},
        exitPoints: [.aborted],
        on: {
          .go: .any([
            .to(target: .beta, entry: .warm, kind: .external, history: .shallow),
            .to(target: .gamma, kind: .local, history: .deep),
            .to(exit: .aborted, kind: .internal, history: .none),
          ]),
        },
        children: [
          .composite(id: .beta),
        ],
      ),
      .composite(id: .gamma),
    ],
  ),
);
''';
        final prepared = preprocessor.prepare(snippet);
        expect(
          prepared.proactiveEnums['_MyState'],
          containsAll(['root', 'alpha', 'beta', 'gamma']),
        );
        expect(
          prepared.proactiveEnums['_MyEvent'],
          containsAll(['go', 'deferredEv']),
        );
        expect(prepared.proactiveEnums['_MyEntry'], contains('warm'));
        expect(prepared.proactiveEnums['_MyExit'], contains('aborted'));

        // Never misclassify TransitionKind or HistoryType members as S or E.
        for (final forbidden in const [
          'external',
          'local',
          'internal',
          'shallow',
          'deep',
          'none',
        ]) {
          expect(
            prepared.proactiveEnums['_MyState'],
            isNot(contains(forbidden)),
          );
          expect(
            prepared.proactiveEnums['_MyEvent'],
            isNot(contains(forbidden)),
          );
        }

        // BlueprintImportException formats analyzer errors & stub summary.
        final ex = BlueprintImportException(
          diagnostics: const [
            "__user_blueprint.dart:12:5: The getter 'foo' isn't defined.",
          ],
          synthesizedStubs: prepared.initialStubsSource,
          dartVersion: '3.14.0',
        );
        expect('$ex', contains('BlueprintImportException'));
        expect('$ex', contains('__user_blueprint.dart:12:5'));
        expect('$ex', contains('enum _MyState'));
      },
    );

    test(
      'imports offline-sync-engine with private _SyncState/_SyncEvent, .choice, .any, history, kind, and expression guards end-to-end',
      () async {
        const offlineSyncSnippet = '''
final syncBlueprint = MachineBlueprint<_SyncState, _SyncEvent>(
  name: 'offline-sync-engine',
  root: .composite(
    id: .root,
    initial: .offline,
    children: [
      .composite(
        id: .offline,
        entry: _enterOffline,
        defer: const {.flush},
        on: {
          .enqueue: .any([
            .to(
              target: .syncing,
              guard: (_, _) => hasCachedToken && !_isLocked,
              action: _clearTransientErrors,
              kind: .external,
            ),
            .to(target: .queued),
          ]),
        },
      ),
      .composite(
        id: .queued,
        on: {
          .online: .to(target: .syncing, history: .shallow),
        },
      ),
      .composite(
        id: .syncing,
        initial: .uploading,
        doActivity: _runSyncLoop,
        on: {
          .syncFailed: .to(target: .evaluateRetry),
          .syncComplete: .to(target: .done, kind: .external),
        },
        children: [
          .composite(id: .uploading),
          .composite(id: .downloading),
        ],
      ),
      .choice(
        id: .evaluateRetry,
        transitions: [
          .to(
            target: .syncing,
            guard: (_, _) => retryCount < maxRetries,
          ),
        ],
        defaultTransition: .to(
          target: .backoff,
          action: _scheduleBackoff,
        ),
      ),
      .composite(
        id: .backoff,
        after: [
          .to(
            duration: const Duration(seconds: 30),
            target: .syncing,
          ),
        ],
      ),
      .finish(id: .done),
    ],
  ),
);
''';

        final prepared = preprocessor.prepare(offlineSyncSnippet);
        expect(prepared.blueprintTypeArgs.state, '_SyncState');
        expect(prepared.blueprintTypeArgs.event, '_SyncEvent');
        expect(
          prepared.proactiveEnums['_SyncState'],
          containsAll([
            'root',
            'offline',
            'queued',
            'syncing',
            'uploading',
            'downloading',
            'evaluateRetry',
            'backoff',
            'done',
          ]),
        );
        expect(
          prepared.proactiveEnums['_SyncEvent'],
          containsAll([
            'enqueue',
            'flush',
            'online',
            'syncFailed',
            'syncComplete',
          ]),
        );
        expect(
          prepared.proactiveEnums['_SyncState'],
          isNot(contains('external')),
        );
        expect(
          prepared.proactiveEnums['_SyncState'],
          isNot(contains('shallow')),
        );
        expect(
          prepared.userLibrarySource,
          contains("hsmGuard('hasCachedToken && !_isLocked')"),
        );
        expect(
          prepared.userLibrarySource,
          contains("hsmGuard('retryCount < maxRetries')"),
        );
        expect(
          prepared.userLibrarySource,
          contains("hsmAction('_clearTransientErrors')"),
        );

        // Compile, analyze (zero errors on BOTH __user_blueprint.dart &
        // bin/__extract.dart), execute, and verify toDartCode() round-trip!
        final tmpDir = Directory.systemTemp.createTempSync('hsm_offline_sync_');
        addTearDown(() => tmpDir.deleteSync(recursive: true));

        final hsmPkgRoot = _findHsmPackageRoot();
        File('${tmpDir.path}/pubspec.yaml').writeAsStringSync('''
name: hsm_import_sandbox
publish_to: none
environment:
  sdk: ^3.10.0
dependencies:
  hierarchical_state_machine:
    path: $hsmPkgRoot
''');
        final libDir = Directory('${tmpDir.path}/lib')..createSync();
        final binDir = Directory('${tmpDir.path}/bin')..createSync();
        File(
          '${libDir.path}/__hsm_yaml_shim.dart',
        ).writeAsStringSync(kHsmYamlShimSource);
        File(
          '${libDir.path}/__hsm_harness.dart',
        ).writeAsStringSync(kHsmWorkerHarnessSource);
        File(
          '${libDir.path}/__user_blueprint.dart',
        ).writeAsStringSync(prepared.userLibrarySource);
        File(
          '${binDir.path}/__extract.dart',
        ).writeAsStringSync(kHsmWorkerExtractMainSource);

        final dartBin = _findDartExecutable();
        final pubGet = await Process.run(dartBin, [
          'pub',
          'get',
          '--offline',
        ], workingDirectory: tmpDir.path);
        expect(
          pubGet.exitCode,
          0,
          reason: '${pubGet.stdout}\n${pubGet.stderr}',
        );

        final analyze = await Process.run(dartBin, [
          'analyze',
          'lib/__user_blueprint.dart',
          'bin/__extract.dart',
        ], workingDirectory: tmpDir.path);
        expect(
          analyze.exitCode,
          0,
          reason:
              'Same-library private enums must analyze cleanly:\n'
              '${analyze.stdout}\n${analyze.stderr}',
        );

        final run = await Process.run(dartBin, [
          'run',
          'bin/__extract.dart',
        ], workingDirectory: tmpDir.path);
        expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');

        final yaml = preprocessor.extractYamlFromConsole('${run.stdout}');
        expect(yaml, isNotNull);
        expect(yaml, contains('machine: offline-sync-engine\n'));
        expect(
          yaml,
          contains(
            'guard: "hasCachedToken && !_isLocked", action: _clearTransientErrors, kind: external',
          ),
        );
        expect(yaml, contains('guard: "retryCount < maxRetries"'));
        expect(yaml, contains('online: { to: syncing, history: shallow }'));
        expect(yaml, isNot(contains('kind: local')));

        final analysis = const StudioAnalyzer().analyze(yaml!);
        expect(
          analysis.hasErrors,
          isFalse,
          reason: 'Extracted YAML had errors: ${analysis.diagnostics}\n$yaml',
        );

        // Verify exported Dart skeleton from the imported YAML is public,
        // has zero private Hooks methods, and passes `dart analyze --fatal-infos`.
        final exportedDart = analysis.document!.toDartCode();
        expect(
          exportedDart,
          contains('abstract interface class OfflineSyncEngineHooks {'),
        );
        expect(exportedDart, contains('bool get hasCachedToken;'));
        expect(exportedDart, contains('bool get isLocked;'));
        expect(exportedDart, contains('int get retryCount;'));
        expect(exportedDart, contains('int get maxRetries;'));
        expect(exportedDart, contains('void clearTransientErrors('));
        expect(exportedDart, contains('void enterOffline();'));
        expect(exportedDart, isNot(contains('void _')));
        expect(exportedDart, isNot(contains('get _')));

        File(
          '${libDir.path}/exported_offline_sync.dart',
        ).writeAsStringSync(exportedDart);
        final analyzeExport = await Process.run(dartBin, [
          'analyze',
          '--fatal-infos',
          'lib/exported_offline_sync.dart',
        ], workingDirectory: tmpDir.path);
        expect(
          analyzeExport.exitCode,
          0,
          reason:
              'Exported offline-sync-engine Dart failed dart analyze:\n'
              '${analyzeExport.stdout}\n${analyzeExport.stderr}',
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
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

    test(
      'normalizes conventional hook/self receivers, arrow closures, and block closures while preserving domain receivers',
      () {
        // Simple property-access tear-offs on conventional receivers.
        expect(
          preprocessor.extractCallbackLabel('hooks.enterUnconnected'),
          'enterUnconnected',
        );
        expect(
          preprocessor.extractCallbackLabel('customHooks.enterUnconnected'),
          'enterUnconnected',
        );
        expect(
          preprocessor.extractCallbackLabel('this._enterUnconnected'),
          '_enterUnconnected',
        );
        expect(
          preprocessor.extractCallbackLabel('hooks.hooks.enterUnconnected'),
          'enterUnconnected',
        );
        // Domain receivers and chained `.hooks.` members stay intact.
        expect(
          preprocessor.extractCallbackLabel('_authService.verify'),
          '_authService.verify',
        );
        expect(
          preprocessor.extractCallbackLabel('service.hooks.enterUnconnected'),
          'service.hooks.enterUnconnected',
        );

        // Arrow closures (bare & hooks-prefixed & string literal safety).
        expect(
          preprocessor.extractCallbackLabel('() => retryCount >= 3'),
          'retryCount >= 3',
        );
        expect(
          preprocessor.extractCallbackLabel('() => hooks.retryCount >= 3'),
          'retryCount >= 3',
        );
        expect(
          preprocessor.extractCallbackLabel(
            '(_, _) => hooks.attempts < hooks.maxAttempts && hooks.isReady',
          ),
          'attempts < maxAttempts && isReady',
        );
        expect(
          preprocessor.extractCallbackLabel(
            "(_, _) => hooks.status == 'this.ok'",
          ),
          "status == 'this.ok'",
        );

        // Single-statement & multiline block closures.
        expect(
          preprocessor.extractCallbackLabel('() { attempts += 1; }'),
          'attempts += 1',
        );
        expect(
          preprocessor.extractCallbackLabel('() {\n  hooks.attempts += 1;\n}'),
          'attempts += 1',
        );
        expect(
          preprocessor.extractCallbackLabel(
            '(_, _) {\n  return hooks.retryCount >= 3;\n}',
          ),
          'retryCount >= 3',
        );
        expect(
          preprocessor.extractCallbackLabel(
            '(_, _) {\n  _recordAuthError(\n    event,\n    data,\n  );\n}',
          ),
          '_recordAuthError',
        );
      },
    );

    test(
      'round-trips toDartCode() through DartBlueprintPreprocessor and worker harness with exact YAML_1 == YAML_2 equivalence',
      () async {
        const ftermYaml1 = '''
machine: fterm-relay-connection
initial: recoverable
states:
  recoverable:
    initial: unconnected
    on:
      connectFailed: reconnecting
      disconnected: reconnecting
      connecting: connecting
      authAccepted: authenticated
      sessionDirectory: authenticated
      authFailed: { to: authFailed, action: recordAuthError, kind: external }
      unconnected: unconnected
    states:
      unconnected:
        entry: enterUnconnected
      connecting:
        entry: enterConnecting
      authenticated:
        entry: enterAuthenticated
      reconnecting:
        entry: enterReconnecting
  authFailed:
    entry: enterAuthFailed
    on:
      connecting: connecting
      authAccepted: authenticated
      sessionDirectory: authenticated
      unconnected: unconnected
      authFailed: { action: onRepeatAuthFailed }
''';

        const exprGuardYaml1 = '''
machine: ExprRoundTrip
initial: waiting
states:
  waiting:
    entry: onEnter
    on:
      retry:
        - { to: running, guard: "attempts < maxAttempts && isReady", action: startRun, kind: external }
        - { guard: canRetry, action: recordAuthError }
    after:
      10s: { to: failed, guard: "retryCount >= 3", action: notifyOps, kind: external }
  running:
    on:
      complete: { to: done, guard: "!hasError && score >= 0.5", kind: external }
  failed:
    type: terminate
  done:
    type: final
''';

        final tmpDir = Directory.systemTemp.createTempSync('hsm_rt_harness_');
        addTearDown(() => tmpDir.deleteSync(recursive: true));

        final hsmPkgRoot = _findHsmPackageRoot();
        File('${tmpDir.path}/pubspec.yaml').writeAsStringSync('''
name: hsm_import_sandbox
publish_to: none
environment:
  sdk: ^3.10.0
dependencies:
  hierarchical_state_machine:
    path: $hsmPkgRoot
''');
        final libDir = Directory('${tmpDir.path}/lib')..createSync();
        final binDir = Directory('${tmpDir.path}/bin')..createSync();
        File(
          '${libDir.path}/__hsm_yaml_shim.dart',
        ).writeAsStringSync(kHsmYamlShimSource);
        File(
          '${libDir.path}/__hsm_harness.dart',
        ).writeAsStringSync(kHsmWorkerHarnessSource);
        File(
          '${binDir.path}/__extract.dart',
        ).writeAsStringSync(kHsmWorkerExtractMainSource);

        final dartBin = _findDartExecutable();
        final pubGet = await Process.run(dartBin, [
          'pub',
          'get',
          '--offline',
        ], workingDirectory: tmpDir.path);
        expect(
          pubGet.exitCode,
          0,
          reason: '${pubGet.stdout}\n${pubGet.stderr}',
        );

        for (final yaml1 in [ftermYaml1, exprGuardYaml1]) {
          final generatedDart = parseHsmYaml(yaml1).toDartCode();
          final prepared = preprocessor.prepare(generatedDart);
          File(
            '${libDir.path}/__user_blueprint.dart',
          ).writeAsStringSync(prepared.userLibrarySource);

          final run = await Process.run(dartBin, [
            'run',
            'bin/__extract.dart',
          ], workingDirectory: tmpDir.path);
          expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');

          final yaml2 = preprocessor.extractYamlFromConsole('${run.stdout}');
          expect(yaml2, isNotNull);
          expect(yaml2, yaml1);
          expect(yaml2, isNot(contains('kind: local')));
          expect(yaml2, isNot(contains('hooks.')));
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'slices real-world controller class with external imports, user enums, helper methods, Duration policy, and unknown types end-to-end',
      () async {
        const realWorldControllerFile = '''
import 'dart:async';
import 'package:some_app/models.dart';
import 'package:some_app/base_disposable.dart';

enum _ConnState { root, idle, connecting, authenticated }
enum _ConnEvent { connect, ok, fail, disconnect }

class RelaySessionController extends BaseDisposable with LoggingMixin {
  final AuthSession session;
  final Iterable<ClassOrEnum> extraDescriptors;
  int _attempts = 0;

  RelaySessionController(this.session, this.extraDescriptors);

  late final _blueprint = MachineBlueprint<_ConnState, _ConnEvent>(
    name: 'RelaySessionController',
    root: .composite(
      id: .root,
      initial: .idle,
      children: [
        .composite(
          id: .idle,
          on: {
            .connect: .to(
              target: .connecting,
              guard: (_, _) => this._canConnect(),
              kind: .external,
            ),
          },
        ),
        .composite(
          id: .connecting,
          after: [
            .to(
              duration: _RetryPolicy.backoffDelay,
              target: .reconnecting,
              action: this._logTimeout,
              kind: .external,
            ),
          ],
          on: {
            .ok: .to(target: .authenticated, kind: .external),
            .fail: .to(target: .reconnecting, kind: .external),
          },
        ),
        this._buildAuthenticatedState(this.session),
        .composite(
          id: .reconnecting,
          on: {
            .ok: .to(target: .authenticated, kind: .external),
          },
        ),
      ],
    ),
  );

  BasicBlueprint<_ConnState, _ConnEvent> _buildAuthenticatedState(
    AuthSession auth,
  ) {
    final extra = [for (final _ in extraDescriptors) ...<BasicBlueprint<_ConnState, _ConnEvent>>[]];
    return .composite(
      id: .authenticated,
      entry: _onAuthenticated,
      children: extra,
      on: {
        .disconnect: .to(
          target: .reconnecting,
          guard: (_, _) => auth.isActive,
          action: _recordDisconnect,
          kind: .external,
        ),
      },
    );
  }

  bool _canConnect() => session.isActive && _attempts < 3;
  void _logTimeout() {}
  void _onAuthenticated() {}
  void _recordDisconnect(_ConnEvent? event, Object? data) {}
}
''';

        final prepared = preprocessor.prepare(realWorldControllerFile);
        // Host class wrapper and external imports are stripped.
        expect(
          prepared.userLibrarySource,
          isNot(contains('extends BaseDisposable')),
        );
        expect(
          prepared.userLibrarySource,
          isNot(contains('package:some_app/')),
        );
        // User-declared enums are preserved and missing `.reconnecting` is
        // merged cleanly without emitting a duplicate enum declaration.
        expect(
          RegExp(
            r'\benum\s+_ConnState\b',
          ).allMatches(prepared.userLibrarySource).length,
          1,
        );
        expect(prepared.userLibrarySource, contains('reconnecting'));
        // Helper method is hoisted and `this.` is stripped.
        expect(
          prepared.userLibrarySource,
          contains('_buildAuthenticatedState'),
        );
        expect(prepared.userLibrarySource, isNot(contains('this.')));

        // Run real `dart analyze` Pass 1 -> Pass 2 stub synthesis -> execute.
        final hsmPkgRoot = _findHsmPackageRoot();
        final dartBin = _findDartExecutable();
        final tmpDir = Directory.systemTemp.createTempSync(
          'hsm_realworld_controller_',
        );
        addTearDown(() => tmpDir.deleteSync(recursive: true));

        File('${tmpDir.path}/pubspec.yaml').writeAsStringSync('''
name: hsm_import_sandbox
publish_to: none
environment:
  sdk: ^3.10.0
dependencies:
  hierarchical_state_machine:
    path: '$hsmPkgRoot'
''');
        final libDir = Directory('${tmpDir.path}/lib')..createSync();
        final binDir = Directory('${tmpDir.path}/bin')..createSync();
        File(
          '${libDir.path}/__hsm_yaml_shim.dart',
        ).writeAsStringSync(kHsmYamlShimSource);
        File(
          '${libDir.path}/__hsm_harness.dart',
        ).writeAsStringSync(kHsmWorkerHarnessSource);
        File(
          '${libDir.path}/__user_blueprint.dart',
        ).writeAsStringSync(prepared.userLibrarySource);
        File(
          '${binDir.path}/__extract.dart',
        ).writeAsStringSync(kHsmWorkerExtractMainSource);

        final pubGet = await Process.run(dartBin, [
          'pub',
          'get',
          '--offline',
        ], workingDirectory: tmpDir.path);
        expect(
          pubGet.exitCode,
          0,
          reason: '${pubGet.stdout}\n${pubGet.stderr}',
        );

        final pass1 = await Process.run(dartBin, [
          'analyze',
          'lib/__user_blueprint.dart',
          'bin/__extract.dart',
        ], workingDirectory: tmpDir.path);
        expect(pass1.exitCode, isNot(0));

        final stubs = preprocessor.synthesizePass2Stubs(
          prepared: prepared,
          errorLog: '${pass1.stdout}\n${pass1.stderr}',
        );
        expect(stubs, isNotNull);
        expect(stubs, contains('class _RetryPolicy'));
        expect(
          stubs,
          contains('static const Duration backoffDelay = Duration('),
        );
        expect(stubs, contains('class AuthSession'));
        expect(stubs, contains('class ClassOrEnum'));
        expect(stubs, isNot(contains('enum _ConnState')));

        final pass2Source = prepared.withSameLibraryStubs(stubs!);
        File(
          '${libDir.path}/__user_blueprint.dart',
        ).writeAsStringSync(pass2Source);

        final pass2 = await Process.run(dartBin, [
          'analyze',
          'lib/__user_blueprint.dart',
          'bin/__extract.dart',
        ], workingDirectory: tmpDir.path);
        expect(
          pass2.exitCode,
          0,
          reason:
              'Pass-2 analysis failed:\n${pass2.stdout}\n${pass2.stderr}\n'
              '--- SOURCE ---\n$pass2Source',
        );

        final run = await Process.run(dartBin, [
          'run',
          'bin/__extract.dart',
        ], workingDirectory: tmpDir.path);
        expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');

        final yaml = preprocessor.extractYamlFromConsole('${run.stdout}');
        expect(yaml, isNotNull);
        expect(yaml, contains('machine: RelaySessionController'));
        expect(yaml, contains('guard: _canConnect'));
        expect(yaml, contains('entry: _onAuthenticated'));
        expect(yaml, contains('guard: "auth.isActive"'));
        expect(yaml, contains('action: _recordDisconnect'));
        expect(yaml, contains('reconnecting'));
        expect(const StudioAnalyzer().analyze(yaml!).hasErrors, isFalse);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'derives clean placeholder state IDs and translates runtime blueprint null TypeErrors',
      () {
        expect(
          preprocessor.derivePlaceholderStateId('_buildIdleState'),
          'idle',
        );
        expect(
          preprocessor.derivePlaceholderStateId('_buildActiveState'),
          'active',
        );
        expect(
          preprocessor.derivePlaceholderStateId('_buildDrainingState'),
          'draining',
        );
        expect(
          preprocessor.derivePlaceholderStateId('_buildRegistrationRegion'),
          'registration',
        );
        expect(
          preprocessor.derivePlaceholderStateId('createAuthSubtree'),
          'auth',
        );
        expect(
          preprocessor.derivePlaceholderStateId('makeRetryBlueprint'),
          'retry',
        );
        expect(
          preprocessor.derivePlaceholderStateId('getFallbackNode'),
          'fallback',
        );
        expect(
          preprocessor.derivePlaceholderStateId('buildState'),
          'buildState',
        );
        expect(
          preprocessor.derivePlaceholderStateId('_buildDefaultState'),
          'defaultState',
        );
        expect(
          preprocessor.derivePlaceholderStateId('_buildHTTPClientState'),
          'httpClient',
        );

        final translatedState = preprocessor.formatSandboxRuntimeError(
          "[Compile/Execute (bin/__extract.dart)] TypeError: null: type 'Null' "
          "is not a subtype of type 'PortBasicBlueprint<_CasterHsmState, "
          "CasterLifecycleEvent, Enum, Enum>'",
          stubbedHelpers: const ['_buildIdleState', '_buildActiveState'],
        );
        expect(translatedState, isNotNull);
        expect(translatedState, contains('state blueprint'));
        expect(translatedState, contains('PortBasicBlueprint'));
        expect(translatedState, contains('_buildIdleState'));
        expect(translatedState, contains('_buildActiveState'));

        final translatedTrans = preprocessor.formatSandboxRuntimeError(
          "TypeError: null: type 'Null' is not a subtype of type "
          "'TransitionBlueprint<S, E>'",
        );
        expect(translatedTrans, isNotNull);
        expect(translatedTrans, contains('transition blueprint'));

        expect(
          preprocessor.formatSandboxRuntimeError('Some unrelated exception'),
          isNull,
        );
      },
    );

    test(
      'preserves conditional after: timers (case final x? when dur > Duration.zero) and collection-if bool branches in caster-connection',
      () async {
        const bareCasterSnippet = '''
final blueprint = MachineBlueprint<_CasterHsmState, CasterLifecycleEvent>(
  name: 'caster-connection',
  root: .composite(
    id: .root,
    initial: .idle,
    children: [
      _buildIdleState(),
      _buildActiveState(),
      if (_enableDiagnostics) .composite(id: .diagnostics),
      .terminate(id: .terminated),
    ],
  ),
);

BasicBlueprint<_CasterHsmState, CasterLifecycleEvent> _buildIdleState() =>
    .composite(
      id: .idle,
      on: {
        .start: .to(target: .active, kind: .external),
      },
    );

BasicBlueprint<_CasterHsmState, CasterLifecycleEvent> _buildActiveState() =>
    .composite(
      id: .active,
      initial: .connecting,
      children: [
        _buildConnectingState(),
        .composite(id: .streaming),
      ],
    );

BasicBlueprint<_CasterHsmState, CasterLifecycleEvent> _buildConnectingState() =>
    .composite(
      id: .connecting,
      after: [
        if (_onAuthTimeout case final onAuthTimeout?
            when _authTimeout > Duration.zero)
          .to(
            duration: _authTimeout,
            action: () => onAuthTimeout(_connectEpoch),
          ),
        if (_enableHeartbeat)
          .to(
            duration: _heartbeatInterval,
            action: _sendHeartbeat,
          ),
      ],
      on: {
        .authenticated: .to(target: .streaming, kind: .external),
      },
    );
''';

        const hostClassCasterFile = '''
class CasterConnection {
  final void Function(int epoch)? _onAuthTimeout;
  final Duration _authTimeout;
  final Duration _heartbeatInterval;
  final bool _enableHeartbeat;
  final bool _enableDiagnostics;
  int _connectEpoch = 0;

  CasterConnection({
    void Function(int epoch)? onAuthTimeout,
    Duration authTimeout = const Duration(seconds: 5),
    Duration heartbeatInterval = const Duration(seconds: 15),
    bool enableHeartbeat = true,
    bool enableDiagnostics = false,
  })  : _onAuthTimeout = onAuthTimeout,
        _authTimeout = authTimeout,
        _heartbeatInterval = heartbeatInterval,
        _enableHeartbeat = enableHeartbeat,
        _enableDiagnostics = enableDiagnostics;

  late final _blueprint = MachineBlueprint<_CasterHsmState, CasterLifecycleEvent>(
    name: 'caster-connection',
    root: .composite(
      id: .root,
      initial: .idle,
      children: [
        _buildIdleState(),
        _buildActiveState(),
        if (_enableDiagnostics) .composite(id: .diagnostics),
        .terminate(id: .terminated),
      ],
    ),
  );

  BasicBlueprint<_CasterHsmState, CasterLifecycleEvent> _buildIdleState() =>
      .composite(
        id: .idle,
        on: {
          .start: .to(target: .active, kind: .external),
        },
      );

  BasicBlueprint<_CasterHsmState, CasterLifecycleEvent> _buildActiveState() =>
      .composite(
        id: .active,
        initial: .connecting,
        children: [
          _buildConnectingState(),
          .composite(id: .streaming),
        ],
      );

  BasicBlueprint<_CasterHsmState, CasterLifecycleEvent> _buildConnectingState() =>
      .composite(
        id: .connecting,
        after: [
          if (_onAuthTimeout case final onAuthTimeout?
              when _authTimeout > Duration.zero)
            .to(
              duration: _authTimeout,
              action: () => onAuthTimeout(_connectEpoch),
            ),
          if (_enableHeartbeat)
            .to(
              duration: _heartbeatInterval,
              action: _sendHeartbeat,
            ),
        ],
        on: {
          .authenticated: .to(target: .streaming, kind: .external),
        },
      );

  void _sendHeartbeat() {}
}
''';

        final hsmPkgRoot = _findHsmPackageRoot();
        final dartBin = _findDartExecutable();
        final tmpDir = Directory.systemTemp.createTempSync('hsm_caster_full_');
        addTearDown(() => tmpDir.deleteSync(recursive: true));

        File('${tmpDir.path}/pubspec.yaml').writeAsStringSync('''
name: hsm_import_sandbox
publish_to: none
environment:
  sdk: ^3.10.0
dependencies:
  hierarchical_state_machine:
    path: '$hsmPkgRoot'
''');
        final libDir = Directory('${tmpDir.path}/lib')..createSync();
        final binDir = Directory('${tmpDir.path}/bin')..createSync();
        File(
          '${libDir.path}/__hsm_yaml_shim.dart',
        ).writeAsStringSync(kHsmYamlShimSource);
        File(
          '${libDir.path}/__hsm_harness.dart',
        ).writeAsStringSync(kHsmWorkerHarnessSource);
        File(
          '${binDir.path}/__extract.dart',
        ).writeAsStringSync(kHsmWorkerExtractMainSource);

        final pubGet = await Process.run(dartBin, [
          'pub',
          'get',
          '--offline',
        ], workingDirectory: tmpDir.path);
        expect(
          pubGet.exitCode,
          0,
          reason: '${pubGet.stdout}\n${pubGet.stderr}',
        );

        for (final entry in [
          (label: 'bare snippet', code: bareCasterSnippet, expectsPass2: true),
          (label: 'host class', code: hostClassCasterFile, expectsPass2: false),
        ]) {
          final prepared = preprocessor.prepare(entry.code);
          expect(
            prepared.missingBuilders,
            isEmpty,
            reason: '${entry.label} should have zero missing builders',
          );
          File(
            '${libDir.path}/__user_blueprint.dart',
          ).writeAsStringSync(prepared.userLibrarySource);

          var analyze = await Process.run(dartBin, [
            'analyze',
            'lib/__user_blueprint.dart',
            'bin/__extract.dart',
          ], workingDirectory: tmpDir.path);

          if (entry.expectsPass2) {
            expect(analyze.exitCode, isNot(0));
            final stubs = preprocessor.synthesizePass2Stubs(
              prepared: prepared,
              errorLog: '${analyze.stdout}\n${analyze.stderr}',
            );
            expect(stubs, isNotNull);
            expect(stubs, contains('get _onAuthTimeout => hsmNoop;'));
            expect(
              stubs,
              contains('const Duration _authTimeout = Duration(seconds:'),
            );
            expect(stubs, contains('const bool _enableHeartbeat = true;'));
            expect(stubs, contains('const bool _enableDiagnostics = true;'));
            final pass2Source = prepared.withSameLibraryStubs(stubs!);
            File(
              '${libDir.path}/__user_blueprint.dart',
            ).writeAsStringSync(pass2Source);
            analyze = await Process.run(dartBin, [
              'analyze',
              'lib/__user_blueprint.dart',
              'bin/__extract.dart',
            ], workingDirectory: tmpDir.path);
          }

          expect(
            analyze.exitCode,
            0,
            reason:
                '${entry.label} analysis failed:\n'
                '${analyze.stdout}\n${analyze.stderr}\n'
                '--- SOURCE ---\n'
                '${File('${libDir.path}/__user_blueprint.dart').readAsStringSync()}',
          );

          final run = await Process.run(dartBin, [
            'run',
            'bin/__extract.dart',
          ], workingDirectory: tmpDir.path);
          expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');

          final yaml = preprocessor.extractYamlFromConsole('${run.stdout}');
          expect(yaml, isNotNull);
          expect(yaml, contains('machine: caster-connection'));
          expect(yaml, contains('after:'));
          expect(yaml, contains('action: onAuthTimeout'));
          expect(yaml, contains('action: _sendHeartbeat'));
          expect(yaml, contains('diagnostics: {}'));
          expect(const StudioAnalyzer().analyze(yaml!).hasErrors, isFalse);
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'synthesizes placeholder composite states and warnings for partial caster-connection with missing child builders',
      () async {
        const partialCaster = '''
final blueprint = MachineBlueprint<_CasterHsmState, CasterLifecycleEvent>(
  name: 'caster-connection',
  root: .composite(
    id: .root,
    initial: .idle,
    children: [
      _buildIdleState(),
      _buildActiveState(),
      _buildDrainingState(),
      .terminate(id: .terminated),
    ],
  ),
);
''';

        final prepared = preprocessor.prepare(partialCaster);
        expect(prepared.missingBuilders, [
          '_buildIdleState',
          '_buildActiveState',
          '_buildDrainingState',
        ]);
        expect(prepared.warnings, hasLength(1));
        expect(
          prepared.warnings.single,
          contains('_buildIdleState, _buildActiveState, _buildDrainingState'),
        );
        expect(
          prepared.proactiveEnums['_CasterHsmState'],
          containsAll(['root', 'idle', 'active', 'draining', 'terminated']),
        );

        final hsmPkgRoot = _findHsmPackageRoot();
        final dartBin = _findDartExecutable();
        final tmpDir = Directory.systemTemp.createTempSync(
          'hsm_caster_partial_',
        );
        addTearDown(() => tmpDir.deleteSync(recursive: true));

        File('${tmpDir.path}/pubspec.yaml').writeAsStringSync('''
name: hsm_import_sandbox
publish_to: none
environment:
  sdk: ^3.10.0
dependencies:
  hierarchical_state_machine:
    path: '$hsmPkgRoot'
''');
        final libDir = Directory('${tmpDir.path}/lib')..createSync();
        final binDir = Directory('${tmpDir.path}/bin')..createSync();
        File(
          '${libDir.path}/__hsm_yaml_shim.dart',
        ).writeAsStringSync(kHsmYamlShimSource);
        File(
          '${libDir.path}/__hsm_harness.dart',
        ).writeAsStringSync(kHsmWorkerHarnessSource);
        File(
          '${libDir.path}/__user_blueprint.dart',
        ).writeAsStringSync(prepared.userLibrarySource);
        File(
          '${binDir.path}/__extract.dart',
        ).writeAsStringSync(kHsmWorkerExtractMainSource);

        final pubGet = await Process.run(dartBin, [
          'pub',
          'get',
          '--offline',
        ], workingDirectory: tmpDir.path);
        expect(
          pubGet.exitCode,
          0,
          reason: '${pubGet.stdout}\n${pubGet.stderr}',
        );

        final analyze = await Process.run(dartBin, [
          'analyze',
          'lib/__user_blueprint.dart',
          'bin/__extract.dart',
        ], workingDirectory: tmpDir.path);
        expect(
          analyze.exitCode,
          0,
          reason:
              'Partial caster-connection should analyze cleanly on Pass 1:\n'
              '${analyze.stdout}\n${analyze.stderr}\n'
              '--- SOURCE ---\n${prepared.userLibrarySource}',
        );

        final run = await Process.run(dartBin, [
          'run',
          'bin/__extract.dart',
        ], workingDirectory: tmpDir.path);
        expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');

        final yaml = preprocessor.extractYamlFromConsole('${run.stdout}');
        expect(yaml, isNotNull);
        expect(yaml, contains('machine: caster-connection'));
        expect(yaml, contains('initial: idle'));
        expect(yaml, contains('idle: {}'));
        expect(yaml, contains('active: {}'));
        expect(yaml, contains('draining: {}'));
        expect(yaml, contains('terminated:\n    type: terminate'));
        expect(const StudioAnalyzer().analyze(yaml!).hasErrors, isFalse);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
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
        final exportedText = codeWidget.textSpan!.toPlainText();
        expect(exportedText, contains('enum DeploymentWorkflowState'));
        expect(exportedText, contains('enum SessionEntry'));
        expect(exportedText, contains('enum PipelineExit'));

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

    testWidgets(
      'surfaces non-blocking warning banner and snackbar when import succeeds with placeholder warnings',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeImporter = _FakeDartBlueprintImporter(
          const DartBlueprintImportResult(
            yaml: '''
machine: caster-connection
initial: idle
states:
  idle: {}
  active: {}
  draining: {}
  terminated:
    type: terminate
''',
            missingBuilders: [
              '_buildIdleState',
              '_buildActiveState',
              '_buildDrainingState',
            ],
            warnings: [
              'Imported with placeholder states for missing helpers: '
                  '_buildIdleState, _buildActiveState, _buildDrainingState. '
                  'Include their definitions to expand internal details.',
            ],
          ),
        );

        final viewport = CanvasViewportController();
        final viewModel = StudioViewModel(
          samples: const SampleRepository(),
          exportService: _FakeExportService(),
          storage: MemoryStudioStorage(),
          dartImporterFactory: () => fakeImporter,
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

        expect(
          find.byKey(const Key('hsm_import_warning_banner')),
          findsNothing,
        );

        await tester.tap(find.byKey(const Key('hsm_import_dart')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('hsm_import_dart_load_sample')));
        await tester.pump();
        await tester.tap(find.byKey(const Key('hsm_import_dart_submit')));
        await tester.pumpAndSettle();

        // Diagram loaded onto canvas AND warning banner + snackbar surfaced.
        expect(find.byKey(const Key('hsm_import_dart_dialog')), findsNothing);
        expect(viewModel.scene?.title, 'caster-connection');
        expect(
          find.byKey(const Key('hsm_import_warning_banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const Key('hsm_import_warning_snackbar')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('hsm_import_warning_banner')),
            matching: find.textContaining(
              '_buildIdleState, _buildActiveState, _buildDrainingState',
            ),
          ),
          findsOneWidget,
        );

        // Dismiss banner cleanly without disturbing the imported diagram.
        await tester.tap(find.byKey(const Key('hsm_import_warning_dismiss')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('hsm_import_warning_banner')),
          findsNothing,
        );
        expect(viewModel.scene?.title, 'caster-connection');
      },
    );

    testWidgets(
      'preserves pasted Dart buffer and missing-helper reminder across dialog re-opens, cancels without blanking canvas, and clears via Clear or preset switch',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const partialDart = '''
final blueprint = MachineBlueprint<_CasterHsmState, CasterLifecycleEvent>(
  name: 'caster-connection',
  root: .composite(
    id: .root,
    initial: .idle,
    children: [
      _buildIdleState(),
      _buildActiveState(),
      _buildDrainingState(),
      .terminate(id: .terminated),
    ],
  ),
);
''';
        const appendedHelpers = '''

BasicBlueprint<_CasterHsmState, CasterLifecycleEvent> _buildIdleState() =>
    .composite(id: .idle);
BasicBlueprint<_CasterHsmState, CasterLifecycleEvent> _buildActiveState() =>
    .composite(id: .active);
BasicBlueprint<_CasterHsmState, CasterLifecycleEvent> _buildDrainingState() =>
    .composite(id: .draining);
''';

        final fakeImporter = _FakeDartBlueprintImporter(
          const DartBlueprintImportResult(
            yaml: '''
machine: caster-connection
initial: idle
states:
  idle: {}
  active: {}
  draining: {}
  terminated:
    type: terminate
''',
            missingBuilders: [
              '_buildIdleState',
              '_buildActiveState',
              '_buildDrainingState',
            ],
            warnings: [
              'Imported with placeholder states for missing helpers: '
                  '_buildIdleState, _buildActiveState, _buildDrainingState. '
                  'Include their definitions to expand internal details.',
            ],
          ),
        );

        final viewport = CanvasViewportController();
        final viewModel = StudioViewModel(
          samples: const SampleRepository(),
          exportService: _FakeExportService(),
          storage: MemoryStudioStorage(),
          dartImporterFactory: () => fakeImporter,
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

        // 1. Open Import Dart, paste partial Dart blueprint, and import.
        await tester.tap(find.byKey(const Key('hsm_import_dart')));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const Key('hsm_import_dart_input')),
          partialDart,
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('hsm_import_dart_submit')));
        await tester.pumpAndSettle();

        expect(viewModel.scene?.title, 'caster-connection');
        expect(viewModel.lastImportedDartSource, partialDart);
        final partialYaml = viewModel.yamlSource;

        // 2. Re-open Import Dart -> previous Dart code is pre-populated AND
        //    missing-helper callout reminds the user what to append next.
        await tester.tap(find.byKey(const Key('hsm_import_dart')));
        await tester.pumpAndSettle();
        final reopenedInput = tester.widget<TextField>(
          find.byKey(const Key('hsm_import_dart_input')),
        );
        expect(reopenedInput.controller!.text, partialDart);
        expect(
          reopenedInput.controller!.selection.baseOffset,
          partialDart.length,
        );
        expect(
          find.byKey(const Key('hsm_import_dart_missing_callout')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('hsm_import_dart_missing_callout')),
            matching: find.textContaining(
              '_buildIdleState, _buildActiveState, _buildDrainingState',
            ),
          ),
          findsOneWidget,
        );

        // 3. Edit draft, then Cancel -> canvas diagram stays completely intact
        //    AND unsaved draft is remembered on the next re-open.
        const draftWithComment = '$partialDart\n// drafting helper...';
        await tester.enterText(
          find.byKey(const Key('hsm_import_dart_input')),
          draftWithComment,
        );
        await tester.pump();
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        expect(viewModel.scene?.title, 'caster-connection');
        expect(viewModel.yamlSource, partialYaml);

        await tester.tap(find.byKey(const Key('hsm_import_dart')));
        await tester.pumpAndSettle();
        final draftInput = tester.widget<TextField>(
          find.byKey(const Key('hsm_import_dart_input')),
        );
        expect(draftInput.controller!.text, draftWithComment);

        // 4. Append the missing builders and re-import -> graph updates cleanly
        //    and missing-helper warnings disappear.
        const fullDart = '$partialDart$appendedHelpers';
        fakeImporter.nextResult = const DartBlueprintImportResult(
          yaml: '''
machine: caster-connection
initial: idle
states:
  idle:
    on:
      start: active
  active:
    initial: connecting
    states:
      connecting: {}
  draining: {}
  terminated:
    type: terminate
''',
        );
        await tester.enterText(
          find.byKey(const Key('hsm_import_dart_input')),
          fullDart,
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('hsm_import_dart_submit')));
        await tester.pumpAndSettle();

        expect(viewModel.scene?.title, 'caster-connection');
        expect(viewModel.yamlSource, contains('connecting:'));
        expect(viewModel.importWarnings, isEmpty);
        expect(viewModel.missingImportBuilders, isEmpty);
        expect(viewModel.lastImportedDartSource, fullDart);

        // 5. Re-open and click Clear -> empties editor buffer without disturbing
        //    the active canvas diagram.
        await tester.tap(find.byKey(const Key('hsm_import_dart')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const Key('hsm_import_dart_missing_callout')),
          findsNothing,
        );
        await tester.tap(find.byKey(const Key('hsm_import_dart_clear')));
        await tester.pump();
        final clearedInput = tester.widget<TextField>(
          find.byKey(const Key('hsm_import_dart_input')),
        );
        expect(clearedInput.controller!.text, isEmpty);
        expect(viewModel.lastImportedDartSource, isNull);
        expect(viewModel.scene?.title, 'caster-connection');

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        // 6. Switching to a built-in preset clears any stale Dart import buffer.
        viewModel.updateDartImportDraft(fullDart);
        viewModel.selectPreset('kitchen_sink');
        await tester.pumpAndSettle();
        expect(viewModel.lastImportedDartSource, isNull);
        expect(viewModel.dartImportDraft, isEmpty);
        expect(viewModel.importWarnings, isEmpty);
        expect(viewModel.missingImportBuilders, isEmpty);
      },
    );

    testWidgets(
      'StudioSyntaxTextController memoizes (text, style, epoch) across cursor moves',
      (tester) async {
        var buildCalls = 0;
        var epoch = 0;
        final controller = StudioSyntaxTextController(
          text: 'final x = 1;',
          cacheEpoch: () => epoch,
          buildSpan: (src, style) {
            buildCalls++;
            return TextSpan(text: src, style: style);
          },
        );
        addTearDown(controller.dispose);

        late BuildContext capturedContext;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) {
                capturedContext = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        );

        const styleA = TextStyle(fontFamily: 'HsmMono', fontSize: 12);
        const styleB = TextStyle(fontFamily: 'HsmMono', fontSize: 14);

        final span1 = controller.buildTextSpan(
          context: capturedContext,
          style: styleA,
          withComposing: false,
        );
        expect(buildCalls, 1);

        // Moving cursor without editing text reuses the exact cached TextSpan.
        controller.selection = const TextSelection.collapsed(offset: 5);
        final span2 = controller.buildTextSpan(
          context: capturedContext,
          style: styleA,
          withComposing: false,
        );
        expect(identical(span2, span1), isTrue);
        expect(buildCalls, 1);

        // Changing style invalidates memoization.
        final span3 = controller.buildTextSpan(
          context: capturedContext,
          style: styleB,
          withComposing: false,
        );
        expect(identical(span3, span1), isFalse);
        expect(buildCalls, 2);

        // Changing epoch (e.g. async grammar load completed) invalidates cache.
        epoch = 1;
        controller.buildTextSpan(
          context: capturedContext,
          style: styleB,
          withComposing: false,
        );
        expect(buildCalls, 3);

        // Editing text invalidates cache.
        controller.text = 'final y = 2;';
        controller.buildTextSpan(
          context: capturedContext,
          style: styleB,
          withComposing: false,
        );
        expect(buildCalls, 4);
      },
    );

    testWidgets(
      'Import Dart and Export Dart fall back gracefully before syntax_highlight init and render colored Dart spans once loaded',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        StudioHighlighter.resetForTesting();
        expect(StudioHighlighter.dart, isNull);
        expect(StudioHighlighter.yaml, isNull);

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
        await tester.pump();

        // 1. Open Export Dart BEFORE async syntax_highlight init completes:
        //    must render cleanly with unhighlighted monospace fallback.
        await tester.tap(find.byKey(const Key('hsm_export_dart')));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('hsm_export_dart_dialog')), findsOneWidget);
        final fallbackExport = tester.widget<SelectableText>(
          find.byKey(const Key('hsm_export_dart_code')),
        );
        expect(
          fallbackExport.textSpan!.toPlainText(),
          contains('enum DeploymentWorkflowState'),
        );

        // Complete async initialization for ['yaml', 'dart'] and pump ->
        // Export Dart upgrades automatically to multi-color highlighted spans.
        await tester.runAsync(StudioHighlighter.ensureLoaded);
        await tester.pumpAndSettle();
        expect(StudioHighlighter.yaml, isNotNull);
        expect(StudioHighlighter.dart, isNotNull);

        final highlightedExport = tester.widget<SelectableText>(
          find.byKey(const Key('hsm_export_dart_code')),
        );
        final exportColors = _collectSpanColors(highlightedExport.textSpan!);
        expect(
          exportColors.length,
          greaterThanOrEqualTo(3),
          reason:
              'Expected multi-color Dart syntax spans in Export Dart dialog, '
              'got colors: $exportColors',
        );
        expect(
          highlightedExport.textSpan!.toPlainText(),
          contains('enum DeploymentWorkflowState'),
        );

        await tester.tap(find.text('Close'));
        await tester.pumpAndSettle();

        // 2. Reset highlighter and open Import Dart synchronously before init
        //    completes -> zero crashes, plain fallback first, then highlighted.
        StudioHighlighter.resetForTesting();
        viewModel.updateDartImportDraft(
          "// comment\nfinal bp = MachineBlueprint<S, E>(name: 'Demo', root: .composite(id: .a));",
        );

        await tester.tap(find.byKey(const Key('hsm_import_dart')));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('hsm_import_dart_dialog')), findsOneWidget);

        final importField = tester.widget<TextField>(
          find.byKey(const Key('hsm_import_dart_input')),
        );
        final importController = importField.controller!;
        expect(importController, isA<StudioSyntaxTextController>());

        // Complete async Dart grammar init -> Import Dart controller builds
        // multi-color Dart spans and memoizes across cursor movement.
        await tester.runAsync(StudioHighlighter.ensureLoaded);
        await tester.pumpAndSettle();

        final importElement = tester.element(
          find.byKey(const Key('hsm_import_dart_input')),
        );
        final spanBeforeMove = importController.buildTextSpan(
          context: importElement,
          style: importField.style,
          withComposing: false,
        );
        final importColors = _collectSpanColors(spanBeforeMove);
        expect(
          importColors.length,
          greaterThanOrEqualTo(3),
          reason:
              'Expected multi-color Dart syntax spans in Import Dart editor, '
              'got colors: $importColors',
        );
        expect(spanBeforeMove.toPlainText(), importController.text);

        importController.selection = const TextSelection.collapsed(offset: 12);
        final spanAfterMove = importController.buildTextSpan(
          context: importElement,
          style: importField.style,
          withComposing: false,
        );
        expect(identical(spanAfterMove, spanBeforeMove), isTrue);
      },
    );
  });
}

Set<Color> _collectSpanColors(InlineSpan span) {
  final colors = <Color>{};
  void visit(InlineSpan node) {
    if (node is TextSpan) {
      if (node.style?.color case final c?) {
        colors.add(c);
      }
      if (node.children case final children?) {
        for (final child in children) {
          visit(child);
        }
      }
    }
  }

  visit(span);
  return colors;
}

String _findHsmPackageRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    final configFile = File('${dir.path}/.dart_tool/package_config.json');
    if (configFile.existsSync()) {
      final decoded = jsonDecode(configFile.readAsStringSync());
      if (decoded is Map<String, Object?>) {
        final packages = decoded['packages'];
        if (packages is List<Object?>) {
          for (final entry in packages) {
            if (entry is Map<String, Object?> &&
                entry['name'] == 'hierarchical_state_machine') {
              final rootUri = entry['rootUri'] as String?;
              if (rootUri != null) {
                final resolved = Directory.fromUri(
                  configFile.uri.resolve(rootUri),
                );
                if (resolved.existsSync()) return resolved.path;
              }
            }
          }
        }
      }
      break;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  final localSibling = Directory(
    '${Directory.current.parent.parent.parent.path}/hierarchical-state-machine.dart',
  );
  if (localSibling.existsSync()) return localSibling.path;
  throw StateError(
    'Could not locate hierarchical_state_machine in .dart_tool/package_config.json',
  );
}

String _findDartExecutable() {
  final resolved = Platform.resolvedExecutable;
  if (resolved.endsWith('/dart') || resolved.endsWith(r'\dart.exe')) {
    return resolved;
  }
  final pathEnv = Platform.environment['PATH'] ?? '';
  for (final dir in pathEnv.split(Platform.isWindows ? ';' : ':')) {
    if (dir.isEmpty) continue;
    final exe = File('$dir/${Platform.isWindows ? 'dart.exe' : 'dart'}');
    if (exe.existsSync()) return exe.path;
  }
  return 'dart';
}
