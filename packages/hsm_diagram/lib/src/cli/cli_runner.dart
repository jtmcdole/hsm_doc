import 'dart:io' as io;

import 'package:args/command_runner.dart';
import 'package:file/file.dart';
import 'package:file/local.dart';
import 'package:io/io.dart' show ExitCode;

import '../layout/layouter.dart';
import '../model/document.dart';
import '../model/parser.dart';
import '../model/validator.dart';
import '../svg/svg_encoder.dart';

/// Executes the `hsm` CLI with injectable streams and [FileSystem] for hermetic
/// testing.
Future<int> runHsmCli(
  List<String> args, {
  FileSystem? fileSystem,
  StringSink? out,
  StringSink? err,
  Future<String> Function()? readStdin,
}) async {
  final fs = fileSystem ?? const LocalFileSystem();
  final stdoutSink = out ?? io.stdout;
  final stderrSink = err ?? io.stderr;
  final stdinReader =
      readStdin ?? () => io.stdin.transform(io.systemEncoding.decoder).join();

  final runner =
      CommandRunner<int>(
          'hsm',
          'Blender-inspired statechart layout, validation, and SVG renderer.',
        )
        ..addCommand(
          _RenderCommand(
            fileSystem: fs,
            out: stdoutSink,
            err: stderrSink,
            readStdin: stdinReader,
          ),
        )
        ..addCommand(
          _ValidateCommand(
            fileSystem: fs,
            out: stdoutSink,
            err: stderrSink,
            readStdin: stdinReader,
          ),
        );

  try {
    final status = await runner.run(args);
    return status ?? ExitCode.success.code;
  } on UsageException catch (error) {
    stderrSink
      ..writeln(error.message)
      ..writeln(error.usage);
    return ExitCode.usage.code;
  }
}

final class _RenderCommand extends Command<int> {
  final FileSystem _fileSystem;
  final StringSink _out;
  final StringSink _err;
  final Future<String> Function() _readStdin;

  @override
  final String name = 'render';

  @override
  final String description = 'Render an .hsm.yaml file to standalone SVG.';

  @override
  String get invocation => '$name <input.hsm.yaml | -> [options]';

  _RenderCommand({
    required FileSystem fileSystem,
    required StringSink out,
    required StringSink err,
    required Future<String> Function() readStdin,
  }) : _fileSystem = fileSystem,
       _out = out,
       _err = err,
       _readStdin = readStdin {
    argParser
      ..addOption(
        'output',
        abbr: 'o',
        help: 'Write SVG to a file path instead of stdout.',
      )
      ..addOption(
        'direction',
        abbr: 'd',
        allowed: const ['lr', 'tb', 'td'],
        help: 'Override layout direction (lr or tb).',
      )
      ..addMultiOption(
        'collapse',
        help: 'Comma-separated state IDs to render collapsed.',
      )
      ..addFlag(
        'grid',
        defaultsTo: true,
        help: 'Include the Blender dark background grid.',
      )
      ..addFlag(
        'strict',
        defaultsTo: false,
        help: 'Fail with exit code 65 if semantic validation reports errors.',
      );
  }

  @override
  Future<int> run() async {
    final results = argResults!;
    if (results.rest.length != 1) {
      usageException('Expected exactly one input path (or "-" for stdin).');
    }
    final inputPath = results.rest.single;
    final loaded = await _loadSource(inputPath, _fileSystem, _readStdin, _err);
    if (loaded == null) return ExitCode.noInput.code;

    final (source, sourceUri) = loaded;
    final document = _tryParse(source, sourceUri, _err);
    if (document == null) return ExitCode.data.code;

    final diagnostics = const HsmValidator().validate(document);
    final hasErrors = _reportDiagnostics(diagnostics, _err);
    if (hasErrors && results.flag('strict')) {
      return ExitCode.data.code;
    }

    final collapsedIds = _parseCollapseIds(results.multiOption('collapse'));
    final dirOption = results.option('direction');
    final directionOverride = dirOption == null
        ? null
        : const LayoutDirectionConverter().fromJson(dirOption);
    final scene = const SceneLayouter().layout(
      document,
      collapsedIds: collapsedIds,
      direction: directionOverride,
    );
    final svg = SvgEncoder(showGrid: results.flag('grid')).encode(scene);

    final outputPath = results.option('output');
    if (outputPath != null) {
      final outFile = _fileSystem.file(outputPath);
      await outFile.parent.create(recursive: true);
      await outFile.writeAsString(svg);
    } else {
      _out.write(svg);
    }
    return ExitCode.success.code;
  }
}

final class _ValidateCommand extends Command<int> {
  final FileSystem _fileSystem;
  final StringSink _out;
  final StringSink _err;
  final Future<String> Function() _readStdin;

  @override
  final String name = 'validate';

  @override
  final String description =
      'Validate an .hsm.yaml file for schema and referential errors.';

  @override
  String get invocation => '$name <input.hsm.yaml | ->';

  _ValidateCommand({
    required FileSystem fileSystem,
    required StringSink out,
    required StringSink err,
    required Future<String> Function() readStdin,
  }) : _fileSystem = fileSystem,
       _out = out,
       _err = err,
       _readStdin = readStdin;

  @override
  Future<int> run() async {
    final results = argResults!;
    if (results.rest.length != 1) {
      usageException('Expected exactly one input path (or "-" for stdin).');
    }
    final inputPath = results.rest.single;
    final loaded = await _loadSource(inputPath, _fileSystem, _readStdin, _err);
    if (loaded == null) return ExitCode.noInput.code;

    final (source, sourceUri) = loaded;
    final document = _tryParse(source, sourceUri, _err);
    if (document == null) return ExitCode.data.code;

    final diagnostics = const HsmValidator().validate(document);
    if (_reportDiagnostics(diagnostics, _err)) return ExitCode.data.code;

    _out.writeln('OK: $inputPath');
    return ExitCode.success.code;
  }
}

Future<(String, Uri?)?> _loadSource(
  String inputPath,
  FileSystem fileSystem,
  Future<String> Function() readStdin,
  StringSink err,
) async {
  if (inputPath == '-') {
    return (await readStdin(), Uri.parse('stdin'));
  }
  final file = fileSystem.file(inputPath);
  if (!await file.exists()) {
    err.writeln('Input file not found: $inputPath');
    return null;
  }
  return (await file.readAsString(), file.uri);
}

HsmDocument? _tryParse(String source, Uri? sourceUri, StringSink err) {
  try {
    return parseHsmYaml(source, sourceUrl: sourceUri);
  } on HsmParseException catch (error) {
    err.writeln(error.formattedMessage);
    return null;
  }
}

bool _reportDiagnostics(List<Diagnostic> diagnostics, StringSink err) {
  var hasErrors = false;
  for (final diagnostic in diagnostics) {
    err.writeln('$diagnostic');
    if (diagnostic.severity == .error) hasErrors = true;
  }
  return hasErrors;
}

Set<String> _parseCollapseIds(List<String> rawOptions) => {
  for (final raw in rawOptions)
    for (final part in raw.split(','))
      if (part.trim().isNotEmpty) part.trim(),
};
