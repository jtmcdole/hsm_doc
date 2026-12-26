import 'dart:typed_data';

import 'export_service_stub.dart'
    if (dart.library.js_interop) 'export_service_web.dart'
    as platform;

/// Stateless service for exporting generated SVG or PNG files to the user.
abstract interface class FileExportService {
  /// Downloads or saves [bytes] under [filename] with the given [mimeType].
  Future<void> downloadBytes({
    required String filename,
    required Uint8List bytes,
    required String mimeType,
  });
}

/// Creates the platform-appropriate [FileExportService].
FileExportService createFileExportService() => platform.createExportService();
