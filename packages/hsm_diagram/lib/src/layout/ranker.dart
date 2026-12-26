import 'dart:collection';

/// Directed edge between two sibling nodes inside a container.
final class RankEdge {
  /// Source sibling ID.
  final String from;

  /// Target sibling ID.
  final String to;

  /// Creates a [RankEdge].
  const RankEdge(this.from, this.to);
}

/// Result of left-to-right hierarchical ranking and vertical ordering.
final class RankLayout {
  /// Columns from left (`0`) to right (`columns.length - 1`), each ordered top
  /// to bottom.
  final List<List<String>> columns;

  /// Rank column index for every sibling node ID.
  final Map<String, int> rankOf;

  /// Set of edge keys (`from->to`) classified as loopback back-edges.
  final Set<String> backEdgeKeys;

  /// Creates a [RankLayout].
  const RankLayout({
    required this.columns,
    required this.rankOf,
    required this.backEdgeKeys,
  });

  /// Canonical key for an edge from [from] to [to].
  static String edgeKey(String from, String to) => '$from->$to';
}

/// Assigns left-to-right ranks and top-to-bottom column order for siblings.
///
/// Back-edges are identified via DFS starting at [initialId] so loopbacks (such
/// as `deployed -> idle`) do not distort forward flow. Forward edges then drive
/// longest-path ranking and single-pass barycenter vertical ordering.
RankLayout computeRankLayout({
  required List<String> nodeIds,
  required List<RankEdge> edges,
  String? initialId,
  Map<String, int> entryPortOrder = const {},
}) {
  if (nodeIds.isEmpty) {
    return const RankLayout(columns: [], rankOf: {}, backEdgeKeys: {});
  }
  final nodeSet = {...nodeIds};
  final declIndex = <String, int>{
    for (var i = 0; i < nodeIds.length; i++) nodeIds[i]: i,
  };
  final outgoing = <String, List<String>>{
    for (final id in nodeIds) id: [],
  };
  for (final edge in edges) {
    if (edge.from != edge.to &&
        nodeSet.contains(edge.from) &&
        nodeSet.contains(edge.to)) {
      outgoing[edge.from]!.add(edge.to);
    }
  }

  final backEdgeKeys = _findBackEdges(nodeIds, outgoing, initialId);
  final forwardEdges = <RankEdge>[
    for (final edge in edges)
      if (edge.from != edge.to &&
          nodeSet.contains(edge.from) &&
          nodeSet.contains(edge.to) &&
          !backEdgeKeys.contains(RankLayout.edgeKey(edge.from, edge.to)))
        edge,
  ];

  final rankOf = _longestPathRanks(nodeIds, forwardEdges);
  final columns = _orderColumns(
    nodeIds: nodeIds,
    rankOf: rankOf,
    forwardEdges: forwardEdges,
    declIndex: declIndex,
    initialId: initialId,
    entryPortOrder: entryPortOrder,
  );

  return RankLayout(
    columns: columns,
    rankOf: rankOf,
    backEdgeKeys: backEdgeKeys,
  );
}

Set<String> _findBackEdges(
  List<String> nodeIds,
  Map<String, List<String>> outgoing,
  String? initialId,
) {
  final backEdges = <String>{};
  final visiting = <String>{};
  final visited = <String>{};
  final inDegree = _countInDegrees(nodeIds, outgoing);

  final starts = <String>[
    if (initialId != null && outgoing.containsKey(initialId)) initialId,
    for (final id in nodeIds)
      if (id != initialId && (inDegree[id] ?? 0) == 0) id,
    for (final id in nodeIds) id,
  ];

  for (final start in starts) {
    if (!visited.contains(start)) {
      _dfsBackEdges(start, outgoing, visiting, visited, backEdges);
    }
  }
  return backEdges;
}

Map<String, int> _countInDegrees(
  List<String> nodeIds,
  Map<String, List<String>> outgoing,
) {
  final inDegree = <String, int>{for (final id in nodeIds) id: 0};
  for (final targets in outgoing.values) {
    for (final target in targets) {
      inDegree[target] = (inDegree[target] ?? 0) + 1;
    }
  }
  return inDegree;
}

void _dfsBackEdges(
  String u,
  Map<String, List<String>> outgoing,
  Set<String> visiting,
  Set<String> visited,
  Set<String> backEdges,
) {
  visiting.add(u);
  for (final v in outgoing[u] ?? const <String>[]) {
    if (visiting.contains(v)) {
      backEdges.add(RankLayout.edgeKey(u, v));
    } else if (!visited.contains(v)) {
      _dfsBackEdges(v, outgoing, visiting, visited, backEdges);
    }
  }
  visiting.remove(u);
  visited.add(u);
}

