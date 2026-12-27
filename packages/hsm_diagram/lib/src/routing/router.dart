import 'dart:math' as math;

import '../layout/metrics.dart';
import '../scene/geometry.dart';
import '../scene/scene.dart';
import 'tracks.dart';

/// Input wire request passed to [WireRouter] for a single container scope.
final class RouteRequest {
  /// Unique wire ID.
  final String id;

  /// Compound PSSM chain group ID.
  final String chainGroupId;

  /// Source socket ID.
  final String fromSocketId;

  /// Destination socket ID.
  final String toSocketId;

  /// Source card ID excluded from obstacle collision tests.
  final String fromCardId;

  /// Destination card ID excluded from obstacle collision tests.
  final String toCardId;

  /// Source anchor point in container-local coordinates.
  final Vec2 fromPos;

  /// Destination anchor point in container-local coordinates.
  final Vec2 toPos;

  /// Rank column index of source (`-1` for West border/alley, `0..R-1` for
  /// columns, `R` for East border).
  final int fromRank;

  /// Rank column index of destination.
  final int toRank;

  /// Stroke color hex string.
  final String color;

  /// Stroke dash style distinguishing external, local, and history wires.
  final WireStrokeStyle strokeStyle;

  /// Whether this wire is a loopback back-edge.
  final bool isBackEdge;

  /// Whether this wire starts at an initial start marker.
  final bool isStartMarker;

  /// Whether this wire targets a top-left header crown initial pin.
  final bool isCrownInitial;

  /// Whether this wire is a short connector from an attached `EntryPoint` pill
  /// into a docked `.any` branch sub-pill.
  final bool isEntrySubStub;

  /// Whether this wire leaves rightward from a parent trigger tray's
  /// downward-local `◎` socket, runs down the inner-right gutter, and cuts
  /// horizontally across an inter-child corridor into a descendant's West
  /// intake.
  final bool isDownwardLocal;

  /// Assigned vertical track X in the owning container's inner-right gutter
  /// when [isDownwardLocal] is `true`.
  final double? downwardLaneX;

  /// Assigned horizontal corridor Y directly above the target child row when
  /// [isDownwardLocal] is `true`.
  final double? downwardCutY;

  /// Assigned local vertical drop X just left of the target child when
  /// [isDownwardLocal] is `true`.
  final double? downwardDropX;

  /// Whether this wire routes inside an ancestor container into an interior
  /// upward-local hollow-ring anchor.
  final bool isUpwardLocal;

  /// Whether this synthetic request routes a container-escaping cross-boundary
  /// wire inside an enclosing container up to its East exit wall (`toPos.x`).
  final bool isContainerEscape;

  /// Whether this synthetic request routes a container-entering cross-boundary
  /// wire inside an enclosing container from its West entry wall (`fromPos.x`)
  /// into a nested target card.
  final bool isContainerEntry;

  /// Whether [toPos] has already been lifted to a child container's West wall
  /// by an inner container-entry suffix (so the outer router must not re-slot
  /// onto an interior intake bar or apply history inset pullback).
  final bool hasEnteredSuffix;

  /// Optional outer-scope directional preference (`true` favors inner-top
  /// corridor, `false` favors inner-bottom corridor) for cross-boundary
  /// container escape/entry detours.
  final bool? preferTopCorridor;

  /// Optional pill label text placed along the wire.
  final String? labelText;

  /// Canonical 1:1 YAML source key for this single wire segment.
  final String? sourceKey;

  /// Creates a [RouteRequest].
  const RouteRequest({
    required this.id,
    required this.chainGroupId,
    required this.fromSocketId,
    required this.toSocketId,
    required this.fromCardId,
    required this.toCardId,
    required this.fromPos,
    required this.toPos,
    required this.fromRank,
    required this.toRank,
    required this.color,
    this.strokeStyle = .solid,
    this.isBackEdge = false,
    this.isStartMarker = false,
    this.isCrownInitial = false,
    this.isEntrySubStub = false,
    this.isDownwardLocal = false,
    this.downwardLaneX,
    this.downwardCutY,
    this.downwardDropX,
    this.isUpwardLocal = false,
    this.isContainerEscape = false,
    this.isContainerEntry = false,
    this.hasEnteredSuffix = false,
    this.preferTopCorridor,
    this.labelText,
    this.sourceKey,
  });

  /// Whether this wire terminates at a West-border `[H]` or `[H*]` socket.
  bool get isHistoryTarget =>
      !hasEnteredSuffix &&
      (toSocketId.startsWith('inH:') || toSocketId.startsWith('inHStar:'));
}

/// An obstacle card box inside a container scope.
final class RouteObstacle {
  /// Card ID of this obstacle.
  final String cardId;

  /// Bounding rectangle in container-local coordinates.
  final Rect2D rect;

  /// Creates a [RouteObstacle].
  const RouteObstacle({required this.cardId, required this.rect});
}

/// Space expansion required to fit all assigned local and outer corridor tracks
/// cleanly.
final class CorridorPlan {
  /// Extra height to reserve above sibling cards for top corridor tracks.
  final double topExtra;

  /// Extra height to reserve below sibling cards for bottom corridor tracks.
  final double bottomExtra;

  /// Extra width to add to each vertical gutter `0..numRanks`.
  final List<double> gutterExtras;

  final Map<String, _DetourChoice> _detours;
  final Map<String, double> _corridorOffsetFromContentTop;
  final Map<String, int> _corridorLayer;
  final List<TrackAssignment> _gutterTracks;

  const CorridorPlan._({
    required this.topExtra,
    required this.bottomExtra,
    required this.gutterExtras,
    required Map<String, _DetourChoice> detours,
    required Map<String, double> corridorOffsetFromContentTop,
    required Map<String, int> corridorLayer,
    required List<TrackAssignment> gutterTracks,
  }) : _detours = detours,
       _corridorOffsetFromContentTop = corridorOffsetFromContentTop,
       _corridorLayer = corridorLayer,
       _gutterTracks = gutterTracks;

  /// Returns the planned corridor Y offset relative to `contentTop` for
  /// [requestId] when it uses the top corridor, or `null` otherwise.
  double? topCorridorOffsetFor(String requestId) {
    final choice = _detours[requestId];
    if (choice == null || !choice.useTopCorridor) return null;
    return _corridorOffsetFromContentTop[requestId];
  }
}

final class _DetourChoice {
  final int srcGutter;
  final int dstGutter;
  final bool useTopCorridor;

  const _DetourChoice({
    required this.srcGutter,
    required this.dstGutter,
    required this.useTopCorridor,
  });
}

final class _DetourCandidate {
  final RouteRequest req;
  final int srcGutter;
  final int dstGutter;
  final double minX;
  final double maxX;
  final double localTop;
  final double localBottom;
  final double topCost;
  final double bottomCost;

  const _DetourCandidate({
    required this.req,
    required this.srcGutter,
    required this.dstGutter,
    required this.minX,
    required this.maxX,
    required this.localTop,
    required this.localBottom,
    required this.topCost,
    required this.bottomCost,
  });

