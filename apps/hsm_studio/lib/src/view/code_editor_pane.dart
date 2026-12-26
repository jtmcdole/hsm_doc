import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:hsm_blueprint_export/hsm_blueprint_export.dart';
import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:material_ui/material_ui.dart';

import '../viewmodel/studio_view_model.dart';
import 'completion_engine.dart';
import 'hsm_yaml_highlighter.dart';

/// Fixed monospace line height (`20.0px`) mapping line index `i` 1:1 to `i * 20`.
const double kEditorLineHeight = 20.0;

/// Fixed monospace font size (`13.0px`) shared across editor text and gutter.
const double kEditorFontSize = 13.0;

const double _kTopPad = 10.0;
const double _kLeftTextPad = 12.0;
const double _kGutterWidth = 52.0;
const double _kPopupWidth = 272.0;
const double _kPopupRowHeight = 26.0;
const double _kCompactPopupRowHeight = 36.0;
const int _kMaxUndoDepth = 60;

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

/// Lean custom `.hsm.yaml` code editor with semantic HSM DSL + flow-map
/// highlighting, scoped `OverlayPortal` auto-complete, synchronized gutter,
/// diagnostic squiggles, Tab/Shift+Tab/Enter ergonomics, animated jump fade,
/// and collapsible diagnostics drawer.
final class CodeEditorPane extends StatefulWidget {
  /// Studio ViewModel driving source text, caret tracking, and diagnostics.
  final StudioViewModel viewModel;

  /// Whether the editor is rendered inside a compact/mobile viewport (enables
  /// touch-sized autocomplete rows and the compact mobile coding symbol strip).
  final bool isCompact;

  /// Whether to render the top `YAML SOURCE` strip (hidden when a parent
  /// mobile drawer already supplies its own header).
  final bool showTopStrip;

  /// Creates a [CodeEditorPane].
  const CodeEditorPane({
    super.key,
    required this.viewModel,
    this.isCompact = false,
    this.showTopStrip = true,
  });

  @override
  State<CodeEditorPane> createState() => _CodeEditorPaneState();
}

