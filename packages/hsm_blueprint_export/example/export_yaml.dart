import 'dart:io';

import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';
import 'package:hsm_blueprint_export/hsm_blueprint_export.dart';

enum _State { root, idle, session, authenticating, active, retryCheck, done }

enum _Event { start, resume, verified, finish, cancel, ping }

enum _Entry { cold, warm }

enum _Exit { completed, timedOut, aborted }

/// Example: define a Dart HSM 4.0 blueprint, compile it, and export `.hsm.yaml`.
///
/// Usage (from `packages/hsm_blueprint_export`):
/// ```sh
/// dart run example/export_yaml.dart
/// dart run example/export_yaml.dart --tb out.hsm.yaml
/// ```
void main(List<String> args) {
  final direction = args.contains('--tb') ? HsmYamlDirection.tb : null;
  String? outPath;
  for (final arg in args) {
    if (!arg.startsWith('-')) outPath = arg;
  }

  final blueprint = PortMachineBlueprint<_State, _Event, _Entry, _Exit>(
    name: 'UserSession',
    root: .composite(
      id: .root,
      initial: .idle,
      children: [
        .composite(
          id: .idle,
          on: {
            .start: .to(target: .session, entry: .cold, kind: .external),
            .resume: .to(target: .session, entry: .warm, kind: .external),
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
              .to(target: .active, guard: (_, _) => true),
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
                .to(
                  duration: const Duration(seconds: 15),
                  exit: .timedOut,
                  kind: .external,
                ),
              ],
              on: {.verified: .to(target: .active, kind: .external)},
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

  // Confirm the Dart blueprint compiles cleanly under HSM 4.0 before exporting.
  final (machine, errors) = blueprint.compile();
  if (machine == null || errors.isNotEmpty) {
    stderr.writeln('Blueprint failed to compile: $errors');
    exitCode = 1;
    return;
  }

  final yaml = blueprint.toHsmYaml(direction: direction);

  if (outPath != null) {
    File(outPath).writeAsStringSync(yaml);
    stdout.writeln('Wrote ${yaml.length} bytes to $outPath');
  } else {
    stdout.write(yaml);
  }
}
