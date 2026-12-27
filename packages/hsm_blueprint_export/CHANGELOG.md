## 1.0.0

Version 1.0.0 adds `HsmYamlExtension` on `MachineBlueprint` allowing you to export a `.hsm.yaml` representation of your `hierarchical_state_machine` blueprint for rendering to SVG, PNG, or live editing in [hsm_studio](https://jtmcdole.github.io/hsm_studio/).

### Features

- Add `HsmYamlEncoder` and `HsmYamlExtension.toHsmYaml()` for serializing `hierarchical_state_machine` `^4.0.0` `MachineBlueprint` trees (composite, parallel, choice, junction, fork, join, final, terminate, `entryPoints`, `exitPoints`, `after` timers, `completion`, `defer`, `local`/`external` transitions, and shallow/deep history defaults) into clean `.hsm.yaml` syntax.
- Add `BlueprintExporter`, `PortMachineBlueprintExportX`, and `writeHsmYaml` to convert blueprints directly into `HsmDocument`, `.hsm.yaml`, `PositionedScene`, and standalone SVG.
- Add `HsmBlueprintCompiler` to compile `.hsm.yaml` documents back into real `hierarchical_state_machine` 4.0 `MachineBlueprint` instances for full UML/PSSM semantic verification.
- Add `HsmSymbolLinter` and `StudioAnalyzer` for exhaustive declared-symbol validation (`events`, `guards`, `actions`), cross-document case and edit-distance typo detection, and unhandled `defer` warnings mapped to YAML source spans.
