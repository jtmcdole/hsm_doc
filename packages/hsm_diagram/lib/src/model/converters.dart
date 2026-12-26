import 'package:json_annotation/json_annotation.dart';

import 'document.dart';

/// Parses a single YAML transition value (`String` shorthand or `Map`).
TransitionSpec parseSingleTransition(Object? raw) {
  if (raw == null) return const TransitionSpec();
  if (raw is String) return TransitionSpec(to: raw);
  if (raw is Map<dynamic, dynamic>) return TransitionSpec.fromJson(raw);
  throw FormatException(
    'Expected a target state name or transition map, got ${raw.runtimeType}.',
  );
}

/// Parses one or more YAML transitions (`null`, `String`, `Map`, or `List`).
List<TransitionSpec> parseTransitionList(
  Object? raw, {
  required bool nullAsInternal,
}) {
  if (raw == null) {
    return nullAsInternal ? const [TransitionSpec()] : const [];
  }
  if (raw is String) return [TransitionSpec(to: raw)];
  if (raw is Map<dynamic, dynamic>) return [TransitionSpec.fromJson(raw)];
  if (raw is List<dynamic>) {
    return [for (final item in raw) parseSingleTransition(item)];
  }
  throw FormatException(
    'Expected a transition string, map, or list, got ${raw.runtimeType}.',
  );
}

/// Converts a YAML map of child states, allowing empty (`null`) leaf entries.
final class StateMapConverter
    implements JsonConverter<Map<String, StateNode>, Object?> {
  /// Creates a [StateMapConverter].
  const StateMapConverter();

  @override
  Map<String, StateNode> fromJson(Object? json) {
    if (json == null) return const {};
    if (json is! Map<dynamic, dynamic>) {
      throw FormatException(
        'Expected a map of states, got ${json.runtimeType}.',
      );
    }
    final result = <String, StateNode>{};
    for (final MapEntry(:key, :value) in json.entries) {
      final name = _requireStringKey(key, 'state');
      if (value == null) {
        result[name] = const StateNode();
      } else if (value is Map<dynamic, dynamic>) {
        result[name] = StateNode.fromJson(value);
      } else {
        throw FormatException(
          'State "$name" must be a map or empty, got ${value.runtimeType}.',
        );
      }
    }
    return result;
  }

  @override
  Map<String, dynamic> toJson(Map<String, StateNode> object) => {
    for (final MapEntry(:key, :value) in object.entries) key: value.toJson(),
  };
}

/// Converts an `on:` event map supporting string, map, list, and empty values.
final class TransitionListMapConverter
    implements JsonConverter<Map<String, List<TransitionSpec>>, Object?> {
  /// Creates a [TransitionListMapConverter].
  const TransitionListMapConverter();

  @override
  Map<String, List<TransitionSpec>> fromJson(Object? json) {
    if (json == null) return const {};
    if (json is! Map<dynamic, dynamic>) {
      throw FormatException(
        'Expected an event-to-transition map, got ${json.runtimeType}.',
      );
    }
    final result = <String, List<TransitionSpec>>{};
    for (final MapEntry(:key, :value) in json.entries) {
      final event = _requireStringKey(key, 'event');
      result[event] = parseTransitionList(value, nullAsInternal: true);
    }
    return result;
  }

  @override
  Map<String, dynamic> toJson(Map<String, List<TransitionSpec>> object) => {
    for (final MapEntry(:key, :value) in object.entries)
      key: [for (final branch in value) branch.toJson()],
  };
}

/// Converts a single transition or a list of transitions into a normalized list.
final class TransitionListConverter
    implements JsonConverter<List<TransitionSpec>, Object?> {
  /// Creates a [TransitionListConverter].
  const TransitionListConverter();

  @override
  List<TransitionSpec> fromJson(Object? json) =>
      parseTransitionList(json, nullAsInternal: false);

  @override
  List<Map<String, dynamic>> toJson(List<TransitionSpec> object) => [
    for (final item in object) item.toJson(),
  ];
}

/// Converts an optional transition field (`else:`) from a string or map.
final class NullableTransitionConverter
    implements JsonConverter<TransitionSpec?, Object?> {
  /// Creates a [NullableTransitionConverter].
  const NullableTransitionConverter();

  @override
  TransitionSpec? fromJson(Object? json) =>
      json == null ? null : parseSingleTransition(json);

  @override
  Map<String, dynamic>? toJson(TransitionSpec? object) => object?.toJson();
}

