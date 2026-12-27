import 'dart:math' as math;

import '../layout/metrics.dart';
import '../scene/geometry.dart';
import '../scene/scene.dart';
import 'router.dart';

/// Vertical-rank space expansions computed by [TbWireRouter.plan].
final class TbCorridorPlan {
  /// Extra left padding needed for West exterior vertical corridor tracks.
  final double leftExtra;

  /// Extra right padding needed for East exterior vertical corridor tracks.
  final double rightExtra;

  /// Required vertical height for each inter-rank horizontal channel
  /// `0..rowCount` (channel `0` sits above row `0`, channel `rowCount` sits
  /// below the last row).
  final List<double> channelHeights;

  final Map<String, _TbRoutePlan> _routes;
  final Map<String, int> _channelTrackByKey;
  final List<int> _channelTrackCounts;
  final List<bool> _channelHasLabel;
  final Map<String, double> _eastOffsetById;
  final Map<String, double> _westOffsetById;

  const TbCorridorPlan._({
    required this.leftExtra,
    required this.rightExtra,
    required this.channelHeights,
    required Map<String, _TbRoutePlan> routes,
    required Map<String, int> channelTrackByKey,
    required List<int> channelTrackCounts,
    required List<bool> channelHasLabel,
    required Map<String, double> eastOffsetById,
    required Map<String, double> westOffsetById,
  }) : _routes = routes,
       _channelTrackByKey = channelTrackByKey,
       _channelTrackCounts = channelTrackCounts,
       _channelHasLabel = channelHasLabel,
       _eastOffsetById = eastOffsetById,
       _westOffsetById = westOffsetById;
}

enum _TbKind { direct, zChannel, eastCorridor, westCorridor }

final class _TbRoutePlan {
  final _TbKind kind;
  final int? srcChannel;
  final int? dstChannel;
  final bool needsBottomExit;
  final bool needsTopEntry;

  const _TbRoutePlan({
    required this.kind,
    this.srcChannel,
    this.dstChannel,
    this.needsBottomExit = false,
    this.needsTopEntry = false,
  });
}

final class _CaseCCandidate {
  final RouteRequest req;
  final double minY;
  final double maxY;
  final double eastCost;
  final double westCost;
  final bool hasRightSibling;
  final bool hasLeftSibling;

  const _CaseCCandidate({
    required this.req,
    required this.minY,
    required this.maxY,
    required this.eastCost,
    required this.westCost,
    required this.hasRightSibling,
    required this.hasLeftSibling,
  });

  double get vSpan => maxY - minY;
}

final class _ChannelItem {
  final String key;
  final String reqId;
  final double minX;
  final double maxX;
  final double sortPriority;
  final bool hasLabel;

  const _ChannelItem({
    required this.key,
    required this.reqId,
    required this.minX,
    required this.maxX,
    required this.sortPriority,
    required this.hasLabel,
  });
}

final class _PlacedVertTrack {
  final double x;
  final double minY;
  final double maxY;

  const _PlacedVertTrack(this.x, this.minY, this.maxY);
}

final class _TbDraftWire {
  final RouteRequest req;
  final Vec2 toPos;
  final bool isDirectForward;
  final List<CubicSegment> segments;
  final Vec2 defaultLabelAnchor;
  final bool hasArrowhead;
  final double tipPullback;

  const _TbDraftWire({
    required this.req,
    required this.toPos,
    required this.isDirectForward,
    required this.segments,
    required this.defaultLabelAnchor,
    required this.hasArrowhead,
    required this.tipPullback,
  });
}

/// Top-to-Bottom (`direction: tb`) wire router for West-in / East-out cards.
///
/// Implements three clean routing modes:
/// - **Case A**: Direct horizontal-tangent cubic S-curve when target sits well
///   right of source (`target.x >= source.x + 56`) with clear line of sight.
/// - **Case B**: Inter-rank horizontal Z-channels between adjacent vertical
///   rows with 1D track allocation and exact circular `R = 16–24px` corners.
/// - **Case C**: Local-obstacle East and West vertical corridors for skip-rank
///   forward drops and upward loopbacks.
final class TbWireRouter {
  /// Typography and spacing constants.
  final LayoutMetrics metrics;

  static const _corridorPad = 24.0;
  static const _containerCrossStub = 28.0;
  static const _westPinClearance = 36.0;
  static const _historyLeftEdgeInset = 9.5;
  static const _baseChannelHeight = 40.0;

  /// Creates a [TbWireRouter].
  const TbWireRouter({this.metrics = const LayoutMetrics()});

  /// Classifies all TB edges, scores East vs. West vertical corridors, and
  /// allocates horizontal inter-rank channels and vertical corridor offsets.
  TbCorridorPlan plan({
    required List<RouteRequest> requests,
    required List<RouteObstacle> obstacles,
    required int rowCount,
    required List<double> rowTops,
    required List<double> rowBottoms,
    required double contentLeft,
    required double contentRight,
  }) {
    final (routes, caseCCandidates) = _classifyTbRequests(
      requests: requests,
      obstacles: obstacles,
      rowCount: rowCount,
      rowTops: rowTops,
      rowBottoms: rowBottoms,
      midX: (contentLeft + contentRight) / 2,
    );
    _finalizeCaseCRoutes(
      candidates: caseCCandidates,
      routes: routes,
      rowCount: rowCount,
    );

    final (eastXById, westXById) = _assignVerticalTrackXs(
      candidates: caseCCandidates,
      routes: routes,
      obstacles: obstacles,
      requests: requests,
      contentLeft: contentLeft,
      contentRight: contentRight,
    );

    final (
      channelHeights,
      channelTrackByKey,
      channelTrackCounts,
      channelHasLabel,
    ) = _assignHorizontalChannels(
      requests: requests,
      routes: routes,
      obstacles: obstacles,
      rowCount: rowCount,
      eastXById: eastXById,
      westXById: westXById,
    );

    final (leftExtra, rightExtra) = _computeHorizontalExtras(
      westXById: westXById,
      eastXById: eastXById,
      requests: requests,
      routes: routes,
      obstacles: obstacles,
      contentLeft: contentLeft,
      contentRight: contentRight,
    );

    return TbCorridorPlan._(
      leftExtra: metrics.snap16Up(leftExtra),
      rightExtra: metrics.snap16Up(rightExtra),
      channelHeights: channelHeights,
      routes: routes,
      channelTrackByKey: channelTrackByKey,
      channelTrackCounts: channelTrackCounts,
      channelHasLabel: channelHasLabel,
      eastOffsetById: {
        for (final MapEntry(:key, :value) in eastXById.entries)
          key: value - contentRight,
      },
      westOffsetById: {
        for (final MapEntry(:key, :value) in westXById.entries)
          key: value - contentLeft,
      },
    );
  }

