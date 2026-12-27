import 'dart:io';

import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:test/test.dart';

void main() {
  group('SourceSpanIndex 1:1 YAML indexing', () {
    test(
      'indexes states, lifecycle rows, handlers, ports, and symbols in DeploymentWorkflow',
      () {
        final yaml = File(
          'test/goldens/09_deployment_workflow.hsm.yaml',
        ).readAsStringSync();
        final index = SourceSpanIndex.parse(yaml);
        final doc = parseHsmYaml(yaml);
        final scene = const SceneLayouter().layout(doc);

        // Qualified paths for nested states & regions.
        expect(index.qualifiedPathByStateId['idle'], 'idle');
        expect(index.qualifiedPathByStateId['ready'], 'session/ready');
        expect(
          index.qualifiedPathByStateId['compileFast'],
          'pipeline/buildRegion/compileFast',
        );

        // State block spans & header lines.
        final sessionSpan = index.lookup('state:session')!;
        expect(sessionSpan.headerLine, greaterThan(5));
        expect(sessionSpan.endLine, greaterThan(sessionSpan.headerLine + 10));

        // Lifecycle rows map 1:1 to exact lines.
        final entrySpan = index.lookup('state:session#entry')!;
        expect(
          yaml.split('\n')[entrySpan.keyLine].trim(),
          'entry: enterSession',
        );
        expect(
          SourceSpanIndex.isStateOrLifecycleKey('state:session#entry'),
          isTrue,
        );
        expect(SourceSpanIndex.isStateOrLifecycleKey('state:session'), isTrue);
        expect(
          SourceSpanIndex.isStateOrLifecycleKey('state:idle#on:warmStart'),
          isFalse,
        );

        // Multi-branch entryPoint indexes parent key + each branch individually.
        final coldParent = index.lookup('state:session#entryPoint:cold')!;
        final coldB0 = index.lookup('state:session#entryPoint:cold#0')!;
        final coldB1 = index.lookup('state:session#entryPoint:cold#1')!;
        expect(coldB0.keyLine, greaterThan(coldParent.keyLine));
        expect(coldB1.keyLine, greaterThan(coldB0.keyLine));
        expect(yaml.split('\n')[coldB0.keyLine], contains('hasWarmCache'));
        expect(yaml.split('\n')[coldB1.keyLine], contains('fullInit'));

        // Caret lookup picks most specific key on branch vs header line.
        expect(
          index.sourceKeyAtOffset(coldB0.startOffset + 2, line: coldB0.keyLine),
          'state:session#entryPoint:cold#0',
        );
        expect(
          index.sourceKeyAtOffset(
            entrySpan.startOffset + 1,
            line: entrySpan.keyLine,
          ),
          'state:session#entry',
        );

        // Strict 1:1 single-segment wire sourceKeys: every wire resolves to an
        // exact span in SourceSpanIndex, and compound port chains do NOT merge
        // sourceKeys across segments.
        final wireKeysBySockets = <String, String>{};
        for (final wire in scene.wires) {
          expect(
            wire.sourceKey,
            isNotNull,
            reason: 'wire ${wire.id} missing sourceKey',
          );
          expect(
            index.lookup(wire.sourceKey!),
            isNotNull,
            reason: 'unresolved sourceKey ${wire.sourceKey}',
          );
          wireKeysBySockets['${wire.fromSocketId}->${wire.toSocketId}'] =
              wire.sourceKey!;
        }

        // idle::coldStart -> session::cold is distinct from session::cold#0 -> cachedInit
        // and session::cold#1 -> fullInit.
        final idleToCold = scene.wires.firstWhere(
          (w) => w.toSocketId == 'ep:session:cold',
        );
        final coldBranch0 = scene.wires.firstWhere(
          (w) => w.sourceKey == 'state:session#entryPoint:cold#0',
        );
        final coldBranch1 = scene.wires.firstWhere(
          (w) => w.sourceKey == 'state:session#entryPoint:cold#1',
        );
        expect(idleToCold.sourceKey, 'state:idle#on:coldStart');
        expect(coldBranch0.sourceKey, isNot(equals(idleToCold.sourceKey)));
        expect(coldBranch1.sourceKey, isNot(equals(coldBranch0.sourceKey)));

        // session::exit(success) exterior wire is distinct from ready::runPipeline interior wire.
        final readyToExit = scene.wires.firstWhere(
          (w) => w.toSocketId == 'xpIn:session:success',
        );
        final exitToPipe = scene.wires.firstWhere(
          (w) => w.fromSocketId == 'xp:session:success',
        );
        expect(readyToExit.sourceKey, 'state:session/ready#on:runPipeline');
        expect(exitToPipe.sourceKey, 'state:session#exitPoint:success');
        expect(readyToExit.sourceKey, isNot(equals(exitToPipe.sourceKey)));

        // Every card, lifecycle row, handler row, border pill, and entry sub-row
        // carries a resolvable sourceKey.
        for (final card in scene.cards) {
          expect(card.sourceKey, isNotNull);
          expect(index.lookup(card.sourceKey!), isNotNull);
          for (final row in card.lifecycleRows) {
            expect(index.lookup(row.sourceKey!), isNotNull);
          }
          for (final row in card.handlerRows) {
            expect(index.lookup(row.sourceKey!), isNotNull);
          }
          for (final pill in card.borderPills) {
            expect(index.lookup(pill.sourceKey!), isNotNull);
          }
          for (final sub in card.entrySubRows) {
            expect(index.lookup(sub.sourceKey!), isNotNull);
          }
          for (final band in card.regionBands) {
            expect(index.lookup(band.sourceKey!), isNotNull);
          }
        }
      },
    );

    test(
      'indexes history defaults, after timers, completion, pseudostates, and manifests',
      () {
        const yaml = '''
machine: FullIndex
events: [go, ping]
guards: [ok]
actions: [log]
initial: start
states:
  start:
    entry: log
    defer: [ping]
    on:
      go:
        - { to: gate, guard: ok }
        - { to: group, history: deep, guard: '!ok' }
    after:
      5s: { to: group, history: shallow }
  gate:
    type: choice
    branches:
      - { guard: ok, to: group }
    else: done
  group:
    initial: child
    shallowHistoryDefault: child
    deepHistoryDefault: { to: child, action: log }
    states:
      child:
        completion: done
  done:
    type: finish
''';
        final index = SourceSpanIndex.parse(yaml);
        final doc = parseHsmYaml(yaml);
        expect(doc.events, ['go', 'ping']);
        expect(doc.guards, ['ok']);
        expect(doc.actions, ['log']);

        expect(index.lookup('state:start#on:go#0'), isNotNull);
        expect(index.lookup('state:start#on:go#1'), isNotNull);
        expect(index.lookup('state:start#after:5s'), isNotNull);
        expect(index.lookup('state:gate#branch:0'), isNotNull);
        expect(index.lookup('state:gate#else'), isNotNull);
        expect(index.lookup('state:group#shallowHistoryDefault'), isNotNull);
        expect(index.lookup('state:group#deepHistoryDefault'), isNotNull);
        expect(index.lookup('state:group/child#completion'), isNotNull);

        // Negated guard '!ok' normalizes to 'ok' while keeping rawText '!ok'.
        final negated = index.symbols.firstWhere(
          (s) => s.namespace == .guard && s.rawText == '!ok',
        );
        expect(negated.name, 'ok');

        // Invalid YAML returns empty index gracefully.
        expect(SourceSpanIndex.parse('machine: [unclosed').entries, isEmpty);
        expect(SourceSpanIndex.parse('').entries, isEmpty);
      },
    );
  });
}
