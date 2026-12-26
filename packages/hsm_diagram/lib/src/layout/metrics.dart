import 'dart:math' as math;

/// Pure-Dart typography and 8px/16px grid-aligned geometry constants for
/// Blender-style state cards.
final class LayoutMetrics {
  /// Height of the colored card header bar.
  final double headerHeight;

  /// Corner radius of each card box.
  final double borderRadius;

  /// Height of each row in the `#212327` lifecycle inset strip.
  final double lifecycleRowHeight;

  /// Vertical padding above and below lifecycle rows.
  final double lifecyclePaddingV;

  /// Height of each event, timer, completion, or branch handler row.
  final double handlerRowHeight;

  /// Vertical padding above and below handler rows.
  final double handlerPaddingV;

  /// Inner horizontal padding inside text rows.
  final double textPaddingH;

  /// Minimum width of a leaf or pseudostate card (multiple of 16px).
  final double minLeafWidth;

  /// Minimum empty body height for a leaf card.
  final double minLeafBodyHeight;

  /// Vertical offset below a card's header where the West intake rail begins.
  final double westIntakeOffset;

  /// Base horizontal gap between adjacent LR ranks (multiple of 16px).
  final double rankGap;

  /// Vertical gap between sibling cards in the same rank (multiple of 16px).
  final double rowGap;

  /// Inner left and right padding of a composite container around child cards.
  final double containerPadH;

  /// Inner top and bottom padding of a composite container around child cards.
  final double containerPadV;

  /// Minimum left alley width reserved for a container's Rank `-1` EntryPoint
  /// column.
  final double entryAlleyMinWidth;

  /// Minimum right padding reserved inside a container declaring `exitPoints`.
  final double exitPortMargin;

  /// Height of each compact left-wall `EntryPoint` branch sub-row pill.
  final double entrySubRowHeight;

  /// Height of an attached `EntryPoint` / `ExitPoint` border port pill.
  final double borderPillHeight;

  /// Height of the subtle label strip at the top of each parallel region band.
  final double regionHeaderHeight;

  /// Inner padding of an orthogonal region band.
  final double regionPadH;

  /// Vertical padding inside an orthogonal region band.
  final double regionPadV;

  /// Minimum clearance between card bounds and the first horizontal corridor
  /// track (ensures corner bend radius `R >= 16px`).
  final double corridorPad;

  /// Center-to-center spacing between adjacent 1D corridor/gutter tracks.
  final double trackSpacing;

  /// Minimum and preferred C1 corner bend radii on 90-degree turns.
  final double minCornerRadius;

  /// Preferred C1 corner bend radius when space permits.
  final double cornerRadius;

  /// Minimum horizontal tangent length leaving or entering sockets.
  final double minSocketTangent;

  /// Minimum vertical separation between adjacent border sockets on one edge.
  final double portSpacing;

  /// Outer margin around the entire scene canvas (multiple of 16px).
  final double canvasMargin;

  /// Creates [LayoutMetrics] with 8px/16px grid-aligned Blender defaults.
  const LayoutMetrics({
    this.headerHeight = 32,
    this.borderRadius = 8,
    this.lifecycleRowHeight = 20,
    this.lifecyclePaddingV = 6,
    this.handlerRowHeight = 24,
    this.handlerPaddingV = 6,
    this.textPaddingH = 14,
    this.minLeafWidth = 160,
    this.minLeafBodyHeight = 24,
    this.westIntakeOffset = 16,
    this.rankGap = 80,
    this.rowGap = 32,
    this.containerPadH = 32,
    this.containerPadV = 32,
    this.entryAlleyMinWidth = 96,
    this.exitPortMargin = 96,
    this.entrySubRowHeight = 20,
    this.borderPillHeight = 22,
    this.regionHeaderHeight = 24,
    this.regionPadH = 32,
    this.regionPadV = 24,
    this.corridorPad = 36,
    this.trackSpacing = 12,
    this.minCornerRadius = 16,
    this.cornerRadius = 24,
    this.minSocketTangent = 28,
    this.portSpacing = 32,
    this.canvasMargin = 48,
  });

  /// Snaps [value] upward to the nearest multiple of `8px`.
  double snap8Up(double value) => (value / 8).ceil() * 8.0;

  /// Snaps [value] upward to the nearest multiple of `16px`.
  double snap16Up(double value) => (value / 16).ceil() * 16.0;

  /// Snaps [value] to the nearest multiple of `16px`.
  double snap16(double value) => (value / 16).round() * 16.0;

  /// Estimates rendered width in logical pixels for a single line of text.
  double estimateTextWidth(String text, {double fontSize = 11.5}) {
    if (text.isEmpty) return 0;
    final scale = fontSize / 11.5;
    var units = 0.0;
    for (var i = 0; i < text.length; i++) {
      final code = text.codeUnitAt(i);
      units += _glyphFactor(code);
    }
    return units * 7.0 * scale;
  }

  /// Computes opaque pill dimensions (`6px` H / `3px` V padding) for a wire
  /// label.
  (double width, double height) measureWireLabel(String text) {
    final textWidth = estimateTextWidth(text, fontSize: 10.5);
    return (math.max(36, textWidth + 12), 18);
  }

  /// Computes the width of an attached `EntryPoint` or `ExitPoint` pill.
  double measureBorderPillWidth(String portName, String? detailText) {
    final portW = estimateTextWidth(portName, fontSize: 10.2);
    if (detailText == null || detailText.isEmpty) {
      return math.max(58, portW + 28);
    }
    final detailW = estimateTextWidth(detailText, fontSize: 10.0);
    return math.max(92, portW + detailW + 40);
  }

  double _glyphFactor(int code) {
    if (code == 32) return 0.55;
    if (code == 105 || code == 108 || code == 73 || code == 46 || code == 58) {
      return 0.65;
    }
    if (code == 109 || code == 119 || code == 77 || code == 87) {
      return 1.25;
    }
    if (code >= 65 && code <= 90) return 1.08;
    return 1.0;
  }
}
