import 'package:hsm_diagram/hsm_diagram.dart';

/// A source-located diagnostic produced by YAML parsing, diagram schema
/// validation, HSM 4.0 blueprint compilation, or symbol-typo linting.
final class StudioDiagnostic {
  /// Diagnostic severity (`error`, `warning`, or `info`).
  final DiagnosticSeverity severity;

  /// Human-readable description of the issue.
  final String message;

  /// Zero-based line index where this diagnostic starts.
  final int line;

  /// Zero-based column index on [line] where this diagnostic starts.
  final int column;

  /// Zero-based starting UTF-16 character offset in the YAML source.
  final int startOffset;

  /// Zero-based exclusive ending UTF-16 character offset in the YAML source.
  final int endOffset;

  /// Optional canonical 1:1 `sourceKey` tying this finding to a diagram node.
  final String? sourceKey;

  /// Optional diagnostic category tag (`yaml`, `schema`, `hsm`, `lint`).
  final String source;

  /// Creates a [StudioDiagnostic].
  const StudioDiagnostic({
    required this.severity,
    required this.message,
    required this.line,
    required this.column,
    required this.startOffset,
    required this.endOffset,
    this.sourceKey,
    this.source = 'lint',
  });

  /// Creates a [StudioDiagnostic] positioned at [span].
  factory StudioDiagnostic.atSpan({
    required DiagnosticSeverity severity,
    required String message,
    required SourceSpanRange span,
    String? sourceKey,
    String source = 'lint',
  }) => StudioDiagnostic(
    severity: severity,
    message: message,
    line: span.startLine,
    column: span.column,
    startOffset: span.startOffset,
    endOffset: span.endOffset,
    sourceKey: sourceKey,
    source: source,
  );

  @override
  String toString() =>
      '[${severity.name}] L${line + 1}:${column + 1} ($source): $message';
}

/// Complete live analysis result for a `.hsm.yaml` document.
final class StudioAnalysisResult {
  /// Parsed [HsmDocument], or `null` when YAML parsing failed.
  final HsmDocument? document;

  /// Canonical 1:1 YAML source span index (empty when syntax fails).
  final SourceSpanIndex spanIndex;

  /// All diagnostics sorted by `(line, column, severity)`.
  final List<StudioDiagnostic> diagnostics;

  /// Creates a [StudioAnalysisResult].
  const StudioAnalysisResult({
    required this.document,
    required this.spanIndex,
    required this.diagnostics,
  });

  /// Whether at least one [DiagnosticSeverity.error] finding exists.
  bool get hasErrors {
    for (final d in diagnostics) {
      if (d.severity == .error) return true;
    }
    return false;
  }

  /// Number of [DiagnosticSeverity.error] findings.
  int get errorCount {
    var count = 0;
    for (final d in diagnostics) {
      if (d.severity == .error) count++;
    }
    return count;
  }

  /// Number of [DiagnosticSeverity.warning] findings.
  int get warningCount {
    var count = 0;
    for (final d in diagnostics) {
      if (d.severity == .warning) count++;
    }
    return count;
  }
}
