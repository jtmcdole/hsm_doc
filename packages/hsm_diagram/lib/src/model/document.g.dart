// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'document.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

HsmDocument _$HsmDocumentFromJson(
  Map json,
) => $checkedCreate('HsmDocument', json, ($checkedConvert) {
  $checkKeys(
    json,
    allowedKeys: const [
      'machine',
      'events',
      'guards',
      'actions',
      'direction',
      'color',
      'initial',
      'initialAction',
      'entry',
      'do',
      'exit',
      'defer',
      'on',
      'after',
      'completion',
      'states',
      'regions',
    ],
  );
  final val = HsmDocument(
    machine: $checkedConvert('machine', (v) => v as String?),
    events: $checkedConvert(
      'events',
      (v) => (v as List<dynamic>?)?.map((e) => e as String).toList(),
    ),
    guards: $checkedConvert(
      'guards',
      (v) => (v as List<dynamic>?)?.map((e) => e as String).toList(),
    ),
    actions: $checkedConvert(
      'actions',
      (v) => (v as List<dynamic>?)?.map((e) => e as String).toList(),
    ),
    direction: $checkedConvert(
      'direction',
      (v) => v == null
          ? .lr
          : const LayoutDirectionConverter().fromJson(v as String?),
    ),
    color: $checkedConvert('color', (v) => v as String?),
    initial: $checkedConvert('initial', (v) => v as String?),
    initialAction: $checkedConvert('initialAction', (v) => v as String?),
    entry: $checkedConvert('entry', (v) => v as String?),
    doActivity: $checkedConvert('do', (v) => v as String?),
    exit: $checkedConvert('exit', (v) => v as String?),
    defer: $checkedConvert(
      'defer',
      (v) =>
          (v as List<dynamic>?)?.map((e) => e as String).toList() ?? const [],
    ),
    on: $checkedConvert(
      'on',
      (v) =>
          v == null ? const {} : const TransitionListMapConverter().fromJson(v),
    ),
    after: $checkedConvert(
      'after',
      (v) => v == null ? const [] : const AfterMapConverter().fromJson(v),
    ),
    completion: $checkedConvert(
      'completion',
      (v) => v == null ? const [] : const TransitionListConverter().fromJson(v),
    ),
    states: $checkedConvert(
      'states',
      (v) => v == null ? const {} : const StateMapConverter().fromJson(v),
    ),
    regions: $checkedConvert(
      'regions',
      (v) => v == null ? const {} : const StateMapConverter().fromJson(v),
    ),
  );
  return val;
}, fieldKeyMap: const {'doActivity': 'do'});

Map<String, dynamic> _$HsmDocumentToJson(HsmDocument instance) =>
    <String, dynamic>{
      'machine': instance.machine,
      'events': instance.events,
      'guards': instance.guards,
      'actions': instance.actions,
      'direction': const LayoutDirectionConverter().toJson(instance.direction),
      'color': instance.color,
      'initial': instance.initial,
      'initialAction': instance.initialAction,
      'entry': instance.entry,
      'do': instance.doActivity,
      'exit': instance.exit,
      'defer': instance.defer,
      'on': const TransitionListMapConverter().toJson(instance.on),
      'after': const AfterMapConverter().toJson(instance.after),
      'completion': const TransitionListConverter().toJson(instance.completion),
      'states': const StateMapConverter().toJson(instance.states),
      'regions': const StateMapConverter().toJson(instance.regions),
    };

StateNode _$StateNodeFromJson(Map json) => $checkedCreate('StateNode', json, (
  $checkedConvert,
) {
  $checkKeys(
    json,
    allowedKeys: const [
      'type',
      'label',
      'color',
      'collapsed',
      'initial',
      'initialAction',
      'shallowHistoryDefault',
      'deepHistoryDefault',
      'entry',
      'do',
      'exit',
      'defer',
      'entryPoints',
      'exitPoints',
      'on',
      'after',
      'completion',
      'branches',
      'else',
      'targets',
      'states',
      'regions',
    ],
  );
  final val = StateNode(
    type: $checkedConvert(
      'type',
      (v) => const NodeKindConverter().fromJson(v as String?),
    ),
    label: $checkedConvert('label', (v) => v as String?),
    color: $checkedConvert('color', (v) => v as String?),
    collapsed: $checkedConvert('collapsed', (v) => v as bool? ?? false),
    initial: $checkedConvert('initial', (v) => v as String?),
    initialAction: $checkedConvert('initialAction', (v) => v as String?),
    shallowHistoryDefault: $checkedConvert(
      'shallowHistoryDefault',
      (v) => const NullableHistoryDefaultConverter().fromJson(v),
    ),
    deepHistoryDefault: $checkedConvert(
      'deepHistoryDefault',
      (v) => const NullableHistoryDefaultConverter().fromJson(v),
    ),
    entry: $checkedConvert('entry', (v) => v as String?),
    doActivity: $checkedConvert('do', (v) => v as String?),
    exit: $checkedConvert('exit', (v) => v as String?),
    defer: $checkedConvert(
      'defer',
      (v) =>
          (v as List<dynamic>?)?.map((e) => e as String).toList() ?? const [],
    ),
    entryPoints: $checkedConvert(
      'entryPoints',
      (v) => v == null ? const {} : const BorderMapConverter().fromJson(v),
    ),
    exitPoints: $checkedConvert(
      'exitPoints',
      (v) => v == null ? const {} : const BorderMapConverter().fromJson(v),
    ),
    on: $checkedConvert(
      'on',
      (v) =>
          v == null ? const {} : const TransitionListMapConverter().fromJson(v),
    ),
    after: $checkedConvert(
      'after',
      (v) => v == null ? const [] : const AfterMapConverter().fromJson(v),
    ),
    completion: $checkedConvert(
      'completion',
      (v) => v == null ? const [] : const TransitionListConverter().fromJson(v),
    ),
    branches: $checkedConvert(
      'branches',
      (v) => v == null ? const [] : const TransitionListConverter().fromJson(v),
    ),
    elseBranch: $checkedConvert(
      'else',
      (v) => const NullableTransitionConverter().fromJson(v),
    ),
    targets: $checkedConvert(
      'targets',
      (v) => v == null ? const [] : const TransitionListConverter().fromJson(v),
    ),
    states: $checkedConvert(
      'states',
      (v) => v == null ? const {} : const StateMapConverter().fromJson(v),
    ),
    regions: $checkedConvert(
      'regions',
      (v) => v == null ? const {} : const StateMapConverter().fromJson(v),
    ),
  );
  return val;
}, fieldKeyMap: const {'doActivity': 'do', 'elseBranch': 'else'});

