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

/// Non-null variadic no-op callable used to stub nullable callback references
/// (e.g. `if (_onAuthTimeout case final onAuthTimeout?)`) so conditional
/// blueprint branches evaluate instead of silently dropping out.
dynamic hsmNoop([
  dynamic a0,
  dynamic a1,
  dynamic a2,
  dynamic a3,
  dynamic a4,
  dynamic a5,
]) => null;

/// Non-null permissive callable/object stub used for nullable pattern matches
/// where the bound variable may be called or have members accessed.
final class HsmStubValue {
  const HsmStubValue();

  dynamic call([
    dynamic a0,
    dynamic a1,
    dynamic a2,
    dynamic a3,
    dynamic a4,
    dynamic a5,
  ]) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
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

  /// Names of user-declared `enum` declarations preserved in
  /// [baseUserLibrarySource].
  final Set<String> declaredEnums;

  /// Callback labels extracted during preprocessing (for diagnostics/telemetry).
  final List<String> extractedLabels;

  /// Non-blocking warnings produced during preprocessing (for example,
  /// placeholder states synthesized for missing child/root builder methods).
  final List<String> warnings;

  /// Missing child/root blueprint builder helper names replaced with
  /// placeholder composite states.
  final List<String> missingBuilders;

  /// Synthesized placeholder builder declarations keyed by helper name,
  /// preserved across Pass-2 and Pass-3 reactive stubbing.
  final Map<String, String> placeholderBuilderDecls;

  /// Creates a [PreparedDartImport].
  const PreparedDartImport({
    required this.userLibrarySource,
    required this.baseUserLibrarySource,
    required this.initialStubsSource,
    required this.proactiveEnums,
    required this.blueprintTypeArgs,
    required this.declaredTypes,
    this.declaredEnums = const {},
    required this.extractedLabels,
    this.warnings = const [],
    this.missingBuilders = const [],
    this.placeholderBuilderDecls = const {},
  });

  /// Returns a complete single-library `lib/__user_blueprint.dart` source
  /// containing [baseUserLibrarySource] plus same-library [stubsSource].
  String withSameLibraryStubs(String stubsSource) {
    final trimmed = stubsSource.trim();
    if (trimmed.isEmpty) return baseUserLibrarySource;
    return '${baseUserLibrarySource.trimRight()}\n\n$trimmed\n';
  }
}

