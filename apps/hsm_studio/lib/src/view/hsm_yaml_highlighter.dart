import 'package:flutter/widgets.dart';

/// Color tokens used by [HsmYamlHighlighter], tuned to match the right-pane
/// Blender diagram card palette.
final class HsmSyntaxPalette {
  const HsmSyntaxPalette._();

  /// Structural DSL keys (`machine`, `states`, `regions`, `on`, `entryPoints`...).
  static const structuralKey = Color(0xFFC678DD);

  /// Transition & lifecycle property keys (`to`, `entry`, `exit`, `guard`, `action`...).
  static const propertyKey = Color(0xFF4EC9B0);

  /// Built-in enum literals (`parallel`, `choice`, `external`, `deep`, `tb`...).
  static const enumValue = Color(0xFFE08266);

  /// Action / lifecycle behavior values (`action:`, state `entry:`/`exit:`/`do:`).
  static const actionValue = Color(0xFFE5C07B);

  /// Guard predicate values (`guard:`, `when:`).
  static const guardValue = Color(0xFF7CC4FA);

  /// State / target identifier values (`to:`, `initial:`, shorthand targets).
  static const stateValue = Color(0xFFF0F4FA);

  /// Transition border port values (transition `entry:` / `exit:`).
  static const portValue = Color(0xFF56D4C0);

  /// Quoted literal values outside specialized semantic slots.
  static const quotedString = Color(0xFF98C379);

  /// User-defined map keys (state IDs, event names, port names, durations).
  static const identifierKey = Color(0xFFD8DEE9);

  /// Subtle muted punctuation (`{ } [ ] , : -`).
  static const punctuation = Color(0xFF7A8494);

  /// Comments (`# ...`).
  static const comment = Color(0xFF6B7484);

  /// Default fallback foreground color.
  static const plain = Color(0xFFDCE2EC);
}

/// Fast, zero-lag semantic YAML highlighter tailored to the `.hsm.yaml` DSL
/// including inline `{ to: ..., entry: ..., guard: ..., action: ... }` flow
/// mappings and diagram-matched value coloring.
final class HsmYamlHighlighter {
  /// Structural top-level and state-block DSL keys.
  static const Set<String> structuralKeys = {
    'machine',
    'direction',
    'initial',
    'initialAction',
    'states',
    'regions',
    'type',
    'on',
    'after',
    'completion',
    'entryPoints',
    'exitPoints',
    'branches',
    'else',
    'shallowHistoryDefault',
    'deepHistoryDefault',
    'events',
    'guards',
    'actions',
    'targets',
    'color',
    'label',
    'collapsed',
    'owner',
    'defaultEntry',
    'duration',
  };

  /// Transition & lifecycle property keys colored teal/cyan in both block YAML
  /// and inline `{ ... }` flow maps.
  static const Set<String> propertyKeys = {
    'to',
    'entry',
    'exit',
    'guard',
    'when',
    'action',
    'do',
    'defer',
    'kind',
    'history',
  };

  /// Built-in DSL enum literals colored coral/orange.
  static const Set<String> enumLiterals = {
    'composite',
    'parallel',
    'choice',
    'junction',
    'fork',
    'join',
    'final',
    'finish',
    'terminate',
    'local',
    'external',
    'internal',
    'shallow',
    'deep',
    'none',
    'lr',
    'tb',
    'td',
    'default',
    'defaultEntry',
    'true',
    'false',
  };

  static const Set<String> _transitionSections = {
    'on',
    'after',
    'completion',
    'entryPoints',
    'exitPoints',
    'branches',
    'targets',
    'else',
    'shallowHistoryDefault',
    'deepHistoryDefault',
  };

  /// Creates an [HsmYamlHighlighter].
  const HsmYamlHighlighter();

  /// Highlights [source] into a styled [TextSpan] preserving exact character
  /// offsets (`result.toPlainText() == source`).
  TextSpan highlight(String source, {TextStyle? baseStyle}) {
    if (source.isEmpty) return TextSpan(text: '', style: baseStyle);

    final children = <TextSpan>[];
    final sectionStack = <(int indent, String key)>[];
    var lineStart = 0;

    while (lineStart <= source.length) {
      final nl = source.indexOf('\n', lineStart);
      final lineEnd = nl < 0 ? source.length : nl;
      final line = source.substring(lineStart, lineEnd);
      _highlightLine(line, sectionStack, children);
      if (nl < 0) break;
      children.add(const TextSpan(text: '\n'));
      lineStart = nl + 1;
    }

    return TextSpan(style: baseStyle, children: children);
  }

