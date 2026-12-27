import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hsm_diagram/hsm_diagram.dart';

import 'hsm_yaml.dart';
import 'studio_diagnostic.dart';

/// Fixed pool of real Dart enum values backing arbitrary YAML `EntryPoint` and
/// `ExitPoint` port names when compiling into `hierarchical_state_machine` 4.0.
enum _PortSlot {
  p0,
  p1,
  p2,
  p3,
  p4,
  p5,
  p6,
  p7,
  p8,
  p9,
  p10,
  p11,
  p12,
  p13,
  p14,
  p15,
  p16,
  p17,
  p18,
  p19,
  p20,
  p21,
  p22,
  p23,
  p24,
  p25,
  p26,
  p27,
  p28,
  p29,
  p30,
  p31,
  p32,
  p33,
  p34,
  p35,
  p36,
  p37,
  p38,
  p39,
  p40,
  p41,
  p42,
  p43,
  p44,
  p45,
  p46,
  p47,
  p48,
  p49,
  p50,
  p51,
  p52,
  p53,
  p54,
  p55,
  p56,
  p57,
  p58,
  p59,
  p60,
  p61,
  p62,
  p63,
  p64,
  p65,
  p66,
  p67,
  p68,
  p69,
  p70,
  p71,
  p72,
  p73,
  p74,
  p75,
  p76,
  p77,
  p78,
  p79,
  p80,
  p81,
  p82,
  p83,
  p84,
  p85,
  p86,
  p87,
  p88,
  p89,
  p90,
  p91,
  p92,
  p93,
  p94,
  p95,
  p96,
  p97,
  p98,
  p99,
  p100,
  p101,
  p102,
  p103,
  p104,
  p105,
  p106,
  p107,
  p108,
  p109,
  p110,
  p111,
  p112,
  p113,
  p114,
  p115,
  p116,
  p117,
  p118,
  p119,
  p120,
  p121,
  p122,
  p123,
  p124,
  p125,
  p126,
  p127,
}

/// Parses a `.hsm.yaml` relative timer duration token (such as `30s`, `500ms`,
/// `2m`, `1h`, `2d`, or `75us`) into a [Duration], returning `null` if invalid.
Duration? parseHsmDuration(String raw) {
  final match = _durationPattern.firstMatch(raw.trim());
  if (match == null) return null;
  final value = int.tryParse(match.group(1)!);
  if (value == null || value < 0) return null;
  return switch (match.group(2)!) {
    'us' => Duration(microseconds: value),
    'ms' => Duration(milliseconds: value),
    's' => Duration(seconds: value),
    'm' => Duration(minutes: value),
    'h' => Duration(hours: value),
    'd' => Duration(days: value),
    _ => null,
  };
}

final _durationPattern = RegExp(r'^(\d+)(us|ms|s|m|h|d)$');

/// Result of compiling an [HsmDocument] into an HSM 4.0 [MachineBlueprint].
final class CompiledHsmBlueprint {
  /// The constructed HSM 4.0 blueprint.
  final MachineBlueprint<String, String> blueprint;

  /// The compiled runnable [Machine], or `null` when [diagnostics] contains
  /// compile errors.
  final Machine<String, String>? machine;

  /// Source-located compile and structural diagnostics.
  final List<StudioDiagnostic> diagnostics;

  final Map<Enum, String> _slotToPort;

  /// Creates a [CompiledHsmBlueprint].
  CompiledHsmBlueprint({
    required this.blueprint,
    required this.machine,
    required this.diagnostics,
    required Map<Enum, String> slotToPort,
  }) : _slotToPort = Map.unmodifiable(slotToPort);

  /// Formats a synthesized border port enum back to its original YAML port name.
  String formatPort(Enum port) => _slotToPort[port] ?? port.name;

