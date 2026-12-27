import 'package:hsm_diagram/hsm_diagram.dart';

/// Semantic category for styling badges in the auto-complete popup.
enum CompletionKind {
  /// State or pseudostate identifier.
  state,

  /// Border `EntryPoint` or `ExitPoint` port name.
  port,

  /// Guard predicate identifier.
  guard,

  /// Action or lifecycle callback identifier.
  action,

  /// Event identifier.
  event,

  /// Built-in DSL enum literal (`parallel`, `external`, `deep`, `tb`, etc.).
  enumLiteral,

  /// Transition map property key (`to: `, `entry: `, `guard: `, etc.).
  propertyKey,
}

/// A single suggestion displayed in the editor's auto-complete popup.
final class CompletionItem {
  /// Display label shown on the left side of the popup row.
  final String label;

  /// Exact text inserted to replace `[CompletionResult.replaceStart]..replaceEnd`.
  final String insertText;

  /// Right-aligned kind badge (`state`, `parallel`, `entry`, `exit`, `guard`, etc.).
  final String badge;

  /// Category used for tinting the kind badge.
  final CompletionKind kind;

  /// Lower priority ranks earlier before alphabetical tie-breaking.
  final int priority;

  /// Creates a [CompletionItem].
  const CompletionItem({
    required this.label,
    required this.insertText,
    required this.badge,
    required this.kind,
    this.priority = 10,
  });
}

/// Result of querying [CompletionEngine.complete] at a caret offset.
final class CompletionResult {
  /// Character offset in the document where replacement begins.
  final int replaceStart;

  /// Character offset in the document where replacement ends (caret position).
  final int replaceEnd;

  /// Raw typed prefix used to filter [items].
  final String prefix;

  /// Ranked, filtered suggestions (empty when no completions apply).
  final List<CompletionItem> items;

  /// Creates a [CompletionResult].
  const CompletionResult({
    required this.replaceStart,
    required this.replaceEnd,
    required this.prefix,
    required this.items,
  });

  /// Empty completion result indicating the popup should stay hidden.
  static const empty = CompletionResult(
    replaceStart: 0,
    replaceEnd: 0,
    prefix: '',
    items: [],
  );

  /// Whether at least one completion item is available.
  bool get isNotEmpty => items.isNotEmpty;
}

/// Pre-indexed symbol catalog built from the last valid [HsmDocument] so
/// auto-complete stays rich even while the current line is half-typed.
final class CompletionCatalog {
  /// Synthetic root container key.
  static const rootId = '__root__';

  /// All states, regions, and pseudostates indexed by ID.
  final Map<String, StateNode> statesById;

  /// Parent container ID (`rootId` for top-level states).
  final Map<String, String> parentById;

  /// Direct child IDs in declaration order for every container (including `rootId`).
  final Map<String, List<String>> directChildrenByOwner;

  /// Declared `EntryPoint` names per state ID.
  final Map<String, List<String>> entryPointsByState;

  /// Declared `ExitPoint` names per state ID.
  final Map<String, List<String>> exitPointsByState;

  /// Known event identifiers across `events:`, `on:`, and `defer:`.
  final List<String> events;

  /// Known normalized guard identifiers across `guards:` and `guard:`.
  final List<String> guards;

  /// Known action/activity identifiers across `actions:`, `action:`, `entry:`,
  /// `do:`, `exit:`, and `initialAction:`.
  final List<String> actions;

  /// Creates a [CompletionCatalog].
  const CompletionCatalog({
    required this.statesById,
    required this.parentById,
    required this.directChildrenByOwner,
    required this.entryPointsByState,
    required this.exitPointsByState,
    required this.events,
    required this.guards,
    required this.actions,
  });

  /// Empty catalog used before any valid document exists.
  static const empty = CompletionCatalog(
    statesById: {},
    parentById: {},
    directChildrenByOwner: {},
    entryPointsByState: {},
    exitPointsByState: {},
    events: [],
    guards: [],
    actions: [],
  );

