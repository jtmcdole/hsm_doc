import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:hsm_diagram/hsm_diagram.dart';

/// Paints a pure-Dart [PositionedScene] on a Flutter [Canvas] with visual
/// parity to [SvgEncoder] and live compound PSSM chain hover highlighting.
final class ScenePainter extends CustomPainter {
  /// Positioned statechart IR to draw.
  final PositionedScene scene;

  /// Whether to paint the 20px minor / 100px major Blender dark grid.
  final bool showGrid;

  /// Optional highlighted [WireNoodle.chainGroupId] on pointer hover.
  final String? hoveredChainGroupId;

  /// Optional selected [CardBox.id] highlighted with an accent rim.
  final String? selectedCardId;

  /// Bundled sans-serif family name registered in `pubspec.yaml`.
  static const sansFontFamily = 'HsmSans';

  /// Bundled monospace family name registered in `pubspec.yaml`.
  static const monoFontFamily = 'HsmMono';

  /// Creates a [ScenePainter].
  const ScenePainter({
    required this.scene,
    this.showGrid = true,
    this.hoveredChainGroupId,
    this.selectedCardId,
  });

  @override
  void paint(Canvas canvas, Size size) {
    _paintBackground(canvas);
    _paintTitleBadge(canvas);

    for (final card in scene.cards) {
      _paintCard(canvas, card);
    }
    for (final wire in scene.wires) {
      _paintWire(canvas, wire);
    }
    for (final socket in scene.sockets) {
      _paintSocket(canvas, socket);
    }
    for (final wire in scene.wires) {
      if (wire.label case final label?) {
        _paintWireLabel(canvas, label, wire.chainGroupId);
      }
    }
  }

