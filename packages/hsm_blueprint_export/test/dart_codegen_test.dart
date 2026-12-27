// Copyright 2026 Google LLC
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//      http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import 'dart:convert';
import 'dart:io';

import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hsm_blueprint_export/hsm_blueprint_export.dart';
import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:test/test.dart';

const _tenGoldenFixtures = [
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
];

void main() {
  group('HsmYamlEncoder custom callback label hooks', () {
    test(
      'preserves tagged guard expressions, action labels, and lifecycle names',
      () {
        final labels = <Function, String>{};
        T tag<T extends Function>(String label, T fn) {
          labels[fn] = label;
          return fn;
        }

        final bp = MachineBlueprint<String, String>(
          name: 'TaggedFlow',
          root: .composite(
            id: 'root',
            initial: 'idle',
            initialAction: tag('bootstrap', () {}),
            children: [
              .composite(
                id: 'idle',
                entry: tag('_onEnterIdle', () {}),
                doActivity: tag('pollStatus', (_) async {}),
                exit: tag('_onExitIdle', () {}),
                after: [
                  .to(
                    duration: const Duration(seconds: 10),
                    target: 'retry',
                    guard: tag('someCount >= 3', () => true),
                    action: tag('bumpCounter', () {}),
                    kind: .external,
                  ),
                ],
                on: {
                  'go': .to(
                    target: 'retry',
                    guard: tag(
                      'attempts < maxAttempts && isReady',
                      (_, _) => true,
                    ),
                    action: tag('recordAttempt', (_, _) {}),
                    kind: .external,
                  ),
                  'ping': .to(
                    guard: tag('isHealthy', (_, _) => true),
                    action: tag('sendPong', (_, _) {}),
                  ),
                },
              ),
              .composite(
                id: 'retry',
                shallowHistoryDefault: .to(
                  target: 'sub',
                  action: tag('restoreSub', () {}),
                ),
                initial: 'sub',
                children: [.composite(id: 'sub')],
              ),
            ],
          ),
        );

        final yaml = bp.toHsmYaml(
          formatGuard: (fn) => labels[fn],
          formatAction: (fn) => labels[fn],
          formatLifecycle: (fn) => labels[fn],
        );

        expect(yaml, contains('initialAction: bootstrap\n'));
        expect(yaml, contains('    entry: _onEnterIdle\n'));
        expect(yaml, contains('    do: pollStatus\n'));
        expect(yaml, contains('    exit: _onExitIdle\n'));
        expect(
          yaml,
          contains(
            '10s: { to: retry, guard: "someCount >= 3", action: bumpCounter, '
            'kind: external }',
          ),
        );
        expect(
          yaml,
          contains(
            'go: { to: retry, guard: "attempts < maxAttempts && isReady", '
            'action: recordAttempt, kind: external }',
          ),
        );
        expect(yaml, contains('ping: { guard: isHealthy, action: sendPong }'));
        expect(
          yaml,
          contains('shallowHistoryDefault: { to: sub, action: restoreSub }'),
        );
        expect(yaml, isNot(contains('kind: local')));

        final parsed = parseHsmYaml(yaml);
        expect(const HsmValidator().validate(parsed), isEmpty);
        expect(
          parsed.states['idle']!.after.single.transition.guard,
          'someCount >= 3',
        );
        expect(
          parsed.states['idle']!.on['go']!.single.guard,
          'attempts < maxAttempts && isReady',
        );
      },
    );
  });

  group('HsmDartCodegen (HsmDocument.toDartCode())', () {
    test(
      'lowers bare hooks, private hooks, and expression guards with inferred field types',
      () {
        const yaml = '''
machine: RetryPolicy
initial: waiting

states:
  waiting:
    entry: _onEnter
    after:
      30s: { to: failed, guard: "someCount >= 3", action: logExhausted, kind: external }
    on:
      tick:
        - { to: running, guard: "attempts < maxAttempts && isReady", action: startAttempt, kind: external }
        - { to: waiting, guard: canRetry, action: _logSkip }
  running:
    do: runWorker
    on:
      done: { to: finished, guard: "status == 'ok'", kind: external }
  failed:
    type: terminate
  finished:
    type: final
''';
        final doc = parseHsmYaml(yaml);
        final dartCode = doc.toDartCode();

        expect(dartCode, contains('enum RetryPolicyState {'));
        expect(dartCode, contains('enum RetryPolicyEvent {'));
        expect(
          dartCode,
          contains('abstract interface class RetryPolicyHooks {'),
        );
        expect(dartCode, contains('int get someCount;'));
        expect(dartCode, contains('int get someCount => 0;'));
        expect(dartCode, contains('int get attempts;'));
        expect(dartCode, contains('int get maxAttempts;'));
        expect(dartCode, contains('bool get isReady;'));
        expect(dartCode, contains('bool get isReady => false;'));
        expect(dartCode, contains('String get status;'));
        expect(dartCode, contains('void onEnter();'));
        expect(dartCode, isNot(contains('void _onEnter')));
        expect(
          dartCode,
          contains('bool canRetry(RetryPolicyEvent? event, Object? data);'),
        );
        expect(
          dartCode,
          contains('void logSkip(RetryPolicyEvent? event, Object? data);'),
        );
        expect(dartCode, isNot(contains('void _logSkip')));
        expect(
          dartCode,
          contains('Future<void> runWorker(CancellationToken token);'),
        );
        expect(dartCode, contains('guard: () => hooks.someCount >= 3'));
        expect(
          dartCode,
          contains(
            'guard: (_, _) => hooks.attempts < hooks.maxAttempts && hooks.isReady',
          ),
        );
        expect(dartCode, contains('guard: hooks.canRetry'));
        expect(dartCode, contains("guard: (_, _) => hooks.status == 'ok'"));
        expect(dartCode, contains('entry: hooks.onEnter'));
        expect(dartCode, contains('action: hooks.logSkip'));
      },
    );

    test(
      'publicizes fterm-relay-connection Hooks, strips receiver prefixes, and resolves _foo/foo collisions',
      () {
        const ftermYaml = '''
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
      authFailed: { to: authFailed, action: _recordAuthError, kind: external }
      unconnected: unconnected
    states:
      unconnected:
        entry: _enterUnconnected
      connecting:
        entry: this._enterConnecting
      authenticated:
        entry: hooks.enterAuthenticated
      reconnecting:
        entry: hooks.hooks.enterReconnecting
  authFailed:
    entry: _enterAuthFailed
    on:
      connecting: connecting
      authAccepted: authenticated
      sessionDirectory: authenticated
      unconnected: unconnected
      authFailed: { action: _onRepeatAuthFailed }
''';
        final code = parseHsmYaml(ftermYaml).toDartCode();
        expect(
          code,
          contains('abstract interface class FtermRelayConnectionHooks {'),
        );
        expect(code, contains('void enterUnconnected();'));
        expect(code, contains('void enterConnecting();'));
        expect(code, contains('void enterAuthenticated();'));
        expect(code, contains('void enterReconnecting();'));
        expect(code, contains('void enterAuthFailed();'));
        expect(
          code,
          contains(
            'void recordAuthError(FtermRelayConnectionEvent? event, Object? data);',
          ),
        );
        expect(
          code,
          contains(
            'void onRepeatAuthFailed(FtermRelayConnectionEvent? event, Object? data);',
          ),
        );
        expect(code, isNot(contains('hooks.hooks.')));
        expect(code, isNot(contains('hooks._')));
        expect(code, isNot(contains('void _')));
        expect(code, contains('.connectFailed: .to(target: .reconnecting),'));
        expect(
          code,
          contains(
            '.authFailed: .to(target: .authFailed, action: hooks.recordAuthError, kind: .external),',
          ),
        );
        expect(code, isNot(contains('kind: .local')));

        // Colliding `_foo` and `foo` map deterministically to `foo` and `foo2`.
        const collisionYaml = '''
machine: HookCollision
initial: a
states:
  a:
    entry: _foo
    exit: foo
    after:
      5s: { to: b, guard: "_retryCount >= 3 && retryCount < 10" }
    on:
      go: { to: b, guard: "hooks.retryCount >= 3 && context.isReady", action: _in }
  b: {}
''';
        final collisionCode = parseHsmYaml(collisionYaml).toDartCode();
        expect(collisionCode, contains('void foo();'));
        expect(collisionCode, contains('void foo2();'));
        expect(collisionCode, contains('int get retryCount;'));
        expect(collisionCode, contains('int get retryCount2;'));
        expect(collisionCode, contains('bool get isReady;'));
        expect(
          collisionCode,
          contains('guard: (_, _) => hooks.retryCount >= 3 && hooks.isReady'),
        );
        expect(
          collisionCode,
          contains('void inHook(HookCollisionEvent? event, Object? data);'),
        );
        expect(collisionCode, isNot(contains('hooks.hooks.')));
        expect(collisionCode, isNot(contains('hooks._')));
      },
    );

    test(
      'generates valid, dart-analyze-clean, compilable Dart for UserSession and all 10 golden fixtures',
      () async {
        final tmpDir = Directory.systemTemp.createTempSync('hsm_dart_codegen_');
        addTearDown(() => tmpDir.deleteSync(recursive: true));

        // Use the workspace's existing package_config.json by writing generated
        // files inside a temp folder that references the repo's pubspec or a
        // standalone package pointing to the local workspace packages.
        final repoRoot = Directory.current.parent.parent.path;
        final hsmPkgUri = _findHsmPackageRoot();
        File('${tmpDir.path}/pubspec.yaml').writeAsStringSync('''
name: codegen_verify
publish_to: none
environment:
  sdk: ^3.10.0
dependencies:
  hierarchical_state_machine:
    path: $hsmPkgUri
dev_dependencies:
  lints: ^6.0.0
''');
        File('${tmpDir.path}/analysis_options.yaml').writeAsStringSync(
          File('$repoRoot/analysis_options.yaml').readAsStringSync(),
        );
        final libDir = Directory('${tmpDir.path}/lib')..createSync();
        final binDir = Directory('${tmpDir.path}/bin')..createSync();

        // 1. Export UserSession from example/export_yaml.dart.
        final exportProc = await Process.run(Platform.resolvedExecutable, [
          'run',
          'example/export_yaml.dart',
        ]);
        expect(exportProc.exitCode, 0, reason: '${exportProc.stderr}');
        final userSessionYaml = exportProc.stdout as String;

        final fixtures = <({String fileBase, String yaml})>[
          (fileBase: 'user_session', yaml: userSessionYaml),
          for (final name in _tenGoldenFixtures)
            (
              fileBase: 'golden_$name',
              yaml: File(
                '../hsm_diagram/test/goldens/$name.hsm.yaml',
              ).readAsStringSync(),
            ),
          (
            fileBase: 'expression_guards',
            yaml: '''
machine: ExprGuards
initial: waiting
states:
  waiting:
    entry: _onEnter
    after:
      10s: { to: escalated, guard: "retryCount >= 3", action: _recordAuthError, kind: external }
    on:
      retry:
        - { to: running, guard: "attempts < maxAttempts && isReady", action: startRun, kind: external }
        - { guard: canRetry, action: _bump }
  running:
    on:
      complete: { to: done, guard: "!hasError && score >= 0.5", kind: external }
  escalated:
    type: terminate
  done:
    type: final
''',
          ),
          (
            fileBase: 'fterm_relay_connection',
            yaml: '''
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
      authFailed: { to: authFailed, action: _recordAuthError, kind: external }
      unconnected: unconnected
    states:
      unconnected:
        entry: _enterUnconnected
      connecting:
        entry: _enterConnecting
      authenticated:
        entry: _enterAuthenticated
      reconnecting:
        entry: _enterReconnecting
  authFailed:
    entry: _enterAuthFailed
    on:
      connecting: connecting
      authAccepted: authenticated
      sessionDirectory: authenticated
      unconnected: unconnected
      authFailed: { action: _onRepeatAuthFailed }
''',
          ),
          (
            fileBase: 'hook_collisions',
            yaml: '''
machine: HookCollisions
initial: a
states:
  a:
    entry: _foo
    exit: foo
    after:
      5s: { to: b, guard: "_retryCount >= 3 && retryCount < 10" }
    on:
      go: { to: b, guard: "hooks.retryCount >= 3", action: _in }
  b: {}
''',
          ),
        ];

        final imports = StringBuffer();
        final checks = StringBuffer();
        for (final fixture in fixtures) {
          final doc = parseHsmYaml(fixture.yaml);
          final code = doc.toDartCode();
          File(
            '${libDir.path}/${fixture.fileBase}.dart',
          ).writeAsStringSync(code);

          // Verify scoped border-port enums are emitted whenever the fixture
          // declares border ports.
          if (fixture.fileBase == 'user_session') {
            expect(code, contains('enum SessionEntry {'));
            expect(code, contains('enum SessionExit {'));
          } else if (fixture.fileBase == 'golden_09_deployment_workflow') {
            expect(code, contains('enum SessionEntry {'));
            expect(code, contains('enum SessionExit {'));
            expect(code, contains('enum PipelineEntry {'));
            expect(code, contains('enum PipelineExit {'));
          }

          final factoryMatch = RegExp(
            r'MachineBlueprint<[^>]+>\s+(create\w+Blueprint)\s*\(',
          ).firstMatch(code);
          expect(
            factoryMatch,
            isNotNull,
            reason: 'Missing factory in ${fixture.fileBase}.dart',
          );
          final factoryName = factoryMatch!.group(1)!;
          final alias = 'm_${fixture.fileBase}';
          imports.writeln(
            "import 'package:codegen_verify/${fixture.fileBase}.dart' as $alias;",
          );
          checks.writeln('''
  {
    final bp = $alias.$factoryName();
    final (machine, errors) = bp.compile();
    if (machine == null || errors.isNotEmpty) {
      throw StateError('${fixture.fileBase} failed to compile: \$errors');
    }
    machine.start();
    machine.stop();
  }''');
        }

        File('${binDir.path}/verify_all.dart').writeAsStringSync('''
$imports

void main() {
$checks
  // All ${fixtures.length} generated blueprints compiled and started cleanly.
}
''');

        final pubGet = await Process.run(Platform.resolvedExecutable, [
          'pub',
          'get',
          '--offline',
        ], workingDirectory: tmpDir.path);
        expect(
          pubGet.exitCode,
          0,
          reason: 'pub get failed:\n${pubGet.stdout}\n${pubGet.stderr}',
        );

        final analyze = await Process.run(Platform.resolvedExecutable, [
          'analyze',
          '--fatal-infos',
        ], workingDirectory: tmpDir.path);
        expect(
          analyze.exitCode,
          0,
          reason:
              'Generated Dart failed dart analyze --fatal-infos:\n'
              '${analyze.stdout}\n${analyze.stderr}',
        );

        final run = await Process.run(Platform.resolvedExecutable, [
          'run',
          'bin/verify_all.dart',
        ], workingDirectory: tmpDir.path);
        expect(
          run.exitCode,
          0,
          reason:
              'Generated blueprints failed runtime compile/start:\n'
              '${run.stdout}\n${run.stderr}',
        );
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  });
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
