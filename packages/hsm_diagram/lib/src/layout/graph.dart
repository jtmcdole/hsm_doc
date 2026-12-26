import '../model/document.dart';
import '../model/validator.dart';
import '../scene/palette.dart';
import '../scene/scene.dart';

/// Root container identifier for top-level states in an [HsmDocument].
const rootContainerId = '__root__';

/// Normalized row specification for an outgoing or internal handler on a card.
final class HandlerSpec {
  /// Trigger text (event name, `AFTER 30s`, `completion`, `else`, or branch).
  final String trigger;

  /// Optional guard expression without brackets.
  final String? guard;

  /// Optional action label without leading slash.
  final String? action;

  /// Whether this handler executes internally with no outgoing socket.
  final bool isInternal;

  /// Edge kind determining socket shape (`hollowRing` vs `dot`).
  final EdgeKind kind;

  /// Socket identifier when non-internal (`out:<stateId>:<index>`).
  final String? socketId;

  /// Accent color for the outgoing socket.
  final String color;

  /// Creates a [HandlerSpec].
  const HandlerSpec({
    required this.trigger,
    required this.isInternal,
    required this.kind,
    required this.color,
    this.guard,
    this.action,
    this.socketId,
  });
}

/// Specification for one Rank `-1` left-wall sub-row inside a composite
/// container's `EntryPoint` alley.
final class EntryBranchSpec {
  /// Owning `EntryPoint` port name.
  final String portName;

  /// Branch index within the port.
  final int branchIndex;

  /// Compact pill text (`[hasWarmCache]`, `[else]`, `/ warmResume`, etc.).
  final String text;

  /// Left-edge stub target socket ID on the sub-row pill.
  final String inSocketId;

  /// Right-edge output socket ID on the sub-row pill.
  final String outSocketId;

  /// Accent color shared with the border chain.
  final String color;

  /// Direct target child ID inside the container (used for vertical alignment).
  final String? targetCardId;

  /// Creates an [EntryBranchSpec].
  const EntryBranchSpec({
    required this.portName,
    required this.branchIndex,
    required this.text,
    required this.inSocketId,
    required this.outSocketId,
    required this.color,
    this.targetCardId,
  });
}

/// Normalized visual edge ready for ranking and routing.
final class GraphEdge {
  /// Unique edge identifier.
  final String id;

  /// Shared identifier connecting segments of a compound PSSM port chain.
  final String chainGroupId;

  /// Container ID whose coordinate frame routes this edge.
  final String scopeContainerId;

  /// Source socket ID (`out:...`, `ep:...`, `epb:...`, `xp:...`, `init:...`).
  final String fromSocketId;

  /// Destination socket ID (`in:...`, `inH:...`, `inHStar:...`, `initPin:...`,
  /// `ep:...`, `xp:...`, `epbIn:...`).
  final String toSocketId;

  /// Source card ID (or [rootContainerId] for root start markers).
  final String fromCardId;

  /// Destination card ID.
  final String toCardId;

  /// Optional wire pill label.
  final String? label;

  /// Wire stroke color hex string.
  final String color;

  /// Stroke style distinguishing external solid, local dashed, and history
  /// dotted transitions.
  final WireStrokeStyle strokeStyle;

  /// Whether this edge originates at an `initial` or history start marker.
  final bool isStartMarker;

  /// Whether this edge is a short internal stub from an `EntryPoint` diamond
  /// into a Rank `-1` branch sub-row pill.
  final bool isEntrySubStub;

  /// Whether this edge targets a synchronized parallel `ExitPoint` barrier.
  final bool targetsBarrier;

  /// Creates a [GraphEdge].
  const GraphEdge({
    required this.id,
    required this.chainGroupId,
    required this.scopeContainerId,
    required this.fromSocketId,
    required this.toSocketId,
    required this.fromCardId,
    required this.toCardId,
    required this.color,
    this.label,
    this.strokeStyle = .solid,
    this.isStartMarker = false,
    this.isEntrySubStub = false,
    this.targetsBarrier = false,
  });
}

/// Normalized statechart graph extracted from an [HsmDocument].
final class DiagramGraph {
  /// Optional machine display title.
  final String? title;

  /// Original root document.
  final HsmDocument document;

  /// All visible state nodes keyed by state ID.
  final Map<String, StateNode> nodesById;

  /// Parent state ID (or [rootContainerId]) for every visible state.
  final Map<String, String> parentById;

  /// Nesting depth (`0` for top-level states) for every visible state.
  final Map<String, int> depthById;