  void _highlightLine(
    String line,
    List<(int indent, String key)> sectionStack,
    List<TextSpan> out,
  ) {
    if (line.isEmpty) return;

    final indent = _leadingSpaces(line);
    if (indent == line.length) {
      out.add(TextSpan(text: line));
      return;
    }

    if (line.codeUnitAt(indent) == 0x23) {
      out.add(_span(line, HsmSyntaxPalette.comment, italic: true));
      return;
    }

    final commentIdx = _findCommentStart(line);
    final codePart = commentIdx < 0 ? line : line.substring(0, commentIdx);
    final commentPart = commentIdx < 0 ? null : line.substring(commentIdx);

    _popSectionStack(sectionStack, indent);
    final inTransitionSection = _isInTransitionSection(sectionStack);

    _highlightCodeLine(
      codePart,
      indent: indent,
      inTransitionSection: inTransitionSection,
      sectionStack: sectionStack,
      out: out,
    );

    if (commentPart != null) {
      out.add(_span(commentPart, HsmSyntaxPalette.comment, italic: true));
    }
  }

  void _highlightCodeLine(
    String code, {
    required int indent,
    required bool inTransitionSection,
    required List<(int indent, String key)> sectionStack,
    required List<TextSpan> out,
  }) {
    if (indent > 0) out.add(TextSpan(text: code.substring(0, indent)));
    final cursor = _consumeListBullet(code, indent, out);
    if (cursor >= code.length) return;

    if (code.codeUnitAt(cursor) == 0x7B) {
      _highlightFlowMap(code.substring(cursor), out);
      return;
    }

    final colonIdx = _findMappingColon(code, cursor);
    if (colonIdx < 0) {
      _emitValueSegment(
        code.substring(cursor),
        propKey: inTransitionSection ? 'to' : null,
        isTransitionContext: inTransitionSection,
        out: out,
      );
      return;
    }

    _highlightBlockMapping(
      code,
      keyStart: cursor,
      colonIdx: colonIdx,
      indent: indent,
      inTransitionSection: inTransitionSection,
      sectionStack: sectionStack,
      out: out,
    );
  }

  int _consumeListBullet(String code, int start, List<TextSpan> out) {
    if (start >= code.length || code.codeUnitAt(start) != 0x2D) return start;
    if (start + 1 < code.length && code.codeUnitAt(start + 1) != 0x20) {
      return start;
    }
    out.add(_span('-', HsmSyntaxPalette.punctuation));
    final wsEnd = _skipSpaces(code, start + 1);
    if (wsEnd > start + 1) {
      out.add(TextSpan(text: code.substring(start + 1, wsEnd)));
    }
    return wsEnd;
  }

  void _highlightBlockMapping(
    String code, {
    required int keyStart,
    required int colonIdx,
    required int indent,
    required bool inTransitionSection,
    required List<(int indent, String key)> sectionStack,
    required List<TextSpan> out,
  }) {
    final rawKey = code.substring(keyStart, colonIdx);
    final trimmedKey = rawKey.trim();
    out.add(_span(rawKey, _keyColor(trimmedKey)));
    out.add(_span(':', HsmSyntaxPalette.punctuation));

    final afterColon = code.substring(colonIdx + 1);
    if (afterColon.trim().isEmpty) {
      if (afterColon.isNotEmpty) out.add(TextSpan(text: afterColon));
      sectionStack.add((indent, trimmedKey));
      return;
    }

    final wsLen = _leadingSpaces(afterColon);
    if (wsLen > 0) out.add(TextSpan(text: afterColon.substring(0, wsLen)));
    final valPart = afterColon.substring(wsLen);

    if (valPart.startsWith('{')) {
      _highlightFlowMap(valPart, out);
    } else if (valPart.startsWith('[')) {
      _highlightFlowList(valPart, propKey: trimmedKey, out: out);
    } else {
      _emitValueSegment(
        valPart,
        propKey: trimmedKey,
        isTransitionContext: inTransitionSection,
        out: out,
      );
    }
  }

