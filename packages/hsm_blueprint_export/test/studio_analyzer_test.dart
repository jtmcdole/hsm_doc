import 'dart:io';

import 'package:hsm_blueprint_export/hsm_blueprint_export.dart';
import 'package:test/test.dart';

void main() {
  const analyzer = StudioAnalyzer();

  group('HSM 4.0 live blueprint compilation across golden fixtures', () {
    test(
      'compiles every golden .hsm.yaml machine through HSM 4.0 with zero errors',
      () {
        final goldenDir = Directory('../hsm_diagram/test/goldens');
        final files = [
          for (final entity in goldenDir.listSync())
            if (entity is File && entity.path.endsWith('.hsm.yaml')) entity,
        ]..sort((a, b) => a.path.compareTo(b.path));
        expect(files.length, greaterThanOrEqualTo(10));

        for (final file in files) {
          final result = analyzer.analyze(file.readAsStringSync());
          final errors = [
            for (final d in result.diagnostics)
              if (d.severity == .error) d,
          ];
          expect(
            errors,
            isEmpty,
            reason: '${file.path} produced unexpected errors: $errors',
          );
        }
      },
    );

    test(
      'catches HSM 4.0 Fork orthogonal-region violation with source location',
      () {
        const yaml = '''
machine: BadFork
initial: start
states:
  start:
    on:
      go: badSplit
  badSplit:
    type: fork
    targets:
      - a1
      - a2
  par:
    type: parallel
    regions:
      regionA:
        initial: a1
        states:
          a1:
          a2:
      regionB:
        initial: b1
        states:
          b1:
''';
        final result = analyzer.analyze(yaml);
        expect(result.hasErrors, isTrue);
        final forkErr = result.diagnostics.firstWhere(
          (d) => d.severity == .error && d.source == 'hsm',
        );
        expect(forkErr.sourceKey, 'state:badSplit');
        expect(forkErr.line, 6);
      },
    );

    test(
      'catches HSM 4.0 EntryPoint lineage violation and translates port name',
      () {
        const yaml = '''
machine: BadEntryPort
initial: idle
states:
  idle:
    on:
      go: { to: box, entry: leaky }
  outside:
  box:
    initial: inner
    entryPoints:
      leaky: outside
    states:
      inner:
''';
        final result = analyzer.analyze(yaml);
        expect(result.hasErrors, isTrue);
        final portErr = result.diagnostics.firstWhere(
          (d) => d.severity == .error && d.source == 'hsm',
        );
        expect(portErr.message, contains('leaky'));
        expect(portErr.sourceKey, 'state:box#entryPoint:leaky');
      },
    );

    test(
      'catches YAML parse errors, missing choice else, and invalid durations',
      () {
        final broken = analyzer.analyze('machine: [unclosed');
        expect(broken.document, isNull);
        expect(broken.hasErrors, isTrue);
        expect(broken.diagnostics.single.source, 'yaml');

        const badChoiceAndTimer = '''
machine: BadTimer
initial: a
states:
  a:
    after:
      notADuration: b
  b:
    type: choice
    branches:
      - { guard: ok, to: a }
''';
        final res = analyzer.analyze(badChoiceAndTimer);
        expect(res.errorCount, greaterThanOrEqualTo(2));
        expect(
          res.diagnostics.any(
            (d) => d.message.contains('Invalid timer duration'),
          ),
          isTrue,
        );
        expect(
          res.diagnostics.any(
            (d) => d.message.contains('must define an "else"'),
          ),
          isTrue,
        );
      },
    );
  });

  group('Symbol exhaustiveness & cross-document typo linting', () {
    test(
      'enforces exhaustive root events/guards/actions manifests with suggestions',
      () {
        const yaml = '''
machine: StrictManifest
events: [warmStart, reset, unusedEvent]
guards: [isReady]
actions: [logEnter]
initial: idle
states:
  idle:
    entry: logEntr
    on:
      warmStrat: { to: active, guard: isRedy }
  active:
    on:
      reset: idle
''';
        final result = analyzer.analyze(yaml);
        final errors = [
          for (final d in result.diagnostics)
            if (d.severity == .error) d,
        ];
        expect(errors, hasLength(3));
        expect(
          errors.any(
            (e) =>
                e.message.contains('Undeclared event "warmStrat"') &&
                e.message.contains('Did you mean "warmStart"?'),
          ),
          isTrue,
        );
        expect(
          errors.any(
            (e) =>
                e.message.contains('Undeclared guard "isRedy"') &&
                e.message.contains('Did you mean "isReady"?'),
          ),
          isTrue,
        );
        expect(
          errors.any(
            (e) =>
                e.message.contains('Undeclared action "logEntr"') &&
                e.message.contains('Did you mean "logEnter"?'),
          ),
          isTrue,
        );

        final unusedWarn = result.diagnostics.firstWhere(
          (d) =>
              d.severity == .warning &&
              d.message.contains('Declared event "unusedEvent"'),
        );
        expect(unusedWarn.line, 1);
      },
    );

    test(
      'detects case-only collision, edit-distance-1 near-miss, and unhandled defer without manifest',
      () {
        const yaml = '''
machine: DriftMachine
initial: stage0
states:
  stage0:
    defer: [orphanSignal]
    on:
      eventName: stage1
      warmStart: stage1
      back0: stage1
  stage1:
    on:
      EventName: stage0
      warmStrat: stage0
      back1: stage0
''';
        final result = analyzer.analyze(yaml);
        // Warnings only — no errors!
        expect(result.hasErrors, isFalse);

        // Case-only collision flagged on EventName.
        final caseWarn = result.diagnostics.firstWhere(
          (d) =>
              d.severity == .warning &&
              d.message.contains("'EventName'") &&
              d.message.contains("differs only in casing from 'eventName'"),
        );
        expect(caseWarn.line, 11);
        expect(
          yaml.substring(caseWarn.startOffset, caseWarn.endOffset),
          'EventName',
        );

        // Edit-distance-1 near-miss flagged on warmStrat.
        expect(
          result.diagnostics.any(
            (d) =>
                d.severity == .warning &&
                d.message.contains("'warmStrat'") &&
                d.message.contains("'warmStart'"),
          ),
          isTrue,
        );

        // Distinct numbered names back0 / back1 must NOT be flagged.
        expect(
          result.diagnostics.any(
            (d) => d.message.contains('back0') || d.message.contains('back1'),
          ),
          isFalse,
        );

        // Unhandled defer event flagged as warning.
        expect(
          result.diagnostics.any(
            (d) =>
                d.severity == .warning &&
                d.message.contains(
                  "Deferred event 'orphanSignal' is never handled",
                ),
          ),
          isTrue,
        );
      },
    );

    test('parseHsmDuration and editDistance handle edge cases', () {
      expect(parseHsmDuration('500ms'), const Duration(milliseconds: 500));
      expect(parseHsmDuration('30s'), const Duration(seconds: 30));
      expect(parseHsmDuration('2m'), const Duration(minutes: 2));
      expect(parseHsmDuration('1h'), const Duration(hours: 1));
      expect(parseHsmDuration('3d'), const Duration(days: 3));
      expect(parseHsmDuration('75us'), const Duration(microseconds: 75));
      expect(parseHsmDuration('bad'), isNull);

      expect(editDistance('abc', 'abc'), 0);
      expect(editDistance('warmStart', 'warmStrat'), 1);
      expect(editDistance('warmStart', 'warmStar'), 1);
    });
  });
}
