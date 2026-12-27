import 'dart:io';

import 'package:hsm_diagram/hsm_diagram.dart';

const _workflowYaml = '''
machine: OrderFulfillment
initial: pending
states:
  pending:
    on:
      submit: { to: processing, entry: standard }
      expedite: { to: processing, entry: rush }
  processing:
    initial: picking
    entry: reserveInventory
    exit: releaseHold
    entryPoints:
      standard: picking
      rush:
        - { to: packing, guard: prePicked }
        - picking
    exitPoints:
      shipped: completed
      cancelled: { to: pending, action: notifyCustomer }
    states:
      picking:
        after:
          10m: { exit: cancelled }
        on:
          picked: packing
      packing:
        do: printShippingLabel
        on:
          dispatch: { exit: shipped }
          cancel: { exit: cancelled }
  completed:
    type: final
''';

void main() {
  final document = parseHsmYaml(_workflowYaml);
  final diagnostics = const HsmValidator().validate(document);
  if (diagnostics.isNotEmpty) {
    stderr.writeln('Validation issues:');
    for (final issue in diagnostics) {
      stderr.writeln('  - [${issue.severity.name}] ${issue.message}');
    }
    exitCode = 1;
    return;
  }

  const layouter = SceneLayouter();
  const encoder = SvgEncoder();

  for (final direction in LayoutDirection.values) {
    final scene = layouter.layout(document, direction: direction);
    final svg = encoder.encode(scene);
    stdout.writeln(
      '${scene.title ?? "Diagram"} (${direction.name}): '
      '${scene.cards.length} cards, '
      '${scene.wires.length} wires, '
      '${scene.canvas.width.toInt()}x${scene.canvas.height.toInt()}px '
      '(${svg.length} bytes SVG)',
    );
  }

  final lrSvg = encoder.encode(layouter.layout(document));
  final previewEnd = lrSvg.indexOf('\n');
  final headerLine = previewEnd < 0 ? lrSvg : lrSvg.substring(0, previewEnd);
  stdout.writeln('SVG header: $headerLine');
}
