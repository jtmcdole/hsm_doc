import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:syntax_highlight/syntax_highlight.dart';

import 'hsm_yaml_highlighter.dart';

/// Callback that converts raw source [text] and [baseStyle] into a styled
/// [TextSpan].
typedef SyntaxSpanBuilder =
    TextSpan Function(String text, TextStyle? baseStyle);

/// Shared `syntax_highlight` loader for `'yaml'` and `'dart'` configured with
/// a Blender-dark palette tuned to match the HSM Studio statechart cards.
final class StudioHighlighter {
  static Future<void>? _loadFuture;
  static Highlighter? _yaml;
  static Highlighter? _dart;
  static final ValueNotifier<int> _version = ValueNotifier<int>(0);

  const StudioHighlighter._();

  /// Synchronously returns the cached YAML [Highlighter] once initialized.
  static Highlighter? get cached => _yaml;

  /// Synchronously returns the cached YAML [Highlighter] once initialized.
  static Highlighter? get yaml => _yaml;

  /// Synchronously returns the cached Dart [Highlighter] once initialized.
  static Highlighter? get dart => _dart;

  /// Notifies listeners whenever async grammar initialization finishes so
  /// open editors and read-only previews upgrade from plain fallback spans.
  static ValueListenable<int> get versionListenable => _version;

  /// Initializes `package:syntax_highlight` for both `'yaml'` and `'dart'` and
  /// builds the shared Blender-dark [HighlighterTheme] (cached across rebuilds).
  static Future<void> ensureLoaded() => _loadFuture ??= _loadInternal();

  /// Initializes `package:syntax_highlight` and returns the cached YAML
  /// [Highlighter].
  static Future<Highlighter?> ensureYamlLoaded() async {
    await ensureLoaded();
    return _yaml;
  }

  /// Initializes `package:syntax_highlight` and returns the cached Dart
  /// [Highlighter].
  static Future<Highlighter?> ensureDartLoaded() async {
    await ensureLoaded();
    return _dart;
  }

  /// Highlights [code] as Dart using the shared dark [Highlighter], falling
  /// back to an unhighlighted [TextSpan] when initialization has not finished.
  static TextSpan highlightDart(String code, {TextStyle? baseStyle}) =>
      buildHighlightedTextSpan(
        text: code,
        highlighter: _dart,
        baseStyle: baseStyle,
      );

  /// Highlights [code] as YAML using the shared dark [Highlighter], falling
  /// back to an unhighlighted [TextSpan] when initialization has not finished.
  static TextSpan highlightYaml(String code, {TextStyle? baseStyle}) =>
      buildHighlightedTextSpan(
        text: code,
        highlighter: _yaml,
        baseStyle: baseStyle,
      );

  /// Wraps [highlighter]'s output in [baseStyle] so font family, size, and
  /// line height are preserved, or falls back to a plain [TextSpan] if
  /// [highlighter] is `null` or [text] is empty.
  static TextSpan buildHighlightedTextSpan({
    required String text,
    required Highlighter? highlighter,
    TextStyle? baseStyle,
  }) {
    if (highlighter == null || text.isEmpty) {
      return TextSpan(text: text, style: baseStyle);
    }
    return TextSpan(style: baseStyle, children: [highlighter.highlight(text)]);
  }

  /// Clears cached highlighters so widget tests can exercise the
  /// pre-initialization fallback path deterministically.
  @visibleForTesting
  static void resetForTesting() {
    _loadFuture = null;
    _yaml = null;
    _dart = null;
    _version.value++;
  }

  static Future<void> _loadInternal() async {
    try {
      await Highlighter.initialize(['yaml', 'dart']);
      final theme = HighlighterTheme.fromConfiguration(
        _blenderDarkThemeJson,
        const TextStyle(color: Color(0xFFDCE2EC)),
      );
      _yaml = Highlighter(language: 'yaml', theme: theme);
      _dart = Highlighter(language: 'dart', theme: theme);
      _version.value++;
    } on Object {
      // Allow graceful plain-text fallback if grammar assets are unavailable.
    }
  }