  /// Encodes [blueprint] back into `.hsm.yaml` via [HsmYamlExtension.toHsmYaml]
  /// preserving original border port names.
  String toHsmYaml({HsmYamlDirection? direction, String? machineName}) =>
      blueprint.toHsmYaml(
        direction: direction,
        machineName: machineName,
        formatPort: formatPort,
      );
}

/// Compiles an [HsmDocument] into a real `hierarchical_state_machine` 4.0
/// [PortMachineBlueprint] using synthesized no-op closures keyed by symbol
/// name, running full HSM 4.0 semantic validation (orthogonal Fork/Join checks,
/// LCA transition validity, EntryPoint/ExitPoint ownership, History & Final
/// constraints).
final class HsmBlueprintCompiler {
  /// Creates an [HsmBlueprintCompiler].
  const HsmBlueprintCompiler();

  /// Compiles [document] into a [CompiledHsmBlueprint] containing the HSM 4.0
  /// blueprint, compiled [Machine] (when valid), port name translator, and
  /// source-located [StudioDiagnostic]s.
  CompiledHsmBlueprint compileBlueprint(
    HsmDocument document, {
    SourceSpanIndex spanIndex = SourceSpanIndex.empty,
  }) {
    final session = _CompileSession(spanIndex);
    final blueprint = session.buildBlueprint(document);
    final (machine, errors) = blueprint.compile();
    for (final error in errors) {
      session.recordValidationError(error);
    }
    return CompiledHsmBlueprint(
      blueprint: blueprint,
      machine: machine,
      diagnostics: List.unmodifiable(session.diagnostics),
      slotToPort: session._slotToPort,
    );
  }

  /// Compiles [document] against HSM 4.0 and returns source-located
  /// [StudioDiagnostic] findings for any compile or structural errors.
  List<StudioDiagnostic> validate(
    HsmDocument document,
    SourceSpanIndex spanIndex,
  ) => compileBlueprint(document, spanIndex: spanIndex).diagnostics;
}

final class _CompileSession {
  final SourceSpanIndex spanIndex;
  final List<StudioDiagnostic> diagnostics = [];

  final Map<String, _PortSlot> _portToSlot = {};
  final Map<_PortSlot, String> _slotToPort = {};
  final Map<String, StateFunction> _stateCallbacks = {};
  final Map<String, ActivityFunction> _activityCallbacks = {};
  final Map<String, GuardFunction<String?, Object?>> _eventGuards = {};
  final Map<String, ActionFunction<String?, Object?>> _eventActions = {};
  final Map<String, bool Function()> _simpleGuards = {};
  final Map<String, void Function()> _simpleActions = {};

  static const _rootId = '__hsm_root__';
  static const _missingTargetSentinel = '__hsm_missing__';

  _CompileSession(this.spanIndex);

  PortMachineBlueprint<String, String, _PortSlot, _PortSlot> buildBlueprint(
    HsmDocument doc,
  ) {
    final rootChildren = doc.isParallelRoot ? doc.regions : doc.states;
    final children = [
      for (final MapEntry(:key, :value) in rootChildren.entries)
        _buildNode(key, value),
    ];

    final root = doc.isParallelRoot
        ? PortBasicBlueprint<String, String, _PortSlot, _PortSlot>.parallel(
            id: _rootId,
            entry: _stateFn(doc.entry),
            doActivity: _activityFn(doc.doActivity),
            exit: _stateFn(doc.exit),
            defer: {...doc.defer},
            on: _buildOnMap(doc.on),
            after: _buildAfterList(SourceKeys.rootPath, doc.after),
            completion: _buildCompletionList(doc.completion),
            children: children,
          )
        : PortBasicBlueprint<String, String, _PortSlot, _PortSlot>.composite(
            id: _rootId,
            initial: doc.initial,
            initialAction: _stateFn(doc.initialAction),
            entry: _stateFn(doc.entry),
            doActivity: _activityFn(doc.doActivity),
            exit: _stateFn(doc.exit),
            defer: {...doc.defer},
            on: _buildOnMap(doc.on),
            after: _buildAfterList(SourceKeys.rootPath, doc.after),
            completion: _buildCompletionList(doc.completion),
            children: children,
          );

    return PortMachineBlueprint<String, String, _PortSlot, _PortSlot>(
      name: doc.machine ?? 'StateMachine',
      root: root,
    );
  }

