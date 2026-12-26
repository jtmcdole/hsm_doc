import 'dart:math' as math;

import '../model/document.dart';
import '../routing/router.dart';
import '../scene/geometry.dart';
import '../scene/palette.dart';
import '../scene/scene.dart';
import 'graph.dart';
import 'metrics.dart';
import 'ranker.dart';

/// Computes a complete [PositionedScene] from an [HsmDocument].
final class SceneLayouter {
  /// Typography and spacing constants.
  final LayoutMetrics metrics;

  /// Wire router used for S-curves and 1D-tracked corridor detours.
  final WireRouter router;

  /// Creates a [SceneLayouter].
  const SceneLayouter({
    this.metrics = const LayoutMetrics(),
    this.router = const WireRouter(),
  });

  /// Lays out [document] into an immutable [PositionedScene].
  PositionedScene layout(
    HsmDocument document, {
    Set<String> collapsedIds = const {},
  }) {
    final graph = DiagramGraph.fromDocument(
      document,
      collapsedOverrides: collapsedIds,
    );
    final rootIds = graph.childrenByContainer[rootContainerId] ?? const [];
    if (rootIds.isEmpty) {
      return PositionedScene(
        title: document.machine,
        canvas: SceneCanvas(
          width: metrics.canvasMargin * 2 + 240,
          height: metrics.canvasMargin * 2 + 120,
        ),
        cards: const [],
        sockets: const [],
        wires: const [],
      );
    }

    final inner = _layoutGroup(
      graph: graph,
      containerId: rootContainerId,
      childIds: rootIds,
      initialId: document.initial,
      shallowHistoryTarget: null,
      deepHistoryTarget: null,
      entryPorts: const {},
      exitPorts: const {},
    );

    final titleBand = document.machine != null ? 36.0 : 0.0;
    final offsetX = metrics.canvasMargin;
    final offsetY = metrics.canvasMargin + titleBand;

    final cards = [
      for (final card in inner.cards) card.translate(offsetX, offsetY),
    ];
    final sockets = [
      for (final socket in inner.sockets) socket.translate(offsetX, offsetY),
    ];
    final wires = [
      for (final wire in inner.wires) wire.translate(offsetX, offsetY),
    ];

    final canvasWidth = _snapUp(inner.width + metrics.canvasMargin * 2, 20);
    final canvasHeight = _snapUp(
      inner.height + metrics.canvasMargin * 2 + titleBand,
      20,
    );

    return PositionedScene(
      title: document.machine,
      canvas: SceneCanvas(width: canvasWidth, height: canvasHeight),
      cards: cards,
      sockets: sockets,
      wires: wires,
    );
  }

  _SubLayout _layoutNode(DiagramGraph graph, String id) {
    final node = graph.nodesById[id]!;
    final isCollapsed = graph.collapsedIds.contains(id);
    final childIds = graph.childrenByContainer[id] ?? const [];
    final kind = node.effectiveType;

    if (isCollapsed || childIds.isEmpty) {
      return _layoutLeafOrCollapsed(graph, id, node, isCollapsed: isCollapsed);
    }
    if (kind == .parallel) {
      return _layoutParallel(graph, id, node, childIds);
    }
    return _layoutComposite(graph, id, node, childIds);
  }

  _SubLayout _layoutLeafOrCollapsed(
    DiagramGraph graph,
    String id,
    StateNode node, {
    required bool isCollapsed,
  }) {
    final depth = graph.depthById[id] ?? 0;
    final title = node.label ?? id;
    final historyBadges = graph.historyBadgesByState[id] ?? const [];
    final handlers = graph.handlersByState[id] ?? const [];
    final lifecycleSpecs = _buildLifecycleSpecs(node);

    final headerWidth = _measureHeaderWidth(
      title,
      historyBadges: historyBadges,
      hasChevron: isCollapsed,
      collapsedCount: isCollapsed ? node.childMap.length : 0,
    );
    final lifecycleWidth = _measureLifecycleWidth(lifecycleSpecs);
    final handlerWidth = _measureHandlersWidth(handlers);

    final intakeNeed = _westIntakeMinBodyHeight(graph, id);
    final portAreaHeight = math.max(
      _collapsedPortBandHeight(node),
      lifecycleSpecs.isEmpty && handlers.isEmpty ? intakeNeed : 0.0,
    );
    final width = math.max(
      metrics.minLeafWidth,
      math.max(headerWidth, math.max(lifecycleWidth, handlerWidth)),
    );

    final sections = _placeCardSections(
      cardId: id,
      width: width,
      lifecycleSpecs: lifecycleSpecs,
      handlers: handlers,
      middleHeight: portAreaHeight,
      minBodyHeight: intakeNeed,
    );

    final westSockets = _buildWestCardSockets(
      graph: graph,
      cardId: id,
      cardHeight: sections.totalHeight,
    );
    final sockets = <SocketPort>[
      ...westSockets,
      ...sections.handlerSockets,
      ..._collapsedBorderSockets(
        id,
        node,
        width: width,
        bandTop: sections.middleTop,
        graph: graph,
      ),
    ];

    final card = CardBox(
      id: id,
      rect: Rect2D(left: 0, top: 0, width: width, height: sections.totalHeight),
      borderRadius: metrics.borderRadius,
      headerHeight: metrics.headerHeight,
      headerColor: ScenePalette.headerColor(
        node.effectiveType,
        isLeaf: !isCollapsed,
        customColor: node.color,
      ),
      bodyColor: ScenePalette.cardSurface(depth),
      title: title,
      kind: node.effectiveType,
      depth: depth,
      isLeaf: !isCollapsed,
      collapsed: isCollapsed,
      childCount: isCollapsed ? node.childMap.length : 0,
      historyBadges: historyBadges,
      lifecycleRect: sections.lifecycleRect,
      lifecycleRows: sections.lifecycleRows,
      handlerRect: sections.handlerRect,
      handlerRows: sections.handlerRows,
    );

    return _SubLayout(
      width: width,
      height: sections.totalHeight,
      inputY: _westIntakeCenterY(graph, id, sections.totalHeight),
      cards: [card],
      sockets: sockets,
      wires: const [],
    );
  }

  _SubLayout _layoutComposite(
    DiagramGraph graph,
    String id,
    StateNode node,
    List<String> childIds,
  ) {
    final depth = graph.depthById[id] ?? 0;
    final title = node.label ?? id;
    final historyBadges = graph.historyBadgesByState[id] ?? const [];
    final handlers = graph.handlersByState[id] ?? const [];
    final lifecycleSpecs = _buildLifecycleSpecs(node);

    final inner = _layoutGroup(
      graph: graph,
      containerId: id,
      childIds: childIds,
      initialId: node.initial,
      shallowHistoryTarget: node.shallowHistoryDefault?.to,
      deepHistoryTarget: node.deepHistoryDefault?.to,
      entryPorts: node.entryPoints,
      exitPorts: node.exitPoints,
    );

    final headerWidth = _measureHeaderWidth(
      title,
      historyBadges: historyBadges,
      hasChevron: true,
    );
    final lifecycleWidth = _measureLifecycleWidth(lifecycleSpecs);
    final handlerWidth = _measureHandlersWidth(handlers);

    final width = math.max(
      inner.width,
      math.max(headerWidth, math.max(lifecycleWidth, handlerWidth)),
    );
    final rightDelta = width - inner.width;
    final sections = _placeCardSections(
      cardId: id,
      width: width,
      lifecycleSpecs: lifecycleSpecs,
      handlers: handlers,
      middleHeight: inner.height,
      minBodyHeight: _westIntakeMinBodyHeight(graph, id),
    );

    final middleTop = sections.middleTop;
    final innerCards = [
      for (final card in inner.cards) card.translate(0, middleTop),
    ];
    final innerSockets = [
      for (final socket in inner.sockets)
        _shiftContainerSocket(socket, id, rightDelta, middleTop),
    ];
    final innerWires = [
      for (final wire in inner.wires)
        _shiftContainerWire(wire, id, rightDelta, middleTop),
    ];
    final entrySubRows = [
      for (final sub in inner.entrySubRows) sub.translate(0, middleTop),
    ];

    final card = CardBox(
      id: id,
      rect: Rect2D(left: 0, top: 0, width: width, height: sections.totalHeight),
      borderRadius: metrics.borderRadius,
      headerHeight: metrics.headerHeight,
      headerColor: ScenePalette.headerColor(
        node.effectiveType,
        isLeaf: false,
        customColor: node.color,
      ),
      bodyColor: ScenePalette.cardSurface(depth),
      title: title,
      kind: node.effectiveType,
      depth: depth,
      isLeaf: false,
      childCount: childIds.length,
      historyBadges: historyBadges,
      lifecycleRect: sections.lifecycleRect,
      lifecycleRows: sections.lifecycleRows,
      handlerRect: sections.handlerRect,
      handlerRows: sections.handlerRows,
      entrySubRows: entrySubRows,
    );

    final westSockets = _buildWestCardSockets(
      graph: graph,
      cardId: id,
      cardHeight: sections.totalHeight,
    );

    return _SubLayout(
      width: width,
      height: sections.totalHeight,
      inputY: _westIntakeCenterY(graph, id, sections.totalHeight),
      cards: [card, ...innerCards],
      sockets: [...westSockets, ...sections.handlerSockets, ...innerSockets],
      wires: innerWires,
    );
  }

