// Copyright 2026 Google LLC
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//      http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

/// Sentinel printed immediately before captured `.hsm.yaml` output in the
/// console sandbox.
const String kHsmYamlStartSentinel = '<<<HSM_YAML_START>>>';

/// Sentinel printed immediately after captured `.hsm.yaml` output in the
/// console sandbox.
const String kHsmYamlEndSentinel = '<<<HSM_YAML_END>>>';

/// Runtime harness injected as `lib/__hsm_harness.dart` inside the virtual
/// `package:dartpad` workspace.
const String kHsmWorkerHarnessSource = r'''
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

/// Maps tagged blueprint callbacks back to their original Dart source labels.
final Map<Function, String> hsmCallbackLabels = <Function, String>{};

/// Tags a live callback [fn] with its source [label].
T hsmTag<T extends Function>(String? label, T fn) {
  if (label != null && label.isNotEmpty) {
    hsmCallbackLabels[fn] = label;
  }
  return fn;
}

/// Creates a uniquely allocated guard stub compatible with both
/// `bool Function()` and `bool Function(E?, Object?)`.
bool Function([Object?, Object?]) hsmGuard(String? label) {
  bool fn([Object? a, Object? b]) => label != null || true;
  if (label != null && label.isNotEmpty) {
    hsmCallbackLabels[fn] = label;
  }
  return fn;
}

/// Creates a uniquely allocated action/lifecycle stub compatible with both
/// `void Function()` (`StateFunction`) and `void Function(E?, Object?)`.
void Function([Object?, Object?]) hsmAction(String? label) {
  void fn([Object? a, Object? b]) {
    if (label == '') return;
  }
  if (label != null && label.isNotEmpty) {
    hsmCallbackLabels[fn] = label;
  }
  return fn;
}

/// Creates a uniquely allocated cancelable activity stub (`ActivityFunction`).
Future<void> Function(CancellationToken) hsmActivity(String? label) {
  Future<void> fn(CancellationToken token) async {
    if (label == '') return;
  }
  if (label != null && label.isNotEmpty) {
    hsmCallbackLabels[fn] = label;
  }
  return fn;
}
''';

/// Entrypoint script injected as `bin/__extract.dart` inside the virtual
/// `package:dartpad` workspace.
const String kHsmWorkerExtractMainSource =
    '''
import 'package:hsm_import_sandbox/__hsm_harness.dart';
import 'package:hsm_import_sandbox/__hsm_yaml_shim.dart';
import 'package:hsm_import_sandbox/__user_blueprint.dart';

void main() {
  final blueprint = hsmResolveUserBlueprint();
  final yaml = blueprint.toHsmYaml(
    formatGuard: (fn) => hsmCallbackLabels[fn],
    formatAction: (fn) => hsmCallbackLabels[fn],
    formatLifecycle: (fn) => hsmCallbackLabels[fn],
  );
  print('$kHsmYamlStartSentinel\\n\$yaml$kHsmYamlEndSentinel');
}
''';

/// Prepared virtual workspace sources derived from pasted Dart code.
final class PreparedDartImport {
  /// Complete single-library source written to `lib/__user_blueprint.dart` for
  /// Pass 1 (includes proactively synthesized same-library enum stubs when
  /// `<S>` / `<E>` / `<Ent>` / `<Ext>` are undeclared).
  final String userLibrarySource;

  /// User library source before any synthesized stubs are appended (used to
  /// rebuild a clean single-library `lib/__user_blueprint.dart` on Pass 2).
  final String baseUserLibrarySource;

  /// Same-library stubs synthesized proactively during `prepare()` (empty when
  /// all blueprint type arguments were already declared by the user).
  final String initialStubsSource;

  /// Proactively synthesized enum names and their collected members.
  final Map<String, Set<String>> proactiveEnums;

  /// Blueprint type arguments detected on `(Port)?MachineBlueprint<...>`, if any.
  final ({String? state, String? event, String? entry, String? exit})
  blueprintTypeArgs;

  /// Names of top-level enums/classes/typedefs declared directly by the user.
  final Set<String> declaredTypes;

  /// Callback labels extracted during preprocessing (for diagnostics/telemetry).
  final List<String> extractedLabels;

  /// Creates a [PreparedDartImport].
  const PreparedDartImport({
    required this.userLibrarySource,
    required this.baseUserLibrarySource,
    required this.initialStubsSource,
    required this.proactiveEnums,
    required this.blueprintTypeArgs,
    required this.declaredTypes,
    required this.extractedLabels,
  });

  /// Returns a complete single-library `lib/__user_blueprint.dart` source
  /// containing [baseUserLibrarySource] plus same-library [stubsSource].
  String withSameLibraryStubs(String stubsSource) {
    final trimmed = stubsSource.trim();
    if (trimmed.isEmpty) return baseUserLibrarySource;
    return '${baseUserLibrarySource.trimRight()}\n\n$trimmed\n';
  }
}

/// Pure-Dart preprocessor that transforms pasted monolithic Dart blueprint code
/// into an extractable library for `package:dartpad`, preserving callback
/// expression labels and synthesizing same-library stubs for missing
/// enums/symbols (including library-private `_State` / `_Event` enums).
final class DartBlueprintPreprocessor {
  /// Creates a [DartBlueprintPreprocessor].
  const DartBlueprintPreprocessor();

