import 'package:json_annotation/json_annotation.dart';

import 'converters.dart';

part 'document.g.dart';

/// The structural kind of a state or pseudostate node in an `.hsm.yaml` tree.
@JsonEnum(alwaysCreate: true)
enum NodeKind {
  /// A simple leaf or hierarchical container state with a single active child.
  composite,

  /// A compound state whose direct [StateNode.regions] run concurrently.
  parallel,

  /// A dynamic conditional pseudostate evaluating guards after exiting source.
  choice,

  /// A static conditional pseudostate evaluating guards before exiting source.
  junction,

  /// A pseudostate splitting one transition into distinct orthogonal regions.
  fork,

  /// A synchronization barrier merging completion transitions across regions.
  join,

  /// A UML `FinalState` marking completion of its enclosing region.
  finish,

  /// A pseudostate terminating execution of the entire state machine.
  terminate,
}

/// Whether a transition exits and re-enters its enclosing source state.
enum EdgeKind {
  /// Local transition that stays inside an enclosing composite source state.
  local,

  /// External transition that exits and re-enters its source state.
  external,
}

/// History restoration mode when entering a target composite state.
enum HistoryKind {
  /// Standard entry via the target's initial state or direct target path.
  none,

  /// Shallow history restoration (`[H]`).
  shallow,

  /// Deep history restoration (`[H*]`).
  deep,
}

/// Converts `.hsm.yaml` `type:` strings, accepting both `final` and `finish`.
final class NodeKindConverter implements JsonConverter<NodeKind?, String?> {
  /// Creates a [NodeKindConverter].
  const NodeKindConverter();

  @override
  NodeKind? fromJson(String? json) => switch (json) {
    null => null,
    'final' || 'finish' => .finish,
    _ => $enumDecode(_$NodeKindEnumMap, json),
  };

  @override
  String? toJson(NodeKind? object) => switch (object) {
    null => null,
    .finish => 'final',
    _ => _$NodeKindEnumMap[object],
  };
}

/// Primary rank progression axis of a statechart diagram.
@JsonEnum(alwaysCreate: true)
enum LayoutDirection {
  /// Left-to-right progression (ranks flow horizontally along X).
  @JsonValue('lr')
  lr,

  /// Top-to-bottom progression (ranks stack vertically along Y while cards
  /// keep West-in / East-out socket polarity).
  @JsonValue('tb')
  tb,
}

/// Converts `.hsm.yaml` `direction:` strings, accepting `lr`, `tb`, and `td`.
final class LayoutDirectionConverter
    implements JsonConverter<LayoutDirection, String?> {
  /// Creates a [LayoutDirectionConverter].
  const LayoutDirectionConverter();

  @override
  LayoutDirection fromJson(String? json) =>
      switch (json?.trim().toLowerCase()) {
        null || '' || 'lr' => .lr,
        'tb' || 'td' => .tb,
        final other => throw FormatException(
          'Invalid layout direction "$other". Expected "lr" or "tb" ("td").',
        ),
      };

  @override
  String toJson(LayoutDirection object) => _$LayoutDirectionEnumMap[object]!;
}

/// The root AST decoded from a `.hsm.yaml` statechart document.
@JsonSerializable(anyMap: true, checked: true, disallowUnrecognizedKeys: true)
final class HsmDocument {
  /// Optional display name of the state machine.
  final String? machine;

  /// Optional exhaustive list of declared event names for lint validation.
  final List<String>? events;

  /// Optional exhaustive list of declared guard names for lint validation.
  final List<String>? guards;

  /// Optional exhaustive list of declared action names for lint validation.
  final List<String>? actions;

  /// Primary layout progression axis (`lr` default, or `tb` / `td` vertical).
  @LayoutDirectionConverter()
  final LayoutDirection direction;

  /// Optional color override (hex or palette name) for the root container.
  final String? color;

  /// Optional initial substate ID entered when the machine starts.
  final String? initial;

  /// Optional action label executed along the initial transition.
  final String? initialAction;

  /// Optional entry behavior label executed when entering the root state.
  final String? entry;

  /// Optional asynchronous activity label executed while active.
  @JsonKey(name: 'do')
  final String? doActivity;

  /// Optional exit behavior label executed when leaving the root state.
  final String? exit;

  /// Events deferred at the root state level.
  final List<String> defer;

  /// Event handlers declared on the root state.
  @TransitionListMapConverter()
  final Map<String, List<TransitionSpec>> on;

