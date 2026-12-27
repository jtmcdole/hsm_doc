# hsm_diagram

Pure-Dart `.hsm.yaml` statechart parser, semantic validator, Blender-style LR/TB layout engine, 1D-tracked S-curve corridor router, standalone dark-mode SVG renderer, and CLI.

Try live interactive editing and SVG/PNG export in [HSM Studio](https://jtmcdole.github.io/hsm_studio/).

## Features

- **Declarative `.hsm.yaml` AST**: Parses composite states, orthogonal parallel regions, `choice`, `junction`, `fork`, `join`, `final`, and `terminate` pseudostates, `entryPoints`/`exitPoints`, `[H]`/`[H*]` history defaults, `after` timers, `completion`, `defer`, and `internal`/`local`/`external` transitions.
- **LR & TB Layout (`SceneLayouter`)**: Grid-aligned card sizing and ranking in both left-to-right (`lr`) and top-to-bottom (`tb`) directions while preserving West-in / East-out socket polarity.
- **Corridor S-Curve Router**: 1D interval track allocation, local obstacle corridors, top/bottom loopback splitting, C1 corner fillets, and dotless inline `[guard] / action` wire pills.
- **Standalone SVG & Shared IR**: Encodes self-contained dark-mode SVG (`SvgEncoder`) with inline geometric vector icons and exposes `PositionedScene` for custom renderers such as Flutter `CustomPainter`.
- **1:1 Source Span Index (`SourceSpanIndex`)**: Maps every rendered card, row, port, and wire back to its exact `.hsm.yaml` line and offset span.
- **Pure-Dart CLI (`hsm`)**: Validate and render `.hsm.yaml` files directly from the command line or stdin.

## Installation

```sh
dart pub add hsm_diagram
```

## Quickstart

```dart
import 'dart:io';

import 'package:hsm_diagram/hsm_diagram.dart';

const _sampleYaml = '''
machine: TrafficLight
initial: red
states:
  red:
    after:
      30s: green
  green:
    after:
      25s: yellow
  yellow:
    after:
      5s: red
''';

void main() {
  final document = parseHsmYaml(_sampleYaml);
  final diagnostics = const HsmValidator().validate(document);
  if (diagnostics.isNotEmpty) {
    for (final issue in diagnostics) {
      stderr.writeln(issue.message);
    }
    return;
  }

  final scene = const SceneLayouter().layout(document);
  final svg = const SvgEncoder().encode(scene);
  stdout.writeln(
    'Rendered ${scene.cards.length} cards and ${scene.wires.length} wires '
    '(${svg.length} bytes).',
  );
}
```

## CLI Usage

Validate an `.hsm.yaml` machine:

```sh
dart run hsm_diagram:hsm validate workflow.hsm.yaml
```

Render an `.hsm.yaml` machine to standalone SVG (left-to-right or top-to-bottom):

```sh
dart run hsm_diagram:hsm render workflow.hsm.yaml -o workflow.svg
dart run hsm_diagram:hsm render workflow.hsm.yaml -d tb -o workflow_tb.svg
```

See [example/main.dart](https://github.com/jtmcdole/hsm_doc/blob/main/packages/hsm_diagram/example/main.dart) for a complete runnable example covering composite border ports, `lr` and `tb` layout, and SVG encoding.

## Links

- Interactive web studio: [https://jtmcdole.github.io/hsm_studio/](https://jtmcdole.github.io/hsm_studio/)
- Source repository: [https://github.com/jtmcdole/hsm_doc](https://github.com/jtmcdole/hsm_doc)
- Issue tracker: [https://github.com/jtmcdole/hsm_doc/issues](https://github.com/jtmcdole/hsm_doc/issues)