  static const _blenderDarkThemeJson = '''
{
  "name": "HSM Studio Blender Dark",
  "settings": [
    {
      "settings": {
        "foreground": "#DCE2EC"
      }
    },
    {
      "scope": [
        "comment",
        "comment.line.double-slash.dart",
        "comment.block.dart",
        "comment.block.documentation.dart",
        "punctuation.definition.comment"
      ],
      "settings": {
        "foreground": "#6B7484",
        "fontStyle": "italic"
      }
    },
    {
      "scope": [
        "entity.name.tag.yaml",
        "entity.name.tag",
        "support.type.property-name",
        "support.class",
        "support.class.dart",
        "storage.type.primitive.dart"
      ],
      "settings": {
        "foreground": "#56D4C0"
      }
    },
    {
      "scope": [
        "entity.name.function",
        "entity.name.function.dart",
        "storage.type.annotation.dart"
      ],
      "settings": {
        "foreground": "#6EA8FE"
      }
    },
    {
      "scope": [
        "string.quoted",
        "string.quoted.single.yaml",
        "string.quoted.double.yaml",
        "string.interpolated"
      ],
      "settings": {
        "foreground": "#98C379"
      }
    },
    {
      "scope": [
        "string.unquoted.plain.out.yaml",
        "string.unquoted.plain.in.yaml",
        "string"
      ],
      "settings": {
        "foreground": "#D6DCE6"
      }
    },
    {
      "scope": [
        "constant.numeric",
        "constant.other.timestamp.yaml",
        "constant.character.escape"
      ],
      "settings": {
        "foreground": "#E5C07B"
      }
    },
    {
      "scope": [
        "variable.parameter",
        "variable.parameter.dart"
      ],
      "settings": {
        "foreground": "#F6C177"
      }
    },
    {
      "scope": [
        "constant.language",
        "constant.language.boolean.yaml",
        "constant.language.null.yaml",
        "keyword",
        "storage.modifier",
        "variable.language"
      ],
      "settings": {
        "foreground": "#C678DD"
      }
    },
    {
      "scope": [
        "keyword.operator"
      ],
      "settings": {
        "foreground": "#9AA4B2"
      }
    },
    {
      "scope": [
        "punctuation.separator.key-value.mapping.yaml",
        "punctuation.definition.block.sequence.item.yaml",
        "punctuation.definition.mapping.begin.yaml",
        "punctuation.definition.mapping.end.yaml",
        "punctuation.definition.sequence.begin.yaml",
        "punctuation.definition.sequence.end.yaml",
        "punctuation"
      ],
      "settings": {
        "foreground": "#7F8B9E"
      }
    }
  ]
}
''';
}

/// Memoizes the last `(text, style, epoch)` [TextSpan] produced by a
/// [SyntaxSpanBuilder] so cursor movement and repeated rebuilds avoid
/// re-tokenizing unchanged source text.
final class SyntaxHighlightMemoizer {
  /// Callback producing a styled [TextSpan] for a given source string and style.
  final SyntaxSpanBuilder buildSpan;

  /// Optional epoch getter whose value invalidates the cache when changed.
  final int Function()? cacheEpoch;

  String? _lastText;
  TextStyle? _lastStyle;
  int? _lastEpoch;
  TextSpan? _lastSpan;

  /// Creates a [SyntaxHighlightMemoizer].
  SyntaxHighlightMemoizer({required this.buildSpan, this.cacheEpoch});

  /// Returns the cached [TextSpan] when [text], [style], and the current cache
  /// epoch match the previous call; otherwise recomputes and caches the span.
  TextSpan highlight(String text, TextStyle? style) {
    final epoch = cacheEpoch?.call() ?? 0;
    if (_lastSpan != null &&
        _lastText == text &&
        _lastStyle == style &&
        _lastEpoch == epoch) {
      return _lastSpan!;
    }
    final built = buildSpan(text, style);
    _lastText = text;
    _lastStyle = style;
    _lastEpoch = epoch;
    _lastSpan = built;
    return built;
  }
}

/// Shared memoizing [TextEditingController] parameterized by a
/// [SyntaxSpanBuilder], reused by both the `.hsm.yaml` editor and the Import
/// Dart editor.
final class StudioSyntaxTextController extends TextEditingController {
  final SyntaxHighlightMemoizer _memoizer;

  /// Creates a [StudioSyntaxTextController] delegating span construction to
  /// [buildSpan] and memoizing on `(text, style, cacheEpoch)`.
  StudioSyntaxTextController({
    super.text,
    required SyntaxSpanBuilder buildSpan,
    int Function()? cacheEpoch,
  }) : _memoizer = SyntaxHighlightMemoizer(
         buildSpan: buildSpan,
         cacheEpoch: cacheEpoch,
       );

  /// Creates a memoized controller configured for HSM 4.0 `.hsm.yaml`
  /// semantic highlighting.
  factory StudioSyntaxTextController.yaml({
    String? text,
    HsmYamlHighlighter highlighter = const HsmYamlHighlighter(),
  }) => StudioSyntaxTextController(
    text: text,
    buildSpan: (src, style) => highlighter.highlight(src, baseStyle: style),
  );

  /// Creates a memoized controller configured for Dart highlighting via
  /// [StudioHighlighter.dart], falling back gracefully to unhighlighted
  /// monospace text until async grammar loading finishes.
  factory StudioSyntaxTextController.dart({String? text}) =>
      StudioSyntaxTextController(
        text: text,
        buildSpan: (src, style) =>
            StudioHighlighter.highlightDart(src, baseStyle: style),
        cacheEpoch: () => StudioHighlighter.versionListenable.value,
      );

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) => _memoizer.highlight(text, style);
}
