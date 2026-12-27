import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:hsm_blueprint_export/hsm_blueprint_export.dart';
import 'package:hsm_diagram/hsm_diagram.dart';

import '../data/dart_blueprint_importer.dart';
import '../data/export_service.dart';
import '../data/gzip_codec.dart';
import '../data/hsm_skill_source.dart';
import '../data/sample_repository.dart';
import '../data/studio_storage.dart';

/// Factory creating a [DartBlueprintImporter] lazily on first Dart import.
typedef DartImporterFactory = DartBlueprintImporter Function();

/// Rasterizes a [PositionedScene] into encoded PNG bytes.
typedef ScenePngRasterizer =
    Future<Uint8List> Function(PositionedScene scene, {required bool showGrid});

/// Writes plain text to the system clipboard.
typedef ClipboardWriter = Future<void> Function(String text);

/// Request instructing the YAML editor to jump to a span and animate a fade.
final class EditorJumpRequest {
  /// Monotonically increasing sequence number distinguishing repeated jumps.
  final int sequence;

  /// Zero-based key/header line to scroll near 1/3 from viewport top.
  final int keyLine;

  /// Zero-based inclusive first line of the animated highlight band.
  final int startLine;

  /// Zero-based inclusive last line of the animated highlight band.
  final int endLine;

  /// Character offset where the editor caret should be placed.
  final int startOffset;

  /// Exclusive end offset of the highlighted token or block.
  final int endOffset;

  /// Creates an [EditorJumpRequest].
  const EditorJumpRequest({
    required this.sequence,
    required this.keyLine,
    required this.startLine,
    required this.endLine,
    required this.startOffset,
    required this.endOffset,
  });
}

/// ViewModel coordinating YAML editing, HSM 4.0 live semantic & typo linting,
/// 1:1 editor-to-canvas spotlighting, persistence, and SVG/PNG/share exports.
final class StudioViewModel extends ChangeNotifier {
  final SampleRepository _samples;
  final FileExportService _exportService;
  final StudioStorage _storage;
  final StudioAnalyzer _analyzer;
  final SceneLayouter _layouter;
  final ClipboardWriter _clipboardWriter;
  final DartImporterFactory _dartImporterFactory;
  final Duration _draftSaveDebounce;

  DartBlueprintImporter? _dartImporter;

  late String _activePresetId;
  late String _yamlSource;
  int _editorSyncVersion = 0;

  HsmDocument? _document;
  PositionedScene? _scene;
  SourceSpanIndex _spanIndex = SourceSpanIndex.empty;
  List<StudioDiagnostic> _diagnostics = const [];
  bool _showingStaleScene = false;

  LayoutDirection? _userDirectionOverride;
  bool _viewportIsDesktop = true;
  LayoutDirection _viewportAutoDirection = .lr;
  bool _yamlHasExplicitDirection = false;
  final Set<String> _collapsedCardIds = {};

  String? _caretSourceKey;
  int _caretAutoPanSeq = 0;
  String? _hoveredSourceKey;
  String? _pinnedSourceKey;

  EditorJumpRequest? _pendingJump;
  int _jumpSeq = 0;

  bool _showEditor = true;
  bool _showGrid = true;
  bool _diagnosticsExpanded = false;
  bool _isCopyingPng = false;
  String? _statusMessage;
  List<String> _importWarnings = const [];
  List<String> _missingImportBuilders = const [];
  String? _lastImportedDartSource;
  String _dartImportDraft = '';
  Timer? _draftTimer;

  /// Creates a [StudioViewModel] initialized to the first preset in [samples].
  ///
  /// Call [bootstrap] after construction to asynchronously hydrate `#code=`
  /// share hashes or restore saved `localStorage` drafts.
  StudioViewModel({
    required this._samples,
    required this._exportService,
    StudioStorage? storage,
    this._analyzer = const StudioAnalyzer(),
    this._layouter = const SceneLayouter(),
    ClipboardWriter? clipboardWriter,
    this._dartImporter,
    DartImporterFactory? dartImporterFactory,
    this._draftSaveDebounce = const Duration(milliseconds: 300),
  }) : _storage = storage ?? createStudioStorage(),
       _clipboardWriter = clipboardWriter ?? _defaultClipboardWrite,
       _dartImporterFactory =
           dartImporterFactory ?? createDartBlueprintImporter {
    final initial = _samples.listPresets().first;
    _activePresetId = initial.id;
    _yamlSource = initial.yaml;
    _rebuildFromYaml();
  }