  /// Relative time-triggered (`after`) transitions on the root state.
  @AfterMapConverter()
  final List<AfterSpec> after;

  /// Completion transitions declared on the root state.
  @TransitionListConverter()
  final List<TransitionSpec> completion;

  /// Direct child states when the root is a composite state.
  @StateMapConverter()
  final Map<String, StateNode> states;

  /// Direct orthogonal regions when the root is a parallel state.
  @StateMapConverter()
  final Map<String, StateNode> regions;

  /// Creates an [HsmDocument].
  const HsmDocument({
    this.machine,
    this.events,
    this.guards,
    this.actions,
    this.direction = .lr,
    this.color,
    this.initial,
    this.initialAction,
    this.entry,
    this.doActivity,
    this.exit,
    this.defer = const [],
    this.on = const {},
    this.after = const [],
    this.completion = const [],
    this.states = const {},
    this.regions = const {},
  });

  /// Decodes an [HsmDocument] from a YAML or JSON map.
  factory HsmDocument.fromJson(Map<dynamic, dynamic> json) =>
      _$HsmDocumentFromJson(json);

  /// Whether the root container behaves as a parallel state.
  bool get isParallelRoot => regions.isNotEmpty;

  /// Encodes this document into a JSON-compatible map.
  Map<String, dynamic> toJson() => _$HsmDocumentToJson(this);
}

/// A state, orthogonal region, or pseudostate within an [HsmDocument].
@JsonSerializable(anyMap: true, checked: true, disallowUnrecognizedKeys: true)
final class StateNode {
  /// Explicit node kind, defaulting to [NodeKind.parallel] if [regions] is
  /// non-empty and [NodeKind.composite] otherwise.
  @NodeKindConverter()
  final NodeKind? type;

  /// Optional display title overriding the state's map key.
  final String? label;

  /// Optional header color override (hex `#rrggbb` or named preset).
  final String? color;

  /// Whether this container starts visually collapsed.
  final bool collapsed;

  /// Optional initial child state ID.
  final String? initial;

  /// Optional action label executed along the initial transition.
  final String? initialAction;

  /// Optional default transition when entered via shallow history with no prior
  /// history recorded.
  @NullableHistoryDefaultConverter()
  final HistoryDefaultSpec? shallowHistoryDefault;

  /// Optional default transition when entered via deep history with no prior
  /// history recorded.
  @NullableHistoryDefaultConverter()
  final HistoryDefaultSpec? deepHistoryDefault;

  /// Optional entry behavior label.
  final String? entry;

  /// Optional cancelable activity label (`do:`).
  @JsonKey(name: 'do')
  final String? doActivity;

  /// Optional exit behavior label.
  final String? exit;

  /// Events deferred by this state.
  final List<String> defer;

  /// Named PSSM `EntryPoint` border pseudostates on this state.
  @BorderMapConverter()
  final Map<String, BorderSpec> entryPoints;

  /// Named PSSM `ExitPoint` border pseudostates on this state.
  @BorderMapConverter()
  final Map<String, BorderSpec> exitPoints;

  /// Event handlers mapping event name to ordered transition branches.
  @TransitionListMapConverter()
  final Map<String, List<TransitionSpec>> on;

  /// Relative time-triggered (`after`) transitions on this state.
  @AfterMapConverter()
  final List<AfterSpec> after;

  /// Completion transitions triggered when this state finishes.
  @TransitionListConverter()
  final List<TransitionSpec> completion;

  /// Guarded outgoing branches for `choice`, `junction`, and `join` nodes.
  @TransitionListConverter()
  final List<TransitionSpec> branches;

  /// Fallback `[else]` transition for `choice`, `junction`, and `join` nodes.
  @JsonKey(name: 'else')
  @NullableTransitionConverter()
  final TransitionSpec? elseBranch;

  /// Simultaneous outgoing targets for `fork` pseudostates.
  @TransitionListConverter()
  final List<TransitionSpec> targets;

  /// Nested child states for composite states.
  @StateMapConverter()
  final Map<String, StateNode> states;

  /// Orthogonal regions for parallel states.
  @StateMapConverter()
  final Map<String, StateNode> regions;