  /// Direct visible child IDs for every container (including [rootContainerId]).
  final Map<String, List<String>> childrenByContainer;

  /// States treated as collapsed (from YAML or interactive overrides).
  final Set<String> collapsedIds;

  /// Handler row specs prepared for every visible state (internal rows first,
  /// outgoing rows second).
  final Map<String, List<HandlerSpec>> handlersByState;

  /// Rank `-1` `EntryPoint` sub-row specs keyed by composite container ID.
  final Map<String, List<EntryBranchSpec>> entrySubRowsByOwner;

  /// History badges (`H`, `H*`) shown on each state's header bar.
  final Map<String, List<String>> historyBadgesByState;

  /// States targeted externally via shallow history (`[H]` West target socket).
  final Set<String> shallowHistoryTargets;

  /// States targeted externally via deep history (`[H*]` West target socket).
  final Set<String> deepHistoryTargets;

  /// Initial target state IDs receiving a dedicated top-left crown `[*]` pin.
  final Set<String> initialCrownTargets;

  /// Parallel `EntryPoint` socket IDs using default entry (`⇥ default` badge).
  final Set<String> parallelDefaultEntrySockets;

  /// Exit point socket IDs (`xp:<owner>:<port>`) synchronized across 2+
  /// orthogonal regions of a parallel state.
  final Set<String> barrierExitSockets;

  /// Number of non-initial incoming wires targeting each `in:<stateId>` West
  /// intake rail socket.
  final Map<String, int> westIntakeCounts;

  /// All normalized visual edges with assigned [GraphEdge.chainGroupId].
  final List<GraphEdge> edges;

  /// Creates a [DiagramGraph].
  const DiagramGraph({
    required this.document,
    required this.nodesById,
    required this.parentById,
    required this.depthById,
    required this.childrenByContainer,
    required this.collapsedIds,
    required this.handlersByState,
    required this.entrySubRowsByOwner,
    required this.historyBadgesByState,
    required this.shallowHistoryTargets,
    required this.deepHistoryTargets,
    required this.initialCrownTargets,
    required this.parallelDefaultEntrySockets,
    required this.barrierExitSockets,
    required this.westIntakeCounts,
    required this.edges,
    this.title,
  });

  /// Builds a [DiagramGraph] from [document], optionally collapsing extra
  /// container IDs in [collapsedOverrides].
  factory DiagramGraph.fromDocument(
    HsmDocument document, {
    Set<String> collapsedOverrides = const {},
  }) => _GraphBuilder(document, collapsedOverrides).build();

  /// Returns all edges routed within [containerId].
  List<GraphEdge> edgesInScope(String containerId) => [
    for (final edge in edges)
      if (edge.scopeContainerId == containerId) edge,
  ];

  /// Returns the direct child of [containerId] containing [nodeId], or `null`
  /// if [nodeId] is [containerId] itself or outside it.
  String? directChildContaining(String containerId, String nodeId) {
    var cursor = nodeId;
    while (cursor != rootContainerId) {
      final parent = parentById[cursor];
      if (parent == null) return null;
      if (parent == containerId) return cursor;
      cursor = parent;
    }
    return null;
  }
}

/// Socket ID helpers shared across graph extraction and layout.
final class SocketIds {
  const SocketIds._();

  /// West intake rail socket on [stateId].
  static String input(String stateId) => 'in:$stateId';

  /// Dedicated top-left header crown pin for `[*]` initial transition.
  static String initialPin(String stateId) => 'initPin:$stateId';

  /// West shallow history target socket (`[H]`) on [stateId].
  static String inputHistoryShallow(String stateId) => 'inH:$stateId';

  /// West deep history target socket (`[H*]`) on [stateId].
  static String inputHistoryDeep(String stateId) => 'inHStar:$stateId';

  /// East handler output socket on [stateId] at [index].
  static String output(String stateId, int index) => 'out:$stateId:$index';

  /// West `EntryPoint` border socket for [port] on [ownerId].
  static String entryPoint(String ownerId, String port) => 'ep:$ownerId:$port';

  /// Left intake anchor of a Rank `-1` entry sub-row pill.
  static String entryBranchIn(String ownerId, String port, int index) =>
      'epbIn:$ownerId:$port:$index';

  /// Right output socket of a Rank `-1` entry sub-row pill.
  static String entryBranchOut(String ownerId, String port, int index) =>
      'epb:$ownerId:$port:$index';

  /// East `ExitPoint` border socket for [port] on [ownerId].
  static String exitPoint(String ownerId, String port) => 'xp:$ownerId:$port';

