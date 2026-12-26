import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hsm_diagram/hsm_diagram.dart';

import 'yaml_writer.dart';

/// Formatting and callback-labeling options for [BlueprintExporter].
final class BlueprintExportOptions<S, E> {
  /// Optional formatter converting state IDs of type [S] into YAML state keys.
  ///
  /// Defaults to `Enum.name` for enums and string interpolation otherwise.
  final String Function(S id)? stateIdFormatter;

  /// Optional formatter converting events of type [E] into YAML event keys.
  final String Function(E event)? eventFormatter;

  /// Optional formatter converting border port enums into YAML port keys.
  final String Function(Enum port)? portFormatter;

  /// Optional mapping from callback function references (guards, actions,
  /// entry/exit/doActivity closures) to display labels.
  final Map<Object, String> callbackNames;

  /// Optional mapping from state IDs to header color overrides.
  final Map<S, String> stateColors;

  /// Creates [BlueprintExportOptions].
  const BlueprintExportOptions({
    this.stateIdFormatter,
    this.eventFormatter,
    this.portFormatter,
    this.callbackNames = const {},
    this.stateColors = const {},
  });

  /// Formats [id] into a string state key.
  String formatState(S id) {
    if (stateIdFormatter case final fmt?) return fmt(id);
    if (id is Enum) return id.name;
    return '$id';
  }

  /// Formats [event] into a string event key.
  String formatEvent(E event) {
    if (eventFormatter case final fmt?) return fmt(event);
    if (event is Enum) return event.name;
    return '$event';
  }

  /// Formats [port] into a string border port key.
  String formatPort(Enum port) {
    if (portFormatter case final fmt?) return fmt(port);
    return port.name;
  }

  /// Resolves a readable label for [callback], or returns `null` when absent.
  String? formatCallback(Object? callback, String fallback) {
    if (callback == null) return null;
    return callbackNames[callback] ?? fallback;
  }
}

/// Converts `hierarchical_state_machine` blueprints into [HsmDocument] ASTs.
final class BlueprintExporter {
  /// Creates a [BlueprintExporter].
  const BlueprintExporter();

  /// Converts [blueprint] into an [HsmDocument].
  HsmDocument export<S, E, Ent extends Enum, Ext extends Enum>(
    PortMachineBlueprint<S, E, Ent, Ext> blueprint, {
    BlueprintExportOptions<S, E>? options,
  }) {
    final opts = options ?? BlueprintExportOptions<S, E>();
    final root = blueprint.root;
    final machineName = blueprint.name ?? opts.formatState(root.id);

    return switch (root) {
      final PortCompositeBlueprint<S, E, Ent, Ext> comp => HsmDocument(
        machine: machineName,
        color: opts.stateColors[comp.id],
        initial: comp.initial != null
            ? opts.formatState(comp.initial as S)
            : null,
        initialAction: opts.formatCallback(comp.initialAction, 'init'),
        entry: opts.formatCallback(comp.entry, 'onEnter'),
        doActivity: opts.formatCallback(comp.doActivity, 'activity'),
        exit: opts.formatCallback(comp.exit, 'onExit'),
        defer: [for (final ev in comp.defer) opts.formatEvent(ev)],
        on: _exportEventMap(comp.on, opts),
        after: _exportAfterList(comp.after, opts),
        completion: _exportCompletionList(comp.completion, opts),
        states: _exportChildren(comp.children, opts),
      ),
      final PortParallelBlueprint<S, E, Ent, Ext> par => HsmDocument(
        machine: machineName,
        color: opts.stateColors[par.id],
        entry: opts.formatCallback(par.entry, 'onEnter'),
        doActivity: opts.formatCallback(par.doActivity, 'activity'),
        exit: opts.formatCallback(par.exit, 'onExit'),
        defer: [for (final ev in par.defer) opts.formatEvent(ev)],
        on: _exportEventMap(par.on, opts),
        after: _exportAfterList(par.after, opts),
        completion: _exportCompletionList(par.completion, opts),
        regions: _exportChildren(par.children, opts),
      ),
      _ => HsmDocument(
        machine: machineName,
        states: {opts.formatState(root.id): _exportNode(root, opts)},
      ),
    };
  }

  Map<String, StateNode>
  _exportChildren<S, E, Ent extends Enum, Ext extends Enum>(
    List<PortBasicBlueprint<S, E, Ent, Ext>> children,
    BlueprintExportOptions<S, E> opts,
  ) => {
    for (final child in children)
      opts.formatState(child.id): _exportNode(child, opts),
  };

