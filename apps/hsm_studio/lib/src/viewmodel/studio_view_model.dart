import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:hsm_diagram/hsm_diagram.dart';

import '../data/export_service.dart';
import '../data/sample_repository.dart';

/// Rasterizes a [PositionedScene] into encoded PNG bytes.
typedef ScenePngRasterizer =
    Future<Uint8List> Function(PositionedScene scene, {required bool showGrid});

/// ViewModel coordinating YAML editing, scene layout, hover chain highlighting,
/// card collapse state, and SVG/PNG exports for HSM Studio.
final class StudioViewModel extends ChangeNotifier {
  final SampleRepository _samples;
  final FileExportService _exportService;
  final SceneLayouter _layouter;
  final HsmValidator _validator;

  late String _activePresetId;
  late String _yamlSource;
  int _editorSyncVersion = 0;

  HsmDocument? _document;
  PositionedScene? _scene;
  List<Diagnostic> _diagnostics = const [];
  String? _parseError;

  final Set<String> _collapsedCardIds = {};
  String? _hoveredWireId;
  String? _hoveredChainGroupId;
  String? _selectedCardId;
  bool _showEditor = true;
  bool _showGrid = true;
  String? _statusMessage;

  /// Creates a [StudioViewModel] initialized to the first preset in [samples].
  StudioViewModel({
    required SampleRepository samples,
    required FileExportService exportService,
    SceneLayouter layouter = const SceneLayouter(),
    HsmValidator validator = const HsmValidator(),
  }) : _samples = samples,
       _exportService = exportService,
       _layouter = layouter,
       _validator = validator {
    final initial = _samples.listPresets().first;
    _activePresetId = initial.id;
    _yamlSource = initial.yaml;
    _rebuildFromYaml();
  }

  /// Available built-in sample presets.
  List<SamplePreset> get presets => _samples.listPresets();

  /// Currently selected preset identifier.
  String get activePresetId => _activePresetId;

  /// Current `.hsm.yaml` text shown in the editor.
  String get yamlSource => _yamlSource;

  /// Incremented when [yamlSource] changes programmatically (such as loading a
  /// preset) so the text controller syncs without clobbering user typing.
  int get editorSyncVersion => _editorSyncVersion;

  /// Latest valid positioned scene, or `null` if no valid YAML has parsed yet.
  PositionedScene? get scene => _scene;

  /// Semantic validation findings for the latest parsed document.
  List<Diagnostic> get diagnostics => _diagnostics;

  /// Syntax or schema parse error message, or `null` when YAML parses cleanly.
  String? get parseError => _parseError;

  /// State IDs interactively collapsed by the user.
  Set<String> get collapsedCardIds => Set.unmodifiable(_collapsedCardIds);

  /// Currently hovered wire ID, if any.
  String? get hoveredWireId => _hoveredWireId;

  /// Chain group ID shared by all segments of the hovered compound transition.
  String? get hoveredChainGroupId => _hoveredChainGroupId;

  /// Currently selected card ID, if any.
  String? get selectedCardId => _selectedCardId;

  /// Whether the split YAML editor pane is visible.
  bool get showEditor => _showEditor;

  /// Whether the Blender dark background grid is rendered.
  bool get showGrid => _showGrid;

  /// Short transient feedback message (for example, after export).
  String? get statusMessage => _statusMessage;

  /// Loads the preset with [presetId], resetting collapse and selection state.
  void selectPreset(String presetId) {
    final preset = _samples.findById(presetId);
    _activePresetId = preset.id;
    _yamlSource = preset.yaml;
    _editorSyncVersion++;
    _collapsedCardIds.clear();
    _selectedCardId = null;
    _hoveredWireId = null;
    _hoveredChainGroupId = null;
    _statusMessage = 'Loaded ${preset.name}';
    _rebuildFromYaml();
    notifyListeners();
  }

  /// Parses, validates, and lays out updated [source] text from the editor.
  void updateYaml(String source) {
    if (source == _yamlSource) return;
    _yamlSource = source;
    _statusMessage = null;
    _rebuildFromYaml();
    notifyListeners();
  }

  /// Updates wire hover state, lighting up the entire [WireNoodle.chainGroupId].
  void setHoveredWire(WireNoodle? wire) {
    final nextWireId = wire?.id;
    final nextChainId = wire?.chainGroupId;
    if (nextWireId == _hoveredWireId && nextChainId == _hoveredChainGroupId) {
      return;
    }
    _hoveredWireId = nextWireId;
    _hoveredChainGroupId = nextChainId;
    notifyListeners();
  }

  /// Selects or clears the active card [cardId].
  void selectCard(String? cardId) {
    if (_selectedCardId == cardId) return;
    _selectedCardId = cardId;
    notifyListeners();
  }

  /// Toggles collapse state for composite or parallel card [cardId].
  void toggleCollapseCard(String cardId) {
    final doc = _document;
    if (doc == null) return;
    if (!_collapsedCardIds.remove(cardId)) {
      _collapsedCardIds.add(cardId);
    }
    _hoveredWireId = null;
    _hoveredChainGroupId = null;
    _scene = _layouter.layout(doc, collapsedIds: _collapsedCardIds);
    notifyListeners();
  }

  /// Shows or hides the YAML editor panel.
  void toggleEditor() {
    _showEditor = !_showEditor;
    notifyListeners();
  }

  /// Shows or hides the canvas background grid.
  void toggleGrid() {
    _showGrid = !_showGrid;
    notifyListeners();
  }

  /// Encodes the active scene as standalone SVG and initiates download.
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
    _statusMessage = 'Exported $filename';
    notifyListeners();
  }

  /// Rasterizes the active scene via [rasterizer] and downloads a PNG image.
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
    _statusMessage = 'Exported $filename (${bytes.lengthInBytes} bytes)';
    notifyListeners();
  }

  void _rebuildFromYaml() {
    try {
      final doc = parseHsmYaml(_yamlSource);
      _document = doc;
      _parseError = null;
      _diagnostics = _validator.validate(doc);
      _scene = _layouter.layout(doc, collapsedIds: _collapsedCardIds);
    } on HsmParseException catch (error) {
      _parseError = error.formattedMessage;
    }
  }

  String _safeFileBase(String? rawTitle) {
    final base = (rawTitle ?? 'statechart').trim();
    final cleaned = base.replaceAll(_nonFilenameChars, '_');
    return cleaned.isEmpty ? 'statechart' : cleaned;
  }

  static final _nonFilenameChars = RegExp(r'[^a-zA-Z0-9_-]+');
}
