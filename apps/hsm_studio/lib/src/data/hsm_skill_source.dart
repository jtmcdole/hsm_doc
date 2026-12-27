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

/// Bundled copy of `skills/hierarchical-state-machine/SKILL.md` embedded as a
/// compile-time constant so Flutter Web (`--wasm` and JS) can copy and
/// download it without cross-directory asset path issues.
///
/// Verified byte-identical to `skills/hierarchical-state-machine/SKILL.md` by
/// unit tests.
const String kHsmAgentSkillMarkdown = r'''
---
name: hierarchical-state-machine
description: >-
  Models, implements, and validates hierarchical state machines in Dart using
  package:hierarchical_state_machine v4.0, .hsm.yaml blueprints, and
  package:hsm_blueprint_export. Use when designing state machines, replacing
  boolean-flag or enum-switch state logic, configuring composite or parallel
  states, choosing pseudostates (choice, junction, fork, join, history,
  entryPoint, exitPoint, finish, terminate), debugging PSSM transition order,
  or exporting and importing blueprints with HSM Studio.
---

# Hierarchical State Machine (Dart v4.0)

Use `package:hierarchical_state_machine` (`^4.0.0`, Dart 3.10+ dot-shorthands)
to model complex lifecycles as immutable `MachineBlueprint` (or
`PortMachineBlueprint`) trees compiled into fast, PSSM-compliant `Machine`
instances.

## Thinking in HSMs

Replace tangled boolean flags (`isLoading && !isPaused && hasToken`) and flat
`enum` switches with state hierarchy and orthogonal regions:

- Group states that share lifecycle cleanup or failure handling under a parent
  `.composite(...)` state. Lift shared transitions (`disconnect`, `abort`,
  `authFailed`) onto the parent once instead of repeating them on every leaf.
- Split independent concerns (such as connectivity vs. UI focus, or Caps Lock
  vs. Num Lock) into `.parallel(...)` orthogonal regions instead of multiplying
  states (`connectedFocused`, `connectedBlurred`, `offlineFocused`, ...).
- Keep `guard:` pure and side-effect-free. Guards run during Phase 1 lookahead
  before any state exits, and may run across orthogonal regions to resolve
  conflicts. Never mutate domain state or trigger I/O inside a guard.

Choose the right transition kind and lifecycle hook:

| Mechanism | Semantics & when to use |
| --- | --- |
| Internal transition (`target`, `entry`, `exit` all `null`) | Runs `action:` in place without exiting or re-entering the state; keeps active `doActivity` and `after:` timers running. |
| Local transition (`kind: .local`, v4.0 default) | For ancestor-to-descendant or descendant-to-ancestor edges, keeps the enclosing ancestor active without firing its `exit`/`entry` or cancelling its timers. |
| External transition (`kind: .external`) | Exits and re-enters the source/LCA container. Use explicitly on self-transitions or ancestor edges only when full container reset and timer restart are intended. |
| `entry:` / `exit:` (`StateFunction`: `void Function()`) | Maintain state invariants (allocate/release resources, notify listeners) regardless of which edge entered or left the state. |
| Transition `action:` (`void Function(E?, Object?)`) | Run edge-specific side effects between exiting the source hierarchy and entering the target hierarchy. |
| `doActivity:` (`Future<void> Function(CancellationToken)`) | Bind cancelable async work to state lifetime. Poll `token.isCancelled`, race `token.cancelled`, or register cleanup with `token.whenCancelled(...)`. |
| `after:` (`PortAfterBlueprint.to(duration:, ...)`) | Declarative relative timers started after `entry:` and cancelled synchronously before `exit:`. Multiple entries with the same `duration` share one timer and evaluate guards in declaration order. |

## v4.0 Pseudostates & Features Reference

Every state factory lives on `PortBasicBlueprint` (`BasicBlueprint` alias for
standard `<S, E>` machines) and uses Dart dot-shorthands inside `root:` and
`children:`.

| Feature | v4.0 Factory / Property | Semantics & when to use | Common pitfalls |
| --- | --- | --- | --- |
| Composite | `.composite(id:, initial:, children:, on:, after:, completion:, defer:, entry:, doActivity:, exit:)` | Standard state or parent container with at most one active child. Leaf states omit `children:` and `initial:`. | Setting `initialAction:` without `initial:`, or pointing `initial:` outside the composite's descendants (`InvalidInitialStateError`). |
| Parallel | `.parallel(id:, children:, on:, completion:, after:, defer:, entry:, doActivity:, exit:)` | All direct children run simultaneously as orthogonal regions. Completes when every region completes. | Putting `defer:` on a direct region container instead of substates or the parallel state itself (`InvalidRegionError`), or placing a non-composite/non-parallel direct child inside `children:`. |
| Choice | `.choice(id:, defaultTransition:, transitions:)` | Dynamic post-exit branching: exits the source first, then evaluates `transitions:` guards in order, falling back to the mandatory `defaultTransition:`. | Omitting `defaultTransition:` (required by constructor), or routing a `Choice` into a guarded `Junction` without a fallback (throws `StateError` after source already exited). |
| Junction | `.junction(id:, transitions:, defaultTransition:)` | Static pre-exit lookahead: evaluates outgoing guards before any state exits. If no branch passes (and no `defaultTransition:` exists), the whole incoming transition stays disabled. | Expecting a source state's `exit:` side effects to be visible to a `Junction` guard (use `.choice` for post-exit dynamic evaluation). |
| History | `history: .shallow` or `.deep` on `.to(...)`; `shallowHistoryDefault:` / `deepHistoryDefault:` (`PortHistoryDefaultBlueprint.to`) | Restores the last active direct child (`.shallow`) or recursive active leaf (`.deep`) of a composite state. Defaults run when no history is recorded or after a `.finish` child cleared history. | Expecting history to survive `.finish` completion or `Machine.stop()`. |
| Fork | `.fork(id:, transitions:)` (`PortForkTransitionBlueprint.to`) | Splits one incoming transition into 2+ simultaneous targets in distinct orthogonal regions of a `.parallel` state. | Targeting fewer than 2 states, targeting two states in the same region, placing the fork inside its target parallel state, or having an LCA other than `.parallel` (`ForkValidationError`). |
| Join | `.join(id:, transitions:, defaultTransition:)` (`PortCompletionBlueprint.to`, `PortDefaultCompletionBlueprint.to`) | Synchronization barrier that merges unguarded `completion:` transitions from distinct orthogonal regions and fires its outgoing completion transition on final arrival. | Targeting a `Join` from an event `on:` handler, `after:`, `initial:`, or `fork:` instead of a `completion:` transition (`JoinValidationError`). |
| Final | `.finish(id:)` | UML `FinalState` (named `finish` because `final` is a Dart keyword). Marks the parent composite or orthogonal region complete and enqueues its `completion:` handlers. | Confusing `.finish` with `.terminate`: `.finish` completes only its enclosing region (or halts the root cleanly when unhandled). |
| Terminate | `.terminate(id:)` | Immediately halts the entire `Machine` permanently without running `exit:` callbacks, cancels timers/activities, and invokes `onTerminated`. | Attempting to call `machine.start()` again after termination (machines are one-shot; compile a fresh `Machine`). |
| EntryPoint / ExitPoint | `PortMachineBlueprint<S, E, Ent, Ext>`, `entryPoints:`, `exitPoints:`, `.to(entry:, exit:, owner:)` | Encapsulates submachine border ports with compile-time port enum checking. Supports `PortBorderTransitionBlueprint.to`, `.any([...])`, and `.defaultEntry()`. Parallel `exitPoints:` synchronize across multiple arriving regions as a barrier. | Declaring border points on a leaf state (`BorderPointValidationError`), or passing `kind: .external` on an `EntryPoint` branch (entry ports always penetrate locally; exit ports default to `.external`). |
| Defer | `defer: { .ev1, .ev2 }` | Holds matching unhandled events in FIFO order while the state is active and replays them ahead of queued events once the state exits. | Putting `defer:` on a direct child region of a `.parallel` state, or expecting deferral to override an enabled `on:` handler on the same state (`on:` runs before `defer:`). |
| Completion | `completion: [.to(target:, guard:, action:)]` | Fires automatically with priority over queued external events once a leaf finishes `entry:` + `doActivity:`, or once a composite/parallel finishes its `.finish` child(ren) and `doActivity:`. | Writing `guard: (e, d) => ...` instead of zero-arg `guard: () => ...` (`completion:` and `after:` guards and actions take zero parameters). |
| Guarded chains | `.any([.to(guard: ..., target: ...), .to(target: ...)])` | Evaluates multiple branches for one event in declaration order; the first branch whose guard returns `true` (or has no guard) fires. | Placing an unguarded `.to(...)` before guarded branches (making later branches unreachable). |

## PSSM Execution Order & Run-to-Completion

`Machine` processes one Run-to-Completion (RTC) step at a time over an internal
FIFO queue (`await machine.handle(event, data)`). Re-entrant `handle()` calls
made inside callbacks append to the queue and run after the current step
settles.

Each event step executes in strict order:

1. Dispatch from the deepest active leaf outward toward the root. On a
   `ParallelState`, Phase 1 scans every active region in declaration order to
   collect deferrals and resolve transition conflicts before Phase 2 mutates
   state.
2. Evaluate transition `guard:` and static lookahead (`Junction`, `EntryPoint`,
   `ExitPoint`) before exiting any state. If no handler matches, check `defer:`
   before bubbling to the parent.
3. Cancel active `after:` timers and synchronously cancel `doActivity` via
   `CancellationToken` on each exiting state.
4. Execute `exit:` callbacks bottom-up from the active leaf to the precomputed
   Lowest Common Ancestor (LCA). Exclude the LCA for `local` transitions;
   include the source/LCA for `external` transitions.
5. Execute the transition `action:` callback and any chained static border or
   junction segment actions.
6. Execute `entry:` callbacks top-down from the LCA to the target state,
   starting `doActivity:` and `after:` timers on each entered state. Then enter
   `initial:` (running `initialAction:`), restore `.shallow`/`.deep` history, or
   evaluate post-exit `.choice` guards.
7. Drain all pending `completion:` events to fixpoint ahead of external events.
8. Release deferred events from exited states in original arrival FIFO order at
   the front of the event queue. Once both queues empty, notify `settled` and
   `onSettled`.

## Performance & Engineering Discipline

Separate static topology from live instances:

- Construct `MachineBlueprint` (or `PortMachineBlueprint`) once and cache it.
  Use a `static final` or top-level constant when callbacks do not capture
  instance state, or build once per controller at startup. Never rebuild or
  recompile blueprints inside event handlers or Flutter `build()` methods.
- `compile()` validates the entire graph once and precomputes the enum-indexed
  `Map<S, BaseState<S, E>>`, ancestor paths, transition domains, and LCAs.
  Runtime event dispatch then runs in O(1) lookup time with minimal
  allocations.
- `Machine` instances have a one-shot lifecycle (`unstarted` to `running` to
  `stopped`). Always call `machine.stop()` during controller `dispose()` to
  cancel timers and `doActivity` tokens. Compile a fresh `Machine` from the
  cached blueprint when restarting.
- Use `copyWith`, `findState`, and `replaceState` on immutable blueprints to
  derive environment variants (such as staging vs. production) without
  duplicating topology.

Always add a compile-validation unit test for every blueprint:

```dart
test('blueprint compiles with zero validation errors', () {
  final (machine, errors) = buildOrderBlueprint().compile();
  expect(errors, isEmpty);
  expect(machine, isNotNull);
});
```

## Blueprint-First Workflow (`.hsm.yaml`, Codegen & HSM Studio)

Use `.hsm.yaml`, `package:hsm_blueprint_export`, and HSM Studio
(`https://jtmcdole.github.io/hsm_studio/`) to design and review machines
visually before wiring business logic:

1. Author or paste a machine in HSM Studio (interactive Blender-style LR/TB
   viewer with live HSM 4.0 validation and client-side Wasm Dart import).
2. Generate a compilable Dart 3.8 skeleton with `HsmDocument.toDartCode()` (or
   **Export Dart** in HSM Studio). This emits state/event/port enums, a public
   `<Machine>Hooks` interface, a `Default<Machine>Hooks` stub, and a
   `build<Machine>Blueprint({<Machine>Hooks? hooks})` factory.
3. Implement `<Machine>Hooks` in your application layer while keeping the
   topology factory clean and testable.
4. Export any live Dart `MachineBlueprint` back to `.hsm.yaml` or SVG with
   `blueprint.toHsmYaml()` from `package:hsm_blueprint_export` to keep diagrams
   and architecture docs synced with code.

```dart
import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

enum SyncState { root, idle, active, authenticating, uploading, failed }
enum SyncEvent { enqueue, authenticated, authFailed, done, retry }

abstract interface class SyncHooks {
  bool get hasCachedToken;
  void onEnterUploading();
  void recordError(SyncEvent? event, Object? data);
}

MachineBlueprint<SyncState, SyncEvent> buildSyncBlueprint(SyncHooks hooks) =>
    MachineBlueprint<SyncState, SyncEvent>(
      name: 'OfflineSync',
      root: .composite(
        id: .root,
        initial: .idle,
        children: [
          .composite(
            id: .idle,
            on: {
              .enqueue: .any([
                .to(
                  target: .uploading,
                  guard: (_, _) => hooks.hasCachedToken,
                  kind: .external,
                ),
                .to(target: .authenticating, kind: .external),
              ]),
            },
          ),
          .composite(
            id: .active,
            initial: .authenticating,
            on: {
              .authFailed: .to(
                target: .failed,
                action: hooks.recordError,
                kind: .external,
              ),
            },
            children: [
              .composite(
                id: .authenticating,
                on: {.authenticated: .to(target: .uploading)},
              ),
              .composite(
                id: .uploading,
                entry: hooks.onEnterUploading,
                on: {.done: .to(target: .idle, kind: .external)},
              ),
            ],
          ),
          .composite(
            id: .failed,
            on: {.retry: .to(target: .idle, kind: .external)},
          ),
        ],
      ),
    );
```
''';
