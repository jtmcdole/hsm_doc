import 'package:source_span/source_span.dart';
import 'package:yaml/yaml.dart';

/// Semantic namespace of a symbol token indexed from a `.hsm.yaml` document.
enum SymbolNamespace {
  /// Event name in `events:`, `on:`, or `defer:`.
  event,

  /// Guard predicate name in `guards:` or `guard:`.
  guard,

  /// Action or activity name in `actions:`, `action:`, `entry:`, `do:`,
  /// `exit:`, or `initialAction:`.
  action,

  /// Referenced target state ID (`to:`, `initial:`, `owner:`, etc.).
  target,

  /// Referenced or declared `EntryPoint` port name.
  entryPort,

  /// Referenced or declared `ExitPoint` port name.
  exitPort,

  /// Declared state, pseudostate, or region identifier.
  state,

  /// Relative timer duration token in `after:`.
  duration,
}

/// Line and character offset bounds for a canonical YAML node or token.
final class SourceSpanRange {
  /// Zero-based line index of the key/header token for this declaration.
  final int keyLine;

  /// Zero-based starting line index of this span (inclusive).
  final int startLine;

  /// Zero-based ending line index of this span (inclusive).
  final int endLine;

  /// Zero-based starting UTF-16 character offset in the YAML source.
  final int startOffset;

  /// Zero-based exclusive ending UTF-16 character offset in the YAML source.
  final int endOffset;

  /// Zero-based starting column on [startLine].
  final int column;

  /// Creates a [SourceSpanRange].
  const SourceSpanRange({
    required this.keyLine,
    required this.startLine,
    required this.endLine,
    required this.startOffset,
    required this.endOffset,
    required this.column,
  });

  /// Creates a [SourceSpanRange] from a `package:source_span` [SourceSpan].
  factory SourceSpanRange.fromSpan(SourceSpan span, {int? keyLine}) =>
      SourceSpanRange(
        keyLine: keyLine ?? span.start.line,
        startLine: span.start.line,
        endLine: _effectiveEndLine(span),
        startOffset: span.start.offset,
        endOffset: span.end.offset,
        column: span.start.column,
      );

  /// Alias for [keyLine] when inspecting state/region headers.
  int get headerLine => keyLine;

  /// Inclusive `(startLine, endLine)` tuple covering the full block.
  (int, int) get blockLines => (startLine, endLine);

  /// Character span length in UTF-16 code units.
  int get length => endOffset - startOffset;

  /// Whether [offset] falls within `[startOffset, endOffset]`.
  bool containsOffset(int offset) =>
      offset >= startOffset && offset <= endOffset;

  /// Whether zero-based [line] falls within `[startLine, endLine]`.
  bool containsLine(int line) => line >= startLine && line <= endLine;

  static int _effectiveEndLine(SourceSpan span) {
    final endLine = span.end.line;
    if (endLine > span.start.line && span.end.column == 0) {
      return endLine - 1;
    }
    return endLine;
  }
}

/// A single symbol token occurrence located in `.hsm.yaml` source text.
final class SymbolOccurrence {
  /// Semantic namespace of this symbol.
  final SymbolNamespace namespace;

  /// Normalized identifier (e.g. leading `!` stripped from guard expressions).
  final String name;

  /// Raw token text as written in YAML.
  final String rawText;

  /// Exact source span of this token.
  final SourceSpanRange span;

  /// Owning canonical `sourceKey` for this symbol occurrence.
  final String sourceKey;

  /// Whether this occurrence comes from a root manifest (`events:`, `guards:`,
  /// `actions:`) or a state declaration.
  final bool isDeclaration;

  /// Whether this event occurrence appears in a `defer:` list.
  final bool isDefer;

  /// Whether this event occurrence appears as an `on:` handler key.
  final bool isHandler;

  /// Creates a [SymbolOccurrence].
  const SymbolOccurrence({
    required this.namespace,
    required this.name,
    required this.rawText,
    required this.span,
    required this.sourceKey,
    this.isDeclaration = false,
    this.isDefer = false,
    this.isHandler = false,
  });
}

/// Bidirectional 1:1 index mapping canonical diagram `sourceKey` IDs and
/// symbol tokens to exact YAML line and character offset spans.
final class SourceSpanIndex {
  /// Canonical `sourceKey` -> [SourceSpanRange] mapping.
  final Map<String, SourceSpanRange> entries;

