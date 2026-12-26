import '../model/document.dart';
import 'geometry.dart';
import 'palette.dart';

/// Visual shape of a [SocketPort] rendered on a card border or start marker.
enum SocketShape {
  /// Filled circular dot (`●`) for external transitions and single card inputs.
  dot,

  /// Hollow circular ring (`◎`) for local transitions and interior anchors.
  hollowRing,

  /// Tall vertical pill bar (`█`) attached to the left of a synchronized
  /// multi-region `ExitPoint` pill.
  barrierPillBar,

  /// Short vertical Join-Bundle fan-in pill bar on a card's West intake rail
  /// when multiple transitions enter the same state.
  intakePillBar,

  /// Rotated diamond (`◈`) anchored directly on an `EntryPoint` or `ExitPoint`
  /// pill border edge.
  diamond,

  /// Initial pseudostate start marker (`[*]`).
  initialDot,

  /// Dedicated micro-pin on the top-left header crown receiving `[*]`.
  initialCrownPin,

  /// Shallow history socket box (`[H]`) anchored on the left border.
  historyShallow,

  /// Deep history socket box (`[H*]`) anchored on the left border.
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

/// Which vertical border edge a [SocketPort] or [BorderPortPill] sits on.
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

  /// Short monospace prefix label (`entry`, `do`, `exit`, `defer`).
  final String prefix;

  /// Action or deferred-events text.
  final String text;

  /// Positioned row bounds in scene coordinates.
  final Rect2D rect;

  /// Canonical 1:1 YAML source key (e.g. `state:session#entry`).
  final String? sourceKey;

  /// Creates a [LifecycleRow].
  const LifecycleRow({
    required this.kind,
    required this.prefix,
    required this.text,
    required this.rect,
    this.sourceKey,
  });

  /// Returns this row shifted by ([dx], [dy]).
  LifecycleRow translate(double dx, double dy) => LifecycleRow(
    kind: kind,
    prefix: prefix,
    text: text,
    rect: rect.translate(dx, dy),
    sourceKey: sourceKey,
  );
}

/// A single positioned event, timer, completion, or branch row inside a card.
final class HandlerRow {
  /// Trigger label (event name, duration like `30s`, `completion`, or `else`).
  final String trigger;

  /// Optional guard expression without outer brackets.
  final String? guard;

  /// Optional action label without leading slash.
  final String? action;

  /// Whether this row executes internally without an outgoing socket.
  final bool isInternal;

  /// Whether this row is a downward `local` transition targeting a descendant
  /// (rendered left-aligned with a left-edge hollow ring `◎`).
  final bool isDownwardLocal;

  /// Horizontal inset from [rect.left] where a downward-local `◎` socket and
  /// pill start (clears any left-wall `EntryPoint` pills when present).
  final double downwardLocalX;

  /// Horizontal inset from [rect.left] where a shrink-fit internal transition
  /// pill starts (indented past any downward-local interior lane).
  final double internalLeftX;

  /// Whether this row is a relative time-triggered (`after`) timer row
  /// rendered with an inline stopwatch vector icon.
  final bool isAfter;

  /// Local vs. external transition kind for outgoing rows.
  final EdgeKind edgeKind;

  /// Optional outgoing [SocketPort.id] attached to this row.
  final String? socketId;

  /// Accent color matching the attached socket and outgoing wire.
  final String color;

  /// Positioned row bounds in scene coordinates.
  final Rect2D rect;

  /// Canonical 1:1 YAML source key (e.g. `state:idle#on:warmStart`).
  final String? sourceKey;

  /// Creates a [HandlerRow].
  const HandlerRow({
    required this.trigger,
    required this.rect,
    this.guard,
    this.action,
    this.isInternal = false,
    this.isDownwardLocal = false,
    this.downwardLocalX = 44,
    this.internalLeftX = 10,
    this.isAfter = false,
    this.edgeKind = .local,
    this.socketId,
    this.color = ScenePalette.wireStandard,
    this.sourceKey,
  });

  /// Returns this row shifted by ([dx], [dy]).
  HandlerRow translate(double dx, double dy) => HandlerRow(
    trigger: trigger,
    rect: rect.translate(dx, dy),
    guard: guard,
    action: action,
    isInternal: isInternal,
    isDownwardLocal: isDownwardLocal,
    downwardLocalX: downwardLocalX,
    internalLeftX: internalLeftX,
    isAfter: isAfter,
    edgeKind: edgeKind,
    socketId: socketId,
    color: color,
    sourceKey: sourceKey,
  );
}

/// An attached border port pill docked flush against a container's interior
/// West (`EntryPoint`) or East (`ExitPoint`) wall directly on its diamond `◈`.
final class BorderPortPill {
  /// Port name displayed on the pill (for example, `warm`, `cold`, `success`).
  final String portName;

  /// Optional inline detail text separated by a subtle divider (such as
  /// `/ warmResume` or `⇥ default`).
  final String? detailText;

  /// Accent color shared with the border diamond and chain wires.
  final String color;

