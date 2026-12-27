// Copyright 2026 Google LLC
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//      http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../viewmodel/studio_view_model.dart';
import 'editor_theme.dart';

const TextStyle _kImportDartCodeStyle = TextStyle(
  fontFamily: 'HsmMono',
  fontSize: 12.2,
  height: 1.45,
  color: Color(0xFFE5EAF2),
);

const TextStyle _kExportDartCodeStyle = TextStyle(
  fontFamily: 'HsmMono',
  fontSize: 12,
  height: 1.45,
  color: Color(0xFFDCE2EC),
);

const String _kSampleMonolithicDartSnippet = '''
// Paste a full file OR a bare MachineBlueprint snippet — missing enums &
// external callbacks are stubbed automatically while guard labels are kept.
final blueprint = MachineBlueprint<AuthState, AuthEvent>(
  name: 'AuthRetryFlow',
  root: .composite(
    id: .root,
    initial: .idle,
    children: [
      .composite(
        id: .idle,
        entry: _onEnterIdle,
        on: {
          .login: .to(
            target: .authenticating,
            guard: (_, _) => isOnline,
            action: _logLoginAttempt,
            kind: .external,
          ),
        },
      ),
      .composite(
        id: .authenticating,
        after: [
          .to(
            duration: const Duration(seconds: 15),
            target: .lockedOut,
            guard: () => someCount >= 3,
            action: _notifySecurity,
            kind: .external,
          ),
          .to(
            duration: const Duration(seconds: 15),
            target: .idle,
            action: _bumpRetryCount,
            kind: .external,
          ),
        ],
        on: {
          .verified: .to(target: .active, kind: .external),
        },
      ),
      .composite(
        id: .active,
        doActivity: _keepSessionAlive,
        on: {
          .logout: .to(target: .idle, kind: .external),
        },
      ),
      .terminate(id: .lockedOut),
    ],
  ),
);
''';

/// Modal dialog for pasting Dart `MachineBlueprint` code, compiling it locally
/// inside `package:dartpad`'s WebAssembly worker, and importing the resulting
/// `.hsm.yaml` into `hsm_studio`.
final class ImportDartDialog extends StatefulWidget {
  /// Studio view model executing the lazy-loaded Dart import.
  final StudioViewModel viewModel;

  /// Optional prefilled Dart code (for example from a round-trip check).
  final String? initialCode;

  /// Creates an [ImportDartDialog].
  const ImportDartDialog({
    super.key,
    required this.viewModel,
    this.initialCode,
  });

  /// Opens the dialog and returns `true` when a Dart blueprint was imported.
  static Future<bool> show(
    BuildContext context, {
    required StudioViewModel viewModel,
    String? initialCode,
  }) async {
    final imported = await showDialog<bool>(
      context: context,
      builder: (_) =>
          ImportDartDialog(viewModel: viewModel, initialCode: initialCode),
    );
    return imported ?? false;
  }

  @override
  State<ImportDartDialog> createState() => _ImportDartDialogState();
}

