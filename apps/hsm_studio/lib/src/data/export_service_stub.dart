import 'dart:typed_data';

import 'export_service.dart';

/// Non-web fallback [FileExportService] used in VM tests and desktop stubs.
final class _StubFileExportService implements FileExportService {
  const _StubFileExportService();

  @override
  Future<void> downloadBytes({
    required String filename,
    required Uint8List bytes,
    required String mimeType,
  }) async {}
}

/// Instantiates the stub export service for non-browser platforms.
FileExportService createExportService() => const _StubFileExportService();