  /// State ID -> slash-separated qualified path (e.g. `pipeline/buildRegion/compileFast`).
  final Map<String, String> qualifiedPathByStateId;

  /// All indexed symbol token occurrences in source order.
  final List<SymbolOccurrence> symbols;

  /// Creates a [SourceSpanIndex].
  const SourceSpanIndex({
    required this.entries,
    required this.qualifiedPathByStateId,
    required this.symbols,
  });

  /// An empty index used when YAML cannot be parsed as a mapping.
  static const empty = SourceSpanIndex(
    entries: {},
    qualifiedPathByStateId: {},
    symbols: [],
  );

  /// Parses [yamlText] via `package:yaml`'s [loadYamlNode] and indexes every
  /// state, lifecycle row, handler, branch, border port, history hook, and
  /// symbol token with its exact line/offset span.
  ///
  /// Returns [SourceSpanIndex.empty] if [yamlText] is syntactically invalid or
  /// does not contain a root YAML mapping.
  factory SourceSpanIndex.parse(String yamlText, {Uri? sourceUrl}) {
    if (yamlText.trim().isEmpty) return empty;
    try {
      final root = loadYamlNode(yamlText, sourceUrl: sourceUrl);
      if (root is! YamlMap) return empty;
      return _YamlSpanIndexer(root).build();
    } on YamlException {
      return empty;
    }
  }

  /// Looks up the exact [SourceSpanRange] for [sourceKey], falling back
  /// gracefully to its owning parent key (such as stripping `#<idx>` or
  /// resolving `#shallowHistory` to `#shallowHistoryDefault` or `state:<path>`).
  SourceSpanRange? lookup(String sourceKey) {
    final direct = entries[sourceKey];
    if (direct != null) return direct;

    if (sourceKey.endsWith('#shallowHistory')) {
      final defKey = '${sourceKey}Default';
      if (entries[defKey] case final span?) return span;
    }
    if (sourceKey.endsWith('#deepHistory')) {
      final defKey = '${sourceKey}Default';
      if (entries[defKey] case final span?) return span;
    }

    final lastHash = sourceKey.lastIndexOf('#');
    if (lastHash > 0) {
      final parent = sourceKey.substring(0, lastHash);
      if (entries[parent] case final span?) return span;
      final firstHash = sourceKey.indexOf('#');
      if (firstHash > 0) {
        final stateKey = sourceKey.substring(0, firstHash);
        if (entries[stateKey] case final span?) return span;
      }
    }
    return null;
  }

  /// Returns the canonical `state:<qualifiedPath>` key for [stateId], if known.
  String? stateSourceKey(String stateId) {
    final path = qualifiedPathByStateId[stateId];
    return path == null ? null : 'state:$path';
  }

  /// Finds the most specific canonical `sourceKey` covering character [offset]
  /// (and optional zero-based [line]), suitable for editor-caret tracking.
  String? sourceKeyAtOffset(int offset, {int? line}) {
    String? bestKey;
    var bestRank = 1 << 30;
    var bestLen = 1 << 30;

    for (final MapEntry(:key, :value) in entries.entries) {
      if (!value.containsOffset(offset)) continue;
      final rank = _specificityRank(key);
      final len = value.length;
      if (rank < bestRank || (rank == bestRank && len < bestLen)) {
        bestRank = rank;
        bestLen = len;
        bestKey = key;
      }
    }
    if (bestKey != null) return bestKey;
    if (line != null) return sourceKeyAtLine(line);
    return null;
  }

  /// Finds the most specific canonical `sourceKey` covering zero-based [line].
  String? sourceKeyAtLine(int line) {
    String? bestKey;
    var bestRank = 1 << 30;
    var bestLines = 1 << 30;

    for (final MapEntry(:key, :value) in entries.entries) {
      if (!value.containsLine(line)) continue;
      final isExactKeyLine = value.keyLine == line;
      final rank = _specificityRank(key) + (isExactKeyLine ? 0 : 10);
      final spanLines = value.endLine - value.startLine;
      if (rank < bestRank || (rank == bestRank && spanLines < bestLines)) {
        bestRank = rank;
        bestLines = spanLines;
        bestKey = key;
      }
    }
    return bestKey;
  }