  /// Indexes [document] into a [CompletionCatalog].
  factory CompletionCatalog.fromDocument(HsmDocument? document) {
    if (document == null) return empty;
    return _CatalogBuilder(document).build();
  }

  /// Concise kind badge for [stateId] (`state`, `composite`, `parallel`, etc.).
  String badgeForState(String stateId) {
    final node = statesById[stateId];
    if (node == null) return 'state';
    final kind = node.effectiveType;
    if (kind == .composite) {
      return node.isLeaf ? 'state' : 'composite';
    }
    if (kind == .finish) return 'final';
    return kind.name;
  }

  /// Returns all enclosing ancestor state IDs of [stateId] (nearest first),
  /// optionally including [stateId] itself when [includeSelf] is true.
  List<String> ancestorsOf(String stateId, {bool includeSelf = false}) {
    final result = <String>[];
    var cursor = includeSelf ? stateId : parentById[stateId];
    while (cursor != null && cursor != rootId) {
      result.add(cursor);
      cursor = parentById[cursor];
    }
    return result;
  }
}

final class _CatalogBuilder {
  final HsmDocument _doc;
  final Map<String, StateNode> _states = {};
  final Map<String, String> _parents = {};
  final Map<String, List<String>> _children = {};
  final Map<String, List<String>> _entryPoints = {};
  final Map<String, List<String>> _exitPoints = {};
  final Set<String> _events = {};
  final Set<String> _guards = {};
  final Set<String> _actions = {};

  _CatalogBuilder(this._doc);

  CompletionCatalog build() {
    if (_doc.events case final list?) _events.addAll(list);
    if (_doc.guards case final list?) {
      for (final g in list) {
        _addGuard(g);
      }
    }
    if (_doc.actions case final list?) _actions.addAll(list);

    _addAction(_doc.initialAction);
    _addAction(_doc.entry);
    _addAction(_doc.doActivity);
    _addAction(_doc.exit);
    _events.addAll(_doc.defer);
    _collectHandlers(_doc.on, _doc.after, _doc.completion);

    final rootKids = _doc.isParallelRoot ? _doc.regions : _doc.states;
    _walkChildren(rootKids, CompletionCatalog.rootId);

    return CompletionCatalog(
      statesById: Map.unmodifiable(_states),
      parentById: Map.unmodifiable(_parents),
      directChildrenByOwner: Map.unmodifiable(_children),
      entryPointsByState: Map.unmodifiable(_entryPoints),
      exitPointsByState: Map.unmodifiable(_exitPoints),
      events: [..._events]..sort(),
      guards: [..._guards]..sort(),
      actions: [..._actions]..sort(),
    );
  }

  void _walkChildren(Map<String, StateNode> children, String ownerId) {
    _children[ownerId] = [...children.keys];
    for (final MapEntry(:key, :value) in children.entries) {
      _states.putIfAbsent(key, () => value);
      _parents.putIfAbsent(key, () => ownerId);
      if (value.entryPoints.isNotEmpty) {
        _entryPoints[key] = [...value.entryPoints.keys]..sort();
      }
      if (value.exitPoints.isNotEmpty) {
        _exitPoints[key] = [...value.exitPoints.keys]..sort();
      }
      _collectNodeSymbols(value);
      _walkChildren(value.childMap, key);
    }
  }

  void _collectNodeSymbols(StateNode node) {
    _addAction(node.initialAction);
    _addAction(node.entry);
    _addAction(node.doActivity);
    _addAction(node.exit);
    _addAction(node.shallowHistoryDefault?.action);
    _addAction(node.deepHistoryDefault?.action);
    _events.addAll(node.defer);
    _collectHandlers(node.on, node.after, node.completion);
    for (final spec in node.entryPoints.values) {
      for (final b in spec.branches) {
        _collectTransition(b);
      }
    }
    for (final spec in node.exitPoints.values) {
      for (final b in spec.branches) {
        _collectTransition(b);
      }
    }
    for (final b in node.branches) {
      _collectTransition(b);
    }
    if (node.elseBranch case final fallback?) _collectTransition(fallback);
    for (final t in node.targets) {
      _collectTransition(t);
    }
  }

