import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:hsm_diagram/hsm_diagram.dart';

import 'hit_test.dart';

/// Paints a pure-Dart [PositionedScene] on a Flutter [Canvas] with visual
/// parity to [SvgEncoder] and 1:1 editor/canvas spotlight highlighting.
final class ScenePainter extends CustomPainter {
  /// Positioned statechart IR to draw.
  final PositionedScene scene;

  /// Whether to paint the 16px minor / 80px major Blender dark grid.
  final bool showGrid;

  /// Optional 1:1 canonical `sourceKey` spotlighted from the editor caret,
  /// canvas hover preview, or pinned selection.
  final String? activeSpotlightKey;

  /// Bundled sans-serif family name registered in `pubspec.yaml`.
  static const sansFontFamily = 'HsmSans';

  /// Bundled monospace family name registered in `pubspec.yaml`.
  static const monoFontFamily = 'HsmMono';

  /// Creates a [ScenePainter].
  const ScenePainter({
    required this.scene,
    this.showGrid = true,
    this.activeSpotlightKey,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final spotlight = SpotlightState.resolve(scene, activeSpotlightKey);
    _paintBackground(canvas);
    _paintTitleBadge(canvas);

    for (final card in scene.cards) {
      _paintCard(canvas, card, spotlight);
    }
    for (final wire in scene.wires) {
      _paintWire(canvas, wire, spotlight);
    }
    for (final socket in scene.sockets) {
      _paintSocket(canvas, socket, spotlight);
    }
    for (final wire in scene.wires) {
      if (wire.label case final label?) {
        _paintWireLabel(canvas, label, wire, spotlight);
      }
    }
  }

  @override
  bool shouldRepaint(covariant ScenePainter oldDelegate) =>
      !identical(oldDelegate.scene, scene) ||
      oldDelegate.showGrid != showGrid ||
      oldDelegate.activeSpotlightKey != activeSpotlightKey;

  void _paintBackground(Canvas canvas) {
    final w = scene.canvas.width;
    final h = scene.canvas.height;
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, h),
      Paint()..color = _parseHex(scene.canvas.backgroundColor),
    );
    if (!showGrid) return;

    final minorStep = scene.canvas.minorGridSpacing;
    final majorStep = scene.canvas.majorGridSpacing;
    final minorPaint = Paint()
      ..color = _parseHex(ScenePalette.gridMinor)
      ..strokeWidth = 1;
    final majorPaint = Paint()
      ..color = _parseHex(ScenePalette.gridMajor)
      ..strokeWidth = 1;