  /// Whether [sourceKey] represents a state/region header or lifecycle row
  /// (which highlights ONLY the state's rim without dimming wires).
  static bool isStateOrLifecycleKey(String sourceKey) {
    final hash = sourceKey.indexOf('#');
    if (hash < 0) return true;
    final fragment = sourceKey.substring(hash + 1);
    return fragment == 'entry' ||
        fragment == 'do' ||
        fragment == 'exit' ||
        fragment == 'defer' ||
        fragment == 'initial';
  }

  /// Returns the owning `state:<qualifiedPath>` key for any [sourceKey].
  static String owningStateKey(String sourceKey) {
    final hash = sourceKey.indexOf('#');
    return hash < 0 ? sourceKey : sourceKey.substring(0, hash);
  }

  /// Strips leading `!` negation and whitespace from a guard token so
  /// `!pinned` normalizes to `pinned`.
  static String normalizeGuardName(String raw) {
    var trimmed = raw.trim();
    while (trimmed.startsWith('!')) {
      trimmed = trimmed.substring(1).trim();
    }
    return trimmed;
  }

  static int _specificityRank(String key) {
    final firstHash = key.indexOf('#');
    if (firstHash < 0) return 4;
    final secondHash = key.indexOf('#', firstHash + 1);
    if (secondHash >= 0) return 0;
    final fragment = key.substring(firstHash + 1);
    if (fragment.startsWith('branch:') || fragment == 'else') return 1;
    if (fragment.startsWith('on:') ||
        fragment.startsWith('after:') ||
        fragment.startsWith('completion') ||
        fragment.startsWith('entryPoint:') ||
        fragment.startsWith('exitPoint:') ||
        fragment.startsWith('shallowHistory') ||
        fragment.startsWith('deepHistory')) {
      return 2;
    }
    return 3;
  }
}

/// Canonical `sourceKey` formatting helpers shared by [SourceSpanIndex] and
/// the diagram layout pipeline.
final class SourceKeys {
  const SourceKeys._();

  /// Root pseudo-container path used for root-level lifecycle/initial keys.
  static const rootPath = '__root__';

  /// State, pseudostate, or region block key.
  static String state(String qualifiedPath) => 'state:$qualifiedPath';

  /// Lifecycle or initial key (`entry`, `do`, `exit`, `defer`, `initial`).
  static String lifecycle(String qualifiedPath, String field) =>
      'state:$qualifiedPath#$field';

  /// Event handler key, optionally indexed for multi-branch lists.
  static String onEvent(
    String qualifiedPath,
    String event, {
    int? branchIndex,
  }) => branchIndex == null
      ? 'state:$qualifiedPath#on:$event'
      : 'state:$qualifiedPath#on:$event#$branchIndex';

  /// Relative timer key, optionally indexed when multiple entries share a
  /// duration.
  static String after(
    String qualifiedPath,
    String duration, {
    int? branchIndex,
  }) => branchIndex == null
      ? 'state:$qualifiedPath#after:$duration'
      : 'state:$qualifiedPath#after:$duration#$branchIndex';

  /// Completion transition key, optionally indexed for multi-branch lists.
  static String completion(String qualifiedPath, {int? branchIndex}) =>
      branchIndex == null
      ? 'state:$qualifiedPath#completion'
      : 'state:$qualifiedPath#completion#$branchIndex';

  /// Pseudostate branch row (`choice`, `junction`, `fork`, `join`).
  static String branch(String qualifiedPath, int index) =>
      'state:$qualifiedPath#branch:$index';

  /// Pseudostate fallback `[else]` row (`choice`, `junction`, `join`).
  static String elseBranch(String qualifiedPath) => 'state:$qualifiedPath#else';

  /// `EntryPoint` port key, optionally indexed per branch.
  static String entryPoint(
    String qualifiedPath,
    String portName, {
    int? branchIndex,
  }) => branchIndex == null
      ? 'state:$qualifiedPath#entryPoint:$portName'
      : 'state:$qualifiedPath#entryPoint:$portName#$branchIndex';

  /// `ExitPoint` port key, optionally indexed per branch.
  static String exitPoint(
    String qualifiedPath,
    String portName, {
    int? branchIndex,
  }) => branchIndex == null
      ? 'state:$qualifiedPath#exitPoint:$portName'
      : 'state:$qualifiedPath#exitPoint:$portName#$branchIndex';

  /// Shallow history socket key.
  static String shallowHistory(String qualifiedPath) =>
      'state:$qualifiedPath#shallowHistory';

  /// Shallow history default transition key.
  static String shallowHistoryDefault(String qualifiedPath) =>
      'state:$qualifiedPath#shallowHistoryDefault';

