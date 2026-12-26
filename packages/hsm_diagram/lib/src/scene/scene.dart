import '../model/document.dart';
import 'geometry.dart';
import 'palette.dart';

/// Visual shape of a [SocketPort] rendered on a card border or start marker.
enum SocketShape {
  /// Filled circular dot (`●`) for external transitions and single card inputs.
  dot,

  /// Hollow circular ring (`◎`) inset 2px inside the border for local handlers.
  hollowRing,

  /// Tall vertical pill bar (`█`) for synchronized multi-region exit barriers.
  barrierPillBar,

  /// Short vertical Join-Bundle fan-in pill bar on a card's West intake rail
  /// when multiple transitions enter the same state.
  intakePillBar,

  /// Rotated diamond (`◈`) for `EntryPoint` and single-region `ExitPoint` ports.
  diamond,

  /// Initial pseudostate start marker (`[*]`).
  initialDot,

  /// Dedicated micro-pin on the top-left header crown receiving `[*]`.
  initialCrownPin,

  /// Shallow history marker or West target socket (`[H]`).
  historyShallow,

  /// Deep history marker or West target socket (`[H*]`).
  historyDeep,
}

/// Stroke rendering style of a [WireNoodle].
enum WireStrokeStyle {
  /// Solid curve for external transitions, structural ports, and initial wires.
  solid,

  /// Long-dashed curve distinguishing `TransitionKind.local` transitions.
  localDashed,

  /// Fine-dotted curve for shallow/deep history transitions and defaults.
  historyDotted,
}

/// Which vertical border edge a [SocketPort] sits on.
enum SocketSide {
  /// Left (incoming) border edge.
  west,

  /// Right (outgoing) border edge.
  east,
}

/// Semantic kind of a lifecycle strip entry inside a [CardBox].
enum LifecycleKind {
  /// Entry action (`entry / ...`).
  entry,

  /// Asynchronous activity (`do / ...`).
  doActivity,

  /// Exit action (`exit / ...`).
  exit,

  /// Deferred event list (`defer : ...`).
  defer,
}

/// A single positioned row inside a card's lifecycle inset strip.
final class LifecycleRow {
  /// Semantic lifecycle category.
  final LifecycleKind kind;

  /// Short monospace prefix label (for example, `entry`, `do`, `exit`, `defer`).
  final String prefix;

  /// Action or deferred-events text.
  final String text;

  /// Positioned row bounds in scene coordinates.
  final Rect2D rect;

  /// Creates a [LifecycleRow].
  const LifecycleRow({
    required this.kind,
    required this.prefix,
    required this.text,
    required this.rect,
  });

  /// Returns this row shifted by ([dx], [dy]).
  LifecycleRow translate(double dx, double dy) => LifecycleRow(
    kind: kind,
    prefix: prefix,
    text: text,
    rect: rect.translate(dx, dy),
  );
}

/// A single positioned event, timer, completion, or branch row inside a card.
final class HandlerRow {
  /// Trigger label (event name, `AFTER 30s`, `completion`, or `else`).
  final String trigger;

  /// Optional guard expression without outer brackets.
  final String? guard;

  /// Optional action label without leading slash.
  final String? action;

  /// Whether this row executes internally without an outgoing socket.
  final bool isInternal;

  /// Local vs. external transition kind for outgoing rows.
  final EdgeKind edgeKind;

  /// Optional outgoing [SocketPort.id] attached to the right edge of this row.
  final String? socketId;

  /// Accent color matching the attached socket and outgoing wire.
  final String color;

  /// Positioned row bounds in scene coordinates.
  final Rect2D rect;

  /// Creates a [HandlerRow].
  const HandlerRow({
    required this.trigger,
    required this.rect,
    this.guard,
    this.action,
    this.isInternal = false,
    this.edgeKind = .local,
    this.socketId,
    this.color = ScenePalette.wireStandard,
  });