  PortBasicBlueprint<String, String, _PortSlot, _PortSlot> _buildNode(
    String id,
    StateNode node,
  ) => switch (node.effectiveType) {
    .composite => _buildComposite(id, node),
    .parallel => _buildParallel(id, node),
    .choice => _buildChoice(id, node),
    .junction => _buildJunction(id, node),
    .fork => _buildFork(id, node),
    .join => _buildJoin(id, node),
    .finish => PortBasicBlueprint.finish(id: id),
    .terminate => PortBasicBlueprint.terminate(id: id),
  };

  PortBasicBlueprint<String, String, _PortSlot, _PortSlot> _buildComposite(
    String id,
    StateNode node,
  ) {
    final path = spanIndex.qualifiedPathByStateId[id] ?? id;
    return PortBasicBlueprint.composite(
      id: id,
      initial: node.initial,
      initialAction: _stateFn(node.initialAction),
      shallowHistoryDefault: _buildHistoryDefault(node.shallowHistoryDefault),
      deepHistoryDefault: _buildHistoryDefault(node.deepHistoryDefault),
      entry: _stateFn(node.entry),
      doActivity: _activityFn(node.doActivity),
      exit: _stateFn(node.exit),
      defer: {...node.defer},
      entryPoints: _buildBorderMap(node.entryPoints, isExit: false),
      exitPoints: _buildBorderMap(node.exitPoints, isExit: true),
      on: _buildOnMap(node.on),
      after: _buildAfterList(path, node.after),
      completion: _buildCompletionList(node.completion),
      children: [
        for (final MapEntry(:key, :value) in node.states.entries)
          _buildNode(key, value),
      ],
    );
  }

  PortBasicBlueprint<String, String, _PortSlot, _PortSlot> _buildParallel(
    String id,
    StateNode node,
  ) {
    final path = spanIndex.qualifiedPathByStateId[id] ?? id;
    return PortBasicBlueprint.parallel(
      id: id,
      entry: _stateFn(node.entry),
      doActivity: _activityFn(node.doActivity),
      exit: _stateFn(node.exit),
      defer: {...node.defer},
      entryPoints: _buildBorderMap(node.entryPoints, isExit: false),
      exitPoints: _buildBorderMap(node.exitPoints, isExit: true),
      on: _buildOnMap(node.on),
      after: _buildAfterList(path, node.after),
      completion: _buildCompletionList(node.completion),
      children: [
        for (final MapEntry(:key, :value) in node.regions.entries)
          _buildNode(key, value),
      ],
    );
  }

  PortBasicBlueprint<String, String, _PortSlot, _PortSlot> _buildChoice(
    String id,
    StateNode node,
  ) {
    final fallback = node.elseBranch;
    if (fallback == null) {
      final stateKey = spanIndex.stateSourceKey(id);
      _addAtKey(
        severity: .error,
        message: 'Choice pseudostate "$id" must define an "else" fallback.',
        sourceKey: stateKey,
      );
    }
    return PortBasicBlueprint.choice(
      id: id,
      transitions: [for (final b in node.branches) _buildTransition(b)],
      defaultTransition: fallback != null
          ? _buildDefaultTransition(fallback)
          : const PortDefaultTransitionBlueprint.to(
              target: _missingTargetSentinel,
            ),
    );
  }

