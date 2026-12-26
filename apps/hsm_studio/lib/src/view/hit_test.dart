import 'dart:math' as math;

import 'package:hsm_diagram/hsm_diagram.dart';

/// Category of an interactive diagram hit produced by [hitTestScene].
enum CanvasHitKind {
  /// A handler pill, border port pill, entry branch sub-row, or port socket.
  pillOrPort,

  /// A single routed wire segment.
  wire,

  /// A state card, pseudostate card, or orthogonal region band.
  cardOrRegion,
}

/// Interactive hit-test result carrying a canonical 1:1 YAML [sourceKey].
final class CanvasHit {
  /// Hit category reflecting priority order (`pillOrPort` > `wire` > `cardOrRegion`).
  final CanvasHitKind kind;

  /// Canonical 1:1 YAML `sourceKey` for this element.
  final String sourceKey;

  /// Optional owning card ID when [kind] is [CanvasHitKind.cardOrRegion].
  final String? cardId;

  /// Optional wire ID when [kind] is [CanvasHitKind.wire].
  final String? wireId;

  /// Creates a [CanvasHit].
  const CanvasHit({
    required this.kind,
    required this.sourceKey,
    this.cardId,
    this.wireId,
  });
}

/// Resolved spotlight styling state for a single active 1:1 `sourceKey`.
final class SpotlightState {
  /// Unrelated wire opacity when spotlighting a transition, pill, port, or
  /// history element.
  static const double dimmedWireAlpha = 0.28;

  /// Active canonical `sourceKey`, or `null` when spotlight is inactive.
  final String? activeSourceKey;

  /// True when highlighting a state, region, or lifecycle line (rim-glow ONLY,
  /// keeping all cards and wires at 100% opacity).
  final bool isStateRimMode;

  /// True when spotlighting a transition, handler pill, port, or history hook
  /// (dims unrelated wires to [dimmedWireAlpha]).
  final bool dimUnrelatedWires;

  /// Owning `state:<qualifiedPath>` key whose rim glows in [isStateRimMode].
  final String? rimStateSourceKey;

  /// Exact 1:1 highlighted wire IDs.
  final Set<String> highlightedWireIds;

  /// Highlighted source and target socket IDs.
  final Set<String> highlightedSocketIds;

  const SpotlightState._({
    required this.activeSourceKey,
    required this.isStateRimMode,
    required this.dimUnrelatedWires,
    required this.rimStateSourceKey,
    required this.highlightedWireIds,
    required this.highlightedSocketIds,
  });

  /// Inactive spotlight (100% opacity everywhere, zero glow).
  static const none = SpotlightState._(
    activeSourceKey: null,
    isStateRimMode: false,
    dimUnrelatedWires: false,
    rimStateSourceKey: null,
    highlightedWireIds: {},
    highlightedSocketIds: {},
  );

  /// Resolves spotlight rules for [activeSourceKey] against [scene].
  factory SpotlightState.resolve(
    PositionedScene scene,
    String? activeSourceKey,
  ) {
    if (activeSourceKey == null || activeSourceKey.isEmpty) return none;

    if (SourceSpanIndex.isStateOrLifecycleKey(activeSourceKey)) {
      return SpotlightState._(
        activeSourceKey: activeSourceKey,
        isStateRimMode: true,
        dimUnrelatedWires: false,
        rimStateSourceKey: SourceSpanIndex.owningStateKey(activeSourceKey),
        highlightedWireIds: const {},
        highlightedSocketIds: const {},
      );
    }

    final wireIds = <String>{};
    final socketIds = <String>{};
    for (final wire in scene.wires) {
      if (matchesSourceKey(wire.sourceKey, activeSourceKey)) {
        wireIds.add(wire.id);
        socketIds.add(wire.fromSocketId);
        socketIds.add(wire.toSocketId);
      }
    }
    for (final socket in scene.sockets) {
      if (matchesSourceKey(socket.sourceKey, activeSourceKey)) {
        socketIds.add(socket.id);
      }
    }
    return SpotlightState._(
      activeSourceKey: activeSourceKey,
      isStateRimMode: false,
      dimUnrelatedWires: true,
      rimStateSourceKey: null,
      highlightedWireIds: wireIds,
      highlightedSocketIds: socketIds,
    );
  }