  void _collectHandlers(
    Map<String, List<TransitionSpec>> on,
    List<AfterSpec> after,
    List<TransitionSpec> completion,
  ) {
    for (final MapEntry(:key, :value) in on.entries) {
      _events.add(key);
      for (final b in value) {
        _collectTransition(b);
      }
    }
    for (final a in after) {
      _collectTransition(a.transition);
    }
    for (final c in completion) {
      _collectTransition(c);
    }
  }

  void _collectTransition(TransitionSpec t) {
    _addGuard(t.guard);
    _addAction(t.action);
  }

  void _addGuard(String? raw) {
    if (raw == null || raw.trim().isEmpty) return;
    final clean = SourceSpanIndex.normalizeGuardName(raw);
    if (clean.isNotEmpty) _guards.add(clean);
  }

  void _addAction(String? raw) {
    if (raw == null || raw.trim().isEmpty) return;
    _actions.add(raw.trim());
  }
}

final class _CursorContext {
  final String enclosingStateId;
  final List<String> ancestorChain;
  final String? enclosingSection;
  final bool inBlockTransitionMap;
  final Map<String, String> blockSiblings;

  const _CursorContext({
    required this.enclosingStateId,
    required this.ancestorChain,
    required this.enclosingSection,
    required this.inBlockTransitionMap,
    required this.blockSiblings,
  });
}

/// Fast, context-aware auto-complete engine for `.hsm.yaml` documents backed by
/// [CompletionCatalog] from the last valid [HsmDocument].
final class CompletionEngine {
  /// Creates a [CompletionEngine].
  const CompletionEngine();

  static const _typeEnums = [
    'parallel',
    'choice',
    'junction',
    'fork',
    'join',
    'final',
    'terminate',
    'composite',
  ];

  static const _kindEnums = ['external', 'local'];
  static const _historyEnums = ['shallow', 'deep', 'none'];
  static const _directionEnums = ['lr', 'tb'];

  static const _transitionKeys = [
    ('to', 'to: ', 'target state'),
    ('entry', 'entry: ', 'entry port'),
    ('exit', 'exit: ', 'exit port'),
    ('guard', 'guard: ', 'predicate'),
    ('action', 'action: ', 'effect'),
    ('kind', 'kind: ', 'local|external'),
    ('history', 'history: ', 'shallow|deep'),
  ];

  static const _sectionKeys = {
    'states',
    'regions',
    'on',
    'after',
    'completion',
    'entryPoints',
    'exitPoints',
    'branches',
    'targets',
    'else',
    'defer',
    'shallowHistoryDefault',
    'deepHistoryDefault',
  };

  static const _transitionSections = {
    'on',
    'after',
    'completion',
    'entryPoints',
    'exitPoints',
    'branches',
    'targets',
    'else',
    'shallowHistoryDefault',
    'deepHistoryDefault',
  };

  /// Computes scoped auto-complete suggestions for [text] at [caretOffset].
  CompletionResult complete({
    required String text,
    required int caretOffset,
    required CompletionCatalog catalog,
  }) {
    final safeOffset = caretOffset.clamp(0, text.length);
    final lineStart = safeOffset == 0
        ? 0
        : text.lastIndexOf('\n', safeOffset - 1) + 1;
    final nextNl = text.indexOf('\n', safeOffset);
    final lineEnd = nextNl < 0 ? text.length : nextNl;

    final linePrefix = text.substring(lineStart, safeOffset);
    final fullLine = text.substring(lineStart, lineEnd);
    if (_isInComment(linePrefix)) return CompletionResult.empty;

    final ctx = _resolveEnclosingContext(
      text: text,
      lineStart: lineStart,
      currentIndent: _leadingSpaces(linePrefix),
      catalog: catalog,
    );

    // 1. Inside inline flow map `{ ... }`.
    final openBrace = _lastUnclosedChar(linePrefix, 0x7B, 0x7D);
    if (openBrace >= 0) {
      return _completeInsideFlowMap(
        linePrefix: linePrefix,
        fullLine: fullLine,
        openBrace: openBrace,
        caretOffset: safeOffset,
        ctx: ctx,
        catalog: catalog,
      );
    }

    // 2. Inside inline flow list `defer: [ ... ]`.
    final openBracket = _lastUnclosedChar(linePrefix, 0x5B, 0x5D);
    if (openBracket >= 0) {
      return _completeInsideFlowList(
        linePrefix: linePrefix,
        openBracket: openBracket,
        caretOffset: safeOffset,
        catalog: catalog,
      );
    }

    // 3. Block-level key/value or list item.
    return _completeBlockLine(
      linePrefix: linePrefix,
      caretOffset: safeOffset,
      ctx: ctx,
      catalog: catalog,
    );
  }

