import 'dart:math' as math;

import '../layout/metrics.dart';
import '../model/document.dart';
import '../scene/geometry.dart';
import '../scene/palette.dart';
import '../scene/scene.dart';
import '../scene/vector_icons.dart';

/// Encodes a [PositionedScene] into a standalone Blender-styled SVG document.
///
/// Every `<text>` and `<tspan>` element emits explicit `fill`, `font-family`,
/// `font-size`, and `dominant-baseline` attributes so glyphs render visibly
/// across browsers, GitHub previews, Inkscape, librsvg, and SVG libraries
/// without relying on CSS `<style>` inheritance. All structural and pseudostate
/// icons render as pure inline geometric `<path>`/`<circle>` vectors.
final class SvgEncoder {
  /// Whether to render the dark workspace minor/major background grid.
  final bool showGrid;

  final LayoutMetrics _metrics;

  /// Creates an [SvgEncoder].
  const SvgEncoder({
    this.showGrid = true,
    LayoutMetrics metrics = const LayoutMetrics(),
  }) : _metrics = metrics;

  static const _sansFont =
      "Inter, 'DejaVu Sans', -apple-system, BlinkMacSystemFont, sans-serif";
  static const _monoFont =
      "'JetBrains Mono', 'DejaVu Sans Mono', ui-monospace, monospace";

  /// Serializes [scene] into a complete, standalone SVG 1.1 XML string.
  String encode(PositionedScene scene) {
    final buf = StringBuffer();
    final w = _fmt(scene.canvas.width);
    final h = _fmt(scene.canvas.height);

    buf.writeln(
      '<svg xmlns="http://www.w3.org/2000/svg" '
      'viewBox="0 0 $w $h" width="$w" height="$h">',
    );
    _writeDefs(buf, scene);
    _writeBackground(buf, scene);

    buf.writeln('  <g class="cards">');
    for (var i = 0; i < scene.cards.length; i++) {
      _writeCard(buf, scene.cards[i], i);
    }
    buf.writeln('  </g>');

    buf.writeln('  <g class="wires">');
    for (final wire in scene.wires) {
      _writeWire(buf, wire);
    }
    buf.writeln('  </g>');

    buf.writeln('  <g class="sockets">');
    for (final socket in scene.sockets) {
      _writeSocket(buf, socket);
    }
    buf.writeln('  </g>');

    buf.writeln('  <g class="wire-labels">');
    for (final wire in scene.wires) {
      if (wire.label case final label?) {
        _writeWireLabel(buf, label, wire.chainGroupId);
      }
    }
    buf.writeln('  </g>');

    buf.writeln('</svg>');
    return '$buf';
  }

  void _writeDefs(StringBuffer buf, PositionedScene scene) {
    final canvas = scene.canvas;
    final minor = _fmt(canvas.minorGridSpacing);
    final major = _fmt(canvas.majorGridSpacing);
    buf.writeln('  <defs>');
    buf.writeln(
      '    <filter id="card-shadow" x="-10%" y="-10%" width="125%" height="125%">',
    );
    buf.writeln(
      '      <feDropShadow dx="0" dy="3" stdDeviation="4" '
      'flood-color="#000000" flood-opacity="0.38"/>',
    );
    buf.writeln('    </filter>');
    if (showGrid) {
      buf.writeln(
        '    <pattern id="grid-minor" width="$minor" height="$minor" '
        'patternUnits="userSpaceOnUse">',
      );
      buf.writeln(
        '      <path d="M $minor 0 L 0 0 0 $minor" fill="none" '
        'stroke="${ScenePalette.gridMinor}" stroke-width="1"/>',
      );
      buf.writeln('    </pattern>');
      buf.writeln(
        '    <pattern id="grid-major" width="$major" height="$major" '
        'patternUnits="userSpaceOnUse">',
      );
      buf.writeln(
        '      <rect width="$major" height="$major" fill="url(#grid-minor)"/>',
      );
      buf.writeln(
        '      <path d="M $major 0 L 0 0 0 $major" fill="none" '
        'stroke="${ScenePalette.gridMajor}" stroke-width="1"/>',
      );
      buf.writeln('    </pattern>');
    }
    for (var i = 0; i < scene.cards.length; i++) {
      final card = scene.cards[i];
      final r = card.rect;
      final rad = _fmt(card.borderRadius);
      buf.writeln('    <clipPath id="card-clip-$i">');
      buf.writeln(
        '      <rect x="${_fmt(r.left)}" y="${_fmt(r.top)}" '
        'width="${_fmt(r.width)}" height="${_fmt(r.height)}" '
        'rx="$rad" ry="$rad"/>',
      );
      buf.writeln('    </clipPath>');
    }
    buf.writeln('  </defs>');
  }