/// Pure-Dart preprocessor that transforms pasted Dart blueprint files or
/// snippets into an extractable single-library source for `package:dartpad`.
///
/// Handles complex production files by stripping unsupported imports, slicing
/// `(Port)?MachineBlueprint` declarations and blueprint-subtree helper methods
/// out of enclosing host classes, preserving user-declared enums (merging
/// missing dot-shorthand constants cleanly), eliding callback bodies while
/// retaining expression labels, and synthesizing same-library stubs for
/// missing enums, `Duration`/scalar constants, iterables, and referenced types.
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
    final slicedBody = _sliceAndBuildResolvableBody(
      bodyWithoutImports,
      extractedLabels,
    );
    final bpTypeArgs = _extractBlueprintTypeArgs(slicedBody);
    final declaredTypesBeforeMerge = _findDeclaredTypes(slicedBody);
    final declaredCallables = _findDeclaredCallablesAndVars(slicedBody);
    final missingBuilderSpecs = _discoverMissingBlueprintBuilders(
      slicedBody,
      declaredOrKnown: {
        ...declaredCallables,
        ...declaredTypesBeforeMerge,
        ..._builtInTypes,
      },
      blueprintTypeArgs: bpTypeArgs,
    );
    final extraPlaceholderStates = <String>{
      if (bpTypeArgs.state != null && bpTypeArgs.state != 'String')
        for (final spec in missingBuilderSpecs) spec.stateId,
    };

    final mergedBody = _mergeMissingBlueprintEnumValues(
      slicedBody,
      blueprintTypeArgs: bpTypeArgs,
      extraStates: extraPlaceholderStates,
    );
    final declaredTypes = _findDeclaredTypes(mergedBody);
    final declaredEnums = _findDeclaredEnums(mergedBody);

    final baseBuf = StringBuffer()
      ..writeln(
        '// ignore_for_file: unused_import, unused_element, '
        'unused_element_parameter, unused_local_variable, unused_field, '
        'invalid_null_aware_operator, dead_null_aware_expression, '
        'unnecessary_null_comparison, unnecessary_null_checks, '
        'unnecessary_cast',
      )
      ..writeln(
        "import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';",
      );
    for (final imp in keptImports) {
      baseBuf.writeln(imp);
    }
    baseBuf
      ..writeln("import '__hsm_harness.dart';")
      ..writeln()
      ..writeln(mergedBody);
    final baseUserSource = '$baseBuf';

    // Proactively synthesize undeclared `<S>`, `<E>`, `<Ent>`, `<Ext>` enums
    // and placeholder composite builders directly inside the SAME library
    // (`lib/__user_blueprint.dart`) so library-private types and helpers
    // resolve cleanly on Pass 1 without cross-library privacy failures.
    final proactiveEnums = _collectUndeclaredBlueprintEnums(
      source: baseUserSource,
      blueprintTypeArgs: bpTypeArgs,
      declaredTypes: declaredTypes,
      extraStates: extraPlaceholderStates,
    );
    final placeholderBuilderDecls = <String, String>{
      for (final spec in missingBuilderSpecs) spec.name: spec.declaration,
    };
    final missingBuilderNames = [
      for (final spec in missingBuilderSpecs) spec.name,
    ];
    final warnings = missingBuilderNames.isEmpty
        ? const <String>[]
        : <String>[
            'Imported with placeholder states for missing helpers: '
                '${missingBuilderNames.join(', ')}. '
                'Include their definitions to expand internal details.',
          ];
    final initialStubs = _formatSameLibraryStubs(
      enums: proactiveEnums,
      constDecls: const {},
      classDecls: const {},
      builderDecls: placeholderBuilderDecls,
      headerComment:
          '// Auto-synthesized same-library enum & placeholder stubs.',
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
      declaredEnums: declaredEnums,
      extractedLabels: List.unmodifiable(extractedLabels),
      warnings: List.unmodifiable(warnings),
      missingBuilders: List.unmodifiable(missingBuilderNames),
      placeholderBuilderDecls: Map.unmodifiable(placeholderBuilderDecls),
    );
  }

  /// Synthesizes same-library stub declarations (enums, permissive stub
  /// classes, `Duration`/scalar/iterable constants, and functions) for Pass 2
  /// based on Pass-1 analyzer [errorLog] and [prepared].
  ///
  /// The returned snippet is meant to be appended to
  /// [PreparedDartImport.baseUserLibrarySource] via
  /// [PreparedDartImport.withSameLibraryStubs] so library-private identifiers
  /// remain visible in the exact same library as the user's blueprint.
  ///
  /// Returns `null` if no new actionable missing enums, enum values, stub
  /// classes, or symbols could be inferred beyond
  /// [PreparedDartImport.proactiveEnums] (and [previousStubs] if provided).
  String? synthesizePass2Stubs({
    required PreparedDartImport prepared,
    required String errorLog,
    String? previousStubs,
  }) {
    final source = prepared.baseUserLibrarySource;
    final strippedSource = _stripStringsAndComments(source);
    final missingNames = _extractUndefinedSymbols(errorLog);
    final missingMemberMap = _extractMissingMemberMap(errorLog);
    final expectedTypeHints = _extractExpectedTypeHints(errorLog);
    final nullableBindings = _findNullableBindings(strippedSource);
    final boolFlags = _collectCollectionIfBoolFlags(strippedSource);

    final enumCandidates = <String, Set<String>>{
      for (final MapEntry(:key, :value) in prepared.proactiveEnums.entries)
        key: {...value},
    };
    final builderDecls = <String, String>{...prepared.placeholderBuilderDecls};
    final classStubs = <String, String>{};
    final constDecls = <String, String>{};

    // Preserve any stubs already synthesized in an earlier reactive pass so
    // Pass 3 accumulates cleanly on top of Pass 2.
    final prevStubsText = previousStubs ?? '';
    final prevDeclared = _findDeclaredTypes(prevStubsText);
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
          missingMemberMap.containsKey(typeName) ||
          errorLog.contains("'$typeName'") ||
          errorLog.contains(typeName)) {
        final existing = enumCandidates[typeName];
        final values = <String>{
          ...?existing,
          ..._findPrefixedMembers(source, typeName),
          ...?missingMemberMap[typeName],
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

    // 2. Classify remaining missing type / prefix names into either enums
    //    (when used in HSM enum-bound positions such as `entry:` / `exit:`
    //    ports or state/event slots) or permissive stub classes (for config
    //    holders like `_RetryPolicy`, models like `AuthSession`, etc.).
    var durationStubCounter = 0;
    String nextDurationLiteral() {
      durationStubCounter++;
      return 'Duration(seconds: $durationStubCounter)';
    }

    final allCandidateTypes = <String>{
      ...missingNames,
      ...missingMemberMap.keys,
      ...prevDeclared,
    };
    for (final name in allCandidateTypes) {
      if (prepared.declaredTypes.contains(name) ||
          enumCandidates.containsKey(name) ||
          builderDecls.containsKey(name) ||
          _builtInTypes.contains(name)) {
        continue;
      }
      final prefixed = _findPrefixedMembers(source, name);
      final missingMembers = missingMemberMap[name] ?? const <String>{};
      final allMembers = <String>{...prefixed, ...missingMembers};

      if (_isEnumContextPrefix(source, name) &&
          allMembers.isNotEmpty &&
          !_hasClassOnlyUsage(source, name, allMembers)) {
        enumCandidates[name] = allMembers;
        if (!prevDeclared.contains(name)) addedActionableStub = true;
        continue;
      }

      // A non-type identifier referenced in a nullable check (`_cfg case final c?`)
      // or comparison (`_authTimeout > Duration.zero`) should be stubbed as a
      // value/getter in step 4 rather than a class.
      final isNullableValue =
          !_looksLikeTypeName(name) && nullableBindings.containsKey(name);
      final isDurationValue =
          !_looksLikeTypeName(name) &&
          _isDurationIdentifier(strippedSource, name);
      if (isNullableValue || isDurationValue) {
        continue;
      }

      if (_looksLikeTypeName(name) || allMembers.isNotEmpty) {
        final stubClass = _buildPermissiveStubClass(
          source: source,
          className: name,
          members: allMembers,
          errorLog: errorLog,
          nextDurationLiteral: nextDurationLiteral,
        );
        classStubs[name] = stubClass;
        if (!prevStubsText.contains(stubClass.trim())) {
          addedActionableStub = true;
        }
      }
    }

    // 3. Honor explicit missing enum members on synthesized enums (missing
    //    members on user-declared enums are handled by [mergeEnumMembersInSource]).
    for (final MapEntry(:key, :value) in missingMemberMap.entries) {
      if (!prepared.declaredTypes.contains(key) &&
          enumCandidates.containsKey(key)) {
        final target = enumCandidates[key]!;
        final before = target.length;
        target.addAll(value);
        if (target.length > before) {
          addedActionableStub = true;
        }
      }
    }

    // 4. Remaining undefined non-type identifiers (constants, duration refs,
    //    nullable callbacks, collection-if bool flags, iterables, or helper
    //    functions referenced in blueprint topology).
    final nonTypeNames = <String>{
      ...missingNames,
      ..._extractStubbedValueNames(prevStubsText),
    };
    for (final name in nonTypeNames) {
      if (enumCandidates.containsKey(name) ||
          classStubs.containsKey(name) ||
          builderDecls.containsKey(name) ||
          prepared.declaredTypes.contains(name) ||
          _builtInTypes.contains(name)) {
        continue;
      }
      final decl = _buildValueOrFunctionStub(
        strippedSource: strippedSource,
        name: name,
        expectedType: expectedTypeHints[name],
        nullableUse: nullableBindings[name],
        boolFlag: boolFlags[name],
        nextDurationLiteral: nextDurationLiteral,
      );
      if (decl != null) {
        constDecls[name] = decl;
        if (!prevStubsText.contains(decl)) {
          addedActionableStub = true;
        }
      }
    }

    if (!addedActionableStub) {
      return null;
    }

    return _formatSameLibraryStubs(
      enums: enumCandidates,
      constDecls: constDecls,
      classDecls: classStubs,
      builderDecls: builderDecls,
      headerComment:
          '// Auto-synthesized same-library stubs from analyzer diagnostics.',
    );
  }

  /// Merges any missing constant names reported in [errorLog] into
  /// user-declared simple `enum` declarations within [source].
  ///
  /// Returns `(updatedSource, changed)`.
  (String, bool) mergeMissingDeclaredEnumMembers({
    required String source,
    required Set<String> declaredEnums,
    required String errorLog,
  }) {
    if (declaredEnums.isEmpty) return (source, false);
    final missingMap = _extractMissingMemberMap(errorLog);
    var updated = source;
    var changed = false;
    for (final MapEntry(:key, :value) in missingMap.entries) {
      if (!declaredEnums.contains(key) || value.isEmpty) continue;
      final (next, didMerge) = _mergeConstantsIntoEnum(updated, key, value);
      if (didMerge) {
        updated = next;
        changed = true;
      }
    }
    return (updated, changed);
  }

  /// Derives a clean lowerCamelCase state enum identifier from an unresolved
  /// helper name such as `_buildIdleState` (`idle`) or
  /// `_buildRegistrationRegion` (`registration`).
  String derivePlaceholderStateId(String helperName) {
    final trimmed = helperName.replaceFirst(RegExp(r'^_+'), '');
    if (trimmed.isEmpty) return 'placeholder';

    var candidate = trimmed;
    final prefixMatch = RegExp(
      r'^(?:build|create|make|get)(?=[A-Z])',
    ).firstMatch(candidate);
    if (prefixMatch != null) {
      candidate = candidate.substring(prefixMatch.end);
    }

    final suffixMatch = RegExp(
      r'(?:State|Region|Subtree|Blueprint|Node)$',
    ).firstMatch(candidate);
    if (suffixMatch != null) {
      candidate = candidate.substring(0, suffixMatch.start);
    }

    var result = _toLowerCamelCase(candidate.isEmpty ? trimmed : candidate);
    if (result.isEmpty || !_validDartIdent.hasMatch(result)) {
      result = _toLowerCamelCase(trimmed);
    }
    if (result.isEmpty || !_validDartIdent.hasMatch(result)) {
      return 'placeholder';
    }
    if (_dartKeywords.contains(result)) {
      return '${result}State';
    }
    return result;
  }

  /// Extracts helper names that were stubbed as `=> null` or `= null` in
  /// [stubsSource] so runtime null errors can name likely missing builders.
  List<String> extractNullStubbedHelperNames(String? stubsSource) {
    if (stubsSource == null || stubsSource.trim().isEmpty) return const [];
    final names = <String>[];
    for (final m in RegExp(
      r'^(?:const\s+)?dynamic\s+([A-Za-z_]\w*)\s*(?:\([^)]*\)\s*=>\s*null|=\s*null)\s*;',
      multiLine: true,
    ).allMatches(stubsSource)) {
      names.add(m.group(1)!);
    }
    return names;
  }

  /// Translates raw DDC/Dart VM null-subtype `TypeError`s involving HSM
  /// blueprint classes into an actionable user-facing message, or returns
  /// `null` if [rawError] does not match a known missing-builder pattern.
  String? formatSandboxRuntimeError(
    String rawError, {
    List<String> stubbedHelpers = const [],
  }) {
    final bpMatch = RegExp(
      r"type 'Null' is not a subtype of type '((?:Port)?(?:Basic|Composite|Parallel|Choice|Junction|Fork|Join|Final|Terminate|Transition|BorderTransition|DefaultTransition|Completion|DefaultCompletion|After|HistoryDefault|ForkTransition|Machine)Blueprint)\b",
    ).firstMatch(rawError);
    if (bpMatch != null) {
      final bpType = bpMatch.group(1)!;
      final kind = bpType.endsWith('MachineBlueprint')
          ? 'a MachineBlueprint'
          : (bpType.contains('Transition') ||
                bpType.contains('After') ||
                bpType.contains('Completion') ||
                bpType.contains('HistoryDefault'))
          ? 'a transition blueprint'
          : 'a state blueprint';
      if (stubbedHelpers.isNotEmpty) {
        return 'Missing helper definition: expected $kind ($bpType), but '
            'unresolved helper(s) returned null (${stubbedHelpers.join(', ')}). '
            'Include their definitions in the pasted Dart snippet.';
      }
      return 'Missing helper definition: expected $kind ($bpType), but an '
          'expression evaluated to null at runtime. Include the definitions '
          'of any referenced state or transition builder methods/getters in '
          'the pasted Dart snippet.';
    }

    if (RegExp(
      r"type 'Null' is not a subtype of type 'Duration'",
    ).hasMatch(rawError)) {
      return 'Missing Duration definition: an `after:` timer evaluated to null '
          'at runtime. Include the timeout Duration field/constant definition '
          'in the pasted Dart snippet.';
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Blueprint slicing & host-class extraction
  // ---------------------------------------------------------------------------

  String _sliceAndBuildResolvableBody(
    String code,
    List<String> extractedLabels,
  ) {
    final trimmed = code.trim();

    // Case 1: Bare `MachineBlueprint` / `PortMachineBlueprint` expression.
    if (RegExp(
      r'^(?:const\s+)?(?:Port)?MachineBlueprint\b',
    ).hasMatch(trimmed)) {
      final expr = trimmed.endsWith(';')
          ? trimmed.substring(0, trimmed.length - 1).trim()
          : trimmed;
      final rewritten = _rewriteCallbacks(
        _stripThisAndSuperReceivers(expr),
        extractedLabels,
      );
      return '''
MachineBlueprint<dynamic, dynamic> hsmResolveUserBlueprint() => $rewritten;
''';
    }

    final decls = _parseTopLevelDeclarations(trimmed);

    // Check if the blueprint lives inside a host `class` / `mixin` / `extension`
    // while no top-level blueprint factory/variable exists.
    final hasTopLevelBlueprint = decls.any(
      (d) =>
          d.kind == _TopDeclKind.callableOrVar &&
          d.name != 'main' &&
          _containsBlueprintCtor(d.text),
    );
    final hostClass = hasTopLevelBlueprint
        ? null
        : _findEnclosingBlueprintClass(decls);

    if (hostClass != null) {
      final sliced = _extractFromHostClass(
        hostClass: hostClass,
        allDecls: decls,
        extractedLabels: extractedLabels,
      );
      if (sliced != null) return sliced;
    }

    // Top-level blueprint or blueprint inside `main()`: drop unreferenced
    // unrelated classes that have unresolved external supertypes so pasting a
    // file with both a top-level blueprint and a Flutter widget/service class
    // still compiles cleanly.
    final cleanedDecls = _filterTopLevelDeclarations(decls);
    final rewritten = _rewriteCallbacks(cleanedDecls, extractedLabels);
    return _buildResolvableTopLevelBody(rewritten);
  }

  _TopDecl? _findEnclosingBlueprintClass(List<_TopDecl> decls) {
    for (final d in decls) {
      if (d.kind == _TopDeclKind.classLike &&
          d.bodyOpen != null &&
          d.bodyClose != null &&
          _containsBlueprintCtor(d.text)) {
        return d;
      }
    }
    return null;
  }

  String? _extractFromHostClass({
    required _TopDecl hostClass,
    required List<_TopDecl> allDecls,
    required List<String> extractedLabels,
  }) {
    final classBody = hostClass.text.substring(
      hostClass.bodyOpen! - hostClass.start + 1,
      hostClass.bodyClose! - hostClass.start,
    );
    final members = _parseClassMembers(classBody, className: hostClass.name);
    if (members.isEmpty) return null;

    // Prefer non-constructor blueprint field/getter/method; fall back to
    // constructor if the blueprint is constructed inline in the constructor.
    _ClassMember? rootMember;
    for (final m in members) {
      if (!m.isConstructor && _containsBlueprintCtor(m.text)) {
        rootMember = m;
        break;
      }
    }
    rootMember ??= members.cast<_ClassMember?>().firstWhere(
      (m) => m != null && _containsBlueprintCtor(m.text),
      orElse: () => null,
    );
    if (rootMember == null) return null;

    final hoistedOrder = <String>[];
    final hoistedNames = <String>{};
    final membersByName = <String, _ClassMember>{
      for (final m in members)
        if (!m.isConstructor && m.name != null) m.name!: m,
    };
    final typedefFunctions = _extractTypedefFunctions(allDecls);

    final rootSnippet = _buildHostRootBlueprintSnippet(
      rootMember,
      extractedLabels,
      hostClassName: hostClass.name,
    );
    if (rootSnippet == null) return null;
    if (rootMember.name != null) {
      hoistedNames.add(rootMember.name!);
    }

    // Transitively hoist referenced host-class helper methods, getters, and
    // fields (rewriting `this.`/`super.`/`HostClass.` and eliding callbacks on
    // each hoisted helper before scanning its identifiers so callback-only
    // helpers stay excluded).
    final workQueue = <String>[rootSnippet];
    final usageContextBuf = StringBuffer(rootSnippet);
    while (workQueue.isNotEmpty) {
      final chunk = workQueue.removeAt(0);
      for (final ident in _collectReferencedIdentifiers(chunk)) {
        if (hoistedNames.contains(ident)) continue;
        final member = membersByName[ident];
        if (member == null) continue;
        hoistedNames.add(ident);
        final hoisted = _hoistClassMember(
          member,
          extractedLabels,
          hostClassName: hostClass.name,
          usageContext: '$usageContextBuf',
          typedefFunctions: typedefFunctions,
        );
        if (hoisted != null) {
          hoistedOrder.add(hoisted);
          workQueue.add(hoisted);
          usageContextBuf
            ..writeln()
            ..writeln(hoisted);
        }
      }
    }

    // Collect top-level declarations from the rest of the file:
    // - Always keep all user-declared `enum`s and `typedef`s.
    // - Keep other top-level constants, functions, and helper classes that are
    //   referenced transitively by the hoisted code (or enums).
    final extractedSeed = '$rootSnippet\n${hoistedOrder.join('\n')}';
    final keptTopDecls = _selectTopLevelDeclsForExtracted(
      allDecls: allDecls,
      excludeDecl: hostClass,
      extractedSeed: extractedSeed,
      extractedLabels: extractedLabels,
    );

    final out = StringBuffer();
    for (final decl in keptTopDecls) {
      out
        ..writeln(decl)
        ..writeln();
    }
    for (final helper in hoistedOrder) {
      out
        ..writeln(helper)
        ..writeln();
    }
    out.writeln(rootSnippet);
    return '$out'.trim();
  }

  String? _buildHostRootBlueprintSnippet(
    _ClassMember rootMember,
    List<String> extractedLabels, {
    String? hostClassName,
  }) {
    final cleanedMember = _stripMemberModifiers(rootMember.text);
    final noThis = _stripThisAndSuperReceivers(
      cleanedMember,
      hostClassName: hostClassName,
    );

    // 1. Field with initializer (`late final _blueprint = MachineBlueprint<...>(...);`)
    if (rootMember.isField && rootMember.hasInitializer) {
      final eqIdx = _findTopLevelEquals(noThis);
      if (eqIdx != -1) {
        var initExpr = noThis.substring(eqIdx + 1).trim();
        if (initExpr.endsWith(';')) {
          initExpr = initExpr.substring(0, initExpr.length - 1).trim();
        }
        final rewritten = _rewriteCallbacks(initExpr, extractedLabels);
        return 'MachineBlueprint<dynamic, dynamic> hsmResolveUserBlueprint() =>\n'
            '    $rewritten;';
      }
    }

    // 2. Getter (`MachineBlueprint<...> get blueprint => ...;` or `{ ... }`)
    if (rootMember.isGetter) {
      final getMatch = RegExp(r'\bget\s+[A-Za-z_]\w*\s*').firstMatch(noThis);
      if (getMatch != null) {
        final bodyPart = noThis.substring(getMatch.end).trim();
        final rewritten = _rewriteCallbacks(bodyPart, extractedLabels);
        return 'MachineBlueprint<dynamic, dynamic> hsmResolveUserBlueprint() '
            '$rewritten';
      }
    }

    // 3. Method returning `(Port)?MachineBlueprint` (zero-arg, optional-arg,
    //    or parameterized — synthesize default values for required params).
    if (rootMember.isMethod &&
        rootMember.name != null &&
        RegExp(r'^(?:Port)?MachineBlueprint\b').hasMatch(noThis.trimLeft())) {
      final openParen = noThis.indexOf('(');
      final closeParen = openParen == -1
          ? -1
          : _findMatchingDelimiter(noThis, openParen, '(', ')');
      if (closeParen != -1) {
        final params = noThis.substring(openParen + 1, closeParen).trim();
        final callArgs = _buildDefaultCallArgsForParams(params);
        if (callArgs != null) {
          final rewritten = _rewriteCallbacks(noThis, extractedLabels);
          return '$rewritten\n\n'
              'MachineBlueprint<dynamic, dynamic> hsmResolveUserBlueprint() => '
              '${rootMember.name}($callArgs);';
        }
      }
    }

    // 4. Blueprint constructed inside a constructor or `void _init()` method:
    //    hoist the constructor expression directly.
    final expr = _extractBlueprintConstructorCall(noThis);
    if (expr == null) return null;
    final rewritten = _rewriteCallbacks(expr, extractedLabels);
    return 'MachineBlueprint<dynamic, dynamic> hsmResolveUserBlueprint() =>\n'
        '    $rewritten;';
  }

  String? _buildDefaultCallArgsForParams(String params) {
    if (params.isEmpty || params.startsWith('[')) return '';
    final args = <String>[];
    final tokens = _tokenizeDart(params);
    var i = 0;
    while (i < tokens.length) {
      final t = tokens[i];
      if (t.depth == 0 && t.text == '[') break;
      if (t.depth == 0 && t.text == '{') {
        final closeBrace = _findMatchingDelimiter(params, t.start, '{', '}');
        if (closeBrace == -1) return null;
        final namedBody = params.substring(t.start + 1, closeBrace);
        for (final part in _splitTopLevelCommas(namedBody)) {
          final trimmed = part.trim();
          if (!trimmed.startsWith('required ')) continue;
          final withoutReq = trimmed.substring('required '.length).trim();
          final eqIdx = _findTopLevelEquals(withoutReq);
          final decl =
              (eqIdx == -1 ? withoutReq : withoutReq.substring(0, eqIdx))
                  .trim();
          final (typeText, name) = _splitParamTypeAndName(decl);
          if (name == null) return null;
          args.add('$name: ${_defaultValueForType(typeText)}');
        }
        break;
      }
      final segStart = t.start;
      while (i < tokens.length &&
          !(tokens[i].depth == 0 &&
              (tokens[i].text == ',' ||
                  tokens[i].text == '{' ||
                  tokens[i].text == '['))) {
        i++;
      }
      final segEnd = i < tokens.length ? tokens[i].start : params.length;
      final decl = params.substring(segStart, segEnd).trim();
      if (decl.isNotEmpty) {
        final (typeText, _) = _splitParamTypeAndName(decl);
        args.add(_defaultValueForType(typeText));
      }
      if (i < tokens.length && tokens[i].text == ',') i++;
    }
    return args.join(', ');
  }

  List<String> _splitTopLevelCommas(String text) {
    final parts = <String>[];
    final tokens = _tokenizeDart(text);
    var start = 0;
    for (final t in tokens) {
      if (t.depth == 0 && t.text == ',') {
        parts.add(text.substring(start, t.start));
        start = t.end;
      }
    }
    if (start < text.length) {
      parts.add(text.substring(start));
    }
    return parts;
  }

  (String?, String?) _splitParamTypeAndName(String decl) {
    final cleaned = _stripLeadingAnnotations(decl)
        .replaceFirst(RegExp(r'^covariant\s+'), '')
        .replaceFirst(RegExp(r'^final\s+'), '')
        .trim();
    final tokens = _tokenizeDart(cleaned);
    if (tokens.isEmpty) return (null, null);
    final name = _validDartIdent.hasMatch(tokens.last.text)
        ? tokens.last.text
        : null;
    if (tokens.length == 1) return (null, name);
    final typeText = cleaned
        .substring(0, tokens[tokens.length - 1].start)
        .trim();
    return (typeText.isEmpty ? null : typeText, name);
  }

  String? _hoistClassMember(
    _ClassMember member,
    List<String> extractedLabels, {
    String? hostClassName,
    String usageContext = '',
    Map<String, String> typedefFunctions = const {},
  }) {
    if (member.isField && !member.hasInitializer) {
      final name = member.name;
      if (name == null) return null;
      final typeText = member.typeText?.trim();
      final defaultExpr = _defaultValueForType(
        typeText,
        fieldName: name,
        usageContext: usageContext,
        typedefFunctions: typedefFunctions,
      );
      if (typeText != null && typeText.isNotEmpty) {
        return 'final $typeText $name = $defaultExpr;';
      }
      return 'final dynamic $name = $defaultExpr;';
    }
    final cleaned = _stripMemberModifiers(member.text);
    final noThis = _stripThisAndSuperReceivers(
      cleaned,
      hostClassName: hostClassName,
    );
    return _rewriteCallbacks(noThis, extractedLabels);
  }

  String _defaultValueForType(
    String? typeText, {
    String? fieldName,
    String usageContext = '',
    Map<String, String> typedefFunctions = const {},
  }) {
    if (typeText == null || typeText.isEmpty) {
      return 'null';
    }
    final trimmed = typeText.trim();
    final isNullable = trimmed.endsWith('?');
    final nonNull = isNullable
        ? trimmed.substring(0, trimmed.length - 1).trim()
        : trimmed;
    final resolved = typedefFunctions[nonNull] ?? nonNull;

    final strippedCtx = usageContext.isEmpty
        ? ''
        : _stripStringsAndComments(usageContext);
    final boolFlags = strippedCtx.isEmpty
        ? const <String, _BoolFlagPolarity>{}
        : _collectCollectionIfBoolFlags(strippedCtx);
    final nullableBindings = strippedCtx.isEmpty
        ? const <String, _NullableUse>{}
        : _findNullableBindings(strippedCtx);
    final isNonNullChecked =
        fieldName != null && nullableBindings.containsKey(fieldName);

    // Function types (nullable or non-nullable) get a matching non-null dummy
    // closure so `if (_onAuthTimeout case final fn?)` evaluates to true.
    if (resolved == 'Function' || _looksLikeFunctionType(resolved)) {
      return _dummyClosureForFunctionType(resolved);
    }

    final base = resolved.split('<').first.trim();
    if (base == 'Duration') {
      return 'const Duration(seconds: 1)';
    }
    if (base == 'bool') {
      if (fieldName != null) {
        if (boolFlags[fieldName] case final flag?) {
          return flag.defaultValue ? 'true' : 'false';
        }
        if (isNonNullChecked) return 'true';
      }
      return isNullable ? 'true' : 'false';
    }

    if (isNullable) {
      if (isNonNullChecked) {
        if (base == 'String') return "'$fieldName'";
        if (base == 'int') return '1';
        if (base == 'double' || base == 'num') return '1.0';
        if (base == 'List' || base == 'Iterable') return 'const <Never>[]';
        if (base == 'Set') return 'const <Never>{}';
        if (base == 'Map') return 'const <Never, Never>{}';
        if (base == 'Object' || base == 'dynamic') {
          return 'const HsmStubValue()';
        }
        if (_looksLikeTypeName(base)) return '$nonNull()';
      }
      return 'null';
    }

    switch (base) {
      case 'int':
        return '0';
      case 'double' || 'num':
        return '0.0';
      case 'String':
        return "''";
      case 'List' || 'Iterable':
        return 'const <Never>[]';
      case 'Set':
        return 'const <Never>{}';
      case 'Map':
        return 'const <Never, Never>{}';
      case 'dynamic' || 'Object' || 'void':
        return isNonNullChecked ? 'const HsmStubValue()' : 'null';
      default:
        if (_looksLikeTypeName(base)) {
          return '$nonNull()';
        }
        return 'null';
    }
  }

  List<String> _selectTopLevelDeclsForExtracted({
    required List<_TopDecl> allDecls,
    required _TopDecl excludeDecl,
    required String extractedSeed,
    required List<String> extractedLabels,
  }) {
    final keptIndices = <int>{};
    final byName = <String, int>{};

    for (var i = 0; i < allDecls.length; i++) {
      final d = allDecls[i];
      if (identical(d, excludeDecl)) continue;
      if (d.name == 'main') continue;
      if (d.name != null) byName[d.name!] = i;
      if (d.kind == _TopDeclKind.enumDecl ||
          d.kind == _TopDeclKind.typedefDecl) {
        keptIndices.add(i);
      }
    }

    // Transitively include any referenced top-level helper functions, vars,
    // constants, or classes declared in the same pasted file.
    final queue = <String>[
      extractedSeed,
      for (final idx in keptIndices) allDecls[idx].text,
    ];
    while (queue.isNotEmpty) {
      final chunk = queue.removeAt(0);
      for (final ident in _collectReferencedIdentifiers(chunk)) {
        final idx = byName[ident];
        if (idx == null || !keptIndices.add(idx)) continue;
        queue.add(allDecls[idx].text);
      }
    }

    final sortedIndices = keptIndices.toList()..sort();
    return [
      for (final idx in sortedIndices)
        allDecls[idx].kind == _TopDeclKind.callableOrVar
            ? _rewriteCallbacks(allDecls[idx].text, extractedLabels)
            : allDecls[idx].text,
    ];
  }

  String _filterTopLevelDeclarations(List<_TopDecl> decls) {
    if (decls.isEmpty) return '';
    final declaredNames = {
      for (final d in decls)
        if (d.name != null) d.name!,
    };
    final nonClassText = StringBuffer();
    for (final d in decls) {
      if (d.kind != _TopDeclKind.classLike && d.name != 'main') {
        nonClassText.writeln(d.text);
      }
    }
    final referenced = _collectReferencedIdentifiers('$nonClassText');

    final kept = <String>[];
    for (final d in decls) {
      if (d.kind == _TopDeclKind.classLike) {
        final isReferenced = d.name != null && referenced.contains(d.name);
        final hasUnknownSuper = _hasUndeclaredSupertype(d.text, declaredNames);
        if (!isReferenced && hasUnknownSuper) {
          continue;
        }
      }
      kept.add(d.text);
    }
    return kept.join('\n\n');
  }

  bool _hasUndeclaredSupertype(String classDecl, Set<String> declaredNames) {
    final headerEnd = classDecl.indexOf('{');
    final header = headerEnd == -1
        ? classDecl
        : classDecl.substring(0, headerEnd);
    final superMatch = RegExp(
      r'\b(?:extends|with|implements)\s+([A-Za-z_]\w*)',
    ).allMatches(header);
    for (final m in superMatch) {
      final sup = m.group(1)!;
      if (!declaredNames.contains(sup) && !_builtInTypes.contains(sup)) {
        return true;
      }
    }
    return false;
  }

  String _buildResolvableTopLevelBody(String code) {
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

    // Case 4: Blueprint constructed inside `main()` (e.g. `example/export_yaml.dart`).
    final expr = _extractBlueprintConstructorCall(trimmed);
    if (expr != null) {
      final withoutMain = _removeMainFunction(trimmed);
      return '''
$withoutMain

MachineBlueprint<dynamic, dynamic> hsmResolveUserBlueprint() => $expr;
''';
    }

    // Fallback: emit code as-is so the Dart analyzer surfaces exact errors.
    return '''
$trimmed

MachineBlueprint<dynamic, dynamic> hsmResolveUserBlueprint() =>
    throw StateError('No MachineBlueprint declaration found.');
''';
  }

  // ---------------------------------------------------------------------------
  // User-declared enum merging
  // ---------------------------------------------------------------------------

  String _mergeMissingBlueprintEnumValues(
    String code, {
    required ({String? state, String? event, String? entry, String? exit})
    blueprintTypeArgs,
    Set<String> extraStates = const {},
  }) {
    final declaredEnums = _findDeclaredEnums(code);
    if (declaredEnums.isEmpty) return code;

    var updated = code;

    void mergeFor(String? enumName, Set<String> Function() scan) {
      if (enumName == null || !declaredEnums.contains(enumName)) return;
      final needed = <String>{
        ..._findPrefixedMembers(updated, enumName),
        ...scan(),
      };
      if (needed.isEmpty) return;
      final (next, _) = _mergeConstantsIntoEnum(updated, enumName, needed);
      updated = next;
    }

    mergeFor(
      blueprintTypeArgs.state,
      () => {..._scanDotShorthandStates(updated), ...extraStates},
    );
    mergeFor(blueprintTypeArgs.event, () => _scanDotShorthandEvents(updated));
    mergeFor(
      blueprintTypeArgs.entry,
      () => _scanDotShorthandPorts(updated, isExit: false),
    );
    mergeFor(
      blueprintTypeArgs.exit,
      () => _scanDotShorthandPorts(updated, isExit: true),
    );
    return updated;
  }

  (String, bool) _mergeConstantsIntoEnum(
    String source,
    String enumName,
    Set<String> neededMembers,
  ) {
    final match = RegExp(
      '\\benum\\s+${RegExp.escape(enumName)}\\b[^{]*\\{',
    ).firstMatch(source);
    if (match == null) return (source, false);
    final openBrace = match.end - 1;
    final closeBrace = _findMatchingDelimiter(source, openBrace, '{', '}');
    if (closeBrace == -1) return (source, false);

    final body = source.substring(openBrace + 1, closeBrace);
    final tokens = _tokenizeDart(body);

    // Find the end of the enum constant list (first depth-0 `;`, or end of body).
    var semiOffset = body.length;
    for (final tok in tokens) {
      if (tok.depth == 0 && tok.text == ';') {
        semiOffset = tok.start;
        break;
      }
    }
    final constantsSection = body.substring(0, semiOffset);
    final constTokens = _tokenizeDart(constantsSection);

    // Enhanced enums with required constructor arguments (constants followed by
    // `(...)`) cannot safely accept bare appended identifiers without args.
    for (var i = 0; i + 1 < constTokens.length; i++) {
      if (constTokens[i].depth == 0 &&
          _validDartIdent.hasMatch(constTokens[i].text) &&
          constTokens[i + 1].text == '(') {
        return (source, false);
      }
    }

    final existing = <String>{};
    for (var i = 0; i < constTokens.length; i++) {
      final tok = constTokens[i];
      if (tok.depth != 0) continue;
      if (i > 0 && constTokens[i - 1].text == '@') continue;
      if (_validDartIdent.hasMatch(tok.text) &&
          !_dartKeywords.contains(tok.text)) {
        existing.add(tok.text);
      }
    }

    final missing = [
      for (final m in neededMembers)
        if (_validDartIdent.hasMatch(m) &&
            !_dartKeywords.contains(m) &&
            !existing.contains(m))
          m,
    ];
    if (missing.isEmpty) return (source, false);

    final trimmedConst = constantsSection.trimRight();
    final needsComma = trimmedConst.isNotEmpty && !trimmedConst.endsWith(',');
    final insertion = '${needsComma ? ', ' : ' '}${missing.join(', ')}';
    final insertAt = openBrace + 1 + trimmedConst.length;
    final next =
        '${source.substring(0, insertAt)}$insertion${source.substring(insertAt)}';
    return (next, true);
  }

  // ---------------------------------------------------------------------------
  // Contextual stub builders (enums, classes, Duration/scalar/iterable values)
  // ---------------------------------------------------------------------------

  bool _isEnumContextPrefix(String source, String name) {
    final stripped = _stripStringsAndComments(source);
    final esc = RegExp.escape(name);
    if (RegExp(
      '\\b(?:id|initial|target|owner|entry|exit)\\s*:\\s*$esc\\.[A-Za-z_]\\w*',
    ).hasMatch(stripped)) {
      return true;
    }
    if (RegExp(
      '\\b(?:on|entryPoints|exitPoints)\\s*:\\s*(?:const\\s+)?(?:<[^>]+>\\s*)?\\{[^}]*\\b$esc\\.[A-Za-z_]\\w*\\s*:',
    ).hasMatch(stripped)) {
      return true;
    }
    if (RegExp(
      '\\bdefer\\s*:\\s*(?:const\\s+)?(?:<[^>]+>\\s*)?[\\{\\[][^\\}\\]]*\\b$esc\\.[A-Za-z_]\\w*',
    ).hasMatch(stripped)) {
      return true;
    }
    return false;
  }

  bool _hasClassOnlyUsage(String source, String name, Set<String> members) {
    final stripped = _stripStringsAndComments(source);
    final esc = RegExp.escape(name);
    // Direct constructor call `Name(...)` or `const Name(...)`
    if (RegExp('\\b$esc\\s*(?:<[^>]+>\\s*)?\\(').hasMatch(stripped)) {
      return true;
    }
    // Used in `extends` / `with` / `implements`
    if (RegExp(
      '\\b(?:extends|with|implements)\\s+$esc\\b',
    ).hasMatch(stripped)) {
      return true;
    }
    // Any static member used in `duration:` or `name:` or called as a method
    for (final m in members) {
      final mEsc = RegExp.escape(m);
      if (RegExp(
        '\\b(?:duration|name)\\s*:\\s*$esc\\.$mEsc\\b',
      ).hasMatch(stripped)) {
        return true;
      }
      if (RegExp('\\b$esc\\.$mEsc\\s*\\(').hasMatch(stripped)) {
        return true;
      }
    }
    return false;
  }

  String _buildPermissiveStubClass({
    required String source,
    required String className,
    required Set<String> members,
    required String errorLog,
    required String Function() nextDurationLiteral,
  }) {
    final stripped = _stripStringsAndComments(source);
    final esc = RegExp.escape(className);

    // Detect max generic type parameter arity (`Foo<A, B>`).
    var maxTypeArgs = 0;
    for (final m in RegExp('\\b$esc\\s*<([^;{}()]+)>').allMatches(stripped)) {
      final arity = _countTopLevelCommas(m.group(1)!) + 1;
      if (arity > maxTypeArgs) maxTypeArgs = arity;
    }
    final typeParams = maxTypeArgs == 0
        ? ''
        : '<${[for (var i = 0; i < maxTypeArgs; i++) 'T$i'].join(', ')}>';

    // Inspect default constructor call sites `ClassName(...)` for named args.
    final defaultCtor = _inspectConstructorCalls(stripped, className, null);
    final usedAsMixin = RegExp(
      '\\bwith\\s+[^{;]*\\b$esc\\b',
    ).hasMatch(stripped);

    // Partition observed `ClassName.member` usages into named constructors vs
    // static fields/methods.
    final namedCtors = <String, _CtorCallShape>{};
    final staticFields = <String>[];
    final staticMethods = <String>[];

    for (final member in members) {
      if (!_validDartIdent.hasMatch(member) || _dartKeywords.contains(member)) {
        continue;
      }
      final mEsc = RegExp.escape(member);
      final isConstNamedCtor = RegExp(
        '\\b(?:const|new)\\s+$esc(?:<[^>]+>)?\\.$mEsc\\s*\\(',
      ).hasMatch(stripped);
      final isCtorError =
          errorLog.contains("constructor '$className.$member'") ||
          errorLog.contains("constructor named '$member'");
      final isInvoked = RegExp('\\b$esc\\.$mEsc\\s*\\(').hasMatch(stripped);

      if (isConstNamedCtor || isCtorError) {
        namedCtors[member] = _inspectConstructorCalls(
          stripped,
          className,
          member,
        );
      } else if (isInvoked) {
        final callShape = _inspectConstructorCalls(stripped, className, member);
        final returnsIterable = RegExp(
          '(?:\\.\\.\\.|\\bin\\s+)$esc\\.$mEsc\\s*\\(',
        ).hasMatch(stripped);
        final params = _formatParamList(callShape, defaultOptionalCount: 4);
        if (returnsIterable) {
          staticMethods.add(
            '  static List<Never> $member($params) => const <Never>[];',
          );
        } else {
          staticMethods.add('  static dynamic $member($params) => null;');
        }
      } else if (_isDurationExpression(stripped, '$className.$member')) {
        staticFields.add(
          '  static const Duration $member = ${nextDurationLiteral()};',
        );
      } else if (RegExp('\\bname\\s*:\\s*$esc\\.$mEsc\\b').hasMatch(stripped)) {
        staticFields.add("  static const String $member = '$member';");
      } else if (RegExp(
        '(?:\\.\\.\\.|\\bin\\s+)$esc\\.$mEsc\\b',
      ).hasMatch(stripped)) {
        staticFields.add('  static const List<Never> $member = <Never>[];');
      } else {
        staticFields.add('  static const $className $member = $className();');
      }
    }

    final buf = StringBuffer();
    if (usedAsMixin &&
        defaultCtor.namedParams.isEmpty &&
        defaultCtor.maxPositional == 0 &&
        namedCtors.isEmpty) {
      buf
        ..writeln('mixin class $className$typeParams {')
        ..writeln('  const $className();');
    } else {
      buf.writeln('class $className$typeParams {');
      final ctorParams = _formatParamList(defaultCtor, defaultOptionalCount: 6);
      buf.writeln('  const $className($ctorParams);');
      for (final MapEntry(key: ctorName, value: shape) in namedCtors.entries) {
        final params = _formatParamList(shape, defaultOptionalCount: 6);
        buf.writeln('  const $className.$ctorName($params);');
      }
    }
    for (final field in staticFields) {
      buf.writeln(field);
    }
    for (final method in staticMethods) {
      buf.writeln(method);
    }
    if (!members.contains('call')) {
      buf.writeln(
        '  dynamic call([dynamic _, dynamic _, dynamic _, dynamic _, dynamic _, dynamic _]) => null;',
      );
    }
    buf
      ..writeln('  @override')
      ..writeln('  dynamic noSuchMethod(Invocation invocation) => null;')
      ..writeln('}');
    return '$buf'.trimRight();
  }

  String? _buildValueOrFunctionStub({
    required String strippedSource,
    required String name,
    required String? expectedType,
    required _NullableUse? nullableUse,
    required _BoolFlagPolarity? boolFlag,
    required String Function() nextDurationLiteral,
  }) {
    if (!_validDartIdent.hasMatch(name) || _dartKeywords.contains(name)) {
      return null;
    }

    // 1. Nullable pattern match (`if (_cb case final cb?)`) or explicit null
    //    check (`_cb != null`): never stub as `null`, or conditional blueprint
    //    branches silently disappear at runtime.
    if (nullableUse != null) {
      final aliases = <String>[name, ...nullableUse.boundVars];
      final isDur =
          expectedType == 'Duration' ||
          aliases.any((a) => _isDurationIdentifier(strippedSource, a));
      if (isDur) {
        return 'Duration? get $name => const ${nextDurationLiteral()};';
      }
      final isStr =
          expectedType == 'String' ||
          aliases.any((a) => _isNameIdentifier(strippedSource, a));
      if (isStr) {
        return "String? get $name => '$name';";
      }
      final isBool = expectedType == 'bool' || boolFlag != null;
      if (isBool) {
        final val = boolFlag?.defaultValue ?? true;
        return 'bool? get $name => $val;';
      }
      final hasPropAccess = aliases.any(
        (a) => _hasPropertyAccess(strippedSource, a),
      );
      if (hasPropAccess) {
        return 'dynamic get $name => const HsmStubValue();';
      }
      return 'dynamic Function([dynamic, dynamic, dynamic, dynamic, dynamic, dynamic])? '
          'get $name => hsmNoop;';
    }

    // 2. Positive Duration constant (`duration: _authTimeout` or
    //    `_authTimeout > Duration.zero`).
    if (_isDurationIdentifier(strippedSource, name) ||
        expectedType == 'Duration') {
      return 'const Duration $name = ${nextDurationLiteral()};';
    }
    if (_isNameIdentifier(strippedSource, name) || expectedType == 'String') {
      return "const String $name = '$name';";
    }

    // 3. Invoked function helper.
    if (_isInvokedIdentifier(strippedSource, name)) {
      final callShape = _inspectFunctionCalls(strippedSource, name);
      final params = _formatParamList(callShape, defaultOptionalCount: 4);
      final expectsIterable =
          _isIterableContext(strippedSource, name) ||
          (expectedType != null &&
              (expectedType.startsWith('Iterable') ||
                  expectedType.startsWith('List')));
      if (expectsIterable) {
        return 'List<Never> $name($params) => const <Never>[];';
      }
      if (expectedType == 'Duration') {
        return 'Duration $name($params) => const ${nextDurationLiteral()};';
      }
      if (expectedType == 'String') {
        return "String $name($params) => '$name';";
      }
      if (boolFlag != null || expectedType == 'bool') {
        final val = boolFlag?.defaultValue ?? true;
        return 'bool $name($params) => $val;';
      }
      if (expectedType == 'int') {
        return 'int $name($params) => 0;';
      }
      return 'dynamic $name($params) => null;';
    }

    // 4. Collection-`if` boolean flags default to `true` (or `false` when only
    //    appearing negated as `!flag`) so optional branches are preserved.
    if (boolFlag != null) {
      return 'const bool $name = ${boolFlag.defaultValue};';
    }

    if (_isIterableContext(strippedSource, name) ||
        (expectedType != null &&
            (expectedType.startsWith('Iterable') ||
                expectedType.startsWith('List')))) {
      return 'const List<Never> $name = <Never>[];';
    }
    if (expectedType != null && expectedType.startsWith('Set')) {
      return 'const Set<Never> $name = <Never>{};';
    }
    if (expectedType != null && expectedType.startsWith('Map')) {
      return 'const Map<Never, Never> $name = <Never, Never>{};';
    }
    if (expectedType == 'int') {
      return 'const int $name = 0;';
    }
    if (expectedType == 'double' || expectedType == 'num') {
      return 'const double $name = 0.0;';
    }
    if (expectedType == 'bool') {
      return 'const bool $name = true;';
    }
    return 'const dynamic $name = null;';
  }

  _CtorCallShape _inspectConstructorCalls(
    String strippedSource,
    String className,
    String? namedCtor,
  ) {
    final esc = RegExp.escape(className);
    final pattern = namedCtor == null
        ? RegExp('\\b$esc\\s*(?:<[^>]+>\\s*)?\\(')
        : RegExp(
            '\\b$esc\\s*(?:<[^>]+>\\s*)?\\.${RegExp.escape(namedCtor)}\\s*\\(',
          );
    return _collectCallShapes(strippedSource, pattern);
  }

  _CtorCallShape _inspectFunctionCalls(String strippedSource, String fnName) {
    final pattern = RegExp('(?<!\\.)\\b${RegExp.escape(fnName)}\\s*\\(');
    return _collectCallShapes(strippedSource, pattern);
  }

  _CtorCallShape _collectCallShapes(String strippedSource, RegExp pattern) {
    var maxPositional = 0;
    final namedParams = <String>{};
    for (final m in pattern.allMatches(strippedSource)) {
      final openParen = m.end - 1;
      final closeParen = _findMatchingDelimiter(
        strippedSource,
        openParen,
        '(',
        ')',
      );
      if (closeParen == -1) continue;
      final argsText = strippedSource
          .substring(openParen + 1, closeParen)
          .trim();
      if (argsText.isEmpty) continue;
      final tokens = _tokenizeDart(argsText);
      var posCount = 0;
      var i = 0;
      while (i < tokens.length) {
        final segStart = i;
        while (i < tokens.length &&
            !(tokens[i].depth == 0 && tokens[i].text == ',')) {
          i++;
        }
        if (segStart < i) {
          if (segStart + 1 < i &&
              tokens[segStart].depth == 0 &&
              tokens[segStart + 1].depth == 0 &&
              tokens[segStart + 1].text == ':' &&
              _validDartIdent.hasMatch(tokens[segStart].text)) {
            namedParams.add(tokens[segStart].text);
          } else {
            posCount++;
          }
        }
        i++; // skip comma
      }
      if (posCount > maxPositional) maxPositional = posCount;
    }
    return _CtorCallShape(
      maxPositional: maxPositional,
      namedParams: namedParams,
    );
  }

  String _formatParamList(
    _CtorCallShape shape, {
    required int defaultOptionalCount,
  }) {
    if (shape.namedParams.isEmpty) {
      final count = shape.maxPositional > defaultOptionalCount
          ? shape.maxPositional
          : defaultOptionalCount;
      final params = [for (var i = 0; i < count; i++) 'dynamic _'];
      return '[${params.join(', ')}]';
    }
    final parts = <String>[
      for (var i = 0; i < shape.maxPositional; i++) 'dynamic _',
      '{${[for (final n in shape.namedParams) 'dynamic $n'].join(', ')}}',
    ];
    return parts.join(', ');
  }

  int _countTopLevelCommas(String text) {
    var count = 0;
    var angle = 0;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (ch == '<') angle++;
      if (ch == '>' && angle > 0) angle--;
      if (ch == ',' && angle == 0) count++;
    }
    return count;
  }

  Map<String, String> _extractExpectedTypeHints(String errorLog) {
    final hints = <String, String>{};
    // Match patterns like:
    //   The argument type 'Null' can't be assigned to the parameter type 'Duration'
    // paired with identifier context when available.
    final pattern = RegExp(
      r"The argument type '[^']+' can't be assigned to the parameter type '([^']+)'",
    );
    for (final m in pattern.allMatches(errorLog)) {
      final expected = m.group(1)!;
      hints['__last_expected__'] = expected;
    }
    return hints;
  }

  Set<String> _extractStubbedValueNames(String prevStubsText) {
    if (prevStubsText.isEmpty) return const {};
    final names = <String>{};
    for (final m in RegExp(
      r'^(?:const\s+)?(?:Duration\??|String\??|int\??|double\??|bool\??|dynamic|List<Never>|Set<Never>|Map<Never,\s*Never>)\s+(?:get\s+)?([A-Za-z_]\w*)\b',
      multiLine: true,
    ).allMatches(prevStubsText)) {
      names.add(m.group(1)!);
    }
    for (final m in RegExp(
      r'^dynamic\s+Function\([^)]*\)\??\s+get\s+([A-Za-z_]\w*)\b',
      multiLine: true,
    ).allMatches(prevStubsText)) {
      names.add(m.group(1)!);
    }
    return names;
  }

  Map<String, Set<String>> _collectUndeclaredBlueprintEnums({
    required String source,
    required ({String? state, String? event, String? entry, String? exit})
    blueprintTypeArgs,
    required Set<String> declaredTypes,
    Set<String> extraStates = const {},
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
      () => {..._scanDotShorthandStates(source), ...extraStates},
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
    required Map<String, String> classDecls,
    Map<String, String> builderDecls = const {},
    required String headerComment,
  }) {
    if (enums.isEmpty &&
        constDecls.isEmpty &&
        classDecls.isEmpty &&
        builderDecls.isEmpty) {
      return '';
    }
    final buf = StringBuffer()..writeln(headerComment);
    for (final MapEntry(:key, :value) in enums.entries) {
      final validMembers = [
        for (final m in value)
          if (_validDartIdent.hasMatch(m) && !_dartKeywords.contains(m)) m,
      ];
      if (validMembers.isEmpty) validMembers.add('value');
      buf.writeln('enum $key { ${validMembers.join(', ')} }');
    }
    for (final decl in classDecls.values) {
      buf.writeln(decl);
    }
    for (final decl in builderDecls.values) {
      buf.writeln(decl);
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

  String _stripThisAndSuperReceivers(String code, {String? hostClassName}) {
    final prefixPattern = hostClassName == null
        ? _thisOrSuperPrefix
        : RegExp('(?:this|super|${RegExp.escape(hostClassName)})\\.');
    final buf = StringBuffer();
    var i = 0;
    final n = code.length;
    while (i < n) {
      final ch = code[i];
      if (ch == '/' && i + 1 < n && code[i + 1] == '/') {
        final start = i;
        i += 2;
        while (i < n && code[i] != '\n') {
          i++;
        }
        buf.write(code.substring(start, i));
        continue;
      }
      if (ch == '/' && i + 1 < n && code[i + 1] == '*') {
        final start = i;
        i += 2;
        while (i + 1 < n && !(code[i] == '*' && code[i + 1] == '/')) {
          i++;
        }
        i = i + 2 <= n ? i + 2 : n;
        buf.write(code.substring(start, i));
        continue;
      }
      if (ch == 'r' &&
          i + 1 < n &&
          (code[i + 1] == "'" || code[i + 1] == '"')) {
        final end = _skipString(code, i + 1, isRaw: true);
        buf.write(code.substring(i, end));
        i = end;
        continue;
      }
      if (ch == "'" || ch == '"') {
        final end = _skipString(code, i, isRaw: false);
        buf.write(code.substring(i, end));
        i = end;
        continue;
      }
      final prevOk =
          i == 0 || (code[i - 1] != '.' && !_isIdentPart(code[i - 1]));
      if (prevOk) {
        final match = prefixPattern.matchAsPrefix(code, i);
        if (match != null && match.end < n && _isIdentStart(code[match.end])) {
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
  // Directives & top-level / class-member declaration scanning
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

  List<_TopDecl> _parseTopLevelDeclarations(String code) {
    final tokens = _tokenizeDart(code);
    final decls = <_TopDecl>[];
    var i = 0;

    while (i < tokens.length) {
      if (tokens[i].depth != 0) {
        i++;
        continue;
      }
      final declStartOffset = tokens[i].start;
      final k = _skipAnnotations(tokens, i);
      if (k >= tokens.length) break;

      // Consume leading declaration modifiers (`abstract`, `base`, `final`,
      // `interface`, `sealed`, `mixin`, `external`, `late`, `const`, `covariant`).
      var keywordIdx = k;
      while (keywordIdx < tokens.length &&
          tokens[keywordIdx].depth == 0 &&
          _classModifierWords.contains(tokens[keywordIdx].text)) {
        // `mixin` followed by an identifier (not `class`) IS the `mixin` decl.
        if (tokens[keywordIdx].text == 'mixin' &&
            keywordIdx + 1 < tokens.length &&
            tokens[keywordIdx + 1].text != 'class') {
          break;
        }
        // `final` / `const` not followed by `class` / `mixin` starts a var/const.
        if ((tokens[keywordIdx].text == 'final' ||
                tokens[keywordIdx].text == 'const') &&
            (keywordIdx + 1 >= tokens.length ||
                !_classKeywordAfterFinal.contains(
                  tokens[keywordIdx + 1].text,
                ))) {
          break;
        }
        keywordIdx++;
      }

      if (keywordIdx >= tokens.length) break;
      final kw = tokens[keywordIdx].text;

      if (kw == 'enum' || kw == 'class' || kw == 'mixin' || kw == 'extension') {
        final kind = kw == 'enum'
            ? _TopDeclKind.enumDecl
            : _TopDeclKind.classLike;
        String? name;
        var scan = keywordIdx + 1;
        if (kw == 'extension' &&
            scan < tokens.length &&
            tokens[scan].text == 'type') {
          scan++;
          if (scan < tokens.length && tokens[scan].text == 'const') scan++;
        }
        if (scan < tokens.length &&
            _validDartIdent.hasMatch(tokens[scan].text) &&
            tokens[scan].text != 'on') {
          name = tokens[scan].text;
        }

        // Advance to `{ ... }` or `;` (for `class Foo = A with B;`).
        var j = keywordIdx + 1;
        int? bodyOpen;
        int? bodyClose;
        while (j < tokens.length) {
          if (tokens[j].depth == 0 && tokens[j].text == ';') {
            final endOffset = tokens[j].end;
            decls.add(
              _TopDecl(
                kind: kind,
                name: name,
                start: declStartOffset,
                end: endOffset,
                text: code.substring(declStartOffset, endOffset).trim(),
              ),
            );
            i = j + 1;
            break;
          }
          if (tokens[j].depth == 0 && tokens[j].text == '{') {
            bodyOpen = tokens[j].start;
            bodyClose = _findMatchingDelimiter(code, bodyOpen, '{', '}');
            final endOffset = bodyClose == -1 ? code.length : bodyClose + 1;
            decls.add(
              _TopDecl(
                kind: kind,
                name: name,
                start: declStartOffset,
                end: endOffset,
                text: code.substring(declStartOffset, endOffset).trim(),
                bodyOpen: bodyOpen,
                bodyClose: bodyClose == -1 ? null : bodyClose,
              ),
            );
            i = _tokenIndexAfterOffset(tokens, j, endOffset);
            break;
          }
          j++;
        }
        if (j >= tokens.length) break;
        continue;
      }

      if (kw == 'typedef') {
        final name = keywordIdx + 1 < tokens.length
            ? tokens[keywordIdx + 1].text
            : null;
        var j = keywordIdx + 1;
        while (j < tokens.length &&
            !(tokens[j].depth == 0 && tokens[j].text == ';')) {
          j++;
        }
        final endOffset = j < tokens.length ? tokens[j].end : code.length;
        decls.add(
          _TopDecl(
            kind: _TopDeclKind.typedefDecl,
            name: name,
            start: declStartOffset,
            end: endOffset,
            text: code.substring(declStartOffset, endOffset).trim(),
          ),
        );
        i = j + 1;
        continue;
      }

      // Top-level function, getter, setter, or variable declaration.
      var j = k;
      var sawEqualsOrArrow = false;
      int endOffset = code.length;
      while (j < tokens.length) {
        final t = tokens[j];
        if (t.depth == 0) {
          if (t.text == '=' || t.text == '=>') {
            sawEqualsOrArrow = true;
          } else if (t.text == ';') {
            endOffset = t.end;
            j++;
            break;
          } else if (t.text == '{' && !sawEqualsOrArrow) {
            final closeBrace = _findMatchingDelimiter(code, t.start, '{', '}');
            endOffset = closeBrace == -1 ? code.length : closeBrace + 1;
            j = _tokenIndexAfterOffset(tokens, j, endOffset);
            break;
          }
        }
        j++;
      }
      final declText = code.substring(declStartOffset, endOffset).trim();
      decls.add(
        _TopDecl(
          kind: _TopDeclKind.callableOrVar,
          name: _extractCallableOrVarName(declText),
          start: declStartOffset,
          end: endOffset,
          text: declText,
        ),
      );
      i = j;
    }

    return decls;
  }

  List<_ClassMember> _parseClassMembers(String classBody, {String? className}) {
    final tokens = _tokenizeDart(classBody);
    final members = <_ClassMember>[];
    var i = 0;

    while (i < tokens.length) {
      if (tokens[i].depth != 0) {
        i++;
        continue;
      }
      final startOffset = tokens[i].start;
      final k = _skipAnnotations(tokens, i);
      if (k >= tokens.length) break;

      // Detect constructor (`[const] [factory] ClassName(.named)?(...)`).
      var head = k;
      while (head < tokens.length &&
          tokens[head].depth == 0 &&
          (tokens[head].text == 'const' ||
              tokens[head].text == 'factory' ||
              tokens[head].text == 'external')) {
        head++;
      }
      final isConstructor =
          className != null &&
          head < tokens.length &&
          tokens[head].text == className &&
          head + 1 < tokens.length &&
          (tokens[head + 1].text == '(' ||
              (tokens[head + 1].text == '.' &&
                  head + 3 < tokens.length &&
                  tokens[head + 3].text == '('));

      var j = k;
      var sawEqualsOrArrow = false;
      var sawParen = false;
      var endOffset = classBody.length;
      while (j < tokens.length) {
        final t = tokens[j];
        if (t.depth == 0) {
          if (t.text == '(') {
            sawParen = true;
          } else if (t.text == '=>') {
            sawEqualsOrArrow = true;
          } else if (t.text == '=' && !isConstructor) {
            sawEqualsOrArrow = true;
          } else if (t.text == ';') {
            endOffset = t.end;
            j++;
            break;
          } else if (t.text == '{' && (isConstructor || !sawEqualsOrArrow)) {
            final closeBrace = _findMatchingDelimiter(
              classBody,
              t.start,
              '{',
              '}',
            );
            endOffset = closeBrace == -1 ? classBody.length : closeBrace + 1;
            j = _tokenIndexAfterOffset(tokens, j, endOffset);
            break;
          }
        }
        j++;
      }

      final text = classBody.substring(startOffset, endOffset).trim();
      if (text.isNotEmpty) {
        members.add(
          _classifyClassMember(
            text,
            isConstructor: isConstructor,
            sawParenAtTop: sawParen,
          ),
        );
      }
      i = j;
    }

    return members;
  }

  _ClassMember _classifyClassMember(
    String text, {
    required bool isConstructor,
    required bool sawParenAtTop,
  }) {
    if (isConstructor) {
      return _ClassMember(
        name: null,
        text: text,
        isConstructor: true,
        isField: false,
        isGetter: false,
        isMethod: false,
        hasInitializer: false,
      );
    }

    final noAnn = _stripLeadingAnnotations(text);
    final tokens = _tokenizeDart(noAnn);

    // Check getter / setter (`[static] [Type] get name ...`).
    for (var i = 0; i + 1 < tokens.length; i++) {
      if (tokens[i].depth != 0) continue;
      if (tokens[i].text == '=>' ||
          tokens[i].text == '{' ||
          tokens[i].text == '=') {
        break;
      }
      if (tokens[i].text == 'get' &&
          _validDartIdent.hasMatch(tokens[i + 1].text)) {
        return _ClassMember(
          name: tokens[i + 1].text,
          text: text,
          isConstructor: false,
          isField: false,
          isGetter: true,
          isMethod: false,
          hasInitializer: false,
        );
      }
      if (tokens[i].text == 'set' &&
          _validDartIdent.hasMatch(tokens[i + 1].text)) {
        return _ClassMember(
          name: null,
          text: text,
          isConstructor: false,
          isField: false,
          isGetter: false,
          isMethod: false,
          hasInitializer: false,
        );
      }
    }

    // Declarations with `final` / `const` / `late` / `var` are always fields
    // (never methods, even when their type is a `Function(...)` type).
    var modIdx = 0;
    while (modIdx < tokens.length &&
        tokens[modIdx].depth == 0 &&
        (tokens[modIdx].text == 'static' ||
            tokens[modIdx].text == 'covariant' ||
            tokens[modIdx].text == 'external')) {
      modIdx++;
    }
    final isExplicitField =
        modIdx < tokens.length &&
        tokens[modIdx].depth == 0 &&
        (tokens[modIdx].text == 'final' ||
            tokens[modIdx].text == 'const' ||
            tokens[modIdx].text == 'late' ||
            tokens[modIdx].text == 'var');

    // Check method (`<name>(...)` before any `=` at depth 0, skipping
    // `Function(...)` in return/field type annotations).
    var hasEqBeforeParen = false;
    var parenIdx = -1;
    if (!isExplicitField) {
      for (var i = 0; i < tokens.length; i++) {
        if (tokens[i].depth != 0) continue;
        if (tokens[i].text == '=') {
          hasEqBeforeParen = true;
          break;
        }
        if (tokens[i].text == '(') {
          if (i > 0 && tokens[i - 1].text == 'Function') continue;
          parenIdx = i;
          break;
        }
      }
    }
    if (sawParenAtTop && parenIdx > 0 && !hasEqBeforeParen) {
      var nameIdx = parenIdx - 1;
      if (tokens[nameIdx].text == '>') {
        // Generic method `foo<T>(...)`
        var angle = 0;
        while (nameIdx >= 0) {
          if (tokens[nameIdx].text == '>') angle++;
          if (tokens[nameIdx].text == '<') {
            angle--;
            if (angle == 0) {
              nameIdx--;
              break;
            }
          }
          nameIdx--;
        }
      }
      final name =
          nameIdx >= 0 && _validDartIdent.hasMatch(tokens[nameIdx].text)
          ? tokens[nameIdx].text
          : null;
      return _ClassMember(
        name: name,
        text: text,
        isConstructor: false,
        isField: false,
        isGetter: false,
        isMethod: true,
        hasInitializer: false,
      );
    }

    // Field declaration (`[static] [late] [final|const|var] [Type] name [= init];`).
    final eqIdx = _findTopLevelEquals(noAnn);
    final header =
        (eqIdx == -1
                ? (noAnn.endsWith(';')
                      ? noAnn.substring(0, noAnn.length - 1)
                      : noAnn)
                : noAnn.substring(0, eqIdx))
            .trim();
    final headerTokens = _tokenizeDart(header);
    final name =
        headerTokens.isNotEmpty &&
            _validDartIdent.hasMatch(headerTokens.last.text)
        ? headerTokens.last.text
        : null;
    String? typeText;
    if (headerTokens.length >= 2) {
      var typeStart = 0;
      while (typeStart < headerTokens.length - 1 &&
          _fieldModifierWords.contains(headerTokens[typeStart].text)) {
        typeStart++;
      }
      if (typeStart < headerTokens.length - 1) {
        typeText = header
            .substring(
              headerTokens[typeStart].start,
              headerTokens[headerTokens.length - 2].end,
            )
            .trim();
      }
    }

    return _ClassMember(
      name: name,
      text: text,
      isConstructor: false,
      isField: true,
      isGetter: false,
      isMethod: false,
      hasInitializer: eqIdx != -1,
      typeText: typeText,
    );
  }

  int _skipAnnotations(List<_DartTok> tokens, int start) {
    var i = start;
    while (i < tokens.length && tokens[i].depth == 0 && tokens[i].text == '@') {
      i++;
      while (i < tokens.length &&
          tokens[i].depth == 0 &&
          (_validDartIdent.hasMatch(tokens[i].text) || tokens[i].text == '.')) {
        i++;
      }
      if (i < tokens.length && tokens[i].depth == 0 && tokens[i].text == '(') {
        final targetDepth = tokens[i].depth;
        i++;
        while (i < tokens.length &&
            !(tokens[i].depth == targetDepth && tokens[i].text == ')')) {
          i++;
        }
        if (i < tokens.length) i++;
      }
    }
    return i;
  }

  int _tokenIndexAfterOffset(List<_DartTok> tokens, int startIdx, int offset) {
    var j = startIdx;
    while (j < tokens.length && tokens[j].start < offset) {
      j++;
    }
    return j;
  }

  String _stripLeadingAnnotations(String text) {
    final tokens = _tokenizeDart(text);
    final idx = _skipAnnotations(tokens, 0);
    if (idx >= tokens.length) return text;
    return text.substring(tokens[idx].start).trim();
  }

  String _stripMemberModifiers(String text) {
    var cleaned = _stripLeadingAnnotations(text);
    while (true) {
      final match = RegExp(
        r'^(?:static|late|covariant|external)\s+',
      ).firstMatch(cleaned);
      if (match == null) break;
      cleaned = cleaned.substring(match.end).trimLeft();
    }
    return cleaned;
  }

  int _findTopLevelEquals(String text) {
    final tokens = _tokenizeDart(text);
    for (var i = 0; i < tokens.length; i++) {
      if (tokens[i].depth == 0 && tokens[i].text == '=') {
        return tokens[i].start;
      }
    }
    return -1;
  }

  String? _extractCallableOrVarName(String declText) {
    final noAnn = _stripLeadingAnnotations(declText);
    final tokens = _tokenizeDart(noAnn);
    // Check for `=` at depth 0 before any block/arrow body (handles variables
    // whose type annotation contains `Function(...)`).
    for (var i = 0; i < tokens.length; i++) {
      if (tokens[i].depth != 0) continue;
      if (tokens[i].text == '{' || tokens[i].text == '=>') break;
      if (tokens[i].text == '=' && i > 0) {
        return _validDartIdent.hasMatch(tokens[i - 1].text)
            ? tokens[i - 1].text
            : null;
      }
    }
    for (var i = 0; i < tokens.length; i++) {
      if (tokens[i].depth != 0) continue;
      if (tokens[i].text == 'get' && i + 1 < tokens.length) {
        return tokens[i + 1].text;
      }
      if (tokens[i].text == '(' && i > 0) {
        if (tokens[i - 1].text == 'Function') continue;
        var nameIdx = i - 1;
        if (tokens[nameIdx].text == '>') {
          var angle = 0;
          while (nameIdx >= 0) {
            if (tokens[nameIdx].text == '>') angle++;
            if (tokens[nameIdx].text == '<') {
              angle--;
              if (angle == 0) {
                nameIdx--;
                break;
              }
            }
            nameIdx--;
          }
        }
        return nameIdx >= 0 && _validDartIdent.hasMatch(tokens[nameIdx].text)
            ? tokens[nameIdx].text
            : null;
      }
    }
    return null;
  }

  Set<String> _collectReferencedIdentifiers(String code) {
    final stripped = _stripStringsAndComments(code);
    final tokens = _tokenizeDart(stripped);
    final result = <String>{};
    for (var i = 0; i < tokens.length; i++) {
      final t = tokens[i].text;
      if (!_validDartIdent.hasMatch(t) || _dartKeywords.contains(t)) continue;
      // Skip member names right after `.` (dot-shorthands or property names).
      if (i > 0 && tokens[i - 1].text == '.') continue;
      // Skip named argument labels `foo:`.
      if (i + 1 < tokens.length && tokens[i + 1].text == ':') continue;
      result.add(t);
    }
    return result;
  }

  bool _containsBlueprintCtor(String text) => RegExp(
    r'\b(?:Port)?MachineBlueprint\b',
  ).hasMatch(_stripStringsAndComments(text));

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

  Set<String> _findDeclaredEnums(String code) {
    final result = <String>{};
    for (final m in RegExp(r'\benum\s+([A-Za-z_]\w*)').allMatches(code)) {
      result.add(m.group(1)!);
    }
    return result;
  }

  ({String? state, String? event, String? entry, String? exit})
  _extractBlueprintTypeArgs(String code) {
    final portPattern = RegExp(
      r'\bPortMachineBlueprint\s*<\s*([A-Za-z_]\w*)\s*,\s*([A-Za-z_]\w*)\s*,\s*([A-Za-z_]\w*)\s*,\s*([A-Za-z_]\w*)\s*>',
    );
    for (final m in portPattern.allMatches(code)) {
      final s = m.group(1)!;
      final e = m.group(2)!;
      if (s == 'dynamic' && e == 'dynamic') continue;
      return (state: s, event: e, entry: m.group(3), exit: m.group(4));
    }
    final stdPattern = RegExp(
      r'\bMachineBlueprint\s*<\s*([A-Za-z_]\w*)\s*,\s*([A-Za-z_]\w*)\s*>',
    );
    for (final m in stdPattern.allMatches(code)) {
      final s = m.group(1)!;
      final e = m.group(2)!;
      if (s == 'dynamic' && e == 'dynamic') continue;
      return (state: s, event: e, entry: null, exit: null);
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
      RegExp(r"Creation of non-class '([A-Za-z_]\w*)'"),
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
        r"The getter '([A-Za-z_]\w*)' isn't defined for the (?:type|class) '([A-Za-z_]\w*)'",
      ),
      RegExp(
        r"The method '([A-Za-z_]\w*)' isn't defined for the (?:type|class) '([A-Za-z_]\w*)'",
      ),
      RegExp(r"There's no constant named '([A-Za-z_]\w*)' in '([A-Za-z_]\w*)'"),
      RegExp(
        r"The class '([A-Za-z_]\w*)' doesn't have a constructor named '([A-Za-z_]\w*)'",
      ),
      RegExp(
        r"The static getter '([A-Za-z_]\w*)' isn't defined for the context type '([A-Za-z_]\w*)'",
      ),
    ];
    for (var idx = 0; idx < patterns.length; idx++) {
      for (final m in patterns[idx].allMatches(errorLog)) {
        final typeFirst = idx == 0 || idx == 4;
        final typeName = typeFirst ? m.group(1)! : m.group(2)!;
        final memberName = typeFirst ? m.group(2)! : m.group(1)!;
        (result[typeName] ??= <String>{}).add(memberName);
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
      _isDurationExpression(code, name);

  bool _isDurationExpression(String code, String expr) {
    final esc = RegExp.escape(expr);
    if (RegExp('\\bduration\\s*:\\s*$esc\\b').hasMatch(code)) return true;
    // Comparisons against `Duration.zero`, `Duration(...)`, etc.
    if (RegExp(
      '\\b$esc\\s*(?:>=|<=|>|<|==|!=)\\s*(?:const\\s+)?Duration\\b',
    ).hasMatch(code)) {
      return true;
    }
    if (RegExp(
      '\\bDuration\\b[^;\\n,)}]*\\s*(?:>=|<=|>|<|==|!=)\\s*$esc\\b',
    ).hasMatch(code)) {
      return true;
    }
    // Common Duration properties.
    if (RegExp(
      '\\b$esc\\.(?:inMilliseconds|inSeconds|inMinutes|inMicroseconds|inHours|inDays|isNegative)\\b',
    ).hasMatch(code)) {
      return true;
    }
    return false;
  }

  bool _isNameIdentifier(String code, String name) =>
      RegExp('\\bname\\s*:\\s*${RegExp.escape(name)}\\b').hasMatch(code);

  bool _isInvokedIdentifier(String code, String name) =>
      RegExp('(?<!\\.)\\b${RegExp.escape(name)}\\s*\\(').hasMatch(code);

  bool _isIterableContext(String code, String name) {
    final esc = RegExp.escape(name);
    return RegExp('(?:\\.\\.\\.|\\bin\\s+)$esc\\b').hasMatch(code);
  }

  bool _hasPropertyAccess(String code, String name) {
    final esc = RegExp.escape(name);
    for (final m in RegExp(
      '(?<!\\.)\\b$esc\\.([A-Za-z_]\\w*)',
    ).allMatches(code)) {
      if (m.group(1) != 'call') return true;
    }
    return false;
  }

  bool _looksLikeTypeName(String name) {
    final stripped = name.startsWith('_') ? name.substring(1) : name;
    return stripped.isNotEmpty &&
        stripped.codeUnitAt(0) >= 65 &&
        stripped.codeUnitAt(0) <= 90;
  }

  // ---------------------------------------------------------------------------
  // Missing child/root builder discovery & placeholder synthesis
  // ---------------------------------------------------------------------------

  Set<String> _findDeclaredCallablesAndVars(String code) {
    final result = <String>{};
    for (final decl in _parseTopLevelDeclarations(code)) {
      if (decl.name != null) result.add(decl.name!);
    }
    return result;
  }

  List<_MissingBuilderSpec> _discoverMissingBlueprintBuilders(
    String code, {
    required Set<String> declaredOrKnown,
    required ({String? state, String? event, String? entry, String? exit})
    blueprintTypeArgs,
  }) {
    final stateType = blueprintTypeArgs.state;
    final eventType = blueprintTypeArgs.event;
    if (stateType == null || eventType == null) {
      return const [];
    }

    final stripped = _stripStringsAndComments(code);
    final candidates = <String, bool>{}; // name -> isCall

    void recordCandidate(String name, {required bool isCall}) {
      if (!_validDartIdent.hasMatch(name) ||
          _dartKeywords.contains(name) ||
          declaredOrKnown.contains(name) ||
          _looksLikeTypeName(name)) {
        return;
      }
      candidates[name] = (candidates[name] ?? false) || isCall;
    }

    // 1. Scan `children: [ ... ]` list literals at any nesting depth.
    for (final m in RegExp(
      r'\bchildren\s*:\s*(?:const\s+)?(?:<[^>]+>\s*)?\[',
    ).allMatches(stripped)) {
      final openBracket = m.end - 1;
      final closeBracket = _findMatchingDelimiter(
        stripped,
        openBracket,
        '[',
        ']',
      );
      if (closeBracket == -1) continue;
      final listBody = stripped.substring(openBracket + 1, closeBracket);
      for (final elem in _splitTopLevelCommas(listBody)) {
        _inspectBuilderElement(elem, recordCandidate);
      }
    }

    // 2. Scan `root: <expr>` directly inside `(Port)?MachineBlueprint<...>(...)`.
    for (final m in RegExp(
      r'\b(?:Port)?MachineBlueprint\s*(?:<[^>]+>)?\s*\(',
    ).allMatches(stripped)) {
      final openParen = m.end - 1;
      final closeParen = _findMatchingDelimiter(stripped, openParen, '(', ')');
      if (closeParen == -1) continue;
      final argsBody = stripped.substring(openParen + 1, closeParen);
      for (final arg in _splitTopLevelCommas(argsBody)) {
        final trimmedArg = arg.trim();
        final rootMatch = RegExp(r'^root\s*:\s*').firstMatch(trimmedArg);
        if (rootMatch == null) continue;
        final expr = trimmedArg.substring(rootMatch.end).trim();
        _inspectBuilderElement(expr, recordCandidate);
      }
    }

    if (candidates.isEmpty) return const [];

    // Avoid colliding with state IDs that are already explicitly defined on
    // another state node (`id: .foo` or `id: State.foo`), while intentionally
    // allowing a match with `initial: .idle`!
    final explicitDefinedIds = _scanExplicitlyDefinedStateIds(
      stripped,
      stateType,
    );
    final usedPlaceholderIds = <String>{...explicitDefinedIds};
    final isPort =
        blueprintTypeArgs.entry != null && blueprintTypeArgs.exit != null;
    final bpReturnType = isPort
        ? 'PortBasicBlueprint<$stateType, $eventType, '
              '${blueprintTypeArgs.entry}, ${blueprintTypeArgs.exit}>'
        : 'BasicBlueprint<$stateType, $eventType>';

    final specs = <_MissingBuilderSpec>[];
    for (final MapEntry(key: name, value: isCall) in candidates.entries) {
      final baseId = derivePlaceholderStateId(name);
      var stateId = baseId;
      var suffix = 2;
      while (!usedPlaceholderIds.add(stateId)) {
        stateId = '$baseId$suffix';
        suffix++;
      }

      final stateExpr = stateType == 'String'
          ? _dartSingleQuoted(stateId)
          : '$stateType.$stateId';
      final String decl;
      if (isCall) {
        final callShape = _inspectFunctionCalls(stripped, name);
        final params = _formatParamList(callShape, defaultOptionalCount: 4);
        decl =
            '$bpReturnType $name($params) => '
            '$bpReturnType.composite(id: $stateExpr);';
      } else {
        decl =
            '$bpReturnType get $name => '
            '$bpReturnType.composite(id: $stateExpr);';
      }

      specs.add(
        _MissingBuilderSpec(
          name: name,
          stateId: stateId,
          isCall: isCall,
          declaration: decl,
        ),
      );
    }
    return specs;
  }

  void _inspectBuilderElement(
    String rawElem,
    void Function(String name, {required bool isCall}) record,
  ) {
    final elem = rawElem.trim();
    if (elem.isEmpty) return;

    // Skip spread elements (`..._moreStates()` returns an Iterable, not a
    // single state blueprint) and dot-shorthand constructors (`.composite(...)`).
    if (elem.startsWith('.')) return;

    // Unwrap collection-`if (...) thenElem [else elseElem]`.
    if (RegExp(r'^if\s*\(').hasMatch(elem)) {
      final openParen = elem.indexOf('(');
      final closeParen = _findMatchingDelimiter(elem, openParen, '(', ')');
      if (closeParen == -1) return;
      final rest = elem.substring(closeParen + 1).trim();
      final (thenPart, elsePart) = _splitCollectionIfElse(rest);
      _inspectBuilderElement(thenPart, record);
      if (elsePart != null) _inspectBuilderElement(elsePart, record);
      return;
    }

    // Unwrap collection-`for (...) bodyElem`.
    if (RegExp(r'^for\s*\(').hasMatch(elem)) {
      final openParen = elem.indexOf('(');
      final closeParen = _findMatchingDelimiter(elem, openParen, '(', ')');
      if (closeParen == -1) return;
      _inspectBuilderElement(elem.substring(closeParen + 1), record);
      return;
    }

    // Strip optional leading `const` / `new`.
    final cleaned = elem.replaceFirst(RegExp(r'^(?:const|new)\s+'), '').trim();
    if (cleaned.isEmpty || cleaned.startsWith('.')) return;

    final tokens = _tokenizeDart(cleaned);
    if (tokens.isEmpty) return;
    final first = tokens.first.text;
    if (!_validDartIdent.hasMatch(first) || _dartKeywords.contains(first)) {
      return;
    }

    // Bare getter identifier (`_idleState`).
    if (tokens.length == 1) {
      record(first, isCall: false);
      return;
    }

    // Bare function call (`_buildIdleState(...)` or `_buildIdleState<T>(...)`),
    // ensuring the entire element is that single call (no trailing `.foo` or
    // binary expression).
    var callIdx = 1;
    if (tokens[callIdx].text == '<') {
      callIdx = _skipAngleBalanced(tokens, callIdx);
    }
    if (callIdx < tokens.length && tokens[callIdx].text == '(') {
      final closeParen = _findMatchingDelimiter(
        cleaned,
        tokens[callIdx].start,
        '(',
        ')',
      );
      if (closeParen == cleaned.length - 1) {
        record(first, isCall: true);
      }
    }
  }

  (String, String?) _splitCollectionIfElse(String rest) {
    final tokens = _tokenizeDart(rest);
    var nestedIfs = 0;
    for (var i = 0; i < tokens.length; i++) {
      final tok = tokens[i];
      if (tok.depth != 0) continue;
      if (tok.text == 'if') {
        nestedIfs++;
      } else if (tok.text == 'else') {
        if (nestedIfs == 0) {
          return (
            rest.substring(0, tok.start).trim(),
            rest.substring(tok.end).trim(),
          );
        }
        nestedIfs--;
      }
    }
    return (rest, null);
  }

  Set<String> _scanExplicitlyDefinedStateIds(
    String strippedCode,
    String stateType,
  ) {
    final ids = <String>{};
    for (final m in RegExp(
      r'\bid\s*:\s*\.([A-Za-z_]\w*)',
    ).allMatches(strippedCode)) {
      ids.add(m.group(1)!);
    }
    final esc = RegExp.escape(stateType);
    for (final m in RegExp(
      '\\bid\\s*:\\s*$esc\\.([A-Za-z_]\\w*)',
    ).allMatches(strippedCode)) {
      ids.add(m.group(1)!);
    }
    return ids;
  }

  // ---------------------------------------------------------------------------
  // Nullable pattern-match & collection-`if` boolean flag scanners
  // ---------------------------------------------------------------------------

  Map<String, _NullableUse> _findNullableBindings(String strippedCode) {
    final result = <String, _NullableUse>{};
    final tokens = _tokenizeDart(strippedCode);

    void addBinding(String scrutinee, {String? boundVar}) {
      if (!_validDartIdent.hasMatch(scrutinee) ||
          _dartKeywords.contains(scrutinee)) {
        return;
      }
      final existing = result[scrutinee] ??= _NullableUse();
      if (boundVar != null &&
          _validDartIdent.hasMatch(boundVar) &&
          !_dartKeywords.contains(boundVar)) {
        existing.boundVars.add(boundVar);
      }
    }

    for (var i = 0; i < tokens.length; i++) {
      final tok = tokens[i];
      // Pattern 1: `<scrutinee> case [final|var] [Type] <bound>?`
      if (tok.text == 'case' && i > 0) {
        final prev = tokens[i - 1];
        if (_validDartIdent.hasMatch(prev.text) &&
            !_dartKeywords.contains(prev.text) &&
            (i < 2 || tokens[i - 2].text != '.')) {
          final caseDepth = tok.depth;
          var j = i + 1;
          while (j < tokens.length) {
            final t = tokens[j];
            if (t.depth < caseDepth) break;
            if (t.depth == caseDepth &&
                (t.text == 'when' || t.text == ')' || t.text == ',')) {
              break;
            }
            if (t.depth == caseDepth && t.text == '?' && j > i + 1) {
              final bound = tokens[j - 1].text;
              if (_validDartIdent.hasMatch(bound) &&
                  !_dartKeywords.contains(bound)) {
                addBinding(prev.text, boundVar: bound);
                break;
              }
            }
            j++;
          }
        }
      }

      // Pattern 2: `<ident> != null` or `null != <ident>`
      if (tok.text == '!' &&
          i + 1 < tokens.length &&
          tokens[i + 1].text == '=' &&
          tokens[i + 1].start == tok.end) {
        if (i > 0 &&
            i + 2 < tokens.length &&
            tokens[i + 2].text == 'null' &&
            _validDartIdent.hasMatch(tokens[i - 1].text) &&
            (i < 2 || tokens[i - 2].text != '.')) {
          addBinding(tokens[i - 1].text);
        } else if (i > 0 &&
            i + 2 < tokens.length &&
            tokens[i - 1].text == 'null' &&
            _validDartIdent.hasMatch(tokens[i + 2].text) &&
            (i + 3 >= tokens.length || tokens[i + 3].text != '.')) {
          addBinding(tokens[i + 2].text);
        }
      }
    }

    return result;
  }

  Map<String, _BoolFlagPolarity> _collectCollectionIfBoolFlags(
    String strippedCode,
  ) {
    final result = <String, _BoolFlagPolarity>{};

    // Scan collection literals assigned to blueprint handler/children slots.
    for (final m in RegExp(
      r'\b(?:children|after|transitions|on|entryPoints|exitPoints|defer|completion)\s*:\s*(?:const\s+)?(?:<[^>]+>\s*)?([\[\{])',
    ).allMatches(strippedCode)) {
      final openChar = m.group(1)!;
      final closeChar = openChar == '[' ? ']' : '}';
      final openIdx = m.end - 1;
      final closeIdx = _findMatchingDelimiter(
        strippedCode,
        openIdx,
        openChar,
        closeChar,
      );
      if (closeIdx == -1) continue;
      final body = strippedCode.substring(openIdx + 1, closeIdx);
      final tokens = _tokenizeDart(body);

      for (var i = 0; i + 1 < tokens.length; i++) {
        if (tokens[i].text == 'if' && tokens[i + 1].text == '(') {
          final openParen = tokens[i + 1].start;
          final closeParen = _findMatchingDelimiter(body, openParen, '(', ')');
          if (closeParen == -1) continue;
          final condText = body.substring(openParen + 1, closeParen).trim();
          _extractBoolFlagsFromCondition(condText, result);
        }
      }
    }
    return result;
  }

  void _extractBoolFlagsFromCondition(
    String condText,
    Map<String, _BoolFlagPolarity> out,
  ) {
    final tokens = _tokenizeDart(condText);
    var startIdx = 0;
    // For `if (x case ... when guard)`, inspect ONLY the `when` guard clause.
    var hasCase = false;
    var whenIdx = -1;
    for (var i = 0; i < tokens.length; i++) {
      if (tokens[i].depth != 0) continue;
      if (tokens[i].text == 'case') hasCase = true;
      if (hasCase && tokens[i].text == 'when') {
        whenIdx = i;
        break;
      }
    }
    if (hasCase) {
      if (whenIdx == -1) return;
      startIdx = whenIdx + 1;
    }

    // Split top-level `&&` / `||` clauses and look for bare `[!]ident` or
    // `[!]ident(...)` boolean clauses.
    var segStart = startIdx;
    void handleClause(int from, int to) {
      if (from >= to) return;
      var a = from;
      var b = to;
      // Unwrap outer parentheses around clause.
      while (a + 1 < b && tokens[a].text == '(' && tokens[b - 1].text == ')') {
        final matchEnd = _findMatchingDelimiter(
          condText,
          tokens[a].start,
          '(',
          ')',
        );
        if (matchEnd == tokens[b - 1].start) {
          a++;
          b--;
        } else {
          break;
        }
      }
      if (a >= b) return;
      var negated = false;
      if (tokens[a].text == '!') {
        negated = true;
        a++;
      }
      if (a >= b) return;
      final ident = tokens[a].text;
      if (!_validDartIdent.hasMatch(ident) ||
          _dartKeywords.contains(ident) ||
          _looksLikeTypeName(ident)) {
        return;
      }
      // Accept bare `flag` or bare call `hasFlag(...)`.
      final isBareIdent = a + 1 == b;
      var isBareCall = false;
      if (a + 2 < b && tokens[a + 1].text == '(') {
        final closeP = _findMatchingDelimiter(
          condText,
          tokens[a + 1].start,
          '(',
          ')',
        );
        isBareCall = closeP == tokens[b - 1].start;
      }
      if (!isBareIdent && !isBareCall) return;
      final polarity = out[ident] ??= _BoolFlagPolarity();
      if (negated) {
        polarity.hasNegative = true;
      } else {
        polarity.hasPositive = true;
      }
    }

    for (var i = startIdx; i < tokens.length; i++) {
      if (tokens[i].depth == 0 &&
          i + 1 < tokens.length &&
          tokens[i + 1].start == tokens[i].end &&
          ((tokens[i].text == '&' && tokens[i + 1].text == '&') ||
              (tokens[i].text == '|' && tokens[i + 1].text == '|'))) {
        handleClause(segStart, i);
        i++;
        segStart = i + 1;
      }
    }
    handleClause(segStart, tokens.length);
  }

  // ---------------------------------------------------------------------------
  // Function-type dummy closure synthesis (for hoisted nullable callback fields)
  // ---------------------------------------------------------------------------

  Map<String, String> _extractTypedefFunctions(List<_TopDecl> decls) {
    final result = <String, String>{};
    for (final d in decls) {
      if (d.kind != _TopDeclKind.typedefDecl || d.name == null) continue;
      final eqIdx = _findTopLevelEquals(d.text);
      if (eqIdx == -1) continue;
      var rhs = d.text.substring(eqIdx + 1).trim();
      if (rhs.endsWith(';')) rhs = rhs.substring(0, rhs.length - 1).trim();
      if (_looksLikeFunctionType(rhs)) {
        result[d.name!] = rhs;
      }
    }
    return result;
  }

  bool _looksLikeFunctionType(String typeText) =>
      RegExp(r'\bFunction\s*(?:<[^>]*>)?\s*\(').hasMatch(typeText);

  String _dummyClosureForFunctionType(String fnType) {
    final trimmed = fnType.trim();
    if (trimmed == 'Function') return 'hsmNoop';
    final fnMatch = RegExp(
      r'\bFunction\s*(?:<[^>]*>)?\s*\(',
    ).firstMatch(trimmed);
    if (fnMatch == null) return 'hsmNoop';

    final openParen = fnMatch.end - 1;
    final closeParen = _findMatchingDelimiter(trimmed, openParen, '(', ')');
    if (closeParen == -1) return 'hsmNoop';

    final returnType = trimmed.substring(0, fnMatch.start).trim();
    final rawParams = trimmed.substring(openParen + 1, closeParen).trim();
    final closureParams = _buildClosureParamSignature(rawParams);

    final retBase = returnType.split('<').first.trim();
    if (returnType.isEmpty || returnType == 'void') {
      return '($closureParams) {}';
    }
    if (returnType.endsWith('?') || returnType == 'dynamic') {
      return '($closureParams) => null';
    }
    if (retBase == 'Future' || retBase == 'FutureOr') {
      final innerMatch = RegExp(r'<(.+)>$').firstMatch(returnType);
      final inner = innerMatch?.group(1)?.trim() ?? 'void';
      if (inner == 'void') return '($closureParams) async {}';
      return '($closureParams) async => ${_defaultValueForType(inner)}';
    }
    return '($closureParams) => ${_defaultValueForType(returnType)}';
  }

  String _buildClosureParamSignature(String rawParams) {
    if (rawParams.isEmpty) return '';
    final out = <String>[];
    var posIdx = 0;

    String formatOne(String rawPart, {required bool isNamed}) {
      var part = rawPart.trim();
      if (part.isEmpty) return '';
      var prefix = '';
      if (part.startsWith('required ')) {
        prefix = 'required ';
        part = part.substring('required '.length).trim();
      }
      final tokens = _tokenizeDart(part);
      if (tokens.isEmpty) return '';
      if (isNamed) {
        // Named parameter in a function type always includes its name (e.g.
        // `required int epoch` or `String? reason`).
        return '$prefix$part';
      }
      // Positional parameter may be `Type name` or just `Type`.
      final last = tokens.last;
      final hasParamName =
          tokens.length >= 2 &&
          last.depth == 0 &&
          _validDartIdent.hasMatch(last.text) &&
          !_dartKeywords.contains(last.text) &&
          !_looksLikeTypeName(last.text) &&
          !_builtInTypes.contains(last.text);
      if (hasParamName) return '$prefix$part';
      final syntheticName = '_p${posIdx++}';
      return '$prefix$part $syntheticName';
    }

    for (final part in _splitTopLevelCommas(rawParams)) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
        final inner = trimmed.substring(1, trimmed.length - 1);
        final items = [
          for (final p in _splitTopLevelCommas(inner))
            if (p.trim().isNotEmpty) formatOne(p, isNamed: false),
        ];
        if (items.isNotEmpty) out.add('[${items.join(', ')}]');
      } else if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
        final inner = trimmed.substring(1, trimmed.length - 1);
        final items = [
          for (final p in _splitTopLevelCommas(inner))
            if (p.trim().isNotEmpty) formatOne(p, isNamed: true),
        ];
        if (items.isNotEmpty) out.add('{${items.join(', ')}}');
      } else {
        out.add(formatOne(trimmed, isNamed: false));
      }
    }
    return out.join(', ');
  }

  String _toLowerCamelCase(String input) {
    if (input.isEmpty) return input;
    var i = 0;
    while (i < input.length &&
        input.codeUnitAt(i) >= 65 &&
        input.codeUnitAt(i) <= 90) {
      i++;
    }
    if (i == 0) return input;
    if (i == 1 || i == input.length) {
      return input.substring(0, i).toLowerCase() + input.substring(i);
    }
    // Preserve acronym boundary: `HTTPClient` -> `httpClient`.
    return input.substring(0, i - 1).toLowerCase() + input.substring(i - 1);
  }
}

// -----------------------------------------------------------------------------
// Internal declaration models & lightweight Dart lexical scanner
// -----------------------------------------------------------------------------

enum _TopDeclKind { enumDecl, classLike, typedefDecl, callableOrVar }

final class _TopDecl {
  final _TopDeclKind kind;
  final String? name;
  final int start;
  final int end;
  final String text;
  final int? bodyOpen;
  final int? bodyClose;

  const _TopDecl({
    required this.kind,
    required this.name,
    required this.start,
    required this.end,
    required this.text,
    this.bodyOpen,
    this.bodyClose,
  });
}

final class _ClassMember {
  final String? name;
  final String text;
  final bool isConstructor;
  final bool isField;
  final bool isGetter;
  final bool isMethod;
  final bool hasInitializer;
  final String? typeText;

  const _ClassMember({
    required this.name,
    required this.text,
    required this.isConstructor,
    required this.isField,
    required this.isGetter,
    required this.isMethod,
    required this.hasInitializer,
    this.typeText,
  });
}

final class _CtorCallShape {
  final int maxPositional;
  final Set<String> namedParams;

  const _CtorCallShape({
    required this.maxPositional,
    required this.namedParams,
  });
}

final class _MissingBuilderSpec {
  final String name;
  final String stateId;
  final bool isCall;
  final String declaration;

  const _MissingBuilderSpec({
    required this.name,
    required this.stateId,
    required this.isCall,
    required this.declaration,
  });
}

final class _NullableUse {
  final Set<String> boundVars = <String>{};
}

final class _BoolFlagPolarity {
  bool hasPositive = false;
  bool hasNegative = false;

  /// Defaults to `true` whenever a flag appears positively, or `false` if it
  /// only appears negated (`!flag`) so optional blueprint branches evaluate.
  bool get defaultValue => hasPositive || !hasNegative;
}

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

final _thisOrSuperPrefix = RegExp(r'(?:this|super)\.');

const _classModifierWords = {
  'abstract',
  'base',
  'final',
  'interface',
  'sealed',
  'mixin',
  'const',
};

const _classKeywordAfterFinal = {'class', 'mixin', 'interface', 'base'};

const _fieldModifierWords = {
  'static',
  'late',
  'final',
  'const',
  'var',
  'covariant',
  'external',
};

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
  'Invocation',
  'MachineBlueprint',
  'PortMachineBlueprint',
  'BasicBlueprint',
  'PortBasicBlueprint',
  'CompositeBlueprint',
  'PortCompositeBlueprint',
  'ParallelBlueprint',
  'PortParallelBlueprint',
  'ChoiceBlueprint',
  'PortChoiceBlueprint',
  'JunctionBlueprint',
  'PortJunctionBlueprint',
  'ForkBlueprint',
  'PortForkBlueprint',
  'JoinBlueprint',
  'PortJoinBlueprint',
  'FinalBlueprint',
  'PortFinalBlueprint',
  'TerminateBlueprint',
  'PortTerminateBlueprint',
  'TransitionBlueprint',
  'PortTransitionBlueprint',
  'BorderTransitionBlueprint',
  'PortBorderTransitionBlueprint',
  'DefaultTransitionBlueprint',
  'PortDefaultTransitionBlueprint',
  'CompletionBlueprint',
  'PortCompletionBlueprint',
  'DefaultCompletionBlueprint',
  'PortDefaultCompletionBlueprint',
  'AfterBlueprint',
  'PortAfterBlueprint',
  'HistoryDefaultBlueprint',
  'PortHistoryDefaultBlueprint',
  'ForkTransitionBlueprint',
  'PortForkTransitionBlueprint',
  'TransitionKind',
  'HistoryType',
  'CancellationToken',
  'HsmStubValue',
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