  double get span => maxX - minX;
}

final class _PlacedTrack {
  final double y;
  final double minX;
  final double maxX;

  const _PlacedTrack(this.y, this.minX, this.maxX);
}

final class _DraftWire {
  final RouteRequest req;
  final Vec2 toPos;
  final bool isDirectForward;
  final List<CubicSegment> segments;
  final Vec2 defaultLabelAnchor;
  final bool hasArrowhead;
  final double tipPullback;

  const _DraftWire({
    required this.req,
    required this.toPos,
    required this.isDirectForward,
    required this.segments,
    required this.defaultLabelAnchor,
    required this.hasArrowhead,
    required this.tipPullback,
  });
}

/// Routes container wires using arrowhead-free Blender noodles (keeping
/// directional arrows only on `[*]` crowns and upward `.local` anchors),
/// inline passthrough wire pills, smooth `[H*]` glides, local-obstacle
/// corridors, and crossing-free concentric intake slotting.
final class WireRouter {
  /// Typography and spacing constants.
  final LayoutMetrics metrics;

  static const _topCorridorPad = 32.0;
  static const _bottomCorridorPad = 24.0;
  static const _historyLeftEdgeInset = 9.5;

  /// Creates a [WireRouter].
  const WireRouter({this.metrics = const LayoutMetrics()});

  /// Classifies wires, scores top vs. bottom corridors by midline & crossings,
  /// assigns tight local-obstacle corridor tracks, and computes gutter extras.
  CorridorPlan plan({
    required List<RouteRequest> requests,
    required List<RouteObstacle> obstacles,
    required int rankCount,
    required List<double> gutterBaseX,
    required double contentTop,
    required double contentBottom,
    double topCorridorReserve = 0.0,
  }) {
    final topPad = math.max(_topCorridorPad, topCorridorReserve + 16.0);
    final candidates = <_DetourCandidate>[];
    var hasUpwardLocal = false;
    for (final req in requests) {
      if (req.isUpwardLocal) {
        hasUpwardLocal = true;
        continue;
      }
      if (_canUseDirectPath(req, obstacles)) continue;
      candidates.add(
        _buildDetourCandidate(
          req: req,
          obstacles: obstacles,
          rankCount: rankCount,
          gutterBaseX: gutterBaseX,
          contentTop: contentTop,
          contentBottom: contentBottom,
          topCorridorPad: topPad,
        ),
      );
    }

    final detours = _assignCorridorSides(candidates);
    final (corridorYById, layerById) = _assignLocalCorridorYs(
      candidates: candidates,
      detours: detours,
      obstacles: obstacles,
      topCorridorPad: topPad,
    );

    final gutterIntervals = _collectGutterIntervals(
      candidates: candidates,
      detours: detours,
      corridorYById: corridorYById,
      rankCount: rankCount,
    );
    final gutterTracks = [
      for (final list in gutterIntervals) assignTracks(list),
    ];

    final (topExtra, bottomExtra) = _computeVerticalExtras(
      corridorYById: corridorYById,
      detours: detours,
      contentTop: contentTop,
      contentBottom: contentBottom,
      hasUpwardLocal: hasUpwardLocal,
    );

    return CorridorPlan._(
      topExtra: metrics.snap8Up(topExtra),
      bottomExtra: metrics.snap8Up(bottomExtra),
      gutterExtras: [
        for (var g = 0; g <= rankCount; g++)
          metrics.snap16Up(
            _gutterExtra(g, rankCount, gutterTracks[g].trackCount),
          ),
      ],
      detours: detours,
      corridorOffsetFromContentTop: {
        for (final MapEntry(:key, :value) in corridorYById.entries)
          key: value - contentTop,
      },
      corridorLayer: layerById,
      gutterTracks: gutterTracks,
    );
  }

  /// Emits final C1-smooth [WireNoodle] paths with crossing-free West intake
  /// slotting and crossing-aware mid-wire label placement.
  List<WireNoodle> emit({
    required CorridorPlan plan,
    required List<RouteRequest> requests,
    required List<double> gutterCenterX,
    required double contentTop,
    required double contentBottom,
    Map<String, SocketPort> socketsById = const {},
    List<RouteObstacle> obstacles = const [],
  }) {
    final gutterOrder = _computeConcentricGutterX(
      plan: plan,
      requests: requests,
      gutterCenterX: gutterCenterX,
    );
    final slotTargets = _assignIntakeSlots(
      requests: requests,
      plan: plan,
      socketsById: socketsById,
      gutterXByKey: gutterOrder,
    );

    final drafts = <_DraftWire>[];
    for (final req in requests) {
      final targetPos = slotTargets[req.id] ?? req.toPos;
      final detour = plan._detours[req.id];
      final (segments, labelAnchor) = _emitWireGeometry(
        req: req,
        toPos: targetPos,
        detour: detour,
        plan: plan,
        gutterCenterX: gutterCenterX,
        gutterXByKey: gutterOrder,
        contentTop: contentTop,
        obstacles: obstacles,
      );
      final isDirectForward =
          detour == null &&
          !req.isCrownInitial &&
          !req.isEntrySubStub &&
          !req.isDownwardLocal &&
          !req.isUpwardLocal;
      // Only upward .local interior ancestor rings retain a directional arrow.
      final hasArrowhead = req.isUpwardLocal;
      drafts.add(
        _DraftWire(
          req: req,
          toPos: targetPos,
          isDirectForward: isDirectForward,
          segments: segments,
          defaultLabelAnchor: labelAnchor,
          hasArrowhead: hasArrowhead,
          tipPullback: _tipPullbackFor(req),
        ),
      );
    }

    return _attachInlineLabels(drafts, obstacles);
  }

  double _tipPullbackFor(RouteRequest req) => req.isUpwardLocal ? 5.0 : 0.0;

