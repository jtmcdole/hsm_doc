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

  /// Whether this wire starts at an initial/history marker.
  final bool isStartMarker;

  /// Whether this wire targets a top-left header crown initial pin.
  final bool isCrownInitial;

  /// Whether this wire is a short stub from an EntryPoint diamond into a Rank
  /// `-1` branch sub-row pill.
  final bool isEntrySubStub;

  /// Optional pill label text placed along the wire.
  final String? labelText;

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
    this.labelText,
  });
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

/// Space expansion required to fit all assigned 1D corridor tracks cleanly.
final class CorridorPlan {
  /// Extra height to reserve above sibling cards for the top corridor.
  final double topExtra;

  /// Extra height to reserve below sibling cards for the bottom corridor.
  final double bottomExtra;

  /// Extra width to add to each vertical gutter `0..numRanks`.
  final List<double> gutterExtras;

  final Map<String, _DetourChoice> _detours;
  final TrackAssignment _topTracks;
  final TrackAssignment _bottomTracks;
  final List<TrackAssignment> _gutterTracks;

  const CorridorPlan._({
    required this.topExtra,
    required this.bottomExtra,
    required this.gutterExtras,
    required Map<String, _DetourChoice> detours,
    required TrackAssignment topTracks,
    required TrackAssignment bottomTracks,
    required List<TrackAssignment> gutterTracks,
  }) : _detours = detours,
       _topTracks = topTracks,
       _bottomTracks = bottomTracks,
       _gutterTracks = gutterTracks;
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
  final double topCost;
  final double bottomCost;

  const _DetourCandidate({
    required this.req,
    required this.srcGutter,
    required this.dstGutter,
    required this.minX,
    required this.maxX,
    required this.topCost,
    required this.bottomCost,
  });
}

/// Routes container wires using direct S-curves and 1D-tracked C1 detours.
final class WireRouter {
  /// Typography and spacing constants.
  final LayoutMetrics metrics;

  /// Creates a [WireRouter].
  const WireRouter({this.metrics = const LayoutMetrics()});

  /// Classifies wires, jointly scores top vs. bottom corridors to minimize
  /// crossings + Manhattan length, and computes 1D track expansions.
  CorridorPlan plan({
    required List<RouteRequest> requests,
    required List<RouteObstacle> obstacles,
    required int rankCount,
    required List<double> gutterBaseX,
    required double contentTop,
    required double contentBottom,
  }) {
    final candidates = <_DetourCandidate>[];
    for (final req in requests) {
      if (_canUseDirectPath(req, obstacles)) continue;
      candidates.add(
        _buildDetourCandidate(
          req: req,
          rankCount: rankCount,
          gutterBaseX: gutterBaseX,
          contentTop: contentTop,
          contentBottom: contentBottom,
        ),
      );
    }

    final detours = _assignCorridorSides(candidates);
    final topIntervals = <TrackInterval>[];
    final bottomIntervals = <TrackInterval>[];
    final gutterIntervals = [
      for (var g = 0; g <= rankCount; g++) <TrackInterval>[],
    ];

    for (final cand in candidates) {
      final choice = detours[cand.req.id]!;
      final estY = choice.useTopCorridor
          ? contentTop - metrics.corridorPad
          : contentBottom + metrics.corridorPad;
      final hInterval = TrackInterval(
        id: cand.req.id,
        a: cand.minX,
        b: cand.maxX,
      );
      if (choice.useTopCorridor) {
        topIntervals.add(hInterval);
      } else {
        bottomIntervals.add(hInterval);
      }
      gutterIntervals[choice.srcGutter].add(
        TrackInterval(id: '${cand.req.id}:src', a: cand.req.fromPos.y, b: estY),
      );
      gutterIntervals[choice.dstGutter].add(
        TrackInterval(id: '${cand.req.id}:dst', a: estY, b: cand.req.toPos.y),
      );
    }

    final topTracks = assignTracks(topIntervals);
    final bottomTracks = assignTracks(bottomIntervals);
    final gutterTracks = [
      for (final list in gutterIntervals) assignTracks(list),
    ];

    return CorridorPlan._(
      topExtra: _corridorHeight(topTracks.trackCount),
      bottomExtra: _corridorHeight(bottomTracks.trackCount),
      gutterExtras: [
        for (var g = 0; g <= rankCount; g++)
          _gutterExtra(g, rankCount, gutterTracks[g].trackCount),
      ],
      detours: detours,
      topTracks: topTracks,
      bottomTracks: bottomTracks,
      gutterTracks: gutterTracks,
    );
  }

