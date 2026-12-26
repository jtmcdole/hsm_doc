import 'dart:convert';
import 'dart:typed_data';

import 'gzip_codec_stub.dart'
    if (dart.library.js_interop) 'gzip_codec_web.dart'
    if (dart.library.io) 'gzip_codec_io.dart'
    as impl;

/// Prefix identifying gzip-compressed share link fragments (`#code=...`).
const shareHashPrefix = 'code=';

/// Compresses [input] bytes using platform-native GZip.
Future<Uint8List> gzipCompress(Uint8List input) => impl.gzipCompress(input);

/// Decompresses GZip-encoded [input] bytes using platform-native GZip.
Future<Uint8List> gzipDecompress(Uint8List input) => impl.gzipDecompress(input);

/// Encodes [yamlText] as an unpadded `code=<base64url-gzip>` URL fragment.
Future<String> encodeShareFragment(String yamlText) async {
  final raw = Uint8List.fromList(utf8.encode(yamlText));
  final compressed = await gzipCompress(raw);
  final encoded = base64Url.encode(compressed).replaceAll('=', '');
  return '$shareHashPrefix$encoded';
}

/// Decodes a `#code=<base64url-gzip>` or `code=<base64url-gzip>` fragment back
/// into `.hsm.yaml` text, returning `null` if the fragment is absent or invalid.
Future<String?> decodeShareFragment(String? hashOrFragment) async {
  if (hashOrFragment == null || hashOrFragment.isEmpty) return null;
  final stripped = hashOrFragment.startsWith('#')
      ? hashOrFragment.substring(1)
      : hashOrFragment;
  if (!stripped.startsWith(shareHashPrefix)) return null;
  final payload = stripped.substring(shareHashPrefix.length).trim();
  if (payload.isEmpty) return null;
  try {
    final normalized = base64Url.normalize(payload);
    final compressed = Uint8List.fromList(base64Url.decode(normalized));
    final raw = await gzipDecompress(compressed);
    return utf8.decode(raw);
  } on Object {
    return null;
  }
}
