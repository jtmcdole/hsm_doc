@TestOn('browser')
library;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_test/flutter_test.dart';
import 'package:hsm_blueprint_export/hsm_blueprint_export.dart';
import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:hsm_studio/src/data/dart_blueprint_importer.dart';
import 'package:hsm_studio/src/data/sample_repository.dart';

const _assetBaseUrlEnv = String.fromEnvironment(
  'DARTPAD_ASSET_URL',
  defaultValue: 'dartpad/',
);

final class _TopologySummary {
  final Map<String, NodeKind> stateKinds;
  final Map<String, int> regionCounts;
  final Map<String, Set<String>> entryPorts;
  final Map<String, Set<String>> exitPorts;
  final int totalTransitions;

  const _TopologySummary({
    required this.stateKinds,
    required this.regionCounts,
    required this.entryPorts,
    required this.exitPorts,
    required this.totalTransitions,
  });

  factory _TopologySummary.fromDocument(HsmDocument doc) {
    final kinds = <String, NodeKind>{};
    final regions = <String, int>{};
    final entries = <String, Set<String>>{};
    final exits = <String, Set<String>>{};
    var transitions = 0;

    int countHandlers(
      Map<String, List<TransitionSpec>> on,
      List<AfterSpec> after,
      List<TransitionSpec> completion,
    ) {
      var n = after.length + completion.length;
      for (final list in on.values) {
        n += list.length;
      }
      return n;
    }

    transitions += countHandlers(doc.on, doc.after, doc.completion);

    void walk(Map<String, StateNode> map) {
      for (final MapEntry(:key, :value) in map.entries) {
        kinds[key] = value.effectiveType;
        if (value.effectiveType == .parallel) {
          regions[key] = value.regions.length;
        }
        entries[key] = {...value.entryPoints.keys};
        exits[key] = {...value.exitPoints.keys};
        transitions += countHandlers(value.on, value.after, value.completion);
        transitions += value.branches.length;
        if (value.elseBranch != null) transitions++;
        transitions += value.targets.length;
        for (final b in value.entryPoints.values) {
          transitions += b.branches.length;
        }
        for (final b in value.exitPoints.values) {
          transitions += b.branches.length;
        }
        walk(value.childMap);
      }
    }

    walk(doc.isParallelRoot ? doc.regions : doc.states);
    return _TopologySummary(
      stateKinds: kinds,
      regionCounts: regions,
      entryPorts: entries,
      exitPorts: exits,
      totalTransitions: transitions,
    );
  }
}

