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
  ///
  /// Pass [collapsedIds] to collapse additional composite or parallel states
  /// interactively without modifying the source document.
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

    final portAreaHeight = _collapsedPortBandHeight(node);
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
      hasBodySpacer: lifecycleSpecs.isEmpty && handlers.isEmpty && portAreaHeight == 0,
    );

    final sockets = <SocketPort>[
      SocketPort(
        id: SocketIds.input(id),
        ownerCardId: id,
        center: Vec2(0, metrics.headerHeight / 2),
        shape: .dot,
        color: ScenePalette.wireStandard,
        side: .west,
      ),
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
      inputY: metrics.headerHeight / 2,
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

    // Re-stretch right-border exit sockets if header/handlers widened the card.
    final rightDelta = width - inner.width;
    final sections = _placeCardSections(
      cardId: id,
      width: width,
      lifecycleSpecs: lifecycleSpecs,
      handlers: handlers,
      middleHeight: inner.height,
      hasBodySpacer: false,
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
    );

    final sockets = <SocketPort>[
      SocketPort(
        id: SocketIds.input(id),
        ownerCardId: id,
        center: Vec2(0, metrics.headerHeight / 2),
        shape: .dot,
        color: ScenePalette.wireStandard,
        side: .west,
      ),
      ...sections.handlerSockets,
      ...innerSockets,
    ];

    return _SubLayout(
      width: width,
      height: sections.totalHeight,
      inputY: metrics.headerHeight / 2,
      cards: [card, ...innerCards],
      sockets: sockets,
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
        ? metrics.borderPortMargin + 14
        : metrics.regionPadH;
    final rightPortPad = node.exitPoints.isNotEmpty
        ? metrics.borderPortMargin + 16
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
      obstacles: stacked.obstacles,
      innerWidth: innerWidth,
      leftGutterX: leftPortPad * 0.52,
      rightGutterX: innerWidth - rightPortPad * 0.52,
      contentHeight: stacked.totalHeight,
    );

    final sections = _placeCardSections(
      cardId: id,
      width: innerWidth,
      lifecycleSpecs: lifecycleSpecs,
      handlers: handlers,
      middleHeight: stacked.totalHeight,
      hasBodySpacer: false,
    );

    final middleTop = sections.middleTop;
    final shiftedCards = [
      for (final card in stacked.cards) card.translate(0, middleTop),
    ];
    final shiftedSockets = [
      for (final s in [...stacked.sockets, ...borderSockets])
        s.translate(0, middleTop),
    ];
    final shiftedWires = [
      for (final w in [...stacked.wires, ...routedCrossWires])
        w.translate(0, middleTop),
    ];
    final shiftedBands = [
      for (final band in stacked.bands) band.translate(0, middleTop),
    ];
    final shiftedDividers = [for (final y in stacked.dividers) y + middleTop];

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
      dashedDividers: shiftedDividers,
      regionBands: shiftedBands,
    );

    return _SubLayout(
      width: innerWidth,
      height: sections.totalHeight,
      inputY: metrics.headerHeight / 2,
      cards: [card, ...shiftedCards],
      sockets: [
        SocketPort(
          id: SocketIds.input(id),
          ownerCardId: id,
          center: Vec2(0, metrics.headerHeight / 2),
          shape: .dot,
          color: ScenePalette.wireStandard,
          side: .west,
        ),
        ...sections.handlerSockets,
        ...shiftedSockets,
      ],
      wires: shiftedWires,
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
    final ranked = computeRankLayout(
      nodeIds: childIds,
      edges: siblingEdges,
      initialId: initialId != null && childLayouts.containsKey(initialId)
          ? initialId
          : null,
      entryPortOrder: entryPortOrder,
    );

    final hasStartMarker =
        initialId != null ||
        shallowHistoryTarget != null ||
        deepHistoryTarget != null;
    final leftPad = _computeLeftPadding(
      hasEntryPorts: entryPorts.isNotEmpty,
      hasStartMarker: hasStartMarker,
      padHOverride: padHOverride,
    );
    final rightPad = _computeRightPadding(
      hasExitPorts: exitPorts.isNotEmpty,
      padHOverride: padHOverride,
    );
    final basePadV = padVOverride ?? metrics.containerPadV;

    final colWidths = [
      for (final col in ranked.columns) _maxColumnWidth(col, childLayouts),
    ];
    final colHeights = [
      for (final col in ranked.columns) _columnHeight(col, childLayouts),
    ];
    final maxColHeight = _maxDouble(colHeights);

    final labelGutterExtras = _computeLabelGutterExtras(
      graph: graph,
      containerId: containerId,
      scopeEdges: scopeEdges,
      ranked: ranked,
    );

    final baseChildOrigins = _placeColumns(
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
    final baseContentWidth = _totalColumnsWidth(
      colWidths: colWidths,
      leftPad: leftPad,
      rightPad: rightPad,
      gutterExtras: labelGutterExtras,
    );

    final baseSockets = _collectGroupSockets(
      graph: graph,
      containerId: containerId,
      childLayouts: childLayouts,
      childOrigins: baseChildOrigins,
      containerWidth: baseContentWidth,
      contentHeight: basePadV * 2 + maxColHeight,
      initialId: initialId,
      shallowHistoryTarget: shallowHistoryTarget,
      deepHistoryTarget: deepHistoryTarget,
      entryPorts: entryPorts,
      exitPorts: exitPorts,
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
            left: baseChildOrigins[childId]!.x,
            top: baseChildOrigins[childId]!.y,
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
    final finalChildOrigins = _placeColumns(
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
      childOrigins: finalChildOrigins,
      containerWidth: finalWidth,
      contentHeight: finalHeight,
      initialId: initialId,
      shallowHistoryTarget: shallowHistoryTarget,
      deepHistoryTarget: deepHistoryTarget,
      entryPorts: entryPorts,
      exitPorts: exitPorts,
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

    final routedWires = router.emit(
      plan: plan,
      requests: finalRequests,
      gutterCenterX: finalGutterX,
      contentTop: finalStartY,
      contentBottom: finalStartY + maxColHeight,
    );

    return _assembleGroupSubLayout(
      childIds: childIds,
      childLayouts: childLayouts,
      childOrigins: finalChildOrigins,
      ownSockets: finalSockets.ownSockets,
      routedWires: routedWires,
      width: finalWidth,
      height: finalHeight,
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
      if (c > 0) {
        cursorX += metrics.rankGap + gutterExtras[c];
      }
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

    // Place initial, shallow history, and deep history start markers.
    _addStartMarker(
      socketId: SocketIds.initial(containerId),
      ownerCardId: containerId,
      targetId: initialId,
      shape: .initialDot,
      color: ScenePalette.wireInitial,
      verticalOffset: 0,
      positions: positions,
      ownSockets: ownSockets,
    );
    _addStartMarker(
      socketId: SocketIds.shallowHistory(containerId),
      ownerCardId: containerId,
      targetId: shallowHistoryTarget,
      shape: .historyShallow,
      color: ScenePalette.historyAccent,
      verticalOffset: -20,
      positions: positions,
      ownSockets: ownSockets,
    );
    _addStartMarker(
      socketId: SocketIds.deepHistory(containerId),
      ownerCardId: containerId,
      targetId: deepHistoryTarget,
      shape: .historyDeep,
      color: ScenePalette.historyAccent,
      verticalOffset: deepHistoryTarget == shallowHistoryTarget ? 22 : -22,
      positions: positions,
      ownSockets: ownSockets,
    );

    _placeBorderEdgePorts(
      containerId: containerId,
      ports: entryPorts,
      isEntry: true,
      borderX: 0,
      contentHeight: contentHeight,
      scopeEdges: scopeEdges,
      positions: positions,
      ownSockets: ownSockets,
    );
    _placeBorderEdgePorts(
      containerId: containerId,
      ports: exitPorts,
      isEntry: false,
      borderX: containerWidth,
      contentHeight: contentHeight,
      scopeEdges: scopeEdges,
      positions: positions,
      ownSockets: ownSockets,
    );

    return _GroupSockets(ownSockets: ownSockets, positions: positions);
  }

  void _placeBorderEdgePorts({
    required String containerId,
    required Map<String, BorderSpec> ports,
    required bool isEntry,
    required double borderX,
    required double contentHeight,
    required List<GraphEdge> scopeEdges,
    required Map<String, Vec2> positions,
    required List<SocketPort> ownSockets,
  }) {
    if (ports.isEmpty) return;
    final desired = <(String port, double y, String color)>[];
    var fallbackY = metrics.containerPadV + 16;
    for (final port in ports.keys) {
      final socketId = isEntry
          ? SocketIds.entryPoint(containerId, port)
          : SocketIds.exitPoint(containerId, port);
      final avgY = isEntry
          ? _averageTargetY(socketId, scopeEdges, positions)
          : _averageSourceY(socketId, scopeEdges, positions);
      final color = _borderPortColor(socketId, scopeEdges, port);
      desired.add((port, avgY ?? fallbackY, color));
      fallbackY += metrics.portSpacing;
    }
    final spacedYs = _spreadPortYs(
      [for (final item in desired) item.$2],
      minY: 18,
      maxY: math.max(18, contentHeight - 18),
    );
    for (var i = 0; i < desired.length; i++) {
      final (port, _, color) = desired[i];
      final socket = SocketPort(
        id: isEntry
            ? SocketIds.entryPoint(containerId, port)
            : SocketIds.exitPoint(containerId, port),
        ownerCardId: containerId,
        center: Vec2(borderX, spacedYs[i]),
        shape: .diamond,
        color: color,
        label: port,
        side: isEntry ? .west : .east,
      );
      ownSockets.add(socket);
      positions[socket.id] = socket.center;
    }
  }

  void _addStartMarker({
    required String socketId,
    required String ownerCardId,
    required String? targetId,
    required SocketShape shape,
    required String color,
    required double verticalOffset,
    required Map<String, Vec2> positions,
    required List<SocketPort> ownSockets,
  }) {
    if (targetId == null) return;
    final targetPos = positions[SocketIds.input(targetId)];
    if (targetPos == null) return;
    final markerPos = Vec2(
      math.max(14.0, targetPos.x - 28),
      targetPos.y + verticalOffset,
    );
    final socket = SocketPort(
      id: socketId,
      ownerCardId: ownerCardId,
      center: markerPos,
      shape: shape,
      color: color,
      side: .east,
    );
    ownSockets.add(socket);
    positions[socketId] = markerPos;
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
          : (edge.fromSocketId.startsWith('ep:') ? -1 : 0);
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
          isDashed: edge.isDashed,
          isBackEdge: isBack,
          isStartMarker: edge.isStartMarker,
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
    _placeBorderEdgePorts(
      containerId: parallelId,
      ports: node.entryPoints,
      isEntry: true,
      borderX: 0,
      contentHeight: contentHeight,
      scopeEdges: edges,
      positions: {...socketPos},
      ownSockets: result,
    );

    final occupiedEast = <(double top, double bottom)>[];
    for (final port in node.exitPoints.keys) {
      result.add(
        _placeParallelExitSocket(
          graph: graph,
          parallelId: parallelId,
          port: port,
          width: width,
          contentHeight: contentHeight,
          edges: edges,
          socketPos: socketPos,
          occupiedEast: occupiedEast,
        ),
      );
    }
    return result;
  }

  SocketPort _placeParallelExitSocket({
    required DiagramGraph graph,
    required String parallelId,
    required String port,
    required double width,
    required double contentHeight,
    required List<GraphEdge> edges,
    required Map<String, Vec2> socketPos,
    required List<(double top, double bottom)> occupiedEast,
  }) {
    final sid = SocketIds.exitPoint(parallelId, port);
    final isBarrier = graph.barrierExitSockets.contains(sid);
    final color = _borderPortColor(sid, edges, port);
    final incomingYs = _incomingSocketYs(sid, edges, socketPos);

    if (isBarrier && incomingYs.length >= 2) {
      incomingYs.sort();
      final barHeight = math.max(30.0, (incomingYs.last - incomingYs.first) + 18);
      final centerY = (incomingYs.first + incomingYs.last) / 2;
      occupiedEast.add((centerY - barHeight / 2 - 12, centerY + barHeight / 2 + 12));
      return SocketPort(
        id: sid,
        ownerCardId: parallelId,
        center: Vec2(width, centerY),
        shape: .barrierPillBar,
        barHeight: barHeight,
        color: color,
        label: port,
        side: .east,
      );
    }

    final avgY = incomingYs.isEmpty
        ? contentHeight - 28
        : _mean(incomingYs);
    final y = _avoidOccupiedRange(avgY, occupiedEast, contentHeight);
    occupiedEast.add((y - 14, y + 14));
    return SocketPort(
      id: sid,
      ownerCardId: parallelId,
      center: Vec2(width, y),
      shape: .diamond,
      color: color,
      label: port,
      side: .east,
    );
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
          labelX: hasEntryPoints ? leftPortPad : 12,
        ),
      );

      final dy = cursorY + metrics.regionHeaderHeight;
      _appendTranslatedRegion(
        graph: graph,
        regionId: regionId,
        sub: sub,
        dx: leftPortPad,
        dy: dy,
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
      if (edge.isStartMarker) continue;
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

  List<WireNoodle> _routeParallelWires({
    required List<GraphEdge> edges,
    required Map<String, Vec2> socketPos,
    required List<SocketPort> borderSockets,
    required List<RouteObstacle> obstacles,
    required double innerWidth,
    required double leftGutterX,
    required double rightGutterX,
    required double contentHeight,
  }) {
    final socketById = <String, SocketPort>{
      for (final s in borderSockets) s.id: s,
    };
    final requests = <RouteRequest>[];
    for (final edge in edges) {
      final fromPos = socketPos[edge.fromSocketId];
      var toPos = socketPos[edge.toSocketId];
      if (fromPos == null || toPos == null) continue;

      // Fan incoming barrier wires cleanly along the tall barrier pill bar.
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
          isDashed: edge.isDashed,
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
    );
  }

  _CardSections _placeCardSections({
    required String cardId,
    required double width,
    required List<_LifecycleSpec> lifecycleSpecs,
    required List<HandlerSpec> handlers,
    required double middleHeight,
    required bool hasBodySpacer,
  }) {
    var cursorY = metrics.headerHeight;

    Rect2D? lifecycleRect;
    final lifecycleRows = <LifecycleRow>[];
    if (lifecycleSpecs.isNotEmpty) {
      final stripTop = cursorY;
      cursorY += metrics.lifecyclePaddingV;
      for (final spec in lifecycleSpecs) {
        lifecycleRows.add(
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
      lifecycleRect = Rect2D(
        left: 0,
        top: stripTop,
        width: width,
        height: cursorY - stripTop,
      );
    }

    final middleTop = cursorY;
    cursorY += middleHeight;
    if (hasBodySpacer) cursorY += metrics.minLeafBodyHeight;

    Rect2D? handlerRect;
    final handlerRows = <HandlerRow>[];
    final handlerSockets = <SocketPort>[];
    if (handlers.isNotEmpty) {
      final stripTop = cursorY;
      cursorY += metrics.handlerPaddingV;
      for (final h in handlers) {
        final rowRect = Rect2D(
          left: 0,
          top: cursorY,
          width: width,
          height: metrics.handlerRowHeight,
        );
        handlerRows.add(
          HandlerRow(
            trigger: h.trigger,
            guard: h.guard,
            action: h.action,
            isInternal: h.isInternal,
            socketId: h.socketId,
            rect: rowRect,
          ),
        );
        if (!h.isInternal && h.socketId != null) {
          handlerSockets.add(
            SocketPort(
              id: h.socketId!,
              ownerCardId: cardId,
              center: Vec2(width, rowRect.centerY),
              shape: h.kind == .local ? .hollowRing : .dot,
              color: h.color,
              side: .east,
            ),
          );
        }
        cursorY += metrics.handlerRowHeight;
      }
      cursorY += metrics.handlerPaddingV;
      handlerRect = Rect2D(
        left: 0,
        top: stripTop,
        width: width,
        height: cursorY - stripTop,
      );
    }

    return _CardSections(
      middleTop: middleTop,
      totalHeight: cursorY,
      lifecycleRect: lifecycleRect,
      lifecycleRows: lifecycleRows,
      handlerRect: handlerRect,
      handlerRows: handlerRows,
      handlerSockets: handlerSockets,
    );
  }

  List<_LifecycleSpec> _buildLifecycleSpecs(StateNode node) => [
    if (node.entry case final entry?)
      _LifecycleSpec(.entry, 'entry', '/ $entry'),
    if (node.doActivity case final act?)
      _LifecycleSpec(.doActivity, 'do', '/ $act'),
    if (node.exit case final exit?)
      _LifecycleSpec(.exit, 'exit', '/ $exit'),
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
        (hasChevron ? 18 : 6);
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
          18 +
          metrics.estimateTextWidth(line, fontSize: 11);
      if (w > maxW) maxW = w;
    }
    return maxW;
  }

  double _measureHandlersWidth(List<HandlerSpec> handlers) {
    var maxW = 0.0;
    for (final h in handlers) {
      final parts = [
        if (h.isInternal) 'internally:',
        h.trigger,
        if (h.guard != null) '[${h.guard}]',
        if (h.action != null) '/ ${h.action}',
      ];
      final w =
          metrics.textPaddingH * 2 +
          16 +
          metrics.estimateTextWidth(parts.join('  '), fontSize: 11);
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
    required bool hasEntryPorts,
    required bool hasStartMarker,
    double? padHOverride,
  }) {
    if (hasEntryPorts) return metrics.borderPortMargin + 18;
    if (hasStartMarker) return math.max(padHOverride ?? metrics.containerPadH, 42);
    return padHOverride ?? metrics.containerPadH;
  }

  double _computeRightPadding({
    required bool hasExitPorts,
    double? padHOverride,
  }) {
    if (hasExitPorts) return metrics.borderPortMargin + 16;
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
      if (neededExtra > extras[toRank]) {
        extras[toRank] = neededExtra;
      }
    }
    return extras;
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
      if (ys[i] < ys[i - 1] + step) {
        ys[i] = ys[i - 1] + step;
      }
    }
    if (ys.isNotEmpty && ys.last > maxY) {
      final overflow = ys.last - maxY;
      for (var i = 0; i < ys.length; i++) {
        ys[i] = math.max(minY, ys[i] - overflow);
      }
    }
    return ys;
  }

  double _avoidOccupiedRange(
    double y,
    List<(double top, double bottom)> occupied,
    double maxHeight,
  ) {
    var candidate = y;
    for (final (top, bottom) in occupied) {
      if (candidate >= top && candidate <= bottom) {
        candidate = bottom + 14;
      }
    }
    return candidate.clamp(22.0, math.max(22.0, maxHeight - 18.0));
  }

  SocketPort _shiftContainerSocket(
    SocketPort socket,
    String containerId,
    double rightDelta,
    double dy,
  ) {
    final dx = socket.ownerCardId == containerId && socket.side == .east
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
    if (rightDelta <= 0.1 ||
        !wire.toSocketId.startsWith('xp:$containerId:')) {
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
      isDashed: shifted.isDashed,
      label: shifted.label,
      segments: [
        for (var i = 0; i < shifted.segments.length - 1; i++)
          shifted.segments[i],
        extended,
      ],
    );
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

  const _SubLayout({
    required this.width,
    required this.height,
    required this.inputY,
    required this.cards,
    required this.sockets,
    required this.wires,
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
  final Map<String, Vec2> positions;

  const _GroupSockets({required this.ownSockets, required this.positions});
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