  (Map<String, _TbRoutePlan>, List<_CaseCCandidate>) _classifyTbRequests({
    required List<RouteRequest> requests,
    required List<RouteObstacle> obstacles,
    required int rowCount,
    required List<double> rowTops,
    required List<double> rowBottoms,
    required double midX,
  }) {
    final routes = <String, _TbRoutePlan>{};
    final candidates = <_CaseCCandidate>[];

    for (final req in requests) {
      if (_isSpecialLocal(req)) continue;
      if (_canUseDirectCaseA(req, obstacles)) {
        routes[req.id] = const _TbRoutePlan(kind: .direct);
      } else if (_isAdjacentRowZChannel(req, rowCount)) {
        routes[req.id] = _TbRoutePlan(kind: .zChannel, dstChannel: req.toRank);
      } else {
        candidates.add(
          _buildCaseCCandidate(
            req: req,
            obstacles: obstacles,
            rowCount: rowCount,
            rowTops: rowTops,
            rowBottoms: rowBottoms,
            midX: midX,
          ),
        );
      }
    }
    return (routes, candidates);
  }

  void _finalizeCaseCRoutes({
    required List<_CaseCCandidate> candidates,
    required Map<String, _TbRoutePlan> routes,
    required int rowCount,
  }) {
    final sideChoices = _assignVerticalCorridorSides(candidates);
    for (final cand in candidates) {
      final useEast = sideChoices[cand.req.id]!;
      final dstCh = math.min(rowCount, math.max(0, cand.req.toRank));
      final srcCh = math.min(rowCount, math.max(0, cand.req.fromRank + 1));
      routes[cand.req.id] = useEast
          ? _TbRoutePlan(
              kind: .eastCorridor,
              srcChannel: cand.hasRightSibling ? srcCh : null,
              dstChannel: dstCh,
              needsBottomExit: cand.hasRightSibling,
            )
          : _TbRoutePlan(
              kind: .westCorridor,
              srcChannel: srcCh,
              dstChannel: cand.hasLeftSibling ? dstCh : null,
              needsTopEntry: cand.hasLeftSibling,
            );
    }
  }

  /// Emits final C1-smooth [WireNoodle] paths for `direction: tb` with
  /// crossing-free West intake slotting and dotless inline wire pills.
  List<WireNoodle> emit({
    required TbCorridorPlan plan,
    required List<RouteRequest> requests,
    required List<double> channelTops,
    required List<double> channelBottoms,
    required double contentLeft,
    required double contentRight,
    required Map<String, SocketPort> socketsById,
    required List<RouteObstacle> obstacles,
  }) {
    final dstXById = _computeApproachDstXs(
      plan: plan,
      requests: requests,
      contentLeft: contentLeft,
      socketsById: socketsById,
      obstacles: obstacles,
    );
    final srcXById = _computeDepartureSrcXs(
      plan: plan,
      requests: requests,
      contentRight: contentRight,
      obstacles: obstacles,
    );
    final slotTargets = _assignTbIntakeSlots(
      requests: requests,
      plan: plan,
      socketsById: socketsById,
      dstXById: dstXById,
    );

    final drafts = <_TbDraftWire>[];
    for (final req in requests) {
      final toPos = slotTargets[req.id] ?? req.toPos;
      final route = plan._routes[req.id];
      final (segments, anchor) = _emitSingleTbWire(
        req: req,
        toPos: toPos,
        route: route,
        plan: plan,
        channelTops: channelTops,
        channelBottoms: channelBottoms,
        contentLeft: contentLeft,
        contentRight: contentRight,
        srcXById: srcXById,
        dstXById: dstXById,
        obstacles: obstacles,
      );
      drafts.add(
        _TbDraftWire(
          req: req,
          toPos: toPos,
          isDirectForward: route?.kind == .direct,
          segments: segments,
          defaultLabelAnchor: anchor,
          hasArrowhead: req.isUpwardLocal,
          tipPullback: req.isUpwardLocal ? 5.0 : 0.0,
        ),
      );
    }

    return _attachInlineTbLabels(drafts, obstacles);
  }

  bool _isSpecialLocal(RouteRequest req) =>
      req.isCrownInitial || req.isDownwardLocal || req.isUpwardLocal;

  bool _isAdjacentRowZChannel(RouteRequest req, int rowCount) =>
      !req.isBackEdge &&
      req.fromRank >= 0 &&
      req.fromRank < rowCount - 1 &&
      req.toRank == req.fromRank + 1;

  double? _sourceWallExitX(RouteRequest req, List<RouteObstacle> obstacles) {
    if (_isSpecialLocal(req) || req.isStartMarker || req.isEntrySubStub) {
      return null;
    }
    for (final obs in obstacles) {
      if (obs.cardId == req.fromCardId &&
          obs.rect.right - req.fromPos.x > 4.0) {
        return obs.rect.right;
      }
    }
    return null;
  }

  bool _canUseDirectCaseA(RouteRequest req, List<RouteObstacle> obstacles) {
    if (req.isBackEdge) return false;
    final isBorderPort =
        req.fromRank < 0 ||
        req.toSocketId.startsWith('xpIn:') ||
        req.fromSocketId.startsWith('epOut:') ||
        req.fromSocketId.startsWith('epb:') ||
        req.fromSocketId.startsWith('histH');
    final minDx = isBorderPort ? 32.0 : 56.0;
    final wallExitX = _sourceWallExitX(req, obstacles);
    final curveStart = wallExitX != null
        ? Vec2(wallExitX, req.fromPos.y)
        : req.fromPos;
    final dx = req.toPos.x - curveStart.x;
    if (dx < minDx) return false;

    final curve = _directSCurve(
      curveStart,
      req.isHistoryTarget
          ? Vec2(req.toPos.x - _historyLeftEdgeInset, req.toPos.y)
          : req.toPos,
    );
    for (final obs in obstacles) {
      if (obs.cardId == req.fromCardId || obs.cardId == req.toCardId) continue;
      if (curve.intersectsRect(obs.rect.inflate(6))) return false;
    }
    return !_piercesContainerTopOrBottom(curve, req, obstacles);
  }

  bool _piercesContainerTopOrBottom(
    CubicSegment curve,
    RouteRequest req,
    List<RouteObstacle> obstacles,
  ) {
    for (final obs in obstacles) {
      if (obs.cardId == req.fromCardId && req.fromPos.x < obs.rect.right - 4) {
        if (_curveHitsHorizontalSpan(
              curve,
              req.fromPos.x,
              obs.rect.right,
              obs.rect.top,
            ) ||
            _curveHitsHorizontalSpan(
              curve,
              req.fromPos.x,
              obs.rect.right,
              obs.rect.bottom,
            )) {
          return true;
        }
      }
      if (obs.cardId == req.toCardId && req.toPos.x > obs.rect.left + 4) {
        if (_curveHitsHorizontalSpan(
              curve,
              obs.rect.left,
              req.toPos.x,
              obs.rect.top,
            ) ||
            _curveHitsHorizontalSpan(
              curve,
              obs.rect.left,
              req.toPos.x,
              obs.rect.bottom,
            )) {
          return true;
        }
      }
    }
    return false;
  }

  bool _curveHitsHorizontalSpan(
    CubicSegment curve,
    double x0,
    double x1,
    double y,
  ) {
    final width = math.max(1.0, x1 - x0);
    return curve.intersectsRect(
      Rect2D(left: x0, top: y - 1.5, width: width, height: 3.0),
    );
  }

