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

import 'dart:async';

import 'package:dartpad/dartpad.dart';
import 'package:web/web.dart' as web;

import 'dart_blueprint_importer.dart';
import 'dart_blueprint_preprocessor.dart';
import 'hsm_yaml_shim_source.dart';

const _sandboxPubspecYaml = '''
name: hsm_import_sandbox
publish_to: none
environment:
  sdk: ^3.10.0
dependencies:
  hierarchical_state_machine: ^4.0.0
''';

final class _WebDartBlueprintImporter implements DartBlueprintImporter {
  final Uri _assetBaseUrl;
  final Uri? _pubHostedUrl;
  final DartBlueprintPreprocessor _preprocessor =
      const DartBlueprintPreprocessor();

  DartPadSdk? _sdk;
  DartPad? _worker;
  Workspace? _workspace;
  _WorkerLspClient? _lsp;
  String? _dartVersion;
  Future<void>? _initFuture;
  web.HTMLDivElement? _sandboxHost;

  _WebDartBlueprintImporter({Uri? assetBaseUrl, Uri? pubHostedUrl})
    : _assetBaseUrl = assetBaseUrl ?? _resolveMetaAssetBaseUrl(),
      _pubHostedUrl = pubHostedUrl ?? _resolveMetaPubHostedUrl();

  static Uri _resolveMetaAssetBaseUrl() {
    final meta = web.document.querySelector(
      'meta[name="dartpad-asset-base-url"]',
    );
    final content = meta?.getAttribute('content')?.trim();
    if (content != null && content.isNotEmpty) {
      return Uri.base.resolve(content);
    }
    return Uri.base.resolve('dartpad/');
  }

  static Uri? _resolveMetaPubHostedUrl() {
    final meta = web.document.querySelector(
      'meta[name="dartpad-pub-hosted-url"]',
    );
    final content = meta?.getAttribute('content')?.trim();
    if (content != null && content.isNotEmpty) {
      return Uri.parse(content);
    }
    return null;
  }

  @override
  bool get isSupported => true;

  @override
  bool get isInitialized => _workspace != null;

  Future<void> _ensureInitialized(
    DartImportProgressCallback? onProgress,
  ) async {
    if (_workspace != null) return;
    if (_initFuture case final pending?) {
      await pending;
      return;
    }

    final init = _initializeInternal(onProgress);
    _initFuture = init;
    try {
      await init;
    } catch (_) {
      _initFuture = null;
      await _resetWorker();
      rethrow;
    }
  }

  Future<void> _initializeInternal(
    DartImportProgressCallback? onProgress,
  ) async {
    onProgress?.call('Loading Dart Stable Wasm worker ($_assetBaseUrl)...');
    final sdk = DartPadSdk(assetBaseUrl: _assetBaseUrl);
    final worker = await sdk.dedicatedWorker(pubHostedUrl: _pubHostedUrl);
    final version = await worker.version();

    onProgress?.call(
      'Dart ${version.dartVersion} ready — resolving hierarchical_state_machine ^4.0.0...',
    );
    final ws = await worker.createWorkspace();
    await ws.writeFileFromText('pubspec.yaml', _sandboxPubspecYaml);
    await ws.writeFileFromText('lib/__hsm_yaml_shim.dart', kHsmYamlShimSource);
    await ws.writeFileFromText(
      'lib/__hsm_harness.dart',
      kHsmWorkerHarnessSource,
    );
    await ws.writeFileFromText(
      'lib/__stubs.dart',
      "part of '__user_blueprint.dart';\n",
    );
    await ws.writeFileFromText(
      'lib/__user_blueprint.dart',
      "import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';\n"
          "part '__stubs.dart';\n"
          "MachineBlueprint<dynamic, dynamic> hsmResolveUserBlueprint() =>\n"
          "    throw UnimplementedError();\n",
    );
    await ws.writeFileFromText(
      'bin/__extract.dart',
      kHsmWorkerExtractMainSource,
    );
    await ws.pub(command: 'get');

    onProgress?.call('Starting Dart Language Server...');
    final ls = await ws.startLanguageServer();
    final lsp = _WorkerLspClient(ls, workspaceFolder: ws.workspaceFolder);
    await lsp.initialize();

    _sdk = sdk;
    _worker = worker;
    _workspace = ws;
    _lsp = lsp;
    _dartVersion = version.dartVersion;
  }

  web.HTMLDivElement _ensureSandboxHost() {
    if (_sandboxHost case final existing?) return existing;
    final host = web.HTMLDivElement()
      ..id = 'hsm-dartpad-sandbox-host'
      ..style.display = 'none';
    web.document.body?.appendChild(host);
    _sandboxHost = host;
    return host;
  }