  void _writeBackground(StringBuffer buf, PositionedScene scene) {
    final w = _fmt(scene.canvas.width);
    final h = _fmt(scene.canvas.height);
    buf.writeln(
      '  <rect width="$w" height="$h" fill="${scene.canvas.backgroundColor}"/>',
    );
    if (showGrid) {
      buf.writeln('  <rect width="$w" height="$h" fill="url(#grid-major)"/>');
    }
    if (scene.title case final title? when title.isNotEmpty) {
      final badgeW = _metrics.estimateTextWidth(title, fontSize: 13) + 46;
      buf.writeln('  <g class="machine-title" transform="translate(24, 16)">');
      buf.writeln(
        '    <rect x="0" y="0" width="${_fmt(badgeW)}" '
        'height="28" rx="6" fill="#25282e" stroke="${ScenePalette.cardBorder}" '
        'stroke-width="1"/>',
      );
      buf.writeln(
        '    <circle cx="14" cy="14" r="4" fill="${ScenePalette.wireBorder}"/>',
      );
      buf.writeln(
        '    <text x="25" y="14" font-family="$_sansFont" font-size="13" '
        'font-weight="600" fill="${ScenePalette.titleText}" '
        'dominant-baseline="central">${_esc(title)}</text>',
      );
      buf.writeln('  </g>');
    }
  }

  void _writeCard(StringBuffer buf, CardBox card, int index) {
    final r = card.rect;
    final rad = _fmt(card.borderRadius);

    buf.writeln('    <g class="card" data-state-id="${_esc(card.id)}">');
    if (card.depth == 0) {
      buf.writeln(
        '      <rect x="${_fmt(r.left)}" y="${_fmt(r.top)}" '
        'width="${_fmt(r.width)}" height="${_fmt(r.height)}" '
        'rx="$rad" ry="$rad" fill="${card.bodyColor}" '
        'filter="url(#card-shadow)"/>',
      );
    }

    // Clip body, header, and strips to the exact outer card RRect, then paint
    // the rounded border stroke on top last so no 1px seam ever appears.
    buf.writeln('      <g clip-path="url(#card-clip-$index)">');
    buf.writeln(
      '        <rect x="${_fmt(r.left)}" y="${_fmt(r.top)}" '
      'width="${_fmt(r.width)}" height="${_fmt(r.height)}" '
      'fill="${card.bodyColor}"/>',
    );
    _writeCardHeader(buf, card);
    _writeLifecycleStrip(buf, card);
    _writeRegionBands(buf, card);
    _writeBorderPills(buf, card);
    _writeEntrySubRows(buf, card);
    _writeHandlerStrip(buf, card);
    buf.writeln('      </g>');

    buf.writeln(
      '      <rect x="${_fmt(r.left)}" y="${_fmt(r.top)}" '
      'width="${_fmt(r.width)}" height="${_fmt(r.height)}" '
      'rx="$rad" ry="$rad" fill="none" stroke="${card.borderColor}" '
      'stroke-width="1.25"/>',
    );
    buf.writeln('    </g>');
  }

  void _writeCardHeader(StringBuffer buf, CardBox card) {
    final r = card.rect;
    final hh = card.headerHeight;

    buf.writeln(
      '      <rect x="${_fmt(r.left)}" y="${_fmt(r.top)}" '
      'width="${_fmt(r.width)}" height="${_fmt(hh)}" '
      'fill="${card.headerColor}"/>',
    );
    buf.writeln(
      '      <line x1="${_fmt(r.left)}" y1="${_fmt(r.top + hh)}" '
      'x2="${_fmt(r.right)}" y2="${_fmt(r.top + hh)}" '
      'stroke="#181a1e" stroke-width="1"/>',
    );

    final cy = r.top + hh / 2;
    var cursorX = r.left + 12;

    if (card.collapsed) {
      buf.writeln(
        '      <polygon points="'
        '${_fmt(cursorX)},${_fmt(cy - 4)} '
        '${_fmt(cursorX + 6.5)},${_fmt(cy)} '
        '${_fmt(cursorX)},${_fmt(cy + 4)}" '
        'fill="${ScenePalette.titleText}"/>',
      );
      cursorX += 11;
    }

    if (_headerIconKind(card.kind) case final iconKind?) {
      _writeVectorIcon(
        buf,
        iconKind,
        x: cursorX,
        y: cy - 6,
        color: ScenePalette.titleText,
      );
      cursorX += 17;
    }

    buf.writeln(
      '      <text x="${_fmt(cursorX)}" y="${_fmt(cy)}" '
      'font-family="$_sansFont" font-size="12.5" font-weight="600" '
      'fill="${ScenePalette.titleText}" dominant-baseline="central">'
      '${_esc(card.title)}</text>',
    );

    if (card.collapsed && card.childCount > 0) {
      final tag = '${card.childCount}';
      final bw = tag.length * 6.8 + 14;
      final badgeX = r.right - 10 - bw;
      buf.writeln(
        '      <rect x="${_fmt(badgeX)}" y="${_fmt(cy - 9)}" '
        'width="${_fmt(bw)}" height="18" rx="9" fill="#1b1d20" '
        'fill-opacity="0.72"/>',
      );
      buf.writeln(
        '      <text x="${_fmt(badgeX + bw / 2)}" y="${_fmt(cy)}" '
        'text-anchor="middle" font-family="$_monoFont" font-size="10" '
        'fill="${ScenePalette.mutedText}" dominant-baseline="central">'
        '${_esc(tag)}</text>',
      );
    }
  }