  _CaseCCandidate _buildCaseCCandidate({
    required RouteRequest req,
    required List<RouteObstacle> obstacles,
    required int rowCount,
    required List<double> rowTops,
    required List<double> rowBottoms,
    required double midX,
  }) {
    final lastRow = math.max(0, rowCount - 1);
    final fromRow = math.min(lastRow, math.max(0, req.fromRank));
    final toRow = math.min(lastRow, math.max(0, req.toRank));
    final minRow = math.min(fromRow, toRow);
    final maxRow = math.max(fromRow, toRow);
    final minY = rowCount > 0
        ? math.min(req.fromPos.y, rowTops[minRow])
        : math.min(req.fromPos.y, req.toPos.y);
    final maxY = rowCount > 0
        ? math.max(req.toPos.y, rowBottoms[maxRow])
        : math.max(req.fromPos.y, req.toPos.y);

    final hasRightSib = _hasSiblingRightOf(req, obstacles);
    final hasLeftSib = _hasSiblingLeftOf(req, obstacles);
    final midlineBias = (req.fromPos.x - midX) * 0.8;

    // Right-side cards naturally prefer East corridor; left-side cards or
    // downward skip-rank wires with clear West lane prefer West corridor.
    final eastCost = math.max(0.0, -midlineBias) + (hasRightSib ? 600.0 : 0.0);
    final westCost =
        math.max(0.0, midlineBias) + (hasLeftSib ? 600.0 : 0.0) + 12.0;

    return _CaseCCandidate(
      req: req,
      minY: minY,
      maxY: maxY,
      eastCost: eastCost,
      westCost: westCost,
      hasRightSibling: hasRightSib,
      hasLeftSibling: hasLeftSib,
    );
  }

  bool _hasSiblingRightOf(RouteRequest req, List<RouteObstacle> obstacles) {
    for (final obs in obstacles) {
      if (obs.cardId == req.fromCardId) continue;
      final sameBand =
          req.fromPos.y >= obs.rect.top - 8 &&
          req.fromPos.y <= obs.rect.bottom + 8;
      if (sameBand && obs.rect.left > req.fromPos.x - 4) return true;
    }
    return false;
  }

  bool _hasSiblingLeftOf(RouteRequest req, List<RouteObstacle> obstacles) {
    for (final obs in obstacles) {
      if (obs.cardId == req.toCardId) continue;
      final sameBand =
          req.toPos.y >= obs.rect.top - 8 && req.toPos.y <= obs.rect.bottom + 8;
      if (sameBand && obs.rect.right < req.toPos.x + 4) return true;
    }
    return false;
  }

  Map<String, bool> _assignVerticalCorridorSides(
    List<_CaseCCandidate> candidates,
  ) {
    if (candidates.isEmpty) return const {};
    if (candidates.length <= 10) return _assignSidesExact(candidates);
    return _assignSidesGreedy(candidates);
  }

  Map<String, bool> _assignSidesExact(List<_CaseCCandidate> candidates) {
    final count = candidates.length;
    final totalMasks = 1 << count;
    var bestMask = 0;
    var bestScore = double.infinity;

    for (var mask = 0; mask < totalMasks; mask++) {
      final score = _scoreSideMask(candidates, mask);
      if (score < bestScore) {
        bestScore = score;
        bestMask = mask;
      }
    }
    return {
      for (var i = 0; i < count; i++)
        candidates[i].req.id: (bestMask & (1 << i)) != 0,
    };
  }

  double _scoreSideMask(List<_CaseCCandidate> candidates, int mask) {
    var score = 0.0;
    for (var i = 0; i < candidates.length; i++) {
      final eastI = (mask & (1 << i)) != 0;
      score += eastI ? candidates[i].eastCost : candidates[i].westCost;
      for (var j = i + 1; j < candidates.length; j++) {
        final eastJ = (mask & (1 << j)) != 0;
        if (eastI == eastJ && _staggersVertical(candidates[i], candidates[j])) {
          score += 220.0;
        }
      }
    }
    return score;
  }

  Map<String, bool> _assignSidesGreedy(List<_CaseCCandidate> candidates) {
    final eastChosen = <_CaseCCandidate>[];
    final westChosen = <_CaseCCandidate>[];
    final result = <String, bool>{};

    for (final cand in candidates) {
      final eastPen = _countVerticalStaggers(cand, eastChosen) * 220.0;
      final westPen = _countVerticalStaggers(cand, westChosen) * 220.0;
      final useEast = cand.eastCost + eastPen <= cand.westCost + westPen;
      if (useEast) {
        eastChosen.add(cand);
      } else {
        westChosen.add(cand);
      }
      result[cand.req.id] = useEast;
    }
    return result;
  }

  int _countVerticalStaggers(
    _CaseCCandidate cand,
    List<_CaseCCandidate> others,
  ) {
    var count = 0;
    for (final other in others) {
      if (_staggersVertical(cand, other)) count++;
    }
    return count;
  }

  bool _staggersVertical(_CaseCCandidate a, _CaseCCandidate b) {
    const eps = 2.0;
    final aFirst =
        a.minY + eps < b.minY && b.minY + eps < a.maxY && a.maxY + eps < b.maxY;
    final bFirst =
        b.minY + eps < a.minY && a.minY + eps < b.maxY && b.maxY + eps < a.maxY;
    return aFirst || bFirst;
  }

  (Map<String, double>, Map<String, double>) _assignVerticalTrackXs({
    required List<_CaseCCandidate> candidates,
    required Map<String, _TbRoutePlan> routes,
    required List<RouteObstacle> obstacles,
    required List<RouteRequest> requests,
    required double contentLeft,
    required double contentRight,
  }) {
    final sorted = [...candidates]..sort((a, b) => a.vSpan.compareTo(b.vSpan));
    final eastPlaced = _seedExitingEastTracks(
      requests: requests,
      routes: routes,
      obstacles: obstacles,
      includeCardEdgeDepartures: true,
    );
    final westPlaced = _seedPenetratingWestTracks(
      requests: requests,
      routes: routes,
      obstacles: obstacles,
    );
    final eastXById = <String, double>{};
    final westXById = <String, double>{};

    for (final cand in sorted) {
      final route = routes[cand.req.id]!;
      final (localLeft, localRight) = _localVerticalObstacleSlice(
        minY: cand.minY,
        maxY: cand.maxY,
        obstacles: obstacles,
        fallbackLeft: contentLeft,
        fallbackRight: contentRight,
      );
      if (route.kind == .eastCorridor) {
        eastXById[cand.req.id] = _placeEastTrack(
          cand,
          localRight,
          eastPlaced,
          obstacles,
        );
      } else {
        westXById[cand.req.id] = _placeWestTrack(
          cand,
          localLeft,
          westPlaced,
          obstacles,
        );
      }
    }

    return (eastXById, westXById);
  }

  double _placeEastTrack(
    _CaseCCandidate cand,
    double localRight,
    List<_PlacedVertTrack> placed,
    List<RouteObstacle> obstacles,
  ) {
    var x = math.max(
      cand.req.fromPos.x + _corridorPad,
      localRight + _corridorPad,
    );
    while (_vertConflicts(x, cand.minY, cand.maxY, placed, obstacles)) {
      x += metrics.trackSpacing;
    }
    placed.add(_PlacedVertTrack(x, cand.minY, cand.maxY));
    return x;
  }

  double _placeWestTrack(
    _CaseCCandidate cand,
    double localLeft,
    List<_PlacedVertTrack> placed,
    List<RouteObstacle> obstacles,
  ) {
    var x = math.min(
      cand.req.toPos.x - _westPinClearance,
      localLeft - _westPinClearance,
    );
    while (_vertConflicts(x, cand.minY, cand.maxY, placed, obstacles)) {
      x -= metrics.trackSpacing;
    }
    placed.add(_PlacedVertTrack(x, cand.minY, cand.maxY));
    return x;
  }

