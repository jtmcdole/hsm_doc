import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hsm_studio/src/data/export_service.dart';
import 'package:hsm_studio/src/data/hsm_skill_source.dart';
import 'package:hsm_studio/src/data/sample_repository.dart';
import 'package:hsm_studio/src/data/studio_storage_stub.dart';
import 'package:hsm_studio/src/view/about_dialog.dart';
import 'package:hsm_studio/src/view/scene_canvas_view.dart';
import 'package:hsm_studio/src/view/studio_page.dart';
import 'package:hsm_studio/src/viewmodel/studio_view_model.dart';
import 'package:material_ui/material_ui.dart';

final class _RecordingExportService implements FileExportService {
  final List<({String filename, Uint8List bytes, String mimeType})> downloads =
      [];

  @override
  Future<void> downloadBytes({
    required String filename,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    downloads.add((filename: filename, bytes: bytes, mimeType: mimeType));
  }

  @override
  Future<void> copyPngToClipboard(
    Future<Uint8List> Function() encodePng,
  ) async {
    await encodePng();
  }
}

void main() {
  test(
    'kHsmAgentSkillMarkdown stays byte-identical to package:hierarchical_state_machine SKILL.md',
    () {
      final packageRoot = _resolveHsmPackageRoot();
      final skillFile = File(
        '${packageRoot.path}/skills/hierarchical-state-machine-statecharts/SKILL.md',
      );
      expect(
        skillFile.existsSync(),
        isTrue,
        reason: 'Missing ${skillFile.path}',
      );
      expect(kHsmAgentSkillMarkdown, skillFile.readAsStringSync());
      expect(
        kHsmAgentSkillMarkdown,
        contains('name: hierarchical-state-machine-statecharts'),
      );
    },
  );

  group('About / Learn More dialog', () {
    testWidgets(
      'opens from StudioPage toolbar, renders pub.dev and GitHub links, and copies/downloads SKILL.md',
      (tester) async {
        tester.view.physicalSize = const Size(1440, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final exporter = _RecordingExportService();
        final copied = <String>[];
        final viewport = CanvasViewportController();
        final viewModel = StudioViewModel(
          samples: const SampleRepository(),
          exportService: exporter,
          storage: MemoryStudioStorage(),
          clipboardWriter: (text) async => copied.add(text),
        );
        addTearDown(() {
          viewport.dispose();
          viewModel.dispose();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: StudioPage(
              viewModel: viewModel,
              viewportController: viewport,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('hsm_about_button')));
        await tester.pumpAndSettle();

        expect(find.byKey(const Key('hsm_about_dialog')), findsOneWidget);
        expect(find.text('About HSM Studio'), findsOneWidget);
        expect(
          find.text('https://pub.dev/packages/hierarchical_state_machine'),
          findsOneWidget,
        );
        expect(
          find.text(
            'https://github.com/jtmcdole/hierarchical-state-machine.dart',
          ),
          findsOneWidget,
        );
        expect(
          find.text('https://github.com/jtmcdole/hsm-doc'),
          findsOneWidget,
        );
        expect(
          find.text('https://pub.dev/packages/hsm_diagram'),
          findsOneWidget,
        );
        expect(
          find.text('https://pub.dev/packages/hsm_blueprint_export'),
          findsOneWidget,
        );
        expect(find.text('AI Agent Skill (SKILL.md)'), findsOneWidget);
        expect(
          find.text(StudioViewModel.agentSkillInstallCommand),
          findsOneWidget,
        );
        expect(find.text(kHsmAgentSkillGithubUrl), findsOneWidget);

        // Copy install CLI command button copies official skills@ command.
        await tester.ensureVisible(
          find.byKey(const Key('hsm_about_copy_skill_cli')),
        );
        await tester.tap(find.byKey(const Key('hsm_about_copy_skill_cli')));
        await tester.pumpAndSettle();
        expect(copied, [StudioViewModel.agentSkillInstallCommand]);
        expect(
          find.descendant(
            of: find.byType(SnackBar),
            matching: find.text('Copied install command to clipboard'),
          ),
          findsOneWidget,
        );

        // Copy SKILL.md button copies exact bundled SKILL.md and shows feedback.
        await tester.ensureVisible(
          find.byKey(const Key('hsm_about_copy_skill')),
        );
        await tester.tap(find.byKey(const Key('hsm_about_copy_skill')));
        await tester.pumpAndSettle();
        expect(copied, hasLength(2));
        expect(copied.last, kHsmAgentSkillMarkdown);
        expect(find.text('Copied SKILL.md to clipboard'), findsOneWidget);

        // Download SKILL.md button triggers markdown download.
        await tester.ensureVisible(
          find.byKey(const Key('hsm_about_download_skill')),
        );
        await tester.tap(find.byKey(const Key('hsm_about_download_skill')));
        await tester.pumpAndSettle();
        expect(exporter.downloads, hasLength(1));
        expect(exporter.downloads.single.filename, 'SKILL.md');
        expect(
          utf8.decode(exporter.downloads.single.bytes),
          kHsmAgentSkillMarkdown,
        );

        // Close dialog cleanly.
        await tester.tap(find.byKey(const Key('hsm_about_close_button')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('hsm_about_dialog')), findsNothing);
      },
    );

    testWidgets('invokes external URL opener when clicking package links', (
      tester,
    ) async {
      final exporter = _RecordingExportService();
      final openedUrls = <String>[];
      final viewModel = StudioViewModel(
        samples: const SampleRepository(),
        exportService: exporter,
        storage: MemoryStudioStorage(),
        clipboardWriter: (_) async {},
      );
      addTearDown(viewModel.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => AboutStudioDialog.show(
                  context,
                  viewModel: viewModel,
                  onOpenUrl: openedUrls.add,
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('hsm_about_link_hsm_pub')));
      await tester.tap(find.byKey(const Key('hsm_about_link_hsm_github')));
      await tester.tap(find.byKey(const Key('hsm_about_link_hsm_doc_github')));
      await tester.ensureVisible(
        find.byKey(const Key('hsm_about_link_skill_github')),
      );
      await tester.tap(find.byKey(const Key('hsm_about_link_skill_github')));
      await tester.pump();

      expect(openedUrls, [
        'https://pub.dev/packages/hierarchical_state_machine',
        'https://github.com/jtmcdole/hierarchical-state-machine.dart',
        'https://github.com/jtmcdole/hsm-doc',
        kHsmAgentSkillGithubUrl,
      ]);
    });
  });
}

Directory _resolveHsmPackageRoot() {
  var dir = Directory.current.absolute;
  while (true) {
    final configFile = File('${dir.path}/.dart_tool/package_config.json');
    if (configFile.existsSync()) {
      final decoded = jsonDecode(configFile.readAsStringSync());
      if (decoded is Map<String, Object?>) {
        final packages = decoded['packages'];
        if (packages is List<Object?>) {
          for (final entry in packages) {
            if (entry is Map<String, Object?> &&
                entry['name'] == 'hierarchical_state_machine') {
              final rootUri = entry['rootUri'];
              if (rootUri is String && rootUri.isNotEmpty) {
                return Directory.fromUri(configFile.uri.resolve(rootUri));
              }
            }
          }
        }
      }
      break;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  throw StateError(
    'Could not locate hierarchical_state_machine in .dart_tool/package_config.json',
  );
}
