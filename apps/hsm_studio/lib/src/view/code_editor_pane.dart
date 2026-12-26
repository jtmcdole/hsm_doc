import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:hsm_blueprint_export/hsm_blueprint_export.dart';
import 'package:material_ui/material_ui.dart';
import 'package:syntax_highlight/syntax_highlight.dart';

import '../viewmodel/studio_view_model.dart';
import 'editor_theme.dart';

/// Fixed monospace line height (`20.0px`) mapping line index `i` 1:1 to `i * 20`.
const double kEditorLineHeight = 20.0;

/// Fixed monospace font size (`13.0px`) shared across editor text and gutter.
const double kEditorFontSize = 13.0;

const double _kTopPad = 10.0;
const double _kLeftTextPad = 12.0;
const double _kGutterWidth = 52.0;

const _kEditorTextStyle = TextStyle(
  fontFamily: 'HsmMono',
  fontFamilyFallback: ['JetBrains Mono', 'monospace'],
  fontSize: kEditorFontSize,
  height: kEditorLineHeight / kEditorFontSize,
  color: Color(0xFFDCE2EC),
);

const _kEditorStrut = StrutStyle(
  fontFamily: 'HsmMono',
  fontFamilyFallback: ['JetBrains Mono', 'monospace'],
  fontSize: kEditorFontSize,
  height: kEditorLineHeight / kEditorFontSize,
  forceStrutHeight: true,
);

/// Lean custom `.hsm.yaml` code editor with `syntax_highlight`, synchronized
/// line-number gutter, diagnostic squiggles, Tab/Shift+Tab/Enter ergonomics,
/// animated jump-to-line highlight-fade, and collapsible diagnostics drawer.
final class CodeEditorPane extends StatefulWidget {
  /// Studio ViewModel driving source text, caret tracking, and diagnostics.
  final StudioViewModel viewModel;

  /// Creates a [CodeEditorPane].
  const CodeEditorPane({super.key, required this.viewModel});

  @override
  State<CodeEditorPane> createState() => _CodeEditorPaneState();
}

