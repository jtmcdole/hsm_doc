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

/// Repository supplying all built-in golden `.hsm.yaml` statechart presets.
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
      name: 'DeploymentWorkflow',
      description:
          'PSSM EntryPoint/ExitPoint chains, parallel barrier, and corridor loopbacks.',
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
    color: green
    on:
      reset: idle

  error:
    color: red
    on:
      reset: idle
''',
    ),
    SamplePreset(
      id: 'kitchen_sink',
      name: 'KitchenSink',
      description:
          'All UML/PSSM pseudostates, history defaults, timers, border ports, and parallel sync.',
      yaml: '''machine: KitchenSink
initial: boot

states:
  boot:
    entry: initRuntime
    after:
      5s: { to: authGate, action: autoProbe, kind: external }
    on:
      login: { to: authGate, kind: external }
      resume: { to: workspace, history: shallow, kind: external }
      deepResume: { to: workspace, history: deep, kind: external }

  authGate:
    type: junction
    branches:
      - { guard: hasValidJwt, to: workspace, entry: warm }
    else: { to: workspace, entry: defStart }

  workspace:
    color: blue
    initial: idleMode
    entry: openWorkspace
    do: syncDaemon
    exit: closeWorkspace
    defer: [notify]
    shallowHistoryDefault: idleMode
    deepHistoryDefault: { to: editMode, action: reopenLast }
    entryPoints:
      defStart: default
      warm:
        - { to: editMode, guard: hasDraft }
        - idleMode
    exitPoints:
      submit: { to: riskCheck, action: packagePayload }
      cancel: { to: boot, action: discardDraft }
    on:
      heartbeat: { guard: online, action: sendAck }
      softReset: { to: idleMode, kind: local, action: clearSelection }
    states:
      idleMode:
        on:
          open: { to: editMode, kind: external }
      editMode:
        on:
          publish: { exit: submit }
          abort: { exit: cancel }

  riskCheck:
    type: choice
    branches:
      - { guard: lowRisk, to: dispatchFork }
    else: { to: panicStop, action: tripKillSwitch }

  dispatchFork:
    type: fork
    targets:
      - runChecks
      - stageFiles

  releaseCluster:
    type: parallel
    entryPoints:
      fast:
        - runChecks
        - stageFiles
    exitPoints:
      promoted: { to: done, guard: allGreen, action: swapProd }
      halt: { to: panicStop, action: rollback }
    regions:
      qaRegion:
        initial: runChecks
        states:
          runChecks:
            on:
              qaPass: { exit: promoted }
              qaFail: { exit: halt }
            completion: joinAll
      deployRegion:
        initial: stageFiles
        states:
          stageFiles:
            on:
              staged: { exit: promoted }
            completion: joinAll

  joinAll:
    type: join
    branches:
      - { guard: auditClean, to: done, action: finalizeAudit }
    else: { to: done, action: logFallback }

  done:
    type: final

  panicStop:
    type: terminate
''',
    ),
    SamplePreset(
      id: 'transition_kinds',
      name: 'TransitionKinds',
      description:
          'Internal, downward local, upward local, and external transitions with lifecycle strip.',
      yaml: '''machine: TransitionKinds
initial: active

states:
  active:
    initial: standby
    entry: initSession
    do: pollHeartbeat
    exit: closeSession
    defer: [refresh, sync]
    on:
      ping: { guard: isHealthy, action: sendPong }
      softReset: { to: standby, kind: local, action: logLocalDown }
      hardReset: { to: active, kind: external, action: logExternalSelf }
      shutdown: { to: offline, kind: external, action: disconnect }
    states:
      standby:
        on:
          arm: { to: armed, kind: external }
      armed:
        on:
          recenter: { to: active, kind: local, action: logLocalUp }
          disarm: { to: standby, kind: local }

  offline:
    on:
      boot: { to: active, kind: external }
''',
    ),
    SamplePreset(
      id: 'choice_and_junction',
      name: 'ChoiceAndJunction',
      description:
          'Dynamic choice branches vs. static chained junction pseudostates.',
      yaml: '''machine: ChoiceAndJunction
initial: intake

states:
  intake:
    on:
      evaluate: staticGate
      inspect: dynamicBranch

  staticGate:
    type: junction
    branches:
      - { guard: hasToken, to: tierCheck }
    else: { to: denied, action: logMissingToken }

  tierCheck:
    type: junction
    branches:
      - { guard: isPremium, to: expressLane, action: reserveVip }
    else: standardLane

  dynamicBranch:
    type: choice
    branches:
      - { guard: scoreHigh, to: expressLane }
      - { guard: scoreMedium, to: standardLane }
    else: { to: denied, action: flagLowScore }

  expressLane:
    color: teal
    on:
      done: intake

  standardLane:
    on:
      done: intake

  denied:
    color: red
    on:
      retry: intake
