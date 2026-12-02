# theav_blur

Universal high-performance blur library for Flutter on Impeller (with automatic Skia/Web and Power Saving fallbacks).

## Widgets

- `ProgressiveEdgeBlur` — 4-edge (`top`, `bottom`, `left`, `right`) progressive backdrop blur with variable radius, custom `Curve` LUT, built-in tint ramp, fixed-`ClipRect` uniform animation (`progress`), `BlurBatch`/`LiquidGlassBatch` integration, and optional `BlurAdaptivity`.
- `RadialProgressiveBlur` — radial focus vignette or center spotlight blur (backdrop or direct `blurChildDirectly` mode).
- `WidgetEdgeBlur` — single-pass progressive edge blur + alpha dissolve directly on any child widget (`ImageFilterLayer`, zero `BackdropFilter` readbacks).
- `ImageEdgeBlur` — single-quad `CustomPaint` shader directly sampling an `ImageProvider` (`ui.Image`) with progressive edge blur, alpha dissolve, and optional top scrim (zero `saveLayer`, zero `BackdropFilter`, Impeller + Skia/Web).
- `FrostedBlurSurface` — batched uniform frosted HUD surface with `matteFallbackColor` and Web/Skia `BackdropFilter.grouped` fallback.
- `AnimatedWidgetBlur` — direct widget blur for media spoilers with animated `progress` and spoiler-safe opaque fallback when blur is disabled.
- `BlurBatch` / `BlurBatch.exclude` — shares a single Impeller backdrop readback across non-overlapping blur widgets and interoperates with `LiquidGlassBatch`.
