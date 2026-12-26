import 'dart:io' as io;
import 'dart:typed_data';

/// Compresses [input] bytes using `dart:io`'s native [io.gzip] codec.
Future<Uint8List> gzipCompress(Uint8List input) async =>
    Uint8List.fromList(io.gzip.encode(input));

/// Decompresses [input] bytes using `dart:io`'s native [io.gzip] codec.
Future<Uint8List> gzipDecompress(Uint8List input) async =>
    Uint8List.fromList(io.gzip.decode(input));