  /// Returns this row shifted by ([dx], [dy]).
  HandlerRow translate(double dx, double dy) => HandlerRow(
    trigger: trigger,
    rect: rect.translate(dx, dy),
    guard: guard,
    action: action,
    isInternal: isInternal,
    edgeKind: edgeKind,
    socketId: socketId,
    color: color,
  );
}

/// A compact Rank `-1` branch sub-row pill rendered inside a composite
/// container's left `EntryPoint` alley.
final class EntrySubRow {
  /// Owning `EntryPoint` port name.
  final String portName;

  /// Display text (such as `[hasWarmCache]`, `[else]`, or `/ warmResume`).
  final String text;

  /// Accent color matching the border chain.
  final String color;

  /// Right-edge output socket ID of this sub-row pill.
  final String socketId;

  /// Bounds of the sub-row pill in scene coordinates.
  final Rect2D rect;

  /// Creates an [EntrySubRow].
  const EntrySubRow({
    required this.portName,
    required this.text,
    required this.color,
    required this.socketId,
    required this.rect,
  });

  /// Returns this sub-row shifted by ([dx], [dy]).
  EntrySubRow translate(double dx, double dy) => EntrySubRow(
    portName: portName,
    text: text,
    color: color,
    socketId: socketId,
    rect: rect.translate(dx, dy),
  );
}

/// A labeled horizontal band representing an orthogonal region inside a
/// parallel [CardBox].
final class RegionBand {
  /// Region state ID.
  final String id;

  /// Display label for the region header tag.
  final String title;

  /// Bounds of the region compartment in scene coordinates.
  final Rect2D rect;

  final double? _labelX;

  /// Horizontal X coordinate where the region header label starts.
  double get labelX => _labelX ?? rect.left + 12;

  /// Creates a [RegionBand].
  const RegionBand({
    required this.id,
    required this.title,
    required this.rect,
    double? labelX,
  }) : _labelX = labelX;

  /// Returns this band shifted by ([dx], [dy]).
  RegionBand translate(double dx, double dy) => RegionBand(
    id: id,
    title: title,
    rect: rect.translate(dx, dy),
    labelX: labelX + dx,
  );
}

/// Canvas metadata and background grid configuration for a [PositionedScene].
final class SceneCanvas {
  /// Total canvas width in logical pixels.
  final double width;

  /// Total canvas height in logical pixels.
  final double height;

  /// Minor grid spacing in pixels (default `20`).
  final double minorGridSpacing;

  /// Major grid spacing in pixels (default `100`).
  final double majorGridSpacing;

  /// Canvas background hex color (default Blender `#1b1d20`).
  final String backgroundColor;

  /// Creates a [SceneCanvas].
  const SceneCanvas({
    required this.width,
    required this.height,
    this.minorGridSpacing = 20,
    this.majorGridSpacing = 100,
    this.backgroundColor = ScenePalette.canvasBackground,
  });
}

/// A fully positioned Blender-style state or pseudostate card.
final class CardBox {
  /// Unique state identifier.
  final String id;

  /// Outer card bounds in scene coordinates.
  final Rect2D rect;

  /// Corner radius in logical pixels (default `8`).
  final double borderRadius;

  /// Height of the colored header bar in pixels (default `30`).
  final double headerHeight;

  /// Header fill hex color.
  final String headerColor;

  /// Card body fill hex color.
  final String bodyColor;

  /// Card border stroke hex color.
  final String borderColor;

  /// Display title rendered in the header bar.
  final String title;

  /// Effective node kind (composite, parallel, choice, and so on).
  final NodeKind kind;

  /// Nesting depth (`0` for top-level states inside root).
  final int depth;

  /// Whether this card has no nested children.
  final bool isLeaf;

  /// Whether this container is visually collapsed.
  final bool collapsed;

  /// Number of hidden direct child states or regions when [collapsed] is true.
  final int childCount;

  /// Optional history badges displayed on the header right (`H`, `H*`).
  final List<String> historyBadges;

  /// Bounds of the `#212327` lifecycle inset strip, or `null` if absent.
  final Rect2D? lifecycleRect;

