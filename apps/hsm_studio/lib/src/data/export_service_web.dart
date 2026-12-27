import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'export_service.dart';

/// Browser implementation that triggers client-side downloads via Blob and
/// copies PNG diagrams to the clipboard via `navigator.clipboard.write`.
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
      final anchor = web.document.createElement('a') as web.HTMLAnchorElement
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

  @override
  Future<void> copyPngToClipboard(
    Future<Uint8List> Function() encodePng,
  ) async {
    final navObj = web.window.navigator as JSObject;
    final clipboardAny = navObj['clipboard'];
    if (clipboardAny == null || clipboardAny.isUndefinedOrNull) {
      throw const ClipboardExportException(
        'Clipboard image export requires a secure context (HTTPS or localhost). '
        'Use Download PNG instead.',
      );
    }
    final clipboardObj = clipboardAny as JSObject;
    if (!clipboardObj.has('write') || !globalContext.has('ClipboardItem')) {
      throw const ClipboardExportException(
        'This browser does not support copying PNG images to the clipboard. '
        'Use Download PNG instead.',
      );
    }

    // Start PNG encoding once and pass a JSPromise<Blob> synchronously into
    // ClipboardItem so Safari/WebKit and Chromium preserve user activation.
    Object? encodeFailure;
    Future<Uint8List>? pendingBytes;
    Future<Uint8List> getBytes() => pendingBytes ??= () async {
      try {
        return await encodePng();
      } on Object catch (e) {
        encodeFailure = e;
        rethrow;
      }
    }();

    final blobFuture = getBytes().then(
      (bytes) =>
          web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: 'image/png')),
    );

    final clipboard = clipboardObj as web.Clipboard;
    try {
      final promiseItems = JSObject();
      promiseItems['image/png'] = blobFuture.toJS;
      final item = web.ClipboardItem(promiseItems);
      await clipboard.write([item].toJS).toDart;
      return;
    } on Object catch (promiseError) {
      if (encodeFailure != null) {
        throw ClipboardExportException(
          'Failed to rasterize diagram PNG: $encodeFailure',
        );
      }
      // Fallback for browsers that only accept a resolved Blob in ClipboardItem.
      try {
        final blob = await blobFuture;
        final resolvedItems = JSObject();
        resolvedItems['image/png'] = blob;
        final fallbackItem = web.ClipboardItem(resolvedItems);
        await clipboard.write([fallbackItem].toJS).toDart;
        return;
      } on Object catch (fallbackError) {
        if (encodeFailure != null) {
          throw ClipboardExportException(
            'Failed to rasterize diagram PNG: $encodeFailure',
          );
        }
        throw ClipboardExportException(
          _friendlyClipboardError(promiseError, fallbackError),
        );
      }
    }
  }

  String _friendlyClipboardError(Object primary, Object fallback) {
    final detail = '$fallback'.isNotEmpty ? '$fallback' : '$primary';
    if (detail.contains('NotAllowedError') ||
        detail.contains('SecurityError') ||
        detail.contains('permission')) {
      return 'Browser blocked clipboard image access. '
          'Allow clipboard permissions or use Download PNG.';
    }
    return 'Could not copy PNG to clipboard ($detail). Use Download PNG instead.';
  }
}

/// Instantiates the browser file download and clipboard export service.
FileExportService createExportService() => const _WebFileExportService();
