## 1.1.0

 - **FIX**(export,studio): omit default local kind, publicize hooks, and fix private type imports. ([da81b228](https://github.com/jtmcdole/hsm_doc/commit/da81b228d820345aa0afdf6b0ccb5ecd153345f27c43d9c3374aeb36d439ab31))
 - **FEAT**(studio,export): add client-side Dart <-> .hsm.yaml round-trip via package:dartpad. ([5b2dc9fe](https://github.com/jtmcdole/hsm_doc/commit/5b2dc9fe34d36cbd726aa3be1b648b2e232451c6525927f74b9e297dba499fe7))

## 1.0.0

Version 1.0.0 adds `HsmYamlExtension` on `MachineBlueprint` allowing you to export a `.hsm.yaml` representation of your `hierarchical_state_machine` blueprint for rendering to SVG, PNG, or live editing in [hsm_studio](https://jtmcdole.github.io/hsm_studio/).

### Features

- Add `HsmYamlEncoder` and `HsmYamlExtension.toHsmYaml()` for serializing `hierarchical_state_machine` `^4.0.0` `MachineBlueprint` trees (composite, parallel, choice, junction, fork, join, final, terminate, `entryPoints`, `exitPoints`, `after` timers, `completion`, `defer`, `local`/`external` transitions, and shallow/deep history defaults) into clean `.hsm.yaml` syntax.
- Add `BlueprintExporter`, `PortMachineBlueprintExportX`, and `writeHsmYaml` to convert blueprints directly into `HsmDocument`, `.hsm.yaml`, `PositionedScene`, and standalone SVG.
- Add `HsmBlueprintCompiler` to compile `.hsm.yaml` documents back into real `hierarchical_state_machine` 4.0 `MachineBlueprint` instances for full UML/PSSM semantic verification.
- Add `HsmSymbolLinter` and `StudioAnalyzer` for exhaustive declared-symbol validation (`events`, `guards`, `actions`), cross-document case and edit-distance typo detection, and unhandled `defer` warnings mapped to YAML source spans.
