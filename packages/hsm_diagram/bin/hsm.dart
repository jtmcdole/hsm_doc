import 'dart:io';

import 'package:hsm_diagram/src/cli/cli_runner.dart';

Future<void> main(List<String> args) async {
  exitCode = await runHsmCli(args);
}