  @override
  Future<DartBlueprintImportResult> importDart(
    String dartSource, {
    DartImportProgressCallback? onProgress,
  }) async {
    final PreparedDartImport prepared;
    try {
      prepared = _preprocessor.prepare(dartSource);
    } on FormatException catch (e) {
      return DartBlueprintImportResult(yaml: null, diagnostics: [e.message]);
    }

    try {
      await _ensureInitialized(onProgress);
    } on Object catch (e) {
      return DartBlueprintImportResult(
        yaml: null,
        diagnostics: [
          'Failed to initialize local DartPad Wasm worker at $_assetBaseUrl.',
          'Run `dart run tool/setup_dartpad_assets.dart` to provision '
              'apps/hsm_studio/web/dartpad/ assets.',
          '$e',
        ],
      );
    }

    final ws = _workspace!;
    final lsp = _lsp!;

    // Pass 1: analyze user blueprint with empty stubs via Dart LSP.
    onProgress?.call('Analyzing Dart blueprint (Pass 1)...');
    await ws.writeFileFromText(
      'lib/__user_blueprint.dart',
      prepared.userLibrarySource,
    );
    await ws.writeFileFromText('lib/__stubs.dart', prepared.initialStubsSource);
    final pass1Errors = await lsp.analyze(
      userCode: prepared.userLibrarySource,
      stubsCode: prepared.initialStubsSource,
    );

    String? appliedStubs;
    if (pass1Errors.isNotEmpty) {
      final stubs = _preprocessor.synthesizePass2Stubs(
        prepared: prepared,
        errorLog: pass1Errors.join('\n'),
      );
      if (stubs == null) {
        return DartBlueprintImportResult(
          yaml: null,
          diagnostics: pass1Errors,
          dartVersion: _dartVersion,
        );
      }

      // Pass 2: write synthesized missing enum/symbol stubs & re-analyze.
      onProgress?.call('Synthesizing missing enum/symbol stubs (Pass 2)...');
      appliedStubs = stubs;
      await ws.writeFileFromText('lib/__stubs.dart', stubs);
      final pass2Errors = await lsp.analyze(
        userCode: prepared.userLibrarySource,
        stubsCode: stubs,
      );
      if (pass2Errors.isNotEmpty) {
        return DartBlueprintImportResult(
          yaml: null,
          diagnostics: pass2Errors,
          synthesizedStubs: stubs,
          dartVersion: _dartVersion,
        );
      }
    }

    // Compile & execute inside the console sandbox now that analysis is clean.
    onProgress?.call('Compiling & executing blueprint.toHsmYaml()...');
    final execution = await _executeExtract(ws);
    if (execution.yaml != null) {
      return DartBlueprintImportResult(
        yaml: execution.yaml,
        synthesizedStubs: appliedStubs,
        dartVersion: _dartVersion,
      );
    }
    return DartBlueprintImportResult(
      yaml: null,
      diagnostics: execution.errors,
      synthesizedStubs: appliedStubs,
      dartVersion: _dartVersion,
    );
  }

