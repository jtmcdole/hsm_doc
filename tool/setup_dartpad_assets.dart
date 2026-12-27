// Copyright 2026 Google LLC
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//      http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

/// Downloads, verifies, and extracts the Dart Stable `package:dartpad`
/// WebAssembly worker bundle into `apps/hsm_studio/web/dartpad/`.
///
/// Usage:
/// ```sh
/// dart run tool/setup_dartpad_assets.dart
/// dart run tool/setup_dartpad_assets.dart --version=3.14.5 --force
/// ```
library;

import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

const _defaultArchiveBase =
    'https://storage.googleapis.com/dart-archive/channels';

const _requiredRuntimeFiles = [
  'worker.wasm',
  'worker.js',
  'sdk.tar',
  'sandbox.js',
  'sandbox_runtime.js',
  'dart_sdk.js',
  'devtools.html',
  'version.json',
];

Future<void> main(List<String> arguments) async {
  final parser = _buildArgParser();
  final ArgResults args;
  try {
    args = parser.parse(arguments);
  } on FormatException catch (e) {
    stderr.writeln('Error: ${e.message}\n');
    stderr.writeln(parser.usage);
    exitCode = 64;
    return;
  }

  if (args.flag('help')) {
    stdout.writeln(
      'Downloads and mirrors the Dart Stable package:dartpad Wasm worker '
      'assets for hsm_studio.\n',
    );
    stdout.writeln(parser.usage);
    return;
  }

  final channel = args.option('channel')!;
  final requestedVersion = args.option('version')!;
  final outputOption = args.option('output')!;
  final mirrorBase = args.option('mirror-base');
  final force = args.flag('force');
  final includeDevtools = args.flag('include-devtools');
  final includeSourcemaps = args.flag('include-sourcemaps');

  final repoRoot = Directory.fromUri(Platform.script.resolve('..')).path;
  final outputDir = Directory(
    p.isAbsolute(outputOption)
        ? outputOption
        : p.normalize(p.join(repoRoot, outputOption)),
  );

  final client = HttpClient()..userAgent = 'hsm-studio-dartpad-setup/1.0';
  try {
    final resolved = await _resolveRelease(
      client,
      archiveBase: mirrorBase ?? _defaultArchiveBase,
      channel: channel,
      version: requestedVersion,
    );

    stdout.writeln(
      'Target DartPad SDK: dart $channel ${resolved.version} '
      '(rev ${resolved.revision.substring(0, 10)})',
    );

    if (!force &&
        await _isExistingValid(
          outputDir,
          expectedVersion: resolved.version,
          includeDevtools: includeDevtools,
          includeSourcemaps: includeSourcemaps,
        )) {
      stdout.writeln(
        'Assets already up to date and checksum-verified at ${outputDir.path}',
      );
      _printSummaryTable(outputDir);
      return;
    }

    await _downloadVerifyAndExtract(
      client,
      resolved: resolved,
      outputDir: outputDir,
      includeDevtools: includeDevtools,
      includeSourcemaps: includeSourcemaps,
    );
  } finally {
    client.close(force: true);
  }
}

ArgParser _buildArgParser() => ArgParser()
  ..addFlag(
    'help',
    abbr: 'h',
    negatable: false,
    help: 'Print this usage information.',
  )
  ..addOption(
    'channel',
    abbr: 'c',
    allowed: ['stable', 'beta', 'dev'],
    defaultsTo: 'stable',
    help: 'Dart SDK release channel (Dart-only console worker bundle).',
  )
  ..addOption(
    'version',
    defaultsTo: 'latest',
    valueHelp: 'semver|latest',
    help: 'Promoted Dart SDK version to fetch (defaults to latest stable).',
  )
  ..addOption(
    'output',
    abbr: 'o',
    defaultsTo: 'apps/hsm_studio/web/dartpad',
    valueHelp: 'dir',
    help: 'Destination directory for extracted worker assets.',
  )
  ..addOption(
    'mirror-base',
    valueHelp: 'url',
    help:
        'Optional base URL mirroring dart-archive/channels (e.g. for CI or '
        'self-hosted mirrors).',
  )
  ..addFlag(
    'force',
    abbr: 'f',
    negatable: false,
    help: 'Re-download and re-extract even if manifest.json matches.',
  )
  ..addFlag(
    'include-devtools',
    negatable: false,
    help: 'Also extract the embedded DevTools bundle (~95 MB).',
  )
  ..addFlag(
    'include-sourcemaps',
    negatable: false,
    help: 'Also extract .map source map files (~12 MB).',
  );