  CompletionResult _completeInsideFlowMap({
    required String linePrefix,
    required String fullLine,
    required int openBrace,
    required int caretOffset,
    required _CursorContext ctx,
    required CompletionCatalog catalog,
  }) {
    final flowSiblings = _parseFlowSiblings(fullLine, openBrace);
    final lastSep = _lastFlowSeparator(linePrefix, openBrace);
    final segment = linePrefix.substring(lastSep + 1);
    final colonIdx = segment.indexOf(':');

    if (colonIdx < 0) {
      final trimmed = segment.trimLeft();
      final prefix = trimmed;
      final candidates = <CompletionItem>[
        for (var i = 0; i < _transitionKeys.length; i++)
          if (!flowSiblings.containsKey(_transitionKeys[i].$1))
            CompletionItem(
              label: _transitionKeys[i].$1,
              insertText: _transitionKeys[i].$2,
              badge: _transitionKeys[i].$3,
              kind: .propertyKey,
              priority: i,
            ),
      ];
      return _filterAndBuild(
        candidates: candidates,
        prefix: prefix,
        caretOffset: caretOffset,
      );
    }

    final propKey = segment.substring(0, colonIdx).trim();
    final rawVal = segment.substring(colonIdx + 1);
    final (prefix, replaceOffset) = _extractValueToken(
      rawVal,
      caretOffset: caretOffset,
      stripNegation: propKey == 'guard' || propKey == 'when',
    );
    final candidates = _candidatesForProperty(
      propKey: propKey,
      isTransitionContext: true,
      siblings: flowSiblings,
      ctx: ctx,
      catalog: catalog,
    );
    return _filterAndBuild(
      candidates: candidates,
      prefix: prefix,
      caretOffset: caretOffset,
      overrideReplaceStart: replaceOffset,
    );
  }

  CompletionResult _completeInsideFlowList({
    required String linePrefix,
    required int openBracket,
    required int caretOffset,
    required CompletionCatalog catalog,
  }) {
    final beforeBracket = linePrefix.substring(0, openBracket).trim();
    if (!beforeBracket.endsWith('defer:')) return CompletionResult.empty;

    final inner = linePrefix.substring(openBracket + 1);
    final comma = inner.lastIndexOf(',');
    final rawToken = comma < 0 ? inner : inner.substring(comma + 1);
    final prefix = rawToken.trimLeft();
    final used = <String>{
      for (final part in inner.split(','))
        if (part.trim().isNotEmpty && part.trim() != prefix) part.trim(),
    };
    final candidates = [
      for (final ev in catalog.events)
        if (!used.contains(ev))
          CompletionItem(
            label: ev,
            insertText: ev,
            badge: 'event',
            kind: .event,
          ),
    ];
    return _filterAndBuild(
      candidates: candidates,
      prefix: prefix,
      caretOffset: caretOffset,
    );
  }

