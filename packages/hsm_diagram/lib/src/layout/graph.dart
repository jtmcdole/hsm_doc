import '../model/document.dart';
import '../model/source_span_index.dart';
import '../model/validator.dart';
import '../scene/palette.dart';
import '../scene/scene.dart';

/// Root container identifier for top-level states in an [HsmDocument].
const rootContainerId = '__root__';

/// Normalized row specification for an outgoing or internal handler on a card,
/// preserved in developer YAML declaration order.
final class HandlerSpec {
  /// Trigger text (event name, duration like `30s`, `completion`, or `else`).
  final String trigger;

  /// Optional guard expression without brackets.
  final String? guard;

  /// Optional action label without leading slash.
  final String? action;

  /// Whether this handler executes internally with no outgoing socket.
  final bool isInternal;

  /// Whether this handler is a downward `local` transition targeting a
  /// descendant inside the same state.
  final bool isDownwardLocal;

  /// Whether this handler comes from an `after:` timer specification.
  final bool isAfter;

  /// Edge kind determining socket shape (`hollowRing` vs `dot`).
  final EdgeKind kind;

  /// Socket identifier when non-internal (`out:<stateId>:<index>`).
  final String? socketId;

  /// Accent color for the outgoing socket.
  final String color;

  /// Canonical 1:1 YAML source key for this handler row.
  final String? sourceKey;

  /// Creates a [HandlerSpec].
  const HandlerSpec({
    required this.trigger,
    required this.isInternal,
    required this.kind,
    required this.color,
    this.isDownwardLocal = false,
    this.isAfter = false,
    this.guard,
    this.action,
    this.socketId,
    this.sourceKey,
  });
}

/// Specification for one Rank `-1` branch sub-row docked beside a multi-branch
/// `EntryPoint` pill inside a composite container.
final class EntryBranchSpec {
  /// Owning `EntryPoint` port name.
  final String portName;

  /// Branch index within the port.
  final int branchIndex;

  /// Compact pill text (`[hasWarmCache]`, `[else]`, etc.).
  final String text;

  /// Left-edge connector anchor ID on the sub-row pill.
  final String inSocketId;

  /// Right-edge output socket ID on the sub-row pill.
  final String outSocketId;

  /// Accent color shared with the border chain.
  final String color;

  /// Direct target child ID inside the container (used for vertical alignment).
  final String? targetCardId;

  /// Whether this branch passes directly through to a same-owner `ExitPoint`.
  final bool isPassThrough;

  /// Canonical 1:1 YAML source key for this entry branch (`...#entryPoint:<p>#<i>`).
  final String? sourceKey;