  void _writeLifecycleStrip(StringBuffer buf, CardBox card) {
    final strip = card.lifecycleRect;
    if (strip == null || card.lifecycleRows.isEmpty) return;
    buf.writeln(
      '      <rect x="${_fmt(strip.left)}" y="${_fmt(strip.top)}" '
      'width="${_fmt(strip.width)}" height="${_fmt(strip.height)}" '
      'fill="${ScenePalette.lifecycleSurface}"/>',
    );
    buf.writeln(
      '      <line x1="${_fmt(strip.left)}" y1="${_fmt(strip.bottom)}" '
      'x2="${_fmt(strip.right)}" y2="${_fmt(strip.bottom)}" '
      'stroke="${ScenePalette.cardBorder}" stroke-opacity="0.55" '
      'stroke-width="1"/>',
    );

    for (final row in card.lifecycleRows) {
      final (iconKind, accent) = _lifecycleStyle(row.kind);
      final cy = row.rect.centerY;
      _writeVectorIcon(
        buf,
        iconKind,
        x: row.rect.left + 11,
        y: cy - 5.5,
        color: accent,
        size: 11,
      );
      buf.writeln(
        '      <text x="${_fmt(row.rect.left + 26)}" y="${_fmt(cy)}" '
        'font-family="$_monoFont" font-size="11" '
        'fill="${ScenePalette.bodyText}" dominant-baseline="central">'
        '<tspan fill="${ScenePalette.mutedText}">${_esc(row.prefix)} </tspan>'
        '<tspan fill="${ScenePalette.titleText}">${_esc(row.text)}</tspan>'
        '</text>',
      );
    }
  }

  void _writeRegionBands(StringBuffer buf, CardBox card) {
    for (final band in card.regionBands) {
      buf.writeln(
        '      <text x="${_fmt(band.labelX)}" '
        'y="${_fmt(band.rect.top + 12)}" font-family="$_monoFont" '
        'font-size="10" fill="${ScenePalette.mutedText}" '
        'dominant-baseline="central">${_esc(band.title)}</text>',
      );
    }
    for (final y in card.dashedDividers) {
      buf.writeln(
        '      <line x1="${_fmt(card.rect.left + 2)}" y1="${_fmt(y)}" '
        'x2="${_fmt(card.rect.right - 2)}" y2="${_fmt(y)}" '
        'stroke="${ScenePalette.parallelDivider}" stroke-width="1.25" '
        'stroke-dasharray="6 4"/>',
      );
    }
  }

  void _writeBorderPills(StringBuffer buf, CardBox card) {
    for (final pill in card.borderPills) {
      if (pill.isHistoryDetail && pill.detailText != null) {
        _writeHistoryDetailPill(buf, pill);
      } else {
        _writeStandardBorderPill(buf, pill);
      }
    }
  }

  void _writeHistoryDetailPill(StringBuffer buf, BorderPortPill pill) {
    final r = pill.rect;
    final d = _customRoundedRectPath(
      r.left,
      r.top,
      r.width,
      r.height,
      tr: 4,
      br: 4,
    );
    buf.writeln(
      '      <path d="$d" fill="${ScenePalette.wirePillSurface}" '
      'stroke="${pill.color}" stroke-opacity="0.75" stroke-width="1.15"/>',
    );
    buf.writeln(
      '      <text x="${_fmt(r.centerX)}" y="${_fmt(r.centerY)}" '
      'text-anchor="middle" font-family="$_monoFont" font-size="9.8" '
      'fill="${ScenePalette.actionText}" dominant-baseline="central">'
      '${_esc(pill.detailText!)}</text>',
    );
  }

  void _writeStandardBorderPill(StringBuffer buf, BorderPortPill pill) {
    final r = pill.rect;
    if (pill.isSplitRoot && pill.splitChamberRect != null) {
      _writeSteppedSplitBorderPill(buf, pill, pill.splitChamberRect!);
      return;
    }

    buf.writeln(
      '      <rect x="${_fmt(r.left)}" y="${_fmt(r.top)}" '
      'width="${_fmt(r.width)}" height="${_fmt(r.height)}" rx="4" '
      'fill="${ScenePalette.wirePillSurface}" stroke="${pill.color}" '
      'stroke-opacity="0.55" stroke-width="1"/>',
    );

    final detail = pill.detailText;
    if (pill.side == .west && detail != null && detail.isNotEmpty) {
      _writeSplitBorderPillLabel(buf, pill, detail);
      return;
    }
    final centerX = pill.flushToBarrier
        ? r.centerX
        : (pill.side == .west
              ? r.left + 8 + (r.width - 12) / 2
              : r.left + 4 + (r.width - 12) / 2);
    buf.writeln(
      '      <text x="${_fmt(centerX)}" y="${_fmt(r.centerY)}" '
      'text-anchor="middle" font-family="$_monoFont" font-size="10.2" '
      'font-weight="600" fill="${pill.color}" dominant-baseline="central">'
      '${_esc(pill.portName)}</text>',
    );
  }