final class _ResolvedRelease {
  final String channel;
  final String version;
  final String revision;
  final Uri zipUrl;
  final Uri sha256Url;

  const _ResolvedRelease({
    required this.channel,
    required this.version,
    required this.revision,
    required this.zipUrl,
    required this.sha256Url,
  });
}

Future<_ResolvedRelease> _resolveRelease(
  HttpClient client, {
  required String archiveBase,
  required String channel,
  required String version,
}) async {
  final trimmedBase = archiveBase.endsWith('/')
      ? archiveBase.substring(0, archiveBase.length - 1)
      : archiveBase;
  final versionMetaUrl = Uri.parse(
    '$trimmedBase/$channel/release/$version/VERSION',
  );
  final metaText = await _fetchText(client, versionMetaUrl);
  final meta = jsonDecode(metaText);
  if (meta is! Map<String, Object?>) {
    throw StateError('Invalid VERSION JSON from $versionMetaUrl');
  }
  final resolvedVersion = meta['version'];
  final resolvedRevision = meta['revision'];
  if (resolvedVersion is! String || resolvedVersion.isEmpty) {
    throw StateError('Missing "version" in $versionMetaUrl');
  }
  if (resolvedRevision is! String || resolvedRevision.isEmpty) {
    throw StateError('Missing "revision" in $versionMetaUrl');
  }

  final releaseBase = '$trimmedBase/$channel/release/$resolvedVersion/dartpad';
  return _ResolvedRelease(
    channel: channel,
    version: resolvedVersion,
    revision: resolvedRevision,
    zipUrl: Uri.parse('$releaseBase/dartpad.zip'),
    sha256Url: Uri.parse('$releaseBase/dartpad.zip.sha256sum'),
  );
}

Future<bool> _isExistingValid(
  Directory outputDir, {
  required String expectedVersion,
  required bool includeDevtools,
  required bool includeSourcemaps,
}) async {
  final manifestFile = File(p.join(outputDir.path, 'manifest.json'));
  if (!manifestFile.existsSync()) return false;

  try {
    final decoded = jsonDecode(await manifestFile.readAsString());
    if (decoded is! Map<String, Object?>) return false;
    if (decoded['dartVersion'] != expectedVersion) return false;
    if (decoded['includeDevtools'] != includeDevtools) return false;
    if (decoded['includeSourcemaps'] != includeSourcemaps) return false;

    final files = decoded['files'];
    if (files is! Map<String, Object?> || files.isEmpty) return false;

    for (final req in _requiredRuntimeFiles) {
      if (!files.containsKey(req)) return false;
    }

    for (final MapEntry(:key, :value) in files.entries) {
      if (value is! Map<String, Object?>) return false;
      final expectedBytes = value['bytes'];
      final expectedSha = value['sha256'];
      if (expectedBytes is! int || expectedSha is! String) return false;
      final file = File(p.join(outputDir.path, key));
      if (!file.existsSync()) return false;
      if (file.lengthSync() != expectedBytes) return false;
      final actualSha = await _sha256File(file);
      if (actualSha != expectedSha) return false;
    }
    return true;
  } on Object {
    return false;
  }
}