  /// Whether spotlighting is currently active.
  bool get isActive => activeSourceKey != null;

  /// Whether [card] should receive the state rim glow.
  bool glowsCardRim(CardBox card) =>
      isStateRimMode && card.sourceKey == rimStateSourceKey;

  /// Whether [band] should receive the region rim glow.
  bool glowsRegionRim(RegionBand band) =>
      isStateRimMode && band.sourceKey == rimStateSourceKey;

  /// Whether [wire] is highlighted as the active 1:1 segment.
  bool glowsWire(WireNoodle wire) => highlightedWireIds.contains(wire.id);

  /// Opacity multiplier for [wire] (`1.0` in state-rim mode or when matching,
  /// `0.28` for unrelated wires during transition spotlight).
  double wireOpacity(WireNoodle wire) {
    if (!dimUnrelatedWires) return 1.0;
    return glowsWire(wire) ? 1.0 : dimmedWireAlpha;
  }

  /// Whether [socket] is part of the highlighted transition/port endpoints.
  bool glowsSocket(SocketPort socket) =>
      dimUnrelatedWires && highlightedSocketIds.contains(socket.id);

  /// Whether a pill/row with [pillSourceKey] should glow as the active owner.
  bool glowsPill(String? pillSourceKey) =>
      dimUnrelatedWires && matchesSourceKey(pillSourceKey, activeSourceKey);

  /// Whether [candidateKey] matches [targetKey] under strict 1:1 single-segment
  /// rules (exact match, plus parent-key -> branch-index match when caret sits
  /// on a multi-branch port or event header line).
  static bool matchesSourceKey(String? candidateKey, String? targetKey) {
    if (candidateKey == null || targetKey == null) return false;
    if (candidateKey == targetKey) return true;
    if (candidateKey.startsWith('$targetKey#')) return true;
    if (targetKey.endsWith('#shallowHistory') &&
        candidateKey == '${targetKey}Default') {
      return true;
    }
    if (targetKey.endsWith('#deepHistory') &&
        candidateKey == '${targetKey}Default') {
      return true;
    }
    return false;
  }
}

/// Hit-tests [scene] at scene-space [point] with strict priority:
/// 1. Pills & Ports (`EntrySubRow`, `BorderPortPill`, `HandlerRow`,
///    `LifecycleRow`, border/history `SocketPort`).
/// 2. Wire curves within `8.0 / zoomScale` scene pixels (or `18.0 / zoomScale`
///    when [isTouch] is `true`).
/// 3. Innermost state card or orthogonal region band.
CanvasHit? hitTestScene(
  PositionedScene scene,
  Vec2 point, {
  double zoomScale = 1.0,
  bool isTouch = false,
}) {
  final safeZoom = zoomScale.clamp(0.15, 4.0);
  final pillPad = isTouch ? (10.0 / safeZoom).clamp(2.0, 24.0) : 2.0;
  final pillHit = _hitTestPillsAndPorts(scene, point, pad: pillPad);
  if (pillHit != null) return pillHit;

  final wireTolerance = (isTouch ? 18.0 : 8.0) / safeZoom;
  final wire = hitTestWire(scene, point, tolerance: wireTolerance);
  if (wire != null && wire.sourceKey != null) {
    return CanvasHit(kind: .wire, sourceKey: wire.sourceKey!, wireId: wire.id);
  }

  return _hitTestInnermostCardOrRegion(scene, point);
}

/// Formats a concise human-readable label for [sourceKey] (used in mobile
/// canvas selection chips and status summaries).
String describeSourceKey(PositionedScene scene, String sourceKey) {
  final hashIdx = sourceKey.indexOf('#');
  final statePart = hashIdx < 0 ? sourceKey : sourceKey.substring(0, hashIdx);
  final stateName = _shortStateName(statePart);
  if (hashIdx < 0) return 'State · $stateName';

  final detail = sourceKey.substring(hashIdx + 1);
  if (detail.startsWith('on:')) {
    final ev = detail.substring(3).split('#').first;
    return '$ev · $stateName';
  }
  if (detail.startsWith('after:')) {
    final dur = detail.substring(6).split('#').first;
    return 'after $dur · $stateName';
  }
  if (detail.startsWith('entryPoint:')) {
    final port = detail.substring(11).split('#').first;
    return 'entry $port · $stateName';
  }
  if (detail.startsWith('exitPoint:')) {
    final port = detail.substring(10).split('#').first;
    return 'exit $port · $stateName';
  }
  if (detail.startsWith('shallowHistory')) return '[H] · $stateName';
  if (detail.startsWith('deepHistory')) return '[H*] · $stateName';
  return '$detail · $stateName';
}