  /// Renders a multi-branch `EntryPoint` (`cold` / `warm`) as one single
  /// stepped closed `<path>` contour with a subtle vertical `|` divider tick
  /// and no double inner borders.
  void _writeSteppedSplitBorderPill(
    StringBuffer buf,
    BorderPortPill pill,
    Rect2D chamber,
  ) {
    final neck = pill.rect;
    final d = _steppedSplitContourPath(neck, chamber);
    buf.writeln(
      '      <path d="$d" fill="${ScenePalette.wirePillSurface}" '
      'stroke="${pill.color}" stroke-opacity="0.55" stroke-width="1"/>',
    );
    buf.writeln(
      '      <line x1="${_fmt(neck.right)}" y1="${_fmt(neck.top + 4)}" '
      'x2="${_fmt(neck.right)}" y2="${_fmt(neck.bottom - 4)}" '
      'stroke="${pill.color}" stroke-opacity="0.35" stroke-width="1"/>',
    );
    final neckCenterX = neck.left + 8 + (neck.width - 12) / 2;
    buf.writeln(
      '      <text x="${_fmt(neckCenterX)}" y="${_fmt(neck.centerY)}" '
      'text-anchor="middle" font-family="$_monoFont" font-size="10.2" '
      'font-weight="600" fill="${pill.color}" dominant-baseline="central">'
      '${_esc(pill.portName)}</text>',
    );
  }

  void _writeSplitBorderPillLabel(
    StringBuffer buf,
    BorderPortPill pill,
    String detail,
  ) {
    final r = pill.rect;
    final portX = r.left + 10.5;
    final portW = _metrics.estimateTextWidth(pill.portName, fontSize: 10.2);
    final divX = portX + portW + 5;
    buf.writeln(
      '      <text x="${_fmt(portX)}" y="${_fmt(r.centerY)}" '
      'font-family="$_monoFont" font-size="10.2" font-weight="600" '
      'fill="${pill.color}" dominant-baseline="central">'
      '${_esc(pill.portName)}</text>',
    );
    buf.writeln(
      '      <line x1="${_fmt(divX)}" y1="${_fmt(r.top + 4)}" '
      'x2="${_fmt(divX)}" y2="${_fmt(r.bottom - 4)}" '
      'stroke="${pill.color}" stroke-opacity="0.35" stroke-width="1"/>',
    );
    buf.writeln(
      '      <text x="${_fmt(divX + 5)}" y="${_fmt(r.centerY)}" '
      'font-family="$_monoFont" font-size="9.8" '
      'fill="${_detailColor(detail)}" dominant-baseline="central">'
      '${_esc(detail)}</text>',
    );
  }

  void _writeEntrySubRows(StringBuffer buf, CardBox card) {
    for (final sub in card.entrySubRows) {
      final r = sub.rect;
      final textColor = sub.text == '[else]'
          ? ScenePalette.mutedText
          : (sub.text.startsWith('[')
                ? ScenePalette.guardText
                : ScenePalette.titleText);
      buf.writeln(
        '      <text x="${_fmt(r.centerX - 3)}" y="${_fmt(r.centerY)}" '
        'text-anchor="middle" font-family="$_monoFont" font-size="10.1" '
        'fill="$textColor" dominant-baseline="central">'
        '${_esc(sub.text)}</text>',
      );
    }
  }

  void _writeHandlerStrip(StringBuffer buf, CardBox card) {
    final strip = card.handlerRect;
    if (strip == null || card.handlerRows.isEmpty) return;

    buf.writeln(
      '      <rect x="${_fmt(strip.left)}" y="${_fmt(strip.top)}" '
      'width="${_fmt(strip.width)}" height="${_fmt(strip.height)}" '
      'fill="${ScenePalette.handlerSurface}"/>',
    );
    buf.writeln(
      '      <line x1="${_fmt(strip.left)}" y1="${_fmt(strip.top)}" '
      'x2="${_fmt(strip.right)}" y2="${_fmt(strip.top)}" '
      'stroke="${ScenePalette.cardBorder}" stroke-opacity="0.55" '
      'stroke-width="1"/>',
    );

    for (final row in card.handlerRows) {
      if (row.isInternal) {
        _writeInternalHandlerRow(buf, row);
      } else if (row.isDownwardLocal) {
        _writeDownwardLocalHandlerRow(buf, row);
      } else {
        _writeOutgoingHandlerRow(buf, row);
      }
    }
  }

