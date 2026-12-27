import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'src/data/export_service.dart';
import 'src/data/sample_repository.dart';
import 'src/data/studio_storage.dart';
import 'src/view/editor_theme.dart';
import 'src/view/studio_page.dart';
import 'src/viewmodel/studio_view_model.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  unawaited(StudioHighlighter.ensureYamlLoaded());
  final viewModel = StudioViewModel(
    samples: const SampleRepository(),
    exportService: createFileExportService(),
    storage: createStudioStorage(),
  );
  unawaited(viewModel.bootstrap());
  runApp(HsmStudioApp(viewModel: viewModel));
}

/// Root Flutter application for the interactive HSM Studio web & desktop IDE.
final class HsmStudioApp extends StatelessWidget {
  /// ViewModel injected into [StudioPage].
  final StudioViewModel viewModel;

  /// Creates an [HsmStudioApp].
  const HsmStudioApp({super.key, required this.viewModel});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'HSM Studio',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(
        useMaterial3: true,
      ).copyWith(scaffoldBackgroundColor: const Color(0xFF18191C)),
      home: StudioPage(viewModel: viewModel),
    );
  }
}