  /// Which container border wall this pill docks onto.
  final SocketSide side;

  /// Associated border diamond or barrier bar socket ID (`ep:...` or `xp:...`).
  final String socketId;

  /// Whether this East pill docks flush against a border-mounted synchronizing
  /// barrier bar rather than straddling an East diamond.
  final bool flushToBarrier;

  /// Whether this 1-unit West `EntryPoint` pill attaches flush to a right-hand
  /// stack of split branch cells.
  final bool isSplitRoot;

  /// Whether this pill is an interior history-default action badge docked
  /// flush to the right edge of a left-border `[H]` / `[H*]` socket.
  final bool isHistoryDetail;

  /// Bounds of the attached pill (or left neck when [isSplitRoot] is true) in
  /// scene coordinates.
  final Rect2D rect;

  /// Bounds of the expanded right-hand choice chamber when [isSplitRoot] is
  /// true, merged with [rect] into one continuous stepped outer contour.
  final Rect2D? splitChamberRect;

  /// Canonical 1:1 YAML source key (e.g. `state:session#entryPoint:warm`).
  final String? sourceKey;

  /// Creates a [BorderPortPill].
  const BorderPortPill({
    required this.portName,
    required this.color,
    required this.side,
    required this.socketId,
    required this.rect,
    this.detailText,
    this.flushToBarrier = false,
    this.isSplitRoot = false,
    this.isHistoryDetail = false,
    this.splitChamberRect,
    this.sourceKey,
  });

  /// Returns this pill shifted by ([dx], [dy]).
  BorderPortPill translate(double dx, double dy) => BorderPortPill(
    portName: portName,
    detailText: detailText,
    color: color,
    side: side,
    socketId: socketId,
    rect: rect.translate(dx, dy),
    flushToBarrier: flushToBarrier,
    isSplitRoot: isSplitRoot,
    isHistoryDetail: isHistoryDetail,
    splitChamberRect: splitChamberRect?.translate(dx, dy),
    sourceKey: sourceKey,
  );
}

/// A compact branch cell attached flush to the right edge of a 1-unit West
/// multi-branch `EntryPoint` pill (ordered in YAML order with `[else]` last).
final class EntrySubRow {
  /// Owning `EntryPoint` port name.
  final String portName;

  /// Display text (such as `[hasWarmCache]` or `[else]`).
  final String text;

  /// Accent color matching the border chain.
  final String color;

  /// Right-edge output socket ID of this branch cell.
  final String socketId;

  /// Whether this cell is the top cell of its branch stack.
  final bool isFirst;

  /// Whether this cell is the bottom cell of its branch stack.
  final bool isLast;

  /// Bounds of the branch cell in scene coordinates.
  final Rect2D rect;

  /// Canonical 1:1 YAML source key (e.g. `state:session#entryPoint:cold#0`).
  final String? sourceKey;

  /// Creates an [EntrySubRow].
  const EntrySubRow({
    required this.portName,
    required this.text,
    required this.color,
    required this.socketId,
    required this.rect,
    this.isFirst = true,
    this.isLast = true,
    this.sourceKey,
  });

  /// Returns this sub-row shifted by ([dx], [dy]).
  EntrySubRow translate(double dx, double dy) => EntrySubRow(
    portName: portName,
    text: text,
    color: color,
    socketId: socketId,
    rect: rect.translate(dx, dy),
    isFirst: isFirst,
    isLast: isLast,
    sourceKey: sourceKey,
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

  /// Canonical 1:1 YAML source key (e.g. `state:pipeline/buildRegion`).
  final String? sourceKey;

  /// Creates a [RegionBand].
  const RegionBand({
    required this.id,
    required this.title,
    required this.rect,
    double? labelX,
    this.sourceKey,
  }) : _labelX = labelX;

  /// Returns this band shifted by ([dx], [dy]).
  RegionBand translate(double dx, double dy) => RegionBand(
    id: id,
    title: title,
    rect: rect.translate(dx, dy),
    labelX: labelX + dx,
    sourceKey: sourceKey,
  );
}

/// Canvas metadata and 16px/80px background grid configuration.
final class SceneCanvas {
  /// Total canvas width in logical pixels.
  final double width;

  /// Total canvas height in logical pixels.
  final double height;

  /// Minor grid spacing in pixels (default `16`).
  final double minorGridSpacing;

  /// Major grid spacing in pixels (default `80`).
  final double majorGridSpacing;

  /// Canvas background hex color (default Blender `#1b1d20`).
  final String backgroundColor;

  /// Creates a [SceneCanvas].
  const SceneCanvas({
    required this.width,
    required this.height,
    this.minorGridSpacing = 16,
    this.majorGridSpacing = 80,
    this.backgroundColor = ScenePalette.canvasBackground,
  });
}

/// A fully positioned Blender-style state or pseudostate card.
final class CardBox {
  /// Unique state identifier.
  final String id;

  /// Outer card bounds in scene coordinates (snapped to the 8px/16px grid).
  final Rect2D rect;

