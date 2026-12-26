# hsm-doc

Blender-inspired statechart layout, S-curve corridor routing, SVG rendering, and interactive web viewer for hierarchical and parallel state machines.

## Packages

- [`packages/hsm_diagram`](packages/hsm_diagram): Pure-Dart `.hsm.yaml` parser (`checked_yaml` + `json_serializable`), semantic validator, `PositionedScene` IR, LR layout engine, 1D-tracked S-curve and corridor router, standalone dark-mode SVG encoder, and `hsm` CLI.
- [`packages/hsm_blueprint_export`](packages/hsm_blueprint_export): Pure-Dart exporter converting `hierarchical_state_machine` (`^4.0.0`) `PortMachineBlueprint` trees to `HsmDocument`, `.hsm.yaml`, `PositionedScene`, and SVG.
- [`apps/hsm_studio`](apps/hsm_studio): Flutter Web interactive viewer with live YAML editing, compound PSSM chain hover highlighting, click-to-collapse cards, and SVG/PNG export.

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
(cd apps/hsm_studio && flutter build web --release)
```