final class _ImportDartDialogState extends State<ImportDartDialog> {
  late final StudioSyntaxTextController _controller;
  bool _running = false;
  String? _progressStage;
  List<String> _diagnostics = const [];
  String? _synthesizedStubs;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialCode ?? widget.viewModel.dartImportDraft;
    _controller = StudioSyntaxTextController.dart(text: initial);
    if (initial.isNotEmpty) {
      _controller.selection = TextSelection.collapsed(offset: initial.length);
    }
    StudioHighlighter.versionListenable.addListener(
      _onHighlighterVersionChanged,
    );
  }

  void _onHighlighterVersionChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    StudioHighlighter.versionListenable.removeListener(
      _onHighlighterVersionChanged,
    );
    _controller.dispose();
    super.dispose();
  }

  void _clearBuffer() {
    widget.viewModel.clearDartImportBuffer();
    setState(() {
      _controller.clear();
      _diagnostics = const [];
      _synthesizedStubs = null;
    });
  }

  void _loadSample() {
    widget.viewModel.updateDartImportDraft(_kSampleMonolithicDartSnippet);
    setState(() {
      _controller.value = const TextEditingValue(
        text: _kSampleMonolithicDartSnippet,
        selection: TextSelection.collapsed(
          offset: _kSampleMonolithicDartSnippet.length,
        ),
      );
      _diagnostics = const [];
      _synthesizedStubs = null;
    });
  }

  Future<void> _submit() async {
    if (_running) return;
    setState(() {
      _running = true;
      _progressStage = 'Preparing Dart blueprint harness...';
      _diagnostics = const [];
      _synthesizedStubs = null;
    });

    final result = await widget.viewModel.importDartCode(
      _controller.text,
      onProgress: (stage) {
        if (!mounted) return;
        setState(() => _progressStage = stage);
      },
    );

    if (!mounted) return;
    if (result.isSuccess) {
      Navigator.of(context).pop(true);
      return;
    }

    setState(() {
      _running = false;
      _progressStage = null;
      _diagnostics = result.diagnostics;
      _synthesizedStubs = result.synthesizedStubs;
    });
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final dialogW = (screen.width * 0.86).clamp(320.0, 820.0);
    final dialogH = (screen.height * 0.82).clamp(360.0, 680.0);

    return Dialog(
      key: const Key('hsm_import_dart_dialog'),
      backgroundColor: const Color(0xFF1B1D21),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Color(0xFF343A46)),
      ),
      child: SizedBox(
        width: dialogW,
        height: dialogH,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DialogHeader(
              icon: Icons.file_upload_outlined,
              title: 'Import Dart Blueprint',
              subtitle:
                  'Client-side compilation via package:dartpad (worker.wasm) — '
                  'zero backend servers',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton.icon(
                    key: const Key('hsm_import_dart_clear'),
                    onPressed: _running || _controller.text.isEmpty
                        ? null
                        : _clearBuffer,
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFFBAC4D4),
                      disabledForegroundColor: const Color(0xFF565E6D),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    icon: const Icon(Icons.delete_outline, size: 15),
                    label: const Text('Clear', style: TextStyle(fontSize: 12)),
                  ),
                  TextButton.icon(
                    key: const Key('hsm_import_dart_load_sample'),
                    onPressed: _running ? null : _loadSample,
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFF56D4C0),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    icon: const Icon(Icons.auto_awesome, size: 15),
                    label: const Text(
                      'Load Sample',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
              onClose: _running ? null : () => Navigator.of(context).pop(false),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (widget.viewModel.missingImportBuilders.isNotEmpty ||
                        widget.viewModel.importWarnings.isNotEmpty) ...[
                      _MissingHelpersCallout(
                        missingBuilders: widget.viewModel.missingImportBuilders,
                        warnings: widget.viewModel.importWarnings,
                      ),
                      const SizedBox(height: 10),
                    ],
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFF141518),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFF2D323B)),
                        ),
                        child: TextField(
                          key: const Key('hsm_import_dart_input'),
                          controller: _controller,
                          enabled: !_running,
                          onChanged: (value) {
                            final wasEmpty =
                                widget.viewModel.dartImportDraft.isEmpty;
                            widget.viewModel.updateDartImportDraft(value);
                            if (wasEmpty != value.isEmpty) {
                              setState(() {});
                            }
                          },
                          expands: true,
                          maxLines: null,
                          minLines: null,
                          textAlignVertical: TextAlignVertical.top,
                          style: _kImportDartCodeStyle,
                          decoration: const InputDecoration(
                            hintText:
                                'Paste a Dart MachineBlueprint / '
                                'PortMachineBlueprint file or snippet...',
                            hintStyle: TextStyle(
                              fontFamily: 'HsmMono',
                              fontSize: 12,
                              color: Color(0xFF687283),
                            ),
                            border: InputBorder.none,
                            contentPadding: EdgeInsets.all(12),
                          ),
                        ),
                      ),
                    ),
                    if (_running && _progressStage != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        key: const Key('hsm_import_dart_progress'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1F2B36),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFF355D7A)),
                        ),
                        child: Row(
                          children: [
                            const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Color(0xFF56D4C0),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _progressStage!,
                                style: const TextStyle(
                                  fontFamily: 'HsmMono',
                                  fontSize: 11.5,
                                  color: Color(0xFFD8E8F5),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (_diagnostics.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Container(
                        key: const Key('hsm_import_dart_diagnostics'),
                        constraints: const BoxConstraints(maxHeight: 150),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2A1B1E),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFF7A3540)),
                        ),
                        child: SingleChildScrollView(
                          child: SelectableText(
                            _diagnostics.join('\n'),
                            style: const TextStyle(
                              fontFamily: 'HsmMono',
                              fontSize: 11.2,
                              height: 1.4,
                              color: Color(0xFFF3A7AE),
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (_synthesizedStubs != null &&
                        _diagnostics.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Pass-2 stubs attempted:\n${_synthesizedStubs!.trim()}',
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontFamily: 'HsmMono',
                          fontSize: 10.5,
                          color: Color(0xFF8B95A6),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            _DialogFooter(
              children: [
                TextButton(
                  onPressed: _running
                      ? null
                      : () => Navigator.of(context).pop(false),
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFBAC4D4),
                  ),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  key: const Key('hsm_import_dart_submit'),
                  onPressed: _running ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2F5874),
                    foregroundColor: const Color(0xFFF4F7FA),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  icon: const Icon(Icons.play_arrow_rounded, size: 17),
                  label: Text(
                    _running ? 'Compiling...' : 'Compile & Import',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Modal dialog presenting the generated HSM 4.0 Dart `MachineBlueprint`
/// skeleton with Copy and Download actions.
final class ExportDartDialog extends StatefulWidget {
  /// Studio view model providing clipboard and file download actions.
  final StudioViewModel viewModel;

  /// Generated Dart source code.
  final String dartCode;

  /// Suggested `.dart` filename.
  final String filename;

  /// Creates an [ExportDartDialog].
  const ExportDartDialog({
    super.key,
    required this.viewModel,
    required this.dartCode,
    required this.filename,
  });

  /// Opens the Export Dart modal for [viewModel]'s current `.hsm.yaml` document.
  static Future<void> show(
    BuildContext context, {
    required StudioViewModel viewModel,
  }) async {
    final code = viewModel.generateDartCode();
    if (code == null) return;
    await showDialog<void>(
      context: context,
      builder: (_) => ExportDartDialog(
        viewModel: viewModel,
        dartCode: code,
        filename: viewModel.dartExportFilename,
      ),
    );
  }

  @override
  State<ExportDartDialog> createState() => _ExportDartDialogState();
}

final class _ExportDartDialogState extends State<ExportDartDialog> {
  bool _copied = false;
  late final SyntaxHighlightMemoizer _memoizer;

  @override
  void initState() {
    super.initState();
    _memoizer = SyntaxHighlightMemoizer(
      buildSpan: (code, style) =>
          StudioHighlighter.highlightDart(code, baseStyle: style),
      cacheEpoch: () => StudioHighlighter.versionListenable.value,
    );
  }

  Future<void> _copy() async {
    await widget.viewModel.copyDartCode(widget.dartCode);
    if (!mounted) return;
    setState(() => _copied = true);
  }

  Future<void> _download() async {
    await widget.viewModel.downloadDartCode(widget.dartCode);
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final dialogW = (screen.width * 0.86).clamp(320.0, 860.0);
    final dialogH = (screen.height * 0.82).clamp(360.0, 700.0);

    return Dialog(
      key: const Key('hsm_export_dart_dialog'),
      backgroundColor: const Color(0xFF1B1D21),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Color(0xFF343A46)),
      ),
      child: SizedBox(
        width: dialogW,
        height: dialogH,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _DialogHeader(
              icon: Icons.data_object,
              title: 'Export Dart Blueprint',
              subtitle:
                  '${widget.filename} · hierarchical_state_machine ^4.0.0 '
                  'skeleton',
              onClose: () => Navigator.of(context).pop(),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF141518),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFF2D323B)),
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(12),
                    child: ValueListenableBuilder<int>(
                      valueListenable: StudioHighlighter.versionListenable,
                      builder: (context, _, _) => SelectableText.rich(
                        _memoizer.highlight(
                          widget.dartCode,
                          _kExportDartCodeStyle,
                        ),
                        key: const Key('hsm_export_dart_code'),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            _DialogFooter(
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFBAC4D4),
                  ),
                  child: const Text('Close'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  key: const Key('hsm_export_dart_copy'),
                  onPressed: () => unawaited(_copy()),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFE5EAF2),
                    side: const BorderSide(color: Color(0xFF3D4554)),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  icon: Icon(
                    _copied ? Icons.check : Icons.copy_outlined,
                    size: 15,
                    color: _copied ? const Color(0xFF73C991) : null,
                  ),
                  label: Text(
                    _copied ? 'Copied' : 'Copy Dart',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton.icon(
                  key: const Key('hsm_export_dart_download'),
                  onPressed: () => unawaited(_download()),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2F5874),
                    foregroundColor: const Color(0xFFF4F7FA),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  icon: const Icon(Icons.download_outlined, size: 15),
                  label: const Text(
                    'Download .dart',
                    style: TextStyle(fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

final class _MissingHelpersCallout extends StatelessWidget {
  final List<String> missingBuilders;
  final List<String> warnings;

  const _MissingHelpersCallout({
    required this.missingBuilders,
    required this.warnings,
  });

  @override
  Widget build(BuildContext context) {
    final text = missingBuilders.isNotEmpty
        ? 'Missing helper definitions from previous import: '
              '${missingBuilders.join(', ')}. '
              'Append their definitions below and click Compile & Import.'
        : warnings.join(' ');
    return Container(
      key: const Key('hsm_import_dart_missing_callout'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF2B2416),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFF6B5326)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 1),
            child: Icon(
              Icons.warning_amber_rounded,
              size: 15,
              color: Color(0xFFE5C07B),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 11.5,
                height: 1.35,
                color: Color(0xFFF3DDA8),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

final class _DialogHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? trailing;
  final VoidCallback? onClose;

  const _DialogHeader({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailing,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
      decoration: const BoxDecoration(
        color: Color(0xFF141518),
        borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
        border: Border(bottom: BorderSide(color: Color(0xFF282C34))),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: const Color(0xFF56D4C0)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFFF1F3F6),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontFamily: 'HsmMono',
                    fontSize: 10.8,
                    color: Color(0xFF8B95A6),
                  ),
                ),
              ],
            ),
          ),
          ?trailing,
          IconButton(
            onPressed: onClose,
            icon: const Icon(Icons.close, size: 18, color: Color(0xFF939DAC)),
            tooltip: 'Close',
          ),
        ],
      ),
    );
  }
}

final class _DialogFooter extends StatelessWidget {
  final List<Widget> children;

  const _DialogFooter({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: const BoxDecoration(
        color: Color(0xFF141518),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(10)),
        border: Border(top: BorderSide(color: Color(0xFF282C34))),
      ),
      child: Row(mainAxisAlignment: MainAxisAlignment.end, children: children),
    );
  }
}
