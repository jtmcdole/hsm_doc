import 'dart:math' as math;

import '../model/document.dart';
import '../model/source_span_index.dart';
import '../routing/router.dart';
import '../routing/tb_router.dart';
import '../scene/geometry.dart';
import '../scene/palette.dart';
import '../scene/scene.dart';
import 'graph.dart';
import 'metrics.dart';
import 'ranker.dart';

/// Computes a complete 8px/16px grid-aligned [PositionedScene] from an
/// [HsmDocument].
final class SceneLayouter {
  /// Typography and spacing constants.
  final LayoutMetrics metrics;

  /// Wire router used for left-to-right (`direction: lr`) S-curves, interior
  /// local lanes, and 1D-tracked horizontal corridor detours.
  final WireRouter router;

  /// Wire router used for top-to-bottom (`direction: tb`) inter-rank Z-channels
  /// and local-obstacle East/West vertical corridors.
  final TbWireRouter tbRouter;

  /// Creates a [SceneLayouter].
  const SceneLayouter({
    this.metrics = const LayoutMetrics(),
    this.router = const WireRouter(),
    this.tbRouter = const TbWireRouter(),
  });

  /// Lays out [document] into an immutable [PositionedScene].
  ///
  /// Pass [direction] to override [HsmDocument.direction] (for example, via
  /// `hsm render -d tb`).
  PositionedScene layout(
    HsmDocument document, {
    Set<String> collapsedIds = const {},
    LayoutDirection? direction,
  }) {
    final effectiveDirection = direction ?? document.direction;
    final graph = DiagramGraph.fromDocument(
      document,
      collapsedOverrides: collapsedIds,
    );
    final rootIds = graph.childrenByContainer[rootContainerId] ?? const [];
    if (rootIds.isEmpty) {
      return PositionedScene(
        title: document.machine,
        canvas: SceneCanvas(
          width: metrics.snap16Up(metrics.canvasMargin * 2 + 240),
          height: metrics.snap16Up(metrics.canvasMargin * 2 + 120),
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
      entryPorts: const {},
      exitPorts: const {},
      direction: effectiveDirection,
    );

    final titleBand = document.machine != null ? 32.0 : 0.0;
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

    final canvasWidth = metrics.snap16Up(
      inner.width + metrics.canvasMargin * 2,
    );
    final canvasHeight = metrics.snap16Up(
      inner.height + metrics.canvasMargin * 2 + titleBand,
    );

    return PositionedScene(
      title: document.machine,
      canvas: SceneCanvas(width: canvasWidth, height: canvasHeight),
      cards: cards,
      sockets: sockets,
      wires: wires,
    );
  }

  _SubLayout _layoutNode(
    DiagramGraph graph,
    String id, {
    required LayoutDirection direction,
  }) {
    final node = graph.nodesById[id]!;
    final isCollapsed = graph.collapsedIds.contains(id);
    final childIds = graph.childrenByContainer[id] ?? const [];
    final kind = node.effectiveType;

    if (isCollapsed || childIds.isEmpty) {
      return _layoutLeafOrCollapsed(graph, id, node, isCollapsed: isCollapsed);
    }
    if (kind == .parallel) {
      return _layoutParallel(graph, id, node, childIds, direction: direction);
    }
    return _layoutComposite(graph, id, node, childIds, direction: direction);
  }

  _SubLayout _layoutLeafOrCollapsed(
    DiagramGraph graph,
    String id,
    StateNode node, {
    required bool isCollapsed,
  }) {
    final depth = graph.depthById[id] ?? 0;
    final title = node.label ?? id;
    final handlers = graph.handlersByState[id] ?? const [];
    final lifecycleSpecs = _buildLifecycleSpecs(node);

    final headerWidth = _measureHeaderWidth(
      title,
      kind: node.effectiveType,
      isCollapsed: isCollapsed,
      collapsedCount: isCollapsed ? node.childMap.length : 0,
    );
    final lifecycleWidth = _measureLifecycleWidth(lifecycleSpecs);
    final handlerWidth = _measureHandlersWidth(handlers);

    final intakeNeed = _westIntakeMinBodyHeight(graph, id);
    final portAreaHeight = math.max(
      _collapsedPortBandHeight(node),
      lifecycleSpecs.isEmpty && handlers.isEmpty ? intakeNeed : 0.0,
    );
    final width = metrics.snap16Up(
      math.max(
        metrics.minLeafWidth,
        math.max(headerWidth, math.max(lifecycleWidth, handlerWidth)),
      ),
    );

    final sections = _placeCardSections(
      graph: graph,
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
      historyTopY: sections.middleTop + 16,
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
      lifecycleRect: sections.lifecycleRect,
      lifecycleRows: sections.lifecycleRows,
      handlerRect: sections.handlerRect,
      handlerRows: sections.handlerRows,
      sourceKey: SourceKeys.state(graph.qualifiedPathOf(id)),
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
    List<String> childIds, {
    required LayoutDirection direction,
  }) {
    final depth = graph.depthById[id] ?? 0;
    final title = node.label ?? id;
    final handlers = graph.handlersByState[id] ?? const [];
    final lifecycleSpecs = _buildLifecycleSpecs(node);

    // Pre-measure top/bottom sections so downward-local wires know exact handler
    // row coordinates inside the composite container.
    final preLifecycleH = _lifecycleSectionHeight(lifecycleSpecs);
    final preMiddleTop = metrics.headerHeight + preLifecycleH;
    final preHandlerRowYs = _handlerRowOffsetsRelativeToStrip(handlers);
    final entrySubSpecs = graph.entrySubRowsByOwner[id] ?? const [];
    final entryReach = _computeEntryAlleyReach(
      graph,
      id,
      node.entryPoints,
      entrySubSpecs,
    );
    final downwardLocalX = entryReach > 0
        ? metrics.snap8Up(entryReach + 40)
        : 44.0;

    final inner = _layoutGroup(
      graph: graph,
      containerId: id,
      childIds: childIds,
      initialId: node.initial,
      entryPorts: node.entryPoints,
      exitPorts: node.exitPoints,
      direction: direction,
      downwardLocalX: downwardLocalX,
      downwardLocalStartYBySocket: {
        for (final MapEntry(:key, :value) in preHandlerRowYs.entries)
          SocketIds.output(id, key): value,
      },
    );

    final headerWidth = _measureHeaderWidth(title, kind: node.effectiveType);
    final lifecycleWidth = _measureLifecycleWidth(lifecycleSpecs);
    final handlerWidth = _measureHandlersWidth(
      handlers,
      downwardLocalX: downwardLocalX,
    );

    final width = metrics.snap16Up(
      math.max(
        inner.width,
        math.max(headerWidth, math.max(lifecycleWidth, handlerWidth)),
      ),
    );
    final rightDelta = width - inner.width;
    final sections = _placeCardSections(
      graph: graph,
      cardId: id,
      width: width,
      lifecycleSpecs: lifecycleSpecs,
      handlers: handlers,
      middleHeight: inner.height,
      minBodyHeight: _westIntakeMinBodyHeight(graph, id),
      downwardLocalX: downwardLocalX,
    );

    final middleTop = sections.middleTop;
    assert((middleTop - preMiddleTop).abs() < 0.01);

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
    final borderPills = [
      for (final pill in inner.borderPills)
        _shiftContainerPill(pill, rightDelta, middleTop),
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
      lifecycleRect: sections.lifecycleRect,
      lifecycleRows: sections.lifecycleRows,
      handlerRect: sections.handlerRect,
      handlerRows: sections.handlerRows,
      borderPills: borderPills,
      entrySubRows: entrySubRows,
      sourceKey: SourceKeys.state(graph.qualifiedPathOf(id)),
    );

    final westSockets = _buildWestCardSockets(
      graph: graph,
      cardId: id,
      cardHeight: sections.totalHeight,
      historyTopY: middleTop + 18,
      skipHistorySockets: true,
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
    List<String> regionIds, {
    required LayoutDirection direction,
  }) {
    final depth = graph.depthById[id] ?? 0;
    final title = node.label ?? id;
    final handlers = graph.handlersByState[id] ?? const [];
    final lifecycleSpecs = _buildLifecycleSpecs(node);

    final leftPortPad = node.entryPoints.isNotEmpty
        ? _parallelEntryAlleyWidth(graph, id, node.entryPoints)
        : metrics.regionPadH;
    final rightPortPad = node.exitPoints.isNotEmpty
        ? _parallelExitAlleyWidth(node.exitPoints)
        : metrics.regionPadH;

    final regionLayouts = _layoutAllRegions(
      graph,
      regionIds,
      direction: direction,
    );
    var maxRegionWidth = 0.0;
    for (final sub in regionLayouts.values) {
      if (sub.width > maxRegionWidth) maxRegionWidth = sub.width;
    }

    final headerWidth = _measureHeaderWidth(title, kind: .parallel);
    final lifecycleWidth = _measureLifecycleWidth(lifecycleSpecs);
    final handlerWidth = _measureHandlersWidth(handlers);

    final innerWidth = metrics.snap16Up(
      math.max(
        maxRegionWidth + leftPortPad + rightPortPad,
        math.max(headerWidth, math.max(lifecycleWidth, handlerWidth)),
      ),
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
    final borderResult = _placeParallelBorderPorts(
      graph: graph,
      parallelId: id,
      node: node,
      width: innerWidth,
      contentHeight: stacked.totalHeight,
      edges: parallelEdges,
      socketPos: socketPos,
    );
    socketPos.addAll(borderResult.positions);

    final routedCrossWires = _routeParallelWires(
      edges: parallelEdges,
      socketPos: socketPos,
      allSockets: [...stacked.sockets, ...borderResult.sockets],
      barrierLeftXByExitIn: borderResult.barrierLeftXByExitIn,
      barrierRangeByExitIn: borderResult.barrierRangeByExitIn,
      obstacles: stacked.obstacles,
      leftGutterX: leftPortPad * 0.65,
      rightGutterX: innerWidth - rightPortPad * 0.65,
      contentHeight: stacked.totalHeight,
    );

    final sections = _placeCardSections(
      graph: graph,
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
      historyTopY: middleTop + 18,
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
      lifecycleRect: sections.lifecycleRect,
      lifecycleRows: sections.lifecycleRows,
      handlerRect: sections.handlerRect,
      handlerRows: sections.handlerRows,
      borderPills: [
        for (final pill in borderResult.pills) pill.translate(0, middleTop),
      ],
      dashedDividers: [for (final y in stacked.dividers) y + middleTop],
      regionBands: [for (final b in stacked.bands) b.translate(0, middleTop)],
      sourceKey: SourceKeys.state(graph.qualifiedPathOf(id)),
    );

    return _SubLayout(
      width: innerWidth,
      height: sections.totalHeight,
      inputY: _westIntakeCenterY(graph, id, sections.totalHeight),
      cards: [card, for (final c in stacked.cards) c.translate(0, middleTop)],
      sockets: [
        ...westSockets,
        ...sections.handlerSockets,
        for (final s in [...stacked.sockets, ...borderResult.sockets])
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
    required Map<String, BorderSpec> entryPorts,
    required Map<String, BorderSpec> exitPorts,
    LayoutDirection direction = .lr,
    bool isParallelRegion = false,
    double downwardLocalX = 44.0,
    Map<String, double> downwardLocalStartYBySocket = const {},
    double? padHOverride,
    double? padVOverride,
  }) {
    if (direction == .tb) {
      final tbResult = _tryLayoutGroupTb(
        graph: graph,
        containerId: containerId,
        childIds: childIds,
        initialId: initialId,
        entryPorts: entryPorts,
        exitPorts: exitPorts,
        isParallelRegion: isParallelRegion,
        downwardLocalX: downwardLocalX,
        downwardLocalStartYBySocket: downwardLocalStartYBySocket,
        padHOverride: padHOverride,
        padVOverride: padVOverride,
      );
      if (tbResult != null) return tbResult;
    }

    final childLayouts = <String, _SubLayout>{
      for (final childId in childIds)
        childId: _layoutNode(graph, childId, direction: direction),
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
    final hasStartMarker = initialId != null;
    final hasLeftHistory =
        graph.shallowHistoryStates.contains(containerId) ||
        graph.deepHistoryStates.contains(containerId);
    final hasDownwardLocal = graph.downwardLocalContainers.contains(
      containerId,
    );
    final leftPad = _computeLeftPadding(
      graph: graph,
      containerId: containerId,
      entryPorts: entryPorts,
      entrySubSpecs: entrySubSpecs,
      hasStartMarker: hasStartMarker,
      hasLeftHistory: hasLeftHistory,
      hasDownwardLocal: hasDownwardLocal,
      padHOverride: padHOverride,
    );
    final rightPad = _computeRightPadding(
      exitPorts: exitPorts,
      hasUpwardLocal: graph.upwardLocalAncestors.contains(containerId),
      padHOverride: padHOverride,
    );
    final basePadV = metrics.snap8Up(
      math.max(
        padVOverride ?? metrics.containerPadV,
        hasStartMarker ? 32.0 : 24.0,
      ),
    );

    final colWidths = [
      for (final col in ranked.columns)
        metrics.snap16Up(_maxColumnWidth(col, childLayouts)),
    ];
    final colHeights = [
      for (final col in ranked.columns) _columnHeight(col, childLayouts),
    ];
    final alleyMinH = _entryAlleyRequiredHeight(
      entryPorts,
      entrySubSpecs,
      hasLeftHistory: hasLeftHistory,
    );
    final maxColHeight = metrics.snap8Up(
      math.max(_maxDouble(colHeights), alleyMinH),
    );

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
    final baseWidth = metrics.snap16Up(
      _totalColumnsWidth(
        colWidths: colWidths,
        leftPad: leftPad,
        rightPad: rightPad,
        gutterExtras: labelGutterExtras,
      ),
    );
    final baseHeight = metrics.snap8Up(basePadV * 2 + maxColHeight);

    final baseSockets = _collectGroupSockets(
      graph: graph,
      containerId: containerId,
      childLayouts: childLayouts,
      childOrigins: baseOrigins,
      containerWidth: baseWidth,
      contentHeight: baseHeight,
      initialId: initialId,
      entryPorts: entryPorts,
      exitPorts: exitPorts,
      entrySubSpecs: entrySubSpecs,
      scopeEdges: scopeEdges,
      downwardLocalX: downwardLocalX,
      downwardLocalStartYBySocket: downwardLocalStartYBySocket,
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
        metrics.snap16Up(math.max(labelGutterExtras[i], plan.gutterExtras[i])),
    ];
    final finalStartY = metrics.snap8Up(basePadV + plan.topExtra);
    final finalStartX = metrics.snap16Up(leftPad + combinedGutterExtras.first);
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
    final finalWidth = metrics.snap16Up(
      _totalColumnsWidth(
        colWidths: colWidths,
        leftPad: leftPad,
        rightPad: rightPad,
        gutterExtras: combinedGutterExtras,
      ),
    );
    final finalHeight = metrics.snap8Up(
      basePadV * 2 + maxColHeight + plan.topExtra + plan.bottomExtra,
    );

    final finalSockets = _collectGroupSockets(
      graph: graph,
      containerId: containerId,
      childLayouts: childLayouts,
      childOrigins: finalOrigins,
      containerWidth: finalWidth,
      contentHeight: finalHeight,
      initialId: initialId,
      entryPorts: entryPorts,
      exitPorts: exitPorts,
      entrySubSpecs: entrySubSpecs,
      scopeEdges: scopeEdges,
      downwardLocalX: downwardLocalX,
      downwardLocalStartYBySocket: downwardLocalStartYBySocket,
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
    final finalObstacles = [
      for (final childId in childIds)
        RouteObstacle(
          cardId: childId,
          rect: Rect2D(
            left: finalOrigins[childId]!.x,
            top: finalOrigins[childId]!.y,
            width: childLayouts[childId]!.width,
            height: childLayouts[childId]!.height,
          ),
        ),
    ];

    final routedWires = router.emit(
      plan: plan,
      requests: finalRequests,
      gutterCenterX: finalGutterX,
      contentTop: finalStartY,
      contentBottom: finalStartY + maxColHeight,
      socketsById: allGroupSocketsById,
      obstacles: finalObstacles,
    );

    return _assembleGroupSubLayout(
      childIds: childIds,
      childLayouts: childLayouts,
      childOrigins: finalOrigins,
      ownSockets: finalSockets.ownSockets,
      borderPills: finalSockets.borderPills,
      entrySubRows: finalSockets.entrySubRows,
      routedWires: routedWires,
      width: finalWidth,
      height: finalHeight,
    );
  }

  _SubLayout? _tryLayoutGroupTb({
    required DiagramGraph graph,
    required String containerId,
    required List<String> childIds,
    required String? initialId,
    required Map<String, BorderSpec> entryPorts,
    required Map<String, BorderSpec> exitPorts,
    required bool isParallelRegion,
    required double downwardLocalX,
    required Map<String, double> downwardLocalStartYBySocket,
    double? padHOverride,
    double? padVOverride,
  }) {
    final scopeEdges = graph.edgesInScope(containerId);
    final siblingEdges = _collectSiblingEdges(graph, containerId, scopeEdges);
    final previewRank = computeRankLayout(
      nodeIds: childIds,
      edges: siblingEdges,
      initialId: initialId != null && childIds.contains(initialId)
          ? initialId
          : null,
      entryPortOrder: _computeEntryPortOrder(graph, containerId, entryPorts),
    );
    // Parallel regions with only a single rank stay vertically stacked (like
    // lr) so Parallel containers remain narrow for GitHub columns.
    if (isParallelRegion && previewRank.columns.length <= 1) return null;
    return _layoutGroupTb(
      graph: graph,
      containerId: containerId,
      childIds: childIds,
      initialId: initialId,
      entryPorts: entryPorts,
      exitPorts: exitPorts,
      scopeEdges: scopeEdges,
      initialRank: previewRank,
      downwardLocalX: downwardLocalX,
      downwardLocalStartYBySocket: downwardLocalStartYBySocket,
      padHOverride: padHOverride,
      padVOverride: padVOverride,
    );
  }

  _SubLayout _layoutGroupTb({
    required DiagramGraph graph,
    required String containerId,
    required List<String> childIds,
    required String? initialId,
    required Map<String, BorderSpec> entryPorts,
    required Map<String, BorderSpec> exitPorts,
    required List<GraphEdge> scopeEdges,
    required RankLayout initialRank,
    required double downwardLocalX,
    required Map<String, double> downwardLocalStartYBySocket,
    double? padHOverride,
    double? padVOverride,
  }) {
    final childLayouts = <String, _SubLayout>{
      for (final childId in childIds)
        childId: _layoutNode(graph, childId, direction: .tb),
    };
    final ranked = _refineRowsHorizontallyForTb(
      graph: graph,
      containerId: containerId,
      ranked: initialRank,
      childLayouts: childLayouts,
      scopeEdges: scopeEdges,
    );

    final entrySubSpecs = graph.entrySubRowsByOwner[containerId] ?? const [];
    final hasStartMarker = initialId != null;
    final hasLeftHistory =
        graph.shallowHistoryStates.contains(containerId) ||
        graph.deepHistoryStates.contains(containerId);
    final hasDownwardLocal = graph.downwardLocalContainers.contains(
      containerId,
    );

    final baseLeftPad = _computeLeftPadding(
      graph: graph,
      containerId: containerId,
      entryPorts: entryPorts,
      entrySubSpecs: entrySubSpecs,
      hasStartMarker: hasStartMarker,
      hasLeftHistory: hasLeftHistory,
      hasDownwardLocal: hasDownwardLocal,
      padHOverride: padHOverride,
    );
    final baseRightPad = _computeRightPadding(
      exitPorts: exitPorts,
      hasUpwardLocal: graph.upwardLocalAncestors.contains(containerId),
      padHOverride: padHOverride,
    );
    final basePadV = metrics.snap8Up(padVOverride ?? metrics.containerPadV);
    const colGap = 64.0;

    final rowWidths = [
      for (final row in ranked.columns)
        _tbRowWidth(row, childLayouts, colGap: colGap),
    ];
    final rowHeights = [
      for (final row in ranked.columns) _tbRowHeight(row, childLayouts),
    ];
    final maxRowWidth = metrics.snap16Up(_maxDouble(rowWidths));

    final baseChannels = [
      for (var c = 0; c <= ranked.columns.length; c++)
        c == 0 || c == ranked.columns.length ? 0.0 : 48.0,
    ];
    final basePlaced = _placeTbRows(
      rows: ranked.columns,
      childLayouts: childLayouts,
      rowWidths: rowWidths,
      rowHeights: rowHeights,
      maxRowWidth: maxRowWidth,
      startX: baseLeftPad,
      padV: basePadV,
      channelHeights: baseChannels,
      colGap: colGap,
    );
    final baseWidth = metrics.snap16Up(
      baseLeftPad + maxRowWidth + baseRightPad,
    );
    final baseHeight = metrics.snap8Up(
      math.max(
        basePlaced.channelBottoms.last + basePadV,
        _entryAlleyRequiredHeight(
              entryPorts,
              entrySubSpecs,
              hasLeftHistory: hasLeftHistory,
            ) +
            basePadV * 2,
      ),
    );

    final baseSockets = _collectGroupSockets(
      graph: graph,
      containerId: containerId,
      childLayouts: childLayouts,
      childOrigins: basePlaced.origins,
      containerWidth: baseWidth,
      contentHeight: baseHeight,
      initialId: initialId,
      entryPorts: entryPorts,
      exitPorts: exitPorts,
      entrySubSpecs: entrySubSpecs,
      scopeEdges: scopeEdges,
      downwardLocalX: downwardLocalX,
      downwardLocalStartYBySocket: downwardLocalStartYBySocket,
    );
    final baseRequests = _buildRouteRequests(
      graph: graph,
      containerId: containerId,
      scopeEdges: scopeEdges,
      ranked: ranked,
      socketPos: baseSockets.positions,
      rankCount: ranked.columns.length,
    );
    final baseObstacles = _buildObstacles(
      childIds,
      childLayouts,
      basePlaced.origins,
    );

    final plan = tbRouter.plan(
      requests: baseRequests,
      obstacles: baseObstacles,
      rowCount: ranked.columns.length,
      rowTops: basePlaced.rowTops,
      rowBottoms: basePlaced.rowBottoms,
      contentLeft: baseLeftPad,
      contentRight: baseLeftPad + maxRowWidth,
    );

    final finalLeft = metrics.snap16Up(baseLeftPad + plan.leftExtra);
    final finalRightPad = metrics.snap16Up(baseRightPad + plan.rightExtra);
    final finalPlaced = _placeTbRows(
      rows: ranked.columns,
      childLayouts: childLayouts,
      rowWidths: rowWidths,
      rowHeights: rowHeights,
      maxRowWidth: maxRowWidth,
      startX: finalLeft,
      padV: basePadV,
      channelHeights: plan.channelHeights,
      colGap: colGap,
    );
    final finalWidth = metrics.snap16Up(
      finalLeft + maxRowWidth + finalRightPad,
    );
    final finalHeight = metrics.snap8Up(
      math.max(
        finalPlaced.channelBottoms.last + basePadV,
        _entryAlleyRequiredHeight(
              entryPorts,
              entrySubSpecs,
              hasLeftHistory: hasLeftHistory,
            ) +
            basePadV * 2,
      ),
    );

    final finalSockets = _collectGroupSockets(
      graph: graph,
      containerId: containerId,
      childLayouts: childLayouts,
      childOrigins: finalPlaced.origins,
      containerWidth: finalWidth,
      contentHeight: finalHeight,
      initialId: initialId,
      entryPorts: entryPorts,
      exitPorts: exitPorts,
      entrySubSpecs: entrySubSpecs,
      scopeEdges: scopeEdges,
      downwardLocalX: downwardLocalX,
      downwardLocalStartYBySocket: downwardLocalStartYBySocket,
    );
    final finalRequests = _buildRouteRequests(
      graph: graph,
      containerId: containerId,
      scopeEdges: scopeEdges,
      ranked: ranked,
      socketPos: finalSockets.positions,
      rankCount: ranked.columns.length,
    );
    final allSocketsById = _indexGroupSockets(
      childLayouts,
      finalPlaced.origins,
      finalSockets.ownSockets,
    );
    final finalObstacles = _buildObstacles(
      childIds,
      childLayouts,
      finalPlaced.origins,
    );

    final routedWires = tbRouter.emit(
      plan: plan,
      requests: finalRequests,
      channelTops: finalPlaced.channelTops,
      channelBottoms: finalPlaced.channelBottoms,
      contentLeft: finalLeft,
      contentRight: finalLeft + maxRowWidth,
      socketsById: allSocketsById,
      obstacles: finalObstacles,
    );

    return _assembleGroupSubLayout(
      childIds: childIds,
      childLayouts: childLayouts,
      childOrigins: finalPlaced.origins,
      ownSockets: finalSockets.ownSockets,
      borderPills: finalSockets.borderPills,
      entrySubRows: finalSockets.entrySubRows,
      routedWires: routedWires,
      width: finalWidth,
      height: finalHeight,
    );
  }

  List<RouteObstacle> _buildObstacles(
    List<String> childIds,
    Map<String, _SubLayout> childLayouts,
    Map<String, Vec2> origins,
  ) => [
    for (final childId in childIds)
      RouteObstacle(
        cardId: childId,
        rect: Rect2D(
          left: origins[childId]!.x,
          top: origins[childId]!.y,
          width: childLayouts[childId]!.width,
          height: childLayouts[childId]!.height,
        ),
      ),
  ];

  RankLayout _refineRowsHorizontallyForTb({
    required DiagramGraph graph,
    required String containerId,
    required RankLayout ranked,
    required Map<String, _SubLayout> childLayouts,
    required List<GraphEdge> scopeEdges,
  }) {
    if (ranked.columns.length < 2) return ranked;
    final rows = [
      for (final r in ranked.columns) [...r],
    ];
    final cardCenterX = <String, double>{};
    final socketYById = <String, double>{};

    _recordTbRowMetrics(rows[0], childLayouts, cardCenterX, socketYById);
    for (var r = 1; r < rows.length; r++) {
      _sortTbRow(
        graph: graph,
        containerId: containerId,
        row: rows[r],
        prevRank: r - 1,
        rankOf: ranked.rankOf,
        scopeEdges: scopeEdges,
        cardCenterX: cardCenterX,
        socketYById: socketYById,
      );
      _recordTbRowMetrics(rows[r], childLayouts, cardCenterX, socketYById);
    }
    return RankLayout(
      columns: rows,
      rankOf: ranked.rankOf,
      backEdgeKeys: ranked.backEdgeKeys,
    );
  }

  void _recordTbRowMetrics(
    List<String> row,
    Map<String, _SubLayout> childLayouts,
    Map<String, double> cardCenterX,
    Map<String, double> socketYById,
  ) {
    var cursorX = 0.0;
    for (final id in row) {
      final sub = childLayouts[id]!;
      cardCenterX[id] = cursorX + sub.width / 2;
      for (final s in sub.sockets) {
        socketYById[s.id] = s.center.y;
      }
      cursorX += sub.width + 64.0;
    }
  }

  void _sortTbRow({
    required DiagramGraph graph,
    required String containerId,
    required List<String> row,
    required int prevRank,
    required Map<String, int> rankOf,
    required List<GraphEdge> scopeEdges,
    required Map<String, double> cardCenterX,
    required Map<String, double> socketYById,
  }) {
    if (row.length <= 1) return;
    final decl = {for (var i = 0; i < row.length; i++) row[i]: i};
    final scores = <String, (double x, double negSocketY)>{
      for (final id in row)
        id: _tbParentBarycenter(
          graph: graph,
          containerId: containerId,
          targetChildId: id,
          prevRank: prevRank,
          rankOf: rankOf,
          scopeEdges: scopeEdges,
          cardCenterX: cardCenterX,
          socketYById: socketYById,
          fallbackX: decl[id]! * 10_000.0,
        ),
    };
    row.sort((a, b) {
      final sa = scores[a]!;
      final sb = scores[b]!;
      final cmpX = sa.$1.compareTo(sb.$1);
      if (cmpX != 0) return cmpX;
      // Within a single-parent fan-out, lower East socket maps leftmost so
      // Z-channel tracks peel off cleanly without crossing.
      final cmpY = sa.$2.compareTo(sb.$2);
      return cmpY != 0 ? cmpY : decl[a]!.compareTo(decl[b]!);
    });
  }

  (double, double) _tbParentBarycenter({
    required DiagramGraph graph,
    required String containerId,
    required String targetChildId,
    required int prevRank,
    required Map<String, int> rankOf,
    required List<GraphEdge> scopeEdges,
    required Map<String, double> cardCenterX,
    required Map<String, double> socketYById,
    required double fallbackX,
  }) {
    var sumX = 0.0;
    var sumY = 0.0;
    var count = 0;
    for (final edge in scopeEdges) {
      if (edge.isStartMarker) continue;
      final toChild = graph.directChildContaining(containerId, edge.toCardId);
      if (toChild != targetChildId) continue;
      final fromChild = graph.directChildContaining(
        containerId,
        edge.fromCardId,
      );
      if (fromChild == null || rankOf[fromChild] != prevRank) continue;
      if (cardCenterX[fromChild] case final cx?) {
        sumX += cx;
        sumY += socketYById[edge.fromSocketId] ?? 0.0;
        count++;
      }
    }
    if (count == 0) return (fallbackX, 0.0);
    return (sumX / count, -(sumY / count));
  }

  double _tbRowWidth(
    List<String> row,
    Map<String, _SubLayout> childLayouts, {
    required double colGap,
  }) {
    var width = 0.0;
    for (var i = 0; i < row.length; i++) {
      width += childLayouts[row[i]]!.width;
      if (i > 0) width += colGap;
    }
    return width;
  }

  double _tbRowHeight(List<String> row, Map<String, _SubLayout> childLayouts) {
    var maxH = 0.0;
    for (final id in row) {
      final h = childLayouts[id]!.height;
      if (h > maxH) maxH = h;
    }
    return metrics.snap8Up(maxH);
  }

  _TbRowPlacement _placeTbRows({
    required List<List<String>> rows,
    required Map<String, _SubLayout> childLayouts,
    required List<double> rowWidths,
    required List<double> rowHeights,
    required double maxRowWidth,
    required double startX,
    required double padV,
    required List<double> channelHeights,
    required double colGap,
  }) {
    final origins = <String, Vec2>{};
    final rowTops = <double>[];
    final rowBottoms = <double>[];
    final channelTops = <double>[padV];
    final channelBottoms = <double>[metrics.snap8Up(padV + channelHeights[0])];

    var cursorY = channelBottoms.first;
    final spineX = startX + maxRowWidth / 2;

    for (var r = 0; r < rows.length; r++) {
      final row = rows[r];
      final rowTop = cursorY;
      final rowH = rowHeights[r];
      rowTops.add(rowTop);
      rowBottoms.add(rowTop + rowH);

      var cursorX = metrics.snap16(spineX - rowWidths[r] / 2);
      for (final id in row) {
        final sub = childLayouts[id]!;
        final y = metrics.snap8Up(rowTop + (rowH - sub.height) / 2);
        origins[id] = Vec2(cursorX, y);
        cursorX = metrics.snap16(cursorX + sub.width + colGap);
      }

      final chTop = rowTop + rowH;
      final chBot = metrics.snap8Up(chTop + channelHeights[r + 1]);
      channelTops.add(chTop);
      channelBottoms.add(chBot);
      cursorY = chBot;
    }

    return _TbRowPlacement(
      origins: origins,
      rowTops: rowTops,
      rowBottoms: rowBottoms,
      channelTops: channelTops,
      channelBottoms: channelBottoms,
    );
  }

  RankLayout _refineColumnsBySocketBarycenter({
    required DiagramGraph graph,
    required String containerId,
    required RankLayout ranked,
    required Map<String, _SubLayout> childLayouts,
    required List<GraphEdge> scopeEdges,
  }) {
    if (ranked.columns.length < 2) return ranked;
    final columns = [
      for (final col in ranked.columns) [...col],
    ];
    final colHeights = [
      for (final col in columns) _columnHeight(col, childLayouts),
    ];
    final maxH = _maxDouble(colHeights);
    final socketYById = <String, double>{};

    _recordColumnSocketYs(
      columns[0],
      childLayouts,
      colHeights[0],
      maxH,
      socketYById,
    );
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
      _recordColumnSocketYs(
        columns[c],
        childLayouts,
        colHeights[c],
        maxH,
        socketYById,
      );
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
      final fromChild = graph.directChildContaining(
        containerId,
        edge.fromCardId,
      );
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

  /// Builds West-edge sockets for [cardId], omitting any West blue intake dot
  /// when `incomingCount == 0` (Item 3).
  List<SocketPort> _buildWestCardSockets({
    required DiagramGraph graph,
    required String cardId,
    required double cardHeight,
    required double historyTopY,
    bool skipHistorySockets = false,
  }) {
    final path = graph.qualifiedPathOf(cardId);
    final stateKey = SourceKeys.state(path);
    final sockets = <SocketPort>[];
    if (graph.initialCrownTargets.contains(cardId)) {
      sockets.add(
        SocketPort(
          id: SocketIds.initialPin(cardId),
          ownerCardId: cardId,
          center: Vec2(0, metrics.headerHeight / 2),
          shape: .initialCrownPin,
          color: ScenePalette.wireInitial,
          side: .west,
          sourceKey: stateKey,
        ),
      );
    }

    if (!skipHistorySockets) {
      var histY = historyTopY;
      if (graph.shallowHistoryStates.contains(cardId)) {
        sockets.add(
          SocketPort(
            id: SocketIds.inputHistoryShallow(cardId),
            ownerCardId: cardId,
            center: Vec2(0, histY),
            shape: .historyShallow,
            color: ScenePalette.historyAccent,
            side: .west,
            sourceKey: SourceKeys.shallowHistory(path),
          ),
        );
        histY += 24;
      }
      if (graph.deepHistoryStates.contains(cardId)) {
        sockets.add(
          SocketPort(
            id: SocketIds.inputHistoryDeep(cardId),
            ownerCardId: cardId,
            center: Vec2(0, histY),
            shape: .historyDeep,
            color: ScenePalette.historyAccent,
            side: .west,
            sourceKey: SourceKeys.deepHistory(path),
          ),
        );
      }
    }

    final intakeCount = graph.westIntakeCounts[SocketIds.input(cardId)] ?? 0;
    if (intakeCount <= 0) return sockets;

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
          sourceKey: stateKey,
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
          sourceKey: stateKey,
        ),
      );
    }
    return sockets;
  }

  double _westIntakeMinBodyHeight(DiagramGraph graph, String cardId) {
    final intakeCount = graph.westIntakeCounts[SocketIds.input(cardId)] ?? 0;
    final histRows =
        (graph.shallowHistoryStates.contains(cardId) ? 1 : 0) +
        (graph.deepHistoryStates.contains(cardId) ? 1 : 0);
    final barNeed = intakeCount > 1
        ? math.max(14.0, intakeCount * 9.0) + 18
        : 24.0;
    return metrics.snap8Up(
      math.max(metrics.minLeafBodyHeight, histRows * 24.0 + barNeed),
    );
  }

  double _westIntakeCenterY(
    DiagramGraph graph,
    String cardId,
    double cardHeight,
  ) {
    final histRows =
        (graph.shallowHistoryStates.contains(cardId) ? 1 : 0) +
        (graph.deepHistoryStates.contains(cardId) ? 1 : 0);
    final intakeCount = graph.westIntakeCounts[SocketIds.input(cardId)] ?? 0;
    final barHalf = intakeCount > 1 ? math.max(7.0, intakeCount * 4.5) : 6.0;
    final desired =
        metrics.headerHeight +
        metrics.westIntakeOffset +
        histRows * 24.0 +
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
    var cursorX = metrics.snap16(startX);
    for (var c = 0; c < columns.length; c++) {
      if (c > 0) {
        cursorX = metrics.snap16(cursorX + metrics.rankGap + gutterExtras[c]);
      }
      final col = columns[c];
      final colW = colWidths[c];
      var cursorY = metrics.snap16(startY + (maxColHeight - colHeights[c]) / 2);
      for (final id in col) {
        final sub = childLayouts[id]!;
        final centeredX = metrics.snap16(cursorX + (colW - sub.width) / 2);
        origins[id] = Vec2(centeredX, cursorY);
        cursorY = metrics.snap8Up(cursorY + sub.height + metrics.rowGap);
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
    // Keep outer left-alley loopback lanes strictly left of West-to-East [*]
    // initial indicators (origin.x - 20, radius 5 -> clear at x <= startX - 32).
    final leftAlleyOffset = 40.0 + gutterExtras.first / 2;
    centers.add(math.max(16.0, startX - leftAlleyOffset));

    var cursorX = metrics.snap16(startX);
    for (var c = 0; c < colWidths.length; c++) {
      cursorX += colWidths[c];
      if (c < colWidths.length - 1) {
        final gap = metrics.rankGap + gutterExtras[c + 1];
        centers.add(cursorX + gap / 2);
        cursorX = metrics.snap16(cursorX + gap);
      } else {
        final rightAlleyOffset = 28.0 + gutterExtras.last / 2;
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
    required Map<String, BorderSpec> entryPorts,
    required Map<String, BorderSpec> exitPorts,
    required List<EntryBranchSpec> entrySubSpecs,
    required List<GraphEdge> scopeEdges,
    required double downwardLocalX,
    required Map<String, double> downwardLocalStartYBySocket,
  }) {
    final positions = <String, Vec2>{};
    for (final MapEntry(key: childId, value: sub) in childLayouts.entries) {
      final origin = childOrigins[childId]!;
      for (final socket in sub.sockets) {
        positions[socket.id] = socket.center + origin;
      }
    }
    for (final MapEntry(key: sid, value: relY)
        in downwardLocalStartYBySocket.entries) {
      positions[sid] = Vec2(downwardLocalX, contentHeight + relY);
    }

    final ownSockets = <SocketPort>[];
    final borderPills = <BorderPortPill>[];
    final placedSubRows = <EntrySubRow>[];

    _addCrownInitialMarker(
      graph: graph,
      containerId: containerId,
      initialId: initialId,
      childOrigins: childOrigins,
      positions: positions,
      ownSockets: ownSockets,
    );
    _addUpwardLocalAnchor(
      graph: graph,
      containerId: containerId,
      positions: positions,
      ownSockets: ownSockets,
    );
    final historyBottomY = _addCompositeHistorySockets(
      graph: graph,
      containerId: containerId,
      scopeEdges: scopeEdges,
      positions: positions,
      ownSockets: ownSockets,
      borderPills: borderPills,
    );

    _placeCompositeEntryAlley(
      graph: graph,
      containerId: containerId,
      entryPorts: entryPorts,
      entrySubSpecs: entrySubSpecs,
      minStartY: historyBottomY,
      contentHeight: contentHeight,
      scopeEdges: scopeEdges,
      positions: positions,
      ownSockets: ownSockets,
      borderPills: borderPills,
      placedSubRows: placedSubRows,
    );
    _placeCompositeExitPorts(
      graph: graph,
      containerId: containerId,
      ports: exitPorts,
      containerWidth: containerWidth,
      contentHeight: contentHeight,
      scopeEdges: scopeEdges,
      positions: positions,
      ownSockets: ownSockets,
      borderPills: borderPills,
    );

    return _GroupSockets(
      ownSockets: ownSockets,
      borderPills: borderPills,
      entrySubRows: placedSubRows,
      positions: positions,
    );
  }

  void _addCrownInitialMarker({
    required DiagramGraph graph,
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
      math.max(8.0, origin.x - 20),
      origin.y + metrics.headerHeight / 2 - 4,
    );
    final ownerPath = containerId == rootContainerId
        ? SourceKeys.rootPath
        : graph.qualifiedPathOf(containerId);
    final socket = SocketPort(
      id: SocketIds.initial(containerId),
      ownerCardId: containerId,
      center: markerPos,
      shape: .initialDot,
      color: ScenePalette.wireInitial,
      side: .east,
      sourceKey: SourceKeys.lifecycle(ownerPath, 'initial'),
    );
    ownSockets.add(socket);
    positions[socket.id] = markerPos;
  }

  void _addUpwardLocalAnchor({
    required DiagramGraph graph,
    required String containerId,
    required Map<String, Vec2> positions,
    required List<SocketPort> ownSockets,
  }) {
    if (!graph.upwardLocalAncestors.contains(containerId)) return;
    final pos = const Vec2(28, 16);
    final sock = SocketPort(
      id: SocketIds.localReturn(containerId),
      ownerCardId: containerId,
      center: pos,
      shape: .hollowRing,
      color: ScenePalette.wireStandard,
      side: .west,
      sourceKey: SourceKeys.state(graph.qualifiedPathOf(containerId)),
    );
    ownSockets.add(sock);
    positions[sock.id] = pos;
  }

  /// Places left-border `[H]` / `[H*]` sockets on composite containers,
  /// docking any `shallowHistoryDefault` / `deepHistoryDefault` action text
  /// flush onto the interior right half (`[ H* | / reopenLast ]`) so default
  /// history wires leave directly from the docked pill without floating badges.
  double _addCompositeHistorySockets({
    required DiagramGraph graph,
    required String containerId,
    required List<GraphEdge> scopeEdges,
    required Map<String, Vec2> positions,
    required List<SocketPort> ownSockets,
    required List<BorderPortPill> borderPills,
  }) {
    final hasShallow = graph.shallowHistoryStates.contains(containerId);
    final hasDeep = graph.deepHistoryStates.contains(containerId);
    if (!hasShallow && !hasDeep) return 20.0;

    final deepFirst =
        hasShallow &&
        hasDeep &&
        _shouldPlaceDeepHistoryFirst(
          graph: graph,
          containerId: containerId,
          scopeEdges: scopeEdges,
          positions: positions,
        );

    final order = [
      if (deepFirst) ...[
        true,
        false,
      ] else ...[
        if (hasShallow) false,
        if (hasDeep) true,
      ],
    ];
    var cursorY = 18.0;
    for (final isDeep in order) {
      _addSingleHistorySocket(
        graph: graph,
        containerId: containerId,
        inId: isDeep
            ? SocketIds.inputHistoryDeep(containerId)
            : SocketIds.inputHistoryShallow(containerId),
        outId: isDeep
            ? SocketIds.historyDeepOut(containerId)
            : SocketIds.historyShallowOut(containerId),
        shape: isDeep ? .historyDeep : .historyShallow,
        y: cursorY,
        positions: positions,
        ownSockets: ownSockets,
        borderPills: borderPills,
      );
      cursorY += 24;
    }
    return cursorY + 8.0;
  }

  /// Places `[H*]` above `[H]` when `[H*]` targets a further-right/higher child
  /// or carries a docked action pill so `[H]`'s downward wire never crosses
  /// through `[ H* | / action ]`.
  bool _shouldPlaceDeepHistoryFirst({
    required DiagramGraph graph,
    required String containerId,
    required List<GraphEdge> scopeEdges,
    required Map<String, Vec2> positions,
  }) {
    final shallowOut = SocketIds.historyShallowOut(containerId);
    final deepOut = SocketIds.historyDeepOut(containerId);
    Vec2? shallowTarget;
    Vec2? deepTarget;
    for (final edge in scopeEdges) {
      if (edge.fromSocketId == shallowOut) {
        shallowTarget = positions[edge.toSocketId];
      } else if (edge.fromSocketId == deepOut) {
        deepTarget = positions[edge.toSocketId];
      }
    }
    if (shallowTarget != null && deepTarget != null) {
      if (deepTarget.x > shallowTarget.x + 24) return true;
      if (deepTarget.y < shallowTarget.y - 12) return true;
    }
    final deepHasDetail = graph.historyDetails.containsKey(
      SocketIds.inputHistoryDeep(containerId),
    );
    final shallowHasDetail = graph.historyDetails.containsKey(
      SocketIds.inputHistoryShallow(containerId),
    );
    return deepHasDetail && !shallowHasDetail;
  }

  void _addSingleHistorySocket({
    required DiagramGraph graph,
    required String containerId,
    required String inId,
    required String outId,
    required SocketShape shape,
    required double y,
    required Map<String, Vec2> positions,
    required List<SocketPort> ownSockets,
    required List<BorderPortPill> borderPills,
  }) {
    final ownerPath = graph.qualifiedPathOf(containerId);
    final isDeep = shape == .historyDeep;
    final histKey = isDeep
        ? SourceKeys.deepHistory(ownerPath)
        : SourceKeys.shallowHistory(ownerPath);
    final defaultKey = isDeep
        ? SourceKeys.deepHistoryDefault(ownerPath)
        : SourceKeys.shallowHistoryDefault(ownerPath);
    final sock = SocketPort(
      id: inId,
      ownerCardId: containerId,
      center: Vec2(0, y),
      shape: shape,
      color: ScenePalette.historyAccent,
      side: .west,
      sourceKey: histKey,
    );
    ownSockets.add(sock);
    positions[inId] = sock.center;

    if (graph.historyDetails[inId] case final detail?) {
      final detailW = math.max(
        56.0,
        metrics.estimateTextWidth(detail, fontSize: 9.8) + 18,
      );
      final pillRect = Rect2D(
        left: 10,
        top: y - 8.5,
        width: detailW,
        height: 17,
      );
      borderPills.add(
        BorderPortPill(
          portName: '',
          detailText: detail,
          color: ScenePalette.historyAccent,
          side: .west,
          socketId: inId,
          rect: pillRect,
          isHistoryDetail: true,
          sourceKey: defaultKey,
        ),
      );
      positions[outId] = Vec2(pillRect.right, y);
    } else {
      positions[outId] = Vec2(10, y);
    }
  }

  void _placeCompositeEntryAlley({
    required DiagramGraph graph,
    required String containerId,
    required Map<String, BorderSpec> entryPorts,
    required List<EntryBranchSpec> entrySubSpecs,
    required double minStartY,
    required double contentHeight,
    required List<GraphEdge> scopeEdges,
    required Map<String, Vec2> positions,
    required List<SocketPort> ownSockets,
    required List<BorderPortPill> borderPills,
    required List<EntrySubRow> placedSubRows,
  }) {
    if (entryPorts.isEmpty) return;

    final subsByPort = <String, List<EntryBranchSpec>>{};
    for (final spec in entrySubSpecs) {
      (subsByPort[spec.portName] ??= []).add(spec);
    }

    final portEntries = <_PortPlacement>[];
    var declIdx = 0;
    for (final port in entryPorts.keys) {
      final sid = SocketIds.entryPoint(containerId, port);
      final pillOut = SocketIds.entryPillOut(containerId, port);
      final subs = subsByPort[port] ?? const <EntryBranchSpec>[];
      final isPassThrough = graph.passThroughEntrySockets.contains(sid);
      final targetY = isPassThrough
          ? contentHeight - 24
          : _entryPortTargetBarycenter(pillOut, subs, scopeEdges, positions);
      final color = _borderPortColor(pillOut, sid, scopeEdges, port);
      portEntries.add(
        _PortPlacement(
          port: port,
          socketId: sid,
          pillOutId: pillOut,
          detailText: graph.entryPillDetails[sid],
          desiredY: targetY ?? (minStartY + declIdx * 36),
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

    final ownerPath = graph.qualifiedPathOf(containerId);
    var cursorMinY = minStartY;
    for (final entry in portEntries) {
      if (entry.subs.isEmpty) {
        cursorMinY = _placeAttachedSingleEntryPort(
          containerId: containerId,
          ownerPath: ownerPath,
          entry: entry,
          minY: cursorMinY,
          contentHeight: contentHeight,
          positions: positions,
          ownSockets: ownSockets,
          borderPills: borderPills,
        );
      } else {
        cursorMinY = _placeAttachedMultiBranchEntryPort(
          containerId: containerId,
          ownerPath: ownerPath,
          entry: entry,
          minY: cursorMinY,
          contentHeight: contentHeight,
          positions: positions,
          ownSockets: ownSockets,
          borderPills: borderPills,
          placedSubRows: placedSubRows,
        );
      }
    }
  }

  double _placeAttachedSingleEntryPort({
    required String containerId,
    required String ownerPath,
    required _PortPlacement entry,
    required double minY,
    required double contentHeight,
    required Map<String, Vec2> positions,
    required List<SocketPort> ownSockets,
    required List<BorderPortPill> borderPills,
  }) {
    final pillH = metrics.borderPillHeight;
    final maxY = math.max(minY, contentHeight - pillH / 2 - 12);
    final cy = math.min(maxY, math.max(minY, entry.desiredY));
    final pillW = metrics.measureBorderPillWidth(entry.port, entry.detailText);
    final pillRect = Rect2D(
      left: 0,
      top: cy - pillH / 2,
      width: pillW,
      height: pillH,
    );
    final portKey = SourceKeys.entryPoint(ownerPath, entry.port);

    borderPills.add(
      BorderPortPill(
        portName: entry.port,
        detailText: entry.detailText,
        color: entry.color,
        side: .west,
        socketId: entry.socketId,
        rect: pillRect,
        sourceKey: portKey,
      ),
    );
    final diamond = SocketPort(
      id: entry.socketId,
      ownerCardId: containerId,
      center: Vec2(0, cy),
      shape: .diamond,
      color: entry.color,
      side: .west,
      sourceKey: portKey,
    );
    ownSockets.add(diamond);
    positions[diamond.id] = diamond.center;
    positions[entry.pillOutId] = Vec2(pillRect.right, cy);
    return cy + pillH + 12;
  }

  double _placeAttachedMultiBranchEntryPort({
    required String containerId,
    required String ownerPath,
    required _PortPlacement entry,
    required double minY,
    required double contentHeight,
    required Map<String, Vec2> positions,
    required List<SocketPort> ownSockets,
    required List<BorderPortPill> borderPills,
    required List<EntrySubRow> placedSubRows,
  }) {
    // Keep strict YAML declaration order with [else] strictly last at bottom.
    final subs = entry.subs;
    final rowH = metrics.entrySubRowHeight;
    final totalH = subs.length * rowH;
    var blockTop = math.max(minY - rowH / 2, entry.desiredY - totalH / 2);
    if (blockTop + totalH > contentHeight - 12) {
      blockTop = math.max(minY - rowH / 2, contentHeight - 12 - totalH);
    }

    var maxSubW = 58.0;
    for (final sub in subs) {
      final w = metrics.estimateTextWidth(sub.text, fontSize: 10.2) + 22;
      if (w > maxSubW) maxSubW = w;
    }

    // Keep West port neck 1 unit tall anchored at border diamond, merged with
    // the expanded right-hand choice chamber into one single stepped contour.
    final pillW = metrics.measureBorderPillWidth(entry.port, null);
    final pillH = metrics.borderPillHeight;
    final portY = blockTop + totalH / 2;
    final pillRect = Rect2D(
      left: 0,
      top: portY - pillH / 2,
      width: pillW,
      height: pillH,
    );
    final chamberRect = Rect2D(
      left: pillRect.right,
      top: blockTop,
      width: maxSubW,
      height: totalH,
    );
    final portKey = SourceKeys.entryPoint(ownerPath, entry.port);
    borderPills.add(
      BorderPortPill(
        portName: entry.port,
        color: entry.color,
        side: .west,
        socketId: entry.socketId,
        rect: pillRect,
        isSplitRoot: true,
        splitChamberRect: chamberRect,
        sourceKey: portKey,
      ),
    );
    final diamond = SocketPort(
      id: entry.socketId,
      ownerCardId: containerId,
      center: Vec2(0, portY),
      shape: .diamond,
      color: entry.color,
      side: .west,
      sourceKey: portKey,
    );
    ownSockets.add(diamond);
    positions[diamond.id] = diamond.center;
    positions[entry.pillOutId] = Vec2(pillRect.right, portY);

    final subLeft = pillRect.right;
    for (var i = 0; i < subs.length; i++) {
      final sub = subs[i];
      final top = blockTop + i * rowH;
      final rect = Rect2D(
        left: subLeft,
        top: top,
        width: maxSubW,
        height: rowH,
      );
      placedSubRows.add(
        EntrySubRow(
          portName: sub.portName,
          text: sub.text,
          color: sub.color,
          socketId: sub.outSocketId,
          rect: rect,
          isFirst: i == 0,
          isLast: i == subs.length - 1,
          sourceKey: sub.sourceKey,
        ),
      );
      final outPos = Vec2(rect.right, rect.centerY);
      ownSockets.add(
        SocketPort(
          id: sub.outSocketId,
          ownerCardId: containerId,
          center: outPos,
          shape: .dot,
          color: sub.color,
          side: .east,
          sourceKey: sub.sourceKey,
        ),
      );
      positions[sub.inSocketId] = Vec2(rect.left, rect.centerY);
      positions[sub.outSocketId] = outPos;
    }

    return blockTop + totalH + 20.0;
  }

  void _placeCompositeExitPorts({
    required DiagramGraph graph,
    required String containerId,
    required Map<String, BorderSpec> ports,
    required double containerWidth,
    required double contentHeight,
    required List<GraphEdge> scopeEdges,
    required Map<String, Vec2> positions,
    required List<SocketPort> ownSockets,
    required List<BorderPortPill> borderPills,
  }) {
    if (ports.isEmpty) return;
    final ownerPath = graph.qualifiedPathOf(containerId);
    final desired = <(String port, double y, String color, int decl)>[];
    var decl = 0;
    for (final port in ports.keys) {
      final xpIn = SocketIds.exitPillIn(containerId, port);
      final xpDiamond = SocketIds.exitPoint(containerId, port);
      final avgY = _averageSourceY(xpIn, scopeEdges, positions);
      final color = _borderPortColor(xpIn, xpDiamond, scopeEdges, port);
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
      minY: 20,
      maxY: math.max(20, contentHeight - 20),
    );
    final pillH = metrics.borderPillHeight;
    for (var i = 0; i < desired.length; i++) {
      final (port, _, color, _) = desired[i];
      final cy = spacedYs[i];
      final pillW = metrics.measureBorderPillWidth(port, null);
      final pillRect = Rect2D(
        left: containerWidth - pillW,
        top: cy - pillH / 2,
        width: pillW,
        height: pillH,
      );
      final diamondId = SocketIds.exitPoint(containerId, port);
      final inId = SocketIds.exitPillIn(containerId, port);
      final portKey = SourceKeys.exitPoint(ownerPath, port);
      borderPills.add(
        BorderPortPill(
          portName: port,
          color: color,
          side: .east,
          socketId: diamondId,
          rect: pillRect,
          sourceKey: portKey,
        ),
      );
      final diamond = SocketPort(
        id: diamondId,
        ownerCardId: containerId,
        center: Vec2(containerWidth, cy),
        shape: .diamond,
        color: color,
        side: .east,
        sourceKey: portKey,
      );
      ownSockets.add(diamond);
      positions[diamondId] = diamond.center;
      positions[inId] = Vec2(pillRect.left, cy);
    }
  }

  _ParallelBorders _placeParallelBorderPorts({
    required DiagramGraph graph,
    required String parallelId,
    required StateNode node,
    required double width,
    required double contentHeight,
    required List<GraphEdge> edges,
    required Map<String, Vec2> socketPos,
  }) {
    final sockets = <SocketPort>[];
    final pills = <BorderPortPill>[];
    final positions = <String, Vec2>{};
    final barrierLeftX = <String, double>{};
    final barrierRange = <String, (double, double)>{};

    _placeParallelEntryPills(
      graph: graph,
      parallelId: parallelId,
      entryPoints: node.entryPoints,
      contentHeight: contentHeight,
      edges: edges,
      socketPos: socketPos,
      sockets: sockets,
      pills: pills,
      positions: positions,
    );

    final occupiedEast = <(double top, double bottom)>[];
    final singlePorts = <String>[];
    final pillH = metrics.borderPillHeight;

    final ownerPath = graph.qualifiedPathOf(parallelId);
    for (final port in node.exitPoints.keys) {
      final xpDiamond = SocketIds.exitPoint(parallelId, port);
      final xpIn = SocketIds.exitPillIn(parallelId, port);
      final incomingYs = _incomingSocketYs(xpIn, edges, socketPos);
      if (graph.barrierExitSockets.contains(xpDiamond) &&
          incomingYs.length >= 2) {
        incomingYs.sort();
        final barH = math.max(32.0, (incomingYs.last - incomingYs.first) + 18);
        final cy = (incomingYs.first + incomingYs.last) / 2;
        final color = _borderPortColor(xpIn, xpDiamond, edges, port);
        final pillW = metrics.measureBorderPillWidth(port, null) - 6;
        final barLeftFace = width - 4.5;
        final pillRect = Rect2D(
          left: barLeftFace - pillW,
          top: cy - pillH / 2,
          width: pillW,
          height: pillH,
        );
        final portKey = SourceKeys.exitPoint(ownerPath, port);

        occupiedEast.add((cy - barH / 2 - 14, cy + barH / 2 + 14));
        pills.add(
          BorderPortPill(
            portName: port,
            color: color,
            side: .east,
            socketId: xpDiamond,
            rect: pillRect,
            flushToBarrier: true,
            sourceKey: portKey,
          ),
        );
        // Mount the tall synchronizing barrier bar directly on the East border
        // edge (straddling width - 4.5 .. width + 4.5), replacing the diamond.
        sockets.add(
          SocketPort(
            id: xpDiamond,
            ownerCardId: parallelId,
            center: Vec2(width, cy),
            shape: .barrierPillBar,
            barHeight: barH,
            color: color,
            side: .east,
            sourceKey: portKey,
          ),
        );
        positions[xpDiamond] = Vec2(width, cy);
        positions[xpIn] = Vec2(width - 3.0, cy);
        barrierLeftX[xpIn] = width - 3.0;
        barrierRange[xpIn] = (cy - barH / 2 + 6, cy + barH / 2 - 6);
      } else {
        singlePorts.add(port);
      }
    }

    _placeParallelSingleExits(
      ownerPath: ownerPath,
      parallelId: parallelId,
      ports: singlePorts,
      width: width,
      contentHeight: contentHeight,
      edges: edges,
      socketPos: socketPos,
      occupied: occupiedEast,
      sockets: sockets,
      pills: pills,
      positions: positions,
    );

    return _ParallelBorders(
      sockets: sockets,
      pills: pills,
      positions: positions,
      barrierLeftXByExitIn: barrierLeftX,
      barrierRangeByExitIn: barrierRange,
    );
  }

  void _placeParallelEntryPills({
    required DiagramGraph graph,
    required String parallelId,
    required Map<String, BorderSpec> entryPoints,
    required double contentHeight,
    required List<GraphEdge> edges,
    required Map<String, Vec2> socketPos,
    required List<SocketPort> sockets,
    required List<BorderPortPill> pills,
    required Map<String, Vec2> positions,
  }) {
    if (entryPoints.isEmpty) return;
    final desired = <(String port, double y, String color, int decl)>[];
    var decl = 0;
    for (final port in entryPoints.keys) {
      final sid = SocketIds.entryPoint(parallelId, port);
      final pillOut = SocketIds.entryPillOut(parallelId, port);
      final avgY = _averageTargetY(pillOut, edges, socketPos);
      desired.add((
        port,
        avgY ?? (28.0 + decl * metrics.portSpacing),
        _borderPortColor(pillOut, sid, edges, port),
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
    final ownerPath = graph.qualifiedPathOf(parallelId);
    final pillH = metrics.borderPillHeight;
    for (var i = 0; i < desired.length; i++) {
      final (port, _, color, _) = desired[i];
      final sid = SocketIds.entryPoint(parallelId, port);
      final pillOut = SocketIds.entryPillOut(parallelId, port);
      final detail = graph.entryPillDetails[sid];
      final pillW = metrics.measureBorderPillWidth(port, detail);
      final pillRect = Rect2D(
        left: 0,
        top: ys[i] - pillH / 2,
        width: pillW,
        height: pillH,
      );
      final portKey = SourceKeys.entryPoint(ownerPath, port);
      pills.add(
        BorderPortPill(
          portName: port,
          detailText: detail,
          color: color,
          side: .west,
          socketId: sid,
          rect: pillRect,
          sourceKey: portKey,
        ),
      );
      sockets.add(
        SocketPort(
          id: sid,
          ownerCardId: parallelId,
          center: Vec2(0, ys[i]),
          shape: .diamond,
          color: color,
          side: .west,
          sourceKey: portKey,
        ),
      );
      positions[sid] = Vec2(0, ys[i]);
      positions[pillOut] = Vec2(pillRect.right, ys[i]);
    }
  }

  void _placeParallelSingleExits({
    required String ownerPath,
    required String parallelId,
    required List<String> ports,
    required double width,
    required double contentHeight,
    required List<GraphEdge> edges,
    required Map<String, Vec2> socketPos,
    required List<(double top, double bottom)> occupied,
    required List<SocketPort> sockets,
    required List<BorderPortPill> pills,
    required Map<String, Vec2> positions,
  }) {
    final scored = <(String port, double avgY, int decl)>[];
    for (var i = 0; i < ports.length; i++) {
      final port = ports[i];
      final xpIn = SocketIds.exitPillIn(parallelId, port);
      final incomingYs = _incomingSocketYs(xpIn, edges, socketPos);
      final avgY = incomingYs.isEmpty ? contentHeight - 28 : _mean(incomingYs);
      scored.add((port, avgY, i));
    }
    scored.sort((a, b) {
      final cmp = a.$2.compareTo(b.$2);
      return cmp != 0 ? cmp : a.$3.compareTo(b.$3);
    });

    final pillH = metrics.borderPillHeight;
    for (final (port, avgY, _) in scored) {
      final xpDiamond = SocketIds.exitPoint(parallelId, port);
      final xpIn = SocketIds.exitPillIn(parallelId, port);
      final color = _borderPortColor(xpIn, xpDiamond, edges, port);
      final cy = _snapNearestFreeY(avgY, occupied, contentHeight);
      occupied.add((cy - 18, cy + 18));

      final pillW = metrics.measureBorderPillWidth(port, null);
      final pillRect = Rect2D(
        left: width - pillW,
        top: cy - pillH / 2,
        width: pillW,
        height: pillH,
      );
      final portKey = SourceKeys.exitPoint(ownerPath, port);
      pills.add(
        BorderPortPill(
          portName: port,
          color: color,
          side: .east,
          socketId: xpDiamond,
          rect: pillRect,
          sourceKey: portKey,
        ),
      );
      sockets.add(
        SocketPort(
          id: xpDiamond,
          ownerCardId: parallelId,
          center: Vec2(width, cy),
          shape: .diamond,
          color: color,
          side: .east,
          sourceKey: portKey,
        ),
      );
      positions[xpDiamond] = Vec2(width, cy);
      positions[xpIn] = Vec2(pillRect.left, cy);
    }
  }

  double _snapNearestFreeY(
    double targetY,
    List<(double top, double bottom)> occupied,
    double maxHeight,
  ) {
    const minAllowed = 22.0;
    final maxAllowed = math.max(minAllowed, maxHeight - 20.0);
    var candidate = targetY.clamp(minAllowed, maxAllowed);
    for (final (top, bottom) in occupied) {
      if (candidate >= top && candidate <= bottom) {
        final above = top - 8;
        final below = bottom + 8;
        final canAbove = above >= minAllowed;
        final canBelow = below <= maxAllowed;
        if (canAbove &&
            (!canBelow || (targetY - above).abs() <= (below - targetY).abs())) {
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
    required List<SocketPort> allSockets,
    required Map<String, double> barrierLeftXByExitIn,
    required Map<String, (double, double)> barrierRangeByExitIn,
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

      if (barrierLeftXByExitIn[edge.toSocketId] case final barX?) {
        final (barTop, barBot) = barrierRangeByExitIn[edge.toSocketId]!;
        toPos = Vec2(barX, fromPos.y.clamp(barTop, barBot));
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
          fromRank: edge.fromSocketId.startsWith('epOut:') ? -1 : 0,
          toRank: edge.toSocketId.startsWith('xpIn:') ? 1 : 0,
          color: edge.color,
          strokeStyle: edge.strokeStyle,
          labelText: edge.label,
          sourceKey: edge.sourceKey,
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
      obstacles: obstacles,
    );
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

      final fromChild = graph.directChildContaining(
        containerId,
        edge.fromCardId,
      );
      final toChild = graph.directChildContaining(containerId, edge.toCardId);

      final fromRank = fromChild != null
          ? (ranked.rankOf[fromChild] ?? 0)
          : (edge.fromSocketId.startsWith('epOut:') ||
                    edge.fromSocketId.startsWith('epb:') ||
                    edge.fromSocketId.startsWith('histH')
                ? -1
                : 0);
      final toRank = toChild != null
          ? (ranked.rankOf[toChild] ?? 0)
          : (edge.toSocketId.startsWith('xpIn:') ? rankCount : 0);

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
          isDownwardLocal: edge.isDownwardLocal,
          isUpwardLocal: edge.isUpwardLocal,
          labelText: edge.label,
          sourceKey: edge.sourceKey,
        ),
      );
    }
    return requests;
  }

  _CardSections _placeCardSections({
    required DiagramGraph graph,
    required String cardId,
    required double width,
    required List<_LifecycleSpec> lifecycleSpecs,
    required List<HandlerSpec> handlers,
    required double middleHeight,
    required double minBodyHeight,
    double downwardLocalX = 44.0,
  }) {
    final ownerPath = graph.qualifiedPathOf(cardId);
    final (
      lifecycleRect,
      lifecycleRows,
      afterLifecycleY,
    ) = _layoutLifecycleSection(
      ownerPath,
      width,
      metrics.headerHeight,
      lifecycleSpecs,
    );
    final middleTop = afterLifecycleY;
    final afterMiddleY = middleTop + middleHeight;
    final (
      handlerRect,
      handlerRows,
      handlerSockets,
      afterHandlersY,
    ) = _layoutHandlerSection(
      cardId,
      width,
      afterMiddleY,
      handlers,
      downwardLocalX: downwardLocalX,
    );

    final totalHeight = metrics.snap8Up(
      math.max(afterHandlersY, metrics.headerHeight + minBodyHeight),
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
    String ownerPath,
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
          sourceKey: SourceKeys.lifecycle(ownerPath, spec.prefix),
        ),
      );
      cursorY += metrics.lifecycleRowHeight;
    }
    cursorY += metrics.lifecyclePaddingV;
    final sectionH = metrics.snap8Up(cursorY - startY);
    final endY = startY + sectionH;
    return (
      Rect2D(left: 0, top: startY, width: width, height: sectionH),
      rows,
      endY,
    );
  }

  (Rect2D?, List<HandlerRow>, List<SocketPort>, double) _layoutHandlerSection(
    String cardId,
    double width,
    double startY,
    List<HandlerSpec> handlers, {
    double downwardLocalX = 44.0,
  }) {
    if (handlers.isEmpty) return (null, const [], const [], startY);
    var hasDownwardLocal = false;
    for (final h in handlers) {
      if (h.isDownwardLocal) {
        hasDownwardLocal = true;
        break;
      }
    }
    final internalLeftX = hasDownwardLocal ? downwardLocalX : 10.0;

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
          isDownwardLocal: h.isDownwardLocal,
          downwardLocalX: downwardLocalX,
          internalLeftX: internalLeftX,
          isAfter: h.isAfter,
          edgeKind: h.kind,
          socketId: h.socketId,
          color: h.color,
          rect: rowRect,
          sourceKey: h.sourceKey,
        ),
      );
      if (!h.isInternal && h.socketId != null) {
        sockets.add(
          _buildHandlerSocket(
            cardId,
            width,
            rowRect.centerY,
            h,
            downwardLocalX: downwardLocalX,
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

  SocketPort _buildHandlerSocket(
    String cardId,
    double cardWidth,
    double centerY,
    HandlerSpec h, {
    double downwardLocalX = 44.0,
  }) {
    if (h.isDownwardLocal) {
      return SocketPort(
        id: h.socketId!,
        ownerCardId: cardId,
        center: Vec2(downwardLocalX, centerY),
        shape: .hollowRing,
        color: h.color,
        side: .west,
        sourceKey: h.sourceKey,
      );
    }
    final isLocal = h.kind == .local;
    return SocketPort(
      id: h.socketId!,
      ownerCardId: cardId,
      center: Vec2(isLocal ? cardWidth - 2 : cardWidth, centerY),
      shape: isLocal ? .hollowRing : .dot,
      color: h.color,
      side: .east,
      sourceKey: h.sourceKey,
    );
  }

  double _lifecycleSectionHeight(List<_LifecycleSpec> specs) {
    if (specs.isEmpty) return 0;
    return metrics.snap8Up(
      metrics.lifecyclePaddingV * 2 + specs.length * metrics.lifecycleRowHeight,
    );
  }

  Map<int, double> _handlerRowOffsetsRelativeToStrip(
    List<HandlerSpec> handlers,
  ) {
    final map = <int, double>{};
    var cursorY = metrics.handlerPaddingV;
    for (var i = 0; i < handlers.length; i++) {
      if (handlers[i].isDownwardLocal) {
        map[i] = cursorY + metrics.handlerRowHeight / 2;
      }
      cursorY += metrics.handlerRowHeight;
    }
    return map;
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
    required NodeKind kind,
    bool isCollapsed = false,
    int collapsedCount = 0,
  }) {
    final hasIcon = kind != .composite || isCollapsed;
    var width =
        metrics.textPaddingH * 2 +
        metrics.estimateTextWidth(title, fontSize: 13) +
        (hasIcon ? 22 : 6);
    if (collapsedCount > 0) {
      width += metrics.estimateTextWidth('$collapsedCount', fontSize: 10) + 22;
    }
    return width;
  }

  double _measureLifecycleWidth(List<_LifecycleSpec> specs) {
    var maxW = 0.0;
    for (final spec in specs) {
      final line = '${spec.prefix}  ${spec.text}';
      final w =
          metrics.textPaddingH * 2 +
          22 +
          metrics.estimateTextWidth(line, fontSize: 11);
      if (w > maxW) maxW = w;
    }
    return maxW;
  }

  double _measureHandlersWidth(
    List<HandlerSpec> handlers, {
    double downwardLocalX = 44.0,
  }) {
    final hasDownward = _hasDownwardLocalHandler(handlers);
    var maxW = 0.0;
    for (final h in handlers) {
      final w = _measureSingleHandlerWidth(
        h,
        hasDownward: hasDownward,
        downwardLocalX: downwardLocalX,
      );
      if (w > maxW) maxW = w;
    }
    return maxW;
  }

  bool _hasDownwardLocalHandler(List<HandlerSpec> handlers) {
    for (final h in handlers) {
      if (h.isDownwardLocal) return true;
    }
    return false;
  }

  double _measureSingleHandlerWidth(
    HandlerSpec h, {
    required bool hasDownward,
    required double downwardLocalX,
  }) {
    final parts = [
      if (h.isInternal) 'internal',
      h.trigger,
      if (h.guard != null) '[${h.guard}]',
      if (h.action != null) '/ ${h.action}',
    ];
    final usesIndentedLane = h.isDownwardLocal || (h.isInternal && hasDownward);
    final leftInset = usesIndentedLane ? downwardLocalX + 18 : 30.0;
    final extra = leftInset + (h.isAfter ? 16 : 0);
    return metrics.textPaddingH * 2 +
        extra +
        metrics.estimateTextWidth(parts.join(' '), fontSize: 11);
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
    final ownerPath = graph.qualifiedPathOf(id);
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
          color: ScenePalette.wireColor(
            isBorderChain: true,
            semanticHint: port,
          ),
          label: port,
          side: .west,
          sourceKey: SourceKeys.entryPoint(ownerPath, port),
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
          color: ScenePalette.wireColor(
            isBorderChain: true,
            semanticHint: port,
          ),
          label: port,
          side: .east,
          sourceKey: SourceKeys.exitPoint(ownerPath, port),
        ),
      );
      y += metrics.portSpacing;
    }
    return result;
  }

  double _computeEntryAlleyReach(
    DiagramGraph graph,
    String containerId,
    Map<String, BorderSpec> entryPorts,
    List<EntryBranchSpec> entrySubSpecs,
  ) {
    if (entryPorts.isEmpty) return 0;
    final subsByPort = <String, List<EntryBranchSpec>>{};
    for (final sub in entrySubSpecs) {
      (subsByPort[sub.portName] ??= []).add(sub);
    }
    var maxPortReach = 0.0;
    for (final port in entryPorts.keys) {
      final sid = SocketIds.entryPoint(containerId, port);
      final detail = graph.entryPillDetails[sid];
      var reach = metrics.measureBorderPillWidth(port, detail);
      final subs = subsByPort[port];
      if (subs != null && subs.isNotEmpty) {
        var maxSubW = 58.0;
        for (final s in subs) {
          final sw = metrics.estimateTextWidth(s.text, fontSize: 10.2) + 22;
          if (sw > maxSubW) maxSubW = sw;
        }
        reach += maxSubW;
      }
      if (reach > maxPortReach) maxPortReach = reach;
    }
    return maxPortReach;
  }

  double _computeHistoryDetailReach(DiagramGraph graph, String containerId) {
    var reach = 0.0;
    for (final id in [
      SocketIds.inputHistoryShallow(containerId),
      SocketIds.inputHistoryDeep(containerId),
    ]) {
      if (graph.historyDetails[id] case final detail?) {
        final w =
            10.0 +
            math.max(
              56.0,
              metrics.estimateTextWidth(detail, fontSize: 9.8) + 18,
            );
        if (w > reach) reach = w;
      }
    }
    return reach;
  }

  double _computeLeftPadding({
    required DiagramGraph graph,
    required String containerId,
    required Map<String, BorderSpec> entryPorts,
    required List<EntryBranchSpec> entrySubSpecs,
    required bool hasStartMarker,
    required bool hasLeftHistory,
    required bool hasDownwardLocal,
    double? padHOverride,
  }) {
    var needed = padHOverride ?? metrics.containerPadH;
    if (hasStartMarker) needed = math.max(needed, 48);
    if (hasLeftHistory) {
      needed = math.max(needed, 64);
      final histReach = _computeHistoryDetailReach(graph, containerId);
      if (histReach > 0) needed = math.max(needed, histReach + 36);
    }
    if (hasDownwardLocal) needed = math.max(needed, 64);

    if (entryPorts.isNotEmpty) {
      final maxPortReach = _computeEntryAlleyReach(
        graph,
        containerId,
        entryPorts,
        entrySubSpecs,
      );
      final extraMargin = hasDownwardLocal ? 72.0 : 48.0;
      final alley = math.max(
        metrics.entryAlleyMinWidth + entryPorts.length * 12,
        maxPortReach + extraMargin,
      );
      needed = math.max(needed, alley);
    }

    return metrics.snap16Up(needed);
  }

  double _computeRightPadding({
    required Map<String, BorderSpec> exitPorts,
    required bool hasUpwardLocal,
    double? padHOverride,
  }) {
    var needed = padHOverride ?? metrics.containerPadH;
    if (hasUpwardLocal) needed = math.max(needed, 48);
    if (exitPorts.isNotEmpty) {
      var maxPillW = 0.0;
      for (final port in exitPorts.keys) {
        final w = metrics.measureBorderPillWidth(port, null);
        if (w > maxPillW) maxPillW = w;
      }
      needed = math.max(
        needed,
        math.max(metrics.exitPortMargin, maxPillW + 44),
      );
    }
    return metrics.snap16Up(needed);
  }

  double _parallelEntryAlleyWidth(
    DiagramGraph graph,
    String parallelId,
    Map<String, BorderSpec> entryPoints,
  ) {
    var maxW = 0.0;
    for (final port in entryPoints.keys) {
      final sid = SocketIds.entryPoint(parallelId, port);
      final w = metrics.measureBorderPillWidth(
        port,
        graph.entryPillDetails[sid],
      );
      if (w > maxW) maxW = w;
    }
    return metrics.snap16Up(math.max(metrics.entryAlleyMinWidth, maxW + 48));
  }

  double _parallelExitAlleyWidth(Map<String, BorderSpec> exitPoints) {
    var maxW = 0.0;
    for (final port in exitPoints.keys) {
      final w = metrics.measureBorderPillWidth(port, null);
      if (w > maxW) maxW = w;
    }
    return metrics.snap16Up(math.max(metrics.exitPortMargin, maxW + 56));
  }

  double _entryAlleyRequiredHeight(
    Map<String, BorderSpec> entryPorts,
    List<EntryBranchSpec> entrySubSpecs, {
    required bool hasLeftHistory,
  }) {
    var total = hasLeftHistory ? 56.0 : 0.0;
    if (entryPorts.isEmpty) return total;
    final countsByPort = <String, int>{};
    for (final sub in entrySubSpecs) {
      countsByPort[sub.portName] = (countsByPort[sub.portName] ?? 0) + 1;
    }
    total += 16.0;
    for (final port in entryPorts.keys) {
      final subCount = countsByPort[port] ?? 0;
      if (subCount > 0) {
        total += subCount * (metrics.entrySubRowHeight + 6.0) + 22.0;
      } else {
        total += metrics.borderPillHeight + 14.0;
      }
    }
    return total;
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
      final fromChild = graph.directChildContaining(
        containerId,
        edge.fromCardId,
      );
      final toChild = graph.directChildContaining(containerId, edge.toCardId);
      if (fromChild == null || toChild == null) continue;
      final fromRank = ranked.rankOf[fromChild];
      final toRank = ranked.rankOf[toChild];
      if (fromRank == null || toRank == null || toRank != fromRank + 1) {
        continue;
      }
      final (labelWidth, _) = metrics.measureWireLabel(text);
      final neededExtra = math.max(0.0, labelWidth + 76 - metrics.rankGap);
      if (neededExtra > extras[toRank]) {
        extras[toRank] = metrics.snap16Up(neededExtra);
      }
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
    List<String> regionIds, {
    required LayoutDirection direction,
  }) => {
    for (final regionId in regionIds)
      regionId: _layoutGroup(
        graph: graph,
        containerId: regionId,
        childIds: graph.childrenByContainer[regionId] ?? const [],
        initialId: graph.nodesById[regionId]!.initial,
        entryPorts: const {},
        exitPorts: const {},
        direction: direction,
        isParallelRegion: true,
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

      final bandHeight = metrics.snap8Up(
        metrics.regionHeaderHeight + sub.height,
      );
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
          sourceKey: SourceKeys.state(graph.qualifiedPathOf(regionId)),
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
      if (edge.isStartMarker ||
          edge.isEntrySubStub ||
          edge.isDownwardLocal ||
          edge.isUpwardLocal) {
        continue;
      }
      final fromChild = graph.directChildContaining(
        containerId,
        edge.fromCardId,
      );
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
    required List<BorderPortPill> borderPills,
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
      cards.addAll([
        for (final c in sub.cards) c.translate(origin.x, origin.y),
      ]);
      sockets.addAll([
        for (final s in sub.sockets) s.translate(origin.x, origin.y),
      ]);
      wires.addAll([
        for (final w in sub.wires) w.translate(origin.x, origin.y),
      ]);
    }
    wires.addAll(routedWires);
    return _SubLayout(
      width: width,
      height: height,
      inputY: height / 2,
      cards: cards,
      sockets: sockets,
      wires: wires,
      borderPills: borderPills,
      entrySubRows: entrySubRows,
    );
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

  double _columnHeight(List<String> col, Map<String, _SubLayout> childLayouts) {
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

  double? _entryPortTargetBarycenter(
    String pillOutId,
    List<EntryBranchSpec> subs,
    List<GraphEdge> scopeEdges,
    Map<String, Vec2> positions,
  ) {
    if (subs.isEmpty) {
      return _averageTargetY(pillOutId, scopeEdges, positions);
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
    String innerSocketId,
    String outerSocketId,
    List<GraphEdge> edges,
    String portName,
  ) {
    for (final edge in edges) {
      if (edge.fromSocketId == innerSocketId ||
          edge.toSocketId == innerSocketId ||
          edge.fromSocketId == outerSocketId ||
          edge.toSocketId == outerSocketId) {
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
    final dx =
        socket.ownerCardId == containerId &&
            socket.side == .east &&
            socket.id.startsWith('xp:')
        ? rightDelta
        : 0.0;
    return socket.translate(dx, dy);
  }

  BorderPortPill _shiftContainerPill(
    BorderPortPill pill,
    double rightDelta,
    double dy,
  ) => pill.translate(pill.side == .east ? rightDelta : 0.0, dy);

  WireNoodle _shiftContainerWire(
    WireNoodle wire,
    String containerId,
    double rightDelta,
    double dy,
  ) {
    if (rightDelta <= 0.1 ||
        !wire.toSocketId.startsWith('xpIn:$containerId:')) {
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
      hasArrowhead: shifted.hasArrowhead,
      tipPullback: shifted.tipPullback,
      label: shifted.label,
      sourceKey: shifted.sourceKey,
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
}

final class _TbRowPlacement {
  final Map<String, Vec2> origins;
  final List<double> rowTops;
  final List<double> rowBottoms;
  final List<double> channelTops;
  final List<double> channelBottoms;

  const _TbRowPlacement({
    required this.origins,
    required this.rowTops,
    required this.rowBottoms,
    required this.channelTops,
    required this.channelBottoms,
  });
}

final class _SubLayout {
  final double width;
  final double height;
  final double inputY;
  final List<CardBox> cards;
  final List<SocketPort> sockets;
  final List<WireNoodle> wires;
  final List<BorderPortPill> borderPills;
  final List<EntrySubRow> entrySubRows;

  const _SubLayout({
    required this.width,
    required this.height,
    required this.inputY,
    required this.cards,
    required this.sockets,
    required this.wires,
    this.borderPills = const [],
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
  final List<BorderPortPill> borderPills;
  final List<EntrySubRow> entrySubRows;
  final Map<String, Vec2> positions;

  const _GroupSockets({
    required this.ownSockets,
    required this.borderPills,
    required this.entrySubRows,
    required this.positions,
  });
}

final class _PortPlacement {
  final String port;
  final String socketId;
  final String pillOutId;
  final String? detailText;
  final double desiredY;
  final String color;
  final int declIndex;
  final List<EntryBranchSpec> subs;

  const _PortPlacement({
    required this.port,
    required this.socketId,
    required this.pillOutId,
    required this.detailText,
    required this.desiredY,
    required this.color,
    required this.declIndex,
    required this.subs,
  });
}

final class _ParallelBorders {
  final List<SocketPort> sockets;
  final List<BorderPortPill> pills;
  final Map<String, Vec2> positions;
  final Map<String, double> barrierLeftXByExitIn;
  final Map<String, (double, double)> barrierRangeByExitIn;

  const _ParallelBorders({
    required this.sockets,
    required this.pills,
    required this.positions,
    required this.barrierLeftXByExitIn,
    required this.barrierRangeByExitIn,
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