  Future<({String? yaml, List<String> errors})> _executeExtract(
    Workspace ws,
  ) async {
    final host = _ensureSandboxHost();
    SandboxedIframe? iframe;
    Sandbox? sandbox;
    StreamSubscription<({ConsoleLevel level, String message})>? sub;
    try {
      iframe = await _sdk!.createSandboxedIframe(host);
      sandbox = await ws.connectSandboxedIframe(iframe.port);

      final output = StringBuffer();
      final runtimeErrors = <String>[];
      final captured = Completer<String>();

      sub = sandbox.console.listen((entry) {
        if (entry.level == .error) {
          runtimeErrors.add(entry.message);
        }
        output.writeln(entry.message);
        if (!captured.isCompleted) {
          final maybeYaml = _preprocessor.extractYamlFromConsole('$output');
          if (maybeYaml != null) {
            captured.complete(maybeYaml);
          }
        }
      });

      await sandbox.run('bin/__extract.dart', mode: 'console');

      final yaml = await captured.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => _preprocessor.extractYamlFromConsole('$output') ?? '',
      );
      if (yaml.trim().isNotEmpty) {
        return (yaml: yaml, errors: const <String>[]);
      }
      return (
        yaml: null,
        errors: runtimeErrors.isNotEmpty
            ? runtimeErrors
            : [
                'Sandbox finished without printing `.hsm.yaml` output.',
                if ('$output'.trim().isNotEmpty) '$output'.trim(),
              ],
      );
    } on CompilationFailedException catch (e) {
      return (yaml: null, errors: _formatCompilationError(e));
    } on DartPadException catch (e) {
      return (yaml: null, errors: ['DartPad worker error: ${e.message}']);
    } on Object catch (e) {
      return (yaml: null, errors: ['Unexpected import error: $e']);
    } finally {
      await sub?.cancel();
      await sandbox?.close();
      await iframe?.close();
    }
  }

  List<String> _formatCompilationError(CompilationFailedException error) {
    final lines = <String>[];
    final data = error.data;
    if (data is Map<Object?, Object?>) {
      final log = data['log'] ?? data['errors'] ?? data['message'];
      if (log is String && log.trim().isNotEmpty) {
        lines.addAll(
          log.split('\n').map((l) => l.trimRight()).where((l) => l.isNotEmpty),
        );
      } else if (log is List<Object?>) {
        for (final item in log) {
          lines.add('$item');
        }
      }
    } else if (data is String && data.trim().isNotEmpty) {
      lines.addAll(
        data.split('\n').map((l) => l.trimRight()).where((l) => l.isNotEmpty),
      );
    }
    if (lines.isEmpty) {
      lines.addAll(
        error.message
            .split('\n')
            .map((l) => l.trimRight())
            .where((l) => l.isNotEmpty),
      );
    }
    return lines;
  }

  Future<void> _resetWorker() async {
    final lsp = _lsp;
    final ws = _workspace;
    final worker = _worker;
    _lsp = null;
    _workspace = null;
    _worker = null;
    _sdk = null;
    _dartVersion = null;
    try {
      await lsp?.close();
    } on Object {
      // Ignore cleanup failures during reset.
    }
    try {
      await ws?.close();
    } on Object {
      // Ignore cleanup failures during reset.
    }
    try {
      await worker?.close();
    } on Object {
      // Ignore cleanup failures during reset.
    }
  }

  @override
  Future<void> dispose() async {
    _initFuture = null;
    await _resetWorker();
    _sandboxHost?.remove();
    _sandboxHost = null;
  }
}

/// Minimal JSON-RPC 2.0 LSP client over [LanguageServer.languageServerChannel]
/// for fast Pass-1 and Pass-2 Dart static analysis inside the WebWorker.
final class _WorkerLspClient {
  final LanguageServer _server;
  final String _workspaceFolder;

  int _nextId = 1;
  int _docVersion = 0;
  final Set<String> _openedUris = {};
  final Map<int, Completer<Map<String, Object?>>> _pending = {};
  final Map<String, List<String>> _latestErrorsByUri = {};
  final Map<String, int> _latestVersionByUri = {};
  final List<void Function()> _diagnosticListeners = [];
  StreamSubscription<Object?>? _sub;

  _WorkerLspClient(this._server, {required this._workspaceFolder}) {
    _sub = _server.languageServerChannel.stream.listen(_onMessage);
  }

  String _fileUri(String relativePath) {
    final folder = _workspaceFolder.endsWith('/')
        ? _workspaceFolder.substring(0, _workspaceFolder.length - 1)
        : _workspaceFolder;
    return 'file://$folder/$relativePath';
  }

  Future<void> initialize() async {
    final rootUri = 'file://$_workspaceFolder';
    await _sendRequest('initialize', {
      'processId': null,
      'rootUri': rootUri,
      'capabilities': {
        'textDocument': {
          'publishDiagnostics': {'versionSupport': true},
        },
        'workspace': {'workspaceFolders': true},
      },
      'workspaceFolders': [
        {'uri': rootUri, 'name': 'hsm_import_sandbox'},
      ],
    });
    _sendNotification('initialized', const <String, Object?>{});
  }

  /// Syncs `lib/__stubs.dart` and `lib/__user_blueprint.dart` to the Dart
  /// analysis server and returns formatted error diagnostics (severity == 1).
  Future<List<String>> analyze({
    required String userCode,
    required String stubsCode,
  }) async {
    final userUri = _fileUri('lib/__user_blueprint.dart');
    final stubsUri = _fileUri('lib/__stubs.dart');
    final targetVersion = ++_docVersion;

    _syncDocument(stubsUri, stubsCode, targetVersion);
    _syncDocument(userUri, userCode, targetVersion);

    // Wait for `publishDiagnostics` matching `targetVersion` on `userUri`.
    await _waitForVersion(userUri, targetVersion);
    // Allow a brief microtask/frame tick for `stubsUri` diagnostics if any.
    await Future<void>.delayed(const Duration(milliseconds: 25));

    return [...?_latestErrorsByUri[userUri], ...?_latestErrorsByUri[stubsUri]];
  }

