import 'document.dart';

/// Severity of a semantic validation diagnostic.
enum DiagnosticSeverity {
  /// Structural or referential defect that violates statechart invariants.
  error,

  /// Non-fatal issue such as unused keys or possible symbol typos.
  warning,

  /// Informational note such as unused manifest declarations.
  info,
}

/// A semantic validation finding produced by [HsmValidator].
final class Diagnostic {
  /// Severity level of this finding.
  final DiagnosticSeverity severity;

  /// Owning state ID, or `null` when the issue applies to the root document.
  final String? stateId;

  /// Human-readable description of the defect.
  final String message;

  /// Creates a [Diagnostic].
  const Diagnostic({
    required this.severity,
    required this.message,
    this.stateId,
  });

  @override
  String toString() {
    final prefix = stateId == null ? 'root' : 'state "$stateId"';
    return '[${severity.name}] $prefix: $message';
  }
}

/// Validates referential and structural invariants of an [HsmDocument].
final class HsmValidator {
  /// Creates an [HsmValidator].
  const HsmValidator();

  /// Checks [document] and returns all discovered errors and warnings.
  List<Diagnostic> validate(HsmDocument document) {
    final diagnostics = <Diagnostic>[];
    final nodesById = <String, StateNode>{};
    final parentById = <String, String?>{};

    final rootChildren = document.isParallelRoot
        ? document.regions
        : document.states;
    _indexChildren(rootChildren, null, nodesById, parentById, diagnostics);

    _validateRoot(document, nodesById, parentById, diagnostics);
    for (final MapEntry(:key, :value) in rootChildren.entries) {
      _validateNode(key, value, nodesById, parentById, diagnostics);
    }

    return diagnostics;
  }

  void _indexChildren(
    Map<String, StateNode> children,
    String? parentId,
    Map<String, StateNode> nodesById,
    Map<String, String?> parentById,
    List<Diagnostic> diagnostics,
  ) {
    for (final MapEntry(:key, :value) in children.entries) {
      if (nodesById.containsKey(key)) {
        diagnostics.add(
          Diagnostic(
            severity: .error,
            stateId: key,
            message: 'Duplicate state ID "$key".',
          ),
        );
      } else {
        nodesById[key] = value;
        parentById[key] = parentId;
      }
      _indexChildren(value.states, key, nodesById, parentById, diagnostics);
      _indexChildren(value.regions, key, nodesById, parentById, diagnostics);
    }
  }

  void _validateRoot(
    HsmDocument document,
    Map<String, StateNode> nodesById,
    Map<String, String?> parentById,
    List<Diagnostic> diagnostics,
  ) {
    if (document.states.isNotEmpty && document.regions.isNotEmpty) {
      diagnostics.add(
        const Diagnostic(
          severity: .error,
          message: 'Root document cannot specify both "states" and "regions".',
        ),
      );
    }
    if (document.initial case final initialId?) {
      if (!nodesById.containsKey(initialId)) {
        diagnostics.add(
          Diagnostic(
            severity: .error,
            message: 'Initial state "$initialId" does not exist.',
          ),
        );
      }
    } else if (document.initialAction != null) {
      diagnostics.add(
        const Diagnostic(
          severity: .error,
          message: 'initialAction cannot be set without initial.',
        ),
      );
    }
    _validateHandlers(
      ownerId: null,
      on: document.on,
      after: document.after,
      completion: document.completion,
      nodesById: nodesById,
      parentById: parentById,
      diagnostics: diagnostics,
    );
  }

  void _validateNode(
    String id,
    StateNode node,
    Map<String, StateNode> nodesById,
    Map<String, String?> parentById,
    List<Diagnostic> diagnostics,
  ) {
    _validateNodeStructure(id, node, diagnostics);
    _validateInitialAndHistory(id, node, nodesById, parentById, diagnostics);
    _validateBorders(id, node, nodesById, parentById, diagnostics);
    _validateHandlers(
      ownerId: id,
      on: node.on,
      after: node.after,
      completion: node.completion,
      nodesById: nodesById,
      parentById: parentById,
      diagnostics: diagnostics,
    );
    _validatePseudostateEdges(id, node, nodesById, parentById, diagnostics);

    for (final MapEntry(:key, :value) in node.childMap.entries) {
      _validateNode(key, value, nodesById, parentById, diagnostics);
    }
  }

