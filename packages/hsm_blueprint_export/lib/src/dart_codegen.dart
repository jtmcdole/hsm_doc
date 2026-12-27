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

import 'package:hsm_diagram/hsm_diagram.dart';

import 'blueprint_compiler.dart';

/// Configuration options for [HsmDartCodegen].
final class HsmDartCodegenOptions {
  /// Optional PascalCase class-name prefix overriding [HsmDocument.machine].
  final String? classNamePrefix;

  /// Whether to emit the `package:hierarchical_state_machine` import directive.
  final bool includeImports;

  /// Creates [HsmDartCodegenOptions].
  const HsmDartCodegenOptions({
    this.classNamePrefix,
    this.includeImports = true,
  });
}

/// Deterministically generates a strongly-typed `hierarchical_state_machine`
/// v4.0.0 `MachineBlueprint` Dart skeleton from an [HsmDocument].
///
/// The emitted Dart library includes:
/// - `<Machine>State` and `<Machine>Event` enums covering every state and
///   event referenced in the document.
/// - Scoped `<State>Entry` and `<State>Exit` enums for every composite or
///   parallel state declaring `entryPoints` or `exitPoints`.
/// - An `abstract interface class <Machine>Hooks` (plus a concrete
///   `Default<Machine>Hooks` stub) wiring bare identifier callbacks as tear-offs
///   (`guard: hooks.canRetry`, `entry: hooks.onEnter`) and inline guard
///   expressions (`someCount >= 3` -> `guard: () => hooks.someCount >= 3`) with
///   heuristically typed state getters.
/// - A zero-argument-capable `create<Machine>Blueprint([hooks])` builder
///   returning a compilable `MachineBlueprint<<Machine>State, <Machine>Event>`.
final class HsmDartCodegen {
  /// Creates an [HsmDartCodegen].
  const HsmDartCodegen();

  /// Generates a complete, `dart analyze`-clean Dart blueprint skeleton for
  /// [document].
  String generate(
    HsmDocument document, {
    HsmDartCodegenOptions options = const HsmDartCodegenOptions(),
  }) {
    final ctx = _CodegenContext(document, options);
    return ctx.emit();
  }
}

/// Extension adding [toDartCode] directly onto [HsmDocument].
extension HsmDartCodegenExtension on HsmDocument {
  /// Generates a strongly-typed v4.0.0 `MachineBlueprint` Dart skeleton for
  /// this `.hsm.yaml` document.
  String toDartCode({
    HsmDartCodegenOptions options = const HsmDartCodegenOptions(),
  }) => const HsmDartCodegen().generate(this, options: options);
}

enum _CallbackArity { zero, event, both }

enum _InferredFieldType {
  boolType('bool', 'false'),
  intType('int', '0'),
  doubleType('double', '0.0'),
  stringType('String', "''");

  final String dartType;
  final String defaultValue;

  const _InferredFieldType(this.dartType, this.defaultValue);
}

final class _HookMethod {
  final String name;
  final bool isGuard;
  final bool isActivity;
  _CallbackArity arity;
  String? comment;

  _HookMethod({
    required this.name,
    required this.isGuard,
    required this.isActivity,
    required this.arity,
    this.comment,
  });

  void widenArity(_CallbackArity next) {
    if (arity != next) {
      arity = .both;
    }
  }
}

final class _PortEnumSpec {
  final String ownerStateId;
  final String enumName;
  final Map<String, String> memberByPortName = {};
  final Set<String> _usedMembers = {};

  _PortEnumSpec(this.ownerStateId, this.enumName);

  String registerPort(String rawPort) {
    if (memberByPortName[rawPort] case final existing?) return existing;
    final ident = _uniqueIdent(_sanitizeLowerIdent(rawPort), _usedMembers);
    memberByPortName[rawPort] = ident;
    return ident;
  }
}

final class _CodegenContext {
  final HsmDocument doc;
  final HsmDartCodegenOptions options;

  late final String prefix;
  late final String stateEnumName;
  late final String eventEnumName;
  late final String hooksInterfaceName;
  late final String defaultHooksName;
  late final String factoryName;
  late final String rootStateIdent;

  final Set<String> _usedTypeNames = {};
  final Map<String, String> _stateIdentById = {};
  final Set<String> _usedStateIdents = {};
  final Map<String, String> _eventIdentByName = {};
  final Set<String> _usedEventIdents = {};

  final Map<String, _PortEnumSpec> _entryEnumsByOwner = {};
  final Map<String, _PortEnumSpec> _exitEnumsByOwner = {};
  final Map<String, List<String>> _ancestorsByState = {};
  final Map<String, List<String>> _joinAncestorsById = {};

  final Map<String, _InferredFieldType> _exprFields = {};
  final Map<String, String> _exprFieldMemberByRaw = {};
  final Map<String, _HookMethod> _guardMethods = {};
  final Map<String, _HookMethod> _actionMethods = {};
  final Map<String, _HookMethod> _activityMethods = {};
  final Set<String> _usedHookMemberNames = {};
  final Map<String, String> _guardMethodKeyToMember = {};
  final Map<String, String> _actionMethodKeyToMember = {};
  final Map<String, String> _activityMethodKeyToMember = {};
  final Map<String, String> _resolvedGuardExprs = {};

  _CodegenContext(this.doc, this.options) {
    final rawPrefix = options.classNamePrefix ?? doc.machine ?? 'StateMachine';
    prefix = _sanitizePascalIdent(rawPrefix, fallback: 'StateMachine');
    stateEnumName = _reserveType('${prefix}State');
    eventEnumName = _reserveType('${prefix}Event');
    hooksInterfaceName = _reserveType('${prefix}Hooks');
    defaultHooksName = _reserveType('Default${prefix}Hooks');
    factoryName = 'create${prefix}Blueprint';

    _collectTopology();
    _collectJoinAncestors();
    _collectHooks();
  }

  String _reserveType(String candidate) {
    if (_usedTypeNames.add(candidate)) return candidate;
    var suffix = 2;
    while (!_usedTypeNames.add('$candidate$suffix')) {
      suffix++;
    }
    return '$candidate$suffix';
  }

  bool get _hasHooks =>
      _exprFields.isNotEmpty ||
      _guardMethods.isNotEmpty ||
      _actionMethods.isNotEmpty ||
      _activityMethods.isNotEmpty;

  String emit() {
    final buf = StringBuffer();
    if (options.includeImports) {
      buf.writeln(
        "import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';",
      );
      buf.writeln();
    }

    _emitStateEnum(buf);
    _emitEventEnum(buf);
    _emitPortEnums(buf);
    if (_hasHooks) {
      _emitHooks(buf);
    }
    _emitBlueprintFactory(buf);
    return '$buf';
  }

  // ---------------------------------------------------------------------------
  // Pass 1: Topology, enums, border ports, and join ancestors
  // ---------------------------------------------------------------------------

  void _collectTopology() {
    final rootChildren = doc.isParallelRoot ? doc.regions : doc.states;
    final hasRootNamedChild = _containsStateId(rootChildren, 'root');
    rootStateIdent = _uniqueIdent(
      hasRootNamedChild ? 'machineRoot' : 'root',
      _usedStateIdents,
    );

    if (doc.events case final declaredEvents?) {
      for (final ev in declaredEvents) {
        _registerEvent(ev);
      }
    }
    for (final ev in doc.defer) {
      _registerEvent(ev);
    }
    for (final ev in doc.on.keys) {
      _registerEvent(ev);
    }

    void walk(Map<String, StateNode> map, List<String> ancestors) {
      for (final MapEntry(:key, :value) in map.entries) {
        _registerState(key);
        _ancestorsByState[key] = ancestors;
        for (final ev in value.defer) {
          _registerEvent(ev);
        }
        for (final ev in value.on.keys) {
          _registerEvent(ev);
        }
        if (value.entryPoints.isNotEmpty) {
          final pascal = _sanitizePascalIdent(key, fallback: 'State');
          final enumName = _reserveType('${pascal}Entry');
          final spec = _PortEnumSpec(key, enumName);
          for (final port in value.entryPoints.keys) {
            spec.registerPort(port);
          }
          _entryEnumsByOwner[key] = spec;
        }
        if (value.exitPoints.isNotEmpty) {
          final pascal = _sanitizePascalIdent(key, fallback: 'State');
          final enumName = _reserveType('${pascal}Exit');
          final spec = _PortEnumSpec(key, enumName);
          for (final port in value.exitPoints.keys) {
            spec.registerPort(port);
          }
          _exitEnumsByOwner[key] = spec;
        }
        walk(value.childMap, [...ancestors, key]);
      }
    }

    walk(rootChildren, const []);
    if (_eventIdentByName.isEmpty) {
      _registerEvent('none');
    }
  }

