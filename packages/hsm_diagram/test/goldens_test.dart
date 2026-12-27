import 'dart:io';

import 'package:hsm_diagram/hsm_diagram.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _goldenNames = <String>[
  '01_transition_kinds',
  '02_choice_and_junction',
  '03_fork_and_join',
  '04_history_shallow_deep',
  '05_timers_and_completion',
  '06_composite_border_ports',
  '07_parallel_sync_barriers',
  '08_corridor_loopbacks',
  '09_deployment_workflow',
  '10_kitchen_sink',
  '11_corridor_loopbacks_tb',
  '12_deployment_workflow_tb',
  '13_fork_and_join_tb',
];

final _textElementPattern = RegExp(
  r'<text\b([^>]*)>([\s\S]*?)</text>',
  multiLine: true,
);
final _wireLabelRectPattern = RegExp(
  r'<g class="wire-label"[^>]*>\s*<rect\b([^>]*)/>',
  multiLine: true,
);
final _groupFillNonePattern = RegExp(r'<g\b[^>]*\bfill="none"');
final _tagStripPattern = RegExp(r'<[^>]+>');

void main() {
  final updateGoldens = Platform.environment['UPDATE_GOLDENS'] == '1';
  final fixturesDir = Directory(p.join('test', 'goldens'));
  final svgDir = Directory(p.join('test', 'goldens', 'svg'));

  group('10-Golden SVG Suite', () {
    for (final name in _goldenNames) {
      test(
        '$name validates cleanly, has visible text, no card overlap, and matches SVG golden',
        () {
          final yamlFile = File(p.join(fixturesDir.path, '$name.hsm.yaml'));
          expect(
            yamlFile.existsSync(),
            isTrue,
            reason: 'Missing ${yamlFile.path}',
          );

          final doc = parseHsmYaml(
            yamlFile.readAsStringSync(),
            sourceUrl: yamlFile.uri,
          );
          final diagnostics = const HsmValidator().validate(doc);
          expect(
            diagnostics,
            isEmpty,
            reason: 'Validation failed for $name: $diagnostics',
          );

          final scene = const SceneLayouter().layout(doc);
          expect(scene.cards, isNotEmpty);

          // Assert zero overlapping sibling CardBox rects at every depth and
          // 8px/16px grid snapping on all card origins and dimensions.
          _assertNoOverlappingSiblingCards(doc, scene, name);
          for (final card in scene.cards) {
            expect(
              card.rect.left % 16,
              closeTo(0, 1e-6),
              reason:
                  '$name: card "${card.id}" left ${card.rect.left} not 16px-snapped',
            );
            expect(
              card.rect.top % 8,
              closeTo(0, 1e-6),
              reason:
                  '$name: card "${card.id}" top ${card.rect.top} not 8px-snapped',
            );
            expect(
              card.rect.width % 16,
              closeTo(0, 1e-6),
              reason:
                  '$name: card "${card.id}" width ${card.rect.width} not 16px-snapped',
            );
            expect(
              card.rect.height % 8,
              closeTo(0, 1e-6),
              reason:
                  '$name: card "${card.id}" height ${card.rect.height} not 8px-snapped',
            );
          }

          final svg = const SvgEncoder().encode(scene);
          expect(svg, startsWith('<svg xmlns="http://www.w3.org/2000/svg"'));
          expect(svg, endsWith('</svg>\n'));
          expect(
            svg,
            isNot(contains('▼')),
            reason: '$name SVG should not contain ▼ header chevron prefix',
          );

          // Requirement 1: Never inherit fill="none" on <g>, and every <text>
          // must carry non-empty content, explicit non-none fill, and font-family.
          expect(
            _groupFillNonePattern.hasMatch(svg),
            isFalse,
            reason: '$name SVG contains <g ... fill="none">',
          );
          final textMatches = [..._textElementPattern.allMatches(svg)];
          expect(
            textMatches,
            isNotEmpty,
            reason: '$name SVG emitted zero <text> nodes',
          );
          for (final match in textMatches) {
            final attrs = match.group(1)!;
            final body = match
                .group(2)!
                .replaceAll(_tagStripPattern, '')
                .trim();
            expect(body, isNotEmpty, reason: 'Empty <text> in $name');
            expect(
              attrs,
              contains('fill="'),
              reason: 'Missing fill on <text> in $name',
            );
            expect(
              attrs,
              isNot(contains('fill="none"')),
              reason: 'Invisible fill="none" on <text> in $name',
            );
            expect(
              attrs,
              contains('font-family="'),
              reason: 'Missing font-family on <text> in $name',
            );
          }

          // Requirement 2: Every mid-wire label pill uses opaque #212327 fill.
          for (final match in _wireLabelRectPattern.allMatches(svg)) {
            final attrs = match.group(1)!;
            expect(
              attrs,
              contains('fill="#212327"'),
              reason: 'Wire label pill not opaque #212327 in $name',
            );
            expect(
              attrs,
              isNot(contains('fill-opacity')),
              reason: 'Wire label pill should be 100% opaque in $name',
            );
          }

          final goldenFile = File(p.join(svgDir.path, '$name.svg'));
          if (updateGoldens || !goldenFile.existsSync()) {
            svgDir.createSync(recursive: true);
            goldenFile.writeAsStringSync(svg);
          } else {
            expect(
              svg,
              goldenFile.readAsStringSync(),
              reason:
                  'SVG golden mismatch for $name. Run with UPDATE_GOLDENS=1 if '
                  'visual changes were intentional.',
            );
          }
        },
      );
    }
  });
}

void _assertNoOverlappingSiblingCards(
  HsmDocument doc,
  PositionedScene scene,
  String goldenName,
) {
  final graph = DiagramGraph.fromDocument(doc);
  final cardsById = {for (final c in scene.cards) c.id: c};
  for (final MapEntry(key: parentId, value: siblings)
      in graph.childrenByContainer.entries) {
    for (var i = 0; i < siblings.length; i++) {
      final a = cardsById[siblings[i]];
      if (a == null) continue;
      for (var j = i + 1; j < siblings.length; j++) {
        final b = cardsById[siblings[j]];
        if (b == null) continue;
        expect(
          a.rect.intersects(b.rect),
          isFalse,
          reason:
              '$goldenName: sibling cards "${a.id}" and "${b.id}" inside '
              '"$parentId" overlap (${a.rect} vs ${b.rect})',
        );
      }
    }
  }
}
