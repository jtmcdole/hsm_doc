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

final class _DocumentStats {
  final Map<String, NodeKind> stateKinds;
  final Map<String, int> regionCounts;
  final Map<String, Set<String>> entryPorts;
  final Map<String, Set<String>> defaultEntryPorts;
  final Map<String, Set<String>> exitPorts;
  final Map<String, String?> shallowDefaults;
  final Map<String, String?> deepDefaults;
  final int totalTransitions;

  const _DocumentStats({
    required this.stateKinds,
    required this.regionCounts,
    required this.entryPorts,
    required this.defaultEntryPorts,
    required this.exitPorts,
    required this.shallowDefaults,
    required this.deepDefaults,
    required this.totalTransitions,
  });

  factory _DocumentStats.fromDocument(HsmDocument doc) {
    final kinds = <String, NodeKind>{};
    final regionCounts = <String, int>{};
    final entries = <String, Set<String>>{};
    final defaultEntries = <String, Set<String>>{};
    final exits = <String, Set<String>>{};
    final shallow = <String, String?>{};
    final deep = <String, String?>{};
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
          regionCounts[key] = value.regions.length;
        }
        entries[key] = {...value.entryPoints.keys};
        defaultEntries[key] = {
          for (final MapEntry(key: port, value: spec)
              in value.entryPoints.entries)
            if (spec.isDefaultEntry) port,
        };
        exits[key] = {...value.exitPoints.keys};
        shallow[key] = value.shallowHistoryDefault?.to;
        deep[key] = value.deepHistoryDefault?.to;

        transitions += countHandlers(value.on, value.after, value.completion);
        transitions += value.branches.length;
        if (value.elseBranch != null) transitions++;
        transitions += value.targets.length;
        for (final spec in value.entryPoints.values) {
          transitions += spec.branches.length;
        }
        for (final spec in value.exitPoints.values) {
          transitions += spec.branches.length;
        }
        walk(value.childMap);
      }
    }

    walk(doc.isParallelRoot ? doc.regions : doc.states);
    return _DocumentStats(
      stateKinds: kinds,
      regionCounts: regionCounts,
      entryPorts: entries,
      defaultEntryPorts: defaultEntries,
      exitPorts: exits,
      shallowDefaults: shallow,
      deepDefaults: deep,
      totalTransitions: transitions,
    );
  }
}

Future<String> _blueprintFingerprint(Machine<String, String> machine) async {
  machine.start();
  try {
    final snapshot = await const Serializer<String, String>().encode(machine);
    final decoded = jsonDecode(snapshot) as Map<String, dynamic>;
    return decoded['fingerprint'] as String;
  } finally {
    machine.stop();
  }
}