  StateNode _exportNode<S, E, Ent extends Enum, Ext extends Enum>(
    PortBasicBlueprint<S, E, Ent, Ext> node,
    BlueprintExportOptions<S, E> opts,
  ) => switch (node) {
    final PortCompositeBlueprint<S, E, Ent, Ext> comp => _exportCompositeNode(
      comp,
      opts,
    ),
    final PortParallelBlueprint<S, E, Ent, Ext> par => _exportParallelNode(
      par,
      opts,
    ),
    final PortChoiceBlueprint<S, E, Ent, Ext> choice => StateNode(
      type: .choice,
      color: opts.stateColors[choice.id],
      branches: _flattenTransitions(choice.transitions, opts),
      elseBranch: _exportDefaultTransition(choice.defaultTransition, opts),
    ),
    final PortJunctionBlueprint<S, E, Ent, Ext> junction => StateNode(
      type: .junction,
      color: opts.stateColors[junction.id],
      branches: _flattenTransitions(junction.transitions, opts),
      elseBranch: junction.defaultTransition != null
          ? _exportDefaultTransition(junction.defaultTransition!, opts)
          : null,
    ),
    final PortForkBlueprint<S, E, Ent, Ext> fork => _exportForkNode(fork, opts),
    final PortJoinBlueprint<S, E, Ent, Ext> join => StateNode(
      type: .join,
      color: opts.stateColors[join.id],
      branches: _exportCompletionList(join.transitions, opts),
      elseBranch: join.defaultTransition != null
          ? _exportDefaultCompletion(join.defaultTransition!, opts)
          : null,
    ),
    PortFinalBlueprint<S, E, Ent, Ext>() => StateNode(
      type: .finish,
      color: opts.stateColors[node.id],
    ),
    PortTerminateBlueprint<S, E, Ent, Ext>() => StateNode(
      type: .terminate,
      color: opts.stateColors[node.id],
    ),
  };

  StateNode _exportCompositeNode<S, E, Ent extends Enum, Ext extends Enum>(
    PortCompositeBlueprint<S, E, Ent, Ext> comp,
    BlueprintExportOptions<S, E> opts,
  ) => StateNode(
    color: opts.stateColors[comp.id],
    initial: comp.initial != null ? opts.formatState(comp.initial as S) : null,
    initialAction: opts.formatCallback(comp.initialAction, 'init'),
    shallowHistoryDefault: _exportHistoryDefault(
      comp.shallowHistoryDefault,
      opts,
    ),
    deepHistoryDefault: _exportHistoryDefault(comp.deepHistoryDefault, opts),
    entry: opts.formatCallback(comp.entry, 'onEnter'),
    doActivity: opts.formatCallback(comp.doActivity, 'activity'),
    exit: opts.formatCallback(comp.exit, 'onExit'),
    defer: [for (final ev in comp.defer) opts.formatEvent(ev)],
    entryPoints: _exportBorderMap(comp.entryPoints, opts, isExit: false),
    exitPoints: _exportBorderMap(comp.exitPoints, opts, isExit: true),
    on: _exportEventMap(comp.on, opts),
    after: _exportAfterList(comp.after, opts),
    completion: _exportCompletionList(comp.completion, opts),
    states: _exportChildren(comp.children, opts),
  );

  StateNode _exportParallelNode<S, E, Ent extends Enum, Ext extends Enum>(
    PortParallelBlueprint<S, E, Ent, Ext> par,
    BlueprintExportOptions<S, E> opts,
  ) => StateNode(
    type: .parallel,
    color: opts.stateColors[par.id],
    entry: opts.formatCallback(par.entry, 'onEnter'),
    doActivity: opts.formatCallback(par.doActivity, 'activity'),
    exit: opts.formatCallback(par.exit, 'onExit'),
    defer: [for (final ev in par.defer) opts.formatEvent(ev)],
    entryPoints: _exportBorderMap(par.entryPoints, opts, isExit: false),
    exitPoints: _exportBorderMap(par.exitPoints, opts, isExit: true),
    on: _exportEventMap(par.on, opts),
    after: _exportAfterList(par.after, opts),
    completion: _exportCompletionList(par.completion, opts),
    regions: _exportChildren(par.children, opts),
  );

  StateNode _exportForkNode<S, E, Ent extends Enum, Ext extends Enum>(
    PortForkBlueprint<S, E, Ent, Ext> fork,
    BlueprintExportOptions<S, E> opts,
  ) => StateNode(
    type: .fork,
    color: opts.stateColors[fork.id],
    targets: [
      for (final t in fork.transitions)
        TransitionSpec(
          to: opts.formatState(t.target),
          entry: t.entry != null ? opts.formatPort(t.entry!) : null,
          action: opts.formatCallback(t.action, 'action'),
          history: _mapHistory(t.history),
        ),
    ],
  );

  List<TransitionSpec>
  _flattenTransitions<S, E, Ent extends Enum, Ext extends Enum>(
    List<PortTransitionBlueprint<S, E, Ent, Ext>> list,
    BlueprintExportOptions<S, E> opts,
  ) => [
    for (final t in list)
      for (final b in t.transitions) _exportTransition(b, opts),
  ];