  _SubLayout _layoutParallel(
    DiagramGraph graph,
    String id,
    StateNode node,
    List<String> regionIds,
  ) {
    final depth = graph.depthById[id] ?? 0;
    final title = node.label ?? id;
    final historyBadges = graph.historyBadgesByState[id] ?? const [];
    final handlers = graph.handlersByState[id] ?? const [];
    final lifecycleSpecs = _buildLifecycleSpecs(node);

    final leftPortPad = node.entryPoints.isNotEmpty
        ? _parallelEntryAlleyWidth(graph, id, node.entryPoints)
        : metrics.regionPadH;
    final rightPortPad = node.exitPoints.isNotEmpty
        ? metrics.exitPortMargin + 18
        : metrics.regionPadH;

    final regionLayouts = _layoutAllRegions(graph, regionIds);
    var maxRegionWidth = 0.0;
    for (final sub in regionLayouts.values) {
      if (sub.width > maxRegionWidth) maxRegionWidth = sub.width;
    }

    final headerWidth = _measureHeaderWidth(
      title,
      historyBadges: historyBadges,
      hasChevron: true,
    );
    final lifecycleWidth = _measureLifecycleWidth(lifecycleSpecs);
    final handlerWidth = _measureHandlersWidth(handlers);

    final innerWidth = math.max(
      maxRegionWidth + leftPortPad + rightPortPad,
      math.max(headerWidth, math.max(lifecycleWidth, handlerWidth)),
    );

    final stacked = _stackParallelRegions(
      graph: graph,
      regionIds: regionIds,
      regionLayouts: regionLayouts,
      innerWidth: innerWidth,
      leftPortPad: leftPortPad,
      hasEntryPoints: node.entryPoints.isNotEmpty,
    );

    final parallelEdges = graph.edgesInScope(id);
    final socketPos = <String, Vec2>{
      for (final s in stacked.sockets) s.id: s.center,
    };
    final borderSockets = _placeParallelBorderSockets(
      graph: graph,
      parallelId: id,
      node: node,
      width: innerWidth,
      contentHeight: stacked.totalHeight,
      edges: parallelEdges,
      socketPos: socketPos,
    );
    for (final s in borderSockets) {
      socketPos[s.id] = s.center;
    }

    final routedCrossWires = _routeParallelWires(
      edges: parallelEdges,
      socketPos: socketPos,
      borderSockets: borderSockets,
      allSockets: [...stacked.sockets, ...borderSockets],
      obstacles: stacked.obstacles,
      leftGutterX: leftPortPad * 0.55,
      rightGutterX: innerWidth - rightPortPad * 0.55,
      contentHeight: stacked.totalHeight,
    );

    final sections = _placeCardSections(
      cardId: id,
      width: innerWidth,
      lifecycleSpecs: lifecycleSpecs,
      handlers: handlers,
      middleHeight: stacked.totalHeight,
      minBodyHeight: _westIntakeMinBodyHeight(graph, id),
    );

    final middleTop = sections.middleTop;
    final westSockets = _buildWestCardSockets(
      graph: graph,
      cardId: id,
      cardHeight: sections.totalHeight,
    );

    final card = CardBox(
      id: id,
      rect: Rect2D(
        left: 0,
        top: 0,
        width: innerWidth,
        height: sections.totalHeight,
      ),
      borderRadius: metrics.borderRadius,
      headerHeight: metrics.headerHeight,
      headerColor: ScenePalette.headerColor(
        .parallel,
        isLeaf: false,
        customColor: node.color,
      ),
      bodyColor: ScenePalette.cardSurface(depth),
      title: title,
      kind: .parallel,
      depth: depth,
      isLeaf: false,
      childCount: regionIds.length,
      historyBadges: historyBadges,
      lifecycleRect: sections.lifecycleRect,
      lifecycleRows: sections.lifecycleRows,
      handlerRect: sections.handlerRect,
      handlerRows: sections.handlerRows,
      dashedDividers: [for (final y in stacked.dividers) y + middleTop],
      regionBands: [for (final b in stacked.bands) b.translate(0, middleTop)],
    );

    return _SubLayout(
      width: innerWidth,
      height: sections.totalHeight,
      inputY: _westIntakeCenterY(graph, id, sections.totalHeight),
      cards: [
        card,
        for (final c in stacked.cards) c.translate(0, middleTop),
      ],
      sockets: [
        ...westSockets,
        ...sections.handlerSockets,
        for (final s in [...stacked.sockets, ...borderSockets])
          s.translate(0, middleTop),
      ],
      wires: [
        for (final w in [...stacked.wires, ...routedCrossWires])
          w.translate(0, middleTop),
      ],
    );
  }

  _SubLayout _layoutGroup({
    required DiagramGraph graph,
    required String containerId,
    required List<String> childIds,
    required String? initialId,
    required String? shallowHistoryTarget,
    required String? deepHistoryTarget,
    required Map<String, BorderSpec> entryPorts,
    required Map<String, BorderSpec> exitPorts,
    double? padHOverride,
    double? padVOverride,
  }) {
    final childLayouts = <String, _SubLayout>{
      for (final childId in childIds) childId: _layoutNode(graph, childId),
    };
    final scopeEdges = graph.edgesInScope(containerId);
    final siblingEdges = _collectSiblingEdges(graph, containerId, scopeEdges);

    final entryPortOrder = _computeEntryPortOrder(
      graph,
      containerId,
      entryPorts,
    );
    final initialRank = computeRankLayout(
      nodeIds: childIds,
      edges: siblingEdges,
      initialId: initialId != null && childLayouts.containsKey(initialId)
          ? initialId
          : null,
      entryPortOrder: entryPortOrder,
    );

    final ranked = _refineColumnsBySocketBarycenter(
      graph: graph,
      containerId: containerId,
      ranked: initialRank,
      childLayouts: childLayouts,
      scopeEdges: scopeEdges,
    );

    final entrySubSpecs = graph.entrySubRowsByOwner[containerId] ?? const [];
    final hasStartMarker =
        initialId != null ||
        shallowHistoryTarget != null ||
        deepHistoryTarget != null;
    final leftPad = _computeLeftPadding(
      entryPortCount: entryPorts.length,
      entrySubSpecs: entrySubSpecs,
      hasStartMarker: hasStartMarker,
      padHOverride: padHOverride,
    );
    final rightPad = _computeRightPadding(
      hasExitPorts: exitPorts.isNotEmpty,
      padHOverride: padHOverride,
    );
    final basePadV = math.max(
      padVOverride ?? metrics.containerPadV,
      hasStartMarker ? 30.0 : 24.0,
    );

    final colWidths = [
      for (final col in ranked.columns) _maxColumnWidth(col, childLayouts),
    ];
    final colHeights = [
      for (final col in ranked.columns) _columnHeight(col, childLayouts),
    ];
    final entryAlleyHeight = _entryAlleyRequiredHeight(
      entryPorts,
      entrySubSpecs,
    );
    final maxColHeight = math.max(_maxDouble(colHeights), entryAlleyHeight);

    final labelGutterExtras = _computeLabelGutterExtras(
      graph: graph,
      containerId: containerId,
      scopeEdges: scopeEdges,
      ranked: ranked,
    );

    final baseOrigins = _placeColumns(
      columns: ranked.columns,
      childLayouts: childLayouts,
      colWidths: colWidths,
      colHeights: colHeights,
      maxColHeight: maxColHeight,
      startX: leftPad,
      startY: basePadV,
      gutterExtras: labelGutterExtras,
    );
    final baseGutterX = _computeGutterCenters(
      colWidths: colWidths,
      startX: leftPad,
      gutterExtras: labelGutterExtras,
    );
    final baseWidth = _totalColumnsWidth(
      colWidths: colWidths,
      leftPad: leftPad,
      rightPad: rightPad,
      gutterExtras: labelGutterExtras,
    );

    final baseSockets = _collectGroupSockets(
      graph: graph,
      containerId: containerId,
      childLayouts: childLayouts,
      childOrigins: baseOrigins,
      containerWidth: baseWidth,
      contentHeight: basePadV * 2 + maxColHeight,
      initialId: initialId,
      shallowHistoryTarget: shallowHistoryTarget,
      deepHistoryTarget: deepHistoryTarget,
      entryPorts: entryPorts,
      exitPorts: exitPorts,
      entrySubSpecs: entrySubSpecs,
      scopeEdges: scopeEdges,
    );

    final baseRequests = _buildRouteRequests(
      graph: graph,
      containerId: containerId,
      scopeEdges: scopeEdges,
      ranked: ranked,
      socketPos: baseSockets.positions,
      rankCount: ranked.columns.length,
    );
    final baseObstacles = [
      for (final childId in childIds)
        RouteObstacle(
          cardId: childId,
          rect: Rect2D(
            left: baseOrigins[childId]!.x,
            top: baseOrigins[childId]!.y,
            width: childLayouts[childId]!.width,
            height: childLayouts[childId]!.height,
          ),
        ),
    ];

    final plan = router.plan(
      requests: baseRequests,
      obstacles: baseObstacles,
      rankCount: ranked.columns.length,
      gutterBaseX: baseGutterX,
      contentTop: basePadV,
      contentBottom: basePadV + maxColHeight,
    );

    final combinedGutterExtras = [
      for (var i = 0; i <= ranked.columns.length; i++)
        math.max(labelGutterExtras[i], plan.gutterExtras[i]),
    ];
    final finalStartY = basePadV + plan.topExtra;
    final finalStartX = leftPad + combinedGutterExtras.first;
    final finalOrigins = _placeColumns(
      columns: ranked.columns,
      childLayouts: childLayouts,
      colWidths: colWidths,
      colHeights: colHeights,
      maxColHeight: maxColHeight,
      startX: finalStartX,
      startY: finalStartY,
      gutterExtras: combinedGutterExtras,
    );
    final finalGutterX = _computeGutterCenters(
      colWidths: colWidths,
      startX: finalStartX,
      gutterExtras: combinedGutterExtras,
    );
    final finalWidth = _totalColumnsWidth(
      colWidths: colWidths,
      leftPad: leftPad,
      rightPad: rightPad,
      gutterExtras: combinedGutterExtras,
    );
    final finalHeight =
        basePadV * 2 + maxColHeight + plan.topExtra + plan.bottomExtra;

    final finalSockets = _collectGroupSockets(
      graph: graph,
      containerId: containerId,
      childLayouts: childLayouts,
      childOrigins: finalOrigins,
      containerWidth: finalWidth,
      contentHeight: finalHeight,
      initialId: initialId,
      shallowHistoryTarget: shallowHistoryTarget,
      deepHistoryTarget: deepHistoryTarget,
      entryPorts: entryPorts,
      exitPorts: exitPorts,
      entrySubSpecs: entrySubSpecs,
      scopeEdges: scopeEdges,
    );

    final finalRequests = _buildRouteRequests(
      graph: graph,
      containerId: containerId,
      scopeEdges: scopeEdges,
      ranked: ranked,
      socketPos: finalSockets.positions,
      rankCount: ranked.columns.length,
    );

    final allGroupSocketsById = _indexGroupSockets(
      childLayouts,
      finalOrigins,
      finalSockets.ownSockets,
    );

    final routedWires = router.emit(
      plan: plan,
      requests: finalRequests,
      gutterCenterX: finalGutterX,
      contentTop: finalStartY,
      contentBottom: finalStartY + maxColHeight,
      socketsById: allGroupSocketsById,
    );

    return _assembleGroupSubLayout(
      childIds: childIds,
      childLayouts: childLayouts,
      childOrigins: finalOrigins,
      ownSockets: finalSockets.ownSockets,
      entrySubRows: finalSockets.entrySubRows,
      routedWires: routedWires,
      width: finalWidth,
      height: finalHeight,
    );
  }