  static Future<void> _defaultClipboardWrite(String text) =>
      Clipboard.setData(ClipboardData(text: text));

  /// Available built-in golden presets.
  List<SamplePreset> get presets => _samples.listPresets();

  /// Currently selected preset identifier (or `custom` when restored/edited).
  String get activePresetId => _activePresetId;

  /// Current `.hsm.yaml` source text shown in the editor.
  String get yamlSource => _yamlSource;

  /// Incremented when [yamlSource] changes programmatically (preset switch or
  /// URL/draft boot) so the editor syncs without clobbering user typing.
  int get editorSyncVersion => _editorSyncVersion;

  /// Latest valid positioned scene, retained across error-level edits.
  PositionedScene? get scene => _scene;

  /// Latest valid parsed [HsmDocument], retained across incomplete edits to
  /// power context-aware auto-complete.
  HsmDocument? get lastValidDocument => _document;

  /// Current 1:1 YAML source span index.
  SourceSpanIndex get spanIndex => _spanIndex;

  /// All active syntax, schema, HSM 4.0, and symbol-typo diagnostics.
  List<StudioDiagnostic> get diagnostics => _diagnostics;

  /// Whether any diagnostic has [DiagnosticSeverity.error].
  bool get hasErrors {
    for (final d in _diagnostics) {
      if (d.severity == .error) return true;
    }
    return false;
  }

  /// Number of active error diagnostics.
  int get errorCount {
    var count = 0;
    for (final d in _diagnostics) {
      if (d.severity == .error) count++;
    }
    return count;
  }

  /// Number of active warning diagnostics.
  int get warningCount {
    var count = 0;
    for (final d in _diagnostics) {
      if (d.severity == .warning) count++;
    }
    return count;
  }

  /// Whether the canvas is displaying the last valid scene while errors exist.
  bool get showingStaleScene => _showingStaleScene;

  /// Explicit non-destructive direction override chosen via the toolbar
  /// (`null` when following automatic orientation / YAML defaults).
  LayoutDirection? get userDirectionOverride => _userDirectionOverride;

  /// Active layout direction (`lr` or `tb`), computed non-destructively:
  /// 1. [userDirectionOverride] if the user explicitly clicked `LR`/`TB`.
  /// 2. YAML's explicit `direction:` declaration on desktop (`width >= 768`).
  /// 3. Viewport aspect ratio (`height > width ? tb : lr`).
  LayoutDirection get effectiveDirection {
    if (_userDirectionOverride case final manual?) return manual;
    if (_viewportIsDesktop && _yamlHasExplicitDirection && _document != null) {
      return _document!.direction;
    }
    return _viewportAutoDirection;
  }

  /// State IDs interactively collapsed by the user.
  Set<String> get collapsedCardIds => Set.unmodifiable(_collapsedCardIds);

  /// Caret-tracked `sourceKey` from the YAML editor.
  String? get caretSourceKey => _caretSourceKey;

  /// Sequence counter incremented when editor caret moves to trigger auto-pan.
  int get caretAutoPanSeq => _caretAutoPanSeq;

  /// Canvas pointer-hovered `sourceKey` preview.
  String? get hoveredSourceKey => _hoveredSourceKey;

  /// Plain-click pinned `sourceKey` selection on the canvas.
  String? get pinnedSourceKey => _pinnedSourceKey;

  /// Effective 1:1 `sourceKey` currently spotlighted on the canvas.
  ///
  /// Pointer hover takes precedence as a live preview and reverts to pinned
  /// selection or editor caret on mouse exit.
  String? get activeSpotlightKey =>
      _hoveredSourceKey ?? _pinnedSourceKey ?? _caretSourceKey;

  /// Most recent Canvas -> Editor or Diagnostics -> Editor jump request.
  EditorJumpRequest? get pendingJump => _pendingJump;

  /// Whether the left YAML editor pane is visible.
  bool get showEditor => _showEditor;

  /// Whether the Blender dark background grid is rendered.
  bool get showGrid => _showGrid;

  /// Whether the bottom diagnostics drawer is expanded.
  bool get diagnosticsExpanded => _diagnosticsExpanded;

  /// Whether a full-diagram PNG copy to clipboard is currently encoding.
  bool get isCopyingPng => _isCopyingPng;

  /// Short transient feedback message shown in the status bar.
  String? get statusMessage => _statusMessage;

  /// Non-blocking warnings produced by the most recent Dart blueprint import
  /// (for example, placeholder states synthesized for missing helper methods).
  List<String> get importWarnings => _importWarnings;