  bool _usesSideDeparture(_TbRoutePlan? route) =>
      route != null &&
      route.kind != .direct &&
      !(route.kind == .eastCorridor && !route.needsBottomExit);

  bool _usesTopApproach(_TbRoutePlan? route) =>
      route != null &&
      route.kind != .direct &&
      !(route.kind == .westCorridor && !route.needsTopEntry);

  List<_PlacedVertTrack> _seedExitingEastTracks({
    required List<RouteRequest> requests,
    required Map<String, _TbRoutePlan> routes,
    required List<RouteObstacle> obstacles,
    bool includeCardEdgeDepartures = false,
  }) {
    final obsById = {for (final o in obstacles) o.cardId: o};
    final byCard = <String, List<RouteRequest>>{};
    for (final req in requests) {
      if (!_usesSideDeparture(routes[req.id])) continue;
      (byCard[req.fromCardId] ??= []).add(req);
    }
    final seeded = <_PlacedVertTrack>[];
    for (final MapEntry(key: cardId, value: list) in byCard.entries) {
      final obs = obsById[cardId];
      if (obs == null) continue;
      final cardHasContainerExit = list.any(
        (r) => r.fromPos.x < obs.rect.right - 4.0,
      );
      if (!cardHasContainerExit && !includeCardEdgeDepartures) continue;
      list.sort((a, b) => b.fromPos.y.compareTo(a.fromPos.y));
      final baseOffset = cardHasContainerExit ? _containerCrossStub : 20.0;
      for (var i = 0; i < list.length; i++) {
        final req = list[i];
        final exitsContainer = req.fromPos.x < obs.rect.right - 4.0;
        final anchorX = exitsContainer ? obs.rect.right : req.fromPos.x;
        final laneX = anchorX + baseOffset + i * metrics.trackSpacing;
        final minY = exitsContainer ? obs.rect.top : req.fromPos.y;
        seeded.add(_PlacedVertTrack(laneX, minY, obs.rect.bottom + 16));
      }
    }
    return seeded;
  }

  List<_PlacedVertTrack> _seedPenetratingWestTracks({
    required List<RouteRequest> requests,
    required Map<String, _TbRoutePlan> routes,
    required List<RouteObstacle> obstacles,
  }) {
    final obsById = {for (final o in obstacles) o.cardId: o};
    final countByCard = <String, int>{};
    for (final req in requests) {
      if (!_usesTopApproach(routes[req.id])) continue;
      final obs = obsById[req.toCardId];
      if (obs != null && req.toPos.x > obs.rect.left + 4.0) {
        countByCard[req.toCardId] = (countByCard[req.toCardId] ?? 0) + 1;
      }
    }
    final seeded = <_PlacedVertTrack>[];
    for (final MapEntry(key: cardId, value: count) in countByCard.entries) {
      final obs = obsById[cardId]!;
      for (var i = 0; i < count; i++) {
        final laneX =
            obs.rect.left - _containerCrossStub - i * metrics.trackSpacing;
        seeded.add(_PlacedVertTrack(laneX, obs.rect.top - 16, obs.rect.bottom));
      }
    }
    return seeded;
  }

  (double, double) _localVerticalObstacleSlice({
    required double minY,
    required double maxY,
    required List<RouteObstacle> obstacles,
    required double fallbackLeft,
    required double fallbackRight,
  }) {
    var left = double.infinity;
    var right = -double.infinity;
    for (final obs in obstacles) {
      if (obs.rect.bottom > minY + 2 && obs.rect.top < maxY - 2) {
        if (obs.rect.left < left) left = obs.rect.left;
        if (obs.rect.right > right) right = obs.rect.right;
      }
    }
    if (!left.isFinite || !right.isFinite) return (fallbackLeft, fallbackRight);
    return (left, right);
  }

  bool _vertConflicts(
    double x,
    double minY,
    double maxY,
    List<_PlacedVertTrack> placed,
    List<RouteObstacle> obstacles,
  ) {
    for (final p in placed) {
      final yOverlap = minY < p.maxY - 2 && maxY > p.minY + 2;
      if (yOverlap && (x - p.x).abs() < metrics.trackSpacing - 0.5) return true;
    }
    for (final obs in obstacles) {
      final yOverlap = minY < obs.rect.bottom - 2 && maxY > obs.rect.top + 2;
      if (yOverlap && x >= obs.rect.left - 12 && x <= obs.rect.right + 12) {
        return true;
      }
    }
    return false;
  }

  (List<double>, Map<String, int>, List<int>, List<bool>)
  _assignHorizontalChannels({
    required List<RouteRequest> requests,
    required Map<String, _TbRoutePlan> routes,
    required List<RouteObstacle> obstacles,
    required int rowCount,
    required Map<String, double> eastXById,
    required Map<String, double> westXById,
  }) {
    final obsById = {for (final o in obstacles) o.cardId: o};
    final itemsByChannel = [
      for (var ch = 0; ch <= rowCount; ch++) <_ChannelItem>[],
    ];
    for (final req in requests) {
      final route = routes[req.id];
      if (route == null || route.kind == .direct) continue;
      _addChannelItemsForRoute(
        req: req,
        route: route,
        obsById: obsById,
        eastXById: eastXById,
        westXById: westXById,
        itemsByChannel: itemsByChannel,
      );
    }

    final heights = <double>[];
    final trackByKey = <String, int>{};
    final trackCounts = <int>[];
    final hasLabels = <bool>[];
    for (var ch = 0; ch <= rowCount; ch++) {
      final (count, anyLabel) = _colorChannelTracks(
        itemsByChannel[ch],
        trackByKey,
      );
      trackCounts.add(count);
      hasLabels.add(anyLabel);
      heights.add(
        _computeChannelHeight(
          count: count,
          anyLabel: anyLabel,
          isOuter: ch == 0 || ch == rowCount,
        ),
      );
    }
    return (heights, trackByKey, trackCounts, hasLabels);
  }

  double _computeChannelHeight({
    required int count,
    required bool anyLabel,
    required bool isOuter,
  }) {
    if (count == 0) return isOuter ? 0.0 : _baseChannelHeight;
    final pitch = anyLabel ? 22.0 : metrics.trackSpacing;
    final raw = 32.0 + (count - 1) * pitch + (anyLabel ? 26.0 : 12.0);
    return metrics.snap16Up(math.max(_baseChannelHeight, raw));
  }