Map<String, dynamic> _$StateNodeToJson(StateNode instance) => <String, dynamic>{
  'type': const NodeKindConverter().toJson(instance.type),
  'label': instance.label,
  'color': instance.color,
  'collapsed': instance.collapsed,
  'initial': instance.initial,
  'initialAction': instance.initialAction,
  'shallowHistoryDefault': const NullableHistoryDefaultConverter().toJson(
    instance.shallowHistoryDefault,
  ),
  'deepHistoryDefault': const NullableHistoryDefaultConverter().toJson(
    instance.deepHistoryDefault,
  ),
  'entry': instance.entry,
  'do': instance.doActivity,
  'exit': instance.exit,
  'defer': instance.defer,
  'entryPoints': const BorderMapConverter().toJson(instance.entryPoints),
  'exitPoints': const BorderMapConverter().toJson(instance.exitPoints),
  'on': const TransitionListMapConverter().toJson(instance.on),
  'after': const AfterMapConverter().toJson(instance.after),
  'completion': const TransitionListConverter().toJson(instance.completion),
  'branches': const TransitionListConverter().toJson(instance.branches),
  'else': const NullableTransitionConverter().toJson(instance.elseBranch),
  'targets': const TransitionListConverter().toJson(instance.targets),
  'states': const StateMapConverter().toJson(instance.states),
  'regions': const StateMapConverter().toJson(instance.regions),
};

TransitionSpec _$TransitionSpecFromJson(Map json) =>
    $checkedCreate('TransitionSpec', json, ($checkedConvert) {
      $checkKeys(
        json,
        allowedKeys: const [
          'to',
          'entry',
          'exit',
          'owner',
          'guard',
          'action',
          'kind',
          'history',
        ],
      );
      final val = TransitionSpec(
        to: $checkedConvert('to', (v) => v as String?),
        entry: $checkedConvert('entry', (v) => v as String?),
        exit: $checkedConvert('exit', (v) => v as String?),
        owner: $checkedConvert('owner', (v) => v as String?),
        guard: $checkedConvert('guard', (v) => v as String?),
        action: $checkedConvert('action', (v) => v as String?),
        kind: $checkedConvert(
          'kind',
          (v) => $enumDecodeNullable(_$EdgeKindEnumMap, v) ?? .local,
        ),
        history: $checkedConvert(
          'history',
          (v) => $enumDecodeNullable(_$HistoryKindEnumMap, v) ?? .none,
        ),
      );
      return val;
    });

Map<String, dynamic> _$TransitionSpecToJson(TransitionSpec instance) =>
    <String, dynamic>{
      'to': instance.to,
      'entry': instance.entry,
      'exit': instance.exit,
      'owner': instance.owner,
      'guard': instance.guard,
      'action': instance.action,
      'kind': _$EdgeKindEnumMap[instance.kind]!,
      'history': _$HistoryKindEnumMap[instance.history]!,
    };

const _$EdgeKindEnumMap = {
  EdgeKind.local: 'local',
  EdgeKind.external: 'external',
};

const _$HistoryKindEnumMap = {
  HistoryKind.none: 'none',
  HistoryKind.shallow: 'shallow',
  HistoryKind.deep: 'deep',
};

HistoryDefaultSpec _$HistoryDefaultSpecFromJson(Map json) =>
    $checkedCreate('HistoryDefaultSpec', json, ($checkedConvert) {
      $checkKeys(json, allowedKeys: const ['to', 'entry', 'action']);
      final val = HistoryDefaultSpec(
        to: $checkedConvert('to', (v) => v as String),
        entry: $checkedConvert('entry', (v) => v as String?),
        action: $checkedConvert('action', (v) => v as String?),
      );
      return val;
    });

Map<String, dynamic> _$HistoryDefaultSpecToJson(HistoryDefaultSpec instance) =>
    <String, dynamic>{
      'to': instance.to,
      'entry': instance.entry,
      'action': instance.action,
    };

const _$NodeKindEnumMap = {
  NodeKind.composite: 'composite',
  NodeKind.parallel: 'parallel',
  NodeKind.choice: 'choice',
  NodeKind.junction: 'junction',
  NodeKind.fork: 'fork',
  NodeKind.join: 'join',
  NodeKind.finish: 'finish',
  NodeKind.terminate: 'terminate',
};

const _$LayoutDirectionEnumMap = {
  LayoutDirection.lr: 'lr',
  LayoutDirection.tb: 'tb',
};