  /// Missing builder helper names synthesized as placeholder states during the
  /// most recent Dart import.
  List<String> get missingImportBuilders => _missingImportBuilders;

  /// Dart source from the most recent successful Dart import, cleared when
  /// switching presets, loading an external YAML source, or clearing the buffer.
  String? get lastImportedDartSource => _lastImportedDartSource;

  /// Current Dart source buffer preserved across Import Dart dialog re-opens
  /// and cancellations without mutating the active canvas diagram.
  String get dartImportDraft => _dartImportDraft.isNotEmpty
      ? _dartImportDraft
      : (_lastImportedDartSource ?? '');

  /// Updates the saved Dart import draft without modifying the active diagram
  /// or YAML document.
  void updateDartImportDraft(String source) {
    _dartImportDraft = source;
  }

  /// Clears the persisted Dart import buffer and last-imported Dart source
  /// without affecting the active canvas diagram.
  void clearDartImportBuffer() {
    _dartImportDraft = '';
    _lastImportedDartSource = null;
  }

  /// Dismisses any active non-blocking Dart import warnings.
  void dismissImportWarnings() {
    if (_importWarnings.isEmpty) return;
    _importWarnings = const [];
    notifyListeners();
  }

  /// Hydrates initial content from `#code=` share hash -> `localStorage` draft
  /// -> default preset (`DeploymentWorkflow`).
  Future<void> bootstrap() async {
    final hash = _storage.readUrlHash();
    if (hash != null && hash.isNotEmpty) {
      final decoded = await decodeShareFragment(hash);
      if (decoded != null && decoded.trim().isNotEmpty) {
        _loadProgrammaticSource(
          decoded,
          presetId: _matchPresetId(decoded),
          status: 'Loaded statechart from share link',
        );
        return;
      }
    }

    final draft = _storage.readDraft();
    if (draft != null && draft.trim().isNotEmpty) {
      _loadProgrammaticSource(
        draft,
        presetId: _matchPresetId(draft),
        status: 'Restored saved draft',
      );
    }
  }

  /// Loads the preset with [presetId], resetting collapse and direction state.
  void selectPreset(String presetId) {
    final preset = _samples.findById(presetId);
    _userDirectionOverride = null;
    _loadProgrammaticSource(
      preset.yaml,
      presetId: preset.id,
      status: 'Loaded ${preset.name}',
    );
    _storage.writeDraft(_yamlSource);
  }

  /// Updates viewport aspect-ratio metrics for automatic portrait (`TB`) /
  /// landscape (`LR`) defaulting without mutating [yamlSource].
  ///
  /// Returns `true` when the derived [effectiveDirection] flipped and the
  /// scene was re-laid out.
  bool updateViewportOrientation({
    required double width,
    required double height,
    double desktopBreakpoint = 768.0,
  }) {
    if (width <= 0 || height <= 0) return false;
    final prevEffective = effectiveDirection;
    _viewportIsDesktop = width >= desktopBreakpoint;
    _viewportAutoDirection = height > width ? .tb : .lr;
    final nextEffective = effectiveDirection;
    if (nextEffective == prevEffective) return false;
    _relayoutCurrentDocument();
    notifyListeners();
    return true;
  }

  /// Sets an explicit non-destructive layout direction override (`lr` or `tb`)
  /// and re-layouts without modifying [yamlSource].
  void setDirection(LayoutDirection direction) {
    if (_userDirectionOverride == direction &&
        effectiveDirection == direction) {
      return;
    }
    final changed = effectiveDirection != direction;
    _userDirectionOverride = direction;
    if (changed) _relayoutCurrentDocument();
    _statusMessage = 'Layout direction: ${direction.name.toUpperCase()}';
    notifyListeners();
  }

  /// Parses, compiles against HSM 4.0, lints, and updates the scene for
  /// [source], debounce-persisting edits to local storage.
  void updateYaml(String source) {
    if (source == _yamlSource) return;
    _yamlSource = source;
    _statusMessage = null;
    _rebuildFromYaml();
    _scheduleDraftSave();
    notifyListeners();
  }

  /// Updates the active spotlight from the editor's current caret position.
  void updateCaretOffset(int offset, {int? line}) {
    final nextKey = _spanIndex.sourceKeyAtOffset(offset, line: line);
    final changed = nextKey != _caretSourceKey || _pinnedSourceKey != null;
    _pinnedSourceKey = null;
    if (nextKey != _caretSourceKey) {
      _caretSourceKey = nextKey;
      if (nextKey != null) _caretAutoPanSeq++;
    }
    if (changed) notifyListeners();
  }