  void _addChannelItemsForRoute({
    required RouteRequest req,
    required _TbRoutePlan route,
    required Map<String, RouteObstacle> obsById,
    required Map<String, double> eastXById,
    required Map<String, double> westXById,
    required List<List<_ChannelItem>> itemsByChannel,
  }) {
    final hasLabel = req.labelText != null && req.labelText!.trim().isNotEmpty;
    final fromObs = obsById[req.fromCardId];
    final toObs = obsById[req.toCardId];
    final fromAnchorX = fromObs != null
        ? math.max(req.fromPos.x, fromObs.rect.right)
        : req.fromPos.x;
    final toAnchorX = toObs != null
        ? math.min(req.toPos.x, toObs.rect.left)
        : req.toPos.x;

    if (route.srcChannel case final srcCh?) {
      final xA = fromAnchorX + _corridorPad;
      final xB = route.kind == .westCorridor
          ? (westXById[req.id] ?? toAnchorX - _westPinClearance)
          : (eastXById[req.id] ?? fromAnchorX + _corridorPad);
      itemsByChannel[srcCh].add(
        _ChannelItem(
          key: '${req.id}:src',
          reqId: req.id,
          minX: math.min(xA, xB),
          maxX: math.max(xA, xB),
          sortPriority: -req.fromPos.y,
          hasLabel: hasLabel,
        ),
      );
    }
    if (route.dstChannel case final dstCh?) {
      final xA = route.kind == .eastCorridor
          ? (eastXById[req.id] ?? fromAnchorX + _corridorPad)
          : (route.kind == .westCorridor
                ? (westXById[req.id] ?? toAnchorX - _westPinClearance)
                : fromAnchorX + _corridorPad);
      final xB = toAnchorX - _corridorPad;
      itemsByChannel[dstCh].add(
        _ChannelItem(
          key: '${req.id}:dst',
          reqId: req.id,
          minX: math.min(xA, xB),
          maxX: math.max(xA, xB),
          sortPriority: -req.fromPos.y,
          hasLabel: hasLabel && route.srcChannel == null,
        ),
      );
    }
  }

  (int, bool) _colorChannelTracks(
    List<_ChannelItem> items,
    Map<String, int> outTracks,
  ) {
    if (items.isEmpty) return (0, false);
    final sorted = [...items]
      ..sort((a, b) => a.sortPriority.compareTo(b.sortPriority));
    final lanes = <List<(double, double)>>[];
    var anyLabel = false;

    for (final item in sorted) {
      if (item.hasLabel) anyLabel = true;
      var assigned = -1;
      for (var t = 0; t < lanes.length; t++) {
        if (!_overlapsLane(lanes[t], item.minX, item.maxX)) {
          assigned = t;
          lanes[t].add((item.minX, item.maxX));
          break;
        }
      }
      if (assigned < 0) {
        assigned = lanes.length;
        lanes.add([(item.minX, item.maxX)]);
      }
      outTracks[item.key] = assigned;
    }
    return (lanes.length, anyLabel);
  }

  bool _overlapsLane(List<(double, double)> lane, double a, double b) {
    for (final (lo, hi) in lane) {
      if (a < hi - 2 && b > lo + 2) return true;
    }
    return false;
  }

  (double, double) _computeHorizontalExtras({
    required Map<String, double> westXById,
    required Map<String, double> eastXById,
    required List<RouteRequest> requests,
    required Map<String, _TbRoutePlan> routes,
    required List<RouteObstacle> obstacles,
    required double contentLeft,
    required double contentRight,
  }) {
    var leftExtra = 0.0;
    for (final x in westXById.values) {
      leftExtra = math.max(leftExtra, contentLeft - x + 20.0);
    }
    for (final track in _seedPenetratingWestTracks(
      requests: requests,
      routes: routes,
      obstacles: obstacles,
    )) {
      leftExtra = math.max(leftExtra, contentLeft - track.x + 20.0);
    }
    var rightExtra = 0.0;
    for (final x in eastXById.values) {
      rightExtra = math.max(rightExtra, x - contentRight + 20.0);
    }
    for (final track in _seedExitingEastTracks(
      requests: requests,
      routes: routes,
      obstacles: obstacles,
    )) {
      rightExtra = math.max(rightExtra, track.x - contentRight + 20.0);
    }
    return (leftExtra, rightExtra);
  }

  Map<String, double> _computeDepartureSrcXs({
    required TbCorridorPlan plan,
    required List<RouteRequest> requests,
    required double contentRight,
    required List<RouteObstacle> obstacles,
  }) {
    final obsById = {for (final o in obstacles) o.cardId: o};
    final out = <String, double>{};
    final byCard = _groupSideDepartureRequests(
      plan: plan,
      requests: requests,
      contentRight: contentRight,
      directEastOut: out,
    );
    for (final MapEntry(key: cardId, value: list) in byCard.entries) {
      final obs = obsById[cardId];
      final cardHasContainerExit =
          obs != null && list.any((r) => r.fromPos.x < obs.rect.right - 4.0);
      final baseOffset = cardHasContainerExit ? _containerCrossStub : 20.0;
      // Lower East sockets peel off innermost (closest to card) to avoid
      // crossing higher East sockets wrapping down on the outside.
      list.sort((a, b) => b.fromPos.y.compareTo(a.fromPos.y));
      for (var i = 0; i < list.length; i++) {
        final req = list[i];
        final exitsContainer =
            obs != null && req.fromPos.x < obs.rect.right - 4.0;
        final anchorX = exitsContainer ? obs.rect.right : req.fromPos.x;
        out[req.id] = anchorX + baseOffset + i * metrics.trackSpacing;
      }
    }
    return out;
  }

  Map<String, List<RouteRequest>> _groupSideDepartureRequests({
    required TbCorridorPlan plan,
    required List<RouteRequest> requests,
    required double contentRight,
    required Map<String, double> directEastOut,
  }) {
    final grouped = <String, List<RouteRequest>>{};
    for (final req in requests) {
      final route = plan._routes[req.id];
      if (route == null || route.kind == .direct) continue;
      if (route.kind == .eastCorridor && !route.needsBottomExit) {
        directEastOut[req.id] =
            contentRight + (plan._eastOffsetById[req.id] ?? 24.0);
        continue;
      }
      (grouped[req.fromCardId] ??= []).add(req);
    }
    return grouped;
  }

  Map<String, double> _computeApproachDstXs({
    required TbCorridorPlan plan,
    required List<RouteRequest> requests,
    required double contentLeft,
    required Map<String, SocketPort> socketsById,
    required List<RouteObstacle> obstacles,
  }) {
    final obsById = {for (final o in obstacles) o.cardId: o};
    final out = <String, double>{};
    final topByCard = _groupTopApproachRequests(
      plan: plan,
      requests: requests,
      contentLeft: contentLeft,
      directWestOut: out,
    );

    for (final MapEntry(key: cardId, value: list) in topByCard.entries) {
      final obs = obsById[cardId];
      list.sort(
        (a, b) => (plan._channelTrackByKey['${b.id}:dst'] ?? 0).compareTo(
          plan._channelTrackByKey['${a.id}:dst'] ?? 0,
        ),
      );
      for (var i = 0; i < list.length; i++) {
        final req = list[i];
        final penetratesContainer =
            obs != null && req.toPos.x > obs.rect.left + 4.0;
        final anchorX = penetratesContainer ? obs.rect.left : req.toPos.x;
        final baseOffset = _approachBaseOffset(
          cardId: cardId,
          req: req,
          penetratesContainer: penetratesContainer,
          socketsById: socketsById,
        );
        out[req.id] = anchorX - baseOffset - i * metrics.trackSpacing;
      }
    }
    return out;
  }

