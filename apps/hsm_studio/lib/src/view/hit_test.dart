import 'package:hsm_diagram/hsm_diagram.dart';

/// Finds the closest [WireNoodle] to [point] within [tolerance] logical pixels.
WireNoodle? hitTestWire(
  PositionedScene scene,
  Vec2 point, {
  double tolerance = 9.0,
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
