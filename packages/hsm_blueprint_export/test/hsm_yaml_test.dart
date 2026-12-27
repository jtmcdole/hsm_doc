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

import 'dart:io';

import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hsm_blueprint_export/hsm_blueprint_export.dart';
import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:test/test.dart';

enum _State { root, idle, working, paused, done }

enum _Event { start, pause, resume, reset, ping }

enum _EnumA { idle }

enum _EnumB { idle }

enum _Ent { warm, fast, defStart }

enum _Ext { ok, abort }

void main() {
  group('HsmYamlEncoder root unwrapping, direction, and scalar safety', () {
    test('unwraps plain composite root and omits direction by default', () {
      final blueprint = MachineBlueprint<String, String>(
        name: 'SimpleMachine',
        root: .composite(
          id: 'root',
          initial: 'idle',
          children: [
            .composite(
              id: 'idle',
              on: {'go': .to(target: 'active')},
            ),
            .composite(id: 'active'),
          ],
        ),
      );

      final yaml = blueprint.toHsmYaml();
      expect(yaml, contains('machine: SimpleMachine\n'));
      expect(yaml, isNot(contains('direction:')));
      expect(yaml, contains('initial: idle\n'));
      expect(yaml, contains('states:\n'));
      expect(yaml, contains('  idle:\n'));
      expect(yaml, contains('      go: active\n'));
      expect(yaml, contains('  active: {}\n'));
      expect(yaml, isNot(contains('  root:')));
      expect(const HsmValidator().validate(parseHsmYaml(yaml)), isEmpty);
    });

    test('emits explicit direction and custom machineName when specified', () {
      final blueprint = MachineBlueprint<String, String>(
        name: 'Original',
        root: .composite(
          id: 'root',
          initial: 'a',
          children: [.composite(id: 'a')],
        ),
      );

      final tbYaml = blueprint.toHsmYaml(
        direction: .tb,
        machineName: 'CustomName',
      );
      expect(tbYaml, contains('machine: CustomName\n'));
      expect(tbYaml, contains('direction: tb\n'));
      expect(parseHsmYaml(tbYaml).direction, LayoutDirection.tb);

      final lrYaml = blueprint.toHsmYaml(direction: .lr);
      expect(lrYaml, contains('machine: Original\n'));
      expect(lrYaml, contains('direction: lr\n'));
      expect(parseHsmYaml(lrYaml).direction, LayoutDirection.lr);
    });

    test(
      'wraps rich composite root with lifecycle/handlers and parallel root',
      () {
        final richRoot = MachineBlueprint<String, String>(
          name: 'RichRoot',
          root: .composite(
            id: 'top',
            initial: 'child',
            entry: () {},
            on: {'reset': .to(target: 'child')},
            children: [.composite(id: 'child')],
          ),
        );
        final richYaml = richRoot.toHsmYaml();
        expect(richYaml, contains('initial: top\n'));
        expect(richYaml, contains('states:\n  top:\n'));
        expect(richYaml, contains('    entry: onEnter\n'));
        expect(richYaml, contains('    states:\n      child: {}\n'));
        expect(const HsmValidator().validate(parseHsmYaml(richYaml)), isEmpty);

        final parallelRoot = MachineBlueprint<String, String>(
          name: 'ParallelRoot',
          root: .parallel(
            id: 'cluster',
            children: [
              .composite(
                id: 'r1',
                initial: 'a1',
                children: [.composite(id: 'a1')],
              ),
              .composite(
                id: 'r2',
                initial: 'b1',
                children: [.composite(id: 'b1')],
              ),
            ],
          ),
        );
        final parYaml = parallelRoot.toHsmYaml();
        expect(parYaml, contains('initial: cluster\n'));
        expect(parYaml, contains('  cluster:\n    type: parallel\n'));
        expect(parYaml, contains('    regions:\n'));
        expect(parYaml, contains('      r1:\n'));
        expect(parYaml, contains('      r2:\n'));
        expect(const HsmValidator().validate(parseHsmYaml(parYaml)), isEmpty);
      },
    );

    test(
      'formats enum state IDs and events via .name and disambiguates collisions',
      () {
        final enumBp = MachineBlueprint<_State, _Event>(
          name: 'EnumMachine',
          root: .composite(
            id: .root,
            initial: .idle,
            children: [
              .composite(
                id: .idle,
                defer: const {.ping},
                on: {.start: .to(target: .working)},
              ),
              .composite(
                id: .working,
                on: {
                  .pause: .to(target: .paused),
                  .reset: .to(target: .idle, kind: .external),
                },
              ),
              .composite(
                id: .paused,
                on: {.resume: .to(target: .working)},
              ),
              .finish(id: .done),
            ],
          ),
        );

        final yaml = enumBp.toHsmYaml();
        expect(yaml, contains('initial: idle\n'));
        expect(yaml, contains('    defer: [ping]\n'));
        expect(yaml, contains('      start: working\n'));
        expect(yaml, contains('      reset: { to: idle, kind: external }\n'));
        expect(yaml, isNot(contains('kind: local')));
        expect(yaml, isNot(contains('_State.')));
        expect(yaml, isNot(contains('_Event.')));
        expect(const HsmValidator().validate(parseHsmYaml(yaml)), isEmpty);

        // Distinct enum types sharing `.idle` get deterministic unique keys.
        final colliding = MachineBlueprint<Enum, String>(
          name: 'Collision',
          root: .composite(
            id: _State.root,
            initial: _EnumA.idle,
            children: [
              .composite(
                id: _EnumA.idle,
                on: {'next': .to(target: _EnumB.idle)},
              ),
              .composite(id: _EnumB.idle),
            ],
          ),
        );
        final colYaml = colliding.toHsmYaml();
        expect(colYaml, contains('  idle:\n'));
        expect(colYaml, contains('      next: _EnumB_idle\n'));
        expect(colYaml, contains('  _EnumB_idle: {}\n'));
        expect(const HsmValidator().validate(parseHsmYaml(colYaml)), isEmpty);
      },
    );

    test('quotes unsafe YAML scalars and reserved literals cleanly', () {
      final bp = MachineBlueprint<String, String>(
        name: 'Demo: v1 {strict}',
        root: .composite(
          id: 'root',
          initial: 'on',
          children: [
            .composite(
              id: 'on',
              on: {
                'true': .to(target: '123-state'),
                'ev:special': .to(target: 'has space'),
              },
            ),
            .composite(id: '123-state'),
            .composite(id: 'has space'),
          ],
        ),
      );
      final yaml = bp.toHsmYaml();
      expect(yaml, contains('machine: "Demo: v1 {strict}"\n'));
      expect(yaml, contains('initial: "on"\n'));
      expect(yaml, contains('  "on":\n'));
      expect(yaml, contains('      "true": "123-state"\n'));
      expect(yaml, contains('      "ev:special": "has space"\n'));
      expect(const HsmValidator().validate(parseHsmYaml(yaml)), isEmpty);
    });
  });

  group('HsmYamlEncoder transition kinds, lifecycle, timers, and completions', () {
    test(
      'distinguishes internal, hierarchical local, and external transitions',
      () {
        final bp = MachineBlueprint<String, String>(
          name: 'Kinds',
          root: .composite(
            id: 'root',
            initial: 'active',
            children: [
              .composite(
                id: 'active',
                initial: 'standby',
                entry: () {},
                doActivity: (_) async {},
                exit: () {},
                defer: const {'refresh', 'sync'},
                on: {
                  'ping': .to(guard: (_, _) => true, action: (_, _) {}),
                  'noop': .to(),
                  'softReset': .to(
                    target: 'standby',
                    kind: .local,
                    action: (_, _) {},
                  ),
                  'hardReset': .to(
                    target: 'active',
                    kind: .external,
                    action: (_, _) {},
                  ),
                  'selfLocal': .to(target: 'active', kind: .local),
                },
                children: [
                  .composite(id: 'standby'),
                  .composite(
                    id: 'armed',
                    on: {'recenter': .to(target: 'active', kind: .local)},
                  ),
                ],
              ),
            ],
          ),
        );

        final yaml = bp.toHsmYaml();
        expect(yaml, contains('    entry: onEnter\n'));
        expect(yaml, contains('    do: doActivity\n'));
        expect(yaml, contains('    exit: onExit\n'));
        expect(yaml, contains('    defer: [refresh, sync]\n'));
        expect(
          yaml,
          contains('      ping: { guard: guard, action: action }\n'),
        );
        expect(yaml, contains('      noop: {}\n'));
        expect(
          yaml,
          contains('      softReset: { to: standby, action: action }\n'),
        );
        expect(
          yaml,
          contains(
            '      hardReset: { to: active, action: action, kind: external }\n',
          ),
        );
        expect(yaml, isNot(contains('kind: local')));
        expect(yaml, contains('      selfLocal: active\n'));
        expect(yaml, contains('          recenter: active\n'));
        expect(const HsmValidator().validate(parseHsmYaml(yaml)), isEmpty);
      },
    );

    test(
      'omits default kind: local on parent-to-child transitions and preserves explicit kind: external (fterm-relay-connection)',
      () {
        final bp = MachineBlueprint<String, String>(
          name: 'fterm-relay-connection',
          root: .composite(
            id: 'root',
            initial: 'recoverable',
            children: [
              .composite(
                id: 'recoverable',
                initial: 'unconnected',
                on: {
                  'connectFailed': .to(target: 'reconnecting'),
                  'disconnected': .to(target: 'reconnecting', kind: .local),
                  'forceReconnect': .to(
                    target: 'reconnecting',
                    kind: .external,
                  ),
                  'authFailed': .to(
                    target: 'authFailed',
                    action: (_, _) {},
                    kind: .external,
                  ),
                },
                children: [
                  .composite(id: 'unconnected'),
                  .composite(id: 'reconnecting'),
                ],
              ),
              .composite(
                id: 'authFailed',
                on: {'authFailed': .to(action: (_, _) {})},
              ),
            ],
          ),
        );

        final yaml = bp.toHsmYaml();
        expect(yaml, contains('      connectFailed: reconnecting\n'));
        expect(yaml, contains('      disconnected: reconnecting\n'));
        expect(
          yaml,
          contains(
            '      forceReconnect: { to: reconnecting, kind: external }\n',
          ),
        );
        expect(
          yaml,
          contains(
            '      authFailed: { to: authFailed, action: action, kind: external }\n',
          ),
        );
        expect(yaml, contains('      authFailed: { action: action }\n'));
        expect(yaml, isNot(contains('kind: local')));

        final parsed = parseHsmYaml(yaml);
        expect(const HsmValidator().validate(parsed), isEmpty);
        final recOn = parsed.states['recoverable']!.on;
        expect(recOn['connectFailed']!.single.kind, EdgeKind.local);
        expect(recOn['disconnected']!.single.kind, EdgeKind.local);
        expect(recOn['forceReconnect']!.single.kind, EdgeKind.external);
        expect(recOn['authFailed']!.single.kind, EdgeKind.external);
      },
    );

    test(
      'groups duplicate after durations under one key and emits completions',
      () {
        final bp = MachineBlueprint<String, String>(
          name: 'TimersAndCompletion',
          root: .composite(
            id: 'root',
            initial: 'warmUp',
            children: [
              .composite(
                id: 'warmUp',
                after: [
                  .to(
                    duration: const Duration(seconds: 15),
                    target: 'fastCook',
                    guard: () => true,
                    action: () {},
                    kind: .external,
                  ),
                  .to(
                    duration: const Duration(seconds: 15),
                    target: 'slowCook',
                    guard: () => false,
                    kind: .external,
                  ),
                  .to(
                    duration: const Duration(milliseconds: 500),
                    target: 'abort',
                    kind: .external,
                  ),
                ],
                completion: [
                  .to(target: 'fastCook', guard: () => true),
                  .to(target: 'slowCook'),
                ],
              ),
              .composite(id: 'fastCook'),
              .composite(id: 'slowCook'),
              .terminate(id: 'abort'),
            ],
          ),
        );

        final yaml = bp.toHsmYaml();
        expect(
          yaml,
          contains(
            '    after:\n'
            '      15s:\n'
            '        - { to: fastCook, guard: guard_1, action: action, kind: external }\n'
            '        - { to: slowCook, guard: guard_2, kind: external }\n'
            '      500ms: { to: abort, kind: external }\n',
          ),
        );
        expect(yaml, isNot(contains('kind: local')));
        expect(
          yaml,
          contains(
            '    completion:\n'
            '      - { to: fastCook, guard: guard }\n'
            '      - slowCook\n',
          ),
        );
        expect(const HsmValidator().validate(parseHsmYaml(yaml)), isEmpty);
      },
    );
  });

  group('HsmYamlEncoder pseudostates, border ports, and history', () {
    test('encodes choice, junction, fork, join, final, and terminate', () {
      final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
        name: 'Pseudostates',
        root: .composite(
          id: 'root',
          initial: 'intake',
          children: [
            .composite(
              id: 'intake',
              on: {'eval': .to(target: 'gate')},
            ),
            .junction(
              id: 'gate',
              transitions: [.to(target: 'decide', guard: (_, _) => true)],
              defaultTransition: .to(target: 'done'),
            ),
            .choice(
              id: 'decide',
              transitions: [
                .to(target: 'split', guard: (_, _) => true, action: (_, _) {}),
                .to(target: 'done', guard: (_, _) => false),
              ],
              defaultTransition: .to(target: 'panic', action: (_, _) {}),
            ),
            .fork(
              id: 'split',
              transitions: [
                .to(target: 'a1'),
                .to(target: 'b1', action: (_, _) {}),
              ],
            ),
            .composite(
              id: 'wrapper',
              initial: 'par',
              exitPoints: {.ok: .to(target: 'done')},
              children: [
                .parallel(
                  id: 'par',
                  children: [
                    .composite(
                      id: 'regA',
                      initial: 'a1',
                      children: [
                        .composite(
                          id: 'a1',
                          completion: [.to(target: 'join1')],
                        ),
                      ],
                    ),
                    .composite(
                      id: 'regB',
                      initial: 'b1',
                      children: [
                        .composite(
                          id: 'b1',
                          completion: [.to(target: 'join1')],
                        ),
                      ],
                    ),
                  ],
                ),
                .join(
                  id: 'join1',
                  transitions: [.to(exit: .ok, guard: () => true)],
                  defaultTransition: .to(target: 'panic'),
                ),
              ],
            ),
            .finish(id: 'done'),
            .terminate(id: 'panic'),
          ],
        ),
      );

      final yaml = bp.toHsmYaml();
      expect(yaml, contains('  gate:\n    type: junction\n'));
      expect(yaml, contains('      - { to: decide, guard: guard_1 }\n'));
      expect(yaml, contains('    else: done\n'));
      expect(yaml, contains('  decide:\n    type: choice\n'));
      expect(
        yaml,
        contains('      - { to: split, guard: guard_1, action: action }\n'),
      );
      expect(yaml, contains('      - { to: done, guard: guard_2 }\n'));
      expect(yaml, contains('    else: { to: panic, action: action }\n'));
      expect(
        yaml,
        contains(
          '  split:\n'
          '    type: fork\n'
          '    targets:\n'
          '      - a1\n'
          '      - { to: b1, action: action }\n',
        ),
      );
      expect(yaml, contains('      join1:\n        type: join\n'));
      expect(
        yaml,
        contains('          - { exit: ok, owner: wrapper, guard: guard_1 }\n'),
      );
      expect(yaml, contains('        else: panic\n'));
      expect(yaml, contains('  done:\n    type: final\n'));
      expect(yaml, contains('  panic:\n    type: terminate\n'));
      expect(const HsmValidator().validate(parseHsmYaml(yaml)), isEmpty);
    });

    test(
      'encodes parallel regions, border ports with unguarded branch last, and history',
      () {
        final bp = PortMachineBlueprint<String, String, _Ent, _Ext>(
          name: 'PortsAndHistory',
          root: .composite(
            id: 'root',
            initial: 'idle',
            children: [
              .composite(
                id: 'idle',
                on: {
                  'enterWarm': .to(
                    target: 'session',
                    entry: .warm,
                    kind: .external,
                  ),
                  'resumeShallow': .to(
                    target: 'session',
                    history: .shallow,
                    kind: .external,
                  ),
                  'resumeDeep': .to(
                    target: 'session',
                    history: .deep,
                    kind: .external,
                  ),
                },
              ),
              .composite(
                id: 'session',
                initial: 'fullInit',
                shallowHistoryDefault: .to(target: 'fullInit'),
                deepHistoryDefault: .to(target: 'ready', action: () {}),
                entryPoints: {
                  .defStart: .defaultEntry(),
                  .warm: .any([
                    .to(target: 'fullInit'),
                    .to(target: 'ready', guard: (_, _) => true),
                  ]),
                },
                exitPoints: {
                  .ok: .to(target: 'cluster', entry: .fast),
                  .abort: .to(target: 'idle', action: (_, _) {}),
                },
                children: [
                  .composite(id: 'fullInit'),
                  .composite(
                    id: 'ready',
                    on: {
                      'finish': .to(exit: .ok),
                      'cancel': .to(exit: .abort),
                    },
                  ),
                ],
              ),
              .parallel(
                id: 'cluster',
                entryPoints: {
                  .fast: .any([.to(target: 'r1s1'), .to(target: 'r2s1')]),
                },
                exitPoints: {.ok: .to(target: 'idle', guard: (_, _) => true)},
                children: [
                  .composite(
                    id: 'reg1',
                    initial: 'r1s1',
                    children: [
                      .composite(
                        id: 'r1s1',
                        on: {'done': .to(exit: .ok)},
                      ),
                    ],
                  ),
                  .composite(
                    id: 'reg2',
                    initial: 'r2s1',
                    children: [
                      .composite(
                        id: 'r2s1',
                        on: {'done': .to(exit: .ok)},
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );

        final yaml = bp.toHsmYaml();
        expect(yaml, contains('    shallowHistoryDefault: fullInit\n'));
        expect(
          yaml,
          contains(
            '    deepHistoryDefault: { to: ready, action: historyAction }\n',
          ),
        );
        expect(yaml, contains('      defStart: default\n'));
        // Guarded branch ordered BEFORE unguarded branch (`fullInit` last).
        expect(
          yaml,
          contains(
            '      warm:\n'
            '        - { to: ready, guard: guard }\n'
            '        - fullInit\n',
          ),
        );
        expect(yaml, contains('      ok: { to: cluster, entry: fast }\n'));
        expect(yaml, contains('          finish: { exit: ok }\n'));
        expect(
          yaml,
          contains(
            '      enterWarm: { to: session, entry: warm, kind: external }\n',
          ),
        );
        expect(
          yaml,
          contains(
            '      resumeShallow: { to: session, kind: external, history: shallow }\n',
          ),
        );
        expect(
          yaml,
          contains(
            '      resumeDeep: { to: session, kind: external, history: deep }\n',
          ),
        );
        expect(yaml, isNot(contains('kind: local')));
        expect(const HsmValidator().validate(parseHsmYaml(yaml)), isEmpty);
      },
    );

    test('example/export_yaml.dart runs and writes valid .hsm.yaml', () async {
      final tmpDir = Directory.systemTemp.createTempSync('hsm_yaml_example_');
      addTearDown(() => tmpDir.deleteSync(recursive: true));
      final outFile = File('${tmpDir.path}/user_session.hsm.yaml');

      final proc = await Process.run(Platform.resolvedExecutable, [
        'run',
        'example/export_yaml.dart',
        '--tb',
        outFile.path,
      ]);
      expect(proc.exitCode, 0, reason: '${proc.stderr}');
      expect(outFile.existsSync(), isTrue);

      final yaml = outFile.readAsStringSync();
      expect(yaml, contains('machine: UserSession\n'));
      expect(yaml, contains('direction: tb\n'));
      expect(yaml, contains('verified: { to: active, kind: external }\n'));
      expect(yaml, contains('15s: { exit: timedOut, kind: external }\n'));
      expect(yaml, isNot(contains('kind: local')));

      final analysis = const StudioAnalyzer().analyze(yaml);
      expect(analysis.diagnostics, isEmpty);
      final svg = const SvgEncoder().encode(
        const SceneLayouter().layout(analysis.document!),
      );
      expect(svg, startsWith('<svg'));
    });
  });
}