  void _highlightFlowMap(String text, List<TextSpan> out) {
    var i = 0;
    while (i < text.length) {
      final ch = text.codeUnitAt(i);
      if (ch == 0x7B || ch == 0x7D || ch == 0x2C) {
        out.add(_span(text[i], HsmSyntaxPalette.punctuation));
        i++;
        continue;
      }
      if (ch == 0x20 || ch == 0x09) {
        final wsEnd = _skipSpaces(text, i);
        out.add(TextSpan(text: text.substring(i, wsEnd)));
        i = wsEnd;
        continue;
      }

      final entryEnd = _findFlowEntryEnd(text, i);
      final entry = text.substring(i, entryEnd);
      _highlightFlowEntry(entry, out);
      i = entryEnd;
    }
  }

  void _highlightFlowEntry(String entry, List<TextSpan> out) {
    final colonIdx = _findMappingColon(entry, 0);
    if (colonIdx < 0) {
      _emitValueSegment(
        entry,
        propKey: null,
        isTransitionContext: true,
        out: out,
      );
      return;
    }

    final rawKey = entry.substring(0, colonIdx);
    final trimmedKey = rawKey.trim();
    out.add(_span(rawKey, _keyColor(trimmedKey)));
    out.add(_span(':', HsmSyntaxPalette.punctuation));

    final rawVal = entry.substring(colonIdx + 1);
    final ws = _leadingSpaces(rawVal);
    if (ws > 0) out.add(TextSpan(text: rawVal.substring(0, ws)));
    final val = rawVal.substring(ws);
    if (val.isEmpty) return;

    if (val.startsWith('[')) {
      _highlightFlowList(val, propKey: trimmedKey, out: out);
    } else {
      _emitValueSegment(
        val,
        propKey: trimmedKey,
        isTransitionContext: true,
        out: out,
      );
    }
  }

  void _highlightFlowList(
    String text, {
    required String? propKey,
    required List<TextSpan> out,
  }) {
    var i = 0;
    while (i < text.length) {
      final ch = text.codeUnitAt(i);
      if (ch == 0x5B || ch == 0x5D || ch == 0x2C) {
        out.add(_span(text[i], HsmSyntaxPalette.punctuation));
        i++;
        continue;
      }
      if (ch == 0x20 || ch == 0x09) {
        final wsEnd = _skipSpaces(text, i);
        out.add(TextSpan(text: text.substring(i, wsEnd)));
        i = wsEnd;
        continue;
      }
      final itemEnd = _findFlowListItemEnd(text, i);
      final item = text.substring(i, itemEnd);
      _emitValueSegment(
        item,
        propKey: propKey,
        isTransitionContext: false,
        out: out,
      );
      i = itemEnd;
    }
  }

  void _emitValueSegment(
    String raw, {
    required String? propKey,
    required bool isTransitionContext,
    required List<TextSpan> out,
  }) {
    if (raw.isEmpty) return;
    final trailStart = _trailingWhitespaceStart(raw);
    final token = raw.substring(0, trailStart);
    final trailing = raw.substring(trailStart);
    if (token.isNotEmpty) {
      final color = _valueColor(
        token,
        propKey: propKey,
        isTransitionContext: isTransitionContext,
      );
      out.add(_span(token, color));
    }
    if (trailing.isNotEmpty) out.add(TextSpan(text: trailing));
  }

  Color _keyColor(String key) {
    if (propertyKeys.contains(key)) return HsmSyntaxPalette.propertyKey;
    if (structuralKeys.contains(key)) return HsmSyntaxPalette.structuralKey;
    return HsmSyntaxPalette.identifierKey;
  }

  Color _valueColor(
    String token, {
    required String? propKey,
    required bool isTransitionContext,
  }) {
    final unquoted = _stripQuotes(token);
    if (propKey == 'guard' || propKey == 'when') {
      return HsmSyntaxPalette.guardValue;
    }
    if (propKey == 'action' || propKey == 'do' || propKey == 'initialAction') {
      return HsmSyntaxPalette.actionValue;
    }
    if (propKey == 'entry' || propKey == 'exit') {
      return isTransitionContext
          ? HsmSyntaxPalette.portValue
          : HsmSyntaxPalette.actionValue;
    }
    if (enumLiterals.contains(unquoted)) {
      return HsmSyntaxPalette.enumValue;
    }
    if (propKey == 'to' ||
        propKey == 'initial' ||
        propKey == 'owner' ||
        propKey == 'else' ||
        propKey == 'shallowHistoryDefault' ||
        propKey == 'deepHistoryDefault' ||
        isTransitionContext) {
      return HsmSyntaxPalette.stateValue;
    }
    if (token.length >= 2 && (token.startsWith("'") || token.startsWith('"'))) {
      return HsmSyntaxPalette.quotedString;
    }
    return HsmSyntaxPalette.plain;
  }