  /// Emits final C1-smooth [WireNoodle] paths using post-expansion coordinates
  /// and ordered fan-in slots for multi-incoming West intake bars.
  List<WireNoodle> emit({
    required CorridorPlan plan,
    required List<RouteRequest> requests,
    required List<double> gutterCenterX,
    required double contentTop,
    required double contentBottom,
    Map<String, SocketPort> socketsById = const {},
  }) {
    final slotTargets = _assignIntakeSlots(requests, plan, socketsById);
    final placedLabels = <Rect2D>[];
    final result = <WireNoodle>[];

    for (final req in requests) {
      final targetPos = slotTargets[req.id] ?? req.toPos;
      final detour = plan._detours[req.id];
      final (segments, labelAnchor) = _emitWireGeometry(
        req: req,
        toPos: targetPos,
        detour: detour,
        plan: plan,
        gutterCenterX: gutterCenterX,
        contentTop: contentTop,
        contentBottom: contentBottom,
      );

      final label = _placeWireLabel(
        req.labelText,
        labelAnchor,
        req.color,
        placedLabels,
      );

      result.add(
        WireNoodle(
          id: req.id,
          chainGroupId: req.chainGroupId,
          fromSocketId: req.fromSocketId,
          toSocketId: req.toSocketId,
          color: req.color,
          strokeWidth: req.isStartMarker || req.isEntrySubStub ? 1.8 : 2.1,
          strokeStyle: req.strokeStyle,
          label: label,
          segments: segments,
        ),
      );
    }

    return result;
  }

  (List<CubicSegment>, Vec2) _emitWireGeometry({
    required RouteRequest req,
    required Vec2 toPos,
    required _DetourChoice? detour,
    required CorridorPlan plan,
    required List<double> gutterCenterX,
    required double contentTop,
    required double contentBottom,
  }) {
    if (req.isCrownInitial) {
      final curve = _crownInitialCurve(req.fromPos, toPos);
      return ([curve], curve.pointAt(0.45));
    }
    if (req.isEntrySubStub) {
      final curve = _shortStubCurve(req.fromPos, toPos);
      return ([curve], curve.pointAt(0.5));
    }
    if (detour == null) {
      final curve = _directSCurve(
        req.fromPos,
        toPos,
        isStartMarker: req.isStartMarker,
      );
      if (req.isStartMarker && req.strokeStyle == .historyDotted) {
        return ([curve], Vec2(req.fromPos.x, req.fromPos.y - 21));
      }
      if (req.fromSocketId.startsWith('ep:') && req.labelText != null) {
        return ([curve], curve.pointAt(0.66));
      }
      return ([curve], curve.pointAt(0.5));
    }

    final hTrack = detour.useTopCorridor
        ? plan._topTracks.trackOf(req.id)
        : plan._bottomTracks.trackOf(req.id);
    final corridorY = detour.useTopCorridor
        ? contentTop - metrics.corridorPad - hTrack * metrics.trackSpacing
        : contentBottom + metrics.corridorPad + hTrack * metrics.trackSpacing;

    var srcX = _trackX(
      gutterCenterX[detour.srcGutter],
      plan._gutterTracks[detour.srcGutter],
      '${req.id}:src',
    );
    if (srcX - req.fromPos.x > 72) {
      final track = plan._gutterTracks[detour.srcGutter].trackOf(
        '${req.id}:src',
      );
      srcX = req.fromPos.x + 22 + track * 6;
    }
    final dstX = _trackX(
      gutterCenterX[detour.dstGutter],
      plan._gutterTracks[detour.dstGutter],
      '${req.id}:dst',
    );

    final segments = _buildDetourSegments(
      from: req.fromPos,
      to: toPos,
      srcAlleyX: srcX,
      dstAlleyX: dstX,
      corridorY: corridorY,
    );
    return (segments, Vec2((srcX + dstX) / 2, corridorY));
  }

  Map<String, Vec2> _assignIntakeSlots(
    List<RouteRequest> requests,
    CorridorPlan plan,
    Map<String, SocketPort> socketsById,
  ) {
    final grouped = <String, List<RouteRequest>>{};
    for (final req in requests) {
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
      incoming.sort((a, b) => _intakeOrderKey(a, plan).compareTo(
        _intakeOrderKey(b, plan),
      ));
      final usable = math.max(4.0, sock.barHeight! - 8.0);
      final topY = sock.center.y - usable / 2;
      for (var i = 0; i < incoming.length; i++) {
        final t = incoming.length == 1 ? 0.5 : i / (incoming.length - 1);
        slots[incoming[i].id] = Vec2(sock.center.x, topY + t * usable);
      }
    }
    return slots;
  }