  /// Positioned lifecycle entries (`entry`, `do`, `exit`, `defer`).
  final List<LifecycleRow> lifecycleRows;

  /// Bounds of the bottom handler strip, or `null` if absent.
  final Rect2D? handlerRect;

  /// Positioned event, timer, completion, and internal handler rows.
  final List<HandlerRow> handlerRows;

  /// Compact left-wall sub-row pills for multi-branch or guarded `EntryPoint`s.
  final List<EntrySubRow> entrySubRows;

  /// Absolute Y coordinates of horizontal dashed dividers separating parallel
  /// regions.
  final List<double> dashedDividers;

  /// Positioned horizontal compartments for orthogonal regions.
  final List<RegionBand> regionBands;

  /// Creates a [CardBox].
  const CardBox({
    required this.id,
    required this.rect,
    required this.headerColor,
    required this.bodyColor,
    required this.title,
    required this.kind,
    this.borderRadius = 8,
    this.headerHeight = 30,
    this.borderColor = ScenePalette.cardBorder,
    this.depth = 0,
    this.isLeaf = true,
    this.collapsed = false,
    this.childCount = 0,
    this.historyBadges = const [],
    this.lifecycleRect,
    this.lifecycleRows = const [],
    this.handlerRect,
    this.handlerRows = const [],
    this.entrySubRows = const [],
    this.dashedDividers = const [],
    this.regionBands = const [],
  });

  /// Returns this card and all its sub-geometry shifted by ([dx], [dy]).
  CardBox translate(double dx, double dy) => CardBox(
    id: id,
    rect: rect.translate(dx, dy),
    borderRadius: borderRadius,
    headerHeight: headerHeight,
    headerColor: headerColor,
    bodyColor: bodyColor,
    borderColor: borderColor,
    title: title,
    kind: kind,
    depth: depth,
    isLeaf: isLeaf,
    collapsed: collapsed,
    childCount: childCount,
    historyBadges: historyBadges,
    lifecycleRect: lifecycleRect?.translate(dx, dy),
    lifecycleRows: [
      for (final row in lifecycleRows) row.translate(dx, dy),
    ],
    handlerRect: handlerRect?.translate(dx, dy),
    handlerRows: [
      for (final row in handlerRows) row.translate(dx, dy),
    ],
    entrySubRows: [
      for (final sub in entrySubRows) sub.translate(dx, dy),
    ],
    dashedDividers: [for (final y in dashedDividers) y + dy],
    regionBands: [
      for (final band in regionBands) band.translate(dx, dy),
    ],
  );
}

/// A positioned socket anchor on a card border or start marker.
final class SocketPort {
  /// Unique socket identifier referenced by [WireNoodle] endpoints.
  final String id;

  /// Owning [CardBox.id] (or `__root__` for top-level machine markers).
  final String ownerCardId;

  /// Socket center coordinate on the card's West or East border.
  final Vec2 center;

  /// Visual socket glyph shape.
  final SocketShape shape;

  /// Vertical height when [shape] is [SocketShape.barrierPillBar] or
  /// [SocketShape.intakePillBar].
  final double? barHeight;

  /// Accent fill or stroke color hex string.
  final String color;

  /// Optional inline label shown adjacent to the socket (such as port name).
  final String? label;

  /// Optional explicit label top-left override in scene coordinates (used when
  /// placing an `EntryPoint` header above Rank `-1` branch sub-rows).
  final Vec2? labelPos;

  /// Whether the socket sits on the West (left) or East (right) border.
  final SocketSide side;

  /// Creates a [SocketPort].
  const SocketPort({
    required this.id,
    required this.ownerCardId,
    required this.center,
    required this.shape,
    required this.color,
    required this.side,
    this.barHeight,
    this.label,
    this.labelPos,
  });

