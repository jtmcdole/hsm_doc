import 'dart:math' as math;

import '../scene/geometry.dart';
import '../scene/palette.dart';
import '../scene/scene.dart';

/// Encodes a [PositionedScene] into a standalone Blender-styled SVG document.
final class SvgEncoder {
  /// Whether to render the dark workspace minor/major background grid.
  final bool showGrid;

  /// Creates an [SvgEncoder].
  const SvgEncoder({this.showGrid = true});

  /// Serializes [scene] into a complete, standalone SVG 1.1 XML string.
  String encode(PositionedScene scene) {
    final buf = StringBuffer();
    final w = _fmt(scene.canvas.width);
    final h = _fmt(scene.canvas.height);

    buf.writeln(
      '<svg xmlns="http://www.w3.org/2000/svg" '
      'viewBox="0 0 $w $h" width="$w" height="$h">',
    );
    _writeDefs(buf, scene.canvas);
    _writeBackground(buf, scene);

    buf.writeln('  <g class="cards">');
    for (final card in scene.cards) {
      _writeCard(buf, card);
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

  void _writeDefs(StringBuffer buf, SceneCanvas canvas) {
    final minor = _fmt(canvas.minorGridSpacing);
    final major = _fmt(canvas.majorGridSpacing);
    buf.writeln('  <defs>');
    buf.writeln('''
    <style>
      .hsm-title { font-family: Inter, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; font-weight: 600; fill: ${ScenePalette.titleText}; }
      .hsm-mono { font-family: "JetBrains Mono", "Fira Code", ui-monospace, SFMono-Regular, Menlo, monospace; }
      .hsm-wire { fill: none; stroke-linecap: round; stroke-linejoin: round; transition: opacity 0.15s ease; }
      .hsm-wire:hover { filter: brightness(1.25); }
    </style>''');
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
      buf.writeln(
        '  <g class="machine-title" transform="translate(24, 18)">',
      );
      buf.writeln(
        '    <rect x="0" y="0" width="${_fmt(title.length * 8.6 + 26)}" '
        'height="28" rx="6" fill="#25282e" stroke="${ScenePalette.cardBorder}" '
        'stroke-width="1"/>',
      );
      buf.writeln(
        '    <circle cx="14" cy="14" r="4" fill="${ScenePalette.wireBorder}"/>',
      );
      buf.writeln(
        '    <text x="25" y="18.5" class="hsm-title" font-size="13">'
        '${_esc(title)}</text>',
      );
      buf.writeln('  </g>');
    }
  }

  void _writeCard(StringBuffer buf, CardBox card) {
    final r = card.rect;
    final rad = _fmt(card.borderRadius);
    final shadowAttr = card.depth == 0 ? ' filter="url(#card-shadow)"' : '';

    buf.writeln('    <g class="card" data-state-id="${_esc(card.id)}">');
    buf.writeln(
      '      <rect x="${_fmt(r.left)}" y="${_fmt(r.top)}" '
      'width="${_fmt(r.width)}" height="${_fmt(r.height)}" '
      'rx="$rad" ry="$rad" fill="${card.bodyColor}" '
      'stroke="${card.borderColor}" stroke-width="1.25"$shadowAttr/>',
    );

    _writeCardHeader(buf, card);
    _writeLifecycleStrip(buf, card);
    _writeRegionBands(buf, card);
    _writeHandlerStrip(buf, card);

    buf.writeln('    </g>');
  }

  void _writeCardHeader(StringBuffer buf, CardBox card) {
    final r = card.rect;
    final hh = card.headerHeight;
    final rad = card.borderRadius;
    final headerPath = _topRoundedRectPath(r.left, r.top, r.width, hh, rad);

    buf.writeln('      <path d="$headerPath" fill="${card.headerColor}"/>');
    buf.writeln(
      '      <line x1="${_fmt(r.left)}" y1="${_fmt(r.top + hh)}" '
      'x2="${_fmt(r.right)}" y2="${_fmt(r.top + hh)}" '
      'stroke="#181a1e" stroke-width="1"/>',
    );

    final prefix = _headerPrefix(card);
    final titleX = r.left + 12;
    final titleY = r.top + hh * 0.65;
    buf.writeln(
      '      <text x="${_fmt(titleX)}" y="${_fmt(titleY)}" '
      'class="hsm-title" font-size="12.5">${_esc('$prefix${card.title}')}</text>',
    );

    var rightX = r.right - 10;
    for (var i = card.historyBadges.length - 1; i >= 0; i--) {
      final badge = card.historyBadges[i];
      final bw = badge.length * 7.2 + 12;
      rightX -= bw;
      buf.writeln(
        '      <rect x="${_fmt(rightX)}" y="${_fmt(r.top + 6)}" '
        'width="${_fmt(bw)}" height="18" rx="4" '
        'fill="${ScenePalette.canvasBackground}" '
        'stroke="${ScenePalette.historyAccent}" stroke-width="1"/>',
      );
      buf.writeln(
        '      <text x="${_fmt(rightX + bw / 2)}" y="${_fmt(r.top + 18.5)}" '
        'text-anchor="middle" class="hsm-mono" font-size="10" '
        'font-weight="600" fill="${ScenePalette.historyAccent}">'
        '${_esc(badge)}</text>',
      );
      rightX -= 5;
    }

    if (card.collapsed && card.childCount > 0) {
      final tag = '${card.childCount}';
      final bw = tag.length * 6.8 + 14;
      rightX -= bw;
      buf.writeln(
        '      <rect x="${_fmt(rightX)}" y="${_fmt(r.top + 6)}" '
        'width="${_fmt(bw)}" height="18" rx="9" fill="#1b1d20" '
        'fill-opacity="0.65"/>',
      );
      buf.writeln(
        '      <text x="${_fmt(rightX + bw / 2)}" y="${_fmt(r.top + 18.5)}" '
        'text-anchor="middle" class="hsm-mono" font-size="10" '
        'fill="${ScenePalette.mutedText}">${_esc(tag)}</text>',
      );
    }
  }

  void _writeLifecycleStrip(StringBuffer buf, CardBox card) {
    final strip = card.lifecycleRect;
    if (strip == null || card.lifecycleRows.isEmpty) return;
    buf.writeln(
      '      <rect x="${_fmt(strip.left + 1)}" y="${_fmt(strip.top)}" '
      'width="${_fmt(strip.width - 2)}" height="${_fmt(strip.height)}" '
      'fill="${ScenePalette.lifecycleSurface}"/>',
    );
    buf.writeln(
      '      <line x1="${_fmt(strip.left + 1)}" y1="${_fmt(strip.bottom)}" '
      'x2="${_fmt(strip.right - 1)}" y2="${_fmt(strip.bottom)}" '
      'stroke="${ScenePalette.cardBorder}" stroke-opacity="0.55" '
      'stroke-width="1"/>',
    );

    for (final row in card.lifecycleRows) {
      final icon = switch (row.kind) {
        .entry => '▸',
        .doActivity => '↻',
        .exit => '✕',
        .defer => '⏸',
      };
      final accent = switch (row.kind) {
        .entry => ScenePalette.wireInitial,
        .doActivity => ScenePalette.wireStandard,
        .exit => ScenePalette.wireAbort,
        .defer => ScenePalette.historyAccent,
      };
      final y = row.rect.centerY + 3.5;
      final x = row.rect.left + 12;
      buf.writeln(
        '      <text x="${_fmt(x)}" y="${_fmt(y)}" class="hsm-mono" '
        'font-size="11">'
        '<tspan fill="$accent">$icon</tspan>'
        '<tspan fill="${ScenePalette.mutedText}"> ${_esc(row.prefix)} </tspan>'
        '<tspan fill="${ScenePalette.bodyText}">${_esc(row.text)}</tspan>'
        '</text>',
      );
    }
  }

  void _writeRegionBands(StringBuffer buf, CardBox card) {
    for (final band in card.regionBands) {
      buf.writeln(
        '      <text x="${_fmt(band.labelX)}" '
        'y="${_fmt(band.rect.top + 15)}" class="hsm-mono" font-size="10" '
        'fill="${ScenePalette.mutedText}" opacity="0.85">'
        '${_esc(band.title)}</text>',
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

  void _writeHandlerStrip(StringBuffer buf, CardBox card) {
    final strip = card.handlerRect;
    if (strip == null || card.handlerRows.isEmpty) return;

    final bottomPath = _bottomRoundedRectPath(
      strip.left + 1,
      strip.top,
      strip.width - 2,
      strip.height - 1,
      math.max(0, card.borderRadius - 1),
    );
    buf.writeln(
      '      <path d="$bottomPath" fill="${ScenePalette.handlerSurface}"/>',
    );
    buf.writeln(
      '      <line x1="${_fmt(strip.left + 1)}" y1="${_fmt(strip.top)}" '
      'x2="${_fmt(strip.right - 1)}" y2="${_fmt(strip.top)}" '
      'stroke="${ScenePalette.cardBorder}" stroke-opacity="0.55" '
      'stroke-width="1"/>',
    );

    for (final row in card.handlerRows) {
      final y = row.rect.centerY + 3.5;
      final x = row.rect.left + 12;
      final spans = StringBuffer();
      if (row.isInternal) {
        spans.write(
          '<tspan fill="${ScenePalette.mutedText}">internally: </tspan>',
        );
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
      buf.writeln(
        '      <text x="${_fmt(x)}" y="${_fmt(y)}" class="hsm-mono" '
        'font-size="11">$spans</text>',
      );
    }
  }

  void _writeWire(StringBuffer buf, WireNoodle wire) {
    if (wire.segments.isEmpty) return;
    final pathData = _cubicPathData(wire.segments);
    final dashAttr = wire.isDashed ? ' stroke-dasharray="6 4"' : '';

    buf.writeln(
      '    <g class="hsm-wire" data-wire-id="${_esc(wire.id)}" '
      'data-chain="${_esc(wire.chainGroupId)}">',
    );
    // Dark noodle casing for clear crossings.
    buf.writeln(
      '      <path d="$pathData" stroke="${ScenePalette.canvasBackground}" '
      'stroke-width="${_fmt(wire.strokeWidth + 2.6)}" stroke-opacity="0.72"/>',
    );
    buf.writeln(
      '      <path d="$pathData" stroke="${wire.color}" '
      'stroke-width="${_fmt(wire.strokeWidth)}"$dashAttr/>',
    );

    _writeArrowhead(buf, wire);
    buf.writeln('    </g>');
  }

  void _writeArrowhead(StringBuffer buf, WireNoodle wire) {
    final last = wire.segments.last;
    final tip = last.p3;
    final tangent = last.tangentAt(0.98);
    final mag = math.sqrt(tangent.x * tangent.x + tangent.y * tangent.y);
    final ux = mag > 1e-4 ? tangent.x / mag : 1.0;
    final uy = mag > 1e-4 ? tangent.y / mag : 0.0;

    // Pull arrowhead slightly back from the socket center so it stays visible
    // outside the socket rim.
    final headTip = Vec2(tip.x - ux * 6.5, tip.y - uy * 6.5);
    const arrowLen = 7.5;
    const arrowHalfW = 4.0;
    final baseX = headTip.x - ux * arrowLen;
    final baseY = headTip.y - uy * arrowLen;
    final px = -uy * arrowHalfW;
    final py = ux * arrowHalfW;

    buf.writeln(
      '      <polygon points="'
      '${_fmt(headTip.x)},${_fmt(headTip.y)} '
      '${_fmt(baseX + px)},${_fmt(baseY + py)} '
      '${_fmt(baseX - px)},${_fmt(baseY - py)}" '
      'fill="${wire.color}"/>',
    );
  }

  void _writeWireLabel(StringBuffer buf, WireLabel label, String chainGroupId) {
    final r = label.rect;
    buf.writeln('    <g class="wire-label" data-chain="${_esc(chainGroupId)}">');
    buf.writeln(
      '      <rect x="${_fmt(r.left)}" y="${_fmt(r.top)}" '
      'width="${_fmt(r.width)}" height="${_fmt(r.height)}" rx="4" '
      'fill="${ScenePalette.canvasBackground}" fill-opacity="0.95" '
      'stroke="${label.color}" stroke-opacity="0.65" stroke-width="1"/>',
    );
    buf.writeln(
      '      <text x="${_fmt(label.center.x)}" y="${_fmt(label.center.y + 3.5)}" '
      'text-anchor="middle" class="hsm-mono" font-size="10.2" '
      'fill="${ScenePalette.bodyText}">${_esc(label.text)}</text>',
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
          '    <circle cx="${_fmt(cx)}" cy="${_fmt(cy)}" r="5" '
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
      case .initialDot:
        buf.writeln(
          '    <circle cx="${_fmt(cx)}" cy="${_fmt(cy)}" r="5.2" '
          'fill="${socket.color}" stroke="${ScenePalette.socketRim}" '
          'stroke-width="1.8"/>',
        );
      case .historyShallow || .historyDeep:
        final text = socket.shape == .historyDeep ? 'H*' : 'H';
        buf.writeln(
          '    <rect x="${_fmt(cx - 10)}" y="${_fmt(cy - 8.5)}" '
          'width="20" height="17" rx="4" '
          'fill="${ScenePalette.canvasBackground}" '
          'stroke="${socket.color}" stroke-width="1.3"/>',
        );
        buf.writeln(
          '    <text x="${_fmt(cx)}" y="${_fmt(cy + 3.5)}" '
          'text-anchor="middle" class="hsm-mono" font-size="9.5" '
          'font-weight="600" fill="${socket.color}">$text</text>',
        );
    }

    if (socket.label case final label? when label.isNotEmpty) {
      final isWest = socket.side == .west;
      final pillW = label.length * 6.8 + 10;
      const pillH = 16.0;
      final pillX = isWest ? cx + 9 : cx - 9 - pillW;
      final pillY = socket.shape == .barrierPillBar
          ? cy - pillH / 2
          : cy - pillH - 3;
      buf.writeln(
        '    <rect x="${_fmt(pillX)}" y="${_fmt(pillY)}" '
        'width="${_fmt(pillW)}" height="${_fmt(pillH)}" rx="4" '
        'fill="${ScenePalette.canvasBackground}" fill-opacity="0.88"/>',
      );
      buf.writeln(
        '    <text x="${_fmt(pillX + pillW / 2)}" y="${_fmt(pillY + 11.5)}" '
        'text-anchor="middle" class="hsm-mono" font-size="10" '
        'font-weight="600" fill="${socket.color}">${_esc(label)}</text>',
      );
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
      .fork => '⫢ ',
      .join => '⫣ ',
      .finish => '◉ ',
      .terminate => '⊗ ',
    };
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

  String _topRoundedRectPath(
    double x,
    double y,
    double w,
    double h,
    double r,
  ) {
    final rr = math.min(r, math.min(w / 2, h));
    return 'M ${_fmt(x + rr)} ${_fmt(y)} '
        'H ${_fmt(x + w - rr)} '
        'Q ${_fmt(x + w)} ${_fmt(y)} ${_fmt(x + w)} ${_fmt(y + rr)} '
        'V ${_fmt(y + h)} '
        'H ${_fmt(x)} '
        'V ${_fmt(y + rr)} '
        'Q ${_fmt(x)} ${_fmt(y)} ${_fmt(x + rr)} ${_fmt(y)} Z';
  }

  String _bottomRoundedRectPath(
    double x,
    double y,
    double w,
    double h,
    double r,
  ) {
    final rr = math.min(r, math.min(w / 2, h));
    return 'M ${_fmt(x)} ${_fmt(y)} '
        'H ${_fmt(x + w)} '
        'V ${_fmt(y + h - rr)} '
        'Q ${_fmt(x + w)} ${_fmt(y + h)} ${_fmt(x + w - rr)} ${_fmt(y + h)} '
        'H ${_fmt(x + rr)} '
        'Q ${_fmt(x)} ${_fmt(y + h)} ${_fmt(x)} ${_fmt(y + h - rr)} '
        'V ${_fmt(y)} Z';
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
