import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Compresses [input] bytes using browser-native `CompressionStream('gzip')`.
Future<Uint8List> gzipCompress(Uint8List input) async {
  final blob = web.Blob([input.toJS].toJS);
  final stream = blob.stream().pipeThrough(
    web.CompressionStream('gzip') as web.ReadableWritablePair,
  );
  final buffer = await web.Response(stream).arrayBuffer().toDart;
  return buffer.toDart.asUint8List();
}

/// Decompresses [input] bytes using browser-native
/// `DecompressionStream('gzip')`.
Future<Uint8List> gzipDecompress(Uint8List input) async {
  final blob = web.Blob([input.toJS].toJS);
  final stream = blob.stream().pipeThrough(
    web.DecompressionStream('gzip') as web.ReadableWritablePair,
  );
  final buffer = await web.Response(stream).arrayBuffer().toDart;
  return buffer.toDart.asUint8List();
}