  /// Prepares [rawSource] for Pass-1 compilation inside the `package:dartpad`
  /// virtual workspace.
  PreparedDartImport prepare(String rawSource) {
    final normalized = rawSource.replaceAll('\r\n', '\n').trim();
    if (normalized.isEmpty) {
      throw const FormatException('Paste Dart MachineBlueprint code first.');
    }

    final (keptImports, bodyWithoutImports) = _stripAndNormalizeDirectives(
      normalized,
    );
    final extractedLabels = <String>[];
    final rewrittenBody = _rewriteCallbacks(
      bodyWithoutImports,
      extractedLabels,
    );
    final declaredTypes = _findDeclaredTypes(rewrittenBody);
    final bpTypeArgs = _extractBlueprintTypeArgs(rewrittenBody);
    final resolvedLibraryBody = _buildResolvableLibraryBody(rewrittenBody);

    final baseBuf = StringBuffer()
      ..writeln(
        "import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';",
      );
    for (final imp in keptImports) {
      baseBuf.writeln(imp);
    }
    baseBuf
      ..writeln("import '__hsm_harness.dart';")
      ..writeln()
      ..writeln(resolvedLibraryBody);
    final baseUserSource = '$baseBuf';

    // Proactively synthesize undeclared `<S>`, `<E>`, `<Ent>`, `<Ext>` enums
    // directly inside the SAME library (`lib/__user_blueprint.dart`) so
    // library-private types like `_SyncState` / `_SyncEvent` resolve cleanly on
    // Pass 1 without cross-library privacy failures or InvalidType crashes.
    final proactiveEnums = _collectUndeclaredBlueprintEnums(
      source: baseUserSource,
      blueprintTypeArgs: bpTypeArgs,
      declaredTypes: declaredTypes,
    );
    final initialStubs = _formatSameLibraryStubs(
      enums: proactiveEnums,
      constDecls: const {},
      headerComment:
          '// Auto-synthesized same-library enum stubs for undeclared blueprint types.',
    );
    final pass1UserSource = initialStubs.isEmpty
        ? baseUserSource
        : '${baseUserSource.trimRight()}\n\n$initialStubs';

    return PreparedDartImport(
      userLibrarySource: pass1UserSource,
      baseUserLibrarySource: baseUserSource,
      initialStubsSource: initialStubs,
      proactiveEnums: {
        for (final MapEntry(:key, :value) in proactiveEnums.entries)
          key: Set<String>.unmodifiable(value),
      },
      blueprintTypeArgs: bpTypeArgs,
      declaredTypes: declaredTypes,
      extractedLabels: List.unmodifiable(extractedLabels),
    );
  }

  /// Synthesizes same-library stub declarations (enums and missing helper
  /// constants/functions) for Pass 2 based on Pass-1 analyzer [errorLog] and
  /// [prepared].
  ///
  /// The returned snippet is meant to be appended to
  /// [PreparedDartImport.baseUserLibrarySource] via
  /// [PreparedDartImport.withSameLibraryStubs] so library-private identifiers
  /// (such as `_SyncState`, `_SyncEvent`, `_kTimeout`) remain visible in the
  /// exact same library as the user's blueprint.
  ///
  /// Returns `null` if no new actionable missing enums, enum values, or stub
  /// symbols could be inferred beyond [PreparedDartImport.proactiveEnums].
  String? synthesizePass2Stubs({
    required PreparedDartImport prepared,
    required String errorLog,
  }) {
    final source = prepared.baseUserLibrarySource;
    final missingNames = _extractUndefinedSymbols(errorLog);
    final missingEnumMembers = _extractMissingMemberMap(errorLog);

    final enumCandidates = <String, Set<String>>{
      for (final MapEntry(:key, :value) in prepared.proactiveEnums.entries)
        key: {...value},
    };
    var addedActionableStub = false;
    final typeArgs = prepared.blueprintTypeArgs;

    // 1. Check blueprint type parameters (`S`, `E`, `Ent`, `Ext`) that are
    //    undeclared and mentioned in errors (or missing members).
    void collectTypeArgEnum(String? typeName, Set<String> Function() scan) {
      if (typeName == null ||
          _builtInTypes.contains(typeName) ||
          prepared.declaredTypes.contains(typeName)) {
        return;
      }
      if (missingNames.contains(typeName) ||
          errorLog.contains("'$typeName'") ||
          errorLog.contains(typeName)) {
        final existing = enumCandidates[typeName];
        final values = <String>{
          ...?existing,
          ..._findPrefixedMembers(source, typeName),
          ...scan(),
        };
        if (values.isEmpty) values.add('initial');
        if (existing == null || values.length > existing.length) {
          addedActionableStub = true;
        }
        enumCandidates[typeName] = values;
      }
    }

    collectTypeArgEnum(typeArgs.state, () => _scanDotShorthandStates(source));
    collectTypeArgEnum(typeArgs.event, () => _scanDotShorthandEvents(source));
    collectTypeArgEnum(
      typeArgs.entry,
      () => _scanDotShorthandPorts(source, isExit: false),
    );
    collectTypeArgEnum(
      typeArgs.exit,
      () => _scanDotShorthandPorts(source, isExit: true),
    );

    // 2. Collect any other `EnumName.member` prefixes whose `EnumName` is
    //    reported undefined by the compiler/analyzer.
    for (final name in missingNames) {
      if (prepared.declaredTypes.contains(name) ||
          enumCandidates.containsKey(name) ||
          _builtInTypes.contains(name)) {
        continue;
      }
      final prefixed = _findPrefixedMembers(source, name);
      if (prefixed.isNotEmpty) {
        enumCandidates[name] = prefixed;
        addedActionableStub = true;
      }
    }

    // 3. Honor explicit missing enum members when the enum itself wasn't
    //    declared by the user (including merging missing values into a
    //    proactively synthesized enum).
    for (final MapEntry(:key, :value) in missingEnumMembers.entries) {
      if (!prepared.declaredTypes.contains(key)) {
        final target = enumCandidates[key] ??= <String>{};
        final before = target.length;
        target.addAll(value);
        if (target.length > before) {
          addedActionableStub = true;
        }
      }
    }

    // 4. Remaining undefined non-enum identifiers (e.g. `kTimeout` or helper
    //    constants referenced in blueprint topology).
    final stubConsts = <String, String>{};
    for (final name in missingNames) {
      if (enumCandidates.containsKey(name) ||
          prepared.declaredTypes.contains(name) ||
          _builtInTypes.contains(name)) {
        continue;
      }
      if (_isDurationIdentifier(source, name)) {
        stubConsts[name] = 'const Duration $name = Duration(seconds: 1);';
      } else if (_isNameIdentifier(source, name)) {
        stubConsts[name] = "const String $name = '$name';";
      } else if (_isInvokedIdentifier(source, name)) {
        stubConsts[name] =
            'dynamic $name([Object? a, Object? b, Object? c]) => null;';
      } else if (!_looksLikeTypeName(name)) {
        stubConsts[name] = 'const dynamic $name = null;';
      }
    }
    if (stubConsts.isNotEmpty) {
      addedActionableStub = true;
    }

    if (!addedActionableStub) {
      return null;
    }

    return _formatSameLibraryStubs(
      enums: enumCandidates,
      constDecls: stubConsts,
      headerComment:
          '// Auto-synthesized same-library stubs from analyzer diagnostics.',
    );
  }