    for (var x = 0.0; x <= w; x += minorStep) {
      final isMajor = (x % majorStep).abs() < 0.01;
      canvas.drawLine(
        Offset(x, 0),
        Offset(x, h),
        isMajor ? majorPaint : minorPaint,
      );
    }
    for (var y = 0.0; y <= h; y += minorStep) {
      final isMajor = (y % majorStep).abs() < 0.01;
      canvas.drawLine(
        Offset(0, y),
        Offset(w, y),
        isMajor ? majorPaint : minorPaint,
      );
    }
  }

  void _paintTitleBadge(Canvas canvas) {
    final title = scene.title;
    if (title == null || title.isEmpty) return;
    final tp = _layoutText(
      title,
      TextStyle(
        fontFamily: sansFontFamily,
        color: _parseHex(ScenePalette.titleText),
        fontSize: 13,
        fontWeight: FontWeight.w700,
      ),
    );
    final badgeW = tp.width + 38;
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(24, 16, badgeW, 28),
      const Radius.circular(6),
    );
    canvas.drawRRect(rrect, Paint()..color = const Color(0xFF25282E));
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = _parseHex(ScenePalette.cardBorder)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    canvas.drawCircle(
      const Offset(38, 30),
      4,
      Paint()..color = _parseHex(ScenePalette.wireBorder),
    );
    tp.paint(canvas, Offset(49, 30 - tp.height / 2));
  }

  void _paintCard(Canvas canvas, CardBox card, SpotlightState spotlight) {
    final rect = _toRect(card.rect);
    final radius = Radius.circular(card.borderRadius);
    final rrect = RRect.fromRectAndRadius(rect, radius);

    if (card.depth == 0) {
      canvas.drawRRect(
        rrect.shift(const Offset(0, 3)),
        Paint()
          ..color = const Color(0x5A000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
    }

    // Clip card body, header, and strips to the exact outer RRect so the
    // header fill meets the outer border stroke with zero 1px gap or AA seam.
    canvas.save();
    canvas.clipRRect(rrect);
    canvas.drawRect(rect, Paint()..color = _parseHex(card.bodyColor));

    _paintCardHeader(canvas, card, rect);
    _paintLifecycleStrip(canvas, card);
    _paintRegionBands(canvas, card);
    _paintBorderPills(canvas, card);
    _paintEntrySubRows(canvas, card);
    _paintHandlerStrip(canvas, card);
    _paintSpotlightPillsOnCard(canvas, card, spotlight);
    canvas.restore();

    final glowsRim = spotlight.glowsCardRim(card);
    if (glowsRim) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..color = const Color(0xFF56D4C0).withValues(alpha: 0.72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.5
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      );
    }
    for (final band in card.regionBands) {
      if (!spotlight.glowsRegionRim(band)) continue;
      final bandRect = RRect.fromRectAndRadius(
        _toRect(band.rect).deflate(1),
        const Radius.circular(4),
      );
      canvas.drawRRect(
        bandRect,
        Paint()
          ..color = const Color(0xFF56D4C0).withValues(alpha: 0.72)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.0
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      );
      canvas.drawRRect(
        bandRect,
        Paint()
          ..color = const Color(0xFF56D4C0)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
    }
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = glowsRim
            ? const Color(0xFF56D4C0)
            : _parseHex(card.borderColor)
        ..style = PaintingStyle.stroke
        ..strokeWidth = glowsRim ? 2.0 : 1.25,
    );
  }

  void _paintSpotlightPillsOnCard(
    Canvas canvas,
    CardBox card,
    SpotlightState spotlight,
  ) {
    if (!spotlight.dimUnrelatedWires) return;
    for (final pill in card.borderPills) {
      if (!spotlight.glowsPill(pill.sourceKey)) continue;
      _drawPillGlow(canvas, pill.rect, pill.color);
    }
    for (final sub in card.entrySubRows) {
      if (!spotlight.glowsPill(sub.sourceKey)) continue;
      _drawPillGlow(canvas, sub.rect, sub.color);
    }
    for (final row in card.handlerRows) {
      if (!spotlight.glowsPill(row.sourceKey)) continue;
      _drawPillGlow(canvas, row.rect.inflate(-1), row.color);
    }
  }

  void _drawPillGlow(Canvas canvas, Rect2D rect, String colorHex) {
    final color = _parseHex(colorHex);
    final rrect = RRect.fromRectAndRadius(
      _toRect(rect),
      const Radius.circular(4),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = color.withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
  }

  void _paintCardHeader(Canvas canvas, CardBox card, Rect rect) {
    final headerRect = Rect.fromLTWH(
      rect.left,
      rect.top,
      rect.width,
      card.headerHeight,
    );
    canvas.drawRect(headerRect, Paint()..color = _parseHex(card.headerColor));
    canvas.drawLine(
      Offset(rect.left, rect.top + card.headerHeight),
      Offset(rect.right, rect.top + card.headerHeight),
      Paint()
        ..color = const Color(0xFF181A1E)
        ..strokeWidth = 1,
    );

    final titleColor = _parseHex(ScenePalette.titleText);
    final cy = rect.top + card.headerHeight / 2;
    var cursorX = rect.left + 12;

    if (card.collapsed) {
      final chevron = Path()
        ..moveTo(cursorX, cy - 4)
        ..lineTo(cursorX + 6.5, cy)
        ..lineTo(cursorX, cy + 4)
        ..close();
      canvas.drawPath(chevron, Paint()..color = titleColor);
      cursorX += 11;
    }

    if (_headerIconKind(card.kind) case final iconKind?) {
      _paintVectorIcon(
        canvas,
        iconKind,
        offset: Offset(cursorX, cy - 6),
        color: titleColor,
      );
      cursorX += 17;
    }

    final titlePainter = _layoutText(
      card.title,
      TextStyle(
        fontFamily: sansFontFamily,
        color: titleColor,
        fontSize: 12.2,
        fontWeight: FontWeight.w700,
      ),
    );
    titlePainter.paint(canvas, Offset(cursorX, cy - titlePainter.height / 2));

    if (card.collapsed && card.childCount > 0) {
      final tag = '${card.childCount}';
      final bw = tag.length * 6.8 + 14;
      final badgeX = rect.right - 10 - bw;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(badgeX, cy - 9, bw, 18),
          const Radius.circular(9),
        ),
        Paint()..color = const Color(0xB81B1D20),
      );
      _drawCenteredText(
        canvas,
        tag,
        Offset(badgeX + bw / 2, cy),
        style: TextStyle(
          fontFamily: monoFontFamily,
          color: _parseHex(ScenePalette.mutedText),
          fontSize: 9.8,
        ),
      );
    }
  }

  void _paintLifecycleStrip(Canvas canvas, CardBox card) {
    final strip = card.lifecycleRect;
    if (strip == null || card.lifecycleRows.isEmpty) return;
    final rect = Rect.fromLTWH(
      strip.left,
      strip.top,
      strip.width,
      strip.height,
    );
    canvas.drawRect(
      rect,
      Paint()..color = _parseHex(ScenePalette.lifecycleSurface),
    );
    canvas.drawLine(
      Offset(rect.left, rect.bottom),
      Offset(rect.right, rect.bottom),
      Paint()
        ..color = _parseHex(ScenePalette.cardBorder).withValues(alpha: 0.55)
        ..strokeWidth = 1,
    );

    for (final row in card.lifecycleRows) {
      final (iconKind, accentHex) = _lifecycleStyle(row.kind);
      _paintVectorIcon(
        canvas,
        iconKind,
        offset: Offset(row.rect.left + 11, row.rect.centerY - 5.5),
        color: _parseHex(accentHex),
        size: 11,
      );
      final painter = TextPainter(
        text: TextSpan(
          style: const TextStyle(fontFamily: monoFontFamily, fontSize: 10.6),
          children: [
            TextSpan(
              text: '${row.prefix} ',
              style: TextStyle(color: _parseHex(ScenePalette.mutedText)),
            ),
            TextSpan(
              text: row.text,
              style: TextStyle(color: _parseHex(ScenePalette.titleText)),
            ),
          ],
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(
        canvas,
        Offset(row.rect.left + 26, row.rect.centerY - painter.height / 2),
      );
    }
  }

  void _paintRegionBands(Canvas canvas, CardBox card) {
    for (final band in card.regionBands) {
      final tp = _layoutText(
        band.title,
        TextStyle(
          fontFamily: monoFontFamily,
          color: _parseHex(ScenePalette.mutedText),
          fontSize: 9.8,
        ),
      );
      tp.paint(canvas, Offset(band.labelX, band.rect.top + 12 - tp.height / 2));
    }
    final dividerPaint = Paint()
      ..color = _parseHex(ScenePalette.parallelDivider)
      ..strokeWidth = 1.25;
    for (final y in card.dashedDividers) {
      _drawDashedLine(
        canvas,
        Offset(card.rect.left + 2, y),
        Offset(card.rect.right - 2, y),
        dividerPaint,
      );
    }
  }

  void _paintBorderPills(Canvas canvas, CardBox card) {
    for (final pill in card.borderPills) {
      if (pill.isHistoryDetail && pill.detailText != null) {
        _paintHistoryDetailPill(canvas, pill);
      } else {
        _paintStandardBorderPill(canvas, pill);
      }
    }
  }

  void _paintHistoryDetailPill(Canvas canvas, BorderPortPill pill) {
    final r = _toRect(pill.rect);
    final color = _parseHex(pill.color);
    final rrect = RRect.fromRectAndCorners(
      r,
      topRight: const Radius.circular(4),
      bottomRight: const Radius.circular(4),
    );
    canvas.drawRRect(
      rrect,
      Paint()..color = _parseHex(ScenePalette.wirePillSurface),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = color.withValues(alpha: 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.15,
    );
    _drawCenteredText(
      canvas,
      pill.detailText!,
      r.center,
      style: TextStyle(
        fontFamily: monoFontFamily,
        color: _parseHex(ScenePalette.actionText),
        fontSize: 9.6,
      ),
    );
  }

  void _paintStandardBorderPill(Canvas canvas, BorderPortPill pill) {
    if (pill.isSplitRoot && pill.splitChamberRect != null) {
      _paintSteppedSplitBorderPill(canvas, pill, pill.splitChamberRect!);
      return;
    }
    final r = _toRect(pill.rect);
    final color = _parseHex(pill.color);
    final rrect = RRect.fromRectAndRadius(r, const Radius.circular(4));
    canvas.drawRRect(
      rrect,
      Paint()..color = _parseHex(ScenePalette.wirePillSurface),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = color.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );

    final portStyle = TextStyle(
      fontFamily: monoFontFamily,
      color: color,
      fontSize: 10,
      fontWeight: FontWeight.w700,
    );

    final detail = pill.detailText;
    if (pill.side == .west && detail != null && detail.isNotEmpty) {
      _paintSplitBorderPillLabel(canvas, r, pill, detail, color, portStyle);
      return;
    }
    final centerX = pill.flushToBarrier
        ? r.center.dx
        : (pill.side == .west
              ? r.left + 8 + (r.width - 12) / 2
              : r.left + 4 + (r.width - 12) / 2);
    _drawCenteredText(
      canvas,
      pill.portName,
      Offset(centerX, r.center.dy),
      style: portStyle,
    );
  }

  void _paintSteppedSplitBorderPill(
    Canvas canvas,
    BorderPortPill pill,
    Rect2D chamber,
  ) {
    final neck = pill.rect;
    final color = _parseHex(pill.color);
    final path = _buildSteppedSplitPath(neck, chamber);
    canvas.drawPath(
      path,
      Paint()..color = _parseHex(ScenePalette.wirePillSurface),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = color.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    canvas.drawLine(
      Offset(neck.right, neck.top + 4),
      Offset(neck.right, neck.bottom - 4),
      Paint()
        ..color = color.withValues(alpha: 0.35)
        ..strokeWidth = 1,
    );
    final neckCenterX = neck.left + 8 + (neck.width - 12) / 2;
    _drawCenteredText(
      canvas,
      pill.portName,
      Offset(neckCenterX, neck.centerY),
      style: TextStyle(
        fontFamily: monoFontFamily,
        color: color,
        fontSize: 10,
        fontWeight: FontWeight.w700,
      ),
    );
  }

  Path _buildSteppedSplitPath(Rect2D neck, Rect2D chamber) {
    const r = 4.0;
    final x0 = neck.left;
    final x1 = neck.right;
    final x2 = chamber.right;
    final yTop = neck.top;
    final yBot = neck.bottom;
    final y0 = chamber.top;
    final y1 = chamber.bottom;
    final rs = math.max(
      0.0,
      math.min(r, math.min((yTop - y0) / 2, (y1 - yBot) / 2)),
    );

    return Path()
      ..moveTo(x0 + r, yTop)
      ..lineTo(x1 - rs, yTop)
      ..quadraticBezierTo(x1, yTop, x1, yTop - rs)
      ..lineTo(x1, y0 + rs)
      ..quadraticBezierTo(x1, y0, x1 + rs, y0)
      ..lineTo(x2 - r, y0)
      ..quadraticBezierTo(x2, y0, x2, y0 + r)
      ..lineTo(x2, y1 - r)
      ..quadraticBezierTo(x2, y1, x2 - r, y1)
      ..lineTo(x1 + rs, y1)
      ..quadraticBezierTo(x1, y1, x1, y1 - rs)
      ..lineTo(x1, yBot + rs)
      ..quadraticBezierTo(x1, yBot, x1 - rs, yBot)
      ..lineTo(x0 + r, yBot)
      ..quadraticBezierTo(x0, yBot, x0, yBot - r)
      ..lineTo(x0, yTop + r)
      ..quadraticBezierTo(x0, yTop, x0 + r, yTop)
      ..close();
  }

  void _paintSplitBorderPillLabel(
    Canvas canvas,
    Rect r,
    BorderPortPill pill,
    String detail,
    Color color,
    TextStyle portStyle,
  ) {
    final portTp = _layoutText(pill.portName, portStyle);
    final portX = r.left + 10.5;
    portTp.paint(canvas, Offset(portX, r.center.dy - portTp.height / 2));

    final divX = portX + portTp.width + 5;
    canvas.drawLine(
      Offset(divX, r.top + 4),
      Offset(divX, r.bottom - 4),
      Paint()
        ..color = color.withValues(alpha: 0.35)
        ..strokeWidth = 1,
    );

    final detailTp = _layoutText(
      detail,
      TextStyle(
        fontFamily: monoFontFamily,
        color: _parseHex(_detailColor(detail)),
        fontSize: 9.6,
      ),
    );
    detailTp.paint(canvas, Offset(divX + 5, r.center.dy - detailTp.height / 2));
  }

  void _paintEntrySubRows(Canvas canvas, CardBox card) {
    for (final sub in card.entrySubRows) {
      final r = _toRect(sub.rect);
      final textHex = sub.text == '[else]'
          ? ScenePalette.mutedText
          : (sub.text.startsWith('[')
                ? ScenePalette.guardText
                : ScenePalette.titleText);
      _drawCenteredText(
        canvas,
        sub.text,
        Offset(r.center.dx - 3, r.center.dy),
        style: TextStyle(
          fontFamily: monoFontFamily,
          color: _parseHex(textHex),
          fontSize: 9.9,
        ),
      );
    }
  }

  void _paintHandlerStrip(Canvas canvas, CardBox card) {
    final strip = card.handlerRect;
    if (strip == null || card.handlerRows.isEmpty) return;
    final rect = Rect.fromLTWH(
      strip.left,
      strip.top,
      strip.width,
      strip.height,
    );
    canvas.drawRect(
      rect,
      Paint()..color = _parseHex(ScenePalette.handlerSurface),
    );
    final dividerPaint = Paint()
      ..color = _parseHex(ScenePalette.cardBorder).withValues(alpha: 0.55)
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(rect.left, rect.top),
      Offset(rect.right, rect.top),
      dividerPaint,
    );
    if (!card.isLeaf &&
        !card.collapsed &&
        strip.bottom < card.rect.bottom - 0.5) {
      canvas.drawLine(
        Offset(rect.left, rect.bottom),
        Offset(rect.right, rect.bottom),
        dividerPaint,
      );
    }

    for (final row in card.handlerRows) {
      if (row.isInternal) {
        _paintInternalHandlerRow(canvas, row);
      } else {
        _paintOutgoingHandlerRow(canvas, row);
      }
    }
  }

  void _paintInternalHandlerRow(Canvas canvas, HandlerRow row) {
    final tp = _handlerTextPainter(row, includeInternalPrefix: true);
    final iconExtra = row.isAfter ? 15.0 : 0.0;
    final pillX = row.rect.left + row.internalLeftX;
    final maxW = math.max(40.0, row.rect.width - row.internalLeftX - 10);
    final pillW = math.min(maxW, math.max(52.0, tp.width + iconExtra + 22));
    final pillRect = Rect.fromLTWH(
      pillX,
      row.rect.top + 2,
      pillW,
      row.rect.height - 4,
    );
    final pill = RRect.fromRectAndRadius(pillRect, const Radius.circular(4));
    canvas.drawRRect(
      pill,
      Paint()..color = _parseHex(ScenePalette.internalRowSurface),
    );
    canvas.drawRRect(
      pill,
      Paint()
        ..color = _parseHex(ScenePalette.cardBorder).withValues(alpha: 0.45)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(pillRect.left, pillRect.top, 2.5, pillRect.height),
        const Radius.circular(1.25),
      ),
      Paint()..color = _parseHex(ScenePalette.internalAccentBar),
    );

    var textX = pillRect.left + 11;
    if (row.isAfter) {
      _paintVectorIcon(
        canvas,
        .afterClock,
        offset: Offset(textX, row.rect.centerY - 5.5),
        color: _parseHex(row.color),
        size: 11,
      );
      textX += 15;
    }
    tp.paint(canvas, Offset(textX, row.rect.centerY - tp.height / 2));
  }

  void _paintOutgoingHandlerRow(Canvas canvas, HandlerRow row) {
    final tp = _handlerTextPainter(row, includeInternalPrefix: false);
    final iconExtra = row.isAfter ? 15.0 : 0.0;
    final rightEdge = row.rect.right - (row.edgeKind == .local ? 11 : 9);
    final maxW = math.max(36.0, row.rect.width - 18);
    final pillW = math.min(maxW, math.max(36.0, tp.width + iconExtra + 14));
    final pillRect = Rect.fromLTWH(
      rightEdge - pillW,
      row.rect.top + 2,
      pillW,
      row.rect.height - 4,
    );
    final pill = RRect.fromRectAndRadius(pillRect, const Radius.circular(4));
    canvas.drawRRect(
      pill,
      Paint()..color = _parseHex(ScenePalette.outgoingPillSurface),
    );
    canvas.drawRRect(
      pill,
      Paint()
        ..color = _parseHex(
          row.color,
        ).withValues(alpha: row.isDownwardLocal ? 0.5 : 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );

    if (row.isAfter) {
      _paintVectorIcon(
        canvas,
        .afterClock,
        offset: Offset(pillRect.left + 6, row.rect.centerY - 5.5),
        color: _parseHex(row.color),
        size: 11,
      );
    }

    tp.paint(
      canvas,
      Offset(rightEdge - 7 - tp.width, row.rect.centerY - tp.height / 2),
    );
  }

  TextPainter _handlerTextPainter(
    HandlerRow row, {
    required bool includeInternalPrefix,
  }) => TextPainter(
    text: TextSpan(
      style: const TextStyle(fontFamily: monoFontFamily, fontSize: 10.5),
      children: [
        if (includeInternalPrefix)
          TextSpan(
            text: 'internal ',
            style: TextStyle(color: _parseHex(ScenePalette.mutedText)),
          ),
        TextSpan(
          text: row.trigger,
          style: TextStyle(color: _parseHex(ScenePalette.titleText)),
        ),
        if (row.guard case final guard?)
          TextSpan(
            text: ' [$guard]',
            style: TextStyle(color: _parseHex(ScenePalette.guardText)),
          ),
        if (row.action case final action?)
          TextSpan(
            text: ' / $action',
            style: TextStyle(color: _parseHex(ScenePalette.actionText)),
          ),
      ],
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  void _paintWire(Canvas canvas, WireNoodle wire, SpotlightState spotlight) {
    if (wire.segments.isEmpty) return;
    final isHighlighted = spotlight.glowsWire(wire);
    final alpha = spotlight.wireOpacity(wire);

    final runs = wire.strokeRuns;
    final TrimmedWireArrow? arrow = wire.hasArrowhead
        ? buildTrimmedWireArrow(runs.last, tipPullback: wire.tipPullback)
        : null;
    final path = _buildMultiRunPath(runs, trimmedLast: arrow?.strokeSegments);
    final wireColor = _parseHex(wire.color).withValues(alpha: alpha);

    canvas.drawPath(
      path,
      Paint()
        ..color = _parseHex(
          ScenePalette.canvasBackground,
        ).withValues(alpha: 0.72 * alpha)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = wire.strokeWidth + 2.6,
    );

    if (isHighlighted) {
      canvas.drawPath(
        path,
        Paint()
          ..color = wireColor.withValues(alpha: 0.55)
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = wire.strokeWidth + 5.5
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
    }

    final strokePaint = Paint()
      ..color = wireColor
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = isHighlighted ? wire.strokeWidth + 1.0 : wire.strokeWidth;

    switch (wire.strokeStyle) {
      case .solid:
        canvas.drawPath(path, strokePaint);
      case .localDashed:
        _drawDashedPath(canvas, path, strokePaint, dash: 7, gap: 3.5);
      case .historyDotted:
        _drawDashedPath(canvas, path, strokePaint, dash: 3, gap: 3);
    }

    if (arrow != null) {
      final arrowPath = Path()
        ..moveTo(arrow.tip.x, arrow.tip.y)
        ..lineTo(arrow.wingLeft.x, arrow.wingLeft.y)
        ..lineTo(arrow.wingRight.x, arrow.wingRight.y)
        ..close();
      canvas.drawPath(arrowPath, Paint()..color = wireColor);
    }
  }

  void _paintSocket(
    Canvas canvas,
    SocketPort socket,
    SpotlightState spotlight,
  ) {
    final c = Offset(socket.center.x, socket.center.y);
    final color = _parseHex(socket.color);
    if (spotlight.glowsSocket(socket)) {
      canvas.drawCircle(
        c,
        9.5,
        Paint()
          ..color = color.withValues(alpha: 0.65)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
    }
    final rim = Paint()
      ..color = _parseHex(ScenePalette.socketRim)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;

    switch (socket.shape) {
      case .dot:
        canvas.drawCircle(c, 4.5, Paint()..color = color);
        canvas.drawCircle(c, 4.5, rim);
      case .hollowRing:
        canvas.drawCircle(
          c,
          4.8,
          Paint()..color = _parseHex(ScenePalette.cardSurface(0)),
        );
        canvas.drawCircle(
          c,
          4.8,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.1,
        );
      case .diamond:
        const d = 5.5;
        final path = Path()
          ..moveTo(c.dx, c.dy - d)
          ..lineTo(c.dx + d, c.dy)
          ..lineTo(c.dx, c.dy + d)
          ..lineTo(c.dx - d, c.dy)
          ..close();
        canvas.drawPath(path, Paint()..color = color);
        canvas.drawPath(path, rim);
      case .barrierPillBar:
        final bh = socket.barHeight ?? 26.0;
        final pill = RRect.fromRectAndRadius(
          Rect.fromCenter(center: c, width: 9, height: bh),
          const Radius.circular(4.5),
        );
        canvas.drawRRect(pill, Paint()..color = color);
        canvas.drawRRect(pill, rim);
      case .intakePillBar:
        final bh = socket.barHeight ?? 18.0;
        final pill = RRect.fromRectAndRadius(
          Rect.fromCenter(center: c, width: 7, height: bh),
          const Radius.circular(3.5),
        );
        canvas.drawRRect(pill, Paint()..color = color);
        canvas.drawRRect(pill, rim);
      case .initialDot:
        canvas.drawCircle(c, 5, Paint()..color = color);
        canvas.drawCircle(c, 5, rim);
      case .initialCrownPin:
        canvas.drawCircle(c, 3.2, Paint()..color = color);
        canvas.drawCircle(c, 3.2, rim);
      case .historyShallow || .historyDeep:
        final text = socket.shape == .historyDeep ? 'H*' : 'H';
        final pill = RRect.fromRectAndRadius(
          Rect.fromCenter(center: c, width: 20, height: 17),
          const Radius.circular(4),
        );
        canvas.drawRRect(
          pill,
          Paint()..color = _parseHex(ScenePalette.wirePillSurface),
        );
        canvas.drawRRect(
          pill,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.3,
        );
        _drawCenteredText(
          canvas,
          text,
          c,
          style: TextStyle(
            fontFamily: monoFontFamily,
            color: color,
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
          ),
        );
    }

    _paintSocketLabel(canvas, socket, c, color);
  }

  void _paintSocketLabel(
    Canvas canvas,
    SocketPort socket,
    Offset c,
    Color color,
  ) {
    final label = socket.label;
    if (label == null || label.isEmpty) return;
    final tp = _layoutText(
      label,
      TextStyle(
        fontFamily: monoFontFamily,
        color: color,
        fontSize: 9.8,
        fontWeight: FontWeight.w700,
      ),
    );
    final pillW = tp.width + 12;
    const pillH = 16.0;
    final isWest = socket.side == .west;
    final pillX = isWest ? c.dx + 9 : c.dx - 9 - pillW;
    final pillY = c.dy - pillH / 2;

    final pill = RRect.fromRectAndRadius(
      Rect.fromLTWH(pillX, pillY, pillW, pillH),
      const Radius.circular(4),
    );
    canvas.drawRRect(
      pill,
      Paint()..color = _parseHex(ScenePalette.wirePillSurface),
    );
    canvas.drawRRect(
      pill,
      Paint()
        ..color = color.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9,
    );
    tp.paint(
      canvas,
      Offset(pillX + (pillW - tp.width) / 2, pillY + (pillH - tp.height) / 2),
    );
  }

  void _paintWireLabel(
    Canvas canvas,
    WireLabel label,
    WireNoodle wire,
    SpotlightState spotlight,
  ) {
    final alpha = spotlight.wireOpacity(wire);
    final r = _toRect(label.rect);
    final accent = _parseHex(label.color).withValues(alpha: alpha);
    final pill = RRect.fromRectAndRadius(r, const Radius.circular(4));
    canvas.drawRRect(
      pill,
      Paint()
        ..color = _parseHex(
          ScenePalette.wirePillSurface,
        ).withValues(alpha: alpha),
    );
    canvas.drawRRect(
      pill,
      Paint()
        ..color = accent.withValues(alpha: 0.55 * alpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    _drawCenteredText(
      canvas,
      label.text,
      Offset(label.center.x, label.center.y),
      style: TextStyle(
        fontFamily: monoFontFamily,
        color: _parseHex(ScenePalette.titleText).withValues(alpha: alpha),
        fontSize: 10,
      ),
    );
  }

  void _paintVectorIcon(
    Canvas canvas,
    VectorIconKind kind, {
    required Offset offset,
    required Color color,
    double size = 12,
  }) {
    final scale = size / 12.0;
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    if ((scale - 1.0).abs() > 1e-4) {
      canvas.scale(scale);
    }
    for (final prim in vectorIconPrimitives(kind)) {
      switch (prim) {
        case VectorPathPrimitive(
          :final commands,
          :final filled,
          :final strokeWidth,
        ):
          final path = _buildVectorPath(commands);
          final paint = Paint()..color = color;
          if (!filled) {
            paint
              ..style = PaintingStyle.stroke
              ..strokeWidth = strokeWidth
              ..strokeCap = StrokeCap.round
              ..strokeJoin = StrokeJoin.round;
          }
          canvas.drawPath(path, paint);
        case VectorCirclePrimitive(
          :final cx,
          :final cy,
          :final r,
          :final filled,
          :final strokeWidth,
        ):
          final paint = Paint()..color = color;
          if (!filled) {
            paint
              ..style = PaintingStyle.stroke
              ..strokeWidth = strokeWidth;
          }
          canvas.drawCircle(Offset(cx, cy), r, paint);
      }
    }
    canvas.restore();
  }

  Path _buildVectorPath(List<VectorPathCmd> commands) {
    final path = Path();
    for (final cmd in commands) {
      switch (cmd) {
        case MoveCmd(:final x, :final y):
          path.moveTo(x, y);
        case LineCmd(:final x, :final y):
          path.lineTo(x, y);
        case CubicCmd(
          :final x1,
          :final y1,
          :final x2,
          :final y2,
          :final x3,
          :final y3,
        ):
          path.cubicTo(x1, y1, x2, y2, x3, y3);
        case CloseCmd():
          path.close();
      }
    }
    return path;
  }

  Path _buildMultiRunPath(
    List<List<CubicSegment>> runs, {
    List<CubicSegment>? trimmedLast,
  }) {
    final path = Path();
    for (var i = 0; i < runs.length; i++) {
      final run = i == runs.length - 1 && trimmedLast != null
          ? trimmedLast
          : runs[i];
      if (run.isEmpty) continue;
      path.moveTo(run.first.p0.x, run.first.p0.y);
      for (final seg in run) {
        path.cubicTo(
          seg.c1.x,
          seg.c1.y,
          seg.c2.x,
          seg.c2.y,
          seg.p3.x,
          seg.p3.y,
        );
      }
    }
    return path;
  }

  void _drawDashedLine(Canvas canvas, Offset a, Offset b, Paint paint) {
    const dash = 6.0;
    const gap = 4.0;
    final dx = b.dx - a.dx;
    final dy = b.dy - a.dy;
    final dist = math.sqrt(dx * dx + dy * dy);
    if (dist <= 0) return;
    final ux = dx / dist;
    final uy = dy / dist;
    var cursor = 0.0;
    while (cursor < dist) {
      final end = math.min(dist, cursor + dash);
      canvas.drawLine(
        Offset(a.dx + ux * cursor, a.dy + uy * cursor),
        Offset(a.dx + ux * end, a.dy + uy * end),
        paint,
      );
      cursor += dash + gap;
    }
  }

  void _drawDashedPath(
    Canvas canvas,
    Path path,
    Paint paint, {
    required double dash,
    required double gap,
  }) {
    for (final metric in path.computeMetrics()) {
      var dist = 0.0;
      while (dist < metric.length) {
        final next = math.min(metric.length, dist + dash);
        canvas.drawPath(metric.extractPath(dist, next), paint);
        dist += dash + gap;
      }
    }
  }

  VectorIconKind? _headerIconKind(NodeKind kind) => switch (kind) {
    .composite => null,
    .parallel => .parallel,
    .choice => .choice,
    .junction => .junction,
    .fork => .fork,
    .join => .join,
    .finish => .finish,
    .terminate => .terminate,
  };

  (VectorIconKind, String) _lifecycleStyle(LifecycleKind kind) =>
      switch (kind) {
        .entry => (.entryPlay, ScenePalette.wireInitial),
        .doActivity => (.doRefresh, ScenePalette.wireStandard),
        .exit => (.exitCross, ScenePalette.wireAbort),
        .defer => (.deferHourglass, ScenePalette.historyAccent),
      };

  String _detailColor(String detail) {
    if (detail.startsWith('/')) return ScenePalette.actionText;
    if (detail.startsWith('[')) return ScenePalette.guardText;
    return ScenePalette.mutedText;
  }

  TextPainter _layoutText(String text, TextStyle style) => TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  )..layout();

  void _drawCenteredText(
    Canvas canvas,
    String text,
    Offset center, {
    required TextStyle style,
  }) {
    final tp = _layoutText(text, style);
    tp.paint(
      canvas,
      Offset(center.dx - tp.width / 2, center.dy - tp.height / 2),
    );
  }

  Rect _toRect(Rect2D r) => Rect.fromLTWH(r.left, r.top, r.width, r.height);

  Color _parseHex(String hex) {
    final clean = hex.startsWith('#') ? hex.substring(1) : hex;
    return Color(int.parse('ff$clean', radix: 16));
  }
}

/// Maximum output dimension (in physical pixels) per side for off-screen PNG
/// rasterization so huge tall/wide statecharts stay within browser GPU/canvas
/// texture limits.
const int kMaxPngDimensionPx = 8192;

/// Computes the effective pixel density for rasterizing [scene] at
/// [targetPixelRatio], scaling down proportionally whenever either logical
/// dimension would exceed [maxDimensionPx].
double computeEffectivePngPixelRatio(
  PositionedScene scene, {
  double targetPixelRatio = 2.0,
  int maxDimensionPx = kMaxPngDimensionPx,
}) {
  final maxLogical = math.max(scene.canvas.width, scene.canvas.height);
  if (maxLogical <= 0) return targetPixelRatio;
  final maxAllowed = maxDimensionPx / maxLogical;
  if (maxAllowed >= targetPixelRatio) return targetPixelRatio;
  return maxAllowed.clamp(0.1, targetPixelRatio);
}

/// Renders the entire [scene] off-screen (never clipped by the interactive
/// viewport) into crisp high-DPI PNG bytes with the dark Studio canvas
/// background baked in.
///
/// Uses [pixelRatio] (default `2.0x`), scaled down proportionally when either
/// side would exceed [maxDimensionPx] (`8192px`) so large diagrams stay within
/// browser canvas/texture limits.
Future<Uint8List> rasterizeSceneToPng(
  PositionedScene scene, {
  bool showGrid = true,
  double pixelRatio = 2.0,
  int maxDimensionPx = kMaxPngDimensionPx,
}) async {
  final effectiveRatio = computeEffectivePngPixelRatio(
    scene,
    targetPixelRatio: pixelRatio,
    maxDimensionPx: maxDimensionPx,
  );
  final outWidth = math.min(
    maxDimensionPx,
    math.max(1, (scene.canvas.width * effectiveRatio).round()),
  );
  final outHeight = math.min(
    maxDimensionPx,
    math.max(1, (scene.canvas.height * effectiveRatio).round()),
  );

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(effectiveRatio);
  final size = Size(scene.canvas.width, scene.canvas.height);
  ScenePainter(scene: scene, showGrid: showGrid).paint(canvas, size);
  final picture = recorder.endRecording();
  ui.Image? image;
  try {
    image = await picture.toImage(outWidth, outHeight);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    if (bytes == null) {
      throw StateError('Failed to encode PNG image bytes from scene canvas.');
    }
    return bytes.buffer.asUint8List();
  } finally {
    image?.dispose();
    picture.dispose();
  }
}
