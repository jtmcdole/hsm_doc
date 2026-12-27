import 'dart:typed_data';

/// Unsupported fallback GZip compression implementation.
Future<Uint8List> gzipCompress(Uint8List input) => throw UnsupportedError(
  'GZip compression is not supported on this platform.',
);

/// Unsupported fallback GZip decompression implementation.
Future<Uint8List> gzipDecompress(Uint8List input) => throw UnsupportedError(
  'GZip decompression is not supported on this platform.',
);