  Map<String, Set<String>> _collectUndeclaredBlueprintEnums({
    required String source,
    required ({String? state, String? event, String? entry, String? exit})
    blueprintTypeArgs,
    required Set<String> declaredTypes,
  }) {
    final result = <String, Set<String>>{};

    void addIfUndeclared(String? typeName, Set<String> Function() scan) {
      if (typeName == null ||
          _builtInTypes.contains(typeName) ||
          declaredTypes.contains(typeName)) {
        return;
      }
      final values = <String>{
        ..._findPrefixedMembers(source, typeName),
        ...scan(),
      };
      if (values.isEmpty) values.add('initial');
      result[typeName] = values;
    }

    addIfUndeclared(
      blueprintTypeArgs.state,
      () => _scanDotShorthandStates(source),
    );
    addIfUndeclared(
      blueprintTypeArgs.event,
      () => _scanDotShorthandEvents(source),
    );
    addIfUndeclared(
      blueprintTypeArgs.entry,
      () => _scanDotShorthandPorts(source, isExit: false),
    );
    addIfUndeclared(
      blueprintTypeArgs.exit,
      () => _scanDotShorthandPorts(source, isExit: true),
    );
    return result;
  }

  String _formatSameLibraryStubs({
    required Map<String, Set<String>> enums,
    required Map<String, String> constDecls,
    required String headerComment,
  }) {
    if (enums.isEmpty && constDecls.isEmpty) return '';
    final buf = StringBuffer()..writeln(headerComment);
    for (final MapEntry(:key, :value) in enums.entries) {
      final validMembers = [
        for (final m in value)
          if (_validDartIdent.hasMatch(m) && !_dartKeywords.contains(m)) m,
      ];
      if (validMembers.isEmpty) validMembers.add('value');
      buf.writeln('enum $key { ${validMembers.join(', ')} }');
    }
    for (final decl in constDecls.values) {
      buf.writeln(decl);
    }
    return '$buf';
  }

  /// Extracts the `.hsm.yaml` text printed between [kHsmYamlStartSentinel] and
  /// [kHsmYamlEndSentinel] from sandbox console output, or `null` if absent.
  String? extractYamlFromConsole(String consoleOutput) {
    final startIdx = consoleOutput.indexOf(kHsmYamlStartSentinel);
    if (startIdx == -1) return null;
    final afterStart = startIdx + kHsmYamlStartSentinel.length;
    final endIdx = consoleOutput.indexOf(kHsmYamlEndSentinel, afterStart);
    if (endIdx == -1) return null;
    var extracted = consoleOutput.substring(afterStart, endIdx);
    if (extracted.startsWith('\n')) {
      extracted = extracted.substring(1);
    }
    if (!extracted.endsWith('\n')) {
      extracted = '$extracted\n';
    }
    return extracted;
  }

  /// Extracts a human-readable `.hsm.yaml` callback label from a Dart callback
  /// argument expression [rawExpr], or `null` if it is a trivial no-op stub.
  String? extractCallbackLabel(String rawExpr) {
    final cleaned = _stripComments(rawExpr).trim();
    if (cleaned.isEmpty || cleaned == 'null') return null;

    // 1. Arrow closure: `(params) [async] => body`
    final arrowIdx = _findTopLevelArrow(cleaned);
    if (arrowIdx != -1) {
      final body = cleaned.substring(arrowIdx + 2).trim();
      return _normalizeClosureBodyLabel(body);
    }

    // 2. Block closure: `(params) [async] { body }`
    if (cleaned.startsWith('(')) {
      final closeParen = _findMatchingDelimiter(cleaned, 0, '(', ')');
      if (closeParen != -1) {
        final afterParen = cleaned.substring(closeParen + 1).trim();
        final braceStart = afterParen.indexOf('{');
        if (braceStart != -1 && afterParen.endsWith('}')) {
          final prefix = afterParen.substring(0, braceStart).trim();
          if (prefix.isEmpty || prefix == 'async' || prefix == 'async*') {
            final inner = afterParen
                .substring(braceStart + 1, afterParen.length - 1)
                .trim();
            if (inner.isEmpty) return null;
            final singleReturn = RegExp(
              r'^return\s+(.+);$',
              dotAll: true,
            ).firstMatch(inner);
            if (singleReturn != null &&
                !_hasTopLevelSemicolon(singleReturn.group(1)!)) {
              return _normalizeClosureBodyLabel(singleReturn.group(1)!.trim());
            }
            if (_isSingleStatementBlock(inner)) {
              final stmt = inner.substring(0, inner.length - 1).trim();
              return _normalizeClosureBodyLabel(stmt);
            }
            final collapsed = _stripWrapperReceiver(
              inner.replaceAll(RegExp(r'\s+'), ' '),
            );
            return collapsed.length <= 64 ? collapsed : null;
          }
        }
      }
    }

    // 3. Tear-off / identifier / member access (e.g. `hooks.canRetry`, `_log`).
    return _stripWrapperReceiver(cleaned);
  }

  bool _isSingleStatementBlock(String inner) {
    if (!inner.endsWith(';')) return false;
    final bodyWithoutFinalSemi = inner.substring(0, inner.length - 1);
    final tokens = _tokenizeDart(bodyWithoutFinalSemi);
    for (final tok in tokens) {
      if (tok.depth == 0 && (tok.text == ';' || tok.text == '{')) {
        return false;
      }
    }
    return true;
  }

  bool _hasTopLevelSemicolon(String expr) {
    for (final tok in _tokenizeDart(expr)) {
      if (tok.depth == 0 && tok.text == ';') return true;
    }
    return false;
  }

  String? _normalizeClosureBodyLabel(String rawBody) {
    var body = rawBody.trim();
    if (body.isEmpty ||
        body == 'true' ||
        body == 'false' ||
        body == 'null' ||
        body == '{}') {
      return null;
    }
    // Collapse multiline expressions cleanly.
    body = body.replaceAll(RegExp(r'\s+'), ' ');
    body = _stripWrapperReceiver(body);
    // Simplify bare zero-arg or event-forwarding calls like `_trackAttempt()`
    // or `onEnter(event, data)` into clean symbol names.
    final simpleCall = RegExp(
      r'^([A-Za-z_][A-Za-z0-9_]*)\s*\(([^()]*)\)$',
    ).firstMatch(body);
    if (simpleCall != null) {
      final fnName = simpleCall.group(1)!;
      final args = simpleCall.group(2)!.trim();
      if (args.isEmpty ||
          RegExp(r'^[A-Za-z_]\w*(\s*,\s*[A-Za-z_]\w*)?,?$').hasMatch(args)) {
        return fnName;
      }
    }
    return body.isEmpty ? null : body;
  }