final class _CodeEditorPaneState extends State<CodeEditorPane>
    with SingleTickerProviderStateMixin {
  static const _completionEngine = CompletionEngine();

  late final _HsmSyntaxTextController _controller;
  late final FocusNode _focusNode;
  late final ScrollController _verticalScroll;
  late final ScrollController _horizontalScroll;
  late final ScrollController _popupScroll;
  late final AnimationController _jumpFadeController;
  final OverlayPortalController _completionOverlay = OverlayPortalController();
  final LayerLink _editorLayerLink = LayerLink();

  late int _syncedVersion;
  int _handledJumpSeq = 0;
  int? _jumpStartLine;
  int? _jumpEndLine;
  double _charWidth = 7.8;
  bool _suppressCaretReport = false;
  Size _editorAreaSize = Size.zero;
  String _lastControllerText = '';
  TextEditingValue _lastSnapshot = TextEditingValue.empty;
  final List<TextEditingValue> _undoStack = [];
  bool _applyingUndo = false;

  HsmDocument? _cachedCatalogDoc;
  CompletionCatalog _catalog = CompletionCatalog.empty;
  CompletionResult _completion = CompletionResult.empty;
  int _selectedCompletion = 0;

  @override
  void initState() {
    super.initState();
    _syncedVersion = widget.viewModel.editorSyncVersion;
    _controller = _HsmSyntaxTextController(text: widget.viewModel.yamlSource);
    _lastControllerText = widget.viewModel.yamlSource;
    _lastSnapshot = _controller.value;
    _focusNode = FocusNode(onKeyEvent: _handleKeyEvent)
      ..addListener(_onFocusChanged);
    _verticalScroll = ScrollController();
    _horizontalScroll = ScrollController();
    _popupScroll = ScrollController();
    _jumpFadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _charWidth = _measureMonoCharWidth();
    _refreshCatalog();
    _controller.addListener(_onControllerChanged);
    widget.viewModel.addListener(_onViewModelChanged);
  }

  @override
  void didUpdateWidget(covariant CodeEditorPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.viewModel, widget.viewModel)) {
      oldWidget.viewModel.removeListener(_onViewModelChanged);
      widget.viewModel.addListener(_onViewModelChanged);
      _syncedVersion = widget.viewModel.editorSyncVersion;
      _refreshCatalog();
      _closeCompletions();
      _syncControllerText(widget.viewModel.yamlSource);
    }
  }

  @override
  void dispose() {
    widget.viewModel.removeListener(_onViewModelChanged);
    _controller.removeListener(_onControllerChanged);
    _focusNode.removeListener(_onFocusChanged);
    _controller.dispose();
    _focusNode.dispose();
    _verticalScroll.dispose();
    _horizontalScroll.dispose();
    _popupScroll.dispose();
    _jumpFadeController.dispose();
    super.dispose();
  }

  void _refreshCatalog() {
    final doc = widget.viewModel.lastValidDocument;
    if (identical(doc, _cachedCatalogDoc)) return;
    _cachedCatalogDoc = doc;
    _catalog = CompletionCatalog.fromDocument(doc);
  }

  void _onFocusChanged() {
    if (!_focusNode.hasFocus) {
      _closeCompletions();
    }
    if (widget.isCompact && mounted) {
      setState(() {});
    }
  }

  void _onControllerChanged() {
    if (_suppressCaretReport) return;
    final text = _controller.text;
    final textUnchanged = text == _lastControllerText;
    _lastControllerText = text;
    final sel = _controller.selection;
    if (!sel.isValid) return;
    final offset = sel.baseOffset.clamp(0, text.length);
    final line = _lineIndexAtOffset(text, offset);
    widget.viewModel.updateCaretOffset(offset, line: line);
    if (textUnchanged && _completionOverlay.isShowing) {
      final outsideRange =
          !sel.isCollapsed ||
          offset < _completion.replaceStart ||
          offset > _completion.replaceEnd;
      if (outsideRange) _closeCompletions();
    }
  }

  void _onViewModelChanged() {
    _refreshCatalog();
    if (widget.viewModel.editorSyncVersion != _syncedVersion) {
      _syncedVersion = widget.viewModel.editorSyncVersion;
      _closeCompletions();
      _syncControllerText(widget.viewModel.yamlSource);
    }
    final jump = widget.viewModel.pendingJump;
    if (jump != null && jump.sequence != _handledJumpSeq) {
      _handledJumpSeq = jump.sequence;
      _closeCompletions();
      _performJump(jump);
    }
  }

  void _syncControllerText(String nextText) {
    _suppressCaretReport = true;
    _lastControllerText = nextText;
    _undoStack.clear();
    _controller.value = TextEditingValue(text: nextText);
    _lastSnapshot = _controller.value;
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
      _scrollToJumpLine(jump.keyLine);
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _verticalScroll.hasClients) {
          _scrollToJumpLine(jump.keyLine);
        }
      });
    }
  }

  void _scrollToJumpLine(int keyLine) {
    final viewportH = _verticalScroll.position.viewportDimension;
    final targetY = (_kTopPad + keyLine * kEditorLineHeight - viewportH / 3)
        .clamp(0.0, _verticalScroll.position.maxScrollExtent);
    unawaited(
      _verticalScroll.animateTo(
        targetY,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _recordUndoSnapshot(TextEditingValue previous) {
    if (_applyingUndo) return;
    if (_undoStack.isNotEmpty && _undoStack.last.text == previous.text) return;
    _undoStack.add(previous);
    if (_undoStack.length > _kMaxUndoDepth) {
      _undoStack.removeAt(0);
    }
  }

  void _undoEdit() {
    if (_undoStack.isEmpty) return;
    final prev = _undoStack.removeLast();
    _applyingUndo = true;
    _closeCompletions();
    _controller.value = prev;
    _lastSnapshot = prev;
    _lastControllerText = prev.text;
    widget.viewModel.updateYaml(prev.text);
    _refreshCatalog();
    _applyingUndo = false;
    _focusNode.requestFocus();
  }

  void _insertSymbolSnippet(String snippet, {int caretBackOffset = 0}) {
    final value = _controller.value;
    final sel = value.selection;
    final start = sel.isValid
        ? sel.start.clamp(0, value.text.length)
        : value.text.length;
    final end = sel.isValid ? sel.end.clamp(start, value.text.length) : start;
    final nextText = value.text.replaceRange(start, end, snippet);
    final nextOffset = (start + snippet.length - caretBackOffset).clamp(
      0,
      nextText.length,
    );
    _commitEdit(nextText, TextSelection.collapsed(offset: nextOffset));
    _focusNode.requestFocus();
    _refreshCompletions(explicit: false);
  }

  void _onTextEdited(String text) {
    if (_lastSnapshot.text != text) {
      _recordUndoSnapshot(_lastSnapshot);
      _lastSnapshot = _controller.value;
    }
    widget.viewModel.updateYaml(text);
    _refreshCatalog();
    _refreshCompletions(explicit: false);
  }

  void _refreshCompletions({required bool explicit}) {
    final sel = _controller.selection;
    if (!sel.isValid || !sel.isCollapsed) {
      _closeCompletions();
      return;
    }
    final result = _completionEngine.complete(
      text: _controller.text,
      caretOffset: sel.baseOffset,
      catalog: _catalog,
    );
    final redundantExact =
        !explicit &&
        result.items.length == 1 &&
        result.items.single.label == result.prefix;
    if (!result.isNotEmpty || redundantExact) {
      _closeCompletions();
      return;
    }
    setState(() {
      _completion = result;
      _selectedCompletion = 0;
    });
    if (!_completionOverlay.isShowing) {
      _completionOverlay.show();
    }
  }

  void _closeCompletions() {
    if (_completionOverlay.isShowing) {
      _completionOverlay.hide();
    }
    if (_completion.isNotEmpty) {
      setState(() {
        _completion = CompletionResult.empty;
        _selectedCompletion = 0;
      });
    }
  }

  void _commitCompletion(int index) {
    if (index < 0 || index >= _completion.items.length) return;
    final item = _completion.items[index];
    final text = _controller.text;
    final start = _completion.replaceStart.clamp(0, text.length);
    final end = _completion.replaceEnd.clamp(start, text.length);
    final nextText = text.replaceRange(start, end, item.insertText);
    final nextOffset = start + item.insertText.length;

    _closeCompletions();
    _commitEdit(nextText, TextSelection.collapsed(offset: nextOffset));
    _focusNode.requestFocus();
    if (item.kind == .propertyKey) {
      _refreshCompletions(explicit: true);
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (HardwareKeyboard.instance.isControlPressed &&
        key == LogicalKeyboardKey.space) {
      _refreshCompletions(explicit: true);
      return KeyEventResult.handled;
    }
    if (_completionOverlay.isShowing && _completion.isNotEmpty) {
      final handled = _handleCompletionKey(key);
      if (handled != null) return handled;
    }
    if (key == LogicalKeyboardKey.tab) {
      _applyIndent(outdent: HardwareKeyboard.instance.isShiftPressed);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _applySmartEnter();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult? _handleCompletionKey(LogicalKeyboardKey key) {
    final count = _completion.items.length;
    if (key == LogicalKeyboardKey.arrowDown) {
      final next = (_selectedCompletion + 1) % count;
      setState(() => _selectedCompletion = next);
      _scrollPopupTo(next);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      final next = (_selectedCompletion - 1 + count) % count;
      setState(() => _selectedCompletion = next);
      _scrollPopupTo(next);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      _commitCompletion(_selectedCompletion);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      _closeCompletions();
      return KeyEventResult.handled;
    }
    return null;
  }

  void _scrollPopupTo(int index) {
    if (!_popupScroll.hasClients) return;
    final rowH = widget.isCompact ? _kCompactPopupRowHeight : _kPopupRowHeight;
    final itemTop = index * rowH;
    final itemBottom = itemTop + rowH;
    final viewport = _popupScroll.position.viewportDimension;
    final cur = _popupScroll.offset;
    if (itemTop < cur) {
      _popupScroll.jumpTo(itemTop);
    } else if (itemBottom > cur + viewport) {
      _popupScroll.jumpTo(
        (itemBottom - viewport).clamp(
          0.0,
          _popupScroll.position.maxScrollExtent,
        ),
      );
    }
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
    final lines = text.substring(lineStart, lineEnd).split('\n');
    final (updated, delta) = _indentLines(lines, outdent: outdent);

    final nextText = text.replaceRange(lineStart, lineEnd, updated.join('\n'));
    final nextOffset = (sel.end + delta).clamp(lineStart, nextText.length);
    _commitEdit(nextText, TextSelection.collapsed(offset: nextOffset));
  }

  (List<String>, int) _indentLines(
    List<String> lines, {
    required bool outdent,
  }) {
    final updated = <String>[];
    var delta = 0;
    for (final line in lines) {
      if (!outdent) {
        updated.add('  $line');
        delta += 2;
      } else if (line.startsWith('  ')) {
        updated.add(line.substring(2));
        delta -= 2;
      } else if (line.startsWith(' ')) {
        updated.add(line.substring(1));
        delta -= 1;
      } else {
        updated.add(line);
      }
    }
    return (updated, delta);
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
    _commitEdit(
      next,
      TextSelection.collapsed(offset: sel.start + insert.length),
    );
  }

  void _commitEdit(String nextText, TextSelection nextSelection) {
    if (_controller.text != nextText) {
      _recordUndoSnapshot(_controller.value);
    }
    _controller.value = TextEditingValue(
      text: nextText,
      selection: nextSelection,
    );
    _lastSnapshot = _controller.value;
    widget.viewModel.updateYaml(nextText);
    _refreshCatalog();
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
          if (widget.showTopStrip) _EditorTopStrip(viewModel: widget.viewModel),
          Expanded(
            child: OverlayPortal(
              controller: _completionOverlay,
              overlayChildBuilder: _buildCompletionOverlay,
              child: CompositedTransformTarget(
                link: _editorLayerLink,
                child: ListenableBuilder(
                  listenable: Listenable.merge([widget.viewModel, _controller]),
                  builder: (context, _) => _buildEditorBody(),
                ),
              ),
            ),
          ),
          if (widget.isCompact && _focusNode.hasFocus)
            _MobileCodingStrip(
              canUndo: _undoStack.isNotEmpty,
              onIndent: () => _applyIndent(outdent: false),
              onOutdent: () => _applyIndent(outdent: true),
              onColon: () => _insertSymbolSnippet(': '),
              onBraces: () => _insertSymbolSnippet('{  }', caretBackOffset: 2),
              onBrackets: () => _insertSymbolSnippet('[]', caretBackOffset: 1),
              onDash: () => _insertSymbolSnippet('- '),
              onUndo: _undoEdit,
              onDismissKeyboard: _focusNode.unfocus,
            ),
          ListenableBuilder(
            listenable: widget.viewModel,
            builder: (context, _) =>
                _DiagnosticsDrawer(viewModel: widget.viewModel),
          ),
        ],
      ),
    );
  }

  Widget _buildCompletionOverlay(BuildContext context) {
    if (!_completion.isNotEmpty) return const SizedBox.shrink();
    final rowH = widget.isCompact ? _kCompactPopupRowHeight : _kPopupRowHeight;
    return AnimatedBuilder(
      animation: Listenable.merge([_verticalScroll, _horizontalScroll]),
      builder: (context, _) {
        final (popupX, popupY, popupW, popupH) = _computePopupGeometry(rowH);
        return Positioned(
          left: 0,
          top: 0,
          child: CompositedTransformFollower(
            link: _editorLayerLink,
            offset: Offset(popupX, popupY),
            showWhenUnlinked: false,
            child: TextFieldTapRegion(
              child: _CompletionPopupMenu(
                items: _completion.items,
                selectedIndex: _selectedCompletion,
                width: popupW,
                rowHeight: rowH,
                maxHeight: popupH,
                scrollController: _popupScroll,
                onSelect: _commitCompletion,
              ),
            ),
          ),
        );
      },
    );
  }

  (double x, double y, double width, double height) _computePopupGeometry(
    double rowHeight,
  ) {
    final text = _controller.text;
    final sel = _controller.selection;
    final offset = sel.isValid ? sel.baseOffset.clamp(0, text.length) : 0;
    final line = _lineIndexAtOffset(text, offset);
    final col = offset - _lineStartOffset(text, offset);

    final vScroll = _verticalScroll.hasClients ? _verticalScroll.offset : 0.0;
    final hScroll = _horizontalScroll.hasClients
        ? _horizontalScroll.offset
        : 0.0;
    final caretX = _kGutterWidth + _kLeftTextPad + col * _charWidth - hScroll;
    final caretY = _kTopPad + line * kEditorLineHeight - vScroll;

    final areaW = _editorAreaSize.width > 0 ? _editorAreaSize.width : 420.0;
    final areaH = _editorAreaSize.height > 0 ? _editorAreaSize.height : 500.0;
    final margin = widget.isCompact ? 8.0 : 4.0;
    final popupW = math.max(160.0, math.min(_kPopupWidth, areaW - margin * 2));

    final maxVisible = widget.isCompact ? 5 : 7;
    final visibleRows = math.min(maxVisible, _completion.items.length);
    final popupH = visibleRows * rowHeight + 8.0;

    final maxX = math.max(margin, areaW - popupW - margin);
    final x = math.min(maxX, math.max(margin, caretX));
    final belowY = caretY + kEditorLineHeight + 2.0;
    final spaceBelow = areaH - belowY;
    final prefersFlip =
        belowY + popupH > areaH - 6.0 ||
        (widget.isCompact && spaceBelow < 160.0);
    final flipsAbove = prefersFlip && caretY > popupH + 8.0;
    final maxY = math.max(4.0, areaH - popupH - 4.0);
    final y = flipsAbove
        ? math.max(4.0, caretY - popupH - 2.0)
        : math.min(maxY, math.max(4.0, belowY));
    return (x, y, popupW, popupH);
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
        _editorAreaSize = constraints.biggest;
        final codeViewportW = math.max(
          120.0,
          constraints.maxWidth - _kGutterWidth,
        );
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
                                jumpProgress:
                                    _jumpFadeController.isAnimating ||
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
                            onChanged: _onTextEdited,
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

final class _HsmSyntaxTextController extends TextEditingController {
  static const _highlighter = HsmYamlHighlighter();

  _HsmSyntaxTextController({super.text});

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) => _highlighter.highlight(text, baseStyle: style);
}

final class _CompletionPopupMenu extends StatelessWidget {
  final List<CompletionItem> items;
  final int selectedIndex;
  final double width;
  final double rowHeight;
  final double maxHeight;
  final ScrollController scrollController;
  final ValueChanged<int> onSelect;

  const _CompletionPopupMenu({
    required this.items,
    required this.selectedIndex,
    required this.width,
    required this.rowHeight,
    required this.maxHeight,
    required this.scrollController,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        key: const Key('hsm_autocomplete_popup'),
        width: width,
        constraints: BoxConstraints(maxHeight: maxHeight),
        padding: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xFF1F232A),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: const Color(0xFF3A4250)),
          boxShadow: const [
            BoxShadow(
              color: Color(0x99000000),
              blurRadius: 14,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: ListView.builder(
          controller: scrollController,
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          itemCount: items.length,
          itemBuilder: (context, index) => _CompletionPopupRow(
            item: items[index],
            selected: index == selectedIndex,
            rowHeight: rowHeight,
            onTap: () => onSelect(index),
          ),
        ),
      ),
    );
  }
}

final class _CompletionPopupRow extends StatelessWidget {
  final CompletionItem item;
  final bool selected;
  final double rowHeight;
  final VoidCallback onTap;

  const _CompletionPopupRow({
    required this.item,
    required this.selected,
    required this.rowHeight,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final badgeColor = _badgeColor(item.kind);
    return InkWell(
      onTap: onTap,
      child: Container(
        height: rowHeight,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFF2B3C4E) : null,
          border: selected
              ? const Border(
                  left: BorderSide(color: Color(0xFF56D4C0), width: 2.5),
                )
              : const Border(
                  left: BorderSide(color: Colors.transparent, width: 2.5),
                ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                item.label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'HsmMono',
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                  color: selected
                      ? const Color(0xFFF4F7FA)
                      : const Color(0xFFD6DCE6),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
              decoration: BoxDecoration(
                color: badgeColor.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: badgeColor.withValues(alpha: 0.45),
                  width: 0.8,
                ),
              ),
              child: Text(
                item.badge,
                style: TextStyle(
                  fontFamily: 'HsmMono',
                  fontSize: 9.8,
                  color: badgeColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color _badgeColor(CompletionKind kind) => switch (kind) {
    .state => HsmSyntaxPalette.guardValue,
    .port => HsmSyntaxPalette.portValue,
    .guard => HsmSyntaxPalette.guardValue,
    .action => HsmSyntaxPalette.actionValue,
    .event => HsmSyntaxPalette.structuralKey,
    .enumLiteral => HsmSyntaxPalette.enumValue,
    .propertyKey => HsmSyntaxPalette.propertyKey,
  };
}

final class _MobileCodingStrip extends StatelessWidget {
  final bool canUndo;
  final VoidCallback onIndent;
  final VoidCallback onOutdent;
  final VoidCallback onColon;
  final VoidCallback onBraces;
  final VoidCallback onBrackets;
  final VoidCallback onDash;
  final VoidCallback onUndo;
  final VoidCallback onDismissKeyboard;

  const _MobileCodingStrip({
    required this.canUndo,
    required this.onIndent,
    required this.onOutdent,
    required this.onColon,
    required this.onBraces,
    required this.onBrackets,
    required this.onDash,
    required this.onUndo,
    required this.onDismissKeyboard,
  });

  @override
  Widget build(BuildContext context) {
    return TextFieldTapRegion(
      child: Container(
        key: const Key('hsm_mobile_coding_strip'),
        height: 36,
        decoration: const BoxDecoration(
          color: Color(0xFF17191E),
          border: Border(top: BorderSide(color: Color(0xFF2D3139))),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            children: [
              _chip('Tab', onIndent),
              _chip('⇧Tab', onOutdent),
              _chip(': ', onColon),
              _chip('{ }', onBraces),
              _chip('[ ]', onBrackets),
              _chip('- ', onDash),
              _chip('Undo', canUndo ? onUndo : null),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: InkWell(
                  key: const Key('hsm_mobile_dismiss_kb'),
                  onTap: onDismissKeyboard,
                  borderRadius: BorderRadius.circular(5),
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 9),
                    decoration: BoxDecoration(
                      color: const Color(0xFF252932),
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(color: const Color(0xFF343A46)),
                    ),
                    child: const Icon(
                      Icons.keyboard_hide_outlined,
                      size: 16,
                      color: Color(0xFFBAC4D4),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(String label, VoidCallback? onTap) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 3),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(5),
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 9),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFF252932),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: const Color(0xFF343A46)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: 'HsmMono',
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: onTap == null
                ? const Color(0xFF565E6D)
                : const Color(0xFFE4EAF4),
          ),
        ),
      ),
    ),
  );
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
    final first = math.max(
      0,
      ((scrollOffset - _kTopPad) / kEditorLineHeight).floor(),
    );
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
      Offset(
        size.width - tp.width - 8,
        y + (kEditorLineHeight - tp.height) / 2,
      ),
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
    final activeY = _kTopPad + activeLine * kEditorLineHeight;
    canvas.drawRect(
      Rect.fromLTWH(0, activeY, size.width, kEditorLineHeight),
      Paint()..color = const Color(0xFF232830),
    );

    if (jumpStartLine != null && jumpEndLine != null && jumpProgress < 1.0) {
      final alpha = (1.0 - jumpProgress) * 0.28;
      final top = _kTopPad + jumpStartLine! * kEditorLineHeight;
      final height = (jumpEndLine! - jumpStartLine! + 1) * kEditorLineHeight;
      canvas.drawRect(
        Rect.fromLTWH(0, top, size.width, height),
        Paint()..color = const Color(0xFF56D4C0).withValues(alpha: alpha),
      );
    }

    for (final diag in diagnostics) {
      if (diag.line < 0 || diag.line >= lines.length) continue;
      final lineText = lines[diag.line];
      final tokenLen = math.max(
        1,
        diag.endOffset > diag.startOffset
            ? math.min(
                diag.endOffset - diag.startOffset,
                lineText.length - diag.column,
              )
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