  CompletionResult _completeBlockLine({
    required String linePrefix,
    required int caretOffset,
    required _CursorContext ctx,
    required CompletionCatalog catalog,
  }) {
    final trimmed = linePrefix.trimLeft();
    final isListItem = trimmed.startsWith('- ') || trimmed == '-';
    final body = isListItem
        ? (trimmed.length > 2 ? trimmed.substring(2).trimLeft() : '')
        : trimmed;
    final colonIdx = body.indexOf(':');

    if (colonIdx < 0) {
      if (!isListItem) return CompletionResult.empty;
      return _completeBlockListItem(
        prefix: body,
        caretOffset: caretOffset,
        ctx: ctx,
        catalog: catalog,
      );
    }

    final propKey = body.substring(0, colonIdx).trim();
    final rawVal = body.substring(colonIdx + 1);
    if (rawVal.trimLeft().startsWith('{') ||
        rawVal.trimLeft().startsWith('[')) {
      return CompletionResult.empty;
    }

    final (prefix, replaceOffset) = _extractValueToken(
      rawVal,
      caretOffset: caretOffset,
      stripNegation: propKey == 'guard' || propKey == 'when',
    );
    final candidates = _candidatesForBlockKey(
      propKey: propKey,
      ctx: ctx,
      catalog: catalog,
    );
    return _filterAndBuild(
      candidates: candidates,
      prefix: prefix,
      caretOffset: caretOffset,
      overrideReplaceStart: replaceOffset,
    );
  }

  CompletionResult _completeBlockListItem({
    required String prefix,
    required int caretOffset,
    required _CursorContext ctx,
    required CompletionCatalog catalog,
  }) {
    final section = ctx.enclosingSection;
    if (section == 'defer') {
      return _filterAndBuild(
        candidates: [
          for (final ev in catalog.events)
            CompletionItem(
              label: ev,
              insertText: ev,
              badge: 'event',
              kind: .event,
            ),
        ],
        prefix: prefix,
        caretOffset: caretOffset,
      );
    }
    if (section == 'targets' ||
        section == 'entryPoints' ||
        section == 'exitPoints' ||
        section == 'completion') {
      return _filterAndBuild(
        candidates: _stateCandidates(ctx, catalog),
        prefix: prefix,
        caretOffset: caretOffset,
      );
    }
    return CompletionResult.empty;
  }

  List<CompletionItem> _candidatesForBlockKey({
    required String propKey,
    required _CursorContext ctx,
    required CompletionCatalog catalog,
  }) {
    if (propKey == 'initial' ||
        propKey == 'shallowHistoryDefault' ||
        propKey == 'deepHistoryDefault') {
      return _directChildCandidates(ctx.enclosingStateId, catalog);
    }
    final knownProp = _candidatesForProperty(
      propKey: propKey,
      isTransitionContext: ctx.inBlockTransitionMap,
      siblings: ctx.blockSiblings,
      ctx: ctx,
      catalog: catalog,
    );
    if (knownProp.isNotEmpty) return knownProp;

    // Shorthand transition target `eventName: <state>` directly inside `on:`,
    // `after:`, `completion:`, `else:`, `entryPoints:`, or `exitPoints:`.
    final sec = ctx.enclosingSection;
    if (sec == 'on' ||
        sec == 'after' ||
        sec == 'exitPoints' ||
        propKey == 'else' ||
        propKey == 'completion') {
      return _stateCandidates(ctx, catalog);
    }
    if (sec == 'entryPoints') {
      return [
        const CompletionItem(
          label: 'default',
          insertText: 'default',
          badge: 'enum',
          kind: .enumLiteral,
          priority: 1,
        ),
        ..._stateCandidates(ctx, catalog),
      ];
    }
    return const [];
  }

