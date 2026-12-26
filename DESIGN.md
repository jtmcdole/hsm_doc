# hsm-doc Design Specification

`hsm-doc` renders hierarchical and parallel state machines as dark-mode node graphs inspired by the Blender Shader Editor. A pure-Dart engine builds a positioned scene intermediate representation (IR). A standalone SVG encoder, a CLI tool, a `hierarchical_state_machine` exporter, and a Flutter Web viewer all consume that IR.

## 1. Workspace Layout

The repository is a Dart pub workspace split into three packages with strict dependency boundaries:

```text
hsm-doc/
├── analysis_options.yaml
├── pubspec.yaml                       # Root workspace manifest
├── DESIGN.md                          # Visual anatomy and lane-routing spec
├── examples/
│   └── deployment_workflow.hsm.yaml   # Golden fixture matching DeploymentWorkflow
├── packages/
│   ├── hsm_diagram/                   # Pure Dart: YAML AST, layout, router, SVG, CLI
│   │   ├── bin/hsm.dart
│   │   └── lib/src/
│   │       ├── model/                 # checked_yaml + json_serializable AST & validator
│   │       ├── scene/                 # PositionedScene IR & Blender color palette
│   │       ├── layout/                # Metric sizer, graph builder, LR ranker, placer
│   │       ├── routing/               # 1D track assigner & S-curve / corridor router
│   │       ├── svg/                   # Standalone dark-mode SVG encoder
│   │       └── cli/                   # CommandRunner<int> CLI implementation
│   └── hsm_blueprint_export/          # Pure Dart bridge for hierarchical_state_machine ^4.0.0
└── apps/
    └── hsm_studio/                    # Flutter Web interactive viewer & SVG/PNG exporter
```

`hsm_diagram` and `hsm_blueprint_export` have zero Flutter dependencies so the CLI compiles to a standalone native binary and runs in CI without a Flutter SDK. `hsm_studio` consumes the same `PositionedScene` IR via `CustomPainter` so SVG output and interactive canvas output stay identical.

## 2. YAML Document Schema (`.hsm.yaml`)

`.hsm.yaml` files parse through `checked_yaml` and `json_serializable` with `disallowUnrecognizedKeys: true` to report exact file line and column spans on schema errors.

Concise YAML shorthands map onto normalized AST classes:

- Bare string targets (`runPipeline: ready`) parse as a single `TransitionSpec(to: 'ready')`.
- Flow maps (`{ to: session, entry: warm, guard: ok, action: log }`) specify full transition attributes, including `kind: local | external` and `history: none | shallow | deep`.
- Lists under `on`, `entryPoints`, `exitPoints`, `completion`, `branches`, and `targets` represent multi-branch `.any([...])` transitions evaluated in declaration order.
- Empty map entries (`compileDefault:`) parse as leaf `StateNode` instances with default fields.
- Empty `entryPoints` entries (`start:`) parse as PSSM default-entry border pseudostates (`BorderSpec(isDefaultEntry: true)`).
- `after` accepts either a duration-keyed map (`30s: { to: idle }`) or a list of `{ duration: 30s, ... }` maps.
- Omitting `type` defaults a `StateNode` to `parallel` when `regions` is non-empty and `composite` otherwise.

After schema decoding, `HsmValidator` checks referential integrity. It verifies unique state IDs, valid descendant `initial` targets, declared border points, non-empty parallel regions, and valid pseudostate branch counts.

## 3. Blender Card Anatomy

Every state renders as a rounded dark card (`8px` radius) over a `#1b1d20` canvas with `20px` minor and `100px` major grid lines:

```text
  ●──►┌──────────────────────────────────────────────────┐
 (in) │ ▼ session                                  [H][H*]│  <- 30px colored header bar
      ├──────────────────────────────────────────────────┤
      │ ⚙ entry / enterSession                           │  <- #212327 lifecycle inset strip
      │ ⟳ do    / pollHeartbeat                          │
      │ ⤫ exit  / exitSession                            │
      │ ⏸ defer : refresh, sync                          │
      ├──────────────────────────────────────────────────┤
  ◈──►│ warm  / warmResume ──┐                           │  <- West EntryPoint sockets &
  ◈──►│ cold  [hasWarmCache]─┼─► ┌────────────┐          │     East ExitPoint sockets
      │                      │   │ cachedInit │───┐      │
      │   ┌──────────────────┼──►└────────────┘   │  ok  ├──►◈
      │   │                  │   ┌────────────┐   ├──────┤
      │   └─► fullInit       └──►│   ready    │───┘ abort├──►◈ (or tall █ pill if 2+ regions)
      │                          └────────────┘          │
      ├──────────────────────────────────────────────────┤
      │  internally:  PING  [isHealthy]  / sendPong      │  <- Internal row (no socket)
      │               SOFT_RESET  [ok]   / logReset     ◎├──► (hollow ring = local)
      │               AFTER 30s   [!pin] / onTimeout    ●├──► (filled dot  = external)
      └──────────────────────────────────────────────────┘
```

