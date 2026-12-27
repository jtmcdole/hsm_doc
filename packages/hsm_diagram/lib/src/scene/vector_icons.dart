/// Semantic identifier for inline 12x12 geometric vector icons shared by
/// `SvgEncoder` and Flutter `ScenePainter`.
enum VectorIconKind {
  /// Parallel state header icon (`||`).
  parallel,

  /// Fork pseudostate icon: single left stem spreading into 3 parallel prongs.
  fork,

  /// Join pseudostate icon: 3 parallel prongs merging into a single right stem.
  join,

  /// Choice pseudostate icon: geometric balance scales.
  choice,

  /// Junction pseudostate icon: static waypoint hub with radiating branches.
  junction,

  /// Final state header icon: bullseye ring with filled center.
  finish,

  /// Terminate state header icon: crisp X cross.
  terminate,

  /// `after` relative timer icon: stopwatch / clock face.
  afterClock,

  /// `defer` lifecycle icon: geometric hourglass.
  deferHourglass,

  /// `entry` lifecycle icon: right-pointing play/enter triangle.
  entryPlay,

  /// `do` activity lifecycle icon: circular refresh arc with arrow.
  doRefresh,

  /// `exit` lifecycle icon: crisp exit cross.
  exitCross,
}

/// A single geometric primitive in a 12x12 local icon coordinate space.
sealed class VectorPrimitive {
  /// Creates a [VectorPrimitive].
  const VectorPrimitive();
}

/// A polyline / cubic path primitive defined by SVG-compatible commands in
/// `0..12` icon space.
final class VectorPathPrimitive extends VectorPrimitive {
  /// Ordered path commands (`M`, `L`, `C`, `Z`).
  final List<VectorPathCmd> commands;

  /// Whether to fill the closed shape instead of stroking it.
  final bool filled;

  /// Stroke width in `0..12` icon space when [filled] is false.
  final double strokeWidth;

  /// Creates a [VectorPathPrimitive].
  const VectorPathPrimitive(
    this.commands, {
    this.filled = false,
    this.strokeWidth = 1.35,
  });
}

/// A circle primitive in `0..12` icon space.
final class VectorCirclePrimitive extends VectorPrimitive {
  /// Center X coordinate in `0..12`.
  final double cx;

  /// Center Y coordinate in `0..12`.
  final double cy;

  /// Circle radius in `0..12`.
  final double r;

  /// Whether to fill the circle instead of stroking it.
  final bool filled;

  /// Stroke width when [filled] is false.
  final double strokeWidth;

  /// Creates a [VectorCirclePrimitive].
  const VectorCirclePrimitive({
    required this.cx,
    required this.cy,
    required this.r,
    this.filled = false,
    this.strokeWidth = 1.35,
  });
}

/// A single path drawing command in `0..12` icon space.
sealed class VectorPathCmd {
  /// Creates a [VectorPathCmd].
  const VectorPathCmd();
}

/// Move cursor to ([x], [y]).
final class MoveCmd extends VectorPathCmd {
  /// Destination X coordinate.
  final double x;

  /// Destination Y coordinate.
  final double y;

  /// Creates a [MoveCmd].
  const MoveCmd(this.x, this.y);
}

/// Draw a line segment to ([x], [y]).
final class LineCmd extends VectorPathCmd {
  /// Destination X coordinate.
  final double x;

  /// Destination Y coordinate.
  final double y;

  /// Creates a [LineCmd].
  const LineCmd(this.x, this.y);
}

/// Draw a cubic Bezier segment with handles ([x1], [y1]), ([x2], [y2]) to
/// ([x3], [y3]).
final class CubicCmd extends VectorPathCmd {
  /// First control handle X.
  final double x1;

  /// First control handle Y.
  final double y1;

  /// Second control handle X.
  final double x2;

  /// Second control handle Y.
  final double y2;

  /// Endpoint X.
  final double x3;

  /// Endpoint Y.
  final double y3;

  /// Creates a [CubicCmd].
  const CubicCmd(this.x1, this.y1, this.x2, this.y2, this.x3, this.y3);
}

/// Close the current subpath.
final class CloseCmd extends VectorPathCmd {
  /// Creates a [CloseCmd].
  const CloseCmd();
}

