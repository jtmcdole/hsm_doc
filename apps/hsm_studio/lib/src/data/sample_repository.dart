/// A curated `.hsm.yaml` example bundled with HSM Studio.
final class SamplePreset {
  /// Stable preset identifier.
  final String id;

  /// Human-readable display title.
  final String name;

  /// Short description of showcased statechart features.
  final String description;

  /// Raw `.hsm.yaml` source text.
  final String yaml;

  /// Creates a [SamplePreset].
  const SamplePreset({
    required this.id,
    required this.name,
    required this.description,
    required this.yaml,
  });
}

/// Repository supplying built-in `.hsm.yaml` statechart presets.
final class SampleRepository {
  /// Creates a [SampleRepository].
  const SampleRepository();

  /// Available built-in presets in display order.
  List<SamplePreset> listPresets() => _presets;

  /// Finds a preset by [id], falling back to the first preset if not found.
  SamplePreset findById(String id) {
    for (final preset in _presets) {
      if (preset.id == id) return preset;
    }
    return _presets.first;
  }

  static const _presets = <SamplePreset>[
    SamplePreset(
      id: 'deployment_workflow',
      name: 'DeploymentWorkflow (PSSM Ports & Parallel Barrier)',
      description: 'EntryPoint/ExitPoint chains, orthogonal parallel barrier, and corridor loopbacks.',
      yaml: '''machine: DeploymentWorkflow
initial: idle

states:
  idle:
    on:
      warmStart: { to: session, entry: warm }
      coldStart: { to: session, entry: cold }
      runPipeline: { to: pipeline, entry: fast }

  session:
    initial: fullInit
    entry: enterSession
    exit: exitSession
    entryPoints:
      warm: { to: ready, action: warmResume }
      cold:
        - { to: cachedInit, guard: hasWarmCache }
        - fullInit
    exitPoints:
      success: { to: pipeline, entry: fast }
      abort: { to: error, action: sessionAborted }
    states:
      cachedInit:
        on:
          runPipeline: ready
      fullInit:
        on:
          warmStart: ready
      ready:
        on:
          runPipeline: { exit: success }
          abort: { exit: abort }

  pipeline:
    type: parallel
    entry: enterPipeline
    exit: exitPipeline
    entryPoints:
      fast:
        - compileFast
        - testFast
    exitPoints:
      success: { to: deployed, guard: releaseApproved, action: promoteRelease }
      abort: { to: error, action: pipelineAborted }
    regions:
      buildRegion:
        initial: compileDefault
        states:
          compileDefault:
          compileFast:
            on:
              buildDone: { exit: success }
              abort: { exit: abort }
      testRegion:
        initial: testDefault
        states:
          testDefault:
          testFast:
            on:
              testsDone: { exit: success }
      telemetryRegion:
        initial: telemetryActive
        states:
          telemetryActive:

  deployed:
    on:
      reset: idle

  error:
    on:
      reset: idle
''',
    ),
    SamplePreset(
      id: 'media_session',
      name: 'MediaSession (History, Timers & Defer)',
      description: 'Lifecycle strip, shallow/deep history defaults, after timers, and internal handlers.',
      yaml: '''machine: MediaSession
initial: standby

states:
  standby:
    on:
      powerOn: { to: playback, history: shallow }
      resumeDeep: { to: playback, history: deep }

  playback:
    color: teal
    initial: buffering
    entry: openAudioDevice
    do: pollHeartbeat
    exit: closeAudioDevice
    defer: [syncQueue, refreshArt]
    shallowHistoryDefault: buffering
    deepHistoryDefault: { to: playing, action: restorePosition }
    on:
      ping: { guard: isHealthy, action: sendPong }
      softReset: { to: buffering, kind: local, action: logReset }
    after:
      30s: { to: standby, guard: '!pinned', action: onIdleTimeout, kind: external }
    states:
      buffering:
        after:
          2s: playing
        on:
          cancel: standby
      playing:
        on:
          pause: paused
          trackEnd: standby
      paused:
        on:
          resume: playing
          stop: standby
''',
    ),
    SamplePreset(
      id: 'order_pipeline',
      name: 'OrderPipeline (Choice, Junction, Fork & Join)',
      description: 'Pseudostate showcase with conditional branches, fork/join barrier, final, and terminate.',
      yaml: '''machine: OrderPipeline
initial: received

states:
  received:
    on:
      submit: validate

  validate:
    type: junction
    branches:
      - { guard: hasInventory, to: riskCheck }
    else: rejected

  riskCheck:
    type: choice
    branches:
      - { guard: lowRisk, to: dispatchFork }
    else: fraudHalt

  dispatchFork:
    type: fork
    targets:
      - chargeCard
      - reserveStock

  fulfillment:
    type: parallel
    regions:
      billing:
        initial: chargeCard
        states:
          chargeCard:
            completion: syncComplete
      warehouse:
        initial: reserveStock
        states:
          reserveStock:
            completion: syncComplete

  syncComplete:
    type: join
    else: { to: shipped, action: notifyCustomer }

  shipped:
    type: finish

  rejected:
    on:
      retry: received

  fraudHalt:
    type: terminate
''',
    ),
  ];
}