Visual conventions:

- Header bars use muted semantic colors. Composites use steel blue, leaves use graphite slate, and parallel states use deep purple. Choice and junction nodes use warm amber, fork and join nodes use deep teal, final nodes use muted green, and terminate nodes use crimson.
- Parallel containers stack their orthogonal regions vertically with horizontal dashed dividers.
- Border sockets encode PSSM semantics by shape. External handlers and state inputs use filled dots (`dot`), while local transitions use hollow rings (`hollowRing`). `EntryPoint` and single-region `ExitPoint` ports use diamonds (`diamond`), and multi-region `ExitPoint` barriers use tall pill bars (`barrierPillBar`).
- Collapsed states hide their inner graph, switch the header chevron to `▶`, and retain their border sockets so external wires stay intact.

## 4. `PositionedScene` Intermediate Representation

Layout resolves all metrics, coordinates, and Bezier paths into immutable pure-Dart primitives (`packages/hsm_diagram/lib/src/scene/scene.dart`):

- `SceneCanvas`: total width, height, background color, and minor/major grid spacing (`20px` / `100px`).
- `CardBox`: `id`, `rect`, `borderRadius`, `headerColor`, `bodyColor`, `title`, `kind`, `depth`, `collapsed`, `childCount`, `historyBadges`, `lifecycleRows`, `handlerRows`, and `dashedDividers`.
- `SocketPort`: `id`, `ownerCardId`, `center`, `shape`, `barHeight`, `color`, `label`, `side` (`west` or `east`).
- `WireNoodle`: `id`, `chainGroupId`, `fromSocketId`, `toSocketId`, `color`, `strokeWidth`, `isDashed`, `label`, and `segments` (`List<CubicSegment>`).

`chainGroupId` groups connected segments across PSSM border ports (for example, `ready -> session::exit(success) -> pipeline::entry(fast) -> compileFast` and `testFast`). Hovering any segment highlights the entire compound transition chain.

Because every wire decomposes into `CubicSegment(p0, c1, c2, p3)` curves, the SVG writer emits uniform `<path d="M ... C ..."/>` elements, Flutter paints with `Path.cubicTo`, and hover hit-testing evaluates point-to-cubic distance directly.

## 5. Layout and Lane-Routing Rules

Layout runs bottom-up inside every composite container and parallel region:

1. **Rank assignment**: Run DFS from the container's `initial` state (or zero-indegree states) to detect loopback back-edges. Assign forward DAG nodes left-to-right via longest-path ranking.
2. **Vertical ordering**: Sort nodes inside each rank by the average Y coordinate of predecessors and border ports. This aligns connected states horizontally and limits wire crossings.
3. **Direct S-curve fast path**: When an East socket faces a West socket (`x1 > x0 + 32`) and clears all non-ancestor obstacle cards, emit one horizontal-tangent cubic Bezier:

   `C1 = (x0 + delta, y0)`, `C2 = (x1 - delta, y1)`, where `delta = max(36, 0.42 * (x1 - x0))`.

4. **Corridor detour path**: Skip-rank wires and right-to-left loopbacks (`deployed -> idle`) route through shared corridors. Each wire exits East into its source gutter, turns into a top or bottom horizontal corridor, crosses to the target gutter, and enters West. Shorter Manhattan travel picks top versus bottom, breaking ties to top for forward skips and bottom for loopbacks.
5. **1D track assignment**: Collect all detour segments sharing a vertical gutter or horizontal corridor as 1D intervals `[a, b]`. Sort by span length ascending so shorter local spans stay closer to the cards and longer outer loopbacks wrap outside. Assign integer tracks `0..k-1` greedily via interval coloring and expand the gutter or corridor by `k * 10px` so wires never overlap.
6. **C1 smooth corner blending**: Replace every 90-degree gutter-to-corridor turn with a cubic Bezier bend (up to `24px` radius). Blend socket exits and entries smoothly into vertical gutters so detours keep continuous tangents.