  void _writeInternalHandlerRow(StringBuffer buf, HandlerRow row) {
    final textW = _measureHandlerTextWidth(row, includeInternalPrefix: true);
    final iconExtra = row.isAfter ? 15.0 : 0.0;
    final pillX = row.rect.left + row.internalLeftX;
    final maxW = math.max(40.0, row.rect.width - row.internalLeftX - 10);
    final pillW = math.min(maxW, math.max(52.0, textW + iconExtra + 22));
    final pillY = row.rect.top + 2;
    final pillH = row.rect.height - 4;

    buf.writeln(
      '      <rect x="${_fmt(pillX)}" y="${_fmt(pillY)}" '
      'width="${_fmt(pillW)}" height="${_fmt(pillH)}" rx="4" '
      'fill="${ScenePalette.internalRowSurface}" '
      'stroke="${ScenePalette.cardBorder}" stroke-opacity="0.45" '
      'stroke-width="1"/>',
    );
    buf.writeln(
      '      <rect x="${_fmt(pillX)}" y="${_fmt(pillY)}" '
      'width="2.5" height="${_fmt(pillH)}" rx="1.25" '
      'fill="${ScenePalette.internalAccentBar}"/>',
    );

    var textX = pillX + 11;
    if (row.isAfter) {
      _writeVectorIcon(
        buf,
        .afterClock,
        x: textX,
        y: row.rect.centerY - 5.5,
        color: row.color,
        size: 11,
      );
      textX += 15;
    }
    final spans = _handlerSpans(row, includeInternalPrefix: true);
    buf.writeln(
      '      <text x="${_fmt(textX)}" y="${_fmt(row.rect.centerY)}" '
      'font-family="$_monoFont" font-size="10.8" '
      'fill="${ScenePalette.titleText}" dominant-baseline="central">'
      '$spans</text>',
    );
  }

  void _writeDownwardLocalHandlerRow(StringBuffer buf, HandlerRow row) {
    final textW = _measureHandlerTextWidth(row);
    final iconExtra = row.isAfter ? 15.0 : 0.0;
    final pillX = row.rect.left + row.downwardLocalX;
    final maxW = math.max(40.0, row.rect.width - row.downwardLocalX - 10);
    final pillW = math.min(maxW, math.max(44.0, textW + iconExtra + 18));
    final pillY = row.rect.top + 2;
    final pillH = row.rect.height - 4;

    buf.writeln(
      '      <rect x="${_fmt(pillX)}" y="${_fmt(pillY)}" '
      'width="${_fmt(pillW)}" height="${_fmt(pillH)}" rx="4" '
      'fill="${ScenePalette.outgoingPillSurface}" stroke="${row.color}" '
      'stroke-opacity="0.5" stroke-width="1"/>',
    );

    var textX = pillX + 10;
    if (row.isAfter) {
      _writeVectorIcon(
        buf,
        .afterClock,
        x: textX,
        y: row.rect.centerY - 5.5,
        color: row.color,
        size: 11,
      );
      textX += 15;
    }
    final spans = _handlerSpans(row, includeInternalPrefix: false);
    buf.writeln(
      '      <text x="${_fmt(textX)}" y="${_fmt(row.rect.centerY)}" '
      'font-family="$_monoFont" font-size="10.8" '
      'fill="${ScenePalette.titleText}" dominant-baseline="central">'
      '$spans</text>',
    );
  }

  void _writeOutgoingHandlerRow(StringBuffer buf, HandlerRow row) {
    final textW = _measureHandlerTextWidth(row);
    final iconExtra = row.isAfter ? 15.0 : 0.0;
    final rightEdge = row.rect.right - (row.edgeKind == .local ? 11 : 9);
    final pillW = math.min(
      row.rect.width - 18,
      math.max(36.0, textW + iconExtra + 14),
    );
    final pillX = rightEdge - pillW;
    final pillY = row.rect.top + 2;
    final pillH = row.rect.height - 4;

    buf.writeln(
      '      <rect x="${_fmt(pillX)}" y="${_fmt(pillY)}" '
      'width="${_fmt(pillW)}" height="${_fmt(pillH)}" rx="4" '
      'fill="${ScenePalette.outgoingPillSurface}" stroke="${row.color}" '
      'stroke-opacity="0.35" stroke-width="1"/>',
    );

    if (row.isAfter) {
      _writeVectorIcon(
        buf,
        .afterClock,
        x: pillX + 6,
        y: row.rect.centerY - 5.5,
        color: row.color,
        size: 11,
      );
    }

    final spans = _handlerSpans(row, includeInternalPrefix: false);
    buf.writeln(
      '      <text x="${_fmt(rightEdge - 7)}" y="${_fmt(row.rect.centerY)}" '
      'text-anchor="end" font-family="$_monoFont" font-size="10.8" '
      'fill="${ScenePalette.titleText}" dominant-baseline="central">'
      '$spans</text>',
    );
  }

  double _measureHandlerTextWidth(
    HandlerRow row, {
    bool includeInternalPrefix = false,
  }) {
    final parts = [
      if (includeInternalPrefix) 'internal',
      row.trigger,
      if (row.guard case final g?) '[$g]',
      if (row.action case final a?) '/ $a',
    ];
    return _metrics.estimateTextWidth(parts.join(' '), fontSize: 10.8);
  }

