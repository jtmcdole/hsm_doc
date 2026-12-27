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

import '../data/external_link.dart';
import '../viewmodel/studio_view_model.dart';

/// Canonical GitHub URL for the `hierarchical_state_machine` Agent Skill.
const String kHsmAgentSkillGithubUrl =
    'https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/'
    'skills/hierarchical-state-machine-statecharts/SKILL.md';

/// Descriptor for an external documentation or package link in
/// [AboutStudioDialog].
final class _AboutLink {
  final String keySuffix;
  final IconData icon;
  final String title;
  final String url;

  const _AboutLink({
    required this.keySuffix,
    required this.icon,
    required this.title,
    required this.url,
  });
}

const List<_AboutLink> _kAboutLinks = [
  _AboutLink(
    keySuffix: 'hsm_pub',
    icon: Icons.inventory_2_outlined,
    title: 'HSM Runtime (pub.dev)',
    url: 'https://pub.dev/packages/hierarchical_state_machine',
  ),
  _AboutLink(
    keySuffix: 'hsm_github',
    icon: Icons.code,
    title: 'HSM Runtime (GitHub)',
    url: 'https://github.com/jtmcdole/hierarchical-state-machine.dart',
  ),
  _AboutLink(
    keySuffix: 'hsm_doc_github',
    icon: Icons.hub_outlined,
    title: 'HSM Studio, Diagram & Export (GitHub)',
    url: 'https://github.com/jtmcdole/hsm-doc',
  ),
  _AboutLink(
    keySuffix: 'diagram_pub',
    icon: Icons.schema_outlined,
    title: 'hsm_diagram (pub.dev)',
    url: 'https://pub.dev/packages/hsm_diagram',
  ),
  _AboutLink(
    keySuffix: 'export_pub',
    icon: Icons.swap_horiz,
    title: 'hsm_blueprint_export (pub.dev)',
    url: 'https://pub.dev/packages/hsm_blueprint_export',
  ),
];

/// Modal dialog presenting HSM Studio info, package/repository links, and
/// one-click Copy / Download actions for the AI Agent `SKILL.md`.
final class AboutStudioDialog extends StatefulWidget {
  /// Studio view model providing clipboard and file export actions.
  final StudioViewModel viewModel;

  /// Optional external URL opener override for widget tests.
  final void Function(String url)? onOpenUrl;

  /// Creates an [AboutStudioDialog].
  const AboutStudioDialog({super.key, required this.viewModel, this.onOpenUrl});

  /// Opens the About / Learn More dialog.
  static Future<void> show(
    BuildContext context, {
    required StudioViewModel viewModel,
    void Function(String url)? onOpenUrl,
  }) => showDialog<void>(
    context: context,
    builder: (_) =>
        AboutStudioDialog(viewModel: viewModel, onOpenUrl: onOpenUrl),
  );

  @override
  State<AboutStudioDialog> createState() => _AboutStudioDialogState();
}

final class _AboutStudioDialogState extends State<AboutStudioDialog> {
  bool _skillCopied = false;
  bool _cliCopied = false;

  void _openLink(String url) {
    final opener = widget.onOpenUrl ?? openExternalUrl;
    opener(url);
  }

