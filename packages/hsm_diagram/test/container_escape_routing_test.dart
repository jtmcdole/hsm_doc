import 'dart:math' as math;

import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:test/test.dart';

const _offlineSyncYaml = '''
machine: offline-sync-engine
initial: idle
states:
  idle:
    on:
      enqueue:
        - { to: uploading, guard: "hasCachedToken && !_isLocked", action: _clearTransientErrors, kind: external }
        - { to: authenticating, kind: external }
  active:
    initial: authenticating
    shallowHistoryDefault: authenticating
    on:
      pause: { to: paused, kind: external }
    states:
      authenticating:
        on:
          authenticated: { to: uploading, kind: external }
          authFailed: { to: failed, kind: external }
      uploading:
        on:
          batchComplete: { to: idle, action: resetRetries, kind: external }
          uploadFailed: { to: evaluateRetry, kind: external }
      evaluateRetry:
        type: choice
        branches:
          - { guard: "retryCount < maxRetries", to: backoff }
        else: { to: failed, action: notifyExhausted }
      backoff:
        on:
          backoffElapsed: { to: uploading, kind: local }
  paused:
    on:
      resume: { to: active, history: shallow, kind: external }
  failed:
    on:
      retry: { to: idle, kind: external }
''';

const _multiLevelNestedYaml = '''
machine: multi-level-escape
initial: start
states:
  start:
    on:
      jumpDeep: { to: leafB, kind: external }
      goOuter: { to: outer, kind: external }
  outer:
    initial: outerLeft
    states:
      outerLeft:
        on:
          toInner: { to: inner, kind: external }
      inner:
        initial: leafA
        states:
          leafA:
            on:
              step: { to: leafB, kind: external }
              abortBack: { to: start, kind: external }
              abortForward: { to: done, kind: external }
          leafB:
            on:
              finish: { to: outerRight, kind: external }
      outerRight:
        on:
          complete: { to: done, kind: external }
  done: {}
''';

const _tbMultiCardRowCompositeYaml = '''
machine: tb-multi-row-escape
direction: tb
initial: before
states:
  before:
    on:
      enterDirect: { to: rightBranch, kind: external }
      begin: { to: stage, kind: external }
  stage:
    initial: dispatch
    states:
      dispatch:
        on:
          goLeft: { to: leftBranch, kind: external }
          goRight: { to: rightBranch, kind: external }
      leftBranch:
        on:
          escapeOut: { to: after, kind: external }
          loopBack: { to: before, kind: external }
      rightBranch:
        on:
          done: { to: after, kind: external }
  after: {}
''';