  String _handlerSpans(HandlerRow row, {required bool includeInternalPrefix}) {
    final spans = StringBuffer();
    if (includeInternalPrefix) {
      spans.write('<tspan fill="${ScenePalette.mutedText}">internal </tspan>');
    }
    spans.write(
      '<tspan fill="${ScenePalette.titleText}">${_esc(row.trigger)}</tspan>',
    );
    if (row.guard case final guard?) {
      spans.write(
        '<tspan fill="${ScenePalette.guardText}"> [${_esc(guard)}]</tspan>',
      );
    }
    if (row.action case final action?) {
      spans.write(
        '<tspan fill="${ScenePalette.actionText}"> / ${_esc(action)}</tspan>',
      );
    }
    return '$spans';
  }

  void _writeWire(StringBuffer buf, WireNoodle wire) {
    if (wire.segments.isEmpty) return;

    final runs = wire.strokeRuns;
    final TrimmedWireArrow? arrow = wire.hasArrowhead
        ? buildTrimmedWireArrow(runs.last, tipPullback: wire.tipPullback)
        : null;
    final pathData = _multiRunPathData(
      runs,
      trimmedLast: arrow?.strokeSegments,
    );
    final dashAttr = switch (wire.strokeStyle) {
      .solid => '',
      .localDashed => ' stroke-dasharray="7 3.5"',
      .historyDotted => ' stroke-dasharray="3 3"',
    };

    buf.writeln(
      '    <g class="hsm-wire" data-wire-id="${_esc(wire.id)}" '
      'data-chain="${_esc(wire.chainGroupId)}">',
    );
    buf.writeln(
      '      <path d="$pathData" fill="none" '
      'stroke="${ScenePalette.canvasBackground}" '
      'stroke-width="${_fmt(wire.strokeWidth + 2.6)}" stroke-opacity="0.72" '
      'stroke-linecap="round" stroke-linejoin="round"/>',
    );
    buf.writeln(
      '      <path d="$pathData" fill="none" stroke="${wire.color}" '
      'stroke-width="${_fmt(wire.strokeWidth)}" '
      'stroke-linecap="round" stroke-linejoin="round"$dashAttr/>',
    );

    if (arrow != null) {
      buf.writeln(
        '      <polygon points="'
        '${_fmt(arrow.tip.x)},${_fmt(arrow.tip.y)} '
        '${_fmt(arrow.wingLeft.x)},${_fmt(arrow.wingLeft.y)} '
        '${_fmt(arrow.wingRight.x)},${_fmt(arrow.wingRight.y)}" '
        'fill="${wire.color}"/>',
      );
    }
    buf.writeln('    </g>');
  }

  void _writeWireLabel(StringBuffer buf, WireLabel label, String chainGroupId) {
    final r = label.rect;
    buf.writeln(
      '    <g class="wire-label" data-chain="${_esc(chainGroupId)}">',
    );
    buf.writeln(
      '      <rect x="${_fmt(r.left)}" y="${_fmt(r.top)}" '
      'width="${_fmt(r.width)}" height="${_fmt(r.height)}" rx="4" '
      'fill="${ScenePalette.wirePillSurface}" '
      'stroke="${label.color}" stroke-opacity="0.55" stroke-width="1"/>',
    );
    buf.writeln(
      '      <text x="${_fmt(label.center.x)}" y="${_fmt(label.center.y)}" '
      'text-anchor="middle" font-family="$_monoFont" font-size="10.2" '
      'fill="${ScenePalette.titleText}" dominant-baseline="central">'
      '${_esc(label.text)}</text>',
    );
    buf.writeln('    </g>');
  }

