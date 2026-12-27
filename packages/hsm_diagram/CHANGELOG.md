## 1.0.1

 - **FIX**(diagram,studio): move composite trigger trays to top and route cross-boundary wires around obstacles. ([b390c034](https://github.com/jtmcdole/hsm_doc/commit/b390c03460d8521ef3bad772dffdca80cd4dc238dd96afedb32051f014b65797))

## 1.0.0

Version 1.0.0 is the initial release of `hsm_diagram`, a pure-Dart `.hsm.yaml` statechart parser, semantic validator, Blender-style LR/TB layout and S-curve corridor router, standalone SVG renderer, and CLI.

### Features

- Add typed `.hsm.yaml` AST models (`HsmDocument`, `StateNode`, `TransitionSpec`, `AfterSpec`, `BorderSpec`, and `HistoryDefaultSpec`) parsed via `checked_yaml` and `json_serializable`.
- Add `SourceSpanIndex` for 1:1 YAML source-span indexing across states, lifecycle rows, transitions, border ports, history defaults, and symbol occurrences.
- Add `HsmValidator` for diagram schema and semantic validation of targets, ports, history defaults, parallel regions, and pseudostates.
- Add `SceneLayouter` producing a renderer-agnostic `PositionedScene` IR supporting both left-to-right (`lr`) and top-to-bottom (`tb`) layout directions, composite and parallel containers, orthogonal region bands, stepped multi-branch `EntryPoint` pills, border-mounted synchronizing `ExitPoint` barriers, and `[H]` / `[H*]` history sockets.
- Add `WireRouter` and `TbWireRouter` with 1D interval track allocation, local obstacle corridors, top/bottom loopback splitting, C1 corner fillets, inline guard/action wire pills, and distinct visual routing for `internal`, `local`, and `external` transitions.
- Add `SvgEncoder` and inline geometric `vectorIconPrimitives` for crisp standalone dark-mode SVG output without external font or icon dependencies.

### CLI

- Add the pure-Dart `hsm` executable (`validate` and `render` commands with `-d`/`--direction <lr|tb>` and `-o`/`--output`).