void main() {
  group('offline-sync-engine container escape & entry obstacle avoidance', () {
    for (final direction in [LayoutDirection.lr, LayoutDirection.tb]) {
      test('routes every edge without intersecting non-endpoint cards in '
          '${direction.name.toUpperCase()}', () {
        final doc = parseHsmYaml(_offlineSyncYaml);
        final scene = const SceneLayouter().layout(doc, direction: direction);
        final cardsById = {for (final c in scene.cards) c.id: c};
        final socketsById = {for (final s in scene.sockets) s.id: s};

        _assertGridSnapping(scene);
        _assertWireContinuity(scene);

        const leafIds = [
          'idle',
          'authenticating',
          'uploading',
          'evaluateRetry',
          'backoff',
          'paused',
          'failed',
        ];

        for (final wire in scene.wires) {
          final fromOwner = socketsById[wire.fromSocketId]?.ownerCardId;
          final toOwner = socketsById[wire.toSocketId]?.ownerCardId;
          for (final cardId in leafIds) {
            if (cardId == fromOwner || cardId == toOwner) continue;
            final interior = cardsById[cardId]!.rect.inflate(-1.0);
            expect(
              _wireIntersectsRect(wire, interior),
              isFalse,
              reason:
                  'Wire ${wire.id} (${wire.fromSocketId} -> '
                  '${wire.toSocketId}) intersected non-endpoint card '
                  '$cardId ($interior) in ${direction.name.toUpperCase()}',
            );
          }
        }

        // Specific critical cross-boundary wires in offline-sync-engine.
        final batchComplete = _findWire(
          scene,
          fromPrefix: 'out:uploading:0',
          toSocket: 'in:idle',
        );
        final evalElse = _findWire(
          scene,
          fromPrefix: 'out:evaluateRetry:1',
          toSocket: 'in:failed',
        );
        final authFailed = _findWire(
          scene,
          fromPrefix: 'out:authenticating:1',
          toSocket: 'in:failed',
        );
        final enqueueUploading = _findWire(
          scene,
          fromPrefix: 'out:idle:0',
          toSocket: 'in:uploading',
        );

        expect(
          _wireIntersectsRect(
            batchComplete,
            cardsById['evaluateRetry']!.rect.inflate(-1.0),
          ),
          isFalse,
        );
        expect(
          _wireIntersectsRect(
            batchComplete,
            cardsById['backoff']!.rect.inflate(-1.0),
          ),
          isFalse,
        );
        expect(
          _wireIntersectsRect(
            evalElse,
            cardsById['backoff']!.rect.inflate(-1.0),
          ),
          isFalse,
        );
        for (final blocked in ['uploading', 'evaluateRetry', 'backoff']) {
          expect(
            _wireIntersectsRect(
              authFailed,
              cardsById[blocked]!.rect.inflate(-1.0),
            ),
            isFalse,
          );
        }
        expect(
          _wireIntersectsRect(
            enqueueUploading,
            cardsById['authenticating']!.rect.inflate(-1.0),
          ),
          isFalse,
        );

        if (direction == .lr) {
          // batchComplete -> idle escapes over the inner-top corridor above
          // evaluateRetry and backoff (below active's parent trigger tray).
          final activeCard = cardsById['active']!;
          final evalTop = cardsById['evaluateRetry']!.rect.top;
          final batchTopYs = _sampleWirePoints(batchComplete)
              .where(
                (p) =>
                    p.x >= cardsById['evaluateRetry']!.rect.left &&
                    p.x <= cardsById['backoff']!.rect.right,
              )
              .map((p) => p.y)
              .toList();
          expect(batchTopYs, isNotEmpty);
          expect(
            batchTopYs.any(
              (y) => y < evalTop - 8.0 && y > activeCard.handlerRect!.bottom,
            ),
            isTrue,
            reason: 'batchComplete should escape via active inner-top corridor',
          );

          // idle -> uploading enters clear below active's [H] history box.
          final histSocket = socketsById['inH:active']!;
          final histBox = Rect2D(
            left: histSocket.center.x - 10,
            top: histSocket.center.y - 10,
            width: 20,
            height: 20,
          );
          expect(
            _wireIntersectsRect(enqueueUploading, histBox),
            isFalse,
            reason: 'idle -> uploading must clear [H] socket on active.left',
          );
        }

        _assertNoCollinearOverlap(scene);
      });
    }
  });

  group('multi-level nested container escape & entry', () {
    for (final direction in [LayoutDirection.lr, LayoutDirection.tb]) {
      test('escapes and enters two nested containers cleanly in '
          '${direction.name.toUpperCase()}', () {
        final doc = parseHsmYaml(_multiLevelNestedYaml);
        final scene = const SceneLayouter().layout(doc, direction: direction);
        final cardsById = {for (final c in scene.cards) c.id: c};
        final socketsById = {for (final s in scene.sockets) s.id: s};

        _assertGridSnapping(scene);
        _assertWireContinuity(scene);

        const leafIds = [
          'start',
          'outerLeft',
          'leafA',
          'leafB',
          'outerRight',
          'done',
        ];

        for (final wire in scene.wires) {
          final fromOwner = socketsById[wire.fromSocketId]?.ownerCardId;
          final toOwner = socketsById[wire.toSocketId]?.ownerCardId;
          for (final cardId in leafIds) {
            if (cardId == fromOwner || cardId == toOwner) continue;
            final interior = cardsById[cardId]!.rect.inflate(-1.0);
            expect(
              _wireIntersectsRect(wire, interior),
              isFalse,
              reason:
                  'Multi-level wire ${wire.id} (${wire.fromSocketId} -> '
                  '${wire.toSocketId}) intersected $cardId in '
                  '${direction.name.toUpperCase()}',
            );
          }
        }

        _assertNoCollinearOverlap(scene);
      });
    }
  });

  test(
    'routes multi-card-row composite escapes and entries cleanly in TB mode',
    () {
      final doc = parseHsmYaml(_tbMultiCardRowCompositeYaml);
      final scene = const SceneLayouter().layout(doc, direction: .tb);
      final cardsById = {for (final c in scene.cards) c.id: c};
      final socketsById = {for (final s in scene.sockets) s.id: s};

      _assertGridSnapping(scene);
      _assertWireContinuity(scene);

      // Verify leftBranch and rightBranch actually share a horizontal row in TB.
      final leftCard = cardsById['leftBranch']!;
      final rightCard = cardsById['rightBranch']!;
      expect(
        leftCard.rect.top < rightCard.rect.bottom &&
            rightCard.rect.top < leftCard.rect.bottom,
        isTrue,
        reason: 'leftBranch and rightBranch should sit side-by-side in TB row',
      );

      const leafIds = [
        'before',
        'dispatch',
        'leftBranch',
        'rightBranch',
        'after',
      ];
      for (final wire in scene.wires) {
        final fromOwner = socketsById[wire.fromSocketId]?.ownerCardId;
        final toOwner = socketsById[wire.toSocketId]?.ownerCardId;
        for (final cardId in leafIds) {
          if (cardId == fromOwner || cardId == toOwner) continue;
          final interior = cardsById[cardId]!.rect.inflate(-1.0);
          expect(
            _wireIntersectsRect(wire, interior),
            isFalse,
            reason:
                'TB wire ${wire.id} (${wire.fromSocketId} -> '
                '${wire.toSocketId}) intersected $cardId ($interior)',
          );
        }
      }

      _assertNoCollinearOverlap(scene);
    },
  );
}