  void _writeSocket(StringBuffer buf, SocketPort socket) {
    final cx = socket.center.x;
    final cy = socket.center.y;

    switch (socket.shape) {
      case .dot:
        buf.writeln(
          '    <circle cx="${_fmt(cx)}" cy="${_fmt(cy)}" r="4.5" '
          'fill="${socket.color}" stroke="${ScenePalette.socketRim}" '
          'stroke-width="1.6"/>',
        );
      case .hollowRing:
        buf.writeln(
          '    <circle cx="${_fmt(cx)}" cy="${_fmt(cy)}" r="4.8" '
          'fill="${ScenePalette.cardSurface(0)}" stroke="${socket.color}" '
          'stroke-width="2.1"/>',
        );
      case .diamond:
        const d = 5.5;
        buf.writeln(
          '    <polygon points="'
          '${_fmt(cx)},${_fmt(cy - d)} '
          '${_fmt(cx + d)},${_fmt(cy)} '
          '${_fmt(cx)},${_fmt(cy + d)} '
          '${_fmt(cx - d)},${_fmt(cy)}" '
          'fill="${socket.color}" stroke="${ScenePalette.socketRim}" '
          'stroke-width="1.5"/>',
        );
      case .barrierPillBar:
        final bh = socket.barHeight ?? 26.0;
        const bw = 9.0;
        buf.writeln(
          '    <rect x="${_fmt(cx - bw / 2)}" y="${_fmt(cy - bh / 2)}" '
          'width="${_fmt(bw)}" height="${_fmt(bh)}" rx="4.5" '
          'fill="${socket.color}" stroke="${ScenePalette.socketRim}" '
          'stroke-width="1.6"/>',
        );
      case .intakePillBar:
        final bh = socket.barHeight ?? 18.0;
        const bw = 7.0;
        buf.writeln(
          '    <rect x="${_fmt(cx - bw / 2)}" y="${_fmt(cy - bh / 2)}" '
          'width="${_fmt(bw)}" height="${_fmt(bh)}" rx="3.5" '
          'fill="${socket.color}" stroke="${ScenePalette.socketRim}" '
          'stroke-width="1.5"/>',
        );
      case .initialDot:
        buf.writeln(
          '    <circle cx="${_fmt(cx)}" cy="${_fmt(cy)}" r="5" '
          'fill="${socket.color}" stroke="${ScenePalette.socketRim}" '
          'stroke-width="1.8"/>',
        );
      case .initialCrownPin:
        buf.writeln(
          '    <circle cx="${_fmt(cx)}" cy="${_fmt(cy)}" r="3.2" '
          'fill="${socket.color}" stroke="${ScenePalette.socketRim}" '
          'stroke-width="1.4"/>',
        );
      case .historyShallow || .historyDeep:
        final text = socket.shape == .historyDeep ? 'H*' : 'H';
        buf.writeln(
          '    <rect x="${_fmt(cx - 10)}" y="${_fmt(cy - 8.5)}" '
          'width="20" height="17" rx="4" '
          'fill="${ScenePalette.wirePillSurface}" '
          'stroke="${socket.color}" stroke-width="1.3"/>',
        );
        buf.writeln(
          '    <text x="${_fmt(cx)}" y="${_fmt(cy)}" '
          'text-anchor="middle" font-family="$_monoFont" font-size="9.5" '
          'font-weight="600" fill="${socket.color}" '
          'dominant-baseline="central">$text</text>',
        );
    }

    _writeSocketLabel(buf, socket, cx, cy);
  }

  void _writeSocketLabel(
    StringBuffer buf,
    SocketPort socket,
    double cx,
    double cy,
  ) {
    final label = socket.label;
    if (label == null || label.isEmpty) return;
    final pillW = _metrics.estimateTextWidth(label, fontSize: 10) + 12;
    const pillH = 16.0;
    final isWest = socket.side == .west;
    final pillX = isWest ? cx + 9 : cx - 9 - pillW;
    final pillY = cy - pillH / 2;

    buf.writeln(
      '    <rect x="${_fmt(pillX)}" y="${_fmt(pillY)}" '
      'width="${_fmt(pillW)}" height="${_fmt(pillH)}" rx="4" '
      'fill="${ScenePalette.wirePillSurface}" stroke="${socket.color}" '
      'stroke-opacity="0.35" stroke-width="0.9"/>',
    );
    buf.writeln(
      '    <text x="${_fmt(pillX + pillW / 2)}" y="${_fmt(pillY + pillH / 2)}" '
      'text-anchor="middle" font-family="$_monoFont" font-size="10" '
      'font-weight="600" fill="${socket.color}" '
      'dominant-baseline="central">${_esc(label)}</text>',
    );
  }

  void _writeVectorIcon(
    StringBuffer buf,
    VectorIconKind kind, {
    required double x,
    required double y,
    required String color,
    double size = 12,
  }) {
    final scale = size / 12.0;
    final transform = (scale - 1.0).abs() < 1e-4
        ? 'translate(${_fmt(x)}, ${_fmt(y)})'
        : 'translate(${_fmt(x)}, ${_fmt(y)}) scale(${_fmt(scale)})';
    buf.writeln(
      '      <g class="hsm-icon" data-icon="${kind.name}" '
      'transform="$transform">',
    );
    for (final prim in vectorIconPrimitives(kind)) {
      switch (prim) {
        case VectorPathPrimitive(
          :final commands,
          :final filled,
          :final strokeWidth,
        ):
          final d = _vectorPathData(commands);
          if (filled) {
            buf.writeln('        <path d="$d" fill="$color"/>');
          } else {
            buf.writeln(
              '        <path d="$d" fill="none" stroke="$color" '
              'stroke-width="${_fmt(strokeWidth)}" '
              'stroke-linecap="round" stroke-linejoin="round"/>',
            );
          }
        case VectorCirclePrimitive(
          :final cx,
          :final cy,
          :final r,
          :final filled,
          :final strokeWidth,
        ):
          if (filled) {
            buf.writeln(
              '        <circle cx="${_fmt(cx)}" cy="${_fmt(cy)}" '
              'r="${_fmt(r)}" fill="$color"/>',
            );
          } else {
            buf.writeln(
              '        <circle cx="${_fmt(cx)}" cy="${_fmt(cy)}" '
              'r="${_fmt(r)}" fill="none" stroke="$color" '
              'stroke-width="${_fmt(strokeWidth)}"/>',
            );
          }
      }
    }
    buf.writeln('      </g>');
  }