  /// Creates an [EntryBranchSpec].
  const EntryBranchSpec({
    required this.portName,
    required this.branchIndex,
    required this.text,
    required this.inSocketId,
    required this.outSocketId,
    required this.color,
    this.targetCardId,
    this.isPassThrough = false,
    this.sourceKey,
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

  /// Source socket ID (`out:...`, `epOut:...`, `epb:...`, `xp:...`, `init:...`,
  /// `histHOut:...`, `histHStarOut:...`).
  final String fromSocketId;

  /// Destination socket ID (`in:...`, `inH:...`, `inHStar:...`, `inLocal:...`,
  /// `initPin:...`, `ep:...`, `xpIn:...`, `epbIn:...`).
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

  /// Whether this edge originates at an `initial` or history default anchor.
  final bool isStartMarker;

  /// Whether this edge is a short connector from an attached `EntryPoint` pill
  /// into a docked `.any` branch sub-pill.
  final bool isEntrySubStub;

  /// Whether this edge leaves leftward from a downward-local `◎` socket and
  /// routes up the container's interior-left alley.
  final bool isDownwardLocal;

  /// Whether this edge targets an interior upward-local anchor `inLocal:...`.
  final bool isUpwardLocal;

  /// Whether this edge targets a synchronized parallel `ExitPoint` barrier.
  final bool targetsBarrier;

  /// Whether chain-color unification must keep this edge's own source-trigger
  /// color (for example, an `after:` timer wire targeting a border port).
  final bool preserveOwnColor;

  /// Canonical 1:1 YAML source key of the single declaration emitting this edge.
  final String? sourceKey;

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
    this.isDownwardLocal = false,
    this.isUpwardLocal = false,
    this.targetsBarrier = false,
    this.preserveOwnColor = false,
    this.sourceKey,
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

  /// Slash-separated qualified YAML path for every state ID.
  final Map<String, String> qualifiedPathByStateId;

  /// Nesting depth (`0` for top-level states) for every visible state.
  final Map<String, int> depthById;

  /// Direct visible child IDs for every container (including [rootContainerId]).
  final Map<String, List<String>> childrenByContainer;

  /// States treated as collapsed (from YAML or interactive overrides).
  final Set<String> collapsedIds;

  /// Handler row specs prepared for every visible state in YAML declaration
  /// order.
  final Map<String, List<HandlerSpec>> handlersByState;

  /// Inline detail text attached to single-branch `EntryPoint` pills keyed by
  /// `ep:<owner>:<port>`.
  final Map<String, String> entryPillDetails;

  /// Optional action text docked flush on the interior right edge of a
  /// left-border `[H]` or `[H*]` socket, keyed by `inH:<id>` / `inHStar:<id>`.
  final Map<String, String> historyDetails;

  /// Multi-branch `.any` `EntryPoint` sub-row specs keyed by composite owner ID.
  final Map<String, List<EntryBranchSpec>> entrySubRowsByOwner;

  /// `EntryPoint` socket IDs (`ep:...`) whose branches pass straight through to
  /// a same-owner `ExitPoint`.
  final Set<String> passThroughEntrySockets;

  /// States showing a left-border `[H]` socket (targeted via shallow history or
  /// declaring `shallowHistoryDefault`).
  final Set<String> shallowHistoryStates;

  /// States showing a left-border `[H*]` socket (targeted via deep history or
  /// declaring `deepHistoryDefault`).
  final Set<String> deepHistoryStates;

  /// Initial target state IDs receiving a dedicated top-left crown `[*]` pin.
  final Set<String> initialCrownTargets;

  /// Ancestor container IDs receiving an upward `local` transition from a
  /// descendant (placed as an interior hollow-ring wall anchor `inLocal:<id>`).
  final Set<String> upwardLocalAncestors;

  /// Container IDs with at least one downward `local` transition requiring an
  /// interior-left lane.
  final Set<String> downwardLocalContainers;

  /// Exit point socket IDs (`xp:<owner>:<port>`) synchronized across 2+
  /// orthogonal regions of a parallel state.
  final Set<String> barrierExitSockets;

  /// Number of direct non-initial incoming wires targeting each `in:<stateId>`
  /// West intake rail socket.
  final Map<String, int> westIntakeCounts;

  /// All normalized visual edges with assigned [GraphEdge.chainGroupId].
  final List<GraphEdge> edges;

  /// Creates a [DiagramGraph].
  const DiagramGraph({
    required this.document,
    required this.nodesById,
    required this.parentById,
    required this.qualifiedPathByStateId,
    required this.depthById,
    required this.childrenByContainer,
    required this.collapsedIds,
    required this.handlersByState,
    required this.entryPillDetails,
    required this.historyDetails,
    required this.entrySubRowsByOwner,
    required this.passThroughEntrySockets,
    required this.shallowHistoryStates,
    required this.deepHistoryStates,
    required this.initialCrownTargets,
    required this.upwardLocalAncestors,
    required this.downwardLocalContainers,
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

  /// Returns the slash-separated qualified YAML path for [stateId].
  String qualifiedPathOf(String stateId) =>
      qualifiedPathByStateId[stateId] ?? stateId;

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

  /// Whether [candidateDescendant] lies strictly inside [ancestorId].
  bool isStrictDescendant(String candidateDescendant, String ancestorId) {
    var cursor = parentById[candidateDescendant];
    while (cursor != null && cursor != rootContainerId) {
      if (cursor == ancestorId) return true;
      cursor = parentById[cursor];
    }
    return false;
  }
}

/// Socket ID helpers shared across graph extraction and layout.
final class SocketIds {
  const SocketIds._();

  /// West intake rail socket on [stateId].
  static String input(String stateId) => 'in:$stateId';

  /// Dedicated top-left header crown pin for `[*]` initial transition.
  static String initialPin(String stateId) => 'initPin:$stateId';

  /// Interior wall hollow-ring anchor receiving upward `local` transitions on
  /// [ancestorId].
  static String localReturn(String ancestorId) => 'inLocal:$ancestorId';

  /// Left-border shallow history socket (`[H]`) on [stateId] (exterior side).
  static String inputHistoryShallow(String stateId) => 'inH:$stateId';

  /// Interior right edge of the left-border `[H]` socket feeding
  /// `shallowHistoryDefault`.
  static String historyShallowOut(String stateId) => 'histHOut:$stateId';

  /// Left-border deep history socket (`[H*]`) on [stateId] (exterior side).
  static String inputHistoryDeep(String stateId) => 'inHStar:$stateId';

  /// Interior right edge of the left-border `[H*]` socket feeding
  /// `deepHistoryDefault`.
  static String historyDeepOut(String stateId) => 'histHStarOut:$stateId';

  /// Handler output socket on [stateId] at [index].
  static String output(String stateId, int index) => 'out:$stateId:$index';

  /// Exterior West `EntryPoint` border diamond for [port] on [ownerId].
  static String entryPoint(String ownerId, String port) => 'ep:$ownerId:$port';

  /// Interior right edge of an attached `EntryPoint` pill for [port] on
  /// [ownerId].
  static String entryPillOut(String ownerId, String port) =>
      'epOut:$ownerId:$port';

  /// Left connector anchor of a Rank `-1` entry sub-row pill.
  static String entryBranchIn(String ownerId, String port, int index) =>
      'epbIn:$ownerId:$port:$index';

  /// Right output socket of a Rank `-1` entry sub-row pill.
  static String entryBranchOut(String ownerId, String port, int index) =>
      'epb:$ownerId:$port:$index';

  /// Interior left edge of an attached `ExitPoint` pill (or attached barrier
  /// bar) receiving internal child transitions.
  static String exitPillIn(String ownerId, String port) =>
      'xpIn:$ownerId:$port';

  /// Exterior East `ExitPoint` border diamond for [port] on [ownerId].
  static String exitPoint(String ownerId, String port) => 'xp:$ownerId:$port';

  /// Initial start marker socket inside [containerId].
  static String initial(String containerId) => 'init:$containerId';

  /// Normalizes relay socket IDs (border pills, sub-rows, and left-border
  /// history boxes) to a shared key for compound PSSM `chainGroupId` grouping.
  static String? chainRelayKey(String socketId) {
    if (socketId.startsWith('ep:')) return socketId;
    if (socketId.startsWith('epOut:')) return 'ep:${socketId.substring(6)}';
    if (socketId.startsWith('xp:')) return socketId;
    if (socketId.startsWith('xpIn:')) return 'xp:${socketId.substring(5)}';
    if (socketId.startsWith('epb:')) {
      final lastColon = socketId.lastIndexOf(':');
      if (lastColon > 4) return 'ep:${socketId.substring(4, lastColon)}';
      return socketId;
    }
    if (socketId.startsWith('epbIn:')) return 'epb:${socketId.substring(6)}';
    if (socketId.startsWith('inH:')) return socketId;
    if (socketId.startsWith('histHOut:')) return 'inH:${socketId.substring(9)}';
    if (socketId.startsWith('inHStar:')) return socketId;
    if (socketId.startsWith('histHStarOut:')) {
      return 'inHStar:${socketId.substring(13)}';
    }
    return null;
  }
}

final class _GraphBuilder {
  final HsmDocument _document;
  final Set<String> _collapsedOverrides;

  final Map<String, StateNode> _allNodes = {};
  final Map<String, String?> _allParents = {};
  final Map<String, String> _qualifiedPaths = {};
  final Map<String, StateNode> _visibleNodes = {};
  final Map<String, String> _visibleParents = {};
  final Map<String, int> _depthById = {};
  final Map<String, List<String>> _childrenByContainer = {};
  final Set<String> _collapsedIds = {};
  final Map<String, List<HandlerSpec>> _handlersByState = {};
  final Map<String, String> _entryPillDetails = {};
  final Map<String, String> _historyDetails = {};
  final Map<String, List<EntryBranchSpec>> _entrySubRowsByOwner = {};
  final Set<String> _passThroughEntrySockets = {};
  final Set<String> _shallowHistoryStates = {};
  final Set<String> _deepHistoryStates = {};
  final Set<String> _initialCrownTargets = {};
  final Set<String> _upwardLocalAncestors = {};
  final Set<String> _downwardLocalContainers = {};
  final Map<String, Set<String>> _exitIncomingRegions = {};
  final Map<String, int> _westIntakeCounts = {};
  final List<GraphEdge> _rawEdges = [];
  var _edgeSeq = 0;

  _GraphBuilder(this._document, this._collapsedOverrides);

  DiagramGraph build() {
    final rootChildren = _document.isParallelRoot
        ? _document.regions
        : _document.states;

    _indexAll(rootChildren, null, null);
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
    return DiagramGraph(
      title: _document.machine,
      document: _document,
      nodesById: _visibleNodes,
      parentById: _visibleParents,
      qualifiedPathByStateId: _qualifiedPaths,
      depthById: _depthById,
      childrenByContainer: _childrenByContainer,
      collapsedIds: _collapsedIds,
      handlersByState: _handlersByState,
      entryPillDetails: _entryPillDetails,
      historyDetails: _historyDetails,
      entrySubRowsByOwner: _entrySubRowsByOwner,
      passThroughEntrySockets: _passThroughEntrySockets,
      shallowHistoryStates: _shallowHistoryStates,
      deepHistoryStates: _deepHistoryStates,
      initialCrownTargets: _initialCrownTargets,
      upwardLocalAncestors: _upwardLocalAncestors,
      downwardLocalContainers: _downwardLocalContainers,
      barrierExitSockets: barrierSockets,
      westIntakeCounts: _westIntakeCounts,
      edges: chainedEdges,
    );
  }

  void _indexAll(
    Map<String, StateNode> children,
    String? parentId,
    String? parentPath,
  ) {
    for (final MapEntry(:key, :value) in children.entries) {
      final path = parentPath == null ? key : '$parentPath/$key';
      _allNodes.putIfAbsent(key, () => value);
      _allParents.putIfAbsent(key, () => parentId);
      _qualifiedPaths.putIfAbsent(key, () => path);
      _indexAll(value.childMap, key, path);
    }
  }

  String _pathOf(String stateId) => _qualifiedPaths[stateId] ?? stateId;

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
          hasChildren && (value.collapsed || _collapsedOverrides.contains(key));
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
          sourceKey: SourceKeys.lifecycle(SourceKeys.rootPath, 'initial'),
        );
      }
    }
  }