  /// Refines vertical ordering in columns `1..R-1` using actual predecessor
  /// East socket Y coordinates from the adjacent column `c - 1` so peer edges
  /// (such as `pipeline::exit(abort) -> error` and `pipeline::exit(success) ->
  /// deployed`) align cleanly without crossing.
  RankLayout _refineColumnsBySocketBarycenter({
    required DiagramGraph graph,
    required String containerId,
    required RankLayout ranked,
    required Map<String, _SubLayout> childLayouts,
    required List<GraphEdge> scopeEdges,
  }) {
    if (ranked.columns.length < 2) return ranked;
    final columns = [for (final col in ranked.columns) [...col]];
    final colHeights = [
      for (final col in columns) _columnHeight(col, childLayouts),
    ];
    final maxH = _maxDouble(colHeights);
    final socketYById = <String, double>{};

    _recordColumnSocketYs(columns[0], childLayouts, colHeights[0], maxH, socketYById);
    for (var c = 1; c < columns.length; c++) {
      _sortColumnByAdjacentSockets(
        graph: graph,
        containerId: containerId,
        col: columns[c],
        prevRank: c - 1,
        rankOf: ranked.rankOf,
        scopeEdges: scopeEdges,
        socketYById: socketYById,
      );
      _recordColumnSocketYs(columns[c], childLayouts, colHeights[c], maxH, socketYById);
    }

    return RankLayout(
      columns: columns,
      rankOf: ranked.rankOf,
      backEdgeKeys: ranked.backEdgeKeys,
    );
  }

  void _sortColumnByAdjacentSockets({
    required DiagramGraph graph,
    required String containerId,
    required List<String> col,
    required int prevRank,
    required Map<String, int> rankOf,
    required List<GraphEdge> scopeEdges,
    required Map<String, double> socketYById,
  }) {
    if (col.length <= 1) return;
    final declOrder = {for (var i = 0; i < col.length; i++) col[i]: i};
    final scores = <String, double>{
      for (final nodeId in col)
        nodeId: _adjacentSourceSocketBarycenter(
          graph: graph,
          containerId: containerId,
          targetChildId: nodeId,
          prevRank: prevRank,
          rankOf: rankOf,
          scopeEdges: scopeEdges,
          socketYById: socketYById,
          fallback: declOrder[nodeId]! * 10_000.0,
        ),
    };
    col.sort((a, b) {
      final cmp = scores[a]!.compareTo(scores[b]!);
      return cmp != 0 ? cmp : declOrder[a]!.compareTo(declOrder[b]!);
    });
  }

  void _recordColumnSocketYs(
    List<String> col,
    Map<String, _SubLayout> childLayouts,
    double colHeight,
    double maxHeight,
    Map<String, double> socketYById,
  ) {
    var cursorY = (maxHeight - colHeight) / 2;
    for (final id in col) {
      final sub = childLayouts[id]!;
      for (final sock in sub.sockets) {
        socketYById[sock.id] = cursorY + sock.center.y;
      }
      cursorY += sub.height + metrics.rowGap;
    }
  }

  double _adjacentSourceSocketBarycenter({
    required DiagramGraph graph,
    required String containerId,
    required String targetChildId,
    required int prevRank,
    required Map<String, int> rankOf,
    required List<GraphEdge> scopeEdges,
    required Map<String, double> socketYById,
    required double fallback,
  }) {
    var sum = 0.0;
    var count = 0;
    for (final edge in scopeEdges) {
      if (edge.isStartMarker) continue;
      final toChild = graph.directChildContaining(containerId, edge.toCardId);
      if (toChild != targetChildId) continue;
      final fromChild = graph.directChildContaining(containerId, edge.fromCardId);
      if (fromChild == null || rankOf[fromChild] != prevRank) continue;
      if (socketYById[edge.fromSocketId] case final y?) {
        sum += y;
        count++;
      }
    }
    return count == 0 ? fallback : sum / count;
  }

  Map<String, SocketPort> _indexGroupSockets(
    Map<String, _SubLayout> childLayouts,
    Map<String, Vec2> childOrigins,
    List<SocketPort> ownSockets,
  ) {
    final byId = <String, SocketPort>{
      for (final sock in ownSockets) sock.id: sock,
    };
    for (final MapEntry(key: childId, value: sub) in childLayouts.entries) {
      final origin = childOrigins[childId]!;
      for (final sock in sub.sockets) {
        byId[sock.id] = sock.translate(origin.x, origin.y);
      }
    }
    return byId;
  }

  List<SocketPort> _buildWestCardSockets({
    required DiagramGraph graph,
    required String cardId,
    required double cardHeight,
  }) {
    final sockets = <SocketPort>[];
    if (graph.initialCrownTargets.contains(cardId)) {
      sockets.add(
        SocketPort(
          id: SocketIds.initialPin(cardId),
          ownerCardId: cardId,
          center: const Vec2(16, 0),
          shape: .initialCrownPin,
          color: ScenePalette.wireInitial,
          side: .west,
        ),
      );
    }

    final hasShallow = graph.shallowHistoryTargets.contains(cardId);
    final hasDeep = graph.deepHistoryTargets.contains(cardId);
    var histY = metrics.headerHeight + 14.0;
    if (hasShallow) {
      sockets.add(
        SocketPort(
          id: SocketIds.inputHistoryShallow(cardId),
          ownerCardId: cardId,
          center: Vec2(0, histY),
          shape: .historyShallow,
          color: ScenePalette.historyAccent,
          side: .west,
        ),
      );
      histY += 22.0;
    }
    if (hasDeep) {
      sockets.add(
        SocketPort(
          id: SocketIds.inputHistoryDeep(cardId),
          ownerCardId: cardId,
          center: Vec2(0, histY),
          shape: .historyDeep,
          color: ScenePalette.historyAccent,
          side: .west,
        ),
      );
    }

    final intakeCount = graph.westIntakeCounts[SocketIds.input(cardId)] ?? 0;
    final intakeCenterY = _westIntakeCenterY(graph, cardId, cardHeight);
    if (intakeCount > 1) {
      final barH = math.max(14.0, intakeCount * 9.0);
      sockets.add(
        SocketPort(
          id: SocketIds.input(cardId),
          ownerCardId: cardId,
          center: Vec2(0, intakeCenterY),
          shape: .intakePillBar,
          barHeight: barH,
          color: ScenePalette.wireStandard,
          side: .west,
        ),
      );
    } else {
      sockets.add(
        SocketPort(
          id: SocketIds.input(cardId),
          ownerCardId: cardId,
          center: Vec2(0, intakeCenterY),
          shape: .dot,
          color: ScenePalette.wireStandard,
          side: .west,
        ),
      );
    }
    return sockets;
  }

  double _westIntakeMinBodyHeight(DiagramGraph graph, String cardId) {
    final intakeCount = graph.westIntakeCounts[SocketIds.input(cardId)] ?? 0;
    final histRows =
        (graph.shallowHistoryTargets.contains(cardId) ? 1 : 0) +
        (graph.deepHistoryTargets.contains(cardId) ? 1 : 0);
    final barNeed = intakeCount > 1 ? math.max(14.0, intakeCount * 9.0) + 18 : 26.0;
    return math.max(metrics.minLeafBodyHeight, histRows * 24.0 + barNeed);
  }