String _shortStateName(String stateKey) {
  final stripped = stateKey.startsWith('state:')
      ? stateKey.substring(6)
      : stateKey;
  final slash = stripped.lastIndexOf('/');
  return slash < 0 ? stripped : stripped.substring(slash + 1);
}

CanvasHit? _hitTestPillsAndPorts(
  PositionedScene scene,
  Vec2 point, {
  required double pad,
}) {
  for (var i = scene.cards.length - 1; i >= 0; i--) {
    final hit = _hitTestCardPills(scene.cards[i], point, pad: pad);
    if (hit != null) return hit;
  }
  for (var i = scene.sockets.length - 1; i >= 0; i--) {
    final sock = scene.sockets[i];
    if (sock.sourceKey != null && _socketHitContains(sock, point, pad: pad)) {
      return CanvasHit(kind: .pillOrPort, sourceKey: sock.sourceKey!);
    }
  }
  return null;
}

CanvasHit? _hitTestCardPills(CardBox card, Vec2 point, {required double pad}) {
  final borderHit = _hitTestCardBorderPills(card, point, pad: pad);
  if (borderHit != null) return borderHit;
  final rowPad = pad > 2.0 ? pad * 0.5 : 0.0;
  for (final row in card.handlerRows) {
    if (row.sourceKey != null && row.rect.inflate(rowPad).contains(point)) {
      return CanvasHit(kind: .pillOrPort, sourceKey: row.sourceKey!);
    }
  }
  for (final row in card.lifecycleRows) {
    if (row.sourceKey != null && row.rect.inflate(rowPad).contains(point)) {
      return CanvasHit(kind: .pillOrPort, sourceKey: row.sourceKey!);
    }
  }
  return null;
}

CanvasHit? _hitTestCardBorderPills(
  CardBox card,
  Vec2 point, {
  required double pad,
}) {
  for (final sub in card.entrySubRows) {
    if (sub.sourceKey != null && sub.rect.inflate(pad).contains(point)) {
      return CanvasHit(kind: .pillOrPort, sourceKey: sub.sourceKey!);
    }
  }
  for (final pill in card.borderPills) {
    if (pill.sourceKey != null && pill.rect.inflate(pad).contains(point)) {
      return CanvasHit(kind: .pillOrPort, sourceKey: pill.sourceKey!);
    }
  }
  return null;
}

bool _socketHitContains(SocketPort sock, Vec2 point, {required double pad}) {
  if (sock.shape == .barrierPillBar || sock.shape == .intakePillBar) {
    final bh = sock.barHeight ?? 20.0;
    final rect = Rect2D(
      left: sock.center.x - 8 - pad,
      top: sock.center.y - bh / 2 - 4 - pad,
      width: 16 + pad * 2,
      height: bh + 8 + pad * 2,
    );
    return rect.contains(point);
  }
  if (sock.shape == .historyShallow || sock.shape == .historyDeep) {
    final rect = Rect2D(
      left: sock.center.x - 12 - pad,
      top: sock.center.y - 10 - pad,
      width: 24 + pad * 2,
      height: 20 + pad * 2,
    );
    return rect.contains(point);
  }
  if (sock.shape == .diamond || sock.shape == .initialDot) {
    return sock.center.distanceTo(point) <= 9.0 + pad;
  }
  return false;
}

CanvasHit? _hitTestInnermostCardOrRegion(PositionedScene scene, Vec2 point) {
  for (var i = scene.cards.length - 1; i >= 0; i--) {
    final card = scene.cards[i];
    if (!card.rect.contains(point)) continue;
    for (final band in card.regionBands) {
      if (band.sourceKey != null && band.rect.contains(point)) {
        return CanvasHit(
          kind: .cardOrRegion,
          sourceKey: band.sourceKey!,
          cardId: card.id,
        );
      }
    }
    if (card.sourceKey != null) {
      return CanvasHit(
        kind: .cardOrRegion,
        sourceKey: card.sourceKey!,
        cardId: card.id,
      );
    }
  }
  return null;
}

