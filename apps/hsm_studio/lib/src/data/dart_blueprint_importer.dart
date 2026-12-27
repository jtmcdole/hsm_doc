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

import 'dart_blueprint_importer_stub.dart'
    if (dart.library.js_interop) 'dart_blueprint_importer_web.dart'
    as platform;

/// Exception thrown when a pasted Dart blueprint still has analyzer errors
/// after stub synthesis, preventing broken code from reaching DDC compilation.
final class BlueprintImportException implements Exception {
  /// Exact Dart analyzer error messages (including `file:line:col`).
  final List<String> diagnostics;

  /// Synthesized stub declarations attempted in `lib/__user_blueprint.dart`, if
  /// any.
  final String? synthesizedStubs;

  /// Dart SDK version reported by the loaded `worker.wasm` runtime, if known.
  final String? dartVersion;

  /// Creates a [BlueprintImportException].
  const BlueprintImportException({
    required this.diagnostics,
    this.synthesizedStubs,
    this.dartVersion,
  });

  @override
  String toString() {
    final buf = StringBuffer('BlueprintImportException: ');
    if (diagnostics.isEmpty) {
      buf.write('Dart blueprint analysis failed.');
    } else {
      buf.writeln('Dart blueprint analysis failed with errors:');
      for (final diag in diagnostics) {
        buf.writeln('  $diag');
      }
    }
    if (synthesizedStubs case final stubs? when stubs.trim().isNotEmpty) {
      buf.writeln('Synthesized stubs:');
      buf.write(stubs.trim());
    }
    return '$buf';
  }
}

/// Result of importing pasted Dart `MachineBlueprint` code via the client-side
/// `package:dartpad` WebAssembly worker.
final class DartBlueprintImportResult {
  /// Extracted `.hsm.yaml` document when import succeeded, or `null` on error.
  final String? yaml;

  /// Compiler or runtime diagnostics formatted for display in the Import modal.
  final List<String> diagnostics;

  /// Non-blocking warnings surfaced after a successful import (for example,
  /// when placeholder composite states were synthesized for missing builder
  /// methods).
  final List<String> warnings;

  /// Names of missing state builder helpers for which placeholder states were
  /// synthesized during preprocessing.
  final List<String> missingBuilders;

  /// Synthesized stub code emitted during Pass 1/2 (empty when none needed).
  final String? synthesizedStubs;

  /// Dart SDK version reported by the loaded `worker.wasm` runtime, if known.
  final String? dartVersion;

  /// Creates a [DartBlueprintImportResult].
  const DartBlueprintImportResult({
    required this.yaml,
    this.diagnostics = const [],
    this.warnings = const [],
    this.missingBuilders = const [],
    this.synthesizedStubs,
    this.dartVersion,
  });

  /// Whether extraction produced a non-empty `.hsm.yaml` document.
  bool get isSuccess => yaml != null && yaml!.trim().isNotEmpty;
}

/// Callback reporting human-readable progress stages during lazy worker boot,
/// `pub get`, compilation, and sandbox execution.
typedef DartImportProgressCallback = void Function(String stage);

/// Client-side service that compiles and executes pasted Dart `MachineBlueprint`
/// snippets inside `package:dartpad`'s WebAssembly worker and returns `.hsm.yaml`.
abstract interface class DartBlueprintImporter {
  /// Whether this platform supports the in-browser `package:dartpad` worker.
  bool get isSupported;

  /// Whether the lazy-loaded WebWorker and workspace have already warmed up.
  bool get isInitialized;

  /// Compiles and runs [dartSource], returning extracted `.hsm.yaml` or
  /// structured compiler diagnostics.
  Future<DartBlueprintImportResult> importDart(
    String dartSource, {
    DartImportProgressCallback? onProgress,
  });

  /// Releases the underlying WebWorker and sandbox container.
  Future<void> dispose();
}

/// Creates the platform-appropriate [DartBlueprintImporter].
DartBlueprintImporter createDartBlueprintImporter({
  Uri? assetBaseUrl,
  Uri? pubHostedUrl,
}) => platform.createImporter(
  assetBaseUrl: assetBaseUrl,
  pubHostedUrl: pubHostedUrl,
);