  String _vectorPathData(List<VectorPathCmd> commands) {
    final buf = StringBuffer();
    for (var i = 0; i < commands.length; i++) {
      if (i > 0) buf.write(' ');
      switch (commands[i]) {
        case MoveCmd(:final x, :final y):
          buf.write('M ${_fmt(x)} ${_fmt(y)}');
        case LineCmd(:final x, :final y):
          buf.write('L ${_fmt(x)} ${_fmt(y)}');
        case CubicCmd(
          :final x1,
          :final y1,
          :final x2,
          :final y2,
          :final x3,
          :final y3,
        ):
          buf.write(
            'C ${_fmt(x1)} ${_fmt(y1)}, ${_fmt(x2)} ${_fmt(y2)}, '
            '${_fmt(x3)} ${_fmt(y3)}',
          );
        case CloseCmd():
          buf.write('Z');
      }
    }
    return '$buf';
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

  String _multiRunPathData(
    List<List<CubicSegment>> runs, {
    List<CubicSegment>? trimmedLast,
  }) {
    final buf = StringBuffer();
    for (var i = 0; i < runs.length; i++) {
      final run = i == runs.length - 1 && trimmedLast != null
          ? trimmedLast
          : runs[i];
      if (run.isEmpty) continue;
      if (buf.isNotEmpty) buf.write(' ');
      buf.write(_cubicPathData(run));
    }
    return '$buf';
  }

  String _steppedSplitContourPath(Rect2D neck, Rect2D chamber) {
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

    return 'M ${_fmt(x0 + r)} ${_fmt(yTop)} '
        'H ${_fmt(x1 - rs)} '
        'Q ${_fmt(x1)} ${_fmt(yTop)} ${_fmt(x1)} ${_fmt(yTop - rs)} '
        'V ${_fmt(y0 + rs)} '
        'Q ${_fmt(x1)} ${_fmt(y0)} ${_fmt(x1 + rs)} ${_fmt(y0)} '
        'H ${_fmt(x2 - r)} '
        'Q ${_fmt(x2)} ${_fmt(y0)} ${_fmt(x2)} ${_fmt(y0 + r)} '
        'V ${_fmt(y1 - r)} '
        'Q ${_fmt(x2)} ${_fmt(y1)} ${_fmt(x2 - r)} ${_fmt(y1)} '
        'H ${_fmt(x1 + rs)} '
        'Q ${_fmt(x1)} ${_fmt(y1)} ${_fmt(x1)} ${_fmt(y1 - rs)} '
        'V ${_fmt(yBot + rs)} '
        'Q ${_fmt(x1)} ${_fmt(yBot)} ${_fmt(x1 - rs)} ${_fmt(yBot)} '
        'H ${_fmt(x0 + r)} '
        'Q ${_fmt(x0)} ${_fmt(yBot)} ${_fmt(x0)} ${_fmt(yBot - r)} '
        'V ${_fmt(yTop + r)} '
        'Q ${_fmt(x0)} ${_fmt(yTop)} ${_fmt(x0 + r)} ${_fmt(yTop)} Z';
  }

  String _customRoundedRectPath(
    double x,
    double y,
    double w,
    double h, {
    double tl = 0,
    double tr = 0,
    double br = 0,
    double bl = 0,
  }) {
    final x2 = x + w;
    final y2 = y + h;
    return 'M ${_fmt(x + tl)} ${_fmt(y)} '
        'H ${_fmt(x2 - tr)} '
        '${tr > 0 ? 'Q ${_fmt(x2)} ${_fmt(y)} ${_fmt(x2)} ${_fmt(y + tr)} ' : ''}'
        'V ${_fmt(y2 - br)} '
        '${br > 0 ? 'Q ${_fmt(x2)} ${_fmt(y2)} ${_fmt(x2 - br)} ${_fmt(y2)} ' : ''}'
        'H ${_fmt(x + bl)} '
        '${bl > 0 ? 'Q ${_fmt(x)} ${_fmt(y2)} ${_fmt(x)} ${_fmt(y2 - bl)} ' : ''}'
        'V ${_fmt(y + tl)} '
        '${tl > 0 ? 'Q ${_fmt(x)} ${_fmt(y)} ${_fmt(x + tl)} ${_fmt(y)} ' : ''}'
        'Z';
  }

  String _cubicPathData(List<CubicSegment> segments) {
    final buf = StringBuffer();
    final first = segments.first;
    buf.write('M ${_fmt(first.p0.x)} ${_fmt(first.p0.y)}');
    for (final seg in segments) {
      buf.write(
        ' C ${_fmt(seg.c1.x)} ${_fmt(seg.c1.y)}, '
        '${_fmt(seg.c2.x)} ${_fmt(seg.c2.y)}, '
        '${_fmt(seg.p3.x)} ${_fmt(seg.p3.y)}',
      );
    }
    return '$buf';
  }

  String _fmt(double value) {
    final rounded = (value * 100).round() / 100;
    if (rounded == rounded.truncateToDouble()) return '${rounded.toInt()}';
    return '$rounded';
  }

  String _esc(String input) => input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&#39;');
}