  double _intakeOrderKey(RouteRequest req, CorridorPlan plan) {
    final detour = plan._detours[req.id];
    if (detour == null) return req.fromPos.y;
    if (detour.useTopCorridor) {
      final track = plan._topTracks.trackOf(req.id);
      return -10_000.0 - track * 100.0;
    }
    final track = plan._bottomTracks.trackOf(req.id);
    return 10_000.0 + track * 100.0;
  }

  bool _canUseDirectPath(RouteRequest req, List<RouteObstacle> obstacles) {
    if (req.isCrownInitial || req.isEntrySubStub) return true;
    if (req.isBackEdge) return false;
    final dx = req.toPos.x - req.fromPos.x;
    if (req.isStartMarker && dx > 4) return true;
    if (dx <= 28) return false;

    final curve = _directSCurve(req.fromPos, req.toPos);
    for (final obstacle in obstacles) {
      if (obstacle.cardId == req.fromCardId ||
          obstacle.cardId == req.toCardId) {
        continue;
      }
      if (curve.intersectsRect(obstacle.rect.inflate(6))) {
        return false;
      }
    }
    return true;
  }

  _DetourCandidate _buildDetourCandidate({
    required RouteRequest req,
    required int rankCount,
    required List<double> gutterBaseX,
    required double contentTop,
    required double contentBottom,
  }) {
    final srcGutter = _sourceGutter(req.fromRank, rankCount);
    final dstGutter = _targetGutter(req.toRank, rankCount);
    final srcX = gutterBaseX[srcGutter];
    final dstX = gutterBaseX[dstGutter];

    final topEst = contentTop - metrics.corridorPad;
    final bottomEst = contentBottom + metrics.corridorPad;
    final rawTop =
        (req.fromPos.y - topEst).abs() + (req.toPos.y - topEst).abs();
    final rawBottom =
        (req.fromPos.y - bottomEst).abs() + (req.toPos.y - bottomEst).abs();

    final isLoopback = req.isBackEdge || req.toPos.x <= req.fromPos.x + 28;
    return _DetourCandidate(
      req: req,
      srcGutter: srcGutter,
      dstGutter: dstGutter,
      minX: math.min(srcX, dstX),
      maxX: math.max(srcX, dstX),
      topCost: rawTop + (isLoopback ? 18.0 : 0.0),
      bottomCost: rawBottom + (isLoopback ? 0.0 : 18.0),
    );
  }

  Map<String, _DetourChoice> _assignCorridorSides(
    List<_DetourCandidate> candidates,
  ) {
    if (candidates.isEmpty) return const {};
    if (candidates.length <= 10) {
      return _assignCorridorsExact(candidates);
    }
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
      final useTop = cand.topCost + topPenalty <= cand.bottomCost + bottomPenalty;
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
        a.minX + eps < b.minX &&
        b.minX + eps < a.maxX &&
        a.maxX + eps < b.maxX;
    final bBeforeA =
        b.minX + eps < a.minX &&
        a.minX + eps < b.maxX &&
        b.maxX + eps < a.maxX;
    return aBeforeB || bBeforeA;
  }

