# hsm_blueprint_export

Pure-Dart bridge converting [`hierarchical_state_machine`](https://pub.dev/packages/hierarchical_state_machine) `^4.0.0` blueprints into `.hsm.yaml`, [`hsm_diagram`](https://pub.dev/packages/hsm_diagram) ASTs, positioned scenes, and standalone SVG diagrams, with live HSM 4.0 semantic compilation and symbol-typo linting.

Try interactive editing and live SVG/PNG export in [HSM Studio](https://jtmcdole.github.io/hsm_studio/).

## Features

- **`MachineBlueprint.toHsmYaml()`**: Serialize composite, parallel, choice, junction, fork, join, final, and terminate blueprints (including `entryPoints`, `exitPoints`, `after` timers, `completion`, `defer`, `local` transitions, and shallow/deep history defaults) into `.hsm.yaml`.
- **Direct SVG & Scene Export**: Convert `PortMachineBlueprint` trees to `HsmDocument`, `PositionedScene`, or SVG via `BlueprintExporter` and `PortMachineBlueprintExportX`.
- **Live HSM 4.0 Validation (`HsmBlueprintCompiler`)**: Re-compile `.hsm.yaml` documents into real `hierarchical_state_machine` blueprints to surface full UML/PSSM structural errors.
- **Symbol & Typo Linting (`HsmSymbolLinter` / `StudioAnalyzer`)**: Validate declared `events`, `guards`, and `actions` manifests, detect case-only or edit-distance-1 symbol typos, and flag unhandled `defer` events with exact YAML source spans.

## Installation

```sh
dart pub add hsm_blueprint_export
```

## Quickstart

```dart
import 'dart:io';

import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hsm_blueprint_export/hsm_blueprint_export.dart';

enum AppState { root, idle, running, done }

enum AppEvent { start, finish }

void main() {
  final blueprint = MachineBlueprint<AppState, AppEvent>(
    name: 'SimpleWorker',
    root: .composite(
      id: .root,
      initial: .idle,
      children: [
        .composite(id: .idle, on: {.start: .to(target: .running)}),
        .composite(id: .running, on: {.finish: .to(target: .done)}),
        .finish(id: .done),
      ],
    ),
  );

  // Export the Dart blueprint to .hsm.yaml.
  final yaml = blueprint.toHsmYaml();
  stdout.writeln(yaml);

  // Validate and re-compile the YAML against HSM 4.0 semantics.
  final analysis = const StudioAnalyzer().analyze(yaml);
  stdout.writeln('Diagnostics: ${analysis.diagnostics.length}');
}
```

See [example/main.dart](https://github.com/jtmcdole/hsm_doc/blob/main/packages/hsm_blueprint_export/example/main.dart) for a complete example with composite border ports, timers, choice branches, and SVG generation.

## Links

- Interactive web studio: [https://jtmcdole.github.io/hsm_studio/](https://jtmcdole.github.io/hsm_studio/)
- Source repository: [https://github.com/jtmcdole/hsm_doc](https://github.com/jtmcdole/hsm_doc)
- Issue tracker: [https://github.com/jtmcdole/hsm_doc/issues](https://github.com/jtmcdole/hsm_doc/issues)
