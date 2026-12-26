import 'package:checked_yaml/checked_yaml.dart';
import 'package:source_span/source_span.dart';
import 'package:yaml/yaml.dart';

import 'document.dart';

/// Exception thrown when an `.hsm.yaml` source fails syntax or schema parsing.
final class HsmParseException implements Exception {
  /// Human-readable error message.
  final String message;

  /// Optional source span pinpointing the invalid YAML token or key.
  final SourceSpan? span;

  /// Detailed formatted message including source context when available.
  final String formattedMessage;

  /// Creates an [HsmParseException].
  const HsmParseException(
    this.message, {
    this.span,
    required this.formattedMessage,
  });

  @override
  String toString() => formattedMessage;
}

/// Parses an `.hsm.yaml` string into a strongly typed [HsmDocument].
///
/// Throws an [HsmParseException] with line and column span information on
/// syntax, schema, or unrecognized-key errors.
HsmDocument parseHsmYaml(String source, {Uri? sourceUrl}) {
  if (source.trim().isEmpty) {
    throw const HsmParseException(
      'YAML document is empty.',
      formattedMessage: 'YAML document is empty.',
    );
  }
  try {
    return checkedYamlDecode<HsmDocument>(
      source,
      (map) {
        if (map == null) {
          throw const FormatException('Expected a YAML mapping at root.');
        }
        return HsmDocument.fromJson(map);
      },
      sourceUrl: sourceUrl,
      allowNull: false,
    );
  } on ParsedYamlException catch (error) {
    throw HsmParseException(
      error.message,
      span: error.yamlNode?.span,
      formattedMessage: error.formattedMessage ?? error.message,
    );
  } on YamlException catch (error) {
    throw HsmParseException(
      error.message,
      span: error.span,
      formattedMessage: '$error',
    );
  } on FormatException catch (error) {
    throw HsmParseException(error.message, formattedMessage: error.message);
  }
}