  Map<String, List<TransitionSpec>>
  _exportEventMap<S, E, Ent extends Enum, Ext extends Enum>(
    Map<E, PortTransitionBlueprint<S, E, Ent, Ext>>? on,
    BlueprintExportOptions<S, E> opts,
  ) {
    if (on == null || on.isEmpty) return const {};
    return {
      for (final MapEntry(:key, :value) in on.entries)
        opts.formatEvent(key): [
          for (final branch in value.transitions)
            _exportTransition(branch, opts),
        ],
    };
  }

  Map<String, BorderSpec>
  _exportBorderMap<S, E, Ent extends Enum, Ext extends Enum, P extends Enum>(
    Map<P, PortBorderTransitionBlueprint<S, E, Ent, Ext>> ports,
    BlueprintExportOptions<S, E> opts, {
    required bool isExit,
  }) {
    if (ports.isEmpty) return const {};
    return {
      for (final MapEntry(:key, :value) in ports.entries)
        opts.formatPort(key): _exportBorderSpec(value, opts, isExit: isExit),
    };
  }

  BorderSpec _exportBorderSpec<S, E, Ent extends Enum, Ext extends Enum>(
    PortBorderTransitionBlueprint<S, E, Ent, Ext> spec,
    BlueprintExportOptions<S, E> opts, {
    required bool isExit,
  }) {
    if (spec.isDefaultEntry) return const BorderSpec(isDefaultEntry: true);
    return BorderSpec(
      branches: [
        for (final b in spec.branches)
          _exportBorderBranch(b, opts, isExit: isExit),
      ],
    );
  }

  TransitionSpec _exportBorderBranch<S, E, Ent extends Enum, Ext extends Enum>(
    PortBorderTransitionBlueprint<S, E, Ent, Ext> branch,
    BlueprintExportOptions<S, E> opts, {
    required bool isExit,
  }) => TransitionSpec(
    to: branch.target != null ? opts.formatState(branch.target as S) : null,
    entry: branch.entry != null ? opts.formatPort(branch.entry!) : null,
    exit: branch.exit != null ? opts.formatPort(branch.exit!) : null,
    owner: branch.owner != null ? opts.formatState(branch.owner as S) : null,
    guard: opts.formatCallback(branch.guard, 'guard'),
    action: opts.formatCallback(branch.action, 'action'),
    kind: _mapKind(branch.kind ?? (isExit ? .external : .local)),
    history: _mapHistory(branch.history),
  );

  List<AfterSpec> _exportAfterList<S, E, Ent extends Enum, Ext extends Enum>(
    List<PortAfterBlueprint<S, Ent, Ext>>? after,
    BlueprintExportOptions<S, E> opts,
  ) {
    if (after == null || after.isEmpty) return const [];
    return [
      for (final timer in after)
        AfterSpec(
          duration: formatDuration(timer.duration),
          transition: TransitionSpec(
            to: timer.target != null
                ? opts.formatState(timer.target as S)
                : null,
            entry: timer.entry != null ? opts.formatPort(timer.entry!) : null,
            exit: timer.exit != null ? opts.formatPort(timer.exit!) : null,
            owner: timer.owner != null
                ? opts.formatState(timer.owner as S)
                : null,
            guard: opts.formatCallback(timer.guard, 'guard'),
            action: opts.formatCallback(timer.action, 'action'),
            kind: _mapKind(timer.kind),
            history: _mapHistory(timer.history),
          ),
        ),
    ];
  }

  List<TransitionSpec>
  _exportCompletionList<S, E, Ent extends Enum, Ext extends Enum>(
    List<PortCompletionBlueprint<S, Ent, Ext>>? completions,
    BlueprintExportOptions<S, E> opts,
  ) {
    if (completions == null || completions.isEmpty) return const [];
    return [
      for (final c in completions)
        TransitionSpec(
          to: c.target != null ? opts.formatState(c.target as S) : null,
          entry: c.entry != null ? opts.formatPort(c.entry!) : null,
          exit: c.exit != null ? opts.formatPort(c.exit!) : null,
          owner: c.owner != null ? opts.formatState(c.owner as S) : null,
          guard: opts.formatCallback(c.guard, 'guard'),
          action: opts.formatCallback(c.action, 'action'),
          kind: _mapKind(c.kind),
          history: _mapHistory(c.history),
        ),
    ];
  }