/// Computes the scene-space bounding rectangle of the element(s) matching
/// [sourceKey] for fixed-zoom auto-pan viewport tracking.
Rect2D? boundsForSourceKey(PositionedScene scene, String sourceKey) {
  final acc = _BoundsAccumulator();
  if (SourceSpanIndex.isStateOrLifecycleKey(sourceKey)) {
    _collectStateBounds(scene, SourceSpanIndex.owningStateKey(sourceKey), acc);
  } else {
    _collectTransitionBounds(scene, sourceKey, acc);
  }
  return acc.toRect();
}

void _collectStateBounds(
  PositionedScene scene,
  String stateKey,
  _BoundsAccumulator acc,
) {
  for (final card in scene.cards) {
    if (card.sourceKey == stateKey) acc.include(card.rect);
    for (final band in card.regionBands) {
      if (band.sourceKey == stateKey) acc.include(band.rect);
    }
  }
}

void _collectTransitionBounds(
  PositionedScene scene,
  String sourceKey,
  _BoundsAccumulator acc,
) {
  for (final card in scene.cards) {
    _collectCardPillBounds(card, sourceKey, acc);
  }
  for (final wire in scene.wires) {
    if (!SpotlightState.matchesSourceKey(wire.sourceKey, sourceKey)) continue;
    for (final seg in wire.segments) {
      acc.include(seg.controlBounds);
    }
  }
}

void _collectCardPillBounds(
  CardBox card,
  String sourceKey,
  _BoundsAccumulator acc,
) {
  for (final row in card.handlerRows) {
    if (SpotlightState.matchesSourceKey(row.sourceKey, sourceKey)) {
      acc.include(row.rect);
    }
  }
  for (final pill in card.borderPills) {
    if (SpotlightState.matchesSourceKey(pill.sourceKey, sourceKey)) {
      acc.include(pill.rect);
    }
  }
  for (final sub in card.entrySubRows) {
    if (SpotlightState.matchesSourceKey(sub.sourceKey, sourceKey)) {
      acc.include(sub.rect);
    }
  }
}

final class _BoundsAccumulator {
  double? _minX;
  double? _minY;
  double? _maxX;
  double? _maxY;

  void include(Rect2D r) {
    _minX = _minX == null ? r.left : math.min(_minX!, r.left);
    _minY = _minY == null ? r.top : math.min(_minY!, r.top);
    _maxX = _maxX == null ? r.right : math.max(_maxX!, r.right);
    _maxY = _maxY == null ? r.bottom : math.max(_maxY!, r.bottom);
  }

  Rect2D? toRect() =>
      _minX == null ? null : Rect2D.fromLTRB(_minX!, _minY!, _maxX!, _maxY!);
}

/// Finds the closest [WireNoodle] to [point] within [tolerance] logical pixels.
WireNoodle? hitTestWire(
  PositionedScene scene,
  Vec2 point, {
  double tolerance = 8.0,
}) {
  WireNoodle? bestWire;
  var bestDist = tolerance;
  for (final wire in scene.wires) {
    final dist = wire.distanceToPoint(point);
    if (dist <= bestDist) {
      bestDist = dist;
      bestWire = wire;
    }
  }
  return bestWire;
}

/// Finds the topmost [CardBox] whose colored header bar contains [point].
CardBox? hitTestCardHeader(PositionedScene scene, Vec2 point) {
  for (var i = scene.cards.length - 1; i >= 0; i--) {
    final card = scene.cards[i];
    final headerRect = Rect2D(
      left: card.rect.left,
      top: card.rect.top,
      width: card.rect.width,
      height: card.headerHeight,
    );
    if (headerRect.contains(point)) return card;
  }
  return null;
}

/// Finds the topmost [CardBox] whose outer bounds contain [point].
CardBox? hitTestCard(PositionedScene scene, Vec2 point) {
  for (var i = scene.cards.length - 1; i >= 0; i--) {
    final card = scene.cards[i];
    if (card.rect.contains(point)) return card;
  }
  return null;
}