  Map<String, List<RouteRequest>> _groupTopApproachRequests({
    required TbCorridorPlan plan,
    required List<RouteRequest> requests,
    required double contentLeft,
    required Map<String, double> directWestOut,
  }) {
    final grouped = <String, List<RouteRequest>>{};
    for (final req in requests) {
      final route = plan._routes[req.id];
      if (route == null || route.kind == .direct) continue;
      if (route.kind == .westCorridor && !route.needsTopEntry) {
        directWestOut[req.id] =
            contentLeft + (plan._westOffsetById[req.id] ?? -36.0);
        continue;
      }
      (grouped[req.toCardId] ??= []).add(req);
    }
    return grouped;
  }

  double _approachBaseOffset({
    required String cardId,
    required RouteRequest req,
    required bool penetratesContainer,
    required Map<String, SocketPort> socketsById,
  }) {
    if (penetratesContainer) {
      return socketsById.containsKey('initPin:$cardId')
          ? _westPinClearance
          : _containerCrossStub;
    }
    final sockOwner = socketsById[req.toSocketId]?.ownerCardId;
    final hasPin =
        socketsById.containsKey('initPin:$cardId') ||
        (sockOwner != null && socketsById.containsKey('initPin:$sockOwner'));
    return hasPin ? _westPinClearance : 22.0;
  }

  Map<String, Vec2> _assignTbIntakeSlots({
    required List<RouteRequest> requests,
    required TbCorridorPlan plan,
    required Map<String, SocketPort> socketsById,
    required Map<String, double> dstXById,
  }) {
    final grouped = <String, List<RouteRequest>>{};
    for (final req in requests) {
      if (req.hasEnteredSuffix) continue;
      final sock = socketsById[req.toSocketId];
      if (sock != null &&
          sock.shape == .intakePillBar &&
          sock.barHeight != null) {
        (grouped[req.toSocketId] ??= []).add(req);
      }
    }
    final slots = <String, Vec2>{};
    for (final MapEntry(key: sid, value: incoming) in grouped.entries) {
      final sock = socketsById[sid]!;
      incoming.sort(
        (a, b) => _tbIntakeKey(
          a,
          plan,
          dstXById,
        ).compareTo(_tbIntakeKey(b, plan, dstXById)),
      );
      final usable = math.max(4.0, sock.barHeight! - 8.0);
      final topY = sock.center.y - usable / 2;
      for (var i = 0; i < incoming.length; i++) {
        final t = incoming.length == 1 ? 0.5 : i / (incoming.length - 1);
        slots[incoming[i].id] = Vec2(sock.center.x, topY + t * usable);
      }
    }
    return slots;
  }

  double _tbIntakeKey(
    RouteRequest req,
    TbCorridorPlan plan,
    Map<String, double> dstXById,
  ) {
    if (req.isDownwardLocal) {
      final dropX = req.downwardDropX ?? req.fromPos.x;
      return -100_000.0 - dropX;
    }
    final route = plan._routes[req.id];
    if (route == null || route.kind == .direct) return req.fromPos.y;
    final dstX = dstXById[req.id] ?? 0.0;
    final arrivesFromAbove =
        route.kind == .zChannel ||
        route.kind == .eastCorridor ||
        route.needsTopEntry ||
        req.fromPos.y < req.toPos.y;
    if (arrivesFromAbove) return -100_000.0 - dstX;
    return 100_000.0 + dstX;
  }

  (List<CubicSegment>, Vec2) _emitSingleTbWire({
    required RouteRequest req,
    required Vec2 toPos,
    required _TbRoutePlan? route,
    required TbCorridorPlan plan,
    required List<double> channelTops,
    required List<double> channelBottoms,
    required double contentLeft,
    required double contentRight,
    required Map<String, double> srcXById,
    required Map<String, double> dstXById,
    required List<RouteObstacle> obstacles,
  }) {
    if (req.isCrownInitial) {
      final dx = math.max(8.0, toPos.x - req.fromPos.x);
      final d = dx * 0.52;
      final seg = CubicSegment(
        p0: req.fromPos,
        c1: Vec2(req.fromPos.x + d, req.fromPos.y),
        c2: Vec2(toPos.x - d, toPos.y),
        p3: toPos,
      );
      return ([seg], seg.pointAt(0.5));
    }
    if (req.isDownwardLocal) {
      return _buildDownwardLocal(req, toPos);
    }
    if (req.isUpwardLocal) {
      final segs = _buildUpwardLocal(req.fromPos, toPos, contentRight + 24);
      return (segs, segs[2].pointAt(0.5));
    }

    final endTarget = req.isHistoryTarget
        ? Vec2(toPos.x - _historyLeftEdgeInset, toPos.y)
        : toPos;
    if (route == null || route.kind == .direct) {
      final wallExitX = _sourceWallExitX(req, obstacles);
      final leadIn = wallExitX != null && wallExitX > req.fromPos.x + 0.5
          ? CubicSegment.line(req.fromPos, Vec2(wallExitX, req.fromPos.y))
          : null;
      final seg = _directSCurve(leadIn?.p3 ?? req.fromPos, endTarget);
      return ([?leadIn, seg], seg.pointAt(0.5));
    }

    final srcX = srcXById[req.id] ?? (req.fromPos.x + 24.0);
    final dstX = dstXById[req.id] ?? (endTarget.x - 24.0);

    if (route.kind == .westCorridor) {
      return _emitWestCorridorWire(
        req: req,
        endTarget: endTarget,
        route: route,
        plan: plan,
        channelTops: channelTops,
        channelBottoms: channelBottoms,
        contentLeft: contentLeft,
        srcX: srcX,
        dstX: dstX,
      );
    }
    return _emitEastOrZWire(
      req: req,
      endTarget: endTarget,
      route: route,
      plan: plan,
      channelTops: channelTops,
      channelBottoms: channelBottoms,
      contentRight: contentRight,
      srcX: srcX,
      dstX: dstX,
    );
  }

  (List<CubicSegment>, Vec2) _emitWestCorridorWire({
    required RouteRequest req,
    required Vec2 endTarget,
    required _TbRoutePlan route,
    required TbCorridorPlan plan,
    required List<double> channelTops,
    required List<double> channelBottoms,
    required double contentLeft,
    required double srcX,
    required double dstX,
  }) {
    final srcChY = _channelTrackY(
      channel: route.srcChannel!,
      key: '${req.id}:src',
      plan: plan,
      channelTops: channelTops,
      channelBottoms: channelBottoms,
    );
    if (route.needsTopEntry && route.dstChannel == route.srcChannel) {
      final waypoints = <Vec2>[
        req.fromPos,
        Vec2(srcX, req.fromPos.y),
        Vec2(srcX, srcChY),
        Vec2(dstX, srcChY),
        Vec2(dstX, endTarget.y),
        endTarget,
      ];
      return (
        _buildRoundedOrthogonal(waypoints),
        Vec2((srcX + dstX) / 2, srcChY),
      );
    }
    final westX = contentLeft + (plan._westOffsetById[req.id] ?? -36.0);
    final dstChY = route.needsTopEntry && route.dstChannel != null
        ? _channelTrackY(
            channel: route.dstChannel!,
            key: '${req.id}:dst',
            plan: plan,
            channelTops: channelTops,
            channelBottoms: channelBottoms,
          )
        : null;
    final waypoints = <Vec2>[
      req.fromPos,
      Vec2(srcX, req.fromPos.y),
      Vec2(srcX, srcChY),
      Vec2(westX, srcChY),
      if (dstChY != null) ...[
        Vec2(westX, dstChY),
        Vec2(dstX, dstChY),
        Vec2(dstX, endTarget.y),
      ] else
        Vec2(westX, endTarget.y),
      endTarget,
    ];
    return (
      _buildRoundedOrthogonal(waypoints),
      Vec2((srcX + westX) / 2, srcChY),
    );
  }

