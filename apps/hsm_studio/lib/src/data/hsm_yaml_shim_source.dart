// Generated verbatim from packages/hsm_blueprint_export/lib/src/hsm_yaml.dart
// for zero-network injection into the package:dartpad virtual workspace.
// Verified byte-identical by test/dart_import_export_test.dart.
// ignore_for_file: lines_longer_than_80_chars

/// Verbatim source of `HsmYamlEncoder` injected into `lib/__hsm_yaml_shim.dart`.
const String kHsmYamlShimSource = r'''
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

import 'package:hierarchical_state_machine/hierarchical_state_machine.dart';

/// Supported layout directions for `.hsm.yaml` diagrams.
enum HsmYamlDirection {
  /// Left-to-right layout (`lr`).
  lr('lr'),

  /// Top-to-bottom layout (`tb`).
  tb('tb');

  /// The `.hsm.yaml` scalar representation of this direction.
  final String value;

  const HsmYamlDirection(this.value);
}

/// An encoder that converts a [MachineBlueprint] into an `.hsm.yaml` DSL
/// string.
final class HsmYamlEncoder<S, E> {
  /// Optional layout direction (`lr` or `tb`). Omitted when `null`.
  final HsmYamlDirection? direction;

  /// Optional override for the top-level `machine:` name.
  final String? machineName;

  /// Optional custom formatter for state IDs (defaults to `Enum.name` for
  /// enums, `'$id'` otherwise).
  final String Function(S stateId)? formatState;

  /// Optional custom formatter for event keys (defaults to `Enum.name` for
  /// enums, `'$event'` otherwise).
  final String Function(E event)? formatEvent;

  /// Optional custom formatter for border port enums (defaults to `port.name`).
  final String Function(Enum port)? formatPort;

  /// Optional custom formatter for transition guard closures.
  ///
  /// Returning a non-null, non-empty string overrides the default `guard` /
  /// `guard_N` placeholder label in emitted `.hsm.yaml`.
  final String? Function(Function guard)? formatGuard;

  /// Optional custom formatter for transition, initial, and history-default
  /// action closures.
  ///
  /// Returning a non-null, non-empty string overrides the default `action` /
  /// `onInit` / `historyAction` placeholder label in emitted `.hsm.yaml`.
  final String? Function(Function action)? formatAction;

  /// Optional custom formatter for state lifecycle callbacks (`entry`,
  /// `doActivity`, `exit`).
  ///
  /// Returning a non-null, non-empty string overrides the default `onEnter` /
  /// `doActivity` / `onExit` placeholder label in emitted `.hsm.yaml`.
  final String? Function(Function callback)? formatLifecycle;

  /// Creates a new [HsmYamlEncoder] with the specified options.
  const HsmYamlEncoder({
    this.direction,
    this.machineName,
    this.formatState,
    this.formatEvent,
    this.formatPort,
    this.formatGuard,
    this.formatAction,
    this.formatLifecycle,
  });

  /// Encodes the given [blueprint] into an `.hsm.yaml` DSL string.
  String encode(MachineBlueprint<S, E> blueprint) {
    final index = _BlueprintIndex<S, E>(
      blueprint.root,
      formatState: formatState,
    );
    final buffer = StringBuffer();
    final title =
        machineName ?? blueprint.name ?? index.stateKey(blueprint.root.id);
    buffer.writeln('machine: ${_yamlScalar(title)}');
    if (direction case final dir?) {
      buffer.writeln('direction: ${dir.value}');
    }

    final root = blueprint.root;
    if (root is CompositeBlueprint<S, E> && _canUnwrapCompositeRoot(root)) {
      _encodeUnwrappedRoot(root, buffer, index);
    } else {
      buffer.writeln('initial: ${_yamlScalar(index.stateKey(root.id))}');
      buffer.writeln('states:');
      _encodeNode(root, buffer, 1, index);
    }

    return '$buffer';
  }

  bool _canUnwrapCompositeRoot(CompositeBlueprint<S, E> root) =>
      root.children.isNotEmpty &&
      root.entry == null &&
      root.doActivity == null &&
      root.exit == null &&
      root.defer.isEmpty &&
      (root.on == null || root.on!.isEmpty) &&
      (root.after == null || root.after!.isEmpty) &&
      (root.completion == null || root.completion!.isEmpty) &&
      root.entryPoints.isEmpty &&
      root.exitPoints.isEmpty &&
      root.shallowHistoryDefault == null &&
      root.deepHistoryDefault == null;

  void _encodeUnwrappedRoot(
    CompositeBlueprint<S, E> root,
    StringBuffer buffer,
    _BlueprintIndex<S, E> index,
  ) {
    if (root.initial case final initialId?) {
      buffer.writeln('initial: ${_yamlScalar(index.stateKey(initialId))}');
    }
    if (root.initialAction case final action?) {
      buffer.writeln(
        'initialAction: ${_yamlScalar(_actionLabel(action, fallback: 'onInit'))}',
      );
    }
    buffer.writeln('states:');
    for (final child in root.children) {
      _encodeNode(child, buffer, 1, index);
    }
  }

  void _encodeNode(
    BasicBlueprint<S, E> node,
    StringBuffer buffer,
    int indent,
    _BlueprintIndex<S, E> index,
  ) {
    final spaces = '  ' * indent;
    final key = _yamlKey(index.stateKey(node.id));

    switch (node) {
      case CompositeBlueprint<S, E>():
        _encodeComposite(node, key, spaces, indent, buffer, index);
      case ParallelBlueprint<S, E>():
        _encodeParallel(node, key, spaces, indent, buffer, index);
      case ChoiceBlueprint<S, E>():
        _encodeChoice(node, key, spaces, buffer, index);
      case JunctionBlueprint<S, E>():
        _encodeJunction(node, key, spaces, buffer, index);
      case ForkBlueprint<S, E>():
        _encodeFork(node, key, spaces, buffer, index);
      case JoinBlueprint<S, E>():
        _encodeJoin(node, key, spaces, buffer, index);
      case FinalBlueprint<S, E>():
        buffer.writeln('$spaces$key:');
        buffer.writeln('$spaces  type: final');
      case TerminateBlueprint<S, E>():
        buffer.writeln('$spaces$key:');
        buffer.writeln('$spaces  type: terminate');
    }
  }

  void _encodeComposite(
    CompositeBlueprint<S, E> node,
    String key,
    String spaces,
    int indent,
    StringBuffer buffer,
    _BlueprintIndex<S, E> index,
  ) {
    if (_isEmptyLeaf(node)) {
      buffer.writeln('$spaces$key: {}');
      return;
    }

    buffer.writeln('$spaces$key:');
    final body = '$spaces  ';
    if (node.initial case final init?) {
      buffer.writeln('${body}initial: ${_yamlScalar(index.stateKey(init))}');
    }
    if (node.initialAction case final action?) {
      buffer.writeln(
        '${body}initialAction: ${_yamlScalar(_actionLabel(action, fallback: 'onInit'))}',
      );
    }
    _encodeHistoryDefault(
      'shallowHistoryDefault',
      node.shallowHistoryDefault,
      body,
      buffer,
      index,
    );
    _encodeHistoryDefault(
      'deepHistoryDefault',
      node.deepHistoryDefault,
      body,
      buffer,
      index,
    );
    _encodeLifecycle(
      entry: node.entry,
      doActivity: node.doActivity,
      exit: node.exit,
      defer: node.defer,
      body: body,
      buffer: buffer,
    );
    _encodeBorderPoints(
      'entryPoints',
      node.id,
      node.entryPoints,
      isExit: false,
      body: body,
      buffer: buffer,
      index: index,
    );
    _encodeBorderPoints(
      'exitPoints',
      node.id,
      node.exitPoints,
      isExit: true,
      body: body,
      buffer: buffer,
      index: index,
    );
    _encodeHandlers(
      sourceId: node.id,
      on: node.on,
      after: node.after,
      completion: node.completion,
      body: body,
      buffer: buffer,
      index: index,
    );
    if (node.children.isNotEmpty) {
      buffer.writeln('${body}states:');
      for (final child in node.children) {
        _encodeNode(child, buffer, indent + 2, index);
      }
    }
  }

  void _encodeParallel(
    ParallelBlueprint<S, E> node,
    String key,
    String spaces,
    int indent,
    StringBuffer buffer,
    _BlueprintIndex<S, E> index,
  ) {
    buffer.writeln('$spaces$key:');
    final body = '$spaces  ';
    buffer.writeln('${body}type: parallel');
    _encodeLifecycle(
      entry: node.entry,
      doActivity: node.doActivity,
      exit: node.exit,
      defer: node.defer,
      body: body,
      buffer: buffer,
    );
    _encodeBorderPoints(
      'entryPoints',
      node.id,
      node.entryPoints,
      isExit: false,
      body: body,
      buffer: buffer,
      index: index,
    );
    _encodeBorderPoints(
      'exitPoints',
      node.id,
      node.exitPoints,
      isExit: true,
      body: body,
      buffer: buffer,
      index: index,
    );
    _encodeHandlers(
      sourceId: node.id,
      on: node.on,
      after: node.after,
      completion: node.completion,
      body: body,
      buffer: buffer,
      index: index,
    );
    if (node.children.isNotEmpty) {
      buffer.writeln('${body}regions:');
      for (final region in node.children) {
        _encodeNode(region, buffer, indent + 2, index);
      }
    }
  }

  void _encodeChoice(
    ChoiceBlueprint<S, E> node,
    String key,
    String spaces,
    StringBuffer buffer,
    _BlueprintIndex<S, E> index,
  ) {
    buffer.writeln('$spaces$key:');
    final body = '$spaces  ';
    buffer.writeln('${body}type: choice');
    final branches = [
      for (final trans in node.transitions)
        for (final b in trans.transitions)
          _EdgeSpec<S>(
            target: b.target,
            entry: b.entry,
            exit: b.exit,
            owner: b.owner,
            guard: b.guard,
            action: b.action,
            kind: b.kind,
            history: b.history,
          ),
    ];
    _writeBranchList(
      'branches',
      node.id,
      branches,
      body: body,
      buffer: buffer,
      index: index,
      alwaysNumberGuards: true,
    );
    final def = node.defaultTransition;
    final elseSpec = _EdgeSpec<S>(
      target: def.target,
      entry: def.entry,
      exit: def.exit,
      owner: def.owner,
      guard: null,
      action: def.action,
      kind: def.kind,
      history: def.history,
    );
    buffer.writeln('${body}else: ${_formatEdge(node.id, elseSpec, index)}');
  }

  void _encodeJunction(
    JunctionBlueprint<S, E> node,
    String key,
    String spaces,
    StringBuffer buffer,
    _BlueprintIndex<S, E> index,
  ) {
    buffer.writeln('$spaces$key:');
    final body = '$spaces  ';
    buffer.writeln('${body}type: junction');
    final branches = [
      for (final trans in node.transitions)
        for (final b in trans.transitions)
          _EdgeSpec<S>(
            target: b.target,
            entry: b.entry,
            exit: b.exit,
            owner: b.owner,
            guard: b.guard,
            action: b.action,
            kind: b.kind,
            history: b.history,
          ),
    ];
    _writeBranchList(
      'branches',
      node.id,
      branches,
      body: body,
      buffer: buffer,
      index: index,
      alwaysNumberGuards: true,
    );
    if (node.defaultTransition case final def?) {
      final elseSpec = _EdgeSpec<S>(
        target: def.target,
        entry: def.entry,
        exit: def.exit,
        owner: def.owner,
        guard: null,
        action: def.action,
        kind: def.kind,
        history: def.history,
      );
      buffer.writeln('${body}else: ${_formatEdge(node.id, elseSpec, index)}');
    }
  }

  void _encodeFork(
    ForkBlueprint<S, E> node,
    String key,
    String spaces,
    StringBuffer buffer,
    _BlueprintIndex<S, E> index,
  ) {
    buffer.writeln('$spaces$key:');
    final body = '$spaces  ';
    buffer.writeln('${body}type: fork');
    if (node.transitions.isEmpty) return;
    buffer.writeln('${body}targets:');
    for (final trans in node.transitions) {
      final spec = _EdgeSpec<S>(
        target: trans.target,
        entry: trans.entry,
        guard: null,
        action: trans.action,
        kind: .local,
        history: trans.history,
      );
      buffer.writeln('$body  - ${_formatEdge(node.id, spec, index)}');
    }
  }

  void _encodeJoin(
    JoinBlueprint<S, E> node,
    String key,
    String spaces,
    StringBuffer buffer,
    _BlueprintIndex<S, E> index,
  ) {
    buffer.writeln('$spaces$key:');
    final body = '$spaces  ';
    buffer.writeln('${body}type: join');
    final branches = [
      for (final comp in node.transitions)
        _EdgeSpec<S>(
          target: comp.target,
          entry: comp.entry,
          exit: comp.exit,
          owner: comp.owner,
          guard: comp.guard,
          action: comp.action,
          kind: comp.kind,
          history: comp.history,
        ),
    ];
    _writeBranchList(
      'branches',
      node.id,
      branches,
      body: body,
      buffer: buffer,
      index: index,
      alwaysNumberGuards: true,
      isJoin: true,
    );
    if (node.defaultTransition case final def?) {
      final elseSpec = _EdgeSpec<S>(
        target: def.target,
        entry: def.entry,
        exit: def.exit,
        owner: def.owner,
        guard: null,
        action: def.action,
        kind: def.kind,
        history: def.history,
      );
      buffer.writeln(
        '${body}else: ${_formatEdge(node.id, elseSpec, index, isJoin: true)}',
      );
    }
  }

  void _encodeHistoryDefault(
    String fieldName,
    HistoryDefaultBlueprint<S>? spec,
    String body,
    StringBuffer buffer,
    _BlueprintIndex<S, E> index,
  ) {
    if (spec == null) return;
    final targetKey = _yamlScalar(index.stateKey(spec.target));
    if (spec.entry == null && spec.action == null) {
      buffer.writeln('$body$fieldName: $targetKey');
      return;
    }
    final fields = <String>[
      'to: $targetKey',
      if (spec.entry case final e?) 'entry: ${_yamlScalar(_portName(e))}',
      if (spec.action case final a?)
        'action: ${_yamlScalar(_actionLabel(a, fallback: 'historyAction'))}',
    ];
    buffer.writeln('$body$fieldName: { ${fields.join(', ')} }');
  }

  void _encodeLifecycle({
    required StateFunction? entry,
    required ActivityFunction? doActivity,
    required StateFunction? exit,
    required Set<E> defer,
    required String body,
    required StringBuffer buffer,
  }) {
    if (entry case final fn?) {
      buffer.writeln(
        '${body}entry: ${_yamlScalar(_lifecycleLabel(fn, fallback: 'onEnter'))}',
      );
    }
    if (doActivity case final fn?) {
      buffer.writeln(
        '${body}do: ${_yamlScalar(_lifecycleLabel(fn, fallback: 'doActivity'))}',
      );
    }
    if (exit case final fn?) {
      buffer.writeln(
        '${body}exit: ${_yamlScalar(_lifecycleLabel(fn, fallback: 'onExit'))}',
      );
    }
    if (defer.isNotEmpty) {
      final items = [
        for (final event in defer) _yamlScalar(_eventKey(event)),
      ].join(', ');
      buffer.writeln('${body}defer: [$items]');
    }
  }

  void _encodeBorderPoints(
    String fieldName,
    S ownerId,
    Map<Enum, BorderTransitionBlueprint<S, E>> ports, {
    required bool isExit,
    required String body,
    required StringBuffer buffer,
    required _BlueprintIndex<S, E> index,
  }) {
    if (ports.isEmpty) return;
    buffer.writeln('$body$fieldName:');
    for (final MapEntry(key: port, value: spec) in ports.entries) {
      final portKey = _yamlKey(_portName(port));
      if (spec.isDefaultEntry) {
        buffer.writeln('$body  $portKey: default');
        continue;
      }
      final edges = _orderBranches([
        for (final b in spec.branches)
          _EdgeSpec<S>(
            target: b.target,
            entry: b.entry,
            exit: b.exit,
            owner: b.owner,
            guard: b.guard,
            action: b.action,
            kind: b.kind ?? (isExit ? .external : .local),
            history: b.history,
            explicitBorderKind: b.kind,
          ),
      ]);
      _writeNamedEdges(
        portKey,
        ownerId,
        edges,
        indent: '$body  ',
        buffer: buffer,
        index: index,
        isEntryPort: !isExit,
        isExitPort: isExit,
      );
    }
  }

  void _encodeHandlers({
    required S sourceId,
    required Map<E, TransitionBlueprint<S, E>>? on,
    required List<AfterBlueprint<S>>? after,
    required List<CompletionBlueprint<S>>? completion,
    required String body,
    required StringBuffer buffer,
    required _BlueprintIndex<S, E> index,
  }) {
    _encodeOnMap(sourceId, on, body, buffer, index);
    _encodeAfterMap(sourceId, after, body, buffer, index);
    _encodeCompletions(sourceId, completion, body, buffer, index);
  }

  void _encodeOnMap(
    S sourceId,
    Map<E, TransitionBlueprint<S, E>>? on,
    String body,
    StringBuffer buffer,
    _BlueprintIndex<S, E> index,
  ) {
    if (on == null || on.isEmpty) return;
    buffer.writeln('${body}on:');
    for (final MapEntry(key: event, value: trans) in on.entries) {
      final eventKey = _yamlKey(_eventKey(event));
      final edges = _orderBranches([
        for (final b in trans.transitions)
          _EdgeSpec<S>(
            target: b.target,
            entry: b.entry,
            exit: b.exit,
            owner: b.owner,
            guard: b.guard,
            action: b.action,
            kind: b.kind,
            history: b.history,
          ),
      ]);
      _writeNamedEdges(
        eventKey,
        sourceId,
        edges,
        indent: '$body  ',
        buffer: buffer,
        index: index,
      );
    }
  }

  void _encodeAfterMap(
    S sourceId,
    List<AfterBlueprint<S>>? after,
    String body,
    StringBuffer buffer,
    _BlueprintIndex<S, E> index,
  ) {
    if (after == null || after.isEmpty) return;
    final grouped = <String, List<_EdgeSpec<S>>>{};
    for (final timer in after) {
      final key = _formatDuration(timer.duration);
      (grouped[key] ??= []).add(
        _EdgeSpec<S>(
          target: timer.target,
          entry: timer.entry,
          exit: timer.exit,
          owner: timer.owner,
          guard: timer.guard,
          action: timer.action,
          kind: timer.kind,
          history: timer.history,
        ),
      );
    }
    buffer.writeln('${body}after:');
    for (final MapEntry(key: durKey, value: rawEdges) in grouped.entries) {
      final edges = _orderBranches(rawEdges);
      _writeNamedEdges(
        durKey,
        sourceId,
        edges,
        indent: '$body  ',
        buffer: buffer,
        index: index,
      );
    }
  }

  void _encodeCompletions(
    S sourceId,
    List<CompletionBlueprint<S>>? completion,
    String body,
    StringBuffer buffer,
    _BlueprintIndex<S, E> index,
  ) {
    if (completion == null || completion.isEmpty) return;
    final edges = _orderBranches([
      for (final c in completion)
        _EdgeSpec<S>(
          target: c.target,
          entry: c.entry,
          exit: c.exit,
          owner: c.owner,
          guard: c.guard,
          action: c.action,
          kind: c.kind,
          history: c.history,
        ),
    ]);
    if (edges.length == 1) {
      final formatted = _formatEdge(
        sourceId,
        edges.single,
        index,
        guardLabel: _resolveGuardLabel(edges.single, fallback: 'guard'),
      );
      buffer.writeln('${body}completion: $formatted');
      return;
    }
    _writeBranchList(
      'completion',
      sourceId,
      edges,
      body: body,
      buffer: buffer,
      index: index,
    );
  }

  void _writeNamedEdges(
    String entryKey,
    S sourceId,
    List<_EdgeSpec<S>> edges, {
    required String indent,
    required StringBuffer buffer,
    required _BlueprintIndex<S, E> index,
    bool isEntryPort = false,
    bool isExitPort = false,
  }) {
    if (edges.isEmpty) return;
    if (edges.length == 1) {
      final formatted = _formatEdge(
        sourceId,
        edges.single,
        index,
        guardLabel: _resolveGuardLabel(edges.single, fallback: 'guard'),
        isEntryPort: isEntryPort,
        isExitPort: isExitPort,
      );
      buffer.writeln('$indent$entryKey: $formatted');
      return;
    }

    buffer.writeln('$indent$entryKey:');
    final fallbackCount = _countFallbackGuarded(edges);
    var guardIdx = 0;
    for (final edge in edges) {
      final custom = _customGuardLabel(edge.guard);
      final guardLabel = edge.hasGuard
          ? (custom ?? (fallbackCount > 1 ? 'guard_${++guardIdx}' : 'guard'))
          : null;
      final formatted = _formatEdge(
        sourceId,
        edge,
        index,
        guardLabel: guardLabel,
        isEntryPort: isEntryPort,
        isExitPort: isExitPort,
      );
      buffer.writeln('$indent  - $formatted');
    }
  }

  void _writeBranchList(
    String fieldName,
    S sourceId,
    List<_EdgeSpec<S>> rawEdges, {
    required String body,
    required StringBuffer buffer,
    required _BlueprintIndex<S, E> index,
    bool alwaysNumberGuards = false,
    bool isJoin = false,
  }) {
    if (rawEdges.isEmpty) return;
    final edges = _orderBranches(rawEdges);
    final fallbackCount = _countFallbackGuarded(edges);
    var guardIdx = 0;
    buffer.writeln('$body$fieldName:');
    for (final edge in edges) {
      final custom = _customGuardLabel(edge.guard);
      final guardLabel = edge.hasGuard
          ? (custom ??
                ((alwaysNumberGuards || fallbackCount > 1)
                    ? 'guard_${++guardIdx}'
                    : 'guard'))
          : null;
      final formatted = _formatEdge(
        sourceId,
        edge,
        index,
        guardLabel: guardLabel,
        isJoin: isJoin,
      );
      buffer.writeln('$body  - $formatted');
    }
  }

  String _formatEdge(
    S sourceId,
    _EdgeSpec<S> edge,
    _BlueprintIndex<S, E> index, {
    String? guardLabel,
    bool isEntryPort = false,
    bool isExitPort = false,
    bool isJoin = false,
  }) {
    if (edge.isInternal) {
      return _formatInternalEdge(edge, guardLabel: guardLabel);
    }

    final fields = _buildEdgeFields(
      sourceId,
      edge,
      index,
      guardLabel: guardLabel,
      isEntryPort: isEntryPort,
      isExitPort: isExitPort,
      isJoin: isJoin,
    );
    if (fields.length == 1 &&
        edge.target != null &&
        edge.entry == null &&
        edge.exit == null) {
      return _yamlScalar(index.stateKey(edge.target as S));
    }
    return '{ ${fields.join(', ')} }';
  }

  String _formatInternalEdge(_EdgeSpec<S> edge, {String? guardLabel}) {
    final fields = <String>[
      if (guardLabel != null) 'guard: ${_yamlScalar(guardLabel)}',
      if (edge.action case final a?)
        'action: ${_yamlScalar(_actionLabel(a, fallback: 'action'))}',
    ];
    return fields.isEmpty ? '{}' : '{ ${fields.join(', ')} }';
  }

  List<String> _buildEdgeFields(
    S sourceId,
    _EdgeSpec<S> edge,
    _BlueprintIndex<S, E> index, {
    required String? guardLabel,
    required bool isEntryPort,
    required bool isExitPort,
    required bool isJoin,
  }) {
    final emitKind = _kindToEmit(
      sourceId,
      edge,
      index,
      isEntryPort: isEntryPort,
      isExitPort: isExitPort,
    );
    final ownerToEmit = _ownerToEmit(sourceId, edge, index, isJoin: isJoin);
    return [
      if (edge.target case final t?) 'to: ${_yamlScalar(index.stateKey(t))}',
      if (edge.entry case final e?) 'entry: ${_yamlScalar(_portName(e))}',
      if (edge.exit case final x?) 'exit: ${_yamlScalar(_portName(x))}',
      if (ownerToEmit case final o?) 'owner: ${_yamlScalar(index.stateKey(o))}',
      if (guardLabel != null) 'guard: ${_yamlScalar(guardLabel)}',
      if (edge.action case final a?)
        'action: ${_yamlScalar(_actionLabel(a, fallback: 'action'))}',
      if (emitKind != null) 'kind: $emitKind',
      if (edge.history != .none) 'history: ${edge.history.name}',
    ];
  }

  String? _kindToEmit(
    S sourceId,
    _EdgeSpec<S> edge,
    _BlueprintIndex<S, E> index, {
    required bool isEntryPort,
    required bool isExitPort,
  }) {
    if (isEntryPort) return null;
    if (isExitPort) {
      return edge.explicitBorderKind == .local ? 'local' : null;
    }
    if (edge.kind == .local &&
        edge.target != null &&
        edge.entry == null &&
        edge.exit == null &&
        index.isHierarchicalRelation(sourceId, edge.target as S)) {
      return 'local';
    }
    return null;
  }

  S? _ownerToEmit(
    S sourceId,
    _EdgeSpec<S> edge,
    _BlueprintIndex<S, E> index, {
    required bool isJoin,
  }) {
    if (edge.exit == null) return null;
    if (edge.owner != null) return edge.owner;
    if (isJoin) {
      return index.resolveJoinExitOwner(sourceId, edge.exit!);
    }
    return null;
  }

  List<_EdgeSpec<S>> _orderBranches(List<_EdgeSpec<S>> edges) {
    if (edges.length <= 1) return edges;
    final guarded = <_EdgeSpec<S>>[];
    final unguarded = <_EdgeSpec<S>>[];
    for (final edge in edges) {
      if (edge.hasGuard) {
        guarded.add(edge);
      } else {
        unguarded.add(edge);
      }
    }
    return [...guarded, ...unguarded];
  }

  int _countFallbackGuarded(List<_EdgeSpec<S>> edges) {
    var count = 0;
    for (final edge in edges) {
      if (edge.hasGuard && _customGuardLabel(edge.guard) == null) count++;
    }
    return count;
  }

  String? _customGuardLabel(Function? guard) {
    if (guard == null) return null;
    final label = formatGuard?.call(guard)?.trim();
    return (label == null || label.isEmpty) ? null : label;
  }

  String? _resolveGuardLabel(_EdgeSpec<S> edge, {required String fallback}) {
    if (!edge.hasGuard) return null;
    return _customGuardLabel(edge.guard) ?? fallback;
  }

  String _actionLabel(Function action, {required String fallback}) {
    final custom =
        formatAction?.call(action)?.trim() ??
        formatLifecycle?.call(action)?.trim();
    return (custom != null && custom.isNotEmpty) ? custom : fallback;
  }

  String _lifecycleLabel(Function callback, {required String fallback}) {
    final custom = formatLifecycle?.call(callback)?.trim();
    return (custom != null && custom.isNotEmpty) ? custom : fallback;
  }

  bool _isEmptyLeaf(CompositeBlueprint<S, E> node) =>
      node.children.isEmpty &&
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
      (node.on == null || node.on!.isEmpty) &&
      (node.after == null || node.after!.isEmpty) &&
      (node.completion == null || node.completion!.isEmpty);

  String _eventKey(E event) {
    if (formatEvent case final fmt?) return fmt(event);
    if (event is Enum) return event.name;
    return '$event';
  }

  String _portName(Enum port) {
    if (formatPort case final fmt?) return fmt(port);
    return port.name;
  }

  String _formatDuration(Duration duration) {
    final us = duration.inMicroseconds;
    if (us == 0) return '0ms';
    if (us % Duration.microsecondsPerDay == 0) return '${duration.inDays}d';
    if (us % Duration.microsecondsPerHour == 0) return '${duration.inHours}h';
    if (us % Duration.microsecondsPerMinute == 0) {
      return '${duration.inMinutes}m';
    }
    if (us % Duration.microsecondsPerSecond == 0) {
      return '${duration.inSeconds}s';
    }
    if (us % Duration.microsecondsPerMillisecond == 0) {
      return '${duration.inMilliseconds}ms';
    }
    return '${us}us';
  }
}

/// Extension on [MachineBlueprint] to provide easy `.hsm.yaml` generation.
extension HsmYamlExtension<S, E> on MachineBlueprint<S, E> {
  /// Converts this blueprint into an `.hsm.yaml` DSL string representation.
  String toHsmYaml({
    HsmYamlDirection? direction,
    String? machineName,
    String Function(S stateId)? formatState,
    String Function(E event)? formatEvent,
    String Function(Enum port)? formatPort,
    String? Function(Function guard)? formatGuard,
    String? Function(Function action)? formatAction,
    String? Function(Function callback)? formatLifecycle,
  }) {
    return HsmYamlEncoder<S, E>(
      direction: direction,
      machineName: machineName,
      formatState: formatState,
      formatEvent: formatEvent,
      formatPort: formatPort,
      formatGuard: formatGuard,
      formatAction: formatAction,
      formatLifecycle: formatLifecycle,
    ).encode(this);
  }
}

final class _EdgeSpec<S> {
  final S? target;
  final Enum? entry;
  final Enum? exit;
  final S? owner;
  final Function? guard;
  final Function? action;
  final TransitionKind kind;
  final HistoryType history;
  final TransitionKind? explicitBorderKind;

  const _EdgeSpec({
    this.target,
    this.entry,
    this.exit,
    this.owner,
    required this.guard,
    required this.action,
    required this.kind,
    required this.history,
    this.explicitBorderKind,
  });

  bool get hasGuard => guard != null;
  bool get hasAction => action != null;
  bool get isInternal => target == null && entry == null && exit == null;
}

final class _BlueprintIndex<S, E> {
  final String Function(S stateId)? formatState;
  final Map<S, String> _keys = {};
  final Set<String> _usedKeys = {};
  final Map<S, List<S>> _pathsById = {};
  final Map<S, List<BasicBlueprint<S, E>>> _joinAncestors = {};

  _BlueprintIndex(BasicBlueprint<S, E> root, {this.formatState}) {
    _indexTree(root, const []);
    _collectJoinAncestors(root);
  }

  String stateKey(S id) {
    if (_keys[id] case final existing?) return existing;
    final key = _allocateKey(id);
    _keys[id] = key;
    return key;
  }

  /// Returns `true` when [sourceId] and [targetId] are identical or share an
  /// ancestor-descendant relationship (where `local` vs `external` differs).
  bool isHierarchicalRelation(S sourceId, S targetId) {
    if (sourceId == targetId) return true;
    final srcPath = _pathsById[sourceId];
    final tgtPath = _pathsById[targetId];
    if (srcPath == null || tgtPath == null) return false;
    return _isPrefix(srcPath, tgtPath) || _isPrefix(tgtPath, srcPath);
  }

  /// Resolves an explicit ancestor owner when a [JoinBlueprint] targets an
  /// ancestor [exitPort] whose nearest syntactic ancestor differs from its
  /// synchronized parallel ancestor chain.
  S? resolveJoinExitOwner(S joinId, Enum exitPort) {
    final ancestors = _joinAncestors[joinId];
    if (ancestors == null || ancestors.isEmpty) return null;
    for (var i = ancestors.length - 1; i >= 0; i--) {
      final anc = ancestors[i];
      final hasExit = switch (anc) {
        CompositeBlueprint<S, E>(:final exitPoints) => exitPoints.containsKey(
          exitPort,
        ),
        ParallelBlueprint<S, E>(:final exitPoints) => exitPoints.containsKey(
          exitPort,
        ),
        _ => false,
      };
      if (hasExit) return anc.id;
    }
    return null;
  }

  void _indexTree(BasicBlueprint<S, E> node, List<S> ancestors) {
    final path = [...ancestors, node.id];
    _pathsById.putIfAbsent(node.id, () => path);
    stateKey(node.id);
    final children = switch (node) {
      CompositeBlueprint<S, E>(:final children) ||
      ParallelBlueprint<S, E>(:final children) => children,
      _ => null,
    };
    if (children == null) return;
    for (final child in children) {
      _indexTree(child, path);
    }
  }

  String _allocateKey(S id) {
    final raw = _rawStateName(id);
    if (_usedKeys.add(raw)) return raw;
    if (id is Enum) {
      final qualified = '${id.runtimeType}_${id.name}';
      if (_usedKeys.add(qualified)) return qualified;
    }
    var suffix = 2;
    while (!_usedKeys.add('${raw}_$suffix')) {
      suffix++;
    }
    return '${raw}_$suffix';
  }

  String _rawStateName(S id) {
    if (formatState case final fmt?) return fmt(id);
    if (id is Enum) return id.name;
    return '$id';
  }

  bool _isPrefix(List<S> shorter, List<S> longer) {
    if (shorter.length > longer.length) return false;
    for (var i = 0; i < shorter.length; i++) {
      if (shorter[i] != longer[i]) return false;
    }
    return true;
  }

  void _collectJoinAncestors(BasicBlueprint<S, E> root) {
    final joinIds = <S>{};
    final incomingPaths = <S, List<List<BasicBlueprint<S, E>>>>{};
    _scanJoinSources(root, const [], joinIds, incomingPaths);

    for (final joinId in joinIds) {
      final paths = incomingPaths[joinId];
      if (paths == null || paths.isEmpty) continue;
      final prefixLen = _commonPrefixLength(paths);
      if (prefixLen > 0 &&
          paths.first[prefixLen - 1] is ParallelBlueprint<S, E>) {
        _joinAncestors[joinId] = paths.first.sublist(0, prefixLen - 1);
      }
    }
  }

  void _scanJoinSources(
    BasicBlueprint<S, E> node,
    List<BasicBlueprint<S, E>> ancestors,
    Set<S> joinIds,
    Map<S, List<List<BasicBlueprint<S, E>>>> incomingPaths,
  ) {
    if (node is JoinBlueprint<S, E>) {
      joinIds.add(node.id);
      return;
    }
    final (completions, children) = switch (node) {
      CompositeBlueprint<S, E>(:final completion, :final children) ||
      ParallelBlueprint<S, E>(
        :final completion,
        :final children,
      ) => (completion, children),
      _ => (null, null),
    };
    if (completions != null) {
      final path = [...ancestors, node];
      for (final comp in completions) {
        if (comp.entry == null && comp.exit == null && comp.target != null) {
          (incomingPaths[comp.target as S] ??= []).add(path);
        }
      }
    }
    if (children == null) return;
    final childAncestors = [...ancestors, node];
    for (final child in children) {
      _scanJoinSources(child, childAncestors, joinIds, incomingPaths);
    }
  }

  int _commonPrefixLength(List<List<BasicBlueprint<S, E>>> paths) {
    var length = paths.first.length;
    for (var p = 1; p < paths.length; p++) {
      final other = paths[p];
      var i = 0;
      while (i < length &&
          i < other.length &&
          identical(paths.first[i], other[i])) {
        i++;
      }
      length = i;
    }
    return length;
  }
}

final _bareYamlScalar = RegExp(r'^[A-Za-z_][A-Za-z0-9_-]*$');

const _reservedYamlLiterals = {
  'true',
  'false',
  'null',
  'yes',
  'no',
  'on',
  'off',
  '~',
};

String _yamlKey(String value) => _yamlScalar(value);

String _yamlScalar(String value) {
  if (_bareYamlScalar.hasMatch(value) &&
      !_reservedYamlLiterals.contains(value.toLowerCase())) {
    return value;
  }
  final escaped = value
      .replaceAll(r'\', r'\\')
      .replaceAll('"', r'\"')
      .replaceAll('\n', r'\n')
      .replaceAll('\r', r'\r')
      .replaceAll('\t', r'\t');
  return '"$escaped"';
}
''';
