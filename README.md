# hsm-doc

Blender-inspired statechart layout, S-curve corridor routing, SVG rendering, and interactive web viewer for hierarchical and parallel state machines.

## Packages

- [`packages/hsm_diagram`](packages/hsm_diagram): Pure-Dart `.hsm.yaml` parser (`checked_yaml` + `json_serializable`), semantic validator, `PositionedScene` IR, LR layout engine, 1D-tracked S-curve and corridor router, standalone dark-mode SVG encoder, and `hsm` CLI.
- [`packages/hsm_blueprint_export`](packages/hsm_blueprint_export): Pure-Dart exporter converting `hierarchical_state_machine` (`^4.1.0`) `PortMachineBlueprint` trees to `HsmDocument`, `.hsm.yaml`, `PositionedScene`, and SVG.
- [`apps/hsm_studio`](apps/hsm_studio): Flutter Web interactive viewer with live YAML editing, compound PSSM chain hover highlighting, click-to-collapse cards, and SVG/PNG export.
- **AI Agent Skill ([`SKILL.md`](https://github.com/jtmcdole/hierarchical-state-machine.dart/blob/main/skills/hierarchical-state-machine-statecharts/SKILL.md))**: Bundled in `package:hierarchical_state_machine` (`^4.1.0`) to teach coding agents HSM 4.x statechart design, pseudostates, and PSSM execution order. Install via:
  ```sh
  dart run skills@ get -p hierarchical_state_machine
  ```
  Run `dart run tool/sync_hsm_skill.dart` after upgrading `hierarchical_state_machine` to refresh HSM Studio's embedded copy.

See [`DESIGN.md`](DESIGN.md) for visual card anatomy, IR primitives, and lane-routing rules.

## Quickstart

Resolve workspace dependencies from the repository root:

```sh
flutter pub get
```

Validate and render the golden `DeploymentWorkflow` fixture with the pure-Dart CLI:

```sh
dart run --package=hsm_diagram hsm validate examples/deployment_workflow.hsm.yaml
dart run --package=hsm_diagram hsm render examples/deployment_workflow.hsm.yaml -o deployment_workflow.svg
```

Run tests across all three packages:

```sh
(cd packages/hsm_diagram && dart test)
(cd packages/hsm_blueprint_export && dart test)
(cd apps/hsm_studio && flutter test)
```

Build the Flutter Web app for static hosting (such as GitHub Pages):

```sh
dart run tool/setup_dartpad_assets.dart
(cd apps/hsm_studio && flutter build web --release)
```

### Client-Side Dart Import Assets (`package:dartpad`)

`hsm_studio` executes pasted Dart `MachineBlueprint` snippets completely client-side via the Dart Stable WebAssembly worker (`package:dartpad`). Runtime worker assets are gitignored under `apps/hsm_studio/web/dartpad/` and provisioned deterministically via:

```sh
dart run tool/setup_dartpad_assets.dart
```

The tool downloads the Dart Stable `dartpad.zip` bundle from `storage.googleapis.com/dart-archive`, validates its SHA-256 checksum and `version.json`, extracts the console runtime (`worker.wasm`, `worker.js`, `sdk.tar`, `sandbox.js`, `sandbox_runtime.js`, `dart_sdk.js`, `version.json`), and writes `apps/hsm_studio/web/dartpad/manifest.json`. Add `dart run tool/setup_dartpad_assets.dart` before `flutter build web --release` in any GitHub Pages or static hosting deploy workflow (or pass `--mirror-base=<url>` to fetch from a mirror).