  (List<CubicSegment>, Vec2) _emitWireGeometry({
    required RouteRequest req,
    required Vec2 toPos,
    required _DetourChoice? detour,
    required CorridorPlan plan,
    required List<double> gutterCenterX,
    required Map<String, double> gutterXByKey,
    required double contentTop,
    required List<RouteObstacle> obstacles,
  }) {
    if (req.isCrownInitial) {
      final segs = _crownInitialSegments(req.fromPos, toPos);
      return (segs, segs.first.pointAt(0.45));
    }
    if (req.isEntrySubStub) {
      final curve = _shortStubCurve(req.fromPos, toPos);
      return ([curve], curve.pointAt(0.5));
    }
    if (req.isDownwardLocal) {
      return _buildDownwardLocalSegments(req, toPos);
    }
    if (req.isUpwardLocal) {
      final segments = _buildUpwardLocalSegments(
        req.fromPos,
        toPos,
        gutterCenterX.last,
      );
      return (segments, segments[2].pointAt(0.5));
    }
    final wallExitX = _sourceWallExitX(req, obstacles);
    if (detour == null) {
      final segs = _directSegments(
        req.fromPos,
        toPos,
        isStartMarker: req.isStartMarker,
        isHistoryTarget: req.isHistoryTarget,
        wallExitX: wallExitX,
      );
      return (segs, segs.last.pointAt(0.5));
    }

    var corridorY =
        contentTop + (plan._corridorOffsetFromContentTop[req.id] ?? -36.0);
    if (req.fromSocketId.startsWith('histH') &&
        detour.useTopCorridor &&
        req.fromPos.y < corridorY) {
      corridorY = req.fromPos.y;
    }
    final effectiveFromX = wallExitX ?? req.fromPos.x;
    var srcX = gutterXByKey['${req.id}:src'] ?? gutterCenterX[detour.srcGutter];
    if (!req.isContainerEscape && srcX - effectiveFromX > 76) {
      final track = plan._gutterTracks[detour.srcGutter].trackOf(
        '${req.id}:src',
      );
      srcX = effectiveFromX + metrics.minSocketTangent + track * 8;
    }
    final dstX =
        gutterXByKey['${req.id}:dst'] ?? gutterCenterX[detour.dstGutter];

    if (req.isContainerEscape) {
      final safeSrcX = math.max(srcX, req.fromPos.x + 14.0);
      final exitX = math.max(req.toPos.x, safeSrcX + 12.0);
      final segments = _buildRoundedOrthogonal([
        req.fromPos,
        Vec2(safeSrcX, req.fromPos.y),
        Vec2(safeSrcX, corridorY),
        Vec2(exitX, corridorY),
      ]);
      return (segments, Vec2((safeSrcX + exitX) / 2, corridorY));
    }

    if (req.isContainerEntry) {
      final endTarget = req.isHistoryTarget
          ? Vec2(toPos.x - _historyLeftEdgeInset, toPos.y)
          : toPos;
      final safeDstX = math.min(dstX, endTarget.x - 14.0);
      final entryX = math.min(req.fromPos.x, safeDstX - 12.0);
      final segments = _buildRoundedOrthogonal([
        Vec2(entryX, corridorY),
        Vec2(safeDstX, corridorY),
        Vec2(safeDstX, endTarget.y),
        endTarget,
      ]);
      return (segments, Vec2((entryX + safeDstX) / 2, corridorY));
    }

    final dstHalfTracks = _countSameHalfDstTracks(plan, detour);
    final segments = _buildDetourSegments(
      req: req,
      from: req.fromPos,
      to: toPos,
      srcAlleyX: srcX,
      dstAlleyX: dstX,
      corridorY: corridorY,
      dstGutterTrackCount: dstHalfTracks,
      obstacles: obstacles,
      minSrcExitX: effectiveFromX,
    );
    return (segments, Vec2((srcX + dstX) / 2, corridorY));
  }

  /// Emits a gentle West-to-East horizontal-tangent S-curve connecting the
  /// green `[*]` origin dot on the left of a card's title header into its West
  /// header pin (arrowhead-free Blender flow).
  List<CubicSegment> _crownInitialSegments(Vec2 from, Vec2 to) {
    final dx = math.max(8.0, to.x - from.x);
    final d = dx * 0.52;
    return [
      CubicSegment(
        p0: from,
        c1: Vec2(from.x + d, from.y),
        c2: Vec2(to.x - d, to.y),
        p3: to,
      ),
    ];
  }