''',
    ),
    SamplePreset(
      id: 'fork_and_join',
      name: 'ForkAndJoin',
      description:
          'Fork into orthogonal parallel regions synchronizing at a guarded join barrier.',
      yaml: '''machine: ForkAndJoin
initial: queued

states:
  queued:
    on:
      dispatch: splitWork

  splitWork:
    type: fork
    targets:
      - compileArtifact
      - signArtifact

  processing:
    type: parallel
    regions:
      build:
        initial: compileArtifact
        states:
          compileArtifact:
            completion: syncBarrier
      security:
        initial: signArtifact
        states:
          signArtifact:
            completion: syncBarrier

  syncBarrier:
    type: join
    branches:
      - { guard: checksumsValid, to: published, action: pushRelease }
    else: { to: quarantined, action: alertSecOps }

  published:
    color: green
    on:
      nextJob: queued

  quarantined:
    color: red
    on:
      retry: queued
''',
    ),
    SamplePreset(
      id: 'history_shallow_deep',
      name: 'HistoryShallowDeep',
      description:
          'Shallow [H] and deep [H*] border history sockets with default fallback transitions.',
      yaml: '''machine: HistoryShallowDeep
initial: docked

states:
  docked:
    on:
      resumeShallow: { to: playback, history: shallow, kind: external }
      resumeDeep: { to: playback, history: deep, kind: external }
      freshStart: { to: playback, kind: external }

  playback:
    color: teal
    initial: buffering
    shallowHistoryDefault: buffering
    deepHistoryDefault: { to: streaming, action: seekSavedFrame }
    on:
      dock: { to: docked, kind: external }
    states:
      buffering:
        on:
          ready: { to: streaming, kind: external }
      streaming:
        initial: normalSpeed
        states:
          normalSpeed:
            on:
              fastForward: { to: scrubbing, kind: local }
          scrubbing:
            on:
              play: { to: normalSpeed, kind: local }
''',
    ),
    SamplePreset(
      id: 'parallel_sync_barriers',
      name: 'ParallelSyncBarriers',
      description:
          '3-region parallel state with default entry, fan-out entry, barrier exit, and preemptive exit.',
      yaml: '''machine: ParallelSyncBarriers
initial: standby

states:
  standby:
    on:
      launchDefault: { to: cluster, entry: bootAll, kind: external }
      launchFast: { to: cluster, entry: fast, kind: external }

  cluster:
    type: parallel
    entry: allocateNodes
    exit: releaseNodes
    entryPoints:
      bootAll: default
      fast:
        - buildFast
        - verifyFast
    exitPoints:
      synced: { to: live, guard: quorumMet, action: cutoverTraffic }
      abort: { to: rolledBack, action: drainCluster }
    regions:
      buildRegion:
        initial: buildCold
        states:
          buildCold:
          buildFast:
            on:
              buildOk: { exit: synced }
              failBuild: { exit: abort }
      verifyRegion:
        initial: verifyCold
        states:
          verifyCold:
          verifyFast:
            on:
              verifyOk: { exit: synced }
      metricsRegion:
        initial: sampling
        states:
          sampling:

  live:
    color: green
    on:
      retire: { to: standby, kind: external }

  rolledBack:
    color: red
    on:
      retry: { to: standby, kind: external }
''',
    ),
    SamplePreset(
      id: 'corridor_loopbacks',
      name: 'CorridorLoopbacks',
      description:
          'Skip-rank forward wires and multi-lane loopback corridors with ordered West intake bars.',
      yaml: '''machine: CorridorLoopbacks
initial: stage0

states:
  stage0:
    on:
      step: { to: stage1, kind: external }
      skipTwo: { to: stage2, kind: external }
      fastTrack: { to: stage3, kind: external }

  stage1:
    on:
      step: { to: stage2, kind: external }
      skipEnd: { to: stage3, kind: external }
      back0: { to: stage0, kind: external }

  stage2:
    on:
      step: { to: stage3, kind: external }
      back0: { to: stage0, kind: external }
      back1: { to: stage1, kind: external }

  stage3:
    on:
      resetAll: { to: stage0, kind: external }
      retryMid: { to: stage1, kind: external }
''',
    ),
  ];
}