  void _validateNodeStructure(
    String id,
    StateNode node,
    List<Diagnostic> diagnostics,
  ) {
    if (node.states.isNotEmpty && node.regions.isNotEmpty) {
      diagnostics.add(
        Diagnostic(
          severity: .error,
          stateId: id,
          message: 'State "$id" cannot declare both "states" and "regions".',
        ),
      );
    }
    final kind = node.effectiveType;
    if (kind == .parallel && node.regions.isEmpty) {
      diagnostics.add(
        Diagnostic(
          severity: .error,
          stateId: id,
          message: 'Parallel state "$id" must define at least one region.',
        ),
      );
    }
    if (node.isLeaf &&
        (node.entryPoints.isNotEmpty || node.exitPoints.isNotEmpty)) {
      diagnostics.add(
        Diagnostic(
          severity: .error,
          stateId: id,
          message: 'Leaf state "$id" cannot declare entryPoints or exitPoints.',
        ),
      );
    }
  }

  void _validateInitialAndHistory(
    String id,
    StateNode node,
    Map<String, StateNode> nodesById,
    Map<String, String?> parentById,
    List<Diagnostic> diagnostics,
  ) {
    if (node.initial case final initialId?) {
      if (!nodesById.containsKey(initialId)) {
        diagnostics.add(
          Diagnostic(
            severity: .error,
            stateId: id,
            message: 'Initial state "$initialId" does not exist.',
          ),
        );
      } else if (!_isDescendantOf(initialId, id, parentById)) {
        diagnostics.add(
          Diagnostic(
            severity: .error,
            stateId: id,
            message: 'Initial state "$initialId" is not a descendant of "$id".',
          ),
        );
      }
    } else if (node.initialAction != null) {
      diagnostics.add(
        Diagnostic(
          severity: .error,
          stateId: id,
          message: 'initialAction cannot be set without initial.',
        ),
      );
    }

    _validateHistoryDefault(
      id,
      'shallowHistoryDefault',
      node.shallowHistoryDefault,
      nodesById,
      parentById,
      diagnostics,
    );
    _validateHistoryDefault(
      id,
      'deepHistoryDefault',
      node.deepHistoryDefault,
      nodesById,
      parentById,
      diagnostics,
    );
  }

  void _validateHistoryDefault(
    String ownerId,
    String fieldName,
    HistoryDefaultSpec? spec,
    Map<String, StateNode> nodesById,
    Map<String, String?> parentById,
    List<Diagnostic> diagnostics,
  ) {
    if (spec == null) return;
    final targetNode = nodesById[spec.to];
    if (targetNode == null) {
      diagnostics.add(
        Diagnostic(
          severity: .error,
          stateId: ownerId,
          message: '$fieldName target "${spec.to}" does not exist.',
        ),
      );
      return;
    }
    if (!_isDescendantOf(spec.to, ownerId, parentById)) {
      diagnostics.add(
        Diagnostic(
          severity: .error,
          stateId: ownerId,
          message: '$fieldName target "${spec.to}" is not inside "$ownerId".',
        ),
      );
    }
    if (spec.entry case final port?) {
      if (!targetNode.entryPoints.containsKey(port)) {
        diagnostics.add(
          Diagnostic(
            severity: .error,
            stateId: ownerId,
            message:
                '$fieldName entry point "$port" is not declared on "${spec.to}".',
          ),
        );
      }
    }
  }

  void _validateBorders(
    String id,
    StateNode node,
    Map<String, StateNode> nodesById,
    Map<String, String?> parentById,
    List<Diagnostic> diagnostics,
  ) {
    _validateEntryPoints(id, node, nodesById, parentById, diagnostics);
    _validateExitPoints(id, node, nodesById, parentById, diagnostics);
  }

  void _validateEntryPoints(
    String id,
    StateNode node,
    Map<String, StateNode> nodesById,
    Map<String, String?> parentById,
    List<Diagnostic> diagnostics,
  ) {
    for (final MapEntry(:key, :value) in node.entryPoints.entries) {
      if (value.isDefaultEntry) {
        if (node.effectiveType == .composite && node.initial == null) {
          diagnostics.add(
            Diagnostic(
              severity: .error,
              stateId: id,
              message:
                  'Default-entry EntryPoint "$key" requires composite state '
                  '"$id" to declare "initial".',
            ),
          );
        }
        continue;
      }
      if (value.branches.isEmpty) {
        diagnostics.add(
          Diagnostic(
            severity: .error,
            stateId: id,
            message: 'EntryPoint "$key" must declare at least one branch.',
          ),
        );
      }
      for (final branch in value.branches) {
        _validateTransition(
          ownerId: id,
          transition: branch,
          context: 'entryPoint "$key"',
          allowSameOwnerExit: true,
          nodesById: nodesById,
          parentById: parentById,
          diagnostics: diagnostics,
        );
      }
    }
  }