/// Converts `entryPoints:` and `exitPoints:` maps into [BorderSpec] values.
final class BorderMapConverter
    implements JsonConverter<Map<String, BorderSpec>, Object?> {
  /// Creates a [BorderMapConverter].
  const BorderMapConverter();

  @override
  Map<String, BorderSpec> fromJson(Object? json) {
    if (json == null) return const {};
    if (json is! Map<dynamic, dynamic>) {
      throw FormatException(
        'Expected a border point map, got ${json.runtimeType}.',
      );
    }
    final result = <String, BorderSpec>{};
    for (final MapEntry(:key, :value) in json.entries) {
      final port = _requireStringKey(key, 'border port');
      result[port] = _parseBorderSpec(port, value);
    }
    return result;
  }

  BorderSpec _parseBorderSpec(String port, Object? raw) => switch (raw) {
    null || 'default' || 'defaultEntry' => const BorderSpec.defaultEntry(),
    final String target => BorderSpec(branches: [TransitionSpec(to: target)]),
    final Map<dynamic, dynamic> map when map.containsKey('defaultEntry') =>
      _parseDefaultEntryMap(port, map),
    final Map<dynamic, dynamic> map => BorderSpec(
      branches: [TransitionSpec.fromJson(map)],
    ),
    final List<dynamic> list => BorderSpec(
      branches: [for (final item in list) parseSingleTransition(item)],
    ),
    _ => throw FormatException(
      'Border port "$port" must be empty, "default", a string, a map, or a '
      'list, got ${raw.runtimeType}.',
    ),
  };

  BorderSpec _parseDefaultEntryMap(String port, Map<dynamic, dynamic> raw) {
    if (raw.length > 1) {
      throw FormatException(
        'Border port "$port" with defaultEntry cannot specify extra keys.',
      );
    }
    final flag = raw['defaultEntry'];
    if (flag is! bool) {
      throw FormatException(
        'Border port "$port" defaultEntry must be a bool, '
        'got ${flag.runtimeType}.',
      );
    }
    return BorderSpec(isDefaultEntry: flag);
  }

  @override
  Map<String, dynamic> toJson(Map<String, BorderSpec> object) => {
    for (final MapEntry(:key, :value) in object.entries)
      key: value.isDefaultEntry
          ? const {'defaultEntry': true}
          : [for (final branch in value.branches) branch.toJson()],
  };
}

/// Converts `after:` blocks from either a duration-keyed map or an entry list.
final class AfterMapConverter
    implements JsonConverter<List<AfterSpec>, Object?> {
  /// Creates an [AfterMapConverter].
  const AfterMapConverter();

  @override
  List<AfterSpec> fromJson(Object? json) {
    if (json == null) return const [];
    if (json is Map<dynamic, dynamic>) {
      final result = <AfterSpec>[];
      for (final MapEntry(:key, :value) in json.entries) {
        final duration = '$key'.trim();
        if (duration.isEmpty) {
          throw const FormatException('After timer duration cannot be empty.');
        }
        final branches = parseTransitionList(value, nullAsInternal: true);
        for (final transition in branches) {
          result.add(AfterSpec(duration: duration, transition: transition));
        }
      }
      return result;
    }
    if (json is List<dynamic>) {
      return [for (final item in json) _parseAfterItem(item)];
    }
    throw FormatException(
      'Expected an after map or list, got ${json.runtimeType}.',
    );
  }

  AfterSpec _parseAfterItem(Object? raw) {
    if (raw is! Map<dynamic, dynamic>) {
      throw FormatException(
        'Each after list entry must be a map, got ${raw.runtimeType}.',
      );
    }
    final rawDuration = raw['duration'];
    if (rawDuration == null || '$rawDuration'.trim().isEmpty) {
      throw const FormatException(
        'Each after list entry must specify a non-empty "duration".',
      );
    }
    final rest = <dynamic, dynamic>{
      for (final MapEntry(:key, :value) in raw.entries)
        if (key != 'duration') key: value,
    };
    return AfterSpec(
      duration: '$rawDuration'.trim(),
      transition: TransitionSpec.fromJson(rest),
    );
  }

  @override
  List<Map<String, dynamic>> toJson(List<AfterSpec> object) => [
    for (final spec in object)
      {'duration': spec.duration, ...spec.transition.toJson()},
  ];
}

/// Converts an optional history default from a state name string or a map.
final class NullableHistoryDefaultConverter
    implements JsonConverter<HistoryDefaultSpec?, Object?> {
  /// Creates a [NullableHistoryDefaultConverter].
  const NullableHistoryDefaultConverter();

  @override
  HistoryDefaultSpec? fromJson(Object? json) {
    if (json == null) return null;
    if (json is String) return HistoryDefaultSpec(to: json);
    if (json is Map<dynamic, dynamic>) {
      return HistoryDefaultSpec.fromJson(json);
    }
    throw FormatException(
      'Expected a history default state name or map, got ${json.runtimeType}.',
    );
  }

  @override
  Map<String, dynamic>? toJson(HistoryDefaultSpec? object) => object?.toJson();
}

String _requireStringKey(Object? key, String context) {
  if (key is String && key.isNotEmpty) return key;
  throw FormatException(
    'Expected a non-empty string $context key, got "$key".',
  );
}