Future<void> _downloadVerifyAndExtract(
  HttpClient client, {
  required _ResolvedRelease resolved,
  required Directory outputDir,
  required bool includeDevtools,
  required bool includeSourcemaps,
}) async {
  final tempDir = await Directory.systemTemp.createTemp('hsm_dartpad_setup_');
  try {
    final expectedArchiveSha = await _fetchExpectedSha256(
      client,
      resolved.sha256Url,
    );
    final zipFile = File(p.join(tempDir.path, 'dartpad.zip'));

    stdout.writeln('Downloading ${resolved.zipUrl}...');
    final actualArchiveSha = await _downloadFileWithSha256(
      client,
      resolved.zipUrl,
      zipFile,
    );

    if (expectedArchiveSha != null && actualArchiveSha != expectedArchiveSha) {
      throw StateError(
        'SHA-256 mismatch for ${resolved.zipUrl}:\n'
        '  expected: $expectedArchiveSha\n'
        '  actual:   $actualArchiveSha',
      );
    }
    stdout.writeln(
      'Verified archive SHA-256: $actualArchiveSha '
      '(${_formatSize(zipFile.lengthSync())})',
    );

    final extractDir = Directory(p.join(tempDir.path, 'extracted'))
      ..createSync(recursive: true);
    await _extractZip(zipFile.path, extractDir.path);

    final extractedRoot = Directory(p.join(extractDir.path, 'dartpad'));
    if (!extractedRoot.existsSync()) {
      throw StateError(
        'Expected top-level "dartpad/" folder inside ${resolved.zipUrl}.',
      );
    }

    final versionMeta = _validateVersionJson(
      File(p.join(extractedRoot.path, 'version.json')),
      expectedVersion: resolved.version,
    );

    for (final req in _requiredRuntimeFiles) {
      final f = File(p.join(extractedRoot.path, req));
      if (!f.existsSync()) {
        throw StateError('Missing required DartPad asset "$req" in archive.');
      }
    }

    final stagingOut = Directory(p.join(tempDir.path, 'staged_out'))
      ..createSync(recursive: true);
    final fileEntries = <String, Map<String, Object>>{};

    final sourceFiles =
        extractedRoot.listSync(recursive: true).whereType<File>().toList()
          ..sort((a, b) => a.path.compareTo(b.path));

    for (final srcFile in sourceFiles) {
      final rel = p.posix.joinAll(
        p.split(p.relative(srcFile.path, from: extractedRoot.path)),
      );
      if (!includeDevtools && rel.startsWith('devtools/')) continue;
      if (!includeSourcemaps && rel.endsWith('.map')) continue;

      final destFile = File(p.join(stagingOut.path, rel));
      destFile.parent.createSync(recursive: true);
      srcFile.copySync(destFile.path);
      fileEntries[rel] = {
        'bytes': destFile.lengthSync(),
        'sha256': await _sha256File(destFile),
      };
    }

    final manifest = <String, Object>{
      'schemaVersion': 1,
      'channel': resolved.channel,
      'dartVersion': versionMeta.dartVersion,
      'dartRevision': versionMeta.dartRevision,
      'workerProtocolMajor': versionMeta.workerProtocolMajor,
      'workerProtocolMinor': versionMeta.workerProtocolMinor,
      'modes': versionMeta.modes,
      'sourceUrl': resolved.zipUrl.toString(),
      'archiveSha256': actualArchiveSha,
      'includeDevtools': includeDevtools,
      'includeSourcemaps': includeSourcemaps,
      'files': fileEntries,
    };
    const encoder = JsonEncoder.withIndent('  ');
    File(
      p.join(stagingOut.path, 'manifest.json'),
    ).writeAsStringSync('${encoder.convert(manifest)}\n');

    if (outputDir.existsSync()) {
      outputDir.deleteSync(recursive: true);
    }
    outputDir.parent.createSync(recursive: true);
    await _copyDirectory(stagingOut, outputDir);

    stdout.writeln(
      'Extracted DartPad SDK ${versionMeta.dartVersion} to ${outputDir.path}',
    );
    _printSummaryTable(outputDir);
  } finally {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  }
}

({
  String dartVersion,
  String dartRevision,
  int workerProtocolMajor,
  int workerProtocolMinor,
  List<String> modes,
})
_validateVersionJson(File versionFile, {required String expectedVersion}) {
  if (!versionFile.existsSync()) {
    throw StateError('Missing version.json at ${versionFile.path}');
  }
  final decoded = jsonDecode(versionFile.readAsStringSync());
  if (decoded is! Map<String, Object?>) {
    throw StateError('Invalid version.json format');
  }
  final dartVersion = decoded['dartVersion'];
  final dartRevision = decoded['dartRevision'];
  final major = decoded['workerProtocolMajor'];
  final minor = decoded['workerProtocolMinor'];
  final rawModes = decoded['modes'];
  if (dartVersion is! String || dartVersion.isEmpty) {
    throw StateError('Invalid dartVersion in version.json');
  }
  if (dartRevision is! String || dartRevision.isEmpty) {
    throw StateError('Invalid dartRevision in version.json');
  }
  if (major is! int || minor is! int) {
    throw StateError('Invalid workerProtocol version in version.json');
  }
  if (rawModes is! List<Object?> || !rawModes.contains('console')) {
    throw StateError('Expected "console" mode in version.json, got $rawModes');
  }
  if (expectedVersion != 'latest' && dartVersion != expectedVersion) {
    stderr.writeln(
      'Warning: version.json reports $dartVersion (expected $expectedVersion).',
    );
  }
  return (
    dartVersion: dartVersion,
    dartRevision: dartRevision,
    workerProtocolMajor: major,
    workerProtocolMinor: minor,
    modes: [for (final m in rawModes) '$m'],
  );
}

