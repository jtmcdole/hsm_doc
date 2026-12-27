import 'dart:io';

import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:test/test.dart';

void main() {
  const validator = HsmValidator();

  group('HsmValidator', () {
    test('reports zero diagnostics for golden DeploymentWorkflow', () {
      final yaml = File(
        '../../examples/deployment_workflow.hsm.yaml',
      ).readAsStringSync();
      final doc = parseHsmYaml(yaml);
      expect(validator.validate(doc), isEmpty);
    });

    test('flags duplicate state IDs and missing targets', () {
      final doc = parseHsmYaml('''
machine: Broken
initial: ghost
states:
  a:
    on:
      go: missing
    states:
      dup:
  b:
    states:
      dup:
''');
      final messages = [for (final d in validator.validate(doc)) d.message];
      expect(messages, contains(contains('Duplicate state ID "dup"')));
      expect(
        messages,
        contains(contains('Initial state "ghost" does not exist')),
      );
      expect(messages, contains(contains('target "missing" does not exist')));
    });

    test(
      'flags invalid border points, initial descendants, and pseudostates',
      () {
        final doc = parseHsmYaml('''
states:
  leafWithPorts:
    entryPoints:
      inPort: other
    exitPoints:
      outPort: { defaultEntry: true }
  outer:
    initial: other
    initialAction: boot
    shallowHistoryDefault: { to: other, entry: missingPort }
    states:
      inner:
        on:
          bail: { exit: missingExit }
          conflict: { to: other, entry: e1, exit: x1 }
          badOwner: { to: other, owner: outer }
  other:
  emptyParallel:
    type: parallel
  emptyChoice:
    type: choice
  shortFork:
    type: fork
    targets: [other]
''');
        final diagnostics = validator.validate(doc);
        final messages = [for (final d in diagnostics) d.message];
        expect(messages, contains(contains('cannot declare entryPoints')));
        expect(messages, contains(contains('cannot use defaultEntry')));
        expect(messages, contains(contains('is not a descendant')));
        expect(messages, contains(contains('is not inside "outer"')));
        expect(
          messages,
          contains(contains('not found on any enclosing ancestor')),
        );
        expect(
          messages,
          contains(contains('cannot specify both "entry" and "exit"')),
        );
        expect(
          messages,
          contains(contains('cannot specify "owner" without "exit"')),
        );
        expect(messages, contains(contains('must define at least one region')));
        expect(
          messages,
          contains(contains('must define at least one branch or else')),
        );
        expect(
          messages,
          contains(contains('must define at least two targets')),
        );
      },
    );

    test('validates explicit exit owner and entry point declarations', () {
      final doc = parseHsmYaml('''
states:
  parent:
    exitPoints:
      done: target
    states:
      child:
        on:
          good: { exit: done, owner: parent }
          badOwner: { exit: done, owner: ghost }
          badPort: { exit: nope, owner: parent }
          badToWithExit: { exit: done, to: target }
          missingEntryTo: { entry: p }
          undeclaredEntry: { to: target, entry: p }
  target:
''');
      final messages = [for (final d in validator.validate(doc)) d.message];
      expect(messages, contains(contains('exit owner "ghost" does not exist')));
      expect(messages, contains(contains('exit point "nope" is not declared')));
      expect(messages, contains(contains('cannot also set "to"')));
      expect(messages, contains(contains('must also set "to"')));
      expect(messages, contains(contains('entry point "p" is not declared')));
    });
  });
}
