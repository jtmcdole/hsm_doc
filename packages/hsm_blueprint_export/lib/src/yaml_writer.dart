import 'package:hsm_diagram/hsm_diagram.dart';

/// Serializes an [HsmDocument] into idiomatic, concise `.hsm.yaml` text.
String writeHsmYaml(HsmDocument document) {
  final buf = StringBuffer();
  if (document.machine case final machine?) {
    buf.writeln('machine: ${_scalar(machine)}');
  }
  if (document.color case final color?) {
    buf.writeln('color: ${_scalar(color)}');
  }
  if (document.initial case final initial?) {
    buf.writeln('initial: ${_scalar(initial)}');
  }
  if (document.initialAction case final action?) {
    buf.writeln('initialAction: ${_scalar(action)}');
  }
  _writeLifecycle(
    buf,
    indent: '',
    entry: document.entry,
    doActivity: document.doActivity,
    exit: document.exit,
    defer: document.defer,
  );
  _writeHandlers(
    buf,
    indent: '',
    on: document.on,
    after: document.after,
    completion: document.completion,
  );
  if (document.states.isNotEmpty) {
    buf.writeln('states:');
    for (final MapEntry(:key, :value) in document.states.entries) {
      _writeStateNode(buf, key, value, 1);
    }
  }
  if (document.regions.isNotEmpty) {
    buf.writeln('regions:');
    for (final MapEntry(:key, :value) in document.regions.entries) {
      _writeStateNode(buf, key, value, 1);
    }
  }
  return '$buf';
}

void _writeStateNode(
  StringBuffer buf,
  String id,
  StateNode node,
  int depth,
) {
  final indent = '  ' * depth;
  final childIndent = '  ' * (depth + 1);
  if (_isEmptyLeaf(node)) {
    buf.writeln('$indent${_key(id)}:');
    return;
  }

  buf.writeln('$indent${_key(id)}:');
  _writeStateMetadata(buf, node, childIndent);
  _writeLifecycle(
    buf,
    indent: childIndent,
    entry: node.entry,
    doActivity: node.doActivity,
    exit: node.exit,
    defer: node.defer,
  );
  _writeBorderMap(buf, childIndent, 'entryPoints', node.entryPoints);
  _writeBorderMap(buf, childIndent, 'exitPoints', node.exitPoints);
  _writeHandlers(
    buf,
    indent: childIndent,
    on: node.on,
    after: node.after,
    completion: node.completion,
  );
  _writePseudostateEdges(buf, node, childIndent);
  _writeNestedStates(buf, 'states', node.states, childIndent, depth + 2);
  _writeNestedStates(buf, 'regions', node.regions, childIndent, depth + 2);
}

void _writeStateMetadata(StringBuffer buf, StateNode node, String indent) {
  if (node.type case final type?
      when type != .composite || node.regions.isNotEmpty) {
    final typeName = type == .finish ? 'final' : type.name;
    buf.writeln('${indent}type: $typeName');
  }
  if (node.label case final label?) {
    buf.writeln('${indent}label: ${_scalar(label)}');
  }
  if (node.color case final color?) {
    buf.writeln('${indent}color: ${_scalar(color)}');
  }
  if (node.collapsed) {
    buf.writeln('${indent}collapsed: true');
  }
  if (node.initial case final initial?) {
    buf.writeln('${indent}initial: ${_scalar(initial)}');
  }
  if (node.initialAction case final action?) {
    buf.writeln('${indent}initialAction: ${_scalar(action)}');
  }
  _writeHistoryDefault(
    buf,
    indent,
    'shallowHistoryDefault',
    node.shallowHistoryDefault,
  );
  _writeHistoryDefault(
    buf,
    indent,
    'deepHistoryDefault',
    node.deepHistoryDefault,
  );
}

void _writePseudostateEdges(StringBuffer buf, StateNode node, String indent) {
  if (node.branches.isNotEmpty) {
    buf.writeln('${indent}branches:');
    for (final branch in node.branches) {
      buf.writeln('$indent  - ${_inlineTransition(branch)}');
    }
  }
  if (node.elseBranch case final fallback?) {
    buf.writeln('${indent}else: ${_inlineTransition(fallback)}');
  }
  if (node.targets.isNotEmpty) {
    buf.writeln('${indent}targets:');
    for (final target in node.targets) {
      buf.writeln('$indent  - ${_inlineTransition(target)}');
    }
  }
}

void _writeNestedStates(
  StringBuffer buf,
  String key,
  Map<String, StateNode> children,
  String indent,
  int childDepth,
) {
  if (children.isEmpty) return;
  buf.writeln('$indent$key:');
  for (final MapEntry(:key, :value) in children.entries) {
    _writeStateNode(buf, key, value, childDepth);
  }
}

void _writeLifecycle(
  StringBuffer buf, {
  required String indent,
  required String? entry,
  required String? doActivity,
  required String? exit,
  required List<String> defer,
}) {
  if (entry != null) buf.writeln('${indent}entry: ${_scalar(entry)}');
  if (doActivity != null) buf.writeln('${indent}do: ${_scalar(doActivity)}');
  if (exit != null) buf.writeln('${indent}exit: ${_scalar(exit)}');
  if (defer.isNotEmpty) {
    final items = [for (final ev in defer) _scalar(ev)].join(', ');
    buf.writeln('${indent}defer: [$items]');
  }
}

