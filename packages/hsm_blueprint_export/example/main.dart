import 'dart:io';

import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hsm_blueprint_export/hsm_blueprint_export.dart';
import 'package:hsm_diagram/hsm_diagram.dart';

/// States in the [SessionState] example machine.
enum SessionState {
  /// Root container state.
  root,

  /// Waiting for a user sign-in or resume request.
  idle,

  /// Composite session container.
  session,

  /// Verifying credentials before entering the active session.
  authenticating,

  /// Active authenticated session.
  active,

  /// Dynamic choice deciding whether to retry or finish.
  retryCheck,

  /// Terminal completed state.
  done,
}

/// Events driving transitions in the example session machine.
enum SessionEvent {
  /// Starts a cold authentication flow.
  start,

  /// Attempts a warm session resume.
  resume,

  /// Marks credentials as verified.
  verified,

  /// Completes the session cleanly.
  finish,

  /// Cancels the session and returns to idle.
  cancel,

  /// Keep-alive heartbeat handled internally or deferred.
  ping,
}

/// Entry ports on [SessionState.session].
enum SessionEntry {
  /// Cold start requiring full authentication.
  cold,

  /// Warm start that skips authentication when a token is cached.
  warm,
}

/// Exit ports on [SessionState.session].
enum SessionExit {
  /// Normal session completion.
  completed,

  /// Authentication timeout exit.
  timedOut,

  /// Explicit cancellation exit.
  aborted,
}

Future<void> main() async {
  final blueprint =
      PortMachineBlueprint<
        SessionState,
        SessionEvent,
        SessionEntry,
        SessionExit
      >(
        name: 'UserSession',
        root: .composite(
          id: .root,
          initial: .idle,
          children: [
            .composite(
              id: .idle,
              on: {
                .start: .to(target: .session, entry: .cold),
                .resume: .to(target: .session, entry: .warm),
                .ping: .to(action: (_, _) {}),
              },
            ),
            .composite(
              id: .session,
              initial: .authenticating,
              entry: () {},
              exit: () {},
              defer: const {.ping},
              entryPoints: {
                .cold: .to(target: .authenticating),
                .warm: .any([
                  .to(
                    target: .active,
                    guard: (_, data) =>
                        data is Map && data['hasCachedToken'] == true,
                  ),
                  .to(target: .authenticating),
                ]),
              },
              exitPoints: {
                .completed: .to(target: .done),
                .timedOut: .to(target: .retryCheck, action: (_, _) {}),
                .aborted: .to(target: .idle, action: (_, _) {}),
              },
              children: [
                .composite(
                  id: .authenticating,
                  after: [
                    .to(duration: const Duration(seconds: 15), exit: .timedOut),
                  ],
                  on: {.verified: .to(target: .active)},
                ),
                .composite(
                  id: .active,
                  doActivity: (_) async {},
                  on: {
                    .finish: .to(exit: .completed),
                    .cancel: .to(exit: .aborted),
                  },
                ),
              ],
            ),
            .choice(
              id: .retryCheck,
              transitions: [.to(target: .idle, guard: (_, _) => true)],
              defaultTransition: .to(target: .done),
            ),
            .finish(id: .done),
          ],
        ),
      );

  // 1. Compile and exercise the live HSM 4.0 machine.
  final (machine, errors) = blueprint.compile();
  if (machine == null || errors.isNotEmpty) {
    stderr.writeln('Blueprint failed to compile: $errors');
    exitCode = 1;
    return;
  }

  machine.start();
  await machine.handle(.resume, const {'hasCachedToken': true});
  await machine.handle(.finish);
  stdout.writeln('Final runtime state: ${machine.stateString}');

  // 2. Export the blueprint to `.hsm.yaml`.
  final yaml = blueprint.toHsmYaml();
  stdout.writeln('--- Exported .hsm.yaml ---');
  stdout.write(yaml);

  // 3. Validate and re-compile the exported YAML back into HSM 4.0 + SVG.
  final analysis = const StudioAnalyzer().analyze(yaml);
  stdout.writeln(
    '--- Round-Trip Verification ---\n'
    'Diagnostics: ${analysis.diagnostics.length}',
  );
  if (analysis.hasErrors || analysis.document == null) {
    for (final issue in analysis.diagnostics) {
      stderr.writeln('  - [${issue.severity.name}] ${issue.message}');
    }
    exitCode = 1;
    return;
  }

  final compiled = const HsmBlueprintCompiler().compileBlueprint(
    analysis.document!,
    spanIndex: analysis.spanIndex,
  );
  final scene = const SceneLayouter().layout(analysis.document!);
  final svg = const SvgEncoder().encode(scene);
  stdout.writeln(
    'Re-compiled blueprint diagnostics: ${compiled.diagnostics.length}, '
    'cards: ${scene.cards.length}, '
    'SVG bytes: ${svg.length}',
  );
}