void main() {
  const analyzer = StudioAnalyzer();
  const compiler = HsmBlueprintCompiler();
  const layouter = SceneLayouter();
  const svgEncoder = SvgEncoder();

  group('StateMachineBlueprint.toHsmYaml() 10-golden round-trip parity', () {
    for (final name in _tenGoldenFixtures) {
      test(
        'round-trips $name with zero new diagnostics, matching structure, fingerprint, and SVG',
        () async {
          final file = File('../hsm_diagram/test/goldens/$name.hsm.yaml');
          expect(
            file.existsSync(),
            isTrue,
            reason: 'Missing fixture ${file.path}',
          );
          final originalYaml = file.readAsStringSync();

          final originalAnalysis = analyzer.analyze(originalYaml);
          expect(originalAnalysis.hasErrors, isFalse);
          final originalDoc = originalAnalysis.document!;

          // 1. Compile original .hsm.yaml into an HSM 4.0 blueprint & live machine.
          final compiledOrig = compiler.compileBlueprint(
            originalDoc,
            spanIndex: originalAnalysis.spanIndex,
          );
          expect(compiledOrig.diagnostics, isEmpty);
          expect(compiledOrig.machine, isNotNull);

          // 2. Emit .hsm.yaml directly via toHsmYaml(), omitting redundant
          //    default `kind: local` while preserving explicit `kind: external`.
          final emittedYaml = compiledOrig.toHsmYaml();
          expect(emittedYaml, contains('machine:'));
          expect(emittedYaml, isNot(contains('kind: local')));

          // Verify bare blueprint.toHsmYaml() (no formatPort) also compiles cleanly.
          final bareYaml = compiledOrig.blueprint.toHsmYaml();
          expect(analyzer.analyze(bareYaml).hasErrors, isFalse);

          // 3. Re-parse and re-analyze emitted YAML via StudioAnalyzer.
          final roundTripAnalysis = analyzer.analyze(emittedYaml);
          final errors = [
            for (final d in roundTripAnalysis.diagnostics)
              if (d.severity == .error) d,
          ];
          expect(
            errors,
            isEmpty,
            reason: '$name emitted YAML had errors:\n$errors\n\n$emittedYaml',
          );

          // Zero newly introduced warnings (only pre-existing unhandled defer
          // warnings from fixtures 01 & 10 if present in original).
          final origWarnMessages = {
            for (final d in originalAnalysis.diagnostics)
              if (d.severity == .warning) d.message,
          };
          final newWarnings = [
            for (final d in roundTripAnalysis.diagnostics)
              if (d.severity == .warning &&
                  !origWarnMessages.contains(d.message))
                d,
          ];
          expect(
            newWarnings,
            isEmpty,
            reason:
                '$name emitted YAML introduced unexpected warnings:\n'
                '$newWarnings\n\n$emittedYaml',
          );

          // 4. Verify structural AST parity (states, pseudostate kinds, region
          //    counts, border ports, history defaults, and transition counts).
          final roundTripDoc = roundTripAnalysis.document!;
          final origStats = _DocumentStats.fromDocument(originalDoc);
          final rtStats = _DocumentStats.fromDocument(roundTripDoc);
          expect(rtStats.stateKinds, origStats.stateKinds);
          expect(rtStats.regionCounts, origStats.regionCounts);
          expect(rtStats.entryPorts, origStats.entryPorts);
          expect(rtStats.defaultEntryPorts, origStats.defaultEntryPorts);
          expect(rtStats.exitPorts, origStats.exitPorts);
          expect(rtStats.shallowDefaults, origStats.shallowDefaults);
          expect(rtStats.deepDefaults, origStats.deepDefaults);
          expect(rtStats.totalTransitions, origStats.totalTransitions);

          // 5. Verify HSM 4.0 Serializer SHA-1 structural fingerprint parity.
          final compiledRt = compiler.compileBlueprint(
            roundTripDoc,
            spanIndex: roundTripAnalysis.spanIndex,
          );
          expect(compiledRt.diagnostics, isEmpty);
          expect(compiledRt.machine, isNotNull);

          final origFp = await _blueprintFingerprint(compiledOrig.machine!);
          final rtFp = await _blueprintFingerprint(compiledRt.machine!);
          expect(
            rtFp,
            origFp,
            reason:
                '$name blueprint structural fingerprint diverged on round-trip',
          );

          // 6. Verify clean layout & SVG encoding through hsm_diagram.
          final scene = layouter.layout(roundTripDoc);
          expect(scene.cards, isNotEmpty);
          final svg = svgEncoder.encode(scene);
          expect(svg, startsWith('<svg'));
          expect(svg, contains('<text'));
        },
      );
    }

    test(
      'emits zero errors and zero warnings for a full blueprint with handled defer',
      () {
        final bp = MachineBlueprint<String, String>(
          name: 'CleanDeferRoundTrip',
          root: .composite(
            id: 'root',
            initial: 'busy',
            children: [
              .composite(
                id: 'busy',
                defer: const {'refresh'},
                on: {'done': .to(target: 'ready', kind: .external)},
              ),
              .composite(
                id: 'ready',
                on: {
                  'refresh': .to(action: (_, _) {}),
                  'restart': .to(target: 'busy', kind: .external),
                },
              ),
            ],
          ),
        );

        final yaml = bp.toHsmYaml();
        final result = analyzer.analyze(yaml);
        expect(result.diagnostics, isEmpty);
      },
    );
  });
}