  String _stripWrapperReceiver(String expr) {
    final buf = StringBuffer();
    var i = 0;
    final n = expr.length;
    while (i < n) {
      final ch = expr[i];
      if (ch == 'r' &&
          i + 1 < n &&
          (expr[i + 1] == "'" || expr[i + 1] == '"')) {
        final end = _skipString(expr, i + 1, isRaw: true);
        buf.write(expr.substring(i, end));
        i = end;
        continue;
      }
      if (ch == "'" || ch == '"') {
        final end = _skipString(expr, i, isRaw: false);
        buf.write(expr.substring(i, end));
        i = end;
        continue;
      }
      final prevOk =
          i == 0 || (expr[i - 1] != '.' && !_isIdentPart(expr[i - 1]));
      if (prevOk) {
        final match = _wrapperReceiverPrefix.matchAsPrefix(expr, i);
        if (match != null && match.end < n && _isIdentStart(expr[match.end])) {
          i = match.end;
          continue;
        }
      }
      buf.write(ch);
      i++;
    }
    return '$buf';
  }

  // ---------------------------------------------------------------------------
  // Directives & blueprint resolution
  // ---------------------------------------------------------------------------

  (List<String>, String) _stripAndNormalizeDirectives(String source) {
    final keptImports = <String>[];
    final out = StringBuffer();
    final tokens = _tokenizeDart(source);

    var i = 0;
    var lastCopied = 0;
    while (i < tokens.length) {
      final tok = tokens[i];
      if (tok.depth == 0 &&
          (tok.text == 'import' ||
              tok.text == 'export' ||
              tok.text == 'part' ||
              tok.text == 'library')) {
        final startOffset = tok.start;
        var j = i + 1;
        while (j < tokens.length &&
            !(tokens[j].depth == 0 && tokens[j].text == ';')) {
          j++;
        }
        if (j < tokens.length) {
          final endOffset = tokens[j].end;
          out.write(source.substring(lastCopied, startOffset));
          final directiveText = source.substring(startOffset, endOffset).trim();
          if (tok.text == 'import' && _isAllowedWebImport(directiveText)) {
            if (!directiveText.contains(
              'package:hierarchical_state_machine/hierarchical_state_machine.dart',
            )) {
              keptImports.add(directiveText);
            }
          }
          lastCopied = endOffset;
          i = j + 1;
          continue;
        }
      }
      i++;
    }
    out.write(source.substring(lastCopied));
    return (keptImports, '$out'.trim());
  }

  bool _isAllowedWebImport(String directive) {
    final uriMatch = RegExp(r'''['"]([^'"]+)['"]''').firstMatch(directive);
    if (uriMatch == null) return false;
    final uri = uriMatch.group(1)!;
    if (uri.startsWith('dart:')) {
      return _webSafeDartLibs.contains(uri);
    }
    if (uri.startsWith('package:hierarchical_state_machine/')) {
      return true;
    }
    return false;
  }

  String _buildResolvableLibraryBody(String code) {
    final trimmed = code.trim();

    // Case 1: Bare `MachineBlueprint` / `PortMachineBlueprint` expression.
    if (RegExp(
      r'^(?:const\s+)?(?:Port)?MachineBlueprint\b',
    ).hasMatch(trimmed)) {
      final expr = trimmed.endsWith(';')
          ? trimmed.substring(0, trimmed.length - 1).trim()
          : trimmed;
      return '''
MachineBlueprint<dynamic, dynamic> hsmResolveUserBlueprint() => $expr;
''';
    }

    // Case 2: Top-level zero-arg (or optional-only) factory function returning
    // `MachineBlueprint` or `PortMachineBlueprint`.
    final topLevelFactory = _findTopLevelBlueprintFactory(trimmed);
    if (topLevelFactory != null) {
      return '''
$trimmed

MachineBlueprint<dynamic, dynamic> hsmResolveUserBlueprint() => $topLevelFactory();
''';
    }

    // Case 3: Top-level variable or getter holding/returning a blueprint.
    final topLevelVar = _findTopLevelBlueprintVarOrGetter(trimmed);
    if (topLevelVar != null) {
      return '''
$trimmed

MachineBlueprint<dynamic, dynamic> hsmResolveUserBlueprint() => $topLevelVar;
''';
    }

    // Case 4: Blueprint constructed inside `main()` or a class method (e.g.
    // `example/export_yaml.dart` or `example/border_points.dart`). Hoist the
    // constructor expression while preserving top-level enum/typedef/const
    // declarations and dropping side-effecting `main()`.
    final expr = _extractBlueprintConstructorCall(trimmed);
    if (expr != null) {
      final withoutMain = _removeMainFunction(trimmed);
      return '''
$withoutMain

MachineBlueprint<dynamic, dynamic> hsmResolveUserBlueprint() => $expr;
''';
    }

    // Fallback: emit code as-is so the Dart compiler surfaces exact errors.
    return '''
$trimmed

MachineBlueprint<dynamic, dynamic> hsmResolveUserBlueprint() =>
    throw StateError('No MachineBlueprint declaration found.');
''';
  }

  String? _findTopLevelBlueprintFactory(String code) {
    final tokens = _tokenizeDart(code);
    for (var i = 0; i < tokens.length; i++) {
      final tok = tokens[i];
      if (tok.depth != 0) continue;
      if (tok.text != 'MachineBlueprint' &&
          tok.text != 'PortMachineBlueprint') {
        continue;
      }
      var j = i + 1;
      if (j < tokens.length && tokens[j].text == '<') {
        j = _skipAngleBalanced(tokens, j);
      }
      if (j + 1 >= tokens.length || tokens[j].depth != 0) continue;
      final nameTok = tokens[j];
      if (nameTok.text == 'get' ||
          !_validDartIdent.hasMatch(nameTok.text) ||
          _dartKeywords.contains(nameTok.text)) {
        continue;
      }
      if (tokens[j + 1].text != '(') continue;
      final closeParen = _findMatchingDelimiter(
        code,
        tokens[j + 1].start,
        '(',
        ')',
      );
      if (closeParen == -1) continue;
      final params = code.substring(tokens[j + 1].start + 1, closeParen).trim();
      if (params.isEmpty ||
          params.startsWith('[') ||
          (params.startsWith('{') && !params.contains('required '))) {
        return nameTok.text;
      }
    }
    return null;
  }