/// Returns the immutable 12x12 vector primitives for [kind].
List<VectorPrimitive> vectorIconPrimitives(
  VectorIconKind kind,
) => switch (kind) {
  .parallel => const [
    VectorPathPrimitive([
      MoveCmd(4, 1.8),
      LineCmd(4, 10.2),
      MoveCmd(8, 1.8),
      LineCmd(8, 10.2),
    ], strokeWidth: 1.7),
  ],
  .fork => const [
    // Single incoming left stem splitting smoothly into 3 parallel right prongs.
    VectorPathPrimitive([
      MoveCmd(0.6, 6),
      LineCmd(11.4, 6),
      MoveCmd(4.2, 6),
      CubicCmd(6.4, 6, 6.4, 2.2, 8.6, 2.2),
      LineCmd(11.4, 2.2),
      MoveCmd(4.2, 6),
      CubicCmd(6.4, 6, 6.4, 9.8, 8.6, 9.8),
      LineCmd(11.4, 9.8),
    ], strokeWidth: 1.45),
  ],
  .join => const [
    // Horizontally mirrored Fork: 3 left prongs merging into 1 right stem.
    VectorPathPrimitive([
      MoveCmd(0.6, 6),
      LineCmd(11.4, 6),
      MoveCmd(0.6, 2.2),
      LineCmd(3.4, 2.2),
      CubicCmd(5.6, 2.2, 5.6, 6, 7.8, 6),
      MoveCmd(0.6, 9.8),
      LineCmd(3.4, 9.8),
      CubicCmd(5.6, 9.8, 5.6, 6, 7.8, 6),
    ], strokeWidth: 1.45),
  ],
  .choice => const [
    // Geometric balance scales.
    VectorPathPrimitive([
      MoveCmd(6, 1.4),
      LineCmd(6, 10.5),
      MoveCmd(3.6, 10.5),
      LineCmd(8.4, 10.5),
      MoveCmd(2.2, 3.0),
      LineCmd(9.8, 3.0),
      MoveCmd(2.5, 3.0),
      LineCmd(1.1, 6.8),
      LineCmd(3.9, 6.8),
      CloseCmd(),
      MoveCmd(9.5, 3.0),
      LineCmd(8.1, 6.8),
      LineCmd(10.9, 6.8),
      CloseCmd(),
    ], strokeWidth: 1.15),
    VectorPathPrimitive([
      MoveCmd(1.0, 6.9),
      CubicCmd(1.5, 8.4, 3.5, 8.4, 4.0, 6.9),
      MoveCmd(8.0, 6.9),
      CubicCmd(8.5, 8.4, 10.5, 8.4, 11.0, 6.9),
    ], strokeWidth: 1.3),
  ],
  .junction => const [
    // Static waypoint hub with incoming stem and radiating static branches.
    VectorPathPrimitive([
      MoveCmd(0.8, 6),
      LineCmd(4.6, 6),
      MoveCmd(6.8, 5.1),
      LineCmd(11.0, 2.4),
      MoveCmd(6.8, 6.9),
      LineCmd(11.0, 9.6),
    ], strokeWidth: 1.4),
    VectorCirclePrimitive(cx: 5.5, cy: 6, r: 2.1, filled: true),
  ],
  .finish => const [
    VectorCirclePrimitive(cx: 6, cy: 6, r: 4.5, strokeWidth: 1.4),
    VectorCirclePrimitive(cx: 6, cy: 6, r: 2.2, filled: true),
  ],
  .terminate => const [
    VectorPathPrimitive([
      MoveCmd(2.4, 2.4),
      LineCmd(9.6, 9.6),
      MoveCmd(9.6, 2.4),
      LineCmd(2.4, 9.6),
    ], strokeWidth: 1.8),
  ],
  .afterClock => const [
    // Stopwatch crown + circular face + clock hands.
    VectorPathPrimitive([
      MoveCmd(4.4, 1.1),
      LineCmd(7.6, 1.1),
      MoveCmd(6, 1.1),
      LineCmd(6, 2.5),
      MoveCmd(6, 4.3),
      LineCmd(6, 6.9),
      LineCmd(8.1, 5.8),
    ], strokeWidth: 1.25),
    VectorCirclePrimitive(cx: 6, cy: 6.9, r: 4.1, strokeWidth: 1.25),
  ],
  .deferHourglass => const [
    // Geometric hourglass with top/bottom bars and tapered chambers.
    VectorPathPrimitive([
      MoveCmd(2.3, 1.3),
      LineCmd(9.7, 1.3),
      MoveCmd(2.3, 10.7),
      LineCmd(9.7, 10.7),
      MoveCmd(3.2, 1.3),
      LineCmd(8.8, 1.3),
      LineCmd(6.0, 6.0),
      LineCmd(8.8, 10.7),
      LineCmd(3.2, 10.7),
      LineCmd(6.0, 6.0),
      CloseCmd(),
    ], strokeWidth: 1.15),
  ],
  .entryPlay => const [
    VectorPathPrimitive([
      MoveCmd(3.2, 2.3),
      LineCmd(9.6, 6.0),
      LineCmd(3.2, 9.7),
      CloseCmd(),
    ], filled: true),
  ],
  .doRefresh => const [
    VectorPathPrimitive([
      MoveCmd(9.4, 4.6),
      CubicCmd(8.5, 2.3, 5.5, 1.6, 3.6, 3.2),
      CubicCmd(1.8, 4.8, 1.8, 7.6, 3.8, 9.1),
      CubicCmd(5.6, 10.5, 8.4, 9.8, 9.4, 7.8),
      MoveCmd(9.6, 2.2),
      LineCmd(9.6, 4.8),
      LineCmd(7.1, 4.6),
    ], strokeWidth: 1.3),
  ],
  .exitCross => const [
    VectorPathPrimitive([
      MoveCmd(2.8, 2.8),
      LineCmd(9.2, 9.2),
      MoveCmd(9.2, 2.8),
      LineCmd(2.8, 9.2),
    ], strokeWidth: 1.5),
  ],
};
