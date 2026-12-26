import 'dart:math' as math;

/// An immutable 2D Cartesian coordinate in logical pixels.
final class Vec2 {
  /// Horizontal coordinate in pixels.
  final double x;

  /// Vertical coordinate in pixels.
  final double y;

  /// Creates a [Vec2] at ([x], [y]).
  const Vec2(this.x, this.y);

  /// The origin `(0, 0)`.
  static const zero = Vec2(0, 0);

  /// Adds [other] component-wise.
  Vec2 operator +(Vec2 other) => Vec2(x + other.x, y + other.y);

  /// Subtracts [other] component-wise.
  Vec2 operator -(Vec2 other) => Vec2(x - other.x, y - other.y);

  /// Scales both coordinates by [scalar].
  Vec2 operator *(double scalar) => Vec2(x * scalar, y * scalar);

  /// Euclidean distance to [other].
  double distanceTo(Vec2 other) {
    final dx = x - other.x;
    final dy = y - other.y;
    return math.sqrt(dx * dx + dy * dy);
  }

  /// Linearly interpolates toward [other] by factor [t] in `[0, 1]`.
  Vec2 lerp(Vec2 other, double t) =>
      Vec2(x + (other.x - x) * t, y + (other.y - y) * t);

  @override
  bool operator ==(Object other) =>
      other is Vec2 && x == other.x && y == other.y;

  @override
  int get hashCode => Object.hash(x, y);

  @override
  String toString() => 'Vec2($x, $y)';
}

/// An immutable axis-aligned rectangle in scene coordinates.
final class Rect2D {
  /// Left edge X coordinate.
  final double left;

  /// Top edge Y coordinate.
  final double top;

  /// Horizontal extent in pixels.
  final double width;

  /// Vertical extent in pixels.
  final double height;

  /// Creates a [Rect2D] from origin and size.
  const Rect2D({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });

  /// Creates a [Rect2D] from explicit edge coordinates.
  const Rect2D.fromLTRB(this.left, this.top, double right, double bottom)
    : width = right - left,
      height = bottom - top;

  /// Right edge X coordinate.
  double get right => left + width;

  /// Bottom edge Y coordinate.
  double get bottom => top + height;

  /// Horizontal midpoint.
  double get centerX => left + width / 2;

  /// Vertical midpoint.
  double get centerY => top + height / 2;

  /// Center point of this rectangle.
  Vec2 get center => Vec2(centerX, centerY);

  /// Returns a rectangle expanded outward on all sides by [margin].
  Rect2D inflate(double margin) => Rect2D(
    left: left - margin,
    top: top - margin,
    width: width + margin * 2,
    height: height + margin * 2,
  );

  /// Returns this rectangle shifted by ([dx], [dy]).
  Rect2D translate(double dx, double dy) =>
      Rect2D(left: left + dx, top: top + dy, width: width, height: height);

  /// Whether [point] lies inside or on the boundary of this rectangle.
  bool contains(Vec2 point) =>
      point.x >= left &&
      point.x <= right &&
      point.y >= top &&
      point.y <= bottom;

  /// Whether this rectangle overlaps [other] with non-zero area.
  bool intersects(Rect2D other) =>
      left < other.right &&
      right > other.left &&
      top < other.bottom &&
      bottom > other.top;

  @override
  bool operator ==(Object other) =>
      other is Rect2D &&
      left == other.left &&
      top == other.top &&
      width == other.width &&
      height == other.height;

  @override
  int get hashCode => Object.hash(left, top, width, height);

  @override
  String toString() => 'Rect2D($left, $top, $width x $height)';
}

/// A cubic Bezier curve segment defined by endpoints [p0], [p3] and control
/// handles [c1], [c2].
final class CubicSegment {
  /// Start point of the curve.
  final Vec2 p0;

  /// First control point departing [p0].
  final Vec2 c1;

  /// Second control point approaching [p3].
  final Vec2 c2;

  /// End point of the curve.
  final Vec2 p3;

  /// Creates a [CubicSegment].
  const CubicSegment({
    required this.p0,
    required this.c1,
    required this.c2,
    required this.p3,
  });

  /// Creates a straight line represented as a uniform cubic Bezier segment.
  factory CubicSegment.line(Vec2 start, Vec2 end) => CubicSegment(
    p0: start,
    c1: start.lerp(end, 1 / 3),
    c2: start.lerp(end, 2 / 3),
    p3: end,
  );