  double _westIntakeCenterY(
    DiagramGraph graph,
    String cardId,
    double cardHeight,
  ) {
    final histRows =
        (graph.shallowHistoryTargets.contains(cardId) ? 1 : 0) +
        (graph.deepHistoryTargets.contains(cardId) ? 1 : 0);
    final intakeCount = graph.westIntakeCounts[SocketIds.input(cardId)] ?? 0;
    final barHalf = intakeCount > 1 ? math.max(7.0, intakeCount * 4.5) : 6.0;
    final desired =
        metrics.headerHeight +
        metrics.westIntakeOffset +
        histRows * 22.0 +
        (intakeCount > 1 ? barHalf - 4 : 0);
    return desired.clamp(
      metrics.headerHeight + barHalf + 4,
      math.max(metrics.headerHeight + barHalf + 4, cardHeight - barHalf - 6),
    );
  }

  Map<String, Vec2> _placeColumns({
    required List<List<String>> columns,
    required Map<String, _SubLayout> childLayouts,
    required List<double> colWidths,
    required List<double> colHeights,
    required double maxColHeight,
    required double startX,
    required double startY,
    required List<double> gutterExtras,
  }) {
    final origins = <String, Vec2>{};
    var cursorX = startX;
    for (var c = 0; c < columns.length; c++) {
      if (c > 0) cursorX += metrics.rankGap + gutterExtras[c];
      final col = columns[c];
      final colW = colWidths[c];
      var cursorY = startY + (maxColHeight - colHeights[c]) / 2;
      for (final id in col) {
        final sub = childLayouts[id]!;
        final centeredX = cursorX + (colW - sub.width) / 2;
        origins[id] = Vec2(centeredX, cursorY);
        cursorY += sub.height + metrics.rowGap;
      }
      cursorX += colW;
    }
    return origins;
  }

  List<double> _computeGutterCenters({
    required List<double> colWidths,
    required double startX,
    required List<double> gutterExtras,
  }) {
    final centers = <double>[];
    final leftAlleyOffset = 18.0 + gutterExtras.first / 2;
    centers.add(math.max(12.0, startX - leftAlleyOffset));

    var cursorX = startX;
    for (var c = 0; c < colWidths.length; c++) {
      cursorX += colWidths[c];
      if (c < colWidths.length - 1) {
        final gap = metrics.rankGap + gutterExtras[c + 1];
        centers.add(cursorX + gap / 2);
        cursorX += gap;
      } else {
        final rightAlleyOffset = 18.0 + gutterExtras.last / 2;
        centers.add(cursorX + rightAlleyOffset);
      }
    }
    return centers;
  }

  double _totalColumnsWidth({
    required List<double> colWidths,
    required double leftPad,
    required double rightPad,
    required List<double> gutterExtras,
  }) {
    var total = leftPad + rightPad + gutterExtras.first + gutterExtras.last;
    for (var c = 0; c < colWidths.length; c++) {
      total += colWidths[c];
      if (c < colWidths.length - 1) {
        total += metrics.rankGap + gutterExtras[c + 1];
      }
    }
    return total;
  }

  _GroupSockets _collectGroupSockets({
    required DiagramGraph graph,
    required String containerId,
    required Map<String, _SubLayout> childLayouts,
    required Map<String, Vec2> childOrigins,
    required double containerWidth,
    required double contentHeight,
    required String? initialId,
    required String? shallowHistoryTarget,
    required String? deepHistoryTarget,
    required Map<String, BorderSpec> entryPorts,
    required Map<String, BorderSpec> exitPorts,
    required List<EntryBranchSpec> entrySubSpecs,
    required List<GraphEdge> scopeEdges,
  }) {
    final positions = <String, Vec2>{};
    for (final MapEntry(key: childId, value: sub) in childLayouts.entries) {
      final origin = childOrigins[childId]!;
      for (final socket in sub.sockets) {
        positions[socket.id] = socket.center + origin;
      }
    }

    final ownSockets = <SocketPort>[];
    final placedSubRows = <EntrySubRow>[];

    _addCrownInitialMarker(
      containerId: containerId,
      initialId: initialId,
      childOrigins: childOrigins,
      positions: positions,
      ownSockets: ownSockets,
    );
    _addHistoryMarker(
      socketId: SocketIds.shallowHistory(containerId),
      ownerCardId: containerId,
      targetId: shallowHistoryTarget,
      shape: .historyShallow,
      verticalOffset: -22,
      positions: positions,
      ownSockets: ownSockets,
    );
    _addHistoryMarker(
      socketId: SocketIds.deepHistory(containerId),
      ownerCardId: containerId,
      targetId: deepHistoryTarget,
      shape: .historyDeep,
      verticalOffset: deepHistoryTarget == shallowHistoryTarget ? 22 : -22,
      positions: positions,
      ownSockets: ownSockets,
    );

    _placeCompositeEntryAlley(
      containerId: containerId,
      entryPorts: entryPorts,
      entrySubSpecs: entrySubSpecs,
      contentHeight: contentHeight,
      scopeEdges: scopeEdges,
      positions: positions,
      ownSockets: ownSockets,
      placedSubRows: placedSubRows,
    );
    _placeBarycenterExitPorts(
      containerId: containerId,
      ports: exitPorts,
      borderX: containerWidth,
      contentHeight: contentHeight,
      scopeEdges: scopeEdges,
      positions: positions,
      ownSockets: ownSockets,
    );

    return _GroupSockets(
      ownSockets: ownSockets,
      entrySubRows: placedSubRows,
      positions: positions,
    );
  }

  void _addCrownInitialMarker({
    required String containerId,
    required String? initialId,
    required Map<String, Vec2> childOrigins,
    required Map<String, Vec2> positions,
    required List<SocketPort> ownSockets,
  }) {
    if (initialId == null) return;
    final origin = childOrigins[initialId];
    if (origin == null) return;
    final markerPos = Vec2(
      math.max(12.0, origin.x - 16),
      math.max(12.0, origin.y - 16),
    );
    final socket = SocketPort(
      id: SocketIds.initial(containerId),
      ownerCardId: containerId,
      center: markerPos,
      shape: .initialDot,
      color: ScenePalette.wireInitial,
      side: .east,
    );
    ownSockets.add(socket);
    positions[socket.id] = markerPos;
  }

  void _addHistoryMarker({
    required String socketId,
    required String ownerCardId,
    required String? targetId,
    required SocketShape shape,
    required double verticalOffset,
    required Map<String, Vec2> positions,
    required List<SocketPort> ownSockets,
  }) {
    if (targetId == null) return;
    final targetPos = positions[SocketIds.input(targetId)];
    if (targetPos == null) return;
    final markerPos = Vec2(
      math.max(16.0, targetPos.x - 42),
      math.max(14.0, targetPos.y + verticalOffset),
    );
    final socket = SocketPort(
      id: socketId,
      ownerCardId: ownerCardId,
      center: markerPos,
      shape: shape,
      color: ScenePalette.historyAccent,
      side: .east,
    );
    ownSockets.add(socket);
    positions[socketId] = markerPos;
  }

  void _placeCompositeEntryAlley({
    required String containerId,
    required Map<String, BorderSpec> entryPorts,
    required List<EntryBranchSpec> entrySubSpecs,
    required double contentHeight,
    required List<GraphEdge> scopeEdges,
    required Map<String, Vec2> positions,
    required List<SocketPort> ownSockets,
    required List<EntrySubRow> placedSubRows,
  }) {
    if (entryPorts.isEmpty) return;

    final subsByPort = <String, List<EntryBranchSpec>>{};
    for (final spec in entrySubSpecs) {
      (subsByPort[spec.portName] ??= []).add(spec);
    }

    // Score each EntryPoint by its target children's Y barycenter so West
    // ports minimize crossings against internal child positions.
    final portEntries = <_PortPlacement>[];
    var declIdx = 0;
    for (final port in entryPorts.keys) {
      final sid = SocketIds.entryPoint(containerId, port);
      final subs = subsByPort[port] ?? const <EntryBranchSpec>[];
      final targetY = _entryPortTargetBarycenter(sid, subs, scopeEdges, positions);
      final color = _borderPortColor(sid, scopeEdges, port);
      portEntries.add(
        _PortPlacement(
          port: port,
          socketId: sid,
          desiredY: targetY ?? (metrics.containerPadV + 20 + declIdx * 36),
          color: color,
          declIndex: declIdx++,
          subs: subs,
        ),
      );
    }
    portEntries.sort((a, b) {
      final cmp = a.desiredY.compareTo(b.desiredY);
      return cmp != 0 ? cmp : a.declIndex.compareTo(b.declIndex);
    });

    var cursorMinY = 20.0;
    for (final entry in portEntries) {
      if (entry.subs.isEmpty) {
        final maxY = math.max(20.0, contentHeight - 20.0);
        final y = math.min(maxY, math.max(cursorMinY, entry.desiredY));
        final sock = SocketPort(
          id: entry.socketId,
          ownerCardId: containerId,
          center: Vec2(0, y),
          shape: .diamond,
          color: entry.color,
          label: entry.port,
          side: .west,
        );
        ownSockets.add(sock);
        positions[sock.id] = sock.center;
        cursorMinY = y + metrics.portSpacing;
        continue;
      }

      cursorMinY = _placeEntryPortWithSubRows(
        containerId: containerId,
        entry: entry,
        minY: cursorMinY,
        contentHeight: contentHeight,
        positions: positions,
        ownSockets: ownSockets,
        placedSubRows: placedSubRows,
      );
    }
  }