  /// Initial start marker socket inside [containerId].
  static String initial(String containerId) => 'init:$containerId';

  /// Shallow history default marker socket inside [containerId].
  static String shallowHistory(String containerId) => 'histH:$containerId';

  /// Deep history default marker socket inside [containerId].
  static String deepHistory(String containerId) => 'histHStar:$containerId';

  /// Whether [socketId] identifies a border port or entry sub-row node that
  /// propagates a compound PSSM `chainGroupId`.
  static bool isChainRelaySocket(String socketId) =>
      socketId.startsWith('ep:') ||
      socketId.startsWith('xp:') ||
      socketId.startsWith('epb:') ||
      socketId.startsWith('epbIn:');
}

final class _GraphBuilder {
  final HsmDocument _document;
  final Set<String> _collapsedOverrides;

  final Map<String, StateNode> _allNodes = {};
  final Map<String, String?> _allParents = {};
  final Map<String, StateNode> _visibleNodes = {};
  final Map<String, String> _visibleParents = {};
  final Map<String, int> _depthById = {};
  final Map<String, List<String>> _childrenByContainer = {};
  final Set<String> _collapsedIds = {};
  final Map<String, List<HandlerSpec>> _handlersByState = {};
  final Map<String, List<EntryBranchSpec>> _entrySubRowsByOwner = {};
  final Map<String, Set<String>> _historyBadges = {};
  final Set<String> _shallowTargets = {};
  final Set<String> _deepTargets = {};
  final Set<String> _initialCrownTargets = {};
  final Set<String> _parallelDefaultEntrySockets = {};
  final Map<String, Set<String>> _exitIncomingRegions = {};
  final Map<String, int> _westIntakeCounts = {};
  final List<GraphEdge> _rawEdges = [];
  var _edgeSeq = 0;

  _GraphBuilder(this._document, this._collapsedOverrides);

  DiagramGraph build() {
    final rootChildren = _document.isParallelRoot
        ? _document.regions
        : _document.states;

    _indexAll(rootChildren, null);
    _indexVisible(rootChildren, rootContainerId, 0);
    _extractRootMarkers();

    for (final MapEntry(:key, :value) in _visibleNodes.entries) {
      _extractStateEdges(key, value);
    }

    final barrierSockets = <String>{
      for (final MapEntry(:key, :value) in _exitIncomingRegions.entries)
        if (value.length >= 2) key,
    };

    final chainedEdges = _assignChainGroups(_rawEdges, barrierSockets);
    final historyLists = <String, List<String>>{
      for (final MapEntry(:key, :value) in _historyBadges.entries)
        key: [
          if (value.contains('H')) 'H',
          if (value.contains('H*')) 'H*',
        ],
    };

    return DiagramGraph(
      title: _document.machine,
      document: _document,
      nodesById: _visibleNodes,
      parentById: _visibleParents,
      depthById: _depthById,
      childrenByContainer: _childrenByContainer,
      collapsedIds: _collapsedIds,
      handlersByState: _handlersByState,
      entrySubRowsByOwner: _entrySubRowsByOwner,
      historyBadgesByState: historyLists,
      shallowHistoryTargets: _shallowTargets,
      deepHistoryTargets: _deepTargets,
      initialCrownTargets: _initialCrownTargets,
      parallelDefaultEntrySockets: _parallelDefaultEntrySockets,
      barrierExitSockets: barrierSockets,
      westIntakeCounts: _westIntakeCounts,
      edges: chainedEdges,
    );
  }

  void _indexAll(Map<String, StateNode> children, String? parentId) {
    for (final MapEntry(:key, :value) in children.entries) {
      _allNodes.putIfAbsent(key, () => value);
      _allParents.putIfAbsent(key, () => parentId);
      _indexAll(value.childMap, key);
    }
  }

  void _indexVisible(
    Map<String, StateNode> children,
    String containerId,
    int depth,
  ) {
    final ids = <String>[];
    for (final MapEntry(:key, :value) in children.entries) {
      if (_visibleNodes.containsKey(key)) continue;
      ids.add(key);
      _visibleNodes[key] = value;
      _visibleParents[key] = containerId;
      _depthById[key] = depth;
      _handlersByState[key] = [];

      final hasChildren = value.childMap.isNotEmpty;
      final collapsed =
          hasChildren &&
          (value.collapsed || _collapsedOverrides.contains(key));
      if (collapsed) {
        _collapsedIds.add(key);
        _childrenByContainer[key] = const [];
      } else if (hasChildren) {
        _indexVisible(value.childMap, key, depth + 1);
      } else {
        _childrenByContainer[key] = const [];
      }
    }
    _childrenByContainer[containerId] = ids;
  }

