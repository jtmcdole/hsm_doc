/// Pure-Dart bridge converting `hierarchical_state_machine` blueprints into
/// `hsm_diagram` ASTs, `.hsm.yaml` text, positioned scenes, and SVG diagrams.
library;

export 'package:hierarchical_state_machine/hierarchical_state_machine.dart'
    show HsmYamlDirection, HsmYamlEncoder, HsmYamlExtension;

export 'src/blueprint_compiler.dart'
    show CompiledHsmBlueprint, HsmBlueprintCompiler, parseHsmDuration;
export 'src/exporter.dart'
    show
        BlueprintExportOptions,
        BlueprintExporter,
        PortMachineBlueprintExportX,
        formatDuration;
export 'src/studio_analyzer.dart' show StudioAnalyzer;
export 'src/studio_diagnostic.dart' show StudioAnalysisResult, StudioDiagnostic;
export 'src/symbol_linter.dart' show HsmSymbolLinter, editDistance;
export 'src/yaml_writer.dart' show writeHsmYaml;
