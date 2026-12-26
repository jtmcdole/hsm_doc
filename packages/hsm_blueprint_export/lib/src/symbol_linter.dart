import 'dart:math' as math;

import 'package:hsm_diagram/hsm_diagram.dart';

import 'studio_diagnostic.dart';

/// Lints `.hsm.yaml` symbol namespaces (`events`, `guards`, `actions`) for
/// exhaustive manifest compliance, case-only drift, edit-distance-1 typos, and
/// unhandled deferred events.
final class HsmSymbolLinter {
  /// Creates an [HsmSymbolLinter].
  const HsmSymbolLinter();

  /// Runs all manifest and cross-document symbol lints against [document] and
  /// its [spanIndex].
  List<StudioDiagnostic> lint(
    HsmDocument document,
    SourceSpanIndex spanIndex,
  ) {
    final diagnostics = <StudioDiagnostic>[];

    _lintNamespace(
      namespace: .event,
      label: 'event',
      manifest: document.events,
      spanIndex: spanIndex,
      diagnostics: diagnostics,
    );
    _lintNamespace(
      namespace: .guard,
      label: 'guard',
      manifest: document.guards,
      spanIndex: spanIndex,
      diagnostics: diagnostics,
    );
    _lintNamespace(
      namespace: .action,
      label: 'action',
      manifest: document.actions,
      spanIndex: spanIndex,
      diagnostics: diagnostics,
    );
    _lintUnhandledDefers(spanIndex, diagnostics);

    return diagnostics;
  }

  void _lintNamespace({
    required SymbolNamespace namespace,
    required String label,
    required List<String>? manifest,
    required SourceSpanIndex spanIndex,
    required List<StudioDiagnostic> diagnostics,
  }) {
    final usages = <SymbolOccurrence>[];
    final declarations = <SymbolOccurrence>[];
    for (final occ in spanIndex.symbols) {
      if (occ.namespace != namespace) continue;
      if (occ.isDeclaration) {
        declarations.add(occ);
      } else {
        usages.add(occ);
      }
    }

    if (manifest != null) {
      _checkManifestExhaustiveness(
        label: label,
        namespace: namespace,
        manifest: manifest,
        declarations: declarations,
        usages: usages,
        diagnostics: diagnostics,
      );
      return;
    }

    _checkSymbolDrift(
      label: label,
      usages: usages,
      diagnostics: diagnostics,
    );
  }

  void _checkManifestExhaustiveness({
    required String label,
    required SymbolNamespace namespace,
    required List<String> manifest,
    required List<SymbolOccurrence> declarations,
    required List<SymbolOccurrence> usages,
    required List<StudioDiagnostic> diagnostics,
  }) {
    final declared = <String>{
      for (final raw in manifest)
        namespace == .guard ? SourceSpanIndex.normalizeGuardName(raw) : raw,
    };

    for (final occ in usages) {
      if (declared.contains(occ.name)) continue;
      final suggestion = _closestCandidate(occ.name, declared);
      final hint = suggestion == null ? '' : ' Did you mean "$suggestion"?';
      diagnostics.add(
        StudioDiagnostic.atSpan(
          severity: .error,
          message: 'Undeclared $label "${occ.name}".$hint',
          span: occ.span,
          sourceKey: occ.sourceKey,
          source: 'lint',
        ),
      );
    }

    if (namespace == .event) {
      _reportUnhandledDeclaredEvents(declarations, usages, diagnostics);
    }
  }

  void _reportUnhandledDeclaredEvents(
    List<SymbolOccurrence> declarations,
    List<SymbolOccurrence> usages,
    List<StudioDiagnostic> diagnostics,
  ) {
    final handled = <String>{
      for (final occ in usages)
        if (occ.isHandler) occ.name,
    };
    for (final decl in declarations) {
      if (!handled.contains(decl.name)) {
        diagnostics.add(
          StudioDiagnostic.atSpan(
            severity: .warning,
            message:
                'Declared event "${decl.name}" is never handled by any state.',
            span: decl.span,
            sourceKey: decl.sourceKey,
            source: 'lint',
          ),
        );
      }
    }
  }

  void _checkSymbolDrift({
    required String label,
    required List<SymbolOccurrence> usages,
    required List<StudioDiagnostic> diagnostics,
  }) {
    if (usages.length < 2) return;

    final byName = <String, List<SymbolOccurrence>>{};
    final order = <String>[];
    for (final occ in usages) {
      final list = byName[occ.name];
      if (list == null) {
        order.add(occ.name);
        byName[occ.name] = [occ];
      } else {
        list.add(occ);
      }
    }
    if (order.length < 2) return;

    final flaggedNames = <String>{};
    _detectCaseCollisions(
      label: label,
      order: order,
      byName: byName,
      flaggedNames: flaggedNames,
      diagnostics: diagnostics,
    );
    _detectNearMisses(
      label: label,
      order: order,
      byName: byName,
      flaggedNames: flaggedNames,
      diagnostics: diagnostics,
    );
  }