  void _extractRootMarkers() {
    if (_document.initial case final initialId?) {
      final target = _resolveVisibleTarget(initialId);
      if (target != null) {
        _initialCrownTargets.add(target);
        _addEdge(
          scopeContainerId: rootContainerId,
          fromSocketId: SocketIds.initial(rootContainerId),
          toSocketId: SocketIds.initialPin(target),
          fromCardId: rootContainerId,
          toCardId: target,
          color: ScenePalette.wireInitial,
          label: _formatLabel(null, _document.initialAction),
          isStartMarker: true,
        );
      }
    }
  }

  void _extractStateEdges(String id, StateNode node) {
    final isExpanded = !_collapsedIds.contains(id);

    if (node.shallowHistoryDefault != null) {
      (_historyBadges[id] ??= {}).add('H');
    }
    if (node.deepHistoryDefault != null) {
      (_historyBadges[id] ??= {}).add('H*');
    }

    if (isExpanded) {
      _extractContainerStartMarkers(id, node);
      _extractEntryPointBranches(id, node);
    }
    _extractExitPointBranches(id, node);
    _extractStateHandlers(id, node);
    _extractPseudostateBranches(id, node);
  }

  void _extractContainerStartMarkers(String id, StateNode node) {
    if (node.initial case final initialId?) {
      final target = _resolveVisibleTarget(initialId);
      if (target != null) {
        _initialCrownTargets.add(target);
        _addEdge(
          scopeContainerId: id,
          fromSocketId: SocketIds.initial(id),
          toSocketId: SocketIds.initialPin(target),
          fromCardId: id,
          toCardId: target,
          color: ScenePalette.wireInitial,
          label: _formatLabel(null, node.initialAction),
          isStartMarker: true,
        );
      }
    }
    _extractHistoryMarker(
      id,
      node.shallowHistoryDefault,
      SocketIds.shallowHistory(id),
    );
    _extractHistoryMarker(
      id,
      node.deepHistoryDefault,
      SocketIds.deepHistory(id),
    );
  }

  void _extractHistoryMarker(
    String containerId,
    HistoryDefaultSpec? spec,
    String fromSocket,
  ) {
    if (spec == null) return;
    final target = _resolveVisibleTarget(spec.to);
    if (target == null) return;
    final toSocket = spec.entry != null && target == spec.to
        ? SocketIds.entryPoint(target, spec.entry!)
        : SocketIds.input(target);
    _addEdge(
      scopeContainerId: containerId,
      fromSocketId: fromSocket,
      toSocketId: toSocket,
      fromCardId: containerId,
      toCardId: target,
      color: ScenePalette.wireCompletion,
      label: _formatLabel(null, spec.action),
      strokeStyle: .historyDotted,
      isStartMarker: true,
    );
  }

  void _extractEntryPointBranches(String ownerId, StateNode node) {
    final isParallel = node.effectiveType == .parallel;
    for (final MapEntry(key: port, value: spec) in node.entryPoints.entries) {
      final fromSocket = SocketIds.entryPoint(ownerId, port);
      if (spec.isDefaultEntry) {
        _handleDefaultEntry(ownerId, node, port, fromSocket, isParallel);
        continue;
      }

      if (!isParallel && _usesEntrySubRows(spec.branches)) {
        _extractCompositeEntrySubRows(ownerId, port, fromSocket, spec.branches);
        continue;
      }

      for (final branch in spec.branches) {
        _emitResolvedTransition(
          sourceId: ownerId,
          fromSocketId: fromSocket,
          transition: branch,
          explicitScope: ownerId,
          allowSameOwnerExit: true,
          label: _formatLabel(branch.guard, branch.action),
          semanticHint: '$port ${branch.to ?? branch.exit ?? ''}',
          isBorderChain: true,
          strokeStyle: .solid,
        );
      }
    }
  }

  void _handleDefaultEntry(
    String ownerId,
    StateNode node,
    String port,
    String fromSocket,
    bool isParallel,
  ) {
    if (isParallel) {
      _parallelDefaultEntrySockets.add(fromSocket);
      return;
    }
    if (node.initial case final initialId?) {
      final target = _resolveVisibleTarget(initialId);
      if (target != null) {
        _addEdge(
          scopeContainerId: ownerId,
          fromSocketId: fromSocket,
          toSocketId: SocketIds.input(target),
          fromCardId: ownerId,
          toCardId: target,
          color: ScenePalette.wireBorder,
          label: '⇥ default',
          strokeStyle: .localDashed,
        );
      }
    }
  }