  /// Previews spotlight for canvas pointer hover (`null` on pointer exit).
  void setHoveredSourceKey(String? sourceKey) {
    if (_hoveredSourceKey == sourceKey) return;
    _hoveredSourceKey = sourceKey;
    notifyListeners();
  }

  /// Pins selection on plain single click (or clears when `null`).
  void pinSelection(String? sourceKey) {
    if (_pinnedSourceKey == sourceKey) return;
    _pinnedSourceKey = sourceKey;
    notifyListeners();
  }

  /// Triggers a fixed-zoom canvas auto-pan to the current [caretSourceKey]
  /// (used when returning to the full-screen canvas after closing the mobile
  /// YAML drawer).
  void requestCaretAutoPan() {
    if (_caretSourceKey == null) return;
    _caretAutoPanSeq++;
    notifyListeners();
  }

  /// Jumps the editor to [sourceKey], placing the caret and triggering the
  /// highlight-fade animation.
  void jumpToSourceKey(String sourceKey) {
    final span = _spanIndex.lookup(sourceKey);
    if (span == null) return;
    _pinnedSourceKey = null;
    _caretSourceKey = sourceKey;
    _pendingJump = EditorJumpRequest(
      sequence: ++_jumpSeq,
      keyLine: span.keyLine,
      startLine: span.startLine,
      endLine: span.endLine,
      startOffset: span.startOffset,
      endOffset: span.endOffset,
    );
    notifyListeners();
  }

  /// Jumps the editor straight to a diagnostic token's exact line and offset.
  void jumpToDiagnostic(StudioDiagnostic diag) {
    _pinnedSourceKey = null;
    if (diag.sourceKey case final key?) {
      _caretSourceKey = key;
      _caretAutoPanSeq++;
    }
    _pendingJump = EditorJumpRequest(
      sequence: ++_jumpSeq,
      keyLine: diag.line,
      startLine: diag.line,
      endLine: diag.line,
      startOffset: diag.startOffset,
      endOffset: diag.endOffset,
    );
    notifyListeners();
  }

  /// Toggles collapse state for composite or parallel card [cardId].
  void toggleCollapseCard(String cardId) {
    final doc = _document;
    if (doc == null) return;
    if (!_collapsedCardIds.remove(cardId)) {
      _collapsedCardIds.add(cardId);
    }
    _hoveredSourceKey = null;
    _scene = _layouter.layout(
      doc,
      collapsedIds: _collapsedCardIds,
      direction: effectiveDirection,
    );
    notifyListeners();
  }

  /// Shows or hides the left YAML editor pane.
  void toggleEditor() {
    _showEditor = !_showEditor;
    notifyListeners();
  }

  /// Shows or hides the canvas background grid.
  void toggleGrid() {
    _showGrid = !_showGrid;
    notifyListeners();
  }

  /// Expands or collapses the bottom diagnostics drawer.
  void toggleDiagnosticsDrawer() {
    _diagnosticsExpanded = !_diagnosticsExpanded;
    notifyListeners();
  }

  /// Compresses current YAML into a `#code=` share link and copies it.
  Future<String> copyShareLink() async {
    final fragment = await encodeShareFragment(_yamlSource);
    final url = _storage.buildShareUrl(fragment);
    await _clipboardWriter(url);
    _statusMessage = 'Copied share link (${fragment.length} chars)';
    notifyListeners();
    return url;
  }

  /// Copies the current scene's standalone SVG markup to the clipboard.
  Future<void> copySvg() async {
    final current = _scene;
    if (current == null) return;
    final svg = SvgEncoder(showGrid: _showGrid).encode(current);
    await _clipboardWriter(svg);
    _statusMessage = 'Copied SVG to clipboard (${svg.length} chars)';
    notifyListeners();
  }

  /// Encodes the active scene as standalone SVG and triggers file download.
  Future<void> exportSvg() async {
    final current = _scene;
    if (current == null) return;
    final svg = SvgEncoder(showGrid: _showGrid).encode(current);
    final filename = '${_safeFileBase(current.title)}.svg';
    await _exportService.downloadBytes(
      filename: filename,
      bytes: Uint8List.fromList(utf8.encode(svg)),
      mimeType: 'image/svg+xml;charset=utf-8',
    );
    _statusMessage = 'Downloaded $filename';
    notifyListeners();
  }

