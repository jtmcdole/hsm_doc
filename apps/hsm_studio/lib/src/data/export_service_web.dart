import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'export_service.dart';

/// Browser implementation that triggers a client-side file download via Blob.
final class _WebFileExportService implements FileExportService {
  const _WebFileExportService();

  @override
  Future<void> downloadBytes({
    required String filename,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    final blob = web.Blob(
      [bytes.toJS].toJS,
      web.BlobPropertyBag(type: mimeType),
    );
    final url = web.URL.createObjectURL(blob);
    try {
      final anchor =
          web.document.createElement('a') as web.HTMLAnchorElement
            ..href = url
            ..download = filename
            ..style.display = 'none';
      web.document.body?.appendChild(anchor);
      anchor.click();
      anchor.remove();
    } finally {
      web.URL.revokeObjectURL(url);
    }
  }
}

/// Instantiates the browser file download export service.
FileExportService createExportService() => const _WebFileExportService();
