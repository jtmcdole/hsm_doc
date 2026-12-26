import 'dart:math' as math;

/// A 1D span occupying a shared vertical gutter or horizontal corridor.
final class TrackInterval {
  /// Identifier of the wire segment claiming this interval.
  final String id;

  /// Lower bound of the interval along the channel axis.
  final double start;

  /// Upper bound of the interval along the channel axis.
  final double end;

  /// Creates a normalized [TrackInterval] with `start <= end`.
  TrackInterval({required this.id, required double a, required double b})
    : start = math.min(a, b),
      end = math.max(a, b);

  /// Span length along the channel axis.
  double get length => end - start;
}

/// Result of greedy 1D interval coloring for one shared routing channel.
final class TrackAssignment {
  /// Track index `0..trackCount - 1` assigned to each interval ID.
  final Map<String, int> tracksById;

  /// Total number of non-overlapping tracks allocated in this channel.
  final int trackCount;

  /// Creates a [TrackAssignment].
  const TrackAssignment({required this.tracksById, required this.trackCount});

  /// Returns the assigned track index for [id], defaulting to `0`.
  int trackOf(String id) => tracksById[id] ?? 0;
}

/// Assigns non-overlapping integer tracks `0..k-1` to 1D corridor intervals.
///
/// Shorter local spans are scheduled first so they receive inner tracks closer
/// to cards, while longer loopbacks wrap cleanly around the outside.
TrackAssignment assignTracks(
  List<TrackInterval> intervals, {
  double padding = 4.0,
}) {
  if (intervals.isEmpty) {
    return const TrackAssignment(tracksById: {}, trackCount: 0);
  }

  final sorted = [...intervals]
    ..sort((a, b) {
      final byLen = a.length.compareTo(b.length);
      if (byLen != 0) return byLen;
      final byStart = a.start.compareTo(b.start);
      if (byStart != 0) return byStart;
      return a.id.compareTo(b.id);
    });

  final tracks = <List<(double, double)>>[];
  final assigned = <String, int>{};

  for (final interval in sorted) {
    final lo = interval.start - padding;
    final hi = interval.end + padding;
    var placedTrack = -1;

    for (var t = 0; t < tracks.length; t++) {
      if (!_overlapsAny(tracks[t], lo, hi)) {
        tracks[t].add((lo, hi));
        placedTrack = t;
        break;
      }
    }

    if (placedTrack == -1) {
      placedTrack = tracks.length;
      tracks.add([(lo, hi)]);
    }
    assigned[interval.id] = placedTrack;
  }

  return TrackAssignment(tracksById: assigned, trackCount: tracks.length);
}

bool _overlapsAny(List<(double, double)> occupied, double lo, double hi) {
  for (final (start, end) in occupied) {
    if (lo < end && hi > start) return true;
  }
  return false;
}