void _writeHistoryDefault(
  StringBuffer buf,
  String indent,
  String key,
  HistoryDefaultSpec? spec,
) {
  if (spec == null) return;
  if (spec.entry == null && spec.action == null) {
    buf.writeln('$indent$key: ${_scalar(spec.to)}');
    return;
  }
  final parts = <String>[
    'to: ${_scalar(spec.to)}',
    if (spec.entry case final e?) 'entry: ${_scalar(e)}',
    if (spec.action case final a?) 'action: ${_scalar(a)}',
  ];
  buf.writeln('$indent$key: { ${parts.join(', ')} }');
}

void _writeBorderMap(
  StringBuffer buf,
  String indent,
  String fieldName,
  Map<String, BorderSpec> ports,
) {
  if (ports.isEmpty) return;
  buf.writeln('$indent$fieldName:');
  for (final MapEntry(:key, :value) in ports.entries) {
    if (value.isDefaultEntry) {
      buf.writeln('$indent  ${_key(key)}:');
    } else if (value.branches.length == 1) {
      buf.writeln(
        '$indent  ${_key(key)}: ${_inlineTransition(value.branches.single)}',
      );
    } else {
      buf.writeln('$indent  ${_key(key)}:');
      for (final branch in value.branches) {
        buf.writeln('$indent    - ${_inlineTransition(branch)}');
      }
    }
  }
}

void _writeHandlers(
  StringBuffer buf, {
  required String indent,
  required Map<String, List<TransitionSpec>> on,
  required List<AfterSpec> after,
  required List<TransitionSpec> completion,
}) {
  _writeOnHandlers(buf, indent, on);
  if (after.isNotEmpty) {
    buf.writeln('${indent}after:');
    for (final spec in after) {
      final fields = <String>[
        'duration: ${_scalar(spec.duration)}',
        ..._transitionFields(spec.transition),
      ];
      buf.writeln('$indent  - { ${fields.join(', ')} }');
    }
  }
  if (completion.isNotEmpty) {
    buf.writeln('${indent}completion:');
    for (final branch in completion) {
      buf.writeln('$indent  - ${_inlineTransition(branch)}');
    }
  }
}

void _writeOnHandlers(
  StringBuffer buf,
  String indent,
  Map<String, List<TransitionSpec>> on,
) {
  if (on.isEmpty) return;
  buf.writeln('${indent}on:');
  for (final MapEntry(:key, :value) in on.entries) {
    if (value.length == 1) {
      buf.writeln('$indent  ${_key(key)}: ${_inlineTransition(value.single)}');
    } else {
      buf.writeln('$indent  ${_key(key)}:');
      for (final branch in value) {
        buf.writeln('$indent    - ${_inlineTransition(branch)}');
      }
    }
  }
}

String _inlineTransition(TransitionSpec t) {
  final fields = _transitionFields(t);
  if (fields.isEmpty) return '{}';
  if (fields.length == 1 && t.to != null && t.entry == null && t.exit == null) {
    return _scalar(t.to!);
  }
  return '{ ${fields.join(', ')} }';
}

List<String> _transitionFields(TransitionSpec t) => [
  if (t.to case final to?) 'to: ${_scalar(to)}',
  if (t.entry case final entry?) 'entry: ${_scalar(entry)}',
  if (t.exit case final exit?) 'exit: ${_scalar(exit)}',
  if (t.owner case final owner?) 'owner: ${_scalar(owner)}',
  if (t.guard case final guard?) 'guard: ${_scalar(guard)}',
  if (t.action case final action?) 'action: ${_scalar(action)}',
  if (t.kind != .local) 'kind: ${t.kind.name}',
  if (t.history != .none) 'history: ${t.history.name}',
];

bool _isEmptyLeaf(StateNode node) =>
    (node.type == null || node.type == .composite) &&
    node.label == null &&
    node.color == null &&
    !node.collapsed &&
    node.initial == null &&
    node.initialAction == null &&
    node.shallowHistoryDefault == null &&
    node.deepHistoryDefault == null &&
    node.entry == null &&
    node.doActivity == null &&
    node.exit == null &&
    node.defer.isEmpty &&
    node.entryPoints.isEmpty &&
    node.exitPoints.isEmpty &&
    node.on.isEmpty &&
    node.after.isEmpty &&
    node.completion.isEmpty &&
    node.branches.isEmpty &&
    node.elseBranch == null &&
    node.targets.isEmpty &&
    node.states.isEmpty &&
    node.regions.isEmpty;

String _key(String value) => _needsQuoting(value) ? _quote(value) : value;

String _scalar(String value) => _needsQuoting(value) ? _quote(value) : value;

bool _needsQuoting(String value) {
  if (value.isEmpty) return true;
  if (_reservedWords.contains(value.toLowerCase())) return true;
  return _unsafeYamlChars.hasMatch(value) ||
      value.startsWith(' ') ||
      value.endsWith(' ');
}

String _quote(String value) => "'${value.replaceAll("'", "''")}'";

const _reservedWords = {
  'true',
  'false',
  'null',
  'yes',
  'no',
  'on',
  'off',
  '~',
};

// matches YAML flow indicators, comments, quotes, leading tag/anchor markers, or newlines
final _unsafeYamlChars = RegExp(r'''[:\[\]{},#&*!|>'"%@`\n\r]''');