  /// Deep history socket key.
  static String deepHistory(String qualifiedPath) =>
      'state:$qualifiedPath#deepHistory';

  /// Deep history default transition key.
  static String deepHistoryDefault(String qualifiedPath) =>
      'state:$qualifiedPath#deepHistoryDefault';
}

final class _YamlSpanIndexer {
  final YamlMap _root;
  final Map<String, SourceSpanRange> _entries = {};
  final Map<String, String> _qualifiedPathByStateId = {};
  final List<SymbolOccurrence> _symbols = [];

  _YamlSpanIndexer(this._root);

  SourceSpanIndex build() {
    _indexManifestList('events', .event);
    _indexManifestList('guards', .guard);
    _indexManifestList('actions', .action);
    _indexContainerBody(_root, SourceKeys.rootPath, isRoot: true);
    return SourceSpanIndex(
      entries: Map.unmodifiable(_entries),
      qualifiedPathByStateId: Map.unmodifiable(_qualifiedPathByStateId),
      symbols: List.unmodifiable(_symbols),
    );
  }

  void _indexManifestList(String key, SymbolNamespace namespace) {
    final pair = _findEntry(_root, key);
    if (pair == null) return;
    final (_, valueNode) = pair;
    if (valueNode is! YamlList) return;
    for (final item in valueNode.nodes) {
      final raw = _scalarString(item);
      if (raw == null || raw.isEmpty) continue;
      _symbols.add(
        SymbolOccurrence(
          namespace: namespace,
          name: namespace == .guard
              ? SourceSpanIndex.normalizeGuardName(raw)
              : raw,
          rawText: raw,
          span: SourceSpanRange.fromSpan(item.span),
          sourceKey: 'manifest:$key',
          isDeclaration: true,
        ),
      );
    }
  }

  void _indexContainerBody(
    YamlMap map,
    String qualifiedPath, {
    bool isRoot = false,
  }) {
    _indexLifecycleFields(map, qualifiedPath);
    _indexHandlers(map, qualifiedPath);
    if (!isRoot) {
      _indexBorderPorts(map, qualifiedPath, 'entryPoints', isExit: false);
      _indexBorderPorts(map, qualifiedPath, 'exitPoints', isExit: true);
      _indexHistoryDefault(
        map,
        qualifiedPath,
        'shallowHistoryDefault',
        isDeep: false,
      );
      _indexHistoryDefault(
        map,
        qualifiedPath,
        'deepHistoryDefault',
        isDeep: true,
      );
      _indexPseudostateBranches(map, qualifiedPath);
    }
    _indexChildMap(map, 'states', isRoot ? null : qualifiedPath);
    _indexChildMap(map, 'regions', isRoot ? null : qualifiedPath);
  }

  void _indexChildMap(YamlMap map, String mapKey, String? parentPath) {
    final pair = _findEntry(map, mapKey);
    if (pair == null) return;
    final (_, valueNode) = pair;
    if (valueNode is! YamlMap) return;

    for (final MapEntry(key: kNode, value: vNode) in valueNode.nodes.entries) {
      if (kNode is! YamlNode) continue;
      final stateId = _scalarString(kNode);
      if (stateId == null || stateId.isEmpty) continue;
      final path = parentPath == null ? stateId : '$parentPath/$stateId';
      final stateKey = SourceKeys.state(path);
      _qualifiedPathByStateId.putIfAbsent(stateId, () => path);
      _entries[stateKey] = _combinedRange(kNode, vNode);
      _symbols.add(
        SymbolOccurrence(
          namespace: .state,
          name: stateId,
          rawText: stateId,
          span: SourceSpanRange.fromSpan(kNode.span),
          sourceKey: stateKey,
          isDeclaration: true,
        ),
      );
      if (vNode is YamlMap) {
        _indexContainerBody(vNode, path);
      }
    }
  }

  void _indexLifecycleFields(YamlMap map, String path) {
    _recordField(map, path, 'initial', symbolNamespace: .target);
    _recordField(map, path, 'initialAction', symbolNamespace: .action);
    _recordField(map, path, 'entry', symbolNamespace: .action);
    _recordField(map, path, 'do', symbolNamespace: .action);
    _recordField(map, path, 'exit', symbolNamespace: .action);

    final deferPair = _findEntry(map, 'defer');
    if (deferPair != null) {
      final (kNode, vNode) = deferPair;
      final key = SourceKeys.lifecycle(path, 'defer');
      _entries[key] = _combinedRange(kNode, vNode);
      if (vNode is YamlList) {
        for (final item in vNode.nodes) {
          final ev = _scalarString(item);
          if (ev == null || ev.isEmpty) continue;
          _symbols.add(
            SymbolOccurrence(
              namespace: .event,
              name: ev,
              rawText: ev,
              span: SourceSpanRange.fromSpan(item.span),
              sourceKey: key,
              isDefer: true,
            ),
          );
        }
      }
    }
  }