  bool _usesEntrySubRows(List<TransitionSpec> branches) {
    if (branches.length >= 2) return true;
    if (branches.length == 1) {
      final single = branches.single;
      return single.guard != null || single.action != null;
    }
    return false;
  }

  void _extractCompositeEntrySubRows(
    String ownerId,
    String port,
    String portSocket,
    List<TransitionSpec> branches,
  ) {
    final subRows = _entrySubRowsByOwner[ownerId] ??= [];
    var sawGuard = false;
    for (var i = 0; i < branches.length; i++) {
      final branch = branches[i];
      if (branch.guard != null) sawGuard = true;
      final text = _entrySubRowText(branch, branches.length, sawGuard);
      final inSock = SocketIds.entryBranchIn(ownerId, port, i);
      final outSock = SocketIds.entryBranchOut(ownerId, port, i);
      final color = ScenePalette.wireColor(
        isBorderChain: true,
        semanticHint: '$port ${branch.to ?? branch.exit ?? ''}',
      );
      final resolvedTarget = branch.to != null
          ? _resolveVisibleTarget(branch.to!)
          : null;

      subRows.add(
        EntryBranchSpec(
          portName: port,
          branchIndex: i,
          text: text,
          inSocketId: inSock,
          outSocketId: outSock,
          color: color,
          targetCardId: resolvedTarget,
        ),
      );

      _addEdge(
        scopeContainerId: ownerId,
        fromSocketId: portSocket,
        toSocketId: inSock,
        fromCardId: ownerId,
        toCardId: ownerId,
        color: color,
        isEntrySubStub: true,
      );

      _emitResolvedTransition(
        sourceId: ownerId,
        fromSocketId: outSock,
        transition: branch,
        explicitScope: ownerId,
        allowSameOwnerExit: true,
        label: null,
        semanticHint: '$port ${branch.to ?? branch.exit ?? ''}',
        isBorderChain: true,
        strokeStyle: .solid,
      );
    }
  }

  String _entrySubRowText(
    TransitionSpec branch,
    int totalBranches,
    bool sawGuard,
  ) {
    final formatted = _formatLabel(branch.guard, branch.action);
    if (formatted != null) return formatted;
    if (totalBranches >= 2 && sawGuard) return '[else]';
    return branch.to ?? branch.exit ?? 'branch';
  }

  void _extractExitPointBranches(String ownerId, StateNode node) {
    for (final MapEntry(key: port, value: spec) in node.exitPoints.entries) {
      if (spec.isDefaultEntry) continue;
      final fromSocket = SocketIds.exitPoint(ownerId, port);
      for (final branch in spec.branches) {
        _emitResolvedTransition(
          sourceId: ownerId,
          fromSocketId: fromSocket,
          transition: branch,
          explicitScope: null,
          allowSameOwnerExit: false,
          label: _formatLabel(branch.guard, branch.action),
          semanticHint: '$port ${branch.to ?? branch.exit ?? ''}',
          isBorderChain: true,
          strokeStyle: .solid,
        );
      }
    }
  }

  void _extractStateHandlers(String stateId, StateNode node) {
    final internalPending = <HandlerSpec>[];
    final outgoingPending = <_PendingOutgoing>[];

    for (final MapEntry(key: event, value: branches) in node.on.entries) {
      for (final branch in branches) {
        _collectHandler(
          internalPending: internalPending,
          outgoingPending: outgoingPending,
          trigger: event,
          transition: branch,
          semanticHint: '$event ${branch.to ?? branch.exit ?? ''}',
        );
      }
    }
    for (final after in node.after) {
      _collectHandler(
        internalPending: internalPending,
        outgoingPending: outgoingPending,
        trigger: 'AFTER ${after.duration}',
        transition: after.transition,
        isAfter: true,
        semanticHint: after.transition.to ?? after.transition.exit ?? '',
      );
    }
    for (final comp in node.completion) {
      _collectHandler(
        internalPending: internalPending,
        outgoingPending: outgoingPending,
        trigger: 'completion',
        transition: comp,
        isCompletion: true,
        semanticHint: comp.to ?? comp.exit ?? '',
      );
    }

    _commitHandlers(stateId, internalPending, outgoingPending);
  }

