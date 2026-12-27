/// Pure-Dart bridge converting `hierarchical_state_machine` blueprints into
/// `hsm_diagram` ASTs, `.hsm.yaml` text, positioned scenes, and SVG diagrams.
library;

export 'src/blueprint_compiler.dart'
    show CompiledHsmBlueprint, HsmBlueprintCompiler, parseHsmDuration;
export 'src/dart_codegen.dart'
    show HsmDartCodegen, HsmDartCodegenExtension, HsmDartCodegenOptions;
export 'src/exporter.dart'
    show
        BlueprintExportOptions,
        BlueprintExporter,
        PortMachineBlueprintExportX,
        formatDuration;
export 'src/hsm_yaml.dart'
    show HsmYamlDirection, HsmYamlEncoder, HsmYamlExtension;
export 'src/studio_analyzer.dart' show StudioAnalyzer;
export 'src/studio_diagnostic.dart' show StudioAnalysisResult, StudioDiagnostic;
export 'src/symbol_linter.dart' show HsmSymbolLinter, editDistance;
export 'src/yaml_writer.dart' show writeHsmYaml;