  double _placeEntryPortWithSubRows({
    required String containerId,
    required _PortPlacement entry,
    required double minY,
    required double contentHeight,
    required Map<String, Vec2> positions,
    required List<SocketPort> ownSockets,
    required List<EntrySubRow> placedSubRows,
  }) {
    final sortedSubs = [...entry.subs]
      ..sort((a, b) {
        final ya = _subRowTargetY(a, positions) ?? (a.branchIndex * 100.0);
        final yb = _subRowTargetY(b, positions) ?? (b.branchIndex * 100.0);
        return ya.compareTo(yb);
      });

    final rowH = metrics.entrySubRowHeight;
    const rowGap = 6.0;
    const headerGap = 20.0;
    final totalH = sortedSubs.length * rowH + (sortedSubs.length - 1) * rowGap;
    var blockTop = math.max(minY + headerGap, entry.desiredY - totalH / 2);
    if (blockTop + totalH > contentHeight - 14) {
      blockTop = math.max(minY + headerGap, contentHeight - 14 - totalH);
    }

    const subLeft = 22.0;
    for (var i = 0; i < sortedSubs.length; i++) {
      final sub = sortedSubs[i];
      final pillW = math.max(
        52.0,
        metrics.estimateTextWidth(sub.text, fontSize: 10.2) + 18,
      );
      final top = blockTop + i * (rowH + rowGap);
      final rect = Rect2D(left: subLeft, top: top, width: pillW, height: rowH);
      placedSubRows.add(
        EntrySubRow(
          portName: sub.portName,
          text: sub.text,
          color: sub.color,
          socketId: sub.outSocketId,
          rect: rect,
        ),
      );
      positions[sub.inSocketId] = Vec2(rect.left, rect.centerY);
      final outSock = SocketPort(
        id: sub.outSocketId,
        ownerCardId: containerId,
        center: Vec2(rect.right, rect.centerY),
        shape: .dot,
        color: sub.color,
        side: .east,
      );
      ownSockets.add(outSock);
      positions[outSock.id] = outSock.center;
    }

    final portY = blockTop + totalH / 2;
    final portSocket = SocketPort(
      id: entry.socketId,
      ownerCardId: containerId,
      center: Vec2(0, portY),
      shape: .diamond,
      color: entry.color,
      label: entry.port,
      labelPos: Vec2(subLeft, blockTop - headerGap),
      side: .west,
    );
    ownSockets.add(portSocket);
    positions[portSocket.id] = portSocket.center;
    return blockTop + totalH + 14.0;
  }

  double? _entryPortTargetBarycenter(
    String portSocketId,
    List<EntryBranchSpec> subs,
    List<GraphEdge> scopeEdges,
    Map<String, Vec2> positions,
  ) {
    if (subs.isEmpty) {
      return _averageTargetY(portSocketId, scopeEdges, positions);
    }
    var sum = 0.0;
    var count = 0;
    for (final sub in subs) {
      final y = _subRowTargetY(sub, positions);
      if (y != null) {
        sum += y;
        count++;
      }
    }
    return count == 0 ? null : sum / count;
  }

  double? _subRowTargetY(EntryBranchSpec sub, Map<String, Vec2> positions) {
    final targetId = sub.targetCardId;
    if (targetId == null) return null;
    return positions[SocketIds.input(targetId)]?.y;
  }

  void _placeBarycenterExitPorts({
    required String containerId,
    required Map<String, BorderSpec> ports,
    required double borderX,
    required double contentHeight,
    required List<GraphEdge> scopeEdges,
    required Map<String, Vec2> positions,
    required List<SocketPort> ownSockets,
  }) {
    if (ports.isEmpty) return;
    final desired = <(String port, double y, String color, int decl)>[];
    var decl = 0;
    for (final port in ports.keys) {
      final socketId = SocketIds.exitPoint(containerId, port);
      final avgY = _averageSourceY(socketId, scopeEdges, positions);
      final color = _borderPortColor(socketId, scopeEdges, port);
      desired.add((
        port,
        avgY ?? (metrics.containerPadV + 18 + decl * metrics.portSpacing),
        color,
        decl++,
      ));
    }
    desired.sort((a, b) {
      final cmp = a.$2.compareTo(b.$2);
      return cmp != 0 ? cmp : a.$4.compareTo(b.$4);
    });

    final spacedYs = _spreadPortYs(
      [for (final item in desired) item.$2],
      minY: 18,
      maxY: math.max(18, contentHeight - 18),
    );
    for (var i = 0; i < desired.length; i++) {
      final (port, _, color, _) = desired[i];
      final socket = SocketPort(
        id: SocketIds.exitPoint(containerId, port),
        ownerCardId: containerId,
        center: Vec2(borderX, spacedYs[i]),
        shape: .diamond,
        color: color,
        label: port,
        side: .east,
      );
      ownSockets.add(socket);
      positions[socket.id] = socket.center;
    }
  }

  List<RouteRequest> _buildRouteRequests({
    required DiagramGraph graph,
    required String containerId,
    required List<GraphEdge> scopeEdges,
    required RankLayout ranked,
    required Map<String, Vec2> socketPos,
    required int rankCount,
  }) {
    final requests = <RouteRequest>[];
    for (final edge in scopeEdges) {
      final fromPos = socketPos[edge.fromSocketId];
      final toPos = socketPos[edge.toSocketId];
      if (fromPos == null || toPos == null) continue;

      final fromChild = graph.directChildContaining(containerId, edge.fromCardId);
      final toChild = graph.directChildContaining(containerId, edge.toCardId);

      final fromRank = fromChild != null
          ? (ranked.rankOf[fromChild] ?? 0)
          : (edge.fromSocketId.startsWith('ep:') ||
                    edge.fromSocketId.startsWith('epb:')
                ? -1
                : 0);
      final toRank = toChild != null
          ? (ranked.rankOf[toChild] ?? 0)
          : (edge.toSocketId.startsWith('xp:') ? rankCount : 0);

      final isBack =
          fromChild != null &&
          toChild != null &&
          (fromChild == toChild ||
              ranked.backEdgeKeys.contains(
                RankLayout.edgeKey(fromChild, toChild),
              ));

      requests.add(
        RouteRequest(
          id: edge.id,
          chainGroupId: edge.chainGroupId,
          fromSocketId: edge.fromSocketId,
          toSocketId: edge.toSocketId,
          fromCardId: fromChild ?? edge.fromCardId,
          toCardId: toChild ?? edge.toCardId,
          fromPos: fromPos,
          toPos: toPos,
          fromRank: fromRank,
          toRank: toRank,
          color: edge.color,
          strokeStyle: edge.strokeStyle,
          isBackEdge: isBack,
          isStartMarker: edge.isStartMarker,
          isCrownInitial: edge.toSocketId.startsWith('initPin:'),
          isEntrySubStub: edge.isEntrySubStub,
          labelText: edge.label,
        ),
      );
    }
    return requests;
  }

  List<SocketPort> _placeParallelBorderSockets({
    required DiagramGraph graph,
    required String parallelId,
    required StateNode node,
    required double width,
    required double contentHeight,
    required List<GraphEdge> edges,
    required Map<String, Vec2> socketPos,
  }) {
    final result = <SocketPort>[];
    _placeParallelEntrySockets(
      graph: graph,
      parallelId: parallelId,
      entryPoints: node.entryPoints,
      contentHeight: contentHeight,
      edges: edges,
      socketPos: socketPos,
      out: result,
    );

    // Place multi-region barrier pill bars first, then snap single-region
    // ExitPoints to their incoming barycenter (above or below barrier cleanly!).
    final barrierRanges = <(double top, double bottom)>[];
    final singlePorts = <String>[];
    for (final port in node.exitPoints.keys) {
      final sid = SocketIds.exitPoint(parallelId, port);
      final incomingYs = _incomingSocketYs(sid, edges, socketPos);
      if (graph.barrierExitSockets.contains(sid) && incomingYs.length >= 2) {
        incomingYs.sort();
        final barH = math.max(30.0, (incomingYs.last - incomingYs.first) + 18);
        final centerY = (incomingYs.first + incomingYs.last) / 2;
        barrierRanges.add((centerY - barH / 2 - 14, centerY + barH / 2 + 14));
        result.add(
          SocketPort(
            id: sid,
            ownerCardId: parallelId,
            center: Vec2(width, centerY),
            shape: .barrierPillBar,
            barHeight: barH,
            color: _borderPortColor(sid, edges, port),
            label: port,
            side: .east,
          ),
        );
      } else {
        singlePorts.add(port);
      }
    }

    _placeParallelSingleExits(
      parallelId: parallelId,
      ports: singlePorts,
      width: width,
      contentHeight: contentHeight,
      edges: edges,
      socketPos: socketPos,
      occupied: [...barrierRanges],
      out: result,
    );

    return result;
  }