  void _validateExitPoints(
    String id,
    StateNode node,
    Map<String, StateNode> nodesById,
    Map<String, String?> parentById,
    List<Diagnostic> diagnostics,
  ) {
    for (final MapEntry(:key, :value) in node.exitPoints.entries) {
      if (value.isDefaultEntry) {
        diagnostics.add(
          Diagnostic(
            severity: .error,
            stateId: id,
            message: 'ExitPoint "$key" cannot use defaultEntry.',
          ),
        );
        continue;
      }
      if (value.branches.isEmpty) {
        diagnostics.add(
          Diagnostic(
            severity: .error,
            stateId: id,
            message: 'ExitPoint "$key" must declare at least one branch.',
          ),
        );
      }
      for (final branch in value.branches) {
        _validateTransition(
          ownerId: id,
          transition: branch,
          context: 'exitPoint "$key"',
          allowSameOwnerExit: false,
          nodesById: nodesById,
          parentById: parentById,
          diagnostics: diagnostics,
        );
      }
    }
  }

  void _validateHandlers({
    required String? ownerId,
    required Map<String, List<TransitionSpec>> on,
    required List<AfterSpec> after,
    required List<TransitionSpec> completion,
    required Map<String, StateNode> nodesById,
    required Map<String, String?> parentById,
    required List<Diagnostic> diagnostics,
  }) {
    for (final MapEntry(:key, :value) in on.entries) {
      for (final branch in value) {
        _validateTransition(
          ownerId: ownerId,
          transition: branch,
          context: 'on "$key"',
          allowSameOwnerExit: false,
          nodesById: nodesById,
          parentById: parentById,
          diagnostics: diagnostics,
        );
      }
    }
    for (final spec in after) {
      _validateTransition(
        ownerId: ownerId,
        transition: spec.transition,
        context: 'after "${spec.duration}"',
        allowSameOwnerExit: false,
        nodesById: nodesById,
        parentById: parentById,
        diagnostics: diagnostics,
      );
    }
    for (final branch in completion) {
      _validateTransition(
        ownerId: ownerId,
        transition: branch,
        context: 'completion',
        allowSameOwnerExit: false,
        nodesById: nodesById,
        parentById: parentById,
        diagnostics: diagnostics,
      );
    }
  }

  void _validatePseudostateEdges(
    String id,
    StateNode node,
    Map<String, StateNode> nodesById,
    Map<String, String?> parentById,
    List<Diagnostic> diagnostics,
  ) {
    final kind = node.effectiveType;
    if ((kind == .choice || kind == .junction) &&
        node.branches.isEmpty &&
        node.elseBranch == null) {
      diagnostics.add(
        Diagnostic(
          severity: .error,
          stateId: id,
          message:
              '${kind.name} "$id" must define at least one branch or else.',
        ),
      );
    }
    if (kind == .fork && node.targets.length < 2) {
      diagnostics.add(
        Diagnostic(
          severity: .error,
          stateId: id,
          message: 'Fork "$id" must define at least two targets.',
        ),
      );
    }
    for (final branch in node.branches) {
      _validateTransition(
        ownerId: id,
        transition: branch,
        context: 'branch',
        allowSameOwnerExit: false,
        nodesById: nodesById,
        parentById: parentById,
        diagnostics: diagnostics,
      );
    }
    if (node.elseBranch case final fallback?) {
      _validateTransition(
        ownerId: id,
        transition: fallback,
        context: 'else',
        allowSameOwnerExit: false,
        nodesById: nodesById,
        parentById: parentById,
        diagnostics: diagnostics,
      );
    }
    for (final target in node.targets) {
      _validateTransition(
        ownerId: id,
        transition: target,
        context: 'fork target',
        allowSameOwnerExit: false,
        nodesById: nodesById,
        parentById: parentById,
        diagnostics: diagnostics,
      );
    }
  }

