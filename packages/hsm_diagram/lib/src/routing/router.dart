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

  /// Rank column index of source (`-1` for West border, `0..R-1` for columns,
  /// `R` for East border).
  final int fromRank;

  /// Rank column index of destination.
  final int toRank;

  /// Stroke color hex string.
  final String color;

  /// Whether to render dashed.
  final bool isDashed;

  /// Whether this wire is a loopback back-edge.
  final bool isBackEdge;

  /// Whether this wire starts at an initial/history marker.
  final bool isStartMarker;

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
    this.isDashed = false,
    this.isBackEdge = false,
    this.isStartMarker = false,
    this.labelText,
  });

  /// Returns a copy with updated endpoint coordinates after corridor expansion.
  RouteRequest withPositions(Vec2 nextFrom, Vec2 nextTo) => RouteRequest(
    id: id,
    chainGroupId: chainGroupId,
    fromSocketId: fromSocketId,
    toSocketId: toSocketId,
    fromCardId: fromCardId,
    toCardId: toCardId,
    fromPos: nextFrom,
    toPos: nextTo,
    fromRank: fromRank,
    toRank: toRank,
    color: color,
    isDashed: isDashed,
    isBackEdge: isBackEdge,
    isStartMarker: isStartMarker,
    labelText: labelText,
  );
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

  /// Internal detour decisions preserved for the final emission pass.
  final Map<String, _DetourChoice> _detours;

  /// Track assignments for the top horizontal corridor.
  final TrackAssignment _topTracks;

  /// Track assignments for the bottom horizontal corridor.
  final TrackAssignment _bottomTracks;

  /// Track assignments for each vertical gutter `0..numRanks`.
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

/// Routes container wires using direct S-curves and 1D-tracked C1 detours.
final class WireRouter {
  /// Typography and spacing constants.
  final LayoutMetrics metrics;

  /// Creates a [WireRouter].
  const WireRouter({this.metrics = const LayoutMetrics()});

  /// Classifies wires and computes 1D corridor track assignments and required
  /// container expansions.
  CorridorPlan plan({
    required List<RouteRequest> requests,
    required List<RouteObstacle> obstacles,
    required int rankCount,
    required List<double> gutterBaseX,
    required double contentTop,
    required double contentBottom,
  }) {
    final detours = <String, _DetourChoice>{};
    final topIntervals = <TrackInterval>[];
    final bottomIntervals = <TrackInterval>[];
    final gutterIntervals = [
      for (var g = 0; g <= rankCount; g++) <TrackInterval>[],
    ];

    for (final req in requests) {
      if (_canUseDirectSCurve(req, obstacles)) continue;

      final choice = _chooseDetour(
        req: req,
        obstacles: obstacles,
        rankCount: rankCount,
        contentTop: contentTop,
        contentBottom: contentBottom,
      );
      detours[req.id] = choice;

      final estY = choice.useTopCorridor
          ? contentTop - metrics.corridorPad
          : contentBottom + metrics.corridorPad;
      final srcX = gutterBaseX[choice.srcGutter];
      final dstX = gutterBaseX[choice.dstGutter];

      final hInterval = TrackInterval(id: req.id, a: srcX, b: dstX);
      if (choice.useTopCorridor) {
        topIntervals.add(hInterval);
      } else {
        bottomIntervals.add(hInterval);
      }
      gutterIntervals[choice.srcGutter].add(
        TrackInterval(id: '${req.id}:src', a: req.fromPos.y, b: estY),
      );
      gutterIntervals[choice.dstGutter].add(
        TrackInterval(id: '${req.id}:dst', a: estY, b: req.toPos.y),
      );
    }

    final topTracks = assignTracks(topIntervals);
    final bottomTracks = assignTracks(bottomIntervals);
    final gutterTracks = [
      for (final list in gutterIntervals) assignTracks(list),
    ];

    final topExtra = _corridorHeight(topTracks.trackCount);
    final bottomExtra = _corridorHeight(bottomTracks.trackCount);
    final gutterExtras = <double>[
      for (var g = 0; g <= rankCount; g++)
        _gutterExtra(g, rankCount, gutterTracks[g].trackCount),
    ];

    return CorridorPlan._(
      topExtra: topExtra,
      bottomExtra: bottomExtra,
      gutterExtras: gutterExtras,
      detours: detours,
      topTracks: topTracks,
      bottomTracks: bottomTracks,
      gutterTracks: gutterTracks,
    );
  }