  CubicSegment _crownInitialCurve(Vec2 from, Vec2 to) {
    final dy = to.y - from.y;
    return CubicSegment(
      p0: from,
      c1: Vec2(to.x, from.y),
      c2: Vec2(to.x, from.y + dy * 0.55),
      p3: to,
    );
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

  CubicSegment _directSCurve(
    Vec2 from,
    Vec2 to, {
    bool isStartMarker = false,
  }) {
    final dx = to.x - from.x;
    final delta = isStartMarker && dx < 60
        ? math.max(10.0, dx * 0.45)
        : math.max(36.0, 0.42 * dx);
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

  double _corridorHeight(int trackCount) {
    if (trackCount <= 0) return 0;
    return metrics.corridorPad + (trackCount - 1) * metrics.trackSpacing + 18;
  }

  double _gutterExtra(int gutterIndex, int rankCount, int trackCount) {
    if (trackCount <= 0) return 0;
    final needed = 34.0 + (trackCount - 1) * metrics.trackSpacing;
    final isOuter = gutterIndex == 0 || gutterIndex == rankCount;
    final baseAvailable = isOuter ? 18.0 : metrics.rankGap - 28.0;
    return math.max(0.0, needed - baseAvailable);
  }

  double _trackX(
    double gutterCenter,
    TrackAssignment assignment,
    String intervalId,
  ) {
    if (assignment.trackCount <= 1) return gutterCenter;
    final track = assignment.trackOf(intervalId);
    final offset =
        (track - (assignment.trackCount - 1) / 2.0) * metrics.trackSpacing;
    return gutterCenter + offset;
  }

  List<CubicSegment> _buildDetourSegments({
    required Vec2 from,
    required Vec2 to,
    required double srcAlleyX,
    required double dstAlleyX,
    required double corridorY,
  }) {
    final segments = <CubicSegment>[];
    final maxR = metrics.cornerRadius;

    final safeSrcX = math.max(srcAlleyX, from.x + 14);
    final safeDstX = math.min(dstAlleyX, to.x - 14);
    final horizSpan = (safeDstX - safeSrcX).abs();
    final sx = safeDstX >= safeSrcX ? 1.0 : -1.0;

    final dy1 = corridorY - from.y;
    final sy1 = dy1 >= 0 ? 1.0 : -1.0;
    final ry1 = math.min(maxR, dy1.abs() * 0.45);
    final rCorner1 = math.min(
      maxR,
      math.min(dy1.abs() * 0.45, horizSpan * 0.45),
    );

    final dy2 = to.y - corridorY;
    final sy2 = dy2 >= 0 ? 1.0 : -1.0;
    final ry2 = math.min(maxR, dy2.abs() * 0.45);
    final rCorner2 = math.min(
      maxR,
      math.min(dy2.abs() * 0.45, horizSpan * 0.45),
    );

    final pAlleyStart = Vec2(safeSrcX, from.y + sy1 * ry1);
    final exitDx = safeSrcX - from.x;
    segments.add(
      CubicSegment(
        p0: from,
        c1: Vec2(from.x + exitDx * 0.65, from.y),
        c2: Vec2(safeSrcX, from.y + sy1 * ry1 * 0.35),
        p3: pAlleyStart,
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

    final pTurn2Start = Vec2(safeDstX - sx * rCorner2, corridorY);
    if ((pTurn2Start.x - pTurn1End.x).abs() > 0.5) {
      segments.add(CubicSegment.line(pTurn1End, pTurn2Start));
    }

    final pTurn2End = Vec2(safeDstX, corridorY + sy2 * rCorner2);
    segments.add(
      _cornerBend(
        start: pTurn2Start,
        corner: Vec2(safeDstX, corridorY),
        end: pTurn2End,
      ),
    );

    final pEntryStart = Vec2(safeDstX, to.y - sy2 * ry2);
    if ((pEntryStart.y - pTurn2End.y).abs() > 0.5) {
      segments.add(CubicSegment.line(pTurn2End, pEntryStart));
    }

    final entryDx = to.x - safeDstX;
    segments.add(
      CubicSegment(
        p0: pEntryStart,
        c1: Vec2(safeDstX, to.y - sy2 * ry2 * 0.35),
        c2: Vec2(to.x - entryDx * 0.65, to.y),
        p3: to,
      ),
    );

    return segments;
  }

  CubicSegment _cornerBend({
    required Vec2 start,
    required Vec2 corner,
    required Vec2 end,
  }) {
    const kappa = 0.58;
    return CubicSegment(
      p0: start,
      c1: start.lerp(corner, kappa),
      c2: end.lerp(corner, kappa),
      p3: end,
    );
  }

  WireLabel? _placeWireLabel(
    String? text,
    Vec2 anchor,
    String color,
    List<Rect2D> placed,
  ) {
    if (text == null || text.trim().isEmpty) return null;
    final (width, height) = metrics.measureWireLabel(text);
    var center = anchor;
    for (var attempt = 0; attempt < 6; attempt++) {
      final candidate = Rect2D(
        left: center.x - width / 2,
        top: center.y - height / 2,
        width: width,
        height: height,
      );
      if (!_collidesAny(candidate, placed)) {
        placed.add(candidate.inflate(3));
        return WireLabel(
          text: text,
          center: center,
          width: width,
          height: height,
          color: color,
        );
      }
      final step = ((attempt ~/ 2) + 1) * (height + 4);
      final sign = attempt.isEven ? -1.0 : 1.0;
      center = Vec2(anchor.x, anchor.y + sign * step);
    }
    return WireLabel(
      text: text,
      center: center,
      width: width,
      height: height,
      color: color,
    );
  }

  bool _collidesAny(Rect2D rect, List<Rect2D> others) {
    for (final other in others) {
      if (rect.intersects(other)) return true;
    }
    return false;
  }
}