Future<String?> _fetchExpectedSha256(HttpClient client, Uri url) async {
  try {
    final text = await _fetchText(client, url);
    final match = RegExp(r'\b([0-9a-fA-F]{64})\b').firstMatch(text);
    return match?.group(1)?.toLowerCase();
  } on Object catch (e) {
    stderr.writeln('Warning: could not fetch $url ($e); skipping sum check.');
    return null;
  }
}

Future<String> _fetchText(HttpClient client, Uri url) async {
  final request = await client.getUrl(url);
  final response = await request.close();
  if (response.statusCode != HttpStatus.ok) {
    throw HttpException('HTTP ${response.statusCode} fetching $url', uri: url);
  }
  return response.transform(utf8.decoder).join();
}

Future<String> _downloadFileWithSha256(
  HttpClient client,
  Uri url,
  File destination,
) async {
  final request = await client.getUrl(url);
  final response = await request.close();
  if (response.statusCode != HttpStatus.ok) {
    throw HttpException(
      'HTTP ${response.statusCode} downloading $url',
      uri: url,
    );
  }

  Digest? digest;
  final digestSink = ChunkedConversionSink<Digest>.withCallback(
    (chunks) => digest = chunks.single,
  );
  final hasher = sha256.startChunkedConversion(digestSink);
  final fileSink = destination.openWrite();
  try {
    await for (final chunk in response) {
      fileSink.add(chunk);
      hasher.add(chunk);
    }
  } finally {
    await fileSink.flush();
    await fileSink.close();
  }
  hasher.close();
  return digest!.toString();
}

Future<String> _sha256File(File file) async {
  Digest? digest;
  final digestSink = ChunkedConversionSink<Digest>.withCallback(
    (chunks) => digest = chunks.single,
  );
  final hasher = sha256.startChunkedConversion(digestSink);
  await for (final chunk in file.openRead()) {
    hasher.add(chunk);
  }
  hasher.close();
  return digest!.toString();
}

Future<void> _extractZip(String zipPath, String destDir) async {
  final checkCmd = Platform.isWindows ? 'where' : 'which';
  final unzipCheck = await Process.run(checkCmd, ['unzip']);
  final ProcessResult result;
  if (unzipCheck.exitCode == 0) {
    result = await Process.run('unzip', ['-q', zipPath, '-d', destDir]);
  } else if (Platform.isWindows) {
    result = await Process.run('tar', ['-xf', zipPath, '-C', destDir]);
  } else {
    throw StateError(
      'Could not find "unzip" on PATH. Install unzip and retry.',
    );
  }
  if (result.exitCode != 0) {
    throw StateError(
      'Failed to extract $zipPath (exit ${result.exitCode}):\n'
      '${result.stdout}\n${result.stderr}',
    );
  }
}

Future<void> _copyDirectory(Directory source, Directory target) async {
  target.createSync(recursive: true);
  for (final entity in source.listSync(recursive: true)) {
    if (entity is File) {
      final rel = p.relative(entity.path, from: source.path);
      final dest = File(p.join(target.path, rel));
      dest.parent.createSync(recursive: true);
      entity.copySync(dest.path);
    }
  }
}

void _printSummaryTable(Directory outputDir) {
  final files = outputDir.listSync(recursive: true).whereType<File>().toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  var totalBytes = 0;
  stdout.writeln('\nExtracted DartPad worker assets:');
  for (final file in files) {
    final size = file.lengthSync();
    totalBytes += size;
    final rel = p.posix.joinAll(
      p.split(p.relative(file.path, from: outputDir.path)),
    );
    stdout.writeln(
      '  ${_formatSize(size).padLeft(8)}  ${size.toString().padLeft(10)} B  $rel',
    );
  }
  stdout.writeln(
    '  ${'--------'.padLeft(8)}  ${'----------'.padLeft(10)}    -----',
  );
  stdout.writeln(
    '  ${_formatSize(totalBytes).padLeft(8)}  '
    '${totalBytes.toString().padLeft(10)} B  '
    'TOTAL (${files.length} files)',
  );
}

String _formatSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
}