  String? _findTopLevelBlueprintVarOrGetter(String code) {
    final tokens = _tokenizeDart(code);
    // 1. Top-level getter: `(Port)?MachineBlueprint<...> get foo` at depth 0.
    for (var i = 0; i < tokens.length; i++) {
      final tok = tokens[i];
      if (tok.depth != 0) continue;
      if (tok.text != 'MachineBlueprint' &&
          tok.text != 'PortMachineBlueprint') {
        continue;
      }
      var j = i + 1;
      if (j < tokens.length && tokens[j].text == '<') {
        j = _skipAngleBalanced(tokens, j);
      }
      if (j + 1 < tokens.length &&
          tokens[j].depth == 0 &&
          tokens[j].text == 'get' &&
          _validDartIdent.hasMatch(tokens[j + 1].text)) {
        return tokens[j + 1].text;
      }
    }

    // 2. Top-level variable initialized with `(Port)?MachineBlueprint`.
    for (var i = 0; i < tokens.length; i++) {
      final tok = tokens[i];
      if (tok.depth != 0) continue;
      if (tok.text == 'final' ||
          tok.text == 'const' ||
          tok.text == 'var' ||
          tok.text == 'late' ||
          tok.text == 'MachineBlueprint' ||
          tok.text == 'PortMachineBlueprint') {
        var j = i;
        var eqIdx = -1;
        var hasBlueprint = false;
        while (j < tokens.length &&
            !(tokens[j].depth == 0 && tokens[j].text == ';')) {
          if (tokens[j].depth == 0 && tokens[j].text == '=' && eqIdx == -1) {
            eqIdx = j;
          }
          if (tokens[j].text == 'MachineBlueprint' ||
              tokens[j].text == 'PortMachineBlueprint') {
            hasBlueprint = true;
          }
          if (tokens[j].depth == 0 && tokens[j].text == '{') {
            break;
          }
          j++;
        }
        if (hasBlueprint && eqIdx > i && eqIdx - 1 < tokens.length) {
          final varName = tokens[eqIdx - 1].text;
          if (_validDartIdent.hasMatch(varName) &&
              !_dartKeywords.contains(varName)) {
            return varName;
          }
        }
      }
    }
    return null;
  }

  int _skipAngleBalanced(List<_DartTok> tokens, int openIdx) {
    var angleDepth = 0;
    var j = openIdx;
    while (j < tokens.length) {
      if (tokens[j].text == '<') angleDepth++;
      if (tokens[j].text == '>') {
        angleDepth--;
        if (angleDepth == 0) return j + 1;
      }
      j++;
    }
    return j;
  }

  String? _extractBlueprintConstructorCall(String code) {
    final tokens = _tokenizeDart(code);
    for (var i = 0; i < tokens.length; i++) {
      final t = tokens[i].text;
      if (t != 'MachineBlueprint' && t != 'PortMachineBlueprint') continue;
      var j = i + 1;
      // Optional generic type argument list `<...>`
      if (j < tokens.length && tokens[j].text == '<') {
        var angleDepth = 0;
        while (j < tokens.length) {
          if (tokens[j].text == '<') angleDepth++;
          if (tokens[j].text == '>') {
            angleDepth--;
            if (angleDepth == 0) {
              j++;
              break;
            }
          }
          j++;
        }
      }
      if (j < tokens.length && tokens[j].text == '(') {
        final closeParen = _findMatchingDelimiter(
          code,
          tokens[j].start,
          '(',
          ')',
        );
        if (closeParen != -1) {
          return code.substring(tokens[i].start, closeParen + 1);
        }
      }
    }
    return null;
  }

  String _removeMainFunction(String code) {
    final mainMatch = RegExp(
      r'(?:^|\n)\s*(?:Future\s*<\s*void\s*>\s+|void\s+)?main\s*\([^)]*\)\s*(?:async\s*)?\{',
    ).firstMatch(code);
    if (mainMatch == null) return code;
    final openBrace = code.indexOf('{', mainMatch.start);
    final closeBrace = _findMatchingDelimiter(code, openBrace, '{', '}');
    if (closeBrace == -1) return code;
    return '${code.substring(0, mainMatch.start)}\n${code.substring(closeBrace + 1)}'
        .trim();
  }

  // ---------------------------------------------------------------------------
  // Callback rewriter (preserves expression labels & elides external bodies)
  // ---------------------------------------------------------------------------

  String _rewriteCallbacks(String code, List<String> extractedLabels) {
    final tokens = _tokenizeDart(code);
    final edits = <({int start, int end, String replacement})>[];

    // Stack of open delimiters: `(` carries the enclosing callee name, `{` and
    // `[` carry null so map/set/list literals are never confused with call args.
    final stack = <({String delim, String? callee})>[];

    for (var i = 0; i < tokens.length; i++) {
      final tok = tokens[i];
      if (tok.text == '(') {
        final callee = _calleeBeforeParen(tokens, i);
        stack.add((delim: '(', callee: callee));
        continue;
      }
      if (tok.text == '{' || tok.text == '[') {
        stack.add((delim: tok.text, callee: null));
        continue;
      }
      if (tok.text == ')' || tok.text == '}' || tok.text == ']') {
        if (stack.isNotEmpty) stack.removeLast();
        continue;
      }

      // Check for named argument `<name>:` directly inside a `(...)` call.
      if (stack.isEmpty || stack.last.delim != '(') continue;
      if (i + 1 >= tokens.length || tokens[i + 1].text != ':') continue;
      if (i > 0 && tokens[i - 1].text != '(' && tokens[i - 1].text != ',') {
        continue;
      }

      final paramName = tok.text;
      final callee = stack.last.callee;
      final helper = _callbackHelperFor(paramName, callee);
      if (helper == null) continue;

      final valueStart = tokens[i + 1].end;
      final endTokIdx = _findArgEndTokenIndex(tokens, i + 2);
      if (endTokIdx == null) continue;
      final valueEnd = tokens[endTokIdx].start;
      final rawExpr = code.substring(valueStart, valueEnd).trim();
      if (rawExpr.isEmpty || rawExpr == 'null') continue;

      // Skip already-rewritten harness calls.
      if (rawExpr.startsWith('hsmGuard(') ||
          rawExpr.startsWith('hsmAction(') ||
          rawExpr.startsWith('hsmActivity(') ||
          rawExpr.startsWith('hsmTag(')) {
        continue;
      }

      final label = extractCallbackLabel(rawExpr);
      if (label != null) extractedLabels.add(label);
      final labelLiteral = label == null ? 'null' : _dartSingleQuoted(label);
      edits.add((
        start: valueStart,
        end: valueEnd,
        replacement: ' $helper($labelLiteral)',
      ));
      // Jump past the replaced expression tokens (keep stack balanced since
      // we never pushed inner tokens).
      i = endTokIdx - 1;
    }

    if (edits.isEmpty) return code;
    final out = StringBuffer();
    var cursor = 0;
    for (final edit in edits) {
      if (edit.start < cursor) continue;
      out.write(code.substring(cursor, edit.start));
      out.write(edit.replacement);
      cursor = edit.end;
    }
    out.write(code.substring(cursor));
    return '$out';
  }

