import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:material_ui/material_ui.dart';

import '../viewmodel/studio_view_model.dart';

/// Dark monospace `.hsm.yaml` editor and live validation diagnostic panel.
final class YamlEditorPane extends StatefulWidget {
  /// ViewModel supplying YAML source and diagnostics.
  final StudioViewModel viewModel;

  /// Creates a [YamlEditorPane].
  const YamlEditorPane({super.key, required this.viewModel});

  @override
  State<YamlEditorPane> createState() => _YamlEditorPaneState();
}

final class _YamlEditorPaneState extends State<YamlEditorPane> {
  late final TextEditingController _controller;
  late int _syncedVersion;

  @override
  void initState() {
    super.initState();
    _syncedVersion = widget.viewModel.editorSyncVersion;
    _controller = TextEditingController(text: widget.viewModel.yamlSource);
    widget.viewModel.addListener(_onViewModelChanged);
  }

  @override
  void didUpdateWidget(covariant YamlEditorPane oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.viewModel, widget.viewModel)) {
      oldWidget.viewModel.removeListener(_onViewModelChanged);
      widget.viewModel.addListener(_onViewModelChanged);
      _syncedVersion = widget.viewModel.editorSyncVersion;
      _controller.text = widget.viewModel.yamlSource;
    }
  }

  @override
  void dispose() {
    widget.viewModel.removeListener(_onViewModelChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onViewModelChanged() {
    if (widget.viewModel.editorSyncVersion != _syncedVersion) {
      _syncedVersion = widget.viewModel.editorSyncVersion;
      _controller.value = TextEditingValue(text: widget.viewModel.yamlSource);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF181A1D),
        border: Border(right: BorderSide(color: Color(0xFF333840))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const _EditorHeader(),
          Expanded(
            child: TextField(
              controller: _controller,
              expands: true,
              maxLines: null,
              minLines: null,
              onChanged: widget.viewModel.updateYaml,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 12.5,
                height: 1.45,
                color: Color(0xFFDCE2EC),
              ),
              decoration: const InputDecoration(
                border: InputBorder.none,
                contentPadding: EdgeInsets.all(14),
                hintText: 'machine: MyStateMachine\nstates:\n  idle:',
                hintStyle: TextStyle(color: Color(0xFF606875)),
              ),
            ),
          ),
          ListenableBuilder(
            listenable: widget.viewModel,
            builder: (context, _) => _DiagnosticsBanner(
              parseError: widget.viewModel.parseError,
              diagnostics: widget.viewModel.diagnostics,
            ),
          ),
        ],
      ),
    );
  }
}

final class _EditorHeader extends StatelessWidget {
  const _EditorHeader();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        color: Color(0xFF212429),
        border: Border(bottom: BorderSide(color: Color(0xFF333840))),
      ),
      alignment: Alignment.centerLeft,
      child: const Text(
        'SOURCE (.hsm.yaml)',
        style: TextStyle(
          fontSize: 11,
          letterSpacing: 0.8,
          fontWeight: FontWeight.w600,
          color: Color(0xFF9AA4B2),
        ),
      ),
    );
  }
}

final class _DiagnosticsBanner extends StatelessWidget {
  final String? parseError;
  final List<Diagnostic> diagnostics;

  const _DiagnosticsBanner({
    required this.parseError,
    required this.diagnostics,
  });

  @override
  Widget build(BuildContext context) {
    if (parseError == null && diagnostics.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: const BoxDecoration(
          color: Color(0xFF1F2A22),
          border: Border(top: BorderSide(color: Color(0xFF2F4A36))),
        ),
        child: const Text(
          'Valid .hsm.yaml (0 errors)',
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: 11.5,
            color: Color(0xFF98C379),
          ),
        ),
      );
    }

    return Container(
      constraints: const BoxConstraints(maxHeight: 150),
      padding: const EdgeInsets.all(10),
      decoration: const BoxDecoration(
        color: Color(0xFF2C1E21),
        border: Border(top: BorderSide(color: Color(0xFF7D3438))),
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (parseError case final err?)
              Text(
                err,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 11.5,
                  color: Color(0xFFE06C75),
                ),
              ),
            for (final d in diagnostics)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  '$d',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11.5,
                    color: d.severity == .error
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
