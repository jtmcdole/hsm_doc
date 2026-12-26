import '../model/document.dart';
import '../model/validator.dart';
import '../scene/palette.dart';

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

/// Normalized visual edge ready for ranking and routing.
final class GraphEdge {
  /// Unique edge identifier.
  final String id;

  /// Shared identifier connecting segments of a compound PSSM port chain.
  final String chainGroupId;

  /// Container ID whose coordinate frame routes this edge.
  final String scopeContainerId;

  /// Source socket ID (`out:...`, `ep:...`, `xp:...`, `init:...`, `hist...`).
  final String fromSocketId;

  /// Destination socket ID (`in:...`, `ep:...`, `xp:...`).
  final String toSocketId;

  /// Source card ID (or [rootContainerId] for root start markers).
  final String fromCardId;

  /// Destination card ID.
  final String toCardId;

  /// Optional wire pill label (used for border-port guards/actions and initial
  /// actions not already shown on a handler row).
  final String? label;

  /// Wire stroke color hex string.
  final String color;

  /// Whether this edge renders dashed (such as history transitions).
  final bool isDashed;

  /// Whether this edge originates at an `initial` or history start marker.
  final bool isStartMarker;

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
    this.isDashed = false,
    this.isStartMarker = false,
    this.targetsBarrier = false,
  });

  /// Returns a copy with updated [chainGroupId] and [color].
  GraphEdge withChain({required String chainGroupId, required String color}) =>
      GraphEdge(
        id: id,
        chainGroupId: chainGroupId,
        scopeContainerId: scopeContainerId,
        fromSocketId: fromSocketId,
        toSocketId: toSocketId,
        fromCardId: fromCardId,
        toCardId: toCardId,
        color: color,
        label: label,
        isDashed: isDashed,
        isStartMarker: isStartMarker,
        targetsBarrier: targetsBarrier,
      );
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

  /// Handler row specs prepared for every visible state.
  final Map<String, List<HandlerSpec>> handlersByState;

  /// History badges (`H`, `H*`) shown on each state's header bar.
  final Map<String, List<String>> historyBadgesByState;

  /// Exit point socket IDs (`xp:<owner>:<port>`) synchronized across 2+
  /// orthogonal regions of a parallel state.
  final Set<String> barrierExitSockets;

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
    required this.historyBadgesByState,
    required this.barrierExitSockets,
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

  /// West input socket on [stateId].
  static String input(String stateId) => 'in:$stateId';

  /// East handler output socket on [stateId] at [index].
  static String output(String stateId, int index) => 'out:$stateId:$index';

  /// West `EntryPoint` border socket for [port] on [ownerId].
  static String entryPoint(String ownerId, String port) => 'ep:$ownerId:$port';

  /// East `ExitPoint` border socket for [port] on [ownerId].
  static String exitPoint(String ownerId, String port) => 'xp:$ownerId:$port';

  /// Initial start marker socket inside [containerId].
  static String initial(String containerId) => 'init:$containerId';

  /// Shallow history default marker socket inside [containerId].
  static String shallowHistory(String containerId) => 'histH:$containerId';

  /// Deep history default marker socket inside [containerId].
  static String deepHistory(String containerId) => 'histHStar:$containerId';

  /// Whether [socketId] identifies an `EntryPoint` or `ExitPoint` border port.
  static bool isBorderSocket(String socketId) =>
      socketId.startsWith('ep:') || socketId.startsWith('xp:');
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
  final Map<String, Set<String>> _historyBadges = {};
  final Map<String, Set<String>> _exitIncomingRegions = {};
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
      historyBadgesByState: historyLists,
      barrierExitSockets: barrierSockets,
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
        _addEdge(
          scopeContainerId: rootContainerId,
          fromSocketId: SocketIds.initial(rootContainerId),
          toSocketId: SocketIds.input(target),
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
        _addEdge(
          scopeContainerId: id,
          fromSocketId: SocketIds.initial(id),
          toSocketId: SocketIds.input(target),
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
      isDashed: true,
      isStartMarker: true,
    );
  }

  void _extractEntryPointBranches(String ownerId, StateNode node) {
    for (final MapEntry(key: port, value: spec) in node.entryPoints.entries) {
      if (spec.isDefaultEntry) continue;
      final fromSocket = SocketIds.entryPoint(ownerId, port);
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
        );
      }
    }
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
        );
      }
    }
  }

  void _extractStateHandlers(String stateId, StateNode node) {
    final handlers = _handlersByState[stateId]!;
    for (final MapEntry(key: event, value: branches) in node.on.entries) {
      for (final branch in branches) {
        _addHandlerAndEdge(
          stateId: stateId,
          handlers: handlers,
          trigger: event,
          transition: branch,
          semanticHint: '$event ${branch.to ?? branch.exit ?? ''}',
        );
      }
    }
    for (final after in node.after) {
      _addHandlerAndEdge(
        stateId: stateId,
        handlers: handlers,
        trigger: 'AFTER ${after.duration}',
        transition: after.transition,
        isAfter: true,
        semanticHint: after.transition.to ?? after.transition.exit ?? '',
      );
    }
    for (final comp in node.completion) {
      _addHandlerAndEdge(
        stateId: stateId,
        handlers: handlers,
        trigger: 'completion',
        transition: comp,
        isCompletion: true,
        semanticHint: comp.to ?? comp.exit ?? '',
      );
    }
  }

  void _extractPseudostateBranches(String stateId, StateNode node) {
    final handlers = _handlersByState[stateId]!;
    for (var i = 0; i < node.branches.length; i++) {
      final branch = node.branches[i];
      _addHandlerAndEdge(
        stateId: stateId,
        handlers: handlers,
        trigger: branch.guard != null ? 'when' : 'branch ${i + 1}',
        transition: branch,
        semanticHint: branch.to ?? branch.exit ?? '',
      );
    }
    if (node.elseBranch case final fallback?) {
      _addHandlerAndEdge(
        stateId: stateId,
        handlers: handlers,
        trigger: 'else',
        transition: fallback,
        semanticHint: fallback.to ?? fallback.exit ?? '',
      );
    }
    for (var i = 0; i < node.targets.length; i++) {
      final target = node.targets[i];
      _addHandlerAndEdge(
        stateId: stateId,
        handlers: handlers,
        trigger: 'fork ${i + 1}',
        transition: target,
        semanticHint: target.to ?? '',
      );
    }
  }

  void _addHandlerAndEdge({
    required String stateId,
    required List<HandlerSpec> handlers,
    required String trigger,
    required TransitionSpec transition,
    bool isAfter = false,
    bool isCompletion = false,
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
      handlers.add(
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

    final index = handlers.length;
    final socketId = SocketIds.output(stateId, index);
    handlers.add(
      HandlerSpec(
        trigger: trigger,
        guard: transition.guard,
        action: transition.action,
        isInternal: false,
        kind: transition.kind,
        socketId: socketId,
        color: color,
      ),
    );

    _emitResolvedTransition(
      sourceId: stateId,
      fromSocketId: socketId,
      transition: transition,
      explicitScope: null,
      allowSameOwnerExit: false,
      label: null,
      semanticHint: semanticHint,
      isAfter: isAfter,
      isCompletion: isCompletion,
      isBorderChain: isBorderTarget,
    );
  }

  void _emitResolvedTransition({
    required String sourceId,
    required String fromSocketId,
    required TransitionSpec transition,
    required String? explicitScope,
    required bool allowSameOwnerExit,
    required String? label,
    required String? semanticHint,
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
        explicitScope ??
        exitOwnerId ??
        _resolveEdgeScope(sourceId, toCardId);

    final color = ScenePalette.wireColor(
      isAfter: isAfter,
      isCompletion: isCompletion,
      isHistory: transition.history != .none,
      isBorderChain: isBorderChain || transition.entry != null || exitOwnerId != null,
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
      isDashed: transition.history != .none,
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
    // Walk down shared ancestor chain (excluding cards themselves so sibling
    // edges scope to their shared parent container).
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
    bool isDashed = false,
    bool isStartMarker = false,
  }) {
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
        isDashed: isDashed,
        isStartMarker: isStartMarker,
      ),
    );
  }

  List<GraphEdge> _assignChainGroups(
    List<GraphEdge> edges,
    Set<String> barrierSockets,
  ) {
    final dsu = _DisjointSet(edges.length);
    final firstEdgeByBorder = <String, int>{};
    for (var i = 0; i < edges.length; i++) {
      _linkBorderEndpoints(edges[i], i, firstEdgeByBorder, dsu);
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
          isDashed: edges[i].isDashed,
          isStartMarker: edges[i].isStartMarker,
          targetsBarrier: barrierSockets.contains(edges[i].toSocketId),
        ),
    ];
  }

  void _linkBorderEndpoints(
    GraphEdge edge,
    int index,
    Map<String, int> firstEdgeByBorder,
    _DisjointSet dsu,
  ) {
    for (final socketId in [edge.fromSocketId, edge.toSocketId]) {
      if (!SocketIds.isBorderSocket(socketId)) continue;
      final existing = firstEdgeByBorder[socketId];
      if (existing == null) {
        firstEdgeByBorder[socketId] = index;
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