void main() {
  const analyzer = StudioAnalyzer();
  late DartBlueprintImporter importer;

  setUpAll(() {
    importer = createDartBlueprintImporter(
      assetBaseUrl: Uri.base.resolve(_assetBaseUrlEnv),
    );
  });

  tearDownAll(() async {
    await importer.dispose();
  });

  group('End-to-end Dart <-> .hsm.yaml round-trip via package:dartpad worker.wasm', () {
    test(
      'round-trips .hsm.yaml -> toDartCode() -> worker.wasm -> .hsm.yaml preserving expression guards and topology',
      () async {
        const originalYaml = '''
machine: GuardRoundTrip
initial: idle

states:
  idle:
    entry: _onEnterIdle
    after:
      15s: { to: lockedOut, guard: "someCount >= 3", action: notifyOps, kind: external }
    on:
      start: { to: session, entry: warm, guard: "attempts < maxAttempts && isReady", action: startAttempt, kind: external }
  session:
    initial: active
    entryPoints:
      warm: { to: active, guard: canResume }
    exitPoints:
      done: { to: idle, action: resetSession }
    states:
      active:
        do: keepAlive
        after:
          30s: { exit: done, guard: "!sensorOk", kind: external }
  lockedOut:
    type: terminate
''';

        final origDoc = parseHsmYaml(originalYaml);
        final generatedDart = origDoc.toDartCode();
        expect(generatedDart, contains('guard: () => hooks.someCount >= 3'));

        final result = await importer.importDart(
          generatedDart,
          onProgress: (stage) => debugPrint('[E2E] $stage'),
        );
        expect(
          result.isSuccess,
          isTrue,
          reason: 'worker.wasm import failed: ${result.diagnostics}',
        );
        expect(result.dartVersion, isNotNull);

        final recoveredYaml = result.yaml!;
        expect(recoveredYaml, contains('machine: GuardRoundTrip'));
        expect(recoveredYaml, contains('entry: onEnterIdle'));
        expect(recoveredYaml, contains('guard: "someCount >= 3"'));
        expect(
          recoveredYaml,
          contains('guard: "attempts < maxAttempts && isReady"'),
        );
        expect(recoveredYaml, contains('guard: "!sensorOk"'));
        expect(recoveredYaml, contains('guard: canResume'));
        expect(recoveredYaml, contains('do: keepAlive'));
        expect(recoveredYaml, isNot(contains('kind: local')));
        expect(recoveredYaml, isNot(contains('hooks.')));

        final analysis = analyzer.analyze(recoveredYaml);
        expect(
          analysis.hasErrors,
          isFalse,
          reason:
              'Recovered YAML had errors: ${analysis.diagnostics}\n$recoveredYaml',
        );

        final origSummary = _TopologySummary.fromDocument(origDoc);
        final rtSummary = _TopologySummary.fromDocument(analysis.document!);
        expect(rtSummary.stateKinds, origSummary.stateKinds);
        expect(rtSummary.entryPorts, origSummary.entryPorts);
        expect(rtSummary.exitPorts, origSummary.exitPorts);
        expect(rtSummary.totalTransitions, origSummary.totalTransitions);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'imports monolithic pasted snippet with missing enums & callbacks via two-pass stub synthesis',
      () async {
        const pastedSnippet = '''
final blueprint = MachineBlueprint<AuthState, AuthEvent>(
  name: 'PastedAuth',
  root: .composite(
    id: .root,
    initial: .idle,
    children: [
      .composite(
        id: .idle,
        entry: _onEnterIdle,
        on: {
          .login: .to(
            target: .checking,
            guard: (_, _) => someCount >= 3,
            action: _recordLogin,
            kind: .external,
          ),
        },
      ),
      .composite(
        id: .checking,
        after: [
          .to(duration: kRetryDelay, target: .idle, kind: .external),
        ],
        on: {
          .ok: .to(target: .active, kind: .external),
        },
      ),
      .composite(id: .active),
    ],
  ),
);
''';

        final result = await importer.importDart(pastedSnippet);
        expect(
          result.isSuccess,
          isTrue,
          reason: 'Two-pass stub import failed: ${result.diagnostics}',
        );
        expect(result.synthesizedStubs, isNotNull);
        expect(result.synthesizedStubs, contains('enum AuthState'));
        expect(result.synthesizedStubs, contains('enum AuthEvent'));

        final yaml = result.yaml!;
        expect(yaml, contains('machine: PastedAuth'));
        expect(yaml, contains('entry: _onEnterIdle'));
        expect(yaml, contains('guard: "someCount >= 3"'));
        expect(yaml, contains('action: _recordLogin'));
        expect(analyzer.analyze(yaml).hasErrors, isFalse);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'round-trips DeploymentWorkflow and KitchenSink presets through toDartCode() and worker.wasm',
      () async {
        const samples = SampleRepository();
        for (final presetId in ['deployment_workflow', 'kitchen_sink']) {
          final preset = samples.findById(presetId);
          final origDoc = parseHsmYaml(preset.yaml);
          final dartCode = origDoc.toDartCode();
          final result = await importer.importDart(dartCode);
          expect(
            result.isSuccess,
            isTrue,
            reason: '$presetId failed worker import: ${result.diagnostics}',
          );

          final analysis = analyzer.analyze(result.yaml!);
          expect(
            analysis.hasErrors,
            isFalse,
            reason:
                '$presetId recovered YAML had errors: ${analysis.diagnostics}\n'
                '${result.yaml}',
          );

          final origSummary = _TopologySummary.fromDocument(origDoc);
          final rtSummary = _TopologySummary.fromDocument(analysis.document!);
          expect(rtSummary.stateKinds, origSummary.stateKinds);
          expect(rtSummary.regionCounts, origSummary.regionCounts);
          expect(rtSummary.entryPorts, origSummary.entryPorts);
          expect(rtSummary.exitPorts, origSummary.exitPorts);
          expect(rtSummary.totalTransitions, origSummary.totalTransitions);
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'surfaces clear DDC compiler diagnostics for real structural syntax errors',
      () async {
        const brokenCode = '''
final blueprint = MachineBlueprint<String, String>(
  name: 'Broken',
  root: .composite(
    id: 'root',
    bogusUnknownParam: 123,
  ),
);
''';
        final result = await importer.importDart(brokenCode);
        expect(result.isSuccess, isFalse);
        expect(result.diagnostics, isNotEmpty);
        expect(result.diagnostics.join('\n'), contains('bogusUnknownParam'));
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'imports offline-sync-engine with private _SyncState/_SyncEvent without InvalidType crash',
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
        on: {.online: .to(target: .syncing, history: .shallow)},
      ),
      .composite(
        id: .syncing,
        initial: .uploading,
        on: {.syncFailed: .to(target: .evaluateRetry)},
        children: [.composite(id: .uploading)],
      ),
      .choice(
        id: .evaluateRetry,
        transitions: [
          .to(target: .syncing, guard: (_, _) => retryCount < maxRetries),
        ],
        defaultTransition: .to(target: .backoff),
      ),
      .composite(id: .backoff),
    ],
  ),
);
''';
        final result = await importer.importDart(offlineSyncSnippet);
        expect(
          result.isSuccess,
          isTrue,
          reason: 'offline-sync-engine import failed: ${result.diagnostics}',
        );
        expect(result.yaml, contains('machine: offline-sync-engine'));
        expect(result.yaml, contains('guard: "hasCachedToken && !_isLocked"'));
        expect(result.yaml, contains('guard: "retryCount < maxRetries"'));
        expect(result.yaml, isNot(contains('kind: local')));
        expect(analyzer.analyze(result.yaml!).hasErrors, isFalse);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'imports real-world controller class file with external imports, enums, helper methods, Duration policy, and Iterable<ClassOrEnum>',
      () async {
        const controllerFile = '''
import 'dart:async';
import 'package:some_app/models.dart';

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

        final result = await importer.importDart(
          controllerFile,
          onProgress: (stage) => debugPrint('[E2E controller] $stage'),
        );
        expect(
          result.isSuccess,
          isTrue,
          reason:
              'Real-world controller import failed: ${result.diagnostics}\n'
              'Stubs: ${result.synthesizedStubs}',
        );
        final yaml = result.yaml!;
        expect(yaml, contains('machine: RelaySessionController'));
        expect(yaml, contains('guard: _canConnect'));
        expect(yaml, contains('entry: _onAuthenticated'));
        expect(yaml, contains('guard: "auth.isActive"'));
        expect(yaml, contains('action: _recordDisconnect'));
        expect(yaml, contains('reconnecting'));
        expect(analyzer.analyze(yaml).hasErrors, isFalse);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'preserves conditional after: timer (case final onAuthTimeout? when _authTimeout > Duration.zero) and collection-if branches in caster-connection via worker.wasm',
      () async {
        const fullCasterSnippet = '''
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
      ],
      on: {
        .authenticated: .to(target: .streaming, kind: .external),
      },
    );
''';

        final result = await importer.importDart(
          fullCasterSnippet,
          onProgress: (stage) => debugPrint('[E2E caster full] $stage'),
        );
        expect(
          result.isSuccess,
          isTrue,
          reason:
              'Full caster-connection import failed: ${result.diagnostics}\n'
              'Stubs: ${result.synthesizedStubs}',
        );
        expect(result.warnings, isEmpty);
        expect(result.missingBuilders, isEmpty);

        final yaml = result.yaml!;
        expect(yaml, contains('machine: caster-connection'));
        expect(yaml, contains('after:'));
        expect(yaml, contains('action: onAuthTimeout'));
        expect(yaml, contains('diagnostics: {}'));
        expect(analyzer.analyze(yaml).hasErrors, isFalse);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      'imports partial caster-connection with placeholder states and missing-helper warnings via worker.wasm',
      () async {
        const partialCasterSnippet = '''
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

        final result = await importer.importDart(
          partialCasterSnippet,
          onProgress: (stage) => debugPrint('[E2E caster partial] $stage'),
        );
        expect(
          result.isSuccess,
          isTrue,
          reason:
              'Partial caster-connection import failed: ${result.diagnostics}\n'
              'Stubs: ${result.synthesizedStubs}',
        );
        expect(result.missingBuilders, [
          '_buildIdleState',
          '_buildActiveState',
          '_buildDrainingState',
        ]);
        expect(result.warnings, hasLength(1));
        expect(
          result.warnings.single,
          contains('_buildIdleState, _buildActiveState, _buildDrainingState'),
        );

        final yaml = result.yaml!;
        expect(yaml, contains('machine: caster-connection'));
        expect(yaml, contains('initial: idle'));
        expect(yaml, contains('idle: {}'));
        expect(yaml, contains('active: {}'));
        expect(yaml, contains('draining: {}'));
        expect(yaml, contains('terminated:\n    type: terminate'));
        expect(analyzer.analyze(yaml).hasErrors, isFalse);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
}