  List<CompletionItem> _candidatesForProperty({
    required String propKey,
    required bool isTransitionContext,
    required Map<String, String> siblings,
    required _CursorContext ctx,
    required CompletionCatalog catalog,
  }) => switch (propKey) {
    'to' => _stateCandidates(ctx, catalog),
    'entry' =>
      isTransitionContext
          ? _entryPortCandidates(siblings['to'], catalog)
          : _actionCandidates(catalog),
    'exit' =>
      isTransitionContext
          ? _exitPortCandidates(ctx, catalog)
          : _actionCandidates(catalog),
    'guard' || 'when' => _guardCandidates(catalog),
    'action' || 'do' || 'initialAction' => _actionCandidates(catalog),
    'defer' => [
      for (final ev in catalog.events)
        CompletionItem(label: ev, insertText: ev, badge: 'event', kind: .event),
    ],
    'type' => _enumCandidates(_typeEnums),
    'kind' => _enumCandidates(_kindEnums),
    'history' => _enumCandidates(_historyEnums),
    'direction' => _enumCandidates(_directionEnums),
    _ => const [],
  };

  List<CompletionItem> _stateCandidates(
    _CursorContext ctx,
    CompletionCatalog catalog,
  ) {
    final parentId =
        catalog.parentById[ctx.enclosingStateId] ?? ctx.enclosingStateId;
    final siblings = {...?catalog.directChildrenByOwner[parentId]};
    final items = <CompletionItem>[];
    for (final stateId in catalog.statesById.keys) {
      items.add(
        CompletionItem(
          label: stateId,
          insertText: stateId,
          badge: catalog.badgeForState(stateId),
          kind: .state,
          priority: siblings.contains(stateId) ? 0 : 5,
        ),
      );
    }
    return items;
  }

  List<CompletionItem> _directChildCandidates(
    String ownerStateId,
    CompletionCatalog catalog,
  ) {
    final kids = catalog.directChildrenByOwner[ownerStateId] ?? const [];
    return [
      for (var i = 0; i < kids.length; i++)
        CompletionItem(
          label: kids[i],
          insertText: kids[i],
          badge: catalog.badgeForState(kids[i]),
          kind: .state,
          priority: i,
        ),
    ];
  }

  List<CompletionItem> _entryPortCandidates(
    String? targetStateId,
    CompletionCatalog catalog,
  ) {
    if (targetStateId != null &&
        catalog.statesById.containsKey(targetStateId)) {
      final ports = catalog.entryPointsByState[targetStateId] ?? const [];
      return [
        for (final port in ports)
          CompletionItem(
            label: port,
            insertText: port,
            badge: 'entry',
            kind: .port,
            priority: 0,
          ),
      ];
    }
    final items = <CompletionItem>[];
    for (final MapEntry(key: owner, value: ports)
        in catalog.entryPointsByState.entries) {
      for (final port in ports) {
        items.add(
          CompletionItem(
            label: port,
            insertText: port,
            badge: 'entry · $owner',
            kind: .port,
            priority: 1,
          ),
        );
      }
    }
    return items;
  }

  List<CompletionItem> _exitPortCandidates(
    _CursorContext ctx,
    CompletionCatalog catalog,
  ) {
    final allowSameOwner = ctx.enclosingSection == 'entryPoints';
    final ancestors = catalog.ancestorsOf(
      ctx.enclosingStateId,
      includeSelf: allowSameOwner,
    );
    final seen = <String>{};
    final items = <CompletionItem>[];
    for (var depth = 0; depth < ancestors.length; depth++) {
      final owner = ancestors[depth];
      final ports = catalog.exitPointsByState[owner] ?? const [];
      for (final port in ports) {
        if (!seen.add(port)) continue;
        items.add(
          CompletionItem(
            label: port,
            insertText: port,
            badge: 'exit · $owner',
            kind: .port,
            priority: depth,
          ),
        );
      }
    }
    return items;
  }

  List<CompletionItem> _guardCandidates(CompletionCatalog catalog) => [
    for (final g in catalog.guards)
      CompletionItem(label: g, insertText: g, badge: 'guard', kind: .guard),
  ];

  List<CompletionItem> _actionCandidates(CompletionCatalog catalog) => [
    for (final a in catalog.actions)
      CompletionItem(label: a, insertText: a, badge: 'action', kind: .action),
  ];

