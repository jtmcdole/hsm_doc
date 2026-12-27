import 'dart:typed_data';

import 'export_service_stub.dart'
    if (dart.library.js_interop) 'export_service_web.dart'
    as platform;

/// Exception thrown when writing an image to the system clipboard fails or is
/// blocked by browser permissions/context restrictions.
final class ClipboardExportException implements Exception {
  /// Human-readable error message suitable for snackbar feedback.
  final String message;

  /// Creates a [ClipboardExportException].
  const ClipboardExportException(this.message);

  @override
  String toString() => message;
}

/// Stateless service for exporting generated SVG or PNG files to the user and
/// copying rendered PNG diagrams to the system clipboard.
abstract interface class FileExportService {
  /// Downloads or saves [bytes] under [filename] with the given [mimeType].
  Future<void> downloadBytes({
    required String filename,
    required Uint8List bytes,
    required String mimeType,
  });

  /// Copies PNG bytes produced by [encodePng] to the system clipboard.
  ///
  /// Accepts a lazy async producer rather than pre-encoded bytes so browsers
  /// (Safari/WebKit and Chromium) can invoke `navigator.clipboard.write` with
  /// a `Promise<Blob>` synchronously inside the user-activation gesture.
  Future<void> copyPngToClipboard(Future<Uint8List> Function() encodePng);
}

/// Creates the platform-appropriate [FileExportService].
FileExportService createFileExportService() => platform.createExportService();