  void _extractPseudostateBranches(String stateId, StateNode node) {
    final outgoingPending = <_PendingOutgoing>[];
    for (var i = 0; i < node.branches.length; i++) {
      final branch = node.branches[i];
      _collectHandler(
        internalPending: const [],
        outgoingPending: outgoingPending,
        trigger: branch.guard != null ? 'when' : 'branch ${i + 1}',
        transition: branch,
        semanticHint: branch.to ?? branch.exit ?? '',
        forceSolidStroke: true,
      );
    }
    if (node.elseBranch case final fallback?) {
      _collectHandler(
        internalPending: const [],
        outgoingPending: outgoingPending,
        trigger: 'else',
        transition: fallback,
        semanticHint: fallback.to ?? fallback.exit ?? '',
        forceSolidStroke: true,
      );
    }
    for (var i = 0; i < node.targets.length; i++) {
      final target = node.targets[i];
      _collectHandler(
        internalPending: const [],
        outgoingPending: outgoingPending,
        trigger: 'fork ${i + 1}',
        transition: target,
        semanticHint: target.to ?? '',
        forceSolidStroke: true,
      );
    }
    _commitHandlers(stateId, const [], outgoingPending);
  }

  void _collectHandler({
    required List<HandlerSpec> internalPending,
    required List<_PendingOutgoing> outgoingPending,
    required String trigger,
    required TransitionSpec transition,
    bool isAfter = false,
    bool isCompletion = false,
    bool forceSolidStroke = false,
    String? semanticHint,
  }) {
    final isHistory = transition.history != .none;
    final isBorderTarget = transition.entry != null || transition.exit != null;
    final color = ScenePalette.wireColor(
      isAfter: isAfter,
      isCompletion: isCompletion,
      isHistory: isHistory,
      isBorderChain: isBorderTarget,
      semanticHint: semanticHint,
    );

    if (transition.isInternal) {
      internalPending.add(
        HandlerSpec(
          trigger: trigger,
          guard: transition.guard,
          action: transition.action,
          isInternal: true,
          kind: transition.kind,
          color: color,
        ),
      );
      return;
    }

    outgoingPending.add(
      _PendingOutgoing(
        trigger: trigger,
        transition: transition,
        color: color,
        isAfter: isAfter,
        isCompletion: isCompletion,
        isBorderTarget: isBorderTarget,
        forceSolidStroke: forceSolidStroke,
        semanticHint: semanticHint,
      ),
    );
  }

  void _commitHandlers(
    String stateId,
    List<HandlerSpec> internalRows,
    List<_PendingOutgoing> outgoingRows,
  ) {
    final handlers = _handlersByState[stateId]!;
    handlers.addAll(internalRows);

    for (final item in outgoingRows) {
      final index = handlers.length;
      final socketId = SocketIds.output(stateId, index);
      final t = item.transition;
      final strokeStyle = _resolveStrokeStyle(
        t,
        forceSolid: item.forceSolidStroke || item.isBorderTarget,
      );
      handlers.add(
        HandlerSpec(
          trigger: item.trigger,
          guard: t.guard,
          action: t.action,
          isInternal: false,
          kind: item.forceSolidStroke ? .external : t.kind,
          socketId: socketId,
          color: item.color,
        ),
      );

      _emitResolvedTransition(
        sourceId: stateId,
        fromSocketId: socketId,
        transition: t,
        explicitScope: null,
        allowSameOwnerExit: false,
        label: null,
        semanticHint: item.semanticHint,
        isAfter: item.isAfter,
        isCompletion: item.isCompletion,
        isBorderChain: item.isBorderTarget,
        strokeStyle: strokeStyle,
      );
    }
  }

  WireStrokeStyle _resolveStrokeStyle(
    TransitionSpec t, {
    required bool forceSolid,
  }) {
    if (t.history != .none) return .historyDotted;
    if (forceSolid) return .solid;
    return t.kind == .local ? .localDashed : .solid;
  }

