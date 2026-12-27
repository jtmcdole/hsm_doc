import 'dart:io';

import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:test/test.dart';

void main() {
  group('HsmDocument YAML parsing', () {
    test('parses golden DeploymentWorkflow fixture', () {
      final yaml = File(
        '../../examples/deployment_workflow.hsm.yaml',
      ).readAsStringSync();
      final doc = parseHsmYaml(yaml);

      expect(doc.machine, 'DeploymentWorkflow');
      expect(doc.initial, 'idle');
      expect(
        doc.states.keys,
        containsAll(['idle', 'session', 'pipeline', 'deployed', 'error']),
      );

      final idle = doc.states['idle']!;
      expect(idle.on['warmStart']!.single.to, 'session');
      expect(idle.on['warmStart']!.single.entry, 'warm');

      final session = doc.states['session']!;
      expect(session.effectiveType, NodeKind.composite);
      expect(session.initial, 'fullInit');
      expect(session.entry, 'enterSession');
      expect(session.exit, 'exitSession');
      expect(session.entryPoints['warm']!.branches.single.action, 'warmResume');
      expect(session.entryPoints['cold']!.branches, hasLength(2));
      expect(session.entryPoints['cold']!.branches.first.guard, 'hasWarmCache');
      expect(session.entryPoints['cold']!.branches.last.to, 'fullInit');
      expect(session.exitPoints['success']!.branches.single.to, 'pipeline');
      expect(session.exitPoints['success']!.branches.single.entry, 'fast');

      final pipeline = doc.states['pipeline']!;
      expect(pipeline.effectiveType, NodeKind.parallel);
      expect(pipeline.entryPoints['fast']!.branches, hasLength(2));
      expect(
        pipeline.regions.keys,
        containsAll(['buildRegion', 'testRegion', 'telemetryRegion']),
      );
      expect(
        pipeline.regions['buildRegion']!.states['compileDefault']!.isLeaf,
        isTrue,
      );
    });

    test(
      'supports shorthands, internal handlers, timers, history, and JSON round-trip',
      () {
        const yaml = '''
machine: MediaPlayer
initial: stopped
initialAction: initAudio
states:
  stopped:
    on:
      play: playing
      ping:
  playing:
    color: teal
    entry: startDecoder
    do: streamAudio
    exit: stopDecoder
    defer: [sync, refresh]
    shallowHistoryDefault: buffering
    deepHistoryDefault: { to: active, action: resumeTrack }
    entryPoints:
      quickStart:
      explicitDefault: { defaultEntry: true }
      direct: active
    after:
      30s: { to: stopped, guard: '!pinned', action: onTimeout, kind: external }
      5s:
        - { guard: canRetry, action: retryBuffer }
        - stopped
    completion:
      - { to: stopped, action: onFinished }
    states:
      buffering:
        after:
          - { duration: 10s, to: active, action: ready }
      active:
        on:
          softReset: { to: playing, kind: local, history: shallow }
          deepResume: { to: playing, history: deep }
          heartbeat: { guard: isHealthy, action: sendPong }
''';

        final doc = parseHsmYaml(yaml);
        final playing = doc.states['playing']!;
        expect(playing.doActivity, 'streamAudio');
        expect(playing.defer, ['sync', 'refresh']);
        expect(playing.shallowHistoryDefault!.to, 'buffering');
        expect(playing.deepHistoryDefault!.action, 'resumeTrack');
        expect(playing.entryPoints['quickStart']!.isDefaultEntry, isTrue);
        expect(playing.entryPoints['explicitDefault']!.isDefaultEntry, isTrue);
        expect(playing.entryPoints['direct']!.branches.single.to, 'active');
        expect(playing.after, hasLength(3));
        expect(playing.after.first.duration, '30s');
        expect(playing.after.first.transition.kind, EdgeKind.external);
        expect(playing.after[1].transition.isInternal, isTrue);
        expect(playing.completion.single.to, 'stopped');
        expect(playing.states['buffering']!.after.single.duration, '10s');
        expect(doc.states['stopped']!.on['ping']!.single.isInternal, isTrue);

        // JSON round-trip preserves structure cleanly.
        final roundTripped = HsmDocument.fromJson(doc.toJson());
        expect(roundTripped.machine, doc.machine);
        expect(roundTripped.states['playing']!.after.first.duration, '30s');
        expect(
          roundTripped
              .states['playing']!
              .entryPoints['quickStart']!
              .isDefaultEntry,
          isTrue,
        );
      },
    );

    test('parses pseudostate kinds and branch/else/targets fields', () {
      const yaml = '''
machine: PseudoDemo
initial: start
states:
  start:
    on:
      go: check
  check:
    type: choice
    branches:
      - { guard: high, to: split }
    else: done
  split:
    type: fork
    targets:
      - workA
      - workB
  work:
    regions:
      regA:
        states:
          workA:
            completion: sync
      regB:
        states:
          workB:
            completion: sync
  sync:
    type: join
    else: { to: done, action: merged }
  done:
    type: finish
  halt:
    type: terminate
''';
      final doc = parseHsmYaml(yaml);
      expect(doc.states['check']!.effectiveType, NodeKind.choice);
      expect(doc.states['check']!.elseBranch!.to, 'done');
      expect(doc.states['split']!.effectiveType, NodeKind.fork);
      expect(doc.states['split']!.targets, hasLength(2));
      expect(doc.states['work']!.effectiveType, NodeKind.parallel);
      expect(doc.states['sync']!.effectiveType, NodeKind.join);
      expect(doc.states['done']!.effectiveType, NodeKind.finish);
      expect(doc.states['halt']!.effectiveType, NodeKind.terminate);
    });

    test(
      'supports both final and finish type aliases and default/defaultEntry ports',
      () {
        const yaml = '''
machine: Aliases
initial: box
states:
  box:
    initial: a
    entryPoints:
      viaNull:
      viaDefault: default
      viaDefaultEntry: defaultEntry
      viaMap: { defaultEntry: true }
    states:
      a:
        on:
          end1: endFinal
          end2: endFinish
      endFinal:
        type: final
      endFinish:
        type: finish
''';
        final doc = parseHsmYaml(yaml);
        final box = doc.states['box']!;
        expect(box.states['endFinal']!.effectiveType, NodeKind.finish);
        expect(box.states['endFinish']!.effectiveType, NodeKind.finish);
        expect(box.states['endFinish']!.toJson()['type'], 'final');
        expect(box.entryPoints['viaNull']!.isDefaultEntry, isTrue);
        expect(box.entryPoints['viaDefault']!.isDefaultEntry, isTrue);
        expect(box.entryPoints['viaDefaultEntry']!.isDefaultEntry, isTrue);
        expect(box.entryPoints['viaMap']!.isDefaultEntry, isTrue);
        expect(const HsmValidator().validate(doc), isEmpty);
      },
    );

    test('throws HsmParseException with span on unrecognized keys', () {
      const badYaml = '''
machine: Bad
unknownField: 123
states:
  idle:
''';
      expect(
        () => parseHsmYaml(badYaml, sourceUrl: Uri.parse('bad.hsm.yaml')),
        throwsA(
          isA<HsmParseException>()
              .having((e) => e.span, 'span', isNotNull)
              .having(
                (e) => e.formattedMessage,
                'message',
                contains('unknownField'),
              ),
        ),
      );
    });

    test('throws HsmParseException on empty or non-map documents', () {
      expect(() => parseHsmYaml('   \n'), throwsA(isA<HsmParseException>()));
      expect(
        () => parseHsmYaml('- just\n- a list\n'),
        throwsA(isA<HsmParseException>()),
      );
      expect(
        () => parseHsmYaml('states:\n  a: 42\n'),
        throwsA(isA<HsmParseException>()),
      );
      expect(
        () => parseHsmYaml(
          'states:\n  a:\n    entryPoints:\n      p: { defaultEntry: true, extra: 1 }\n',
        ),
        throwsA(isA<HsmParseException>()),
      );
      expect(
        () => parseHsmYaml('states:\n  a:\n    after:\n      - { to: a }\n'),
        throwsA(isA<HsmParseException>()),
      );
    });
  });
}
