import 'package:flutter/rendering.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart'
    show LiquidGlassSubpassBoundary;

/// Finds the nearest ancestor rendering [from] into an isolated filtered
/// subpass texture (such as Android stretch overscroll's `ImageFilterLayer` or
/// Theaver's `StaticTileCacheBoundary` / [LiquidGlassSubpassBoundary]), or
/// `null` when compositing directly into the window.
RenderObject? findBlurFilterSubpassAncestor(RenderObject from) {
  for (RenderObject? node = from.parent; node != null; node = node.parent) {
    if (node is LiquidGlassSubpassBoundary && node.isSubpassActive) {
      return node;
    }
    // ignore: invalid_use_of_protected_member
    if (node.layer is ImageFilterLayer) {
      return node;
    }
  }
  return null;
}

/// Returns the clip bounds imposed by [layer] in its parent's children space,
/// or `null` when [layer] does not clip.
Rect? blurLayerClipBounds(Layer layer) {
  if (layer is ClipRectLayer) {
    return layer.clipBehavior == Clip.none ? null : layer.clipRect;
  }
  if (layer is ClipRRectLayer) {
    return layer.clipBehavior == Clip.none ? null : layer.clipRRect?.outerRect;
  }
  if (layer is ClipPathLayer) {
    return layer.clipBehavior == Clip.none
        ? null
        : layer.clipPath?.getBounds();
  }
  return null;
}

/// Computes the intersected ancestor clip rect in surface logical coordinates,
/// matching the exact intermediate clip bounds Impeller sees for composed
/// backdrop shader passes.
Rect computeComposedPassClipInSurface({
  required Layer? ownClipLayer,
  required Rect localClip,
  required Matrix4 toSurface,
  required RenderObject? surfaceAncestor,
  required Size surfaceSize,
}) {
  final Rect rawInSurface = MatrixUtils.transformRect(toSurface, localClip);
  Rect cut = rawInSurface.intersect(Offset.zero & surfaceSize);

  if (ownClipLayer != null) {
    final Rect? ownBounds = blurLayerClipBounds(ownClipLayer);
    if (ownBounds != null) {
      // ignore: invalid_use_of_protected_member
      final Layer? until = surfaceAncestor?.layer;
      final List<ContainerLayer> chain = <ContainerLayer>[];
      bool capped = false;
      for (ContainerLayer? layer = ownClipLayer.parent;
          layer != null;
          layer = layer.parent) {
        if (identical(layer, until)) {
          capped = true;
          break;
        }
        chain.add(layer);
      }
      if (!capped && chain.isNotEmpty) {
        chain.removeLast();
      }
      final Matrix4 toTop = Matrix4.identity();
      Rect? ancestorClip;
      for (int i = chain.length - 1; i >= 0; i--) {
        final ContainerLayer layer = chain[i];
        final Rect? bounds = blurLayerClipBounds(layer);
        if (bounds != null) {
          final Rect inTop = MatrixUtils.transformRect(toTop, bounds);
          ancestorClip =
              ancestorClip == null ? inTop : ancestorClip.intersect(inTop);
        }
        layer.applyTransform(i > 0 ? chain[i - 1] : ownClipLayer, toTop);
      }
      if (ancestorClip != null) {
        final Offset inTopOrigin =
            MatrixUtils.transformRect(toTop, ownBounds).topLeft;
        final Offset inSurfaceOrigin = rawInSurface.topLeft;
        final Rect shifted = ancestorClip.shift(inSurfaceOrigin - inTopOrigin);
        cut = cut.intersect(shifted);
      }
    }
  }

  return cut.isEmpty ? rawInSurface : cut;
}