  void _recordField(
    YamlMap map,
    String path,
    String field, {
    required SymbolNamespace symbolNamespace,
  }) {
    final pair = _findEntry(map, field);
    if (pair == null) return;
    final (kNode, vNode) = pair;
    final sourceKey = field == 'initialAction'
        ? SourceKeys.lifecycle(path, 'initial')
        : SourceKeys.lifecycle(path, field);
    if (field != 'initialAction' || !_entries.containsKey(sourceKey)) {
      _entries[sourceKey] = _combinedRange(kNode, vNode);
    }
    final raw = _scalarString(vNode);
    if (raw != null && raw.isNotEmpty) {
      _symbols.add(
        SymbolOccurrence(
          namespace: symbolNamespace,
          name: raw,
          rawText: raw,
          span: SourceSpanRange.fromSpan(vNode.span),
          sourceKey: sourceKey,
        ),
      );
    }
  }

  void _indexHandlers(YamlMap map, String path) {
    _indexOnMap(map, path);
    _indexAfterNode(map, path);
    _indexCompletionNode(map, path);
  }

  void _indexOnMap(YamlMap map, String path) {
    final onPair = _findEntry(map, 'on');
    if (onPair == null) return;
    final (_, onNode) = onPair;
    if (onNode is! YamlMap) return;

    for (final MapEntry(key: kNode, value: vNode) in onNode.nodes.entries) {
      if (kNode is YamlNode) {
        _indexSingleOnEntry(path, kNode, vNode);
      }
    }
  }

  void _indexSingleOnEntry(String path, YamlNode kNode, YamlNode vNode) {
    final event = _scalarString(kNode);
    if (event == null || event.isEmpty) return;
    final baseKey = SourceKeys.onEvent(path, event);
    _entries[baseKey] = _combinedRange(kNode, vNode);
    _symbols.add(
      SymbolOccurrence(
        namespace: .event,
        name: event,
        rawText: event,
        span: SourceSpanRange.fromSpan(kNode.span),
        sourceKey: baseKey,
        isHandler: true,
      ),
    );
    _indexSingleOrBranchList(
      vNode,
      baseKey: baseKey,
      branchKeyFor: (i) => SourceKeys.onEvent(path, event, branchIndex: i),
    );
  }

  void _indexSingleOrBranchList(
    YamlNode vNode, {
    required String baseKey,
    required String Function(int index) branchKeyFor,
  }) {
    if (vNode is! YamlList) {
      _indexTransitionSymbols(vNode, baseKey);
      return;
    }
    final multi = vNode.nodes.length > 1;
    for (var i = 0; i < vNode.nodes.length; i++) {
      final item = vNode.nodes[i];
      final key = multi ? branchKeyFor(i) : baseKey;
      if (multi) _entries[key] = SourceSpanRange.fromSpan(item.span);
      _indexTransitionSymbols(item, key);
    }
  }

  void _indexAfterNode(YamlMap map, String path) {
    final afterPair = _findEntry(map, 'after');
    if (afterPair == null) return;
    final (_, afterNode) = afterPair;
    if (afterNode is YamlMap) {
      _indexAfterMap(afterNode, path);
    } else if (afterNode is YamlList) {
      _indexAfterList(afterNode, path);
    }
  }

  void _indexAfterMap(YamlMap afterMap, String path) {
    for (final MapEntry(key: kNode, value: vNode) in afterMap.nodes.entries) {
      if (kNode is! YamlNode) continue;
      final dur = _scalarString(kNode)?.trim();
      if (dur == null || dur.isEmpty) continue;
      final baseKey = SourceKeys.after(path, dur);
      _entries[baseKey] = _combinedRange(kNode, vNode);
      _symbols.add(
        SymbolOccurrence(
          namespace: .duration,
          name: dur,
          rawText: dur,
          span: SourceSpanRange.fromSpan(kNode.span),
          sourceKey: baseKey,
        ),
      );
      _indexSingleOrBranchList(
        vNode,
        baseKey: baseKey,
        branchKeyFor: (i) => SourceKeys.after(path, dur, branchIndex: i),
      );
    }
  }