  (List<CubicSegment>, Vec2) _emitEastOrZWire({
    required RouteRequest req,
    required Vec2 endTarget,
    required _TbRoutePlan route,
    required TbCorridorPlan plan,
    required List<double> channelTops,
    required List<double> channelBottoms,
    required double contentRight,
    required double srcX,
    required double dstX,
  }) {
    final dstChY = _channelTrackY(
      channel: route.dstChannel!,
      key: '${req.id}:dst',
      plan: plan,
      channelTops: channelTops,
      channelBottoms: channelBottoms,
    );
    final eastX = route.kind == .eastCorridor
        ? contentRight + (plan._eastOffsetById[req.id] ?? 24.0)
        : srcX;
    final srcChY = route.needsBottomExit && route.srcChannel != null
        ? _channelTrackY(
            channel: route.srcChannel!,
            key: '${req.id}:src',
            plan: plan,
            channelTops: channelTops,
            channelBottoms: channelBottoms,
          )
        : null;
    final waypoints = <Vec2>[
      req.fromPos,
      if (srcChY != null) ...[
        Vec2(srcX, req.fromPos.y),
        Vec2(srcX, srcChY),
        Vec2(eastX, srcChY),
      ] else
        Vec2(eastX, req.fromPos.y),
      Vec2(eastX, dstChY),
      Vec2(dstX, dstChY),
      Vec2(dstX, endTarget.y),
      endTarget,
    ];
    return (
      _buildRoundedOrthogonal(waypoints),
      Vec2((eastX + dstX) / 2, dstChY),
    );
  }

  double _channelTrackY({
    required int channel,
    required String key,
    required TbCorridorPlan plan,
    required List<double> channelTops,
    required List<double> channelBottoms,
  }) {
    final track = plan._channelTrackByKey[key] ?? 0;
    final count = math.max(1, plan._channelTrackCounts[channel]);
    final pitch = plan._channelHasLabel[channel] ? 22.0 : metrics.trackSpacing;
    final centerY = (channelTops[channel] + channelBottoms[channel]) / 2;
    return centerY + (track - (count - 1) / 2.0) * pitch;
  }

  /// Converts an orthogonal polyline into C1-continuous cubic segments with
  /// exact circular `R = 16–24px` quarter-circle fillets at every 90-degree
  /// corner.
  List<CubicSegment> buildRoundedOrthogonal(List<Vec2> rawPoints) =>
      _buildRoundedOrthogonal(rawPoints);

  List<CubicSegment> _buildRoundedOrthogonal(List<Vec2> rawPoints) {
    final pts = _simplifyCollinear(rawPoints);
    if (pts.length < 2) return const [];
    if (pts.length == 2) return [CubicSegment.line(pts[0], pts[1])];

    final segments = <CubicSegment>[];
    var cursor = pts.first;
    for (var i = 1; i < pts.length - 1; i++) {
      final prev = pts[i - 1];
      final corner = pts[i];
      final next = pts[i + 1];
      final lenA = prev.distanceTo(corner);
      final lenB = corner.distanceTo(next);
      final r = _cornerRadius(lenA * 0.48, lenB * 0.48);
      if (r < 1.0) {
        if (cursor.distanceTo(corner) > 0.5) {
          segments.add(CubicSegment.line(cursor, corner));
        }
        cursor = corner;
        continue;
      }
      final start = _stepToward(corner, prev, r);
      final end = _stepToward(corner, next, r);
      if (cursor.distanceTo(start) > 0.5) {
        segments.add(CubicSegment.line(cursor, start));
      }
      segments.add(_cornerBend(start: start, corner: corner, end: end));
      cursor = end;
    }
    if (cursor.distanceTo(pts.last) > 0.5) {
      segments.add(CubicSegment.line(cursor, pts.last));
    }
    return segments;
  }

  List<Vec2> _simplifyCollinear(List<Vec2> pts) {
    final out = <Vec2>[];
    for (final p in pts) {
      if (out.isNotEmpty && out.last.distanceTo(p) < 0.5) continue;
      while (out.length >= 2 &&
          _isCollinear(out[out.length - 2], out.last, p)) {
        out.removeLast();
      }
      out.add(p);
    }
    return out;
  }

  bool _isCollinear(Vec2 a, Vec2 b, Vec2 c) {
    final sameX = (a.x - b.x).abs() < 0.5 && (b.x - c.x).abs() < 0.5;
    final sameY = (a.y - b.y).abs() < 0.5 && (b.y - c.y).abs() < 0.5;
    return sameX || sameY;
  }

  Vec2 _stepToward(Vec2 from, Vec2 toward, double distance) {
    final total = from.distanceTo(toward);
    if (total < 1e-4) return from;
    return from.lerp(toward, distance / total);
  }

  double _cornerRadius(double maxA, double maxB) {
    final limit = math.min(maxA, maxB);
    if (limit <= 0) return 0;
    final preferred = math.min(20.0, limit);
    if (limit >= metrics.minCornerRadius) {
      return math.max(metrics.minCornerRadius, preferred);
    }
    return limit;
  }

  CubicSegment _cornerBend({
    required Vec2 start,
    required Vec2 corner,
    required Vec2 end,
  }) {
    const kappa = 0.5523;
    return CubicSegment(
      p0: start,
      c1: start.lerp(corner, kappa),
      c2: end.lerp(corner, kappa),
      p3: end,
    );
  }

  CubicSegment _directSCurve(Vec2 from, Vec2 to) {
    final dx = math.max(12.0, to.x - from.x);
    final delta = math.max(metrics.minSocketTangent, 0.44 * dx);
    return CubicSegment(
      p0: from,
      c1: Vec2(from.x + delta, from.y),
      c2: Vec2(to.x - delta, to.y),
      p3: to,
    );
  }

  (List<CubicSegment>, Vec2) _buildDownwardLocal(RouteRequest req, Vec2 to) {
    final from = req.fromPos;
    final laneX = req.downwardLaneX ?? (from.x + metrics.minSocketTangent);
    final cutY = req.downwardCutY ?? (math.min(from.y, to.y) - 16.0);
    final dropX = req.downwardDropX ?? (to.x - metrics.minSocketTangent);
    final segs = _buildRoundedOrthogonal([
      from,
      Vec2(laneX, from.y),
      Vec2(laneX, cutY),
      Vec2(dropX, cutY),
      Vec2(dropX, to.y),
      to,
    ]);
    return (segs, Vec2((laneX + dropX) / 2, cutY));
  }

  List<CubicSegment> _buildUpwardLocal(Vec2 from, Vec2 to, double rightAlleyX) {
    final alleyX = math.max(rightAlleyX, from.x + metrics.minSocketTangent);
    return _buildRoundedOrthogonal([
      from,
      Vec2(alleyX, from.y),
      Vec2(alleyX, to.y),
      to,
    ]);
  }