  void _detectCaseCollisions({
    required String label,
    required List<String> order,
    required Map<String, List<SymbolOccurrence>> byName,
    required Set<String> flaggedNames,
    required List<StudioDiagnostic> diagnostics,
  }) {
    final groups = <String, List<String>>{};
    for (final name in order) {
      (groups[name.toLowerCase()] ??= []).add(name);
    }
    for (final variants in groups.values) {
      if (variants.length < 2) continue;
      final canonical = _pickCanonical(variants, byName);
      final canonLine = byName[canonical]!.first.span.startLine + 1;
      for (final variant in variants) {
        if (variant == canonical) continue;
        flaggedNames.add(variant);
        for (final occ in byName[variant]!) {
          diagnostics.add(
            StudioDiagnostic.atSpan(
              severity: .warning,
              message:
                  "Possible typo: $label '$variant' differs only in casing "
                  "from '$canonical' on line $canonLine.",
              span: occ.span,
              sourceKey: occ.sourceKey,
              source: 'lint',
            ),
          );
        }
      }
    }
  }

  void _detectNearMisses({
    required String label,
    required List<String> order,
    required Map<String, List<SymbolOccurrence>> byName,
    required Set<String> flaggedNames,
    required List<StudioDiagnostic> diagnostics,
  }) {
    for (var i = 0; i < order.length; i++) {
      final a = order[i];
      if (a.length < 5) continue;
      for (var j = i + 1; j < order.length; j++) {
        _checkNearMissPair(
          label: label,
          a: a,
          b: order[j],
          byName: byName,
          flaggedNames: flaggedNames,
          diagnostics: diagnostics,
        );
      }
    }
  }

  void _checkNearMissPair({
    required String label,
    required String a,
    required String b,
    required Map<String, List<SymbolOccurrence>> byName,
    required Set<String> flaggedNames,
    required List<StudioDiagnostic> diagnostics,
  }) {
    if (b.length < 5 || a.toLowerCase() == b.toLowerCase()) return;
    if (_differsOnlyByDigits(a, b) || editDistance(a, b) != 1) return;

    final canonical = _pickCanonical([a, b], byName);
    final suspect = canonical == a ? b : a;
    if (!flaggedNames.add(suspect)) return;
    final canonLine = byName[canonical]!.first.span.startLine + 1;
    for (final occ in byName[suspect]!) {
      diagnostics.add(
        StudioDiagnostic.atSpan(
          severity: .warning,
          message:
              "Possible typo: $label '$suspect' is very similar to "
              "'$canonical' on line $canonLine.",
          span: occ.span,
          sourceKey: occ.sourceKey,
          source: 'lint',
        ),
      );
    }
  }

  void _lintUnhandledDefers(
    SourceSpanIndex spanIndex,
    List<StudioDiagnostic> diagnostics,
  ) {
    final handled = <String>{
      for (final occ in spanIndex.symbols)
        if (occ.namespace == .event && occ.isHandler) occ.name,
    };
    for (final occ in spanIndex.symbols) {
      if (occ.namespace == .event && occ.isDefer && !handled.contains(occ.name)) {
        diagnostics.add(
          StudioDiagnostic.atSpan(
            severity: .warning,
            message:
                "Deferred event '${occ.name}' is never handled by any state.",
            span: occ.span,
            sourceKey: occ.sourceKey,
            source: 'lint',
          ),
        );
      }
    }
  }

  String _pickCanonical(
    List<String> variants,
    Map<String, List<SymbolOccurrence>> byName,
  ) {
    var best = variants.first;
    var bestCount = byName[best]!.length;
    var bestLine = byName[best]!.first.span.startLine;

    for (var i = 1; i < variants.length; i++) {
      final candidate = variants[i];
      final count = byName[candidate]!.length;
      final line = byName[candidate]!.first.span.startLine;
      if (count > bestCount || (count == bestCount && line < bestLine)) {
        best = candidate;
        bestCount = count;
        bestLine = line;
      }
    }
    return best;
  }

  String? _closestCandidate(String query, Set<String> candidates) {
    final lower = query.toLowerCase();
    for (final c in candidates) {
      if (c.toLowerCase() == lower) return c;
    }
    String? best;
    var bestDist = 3;
    for (final c in candidates) {
      final dist = editDistance(lower, c.toLowerCase());
      if (dist < bestDist) {
        bestDist = dist;
        best = c;
      }
    }
    return best;
  }

  bool _differsOnlyByDigits(String a, String b) =>
      a.replaceAll(_digitsPattern, '') == b.replaceAll(_digitsPattern, '');

  static final _digitsPattern = RegExp(r'[0-9]+');
}

/// Computes the optimal string alignment (Damerau-Levenshtein) edit distance
/// between [a] and [b], counting adjacent character transpositions as 1 edit.
int editDistance(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;

  var prevPrev = List<int>.filled(b.length + 1, 0);
  var prev = [for (var j = 0; j <= b.length; j++) j];
  var curr = List<int>.filled(b.length + 1, 0);

  for (var i = 1; i <= a.length; i++) {
    curr[0] = i;
    final ca = a.codeUnitAt(i - 1);
    for (var j = 1; j <= b.length; j++) {
      final cb = b.codeUnitAt(j - 1);
      final cost = ca == cb ? 0 : 1;
      var best = math.min(
        math.min(curr[j - 1] + 1, prev[j] + 1),
        prev[j - 1] + cost,
      );
      if (i > 1 &&
          j > 1 &&
          ca == b.codeUnitAt(j - 2) &&
          a.codeUnitAt(i - 2) == cb) {
        best = math.min(best, prevPrev[j - 2] + 1);
      }
      curr[j] = best;
    }
    final tmp = prevPrev;
    prevPrev = prev;
    prev = curr;
    curr = tmp;
  }
  return prev[b.length];
}