  void _emitResolvedTransition({
    required String sourceId,
    required String fromSocketId,
    required TransitionSpec transition,
    required String? explicitScope,
    required bool allowSameOwnerExit,
    required String? label,
    required String? semanticHint,
    required WireStrokeStyle strokeStyle,
    bool isAfter = false,
    bool isCompletion = false,
    bool isBorderChain = false,
  }) {
    if (transition.isInternal) return;
    if (transition.history == .shallow && transition.to != null) {
      (_historyBadges[transition.to!] ??= {}).add('H');
    } else if (transition.history == .deep && transition.to != null) {
      (_historyBadges[transition.to!] ??= {}).add('H*');
    }

    final resolved = _resolveDestination(
      sourceId: sourceId,
      transition: transition,
      allowSameOwnerExit: allowSameOwnerExit,
    );
    if (resolved == null) return;
    final (toCardId, toSocketId, exitOwnerId) = resolved;

    if (exitOwnerId != null) {
      _recordParallelExitArrival(exitOwnerId, toSocketId, sourceId);
    }

    final scope =
        explicitScope ?? exitOwnerId ?? _resolveEdgeScope(sourceId, toCardId);

    final color = ScenePalette.wireColor(
      isAfter: isAfter,
      isCompletion: isCompletion,
      isHistory: transition.history != .none,
      isBorderChain:
          isBorderChain || transition.entry != null || exitOwnerId != null,
      semanticHint: semanticHint,
    );

    _addEdge(
      scopeContainerId: scope,
      fromSocketId: fromSocketId,
      toSocketId: toSocketId,
      fromCardId: sourceId,
      toCardId: toCardId,
      color: color,
      label: label,
      strokeStyle: transition.history != .none ? .historyDotted : strokeStyle,
    );
  }

  (String toCardId, String toSocketId, String? exitOwnerId)? _resolveDestination({
    required String sourceId,
    required TransitionSpec transition,
    required bool allowSameOwnerExit,
  }) {
    if (transition.exit case final exitPort?) {
      final ownerId =
          transition.owner ??
          resolveExitPointOwner(
            sourceId,
            exitPort,
            allowSameOwner: allowSameOwnerExit,
            nodesById: _allNodes,
            parentById: _allParents,
          );
      if (ownerId == null || !_visibleNodes.containsKey(ownerId)) return null;
      return (ownerId, SocketIds.exitPoint(ownerId, exitPort), ownerId);
    }

    final rawTarget = transition.to;
    if (rawTarget == null) return null;
    final visibleTarget = _resolveVisibleTarget(rawTarget);
    if (visibleTarget == null) return null;

    if (transition.entry case final entryPort? when visibleTarget == rawTarget) {
      return (
        visibleTarget,
        SocketIds.entryPoint(visibleTarget, entryPort),
        null,
      );
    }
    if (transition.history == .shallow && visibleTarget == rawTarget) {
      _shallowTargets.add(visibleTarget);
      return (visibleTarget, SocketIds.inputHistoryShallow(visibleTarget), null);
    }
    if (transition.history == .deep && visibleTarget == rawTarget) {
      _deepTargets.add(visibleTarget);
      return (visibleTarget, SocketIds.inputHistoryDeep(visibleTarget), null);
    }
    return (visibleTarget, SocketIds.input(visibleTarget), null);
  }

  void _recordParallelExitArrival(
    String exitOwnerId,
    String exitSocketId,
    String sourceId,
  ) {
    final ownerNode = _visibleNodes[exitOwnerId];
    if (ownerNode == null || ownerNode.effectiveType != .parallel) return;
    var cursor = sourceId;
    while (cursor != rootContainerId) {
      final parent = _visibleParents[cursor];
      if (parent == exitOwnerId) {
        (_exitIncomingRegions[exitSocketId] ??= {}).add(cursor);
        return;
      }
      if (parent == null) return;
      cursor = parent;
    }
  }

  String _resolveEdgeScope(String fromCardId, String toCardId) {
    final fromAncestors = _ancestorChain(fromCardId);
    final toAncestors = _ancestorChain(toCardId);
    var scope = rootContainerId;
    final maxLen = fromAncestors.length < toAncestors.length
        ? fromAncestors.length
        : toAncestors.length;
    for (var i = 0; i < maxLen; i++) {
      if (fromAncestors[i] != toAncestors[i]) break;
      scope = fromAncestors[i];
    }
    return scope;
  }

  List<String> _ancestorChain(String stateId) {
    final chain = <String>[];
    var cursor = _visibleParents[stateId];
    while (cursor != null) {
      chain.add(cursor);
      if (cursor == rootContainerId) break;
      cursor = _visibleParents[cursor];
    }
    return [for (var i = chain.length - 1; i >= 0; i--) chain[i]];
  }

  String? _resolveVisibleTarget(String rawId) {
    if (_visibleNodes.containsKey(rawId)) return rawId;
    var cursor = _allParents[rawId];
    while (cursor != null) {
      if (_visibleNodes.containsKey(cursor)) return cursor;
      cursor = _allParents[cursor];
    }
    return null;
  }

