import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:hsm_studio/src/data/export_service.dart';
import 'package:hsm_studio/src/data/sample_repository.dart';
import 'package:hsm_studio/src/data/studio_storage_stub.dart';
import 'package:hsm_studio/src/view/code_editor_pane.dart';
import 'package:hsm_studio/src/view/completion_engine.dart';
import 'package:hsm_studio/src/view/hsm_yaml_highlighter.dart';
import 'package:hsm_studio/src/viewmodel/studio_view_model.dart';
import 'package:material_ui/material_ui.dart';

final class _NoopExportService implements FileExportService {
  @override
  Future<void> downloadBytes({
    required String filename,
    required Uint8List bytes,
    required String mimeType,
  }) async {}

  @override
  Future<void> copyPngToClipboard(
    Future<Uint8List> Function() encodePng,
  ) async {
    await encodePng();
  }
}

void main() {
  final deploymentYaml = const SampleRepository()
      .findById('deployment_workflow')
      .yaml;
  final deploymentDoc = parseHsmYaml(deploymentYaml);
  final deploymentCatalog = CompletionCatalog.fromDocument(deploymentDoc);

  group('HsmYamlHighlighter semantic & flow-map token coloring', () {
    const highlighter = HsmYamlHighlighter();

    test('preserves exact plain text across all 8 golden presets', () {
      for (final preset in const SampleRepository().listPresets()) {
        final span = highlighter.highlight(preset.yaml);
        expect(span.toPlainText(), preset.yaml, reason: preset.id);
      }
    });

    test(
      'colors flow-map keys, values, enums, and state vs transition entry/exit distinctly',
      () {
        const sample = '''
machine: Demo
direction: tb
states:
  session:
    entry: enterSession
    do: pollHeartbeat
    exit: exitSession
    on:
      go: { to: pipeline, entry: fast, guard: hasWarmCache, action: warmResume, kind: external, history: deep }
      abort: { exit: cancelled }
  pipeline:
    type: parallel
''';
        final span = highlighter.highlight(sample);
        expect(span.toPlainText(), sample);

        final tokens = _flattenLeaves(span);
        Color? colorOf(String text) {
          for (final (t, style) in tokens) {
            if (t == text) return style?.color;
          }
          return null;
        }

        // Structural DSL keys.
        expect(colorOf('machine'), HsmSyntaxPalette.structuralKey);
        expect(colorOf('direction'), HsmSyntaxPalette.structuralKey);
        expect(colorOf('states'), HsmSyntaxPalette.structuralKey);
        expect(colorOf('type'), HsmSyntaxPalette.structuralKey);

        // Built-in DSL enum values.
        expect(colorOf('tb'), HsmSyntaxPalette.enumValue);
        expect(colorOf('external'), HsmSyntaxPalette.enumValue);
        expect(colorOf('deep'), HsmSyntaxPalette.enumValue);
        expect(colorOf('parallel'), HsmSyntaxPalette.enumValue);

        // State-level lifecycle values -> warm action amber.
        expect(colorOf('enterSession'), HsmSyntaxPalette.actionValue);
        expect(colorOf('pollHeartbeat'), HsmSyntaxPalette.actionValue);
        expect(colorOf('exitSession'), HsmSyntaxPalette.actionValue);

        // Flow-map keys -> teal/cyan propertyKey; values match diagram palette.
        expect(colorOf('to'), HsmSyntaxPalette.propertyKey);
        expect(colorOf('guard'), HsmSyntaxPalette.propertyKey);
        expect(colorOf('action'), HsmSyntaxPalette.propertyKey);
        expect(colorOf('kind'), HsmSyntaxPalette.propertyKey);
        expect(colorOf('history'), HsmSyntaxPalette.propertyKey);

        expect(colorOf('pipeline'), HsmSyntaxPalette.stateValue);
        expect(colorOf('fast'), HsmSyntaxPalette.portValue);
        expect(colorOf('cancelled'), HsmSyntaxPalette.portValue);
        expect(colorOf('hasWarmCache'), HsmSyntaxPalette.guardValue);
        expect(colorOf('warmResume'), HsmSyntaxPalette.actionValue);
        expect(colorOf('{'), HsmSyntaxPalette.punctuation);
        expect(colorOf('}'), HsmSyntaxPalette.punctuation);
      },
    );
  });

  group('CompletionEngine scoped context-aware rules', () {
    const engine = CompletionEngine();

    List<String> labelsFor(String yamlWithPipe, CompletionCatalog catalog) {
      final caret = yamlWithPipe.indexOf('|');
      expect(caret, greaterThanOrEqualTo(0));
      final clean =
          yamlWithPipe.substring(0, caret) + yamlWithPipe.substring(caret + 1);
      final res = engine.complete(
        text: clean,
        caretOffset: caret,
        catalog: catalog,
      );
      return [for (final item in res.items) item.label];
    }

    test(
      'scopes entry: inside flow maps exclusively to target state entryPoints',
      () {
        const toSession = '''
states:
  idle:
    on:
      coldStart: { to: session, entry: | }
''';
        expect(labelsFor(toSession, deploymentCatalog), ['cold', 'warm']);

        const toPipeline = '''
states:
  idle:
    on:
      runPipeline: { to: pipeline, entry: | }
''';
        expect(labelsFor(toPipeline, deploymentCatalog), ['fast']);

        // Without `to:`, suggests all entryPoints annotated with owner state.
        const withoutTo = '''
states:
  idle:
    on:
      run: { entry: | }
''';
        final allEntry = engine.complete(
          text: withoutTo.replaceFirst('|', ''),
          caretOffset: withoutTo.indexOf('|'),
          catalog: deploymentCatalog,
        );
        expect(
          [for (final i in allEntry.items) i.label],
          ['cold', 'fast', 'warm'],
        );
        expect(
          allEntry.items.firstWhere((i) => i.label == 'fast').badge,
          'entry · pipeline',
        );

        // Multi-line block transition list map with sibling `to:`.
        const multiLineBlock = '''
states:
  idle:
    on:
      coldStart:
        - to: session
          entry: |
''';
        expect(labelsFor(multiLineBlock, deploymentCatalog), ['cold', 'warm']);
      },
    );

    test(
      'distinguishes transition exit: (ancestor exitPoints) from state lifecycle exit: (actions)',
      () {
        const transitionExit = '''
states:
  session:
    states:
      ready:
        on:
          runPipeline: { exit: | }
''';
        expect(labelsFor(transitionExit, deploymentCatalog), [
          'abort',
          'success',
        ]);

        const lifecycleExit = '''
states:
  session:
    exit: |
''';
        final actionLabels = labelsFor(lifecycleExit, deploymentCatalog);
        expect(actionLabels, contains('exitSession'));
        expect(actionLabels, contains('warmResume'));
        expect(actionLabels, isNot(contains('success')));
        expect(actionLabels, isNot(contains('abort')));
      },
    );

    test(
      'scopes initial:, shallowHistoryDefault:, and deepHistoryDefault: to direct children only',
      () {
        const sessionInitial = '''
states:
  session:
    initial: |
''';
        expect(labelsFor(sessionInitial, deploymentCatalog), [
          'cachedInit',
          'fullInit',
          'ready',
        ]);

        const sessionHistory = '''
states:
  session:
    deepHistoryDefault: |
''';
        expect(labelsFor(sessionHistory, deploymentCatalog), [
          'cachedInit',
          'fullInit',
          'ready',
        ]);
      },
    );

    test(
      'suggests guards, actions, defer events, enums, shorthand targets, and unused flow-map keys',
      () {
        const guardFlow = '''
states:
  idle:
    on:
      go: { to: session, guard: has| }
''';
        expect(labelsFor(guardFlow, deploymentCatalog), ['hasWarmCache']);

        const actionFlow = '''
states:
  idle:
    on:
      go: { to: session, action: warm| }
''';
        expect(labelsFor(actionFlow, deploymentCatalog), ['warmResume']);

        const deferList = '''
states:
  session:
    defer: [warmStart, r|]
''';
        final deferSuggestions = labelsFor(deferList, deploymentCatalog);
        expect(deferSuggestions, containsAll(['reset', 'runPipeline']));
        expect(deferSuggestions, isNot(contains('warmStart')));

        const typeEnum = '''
states:
  x:
    type: |
''';
        expect(
          labelsFor(typeEnum, deploymentCatalog),
          containsAll([
            'parallel',
            'choice',
            'junction',
            'fork',
            'join',
            'final',
          ]),
        );

        const kindEnum = '''
states:
  idle:
    on:
      go: { to: error, kind: | }
''';
        expect(labelsFor(kindEnum, deploymentCatalog), ['external', 'local']);

        const historyEnum = '''
states:
  idle:
    on:
      go: { to: session, history: | }
''';
        expect(labelsFor(historyEnum, deploymentCatalog), [
          'shallow',
          'deep',
          'none',
        ]);

        const dirEnum = 'machine: X\ndirection: |\n';
        expect(labelsFor(dirEnum, deploymentCatalog), ['lr', 'tb']);

        const flowKeySlot = '''
states:
  idle:
    on:
      go: { to: session, | }
''';
        final keys = labelsFor(flowKeySlot, deploymentCatalog);
        expect(keys, isNot(contains('to')));
        expect(
          keys,
          containsAll(['entry', 'exit', 'guard', 'action', 'kind', 'history']),
        );

        const shorthandTarget = '''
states:
  idle:
    on:
      go: p|
''';
        expect(
          labelsFor(shorthandTarget, deploymentCatalog),
          contains('pipeline'),
        );
      },
    );
  });

  group('CodeEditorPane highlighting & OverlayPortal keyboard commit widget test', () {
    testWidgets(
      'colors flow-map spans distinctly and commits completion via ArrowDown + Tab',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final viewModel = StudioViewModel(
          samples: const SampleRepository(),
          exportService: _NoopExportService(),
          storage: MemoryStudioStorage(),
        );
        addTearDown(viewModel.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 560,
                height: 760,
                child: CodeEditorPane(viewModel: viewModel),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Verify flow-map syntax spans inside the live TextField's buildTextSpan.
        final field = tester.widget<TextField>(
          find.byKey(const Key('hsm_yaml_editor_field')),
        );
        final controller = field.controller!;
        final builtSpan = controller.buildTextSpan(
          context: tester.element(
            find.byKey(const Key('hsm_yaml_editor_field')),
          ),
          style: field.style,
          withComposing: false,
        );
        final leaves = _flattenLeaves(builtSpan);
        expect(
          leaves.any(
            (l) => l.$1 == 'to' && l.$2?.color == HsmSyntaxPalette.propertyKey,
          ),
          isTrue,
        );
        expect(
          leaves.any(
            (l) =>
                l.$1 == 'session' && l.$2?.color == HsmSyntaxPalette.stateValue,
          ),
          isTrue,
        );
        expect(
          leaves.any(
            (l) => l.$1 == 'warm' && l.$2?.color == HsmSyntaxPalette.portValue,
          ),
          isTrue,
        );

        // Focus the editor inside the visible viewport and edit
        // `warmStart: { to: session, entry:  }` with caret right after `entry: `.
        final editorTopLeft = tester.getTopLeft(
          find.byKey(const Key('hsm_yaml_editor_field')),
        );
        await tester.tapAt(editorTopLeft + const Offset(20, 12));
        await tester.pump();
        expect(field.focusNode!.hasFocus, isTrue);

        const targetSnippet = 'warmStart: { to: session, entry: warm }';
        const incompleteSnippet = 'warmStart: { to: session, entry:  }';
        final updatedYaml = deploymentYaml.replaceFirst(
          targetSnippet,
          incompleteSnippet,
        );
        final caretPos = updatedYaml.indexOf('entry:  }') + 'entry: '.length;

        controller.value = TextEditingValue(
          text: updatedYaml,
          selection: TextSelection.collapsed(offset: caretPos),
        );
        field.onChanged!(updatedYaml);
        await tester.pump();

        // OverlayPortal popup opens showing `cold` and `warm` for `session`.
        expect(find.byKey(const Key('hsm_autocomplete_popup')), findsOneWidget);
        expect(find.text('cold'), findsOneWidget);
        expect(find.text('warm'), findsOneWidget);

        // Press ArrowDown to move from `cold` (index 0) -> `warm` (index 1), then Tab to commit.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();

        await tester.sendKeyDownEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);
        await tester.pump();

        expect(find.byKey(const Key('hsm_autocomplete_popup')), findsNothing);
        expect(
          viewModel.yamlSource,
          contains('warmStart: { to: session, entry: warm }'),
        );
        expect(viewModel.hasErrors, isFalse);

        // Verify ArrowDown -> ArrowUp -> Enter commits index 0 (`cold`).
        const coldTarget = 'coldStart: { to: session, entry: cold }';
        const coldIncomplete = 'coldStart: { to: session, entry:  }';
        final yamlForEnter = viewModel.yamlSource.replaceFirst(
          coldTarget,
          coldIncomplete,
        );
        final enterCaret =
            yamlForEnter.indexOf(coldIncomplete) +
            'coldStart: { to: session, entry: '.length;
        controller.value = TextEditingValue(
          text: yamlForEnter,
          selection: TextSelection.collapsed(offset: enterCaret),
        );
        field.onChanged!(yamlForEnter);
        await tester.pump();
        expect(find.byKey(const Key('hsm_autocomplete_popup')), findsOneWidget);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
        await tester.pump();

        expect(find.byKey(const Key('hsm_autocomplete_popup')), findsNothing);
        expect(
          viewModel.yamlSource,
          contains('coldStart: { to: session, entry: cold }'),
        );

        // Verify clicking a popup row commits and preserves editor focus.
        final yamlForClick = viewModel.yamlSource.replaceFirst(
          targetSnippet,
          incompleteSnippet,
        );
        final clickCaret =
            yamlForClick.indexOf(incompleteSnippet) +
            'warmStart: { to: session, entry: '.length;
        controller.value = TextEditingValue(
          text: yamlForClick,
          selection: TextSelection.collapsed(offset: clickCaret),
        );
        field.onChanged!(yamlForClick);
        await tester.pump();
        expect(find.byKey(const Key('hsm_autocomplete_popup')), findsOneWidget);

        await tester.tap(
          find.descendant(
            of: find.byKey(const Key('hsm_autocomplete_popup')),
            matching: find.text('warm'),
          ),
        );
        await tester.pump();
        expect(find.byKey(const Key('hsm_autocomplete_popup')), findsNothing);
        expect(
          viewModel.yamlSource,
          contains('warmStart: { to: session, entry: warm }'),
        );
        expect(field.focusNode!.hasFocus, isTrue);

        // Verify Ctrl+Space explicitly opens completions and Escape dismisses.
        final pipeSnippetIdx =
            viewModel.yamlSource.indexOf('entry: fast }') + 'entry: '.length;
        controller.selection = TextSelection.collapsed(offset: pipeSnippetIdx);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        expect(find.byKey(const Key('hsm_autocomplete_popup')), findsOneWidget);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(find.byKey(const Key('hsm_autocomplete_popup')), findsNothing);
      },
    );
  });
}

List<(String, TextStyle?)> _flattenLeaves(
  InlineSpan span, [
  TextStyle? inherited,
]) {
  final out = <(String, TextStyle?)>[];
  if (span is TextSpan) {
    final effective = inherited?.merge(span.style) ?? span.style;
    if (span.text != null && span.text!.isNotEmpty) {
      out.add((span.text!, effective));
    }
    if (span.children case final kids?) {
      for (final child in kids) {
        out.addAll(_flattenLeaves(child, effective));
      }
    }
  }
  return out;
}