  void _indexAfterList(YamlList afterList, String path) {
    final counts = _countAfterListDurations(afterList);
    final seen = <String, int>{};
    for (final item in afterList.nodes) {
      if (item is! YamlMap) continue;
      final durPair = _findEntry(item, 'duration');
      final dur = durPair == null ? null : _scalarString(durPair.$2)?.trim();
      if (dur == null || dur.isEmpty) continue;
      final idx = seen[dur] ?? 0;
      seen[dur] = idx + 1;
      final multi = (counts[dur] ?? 0) > 1;
      final key = SourceKeys.after(path, dur, branchIndex: multi ? idx : null);
      _entries[key] = SourceSpanRange.fromSpan(item.span);
      _symbols.add(
        SymbolOccurrence(
          namespace: .duration,
          name: dur,
          rawText: dur,
          span: SourceSpanRange.fromSpan(durPair!.$2.span),
          sourceKey: key,
        ),
      );
      _indexTransitionSymbols(item, key);
    }
  }

  Map<String, int> _countAfterListDurations(YamlList afterList) {
    final counts = <String, int>{};
    for (final item in afterList.nodes) {
      if (item is! YamlMap) continue;
      final durPair = _findEntry(item, 'duration');
      final dur = durPair == null ? null : _scalarString(durPair.$2)?.trim();
      if (dur != null && dur.isNotEmpty) {
        counts[dur] = (counts[dur] ?? 0) + 1;
      }
    }
    return counts;
  }

  void _indexCompletionNode(YamlMap map, String path) {
    final compPair = _findEntry(map, 'completion');
    if (compPair == null) return;
    final (kNode, vNode) = compPair;
    final baseKey = SourceKeys.completion(path);
    _entries[baseKey] = _combinedRange(kNode, vNode);
    _indexSingleOrBranchList(
      vNode,
      baseKey: baseKey,
      branchKeyFor: (i) => SourceKeys.completion(path, branchIndex: i),
    );
  }

  void _indexBorderPorts(
    YamlMap map,
    String path,
    String field, {
    required bool isExit,
  }) {
    final pair = _findEntry(map, field);
    if (pair == null) return;
    final (_, portsNode) = pair;
    if (portsNode is! YamlMap) return;

    for (final MapEntry(key: kNode, value: vNode) in portsNode.nodes.entries) {
      if (kNode is YamlNode) {
        _indexSingleBorderPort(path, kNode, vNode, isExit: isExit);
      }
    }
  }

  void _indexSingleBorderPort(
    String path,
    YamlNode kNode,
    YamlNode vNode, {
    required bool isExit,
  }) {
    final portName = _scalarString(kNode);
    if (portName == null || portName.isEmpty) return;
    final baseKey = isExit
        ? SourceKeys.exitPoint(path, portName)
        : SourceKeys.entryPoint(path, portName);
    _entries[baseKey] = _combinedRange(kNode, vNode);
    _symbols.add(
      SymbolOccurrence(
        namespace: isExit ? .exitPort : .entryPort,
        name: portName,
        rawText: portName,
        span: SourceSpanRange.fromSpan(kNode.span),
        sourceKey: baseKey,
        isDeclaration: true,
      ),
    );
    if (vNode is YamlList) {
      _indexSingleOrBranchList(
        vNode,
        baseKey: baseKey,
        branchKeyFor: (i) => isExit
            ? SourceKeys.exitPoint(path, portName, branchIndex: i)
            : SourceKeys.entryPoint(path, portName, branchIndex: i),
      );
      return;
    }
    if (vNode is YamlMap && vNode.containsKey('defaultEntry')) return;
    if (vNode is YamlScalar) {
      final raw = _scalarString(vNode);
      if (raw == 'default' || raw == 'defaultEntry') return;
    }
    _indexTransitionSymbols(vNode, baseKey);
  }

  void _indexHistoryDefault(
    YamlMap map,
    String path,
    String field, {
    required bool isDeep,
  }) {
    final pair = _findEntry(map, field);
    if (pair == null) return;
    final (kNode, vNode) = pair;
    final defKey = isDeep
        ? SourceKeys.deepHistoryDefault(path)
        : SourceKeys.shallowHistoryDefault(path);
    final range = _combinedRange(kNode, vNode);
    _entries[defKey] = range;
    _entries[isDeep
            ? SourceKeys.deepHistory(path)
            : SourceKeys.shallowHistory(path)] =
        range;
    _indexTransitionSymbols(vNode, defKey);
  }