  PortBasicBlueprint<String, String, _PortSlot, _PortSlot> _buildJunction(
    String id,
    StateNode node,
  ) => PortBasicBlueprint.junction(
    id: id,
    transitions: [for (final b in node.branches) _buildTransition(b)],
    defaultTransition: node.elseBranch == null
        ? null
        : _buildDefaultTransition(node.elseBranch!),
  );

  PortBasicBlueprint<String, String, _PortSlot, _PortSlot> _buildFork(
    String id,
    StateNode node,
  ) => PortBasicBlueprint.fork(
    id: id,
    transitions: [
      for (final t in node.targets)
        PortForkTransitionBlueprint.to(
          target: t.to ?? _missingTargetSentinel,
          entry: _portSlot(t.entry),
          action: _eventActionFn(t.action),
          history: _mapHistory(t.history),
        ),
    ],
  );

  PortBasicBlueprint<String, String, _PortSlot, _PortSlot> _buildJoin(
    String id,
    StateNode node,
  ) => PortBasicBlueprint.join(
    id: id,
    transitions: _buildCompletionList(node.branches) ?? const [],
    defaultTransition: node.elseBranch == null
        ? null
        : PortDefaultCompletionBlueprint.to(
            target: node.elseBranch!.to,
            entry: _portSlot(node.elseBranch!.entry),
            exit: _portSlot(node.elseBranch!.exit),
            owner: node.elseBranch!.owner,
            action: _simpleActionFn(node.elseBranch!.action),
            kind: _mapKind(node.elseBranch!.kind),
            history: _mapHistory(node.elseBranch!.history),
          ),
  );

  Map<String, PortTransitionBlueprint<String, String, _PortSlot, _PortSlot>>?
  _buildOnMap(Map<String, List<TransitionSpec>> on) {
    if (on.isEmpty) return null;
    final result =
        <
          String,
          PortTransitionBlueprint<String, String, _PortSlot, _PortSlot>
        >{};
    for (final MapEntry(:key, :value) in on.entries) {
      if (value.isEmpty) continue;
      result[key] = value.length == 1
          ? _buildTransition(value.single)
          : PortTransitionBlueprint.any([
              for (final b in value) _buildTransition(b),
            ]);
    }
    return result;
  }

  PortTransitionBlueprint<String, String, _PortSlot, _PortSlot>
  _buildTransition(TransitionSpec t) => PortTransitionBlueprint.to(
    target: t.to,
    entry: _portSlot(t.entry),
    exit: _portSlot(t.exit),
    owner: t.owner,
    guard: _eventGuardFn(t.guard),
    action: _eventActionFn(t.action),
    kind: _mapKind(t.kind),
    history: _mapHistory(t.history),
  );

  PortDefaultTransitionBlueprint<String, String, _PortSlot, _PortSlot>
  _buildDefaultTransition(TransitionSpec t) =>
      PortDefaultTransitionBlueprint.to(
        target: t.to,
        entry: _portSlot(t.entry),
        exit: _portSlot(t.exit),
        owner: t.owner,
        action: _eventActionFn(t.action),
        kind: _mapKind(t.kind),
        history: _mapHistory(t.history),
      );

  Map<
    _PortSlot,
    PortBorderTransitionBlueprint<String, String, _PortSlot, _PortSlot>
  >
  _buildBorderMap(Map<String, BorderSpec> ports, {required bool isExit}) {
    if (ports.isEmpty) return const {};
    final out =
        <
          _PortSlot,
          PortBorderTransitionBlueprint<String, String, _PortSlot, _PortSlot>
        >{};
    for (final MapEntry(:key, :value) in ports.entries) {
      final slot = _portSlot(key);
      if (slot == null) continue;
      out[slot] = _buildBorderSpec(value, isExit: isExit);
    }
    return out;
  }