  List<CompletionItem> _enumCandidates(List<String> values) => [
    for (var i = 0; i < values.length; i++)
      CompletionItem(
        label: values[i],
        insertText: values[i],
        badge: 'enum',
        kind: .enumLiteral,
        priority: i,
      ),
  ];

  CompletionResult _filterAndBuild({
    required List<CompletionItem> candidates,
    required String prefix,
    required int caretOffset,
    int? overrideReplaceStart,
  }) {
    if (candidates.isEmpty) return CompletionResult.empty;
    final query = prefix.toLowerCase();
    final prefixMatches = <CompletionItem>[];
    final subMatches = <CompletionItem>[];

    for (final item in candidates) {
      final lower = item.label.toLowerCase();
      if (query.isEmpty || lower.startsWith(query)) {
        prefixMatches.add(item);
      } else if (lower.contains(query)) {
        subMatches.add(item);
      }
    }

    int compare(CompletionItem a, CompletionItem b) {
      final p = a.priority.compareTo(b.priority);
      return p != 0 ? p : a.label.compareTo(b.label);
    }

    prefixMatches.sort(compare);
    subMatches.sort(compare);
    final combined = [...prefixMatches, ...subMatches];
    if (combined.isEmpty) return CompletionResult.empty;

    return CompletionResult(
      replaceStart: overrideReplaceStart ?? (caretOffset - prefix.length),
      replaceEnd: caretOffset,
      prefix: prefix,
      items: combined,
    );
  }

  _CursorContext _resolveEnclosingContext({
    required String text,
    required int lineStart,
    required int currentIndent,
    required CompletionCatalog catalog,
  }) {
    final priorLines = lineStart == 0
        ? const <String>[]
        : text.substring(0, lineStart - 1).split('\n');
    final chain = _collectEnclosingKeys(priorLines, currentIndent);
    final (stateId, stateAncestors, section) = _extractScopeFromChain(chain);
    final inBlockTransition =
        section != null && _transitionSections.contains(section);
    final blockSiblings = inBlockTransition
        ? _collectBlockSiblings(priorLines, currentIndent)
        : const <String, String>{};

    return _CursorContext(
      enclosingStateId: stateId,
      ancestorChain: stateAncestors,
      enclosingSection: section,
      inBlockTransitionMap: inBlockTransition,
      blockSiblings: blockSiblings,
    );
  }

  List<(int indent, String key)> _collectEnclosingKeys(
    List<String> priorLines,
    int currentIndent,
  ) {
    final reversed = <(int indent, String key)>[];
    var minIndent = currentIndent;
    for (var i = priorLines.length - 1; i >= 0; i--) {
      final line = priorLines[i];
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      final indent = _leadingSpaces(line);
      if (indent >= minIndent) continue;
      final key = _extractBlockKey(trimmed);
      if (key == null) continue;
      reversed.add((indent, key));
      minIndent = indent;
      if (indent == 0) break;
    }
    return [for (var i = reversed.length - 1; i >= 0; i--) reversed[i]];
  }

  (String stateId, List<String> ancestors, String? section)
  _extractScopeFromChain(List<(int indent, String key)> chain) {
    var stateId = CompletionCatalog.rootId;
    final states = <String>[];
    String? section;
    for (var i = 0; i < chain.length; i++) {
      final key = chain[i].$2;
      final prevKey = i > 0 ? chain[i - 1].$2 : null;
      if (prevKey == 'states' || prevKey == 'regions') {
        stateId = key;
        states.add(key);
        section = null;
      } else if (_sectionKeys.contains(key)) {
        section = key;
      }
    }
    return (
      stateId,
      [for (var i = states.length - 1; i >= 0; i--) states[i]],
      section,
    );
  }