  bool _containsStateId(Map<String, StateNode> map, String target) {
    for (final MapEntry(:key, :value) in map.entries) {
      if (key == target) return true;
      if (_containsStateId(value.childMap, target)) return true;
    }
    return false;
  }

  String _registerState(String rawId) {
    if (_stateIdentById[rawId] case final existing?) return existing;
    final ident = _uniqueIdent(_sanitizeLowerIdent(rawId), _usedStateIdents);
    _stateIdentById[rawId] = ident;
    return ident;
  }

  String _registerEvent(String rawEvent) {
    if (_eventIdentByName[rawEvent] case final existing?) return existing;
    final ident = _uniqueIdent(_sanitizeLowerIdent(rawEvent), _usedEventIdents);
    _eventIdentByName[rawEvent] = ident;
    return ident;
  }

  void _collectJoinAncestors() {
    final joinIds = <String>{};
    final incomingPaths = <String, List<List<String>>>{};
    final parallelIds = <String>{};

    void scan(Map<String, StateNode> map, List<String> ancestors) {
      for (final MapEntry(:key, :value) in map.entries) {
        if (value.effectiveType == .parallel) {
          parallelIds.add(key);
        }
        if (value.effectiveType == .join) {
          joinIds.add(key);
          continue;
        }
        final path = [...ancestors, key];
        for (final comp in value.completion) {
          if (comp.entry == null && comp.exit == null && comp.to != null) {
            (incomingPaths[comp.to!] ??= []).add(path);
          }
        }
        scan(value.childMap, path);
      }
    }

    scan(doc.isParallelRoot ? doc.regions : doc.states, const []);
    for (final joinId in joinIds) {
      final paths = incomingPaths[joinId];
      if (paths == null || paths.isEmpty) continue;
      var common = paths.first.length;
      for (var i = 1; i < paths.length; i++) {
        var j = 0;
        while (j < common &&
            j < paths[i].length &&
            paths.first[j] == paths[i][j]) {
          j++;
        }
        common = j;
      }
      if (common > 0 && parallelIds.contains(paths.first[common - 1])) {
        _joinAncestorsById[joinId] = paths.first.sublist(0, common - 1);
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Pass 2: Hook & expression field collection
  // ---------------------------------------------------------------------------

  void _collectHooks() {
    final rawGuards = <({String raw, _CallbackArity arity})>[];
    final rawActions = <({String raw, _CallbackArity arity})>[];
    final rawActivities = <String>[];

    void addAction(String? raw, _CallbackArity arity) {
      if (raw == null || raw.trim().isEmpty) return;
      rawActions.add((raw: raw.trim(), arity: arity));
    }

    void addGuard(String? raw, _CallbackArity arity) {
      if (raw == null || raw.trim().isEmpty) return;
      rawGuards.add((raw: raw.trim(), arity: arity));
    }

    void addActivity(String? raw) {
      if (raw == null || raw.trim().isEmpty) return;
      rawActivities.add(raw.trim());
    }

    void visitHandlers(
      Map<String, List<TransitionSpec>> on,
      List<AfterSpec> after,
      List<TransitionSpec> completion,
    ) {
      for (final list in on.values) {
        for (final t in list) {
          addGuard(t.guard, .event);
          addAction(t.action, .event);
        }
      }
      for (final spec in after) {
        addGuard(spec.transition.guard, .zero);
        addAction(spec.transition.action, .zero);
      }
      for (final t in completion) {
        addGuard(t.guard, .zero);
        addAction(t.action, .zero);
      }
    }

    addAction(doc.initialAction, .zero);
    addAction(doc.entry, .zero);
    addActivity(doc.doActivity);
    addAction(doc.exit, .zero);
    visitHandlers(doc.on, doc.after, doc.completion);

    void walk(Map<String, StateNode> map) {
      for (final node in map.values) {
        addAction(node.initialAction, .zero);
        addAction(node.shallowHistoryDefault?.action, .zero);
        addAction(node.deepHistoryDefault?.action, .zero);
        addAction(node.entry, .zero);
        addActivity(node.doActivity);
        addAction(node.exit, .zero);

        for (final border in node.entryPoints.values) {
          for (final b in border.branches) {
            addGuard(b.guard, .event);
            addAction(b.action, .event);
          }
        }
        for (final border in node.exitPoints.values) {
          for (final b in border.branches) {
            addGuard(b.guard, .event);
            addAction(b.action, .event);
          }
        }

        visitHandlers(node.on, node.after, node.completion);

        final branchArity = node.effectiveType == .join
            ? _CallbackArity.zero
            : _CallbackArity.event;
        for (final b in node.branches) {
          addGuard(b.guard, branchArity);
          addAction(b.action, branchArity);
        }
        if (node.elseBranch case final fallback?) {
          addAction(fallback.action, branchArity);
        }
        for (final target in node.targets) {
          addAction(target.action, .event);
        }

        walk(node.childMap);
      }
    }

    walk(doc.isParallelRoot ? doc.regions : doc.states);

    // First scan expression guards so free variables reserve their public
    // getter names before bare guard/action methods are allocated.
    final parsedGuards = <String, _ParsedGuardExpr>{};
    final exprRawIdents = <String>[];
    final exprRawIdentTypes = <String, _InferredFieldType>{};
    for (final item in rawGuards) {
      final norm = _stripConventionalCallbackReceiver(item.raw);
      if (_isValidDartIdent(norm)) continue;
      final parsed = _tryParseGuardExpression(item.raw);
      if (parsed != null) {
        parsedGuards[item.raw] = parsed;
        for (final MapEntry(:key, :value) in parsed.inferredTypes.entries) {
          if (!exprRawIdentTypes.containsKey(key)) {
            exprRawIdents.add(key);
          }
          final existing = exprRawIdentTypes[key];
          exprRawIdentTypes[key] = existing == null
              ? value
              : _mergeFieldTypes(existing, value);
        }
      }
    }

    // Allocate public getter names for expression guard identifiers
    // deterministically: non-underscore identifiers first so `foo` keeps `foo`
    // and a colliding `_foo` becomes `foo2`.
    for (final rawIdent in _publicFirstOrder(exprRawIdents)) {
      final preferred = _sanitizePublicHookIdent(rawIdent, fallback: 'flag');
      final member = _uniqueCamelIdent(preferred, _usedHookMemberNames);
      _exprFieldMemberByRaw[rawIdent] = member;
      _exprFields[member] = exprRawIdentTypes[rawIdent]!;
    }
    for (final MapEntry(key: rawGuard, value: parsed) in parsedGuards.entries) {
      _resolvedGuardExprs[rawGuard] = parsed.render(_exprFieldMemberByRaw);
    }

    // Bare guards: if the normalized identifier already exists as an expression
    // field (e.g. `guard: sensorOk` alongside `guard: '!sensorOk'`), promote it
    // to a bool getter on hooks rather than emitting a colliding method.
    final bareGuardArities = <String, _CallbackArity>{};
    final bareGuardComments = <String, String?>{};
    final bareGuardKeys = <String>[];
    for (final item in rawGuards) {
      final norm = _stripConventionalCallbackReceiver(item.raw);
      if (_isValidDartIdent(norm)) {
        if (_exprFieldMemberByRaw[norm] case final fieldMember?) {
          _exprFields[fieldMember] = _mergeFieldTypes(
            _exprFields[fieldMember]!,
            .boolType,
          );
          continue;
        }
        if (!bareGuardArities.containsKey(norm)) {
          bareGuardKeys.add(norm);
          bareGuardArities[norm] = item.arity;
        } else {
          bareGuardArities[norm] = _widenArity(
            bareGuardArities[norm]!,
            item.arity,
          );
        }
      } else if (!parsedGuards.containsKey(item.raw)) {
        if (!bareGuardArities.containsKey(item.raw)) {
          bareGuardKeys.add(item.raw);
          bareGuardArities[item.raw] = item.arity;
          bareGuardComments[item.raw] = 'Guard expression: ${item.raw}';
        } else {
          bareGuardArities[item.raw] = _widenArity(
            bareGuardArities[item.raw]!,
            item.arity,
          );
        }
      }
    }
    for (final key in _publicFirstOrder(bareGuardKeys)) {
      _registerGuardMethod(
        key,
        bareGuardArities[key]!,
        comment: bareGuardComments[key],
      );
    }

    final actionArities = <String, _CallbackArity>{};
    final actionKeys = <String>[];
    for (final item in rawActions) {
      final key = _stripConventionalCallbackReceiver(item.raw);
      if (!actionArities.containsKey(key)) {
        actionKeys.add(key);
        actionArities[key] = item.arity;
      } else {
        actionArities[key] = _widenArity(actionArities[key]!, item.arity);
      }
    }
    for (final key in _publicFirstOrder(actionKeys)) {
      _registerActionMethod(key, actionArities[key]!);
    }

    final activityKeys = <String>[];
    final seenActivities = <String>{};
    for (final raw in rawActivities) {
      final key = _stripConventionalCallbackReceiver(raw);
      if (seenActivities.add(key)) {
        activityKeys.add(key);
      }
    }
    for (final key in _publicFirstOrder(activityKeys)) {
      _registerActivityMethod(key);
    }
  }

  _CallbackArity _widenArity(_CallbackArity a, _CallbackArity b) =>
      a == b ? a : .both;

  List<String> _publicFirstOrder(List<String> keys) => [
    for (final k in keys)
      if (!k.startsWith('_')) k,
    for (final k in keys)
      if (k.startsWith('_')) k,
  ];

  void _registerGuardMethod(
    String key,
    _CallbackArity arity, {
    String? comment,
  }) {
    if (_guardMethodKeyToMember[key] case final memberName?) {
      _guardMethods[memberName]!.widenArity(arity);
      return;
    }
    final preferred = _sanitizePublicHookIdent(key, fallback: 'checkGuard');
    final name = _uniqueCamelIdent(preferred, _usedHookMemberNames);
    _guardMethodKeyToMember[key] = name;
    _guardMethods[name] = _HookMethod(
      name: name,
      isGuard: true,
      isActivity: false,
      arity: arity,
      comment: comment,
    );
  }

  void _registerActionMethod(String key, _CallbackArity arity) {
    if (_actionMethodKeyToMember[key] case final memberName?) {
      _actionMethods[memberName]!.widenArity(arity);
      return;
    }
    final isIdent = _isValidDartIdent(key);
    final preferred = _sanitizePublicHookIdent(key, fallback: 'runAction');
    final name = _uniqueCamelIdent(preferred, _usedHookMemberNames);
    _actionMethodKeyToMember[key] = name;
    _actionMethods[name] = _HookMethod(
      name: name,
      isGuard: false,
      isActivity: false,
      arity: arity,
      comment: isIdent ? null : 'Action: $key',
    );
  }

  void _registerActivityMethod(String key) {
    if (_activityMethodKeyToMember.containsKey(key)) return;
    final isIdent = _isValidDartIdent(key);
    final preferred = _sanitizePublicHookIdent(key, fallback: 'runActivity');
    final name = _uniqueCamelIdent(preferred, _usedHookMemberNames);
    _activityMethodKeyToMember[key] = name;
    _activityMethods[name] = _HookMethod(
      name: name,
      isGuard: false,
      isActivity: true,
      arity: .zero,
      comment: isIdent ? null : 'Activity: $key',
    );
  }

  // ---------------------------------------------------------------------------
  // Pass 3: Code Emission
  // ---------------------------------------------------------------------------

  void _emitStateEnum(StringBuffer buf) {
    buf.writeln('/// State identifiers for the `$prefix` state machine.');
    buf.writeln('enum $stateEnumName {');
    buf.writeln('  /// Implicit root state.');
    buf.writeln('  $rootStateIdent,');
    for (final MapEntry(:key, :value) in _stateIdentById.entries) {
      buf.writeln('  /// State `$key`.');
      buf.writeln('  $value,');
    }
    buf.writeln('}');
    buf.writeln();
  }

  void _emitEventEnum(StringBuffer buf) {
    buf.writeln('/// Event triggers for the `$prefix` state machine.');
    buf.writeln('enum $eventEnumName {');
    for (final MapEntry(:key, :value) in _eventIdentByName.entries) {
      buf.writeln('  /// Event `$key`.');
      buf.writeln('  $value,');
    }
    buf.writeln('}');
    buf.writeln();
  }

  void _emitPortEnums(StringBuffer buf) {
    for (final spec in _entryEnumsByOwner.values) {
      buf.writeln(
        '/// Named `EntryPoint` border ports on state `${spec.ownerStateId}`.',
      );
      buf.writeln('enum ${spec.enumName} {');
      for (final MapEntry(:key, :value) in spec.memberByPortName.entries) {
        buf.writeln('  /// Entry port `$key`.');
        buf.writeln('  $value,');
      }
      buf.writeln('}');
      buf.writeln();
    }
    for (final spec in _exitEnumsByOwner.values) {
      buf.writeln(
        '/// Named `ExitPoint` border ports on state `${spec.ownerStateId}`.',
      );
      buf.writeln('enum ${spec.enumName} {');
      for (final MapEntry(:key, :value) in spec.memberByPortName.entries) {
        buf.writeln('  /// Exit port `$key`.');
        buf.writeln('  $value,');
      }
      buf.writeln('}');
      buf.writeln();
    }
  }

  void _emitHooks(StringBuffer buf) {
    buf.writeln(
      '/// Guard state and lifecycle/transition callbacks for `$prefix`.',
    );
    buf.writeln('abstract interface class $hooksInterfaceName {');

    for (final MapEntry(:key, :value) in _exprFields.entries) {
      buf.writeln('  /// Guard state value `$key`.');
      buf.writeln('  ${value.dartType} get $key;');
    }

    for (final method in _guardMethods.values) {
      buf.writeln('  /// ${method.comment ?? 'Guard `${method.name}`.'}');
      buf.writeln('  bool ${method.name}(${_paramsFor(method.arity)});');
    }

    for (final method in _actionMethods.values) {
      buf.writeln('  /// ${method.comment ?? 'Callback `${method.name}`.'}');
      buf.writeln('  void ${method.name}(${_paramsFor(method.arity)});');
    }

    for (final method in _activityMethods.values) {
      buf.writeln(
        '  /// ${method.comment ?? 'Ongoing activity `${method.name}`.'}',
      );
      buf.writeln('  Future<void> ${method.name}(CancellationToken token);');
    }

    buf.writeln('}');
    buf.writeln();

    buf.writeln('/// Default stub implementation of [$hooksInterfaceName].');
    buf.writeln(
      'final class $defaultHooksName implements $hooksInterfaceName {',
    );
    buf.writeln('  /// Creates default no-op hooks.');
    buf.writeln('  const $defaultHooksName();');

    for (final MapEntry(:key, :value) in _exprFields.entries) {
      buf.writeln();
      buf.writeln('  @override');
      buf.writeln('  ${value.dartType} get $key => ${value.defaultValue};');
    }

    for (final method in _guardMethods.values) {
      buf.writeln();
      buf.writeln('  @override');
      buf.writeln(
        '  bool ${method.name}(${_paramsFor(method.arity)}) => true;',
      );
    }

    for (final method in _actionMethods.values) {
      buf.writeln();
      buf.writeln('  @override');
      buf.writeln('  void ${method.name}(${_paramsFor(method.arity)}) {}');
    }

    for (final method in _activityMethods.values) {
      buf.writeln();
      buf.writeln('  @override');
      buf.writeln(
        '  Future<void> ${method.name}(CancellationToken token) async {}',
      );
    }

    buf.writeln('}');
    buf.writeln();
  }

  String _paramsFor(_CallbackArity arity) => switch (arity) {
    .zero => '',
    .event => '$eventEnumName? event, Object? data',
    .both => '[$eventEnumName? event, Object? data]',
  };

  void _emitBlueprintFactory(StringBuffer buf) {
    buf.writeln('/// Builds the `$prefix` HSM 4.0 [MachineBlueprint].');
    if (_hasHooks) {
      buf.writeln(
        'MachineBlueprint<$stateEnumName, $eventEnumName> $factoryName([',
      );
      buf.writeln('  $hooksInterfaceName? customHooks,');
      buf.writeln(']) {');
      buf.writeln('  final hooks = customHooks ?? const $defaultHooksName();');
      buf.writeln('  return MachineBlueprint<$stateEnumName, $eventEnumName>(');
    } else {
      buf.writeln(
        'MachineBlueprint<$stateEnumName, $eventEnumName> $factoryName() {',
      );
      buf.writeln('  return MachineBlueprint<$stateEnumName, $eventEnumName>(');
    }

    buf.writeln("    name: ${_dartStringLiteral(doc.machine ?? prefix)},");
    buf.write('    root: ');
    _emitRootNode(buf, indent: 4);
    buf.writeln(',');
    buf.writeln('  );');
    buf.writeln('}');
  }

  void _emitRootNode(StringBuffer buf, {required int indent}) {
    final sp = ' ' * indent;
    final inner = ' ' * (indent + 2);
    final rootChildren = doc.isParallelRoot ? doc.regions : doc.states;

    buf.writeln(doc.isParallelRoot ? '.parallel(' : '.composite(');
    buf.writeln('${inner}id: .$rootStateIdent,');
    if (!doc.isParallelRoot && doc.initial != null) {
      buf.writeln('${inner}initial: ${_stateRef(doc.initial!)},');
    }
    if (!doc.isParallelRoot && doc.initialAction != null) {
      buf.writeln('${inner}initialAction: ${_actionExpr(doc.initialAction!)},');
    }
    _emitLifecycleFields(
      buf,
      indent: indent + 2,
      entry: doc.entry,
      doActivity: doc.doActivity,
      exit: doc.exit,
      defer: doc.defer,
    );
    _emitHandlerFields(
      buf,
      indent: indent + 2,
      sourceStateId: null,
      on: doc.on,
      after: doc.after,
      completion: doc.completion,
    );
    if (rootChildren.isNotEmpty) {
      buf.writeln('${inner}children: [');
      for (final MapEntry(:key, :value) in rootChildren.entries) {
        buf.write('$inner  ');
        _emitStateNode(buf, key, value, indent: indent + 4);
        buf.writeln(',');
      }
      buf.writeln('$inner],');
    }
    buf.write('$sp)');
  }

  void _emitStateNode(
    StringBuffer buf,
    String id,
    StateNode node, {
    required int indent,
  }) {
    switch (node.effectiveType) {
      case .composite:
        _emitCompositeNode(buf, id, node, indent: indent);
      case .parallel:
        _emitParallelNode(buf, id, node, indent: indent);
      case .choice:
        _emitChoiceNode(buf, id, node, indent: indent);
      case .junction:
        _emitJunctionNode(buf, id, node, indent: indent);
      case .fork:
        _emitForkNode(buf, id, node, indent: indent);
      case .join:
        _emitJoinNode(buf, id, node, indent: indent);
      case .finish:
        buf.write('.finish(id: ${_stateRef(id)})');
      case .terminate:
        buf.write('.terminate(id: ${_stateRef(id)})');
    }
  }

  void _emitCompositeNode(
    StringBuffer buf,
    String id,
    StateNode node, {
    required int indent,
  }) {
    final isBareLeaf =
        node.initial == null &&
        node.initialAction == null &&
        node.shallowHistoryDefault == null &&
        node.deepHistoryDefault == null &&
        node.entry == null &&
        node.doActivity == null &&
        node.exit == null &&
        node.defer.isEmpty &&
        node.entryPoints.isEmpty &&
        node.exitPoints.isEmpty &&
        node.on.isEmpty &&
        node.after.isEmpty &&
        node.completion.isEmpty &&
        node.states.isEmpty;
    if (isBareLeaf) {
      buf.write('.composite(id: ${_stateRef(id)})');
      return;
    }

    final sp = ' ' * indent;
    final inner = ' ' * (indent + 2);
    buf.writeln('.composite(');
    buf.writeln('${inner}id: ${_stateRef(id)},');
    if (node.initial case final init?) {
      buf.writeln('${inner}initial: ${_stateRef(init)},');
    }
    if (node.initialAction case final initAction?) {
      buf.writeln('${inner}initialAction: ${_actionExpr(initAction)},');
    }
    if (node.shallowHistoryDefault case final hist?) {
      buf.writeln(
        '${inner}shallowHistoryDefault: ${_formatHistoryDefault(hist)},',
      );
    }
    if (node.deepHistoryDefault case final hist?) {
      buf.writeln(
        '${inner}deepHistoryDefault: ${_formatHistoryDefault(hist)},',
      );
    }
    _emitLifecycleFields(
      buf,
      indent: indent + 2,
      entry: node.entry,
      doActivity: node.doActivity,
      exit: node.exit,
      defer: node.defer,
    );
    _emitBorderPointsField(
      buf,
      fieldName: 'entryPoints',
      ownerStateId: id,
      ports: node.entryPoints,
      isExit: false,
      indent: indent + 2,
    );
    _emitBorderPointsField(
      buf,
      fieldName: 'exitPoints',
      ownerStateId: id,
      ports: node.exitPoints,
      isExit: true,
      indent: indent + 2,
    );
    _emitHandlerFields(
      buf,
      indent: indent + 2,
      sourceStateId: id,
      on: node.on,
      after: node.after,
      completion: node.completion,
    );
    if (node.states.isNotEmpty) {
      buf.writeln('${inner}children: [');
      for (final MapEntry(:key, :value) in node.states.entries) {
        buf.write('$inner  ');
        _emitStateNode(buf, key, value, indent: indent + 4);
        buf.writeln(',');
      }
      buf.writeln('$inner],');
    }
    buf.write('$sp)');
  }

  void _emitParallelNode(
    StringBuffer buf,
    String id,
    StateNode node, {
    required int indent,
  }) {
    final sp = ' ' * indent;
    final inner = ' ' * (indent + 2);
    buf.writeln('.parallel(');
    buf.writeln('${inner}id: ${_stateRef(id)},');
    _emitLifecycleFields(
      buf,
      indent: indent + 2,
      entry: node.entry,
      doActivity: node.doActivity,
      exit: node.exit,
      defer: node.defer,
    );
    _emitBorderPointsField(
      buf,
      fieldName: 'entryPoints',
      ownerStateId: id,
      ports: node.entryPoints,
      isExit: false,
      indent: indent + 2,
    );
    _emitBorderPointsField(
      buf,
      fieldName: 'exitPoints',
      ownerStateId: id,
      ports: node.exitPoints,
      isExit: true,
      indent: indent + 2,
    );
    _emitHandlerFields(
      buf,
      indent: indent + 2,
      sourceStateId: id,
      on: node.on,
      after: node.after,
      completion: node.completion,
    );
    if (node.regions.isNotEmpty) {
      buf.writeln('${inner}children: [');
      for (final MapEntry(:key, :value) in node.regions.entries) {
        buf.write('$inner  ');
        _emitStateNode(buf, key, value, indent: indent + 4);
        buf.writeln(',');
      }
      buf.writeln('$inner],');
    }
    buf.write('$sp)');
  }

  void _emitChoiceNode(
    StringBuffer buf,
    String id,
    StateNode node, {
    required int indent,
  }) {
    final sp = ' ' * indent;
    final inner = ' ' * (indent + 2);
    buf.writeln('.choice(');
    buf.writeln('${inner}id: ${_stateRef(id)},');
    if (node.branches.isNotEmpty) {
      buf.writeln('${inner}transitions: [');
      for (final branch in node.branches) {
        buf.writeln(
          '$inner  ${_formatTransition(branch, sourceStateId: id, arity: .event)},',
        );
      }
      buf.writeln('$inner],');
    }
    final fallback = node.elseBranch;
    if (fallback != null) {
      buf.writeln(
        '${inner}defaultTransition: '
        '${_formatDefaultTransition(fallback, sourceStateId: id)},',
      );
    } else {
      final fallbackTarget = _stateIdentById.values.first;
      buf.writeln('${inner}defaultTransition: .to(target: .$fallbackTarget),');
    }
    buf.write('$sp)');
  }

  void _emitJunctionNode(
    StringBuffer buf,
    String id,
    StateNode node, {
    required int indent,
  }) {
    final sp = ' ' * indent;
    final inner = ' ' * (indent + 2);
    buf.writeln('.junction(');
    buf.writeln('${inner}id: ${_stateRef(id)},');
    if (node.branches.isNotEmpty) {
      buf.writeln('${inner}transitions: [');
      for (final branch in node.branches) {
        buf.writeln(
          '$inner  ${_formatTransition(branch, sourceStateId: id, arity: .event)},',
        );
      }
      buf.writeln('$inner],');
    }
    if (node.elseBranch case final fallback?) {
      buf.writeln(
        '${inner}defaultTransition: '
        '${_formatDefaultTransition(fallback, sourceStateId: id)},',
      );
    }
    buf.write('$sp)');
  }

  void _emitForkNode(
    StringBuffer buf,
    String id,
    StateNode node, {
    required int indent,
  }) {
    final sp = ' ' * indent;
    final inner = ' ' * (indent + 2);
    buf.writeln('.fork(');
    buf.writeln('${inner}id: ${_stateRef(id)},');
    buf.writeln('${inner}transitions: [');
    for (final target in node.targets) {
      final args = <String>[
        'target: ${_stateRef(target.to ?? _stateIdentById.keys.first)}',
        if (target.entry case final entryPort?)
          'entry: ${_entryPortRef(target.to, entryPort)}',
        if (target.action case final action?) 'action: ${_actionExpr(action)}',
        if (target.history != .none) 'history: .${target.history.name}',
      ];
      buf.writeln('$inner  .to(${args.join(', ')}),');
    }
    buf.writeln('$inner],');
    buf.write('$sp)');
  }

  void _emitJoinNode(
    StringBuffer buf,
    String id,
    StateNode node, {
    required int indent,
  }) {
    final sp = ' ' * indent;
    final inner = ' ' * (indent + 2);
    buf.writeln('.join(');
    buf.writeln('${inner}id: ${_stateRef(id)},');
    if (node.branches.isNotEmpty) {
      buf.writeln('${inner}transitions: [');
      for (final branch in node.branches) {
        buf.writeln(
          '$inner  ${_formatTransition(branch, sourceStateId: id, arity: .zero, isJoin: true)},',
        );
      }
      buf.writeln('$inner],');
    }
    if (node.elseBranch case final fallback?) {
      buf.writeln(
        '${inner}defaultTransition: '
        '${_formatDefaultTransition(fallback, sourceStateId: id, isJoin: true)},',
      );
    }
    buf.write('$sp)');
  }

  void _emitLifecycleFields(
    StringBuffer buf, {
    required int indent,
    required String? entry,
    required String? doActivity,
    required String? exit,
    required List<String> defer,
  }) {
    final sp = ' ' * indent;
    if (entry case final fn?) {
      buf.writeln('${sp}entry: ${_actionExpr(fn)},');
    }
    if (doActivity case final fn?) {
      buf.writeln('${sp}doActivity: ${_activityExpr(fn)},');
    }
    if (exit case final fn?) {
      buf.writeln('${sp}exit: ${_actionExpr(fn)},');
    }
    if (defer.isNotEmpty) {
      final items = [for (final ev in defer) _eventRef(ev)].join(', ');
      buf.writeln('${sp}defer: const {$items},');
    }
  }

  void _emitBorderPointsField(
    StringBuffer buf, {
    required String fieldName,
    required String ownerStateId,
    required Map<String, BorderSpec> ports,
    required bool isExit,
    required int indent,
  }) {
    if (ports.isEmpty) return;
    final sp = ' ' * indent;
    final enumSpec = isExit
        ? _exitEnumsByOwner[ownerStateId]!
        : _entryEnumsByOwner[ownerStateId]!;
    buf.writeln('$sp$fieldName: {');
    for (final MapEntry(:key, :value) in ports.entries) {
      final portRef = '${enumSpec.enumName}.${enumSpec.memberByPortName[key]!}';
      if (value.isDefaultEntry) {
        buf.writeln('$sp  $portRef: .defaultEntry(),');
      } else if (value.branches.length == 1) {
        final formatted = _formatBorderBranch(
          value.branches.single,
          ownerStateId: ownerStateId,
          isExit: isExit,
        );
        buf.writeln('$sp  $portRef: $formatted,');
      } else {
        buf.writeln('$sp  $portRef: .any([');
        for (final branch in value.branches) {
          final formatted = _formatBorderBranch(
            branch,
            ownerStateId: ownerStateId,
            isExit: isExit,
          );
          buf.writeln('$sp    $formatted,');
        }
        buf.writeln('$sp  ]),');
      }
    }
    buf.writeln('$sp},');
  }

  void _emitHandlerFields(
    StringBuffer buf, {
    required int indent,
    required String? sourceStateId,
    required Map<String, List<TransitionSpec>> on,
    required List<AfterSpec> after,
    required List<TransitionSpec> completion,
  }) {
    final sp = ' ' * indent;
    if (on.isNotEmpty) {
      buf.writeln('${sp}on: {');
      for (final MapEntry(:key, :value) in on.entries) {
        if (value.isEmpty) continue;
        final evRef = _eventRef(key);
        if (value.length == 1) {
          buf.writeln(
            '$sp  $evRef: ${_formatTransition(value.single, sourceStateId: sourceStateId, arity: .event)},',
          );
        } else {
          buf.writeln('$sp  $evRef: .any([');
          for (final branch in value) {
            buf.writeln(
              '$sp    ${_formatTransition(branch, sourceStateId: sourceStateId, arity: .event)},',
            );
          }
          buf.writeln('$sp  ]),');
        }
      }
      buf.writeln('$sp},');
    }

    if (after.isNotEmpty) {
      buf.writeln('${sp}after: [');
      for (final spec in after) {
        buf.writeln(
          '$sp  ${_formatAfter(spec, sourceStateId: sourceStateId)},',
        );
      }
      buf.writeln('$sp],');
    }

    if (completion.isNotEmpty) {
      buf.writeln('${sp}completion: [');
      for (final branch in completion) {
        buf.writeln(
          '$sp  ${_formatTransition(branch, sourceStateId: sourceStateId, arity: .zero)},',
        );
      }
      buf.writeln('$sp],');
    }
  }

  String _formatHistoryDefault(HistoryDefaultSpec spec) {
    final args = <String>[
      'target: ${_stateRef(spec.to)}',
      if (spec.entry case final entryPort?)
        'entry: ${_entryPortRef(spec.to, entryPort)}',
      if (spec.action case final action?) 'action: ${_actionExpr(action)}',
    ];
    return '.to(${args.join(', ')})';
  }

  String _formatAfter(AfterSpec spec, {required String? sourceStateId}) {
    final duration = parseHsmDuration(spec.duration) ?? Duration.zero;
    final t = spec.transition;
    final args = <String>[
      'duration: ${_formatDurationExpr(duration)}',
      ..._transitionArgParts(t, sourceStateId: sourceStateId, arity: .zero),
    ];
    return '.to(${args.join(', ')})';
  }

  String _formatTransition(
    TransitionSpec t, {
    required String? sourceStateId,
    required _CallbackArity arity,
    bool isJoin = false,
  }) {
    final args = _transitionArgParts(
      t,
      sourceStateId: sourceStateId,
      arity: arity,
      isJoin: isJoin,
    );
    return '.to(${args.join(', ')})';
  }

  String _formatDefaultTransition(
    TransitionSpec t, {
    required String? sourceStateId,
    bool isJoin = false,
  }) {
    final args = _transitionArgParts(
      t,
      sourceStateId: sourceStateId,
      arity: isJoin ? .zero : .event,
      includeGuard: false,
      isJoin: isJoin,
    );
    return '.to(${args.join(', ')})';
  }

  String _formatBorderBranch(
    TransitionSpec b, {
    required String ownerStateId,
    required bool isExit,
  }) {
    final args = <String>[
      if (b.to case final to?) 'target: ${_stateRef(to)}',
      if (b.entry case final entryPort?)
        'entry: ${_entryPortRef(b.to, entryPort)}',
      if (b.exit case final exitPort?)
        'exit: ${_exitPortRef(sourceStateId: ownerStateId, portName: exitPort, explicitOwner: b.owner, allowSelfOwner: !isExit)}',
      if (b.owner case final owner?) 'owner: ${_stateRef(owner)}',
      if (b.guard case final guard?) 'guard: ${_guardExpr(guard, .event)}',
      if (b.action case final action?) 'action: ${_actionExpr(action)}',
      if (isExit && b.kind == .external) 'kind: .external',
      if (b.history != .none) 'history: .${b.history.name}',
    ];
    return '.to(${args.join(', ')})';
  }

  List<String> _transitionArgParts(
    TransitionSpec t, {
    required String? sourceStateId,
    required _CallbackArity arity,
    bool includeGuard = true,
    bool isJoin = false,
  }) => [
    if (t.to case final to?) 'target: ${_stateRef(to)}',
    if (t.entry case final entryPort?)
      'entry: ${_entryPortRef(t.to, entryPort)}',
    if (t.exit case final exitPort?)
      'exit: ${_exitPortRef(sourceStateId: sourceStateId, portName: exitPort, explicitOwner: t.owner, isJoin: isJoin)}',
    if (t.owner case final owner?) 'owner: ${_stateRef(owner)}',
    if (includeGuard && t.guard != null)
      'guard: ${_guardExpr(t.guard!, arity)}',
    if (t.action case final action?) 'action: ${_actionExpr(action)}',
    if (t.kind == .external) 'kind: .external',
    if (t.history != .none) 'history: .${t.history.name}',
  ];

  String _stateRef(String stateId) => '.${_registerState(stateId)}';

  String _eventRef(String eventName) => '.${_registerEvent(eventName)}';

  String _entryPortRef(String? targetStateId, String portName) {
    if (targetStateId != null) {
      if (_entryEnumsByOwner[targetStateId] case final spec?) {
        final member = spec.registerPort(portName);
        return '${spec.enumName}.$member';
      }
    }
    for (final spec in _entryEnumsByOwner.values) {
      if (spec.memberByPortName[portName] case final member?) {
        return '${spec.enumName}.$member';
      }
    }
    return '.${_sanitizeLowerIdent(portName)}';
  }

  String _exitPortRef({
    required String? sourceStateId,
    required String portName,
    required String? explicitOwner,
    bool allowSelfOwner = false,
    bool isJoin = false,
  }) {
    if (explicitOwner != null) {
      if (_exitEnumsByOwner[explicitOwner] case final spec?) {
        final member = spec.registerPort(portName);
        return '${spec.enumName}.$member';
      }
    }
    if (allowSelfOwner && sourceStateId != null) {
      if (_exitEnumsByOwner[sourceStateId] case final spec?
          when spec.memberByPortName.containsKey(portName)) {
        return '${spec.enumName}.${spec.memberByPortName[portName]!}';
      }
    }
    if (sourceStateId != null) {
      final chain = isJoin
          ? (_joinAncestorsById[sourceStateId] ??
                _ancestorsByState[sourceStateId] ??
                const [])
          : (_ancestorsByState[sourceStateId] ?? const []);
      for (var i = chain.length - 1; i >= 0; i--) {
        final anc = chain[i];
        if (_exitEnumsByOwner[anc] case final spec?
            when spec.memberByPortName.containsKey(portName)) {
          return '${spec.enumName}.${spec.memberByPortName[portName]!}';
        }
      }
    }
    for (final spec in _exitEnumsByOwner.values) {
      if (spec.memberByPortName[portName] case final member?) {
        return '${spec.enumName}.$member';
      }
    }
    return '.${_sanitizeLowerIdent(portName)}';
  }

  String _guardExpr(String raw, _CallbackArity arity) {
    final trimmed = raw.trim();
    if (_resolvedGuardExprs[trimmed] case final rewritten?) {
      final params = arity == .zero ? '()' : '(_, _)';
      return '$params => $rewritten';
    }
    final norm = _stripConventionalCallbackReceiver(trimmed);
    if (_exprFieldMemberByRaw[norm] case final fieldMember?) {
      final params = arity == .zero ? '()' : '(_, _)';
      return '$params => hooks.$fieldMember';
    }
    final member =
        _guardMethodKeyToMember[norm] ?? _guardMethodKeyToMember[trimmed]!;
    return 'hooks.$member';
  }

  String _actionExpr(String raw) {
    final key = _stripConventionalCallbackReceiver(raw.trim());
    final member = _actionMethodKeyToMember[key]!;
    return 'hooks.$member';
  }

  String _activityExpr(String raw) {
    final key = _stripConventionalCallbackReceiver(raw.trim());
    final member = _activityMethodKeyToMember[key]!;
    return 'hooks.$member';
  }
}

// -----------------------------------------------------------------------------
// Guard expression tokenizer & type inference
// -----------------------------------------------------------------------------

enum _TokKind {
  ident,
  intLit,
  doubleLit,
  stringLit,
  boolLit,
  nullLit,
  lparen,
  rparen,
  bang,
  logicalOp, // &&, ||
  eqOp, // ==, !=
  relOp, // <, <=, >, >=
  addOp, // +, -
  mulOp, // *, /, ~/, %
  question,
  colon,
  eof,
}

final class _ExprTok {
  final _TokKind kind;
  final String text;

  const _ExprTok(this.kind, this.text);
}

final class _ParsedGuardExpr {
  final String _template;
  final List<String> _placeholderIdents;
  final Map<String, _InferredFieldType> inferredTypes;

  const _ParsedGuardExpr(
    this._template,
    this._placeholderIdents,
    this.inferredTypes,
  );

  String render(Map<String, String> memberByRawIdent) {
    var out = _template;
    for (var i = 0; i < _placeholderIdents.length; i++) {
      final raw = _placeholderIdents[i];
      final member = memberByRawIdent[raw] ?? raw;
      out = out.replaceAll('\x00HSM_ID_$i\x00', 'hooks.$member');
    }
    return out;
  }
}

_ParsedGuardExpr? _tryParseGuardExpression(String source) {
  final stripped = _stripConventionalReceiversInExpr(source);
  final tokens = _tokenizeGuardExpr(stripped);
  if (tokens == null || tokens.length <= 1) return null;
  final parser = _GuardExprParser(tokens);
  final expr = parser.parse();
  if (expr == null || !parser.atEnd) return null;
  if (parser.inferredTypes.isEmpty && !parser.sawLiteralBool) return null;
  return _ParsedGuardExpr(expr, parser.placeholderIdents, parser.inferredTypes);
}

List<_ExprTok>? _tokenizeGuardExpr(String source) {
  final tokens = <_ExprTok>[];
  var i = 0;
  final n = source.length;
  while (i < n) {
    final ch = source[i];
    if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') {
      i++;
      continue;
    }
    // Two-character operators.
    if (i + 1 < n) {
      final two = source.substring(i, i + 2);
      switch (two) {
        case '&&' || '||':
          tokens.add(_ExprTok(.logicalOp, two));
          i += 2;
          continue;
        case '==' || '!=':
          tokens.add(_ExprTok(.eqOp, two));
          i += 2;
          continue;
        case '<=' || '>=':
          tokens.add(_ExprTok(.relOp, two));
          i += 2;
          continue;
        case '~/':
          tokens.add(_ExprTok(.mulOp, two));
          i += 2;
          continue;
      }
    }
    // Single-character operators/delimiters.
    switch (ch) {
      case '(':
        tokens.add(const _ExprTok(.lparen, '('));
        i++;
        continue;
      case ')':
        tokens.add(const _ExprTok(.rparen, ')'));
        i++;
        continue;
      case '!':
        tokens.add(const _ExprTok(.bang, '!'));
        i++;
        continue;
      case '<' || '>':
        tokens.add(_ExprTok(.relOp, ch));
        i++;
        continue;
      case '+' || '-':
        tokens.add(_ExprTok(.addOp, ch));
        i++;
        continue;
      case '*' || '/' || '%':
        tokens.add(_ExprTok(.mulOp, ch));
        i++;
        continue;
      case '?':
        tokens.add(const _ExprTok(.question, '?'));
        i++;
        continue;
      case ':':
        tokens.add(const _ExprTok(.colon, ':'));
        i++;
        continue;
      case "'" || '"':
        final quote = ch;
        final start = i++;
        while (i < n && source[i] != quote) {
          if (source[i] == r'\') i++;
          i++;
        }
        if (i >= n) return null;
        i++;
        tokens.add(_ExprTok(.stringLit, source.substring(start, i)));
        continue;
    }
    // Numeric literal.
    if (_isDigit(ch)) {
      final start = i;
      var hasDot = false;
      while (i < n && _isDigit(source[i])) {
        i++;
      }
      if (i + 1 < n && source[i] == '.' && _isDigit(source[i + 1])) {
        hasDot = true;
        i++;
        while (i < n && _isDigit(source[i])) {
          i++;
        }
      }
      tokens.add(
        _ExprTok(hasDot ? .doubleLit : .intLit, source.substring(start, i)),
      );
      continue;
    }
    // Identifier / keyword.
    if (_isIdentStart(ch)) {
      final start = i++;
      while (i < n && _isIdentPart(source[i])) {
        i++;
      }
      final word = source.substring(start, i);
      if (word == 'true' || word == 'false') {
        tokens.add(_ExprTok(.boolLit, word));
      } else if (word == 'null') {
        tokens.add(_ExprTok(.nullLit, word));
      } else if (_dartReservedWords.contains(word)) {
        return null;
      } else {
        tokens.add(_ExprTok(.ident, word));
      }
      continue;
    }
    // Unrecognized token (e.g. dotted access, brackets, prose punctuation).
    return null;
  }
  tokens.add(const _ExprTok(.eof, ''));
  return tokens;
}

final class _ExprNode {
  final String code;
  final _InferredFieldType? type;
  final String? bareIdent;

  const _ExprNode(this.code, {this.type, this.bareIdent});
}

final class _GuardExprParser {
  final List<_ExprTok> tokens;
  int pos = 0;
  final List<String> placeholderIdents = [];
  final Map<String, _InferredFieldType> inferredTypes = {};
  bool sawLiteralBool = false;

  _GuardExprParser(this.tokens);

  _ExprTok get _cur => tokens[pos];
  bool get atEnd => _cur.kind == .eof;

  String? parse() {
    final node = _parseTernary();
    if (node == null || !atEnd) return null;
    if (node.bareIdent case final id?) {
      _recordType(id, .boolType);
    }
    // Require the whole expression to evaluate to bool (not e.g. `a + b`).
    if (node.type != null && node.type != .boolType) return null;
    return node.code;
  }

  _ExprNode? _parseTernary() {
    final cond = _parseLogicalOr();
    if (cond == null) return null;
    if (_cur.kind != .question) return cond;
    if (cond.bareIdent case final id?) _recordType(id, .boolType);
    pos++;
    final thenExpr = _parseTernary();
    if (thenExpr == null || _cur.kind != .colon) return null;
    pos++;
    final elseExpr = _parseTernary();
    if (elseExpr == null) return null;
    if (thenExpr.bareIdent case final id?) {
      _recordType(id, elseExpr.type ?? .boolType);
    }
    if (elseExpr.bareIdent case final id?) {
      _recordType(id, thenExpr.type ?? .boolType);
    }
    return _ExprNode(
      '${cond.code} ? ${thenExpr.code} : ${elseExpr.code}',
      type: thenExpr.type ?? elseExpr.type ?? .boolType,
    );
  }

  _ExprNode? _parseLogicalOr() {
    var left = _parseLogicalAnd();
    if (left == null) return null;
    while (_cur.kind == .logicalOp && _cur.text == '||') {
      if (left!.bareIdent case final id?) _recordType(id, .boolType);
      pos++;
      final right = _parseLogicalAnd();
      if (right == null) return null;
      if (right.bareIdent case final id?) _recordType(id, .boolType);
      left = _ExprNode('${left.code} || ${right.code}', type: .boolType);
    }
    return left;
  }

  _ExprNode? _parseLogicalAnd() {
    var left = _parseEquality();
    if (left == null) return null;
    while (_cur.kind == .logicalOp && _cur.text == '&&') {
      if (left!.bareIdent case final id?) _recordType(id, .boolType);
      pos++;
      final right = _parseEquality();
      if (right == null) return null;
      if (right.bareIdent case final id?) _recordType(id, .boolType);
      left = _ExprNode('${left.code} && ${right.code}', type: .boolType);
    }
    return left;
  }

  _ExprNode? _parseEquality() {
    final left = _parseRelational();
    if (left == null) return null;
    if (_cur.kind == .eqOp) {
      final op = _cur.text;
      pos++;
      final right = _parseRelational();
      if (right == null) return null;
      final inferred = _inferEqualityPairType(left.type, right.type);
      if (left.bareIdent case final id?) _recordType(id, inferred);
      if (right.bareIdent case final id?) _recordType(id, inferred);
      return _ExprNode('${left.code} $op ${right.code}', type: .boolType);
    }
    return left;
  }

  _ExprNode? _parseRelational() {
    final left = _parseAdditive();
    if (left == null) return null;
    if (_cur.kind == .relOp) {
      final op = _cur.text;
      pos++;
      final right = _parseAdditive();
      if (right == null) return null;
      final numericType =
          (left.type == .doubleType || right.type == .doubleType)
          ? _InferredFieldType.doubleType
          : _InferredFieldType.intType;
      if (left.bareIdent case final id?) _recordType(id, numericType);
      if (right.bareIdent case final id?) _recordType(id, numericType);
      return _ExprNode('${left.code} $op ${right.code}', type: .boolType);
    }
    return left;
  }

  _ExprNode? _parseAdditive() {
    var left = _parseMultiplicative();
    if (left == null) return null;
    while (_cur.kind == .addOp) {
      final op = _cur.text;
      pos++;
      final right = _parseMultiplicative();
      if (right == null) return null;
      final numType = (left!.type == .doubleType || right.type == .doubleType)
          ? _InferredFieldType.doubleType
          : _InferredFieldType.intType;
      if (left.bareIdent case final id?) _recordType(id, numType);
      if (right.bareIdent case final id?) _recordType(id, numType);
      left = _ExprNode('${left.code} $op ${right.code}', type: numType);
    }
    return left;
  }

  _ExprNode? _parseMultiplicative() {
    var left = _parseUnary();
    if (left == null) return null;
    while (_cur.kind == .mulOp) {
      final op = _cur.text;
      pos++;
      final right = _parseUnary();
      if (right == null) return null;
      final numType = (left!.type == .doubleType || right.type == .doubleType)
          ? _InferredFieldType.doubleType
          : _InferredFieldType.intType;
      if (left.bareIdent case final id?) _recordType(id, numType);
      if (right.bareIdent case final id?) _recordType(id, numType);
      final outType = op == '/' ? _InferredFieldType.doubleType : numType;
      left = _ExprNode('${left.code} $op ${right.code}', type: outType);
    }
    return left;
  }

  _ExprNode? _parseUnary() {
    if (_cur.kind == .bang) {
      pos++;
      final operand = _parseUnary();
      if (operand == null) return null;
      if (operand.bareIdent case final id?) _recordType(id, .boolType);
      return _ExprNode('!${operand.code}', type: .boolType);
    }
    if (_cur.kind == .addOp && _cur.text == '-') {
      pos++;
      final operand = _parseUnary();
      if (operand == null) return null;
      final numType = operand.type == .doubleType
          ? _InferredFieldType.doubleType
          : _InferredFieldType.intType;
      if (operand.bareIdent case final id?) _recordType(id, numType);
      return _ExprNode('-${operand.code}', type: numType);
    }
    return _parsePrimary();
  }

  _ExprNode? _parsePrimary() {
    final tok = _cur;
    switch (tok.kind) {
      case .ident:
        pos++;
        final idx = placeholderIdents.length;
        placeholderIdents.add(tok.text);
        return _ExprNode('\x00HSM_ID_$idx\x00', bareIdent: tok.text);
      case .intLit:
        pos++;
        return _ExprNode(tok.text, type: .intType);
      case .doubleLit:
        pos++;
        return _ExprNode(tok.text, type: .doubleType);
      case .stringLit:
        pos++;
        return _ExprNode(tok.text, type: .stringType);
      case .boolLit:
        pos++;
        sawLiteralBool = true;
        return _ExprNode(tok.text, type: .boolType);
      case .nullLit:
        pos++;
        return const _ExprNode('null');
      case .lparen:
        pos++;
        final inner = _parseTernary();
        if (inner == null || _cur.kind != .rparen) return null;
        pos++;
        return _ExprNode('(${inner.code})', type: inner.type);
      default:
        return null;
    }
  }

  _InferredFieldType _inferEqualityPairType(
    _InferredFieldType? a,
    _InferredFieldType? b,
  ) {
    if (a != null) return a;
    if (b != null) return b;
    return .intType;
  }

  void _recordType(String ident, _InferredFieldType type) {
    final existing = inferredTypes[ident];
    inferredTypes[ident] = existing == null
        ? type
        : _mergeFieldTypes(existing, type);
  }
}

_InferredFieldType _mergeFieldTypes(
  _InferredFieldType a,
  _InferredFieldType b,
) {
  if (a == b) return a;
  if (a == .doubleType || b == .doubleType) return .doubleType;
  if (a == .intType || b == .intType) return .intType;
  if (a == .stringType || b == .stringType) return .stringType;
  return .boolType;
}

// -----------------------------------------------------------------------------
// Identifier & literal helpers
// -----------------------------------------------------------------------------

String _formatDurationExpr(Duration d) {
  final us = d.inMicroseconds;
  if (us == 0) return 'Duration.zero';
  if (us % Duration.microsecondsPerDay == 0) {
    return 'const Duration(days: ${d.inDays})';
  }
  if (us % Duration.microsecondsPerHour == 0) {
    return 'const Duration(hours: ${d.inHours})';
  }
  if (us % Duration.microsecondsPerMinute == 0) {
    return 'const Duration(minutes: ${d.inMinutes})';
  }
  if (us % Duration.microsecondsPerSecond == 0) {
    return 'const Duration(seconds: ${d.inSeconds})';
  }
  if (us % Duration.microsecondsPerMillisecond == 0) {
    return 'const Duration(milliseconds: ${d.inMilliseconds})';
  }
  return 'const Duration(microseconds: $us)';
}

String _dartStringLiteral(String value) {
  final escaped = value
      .replaceAll(r'\', r'\\')
      .replaceAll("'", r"\'")
      .replaceAll(r'$', r'\$')
      .replaceAll('\n', r'\n')
      .replaceAll('\r', r'\r');
  return "'$escaped'";
}

bool _isValidDartIdent(String s) =>
    _validDartIdentPattern.hasMatch(s) && !_dartReservedWords.contains(s);

final _validDartIdentPattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');

final _conventionalCallbackReceiverPattern = RegExp(
  r'^(?:(?:hooks|customHooks|_hooks|context|ctx|this)\.)+([A-Za-z_][A-Za-z0-9_]*)$',
);

final _conventionalExprReceiverPrefix = RegExp(
  r'(?:(?:hooks|customHooks|_hooks|context|ctx|this)\.)+',
);

String _stripConventionalCallbackReceiver(String raw) {
  final trimmed = raw.trim();
  final match = _conventionalCallbackReceiverPattern.firstMatch(trimmed);
  return match != null ? match.group(1)! : trimmed;
}

String _stripConventionalReceiversInExpr(String expr) {
  final buf = StringBuffer();
  var i = 0;
  final n = expr.length;
  while (i < n) {
    final ch = expr[i];
    if (ch == "'" || ch == '"') {
      final quote = ch;
      buf.write(ch);
      i++;
      while (i < n && expr[i] != quote) {
        if (expr[i] == r'\' && i + 1 < n) {
          buf.write(expr[i]);
          buf.write(expr[i + 1]);
          i += 2;
          continue;
        }
        buf.write(expr[i]);
        i++;
      }
      if (i < n) {
        buf.write(expr[i]);
        i++;
      }
      continue;
    }
    final prevOk =
        i == 0 ||
        (expr[i - 1] != '.' &&
            !_isIdentPart(expr[i - 1]) &&
            expr[i - 1] != r'$');
    if (prevOk) {
      final match = _conventionalExprReceiverPrefix.matchAsPrefix(expr, i);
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

String _sanitizePublicHookIdent(String raw, {required String fallback}) {
  final strippedReceiver = _stripConventionalCallbackReceiver(raw);
  if (_validDartIdentPattern.hasMatch(strippedReceiver)) {
    final noLeadingUnderscores = strippedReceiver.replaceFirst(
      RegExp(r'^_+'),
      '',
    );
    if (noLeadingUnderscores.isEmpty || _isDigit(noLeadingUnderscores[0])) {
      return '$fallback$noLeadingUnderscores';
    }
    if (_dartReservedWords.contains(noLeadingUnderscores)) {
      return '${noLeadingUnderscores}Hook';
    }
    return noLeadingUnderscores;
  }
  final lower = _sanitizeLowerIdent(
    strippedReceiver,
    fallback: fallback,
  ).replaceFirst(RegExp(r'^_+'), '');
  if (lower.isEmpty || _isDigit(lower[0])) return '$fallback$lower';
  if (_dartReservedWords.contains(lower)) return '${lower}Hook';
  return lower;
}

String _uniqueCamelIdent(String candidate, Set<String> used) {
  if (used.add(candidate)) return candidate;
  var suffix = 2;
  while (!used.add('$candidate$suffix')) {
    suffix++;
  }
  return '$candidate$suffix';
}

String _sanitizeLowerIdent(String raw, {String fallback = 'item'}) {
  final trimmed = raw.trim();
  if (_isValidDartIdent(trimmed)) {
    return trimmed;
  }
  final parts = _splitWords(trimmed);
  if (parts.isEmpty) return fallback;
  final buf = StringBuffer();
  for (var i = 0; i < parts.length; i++) {
    final part = parts[i];
    if (i == 0) {
      buf.write(part[0].toLowerCase());
      buf.write(part.substring(1));
    } else {
      buf.write(part[0].toUpperCase());
      buf.write(part.substring(1));
    }
  }
  var result = '$buf';
  if (result.isEmpty || _isDigit(result[0])) {
    result = '$fallback$result';
  }
  if (_dartReservedWords.contains(result)) {
    result = '$result\$';
  }
  return result;
}

String _sanitizePascalIdent(String raw, {String fallback = 'StateMachine'}) {
  final parts = _splitWords(raw.trim());
  if (parts.isEmpty) return fallback;
  final buf = StringBuffer();
  for (final part in parts) {
    buf.write(part[0].toUpperCase());
    buf.write(part.substring(1));
  }
  var result = '$buf';
  if (result.isEmpty || _isDigit(result[0])) {
    result = '$fallback$result';
  }
  if (_dartReservedWords.contains(result)) {
    result = '$result\$';
  }
  return result;
}

List<String> _splitWords(String raw) {
  final matches = RegExp(r'[A-Za-z0-9]+').allMatches(raw);
  return [for (final m in matches) m.group(0)!];
}

String _uniqueIdent(String candidate, Set<String> used) {
  if (used.add(candidate)) return candidate;
  var suffix = 2;
  while (!used.add('${candidate}_$suffix')) {
    suffix++;
  }
  return '${candidate}_$suffix';
}

bool _isDigit(String ch) {
  final c = ch.codeUnitAt(0);
  return c >= 48 && c <= 57;
}

bool _isIdentStart(String ch) {
  final c = ch.codeUnitAt(0);
  return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95;
}

bool _isIdentPart(String ch) => _isIdentStart(ch) || _isDigit(ch);

const _dartReservedWords = {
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