  /// Corner radius in logical pixels (default `8`).
  final double borderRadius;

  /// Height of the colored header bar in pixels (default `32`).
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

  /// Bounds of the `#212327` lifecycle inset strip, or `null` if absent.
  final Rect2D? lifecycleRect;

  /// Positioned lifecycle entries (`entry`, `do`, `exit`, `defer`).
  final List<LifecycleRow> lifecycleRows;

  /// Bounds of the bottom handler strip, or `null` if absent.
  final Rect2D? handlerRect;

  /// Positioned event, timer, completion, and internal handler rows in YAML
  /// declaration order.
  final List<HandlerRow> handlerRows;

  /// Attached `EntryPoint` and `ExitPoint` border pills docked flush to the
  /// container's interior walls.
  final List<BorderPortPill> borderPills;

  /// Compact left-wall branch sub-row pills docked beside multi-branch
  /// `EntryPoint` pills.
  final List<EntrySubRow> entrySubRows;

  /// Absolute Y coordinates of horizontal dashed dividers separating parallel
  /// regions.
  final List<double> dashedDividers;

  /// Positioned horizontal compartments for orthogonal regions.
  final List<RegionBand> regionBands;

  /// Canonical 1:1 YAML source key (e.g. `state:session/ready`).
  final String? sourceKey;

  /// Creates a [CardBox].
  const CardBox({
    required this.id,
    required this.rect,
    required this.headerColor,
    required this.bodyColor,
    required this.title,
    required this.kind,
    this.borderRadius = 8,
    this.headerHeight = 32,
    this.borderColor = ScenePalette.cardBorder,
    this.depth = 0,
    this.isLeaf = true,
    this.collapsed = false,
    this.childCount = 0,
    this.lifecycleRect,
    this.lifecycleRows = const [],
    this.handlerRect,
    this.handlerRows = const [],
    this.borderPills = const [],
    this.entrySubRows = const [],
    this.dashedDividers = const [],
    this.regionBands = const [],
    this.sourceKey,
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
    lifecycleRect: lifecycleRect?.translate(dx, dy),
    lifecycleRows: [
      for (final row in lifecycleRows) row.translate(dx, dy),
    ],
    handlerRect: handlerRect?.translate(dx, dy),
    handlerRows: [
      for (final row in handlerRows) row.translate(dx, dy),
    ],
    borderPills: [
      for (final pill in borderPills) pill.translate(dx, dy),
    ],
    entrySubRows: [
      for (final sub in entrySubRows) sub.translate(dx, dy),
    ],
    dashedDividers: [for (final y in dashedDividers) y + dy],
    regionBands: [
      for (final band in regionBands) band.translate(dx, dy),
    ],
    sourceKey: sourceKey,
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

  /// Optional inline label shown on a collapsed card's border socket.
  final String? label;

  /// Whether the socket sits on the West (left) or East (right) border.
  final SocketSide side;

  /// Canonical 1:1 YAML source key for this socket or border port.
  final String? sourceKey;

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
    this.sourceKey,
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
    side: side,
    sourceKey: sourceKey,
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

  /// Whether this wire terminates with a filled directional arrowhead.
  final bool hasArrowhead;

  /// Pullback distance from the final endpoint to the arrowhead tip so the tip
  /// touches the socket or pill edge cleanly.
  final double tipPullback;

  /// Optional pill label positioned along this wire.
  final WireLabel? label;

  /// Canonical 1:1 YAML source key of the exact single declaration that
  /// emitted this wire segment (never bundled across multi-hop port chains).
  final String? sourceKey;

  /// Ordered cubic Bezier segments forming a continuous path from source to
  /// target (used for analytical hover hit-testing and geometric checks).
  final List<CubicSegment> segments;

  final List<List<CubicSegment>>? _strokeRuns;

  /// Stroke subpaths rendered by SVG and Flutter; splits cleanly at inline
  /// [label] left/right pill boundaries so no stroke runs inside the pill.
  List<List<CubicSegment>> get strokeRuns => _strokeRuns ?? [segments];

  /// Creates a [WireNoodle].
  const WireNoodle({
    required this.id,
    required this.chainGroupId,
    required this.fromSocketId,
    required this.toSocketId,
    required this.color,
    required this.segments,
    List<List<CubicSegment>>? strokeRuns,
    this.strokeWidth = 2.0,
    this.strokeStyle = .solid,
    this.hasArrowhead = false,
    this.tipPullback = 0.0,
    this.label,
    this.sourceKey,
  }) : _strokeRuns = strokeRuns;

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
    hasArrowhead: hasArrowhead,
    tipPullback: tipPullback,
    label: label?.translate(dx, dy),
    sourceKey: sourceKey,
    segments: [for (final seg in segments) seg.translate(dx, dy)],
    strokeRuns: _strokeRuns == null
        ? null
        : [
            for (final run in _strokeRuns)
              [for (final seg in run) seg.translate(dx, dy)],
          ],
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