  void _placeParallelEntrySockets({
    required DiagramGraph graph,
    required String parallelId,
    required Map<String, BorderSpec> entryPoints,
    required double contentHeight,
    required List<GraphEdge> edges,
    required Map<String, Vec2> socketPos,
    required List<SocketPort> out,
  }) {
    if (entryPoints.isEmpty) return;
    final desired = <(String port, double y, String color, int decl)>[];
    var decl = 0;
    for (final port in entryPoints.keys) {
      final sid = SocketIds.entryPoint(parallelId, port);
      final avgY = _averageTargetY(sid, edges, socketPos);
      desired.add((
        port,
        avgY ?? (30.0 + decl * metrics.portSpacing),
        _borderPortColor(sid, edges, port),
        decl++,
      ));
    }
    desired.sort((a, b) {
      final cmp = a.$2.compareTo(b.$2);
      return cmp != 0 ? cmp : a.$4.compareTo(b.$4);
    });
    final ys = _spreadPortYs(
      [for (final d in desired) d.$2],
      minY: 22,
      maxY: math.max(22, contentHeight - 22),
    );
    for (var i = 0; i < desired.length; i++) {
      final (port, _, color, _) = desired[i];
      final sid = SocketIds.entryPoint(parallelId, port);
      final label = graph.parallelDefaultEntrySockets.contains(sid)
          ? '$port ⇥ default'
          : port;
      out.add(
        SocketPort(
          id: sid,
          ownerCardId: parallelId,
          center: Vec2(0, ys[i]),
          shape: .diamond,
          color: color,
          label: label,
          side: .west,
        ),
      );
    }
  }

  void _placeParallelSingleExits({
    required String parallelId,
    required List<String> ports,
    required double width,
    required double contentHeight,
    required List<GraphEdge> edges,
    required Map<String, Vec2> socketPos,
    required List<(double top, double bottom)> occupied,
    required List<SocketPort> out,
  }) {
    final scored = <(String port, double avgY, int decl)>[];
    for (var i = 0; i < ports.length; i++) {
      final port = ports[i];
      final sid = SocketIds.exitPoint(parallelId, port);
      final incomingYs = _incomingSocketYs(sid, edges, socketPos);
      final avgY = incomingYs.isEmpty ? contentHeight - 28 : _mean(incomingYs);
      scored.add((port, avgY, i));
    }
    scored.sort((a, b) {
      final cmp = a.$2.compareTo(b.$2);
      return cmp != 0 ? cmp : a.$3.compareTo(b.$3);
    });

    for (final (port, avgY, _) in scored) {
      final sid = SocketIds.exitPoint(parallelId, port);
      final y = _snapNearestFreeY(avgY, occupied, contentHeight);
      occupied.add((y - 16, y + 16));
      out.add(
        SocketPort(
          id: sid,
          ownerCardId: parallelId,
          center: Vec2(width, y),
          shape: .diamond,
          color: _borderPortColor(sid, edges, port),
          label: port,
          side: .east,
        ),
      );
    }
  }

  double _snapNearestFreeY(
    double targetY,
    List<(double top, double bottom)> occupied,
    double maxHeight,
  ) {
    final minAllowed = 22.0;
    final maxAllowed = math.max(minAllowed, maxHeight - 18.0);
    var candidate = targetY.clamp(minAllowed, maxAllowed);
    for (final (top, bottom) in occupied) {
      if (candidate >= top && candidate <= bottom) {
        final above = top - 8;
        final below = bottom + 8;
        final canAbove = above >= minAllowed;
        final canBelow = below <= maxAllowed;
        if (canAbove && (!canBelow || (targetY - above).abs() <= (below - targetY).abs())) {
          candidate = above;
        } else {
          candidate = below.clamp(minAllowed, maxAllowed);
        }
      }
    }
    return candidate.clamp(minAllowed, maxAllowed);
  }

  List<WireNoodle> _routeParallelWires({
    required List<GraphEdge> edges,
    required Map<String, Vec2> socketPos,
    required List<SocketPort> borderSockets,
    required List<SocketPort> allSockets,
    required List<RouteObstacle> obstacles,
    required double leftGutterX,
    required double rightGutterX,
    required double contentHeight,
  }) {
    final socketById = <String, SocketPort>{
      for (final s in allSockets) s.id: s,
    };
    final requests = <RouteRequest>[];
    for (final edge in edges) {
      final fromPos = socketPos[edge.fromSocketId];
      var toPos = socketPos[edge.toSocketId];
      if (fromPos == null || toPos == null) continue;

      final targetPort = socketById[edge.toSocketId];
      if (targetPort != null &&
          targetPort.shape == .barrierPillBar &&
          targetPort.barHeight != null) {
        final half = targetPort.barHeight! / 2 - 7;
        final attachY = fromPos.y.clamp(
          targetPort.center.y - half,
          targetPort.center.y + half,
        );
        toPos = Vec2(targetPort.center.x, attachY);
      }

      requests.add(
        RouteRequest(
          id: edge.id,
          chainGroupId: edge.chainGroupId,
          fromSocketId: edge.fromSocketId,
          toSocketId: edge.toSocketId,
          fromCardId: edge.fromCardId,
          toCardId: edge.toCardId,
          fromPos: fromPos,
          toPos: toPos,
          fromRank: edge.fromSocketId.startsWith('ep:') ? -1 : 0,
          toRank: edge.toSocketId.startsWith('xp:') ? 1 : 0,
          color: edge.color,
          strokeStyle: edge.strokeStyle,
          labelText: edge.label,
        ),
      );
    }

    final gutterX = [leftGutterX, rightGutterX];
    final plan = router.plan(
      requests: requests,
      obstacles: obstacles,
      rankCount: 1,
      gutterBaseX: gutterX,
      contentTop: 8,
      contentBottom: contentHeight - 8,
    );
    return router.emit(
      plan: plan,
      requests: requests,
      gutterCenterX: gutterX,
      contentTop: 8,
      contentBottom: contentHeight - 8,
      socketsById: socketById,
    );
  }

  _CardSections _placeCardSections({
    required String cardId,
    required double width,
    required List<_LifecycleSpec> lifecycleSpecs,
    required List<HandlerSpec> handlers,
    required double middleHeight,
    required double minBodyHeight,
  }) {
    final (lifecycleRect, lifecycleRows, afterLifecycleY) =
        _layoutLifecycleSection(width, metrics.headerHeight, lifecycleSpecs);
    final middleTop = afterLifecycleY;
    final afterMiddleY = middleTop + middleHeight;
    final (handlerRect, handlerRows, handlerSockets, afterHandlersY) =
        _layoutHandlerSection(cardId, width, afterMiddleY, handlers);

    final totalHeight = math.max(
      afterHandlersY,
      metrics.headerHeight + minBodyHeight,
    );

    return _CardSections(
      middleTop: middleTop,
      totalHeight: totalHeight,
      lifecycleRect: lifecycleRect,
      lifecycleRows: lifecycleRows,
      handlerRect: handlerRect,
      handlerRows: handlerRows,
      handlerSockets: handlerSockets,
    );
  }

  (Rect2D?, List<LifecycleRow>, double) _layoutLifecycleSection(
    double width,
    double startY,
    List<_LifecycleSpec> specs,
  ) {
    if (specs.isEmpty) return (null, const [], startY);
    var cursorY = startY + metrics.lifecyclePaddingV;
    final rows = <LifecycleRow>[];
    for (final spec in specs) {
      rows.add(
        LifecycleRow(
          kind: spec.kind,
          prefix: spec.prefix,
          text: spec.text,
          rect: Rect2D(
            left: 0,
            top: cursorY,
            width: width,
            height: metrics.lifecycleRowHeight,
          ),
        ),
      );
      cursorY += metrics.lifecycleRowHeight;
    }
    cursorY += metrics.lifecyclePaddingV;
    return (
      Rect2D(left: 0, top: startY, width: width, height: cursorY - startY),
      rows,
      cursorY,
    );
  }

  (Rect2D?, List<HandlerRow>, List<SocketPort>, double) _layoutHandlerSection(
    String cardId,
    double width,
    double startY,
    List<HandlerSpec> handlers,
  ) {
    if (handlers.isEmpty) return (null, const [], const [], startY);
    var cursorY = startY + metrics.handlerPaddingV;
    final rows = <HandlerRow>[];
    final sockets = <SocketPort>[];
    for (final h in handlers) {
      final rowRect = Rect2D(
        left: 0,
        top: cursorY,
        width: width,
        height: metrics.handlerRowHeight,
      );
      rows.add(
        HandlerRow(
          trigger: h.trigger,
          guard: h.guard,
          action: h.action,
          isInternal: h.isInternal,
          edgeKind: h.kind,
          socketId: h.socketId,
          color: h.color,
          rect: rowRect,
        ),
      );
      if (!h.isInternal && h.socketId != null) {
        final isLocal = h.kind == .local;
        sockets.add(
          SocketPort(
            id: h.socketId!,
            ownerCardId: cardId,
            center: Vec2(isLocal ? width - 2 : width, rowRect.centerY),
            shape: isLocal ? .hollowRing : .dot,
            color: h.color,
            side: .east,
          ),
        );
      }
      cursorY += metrics.handlerRowHeight;
    }
    cursorY += metrics.handlerPaddingV;
    return (
      Rect2D(left: 0, top: startY, width: width, height: cursorY - startY),
      rows,
      sockets,
      cursorY,
    );
  }

  List<_LifecycleSpec> _buildLifecycleSpecs(StateNode node) => [
    if (node.entry case final entry?)
      _LifecycleSpec(.entry, 'entry', '/ $entry'),
    if (node.doActivity case final act?)
      _LifecycleSpec(.doActivity, 'do', '/ $act'),
    if (node.exit case final exit?) _LifecycleSpec(.exit, 'exit', '/ $exit'),
    if (node.defer.isNotEmpty)
      _LifecycleSpec(.defer, 'defer', ': ${node.defer.join(', ')}'),
  ];