  /// Axis-aligned bounding box enclosing all four control points.
  Rect2D get controlBounds {
    final minX = math.min(math.min(p0.x, c1.x), math.min(c2.x, p3.x));
    final maxX = math.max(math.max(p0.x, c1.x), math.max(c2.x, p3.x));
    final minY = math.min(math.min(p0.y, c1.y), math.min(c2.y, p3.y));
    final maxY = math.max(math.max(p0.y, c1.y), math.max(c2.y, p3.y));
    return Rect2D.fromLTRB(minX, minY, maxX, maxY);
  }

  /// Evaluates the curve at parameter [t] in `[0, 1]`.
  Vec2 pointAt(double t) {
    final u = 1 - t;
    final uu = u * u;
    final tt = t * t;
    final w0 = uu * u;
    final w1 = 3 * uu * t;
    final w2 = 3 * u * tt;
    final w3 = tt * t;
    return Vec2(
      w0 * p0.x + w1 * c1.x + w2 * c2.x + w3 * p3.x,
      w0 * p0.y + w1 * c1.y + w2 * c2.y + w3 * p3.y,
    );
  }

  /// Computes the unnormalized tangent vector at parameter [t] in `[0, 1]`.
  Vec2 tangentAt(double t) {
    final u = 1 - t;
    final dx =
        3 * u * u * (c1.x - p0.x) +
        6 * u * t * (c2.x - c1.x) +
        3 * t * t * (p3.x - c2.x);
    final dy =
        3 * u * u * (c1.y - p0.y) +
        6 * u * t * (c2.y - c1.y) +
        3 * t * t * (p3.y - c2.y);
    return Vec2(dx, dy);
  }

  /// Returns this segment shifted by ([dx], [dy]).
  CubicSegment translate(double dx, double dy) => CubicSegment(
    p0: Vec2(p0.x + dx, p0.y + dy),
    c1: Vec2(c1.x + dx, c1.y + dy),
    c2: Vec2(c2.x + dx, c2.y + dy),
    p3: Vec2(p3.x + dx, p3.y + dy),
  );

  /// Whether any part of this curve intersects [rect].
  bool intersectsRect(Rect2D rect, {int samples = 24}) {
    if (!controlBounds.intersects(rect)) return false;
    var prev = p0;
    if (rect.contains(prev)) return true;
    for (var i = 1; i <= samples; i++) {
      final next = pointAt(i / samples);
      if (rect.contains(next) || _segmentIntersectsRect(prev, next, rect)) {
        return true;
      }
      prev = next;
    }
    return false;
  }

  /// Minimum Euclidean distance from [point] to this curve.
  double distanceToPoint(Vec2 point, {int samples = 24}) {
    var best = double.infinity;
    var prev = p0;
    for (var i = 1; i <= samples; i++) {
      final next = pointAt(i / samples);
      final dist = _distanceToSegment(point, prev, next);
      if (dist < best) best = dist;
      prev = next;
    }
    return best;
  }

  /// Approximate arc length of this cubic curve.
  double approximateLength({int samples = 16}) {
    var total = 0.0;
    var prev = p0;
    for (var i = 1; i <= samples; i++) {
      final next = pointAt(i / samples);
      total += prev.distanceTo(next);
      prev = next;
    }
    return total;
  }

  /// Splits this cubic at parameter [t] using de Casteljau's algorithm and
  /// returns the leading sub-curve covering `[0, t]`.
  CubicSegment subsegmentBefore(double t) {
    final p01 = p0.lerp(c1, t);
    final p12 = c1.lerp(c2, t);
    final p23 = c2.lerp(p3, t);
    final p012 = p01.lerp(p12, t);
    final p123 = p12.lerp(p23, t);
    final p0123 = p012.lerp(p123, t);
    return CubicSegment(p0: p0, c1: p01, c2: p012, p3: p0123);
  }

  /// Finds the parameter `t` in `[0, 1]` whose remaining arc length to [p3]
  /// equals [trimDistance].
  double parameterBeforeEnd(double trimDistance, {int samples = 24}) {
    if (trimDistance <= 0) return 1.0;
    var acc = 0.0;
    var prev = p3;
    var prevT = 1.0;
    for (var i = samples - 1; i >= 0; i--) {
      final t = i / samples;
      final pt = pointAt(t);
      final step = prev.distanceTo(pt);
      if (acc + step >= trimDistance && step > 1e-6) {
        final frac = (trimDistance - acc) / step;
        return prevT + (t - prevT) * frac;
      }
      acc += step;
      prev = pt;
      prevT = t;
    }
    return 0.0;
  }

  @override
  bool operator ==(Object other) =>
      other is CubicSegment &&
      p0 == other.p0 &&
      c1 == other.c1 &&
      c2 == other.c2 &&
      p3 == other.p3;

  @override
  int get hashCode => Object.hash(p0, c1, c2, p3);
}