  void _extractStateEdges(String id, StateNode node) {
    final isExpanded = !_collapsedIds.contains(id);

    if (node.shallowHistoryDefault != null) _shallowHistoryStates.add(id);
    if (node.deepHistoryDefault != null) _deepHistoryStates.add(id);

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
          sourceKey: SourceKeys.lifecycle(_pathOf(id), 'initial'),
        );
      }
    }
    _extractHistoryDefaultWire(
      id,
      node.shallowHistoryDefault,
      SocketIds.inputHistoryShallow(id),
      SocketIds.historyShallowOut(id),
      sourceKey: SourceKeys.shallowHistoryDefault(_pathOf(id)),
    );
    _extractHistoryDefaultWire(
      id,
      node.deepHistoryDefault,
      SocketIds.inputHistoryDeep(id),
      SocketIds.historyDeepOut(id),
      sourceKey: SourceKeys.deepHistoryDefault(_pathOf(id)),
    );
  }

  void _extractHistoryDefaultWire(
    String containerId,
    HistoryDefaultSpec? spec,
    String historySocketId,
    String fromSocket, {
    required String sourceKey,
  }) {
    if (spec == null) return;
    if (_formatLabel(null, spec.action) case final detail?) {
      _historyDetails[historySocketId] = detail;
    }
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
      label: null,
      strokeStyle: .historyDotted,
      sourceKey: sourceKey,
    );
  }

  void _extractEntryPointBranches(String ownerId, StateNode node) {
    final isParallel = node.effectiveType == .parallel;
    for (final MapEntry(key: port, value: spec) in node.entryPoints.entries) {
      _extractSingleEntryPoint(
        ownerId,
        node,
        port,
        spec,
        isParallel: isParallel,
      );
    }
  }

  void _extractSingleEntryPoint(
    String ownerId,
    StateNode node,
    String port,
    BorderSpec spec, {
    required bool isParallel,
  }) {
    final portSocket = SocketIds.entryPoint(ownerId, port);
    final pillOutSocket = SocketIds.entryPillOut(ownerId, port);

    if (spec.isDefaultEntry) {
      _handleDefaultEntry(
        ownerId,
        node,
        port,
        portSocket,
        pillOutSocket,
        isParallel,
      );
      return;
    }

    if (!isParallel && spec.branches.length >= 2) {
      _extractMultiBranchEntrySubRows(
        ownerId,
        port,
        pillOutSocket,
        spec.branches,
      );
      return;
    }

    final isSingle = spec.branches.length == 1;
    if (isSingle) {
      final single = spec.branches.single;
      if (_formatLabel(single.guard, single.action) case final detail?) {
        _entryPillDetails[portSocket] = detail;
      }
      if (single.exit != null) {
        _passThroughEntrySockets.add(portSocket);
      }
    }

    final ownerPath = _pathOf(ownerId);
    for (var i = 0; i < spec.branches.length; i++) {
      final branch = spec.branches[i];
      _emitResolvedTransition(
        sourceId: ownerId,
        fromSocketId: pillOutSocket,
        transition: branch,
        explicitScope: ownerId,
        allowSameOwnerExit: true,
        label: isSingle ? null : _formatLabel(branch.guard, branch.action),
        semanticHint: '$port ${branch.to ?? branch.exit ?? ''}',
        isBorderChain: true,
        strokeStyle: .solid,
        sourceKey: SourceKeys.entryPoint(
          ownerPath,
          port,
          branchIndex: isSingle ? null : i,
        ),
      );
    }
  }

  void _handleDefaultEntry(
    String ownerId,
    StateNode node,
    String port,
    String portSocket,
    String pillOutSocket,
    bool isParallel,
  ) {
    _entryPillDetails[portSocket] = '⇥ default';
    if (isParallel) return;
    if (node.initial case final initialId?) {
      final target = _resolveVisibleTarget(initialId);
      if (target != null) {
        _addEdge(
          scopeContainerId: ownerId,
          fromSocketId: pillOutSocket,
          toSocketId: SocketIds.input(target),
          fromCardId: ownerId,
          toCardId: target,
          color: ScenePalette.wireBorder,
          strokeStyle: .localDashed,
          sourceKey: SourceKeys.entryPoint(_pathOf(ownerId), port),
        );
      }
    }
  }

  void _extractMultiBranchEntrySubRows(
    String ownerId,
    String port,
    String pillOutSocket,
    List<TransitionSpec> branches,
  ) {
    final subRows = _entrySubRowsByOwner[ownerId] ??= [];
    final ownerPath = _pathOf(ownerId);
    // Preserve strict YAML declaration order while keeping any unguarded /
    // [else] branch strictly last at the bottom of the attached split-pill,
    // retaining original YAML branch indices for 1:1 sourceKey mapping.
    final ordered = <(int origIdx, TransitionSpec branch)>[
      for (var i = 0; i < branches.length; i++)
        if (branches[i].guard != null) (i, branches[i]),
      for (var i = 0; i < branches.length; i++)
        if (branches[i].guard == null) (i, branches[i]),
    ];
    final hasGuard = ordered.first.$2.guard != null;

    for (var i = 0; i < ordered.length; i++) {
      final (origIdx, branch) = ordered[i];
      final branchKey = SourceKeys.entryPoint(
        ownerPath,
        port,
        branchIndex: origIdx,
      );
      final text = _entrySubRowText(branch, ordered.length, hasGuard);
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
          isPassThrough: branch.exit != null,
          sourceKey: branchKey,
        ),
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
        sourceKey: branchKey,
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
    final ownerPath = _pathOf(ownerId);
    for (final MapEntry(key: port, value: spec) in node.exitPoints.entries) {
      if (spec.isDefaultEntry) continue;
      final fromSocket = SocketIds.exitPoint(ownerId, port);
      final multi = spec.branches.length > 1;
      for (var i = 0; i < spec.branches.length; i++) {
        final branch = spec.branches[i];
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
          sourceKey: SourceKeys.exitPoint(
            ownerPath,
            port,
            branchIndex: multi ? i : null,
          ),
        );
      }
    }
  }

  void _extractStateHandlers(String stateId, StateNode node) {
    final statePath = _pathOf(stateId);
    // Preserve developer YAML declaration order across on / after / completion.
    for (final MapEntry(key: event, value: branches) in node.on.entries) {
      final multi = branches.length > 1;
      for (var i = 0; i < branches.length; i++) {
        final branch = branches[i];
        _addSingleHandler(
          stateId: stateId,
          trigger: event,
          transition: branch,
          semanticHint: '$event ${branch.to ?? branch.exit ?? ''}',
          sourceKey: SourceKeys.onEvent(
            statePath,
            event,
            branchIndex: multi ? i : null,
          ),
        );
      }
    }
    final afterCounts = <String, int>{};
    for (final after in node.after) {
      afterCounts[after.duration] = (afterCounts[after.duration] ?? 0) + 1;
    }
    final afterSeen = <String, int>{};
    for (final after in node.after) {
      final idx = afterSeen[after.duration] ?? 0;
      afterSeen[after.duration] = idx + 1;
      final multi = (afterCounts[after.duration] ?? 0) > 1;
      _addSingleHandler(
        stateId: stateId,
        trigger: after.duration,
        transition: after.transition,
        isAfter: true,
        semanticHint: after.transition.to ?? after.transition.exit ?? '',
        sourceKey: SourceKeys.after(
          statePath,
          after.duration,
          branchIndex: multi ? idx : null,
        ),
      );
    }
    final multiComp = node.completion.length > 1;
    for (var i = 0; i < node.completion.length; i++) {
      final comp = node.completion[i];
      _addSingleHandler(
        stateId: stateId,
        trigger: 'completion',
        transition: comp,
        isCompletion: true,
        semanticHint: comp.to ?? comp.exit ?? '',
        sourceKey: SourceKeys.completion(
          statePath,
          branchIndex: multiComp ? i : null,
        ),
      );
    }
  }

  void _extractPseudostateBranches(String stateId, StateNode node) {
    final statePath = _pathOf(stateId);
    for (var i = 0; i < node.branches.length; i++) {
      final branch = node.branches[i];
      _addSingleHandler(
        stateId: stateId,
        trigger: branch.guard != null ? 'when' : 'branch ${i + 1}',
        transition: branch,
        semanticHint: branch.to ?? branch.exit ?? '',
        forceSolidStroke: true,
        sourceKey: SourceKeys.branch(statePath, i),
      );
    }
    if (node.elseBranch case final fallback?) {
      _addSingleHandler(
        stateId: stateId,
        trigger: 'else',
        transition: fallback,
        semanticHint: fallback.to ?? fallback.exit ?? '',
        forceSolidStroke: true,
        sourceKey: SourceKeys.elseBranch(statePath),
      );
    }
    for (var i = 0; i < node.targets.length; i++) {
      final target = node.targets[i];
      _addSingleHandler(
        stateId: stateId,
        trigger: 'fork ${i + 1}',
        transition: target,
        semanticHint: target.to ?? '',
        forceSolidStroke: true,
        sourceKey: SourceKeys.branch(statePath, i),
      );
    }
  }

  void _addSingleHandler({
    required String stateId,
    required String trigger,
    required TransitionSpec transition,
    bool isAfter = false,
    bool isCompletion = false,
    bool forceSolidStroke = false,
    String? semanticHint,
    String? sourceKey,
  }) {
    final handlers = _handlersByState[stateId]!;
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
          isAfter: isAfter,
          kind: transition.kind,
          color: color,
          sourceKey: sourceKey,
        ),
      );
      return;
    }

    final isDownwardLocal =
        !forceSolidStroke &&
        transition.kind == .local &&
        transition.entry == null &&
        transition.exit == null &&
        transition.to != null &&
        _isStrictVisibleDescendant(transition.to!, stateId);

    if (isDownwardLocal) {
      _downwardLocalContainers.add(stateId);
    }

    final index = handlers.length;
    final socketId = SocketIds.output(stateId, index);
    final strokeStyle = _resolveStrokeStyle(
      transition,
      forceSolid: forceSolidStroke || isBorderTarget,
    );

    handlers.add(
      HandlerSpec(
        trigger: trigger,
        guard: transition.guard,
        action: transition.action,
        isInternal: false,
        isDownwardLocal: isDownwardLocal,
        isAfter: isAfter,
        kind: forceSolidStroke ? .external : transition.kind,
        socketId: socketId,
        color: color,
        sourceKey: sourceKey,
      ),
    );

    _emitResolvedTransition(
      sourceId: stateId,
      fromSocketId: socketId,
      transition: transition,
      explicitScope: isDownwardLocal ? stateId : null,
      allowSameOwnerExit: false,
      label: null,
      semanticHint: semanticHint,
      isAfter: isAfter,
      isCompletion: isCompletion,
      isBorderChain: isBorderTarget,
      isDownwardLocal: isDownwardLocal,
      strokeStyle: strokeStyle,
      sourceKey: sourceKey,
    );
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
    bool isDownwardLocal = false,
    String? sourceKey,
  }) {
    if (transition.isInternal) return;

    final resolved = _resolveDestination(
      sourceId: sourceId,
      transition: transition,
      allowSameOwnerExit: allowSameOwnerExit,
    );
    if (resolved == null) return;
    final (toCardId, toSocketId, exitOwnerId, isUpwardLocal) = resolved;

    if (exitOwnerId != null) {
      _recordParallelExitArrival(exitOwnerId, toSocketId, sourceId);
    }

    final scope =
        explicitScope ??
        exitOwnerId ??
        (isUpwardLocal ? toCardId : _resolveEdgeScope(sourceId, toCardId));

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
      isDownwardLocal: isDownwardLocal,
      isUpwardLocal: isUpwardLocal,
      preserveOwnColor: isAfter,
      sourceKey: sourceKey,
    );
  }

  (String toCardId, String toSocketId, String? exitOwnerId, bool isUpwardLocal)?
  _resolveDestination({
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
      return (ownerId, SocketIds.exitPillIn(ownerId, exitPort), ownerId, false);
    }

    final rawTarget = transition.to;
    if (rawTarget == null) return null;
    final visibleTarget = _resolveVisibleTarget(rawTarget);
    if (visibleTarget == null) return null;

    if (transition.entry case final entryPort?
        when visibleTarget == rawTarget) {
      return (
        visibleTarget,
        SocketIds.entryPoint(visibleTarget, entryPort),
        null,
        false,
      );
    }
    if (transition.history == .shallow && visibleTarget == rawTarget) {
      _shallowHistoryStates.add(visibleTarget);
      return (
        visibleTarget,
        SocketIds.inputHistoryShallow(visibleTarget),
        null,
        false,
      );
    }
    if (transition.history == .deep && visibleTarget == rawTarget) {
      _deepHistoryStates.add(visibleTarget);
      return (
        visibleTarget,
        SocketIds.inputHistoryDeep(visibleTarget),
        null,
        false,
      );
    }
    if (transition.kind == .local &&
        _isStrictVisibleDescendant(sourceId, visibleTarget)) {
      _upwardLocalAncestors.add(visibleTarget);
      return (visibleTarget, SocketIds.localReturn(visibleTarget), null, true);
    }
    return (visibleTarget, SocketIds.input(visibleTarget), null, false);
  }

  bool _isStrictVisibleDescendant(String nodeId, String ancestorId) {
    var cursor = _visibleParents[nodeId];
    while (cursor != null && cursor != rootContainerId) {
      if (cursor == ancestorId) return true;
      cursor = _visibleParents[cursor];
    }
    return false;
  }

  void _recordParallelExitArrival(
    String exitOwnerId,
    String exitPillInSocketId,
    String sourceId,
  ) {
    final ownerNode = _visibleNodes[exitOwnerId];
    if (ownerNode == null || ownerNode.effectiveType != .parallel) return;
    final diamondSocketId = 'xp:${exitPillInSocketId.substring(5)}';
    var cursor = sourceId;
    while (cursor != rootContainerId) {
      final parent = _visibleParents[cursor];
      if (parent == exitOwnerId) {
        (_exitIncomingRegions[diamondSocketId] ??= {}).add(cursor);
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
    bool isDownwardLocal = false,
    bool isUpwardLocal = false,
    bool preserveOwnColor = false,
    String? sourceKey,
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
        isDownwardLocal: isDownwardLocal,
        isUpwardLocal: isUpwardLocal,
        preserveOwnColor: preserveOwnColor,
        sourceKey: sourceKey,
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
          color: edges[i].preserveOwnColor
              ? edges[i].color
              : (groupColors[dsu.find(i)] ?? edges[i].color),
          label: edges[i].label,
          strokeStyle: edges[i].strokeStyle,
          isStartMarker: edges[i].isStartMarker,
          isEntrySubStub: edges[i].isEntrySubStub,
          isDownwardLocal: edges[i].isDownwardLocal,
          isUpwardLocal: edges[i].isUpwardLocal,
          targetsBarrier: _isBarrierTarget(edges[i].toSocketId, barrierSockets),
          preserveOwnColor: edges[i].preserveOwnColor,
          sourceKey: edges[i].sourceKey,
        ),
    ];
  }

  bool _isBarrierTarget(String toSocketId, Set<String> barrierSockets) {
    if (!toSocketId.startsWith('xpIn:')) return false;
    return barrierSockets.contains('xp:${toSocketId.substring(5)}');
  }

  void _linkChainEndpoints(
    GraphEdge edge,
    int index,
    Map<String, int> firstEdgeByRelay,
    _DisjointSet dsu,
  ) {
    for (final socketId in [edge.fromSocketId, edge.toSocketId]) {
      final key = SocketIds.chainRelayKey(socketId);
      if (key == null) continue;
      final existing = firstEdgeByRelay[key];
      if (existing == null) {
        firstEdgeByRelay[key] = index;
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
      if (edges[i].preserveOwnColor) continue;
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