  void _validateTransition({
    required String? ownerId,
    required TransitionSpec transition,
    required String context,
    required bool allowSameOwnerExit,
    required Map<String, StateNode> nodesById,
    required Map<String, String?> parentById,
    required List<Diagnostic> diagnostics,
  }) {
    if (transition.isInternal) return;
    if (transition.entry != null && transition.exit != null) {
      diagnostics.add(
        Diagnostic(
          severity: .error,
          stateId: ownerId,
          message: '$context cannot specify both "entry" and "exit".',
        ),
      );
      return;
    }
    if (transition.entry case final entryPort?) {
      _validateEntryReference(
        ownerId,
        transition.to,
        entryPort,
        context,
        nodesById,
        diagnostics,
      );
      return;
    }
    if (transition.exit case final exitPort?) {
      _validateExitReference(
        ownerId,
        transition,
        exitPort,
        context,
        allowSameOwnerExit,
        nodesById,
        parentById,
        diagnostics,
      );
      return;
    }
    if (transition.owner != null) {
      diagnostics.add(
        Diagnostic(
          severity: .error,
          stateId: ownerId,
          message: '$context cannot specify "owner" without "exit".',
        ),
      );
    }
    if (transition.to case final targetId?) {
      if (!nodesById.containsKey(targetId)) {
        diagnostics.add(
          Diagnostic(
            severity: .error,
            stateId: ownerId,
            message: '$context target "$targetId" does not exist.',
          ),
        );
      }
    }
  }

  void _validateEntryReference(
    String? ownerId,
    String? targetId,
    String entryPort,
    String context,
    Map<String, StateNode> nodesById,
    List<Diagnostic> diagnostics,
  ) {
    if (targetId == null) {
      diagnostics.add(
        Diagnostic(
          severity: .error,
          stateId: ownerId,
          message: '$context specifying entry "$entryPort" must also set "to".',
        ),
      );
      return;
    }
    final targetNode = nodesById[targetId];
    if (targetNode == null) {
      diagnostics.add(
        Diagnostic(
          severity: .error,
          stateId: ownerId,
          message: '$context target "$targetId" does not exist.',
        ),
      );
      return;
    }
    if (!targetNode.entryPoints.containsKey(entryPort)) {
      diagnostics.add(
        Diagnostic(
          severity: .error,
          stateId: ownerId,
          message:
              '$context entry point "$entryPort" is not declared on "$targetId".',
        ),
      );
    }
  }

  void _validateExitReference(
    String? ownerId,
    TransitionSpec transition,
    String exitPort,
    String context,
    bool allowSameOwnerExit,
    Map<String, StateNode> nodesById,
    Map<String, String?> parentById,
    List<Diagnostic> diagnostics,
  ) {
    if (transition.to != null) {
      diagnostics.add(
        Diagnostic(
          severity: .error,
          stateId: ownerId,
          message:
              '$context specifying exit "$exitPort" cannot also set "to"; '
              'use "owner" to disambiguate an ancestor.',
        ),
      );
      return;
    }
    if (transition.owner case final explicitOwner?) {
      final ownerNode = nodesById[explicitOwner];
      if (ownerNode == null) {
        diagnostics.add(
          Diagnostic(
            severity: .error,
            stateId: ownerId,
            message: '$context exit owner "$explicitOwner" does not exist.',
          ),
        );
      } else if (!ownerNode.exitPoints.containsKey(exitPort)) {
        diagnostics.add(
          Diagnostic(
            severity: .error,
            stateId: ownerId,
            message:
                '$context exit point "$exitPort" is not declared on '
                '"$explicitOwner".',
          ),
        );
      }
      return;
    }
    final resolvedOwner = resolveExitPointOwner(
      ownerId,
      exitPort,
      allowSameOwner: allowSameOwnerExit,
      nodesById: nodesById,
      parentById: parentById,
    );
    if (resolvedOwner == null) {
      diagnostics.add(
        Diagnostic(
          severity: .error,
          stateId: ownerId,
          message:
              '$context exit point "$exitPort" was not found on any '
              'enclosing ancestor.',
        ),
      );
    }
  }

  bool _isDescendantOf(
    String stateId,
    String ancestorId,
    Map<String, String?> parentById,
  ) {
    var cursor = parentById[stateId];
    while (cursor != null) {
      if (cursor == ancestorId) return true;
      cursor = parentById[cursor];
    }
    return false;
  }
}

/// Resolves the enclosing state ID that declares exit point [exitPort].
String? resolveExitPointOwner(
  String? sourceId,
  String exitPort, {
  required bool allowSameOwner,
  required Map<String, StateNode> nodesById,
  required Map<String, String?> parentById,
}) {
  if (sourceId == null) return null;
  var cursor = allowSameOwner ? sourceId : parentById[sourceId];
  while (cursor != null) {
    final node = nodesById[cursor];
    if (node != null && node.exitPoints.containsKey(exitPort)) {
      return cursor;
    }
    cursor = parentById[cursor];
  }
  return null;
}
