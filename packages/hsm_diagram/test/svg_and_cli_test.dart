import 'package:file/memory.dart';
import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:hsm_diagram/src/cli/cli_runner.dart';
import 'package:io/io.dart' show ExitCode;
import 'package:test/test.dart';

const _sampleYaml = '''
machine: TrafficLight & <Demo>
initial: red
states:
  red:
    entry: stopCars
    after:
      30s: { to: green, kind: external }
    on:
      ping: { guard: ok, action: log }
  green:
    shallowHistoryDefault: cruise
    deepHistoryDefault: cruise
    states:
      cruise:
        on:
          next: check
  check:
    type: choice
    branches:
      - { guard: night, to: blink }
    else: red
  blink:
    type: terminate
''';

void main() {
  group('SvgEncoder', () {
    test(
      'encodes valid dark Blender SVG with escaped text, grid, and markers',
      () {
        final doc = parseHsmYaml(_sampleYaml);
        final scene = const SceneLayouter().layout(doc);
        final svg = const SvgEncoder().encode(scene);

        expect(svg, startsWith('<svg xmlns="http://www.w3.org/2000/svg"'));
        expect(svg, endsWith('</svg>\n'));
        expect(svg, contains('TrafficLight &amp; &lt;Demo&gt;'));
        expect(svg, contains('id="grid-major"'));
        expect(svg, contains('>internal <'));
        expect(svg, contains('data-chain='));
        expect(svg, contains('stroke-dasharray="3 3"'));
        expect(svg, contains('data-icon="choice"'));
        expect(svg, contains('data-icon="terminate"'));
        expect(svg, contains('data-icon="afterClock"'));
        expect(svg, contains('data-icon="entryPlay"'));
        expect(svg, isNot(contains('▼')));
      },
    );

    test('omits grid patterns when showGrid is false', () {
      final doc = parseHsmYaml(_sampleYaml);
      final scene = const SceneLayouter().layout(doc);
      final svg = const SvgEncoder(showGrid: false).encode(scene);
      expect(svg, isNot(contains('id="grid-major"')));
    });
  });

  group('hsm CLI', () {
    late MemoryFileSystem fs;
    late StringBuffer out;
    late StringBuffer err;

    setUp(() {
      fs = MemoryFileSystem();
      out = StringBuffer();
      err = StringBuffer();
    });

    test('renders YAML file to output SVG file', () async {
      fs.file('/work/machine.hsm.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync(_sampleYaml);

      final code = await runHsmCli(
        ['render', '/work/machine.hsm.yaml', '-o', '/work/out/diagram.svg'],
        fileSystem: fs,
        out: out,
        err: err,
      );

      expect(code, ExitCode.success.code);
      expect('$err', isEmpty);
      final svg = fs.file('/work/out/diagram.svg').readAsStringSync();
      expect(svg, startsWith('<svg'));
      expect(svg, contains('TrafficLight'));
    });

    test('overrides layout direction with -d tb on CLI render', () async {
      fs.file('/work/machine.hsm.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync(_sampleYaml);

      final lrOut = StringBuffer();
      final tbOut = StringBuffer();
      expect(
        await runHsmCli(
          ['render', '/work/machine.hsm.yaml', '-d', 'lr'],
          fileSystem: fs,
          out: lrOut,
          err: err,
        ),
        ExitCode.success.code,
      );
      expect(
        await runHsmCli(
          ['render', '/work/machine.hsm.yaml', '-d', 'tb'],
          fileSystem: fs,
          out: tbOut,
          err: err,
        ),
        ExitCode.success.code,
      );
      expect('$tbOut', startsWith('<svg'));
      expect('$tbOut', isNot(equals('$lrOut')));
    });

    test(
      'renders from stdin to stdout with --collapse and --no-grid',
      () async {
        final code = await runHsmCli(
          ['render', '-', '--collapse', 'green', '--no-grid'],
          fileSystem: fs,
          out: out,
          err: err,
          readStdin: () async => _sampleYaml,
        );

        expect(code, ExitCode.success.code);
        expect('$out', contains('<svg'));
        expect('$out', isNot(contains('id="grid-major"')));
        expect('$out', isNot(contains('data-state-id="cruise"')));
      },
    );

    test(
      'validates clean and invalid YAML files with POSIX exit codes',
      () async {
        fs.file('/ok.hsm.yaml').writeAsStringSync(_sampleYaml);
        final okCode = await runHsmCli(
          ['validate', '/ok.hsm.yaml'],
          fileSystem: fs,
          out: out,
          err: err,
        );
        expect(okCode, ExitCode.success.code);
        expect('$out', contains('OK: /ok.hsm.yaml'));

        fs.file('/bad_ref.hsm.yaml').writeAsStringSync('''
states:
  a:
    on:
      go: nonexistent
''');
        final badCode = await runHsmCli(
          ['validate', '/bad_ref.hsm.yaml'],
          fileSystem: fs,
          out: out,
          err: err,
        );
        expect(badCode, ExitCode.data.code);
        expect('$err', contains('nonexistent'));
      },
    );

    test(
      'returns ExitCode.data in strict render mode and ExitCode.noInput for missing file',
      () async {
        fs
            .file('/bad.hsm.yaml')
            .writeAsStringSync('states:\n  a:\n    on:\n      go: missing\n');
        final strictCode = await runHsmCli(
          ['render', '/bad.hsm.yaml', '--strict'],
          fileSystem: fs,
          out: out,
          err: err,
        );
        expect(strictCode, ExitCode.data.code);

        final missingCode = await runHsmCli(
          ['render', '/does_not_exist.hsm.yaml'],
          fileSystem: fs,
          out: out,
          err: err,
        );
        expect(missingCode, ExitCode.noInput.code);

        final usageCode = await runHsmCli(
          ['render'],
          fileSystem: fs,
          out: out,
          err: err,
        );
        expect(usageCode, ExitCode.usage.code);

        fs
            .file('/syntax_err.hsm.yaml')
            .writeAsStringSync('machine: [unterminated');
        final syntaxCode = await runHsmCli(
          ['validate', '/syntax_err.hsm.yaml'],
          fileSystem: fs,
          out: out,
          err: err,
        );
        expect(syntaxCode, ExitCode.data.code);
        expect('$err', isNotEmpty);

        final validateUsageCode = await runHsmCli(
          ['validate'],
          fileSystem: fs,
          out: out,
          err: err,
        );
        expect(validateUsageCode, ExitCode.usage.code);
      },
    );
  });

  group('SvgEncoder on DeploymentWorkflow and pseudostates', () {
    test(
      'encodes barrierPillBar, collapsed badge, and all pseudostate icons',
      () {
        final doc = parseHsmYaml('''
machine: AllNodes
initial: a
states:
  a:
    do: work
    exit: cleanup
    defer: [ev1]
    on:
      next: j
  j:
    type: junction
    branches: [{ guard: ok, to: f }]
    else: done
  f:
    type: fork
    targets: [r1s, r2s]
  p:
    type: parallel
    exitPoints:
      sync: done
    regions:
      r1:
        states:
          r1s:
            on:
              ok1: { exit: sync }
      r2:
        states:
          r2s:
            on:
              ok2: { exit: sync }
  jn:
    type: join
    else: done
  done:
    type: finish
''');
        final scene = const SceneLayouter().layout(doc);
        final svg = const SvgEncoder().encode(scene);
        expect(svg, contains('data-icon="junction"'));
        expect(svg, contains('data-icon="fork"'));
        expect(svg, contains('data-icon="join"'));
        expect(svg, contains('data-icon="finish"'));
        expect(svg, contains('data-icon="parallel"'));
        expect(svg, contains('data-icon="doRefresh"'));
        expect(svg, contains('data-icon="exitCross"'));
        expect(svg, contains('data-icon="deferHourglass"'));
        expect(svg, contains('rx="4.5"')); // border-mounted barrierPillBar
        expect(svg, contains('clip-path="url(#card-clip-0)"'));
        expect(svg, isNot(contains('▼')));

        final collapsedSvg = const SvgEncoder().encode(
          const SceneLayouter().layout(doc, collapsedIds: const {'p'}),
        );
        expect(collapsedSvg, contains('data-icon="parallel"'));
        expect(collapsedSvg, contains('>p</text>'));
      },
    );
  });
}