  void _syncDocument(String uri, String text, int version) {
    if (_openedUris.add(uri)) {
      _sendNotification('textDocument/didOpen', {
        'textDocument': {
          'uri': uri,
          'languageId': 'dart',
          'version': version,
          'text': text,
        },
      });
    } else {
      _sendNotification('textDocument/didChange', {
        'textDocument': {'uri': uri, 'version': version},
        'contentChanges': [
          {'text': text},
        ],
      });
    }
  }

  Future<void> _waitForVersion(String uri, int targetVersion) async {
    if ((_latestVersionByUri[uri] ?? -1) >= targetVersion) return;

    final completer = Completer<void>();
    void check() {
      if (!completer.isCompleted &&
          (_latestVersionByUri[uri] ?? -1) >= targetVersion) {
        completer.complete();
      }
    }

    _diagnosticListeners.add(check);
    try {
      // Also send a cheap documentSymbol request to act as an analysis barrier
      // in case the server elides a duplicate empty publishDiagnostics event.
      final barrier = _sendRequest('textDocument/documentSymbol', {
        'textDocument': {'uri': uri},
      }).then((_) => Future<void>.delayed(const Duration(milliseconds: 80)));

      await Future.any<void>([
        completer.future,
        barrier,
      ]).timeout(const Duration(seconds: 20), onTimeout: () {});
    } finally {
      _diagnosticListeners.remove(check);
    }
  }

  Future<Map<String, Object?>> _sendRequest(
    String method,
    Map<String, Object?> params,
  ) {
    final id = _nextId++;
    final completer = Completer<Map<String, Object?>>();
    _pending[id] = completer;
    _server.languageServerChannel.sink.add({
      'jsonrpc': '2.0',
      'id': id,
      'method': method,
      'params': params,
    });
    return completer.future;
  }

  void _sendNotification(String method, Map<String, Object?> params) {
    _server.languageServerChannel.sink.add({
      'jsonrpc': '2.0',
      'method': method,
      'params': params,
    });
  }

  void _onMessage(Object? raw) {
    if (raw is! Map<Object?, Object?>) return;
    final id = raw['id'];
    final method = raw['method'];

    // Server-to-client request: reply with empty success so server never stalls.
    if (id != null && method is String) {
      _server.languageServerChannel.sink.add({
        'jsonrpc': '2.0',
        'id': id,
        'result': null,
      });
      return;
    }

    // Response to our request.
    if (id is num) {
      final completer = _pending.remove(id.toInt());
      if (completer != null && !completer.isCompleted) {
        completer.complete(raw.cast<String, Object?>());
      }
      return;
    }

    // Server notification.
    if (method == 'textDocument/publishDiagnostics') {
      final params = raw['params'];
      if (params is! Map<Object?, Object?>) return;
      final uri = params['uri'];
      if (uri is! String) return;
      final version = params['version'];
      final rawDiags = params['diagnostics'];
      final errors = <String>[];
      if (rawDiags is List<Object?>) {
        for (final item in rawDiags) {
          if (item is! Map<Object?, Object?>) continue;
          final severity = (item['severity'] as num?)?.toInt() ?? 1;
          if (severity != 1) continue; // Only error-level diagnostics.
          final msg = item['message'] as String? ?? 'Analyzer error';
          final range = item['range'] as Map<Object?, Object?>?;
          final start = range?['start'] as Map<Object?, Object?>?;
          final line = ((start?['line'] as num?)?.toInt() ?? 0) + 1;
          final col = ((start?['character'] as num?)?.toInt() ?? 0) + 1;
          final shortFile = uri.split('/').last;
          errors.add('$shortFile:$line:$col: $msg');
        }
      }
      _latestErrorsByUri[uri] = errors;
      if (version is num) {
        _latestVersionByUri[uri] = version.toInt();
      } else {
        _latestVersionByUri[uri] = _docVersion;
      }
      for (final listener in List<void Function()>.of(_diagnosticListeners)) {
        listener();
      }
    }
  }

  Future<void> close() async {
    await _sub?.cancel();
    _sub = null;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.complete(const <String, Object?>{});
    }
    _pending.clear();
    await _server.close();
  }
}

/// Creates the browser-backed [DartBlueprintImporter].
DartBlueprintImporter createImporter({Uri? assetBaseUrl, Uri? pubHostedUrl}) =>
    _WebDartBlueprintImporter(
      assetBaseUrl: assetBaseUrl,
      pubHostedUrl: pubHostedUrl,
    );
