import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hsm_blueprint_export/hsm_blueprint_export.dart';
import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:test/test.dart';

enum _AppState {
  root,
  idle,
  session,
  cachedInit,
  fullInit,
  ready,
  pipeline,
  buildRegion,
  compileDefault,
  compileFast,
  testRegion,
  testDefault,
  testFast,
  telemetryRegion,
  telemetryActive,
  deployed,
  error,
}

enum _AppEvent {
  warmStart,
  coldStart,
  runPipeline,
  buildDone,
  testsDone,
  abort,
  reset,
}

enum _EntryPort { warm, cold, fast }

enum _ExitPort { success, abort }

void _enterSession() {}
void _exitSession() {}
void _warmResume(_AppEvent? _, Object? _) {}
bool _hasWarmCache(_AppEvent? _, Object? _) => true;
bool _releaseApproved(_AppEvent? _, Object? _) => true;
void _promoteRelease(_AppEvent? _, Object? _) {}

void main() {
  group('BlueprintExporter on DeploymentWorkflow', () {
    late PortMachineBlueprint<_AppState, _AppEvent, _EntryPort, _ExitPort>
    blueprint;

    setUp(() {
      blueprint = PortMachineBlueprint(
        name: 'DeploymentWorkflow',
        root: .composite(
          id: .root,
          initial: .idle,
          children: [
            .composite(
              id: .idle,
              on: {
                .warmStart: .to(target: .session, entry: .warm),
                .coldStart: .to(target: .session, entry: .cold),
                .runPipeline: .to(target: .pipeline, entry: .fast),
              },
            ),
            .composite(
              id: .session,
              initial: .fullInit,
              entry: _enterSession,
              exit: _exitSession,
              entryPoints: {
                .warm: .to(target: .ready, action: _warmResume),
                .cold: .any([
                  .to(target: .cachedInit, guard: _hasWarmCache),
                  .to(target: .fullInit),
                ]),
              },
              exitPoints: {
                .success: .to(target: .pipeline, entry: .fast),
                .abort: .to(target: .error),
              },
              children: [
                .composite(
                  id: .cachedInit,
                  on: {.runPipeline: .to(target: .ready)},
                ),
                .composite(
                  id: .fullInit,
                  on: {.warmStart: .to(target: .ready)},
                ),
                .composite(
                  id: .ready,
                  on: {
                    .runPipeline: .to(exit: .success),
                    .abort: .to(exit: .abort),
                  },
                ),
              ],
            ),
            .parallel(
              id: .pipeline,
              entryPoints: {
                .fast: .any([
                  .to(target: .compileFast),
                  .to(target: .testFast),
                ]),
              },
              exitPoints: {
                .success: .to(
                  target: .deployed,
                  guard: _releaseApproved,
                  action: _promoteRelease,
                ),
                .abort: .to(target: .error),
              },
              children: [
                .composite(
                  id: .buildRegion,
                  initial: .compileDefault,
                  children: [
                    .composite(id: .compileDefault),
                    .composite(
                      id: .compileFast,
                      on: {
                        .buildDone: .to(exit: .success),
                        .abort: .to(exit: .abort),
                      },
                    ),
                  ],
                ),
                .composite(
                  id: .testRegion,
                  initial: .testDefault,
                  children: [
                    .composite(id: .testDefault),
                    .composite(
                      id: .testFast,
                      on: {.testsDone: .to(exit: .success)},
                    ),
                  ],
                ),
                .composite(
                  id: .telemetryRegion,
                  initial: .telemetryActive,
                  children: [.composite(id: .telemetryActive)],
                ),
              ],
            ),
            .composite(
              id: .deployed,
              on: {.reset: .to(target: .idle)},
            ),
            .composite(
              id: .error,
              on: {.reset: .to(target: .idle)},
            ),
          ],
        ),
      );
    });

    test('exports DeploymentWorkflow to valid HsmDocument, YAML, and SVG', () {
      const options = BlueprintExportOptions<_AppState, _AppEvent>(
        callbackNames: {
          _enterSession: 'enterSession',
          _exitSession: 'exitSession',
          _warmResume: 'warmResume',
          _hasWarmCache: 'hasWarmCache',
          _releaseApproved: 'releaseApproved',
          _promoteRelease: 'promoteRelease',
        },
      );

      final doc = blueprint.toHsmDocument(options: options);
      expect(doc.machine, 'DeploymentWorkflow');
      expect(doc.initial, 'idle');
      expect(doc.states['session']!.entry, 'enterSession');
      expect(
        doc.states['session']!.entryPoints['warm']!.branches.single.action,
        'warmResume',
      );
      expect(
        doc.states['pipeline']!.exitPoints['success']!.branches.single.guard,
        'releaseApproved',
      );

      // Round-trip through YAML writer and strict checked_yaml parser.
      final yaml = blueprint.exportHsmYaml(options: options);
      final parsed = parseHsmYaml(yaml);
      expect(const HsmValidator().validate(parsed), isEmpty);

      // Direct built-in HSM 4.0 toHsmYaml() also parses and validates cleanly.
      final directYaml = blueprint.toHsmYaml();
      expect(const HsmValidator().validate(parseHsmYaml(directYaml)), isEmpty);

      final svg = blueprint.toHsmSvg(options: options);
      expect(svg, startsWith('<svg'));
      expect(svg, contains('DeploymentWorkflow'));
      expect(svg, contains('promoteRelease'));
    });
  });

  group('Pseudostates, timers, history, and duration formatting', () {
    test(
      'exports choice, junction, fork, join, finish, terminate, after, and history',
      () {
        final bp = MachineBlueprint<String, String>(
          name: 'FullFeatures',
          root: .composite(
            id: 'root',
            initial: 'start',
            children: [
              .composite(
                id: 'start',
                defer: const {'later'},
                doActivity: (_) async {},
                after: [
                  .to(
                    duration: const Duration(seconds: 30),
                    target: 'decide',
                    kind: .external,
                  ),
                ],
                on: {
                  'go': .to(target: 'gate'),
                  'ping': .to(action: (_, _) {}),
                },
              ),
              .junction(
                id: 'gate',
                transitions: [.to(target: 'split', guard: (_, _) => true)],
                defaultTransition: .to(target: 'endState'),
              ),
              .choice(
                id: 'decide',
                transitions: [
                  .to(target: 'group', history: .deep, guard: (_, _) => false),
                ],
                defaultTransition: .to(target: 'stopAll'),
              ),
              .fork(
                id: 'split',
                transitions: [
                  .to(target: 'a1'),
                  .to(target: 'b1'),
                ],
              ),
              .parallel(
                id: 'par',
                children: [
                  .composite(
                    id: 'regA',
                    initial: 'a1',
                    children: [
                      .composite(
                        id: 'a1',
                        completion: [.to(target: 'merge')],
                      ),
                    ],
                  ),
                  .composite(
                    id: 'regB',
                    initial: 'b1',
                    children: [
                      .composite(
                        id: 'b1',
                        completion: [.to(target: 'merge')],
                      ),
                    ],
                  ),
                ],
              ),
              .join(
                id: 'merge',
                transitions: [.to(target: 'group', guard: () => true)],
                defaultTransition: .to(target: 'endState'),
              ),
              .composite(
                id: 'group',
                initial: 'g1',
                shallowHistoryDefault: .to(target: 'g1'),
                deepHistoryDefault: .to(target: 'g1', action: () {}),
                entryPoints: {_EntryPort.warm: .defaultEntry()},
                children: [.composite(id: 'g1')],
              ),
              .finish(id: 'endState'),
              .terminate(id: 'stopAll'),
            ],
          ),
        );

        final yaml = bp.toHsmYaml();
        final reparsed = parseHsmYaml(yaml);
        expect(const HsmValidator().validate(reparsed), isEmpty);
        expect(reparsed.states['gate']!.effectiveType, NodeKind.junction);
        expect(reparsed.states['decide']!.effectiveType, NodeKind.choice);
        expect(reparsed.states['split']!.effectiveType, NodeKind.fork);
        expect(reparsed.states['merge']!.effectiveType, NodeKind.join);
        expect(reparsed.states['endState']!.effectiveType, NodeKind.finish);
        expect(reparsed.states['stopAll']!.effectiveType, NodeKind.terminate);
        expect(
          reparsed.states['group']!.entryPoints['warm']!.isDefaultEntry,
          isTrue,
        );
        expect(reparsed.states['start']!.after.single.duration, '30s');
      },
    );

    test('formats durations concisely across units', () {
      expect(formatDuration(Duration.zero), '0ms');
      expect(formatDuration(const Duration(days: 2)), '2d');
      expect(formatDuration(const Duration(hours: 3)), '3h');
      expect(formatDuration(const Duration(minutes: 5)), '5m');
      expect(formatDuration(const Duration(seconds: 45)), '45s');
      expect(formatDuration(const Duration(milliseconds: 250)), '250ms');
      expect(formatDuration(const Duration(microseconds: 75)), '75us');
    });
  });
}