  double _measureHeaderWidth(
    String title, {
    required List<String> historyBadges,
    bool hasChevron = false,
    int collapsedCount = 0,
  }) {
    var width =
        metrics.textPaddingH * 2 +
        metrics.estimateTextWidth(title, fontSize: 13) +
        (hasChevron ? 22 : 10);
    if (collapsedCount > 0) {
      width += metrics.estimateTextWidth('$collapsedCount', fontSize: 10) + 22;
    }
    for (final badge in historyBadges) {
      width += metrics.estimateTextWidth(badge, fontSize: 10) + 18;
    }
    return width;
  }

  double _measureLifecycleWidth(List<_LifecycleSpec> specs) {
    var maxW = 0.0;
    for (final spec in specs) {
      final line = '${spec.prefix}  ${spec.text}';
      final w =
          metrics.textPaddingH * 2 +
          20 +
          metrics.estimateTextWidth(line, fontSize: 11);
      if (w > maxW) maxW = w;
    }
    return maxW;
  }

  double _measureHandlersWidth(List<HandlerSpec> handlers) {
    var maxW = 0.0;
    for (final h in handlers) {
      final parts = [
        if (h.isInternal) 'internal',
        h.trigger,
        if (h.guard != null) '[${h.guard}]',
        if (h.action != null) '/ ${h.action}',
      ];
      final w =
          metrics.textPaddingH * 2 +
          28 +
          metrics.estimateTextWidth(parts.join(' '), fontSize: 11);
      if (w > maxW) maxW = w;
    }
    return maxW;
  }

  double _collapsedPortBandHeight(StateNode node) {
    final maxPorts = math.max(node.entryPoints.length, node.exitPoints.length);
    if (maxPorts == 0) return 0;
    return maxPorts * metrics.portSpacing + 12;
  }

  List<SocketPort> _collapsedBorderSockets(
    String id,
    StateNode node, {
    required double width,
    required double bandTop,
    required DiagramGraph graph,
  }) {
    final result = <SocketPort>[];
    var y = bandTop + metrics.portSpacing / 2 + 4;
    for (final port in node.entryPoints.keys) {
      final sid = SocketIds.entryPoint(id, port);
      result.add(
        SocketPort(
          id: sid,
          ownerCardId: id,
          center: Vec2(0, y),
          shape: .diamond,
          color: ScenePalette.wireColor(isBorderChain: true, semanticHint: port),
          label: port,
          side: .west,
        ),
      );
      y += metrics.portSpacing;
    }
    y = bandTop + metrics.portSpacing / 2 + 4;
    for (final port in node.exitPoints.keys) {
      final sid = SocketIds.exitPoint(id, port);
      final isBarrier = graph.barrierExitSockets.contains(sid);
      result.add(
        SocketPort(
          id: sid,
          ownerCardId: id,
          center: Vec2(width, y),
          shape: isBarrier ? .barrierPillBar : .diamond,
          barHeight: isBarrier ? 22 : null,
          color: ScenePalette.wireColor(isBorderChain: true, semanticHint: port),
          label: port,
          side: .east,
        ),
      );
      y += metrics.portSpacing;
    }
    return result;
  }

  double _computeLeftPadding({
    required int entryPortCount,
    required List<EntryBranchSpec> entrySubSpecs,
    required bool hasStartMarker,
    double? padHOverride,
  }) {
    if (entryPortCount > 0) {
      var maxSubW = 0.0;
      for (final sub in entrySubSpecs) {
        final w = math.max(
          52.0,
          metrics.estimateTextWidth(sub.text, fontSize: 10.2) + 18,
        );
        if (w > maxSubW) maxSubW = w;
      }
      final subAlley = maxSubW > 0 ? 22.0 + maxSubW + 38.0 : 0.0;
      final trackAlley =
          metrics.entryAlleyMinWidth + entryPortCount * 12.0;
      return math.max(subAlley, trackAlley);
    }
    if (hasStartMarker) {
      return math.max(padHOverride ?? metrics.containerPadH, 46);
    }
    return padHOverride ?? metrics.containerPadH;
  }

  double _computeRightPadding({
    required bool hasExitPorts,
    double? padHOverride,
  }) {
    if (hasExitPorts) return metrics.exitPortMargin + 14;
    return padHOverride ?? metrics.containerPadH;
  }

  List<double> _computeLabelGutterExtras({
    required DiagramGraph graph,
    required String containerId,
    required List<GraphEdge> scopeEdges,
    required RankLayout ranked,
  }) {
    final extras = [for (var i = 0; i <= ranked.columns.length; i++) 0.0];
    for (final edge in scopeEdges) {
      final text = edge.label;
      if (text == null || text.isEmpty) continue;
      final fromChild = graph.directChildContaining(containerId, edge.fromCardId);
      final toChild = graph.directChildContaining(containerId, edge.toCardId);
      if (fromChild == null || toChild == null) continue;
      final fromRank = ranked.rankOf[fromChild];
      final toRank = ranked.rankOf[toChild];
      if (fromRank == null || toRank == null || toRank != fromRank + 1) {
        continue;
      }
      final (labelWidth, _) = metrics.measureWireLabel(text);
      final neededExtra = math.max(0.0, labelWidth + 28 - metrics.rankGap);
      if (neededExtra > extras[toRank]) extras[toRank] = neededExtra;
    }
    return extras;
  }

  List<double> _incomingSocketYs(
    String targetSocketId,
    List<GraphEdge> edges,
    Map<String, Vec2> socketPos,
  ) => [
    for (final edge in edges)
      if (edge.toSocketId == targetSocketId &&
          socketPos[edge.fromSocketId] != null)
        socketPos[edge.fromSocketId]!.y,
  ];

  Map<String, _SubLayout> _layoutAllRegions(
    DiagramGraph graph,
    List<String> regionIds,
  ) => {
    for (final regionId in regionIds)
      regionId: _layoutGroup(
        graph: graph,
        containerId: regionId,
        childIds: graph.childrenByContainer[regionId] ?? const [],
        initialId: graph.nodesById[regionId]!.initial,
        shallowHistoryTarget:
            graph.nodesById[regionId]!.shallowHistoryDefault?.to,
        deepHistoryTarget: graph.nodesById[regionId]!.deepHistoryDefault?.to,
        entryPorts: const {},
        exitPorts: const {},
        padHOverride: metrics.regionPadH,
        padVOverride: metrics.regionPadV,
      ),
  };

  _StackedRegions _stackParallelRegions({
    required DiagramGraph graph,
    required List<String> regionIds,
    required Map<String, _SubLayout> regionLayouts,
    required double innerWidth,
    required double leftPortPad,
    required bool hasEntryPoints,
  }) {
    final cards = <CardBox>[];
    final sockets = <SocketPort>[];
    final wires = <WireNoodle>[];
    final bands = <RegionBand>[];
    final dividers = <double>[];
    final obstacles = <RouteObstacle>[];

    var cursorY = 0.0;
    for (var i = 0; i < regionIds.length; i++) {
      final regionId = regionIds[i];
      final regionNode = graph.nodesById[regionId]!;
      final sub = regionLayouts[regionId]!;
      if (i > 0) dividers.add(cursorY);

      final bandHeight = metrics.regionHeaderHeight + sub.height;
      bands.add(
        RegionBand(
          id: regionId,
          title: regionNode.label ?? regionId,
          rect: Rect2D(
            left: 0,
            top: cursorY,
            width: innerWidth,
            height: bandHeight,
          ),
          labelX: hasEntryPoints ? leftPortPad + 16 : 16,
        ),
      );

      _appendTranslatedRegion(
        graph: graph,
        regionId: regionId,
        sub: sub,
        dx: leftPortPad,
        dy: cursorY + metrics.regionHeaderHeight,
        cards: cards,
        sockets: sockets,
        wires: wires,
        obstacles: obstacles,
      );
      cursorY += bandHeight;
    }

    return _StackedRegions(
      totalHeight: cursorY,
      cards: cards,
      sockets: sockets,
      wires: wires,
      bands: bands,
      dividers: dividers,
      obstacles: obstacles,
    );
  }

  void _appendTranslatedRegion({
    required DiagramGraph graph,
    required String regionId,
    required _SubLayout sub,
    required double dx,
    required double dy,
    required List<CardBox> cards,
    required List<SocketPort> sockets,
    required List<WireNoodle> wires,
    required List<RouteObstacle> obstacles,
  }) {
    for (final card in sub.cards) {
      final shifted = card.translate(dx, dy);
      cards.add(shifted);
      if (graph.parentById[card.id] == regionId) {
        obstacles.add(RouteObstacle(cardId: card.id, rect: shifted.rect));
      }
    }
    for (final socket in sub.sockets) {
      sockets.add(socket.translate(dx, dy));
    }
    for (final wire in sub.wires) {
      wires.add(wire.translate(dx, dy));
    }
  }

  List<RankEdge> _collectSiblingEdges(
    DiagramGraph graph,
    String containerId,
    List<GraphEdge> scopeEdges,
  ) {
    final siblingEdges = <RankEdge>[];
    for (final edge in scopeEdges) {
      if (edge.isStartMarker || edge.isEntrySubStub) continue;
      final fromChild = graph.directChildContaining(containerId, edge.fromCardId);
      final toChild = graph.directChildContaining(containerId, edge.toCardId);
      if (fromChild != null && toChild != null && fromChild != toChild) {
        siblingEdges.add(RankEdge(fromChild, toChild));
      }
    }
    return siblingEdges;
  }

