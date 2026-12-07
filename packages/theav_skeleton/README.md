# theav_skeleton

Universal high-performance skeleton loading library for Flutter (Theaver).

## Highlights
- **World-space synchronized shimmer** (`RenderSkeletonBone` + `ui.Gradient.linear`) — zero `ShaderMask`/`saveLayer` allocations, safe over Liquid Glass / BackdropFilter, Impeller + Skia + Web compatible.
- **Single-ticker `SkeletonScope`** — one `AnimationController` per loading subtree regardless of how many bones are on screen, and zero tickers when static or under reduced-motion / power-saving mode.
- **Hybrid API** — zero-overhead primitives & layout presets (`SkeletonBox`, `SkeletonCircle`, `SkeletonPill`, `SkeletonText`, `SkeletonListTile`, `SkeletonCardGroup`, `SkeletonProfileHeader`, `SkeletonMediaGrid`) alongside `TheavSkeleton(loading: ..., child: ...)` with anti-flash `showDelay`, smooth cross-fade, and `SkeletonLeaf` / `SkeletonIgnore` / `SkeletonSwap` markers.