  void _popSectionStack(List<(int indent, String key)> stack, int indent) {
    while (stack.isNotEmpty && stack.last.$1 >= indent) {
      stack.removeLast();
    }
  }

  bool _isInTransitionSection(List<(int indent, String key)> stack) {
    for (var i = stack.length - 1; i >= 0; i--) {
      final key = stack[i].$2;
      if (key == 'states' || key == 'regions') return false;
      if (_transitionSections.contains(key)) return true;
    }
    return false;
  }

  TextSpan _span(String text, Color color, {bool italic = false}) => TextSpan(
    text: text,
    style: TextStyle(color: color, fontStyle: italic ? FontStyle.italic : null),
  );

  int _findCommentStart(String line) {
    var quote = 0;
    for (var i = 0; i < line.length; i++) {
      final ch = line.codeUnitAt(i);
      if (quote != 0) {
        if (ch == quote) quote = 0;
        continue;
      }
      if (ch == 0x27 || ch == 0x22) {
        quote = ch;
      } else if (ch == 0x23 && (i == 0 || line.codeUnitAt(i - 1) == 0x20)) {
        return i;
      }
    }
    return -1;
  }

  int _findMappingColon(String text, int start) {
    var quote = 0;
    for (var i = start; i < text.length; i++) {
      final ch = text.codeUnitAt(i);
      if (quote != 0) {
        if (ch == quote) quote = 0;
        continue;
      }
      if (ch == 0x27 || ch == 0x22) {
        quote = ch;
      } else if (ch == 0x7B || ch == 0x5B) {
        return -1;
      } else if (ch == 0x3A &&
          (i + 1 == text.length ||
              text.codeUnitAt(i + 1) == 0x20 ||
              text.codeUnitAt(i + 1) == 0x09)) {
        return i;
      }
    }
    return -1;
  }

  int _findFlowEntryEnd(String text, int start) {
    var quote = 0;
    var bracketDepth = 0;
    for (var i = start; i < text.length; i++) {
      final ch = text.codeUnitAt(i);
      if (quote != 0) {
        if (ch == quote) quote = 0;
        continue;
      }
      if (ch == 0x27 || ch == 0x22) {
        quote = ch;
      } else if (ch == 0x5B) {
        bracketDepth++;
      } else if (ch == 0x5D && bracketDepth > 0) {
        bracketDepth--;
      } else if (bracketDepth == 0 && (ch == 0x2C || ch == 0x7D)) {
        return i;
      }
    }
    return text.length;
  }

  int _findFlowListItemEnd(String text, int start) {
    var quote = 0;
    for (var i = start; i < text.length; i++) {
      final ch = text.codeUnitAt(i);
      if (quote != 0) {
        if (ch == quote) quote = 0;
        continue;
      }
      if (ch == 0x27 || ch == 0x22) {
        quote = ch;
      } else if (ch == 0x2C || ch == 0x5D) {
        return i;
      }
    }
    return text.length;
  }

  int _leadingSpaces(String text) {
    var i = 0;
    while (i < text.length &&
        (text.codeUnitAt(i) == 0x20 || text.codeUnitAt(i) == 0x09)) {
      i++;
    }
    return i;
  }

  int _skipSpaces(String text, int start) {
    var i = start;
    while (i < text.length &&
        (text.codeUnitAt(i) == 0x20 || text.codeUnitAt(i) == 0x09)) {
      i++;
    }
    return i;
  }

  int _trailingWhitespaceStart(String text) {
    var end = text.length;
    while (end > 0 &&
        (text.codeUnitAt(end - 1) == 0x20 ||
            text.codeUnitAt(end - 1) == 0x09)) {
      end--;
    }
    return end;
  }

  String _stripQuotes(String token) {
    if (token.length >= 2 &&
        ((token.startsWith("'") && token.endsWith("'")) ||
            (token.startsWith('"') && token.endsWith('"')))) {
      return token.substring(1, token.length - 1);
    }
    return token;
  }
}