  /// Emits final C1-smooth [WireNoodle] paths using the post-expansion
  /// coordinates from [plan].
  List<WireNoodle> emit({
    required CorridorPlan plan,
    required List<RouteRequest> requests,
    required List<double> gutterCenterX,
    required double contentTop,
    required double contentBottom,
  }) {
    final placedLabels = <Rect2D>[];
    final result = <WireNoodle>[];

    for (final req in requests) {
      final detour = plan._detours[req.id];
      final List<CubicSegment> segments;
      final Vec2 labelAnchor;

      if (detour == null) {
        final curve = _directSCurve(
          req.fromPos,
          req.toPos,
          isStartMarker: req.isStartMarker,
        );
        segments = [curve];
        labelAnchor = curve.pointAt(0.5);
      } else {
        final hTrack = detour.useTopCorridor
            ? plan._topTracks.trackOf(req.id)
            : plan._bottomTracks.trackOf(req.id);
        final corridorY = detour.useTopCorridor
            ? contentTop - metrics.corridorPad - hTrack * metrics.trackSpacing
            : contentBottom +
                  metrics.corridorPad +
                  hTrack * metrics.trackSpacing;

        var srcX = _trackX(
          gutterCenterX[detour.srcGutter],
          plan._gutterTracks[detour.srcGutter],
          '${req.id}:src',
        );
        // When a cross-level wire starts deep inside a composite container,
        // drop vertically right after its own card instead of cutting
        // horizontally across inner siblings toward the outer container gutter.
        if (srcX - req.fromPos.x > 72) {
          srcX = req.fromPos.x + 22 + plan._gutterTracks[detour.srcGutter].trackOf('${req.id}:src') * 6;
        }
        final dstX = _trackX(
          gutterCenterX[detour.dstGutter],
          plan._gutterTracks[detour.dstGutter],
          '${req.id}:dst',
        );

        segments = _buildDetourSegments(
          from: req.fromPos,
          to: req.toPos,
          srcAlleyX: srcX,
          dstAlleyX: dstX,
          corridorY: corridorY,
        );
        labelAnchor = Vec2((srcX + dstX) / 2, corridorY);
      }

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
          strokeWidth: req.isStartMarker ? 1.8 : 2.1,
          isDashed: req.isDashed,
          label: label,
          segments: segments,
        ),
      );
    }

    return result;
  }

  bool _canUseDirectSCurve(RouteRequest req, List<RouteObstacle> obstacles) {
    if (req.isBackEdge) return false;
    final dx = req.toPos.x - req.fromPos.x;
    if (req.isStartMarker && dx > 4) return true;
    if (dx <= 32) return false;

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

  _DetourChoice _chooseDetour({
    required RouteRequest req,
    required List<RouteObstacle> obstacles,
    required int rankCount,
    required double contentTop,
    required double contentBottom,
  }) {
    final srcGutter = _sourceGutter(req.fromRank, rankCount);
    final dstGutter = _targetGutter(req.toRank, rankCount);

    final topEst = contentTop - metrics.corridorPad;
    final bottomEst = contentBottom + metrics.corridorPad;
    final topCost = (req.fromPos.y - topEst).abs() + (req.toPos.y - topEst).abs();
    final bottomCost =
        (req.fromPos.y - bottomEst).abs() + (req.toPos.y - bottomEst).abs();

    final isLoopback = req.isBackEdge || req.toPos.x <= req.fromPos.x + 32;
    final useTop = isLoopback
        ? topCost + 48 < bottomCost
        : topCost <= bottomCost + 24;

    return _DetourChoice(
      srcGutter: srcGutter,
      dstGutter: dstGutter,
      useTopCorridor: useTop,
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
    final offset = (track - (assignment.trackCount - 1) / 2.0) *
        metrics.trackSpacing;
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
    final rCorner1 = math.min(maxR, math.min(dy1.abs() * 0.45, horizSpan * 0.45));

    final dy2 = to.y - corridorY;
    final sy2 = dy2 >= 0 ? 1.0 : -1.0;
    final ry2 = math.min(maxR, dy2.abs() * 0.45);
    final rCorner2 = math.min(maxR, math.min(dy2.abs() * 0.45, horizSpan * 0.45));

    // 1. Socket exit S-bend into source vertical alley.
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

    // 2. Source vertical alley straight run.
    final pTurn1Start = Vec2(safeSrcX, corridorY - sy1 * rCorner1);
    if ((pTurn1Start.y - pAlleyStart.y).abs() > 0.5) {
      segments.add(CubicSegment.line(pAlleyStart, pTurn1Start));
    }

    // 3. C1 smooth 90-degree bend onto horizontal corridor.
    final pTurn1End = Vec2(safeSrcX + sx * rCorner1, corridorY);
    segments.add(
      _cornerBend(
        start: pTurn1Start,
        corner: Vec2(safeSrcX, corridorY),
        end: pTurn1End,
      ),
    );

    // 4. Horizontal corridor straight run.
    final pTurn2Start = Vec2(safeDstX - sx * rCorner2, corridorY);
    if ((pTurn2Start.x - pTurn1End.x).abs() > 0.5) {
      segments.add(CubicSegment.line(pTurn1End, pTurn2Start));
    }

    // 5. C1 smooth 90-degree bend into target vertical alley.
    final pTurn2End = Vec2(safeDstX, corridorY + sy2 * rCorner2);
    segments.add(
      _cornerBend(
        start: pTurn2Start,
        corner: Vec2(safeDstX, corridorY),
        end: pTurn2End,
      ),
    );

    // 6. Target vertical alley straight run.
    final pEntryStart = Vec2(safeDstX, to.y - sy2 * ry2);
    if ((pEntryStart.y - pTurn2End.y).abs() > 0.5) {
      segments.add(CubicSegment.line(pTurn2End, pEntryStart));
    }

    // 7. Smooth socket entry into West target socket.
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