  /// Returns `obs.rect.right` when [req] leaves from an inset East socket
  /// inside its owning container (such as a composite parent trigger tray with
  /// an inner-right gutter) so outward wires punch straight horizontally past
  /// the container wall before turning or curving.
  double? _sourceWallExitX(RouteRequest req, List<RouteObstacle> obstacles) {
    if (req.isDownwardLocal ||
        req.isUpwardLocal ||
        req.isContainerEscape ||
        req.isContainerEntry ||
        req.isStartMarker ||
        req.isCrownInitial ||
        req.isEntrySubStub) {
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

  /// Emits a direct horizontal-tangent S-curve; West `[H]`/`[H*]` targets tuck
  /// seamlessly at 90 degrees into the left border of the `[H]`/`[H*]` box.
  List<CubicSegment> _directSegments(
    Vec2 from,
    Vec2 to, {
    required bool isStartMarker,
    required bool isHistoryTarget,
    double? wallExitX,
  }) {
    final leadIn = wallExitX != null && wallExitX > from.x + 0.5
        ? CubicSegment.line(from, Vec2(wallExitX, from.y))
        : null;
    final curveStart = leadIn?.p3 ?? from;
    if (!isHistoryTarget) {
      return [
        ?leadIn,
        _directSCurve(curveStart, to, isStartMarker: isStartMarker),
      ];
    }
    final edge = Vec2(to.x - _historyLeftEdgeInset, to.y);
    final dx = math.max(16.0, edge.x - curveStart.x);
    final delta = math.max(32.0, 0.44 * dx);
    return [
      ?leadIn,
      CubicSegment(
        p0: curveStart,
        c1: Vec2(curveStart.x + delta, curveStart.y),
        c2: Vec2(edge.x - delta, edge.y),
        p3: edge,
      ),
    ];
  }

  /// Routes a downward `local` wire strictly inside its owning container:
  /// exits rightward from the top parent trigger tray into its assigned
  /// inner-right gutter lane, drops to the horizontal corridor directly above
  /// the target child row, cuts right-to-left across the gap, drops in the
  /// child's immediate left margin, and hooks rightward into the child's West
  /// intake bar.
  (List<CubicSegment>, Vec2) _buildDownwardLocalSegments(
    RouteRequest req,
    Vec2 to,
  ) {
    final from = req.fromPos;
    final laneX = req.downwardLaneX ?? (from.x + metrics.minSocketTangent);
    final cutY = req.downwardCutY ?? (math.min(from.y, to.y) - 16.0);
    final dropX = req.downwardDropX ?? (to.x - metrics.minSocketTangent);

    final segments = _buildRoundedOrthogonal([
      from,
      Vec2(laneX, from.y),
      Vec2(laneX, cutY),
      Vec2(dropX, cutY),
      Vec2(dropX, to.y),
      to,
    ]);
    return (segments, Vec2((laneX + dropX) / 2, cutY));
  }

  /// Converts an orthogonal waypoint polyline into C1-continuous cubic
  /// segments with quarter-circle corner fillets.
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
      final r = _bendRadius(lenA * 0.48, lenB * 0.48);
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

  /// Routes an upward `local` wire strictly inside the ancestor container into
  /// the interior hollow-ring wall anchor using symmetric C1 circular bends.
  List<CubicSegment> _buildUpwardLocalSegments(
    Vec2 from,
    Vec2 to,
    double rightAlleyX,
  ) {
    final alleyX = math.max(rightAlleyX, from.x + metrics.minSocketTangent);
    final dy = (from.y - to.y).abs();
    final dx = (alleyX - to.x).abs();
    final r = _bendRadius(dy * 0.45, math.min(alleyX - from.x, dx * 0.45));
    final segments = <CubicSegment>[];

    final pExitTurnStart = Vec2(alleyX - r, from.y);
    if (pExitTurnStart.x - from.x > 0.5) {
      segments.add(CubicSegment.line(from, pExitTurnStart));
    }
    final pExitEnd = Vec2(alleyX, from.y - r);
    segments.add(
      _cornerBend(
        start: pExitTurnStart,
        corner: Vec2(alleyX, from.y),
        end: pExitEnd,
      ),
    );

    final pTurnStart = Vec2(alleyX, to.y + r);
    if (pExitEnd.y - pTurnStart.y > 0.5) {
      segments.add(CubicSegment.line(pExitEnd, pTurnStart));
    }

    final pTurnEnd = Vec2(alleyX - r, to.y);
    segments.add(
      _cornerBend(start: pTurnStart, corner: Vec2(alleyX, to.y), end: pTurnEnd),
    );

    if (pTurnEnd.x - to.x > 0.5) {
      segments.add(CubicSegment.line(pTurnEnd, to));
    }
    return segments;
  }

  /// Assigns concentric vertical gutter X coordinates per `(gutter, half)` so
  /// outer corridor layers wrap cleanly around inner layers at every corner and
  /// `src`/`dst` legs sharing a gutter never stack.
  Map<String, double> _computeConcentricGutterX({
    required CorridorPlan plan,
    required List<RouteRequest> requests,
    required List<double> gutterCenterX,
  }) {
    final topLanes = <int, List<(RouteRequest req, bool isSrc)>>{};
    final botLanes = <int, List<(RouteRequest req, bool isSrc)>>{};
    for (final req in requests) {
      final detour = plan._detours[req.id];
      if (detour == null) continue;
      final map = detour.useTopCorridor ? topLanes : botLanes;
      if (!req.isContainerEntry) {
        (map[detour.srcGutter] ??= []).add((req, true));
      }
      if (!req.isContainerEscape) {
        (map[detour.dstGutter] ??= []).add((req, false));
      }
    }

    final result = <String, double>{};
    for (final map in [topLanes, botLanes]) {
      for (final MapEntry(key: gutter, value: entries) in map.entries) {
        _assignHalfGutterLanes(
          entries: entries,
          center: gutterCenterX[gutter],
          plan: plan,
          out: result,
        );
      }
    }
    return result;
  }

  void _assignHalfGutterLanes({
    required List<(RouteRequest req, bool isSrc)> entries,
    required double center,
    required CorridorPlan plan,
    required Map<String, double> out,
  }) {
    if (entries.length == 1) {
      final (req, isSrc) = entries.first;
      out['${req.id}:${isSrc ? 'src' : 'dst'}'] = center;
      return;
    }
    final sorted = [...entries]
      ..sort(
        (a, b) =>
            _gutterLaneSortKey(a, plan).compareTo(_gutterLaneSortKey(b, plan)),
      );
    final mid = (sorted.length - 1) / 2.0;
    for (var i = 0; i < sorted.length; i++) {
      final (req, isSrc) = sorted[i];
      out['${req.id}:${isSrc ? 'src' : 'dst'}'] =
          center + (i - mid) * metrics.trackSpacing;
    }
  }

  double _gutterLaneSortKey(
    (RouteRequest req, bool isSrc) entry,
    CorridorPlan plan,
  ) {
    final (req, isSrc) = entry;
    final detour = plan._detours[req.id]!;
    final layer = (plan._corridorLayer[req.id] ?? 0).toDouble();
    final goesRight = detour.dstGutter > detour.srcGutter;
    if (isSrc) {
      // Source legs sit left of destination legs in shared gutters; outer
      // layers wrap outside based on horizontal turn direction.
      return -1000.0 + (goesRight ? -layer : layer) * 10.0;
    }
    // Destination legs wrap concentrically: loopbacks (from right) put outer
    // layers leftmost; forward wires (from left) put outer layers rightmost.
    return 1000.0 + (goesRight ? layer : -layer) * 10.0;
  }

  /// Sorts West intake fan-in bar slots by actual vertical lane X (`dstX`) so
  /// top-corridor, direct, and bottom-corridor stubs never cross.
  Map<String, Vec2> _assignIntakeSlots({
    required List<RouteRequest> requests,
    required CorridorPlan plan,
    required Map<String, SocketPort> socketsById,
    required Map<String, double> gutterXByKey,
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
    for (final MapEntry(key: socketId, value: incoming) in grouped.entries) {
      final sock = socketsById[socketId]!;
      incoming.sort(
        (a, b) => _intakeOrderKey(
          a,
          plan,
          gutterXByKey,
        ).compareTo(_intakeOrderKey(b, plan, gutterXByKey)),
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

  /// Guaranteed non-crossing intake slot order:
  /// - Top corridor: larger `dstX` (closer to card) -> topmost slot.
  /// - Direct horizontal wires: middle slots sorted ascending by `fromPos.y`.
  /// - Bottom corridor: smaller `dstX` (leftmost) -> upper bottom slot;
  ///   larger `dstX` (closer to card) -> bottommost slot.
  double _intakeOrderKey(
    RouteRequest req,
    CorridorPlan plan,
    Map<String, double> gutterXByKey,
  ) {
    if (req.isDownwardLocal) {
      final dropX = req.downwardDropX ?? req.fromPos.x;
      return -100_000.0 - dropX;
    }
    final detour = plan._detours[req.id];
    if (detour == null) return req.fromPos.y;
    final dstX = gutterXByKey['${req.id}:dst'] ?? 0.0;
    if (detour.useTopCorridor) {
      return -100_000.0 - dstX;
    }
    return 100_000.0 + dstX;
  }

  bool _canUseDirectPath(RouteRequest req, List<RouteObstacle> obstacles) {
    if (req.isContainerEscape || req.isContainerEntry) return false;
    if (req.isCrownInitial ||
        req.isEntrySubStub ||
        req.isDownwardLocal ||
        req.isUpwardLocal) {
      return true;
    }
    if (req.isBackEdge) return false;
    final wallExitX = _sourceWallExitX(req, obstacles);
    final curveOriginX = wallExitX ?? req.fromPos.x;
    final dx = req.toPos.x - curveOriginX;
    if (req.isStartMarker && dx > 4) return true;
    if (dx <= metrics.minSocketTangent) return false;

    final segments = _directSegments(
      req.fromPos,
      req.toPos,
      isStartMarker: req.isStartMarker,
      isHistoryTarget: req.isHistoryTarget,
      wallExitX: wallExitX,
    );
    for (final obstacle in obstacles) {
      if (obstacle.cardId == req.fromCardId ||
          obstacle.cardId == req.toCardId) {
        continue;
      }
      final inflated = obstacle.rect.inflate(6);
      for (final seg in segments) {
        if (seg.intersectsRect(inflated)) return false;
      }
    }
    return true;
  }

  _DetourCandidate _buildDetourCandidate({
    required RouteRequest req,
    required List<RouteObstacle> obstacles,
    required int rankCount,
    required List<double> gutterBaseX,
    required double contentTop,
    required double contentBottom,
    required double topCorridorPad,
  }) {
    final srcGutter = _sourceGutter(req.fromRank, rankCount);
    final dstGutter = _targetGutter(req.toRank, rankCount);
    final srcX = req.isContainerEntry ? req.fromPos.x : gutterBaseX[srcGutter];
    final dstX = req.isContainerEscape ? req.toPos.x : gutterBaseX[dstGutter];
    final minX = math.min(srcX, dstX);
    final maxX = math.max(srcX, dstX);

    final (localTop, localBottom) = _obstacleSliceBounds(
      minX: minX,
      maxX: maxX,
      obstacles: obstacles,
      fallbackTop: contentTop,
      fallbackBottom: contentBottom,
    );

    final topY = _desiredCorridorY(
      req: req,
      useTop: true,
      localTop: localTop,
      localBottom: localBottom,
      topCorridorPad: topCorridorPad,
    );
    final bottomY = _desiredCorridorY(
      req: req,
      useTop: false,
      localTop: localTop,
      localBottom: localBottom,
      topCorridorPad: topCorridorPad,
    );

    final midY = (contentTop + contentBottom) / 2;
    final anchorY = req.isContainerEntry ? req.toPos.y : req.fromPos.y;
    final midlineBias = (anchorY - midY) * 1.4;
    final double rawTop;
    final double rawBottom;
    if (req.isContainerEscape) {
      rawTop = (req.fromPos.y - topY).abs();
      rawBottom = (req.fromPos.y - bottomY).abs();
    } else if (req.isContainerEntry) {
      rawTop = (req.toPos.y - topY).abs();
      rawBottom = (req.toPos.y - bottomY).abs();
    } else {
      rawTop = (req.fromPos.y - topY).abs() + (req.toPos.y - topY).abs();
      rawBottom =
          (req.fromPos.y - bottomY).abs() + (req.toPos.y - bottomY).abs();
    }

    var topCost = rawTop + math.max(0.0, midlineBias);
    var bottomCost = rawBottom + math.max(0.0, -midlineBias);
    if (req.preferTopCorridor == true) {
      topCost -= 140.0;
    } else if (req.preferTopCorridor == false) {
      bottomCost -= 140.0;
    }

    return _DetourCandidate(
      req: req,
      srcGutter: srcGutter,
      dstGutter: dstGutter,
      minX: minX,
      maxX: maxX,
      localTop: localTop,
      localBottom: localBottom,
      topCost: topCost,
      bottomCost: bottomCost,
    );
  }

  /// Computes the tight vertical `[minTop, maxBottom]` envelope over only the
  /// obstacles horizontally overlapping `(minX, maxX)`.
  (double, double) _obstacleSliceBounds({
    required double minX,
    required double maxX,
    required List<RouteObstacle> obstacles,
    required double fallbackTop,
    required double fallbackBottom,
  }) {
    var top = double.infinity;
    var bottom = -double.infinity;
    for (final obs in obstacles) {
      if (obs.rect.right > minX + 2 && obs.rect.left < maxX - 2) {
        if (obs.rect.top < top) top = obs.rect.top;
        if (obs.rect.bottom > bottom) bottom = obs.rect.bottom;
      }
    }
    if (!top.isFinite || !bottom.isFinite) {
      return (fallbackTop, fallbackBottom);
    }
    return (top, bottom);
  }

  /// Returns the natural horizontal corridor Y for [req] over its local
  /// obstacle slice, honoring direct line-of-sight when the target or source
  /// socket already clears all intermediate obstacles.
  double _desiredCorridorY({
    required RouteRequest req,
    required bool useTop,
    required double localTop,
    required double localBottom,
    required double topCorridorPad,
  }) {
    final isForward =
        !req.isBackEdge &&
        !req.isContainerEscape &&
        !req.isContainerEntry &&
        req.toPos.x > req.fromPos.x;
    if (useTop) {
      final clearTop = localTop - topCorridorPad;
      if (isForward && req.toPos.y <= localTop - 16) {
        return req.toPos.y;
      }
      if (isForward && req.fromPos.y <= localTop - 16) {
        return req.fromPos.y;
      }
      return clearTop;
    }
    final clearBottom = localBottom + _bottomCorridorPad;
    if (isForward && req.toPos.y >= localBottom + 16) {
      return req.toPos.y;
    }
    return clearBottom;
  }

  int _countSameHalfDstTracks(CorridorPlan plan, _DetourChoice target) {
    var count = 0;
    for (final choice in plan._detours.values) {
      if (choice.dstGutter == target.dstGutter &&
          choice.useTopCorridor == target.useTopCorridor) {
        count++;
      }
    }
    return count;
  }

  (Map<String, double>, Map<String, int>) _assignLocalCorridorYs({
    required List<_DetourCandidate> candidates,
    required Map<String, _DetourChoice> detours,
    required List<RouteObstacle> obstacles,
    required double topCorridorPad,
  }) {
    final sorted = [...candidates]..sort((a, b) => a.span.compareTo(b.span));
    final placed = <_PlacedTrack>[];
    final yById = <String, double>{};
    final layerById = <String, int>{};

    for (final cand in sorted) {
      final choice = detours[cand.req.id]!;
      var y = _desiredCorridorY(
        req: cand.req,
        useTop: choice.useTopCorridor,
        localTop: cand.localTop,
        localBottom: cand.localBottom,
        topCorridorPad: topCorridorPad,
      );
      final dir = choice.useTopCorridor ? -1.0 : 1.0;
      var layer = 0;
      while (_corridorConflicts(y, cand.minX, cand.maxX, placed, obstacles)) {
        y += dir * metrics.trackSpacing;
        layer++;
      }
      placed.add(_PlacedTrack(y, cand.minX, cand.maxX));
      yById[cand.req.id] = y;
      layerById[cand.req.id] = layer;
    }
    return (yById, layerById);
  }

  bool _corridorConflicts(
    double y,
    double minX,
    double maxX,
    List<_PlacedTrack> placed,
    List<RouteObstacle> obstacles,
  ) {
    for (final p in placed) {
      final xOverlap = minX < p.maxX - 2 && maxX > p.minX + 2;
      if (xOverlap && (y - p.y).abs() < metrics.trackSpacing - 0.5) {
        return true;
      }
    }
    for (final obs in obstacles) {
      final xOverlap = minX < obs.rect.right - 2 && maxX > obs.rect.left + 2;
      if (xOverlap && y >= obs.rect.top - 10 && y <= obs.rect.bottom + 10) {
        return true;
      }
    }
    return false;
  }

  List<List<TrackInterval>> _collectGutterIntervals({
    required List<_DetourCandidate> candidates,
    required Map<String, _DetourChoice> detours,
    required Map<String, double> corridorYById,
    required int rankCount,
  }) {
    final lists = [for (var g = 0; g <= rankCount; g++) <TrackInterval>[]];
    for (final cand in candidates) {
      final choice = detours[cand.req.id]!;
      final cy = corridorYById[cand.req.id]!;
      if (!cand.req.isContainerEntry && (cand.req.fromPos.y - cy).abs() > 2.0) {
        lists[choice.srcGutter].add(
          TrackInterval(id: '${cand.req.id}:src', a: cand.req.fromPos.y, b: cy),
        );
      }
      if (!cand.req.isContainerEscape && (cand.req.toPos.y - cy).abs() > 2.0) {
        lists[choice.dstGutter].add(
          TrackInterval(id: '${cand.req.id}:dst', a: cy, b: cand.req.toPos.y),
        );
      }
    }
    return lists;
  }

  (double, double) _computeVerticalExtras({
    required Map<String, double> corridorYById,
    required Map<String, _DetourChoice> detours,
    required double contentTop,
    required double contentBottom,
    required bool hasUpwardLocal,
  }) {
    var topExtra = hasUpwardLocal ? 28.0 : 0.0;
    var bottomExtra = 0.0;
    for (final MapEntry(key: id, value: y) in corridorYById.entries) {
      if (detours[id]!.useTopCorridor) {
        topExtra = math.max(topExtra, contentTop - y + 18.0);
      } else {
        bottomExtra = math.max(bottomExtra, y - contentBottom + 18.0);
      }
    }
    return (topExtra, bottomExtra);
  }

  Map<String, _DetourChoice> _assignCorridorSides(
    List<_DetourCandidate> candidates,
  ) {
    if (candidates.isEmpty) return const {};
    if (candidates.length <= 10) return _assignCorridorsExact(candidates);
    return _assignCorridorsGreedy(candidates);
  }

  Map<String, _DetourChoice> _assignCorridorsExact(
    List<_DetourCandidate> candidates,
  ) {
    final count = candidates.length;
    final totalMasks = 1 << count;
    var bestMask = 0;
    var bestScore = double.infinity;

    for (var mask = 0; mask < totalMasks; mask++) {
      final score = _scoreCorridorMask(candidates, mask);
      if (score < bestScore) {
        bestScore = score;
        bestMask = mask;
      }
    }

    return {
      for (var i = 0; i < count; i++)
        candidates[i].req.id: _DetourChoice(
          srcGutter: candidates[i].srcGutter,
          dstGutter: candidates[i].dstGutter,
          useTopCorridor: (bestMask & (1 << i)) != 0,
        ),
    };
  }

  double _scoreCorridorMask(List<_DetourCandidate> candidates, int mask) {
    var score = 0.0;
    final count = candidates.length;
    for (var i = 0; i < count; i++) {
      final useTopI = (mask & (1 << i)) != 0;
      score += useTopI ? candidates[i].topCost : candidates[i].bottomCost;
      for (var j = i + 1; j < count; j++) {
        final useTopJ = (mask & (1 << j)) != 0;
        if (useTopI == useTopJ && _staggers(candidates[i], candidates[j])) {
          score += 220.0;
        }
      }
    }
    return score;
  }

  Map<String, _DetourChoice> _assignCorridorsGreedy(
    List<_DetourCandidate> candidates,
  ) {
    final topChosen = <_DetourCandidate>[];
    final bottomChosen = <_DetourCandidate>[];
    final result = <String, _DetourChoice>{};

    for (final cand in candidates) {
      final topPenalty = _countStaggers(cand, topChosen) * 220.0;
      final bottomPenalty = _countStaggers(cand, bottomChosen) * 220.0;
      final useTop =
          cand.topCost + topPenalty <= cand.bottomCost + bottomPenalty;
      if (useTop) {
        topChosen.add(cand);
      } else {
        bottomChosen.add(cand);
      }
      result[cand.req.id] = _DetourChoice(
        srcGutter: cand.srcGutter,
        dstGutter: cand.dstGutter,
        useTopCorridor: useTop,
      );
    }
    return result;
  }

  int _countStaggers(_DetourCandidate cand, List<_DetourCandidate> others) {
    var count = 0;
    for (final other in others) {
      if (_staggers(cand, other)) count++;
    }
    return count;
  }

  bool _staggers(_DetourCandidate a, _DetourCandidate b) {
    const eps = 2.0;
    final aBeforeB =
        a.minX + eps < b.minX && b.minX + eps < a.maxX && a.maxX + eps < b.maxX;
    final bBeforeA =
        b.minX + eps < a.minX && a.minX + eps < b.maxX && b.maxX + eps < a.maxX;
    return aBeforeB || bBeforeA;
  }

  CubicSegment _shortStubCurve(Vec2 from, Vec2 to) {
    final dx = math.max(8.0, (to.x - from.x) * 0.55);
    return CubicSegment(
      p0: from,
      c1: Vec2(from.x + dx, from.y),
      c2: Vec2(to.x - dx, to.y),
      p3: to,
    );
  }

  CubicSegment _directSCurve(Vec2 from, Vec2 to, {bool isStartMarker = false}) {
    final dx = to.x - from.x;
    final delta = isStartMarker && dx < 60
        ? math.max(14.0, dx * 0.46)
        : math.max(metrics.minSocketTangent, 0.42 * dx);
    return CubicSegment(
      p0: from,
      c1: Vec2(from.x + delta, from.y),
      c2: Vec2(to.x - delta, to.y),
      p3: to,
    );
  }

  int _sourceGutter(int fromRank, int rankCount) {
    if (fromRank < 0) return 0;
    if (fromRank >= rankCount) return rankCount;
    return fromRank + 1;
  }

  int _targetGutter(int toRank, int rankCount) {
    if (toRank < 0) return 0;
    if (toRank > rankCount) return rankCount;
    return toRank;
  }

  double _gutterExtra(int gutterIndex, int rankCount, int trackCount) {
    if (trackCount <= 0) return 0;
    if (gutterIndex == 0) {
      // Keep outer-left loopback lanes strictly left of West-to-East [*] pins.
      final needed = 48.0 + (trackCount - 1) * metrics.trackSpacing;
      return math.max(0.0, needed - 20.0);
    }
    final needed =
        metrics.minSocketTangent * 1.4 +
        (trackCount - 1) * metrics.trackSpacing;
    final isOuter = gutterIndex == rankCount;
    final baseAvailable = isOuter ? 24.0 : metrics.rankGap - 24.0;
    return math.max(0.0, needed - baseAvailable);
  }

  List<CubicSegment> _buildDetourSegments({
    required RouteRequest req,
    required Vec2 from,
    required Vec2 to,
    required double srcAlleyX,
    required double dstAlleyX,
    required double corridorY,
    required int dstGutterTrackCount,
    required List<RouteObstacle> obstacles,
    double? minSrcExitX,
  }) {
    final endTarget = req.isHistoryTarget
        ? Vec2(to.x - _historyLeftEdgeInset, to.y)
        : to;
    final safeSrcX = math.max(
      srcAlleyX,
      math.max(from.x, minSrcExitX ?? from.x) + metrics.minSocketTangent,
    );
    final safeDstX = math.min(
      dstAlleyX,
      endTarget.x - metrics.minSocketTangent,
    );
    final horizSpan = (safeDstX - safeSrcX).abs();
    final sx = safeDstX >= safeSrcX ? 1.0 : -1.0;

    final segments = <CubicSegment>[];
    final horizStart = _appendDetourDeparture(
      segments: segments,
      from: from,
      safeSrcX: safeSrcX,
      corridorY: corridorY,
      sx: sx,
      horizSpan: horizSpan,
    );

    final smoothLanding = _trySmoothForwardLanding(
      req: req,
      horizStart: horizStart,
      endTarget: endTarget,
      corridorY: corridorY,
      safeSrcX: safeSrcX,
      safeDstX: safeDstX,
      dstGutterTrackCount: dstGutterTrackCount,
      obstacles: obstacles,
    );
    if (smoothLanding != null) {
      segments.addAll(smoothLanding);
    } else {
      _appendDetourArrival(
        segments: segments,
        horizStart: horizStart,
        endTarget: endTarget,
        safeDstX: safeDstX,
        corridorY: corridorY,
        sx: sx,
        horizSpan: horizSpan,
      );
    }

    return segments;
  }

  Vec2 _appendDetourDeparture({
    required List<CubicSegment> segments,
    required Vec2 from,
    required double safeSrcX,
    required double corridorY,
    required double sx,
    required double horizSpan,
  }) {
    final dy1 = corridorY - from.y;
    if (dy1.abs() < 1.5 && sx > 0) {
      return from;
    }
    final sy1 = dy1 >= 0 ? 1.0 : -1.0;
    final ry1 = _bendRadius(dy1.abs() * 0.46, safeSrcX - from.x);
    final rCorner1 = _bendRadius(dy1.abs() * 0.46, horizSpan * 0.46);

    final pCornerStart = Vec2(safeSrcX - ry1, from.y);
    if (pCornerStart.x - from.x > 0.5) {
      segments.add(CubicSegment.line(from, pCornerStart));
    }
    final pAlleyStart = Vec2(safeSrcX, from.y + sy1 * ry1);
    segments.add(
      _cornerBend(
        start: pCornerStart,
        corner: Vec2(safeSrcX, from.y),
        end: pAlleyStart,
      ),
    );

    final pTurn1Start = Vec2(safeSrcX, corridorY - sy1 * rCorner1);
    if ((pTurn1Start.y - pAlleyStart.y).abs() > 0.5) {
      segments.add(CubicSegment.line(pAlleyStart, pTurn1Start));
    }

    final pTurn1End = Vec2(safeSrcX + sx * rCorner1, corridorY);
    segments.add(
      _cornerBend(
        start: pTurn1Start,
        corner: Vec2(safeSrcX, corridorY),
        end: pTurn1End,
      ),
    );
    return pTurn1End;
  }

  /// For forward skip-rank wires whose destination gutter is uncontested,
  /// replaces the abrupt 90-degree vertical drop with a wide, gentle S-curve
  /// starting as early as safely possible over the final intermediate obstacle.
  List<CubicSegment>? _trySmoothForwardLanding({
    required RouteRequest req,
    required Vec2 horizStart,
    required Vec2 endTarget,
    required double corridorY,
    required double safeSrcX,
    required double safeDstX,
    required int dstGutterTrackCount,
    required List<RouteObstacle> obstacles,
  }) {
    if (req.isBackEdge || safeDstX <= safeSrcX + 20) return null;
    if ((endTarget.y - corridorY).abs() < 1.5) {
      return [CubicSegment.line(horizStart, endTarget)];
    }
    if (dstGutterTrackCount > 1) return null;

    final lastRight = _lastObstacleRightX(
      req: req,
      safeSrcX: safeSrcX,
      endX: endTarget.x,
      obstacles: obstacles,
    );
    if ((endTarget.y - corridorY).abs() > 160) return null;

    final earlyStart = math.max(horizStart.x, lastRight - 24);
    final lateStart = math.max(horizStart.x, lastRight + 8);
    for (final startX in [earlyStart, lateStart]) {
      final landing = _buildGlideIfClear(
        horizStart: horizStart,
        startX: startX,
        corridorY: corridorY,
        endTarget: endTarget,
        req: req,
        obstacles: obstacles,
      );
      if (landing != null) return landing;
    }
    return null;
  }

  List<CubicSegment>? _buildGlideIfClear({
    required Vec2 horizStart,
    required double startX,
    required double corridorY,
    required Vec2 endTarget,
    required RouteRequest req,
    required List<RouteObstacle> obstacles,
  }) {
    final dx = endTarget.x - startX;
    if (dx < 44) return null;
    final sStart = Vec2(startX, corridorY);
    final delta = math.max(36.0, 0.48 * dx);
    final sBend = CubicSegment(
      p0: sStart,
      c1: Vec2(startX + delta, corridorY),
      c2: Vec2(endTarget.x - delta, endTarget.y),
      p3: endTarget,
    );
    if (_segmentHitsOtherObstacle(sBend, req, obstacles)) return null;
    return [
      if (startX - horizStart.x > 0.5) CubicSegment.line(horizStart, sStart),
      sBend,
    ];
  }

  double _lastObstacleRightX({
    required RouteRequest req,
    required double safeSrcX,
    required double endX,
    required List<RouteObstacle> obstacles,
  }) {
    var right = safeSrcX;
    for (final obs in obstacles) {
      if (obs.cardId == req.fromCardId || obs.cardId == req.toCardId) continue;
      if (obs.rect.right > safeSrcX + 2 && obs.rect.left < endX - 16) {
        right = math.max(right, obs.rect.right);
      }
    }
    return right;
  }

  bool _segmentHitsOtherObstacle(
    CubicSegment segment,
    RouteRequest req,
    List<RouteObstacle> obstacles,
  ) {
    for (final obs in obstacles) {
      if (obs.cardId == req.fromCardId || obs.cardId == req.toCardId) continue;
      if (segment.intersectsRect(obs.rect.inflate(5))) return true;
    }
    return false;
  }

  void _appendDetourArrival({
    required List<CubicSegment> segments,
    required Vec2 horizStart,
    required Vec2 endTarget,
    required double safeDstX,
    required double corridorY,
    required double sx,
    required double horizSpan,
  }) {
    final dy2 = endTarget.y - corridorY;
    if (dy2.abs() < 1.5 && sx > 0) {
      if ((endTarget.x - horizStart.x).abs() > 0.5) {
        segments.add(CubicSegment.line(horizStart, endTarget));
      }
      return;
    }

    final sy2 = dy2 >= 0 ? 1.0 : -1.0;
    final ry2 = _bendRadius(dy2.abs() * 0.46, endTarget.x - safeDstX);
    final rCorner2 = _bendRadius(dy2.abs() * 0.46, horizSpan * 0.46);

    final pTurn2Start = Vec2(safeDstX - sx * rCorner2, corridorY);
    if ((pTurn2Start.x - horizStart.x).abs() > 0.5) {
      segments.add(CubicSegment.line(horizStart, pTurn2Start));
    }

    final pTurn2End = Vec2(safeDstX, corridorY + sy2 * rCorner2);
    segments.add(
      _cornerBend(
        start: pTurn2Start,
        corner: Vec2(safeDstX, corridorY),
        end: pTurn2End,
      ),
    );

    final pEntryStart = Vec2(safeDstX, endTarget.y - sy2 * ry2);
    if ((pEntryStart.y - pTurn2End.y).abs() > 0.5) {
      segments.add(CubicSegment.line(pTurn2End, pEntryStart));
    }

    final pEntryCornerEnd = Vec2(safeDstX + ry2, endTarget.y);
    segments.add(
      _cornerBend(
        start: pEntryStart,
        corner: Vec2(safeDstX, endTarget.y),
        end: pEntryCornerEnd,
      ),
    );
    if (endTarget.x - pEntryCornerEnd.x > 0.5) {
      segments.add(CubicSegment.line(pEntryCornerEnd, endTarget));
    }
  }

  /// Connects each wire's `[guard] / action` pill inline so forward S-curves
  /// enter `pill.leftCenter` and exit `pill.rightCenter` horizontally, and flat
  /// horizontal corridor lines split squarely at the pill boundaries.
  List<WireNoodle> _attachInlineLabels(
    List<_DraftWire> drafts,
    List<RouteObstacle> obstacles,
  ) {
    final placedLabels = <Rect2D>[];
    final result = <WireNoodle>[];

    for (var i = 0; i < drafts.length; i++) {
      final draft = drafts[i];
      final label = _placeBestWireLabel(
        draftIndex: i,
        drafts: drafts,
        obstacles: obstacles,
        placedLabels: placedLabels,
      );
      final (segments, strokeRuns) = _connectInlineLabel(draft, label);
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
          strokeRuns: strokeRuns,
        ),
      );
    }
    return result;
  }

  (List<CubicSegment>, List<List<CubicSegment>>?) _connectInlineLabel(
    _DraftWire draft,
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

    final split = _splitHorizontalRunAtPill(
      draft.segments,
      pillLeft,
      pillRight,
    );
    return (draft.segments, split);
  }

  List<List<CubicSegment>>? _splitHorizontalRunAtPill(
    List<CubicSegment> segments,
    Vec2 pillLeft,
    Vec2 pillRight,
  ) {
    final idx = _findHorizontalSegmentForPill(segments, pillLeft, pillRight);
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

  int? _findHorizontalSegmentForPill(
    List<CubicSegment> segments,
    Vec2 pillLeft,
    Vec2 pillRight,
  ) {
    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i];
      final isHoriz = (seg.p0.y - seg.p3.y).abs() < 2.0;
      final matchesY = (seg.p0.y - pillLeft.y).abs() < 2.0;
      if (!isHoriz || !matchesY) continue;
      final minX = math.min(seg.p0.x, seg.p3.x);
      final maxX = math.max(seg.p0.x, seg.p3.x);
      if (pillLeft.x >= minX - 1 && pillRight.x <= maxX + 1) return i;
    }
    return null;
  }

  WireLabel? _placeBestWireLabel({
    required int draftIndex,
    required List<_DraftWire> drafts,
    required List<RouteObstacle> obstacles,
    required List<Rect2D> placedLabels,
  }) {
    final draft = drafts[draftIndex];
    final text = draft.req.labelText;
    if (text == null || text.trim().isEmpty) return null;

    final (width, height) = metrics.measureWireLabel(text);
    final candidates = _labelCandidatesFor(draft, width);

    var bestCenter = draft.defaultLabelAnchor;
    var bestScore = double.infinity;
    for (final (center, tieCost) in candidates) {
      final score = _scoreLabelCandidate(
        center: center,
        width: width,
        height: height,
        tieCost: tieCost,
        draftIndex: draftIndex,
        drafts: drafts,
        obstacles: obstacles,
        placedLabels: placedLabels,
      );
      if (score < bestScore) {
        bestScore = score;
        bestCenter = center;
      }
    }

    final chosen = Rect2D(
      left: bestCenter.x - width / 2,
      top: bestCenter.y - height / 2,
      width: width,
      height: height,
    );
    placedLabels.add(chosen.inflate(3));
    return WireLabel(
      text: text,
      center: bestCenter,
      width: width,
      height: height,
      color: draft.req.color,
    );
  }

  List<(Vec2, double)> _labelCandidatesFor(_DraftWire draft, double width) {
    const ts = [0.5, 0.36, 0.64, 0.26, 0.74, 0.18, 0.82];
    final bestSeg = _primaryLabelSegment(draft.segments);
    final candidates = <(Vec2, double)>[];
    if (draft.isDirectForward) {
      final from = draft.segments.first.p0;
      final to = draft.segments.last.p3;
      final minCx = from.x + 18 + width / 2;
      final maxCx = to.x - 18 - width / 2;
      if (maxCx >= minCx) {
        final midY = (from.y + to.y) / 2;
        final midX = ((from.x + to.x) / 2).clamp(minCx, maxCx);
        candidates.add((Vec2(midX, midY), 0.0));
        for (final t in ts) {
          final pt = bestSeg.pointAt(t);
          candidates.add((
            Vec2(pt.x.clamp(minCx, maxCx), pt.y),
            (t - 0.5).abs() * 25.0 + 1.0,
          ));
        }
        return candidates;
      }
    }
    for (final t in ts) {
      candidates.add((bestSeg.pointAt(t), (t - 0.5).abs() * 25.0));
    }
    candidates.add((draft.defaultLabelAnchor, 1.0));
    return candidates;
  }

  CubicSegment _primaryLabelSegment(List<CubicSegment> segments) {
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
      if (dy < 4.0 && dx > 30.0 && dx > bestHorizLen) {
        bestHorizLen = dx;
        bestHoriz = seg;
      }
    }
    return bestHoriz ?? longest;
  }

  double _scoreLabelCandidate({
    required Vec2 center,
    required double width,
    required double height,
    required double tieCost,
    required int draftIndex,
    required List<_DraftWire> drafts,
    required List<RouteObstacle> obstacles,
    required List<Rect2D> placedLabels,
  }) {
    final rect = Rect2D(
      left: center.x - width / 2,
      top: center.y - height / 2,
      width: width,
      height: height,
    );
    var score = tieCost;
    if (_collidesAny(rect, placedLabels)) score += 10_000.0;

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

    final self = drafts[draftIndex];
    final nearFrom = rect.inflate(10).contains(self.req.fromPos);
    final nearTo = rect.inflate(14).contains(self.toPos);
    if (nearFrom || nearTo) score += 400.0;
    return score;
  }

  double _bendRadius(double maxLegA, double maxLegB) {
    final limit = math.min(maxLegA, maxLegB);
    if (limit <= 0) return 0;
    final preferred = math.min(metrics.cornerRadius, limit);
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
    // Exact cubic Bezier quarter-circle constant: 4/3 * (sqrt(2) - 1).
    const kappa = 0.5523;
    return CubicSegment(
      p0: start,
      c1: start.lerp(corner, kappa),
      c2: end.lerp(corner, kappa),
      p3: end,
    );
  }

  bool _collidesAny(Rect2D rect, List<Rect2D> others) {
    for (final other in others) {
      if (rect.intersects(other)) return true;
    }
    return false;
  }
}