  List<WireNoodle> _attachInlineTbLabels(
    List<_TbDraftWire> drafts,
    List<RouteObstacle> obstacles,
  ) {
    final placed = <Rect2D>[];
    final result = <WireNoodle>[];

    for (var i = 0; i < drafts.length; i++) {
      final draft = drafts[i];
      final label = _placeTbLabel(i, drafts, obstacles, placed);
      final (segments, runs) = _connectInlineTbLabel(draft, label);
      result.add(
        WireNoodle(
          id: draft.req.id,
          chainGroupId: draft.req.chainGroupId,
          fromSocketId: draft.req.fromSocketId,
          toSocketId: draft.req.toSocketId,
          color: draft.req.color,
          strokeWidth: draft.req.isStartMarker ? 1.8 : 2.1,
          strokeStyle: draft.req.strokeStyle,
          hasArrowhead: draft.hasArrowhead,
          tipPullback: draft.tipPullback,
          label: label,
          sourceKey: draft.req.sourceKey,
          segments: segments,
          strokeRuns: runs,
        ),
      );
    }
    return result;
  }

  WireLabel? _placeTbLabel(
    int draftIndex,
    List<_TbDraftWire> drafts,
    List<RouteObstacle> obstacles,
    List<Rect2D> placed,
  ) {
    final draft = drafts[draftIndex];
    final text = draft.req.labelText;
    if (text == null || text.trim().isEmpty) return null;

    final (width, height) = metrics.measureWireLabel(text);
    final candidates = _tbLabelCandidates(draft, width);

    var bestCenter = draft.defaultLabelAnchor;
    var bestScore = double.infinity;
    for (final (center, tie) in candidates) {
      final score = _scoreTbLabel(
        center: center,
        width: width,
        height: height,
        tie: tie,
        draftIndex: draftIndex,
        drafts: drafts,
        obstacles: obstacles,
        placed: placed,
      );
      if (score < bestScore) {
        bestScore = score;
        bestCenter = center;
      }
    }
    placed.add(
      Rect2D(
        left: bestCenter.x - width / 2,
        top: bestCenter.y - height / 2,
        width: width,
        height: height,
      ).inflate(3),
    );
    return WireLabel(
      text: text,
      center: bestCenter,
      width: width,
      height: height,
      color: draft.req.color,
    );
  }

  List<(Vec2, double)> _tbLabelCandidates(_TbDraftWire draft, double width) {
    const ts = [0.5, 0.35, 0.65, 0.25, 0.75];
    final seg = _longestHorizontalSegment(draft.segments);
    final result = <(Vec2, double)>[];
    for (final t in ts) {
      result.add((seg.pointAt(t), (t - 0.5).abs() * 20.0));
    }
    result.add((draft.defaultLabelAnchor, 1.0));
    return result;
  }

  CubicSegment _longestHorizontalSegment(List<CubicSegment> segments) {
    CubicSegment? bestHoriz;
    var bestHorizLen = 0.0;
    var longest = segments.first;
    var longestLen = 0.0;
    for (final seg in segments) {
      final dx = (seg.p3.x - seg.p0.x).abs();
      final dy = (seg.p3.y - seg.p0.y).abs();
      final len = seg.approximateLength(samples: 8);
      if (len > longestLen) {
        longestLen = len;
        longest = seg;
      }
      if (dy < 3.0 && dx > bestHorizLen) {
        bestHorizLen = dx;
        bestHoriz = seg;
      }
    }
    return bestHoriz ?? longest;
  }

  double _scoreTbLabel({
    required Vec2 center,
    required double width,
    required double height,
    required double tie,
    required int draftIndex,
    required List<_TbDraftWire> drafts,
    required List<RouteObstacle> obstacles,
    required List<Rect2D> placed,
  }) {
    final rect = Rect2D(
      left: center.x - width / 2,
      top: center.y - height / 2,
      width: width,
      height: height,
    );
    var score = tie;
    for (final p in placed) {
      if (rect.intersects(p)) score += 10_000.0;
    }
    for (final obs in obstacles) {
      if (rect.intersects(obs.rect.inflate(2))) score += 5_000.0;
    }
    final probe = rect.inflate(3);
    for (var j = 0; j < drafts.length; j++) {
      if (j == draftIndex) continue;
      for (final seg in drafts[j].segments) {
        if (seg.intersectsRect(probe, samples: 16)) {
          score += 1_000.0;
          break;
        }
      }
    }
    return score;
  }

  (List<CubicSegment>, List<List<CubicSegment>>?) _connectInlineTbLabel(
    _TbDraftWire draft,
    WireLabel? label,
  ) {
    if (label == null) return (draft.segments, null);
    final pillLeft = Vec2(label.rect.left, label.center.y);
    final pillRight = Vec2(label.rect.right, label.center.y);

    if (draft.isDirectForward) {
      final from = draft.segments.first.p0;
      final to = draft.segments.last.p3;
      if (pillLeft.x > from.x + 12 && to.x > pillRight.x + 12) {
        final d1 = math.max(16.0, 0.46 * (pillLeft.x - from.x));
        final d2 = math.max(16.0, 0.46 * (to.x - pillRight.x));
        final leftCurve = CubicSegment(
          p0: from,
          c1: Vec2(from.x + d1, from.y),
          c2: Vec2(pillLeft.x - d1, pillLeft.y),
          p3: pillLeft,
        );
        final rightCurve = CubicSegment(
          p0: pillRight,
          c1: Vec2(pillRight.x + d2, pillRight.y),
          c2: Vec2(to.x - d2, to.y),
          p3: to,
        );
        return (
          [leftCurve, CubicSegment.line(pillLeft, pillRight), rightCurve],
          [
            [leftCurve],
            [rightCurve],
          ],
        );
      }
    }

    final split = _splitHorizontalSeg(draft.segments, pillLeft, pillRight);
    return (draft.segments, split);
  }

  List<List<CubicSegment>>? _splitHorizontalSeg(
    List<CubicSegment> segments,
    Vec2 pillLeft,
    Vec2 pillRight,
  ) {
    final idx = _findHorizontalSegIdx(segments, pillLeft, pillRight);
    if (idx == null) return null;
    final seg = segments[idx];
    final leftToRight = seg.p0.x <= seg.p3.x;
    final entry = leftToRight ? pillLeft : pillRight;
    final exit = leftToRight ? pillRight : pillLeft;
    final run1 = [
      for (var j = 0; j < idx; j++) segments[j],
      if (seg.p0.distanceTo(entry) > 0.5) CubicSegment.line(seg.p0, entry),
    ];
    final run2 = [
      if (exit.distanceTo(seg.p3) > 0.5) CubicSegment.line(exit, seg.p3),
      for (var j = idx + 1; j < segments.length; j++) segments[j],
    ];
    return [if (run1.isNotEmpty) run1, if (run2.isNotEmpty) run2];
  }

  int? _findHorizontalSegIdx(
    List<CubicSegment> segments,
    Vec2 pillLeft,
    Vec2 pillRight,
  ) {
    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i];
      if ((seg.p0.y - seg.p3.y).abs() >= 2.0) continue;
      if ((seg.p0.y - pillLeft.y).abs() >= 2.0) continue;
      final minX = math.min(seg.p0.x, seg.p3.x);
      final maxX = math.max(seg.p0.x, seg.p3.x);
      if (pillLeft.x >= minX - 1 && pillRight.x <= maxX + 1) return i;
    }
    return null;
  }
}
