import 'dart:io';

import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:test/test.dart';

/// Exact `fterm-relay-connection` machine from `RelayConnectionMachine`:
/// composite `recoverable` declares 6 `kind: local` transitions targeting its
/// own child states plus 1 `external` transition targeting sibling `authFailed`.
const _ftermRelayConnectionYaml = '''
machine: fterm-relay-connection
initial: recoverable
states:
  recoverable:
    initial: unconnected
    on:
      connectFailed: { to: reconnecting, kind: local }
      disconnected: { to: reconnecting, kind: local }
      connecting: { to: connecting, kind: local }
      authAccepted: { to: authenticated, kind: local }
      sessionDirectory: { to: authenticated, kind: local }
      authFailed: { to: authFailed, kind: external, action: _recordAuthError }
      unconnected: { to: unconnected, kind: local }
    states:
      unconnected:
        entry: _enterUnconnected
      connecting:
        entry: _enterConnecting
      authenticated:
        entry: _enterAuthenticated
      reconnecting:
        entry: _enterReconnecting
  authFailed:
    entry: _enterAuthFailed
    on:
      connecting: connecting
      authAccepted: authenticated
      sessionDirectory: authenticated
      unconnected: unconnected
      authFailed: { action: _onRepeatAuthFailed }
''';

void main() {
  group('fterm-relay-connection composite parent trigger tray & inward routing', () {
    for (final direction in const [LayoutDirection.lr, LayoutDirection.tb]) {
      test('lays out recoverable cleanly in ${direction.name.toUpperCase()}', () {
        final doc = parseHsmYaml(_ftermRelayConnectionYaml);
        expect(const HsmValidator().validate(doc), isEmpty);

        final scene = const SceneLayouter().layout(doc, direction: direction);
        final cardsById = {for (final c in scene.cards) c.id: c};
        final socketsById = {for (final s in scene.sockets) s.id: s};

        final recoverable = cardsById['recoverable']!;
        final childIds = const [
          'unconnected',
          'connecting',
          'authenticated',
          'reconnecting',
        ];
        final children = [for (final id in childIds) cardsById[id]!];

        // 1. Every parent trigger pill in recoverable sits strictly above all
        // 4 child state cards.
        expect(recoverable.handlerRect, isNotNull);
        expect(recoverable.handlerRows, hasLength(7));
        final firstChildTop = children
            .map((c) => c.rect.top)
            .reduce((a, b) => a < b ? a : b);
        expect(recoverable.handlerRect!.bottom, lessThan(firstChildTop));
        for (final pill in recoverable.handlerRows) {
          expect(
            pill.rect.bottom,
            lessThan(firstChildTop),
            reason:
                'Parent trigger "${pill.trigger}" must sit above all children',
          );
        }

        // 2. Every outgoing trigger pill in recoverable has its output socket
        // on the right edge of its pill (side: east, never flipped left).
        const expectedTriggers = [
          'connectFailed',
          'disconnected',
          'connecting',
          'authAccepted',
          'sessionDirectory',
          'authFailed',
          'unconnected',
        ];
        expect([
          for (final r in recoverable.handlerRows) r.trigger,
        ], expectedTriggers);

        const epsilon = 2.5;
        for (final pill in recoverable.handlerRows) {
          expect(pill.isInternal, isFalse);
          expect(pill.socketId, isNotNull);
          final socket = socketsById[pill.socketId!]!;
          expect(
            socket.side,
            SocketSide.east,
            reason:
                'Trigger "${pill.trigger}" output socket must face East in '
                '${direction.name}',
          );
          expect(
            socket.center.x,
            greaterThanOrEqualTo(pill.rect.right - epsilon),
            reason:
                'Trigger "${pill.trigger}" socket (${socket.center.x}) must '
                'sit on the right edge of its pill (${pill.rect.right})',
          );
          expect(
            socket.center.x,
            greaterThan(pill.rect.centerX),
            reason:
                'Trigger "${pill.trigger}" socket must be on the right half',
          );
        }

        // 3. Collect all 6 inward parent->child wires from recoverable.
        final inwardSocketIds = {
          for (final row in recoverable.handlerRows)
            if (row.isDownwardLocal) row.socketId!,
        };
        expect(inwardSocketIds, hasLength(6));

        final inwardWires = [
          for (final wire in scene.wires)
            if (inwardSocketIds.contains(wire.fromSocketId)) wire,
        ];
        expect(inwardWires, hasLength(6));

        // 4. Every inward wire stays strictly inside recoverable's bounding box,
        // never intersects any child state card interior, clears the initial
        // marker dot, and terminates horizontally on the target child's left
        // input edge.
        final initSocket = socketsById['init:recoverable']!;
        final initMarkerBox = Rect2D(
          left: initSocket.center.x - 5,
          top: initSocket.center.y - 5,
          width: 10,
          height: 10,
        );

        final innerRightLaneXs = <double>[];
        for (final wire in inwardWires) {
          expect(wire.segments, isNotEmpty);

          // Starts at its trigger's right-side socket and exits rightward.
          final fromSocket = socketsById[wire.fromSocketId]!;
          expect(wire.segments.first.p0.x, closeTo(fromSocket.center.x, 0.5));
          expect(wire.segments.first.p0.y, closeTo(fromSocket.center.y, 0.5));
          final startTangent = wire.segments.first.tangentAt(0.0);
          expect(
            startTangent.x,
            greaterThan(0.0),
            reason:
                'Wire ${wire.id} must exit rightward into inner-right gutter',
          );

          // Sample polyline bounds and verify containment + non-intersection.
          var maxWireX = -double.infinity;
          for (final seg in wire.segments) {
            for (var s = 0; s <= 24; s++) {
              final pt = seg.pointAt(s / 24);
              if (pt.x > maxWireX) maxWireX = pt.x;
              expect(
                pt.x,
                greaterThan(recoverable.rect.left + 1),
                reason: 'Wire ${wire.id} escaped recoverable left wall',
              );
              expect(
                pt.x,
                lessThan(recoverable.rect.right - 1),
                reason: 'Wire ${wire.id} escaped recoverable right wall',
              );
              expect(
                pt.y,
                greaterThan(recoverable.rect.top + 1),
                reason: 'Wire ${wire.id} escaped recoverable top wall',
              );
              expect(
                pt.y,
                lessThan(recoverable.rect.bottom - 1),
                reason: 'Wire ${wire.id} escaped recoverable bottom wall',
              );
            }

            for (final child in children) {
              expect(
                seg.intersectsRect(child.rect.inflate(-1)),
                isFalse,
                reason:
                    'Inward wire ${wire.id} (${wire.sourceKey}) intersected '
                    'child card ${child.id} (${child.rect})',
              );
            }

            expect(
              seg.intersectsRect(initMarkerBox),
              isFalse,
              reason:
                  'Inward wire ${wire.id} (${wire.sourceKey}) collided with '
                  'initial marker ● at ${initSocket.center}',
            );
          }

          innerRightLaneXs.add(maxWireX);

          // Terminates horizontally rightward on the target child's left edge.
          final targetSocket = socketsById[wire.toSocketId]!;
          final targetChild = cardsById[targetSocket.ownerCardId]!;
          final endPt = wire.segments.last.p3;
          expect(
            endPt.x,
            closeTo(targetChild.rect.left, 0.5),
            reason:
                'Wire ${wire.id} must terminate on ${targetChild.id} left edge',
          );
          expect(endPt.y, greaterThanOrEqualTo(targetChild.rect.top));
          expect(endPt.y, lessThanOrEqualTo(targetChild.rect.bottom));
          final endTangent = wire.segments.last.tangentAt(1.0);
          expect(endTangent.x, greaterThan(0.0));
          expect(endTangent.y.abs(), lessThan(0.05));
        }

        // All 6 inward vertical tracks in the inner-right gutter are distinct
        // and separated by at least 10px.
        innerRightLaneXs.sort();
        for (var i = 1; i < innerRightLaneXs.length; i++) {
          expect(
            innerRightLaneXs[i] - innerRightLaneXs[i - 1],
            greaterThanOrEqualTo(10.0),
            reason: 'Inner-right gutter lanes must not overlap',
          );
        }

        // 5. Outward `authFailed` wire exits straight horizontally out past
        // recoverable's right wall before turning or curving.
        final authFailedRow = recoverable.handlerRows.firstWhere(
          (r) => r.trigger == 'authFailed',
        );
        final authFailedWire = scene.wires.firstWhere(
          (w) => w.fromSocketId == authFailedRow.socketId,
        );
        final firstSeg = authFailedWire.segments.first;
        expect(firstSeg.p0.y, closeTo(authFailedRow.rect.centerY, 0.5));
        expect(firstSeg.p3.y, closeTo(authFailedRow.rect.centerY, 0.5));
        expect(
          firstSeg.p3.x,
          greaterThanOrEqualTo(recoverable.rect.right - 0.5),
          reason:
              'Outward authFailed wire must punch horizontally past '
              'recoverable.right before turning',
        );

        // 6. All cards obey 8px/16px grid snapping and non-overlap.
        for (final card in scene.cards) {
          expect(card.rect.left % 16, closeTo(0, 1e-6));
          expect(card.rect.top % 8, closeTo(0, 1e-6));
          expect(card.rect.width % 16, closeTo(0, 1e-6));
          expect(card.rect.height % 8, closeTo(0, 1e-6));
        }
        for (var i = 0; i < children.length; i++) {
          for (var j = i + 1; j < children.length; j++) {
            expect(children[i].rect.intersects(children[j].rect), isFalse);
          }
        }
      });
    }
  });

  group('Composite & parallel parent trigger tray edge cases', () {
    test(
      'routes multi-column downward-local targets without intersecting sibling cards in LR and TB',
      () {
        const yaml = '''
machine: MultiColumnComposite
initial: outer
states:
  outer:
    initial: a1
    on:
      toA1: { to: a1, kind: local }
      toA2: { to: a2, kind: local }
      toB1: { to: b1, kind: local }
      toB2: { to: b2, kind: local }
    states:
      a1:
        on:
          next: b1
      a2:
        on:
          next: b2
      b1:
        entry: work1
        do: loop1
        exit: done1
      b2:
        entry: work2
''';
        final doc = parseHsmYaml(yaml);
        for (final direction in const [
          LayoutDirection.lr,
          LayoutDirection.tb,
        ]) {
          final scene = const SceneLayouter().layout(doc, direction: direction);
          final cards = {for (final c in scene.cards) c.id: c};
          final outer = cards['outer']!;
          final children = [
            cards['a1']!,
            cards['a2']!,
            cards['b1']!,
            cards['b2']!,
          ];

          final minChildTop = children
              .map((c) => c.rect.top)
              .reduce((a, b) => a < b ? a : b);
          for (final row in outer.handlerRows) {
            expect(row.rect.bottom, lessThan(minChildTop));
          }

          final inwardSocketIds = {
            for (final r in outer.handlerRows) r.socketId!,
          };
          final inwardWires = [
            for (final w in scene.wires)
              if (inwardSocketIds.contains(w.fromSocketId)) w,
          ];
          expect(inwardWires, hasLength(4));

          for (final wire in inwardWires) {
            for (final seg in wire.segments) {
              for (final child in children) {
                expect(
                  seg.intersectsRect(child.rect.inflate(-1)),
                  isFalse,
                  reason:
                      '${direction.name}: wire ${wire.sourceKey} intersected '
                      '${child.id}',
                );
              }
            }
          }
        }
      },
    );

    test(
      'keeps downward-local inner-right gutter clear of East exitPoints in KitchenSink (LR and TB)',
      () {
        final yaml = File(
          'test/goldens/10_kitchen_sink.hsm.yaml',
        ).readAsStringSync();
        final doc = parseHsmYaml(yaml);
        for (final direction in const [
          LayoutDirection.lr,
          LayoutDirection.tb,
        ]) {
          final scene = const SceneLayouter().layout(doc, direction: direction);
          final cards = {for (final c in scene.cards) c.id: c};
          final sockets = {for (final s in scene.sockets) s.id: s};
          final workspace = cards['workspace']!;
          final idleMode = cards['idleMode']!;
          final editMode = cards['editMode']!;

          // Parent triggers sit above child states.
          expect(workspace.handlerRect!.bottom, lessThan(idleMode.rect.top));
          expect(workspace.handlerRect!.bottom, lessThan(editMode.rect.top));

          final softResetRow = workspace.handlerRows.firstWhere(
            (r) => r.trigger == 'softReset',
          );
          final softResetSock = sockets[softResetRow.socketId!]!;
          expect(softResetSock.side, SocketSide.east);
          expect(
            softResetSock.center.x,
            greaterThanOrEqualTo(softResetRow.rect.right - 2.5),
          );

          final softResetWire = scene.wires.firstWhere(
            (w) => w.fromSocketId == softResetRow.socketId,
          );
          for (final seg in softResetWire.segments) {
            expect(seg.intersectsRect(idleMode.rect.inflate(-1)), isFalse);
            expect(seg.intersectsRect(editMode.rect.inflate(-1)), isFalse);
            for (final pill in workspace.borderPills) {
              expect(
                seg.intersectsRect(pill.rect),
                isFalse,
                reason:
                    '${direction.name}: softReset overlapped border pill '
                    '${pill.portName}',
              );
            }
          }
        }
      },
    );

    test('places parallel parent trigger tray above orthogonal regions', () {
      const yaml = '''
machine: ParallelParentTray
initial: cluster
states:
  cluster:
    type: parallel
    on:
      abort: done
    regions:
      r1:
        initial: a
        states:
          a: {}
      r2:
        initial: b
        states:
          b: {}
  done:
    type: final
''';
      final scene = const SceneLayouter().layout(parseHsmYaml(yaml));
      final cards = {for (final c in scene.cards) c.id: c};
      final cluster = cards['cluster']!;
      expect(cluster.handlerRect, isNotNull);
      expect(cluster.regionBands, hasLength(2));
      expect(
        cluster.handlerRect!.bottom,
        lessThanOrEqualTo(cluster.regionBands.first.rect.top),
      );
      expect(cluster.handlerRect!.bottom, lessThan(cards['a']!.rect.top));
    });

    test(
      'keeps composite West intake socket below [H]/[H*] when parent trigger tray sits above children',
      () {
        final yaml = File(
          'test/goldens/04_history_shallow_deep.hsm.yaml',
        ).readAsStringSync();
        final scene = const SceneLayouter().layout(parseHsmYaml(yaml));
        final cards = {for (final c in scene.cards) c.id: c};
        final sockets = {for (final s in scene.sockets) s.id: s};
        final playback = cards['playback']!;
        final buffering = cards['buffering']!;
        expect(playback.handlerRect!.bottom, lessThan(buffering.rect.top));

        final histShallow = sockets['inH:playback']!;
        final histDeep = sockets['inHStar:playback']!;
        final intake = sockets['in:playback']!;
        expect(intake.center.y, greaterThan(histShallow.center.y + 14));
        expect(intake.center.y, greaterThan(histDeep.center.y + 14));
      },
    );
  });
}