  _SubLayout _assembleGroupSubLayout({
    required List<String> childIds,
    required Map<String, _SubLayout> childLayouts,
    required Map<String, Vec2> childOrigins,
    required List<SocketPort> ownSockets,
    required List<EntrySubRow> entrySubRows,
    required List<WireNoodle> routedWires,
    required double width,
    required double height,
  }) {
    final cards = <CardBox>[];
    final sockets = <SocketPort>[...ownSockets];
    final wires = <WireNoodle>[];
    for (final childId in childIds) {
      final origin = childOrigins[childId]!;
      final sub = childLayouts[childId]!;
      cards.addAll([for (final c in sub.cards) c.translate(origin.x, origin.y)]);
      sockets.addAll([for (final s in sub.sockets) s.translate(origin.x, origin.y)]);
      wires.addAll([for (final w in sub.wires) w.translate(origin.x, origin.y)]);
    }
    wires.addAll(routedWires);
    return _SubLayout(
      width: width,
      height: height,
      inputY: height / 2,
      cards: cards,
      sockets: sockets,
      wires: wires,
      entrySubRows: entrySubRows,
    );
  }

  double _parallelEntryAlleyWidth(
    DiagramGraph graph,
    String parallelId,
    Map<String, BorderSpec> entryPoints,
  ) {
    var maxLabelW = 0.0;
    for (final port in entryPoints.keys) {
      final sid = SocketIds.entryPoint(parallelId, port);
      final label = graph.parallelDefaultEntrySockets.contains(sid)
          ? '$port ⇥ default'
          : port;
      final w = metrics.estimateTextWidth(label, fontSize: 10) + 32;
      if (w > maxLabelW) maxLabelW = w;
    }
    return math.max(
      maxLabelW,
      math.max(metrics.entryAlleyMinWidth, 72.0 + entryPoints.length * 12.0),
    );
  }

  double _entryAlleyRequiredHeight(
    Map<String, BorderSpec> entryPorts,
    List<EntryBranchSpec> entrySubSpecs,
  ) {
    if (entryPorts.isEmpty) return 0;
    final countsByPort = <String, int>{};
    for (final sub in entrySubSpecs) {
      countsByPort[sub.portName] = (countsByPort[sub.portName] ?? 0) + 1;
    }
    var total = 16.0;
    for (final port in entryPorts.keys) {
      final subCount = countsByPort[port] ?? 0;
      if (subCount > 0) {
        total += 22.0 + subCount * (metrics.entrySubRowHeight + 6.0) + 12.0;
      } else {
        total += metrics.portSpacing + 8.0;
      }
    }
    return total;
  }

  double _maxColumnWidth(
    List<String> col,
    Map<String, _SubLayout> childLayouts,
  ) {
    var maxW = 0.0;
    for (final id in col) {
      final w = childLayouts[id]!.width;
      if (w > maxW) maxW = w;
    }
    return maxW;
  }

  double _columnHeight(
    List<String> col,
    Map<String, _SubLayout> childLayouts,
  ) {
    var height = 0.0;
    for (var i = 0; i < col.length; i++) {
      height += childLayouts[col[i]]!.height;
      if (i > 0) height += metrics.rowGap;
    }
    return height;
  }

  Map<String, int> _computeEntryPortOrder(
    DiagramGraph graph,
    String containerId,
    Map<String, BorderSpec> entryPorts,
  ) {
    final result = <String, int>{};
    var idx = 0;
    for (final spec in entryPorts.values) {
      for (final branch in spec.branches) {
        if (branch.to case final target?) {
          final child = graph.directChildContaining(containerId, target);
          if (child != null) result.putIfAbsent(child, () => idx);
        }
      }
      idx++;
    }
    return result;
  }

  double? _averageTargetY(
    String fromSocketId,
    List<GraphEdge> edges,
    Map<String, Vec2> positions,
  ) {
    var sum = 0.0;
    var count = 0;
    for (final edge in edges) {
      if (edge.fromSocketId != fromSocketId) continue;
      if (positions[edge.toSocketId] case final pos?) {
        sum += pos.y;
        count++;
      }
    }
    return count == 0 ? null : sum / count;
  }

  double? _averageSourceY(
    String toSocketId,
    List<GraphEdge> edges,
    Map<String, Vec2> positions,
  ) {
    var sum = 0.0;
    var count = 0;
    for (final edge in edges) {
      if (edge.toSocketId != toSocketId) continue;
      if (positions[edge.fromSocketId] case final pos?) {
        sum += pos.y;
        count++;
      }
    }
    return count == 0 ? null : sum / count;
  }

  String _borderPortColor(
    String socketId,
    List<GraphEdge> edges,
    String portName,
  ) {
    for (final edge in edges) {
      if (edge.fromSocketId == socketId || edge.toSocketId == socketId) {
        return edge.color;
      }
    }
    return ScenePalette.wireColor(isBorderChain: true, semanticHint: portName);
  }

  List<double> _spreadPortYs(
    List<double> desired, {
    required double minY,
    required double maxY,
  }) {
    final ys = [for (final y in desired) y.clamp(minY, maxY)];
    final step = metrics.portSpacing;
    for (var i = 1; i < ys.length; i++) {
      if (ys[i] < ys[i - 1] + step) ys[i] = ys[i - 1] + step;
    }
    if (ys.isNotEmpty && ys.last > maxY) {
      final overflow = ys.last - maxY;
      for (var i = 0; i < ys.length; i++) {
        ys[i] = math.max(minY, ys[i] - overflow);
      }
    }
    return ys;
  }

  SocketPort _shiftContainerSocket(
    SocketPort socket,
    String containerId,
    double rightDelta,
    double dy,
  ) {
    final dx = socket.ownerCardId == containerId &&
            socket.side == .east &&
            socket.id.startsWith('xp:')
        ? rightDelta
        : 0.0;
    return socket.translate(dx, dy);
  }

  WireNoodle _shiftContainerWire(
    WireNoodle wire,
    String containerId,
    double rightDelta,
    double dy,
  ) {
    if (rightDelta <= 0.1 || !wire.toSocketId.startsWith('xp:$containerId:')) {
      return wire.translate(0, dy);
    }
    final shifted = wire.translate(0, dy);
    final last = shifted.segments.last;
    final extended = CubicSegment(
      p0: last.p0,
      c1: last.c1,
      c2: Vec2(last.c2.x + rightDelta, last.c2.y),
      p3: Vec2(last.p3.x + rightDelta, last.p3.y),
    );
    return WireNoodle(
      id: shifted.id,
      chainGroupId: shifted.chainGroupId,
      fromSocketId: shifted.fromSocketId,
      toSocketId: shifted.toSocketId,
      color: shifted.color,
      strokeWidth: shifted.strokeWidth,
      strokeStyle: shifted.strokeStyle,
      label: shifted.label,
      segments: [
        for (var i = 0; i < shifted.segments.length - 1; i++)
          shifted.segments[i],
        extended,
      ],
    );
  }

  double _maxDouble(List<double> values) {
    var best = 0.0;
    for (final v in values) {
      if (v > best) best = v;
    }
    return best;
  }

  double _mean(List<double> values) {
    var sum = 0.0;
    for (final v in values) {
      sum += v;
    }
    return sum / values.length;
  }

  double _snapUp(double value, double grid) => (value / grid).ceil() * grid;
}

final class _SubLayout {
  final double width;
  final double height;
  final double inputY;
  final List<CardBox> cards;
  final List<SocketPort> sockets;
  final List<WireNoodle> wires;
  final List<EntrySubRow> entrySubRows;

  const _SubLayout({
    required this.width,
    required this.height,
    required this.inputY,
    required this.cards,
    required this.sockets,
    required this.wires,
    this.entrySubRows = const [],
  });
}

final class _LifecycleSpec {
  final LifecycleKind kind;
  final String prefix;
  final String text;

  const _LifecycleSpec(this.kind, this.prefix, this.text);
}

final class _CardSections {
  final double middleTop;
  final double totalHeight;
  final Rect2D? lifecycleRect;
  final List<LifecycleRow> lifecycleRows;
  final Rect2D? handlerRect;
  final List<HandlerRow> handlerRows;
  final List<SocketPort> handlerSockets;

  const _CardSections({
    required this.middleTop,
    required this.totalHeight,
    required this.lifecycleRect,
    required this.lifecycleRows,
    required this.handlerRect,
    required this.handlerRows,
    required this.handlerSockets,
  });
}

final class _GroupSockets {
  final List<SocketPort> ownSockets;
  final List<EntrySubRow> entrySubRows;
  final Map<String, Vec2> positions;

  const _GroupSockets({
    required this.ownSockets,
    required this.entrySubRows,
    required this.positions,
  });
}

final class _PortPlacement {
  final String port;
  final String socketId;
  final double desiredY;
  final String color;
  final int declIndex;
  final List<EntryBranchSpec> subs;

  const _PortPlacement({
    required this.port,
    required this.socketId,
    required this.desiredY,
    required this.color,
    required this.declIndex,
    required this.subs,
  });
}

final class _StackedRegions {
  final double totalHeight;
  final List<CardBox> cards;
  final List<SocketPort> sockets;
  final List<WireNoodle> wires;
  final List<RegionBand> bands;
  final List<double> dividers;
  final List<RouteObstacle> obstacles;

  const _StackedRegions({
    required this.totalHeight,
    required this.cards,
    required this.sockets,
    required this.wires,
    required this.bands,
    required this.dividers,
    required this.obstacles,
  });
}