  PortBorderTransitionBlueprint<String, String, _PortSlot, _PortSlot>
  _buildBorderSpec(BorderSpec spec, {required bool isExit}) {
    if (spec.isDefaultEntry) {
      return const PortBorderTransitionBlueprint.defaultEntry();
    }
    if (spec.branches.length == 1) {
      return _buildBorderBranch(spec.branches.single, isExit: isExit);
    }
    return PortBorderTransitionBlueprint.any([
      for (final b in spec.branches) _buildBorderBranch(b, isExit: isExit),
    ]);
  }

  PortBorderTransitionBlueprint<String, String, _PortSlot, _PortSlot>
  _buildBorderBranch(TransitionSpec b, {required bool isExit}) =>
      PortBorderTransitionBlueprint.to(
        target: b.to,
        entry: _portSlot(b.entry),
        exit: _portSlot(b.exit),
        owner: b.owner,
        guard: _eventGuardFn(b.guard),
        action: _eventActionFn(b.action),
        kind: isExit ? null : (b.kind == .external ? .external : null),
        history: _mapHistory(b.history),
      );

  List<PortAfterBlueprint<String, _PortSlot, _PortSlot>>? _buildAfterList(
    String statePath,
    List<AfterSpec> afterList,
  ) {
    if (afterList.isEmpty) return null;
    final out = <PortAfterBlueprint<String, _PortSlot, _PortSlot>>[];
    for (final spec in afterList) {
      final parsed = parseHsmDuration(spec.duration);
      if (parsed == null) {
        _addAtKey(
          severity: .error,
          message:
              'Invalid timer duration "${spec.duration}". Expected e.g. '
              '500ms, 30s, 2m, 1h, or 1d.',
          sourceKey: SourceKeys.after(statePath, spec.duration),
        );
        continue;
      }
      final t = spec.transition;
      out.add(
        PortAfterBlueprint.to(
          duration: parsed,
          target: t.to,
          entry: _portSlot(t.entry),
          exit: _portSlot(t.exit),
          owner: t.owner,
          guard: _simpleGuardFn(t.guard),
          action: _simpleActionFn(t.action),
          kind: _mapKind(t.kind),
          history: _mapHistory(t.history),
        ),
      );
    }
    return out.isEmpty ? null : out;
  }

  List<PortCompletionBlueprint<String, _PortSlot, _PortSlot>>?
  _buildCompletionList(List<TransitionSpec> list) {
    if (list.isEmpty) return null;
    return [
      for (final t in list)
        PortCompletionBlueprint.to(
          target: t.to,
          entry: _portSlot(t.entry),
          exit: _portSlot(t.exit),
          owner: t.owner,
          guard: _simpleGuardFn(t.guard),
          action: _simpleActionFn(t.action),
          kind: _mapKind(t.kind),
          history: _mapHistory(t.history),
        ),
    ];
  }

  PortHistoryDefaultBlueprint<String, _PortSlot>? _buildHistoryDefault(
    HistoryDefaultSpec? spec,
  ) {
    if (spec == null) return null;
    return PortHistoryDefaultBlueprint.to(
      target: spec.to,
      entry: _portSlot(spec.entry),
      action: _stateFn(spec.action),
    );
  }

  void recordValidationError(ValidationError error) {
    if (error.message.contains(_missingTargetSentinel)) return;
    final cleanMsg = _rewritePortNames(error.message);
    final (stateId, portName) = _extractErrorOwner(error);
    final sourceKey = _resolveErrorSourceKey(stateId, portName);
    _addAtKey(severity: .error, message: cleanMsg, sourceKey: sourceKey);
  }

  (String?, String?) _extractErrorOwner(ValidationError error) =>
      switch (error) {
        DuplicateStateIdError<dynamic>(:final id) => ('$id', null),
        MissingStateError<dynamic>(:final sourceId) => ('$sourceId', null),
        InvalidInitialStateError<dynamic>(:final parentId) => (
          '$parentId',
          null,
        ),
        InvalidRegionError<dynamic>(:final childId, :final parallelId) => (
          childId == null ? '$parallelId' : '$childId',
          null,
        ),
        ForkValidationError<dynamic>(:final forkId) => ('$forkId', null),
        JoinValidationError<dynamic>(:final joinId) => ('$joinId', null),
        TransitionError<dynamic>(:final baseId) => ('$baseId', null),
        BorderPointValidationError<dynamic>(:final ownerId, :final port) => (
          '$ownerId',
          port is _PortSlot ? _slotToPort[port] : port?.name,
        ),
        InvalidRootError() => (null, null),
      };

