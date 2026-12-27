import 'package:hsm_diagram/hsm_diagram.dart';

import 'blueprint_compiler.dart';
import 'studio_diagnostic.dart';
import 'symbol_linter.dart';

/// Unified live analyzer combining YAML parsing, 1:1 [SourceSpanIndex]
/// extraction, diagram schema validation, full `hierarchical_state_machine`
/// 4.0 blueprint compilation, and symbol/event typo linting.
final class StudioAnalyzer {
  final HsmValidator _schemaValidator;
  final HsmBlueprintCompiler _blueprintCompiler;
  final HsmSymbolLinter _symbolLinter;

  /// Creates a [StudioAnalyzer].
  const StudioAnalyzer({
    HsmValidator schemaValidator = const HsmValidator(),
    HsmBlueprintCompiler blueprintCompiler = const HsmBlueprintCompiler(),
    HsmSymbolLinter symbolLinter = const HsmSymbolLinter(),
  }) : _schemaValidator = schemaValidator,
       _blueprintCompiler = blueprintCompiler,
       _symbolLinter = symbolLinter;

  /// Parses, validates, compiles against HSM 4.0, and lints [yamlText].
  StudioAnalysisResult analyze(String yamlText, {Uri? sourceUrl}) {
    final spanIndex = SourceSpanIndex.parse(yamlText, sourceUrl: sourceUrl);
    final HsmDocument doc;
    try {
      doc = parseHsmYaml(yamlText, sourceUrl: sourceUrl);
    } on HsmParseException catch (error) {
      final span = error.span;
      return StudioAnalysisResult(
        document: null,
        spanIndex: spanIndex,
        diagnostics: [
          StudioDiagnostic(
            severity: .error,
            message: error.message,
            line: span?.start.line ?? 0,
            column: span?.start.column ?? 0,
            startOffset: span?.start.offset ?? 0,
            endOffset: span?.end.offset ?? 0,
            source: 'yaml',
          ),
        ],
      );
    }

    final combined = <StudioDiagnostic>[];
    final schemaDiagnostics = _schemaValidator.validate(doc);
    for (final d in schemaDiagnostics) {
      final stateKey = d.stateId == null
          ? null
          : spanIndex.stateSourceKey(d.stateId!);
      final span = stateKey == null ? null : spanIndex.lookup(stateKey);
      combined.add(
        StudioDiagnostic(
          severity: d.severity,
          message: d.message,
          line: span?.keyLine ?? 0,
          column: span?.column ?? 0,
          startOffset: span?.startOffset ?? 0,
          endOffset: span?.endOffset ?? 0,
          sourceKey: stateKey,
          source: 'schema',
        ),
      );
    }

    final hsmDiagnostics = _blueprintCompiler.validate(doc, spanIndex);
    for (final d in hsmDiagnostics) {
      if (!_isDuplicateFinding(combined, d)) {
        combined.add(d);
      }
    }

    combined.addAll(_symbolLinter.lint(doc, spanIndex));
    combined.sort(_compareDiagnostics);

    return StudioAnalysisResult(
      document: doc,
      spanIndex: spanIndex,
      diagnostics: List.unmodifiable(combined),
    );
  }

  bool _isDuplicateFinding(
    List<StudioDiagnostic> existing,
    StudioDiagnostic candidate,
  ) {
    for (final other in existing) {
      if (other.severity == candidate.severity &&
          other.line == candidate.line &&
          other.sourceKey == candidate.sourceKey &&
          other.source == 'schema' &&
          _sameSemanticCategory(other.message, candidate.message)) {
        return true;
      }
    }
    return false;
  }

  bool _sameSemanticCategory(String schemaMsg, String hsmMsg) {
    final s = schemaMsg.toLowerCase();
    final h = hsmMsg.toLowerCase();
    if (s.contains('does not exist') && h.contains('missing state')) {
      return true;
    }
    if (s.contains('duplicate state') && h.contains('duplicate state')) {
      return true;
    }
    if (s.contains('at least one region') &&
        h.contains('at least one region')) {
      return true;
    }
    if (s.contains('not a descendant') &&
        h.contains('not a proper descendant')) {
      return true;
    }
    if (s.contains('cannot declare entrypoints') &&
        h.contains('cannot declare entrypoint')) {
      return true;
    }
    return false;
  }

  int _compareDiagnostics(StudioDiagnostic a, StudioDiagnostic b) {
    final lineCmp = a.line.compareTo(b.line);
    if (lineCmp != 0) return lineCmp;
    final colCmp = a.column.compareTo(b.column);
    if (colCmp != 0) return colCmp;
    return a.severity.index.compareTo(b.severity.index);
  }
}
