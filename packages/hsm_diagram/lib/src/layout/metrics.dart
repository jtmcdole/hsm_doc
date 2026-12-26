import 'dart:math' as math;

/// Pure-Dart typography and geometry constants for Blender-style state cards.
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

  /// Minimum width of a leaf or pseudostate card.
  final double minLeafWidth;

  /// Minimum empty body height for a leaf card without rows.
  final double minLeafBodyHeight;

  /// Base horizontal gap between adjacent LR ranks.
  final double rankGap;

  /// Vertical gap between sibling cards in the same rank.
  final double rowGap;

  /// Inner left and right padding of a composite container around child cards.
  final double containerPadH;

  /// Inner top and bottom padding of a composite container around child cards.
  final double containerPadV;

  /// Extra horizontal margin reserved inside a container when border ports
  /// display inline labels.
  final double borderPortMargin;

  /// Height of the subtle label strip at the top of each parallel region band.
  final double regionHeaderHeight;

  /// Inner padding of an orthogonal region band.
  final double regionPadH;

  /// Vertical padding inside an orthogonal region band.
  final double regionPadV;

  /// Minimum clearance between card bounds and the first horizontal corridor
  /// track.
  final double corridorPad;

  /// Center-to-center spacing between adjacent 1D corridor/gutter tracks.
  final double trackSpacing;

  /// Maximum radius of C1 cubic Bezier corner bends on corridor detours.
  final double cornerRadius;

  /// Minimum vertical separation between adjacent border sockets on one edge.
  final double portSpacing;

  /// Outer margin around the entire scene canvas.
  final double canvasMargin;

  /// Creates [LayoutMetrics] with Blender-calibrated defaults.
  const LayoutMetrics({
    this.headerHeight = 30,
    this.borderRadius = 8,
    this.lifecycleRowHeight = 20,
    this.lifecyclePaddingV = 6,
    this.handlerRowHeight = 22,
    this.handlerPaddingV = 6,
    this.textPaddingH = 14,
    this.minLeafWidth = 148,
    this.minLeafBodyHeight = 12,
    this.rankGap = 76,
    this.rowGap = 28,
    this.containerPadH = 34,
    this.containerPadV = 28,
    this.borderPortMargin = 58,
    this.regionHeaderHeight = 22,
    this.regionPadH = 26,
    this.regionPadV = 18,
    this.corridorPad = 22,
    this.trackSpacing = 10,
    this.cornerRadius = 24,
    this.portSpacing = 28,
    this.canvasMargin = 48,
  });

  /// Estimates rendered width in logical pixels for a single line of text.
  double estimateTextWidth(String text, {double fontSize = 11.5}) {
    if (text.isEmpty) return 0;
    final scale = fontSize / 11.5;
    var units = 0.0;
    for (var i = 0; i < text.length; i++) {
      final code = text.codeUnitAt(i);
      units += _glyphFactor(code);
    }
    return units * 6.9 * scale;
  }

  /// Computes pill dimensions for a wire label.
  (double width, double height) measureWireLabel(String text) {
    final textWidth = estimateTextWidth(text, fontSize: 10.5);
    return (math.max(36, textWidth + 14), 19);
  }

  double _glyphFactor(int code) {
    if (code == 32) return 0.52; // space
    if (code == 105 || code == 108 || code == 73 || code == 46 || code == 58) {
      return 0.62; // narrow glyphs: i, l, I, ., :
    }
    if (code == 109 || code == 119 || code == 77 || code == 87) {
      return 1.28; // wide glyphs: m, w, M, W
    }
    if (code >= 65 && code <= 90) return 1.08; // uppercase
    return 1.0;
  }
}