final class _CodeEditorPaneState extends State<CodeEditorPane>
    with SingleTickerProviderStateMixin {
  late final _SyntaxTextController _controller;
  late final FocusNode _focusNode;
  late final ScrollController _verticalScroll;
  late final ScrollController _horizontalScroll;
  late final AnimationController _jumpFadeController;

  late int _syncedVersion;
  int _handledJumpSeq = 0;
  int? _jumpStartLine;
  int? _jumpEndLine;
  double _charWidth = 7.8;
  bool _suppressCaretReport = false;

  @override
  void initState() {
    super.initState();
    _syncedVersion = widget.viewModel.editorSyncVersion;
    _controller = _SyntaxTextController(
      text: widget.viewModel.yamlSource,
      highlighter: StudioHighlighter.cached,
    );
    _focusNode = FocusNode(onKeyEvent: _handleKeyEvent);
    _verticalScroll = ScrollController();
    _horizontalScroll = ScrollController();
    _jumpFadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _charWidth = _measureMonoCharWidth();
    _controller.addListener(_onControllerChanged);
    widget.viewModel.addListener(_onViewModelChanged);
    unawaited(_initHighlighter());
  }

  Future<void> _initHighlighter() async {
    final loaded = await StudioHighlighter.ensureYamlLoaded();
    if (mounted && loaded != null && !identical(_controller.highlighter, loaded)) {
      _controller.highlighter = loaded;
    }
  }

  @override
  void didUpdateWidget(covariant CodeEditorPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.viewModel, widget.viewModel)) {
      oldWidget.viewModel.removeListener(_onViewModelChanged);
      widget.viewModel.addListener(_onViewModelChanged);
      _syncedVersion = widget.viewModel.editorSyncVersion;
      _syncControllerText(widget.viewModel.yamlSource);
    }
  }

  @override
  void dispose() {
    widget.viewModel.removeListener(_onViewModelChanged);
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    _focusNode.dispose();
    _verticalScroll.dispose();
    _horizontalScroll.dispose();
    _jumpFadeController.dispose();
    super.dispose();
  }

  void _onControllerChanged() {
    if (_suppressCaretReport) return;
    final sel = _controller.selection;
    if (!sel.isValid) return;
    final offset = sel.baseOffset.clamp(0, _controller.text.length);
    final line = _lineIndexAtOffset(_controller.text, offset);
    widget.viewModel.updateCaretOffset(offset, line: line);
  }

  void _onViewModelChanged() {
    if (widget.viewModel.editorSyncVersion != _syncedVersion) {
      _syncedVersion = widget.viewModel.editorSyncVersion;
      _syncControllerText(widget.viewModel.yamlSource);
    }
    final jump = widget.viewModel.pendingJump;
    if (jump != null && jump.sequence != _handledJumpSeq) {
      _handledJumpSeq = jump.sequence;
      _performJump(jump);
    }
  }

  void _syncControllerText(String nextText) {
    _suppressCaretReport = true;
    _controller.value = TextEditingValue(text: nextText);
    _suppressCaretReport = false;
  }

  void _performJump(EditorJumpRequest jump) {
    final text = _controller.text;
    final safeOffset = jump.startOffset.clamp(0, text.length);
    _suppressCaretReport = true;
    _controller.selection = TextSelection.collapsed(offset: safeOffset);
    _suppressCaretReport = false;
    _focusNode.requestFocus();

    setState(() {
      _jumpStartLine = jump.startLine;
      _jumpEndLine = jump.endLine;
    });
    _jumpFadeController.forward(from: 0.0);

    if (_verticalScroll.hasClients) {
      final viewportH = _verticalScroll.position.viewportDimension;
      final targetY = (_kTopPad + jump.keyLine * kEditorLineHeight - viewportH / 3)
          .clamp(0.0, _verticalScroll.position.maxScrollExtent);
      unawaited(
        _verticalScroll.animateTo(
          targetY,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        ),
      );
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.tab) {
      final isShift = HardwareKeyboard.instance.isShiftPressed;
      _applyIndent(outdent: isShift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _applySmartEnter();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _applyIndent({required bool outdent}) {
    final value = _controller.value;
    final sel = value.selection;
    if (!sel.isValid) return;
    final text = value.text;

    if (!outdent && sel.isCollapsed) {
      final next = text.replaceRange(sel.start, sel.end, '  ');
      _commitEdit(next, TextSelection.collapsed(offset: sel.start + 2));
      return;
    }

    final lineStart = _lineStartOffset(text, sel.start);
    final lineEnd = _lineEndOffset(text, sel.end);
    final block = text.substring(lineStart, lineEnd);
    final lines = block.split('\n');
    final updated = <String>[];
    var delta = 0;

    for (final line in lines) {
      if (outdent) {
        if (line.startsWith('  ')) {
          updated.add(line.substring(2));
          delta -= 2;
        } else if (line.startsWith(' ')) {
          updated.add(line.substring(1));
          delta -= 1;
        } else {
          updated.add(line);
        }
      } else {
        updated.add('  $line');
        delta += 2;
      }
    }

    final replaced = updated.join('\n');
    final nextText = text.replaceRange(lineStart, lineEnd, replaced);
    final nextOffset = (sel.end + delta).clamp(lineStart, nextText.length);
    _commitEdit(nextText, TextSelection.collapsed(offset: nextOffset));
  }

  void _applySmartEnter() {
    final value = _controller.value;
    final sel = value.selection;
    if (!sel.isValid) return;
    final text = value.text;
    final lineStart = _lineStartOffset(text, sel.start);
    final beforeCaret = text.substring(lineStart, sel.start);
    final indent = _leadingSpaces(beforeCaret);
    final extra = beforeCaret.trimRight().endsWith(':') ? '  ' : '';
    final insert = '\n$indent$extra';
    final next = text.replaceRange(sel.start, sel.end, insert);
    _commitEdit(next, TextSelection.collapsed(offset: sel.start + insert.length));
  }

  void _commitEdit(String nextText, TextSelection nextSelection) {
    _controller.value = TextEditingValue(
      text: nextText,
      selection: nextSelection,
    );
    widget.viewModel.updateYaml(nextText);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF1B1D21),
        border: Border(right: BorderSide(color: Color(0xFF2D3139))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _EditorTopStrip(viewModel: widget.viewModel),
          Expanded(
            child: ListenableBuilder(
              listenable: Listenable.merge([widget.viewModel, _controller]),
              builder: (context, _) => _buildEditorBody(),
            ),
          ),
          ListenableBuilder(
            listenable: widget.viewModel,
            builder: (context, _) => _DiagnosticsDrawer(
              viewModel: widget.viewModel,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEditorBody() {
    final text = _controller.text;
    final lines = text.split('\n');
    final lineCount = math.max(1, lines.length);
    var maxChars = 40;
    for (final line in lines) {
      if (line.length > maxChars) maxChars = line.length;
    }
    final activeLine = _controller.selection.isValid
        ? _lineIndexAtOffset(
            text,
            _controller.selection.baseOffset.clamp(0, text.length),
          )
        : 0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final codeViewportW = math.max(120.0, constraints.maxWidth - _kGutterWidth);
        final contentW = math.max(
          codeViewportW,
          _kLeftTextPad + maxChars * _charWidth + 80.0,
        );
        final contentH = math.max(
          constraints.maxHeight,
          _kTopPad + lineCount * kEditorLineHeight + 120.0,
        );

        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: _kGutterWidth,
              child: ClipRect(
                child: AnimatedBuilder(
                  animation: _verticalScroll,
                  builder: (context, _) => CustomPaint(
                    painter: _LineGutterPainter(
                      lineCount: lineCount,
                      activeLine: activeLine,
                      scrollOffset: _verticalScroll.hasClients
                          ? _verticalScroll.offset
                          : 0.0,
                      diagnostics: widget.viewModel.diagnostics,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                controller: _verticalScroll,
                child: SingleChildScrollView(
                  controller: _horizontalScroll,
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: contentW,
                    height: contentH,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: AnimatedBuilder(
                            animation: _jumpFadeController,
                            builder: (context, _) => CustomPaint(
                              painter: _EditorUnderlayPainter(
                                activeLine: activeLine,
                                charWidth: _charWidth,
                                diagnostics: widget.viewModel.diagnostics,
                                lines: lines,
                                jumpStartLine: _jumpStartLine,
                                jumpEndLine: _jumpEndLine,
                                jumpProgress: _jumpFadeController.isAnimating ||
                                        _jumpFadeController.value > 0
                                    ? Curves.easeOut.transform(
                                        _jumpFadeController.value,
                                      )
                                    : 1.0,
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(
                            left: _kLeftTextPad,
                            top: _kTopPad,
                            right: 24,
                            bottom: 24,
                          ),
                          child: TextField(
                            key: const Key('hsm_yaml_editor_field'),
                            controller: _controller,
                            focusNode: _focusNode,
                            maxLines: null,
                            keyboardType: TextInputType.multiline,
                            autocorrect: false,
                            enableSuggestions: false,
                            cursorColor: const Color(0xFF56D4C0),
                            style: _kEditorTextStyle,
                            strutStyle: _kEditorStrut,
                            onChanged: widget.viewModel.updateYaml,
                            decoration: const InputDecoration.collapsed(
                              hintText: 'machine: MyStateMachine',
                              hintStyle: TextStyle(color: Color(0xFF5B6370)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  double _measureMonoCharWidth() {
    final tp = TextPainter(
      text: const TextSpan(text: '0000000000', style: _kEditorTextStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    return tp.width / 10.0;
  }

  int _lineIndexAtOffset(String text, int offset) {
    var line = 0;
    final limit = offset.clamp(0, text.length);
    for (var i = 0; i < limit; i++) {
      if (text.codeUnitAt(i) == 0x0A) line++;
    }
    return line;
  }

  int _lineStartOffset(String text, int offset) {
    final idx = offset.clamp(0, text.length);
    final prevNl = idx == 0 ? -1 : text.lastIndexOf('\n', idx - 1);
    return prevNl + 1;
  }

  int _lineEndOffset(String text, int offset) {
    final idx = offset.clamp(0, text.length);
    final nextNl = text.indexOf('\n', idx);
    return nextNl < 0 ? text.length : nextNl;
  }

  String _leadingSpaces(String line) {
    var count = 0;
    while (count < line.length && line.codeUnitAt(count) == 0x20) {
      count++;
    }
    return line.substring(0, count);
  }
}

final class _SyntaxTextController extends TextEditingController {
  Highlighter? _highlighter;

  _SyntaxTextController({super.text, Highlighter? highlighter})
    : _highlighter = highlighter;

  Highlighter? get highlighter => _highlighter;

  set highlighter(Highlighter? next) {
    if (identical(_highlighter, next)) return;
    _highlighter = next;
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final active = _highlighter;
    if (active == null || text.isEmpty) {
      return TextSpan(text: text, style: style);
    }
    try {
      final highlighted = active.highlight(text);
      return TextSpan(style: style, children: [highlighted]);
    } on Object {
      return TextSpan(text: text, style: style);
    }
  }
}

final class _EditorTopStrip extends StatelessWidget {
  final StudioViewModel viewModel;

  const _EditorTopStrip({required this.viewModel});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        color: Color(0xFF17191D),
        border: Border(bottom: BorderSide(color: Color(0xFF2B2F37))),
      ),
      child: ListenableBuilder(
        listenable: viewModel,
        builder: (context, _) {
          final activeKey = viewModel.caretSourceKey;
          return Row(
            children: [
              const Text(
                'YAML SOURCE',
                style: TextStyle(
                  fontSize: 10.5,
                  letterSpacing: 0.9,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF8C96A6),
                ),
              ),
              const SizedBox(width: 10),
              if (activeKey != null)
                Expanded(
                  child: Text(
                    activeKey,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'HsmMono',
                      fontSize: 10.5,
                      color: Color(0xFF56D4C0),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

final class _LineGutterPainter extends CustomPainter {
  final int lineCount;
  final int activeLine;
  final double scrollOffset;
  final List<StudioDiagnostic> diagnostics;

  const _LineGutterPainter({
    required this.lineCount,
    required this.activeLine,
    required this.scrollOffset,
    required this.diagnostics,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF17191D),
    );
    canvas.drawLine(
      Offset(size.width - 0.5, 0),
      Offset(size.width - 0.5, size.height),
      Paint()
        ..color = const Color(0xFF2A2E36)
        ..strokeWidth = 1,
    );

    final severityByLine = _buildSeverityByLine();
    final first = math.max(0, ((scrollOffset - _kTopPad) / kEditorLineHeight).floor());
    final last = math.min(
      lineCount - 1,
      ((scrollOffset + size.height) / kEditorLineHeight).ceil() + 1,
    );

    for (var i = first; i <= last; i++) {
      _paintGutterLine(canvas, size, i, severityByLine[i]);
    }
  }

  Map<int, int> _buildSeverityByLine() {
    final map = <int, int>{};
    for (final d in diagnostics) {
      final rank = d.severity == .error ? 2 : 1;
      final existing = map[d.line] ?? 0;
      if (rank > existing) map[d.line] = rank;
    }
    return map;
  }

  void _paintGutterLine(Canvas canvas, Size size, int i, int? severity) {
    final y = _kTopPad + i * kEditorLineHeight - scrollOffset;
    if (i == activeLine) {
      canvas.drawRect(
        Rect.fromLTWH(0, y, size.width - 1, kEditorLineHeight),
        Paint()..color = const Color(0xFF252A33),
      );
    }
    if (severity != null) {
      canvas.drawCircle(
        Offset(10, y + kEditorLineHeight / 2),
        3.3,
        Paint()
          ..color = severity == 2
              ? const Color(0xFFE06C75)
              : const Color(0xFFE5C07B),
      );
    }
    final tp = TextPainter(
      text: TextSpan(
        text: '${i + 1}',
        style: TextStyle(
          fontFamily: 'HsmMono',
          fontSize: 11.2,
          color: i == activeLine
              ? const Color(0xFFDCE2EC)
              : const Color(0xFF646E7D),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(size.width - tp.width - 8, y + (kEditorLineHeight - tp.height) / 2),
    );
  }

  @override
  bool shouldRepaint(covariant _LineGutterPainter oldDelegate) =>
      oldDelegate.lineCount != lineCount ||
      oldDelegate.activeLine != activeLine ||
      oldDelegate.scrollOffset != scrollOffset ||
      !identical(oldDelegate.diagnostics, diagnostics);
}

final class _EditorUnderlayPainter extends CustomPainter {
  final int activeLine;
  final double charWidth;
  final List<StudioDiagnostic> diagnostics;
  final List<String> lines;
  final int? jumpStartLine;
  final int? jumpEndLine;
  final double jumpProgress;

  const _EditorUnderlayPainter({
    required this.activeLine,
    required this.charWidth,
    required this.diagnostics,
    required this.lines,
    required this.jumpStartLine,
    required this.jumpEndLine,
    required this.jumpProgress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Subtle active caret line tint.
    final activeY = _kTopPad + activeLine * kEditorLineHeight;
    canvas.drawRect(
      Rect.fromLTWH(0, activeY, size.width, kEditorLineHeight),
      Paint()..color = const Color(0xFF232830),
    );

    // 2. Animated 900ms jump-to-line highlight-fade band.
    if (jumpStartLine != null && jumpEndLine != null && jumpProgress < 1.0) {
      final alpha = (1.0 - jumpProgress) * 0.28;
      final top = _kTopPad + jumpStartLine! * kEditorLineHeight;
      final height = (jumpEndLine! - jumpStartLine! + 1) * kEditorLineHeight;
      canvas.drawRect(
        Rect.fromLTWH(0, top, size.width, height),
        Paint()..color = const Color(0xFF56D4C0).withValues(alpha: alpha),
      );
    }

    // 3. Red (error) and amber (warning) squiggly underlines on exact tokens.
    for (final diag in diagnostics) {
      if (diag.line < 0 || diag.line >= lines.length) continue;
      final lineText = lines[diag.line];
      final tokenLen = math.max(
        1,
        diag.endOffset > diag.startOffset
            ? math.min(diag.endOffset - diag.startOffset, lineText.length - diag.column)
            : math.max(1, lineText.trim().length),
      );
      final x0 = _kLeftTextPad + diag.column * charWidth;
      final x1 = x0 + math.max(charWidth, tokenLen * charWidth);
      final y = _kTopPad + (diag.line + 1) * kEditorLineHeight - 2.0;
      _drawSquiggle(
        canvas,
        x0,
        x1,
        y,
        diag.severity == .error
            ? const Color(0xFFE06C75)
            : const Color(0xFFE5C07B),
      );
    }
  }

  void _drawSquiggle(
    Canvas canvas,
    double x0,
    double x1,
    double y,
    Color color,
  ) {
    final path = Path()..moveTo(x0, y);
    const step = 3.0;
    var x = x0;
    var up = true;
    while (x < x1) {
      final nextX = math.min(x1, x + step);
      path.lineTo(nextX, up ? y - 1.6 : y + 0.6);
      up = !up;
      x = nextX;
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25,
    );
  }

  @override
  bool shouldRepaint(covariant _EditorUnderlayPainter oldDelegate) =>
      oldDelegate.activeLine != activeLine ||
      oldDelegate.jumpProgress != jumpProgress ||
      oldDelegate.jumpStartLine != jumpStartLine ||
      oldDelegate.jumpEndLine != jumpEndLine ||
      !identical(oldDelegate.diagnostics, diagnostics);
}

final class _DiagnosticsDrawer extends StatelessWidget {
  final StudioViewModel viewModel;

  const _DiagnosticsDrawer({required this.viewModel});

  @override
  Widget build(BuildContext context) {
    final diags = viewModel.diagnostics;
    final errors = viewModel.errorCount;
    final warnings = viewModel.warningCount;
    final isClean = diags.isEmpty;
    final expanded = viewModel.diagnosticsExpanded && !isClean;
    final (bg, border, fg, icon) = _drawerPalette(isClean, errors);

    return Container(
      decoration: BoxDecoration(
        color: bg,
        border: Border(top: BorderSide(color: border)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _DiagnosticsHeaderRow(
            icon: icon,
            color: fg,
            label: _summaryText(isClean, errors, warnings),
            showChevron: !isClean,
            expanded: expanded,
            onTap: isClean ? null : viewModel.toggleDiagnosticsDrawer,
          ),
          if (expanded)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 165),
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 6),
                itemCount: diags.length,
                itemBuilder: (context, index) => _DiagnosticItemRow(
                  diagnostic: diags[index],
                  onTap: () => viewModel.jumpToDiagnostic(diags[index]),
                ),
              ),
            ),
        ],
      ),
    );
  }

  (Color, Color, Color, IconData) _drawerPalette(bool isClean, int errors) {
    if (isClean) {
      return (
        const Color(0xFF19221D),
        const Color(0xFF2A4232),
        const Color(0xFF98C379),
        Icons.check_circle_outline,
      );
    }
    if (errors > 0) {
      return (
        const Color(0xFF271B1E),
        const Color(0xFF6B2F34),
        const Color(0xFFE88A92),
        Icons.error_outline,
      );
    }
    return (
      const Color(0xFF262119),
      const Color(0xFF6B572F),
      const Color(0xFFE5C07B),
      Icons.warning_amber_rounded,
    );
  }

  String _summaryText(bool isClean, int errors, int warnings) {
    if (isClean) return 'HSM 4.0 Valid (0 errors, 0 warnings)';
    final ePlural = errors == 1 ? '' : 's';
    final wPlural = warnings == 1 ? '' : 's';
    final stale = viewModel.showingStaleScene
        ? ' · showing last valid diagram'
        : '';
    return '$errors error$ePlural · $warnings warning$wPlural$stale';
  }
}

final class _DiagnosticsHeaderRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final bool showChevron;
  final bool expanded;
  final VoidCallback? onTap;

  const _DiagnosticsHeaderRow({
    required this.icon,
    required this.color,
    required this.label,
    required this.showChevron,
    required this.expanded,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: const Key('hsm_diagnostics_toggle'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'HsmMono',
                  fontSize: 11.2,
                  color: color,
                ),
              ),
            ),
            if (showChevron)
              Icon(
                expanded ? Icons.expand_more : Icons.expand_less,
                size: 16,
                color: const Color(0xFF9AA4B2),
              ),
          ],
        ),
      ),
    );
  }
}

final class _DiagnosticItemRow extends StatelessWidget {
  final StudioDiagnostic diagnostic;
  final VoidCallback onTap;

  const _DiagnosticItemRow({required this.diagnostic, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final isErr = diagnostic.severity == .error;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'L${diagnostic.line + 1}:${diagnostic.column + 1}',
              style: const TextStyle(
                fontFamily: 'HsmMono',
                fontSize: 10.8,
                color: Color(0xFF8B95A6),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                diagnostic.message,
                style: TextStyle(
                  fontFamily: 'HsmMono',
                  fontSize: 11,
                  color: isErr
                      ? const Color(0xFFE06C75)
                      : const Color(0xFFE5C07B),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