WireNoodle _findWire(
  PositionedScene scene, {
  required String fromPrefix,
  required String toSocket,
}) => scene.wires.firstWhere(
  (w) => w.fromSocketId == fromPrefix && w.toSocketId == toSocket,
);

void _assertGridSnapping(PositionedScene scene) {
  for (final card in scene.cards) {
    expect(card.rect.left % 16, 0, reason: '${card.id}.left not on 16px grid');
    expect(card.rect.top % 8, 0, reason: '${card.id}.top not on 8px grid');
    expect(
      card.rect.width % 16,
      0,
      reason: '${card.id}.width not on 16px grid',
    );
    expect(
      card.rect.height % 8,
      0,
      reason: '${card.id}.height not on 8px grid',
    );
  }
}

void _assertWireContinuity(PositionedScene scene) {
  for (final wire in scene.wires) {
    expect(wire.segments, isNotEmpty, reason: '${wire.id} has no segments');
    for (var i = 0; i < wire.segments.length - 1; i++) {
      final gap = wire.segments[i].p3.distanceTo(wire.segments[i + 1].p0);
      expect(
        gap,
        lessThan(0.5),
        reason:
            'Discontinuous segments $i..${i + 1} on ${wire.id}: '
            '${wire.segments[i].p3} vs ${wire.segments[i + 1].p0}',
      );
    }
  }
}

List<Vec2> _sampleWirePoints(WireNoodle wire, {int stepsPerSegment = 24}) {
  final pts = <Vec2>[];
  for (final seg in wire.segments) {
    for (var i = 0; i <= stepsPerSegment; i++) {
      final p = seg.pointAt(i / stepsPerSegment);
      if (pts.isEmpty || pts.last.distanceTo(p) > 1e-4) {
        pts.add(p);
      }
    }
  }
  return pts;
}

bool _wireIntersectsRect(WireNoodle wire, Rect2D rect) {
  final pts = _sampleWirePoints(wire);
  for (var i = 0; i < pts.length - 1; i++) {
    if (_segmentIntersectsRect(pts[i], pts[i + 1], rect)) {
      return true;
    }
  }
  return false;
}