  /// Rasterizes the full active scene via [rasterizer] and copies the resulting
  /// PNG image to the system clipboard.
  ///
  /// Invokes [FileExportService.copyPngToClipboard] synchronously before any
  /// `await` so browsers preserve user activation across async PNG encoding.
  Future<({bool copied, String message})> copyPng(
    ScenePngRasterizer rasterizer,
  ) async {
    final current = _scene;
    if (current == null) {
      return (copied: false, message: 'No valid diagram to copy as PNG.');
    }
    if (_isCopyingPng) {
      return (copied: false, message: 'PNG copy already in progress.');
    }

    final grid = _showGrid;
    _isCopyingPng = true;
    notifyListeners();

    Uint8List? encoded;
    try {
      await _exportService.copyPngToClipboard(() async {
        final bytes = await rasterizer(current, showGrid: grid);
        encoded = bytes;
        return bytes;
      });
      final sizeLabel = encoded != null
          ? ' (${_formatByteSize(encoded!.lengthInBytes)})'
          : '';
      final message = 'Copied PNG to clipboard$sizeLabel';
      _statusMessage = message;
      return (copied: true, message: message);
    } on ClipboardExportException catch (e) {
      _statusMessage = e.message;
      return (copied: false, message: e.message);
    } on Object catch (e) {
      final message = 'Failed to copy PNG to clipboard: $e';
      _statusMessage = message;
      return (copied: false, message: message);
    } finally {
      _isCopyingPng = false;
      notifyListeners();
    }
  }

  /// Rasterizes the active scene via [rasterizer] and triggers PNG download.
  Future<void> exportPng(ScenePngRasterizer rasterizer) async {
    final current = _scene;
    if (current == null) return;
    final bytes = await rasterizer(current, showGrid: _showGrid);
    final filename = '${_safeFileBase(current.title)}.png';
    await _exportService.downloadBytes(
      filename: filename,
      bytes: bytes,
      mimeType: 'image/png',
    );
    _statusMessage = 'Downloaded $filename (${bytes.lengthInBytes} bytes)';
    notifyListeners();
  }

  /// Suggested `.dart` filename for the current document.
  String get dartExportFilename =>
      '${_safeFileBase(_document?.machine ?? _scene?.title)}.dart';

  /// Generates a compilable HSM 4.0 Dart `MachineBlueprint` skeleton from the
  /// latest valid `.hsm.yaml` document, or `null` if no valid document exists.
  String? generateDartCode() => _document?.toDartCode();

  /// Copies generated Dart blueprint source to the clipboard.
  Future<void> copyDartCode(String dartCode) async {
    await _clipboardWriter(dartCode);
    _statusMessage = 'Copied Dart blueprint (${dartCode.length} chars)';
    notifyListeners();
  }

  /// Downloads generated Dart blueprint source as a `.dart` file.
  Future<void> downloadDartCode(String dartCode) async {
    final filename = dartExportFilename;
    await _exportService.downloadBytes(
      filename: filename,
      bytes: Uint8List.fromList(utf8.encode(dartCode)),
      mimeType: 'text/x-dart;charset=utf-8',
    );
    _statusMessage = 'Downloaded $filename';
    notifyListeners();
  }

  /// Official CLI command installing the bundled `hierarchical_state_machine`
  /// Agent Skill into local coding-agent skill directories.
  static const String agentSkillInstallCommand =
      'dart run skills@ get -p hierarchical_state_machine';

  /// Copies [agentSkillInstallCommand] to the system clipboard.
  Future<void> copyAgentSkillInstallCommand() async {
    await _clipboardWriter(agentSkillInstallCommand);
    _statusMessage = 'Copied install command to clipboard';
    notifyListeners();
  }

  /// Copies the bundled HSM 4.1 AI Agent `SKILL.md` markdown to the clipboard.
  Future<void> copyAgentSkill() async {
    await _clipboardWriter(kHsmAgentSkillMarkdown);
    _statusMessage = 'Copied SKILL.md (${kHsmAgentSkillMarkdown.length} chars)';
    notifyListeners();
  }

  /// Downloads the bundled HSM 4.0 AI Agent `SKILL.md` file.
  Future<void> downloadAgentSkill() async {
    await _exportService.downloadBytes(
      filename: 'SKILL.md',
      bytes: Uint8List.fromList(utf8.encode(kHsmAgentSkillMarkdown)),
      mimeType: 'text/markdown;charset=utf-8',
    );
    _statusMessage = 'Downloaded SKILL.md';
    notifyListeners();
  }

