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

/// Syncs `skills/hierarchical-state-machine-statecharts/SKILL.md` from the
/// resolved `package:hierarchical_state_machine` archive in
/// `.dart_tool/package_config.json` into
/// `apps/hsm_studio/lib/src/data/hsm_skill_source.dart`.
///
/// Run from the workspace root after upgrading `hierarchical_state_machine`:
/// ```sh
/// dart run tool/sync_hsm_skill.dart
/// ```
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

const String _kPackageName = 'hierarchical_state_machine';
const String _kSkillRelativePath =
    'skills/hierarchical-state-machine-statecharts/SKILL.md';
const String _kOutputRelativePath =
    'apps/hsm_studio/lib/src/data/hsm_skill_source.dart';

void main(List<String> args) {
  final workspaceRoot = _findWorkspaceRoot(Directory.current);
  final packageConfigFile = File(
    p.join(workspaceRoot.path, '.dart_tool', 'package_config.json'),
  );
  if (!packageConfigFile.existsSync()) {
    stderr.writeln(
      'Missing ${packageConfigFile.path}. Run `flutter pub get` first.',
    );
    exitCode = 1;
    return;
  }

  final packageRoot = _resolvePackageRoot(packageConfigFile, _kPackageName);
  if (packageRoot == null) {
    stderr.writeln(
      'Could not find `$_kPackageName` in ${packageConfigFile.path}. '
      'Run `flutter pub upgrade $_kPackageName` first.',
    );
    exitCode = 1;
    return;
  }

  final skillFile = File(p.join(packageRoot.path, _kSkillRelativePath));
  if (!skillFile.existsSync()) {
    stderr.writeln(
      'Missing bundled skill at ${skillFile.path}. '
      'Ensure `$_kPackageName` is ^4.1.0 or newer.',
    );
    exitCode = 1;
    return;
  }

  final skillMarkdown = skillFile.readAsStringSync();
  final outputFile = File(p.join(workspaceRoot.path, _kOutputRelativePath));
  outputFile.writeAsStringSync(_renderDartSource(skillMarkdown));

  stdout.writeln(
    'Synced ${skillMarkdown.length} bytes from ${skillFile.path}\n'
    '    -> ${outputFile.path}',
  );
}

Directory _findWorkspaceRoot(Directory start) {
  var dir = start.absolute;
  while (true) {
    final config = File(p.join(dir.path, '.dart_tool', 'package_config.json'));
    final targetDir = Directory(p.join(dir.path, 'apps', 'hsm_studio'));
    if (config.existsSync() && targetDir.existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) {
      throw StateError(
        'Could not locate hsm-doc workspace root containing '
        '.dart_tool/package_config.json and apps/hsm_studio.',
      );
    }
    dir = parent;
  }
}

Directory? _resolvePackageRoot(File packageConfigFile, String packageName) {
  final decoded = jsonDecode(packageConfigFile.readAsStringSync());
  if (decoded is! Map<String, Object?>) return null;
  final packages = decoded['packages'];
  if (packages is! List<Object?>) return null;
  for (final entry in packages) {
    if (entry is Map<String, Object?> && entry['name'] == packageName) {
      final rootUri = entry['rootUri'];
      if (rootUri is String && rootUri.isNotEmpty) {
        return Directory.fromUri(packageConfigFile.uri.resolve(rootUri));
      }
    }
  }
  return null;
}

String _renderDartSource(String markdown) {
  final String literal;
  if (!markdown.contains("'''")) {
    literal = "r'''\n$markdown'''";
  } else if (!markdown.contains('"""')) {
    literal = 'r"""\n$markdown"""';
  } else {
    literal = jsonEncode(markdown);
  }

  return '''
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

// GENERATED FILE — DO NOT EDIT BY HAND.
// Regenerate after upgrading `hierarchical_state_machine`:
//   dart run tool/sync_hsm_skill.dart

/// Bundled copy of
/// `package:hierarchical_state_machine`'s
/// `skills/hierarchical-state-machine-statecharts/SKILL.md` embedded as a
/// compile-time constant so Flutter Web (`--wasm` and JS) can copy and
/// download it without cross-directory asset path issues.
///
/// Verified byte-identical to the resolved `hierarchical_state_machine`
/// package's `SKILL.md` by `apps/hsm_studio/test/about_dialog_test.dart`.
const String kHsmAgentSkillMarkdown = $literal;
''';
}