bool _segmentIntersectsRect(Vec2 a, Vec2 b, Rect2D rect) {
  if (_pointInRect(a, rect) || _pointInRect(b, rect)) return true;
  if (math.max(a.x, b.x) < rect.left ||
      math.min(a.x, b.x) > rect.right ||
      math.max(a.y, b.y) < rect.top ||
      math.min(a.y, b.y) > rect.bottom) {
    return false;
  }
  // Liang-Barsky slab intersection test.
  final dx = b.x - a.x;
  final dy = b.y - a.y;
  var t0 = 0.0;
  var t1 = 1.0;
  final checks = [
    (-dx, a.x - rect.left),
    (dx, rect.right - a.x),
    (-dy, a.y - rect.top),
    (dy, rect.bottom - a.y),
  ];
  for (final (p, q) in checks) {
    if (p.abs() < 1e-9) {
      if (q < 0) return false;
    } else {
      final t = q / p;
      if (p < 0) {
        if (t > t1) return false;
        if (t > t0) t0 = t;
      } else {
        if (t < t0) return false;
        if (t < t1) t1 = t;
      }
    }
  }
  return t0 <= t1;
}

bool _pointInRect(Vec2 p, Rect2D r) =>
    p.x >= r.left && p.x <= r.right && p.y >= r.top && p.y <= r.bottom;

/// Verifies no two distinct wires share overlapping collinear horizontal or
/// vertical corridor segments closer than [minSeparation].
void _assertNoCollinearOverlap(
  PositionedScene scene, {
  double minSeparation = 5.0,
}) {
  final horiz = <(String wireId, double y, double minX, double maxX)>[];
  final vert = <(String wireId, double x, double minY, double maxY)>[];

  for (final wire in scene.wires) {
    for (final seg in wire.segments) {
      final isLine =
          (seg.p0.y - seg.p3.y).abs() < 0.5 &&
          (seg.c1.y - seg.p0.y).abs() < 0.5 &&
          (seg.c2.y - seg.p0.y).abs() < 0.5;
      if (isLine && (seg.p3.x - seg.p0.x).abs() > 12.0) {
        horiz.add((
          wire.id,
          seg.p0.y,
          math.min(seg.p0.x, seg.p3.x),
          math.max(seg.p0.x, seg.p3.x),
        ));
      }
      final isVert =
          (seg.p0.x - seg.p3.x).abs() < 0.5 &&
          (seg.c1.x - seg.p0.x).abs() < 0.5 &&
          (seg.c2.x - seg.p0.x).abs() < 0.5;
      if (isVert && (seg.p3.y - seg.p0.y).abs() > 12.0) {
        vert.add((
          wire.id,
          seg.p0.x,
          math.min(seg.p0.y, seg.p3.y),
          math.max(seg.p0.y, seg.p3.y),
        ));
      }
    }
  }

  for (var i = 0; i < horiz.length; i++) {
    for (var j = i + 1; j < horiz.length; j++) {
      final a = horiz[i];
      final b = horiz[j];
      if (a.$1 == b.$1) continue;
      final overlap = math.min(a.$4, b.$4) - math.max(a.$3, b.$3);
      if (overlap > 8.0) {
        expect(
          (a.$2 - b.$2).abs(),
          greaterThanOrEqualTo(minSeparation),
          reason:
              'Horizontal tracks ${a.$1} (y=${a.$2}) and ${b.$1} (y=${b.$2}) '
              'overlap by ${overlap.toStringAsFixed(1)}px',
        );
      }
    }
  }

  for (var i = 0; i < vert.length; i++) {
    for (var j = i + 1; j < vert.length; j++) {
      final a = vert[i];
      final b = vert[j];
      if (a.$1 == b.$1) continue;
      final overlap = math.min(a.$4, b.$4) - math.max(a.$3, b.$3);
      if (overlap > 8.0) {
        expect(
          (a.$2 - b.$2).abs(),
          greaterThanOrEqualTo(minSeparation),
          reason:
              'Vertical tracks ${a.$1} (x=${a.$2}) and ${b.$1} (x=${b.$2}) '
              'overlap by ${overlap.toStringAsFixed(1)}px',
        );
      }
    }
  }
}