Map<String, int> _longestPathRanks(
  List<String> nodeIds,
  List<RankEdge> forwardEdges,
) {
  final inDegree = <String, int>{for (final id in nodeIds) id: 0};
  final adj = <String, List<String>>{for (final id in nodeIds) id: []};
  for (final edge in forwardEdges) {
    adj[edge.from]!.add(edge.to);
    inDegree[edge.to] = (inDegree[edge.to] ?? 0) + 1;
  }

  final queue = Queue<String>()
    ..addAll([
      for (final id in nodeIds)
        if (inDegree[id] == 0) id,
    ]);
  final rankOf = <String, int>{for (final id in nodeIds) id: 0};

  while (queue.isNotEmpty) {
    final u = queue.removeFirst();
    _relaxNeighbors(u, adj[u]!, rankOf, inDegree, queue);
  }
  return rankOf;
}

void _relaxNeighbors(
  String u,
  List<String> neighbors,
  Map<String, int> rankOf,
  Map<String, int> inDegree,
  Queue<String> queue,
) {
  final nextRank = rankOf[u]! + 1;
  for (final v in neighbors) {
    if (nextRank > rankOf[v]!) rankOf[v] = nextRank;
    final remaining = inDegree[v]! - 1;
    inDegree[v] = remaining;
    if (remaining == 0) queue.add(v);
  }
}

List<List<String>> _orderColumns({
  required List<String> nodeIds,
  required Map<String, int> rankOf,
  required List<RankEdge> forwardEdges,
  required Map<String, int> declIndex,
  required String? initialId,
  required Map<String, int> entryPortOrder,
}) {
  final columns = _groupIntoColumns(nodeIds, rankOf);
  final preds = _collectPredecessors(nodeIds, forwardEdges);

  _sortFirstColumn(columns[0], initialId, entryPortOrder, declIndex);
  final rowIndex = <String, double>{};
  _recordRowIndices(columns[0], rowIndex);

  for (var r = 1; r < columns.length; r++) {
    _sortRankColumn(columns[r], preds, rowIndex, declIndex);
    _recordRowIndices(columns[r], rowIndex);
  }
  return columns;
}

List<List<String>> _groupIntoColumns(
  List<String> nodeIds,
  Map<String, int> rankOf,
) {
  var maxRank = 0;
  for (final r in rankOf.values) {
    if (r > maxRank) maxRank = r;
  }
  final columns = [for (var i = 0; i <= maxRank; i++) <String>[]];
  for (final id in nodeIds) {
    columns[rankOf[id]!].add(id);
  }
  return columns;
}

Map<String, List<String>> _collectPredecessors(
  List<String> nodeIds,
  List<RankEdge> forwardEdges,
) {
  final preds = <String, List<String>>{for (final id in nodeIds) id: []};
  for (final edge in forwardEdges) {
    preds[edge.to]!.add(edge.from);
  }
  return preds;
}

void _sortFirstColumn(
  List<String> column,
  String? initialId,
  Map<String, int> entryPortOrder,
  Map<String, int> declIndex,
) {
  column.sort((a, b) {
    if (a == initialId) return -1;
    if (b == initialId) return 1;
    final portA = entryPortOrder[a];
    final portB = entryPortOrder[b];
    if (portA != null && portB != null && portA != portB) {
      return portA.compareTo(portB);
    }
    return declIndex[a]!.compareTo(declIndex[b]!);
  });
}

void _sortRankColumn(
  List<String> column,
  Map<String, List<String>> preds,
  Map<String, double> rowIndex,
  Map<String, int> declIndex,
) {
  final scores = <String, double>{
    for (final id in column)
      id: _barycenter(id, preds[id]!, rowIndex, declIndex[id]!),
  };
  column.sort((a, b) {
    final cmp = scores[a]!.compareTo(scores[b]!);
    if (cmp != 0) return cmp;
    return declIndex[a]!.compareTo(declIndex[b]!);
  });
}

void _recordRowIndices(List<String> column, Map<String, double> rowIndex) {
  for (var i = 0; i < column.length; i++) {
    rowIndex[column[i]] = i.toDouble();
  }
}

double _barycenter(
  String id,
  List<String> predecessors,
  Map<String, double> rowIndex,
  int fallbackDecl,
) {
  var sum = 0.0;
  var count = 0;
  for (final pred in predecessors) {
    if (rowIndex[pred] case final idx?) {
      sum += idx;
      count++;
    }
  }
  if (count == 0) return fallbackDecl.toDouble();
  return sum / count;
}