  String? _calleeBeforeParen(List<_DartTok> tokens, int parenIdx) {
    var k = parenIdx - 1;
    if (k < 0) return null;
    // Skip generic type argument list `<...>` before `(`.
    if (tokens[k].text == '>') {
      var angleDepth = 0;
      while (k >= 0) {
        if (tokens[k].text == '>') angleDepth++;
        if (tokens[k].text == '<') {
          angleDepth--;
          if (angleDepth == 0) {
            k--;
            break;
          }
        }
        k--;
      }
    }
    if (k < 0) return null;
    final word = tokens[k].text;
    if (_validDartIdent.hasMatch(word)) return word;
    return null;
  }

  String? _callbackHelperFor(String paramName, String? callee) {
    switch (paramName) {
      case 'guard':
        return 'hsmGuard';
      case 'action' || 'initialAction':
        return 'hsmAction';
      case 'doActivity':
        return 'hsmActivity';
      case 'entry' || 'exit':
        if (callee != null && _stateBuilderCallees.contains(callee)) {
          return 'hsmAction';
        }
        return null;
      default:
        return null;
    }
  }

  int? _findArgEndTokenIndex(List<_DartTok> tokens, int startIdx) {
    var paren = 0;
    var brace = 0;
    var bracket = 0;
    for (var i = startIdx; i < tokens.length; i++) {
      final t = tokens[i].text;
      if (paren == 0 && brace == 0 && bracket == 0 && (t == ',' || t == ')')) {
        return i;
      }
      switch (t) {
        case '(':
          paren++;
        case ')':
          if (paren == 0) return null;
          paren--;
        case '{':
          brace++;
        case '}':
          if (brace == 0) return null;
          brace--;
        case '[':
          bracket++;
        case ']':
          if (bracket == 0) return null;
          bracket--;
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Stub synthesis & diagnostic parsing helpers
  // ---------------------------------------------------------------------------

  Set<String> _findDeclaredTypes(String code) {
    final result = <String>{};
    final pattern = RegExp(
      r'\b(?:enum|class|mixin|typedef|extension\s+type)\s+([A-Za-z_]\w*)',
    );
    for (final m in pattern.allMatches(code)) {
      result.add(m.group(1)!);
    }
    return result;
  }

  ({String? state, String? event, String? entry, String? exit})
  _extractBlueprintTypeArgs(String code) {
    final portMatch = RegExp(
      r'\bPortMachineBlueprint\s*<\s*([A-Za-z_]\w*)\s*,\s*([A-Za-z_]\w*)\s*,\s*([A-Za-z_]\w*)\s*,\s*([A-Za-z_]\w*)\s*>',
    ).firstMatch(code);
    if (portMatch != null) {
      return (
        state: portMatch.group(1),
        event: portMatch.group(2),
        entry: portMatch.group(3),
        exit: portMatch.group(4),
      );
    }
    final stdMatch = RegExp(
      r'\bMachineBlueprint\s*<\s*([A-Za-z_]\w*)\s*,\s*([A-Za-z_]\w*)\s*>',
    ).firstMatch(code);
    if (stdMatch != null) {
      return (
        state: stdMatch.group(1),
        event: stdMatch.group(2),
        entry: null,
        exit: null,
      );
    }
    return (state: null, event: null, entry: null, exit: null);
  }

  Set<String> _extractUndefinedSymbols(String errorLog) {
    final symbols = <String>{};
    final patterns = [
      // CFE / DDC messages
      RegExp(r"Undefined name '([A-Za-z_]\w*)'"),
      RegExp(r"'([A-Za-z_]\w*)' isn't a type\."),
      RegExp(r"Type '([A-Za-z_]\w*)' not found"),
      RegExp(r"Getter not found: '([A-Za-z_]\w*)'"),
      RegExp(r"Method not found: '([A-Za-z_]\w*)'"),
      RegExp(r"Couldn't find constructor '([A-Za-z_]\w*)'"),
      // Dart Analyzer / LSP messages
      RegExp(r"Undefined class '([A-Za-z_]\w*)'"),
      RegExp(r"The name '([A-Za-z_]\w*)' isn't a type"),
      RegExp(r"The function '([A-Za-z_]\w*)' isn't defined"),
      RegExp(r"The getter '([A-Za-z_]\w*)' isn't defined"),
      RegExp(r"The method '([A-Za-z_]\w*)' isn't defined"),
      RegExp(r"Non-type '([A-Za-z_]\w*)'"),
    ];
    for (final pattern in patterns) {
      for (final m in pattern.allMatches(errorLog)) {
        symbols.add(m.group(1)!);
      }
    }
    return symbols;
  }

  Map<String, Set<String>> _extractMissingMemberMap(String errorLog) {
    final result = <String, Set<String>>{};
    final patterns = [
      RegExp(r"Member not found: '([A-Za-z_]\w*)\.([A-Za-z_]\w*)'"),
      RegExp(
        r"The getter '([A-Za-z_]\w*)' isn't defined for the type '([A-Za-z_]\w*)'",
      ),
      RegExp(r"There's no constant named '([A-Za-z_]\w*)' in '([A-Za-z_]\w*)'"),
    ];
    for (var idx = 0; idx < patterns.length; idx++) {
      for (final m in patterns[idx].allMatches(errorLog)) {
        final enumName = idx == 0 ? m.group(1)! : m.group(2)!;
        final memberName = idx == 0 ? m.group(2)! : m.group(1)!;
        (result[enumName] ??= <String>{}).add(memberName);
      }
    }
    return result;
  }

  Set<String> _findPrefixedMembers(String code, String prefix) {
    final stripped = _stripStringsAndComments(code);
    final result = <String>{};
    final pattern = RegExp('\\b${RegExp.escape(prefix)}\\.([A-Za-z_]\\w*)');
    for (final m in pattern.allMatches(stripped)) {
      final member = m.group(1)!;
      if (member != 'values' && member != 'new') {
        result.add(member);
      }
    }
    return result;
  }

  Set<String> _scanDotShorthandStates(String code) {
    final stripped = _stripStringsAndComments(code);
    final result = <String>{};
    final pattern = RegExp(
      r'\b(?:id|initial|target|owner)\s*:\s*\.([A-Za-z_]\w*)',
    );
    for (final m in pattern.allMatches(stripped)) {
      result.add(m.group(1)!);
    }
    return result;
  }

  Set<String> _scanDotShorthandEvents(String code) {
    final stripped = _stripStringsAndComments(code);
    final result = <String>{};
    // Scan `on: { .ev1: ..., .ev2: ... }` maps (including optional type args).
    for (final match in RegExp(
      r'\bon\s*:\s*(?:const\s+)?(?:<[^>]+>\s*)?\{',
    ).allMatches(stripped)) {
      final openBrace = stripped.indexOf('{', match.start);
      final closeBrace = _findMatchingDelimiter(stripped, openBrace, '{', '}');
      if (closeBrace == -1) continue;
      final block = stripped.substring(openBrace + 1, closeBrace);
      for (final key in _topLevelMapDotKeys(block)) {
        result.add(key);
      }
    }
    // Scan `defer: (const)? { .ev1, .ev2 }` sets and `[ .ev1, .ev2 ]` lists.
    for (final match in RegExp(
      r'\bdefer\s*:\s*(?:const\s+)?(?:<[^>]+>\s*)?([\{\[])',
    ).allMatches(stripped)) {
      final openChar = match.group(1)!;
      final closeChar = openChar == '{' ? '}' : ']';
      final openIdx = stripped.indexOf(openChar, match.start);
      final closeIdx = _findMatchingDelimiter(
        stripped,
        openIdx,
        openChar,
        closeChar,
      );
      if (closeIdx == -1) continue;
      final block = stripped.substring(openIdx + 1, closeIdx);
      for (final m in RegExp(r'\.([A-Za-z_]\w*)').allMatches(block)) {
        result.add(m.group(1)!);
      }
    }
    return result;
  }

  Set<String> _scanDotShorthandPorts(String code, {required bool isExit}) {
    final stripped = _stripStringsAndComments(code);
    final result = <String>{};
    final mapKey = isExit ? 'exitPoints' : 'entryPoints';
    for (final match in RegExp(
      '\\b$mapKey\\s*:\\s*(?:const\\s+)?(?:<[^>]+>\\s*)?([\\{\\[])',
    ).allMatches(stripped)) {
      final openChar = match.group(1)!;
      final closeChar = openChar == '{' ? '}' : ']';
      final openIdx = stripped.indexOf(openChar, match.start);
      final closeIdx = _findMatchingDelimiter(
        stripped,
        openIdx,
        openChar,
        closeChar,
      );
      if (closeIdx == -1) continue;
      final block = stripped.substring(openIdx + 1, closeIdx);
      if (openChar == '{') {
        for (final key in _topLevelMapDotKeys(block)) {
          result.add(key);
        }
      } else {
        for (final m in RegExp(r'\.([A-Za-z_]\w*)').allMatches(block)) {
          result.add(m.group(1)!);
        }
      }
    }
    final argName = isExit ? 'exit' : 'entry';
    for (final m in RegExp(
      '\\b$argName\\s*:\\s*\\.([A-Za-z_]\\w*)',
    ).allMatches(stripped)) {
      result.add(m.group(1)!);
    }
    return result;
  }

  List<String> _topLevelMapDotKeys(String mapBody) {
    final keys = <String>[];
    final tokens = _tokenizeDart(mapBody);
    for (var i = 0; i + 2 < tokens.length; i++) {
      if (tokens[i].depth == 0 &&
          tokens[i].text == '.' &&
          tokens[i + 2].depth == 0 &&
          tokens[i + 2].text == ':') {
        final name = tokens[i + 1].text;
        if (_validDartIdent.hasMatch(name)) {
          keys.add(name);
        }
      }
    }
    return keys;
  }

  bool _isDurationIdentifier(String code, String name) =>
      RegExp('\\bduration\\s*:\\s*${RegExp.escape(name)}\\b').hasMatch(code);

  bool _isNameIdentifier(String code, String name) =>
      RegExp('\\bname\\s*:\\s*${RegExp.escape(name)}\\b').hasMatch(code);

  bool _isInvokedIdentifier(String code, String name) =>
      RegExp('\\b${RegExp.escape(name)}\\s*\\(').hasMatch(code);

  bool _looksLikeTypeName(String name) =>
      name.isNotEmpty && name.codeUnitAt(0) >= 65 && name.codeUnitAt(0) <= 90;
}

// -----------------------------------------------------------------------------
// Lightweight Dart lexical scanner
// -----------------------------------------------------------------------------

final class _DartTok {
  final String text;
  final int start;
  final int end;
  final int depth;

  const _DartTok(this.text, this.start, this.end, this.depth);
}

List<_DartTok> _tokenizeDart(String src) {
  final tokens = <_DartTok>[];
  var i = 0;
  var depth = 0;
  final n = src.length;

  while (i < n) {
    final ch = src[i];
    // Whitespace
    if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') {
      i++;
      continue;
    }
    // Line comment
    if (ch == '/' && i + 1 < n && src[i + 1] == '/') {
      i += 2;
      while (i < n && src[i] != '\n') {
        i++;
      }
      continue;
    }
    // Block comment (supports nesting)
    if (ch == '/' && i + 1 < n && src[i + 1] == '*') {
      i += 2;
      var commentDepth = 1;
      while (i + 1 < n && commentDepth > 0) {
        if (src[i] == '/' && src[i + 1] == '*') {
          commentDepth++;
          i += 2;
        } else if (src[i] == '*' && src[i + 1] == '/') {
          commentDepth--;
          i += 2;
        } else {
          i++;
        }
      }
      continue;
    }
    // Raw string `r'...'` / `r"..."`
    if (ch == 'r' && i + 1 < n && (src[i + 1] == "'" || src[i + 1] == '"')) {
      final start = i;
      i = _skipString(src, i + 1, isRaw: true);
      tokens.add(_DartTok(src.substring(start, i), start, i, depth));
      continue;
    }
    // Normal / triple-quoted string
    if (ch == "'" || ch == '"') {
      final start = i;
      i = _skipString(src, i, isRaw: false);
      tokens.add(_DartTok(src.substring(start, i), start, i, depth));
      continue;
    }
    // Two-char arrow `=>`
    if (ch == '=' && i + 1 < n && src[i + 1] == '>') {
      tokens.add(_DartTok('=>', i, i + 2, depth));
      i += 2;
      continue;
    }
    // Delimiters
    if (ch == '(' || ch == '{' || ch == '[') {
      tokens.add(_DartTok(ch, i, i + 1, depth));
      depth++;
      i++;
      continue;
    }
    if (ch == ')' || ch == '}' || ch == ']') {
      if (depth > 0) depth--;
      tokens.add(_DartTok(ch, i, i + 1, depth));
      i++;
      continue;
    }
    // Identifier
    if (_isIdentStart(ch)) {
      final start = i++;
      while (i < n && _isIdentPart(src[i])) {
        i++;
      }
      tokens.add(_DartTok(src.substring(start, i), start, i, depth));
      continue;
    }
    // Single-character punctuation/operator
    tokens.add(_DartTok(ch, i, i + 1, depth));
    i++;
  }
  return tokens;
}

int _skipString(String src, int quoteStart, {required bool isRaw}) {
  final n = src.length;
  final q = src[quoteStart];
  final isTriple =
      quoteStart + 2 < n &&
      src[quoteStart + 1] == q &&
      src[quoteStart + 2] == q;
  var i = quoteStart + (isTriple ? 3 : 1);
  while (i < n) {
    if (!isRaw && src[i] == r'\') {
      i += 2;
      continue;
    }
    if (isTriple) {
      if (i + 2 < n && src[i] == q && src[i + 1] == q && src[i + 2] == q) {
        return i + 3;
      }
      i++;
    } else {
      if (src[i] == q) return i + 1;
      i++;
    }
  }
  return n;
}

int _findMatchingDelimiter(String src, int openIdx, String open, String close) {
  final n = src.length;
  if (openIdx < 0 || openIdx >= n || src[openIdx] != open) return -1;
  var depth = 0;
  var i = openIdx;
  while (i < n) {
    final ch = src[i];
    if (ch == '/' && i + 1 < n && src[i + 1] == '/') {
      i += 2;
      while (i < n && src[i] != '\n') {
        i++;
      }
      continue;
    }
    if (ch == '/' && i + 1 < n && src[i + 1] == '*') {
      i += 2;
      while (i + 1 < n && !(src[i] == '*' && src[i + 1] == '/')) {
        i++;
      }
      i += 2;
      continue;
    }
    if (ch == 'r' && i + 1 < n && (src[i + 1] == "'" || src[i + 1] == '"')) {
      i = _skipString(src, i + 1, isRaw: true);
      continue;
    }
    if (ch == "'" || ch == '"') {
      i = _skipString(src, i, isRaw: false);
      continue;
    }
    if (ch == open) {
      depth++;
    } else if (ch == close) {
      depth--;
      if (depth == 0) return i;
    }
    i++;
  }
  return -1;
}

int _findTopLevelArrow(String expr) {
  final tokens = _tokenizeDart(expr);
  for (final tok in tokens) {
    if (tok.depth == 0 && tok.text == '=>') return tok.start;
  }
  return -1;
}

String _stripComments(String src) {
  final out = StringBuffer();
  var i = 0;
  final n = src.length;
  while (i < n) {
    final ch = src[i];
    if (ch == 'r' && i + 1 < n && (src[i + 1] == "'" || src[i + 1] == '"')) {
      final end = _skipString(src, i + 1, isRaw: true);
      out.write(src.substring(i, end));
      i = end;
      continue;
    }
    if (ch == "'" || ch == '"') {
      final end = _skipString(src, i, isRaw: false);
      out.write(src.substring(i, end));
      i = end;
      continue;
    }
    if (ch == '/' && i + 1 < n && src[i + 1] == '/') {
      i += 2;
      while (i < n && src[i] != '\n') {
        i++;
      }
      continue;
    }
    if (ch == '/' && i + 1 < n && src[i + 1] == '*') {
      i += 2;
      while (i + 1 < n && !(src[i] == '*' && src[i + 1] == '/')) {
        i++;
      }
      i += 2;
      out.write(' ');
      continue;
    }
    out.write(ch);
    i++;
  }
  return '$out';
}

String _stripStringsAndComments(String src) {
  final out = StringBuffer();
  var i = 0;
  final n = src.length;
  while (i < n) {
    final ch = src[i];
    if (ch == 'r' && i + 1 < n && (src[i + 1] == "'" || src[i + 1] == '"')) {
      i = _skipString(src, i + 1, isRaw: true);
      out.write('""');
      continue;
    }
    if (ch == "'" || ch == '"') {
      i = _skipString(src, i, isRaw: false);
      out.write('""');
      continue;
    }
    if (ch == '/' && i + 1 < n && src[i + 1] == '/') {
      i += 2;
      while (i < n && src[i] != '\n') {
        i++;
      }
      continue;
    }
    if (ch == '/' && i + 1 < n && src[i + 1] == '*') {
      i += 2;
      while (i + 1 < n && !(src[i] == '*' && src[i + 1] == '/')) {
        i++;
      }
      i += 2;
      out.write(' ');
      continue;
    }
    out.write(ch);
    i++;
  }
  return '$out';
}

String _dartSingleQuoted(String value) {
  final escaped = value
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll(r'$', r'\$')
      .replaceAll('\n', r'\n')
      .replaceAll('\r', r'\r');
  return "'$escaped'";
}

bool _isIdentStart(String ch) {
  final c = ch.codeUnitAt(0);
  return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36;
}

bool _isIdentPart(String ch) {
  final c = ch.codeUnitAt(0);
  return _isIdentStart(ch) || (c >= 48 && c <= 57);
}

final _validDartIdent = RegExp(r'^[A-Za-z_$][A-Za-z0-9_$]*$');

final _wrapperReceiverPrefix = RegExp(
  r'(?:(?:hooks|customHooks|_hooks|context|ctx|this)\.)+',
);

const _stateBuilderCallees = {
  'composite',
  'CompositeBlueprint',
  'PortCompositeBlueprint',
  'parallel',
  'ParallelBlueprint',
  'PortParallelBlueprint',
};

const _webSafeDartLibs = {
  'dart:async',
  'dart:collection',
  'dart:convert',
  'dart:core',
  'dart:math',
  'dart:typed_data',
};

const _builtInTypes = {
  'String',
  'int',
  'double',
  'num',
  'bool',
  'Object',
  'Enum',
  'Duration',
  'List',
  'Map',
  'Set',
  'Iterable',
  'Future',
  'Stream',
  'Function',
  'void',
  'dynamic',
  'Never',
  'Null',
  'MachineBlueprint',
  'PortMachineBlueprint',
  'BasicBlueprint',
  'PortBasicBlueprint',
  'TransitionKind',
  'HistoryType',
  'CancellationToken',
};

const _dartKeywords = {
  'assert',
  'break',
  'case',
  'catch',
  'class',
  'const',
  'continue',
  'default',
  'do',
  'else',
  'enum',
  'extends',
  'false',
  'final',
  'finally',
  'for',
  'if',
  'in',
  'is',
  'new',
  'null',
  'rethrow',
  'return',
  'super',
  'switch',
  'this',
  'throw',
  'true',
  'try',
  'var',
  'void',
  'while',
  'with',
};