  TransitionSpec _exportTransition<S, E, Ent extends Enum, Ext extends Enum>(
    PortTransitionBlueprint<S, E, Ent, Ext> t,
    BlueprintExportOptions<S, E> opts,
  ) => TransitionSpec(
    to: t.target != null ? opts.formatState(t.target as S) : null,
    entry: t.entry != null ? opts.formatPort(t.entry!) : null,
    exit: t.exit != null ? opts.formatPort(t.exit!) : null,
    owner: t.owner != null ? opts.formatState(t.owner as S) : null,
    guard: opts.formatCallback(t.guard, 'guard'),
    action: opts.formatCallback(t.action, 'action'),
    kind: _mapKind(t.kind),
    history: _mapHistory(t.history),
  );

  TransitionSpec
  _exportDefaultTransition<S, E, Ent extends Enum, Ext extends Enum>(
    PortDefaultTransitionBlueprint<S, E, Ent, Ext> t,
    BlueprintExportOptions<S, E> opts,
  ) => TransitionSpec(
    to: t.target != null ? opts.formatState(t.target as S) : null,
    entry: t.entry != null ? opts.formatPort(t.entry!) : null,
    exit: t.exit != null ? opts.formatPort(t.exit!) : null,
    owner: t.owner != null ? opts.formatState(t.owner as S) : null,
    action: opts.formatCallback(t.action, 'action'),
    kind: _mapKind(t.kind),
    history: _mapHistory(t.history),
  );

  TransitionSpec
  _exportDefaultCompletion<S, E, Ent extends Enum, Ext extends Enum>(
    PortDefaultCompletionBlueprint<S, Ent, Ext> t,
    BlueprintExportOptions<S, E> opts,
  ) => TransitionSpec(
    to: t.target != null ? opts.formatState(t.target as S) : null,
    entry: t.entry != null ? opts.formatPort(t.entry!) : null,
    exit: t.exit != null ? opts.formatPort(t.exit!) : null,
    owner: t.owner != null ? opts.formatState(t.owner as S) : null,
    action: opts.formatCallback(t.action, 'action'),
    kind: _mapKind(t.kind),
    history: _mapHistory(t.history),
  );

  HistoryDefaultSpec? _exportHistoryDefault<S, E, Ent extends Enum>(
    PortHistoryDefaultBlueprint<S, Ent>? spec,
    BlueprintExportOptions<S, E> opts,
  ) {
    if (spec == null) return null;
    return HistoryDefaultSpec(
      to: opts.formatState(spec.target),
      entry: spec.entry != null ? opts.formatPort(spec.entry!) : null,
      action: opts.formatCallback(spec.action, 'action'),
    );
  }

  EdgeKind _mapKind(TransitionKind kind) => switch (kind) {
    .local => .local,
    .external => .external,
  };

  HistoryKind _mapHistory(HistoryType history) => switch (history) {
    .none => .none,
    .shallow => .shallow,
    .deep => .deep,
  };
}

/// Formats [duration] into a concise `.hsm.yaml` timer string (such as `30s`).
String formatDuration(Duration duration) {
  final us = duration.inMicroseconds;
  if (us == 0) return '0ms';
  if (us % Duration.microsecondsPerDay == 0) return '${duration.inDays}d';
  if (us % Duration.microsecondsPerHour == 0) return '${duration.inHours}h';
  if (us % Duration.microsecondsPerMinute == 0) {
    return '${duration.inMinutes}m';
  }
  if (us % Duration.microsecondsPerSecond == 0) {
    return '${duration.inSeconds}s';
  }
  if (us % Duration.microsecondsPerMillisecond == 0) {
    return '${duration.inMilliseconds}ms';
  }
  return '${us}us';
}

/// Convenience export methods directly on [PortMachineBlueprint].
extension PortMachineBlueprintExportX<S, E, Ent extends Enum, Ext extends Enum>
    on PortMachineBlueprint<S, E, Ent, Ext> {
  /// Converts this blueprint into an [HsmDocument].
  HsmDocument toHsmDocument({BlueprintExportOptions<S, E>? options}) =>
      const BlueprintExporter().export(this, options: options);

  /// Serializes this blueprint into idiomatic `.hsm.yaml` text using custom
  /// [options] (such as callback display names and state color overrides).
  String exportHsmYaml({BlueprintExportOptions<S, E>? options}) =>
      writeHsmYaml(toHsmDocument(options: options));

  /// Lays out this blueprint into a [PositionedScene].
  PositionedScene toHsmScene({
    BlueprintExportOptions<S, E>? options,
    Set<String> collapsedIds = const {},
  }) => const SceneLayouter().layout(
    toHsmDocument(options: options),
    collapsedIds: collapsedIds,
  );

  /// Renders this blueprint directly to a standalone Blender-styled SVG string.
  String toHsmSvg({
    BlueprintExportOptions<S, E>? options,
    bool showGrid = true,
    Set<String> collapsedIds = const {},
  }) => SvgEncoder(
    showGrid: showGrid,
  ).encode(toHsmScene(options: options, collapsedIds: collapsedIds));
}