  /// Returns this socket shifted by ([dx], [dy]).
  SocketPort translate(double dx, double dy) => SocketPort(
    id: id,
    ownerCardId: ownerCardId,
    center: Vec2(center.x + dx, center.y + dy),
    shape: shape,
    barHeight: barHeight,
    color: color,
    label: label,
    labelPos: labelPos != null ? Vec2(labelPos!.x + dx, labelPos!.y + dy) : null,
    side: side,
  );
}

/// An optional opaque pill label placed along a [WireNoodle].
final class WireLabel {
  /// Text displayed inside the pill.
  final String text;

  /// Pill center position in scene coordinates.
  final Vec2 center;

  /// Computed pill width in logical pixels.
  final double width;

  /// Computed pill height in logical pixels.
  final double height;

  /// Accent color associated with the wire.
  final String color;

  /// Creates a [WireLabel].
  const WireLabel({
    required this.text,
    required this.center,
    required this.width,
    required this.height,
    required this.color,
  });

  /// Bounds of the pill rectangle.
  Rect2D get rect => Rect2D(
    left: center.x - width / 2,
    top: center.y - height / 2,
    width: width,
    height: height,
  );

  /// Returns this label shifted by ([dx], [dy]).
  WireLabel translate(double dx, double dy) => WireLabel(
    text: text,
    center: Vec2(center.x + dx, center.y + dy),
    width: width,
    height: height,
    color: color,
  );
}

/// A cubic-Bezier wire connecting two [SocketPort] anchors.
final class WireNoodle {
  /// Unique wire identifier.
  final String id;

  /// Shared identifier grouping segments of one compound PSSM transition chain.
  final String chainGroupId;

  /// Source [SocketPort.id].
  final String fromSocketId;

  /// Destination [SocketPort.id].
  final String toSocketId;

  /// Wire stroke hex color.
  final String color;

  /// Base wire stroke width in logical pixels.
  final double strokeWidth;

  /// Stroke dash pattern style distinguishing external, local, and history
  /// transitions.
  final WireStrokeStyle strokeStyle;

  /// Optional pill label positioned along this wire.
  final WireLabel? label;

  /// Ordered cubic Bezier segments forming a continuous path from source to
  /// target.
  final List<CubicSegment> segments;

  /// Creates a [WireNoodle].
  const WireNoodle({
    required this.id,
    required this.chainGroupId,
    required this.fromSocketId,
    required this.toSocketId,
    required this.color,
    required this.segments,
    this.strokeWidth = 2.0,
    this.strokeStyle = .solid,
    this.label,
  });

  /// Whether this wire renders with a non-solid dash pattern.
  bool get isDashed => strokeStyle != .solid;

  /// Minimum Euclidean distance from [point] to any segment of this wire.
  double distanceToPoint(Vec2 point) {
    var best = double.infinity;
    for (final segment in segments) {
      final dist = segment.distanceToPoint(point);
      if (dist < best) best = dist;
    }
    return best;
  }

  /// Returns this wire shifted by ([dx], [dy]).
  WireNoodle translate(double dx, double dy) => WireNoodle(
    id: id,
    chainGroupId: chainGroupId,
    fromSocketId: fromSocketId,
    toSocketId: toSocketId,
    color: color,
    strokeWidth: strokeWidth,
    strokeStyle: strokeStyle,
    label: label?.translate(dx, dy),
    segments: [for (final seg in segments) seg.translate(dx, dy)],
  );
}

/// Immutable scene IR shared by the SVG encoder and Flutter `CustomPainter`.
final class PositionedScene {
  /// Optional state machine title.
  final String? title;

  /// Canvas dimensions and grid settings.
  final SceneCanvas canvas;

  /// Cards in paint order (outer containers before nested children).
  final List<CardBox> cards;

  /// Positioned sockets on card borders and start markers.
  final List<SocketPort> sockets;

  /// Routed cubic Bezier wires connecting sockets.
  final List<WireNoodle> wires;

  /// Creates a [PositionedScene].
  const PositionedScene({
    required this.canvas,
    required this.cards,
    required this.sockets,
    required this.wires,
    this.title,
  });
}