  /// Compiles and executes pasted Dart `MachineBlueprint` code via the
  /// lazily initialized client-side `package:dartpad` worker, loading any
  /// resulting `.hsm.yaml` into the editor and canvas.
  Future<DartBlueprintImportResult> importDartCode(
    String dartSource, {
    DartImportProgressCallback? onProgress,
  }) async {
    _dartImportDraft = dartSource;
    final importer = _dartImporter ??= _dartImporterFactory();
    final result = await importer.importDart(
      dartSource,
      onProgress: onProgress,
    );
    if (result.isSuccess) {
      final yaml = result.yaml!;
      final stubNote = result.synthesizedStubs != null
          ? ' (with synthesized stubs)'
          : '';
      final status = result.warnings.isNotEmpty
          ? result.warnings.first
          : 'Imported Dart blueprint$stubNote';
      _lastImportedDartSource = dartSource;
      _dartImportDraft = dartSource;
      _loadProgrammaticSource(
        yaml,
        presetId: _matchPresetId(yaml),
        status: status,
        importWarnings: result.warnings,
        missingImportBuilders: result.missingBuilders,
        clearDartImportState: false,
      );
      _storage.writeDraft(_yamlSource);
    }
    return result;
  }

  @override
  void dispose() {
    _draftTimer?.cancel();
    if (_dartImporter case final importer?) {
      unawaited(importer.dispose());
    }
    super.dispose();
  }

  void _loadProgrammaticSource(
    String yaml, {
    required String presetId,
    required String status,
    List<String> importWarnings = const [],
    List<String> missingImportBuilders = const [],
    bool clearDartImportState = true,
  }) {
    _activePresetId = presetId;
    _yamlSource = yaml;
    _userDirectionOverride = null;
    _editorSyncVersion++;
    _collapsedCardIds.clear();
    _hoveredSourceKey = null;
    _pinnedSourceKey = null;
    _caretSourceKey = null;
    _statusMessage = status;
    _importWarnings = List.unmodifiable(importWarnings);
    _missingImportBuilders = List.unmodifiable(missingImportBuilders);
    if (clearDartImportState) {
      _lastImportedDartSource = null;
      _dartImportDraft = '';
    }
    _rebuildFromYaml();
    notifyListeners();
  }

  void _relayoutCurrentDocument() {
    final doc = _document;
    if (doc == null || hasErrors) return;
    _scene = _layouter.layout(
      doc,
      collapsedIds: _collapsedCardIds,
      direction: effectiveDirection,
    );
  }

  void _rebuildFromYaml() {
    _yamlHasExplicitDirection = _hasExplicitRootDirection(_yamlSource);
    final analysis = _analyzer.analyze(_yamlSource);
    _spanIndex = analysis.spanIndex;
    _diagnostics = analysis.diagnostics;

    if (analysis.document != null && !analysis.hasErrors) {
      _document = analysis.document;
      _showingStaleScene = false;
      _scene = _layouter.layout(
        analysis.document!,
        collapsedIds: _collapsedCardIds,
        direction: effectiveDirection,
      );
    } else {
      _showingStaleScene = _scene != null;
    }
  }

  bool _hasExplicitRootDirection(String yaml) {
    for (final line in yaml.split('\n')) {
      if (line.isEmpty || line.startsWith(' ') || line.startsWith('\t')) {
        continue;
      }
      final trimmed = line.trim();
      if (trimmed.startsWith('#')) continue;
      if (_rootDirectionLine.hasMatch(trimmed)) return true;
    }
    return false;
  }

  static final _rootDirectionLine = RegExp(r'^direction\s*:\s*[^#\s]');

  void _scheduleDraftSave() {
    _draftTimer?.cancel();
    _draftTimer = Timer(_draftSaveDebounce, () {
      _storage.writeDraft(_yamlSource);
    });
  }

  String _matchPresetId(String yaml) {
    for (final preset in _samples.listPresets()) {
      if (preset.yaml.trim() == yaml.trim()) return preset.id;
    }
    return _samples.listPresets().first.id;
  }

  String _safeFileBase(String? rawTitle) {
    final base = (rawTitle ?? 'statechart').trim();
    final cleaned = base.replaceAll(_nonFilenameChars, '_');
    return cleaned.isEmpty ? 'statechart' : cleaned;
  }

  String _formatByteSize(int bytes) {
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).round()} KB';
    }
    return '$bytes B';
  }

  static final _nonFilenameChars = RegExp(r'[^a-zA-Z0-9_-]+');
}