  /// Creates a [StateNode].
  const StateNode({
    this.type,
    this.label,
    this.color,
    this.collapsed = false,
    this.initial,
    this.initialAction,
    this.shallowHistoryDefault,
    this.deepHistoryDefault,
    this.entry,
    this.doActivity,
    this.exit,
    this.defer = const [],
    this.entryPoints = const {},
    this.exitPoints = const {},
    this.on = const {},
    this.after = const [],
    this.completion = const [],
    this.branches = const [],
    this.elseBranch,
    this.targets = const [],
    this.states = const {},
    this.regions = const {},
  });

  /// Decodes a [StateNode] from a YAML or JSON map.
  factory StateNode.fromJson(Map<dynamic, dynamic> json) =>
      _$StateNodeFromJson(json);

  /// Effective kind resolved from [type] and [regions].
  NodeKind get effectiveType =>
      type ?? (regions.isNotEmpty ? .parallel : .composite);

  /// Direct children map, selecting [regions] for parallel states and [states]
  /// otherwise.
  Map<String, StateNode> get childMap =>
      effectiveType == .parallel ? regions : states;

  /// Whether this node has no nested children or regions.
  bool get isLeaf => states.isEmpty && regions.isEmpty;

  /// Encodes this node into a JSON-compatible map.
  Map<String, dynamic> toJson() => _$StateNodeToJson(this);
}

/// A single transition edge specification targeting a state or border port.
@JsonSerializable(anyMap: true, checked: true, disallowUnrecognizedKeys: true)
final class TransitionSpec {
  /// Optional destination state ID (or owning state when [entry] is set).
  final String? to;

  /// Optional named `EntryPoint` port on [to].
  final String? entry;

  /// Optional named `ExitPoint` port on an enclosing ancestor (or same owner
  /// for entry-to-exit pass-through).
  final String? exit;

  /// Optional explicit enclosing ancestor state ID owning [exit].
  final String? owner;

  /// Optional guard expression label.
  final String? guard;

  /// Optional effect action label.
  final String? action;

  /// Local vs. external transition kind.
  final EdgeKind kind;

  /// History restoration mode when entering [to].
  final HistoryKind history;

  /// Creates a [TransitionSpec].
  const TransitionSpec({
    this.to,
    this.entry,
    this.exit,
    this.owner,
    this.guard,
    this.action,
    this.kind = .local,
    this.history = .none,
  });

  /// Decodes a [TransitionSpec] from a YAML or JSON map.
  factory TransitionSpec.fromJson(Map<dynamic, dynamic> json) =>
      _$TransitionSpecFromJson(json);

  /// Whether this transition has no target and executes internally in place.
  bool get isInternal => to == null && entry == null && exit == null;

  /// Encodes this transition into a JSON-compatible map.
  Map<String, dynamic> toJson() => _$TransitionSpecToJson(this);
}

/// Specification for a declared `EntryPoint` or `ExitPoint` border port.
final class BorderSpec {
  /// Whether this entry point performs default entry with no explicit branches.
  final bool isDefaultEntry;

  /// Ordered outgoing branches leaving this border point.
  final List<TransitionSpec> branches;

  /// Creates a [BorderSpec].
  const BorderSpec({this.isDefaultEntry = false, this.branches = const []});

  /// Creates a default-entry `EntryPoint` specification (PSSM Entry 002-A).
  const BorderSpec.defaultEntry()
    : isDefaultEntry = true,
      branches = const [];
}

/// A relative time-triggered transition (`after`) declared on a state.
final class AfterSpec {
  /// Duration label such as `30s`, `500ms`, or `2m`.
  final String duration;

  /// Transition behavior executed when the timer fires.
  final TransitionSpec transition;

  /// Creates an [AfterSpec].
  const AfterSpec({required this.duration, required this.transition});
}

/// Default target transition used when entering via history with no saved
/// substate.
@JsonSerializable(anyMap: true, checked: true, disallowUnrecognizedKeys: true)
final class HistoryDefaultSpec {
  /// Descendant target state ID.
  final String to;

  /// Optional named `EntryPoint` on [to].
  final String? entry;

  /// Optional action label executed along the history default transition.
  final String? action;

  /// Creates a [HistoryDefaultSpec].
  const HistoryDefaultSpec({required this.to, this.entry, this.action});

  /// Decodes a [HistoryDefaultSpec] from a YAML or JSON map.
  factory HistoryDefaultSpec.fromJson(Map<dynamic, dynamic> json) =>
      _$HistoryDefaultSpecFromJson(json);

  /// Encodes this history default into a JSON-compatible map.
  Map<String, dynamic> toJson() => _$HistoryDefaultSpecToJson(this);
}