/// Geometry of a wire arrowhead plus the trimmed stroke path that terminates
/// flush at the back (base) of the arrowhead triangle.
final class TrimmedWireArrow {
  /// Cubic segments trimmed so the final stroke ends flush at the arrowhead
  /// base instead of poking through the triangle.
  final List<CubicSegment> strokeSegments;

  /// Sharp tip point of the arrowhead touching the target socket or pill edge.
  final Vec2 tip;

  /// Left base wing vertex of the arrowhead polygon.
  final Vec2 wingLeft;

  /// Right base wing vertex of the arrowhead polygon.
  final Vec2 wingRight;

  /// Creates a [TrimmedWireArrow].
  const TrimmedWireArrow({
    required this.strokeSegments,
    required this.tip,
    required this.wingLeft,
    required this.wingRight,
  });
}

/// Computes exact arrowhead polygon vertices and trims [segments] so the wire
/// stroke stops cleanly at the back (base) of the arrowhead.
TrimmedWireArrow buildTrimmedWireArrow(
  List<CubicSegment> segments, {
  required double tipPullback,
  double arrowLength = 7.2,
  double arrowHalfWidth = 3.8,
}) {
  final last = segments.last;
  final rawEnd = last.p3;
  final tipT = last.parameterBeforeEnd(tipPullback);
  final tip = tipPullback <= 0 ? rawEnd : last.pointAt(tipT);
  final rawTangent = last.tangentAt(math.max(0.02, tipT - 0.01));
  final mag = math.sqrt(
    rawTangent.x * rawTangent.x + rawTangent.y * rawTangent.y,
  );
  final ux = mag > 1e-4 ? rawTangent.x / mag : 1.0;
  final uy = mag > 1e-4 ? rawTangent.y / mag : 0.0;

  final baseCenter = Vec2(tip.x - ux * arrowLength, tip.y - uy * arrowLength);
  final px = -uy * arrowHalfWidth;
  final py = ux * arrowHalfWidth;

  // Overlap stroke into the solid triangle base by 0.6px to avoid subpixel AA
  // gaps while never poking through the arrowhead tip or sides.
  final strokeTrim = math.max(0.0, tipPullback + arrowLength - 0.6);
  final trimmed = trimSegmentsEnd(segments, strokeTrim);

  return TrimmedWireArrow(
    strokeSegments: trimmed,
    tip: tip,
    wingLeft: Vec2(baseCenter.x + px, baseCenter.y + py),
    wingRight: Vec2(baseCenter.x - px, baseCenter.y - py),
  );
}

/// Returns a copy of [segments] shortened from the end by [trimDistance].
List<CubicSegment> trimSegmentsEnd(
  List<CubicSegment> segments,
  double trimDistance,
) {
  if (segments.isEmpty || trimDistance <= 0) return segments;
  var remaining = trimDistance;
  for (var i = segments.length - 1; i >= 0; i--) {
    final seg = segments[i];
    final len = seg.approximateLength();
    if (len > remaining + 0.5) {
      final t = seg.parameterBeforeEnd(remaining);
      return [
        for (var j = 0; j < i; j++) segments[j],
        seg.subsegmentBefore(t),
      ];
    }
    remaining -= len;
  }
  return [segments.first.subsegmentBefore(0.15)];
}

bool _segmentIntersectsRect(Vec2 a, Vec2 b, Rect2D rect) {
  final dx = b.x - a.x;
  final dy = b.y - a.y;
  final range = _clipEdge(-dx, a.x - rect.left, (0.0, 1.0));
  if (range == null) return false;
  final r2 = _clipEdge(dx, rect.right - a.x, range);
  if (r2 == null) return false;
  final r3 = _clipEdge(-dy, a.y - rect.top, r2);
  if (r3 == null) return false;
  return _clipEdge(dy, rect.bottom - a.y, r3) != null;
}

(double, double)? _clipEdge(double p, double q, (double, double) range) {
  var (t0, t1) = range;
  if (p == 0) return q >= 0 ? range : null;
  final r = q / p;
  if (p < 0) {
    if (r > t1) return null;
    if (r > t0) t0 = r;
  } else {
    if (r < t0) return null;
    if (r < t1) t1 = r;
  }
  return (t0, t1);
}

double _distanceToSegment(Vec2 point, Vec2 a, Vec2 b) {
  final dx = b.x - a.x;
  final dy = b.y - a.y;
  final lenSq = dx * dx + dy * dy;
  if (lenSq == 0) return point.distanceTo(a);
  final t = (((point.x - a.x) * dx + (point.y - a.y) * dy) / lenSq).clamp(
    0.0,
    1.0,
  );
  final proj = Vec2(a.x + t * dx, a.y + t * dy);
  return point.distanceTo(proj);
}
