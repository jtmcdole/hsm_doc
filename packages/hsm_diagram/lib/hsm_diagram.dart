/// Pure-Dart statechart YAML AST, Blender-style layout engine, S-curve
/// corridor router, and standalone SVG encoder.
library;

export 'src/layout/graph.dart'
    show DiagramGraph, EntryBranchSpec, GraphEdge, HandlerSpec;
export 'src/layout/layouter.dart' show SceneLayouter;
export 'src/layout/metrics.dart' show LayoutMetrics;
export 'src/layout/ranker.dart' show RankEdge, RankLayout, computeRankLayout;
export 'src/model/document.dart'
    show
        AfterSpec,
        BorderSpec,
        EdgeKind,
        HistoryDefaultSpec,
        HistoryKind,
        HsmDocument,
        LayoutDirection,
        LayoutDirectionConverter,
        NodeKind,
        NodeKindConverter,
        StateNode,
        TransitionSpec;
export 'src/model/parser.dart' show HsmParseException, parseHsmYaml;
export 'src/model/source_span_index.dart'
    show
        SourceKeys,
        SourceSpanIndex,
        SourceSpanRange,
        SymbolNamespace,
        SymbolOccurrence;
export 'src/model/validator.dart'
    show Diagnostic, DiagnosticSeverity, HsmValidator;
export 'src/routing/router.dart'
    show CorridorPlan, RouteObstacle, RouteRequest, WireRouter;
export 'src/routing/tb_router.dart' show TbCorridorPlan, TbWireRouter;
export 'src/routing/tracks.dart'
    show TrackAssignment, TrackInterval, assignTracks;
export 'src/scene/geometry.dart'
    show
        CubicSegment,
        Rect2D,
        TrimmedWireArrow,
        Vec2,
        buildTrimmedWireArrow,
        trimSegmentsEnd;
export 'src/scene/palette.dart' show ScenePalette;
export 'src/scene/scene.dart'
    show
        BorderPortPill,
        CardBox,
        EntrySubRow,
        HandlerRow,
        LifecycleKind,
        LifecycleRow,
        PositionedScene,
        RegionBand,
        SceneCanvas,
        SocketPort,
        SocketShape,
        SocketSide,
        WireLabel,
        WireNoodle,
        WireStrokeStyle;
export 'src/scene/vector_icons.dart'
    show
        CloseCmd,
        CubicCmd,
        LineCmd,
        MoveCmd,
        VectorCirclePrimitive,
        VectorIconKind,
        VectorPathCmd,
        VectorPathPrimitive,
        VectorPrimitive,
        vectorIconPrimitives;
export 'src/svg/svg_encoder.dart' show SvgEncoder;
