import 'package:flutter/widgets.dart';
import 'package:syntax_highlight/syntax_highlight.dart';

/// Shared YAML `syntax_highlight` loader configured with a Blender-dark palette
/// tuned to match the HSM Studio statechart cards.
final class StudioHighlighter {
  static Future<Highlighter?>? _yamlFuture;
  static Highlighter? _cached;

  const StudioHighlighter._();

  /// Synchronously returns the cached YAML [Highlighter] once initialized.
  static Highlighter? get cached => _cached;

  /// Initializes `package:syntax_highlight` for `'yaml'` and builds the custom
  /// Blender-dark theme (cached across rebuilds).
  static Future<Highlighter?> ensureYamlLoaded() {
    return _yamlFuture ??= _loadInternal();
  }

  static Future<Highlighter?> _loadInternal() async {
    try {
      await Highlighter.initialize(['yaml']);
      final theme = HighlighterTheme.fromConfiguration(
        _blenderDarkYamlThemeJson,
        const TextStyle(color: Color(0xFFDCE2EC)),
      );
      _cached = Highlighter(language: 'yaml', theme: theme);
      return _cached;
    } on Object {
      // Allow graceful plain-text fallback if grammar assets are unavailable.
      return null;
    }
  }

  static const _blenderDarkYamlThemeJson = '''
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
        "support.type.property-name"
      ],
      "settings": {
        "foreground": "#56D4C0"
      }
    },
    {
      "scope": [
        "string.quoted",
        "string.quoted.single.yaml",
        "string.quoted.double.yaml"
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
        "constant.other.timestamp.yaml"
      ],
      "settings": {
        "foreground": "#E5C07B"
      }
    },
    {
      "scope": [
        "constant.language",
        "constant.language.boolean.yaml",
        "constant.language.null.yaml",
        "keyword"
      ],
      "settings": {
        "foreground": "#C678DD"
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