  void _addEdge({
    required String scopeContainerId,
    required String fromSocketId,
    required String toSocketId,
    required String fromCardId,
    required String toCardId,
    required String color,
    String? label,
    WireStrokeStyle strokeStyle = .solid,
    bool isStartMarker = false,
    bool isEntrySubStub = false,
  }) {
    if (toSocketId.startsWith('in:')) {
      _westIntakeCounts[toSocketId] = (_westIntakeCounts[toSocketId] ?? 0) + 1;
    }
    final id = 'w${_edgeSeq++}';
    _rawEdges.add(
      GraphEdge(
        id: id,
        chainGroupId: id,
        scopeContainerId: scopeContainerId,
        fromSocketId: fromSocketId,
        toSocketId: toSocketId,
        fromCardId: fromCardId,
        toCardId: toCardId,
        color: color,
        label: label,
        strokeStyle: strokeStyle,
        isStartMarker: isStartMarker,
        isEntrySubStub: isEntrySubStub,
      ),
    );
  }

  List<GraphEdge> _assignChainGroups(
    List<GraphEdge> edges,
    Set<String> barrierSockets,
  ) {
    final dsu = _DisjointSet(edges.length);
    final firstEdgeByRelay = <String, int>{};
    for (var i = 0; i < edges.length; i++) {
      _linkChainEndpoints(edges[i], i, firstEdgeByRelay, dsu);
    }

    final groupColors = _resolveChainColors(edges, dsu);
    return [
      for (var i = 0; i < edges.length; i++)
        GraphEdge(
          id: edges[i].id,
          chainGroupId: 'chain_${dsu.find(i)}',
          scopeContainerId: edges[i].scopeContainerId,
          fromSocketId: edges[i].fromSocketId,
          toSocketId: edges[i].toSocketId,
          fromCardId: edges[i].fromCardId,
          toCardId: edges[i].toCardId,
          color: groupColors[dsu.find(i)] ?? edges[i].color,
          label: edges[i].label,
          strokeStyle: edges[i].strokeStyle,
          isStartMarker: edges[i].isStartMarker,
          isEntrySubStub: edges[i].isEntrySubStub,
          targetsBarrier: barrierSockets.contains(edges[i].toSocketId),
        ),
    ];
  }

  void _linkChainEndpoints(
    GraphEdge edge,
    int index,
    Map<String, int> firstEdgeByRelay,
    _DisjointSet dsu,
  ) {
    for (final socketId in [edge.fromSocketId, edge.toSocketId]) {
      if (!SocketIds.isChainRelaySocket(socketId)) continue;
      final normalized = socketId.startsWith('epbIn:')
          ? 'epb:${socketId.substring(6)}'
          : socketId;
      final existing = firstEdgeByRelay[normalized];
      if (existing == null) {
        firstEdgeByRelay[normalized] = index;
      } else {
        dsu.union(existing, index);
      }
    }
  }

  Map<int, String> _resolveChainColors(
    List<GraphEdge> edges,
    _DisjointSet dsu,
  ) {
    final colors = <int, String>{};
    for (var i = 0; i < edges.length; i++) {
      final root = dsu.find(i);
      final current = colors[root];
      final candidate = edges[i].color;
      if (current == null || candidate == ScenePalette.wireAbort) {
        colors[root] = candidate;
      }
    }
    return colors;
  }
}

final class _PendingOutgoing {
  final String trigger;
  final TransitionSpec transition;
  final String color;
  final bool isAfter;
  final bool isCompletion;
  final bool isBorderTarget;
  final bool forceSolidStroke;
  final String? semanticHint;

  const _PendingOutgoing({
    required this.trigger,
    required this.transition,
    required this.color,
    required this.isAfter,
    required this.isCompletion,
    required this.isBorderTarget,
    required this.forceSolidStroke,
    required this.semanticHint,
  });
}

final class _DisjointSet {
  final List<int> _parent;

  _DisjointSet(int count) : _parent = [for (var i = 0; i < count; i++) i];

  int find(int x) {
    var cursor = x;
    while (_parent[cursor] != cursor) {
      _parent[cursor] = _parent[_parent[cursor]];
      cursor = _parent[cursor];
    }
    return cursor;
  }

  void union(int a, int b) {
    final ra = find(a);
    final rb = find(b);
    if (ra != rb) _parent[rb] = ra;
  }
}

String? _formatLabel(String? guard, String? action) {
  final hasGuard = guard != null && guard.trim().isNotEmpty;
  final hasAction = action != null && action.trim().isNotEmpty;
  if (!hasGuard && !hasAction) return null;
  if (hasGuard && hasAction) return '[$guard] / $action';
  if (hasGuard) return '[$guard]';
  return '/ $action';
}
