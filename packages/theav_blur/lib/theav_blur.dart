/// Universal high-performance progressive, edge, radial, widget, image, and
/// frosted backdrop blur library for Flutter (Impeller + Skia/Web fallback)
/// with seamless `LiquidGlassBatch` and `BlurBatch` readback sharing.
library;

export 'src/core/blur_adaptivity.dart'
    show
        BlurAdaptivity,
        computeMeanPerceptualLightnessRgba,
        computePerceptualLightnessFromSrgb8;
export 'src/core/blur_batch.dart'
    show BlurBatch, BlurBatchScope, theavAllocateBlurBackdropId;
export 'src/core/blur_config.dart' show BlurConfig, BlurQuality;
export 'src/core/blur_mask.dart'
    show BlurCurveLut, BlurEdge, BlurMaskMode, BlurPassSpec, BlurShaderUniforms;
export 'src/core/blur_shaders.dart' show BlurShaders;
export 'src/render/render_backdrop_blur.dart'
    show RenderTheavBackdropBlur, TheavBackdropBlurBox, TheavBackdropBlurLayer;
export 'src/render/render_widget_blur.dart'
    show RenderTheavWidgetBlur, TheavSkiaWidgetBlurLayer, TheavWidgetBlurBox;
export 'src/widgets/animated_widget_blur.dart' show AnimatedWidgetBlur;
export 'src/widgets/frosted_blur_surface.dart' show FrostedBlurSurface;
export 'src/widgets/image_edge_blur.dart' show ImageEdgeBlur;
export 'src/widgets/progressive_edge_blur.dart' show ProgressiveEdgeBlur;
export 'src/widgets/radial_progressive_blur.dart' show RadialProgressiveBlur;
export 'src/widgets/widget_edge_blur.dart' show WidgetEdgeBlur;
