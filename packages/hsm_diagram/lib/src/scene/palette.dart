import '../model/document.dart';

/// Blender-inspired dark-mode palette shared by SVG and Flutter renderers.
final class ScenePalette {
  const ScenePalette._();

  /// Workspace canvas background color.
  static const canvasBackground = '#1b1d20';

  /// 20px minor grid stroke color.
  static const gridMinor = '#22252a';

  /// 100px major grid stroke color.
  static const gridMajor = '#2a2e35';

  /// Card outline stroke color.
  static const cardBorder = '#444a54';

  /// Highlighted card outline color.
  static const cardSelectedBorder = '#7cc4fa';

  /// Lifecycle inset strip fill color.
  static const lifecycleSurface = '#212327';

  /// Bottom handler strip fill color.
  static const handlerSurface = '#24272c';

  /// Left-aligned internal handler inset badge fill.
  static const internalRowSurface = '#252b33';

  /// Left accent bar color for internal transition rows.
  static const internalAccentBar = '#56d4c0';

  /// Right-aligned outgoing handler pill fill.
  static const outgoingPillSurface = '#2c3038';

  /// Opaque mid-wire label pill fill color.
  static const wirePillSurface = '#212327';

  /// Dashed horizontal divider separating orthogonal parallel regions.
  static const parallelDivider = '#535a66';

  /// High-contrast primary text color for headers and labels.
  static const titleText = '#e6e8ec';

  /// Primary monospace body text color.
  static const bodyText = '#cfd5df';

  /// Muted label and badge text color.
  static const mutedText = '#9aa4b2';

  /// Guard expression accent color (`[guard]`).
  static const guardText = '#8ab4f8';

  /// Action expression accent color (`/ action`).
  static const actionText = '#f6c177';

  /// History badge `[H]` / `[H*]` accent color.
  static const historyAccent = '#e5c07b';

  /// Socket outer rim color matching dark card canvas.
  static const socketRim = '#1b1d20';

  /// Standard event wire color.
  static const wireStandard = '#6ea8fe';

  /// Initial state wire color.
  static const wireInitial = '#98c379';

  /// Happy-path border point chain wire color.
  static const wireBorder = '#56d4c0';

  /// Abort or error transition wire color.
  static const wireAbort = '#e06c75';

  /// Relative timer (`after`) wire color.
  static const wireAfter = '#d19a66';

  /// Completion and history wire color.
  static const wireCompletion = '#c678dd';

  /// Loopback / reset wire color.
  static const wireLoopback = '#8e9aaf';

  /// Named color overrides accepted in `.hsm.yaml` `color:` fields.
  static const namedColors = <String, String>{
    'blue': '#355d7a',
    'slate': '#3f4b5b',
    'purple': '#5e4175',
    'teal': '#2e6b62',
    'amber': '#8c6228',
    'green': '#3d6b47',
    'red': '#7d3438',
    'indigo': '#454f85',
    'coral': '#8f4742',
    'emerald': '#2d6a54',
  };

  /// Card body fill color stepped slightly lighter per nesting [depth].
  static String cardSurface(int depth) => switch (depth) {
    <= 0 => '#2a2d32',
    1 => '#2f3339',
    2 => '#343940',
    _ => '#393f47',
  };

  /// Resolves a header color for a state [kind], [isLeaf] status, and optional
  /// YAML [customColor] override.
  static String headerColor(
    NodeKind kind, {
    required bool isLeaf,
    String? customColor,
  }) {
    if (customColor != null && customColor.trim().isNotEmpty) {
      final normalized = customColor.trim().toLowerCase();
      if (namedColors[normalized] case final preset?) return preset;
      if (_hexColorPattern.hasMatch(normalized)) return normalized;
    }
    return switch (kind) {
      .composite => isLeaf ? '#3f4b5b' : '#355d7a',
      .parallel => '#5e4175',
      .choice || .junction => '#8c6228',
      .fork || .join => '#2e6b62',
      .finish => '#3d6b47',
      .terminate => '#7d3438',
    };
  }

  /// Resolves a wire color based on trigger, port, or target semantics.
  static String wireColor({
    bool isInitial = false,
    bool isAfter = false,
    bool isCompletion = false,
    bool isHistory = false,
    bool isBorderChain = false,
    bool isLoopback = false,
    String? semanticHint,
  }) {
    final hint = semanticHint?.toLowerCase() ?? '';
    if (hint.contains('abort') ||
        hint.contains('error') ||
        hint.contains('fail') ||
        hint.contains('reject') ||
        hint.contains('fraud') ||
        hint.contains('terminate')) {
      return wireAbort;
    }
    if (isInitial) return wireInitial;
    if (isHistory) return wireCompletion;
    if (isAfter) return wireAfter;
    if (isCompletion) return wireCompletion;
    if (isBorderChain) return wireBorder;
    if (isLoopback || hint.contains('reset')) return wireLoopback;
    return wireStandard;
  }

  static final _hexColorPattern = RegExp(r'^#[0-9a-f]{6}$');
}
