import 'dart:io';

import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:test/test.dart';

void main() {
  group('1D TrackAssignment', () {
    test('assigns shorter local spans to inner tracks without overlap', () {
      final assignment = assignTracks([
        TrackInterval(id: 'long_loop', a: 0, b: 500),
        TrackInterval(id: 'short_a', a: 50, b: 150),
        TrackInterval(id: 'short_b', a: 200, b: 300),
        TrackInterval(id: 'mid', a: 100, b: 250),
      ]);

      expect(assignment.trackOf('short_a'), 0);
      expect(assignment.trackOf('short_b'), 0);
      expect(assignment.trackOf('mid'), 1);
      expect(assignment.trackOf('long_loop'), 2);
      expect(assignment.trackCount, 3);
    });

    test('returns empty assignment for empty input', () {
      final assignment = assignTracks(const []);
      expect(assignment.trackCount, 0);
      expect(assignment.trackOf('missing'), 0);
    });
  });

  group('LR Ranker', () {
    test('detects loopback back-edges and orders DeploymentWorkflow ranks', () {
      final ranked = computeRankLayout(
        nodeIds: const ['idle', 'session', 'pipeline', 'deployed', 'error'],
        initialId: 'idle',
        edges: const [
          RankEdge('idle', 'session'),
          RankEdge('idle', 'pipeline'),
          RankEdge('session', 'pipeline'),
          RankEdge('session', 'error'),
          RankEdge('pipeline', 'deployed'),
          RankEdge('pipeline', 'error'),
          RankEdge('deployed', 'idle'),
          RankEdge('error', 'idle'),
        ],
      );

      expect(ranked.rankOf['idle'], 0);
      expect(ranked.rankOf['session'], 1);
      expect(ranked.rankOf['pipeline'], 2);
      expect(ranked.rankOf['deployed'], 3);
      expect(ranked.rankOf['error'], 3);
      expect(
        ranked.backEdgeKeys,
        containsAll([
          RankLayout.edgeKey('deployed', 'idle'),
          RankLayout.edgeKey('error', 'idle'),
        ]),
      );
    });
  });

  group('SceneLayouter and WireRouter on DeploymentWorkflow', () {
    late PositionedScene scene;
    late HsmDocument doc;

    setUp(() {
      final yaml = File(
        '../../examples/deployment_workflow.hsm.yaml',
      ).readAsStringSync();
      doc = parseHsmYaml(yaml);
      scene = const SceneLayouter().layout(doc);
    });

    test('lays out all cards left-to-right with parallel dashed dividers', () {
      final byId = {for (final c in scene.cards) c.id: c};
      expect(byId['idle']!.rect.right, lessThan(byId['session']!.rect.left));
      expect(
        byId['session']!.rect.right,
        lessThan(byId['pipeline']!.rect.left),
      );
      expect(
        byId['pipeline']!.rect.right,
        lessThan(byId['deployed']!.rect.left),
      );

      final pipeline = byId['pipeline']!;
      expect(pipeline.kind, NodeKind.parallel);
      expect(pipeline.dashedDividers, hasLength(2));
      expect(pipeline.regionBands, hasLength(3));
    });

    test('uses barrierPillBar for multi-region exit and diamond for single-region exit', () {
      final sockets = {for (final s in scene.sockets) s.id: s};

      final successExit = sockets['xp:pipeline:success']!;
      expect(successExit.shape, SocketShape.barrierPillBar);
      expect(successExit.barHeight, greaterThan(30));

      final abortExit = sockets['xp:pipeline:abort']!;
      expect(abortExit.shape, SocketShape.diamond);

      final fastEntry = sockets['ep:pipeline:fast']!;
      expect(fastEntry.shape, SocketShape.diamond);
      expect(fastEntry.side, SocketSide.west);
    });

    test('links compound PSSM border transitions under one chainGroupId', () {
      final readyToExit = scene.wires.firstWhere(
        (w) => w.toSocketId == 'xp:session:success',
      );
      final exitToFast = scene.wires.firstWhere(
        (w) =>
            w.fromSocketId == 'xp:session:success' &&
            w.toSocketId == 'ep:pipeline:fast',
      );
      final fastToCompile = scene.wires.firstWhere(
        (w) =>
            w.fromSocketId == 'ep:pipeline:fast' &&
            w.toSocketId == 'in:compileFast',
      );
      final fastToTest = scene.wires.firstWhere(
        (w) =>
            w.fromSocketId == 'ep:pipeline:fast' &&
            w.toSocketId == 'in:testFast',
      );

      expect(readyToExit.chainGroupId, exitToFast.chainGroupId);
      expect(exitToFast.chainGroupId, fastToCompile.chainGroupId);
      expect(exitToFast.chainGroupId, fastToTest.chainGroupId);
    });

    test('routes skip-rank and loopback wires without tunneling through sibling cards', () {
      final topCards = [
        for (final card in scene.cards)
          if (card.depth == 0) card,
      ];
      final topIds = {for (final c in topCards) c.id};

      for (final wire in scene.wires) {
        final fromOwner = _ownerOf(scene, wire.fromSocketId);
        final toOwner = _ownerOf(scene, wire.toSocketId);
        if (!topIds.contains(fromOwner) || !topIds.contains(toOwner)) continue;

        for (final card in topCards) {
          if (card.id == fromOwner || card.id == toOwner) continue;
          for (final segment in wire.segments) {
            expect(
              segment.intersectsRect(card.rect),
              isFalse,
              reason:
                  'Wire ${wire.id} (${wire.fromSocketId} -> ${wire.toSocketId}) '
                  'tunneled through sibling card ${card.id}',
            );
          }
        }
      }
    });

    test('keeps border sockets connected when collapsing composite or parallel cards', () {
      final collapsedScene = const SceneLayouter().layout(
        doc,
        collapsedIds: const {'session', 'pipeline'},
      );
      final cardIds = {for (final c in collapsedScene.cards) c.id};
      expect(cardIds, containsAll(['idle', 'session', 'pipeline', 'deployed', 'error']));
      expect(cardIds, isNot(contains('ready')));
      expect(cardIds, isNot(contains('compileFast')));

      final socketIds = {for (final s in collapsedScene.sockets) s.id};
      expect(socketIds, contains('ep:session:warm'));
      expect(socketIds, contains('xp:session:success'));
      expect(socketIds, contains('ep:pipeline:fast'));
      expect(socketIds, contains('xp:pipeline:success'));

      final crossWire = collapsedScene.wires.where(
        (w) =>
            w.fromSocketId == 'xp:session:success' &&
            w.toSocketId == 'ep:pipeline:fast',
      );
      expect(crossWire, hasLength(1));
    });
  });

  group('Geometry and Palette primitives', () {
    test('evaluates cubic points, bounds, intersection, and point distance', () {
      const seg = CubicSegment(
        p0: Vec2(0, 0),
        c1: Vec2(40, 0),
        c2: Vec2(60, 100),
        p3: Vec2(100, 100),
      );
      expect(seg.pointAt(0), const Vec2(0, 0));
      expect(seg.pointAt(1), const Vec2(100, 100));
      expect(seg.pointAt(0.5), const Vec2(50, 50));
      expect(seg, seg.translate(0, 0));
      expect(seg.hashCode, seg.translate(0, 0).hashCode);
      expect(seg.intersectsRect(const Rect2D(left: 45, top: 45, width: 10, height: 10)), isTrue);
      expect(seg.intersectsRect(const Rect2D(left: 0, top: 80, width: 10, height: 10)), isFalse);
      expect(seg.distanceToPoint(const Vec2(50, 50)), lessThan(1.0));
      expect(seg.distanceToPoint(const Vec2(0, 100)), greaterThan(40));

      const v = Vec2(10, 20);
      expect(v + const Vec2(5, -5), const Vec2(15, 15));
      expect(v - const Vec2(5, 5), const Vec2(5, 15));
      expect(v * 2, const Vec2(20, 40));
      expect('$v', contains('10'));

      const r = Rect2D(left: 0, top: 0, width: 20, height: 10);
      expect(r.center, const Vec2(10, 5));
      expect(r.inflate(2), const Rect2D(left: -2, top: -2, width: 24, height: 14));
      expect(r.hashCode, const Rect2D.fromLTRB(0, 0, 20, 10).hashCode);
      expect('$r', contains('20'));
    });

    test('resolves custom palette colors and empty document layout', () {
      expect(ScenePalette.headerColor(.composite, isLeaf: true, customColor: '#123456'), '#123456');
      expect(ScenePalette.headerColor(.composite, isLeaf: true, customColor: 'purple'), '#5e4175');
      expect(ScenePalette.cardSurface(0), '#2a2d32');
      expect(ScenePalette.cardSurface(1), '#2f3339');
      expect(ScenePalette.cardSurface(2), '#343940');
      expect(ScenePalette.cardSurface(3), '#393f47');

      final emptyScene = const SceneLayouter().layout(const HsmDocument(machine: 'Empty'));
      expect(emptyScene.cards, isEmpty);
      expect(emptyScene.wires, isEmpty);
    });
  });
}

String _ownerOf(PositionedScene scene, String socketId) {
  for (final socket in scene.sockets) {
    if (socket.id == socketId) return socket.ownerCardId;
  }
  return '';
}