  void _indexPseudostateBranches(YamlMap map, String path) {
    final branchPair = _findEntry(map, 'branches');
    if (branchPair != null) {
      _indexBranchList(branchPair.$2, path);
    }
    final targetPair = _findEntry(map, 'targets');
    if (targetPair != null) {
      _indexBranchList(targetPair.$2, path);
    }
    final elsePair = _findEntry(map, 'else');
    if (elsePair != null) {
      final (kNode, vNode) = elsePair;
      final key = SourceKeys.elseBranch(path);
      _entries[key] = _combinedRange(kNode, vNode);
      _indexTransitionSymbols(vNode, key);
    }
  }

  void _indexBranchList(YamlNode node, String path) {
    if (node is YamlList) {
      for (var i = 0; i < node.nodes.length; i++) {
        final item = node.nodes[i];
        final key = SourceKeys.branch(path, i);
        _entries[key] = SourceSpanRange.fromSpan(item.span);
        _indexTransitionSymbols(item, key);
      }
    } else {
      final key = SourceKeys.branch(path, 0);
      _entries[key] = SourceSpanRange.fromSpan(node.span);
      _indexTransitionSymbols(node, key);
    }
  }

  void _indexTransitionSymbols(YamlNode node, String sourceKey) {
    if (node is YamlScalar) {
      final raw = _scalarString(node);
      if (raw != null && raw.isNotEmpty) {
        _symbols.add(
          SymbolOccurrence(
            namespace: .target,
            name: raw,
            rawText: raw,
            span: SourceSpanRange.fromSpan(node.span),
            sourceKey: sourceKey,
          ),
        );
      }
      return;
    }
    if (node is! YamlMap) return;
    _recordMapToken(node, 'to', .target, sourceKey);
    _recordMapToken(node, 'owner', .target, sourceKey);
    _recordMapToken(node, 'entry', .entryPort, sourceKey);
    _recordMapToken(node, 'exit', .exitPort, sourceKey);
    _recordMapToken(node, 'guard', .guard, sourceKey);
    _recordMapToken(node, 'action', .action, sourceKey);
  }

  void _recordMapToken(
    YamlMap map,
    String key,
    SymbolNamespace namespace,
    String sourceKey,
  ) {
    final pair = _findEntry(map, key);
    if (pair == null) return;
    final (_, vNode) = pair;
    final raw = _scalarString(vNode);
    if (raw == null || raw.isEmpty) return;
    _symbols.add(
      SymbolOccurrence(
        namespace: namespace,
        name: namespace == .guard
            ? SourceSpanIndex.normalizeGuardName(raw)
            : raw,
        rawText: raw,
        span: SourceSpanRange.fromSpan(vNode.span),
        sourceKey: sourceKey,
      ),
    );
  }

  (YamlNode, YamlNode)? _findEntry(YamlMap map, String name) {
    for (final MapEntry(key: kNode, value: vNode) in map.nodes.entries) {
      if (kNode is YamlNode && _scalarString(kNode) == name) {
        return (kNode, vNode);
      }
    }
    return null;
  }

  SourceSpanRange _combinedRange(YamlNode keyNode, YamlNode valueNode) {
    final kSpan = keyNode.span;
    final vSpan = valueNode.span;
    final endOffset = vSpan.end.offset > kSpan.end.offset
        ? vSpan.end.offset
        : kSpan.end.offset;
    final rawEndLine = vSpan.end.offset > kSpan.end.offset
        ? (vSpan.end.line > vSpan.start.line && vSpan.end.column == 0
              ? vSpan.end.line - 1
              : vSpan.end.line)
        : kSpan.end.line;
    final endLine = rawEndLine < kSpan.start.line
        ? kSpan.start.line
        : rawEndLine;
    return SourceSpanRange(
      keyLine: kSpan.start.line,
      startLine: kSpan.start.line,
      endLine: endLine,
      startOffset: kSpan.start.offset,
      endOffset: endOffset,
      column: kSpan.start.column,
    );
  }

  String? _scalarString(YamlNode node) {
    if (node is! YamlScalar || node.value == null) return null;
    return '${node.value}';
  }
}