  Future<void> _copyCliCommand() async {
    await widget.viewModel.copyAgentSkillInstallCommand();
    if (!mounted) return;
    setState(() => _cliCopied = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      const SnackBar(
        content: Text('Copied install command to clipboard'),
        duration: Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _copySkill() async {
    await widget.viewModel.copyAgentSkill();
    if (!mounted) return;
    setState(() => _skillCopied = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      const SnackBar(
        content: Text('Copied SKILL.md to clipboard'),
        duration: Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _downloadSkill() async {
    await widget.viewModel.downloadAgentSkill();
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      const SnackBar(
        content: Text('Downloaded SKILL.md'),
        duration: Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final dialogW = (screen.width * 0.88).clamp(320.0, 620.0);
    final maxDialogH = (screen.height * 0.86).clamp(340.0, 660.0);

    return Dialog(
      key: const Key('hsm_about_dialog'),
      backgroundColor: const Color(0xFF1B1D21),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Color(0xFF343A46)),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: dialogW, maxHeight: maxDialogH),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 12),
              decoration: const BoxDecoration(
                color: Color(0xFF141518),
                borderRadius: BorderRadius.vertical(top: Radius.circular(10)),
                border: Border(bottom: BorderSide(color: Color(0xFF282C34))),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.hub_outlined,
                    size: 19,
                    color: Color(0xFF56D4C0),
                  ),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'About HSM Studio',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFFF1F3F6),
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Hierarchical State Machine (HSM 4.0) · Client-Side Wasm',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'HsmMono',
                            fontSize: 10.8,
                            color: Color(0xFF8B95A6),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const Key('hsm_about_close_icon'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.close,
                      size: 18,
                      color: Color(0xFF939DAC),
                    ),
                    tooltip: 'Close',
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'HSM Studio is a static client-side workbench for '
                      'designing, validating, and visualizing UML 2.5 / PSSM '
                      'statecharts built with hierarchical_state_machine 4.0. '
                      'It runs deterministic Blender-style LR/TB layout, live '
                      'semantic linting, and Dart 3.8 MachineBlueprint '
                      'round-trip compilation locally in WebAssembly with zero '
                      'backend servers.',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.5,
                        color: Color(0xFFD0D7E3),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'PACKAGES & SOURCE',
                      style: TextStyle(
                        fontFamily: 'HsmMono',
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.7,
                        color: Color(0xFF8B95A6),
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final link in _kAboutLinks) ...[
                      _AboutLinkTile(
                        link: link,
                        onTap: () => _openLink(link.url),
                      ),
                      const SizedBox(height: 6),
                    ],
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFF141518),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF2D3A45)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(
                                Icons.auto_awesome,
                                size: 16,
                                color: Color(0xFF56D4C0),
                              ),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'AI Agent Skill (SKILL.md)',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFFF1F3F6),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Install the official Agent Skill bundled with '
                            'hierarchical_state_machine ^4.1.0 via CLI, or '
                            'copy/download SKILL.md directly for '
                            '.gemini/skills/, .claude/skills/, or '
                            '.agents/skills/.',
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.45,
                              color: Color(0xFFB4BDCB),
                            ),
                          ),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.fromLTRB(10, 6, 6, 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0F1114),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: const Color(0xFF28313B),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Expanded(
                                  child: SelectableText(
                                    StudioViewModel.agentSkillInstallCommand,
                                    key: Key('hsm_about_skill_cli_command'),
                                    style: TextStyle(
                                      fontFamily: 'HsmMono',
                                      fontSize: 11.2,
                                      color: Color(0xFF56D4C0),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Tooltip(
                                  message: 'Copy install command',
                                  child: InkWell(
                                    key: const Key('hsm_about_copy_skill_cli'),
                                    onTap: () => unawaited(_copyCliCommand()),
                                    borderRadius: BorderRadius.circular(5),
                                    child: Container(
                                      padding: const EdgeInsets.all(5),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF1E242B),
                                        borderRadius: BorderRadius.circular(5),
                                      ),
                                      child: Icon(
                                        _cliCopied
                                            ? Icons.check
                                            : Icons.copy_outlined,
                                        size: 14,
                                        color: _cliCopied
                                            ? const Color(0xFF73C991)
                                            : const Color(0xFFD0D7E3),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          _AboutLinkTile(
                            link: const _AboutLink(
                              keySuffix: 'skill_github',
                              icon: Icons.description_outlined,
                              title: 'Canonical SKILL.md (GitHub)',
                              url: kHsmAgentSkillGithubUrl,
                            ),
                            onTap: () => _openLink(kHsmAgentSkillGithubUrl),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                key: const Key('hsm_about_copy_skill'),
                                onPressed: () => unawaited(_copySkill()),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFFE5EAF2),
                                  side: const BorderSide(
                                    color: Color(0xFF3D4554),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                                icon: Icon(
                                  _skillCopied
                                      ? Icons.check
                                      : Icons.copy_outlined,
                                  size: 15,
                                  color: _skillCopied
                                      ? const Color(0xFF73C991)
                                      : null,
                                ),
                                label: Text(
                                  _skillCopied ? 'Copied' : 'Copy SKILL.md',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              ElevatedButton.icon(
                                key: const Key('hsm_about_download_skill'),
                                onPressed: () => unawaited(_downloadSkill()),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF2F5874),
                                  foregroundColor: const Color(0xFFF4F7FA),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.download_outlined,
                                  size: 15,
                                ),
                                label: const Text(
                                  'Download SKILL.md',
                                  style: TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: const BoxDecoration(
                color: Color(0xFF141518),
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(10),
                ),
                border: Border(top: BorderSide(color: Color(0xFF282C34))),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    key: const Key('hsm_about_close_button'),
                    onPressed: () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xFFBAC4D4),
                    ),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

final class _AboutLinkTile extends StatelessWidget {
  final _AboutLink link;
  final VoidCallback onTap;

  const _AboutLinkTile({required this.link, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: Key('hsm_about_link_${link.keySuffix}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFF141518),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFF2B303A)),
        ),
        child: Row(
          children: [
            Icon(link.icon, size: 16, color: const Color(0xFF56D4C0)),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    link.title,
                    style: const TextStyle(
                      fontSize: 12.2,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFE5EAF2),
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    link.url,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontFamily: 'HsmMono',
                      fontSize: 10.6,
                      color: Color(0xFF7EB4E2),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.open_in_new, size: 14, color: Color(0xFF8B95A6)),
          ],
        ),
      ),
    );
  }
}