  Map<String, String> _collectBlockSiblings(
    List<String> priorLines,
    int currentIndent,
  ) {
    final result = <String, String>{};
    for (var i = priorLines.length - 1; i >= 0; i--) {
      final line = priorLines[i];
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      final indent = _leadingSpaces(line);
      if (indent < currentIndent) {
        if (indent == currentIndent - 2 && trimmed.startsWith('- ')) {
          _recordBlockKeyValue(trimmed, result);
        }
        break;
      }
      if (indent == currentIndent) {
        _recordBlockKeyValue(trimmed, result);
        if (trimmed.startsWith('- ')) break;
      }
    }
    return result;
  }

  void _recordBlockKeyValue(String trimmed, Map<String, String> out) {
    final cleaned = trimmed.startsWith('- ')
        ? trimmed.substring(2).trimLeft()
        : trimmed;
    final colon = cleaned.indexOf(':');
    if (colon <= 0) return;
    final k = cleaned.substring(0, colon).trim();
    final v = cleaned.substring(colon + 1).trim();
    if (v.isNotEmpty) out.putIfAbsent(k, () => v);
  }

  Map<String, String> _parseFlowSiblings(String line, int openBrace) {
    final closeBrace = line.indexOf('}', openBrace + 1);
    final inner = closeBrace < 0
        ? line.substring(openBrace + 1)
        : line.substring(openBrace + 1, closeBrace);
    final map = <String, String>{};
    for (final part in inner.split(',')) {
      final colon = part.indexOf(':');
      if (colon <= 0) continue;
      final k = part.substring(0, colon).trim();
      final v = part.substring(colon + 1).trim();
      if (k.isNotEmpty) map[k] = v;
    }
    return map;
  }

  (String prefix, int replaceStart) _extractValueToken(
    String rawVal, {
    required int caretOffset,
    required bool stripNegation,
  }) {
    var trimmed = rawVal.trimLeft();
    if (trimmed.startsWith("'") || trimmed.startsWith('"')) {
      trimmed = trimmed.substring(1);
    }
    if (stripNegation && trimmed.startsWith('!')) {
      trimmed = trimmed.substring(1).trimLeft();
    }
    return (trimmed, caretOffset - trimmed.length);
  }

  String? _extractBlockKey(String trimmed) {
    final body = trimmed.startsWith('- ')
        ? trimmed.substring(2).trimLeft()
        : trimmed;
    final colon = body.indexOf(':');
    if (colon <= 0) return null;
    return body.substring(0, colon).trim();
  }

  int _lastUnclosedChar(String text, int openCode, int closeCode) {
    final stack = <int>[];
    var quote = 0;
    for (var i = 0; i < text.length; i++) {
      final ch = text.codeUnitAt(i);
      if (quote != 0) {
        if (ch == quote) quote = 0;
        continue;
      }
      if (ch == 0x27 || ch == 0x22) {
        quote = ch;
      } else if (ch == openCode) {
        stack.add(i);
      } else if (ch == closeCode && stack.isNotEmpty) {
        stack.removeLast();
      }
    }
    return stack.isEmpty ? -1 : stack.last;
  }

  int _lastFlowSeparator(String text, int openBrace) {
    var last = openBrace;
    var quote = 0;
    for (var i = openBrace + 1; i < text.length; i++) {
      final ch = text.codeUnitAt(i);
      if (quote != 0) {
        if (ch == quote) quote = 0;
        continue;
      }
      if (ch == 0x27 || ch == 0x22) {
        quote = ch;
      } else if (ch == 0x2C) {
        last = i;
      }
    }
    return last;
  }

  bool _isInComment(String linePrefix) {
    var quote = 0;
    for (var i = 0; i < linePrefix.length; i++) {
      final ch = linePrefix.codeUnitAt(i);
      if (quote != 0) {
        if (ch == quote) quote = 0;
        continue;
      }
      if (ch == 0x27 || ch == 0x22) {
        quote = ch;
      } else if (ch == 0x23 &&
          (i == 0 || linePrefix.codeUnitAt(i - 1) == 0x20)) {
        return true;
      }
    }
    return false;
  }

  int _leadingSpaces(String text) {
    var count = 0;
    while (count < text.length && text.codeUnitAt(count) == 0x20) {
      count++;
    }
    return count;
  }
}