  @override
  bool shouldRepaint(covariant ScenePainter oldDelegate) =>
      !identical(oldDelegate.scene, scene) ||
      oldDelegate.showGrid != showGrid ||
      oldDelegate.hoveredChainGroupId != hoveredChainGroupId ||
      oldDelegate.selectedCardId != selectedCardId;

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
      Rect.fromLTWH(24, 18, badgeW, 28),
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
      const Offset(38, 32),
      4,
      Paint()..color = _parseHex(ScenePalette.wireBorder),
    );
    tp.paint(canvas, Offset(49, 32 - tp.height / 2));
  }

  void _paintCard(Canvas canvas, CardBox card) {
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

    canvas.drawRRect(rrect, Paint()..color = _parseHex(card.bodyColor));

    _paintCardHeader(canvas, card, rect, radius);
    _paintLifecycleStrip(canvas, card);
    _paintRegionBands(canvas, card);
    _paintEntrySubRows(canvas, card);
    _paintHandlerStrip(canvas, card, radius);

    final isSelected = card.id == selectedCardId;
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = _parseHex(
          isSelected ? ScenePalette.cardSelectedBorder : card.borderColor,
        )
        ..style = PaintingStyle.stroke
        ..strokeWidth = isSelected ? 2.0 : 1.25,
    );
  }

  void _paintCardHeader(
    Canvas canvas,
    CardBox card,
    Rect rect,
    Radius radius,
  ) {
    final headerRect = Rect.fromLTWH(
      rect.left,
      rect.top,
      rect.width,
      card.headerHeight,
    );
    canvas.drawRRect(
      RRect.fromRectAndCorners(headerRect, topLeft: radius, topRight: radius),
      Paint()..color = _parseHex(card.headerColor),
    );
    canvas.drawLine(
      Offset(rect.left, rect.top + card.headerHeight),
      Offset(rect.right, rect.top + card.headerHeight),
      Paint()
        ..color = const Color(0xFF181A1E)
        ..strokeWidth = 1,
    );

    final titlePainter = _layoutText(
      '${_headerPrefix(card)}${card.title}',
      TextStyle(
        fontFamily: sansFontFamily,
        color: _parseHex(ScenePalette.titleText),
        fontSize: 12.2,
        fontWeight: FontWeight.w700,
      ),
    );
    titlePainter.paint(
      canvas,
      Offset(rect.left + 12, rect.top + (card.headerHeight - titlePainter.height) / 2),
    );

    var rightX = rect.right - 10;
    for (var i = card.historyBadges.length - 1; i >= 0; i--) {
      final badge = card.historyBadges[i];
      final bw = badge.length * 7.2 + 12;
      rightX -= bw;
      final pill = RRect.fromRectAndRadius(
        Rect.fromLTWH(rightX, rect.top + 6, bw, 18),
        const Radius.circular(4),
      );
      canvas.drawRRect(
        pill,
        Paint()..color = _parseHex(ScenePalette.canvasBackground),
      );
      canvas.drawRRect(
        pill,
        Paint()
          ..color = _parseHex(ScenePalette.historyAccent)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
      _drawCenteredText(
        canvas,
        badge,
        Offset(rightX + bw / 2, rect.top + 15),
        style: TextStyle(
          fontFamily: monoFontFamily,
          color: _parseHex(ScenePalette.historyAccent),
          fontSize: 9.8,
          fontWeight: FontWeight.w700,
        ),
      );
      rightX -= 5;
    }

    if (card.collapsed && card.childCount > 0) {
      final tag = '${card.childCount}';
      final bw = tag.length * 6.8 + 14;
      rightX -= bw;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(rightX, rect.top + 6, bw, 18),
          const Radius.circular(9),
        ),
        Paint()..color = const Color(0xB81B1D20),
      );
      _drawCenteredText(
        canvas,
        tag,
        Offset(rightX + bw / 2, rect.top + 15),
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
      strip.left + 1,
      strip.top,
      strip.width - 2,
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
      final icon = switch (row.kind) {
        .entry => '▸',
        .doActivity => '↻',
        .exit => '✕',
        .defer => '‖',
      };
      final accent = switch (row.kind) {
        .entry => ScenePalette.wireInitial,
        .doActivity => ScenePalette.wireStandard,
        .exit => ScenePalette.wireAbort,
        .defer => ScenePalette.historyAccent,
      };
      final painter = TextPainter(
        text: TextSpan(
          style: const TextStyle(fontFamily: monoFontFamily, fontSize: 10.6),
          children: [
            TextSpan(text: icon, style: TextStyle(color: _parseHex(accent))),
            TextSpan(
              text: ' ${row.prefix} ',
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
        Offset(row.rect.left + 12, row.rect.centerY - painter.height / 2),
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

  void _paintEntrySubRows(Canvas canvas, CardBox card) {
    for (final sub in card.entrySubRows) {
      final r = _toRect(sub.rect);
      final pill = RRect.fromRectAndRadius(r, const Radius.circular(4));
      canvas.drawRRect(
        pill,
        Paint()..color = _parseHex(ScenePalette.wirePillSurface),
      );
      canvas.drawRRect(
        pill,
        Paint()
          ..color = _parseHex(sub.color).withValues(alpha: 0.5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
      _drawCenteredText(
        canvas,
        sub.text,
        r.center,
        style: TextStyle(
          fontFamily: monoFontFamily,
          color: _parseHex(ScenePalette.titleText),
          fontSize: 10,
        ),
      );
    }
  }

  void _paintHandlerStrip(Canvas canvas, CardBox card, Radius radius) {
    final strip = card.handlerRect;
    if (strip == null || card.handlerRows.isEmpty) return;
    final rect = Rect.fromLTWH(
      strip.left + 1,
      strip.top,
      strip.width - 2,
      strip.height - 1,
    );
    canvas.drawRRect(
      RRect.fromRectAndCorners(rect, bottomLeft: radius, bottomRight: radius),
      Paint()..color = _parseHex(ScenePalette.handlerSurface),
    );
    canvas.drawLine(
      Offset(rect.left, rect.top),
      Offset(rect.right, rect.top),
      Paint()
        ..color = _parseHex(ScenePalette.cardBorder).withValues(alpha: 0.55)
        ..strokeWidth = 1,
    );

    for (final row in card.handlerRows) {
      if (row.isInternal) {
        _paintInternalHandlerRow(canvas, row);
      } else {
        _paintOutgoingHandlerRow(canvas, row);
      }
    }
  }

  void _paintInternalHandlerRow(Canvas canvas, HandlerRow row) {
    final pillRect = Rect.fromLTWH(
      row.rect.left + 8,
      row.rect.top + 2,
      math.max(24, row.rect.width - 16),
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
    final tp = _handlerTextPainter(row, includeInternalPrefix: true);
    tp.paint(canvas, Offset(pillRect.left + 7, row.rect.centerY - tp.height / 2));
  }

  void _paintOutgoingHandlerRow(Canvas canvas, HandlerRow row) {
    final tp = _handlerTextPainter(row, includeInternalPrefix: false);
    final rightEdge = row.rect.right - (row.edgeKind == .local ? 11 : 9);
    final pillW = math.min(row.rect.width - 18, math.max(36.0, tp.width + 14));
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
        ..color = _parseHex(row.color).withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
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

  void _paintWire(Canvas canvas, WireNoodle wire) {
    if (wire.segments.isEmpty) return;
    final hasHover = hoveredChainGroupId != null;
    final isHighlighted =
        hasHover && wire.chainGroupId == hoveredChainGroupId;
    final alpha = !hasHover || isHighlighted ? 1.0 : 0.22;

    final path = _buildWirePath(wire.segments);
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
          ..color = wireColor.withValues(alpha: 0.35)
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = wire.strokeWidth + 6.5
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
    }

    final strokePaint = Paint()
      ..color = wireColor
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = isHighlighted
          ? wire.strokeWidth + 1.1
          : wire.strokeWidth;

    switch (wire.strokeStyle) {
      case .solid:
        canvas.drawPath(path, strokePaint);
      case .localDashed:
        _drawDashedPath(canvas, path, strokePaint, dash: 7, gap: 3.5);
      case .historyDotted:
        _drawDashedPath(canvas, path, strokePaint, dash: 3, gap: 3);
    }
    _paintArrowhead(canvas, wire, wireColor);
  }

  void _paintArrowhead(Canvas canvas, WireNoodle wire, Color color) {
    final last = wire.segments.last;
    final tip = last.p3;
    final tangent = last.tangentAt(0.98);
    final mag = math.sqrt(tangent.x * tangent.x + tangent.y * tangent.y);
    final ux = mag > 1e-4 ? tangent.x / mag : 1.0;
    final uy = mag > 1e-4 ? tangent.y / mag : 0.0;

    final headTip = Offset(tip.x - ux * 6.0, tip.y - uy * 6.0);
    const arrowLen = 7.0;
    const arrowHalfW = 3.8;
    final baseX = headTip.dx - ux * arrowLen;
    final baseY = headTip.dy - uy * arrowLen;
    final px = -uy * arrowHalfW;
    final py = ux * arrowHalfW;

    final arrowPath = Path()
      ..moveTo(headTip.dx, headTip.dy)
      ..lineTo(baseX + px, baseY + py)
      ..lineTo(baseX - px, baseY - py)
      ..close();
    canvas.drawPath(arrowPath, Paint()..color = color);
  }

  void _paintSocket(Canvas canvas, SocketPort socket) {
    final c = Offset(socket.center.x, socket.center.y);
    final color = _parseHex(socket.color);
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
    final double pillX;
    final double pillY;
    if (socket.labelPos case final pos?) {
      pillX = pos.x;
      pillY = pos.y;
    } else {
      final isWest = socket.side == .west;
      pillX = isWest ? c.dx + 9 : c.dx - 9 - pillW;
      pillY = socket.shape == .barrierPillBar
          ? c.dy - pillH / 2
          : c.dy - pillH - 4;
    }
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

  void _paintWireLabel(Canvas canvas, WireLabel label, String chainGroupId) {
    final hasHover = hoveredChainGroupId != null;
    final alpha = !hasHover || chainGroupId == hoveredChainGroupId ? 1.0 : 0.25;
    final r = _toRect(label.rect);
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
        ..color = _parseHex(label.color).withValues(alpha: 0.45 * alpha)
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

  Path _buildWirePath(List<CubicSegment> segments) {
    final path = Path()..moveTo(segments.first.p0.x, segments.first.p0.y);
    for (final seg in segments) {
      path.cubicTo(
        seg.c1.x,
        seg.c1.y,
        seg.c2.x,
        seg.c2.y,
        seg.p3.x,
        seg.p3.y,
      );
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

  String _headerPrefix(CardBox card) {
    if (!card.isLeaf || card.collapsed) {
      final chevron = card.collapsed ? '▶ ' : '▼ ';
      return card.kind == .parallel ? '$chevron‖ ' : chevron;
    }
    return switch (card.kind) {
      .composite => '',
      .parallel => '‖ ',
      .choice => '◇ ',
      .junction => '● ',
      .fork => '┣ ',
      .join => '┫ ',
      .finish => '◉ ',
      .terminate => '✕ ',
    };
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
    tp.paint(canvas, Offset(center.dx - tp.width / 2, center.dy - tp.height / 2));
  }

  Rect _toRect(Rect2D r) => Rect.fromLTWH(r.left, r.top, r.width, r.height);
}

/// Rasterizes the full [scene] offscreen at [pixelRatio] into PNG bytes.
Future<Uint8List> rasterizeSceneToPng(
  PositionedScene scene, {
  required bool showGrid,
  double pixelRatio = 2.0,
}) async {
  final width = (scene.canvas.width * pixelRatio).ceil();
  final height = (scene.canvas.height * pixelRatio).ceil();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(pixelRatio);
  ScenePainter(scene: scene, showGrid: showGrid).paint(
    canvas,
    Size(scene.canvas.width, scene.canvas.height),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    return byteData!.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

Color _parseHex(String hex) {
  final clean = hex.startsWith('#') ? hex.substring(1) : hex;
  if (clean.length == 6) return Color(int.parse('FF$clean', radix: 16));
  if (clean.length == 8) return Color(int.parse(clean, radix: 16));
  return const Color(0xFFFFFFFF);
}