  String? _resolveErrorSourceKey(String? stateId, String? portName) {
    if (stateId == null || stateId == _rootId) return null;
    final path = spanIndex.qualifiedPathByStateId[stateId];
    if (path == null) return null;
    if (portName != null) {
      final entryKey = SourceKeys.entryPoint(path, portName);
      if (spanIndex.entries.containsKey(entryKey)) return entryKey;
      final exitKey = SourceKeys.exitPoint(path, portName);
      if (spanIndex.entries.containsKey(exitKey)) return exitKey;
    }
    return SourceKeys.state(path);
  }

  void _addAtKey({
    required DiagnosticSeverity severity,
    required String message,
    required String? sourceKey,
  }) {
    final span = sourceKey == null ? null : spanIndex.lookup(sourceKey);
    diagnostics.add(
      StudioDiagnostic(
        severity: severity,
        message: message,
        line: span?.keyLine ?? 0,
        column: span?.column ?? 0,
        startOffset: span?.startOffset ?? 0,
        endOffset: span?.endOffset ?? 0,
        sourceKey: sourceKey,
        source: 'hsm',
      ),
    );
  }

  _PortSlot? _portSlot(String? name) {
    if (name == null || name.isEmpty) return null;
    final existing = _portToSlot[name];
    if (existing != null) return existing;
    final nextIdx = _portToSlot.length;
    if (nextIdx >= _PortSlot.values.length) return null;
    final slot = _PortSlot.values[nextIdx];
    _portToSlot[name] = slot;
    _slotToPort[slot] = name;
    return slot;
  }

  String _rewritePortNames(String message) {
    var result = message;
    for (final MapEntry(key: slot, value: name) in _slotToPort.entries) {
      result = result
          .replaceAll('::${slot.name}', '::$name')
          .replaceAll('"${slot.name}"', '"$name"')
          .replaceAll("'${slot.name}'", "'$name'");
    }
    return result.replaceAll(_rootId, 'root');
  }

  StateFunction? _stateFn(String? name) {
    if (name == null || name.isEmpty) return null;
    return _stateCallbacks.putIfAbsent(name, () => () {});
  }

  ActivityFunction? _activityFn(String? name) {
    if (name == null || name.isEmpty) return null;
    return _activityCallbacks.putIfAbsent(name, () => (_) async {});
  }

  GuardFunction<String?, Object?>? _eventGuardFn(String? name) {
    if (name == null || name.isEmpty) return null;
    return _eventGuards.putIfAbsent(
      name,
      () =>
          (_, _) => true,
    );
  }

  ActionFunction<String?, Object?>? _eventActionFn(String? name) {
    if (name == null || name.isEmpty) return null;
    return _eventActions.putIfAbsent(name, () => (_, _) {});
  }

  bool Function()? _simpleGuardFn(String? name) {
    if (name == null || name.isEmpty) return null;
    return _simpleGuards.putIfAbsent(
      name,
      () =>
          () => true,
    );
  }

  void Function()? _simpleActionFn(String? name) {
    if (name == null || name.isEmpty) return null;
    return _simpleActions.putIfAbsent(name, () => () {});
  }

  TransitionKind _mapKind(EdgeKind kind) => switch (kind) {
    .local => .local,
    .external => .external,
  };

  HistoryType _mapHistory(HistoryKind history) => switch (history) {
    .none => .none,
    .shallow => .shallow,
    .deep => .deep,
  };
}
