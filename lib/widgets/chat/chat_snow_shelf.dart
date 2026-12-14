import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';

import '../../services/power_saving_provider.dart';

class _ShelfRepaintNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

/// Geometry and 1D heightfield state for a single UI capsule shelf.
class SnowShelfState {
  SnowShelfState({
    required this.id,
    required Rect rect,
    required double cornerRadius,
    required this.active,
    this.zIndex = 0,
  })  : _rect = rect,
        _cornerRadius = cornerRadius,
        _bins = _computeBinCount(rect.width),
        heights = Float32List(_computeBinCount(rect.width)),
        displayHeights = Float32List(_computeBinCount(rect.width)),
        scratch = Float32List(_computeBinCount(rect.width));

  static const int _sparkleCapacity = 16;

  final String id;
  Rect _rect;
  double _cornerRadius;
  bool active;
  int zIndex;
  int _bins;
  Float32List heights;
  Float32List displayHeights;
  Float32List scratch;
  double warmth = 0.0;
  double morphCooldown = 0.0;

  // Live LiquidGlassFlex / TabBarSwell edge deltas in logical pixels.
  double deformLeft = 0.0;
  double deformTop = 0.0;
  double deformRight = 0.0;
  double deformBottom = 0.0;
  double _prevDeformLeft = 0.0;
  double _prevDeformTop = 0.0;
  double _prevDeformRight = 0.0;
  double _velLeft = 0.0;
  double _velTop = 0.0;
  double _velRight = 0.0;
  double _snapShedCooldown = 0.0;

  // Fixed ring buffer for recently settled surface sparkles (zero heap churn).
  final Float32List _spNormX = Float32List(_sparkleCapacity);
  final Float32List _spSize = Float32List(_sparkleCapacity);
  final Float32List _spAge = Float32List(_sparkleCapacity);
  final Float32List _spMaxAge = Float32List(_sparkleCapacity);
  final Float32List _spRot = Float32List(_sparkleCapacity);
  final Uint8List _spKind = Uint8List(_sparkleCapacity);
  int _spHead = 0;

  Rect get rect => _rect;
  double get cornerRadius => _cornerRadius;
  double get effectiveRadius =>
      math.min(_cornerRadius, math.min(_rect.width * 0.5, _rect.height * 0.5));
  int get bins => _bins;

  bool get isDeformed =>
      deformLeft.abs() > 0.04 ||
      deformTop.abs() > 0.04 ||
      deformRight.abs() > 0.04 ||
      deformBottom.abs() > 0.04;

  Rect get deformedRect => isDeformed
      ? Rect.fromLTRB(
          _rect.left - deformLeft,
          _rect.top - deformTop,
          _rect.right + deformRight,
          _rect.bottom + deformBottom,
        )
      : _rect;

  double get stretchScaleX =>
      (deformedRect.width / math.max(1.0, _rect.width)).clamp(0.55, 1.85);

  double get stretchScaleY =>
      (deformedRect.height / math.max(1.0, _rect.height)).clamp(0.55, 1.85);

  /// Snow volume conservation factor: stretching horizontally thins the snow cap.
  double get volumeHeightScale => isDeformed
      ? math.pow(stretchScaleX, -0.72).toDouble().clamp(0.68, 1.36)
      : 1.0;

  void resetDeform() {
    deformLeft = 0.0;
    deformTop = 0.0;
    deformRight = 0.0;
    deformBottom = 0.0;
    _prevDeformLeft = 0.0;
    _prevDeformTop = 0.0;
    _prevDeformRight = 0.0;
    _velLeft = 0.0;
    _velTop = 0.0;
    _velRight = 0.0;
    _snapShedCooldown = 0.0;
  }

  static int _computeBinCount(double width) =>
      (width / 3.0).round().clamp(16, 128);

  ({double archY, double retention}) archAt(double x) {
    final w = _rect.width;
    final h = _rect.height;
    final rEff = math.min(_cornerRadius, math.min(w * 0.5, h * 0.5));
    if (rEff <= 0.5) {
      return (archY: _rect.top, retention: 1.0);
    }
    final flatLeft = _rect.left + rEff;
    final flatRight = _rect.right - rEff;
    final double dx;
    if (x < flatLeft) {
      dx = flatLeft - x;
    } else if (x > flatRight) {
      dx = x - flatRight;
    } else {
      dx = 0.0;
    }
    final denom = math.max(1.0, rEff * 0.86);
    final ratio = dx / denom;
    final retention = (1.0 - ratio * ratio).clamp(0.0, 1.0);
    final archY = _rect.top + rEff - math.sqrt(math.max(0.0, rEff * rEff - dx * dx));
    return (archY: archY, retention: retention);
  }

  /// Elliptical deformed top arch tracking live [deformedRect] and stretched radii.
  ({double archY, double retention}) deformedArchAt(double x) {
    if (!isDeformed) return archAt(x);
    final dRect = deformedRect;
    final r0 = effectiveRadius;
    final rx = math.min(r0 * stretchScaleX, dRect.width * 0.5);
    final ry = math.min(r0 * stretchScaleY, dRect.height * 0.5);
    if (rx <= 0.5 || ry <= 0.5) {
      return (archY: dRect.top, retention: 1.0);
    }
    final flatLeft = dRect.left + rx;
    final flatRight = dRect.right - rx;
    final double dx;
    if (x < flatLeft) {
      dx = flatLeft - x;
    } else if (x > flatRight) {
      dx = x - flatRight;
    } else {
      dx = 0.0;
    }
    final u = (dx / math.max(0.5, rx)).clamp(0.0, 1.0);
    final denom = math.max(1.0, rx * 0.86);
    final ratio = dx / denom;
    final retention = (1.0 - ratio * ratio).clamp(0.0, 1.0);
    final archY = dRect.top + ry * (1.0 - math.sqrt(math.max(0.0, 1.0 - u * u)));
    return (archY: archY, retention: retention);
  }

  double binCenterX(int index) =>
      _rect.left + ((index + 0.5) / _bins) * _rect.width;

  double deformedBinCenterX(int index) {
    if (!isDeformed) return binCenterX(index);
    final d = deformedRect;
    return d.left + ((index + 0.5) / _bins) * d.width;
  }

  int binForX(double x) {
    if (_rect.width <= 0) return 0;
    final t = ((x - _rect.left) / _rect.width).clamp(0.0, 0.999999);
    return (t * _bins).floor().clamp(0, _bins - 1);
  }

  int deformedBinForX(double x) {
    if (!isDeformed) return binForX(x);
    final d = deformedRect;
    if (d.width <= 0) return 0;
    final t = ((x - d.left) / d.width).clamp(0.0, 0.999999);
    return (t * _bins).floor().clamp(0, _bins - 1);
  }

  double heightAt(double x) => heights[deformedBinForX(x)];

  double displayHeightAt(double x) => displayHeights[deformedBinForX(x)];

  void clear() {
    heights.fillRange(0, _bins, 0.0);
    displayHeights.fillRange(0, _bins, 0.0);
    _spMaxAge.fillRange(0, _sparkleCapacity, 0.0);
    warmth = 0.0;
    resetDeform();
  }

  /// Preserves world-X coordinates across capsule width morphs without rubber-stretching
  /// and attenuates snow by surface strain when the capsule expands or contracts.
  void remapToRect(
    Rect prevRect,
    Rect nextRect,
    double nextCornerRadius, {
    required double maxHeight,
  }) {
    _rect = nextRect;
    _cornerRadius = nextCornerRadius;

    final newBins = _computeBinCount(nextRect.width);
    final dw = (nextRect.width - prevRect.width).abs();
    if (dw < 0.8 && newBins == _bins) {
      return;
    }

    final keepRatio =
        (1.0 - (dw / math.max(24.0, prevRect.width)) * 1.35).clamp(0.0, 1.0);
    final nextH = Float32List(newBins);
    final nextDisp = Float32List(newBins);

    if (keepRatio > 0.01 && prevRect.width > 1.0 && nextRect.width > 1.0) {
      for (int i = 0; i < newBins; i++) {
        final bx = nextRect.left + ((i + 0.5) / newBins) * nextRect.width;
        if (bx <= prevRect.left + 1.0 || bx >= prevRect.right - 1.0) {
          nextH[i] = 0.0;
          nextDisp[i] = 0.0;
          continue;
        }
        final arch = archAt(bx);
        if (arch.retention <= 0.08) continue;

        final tOld = ((bx - prevRect.left) / prevRect.width).clamp(0.0, 1.0);
        final srcPos = tOld * _bins - 0.5;
        final i0 = srcPos.floor().clamp(0, _bins - 1);
        final i1 = (i0 + 1).clamp(0, _bins - 1);
        final frac = (srcPos - i0).clamp(0.0, 1.0);
        final cap = maxHeight * arch.retention;

        final sampledH = heights[i0] * (1.0 - frac) + heights[i1] * frac;
        final sampledDisp =
            displayHeights[i0] * (1.0 - frac) + displayHeights[i1] * frac;
        nextH[i] = (sampledH * keepRatio).clamp(0.0, cap);
        nextDisp[i] = (sampledDisp * keepRatio).clamp(0.0, cap);
      }
    }

    _bins = newBins;
    heights = nextH;
    displayHeights = nextDisp;
    scratch = Float32List(newBins);
  }

  void pushSparkle({
    required double normX,
    required double size,
    required double maxAge,
    required double rotation,
    required int kind,
  }) {
    final idx = _spHead;
    _spHead = (_spHead + 1) % _sparkleCapacity;
    _spNormX[idx] = normX.clamp(0.02, 0.98);
    _spSize[idx] = size;
    _spAge[idx] = 0.0;
    _spMaxAge[idx] = maxAge;
    _spRot[idx] = rotation;
    _spKind[idx] = kind;
  }
}

/// Foreground UI element geometry used to occlude background snow rims and landings.
class SnowOccluderState {
  final String id;
  RRect rrect;
  RRect? secondaryRRect;
  int zIndex;
  bool active;
  bool softBevel;

  SnowOccluderState({
    required this.id,
    required this.rrect,
    this.secondaryRRect,
    required this.zIndex,
    this.active = true,
    this.softBevel = true,
  });
}

/// Bridges live spring-driven `LiquidGlassMorph` two-blob geometry directly into
/// [ChatSnowMorphOccluder] without using a synthetic ease curve.
class ChatSnowMorphTracker extends ChangeNotifier {
  RRect? primaryBlob;
  RRect? secondaryBlob;
  bool isSettled = true;

  bool _notifyScheduled = false;
  bool _disposed = false;

  static bool _rrectDiffers(RRect? a, RRect? b) {
    if (identical(a, b)) return false;
    if (a == null || b == null) return true;
    return (a.left - b.left).abs() > 0.15 ||
        (a.top - b.top).abs() > 0.15 ||
        (a.right - b.right).abs() > 0.15 ||
        (a.bottom - b.bottom).abs() > 0.15 ||
        (a.tlRadiusX - b.tlRadiusX).abs() > 0.25;
  }

  void _notifySafe() {
    if (_disposed) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_notifyScheduled) return;
      _notifyScheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _notifyScheduled = false;
        if (!_disposed) {
          notifyListeners();
        }
      });
    } else {
      notifyListeners();
    }
  }

  /// Receives per-frame `(_dst, _src, settled)` telemetry from `LiquidGlassMorph`.
  void onMorphFrame(RRect primary, RRect? secondary, bool settled) {
    if (_disposed) return;
    final bool changed = isSettled != settled ||
        _rrectDiffers(primaryBlob, primary) ||
        _rrectDiffers(secondaryBlob, secondary);
    if (!changed) return;
    primaryBlob = primary;
    secondaryBlob = secondary;
    isSettled = settled;
    _notifySafe();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _DislodgedFlake {
  bool alive = false;
  double x = 0.0;
  double y = 0.0;
  double vx = 0.0;
  double vy = 0.0;
  double size = 2.0;
  double rotation = 0.0;
  double rotSpeed = 0.0;
  double age = 0.0;
  double maxLife = 0.8;
  int snowKind = 1;
  Color color = const Color(0xFFFFFFFF);
}

class _SnowEffectOwnerConfig {
  final double maxHeight;
  final bool shakeEnabled;
  final bool isDark;
  final List<Color> colors;

  const _SnowEffectOwnerConfig({
    required this.maxHeight,
    required this.shakeEnabled,
    required this.isDark,
    required this.colors,
  });
}

/// Manages static UI capsule shelves, 1D frost heightfields, melting, diffusion,
/// and dislodged micro-crystals within a single viewport scope.
class ChatSnowShelfController {
  static const int _maxShelves = 14;
  static const int _dislodgedPoolSize = 36;
  static final Object _legacyOwnerToken = Object();

  final ValueNotifier<bool> activeListenable = ValueNotifier<bool>(false);
  final _ShelfRepaintNotifier _repaintNotifier = _ShelfRepaintNotifier();

  Listenable get repaintListenable => _repaintNotifier;

  final Map<String, SnowShelfState> _shelves = <String, SnowShelfState>{};
  final Map<String, SnowOccluderState> _occluders =
      <String, SnowOccluderState>{};
  final Map<Object, _SnowEffectOwnerConfig> _effectOwners =
      <Object, _SnowEffectOwnerConfig>{};
  final List<SnowShelfState> _sortedShelves = <SnowShelfState>[];
  final List<_DislodgedFlake> _dislodgedPool = List<_DislodgedFlake>.generate(
    _dislodgedPoolSize,
    (_) => _DislodgedFlake(),
  );
  final math.Random _rng = math.Random();

  RenderBox? scopeRenderBox;
  bool _scopeEnabled = true;
  bool _orderDirty = false;
  bool _repaintScheduled = false;
  bool _activeSyncScheduled = false;
  bool _disposed = false;
  double _smoothAccSec = 0.0;

  void _notifyOrDeferRepaint() {
    if (_disposed) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_repaintScheduled) return;
      _repaintScheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _repaintScheduled = false;
        if (!_disposed && activeListenable.value) {
          _repaintNotifier.notify();
        }
      });
    } else {
      _repaintNotifier.notify();
    }
  }

  double maxHeight = 3.2;
  bool shakeEnabled = true;
  bool isDark = true;
  List<Color> colors = const [Color(0xFFFFFFFF), Color(0xFFE2EFFA)];

  bool get scopeEnabled => _scopeEnabled;

  set scopeEnabled(bool value) {
    if (_scopeEnabled == value) return;
    _scopeEnabled = value;
    _syncActiveFlagOrDefer();
  }

  void _applyLatestOwnerConfig() {
    if (_effectOwners.isEmpty) return;
    final cfg = _effectOwners.values.last;
    maxHeight = cfg.maxHeight;
    shakeEnabled = cfg.shakeEnabled;
    isDark = cfg.isDark;
    colors = cfg.colors;
  }

  void _syncActiveFlagOrDefer() {
    if (_disposed) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_activeSyncScheduled) return;
      _activeSyncScheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _activeSyncScheduled = false;
        if (!_disposed) {
          _commitActiveFlag();
        }
      });
    } else {
      _commitActiveFlag();
    }
  }

  void _commitActiveFlag() {
    if (_disposed) return;
    final next = _scopeEnabled && _effectOwners.isNotEmpty;
    if (activeListenable.value == next) {
      if (next) _repaintNotifier.notify();
      return;
    }
    if (!next) {
      for (final sh in _shelves.values) {
        sh.clear();
        sh.active = false;
      }
      _occluders.clear();
      for (final df in _dislodgedPool) {
        df.alive = false;
      }
      _orderDirty = true;
    }
    activeListenable.value = next;
    _repaintNotifier.notify();
  }

  /// Registers or updates an owning [ChatEffectParticlesView] instance.
  ///
  /// Keying by [owner] guarantees that disposing an old view (for example during a
  /// Classic <-> Liquid Glass mode switch in the same frame) never cancels an active
  /// sibling or replacement view on the same controller.
  void attachEffectOwner(
    Object owner, {
    required double maxHeight,
    required bool shakeEnabled,
    required bool isDark,
    required List<Color> colors,
  }) {
    if (_disposed) return;
    final resolvedColors = colors.isEmpty
        ? (isDark
            ? const [Color(0xFFFFFFFF), Color(0xFFE2EFFA)]
            : const [Color(0xFF5B7898), Color(0xFF7592B2)])
        : colors;
    _effectOwners[owner] = _SnowEffectOwnerConfig(
      maxHeight: maxHeight.clamp(1.2, 6.5),
      shakeEnabled: shakeEnabled,
      isDark: isDark,
      colors: resolvedColors,
    );
    _applyLatestOwnerConfig();
    _syncActiveFlagOrDefer();
  }

  /// Unregisters an owning [ChatEffectParticlesView] instance without disturbing other active owners.
  void detachEffectOwner(Object owner) {
    if (_disposed) return;
    final removed = _effectOwners.remove(owner);
    if (removed == null) return;
    _applyLatestOwnerConfig();
    _syncActiveFlagOrDefer();
  }

  /// Updates effect-driven accumulation settings (primarily for unit tests).
  void configureFromEffect({
    required bool active,
    required double maxHeight,
    required bool shakeEnabled,
    required bool isDark,
    required List<Color> colors,
  }) {
    if (active) {
      attachEffectOwner(
        _legacyOwnerToken,
        maxHeight: maxHeight,
        shakeEnabled: shakeEnabled,
        isDark: isDark,
        colors: colors,
      );
    } else {
      detachEffectOwner(_legacyOwnerToken);
    }
  }

  void _ensureSorted() {
    if (!_orderDirty) return;
    _orderDirty = false;
    _sortedShelves
      ..clear()
      ..addAll(_shelves.values.where((s) => s.active));
    _sortedShelves.sort((a, b) => a.deformedRect.top.compareTo(b.deformedRect.top));
  }

  /// Updates live tactile stretch / squeeze / swell edge deltas on [shelfId].
  void updateShelfDeform(String shelfId, LiquidGlassFlexDeform deform) {
    if (!activeListenable.value) return;
    final shelf = _shelves[shelfId];
    if (shelf == null || !shelf.active) return;

    final nextL = deform.isRest ? 0.0 : deform.left;
    final nextT = deform.isRest ? 0.0 : deform.top;
    final nextR = deform.isRest ? 0.0 : deform.right;
    final nextB = deform.isRest ? 0.0 : deform.bottom;

    final bool snappingRest = deform.isRest && shelf.isDeformed;
    final bool changed = snappingRest ||
        (shelf.deformLeft - nextL).abs() > 0.03 ||
        (shelf.deformTop - nextT).abs() > 0.03 ||
        (shelf.deformRight - nextR).abs() > 0.03 ||
        (shelf.deformBottom - nextB).abs() > 0.03;
    if (!changed) return;

    shelf.deformLeft = nextL;
    shelf.deformTop = nextT;
    shelf.deformRight = nextR;
    shelf.deformBottom = nextB;
    _notifyOrDeferRepaint();
  }

  /// Called from `RenderChatSnowShelf.paint` when shelf geometry mounts or shifts.
  void updateShelfGeometry(
    String shelfId, {
    required Rect rect,
    required double cornerRadius,
    int zIndex = 0,
  }) {
    if (!activeListenable.value) return;
    var shelf = _shelves[shelfId];
    if (shelf == null) {
      if (_shelves.length >= _maxShelves) return;
      shelf = SnowShelfState(
        id: shelfId,
        rect: rect,
        cornerRadius: cornerRadius,
        active: true,
        zIndex: zIndex,
      );
      _shelves[shelfId] = shelf;
      _orderDirty = true;
      _notifyOrDeferRepaint();
      return;
    }

    final prevRect = shelf._rect;
    final wasActive = shelf.active;
    final bool zChanged = shelf.zIndex != zIndex;
    shelf.zIndex = zIndex;
    shelf.active = true;

    if (!wasActive) {
      shelf.remapToRect(prevRect, rect, cornerRadius, maxHeight: maxHeight);
      shelf.clear();
      shelf.morphCooldown = 0.42;
      _orderDirty = true;
      _notifyOrDeferRepaint();
      return;
    }

    final dy = rect.top - prevRect.top;
    final dw = (rect.width - prevRect.width).abs();
    final dx = (rect.left - prevRect.left).abs();
    final dh = (rect.height - prevRect.height).abs();
    if (!zChanged &&
        dy.abs() < 0.05 &&
        dw < 0.05 &&
        dx < 0.05 &&
        dh < 0.05 &&
        (shelf._cornerRadius - cornerRadius).abs() < 0.05) {
      return;
    }

    if (dw > 36.0 || dh > 30.0) {
      if (shakeEnabled) {
        _shedFractionFromMotion(shelf, fraction: 1.0);
      }
      shelf.remapToRect(prevRect, rect, cornerRadius, maxHeight: maxHeight);
      shelf.clear();
      shelf.morphCooldown = 0.28;
    } else {
      if ((dw > 1.8 || dh > 1.8 || dy.abs() > 2.4) && shakeEnabled) {
        _shedFractionFromMotion(
          shelf,
          fraction: ((dw + dh + dy.abs()) / 24.0).clamp(0.14, 0.55),
        );
      }
      if (dw > 1.5 || dh > 1.5) {
        shelf.morphCooldown = math.max(shelf.morphCooldown, 0.16);
      }
      shelf.remapToRect(prevRect, rect, cornerRadius, maxHeight: maxHeight);
    }

    if (dy.abs() > 0.5) {
      _orderDirty = true;
    }
    _notifyOrDeferRepaint();
  }

  /// Signed Euclidean distance from `(px, py)` to [rr] (negative inside).
  static double _sdRRect(double px, double py, RRect rr) {
    final cx = (rr.left + rr.right) * 0.5;
    final cy = (rr.top + rr.bottom) * 0.5;
    final hx = rr.width * 0.5;
    final hy = rr.height * 0.5;
    if (hx <= 0.0 || hy <= 0.0) return 1e6;
    final r = math.min(rr.tlRadiusX, math.min(hx, hy));
    final qx = (px - cx).abs() - (hx - r);
    final qy = (py - cy).abs() - (hy - r);
    final outX = qx > 0.0 ? qx : 0.0;
    final outY = qy > 0.0 ? qy : 0.0;
    final outside = math.sqrt(outX * outX + outY * outY);
    final inside = math.min(math.max(qx, qy), 0.0);
    return outside + inside - r;
  }

  static double _minSdToBlobs(
    double px,
    double py,
    RRect primary,
    RRect? secondary,
  ) {
    final d1 = _sdRRect(px, py, primary);
    if (secondary == null) return d1;
    final d2 = _sdRRect(px, py, secondary);
    return d1 < d2 ? d1 : d2;
  }

  static bool _rrectsDiffer(RRect? a, RRect? b) {
    if (identical(a, b)) return false;
    if (a == null || b == null) return true;
    return (a.left - b.left).abs() > 0.25 ||
        (a.top - b.top).abs() > 0.25 ||
        (a.right - b.right).abs() > 0.25 ||
        (a.bottom - b.bottom).abs() > 0.25 ||
        (a.tlRadiusX - b.tlRadiusX).abs() > 0.25;
  }

  /// Registers or updates a foreground morphing panel / popup occluder so lower-Z
  /// snow rims beneath it are cleanly clipped out, optionally plowed aside, and
  /// blocked from catching snow.
  void updateOccluder(
    String occluderId, {
    required RRect rrect,
    RRect? secondaryRRect,
    int zIndex = 10,
    bool plowSnow = false,
    bool softBevel = true,
  }) {
    if (!activeListenable.value) return;
    final existing = _occluders[occluderId];
    final bool changed;
    if (existing == null) {
      _occluders[occluderId] = SnowOccluderState(
        id: occluderId,
        rrect: rrect,
        secondaryRRect: secondaryRRect,
        zIndex: zIndex,
        active: true,
        softBevel: softBevel,
      );
      changed = true;
    } else {
      changed = !existing.active ||
          existing.zIndex != zIndex ||
          existing.softBevel != softBevel ||
          _rrectsDiffer(existing.rrect, rrect) ||
          _rrectsDiffer(existing.secondaryRRect, secondaryRRect);
      existing.rrect = rrect;
      existing.secondaryRRect = secondaryRRect;
      existing.zIndex = zIndex;
      existing.softBevel = softBevel;
      existing.active = true;
    }

    if (changed) {
      if (plowSnow) {
        _plowShelvesUnderOccluder(rrect, secondaryRRect, zIndex);
      }
      _notifyOrDeferRepaint();
    }
  }

  void _plowShelvesUnderOccluder(
    RRect primary,
    RRect? secondary,
    int occluderZIndex,
  ) {
    _ensureSorted();
    final pBox = primary.outerRect.inflate(4.0);
    final sBox = secondary?.outerRect.inflate(4.0);

    for (int s = 0; s < _sortedShelves.length; s++) {
      final sh = _sortedShelves[s];
      if (!sh.active || sh.zIndex > occluderZIndex) continue;
      final dRect = sh.deformedRect;
      final overlapsPrimary = dRect.overlaps(pBox);
      final overlapsSecondary = sBox != null && dRect.overlaps(sBox);
      if (!overlapsPrimary && !overlapsSecondary) continue;

      int spawned = 0;
      final double pushCenter = primary.center.dx;
      for (int i = 0; i < sh.bins; i++) {
        final bx = sh.deformedBinCenterX(i);
        final arch = sh.deformedArchAt(bx);
        final sd = _minSdToBlobs(bx, arch.archY, primary, secondary);
        if (sd <= 0.5) {
          final prevH = sh.heights[i];
          if (prevH > 0.02) {
            if (shakeEnabled &&
                prevH > 0.28 &&
                spawned < 5 &&
                _rng.nextDouble() < 0.45) {
              final double dirX = bx >= pushCenter ? 1.0 : -1.0;
              _spawnDislodgedFlake(
                x: bx,
                y: arch.archY - prevH * 0.5,
                vx: dirX * (16.0 + _rng.nextDouble() * 22.0),
                vy: -(6.0 + _rng.nextDouble() * 14.0),
                size: 1.5 + _rng.nextDouble() * 1.5,
                snowKind: _rng.nextBool() ? 1 : 0,
              );
              spawned++;
            }
            sh.heights[i] = 0.0;
            sh.displayHeights[i] = math.min(sh.displayHeights[i], prevH * 0.18);
          }
        }
      }
    }
  }

  /// Deactivates a foreground occluder when its morphing panel closes or unmounts.
  void deactivateOccluder(String occluderId) {
    final existing = _occluders[occluderId];
    if (existing == null || !existing.active) return;
    existing.active = false;
    existing.secondaryRRect = null;
    _notifyOrDeferRepaint();
  }

  double _contactBevelFactor(SnowShelfState sh, double bx, double archY) {
    double minSd = 1e6;
    for (final occ in _occluders.values) {
      if (!occ.active || !occ.softBevel || occ.zIndex < sh.zIndex) continue;
      final d = _minSdToBlobs(bx, archY, occ.rrect, occ.secondaryRRect);
      if (d < minSd) minSd = d;
    }
    for (int i = 0; i < _sortedShelves.length; i++) {
      final other = _sortedShelves[i];
      if (identical(other, sh) || !other.active || other.zIndex <= sh.zIndex) {
        continue;
      }
      final oRect = other.deformedRect;
      final r = math.min(
        other.effectiveRadius * other.stretchScaleX,
        math.min(oRect.width * 0.5, oRect.height * 0.5),
      );
      final d = _sdRRect(
        bx,
        archY,
        RRect.fromRectAndRadius(oRect, Radius.circular(r)),
      );
      if (d < minSd) minSd = d;
    }
    if (minSd >= 6.5) return 1.0;
    if (minSd <= 0.0) return 0.0;
    final u = (minSd / 6.5).clamp(0.0, 1.0);
    return u * u * (3.0 - 2.0 * u);
  }

  bool _isPointOccludedForShelf(SnowShelfState shelf, double x, double y) {
    final pt = Offset(x, y);
    for (final occ in _occluders.values) {
      if (!occ.active || occ.zIndex < shelf.zIndex) continue;
      if (occ.rrect.contains(pt) || (occ.secondaryRRect?.contains(pt) ?? false)) {
        return true;
      }
    }
    for (int i = 0; i < _sortedShelves.length; i++) {
      final other = _sortedShelves[i];
      if (identical(other, shelf) || !other.active) continue;
      if (other.zIndex <= shelf.zIndex) continue;
      final oRect = other.deformedRect;
      final r = math.min(
        other.effectiveRadius * other.stretchScaleX,
        math.min(oRect.width * 0.5, oRect.height * 0.5),
      );
      if (RRect.fromRectAndRadius(oRect, Radius.circular(r)).contains(pt)) {
        return true;
      }
    }
    return false;
  }

  void _shedFractionFromMotion(SnowShelfState shelf, {required double fraction}) {
    int spawned = 0;
    final step = math.max(1, shelf.bins ~/ 8);
    for (int i = 0; i < shelf.bins; i++) {
      final h = shelf.heights[i];
      if (h > 0.35 && i % step == 0 && spawned < 6 && _rng.nextDouble() < 0.65) {
        final bx = shelf.deformedBinCenterX(i);
        final arch = shelf.deformedArchAt(bx);
        _spawnDislodgedFlake(
          x: bx,
          y: arch.archY - h * 0.5,
          vx: (_rng.nextDouble() - 0.5) * 30.0,
          vy: -(6.0 + _rng.nextDouble() * 14.0),
          size: 1.6 + _rng.nextDouble() * 1.6,
          snowKind: _rng.nextBool() ? 1 : 0,
        );
        spawned++;
      }
      shelf.heights[i] = h * (1.0 - fraction);
    }
  }

  /// Deactivates a shelf when hidden/unmounted, cascading loose snow downward.
  void deactivateShelf(String shelfId) {
    final shelf = _shelves[shelfId];
    if (shelf == null || !shelf.active) return;

    if (activeListenable.value && shakeEnabled) {
      double peak = 0.0;
      for (int i = 0; i < shelf.bins; i++) {
        if (shelf.heights[i] > peak) peak = shelf.heights[i];
      }
      if (peak > 0.35) {
        int spawned = 0;
        final step = math.max(1, shelf.bins ~/ 10);
        int nextAllowedIdx = 0;
        for (int i = 0; i < shelf.bins && spawned < 10; i++) {
          if (i < nextAllowedIdx) continue;
          final h = shelf.heights[i];
          if (h < 0.25) continue;
          final bx = shelf.deformedBinCenterX(i);
          final arch = shelf.deformedArchAt(bx);
          _spawnDislodgedFlake(
            x: bx,
            y: arch.archY - h * 0.4,
            vx: (_rng.nextDouble() - 0.5) * 28.0,
            vy: -4.0 + _rng.nextDouble() * 14.0,
            size: 1.8 + _rng.nextDouble() * 1.8,
            snowKind: _rng.nextBool() ? 1 : 0,
          );
          spawned++;
          nextAllowedIdx = i + step;
        }
      }
    }

    shelf.clear();
    shelf.active = false;
    _orderDirty = true;
    _notifyOrDeferRepaint();
  }

  /// Checks whether a falling snowflake crosses the top arch of any active shelf.
  /// Shelves are checked top-to-bottom; [catchProbability] allows most flakes to
  /// pass grazing upper bars so lower capsules accumulate evenly.
  bool tryCatchSnowflake({
    required double x,
    required double prevY,
    required double nextY,
    required double size,
    required int snowKind,
    required Color color,
    double catchProbability = 1.0,
  }) {
    if (!activeListenable.value) return false;
    _ensureSorted();

    for (int s = 0; s < _sortedShelves.length; s++) {
      final shelf = _sortedShelves[s];
      if (shelf.morphCooldown > 0.0) continue;
      final r = shelf.deformedRect;
      if (x <= r.left + 2.0 || x >= r.right - 2.0) continue;
      if (nextY < r.top - 3.0 || prevY > r.top + r.height * 0.55) continue;

      final arch = shelf.deformedArchAt(x);
      if (arch.retention <= 0.08) continue;

      final idx = shelf.deformedBinForX(x);
      final surfaceY = arch.archY - shelf.heights[idx] * shelf.volumeHeightScale;
      if (prevY <= surfaceY + 2.5 && nextY >= surfaceY - 1.5) {
        if (_isPointOccludedForShelf(shelf, x, surfaceY)) continue;
        final localMaxH = maxHeight * arch.retention;
        final centerSat =
            (1.0 - shelf.heights[idx] / math.max(0.25, localMaxH)).clamp(0.0, 1.0);
        if (catchProbability < 0.999) {
          double shieldFactor = 1.0;
          for (int u = 0; u < s; u++) {
            final up = _sortedShelves[u].deformedRect;
            final gap = r.top - up.bottom;
            if (gap >= -4.0 &&
                gap <= 18.0 &&
                up.width >= r.width * 0.82 &&
                x >= up.left + 4.0 &&
                x <= up.right - 4.0) {
              shieldFactor = 0.15;
              break;
            }
          }
          final effectiveProb =
              (catchProbability * (0.15 + 0.85 * centerSat) * shieldFactor)
                  .clamp(0.0, 1.0);
          if (_rng.nextDouble() > effectiveProb) {
            continue;
          }
        }

        const weights = <double>[0.16, 0.46, 0.82, 1.00, 0.82, 0.46, 0.16];
        final scaleFactor = (maxHeight / 3.2).clamp(0.65, 2.0);
        final centerGain =
            (0.58 + size * 0.068) * scaleFactor * arch.retention;
        for (int k = -3; k <= 3; k++) {
          final bi = idx + k;
          if (bi < 0 || bi >= shelf.bins) continue;
          final binArch = shelf.deformedArchAt(shelf.deformedBinCenterX(bi));
          if (binArch.retention <= 0.05) continue;
          final localCap = maxHeight * binArch.retention;
          final cur = shelf.heights[bi];
          if (cur >= localCap) continue;
          final saturation = (1.0 - (cur / math.max(0.4, localCap)) * 0.62)
              .clamp(0.18, 1.0);
          final delta = centerGain * weights[k + 3] * saturation;
          shelf.heights[bi] = math.min(localCap, cur + delta);
        }

        final normX = ((x - r.left) / math.max(1.0, r.width)).clamp(0.02, 0.98);
        shelf.pushSparkle(
          normX: normX,
          size: (size * 0.42).clamp(1.3, 2.8),
          maxAge: 3.6 + _rng.nextDouble() * 2.8,
          rotation: _rng.nextDouble() * math.pi * 2.0,
          kind: snowKind,
        );
        return true;
      }
    }
    return false;
  }

  /// Shakes loose snow off [shelfId] into airborne micro-crystals (e.g. on tap or Send).
  void triggerImpulse(
    String shelfId, {
    double intensity = 0.65,
    double? localX,
  }) {
    if (!activeListenable.value || !shakeEnabled) return;
    final shelf = _shelves[shelfId];
    if (shelf == null || !shelf.active) return;

    double peak = 0.0;
    for (int i = 0; i < shelf.bins; i++) {
      if (shelf.heights[i] > peak) peak = shelf.heights[i];
    }
    if (peak <= 0.15) return;

    final int maxSpawn = (4 + (intensity * 6).round()).clamp(3, 10);
    int spawned = 0;
    final dRect = shelf.deformedRect;
    final double? targetGlobalX =
        localX != null ? (dRect.left + localX) : null;

    for (int i = 0; i < shelf.bins; i++) {
      final bx = shelf.deformedBinCenterX(i);
      double localFalloff = 1.0;
      if (targetGlobalX != null) {
        final dist = bx - targetGlobalX;
        localFalloff = 0.25 + 0.75 * math.exp(-(dist * dist) / (56.0 * 56.0));
      }
      final prev = shelf.heights[i];
      final removeRatio = (intensity * localFalloff).clamp(0.0, 0.78);
      if (prev > 0.35 &&
          spawned < maxSpawn &&
          _rng.nextDouble() < (0.28 * localFalloff)) {
        final arch = shelf.deformedArchAt(bx);
        _spawnDislodgedFlake(
          x: bx,
          y: arch.archY - prev * 0.55,
          vx: (_rng.nextDouble() - 0.5) * 38.0,
          vy: -(10.0 + _rng.nextDouble() * 24.0 * intensity),
          size: 1.7 + _rng.nextDouble() * 1.8,
          snowKind: _rng.nextBool() ? 1 : 2,
        );
        spawned++;
      }
      shelf.heights[i] = prev * (1.0 - removeRatio);
    }

    _notifyOrDeferRepaint();
  }

  /// Gently warms a shelf (e.g. during text typing) to accelerate snow melting.
  void notifyWarmth(String shelfId, {double amount = 0.22}) {
    if (!activeListenable.value) return;
    final shelf = _shelves[shelfId];
    if (shelf == null || !shelf.active) return;
    shelf.warmth = (shelf.warmth + amount).clamp(0.0, 1.0);
  }

  void _spawnDislodgedFlake({
    required double x,
    required double y,
    required double vx,
    required double vy,
    required double size,
    required int snowKind,
  }) {
    for (int i = 0; i < _dislodgedPool.length; i++) {
      final df = _dislodgedPool[i];
      if (!df.alive) {
        df.alive = true;
        df.x = x;
        df.y = y;
        df.vx = vx;
        df.vy = vy;
        df.size = size;
        df.rotation = _rng.nextDouble() * math.pi * 2.0;
        df.rotSpeed = (_rng.nextBool() ? 1.0 : -1.0) * (1.2 + _rng.nextDouble() * 2.2);
        df.age = 0.0;
        df.maxLife = 0.65 + _rng.nextDouble() * 0.50;
        df.snowKind = snowKind;
        df.color = colors[i % colors.length];
        return;
      }
    }
  }

  /// Advances melting, inertial snap-back shedding, periodic 3-tap smoothing,
  /// sparkles, and dislodged flakes.
  void stepSimulation(double dt) {
    if (!activeListenable.value) return;
    _ensureSorted();

    _smoothAccSec += dt;
    final bool doSmooth = _smoothAccSec >= 0.45;
    if (doSmooth) _smoothAccSec = 0.0;

    final double effDt = dt.clamp(1.0 / 240.0, 1.0 / 20.0);
    final double growMix = 1.0 - math.exp(-dt * 3.4);
    final double shrinkMix = 1.0 - math.exp(-dt * 15.0);
    final scaleFactor = (maxHeight / 3.2).clamp(0.65, 2.0);
    for (int s = 0; s < _sortedShelves.length; s++) {
      final shelf = _sortedShelves[s];
      shelf.morphCooldown = math.max(0.0, shelf.morphCooldown - dt);
      shelf._snapShedCooldown = math.max(0.0, shelf._snapShedCooldown - dt);

      // Edge velocity & acceleration from live LiquidGlassFlex / TabBarSwell.
      final double vL = (shelf.deformLeft - shelf._prevDeformLeft) / effDt;
      final double vR = (shelf.deformRight - shelf._prevDeformRight) / effDt;
      final double vT = (shelf.deformTop - shelf._prevDeformTop) / effDt;
      final double aL = (vL - shelf._velLeft).abs() / effDt;
      final double aR = (vR - shelf._velRight).abs() / effDt;
      final double aT = (vT - shelf._velTop).abs() / effDt;
      shelf._prevDeformLeft = shelf.deformLeft;
      shelf._prevDeformRight = shelf.deformRight;
      shelf._prevDeformTop = shelf.deformTop;
      shelf._velLeft = vL;
      shelf._velRight = vR;
      shelf._velTop = vT;

      if (shakeEnabled) {
        final double maxSpeed = math.max(vT.abs(), math.max(vL.abs(), vR.abs()));
        final double maxAccel = math.max(aT, math.max(aL, aR));
        if (maxSpeed > 95.0 && maxAccel > 1600.0) {
          final double shedImpulse =
              ((maxAccel - 1600.0) / 4500.0).clamp(0.0, 1.0) *
                  (effDt * 18.0).clamp(0.18, 1.0);
          final double wL = aL / maxAccel;
          final double wR = aR / maxAccel;
          final double wT = aT / maxAccel;
          int spawned = 0;
          final int maxIdx = math.max(1, shelf.bins - 1);
          final int stride = math.max(1, shelf.bins ~/ 8);
          for (int i = 0; i < shelf.bins; i++) {
            final curH = shelf.heights[i];
            if (curH <= 0.0) continue;
            final double norm = i / maxIdx;
            final double sideWeight = (0.35 +
                    0.65 * ((1.0 - norm) * wL + norm * wR + 0.5 * wT))
                .clamp(0.0, 1.25);
            final double dropFrac =
                (shedImpulse * sideWeight * 0.42).clamp(0.0, 0.38);
            if (curH > 0.30 &&
                shelf._snapShedCooldown <= 0.0 &&
                i % stride == 0 &&
                spawned < 5 &&
                _rng.nextDouble() < 0.72) {
              final bx = shelf.deformedBinCenterX(i);
              final arch = shelf.deformedArchAt(bx);
              final double edgeVx = (1.0 - norm) * (-vL) + norm * vR;
              _spawnDislodgedFlake(
                x: bx,
                y: arch.archY - curH * 0.5,
                vx: edgeVx * 0.45 + (_rng.nextDouble() - 0.5) * 26.0,
                vy: -(10.0 + vT.abs() * 0.35 + _rng.nextDouble() * 16.0),
                size: 1.6 + _rng.nextDouble() * 1.6,
                snowKind: _rng.nextBool() ? 1 : 0,
              );
              spawned++;
            }
            shelf.heights[i] = curH * (1.0 - dropFrac);
          }
          if (spawned > 0) {
            shelf._snapShedCooldown = 0.085;
          }
        }
      }

      final passiveMelt = 0.0011 * scaleFactor;
      final warmthMelt = 0.26 * shelf.warmth;
      shelf.warmth = math.max(0.0, shelf.warmth - 0.38 * dt);

      double peak = 0.0;
      for (int i = 0; i < shelf.bins; i++) {
        final cur = shelf.heights[i];
        if (cur > 0.0) {
          final extra =
              0.0010 * scaleFactor * (cur / math.max(0.5, maxHeight));
          final next = math.max(
            0.0,
            cur - (passiveMelt + warmthMelt + extra) * dt,
          );
          shelf.heights[i] = next;
          if (next > peak) peak = next;
        }
      }

      if (doSmooth && peak > 0.03) {
        for (int i = 0; i < shelf.bins; i++) {
          final l = i > 0 ? shelf.heights[i - 1] : 0.0;
          final c = shelf.heights[i];
          final r = i < shelf.bins - 1 ? shelf.heights[i + 1] : 0.0;
          final bx = shelf.deformedBinCenterX(i);
          final arch = shelf.deformedArchAt(bx);
          final keep = arch.retention > 0.08 ? 1.0 : 0.0;
          shelf.scratch[i] = (0.08 * l + 0.84 * c + 0.08 * r) * keep;
        }
        shelf.heights.setRange(0, shelf.bins, shelf.scratch);
      }

      for (int i = 0; i < shelf.bins; i++) {
        final target = shelf.heights[i];
        final disp = shelf.displayHeights[i];
        final mix = target >= disp ? growMix : shrinkMix;
        final nextDisp = disp + (target - disp) * mix;
        shelf.displayHeights[i] = nextDisp < 0.002 ? 0.0 : nextDisp;
      }

      for (int i = 0; i < SnowShelfState._sparkleCapacity; i++) {
        if (shelf._spMaxAge[i] > 0.0) {
          shelf._spAge[i] += dt;
          if (shelf._spAge[i] >= shelf._spMaxAge[i]) {
            shelf._spMaxAge[i] = 0.0;
          }
        }
      }
    }

    for (int i = 0; i < _dislodgedPool.length; i++) {
      final df = _dislodgedPool[i];
      if (!df.alive) continue;
      df.age += dt;
      if (df.age >= df.maxLife) {
        df.alive = false;
        continue;
      }
      final prevY = df.y;
      df.vy += 96.0 * dt;
      df.x += df.vx * dt;
      df.y += df.vy * dt;
      df.rotation += df.rotSpeed * dt;

      if (df.vy > 0.0 && df.age > 0.12) {
        if (tryCatchSnowflake(
          x: df.x,
          prevY: prevY,
          nextY: df.y,
          size: df.size,
          snowKind: df.snowKind,
          color: df.color,
        )) {
          df.alive = false;
        }
      }
    }

    _repaintNotifier.notify();
  }

  /// Registers a test/synthetic shelf directly (primarily for unit tests).
  @visibleForTesting
  void registerShelfForTest(
    String shelfId, {
    required Rect rect,
    double cornerRadius = 24.0,
    int zIndex = 0,
  }) {
    updateShelfGeometry(
      shelfId,
      rect: rect,
      cornerRadius: cornerRadius,
      zIndex: zIndex,
    );
  }

  @visibleForTesting
  int get activeShelfCount {
    int count = 0;
    for (final s in _shelves.values) {
      if (s.active) count++;
    }
    return count;
  }

  @visibleForTesting
  int get aliveDislodgedCount {
    int count = 0;
    for (final df in _dislodgedPool) {
      if (df.alive) count++;
    }
    return count;
  }

  @visibleForTesting
  double get totalAccumulatedMass {
    double sum = 0.0;
    for (final sh in _shelves.values) {
      if (!sh.active) continue;
      for (int i = 0; i < sh.bins; i++) {
        sum += sh.heights[i];
      }
    }
    return sum;
  }

  @visibleForTesting
  double shelfHeightAt(String shelfId, double x) {
    final sh = _shelves[shelfId];
    if (sh == null || !sh.active) return 0.0;
    return sh.heightAt(x);
  }

  @visibleForTesting
  double shelfDisplayHeightAt(String shelfId, double x) {
    final sh = _shelves[shelfId];
    if (sh == null || !sh.active) return 0.0;
    return sh.displayHeightAt(x);
  }

  @visibleForTesting
  Rect? shelfDeformedRectForTest(String shelfId) {
    final sh = _shelves[shelfId];
    if (sh == null || !sh.active) return null;
    return sh.deformedRect;
  }

  @visibleForTesting
  double shelfEffectivePaintedHeightAtForTest(String shelfId, double x) {
    final sh = _shelves[shelfId];
    if (sh == null || !sh.active) return 0.0;
    _ensureSorted();
    final idx = sh.deformedBinForX(x);
    final bx = sh.deformedBinCenterX(idx);
    final arch = sh.deformedArchAt(bx);
    if (arch.retention <= 0.06) return 0.0;
    return sh.displayHeights[idx] *
        sh.volumeHeightScale *
        _contactBevelFactor(sh, bx, arch.archY);
  }

  @visibleForTesting
  int activeSnowIslandCount(String shelfId) {
    final sh = _shelves[shelfId];
    if (sh == null || !sh.active) return 0;
    int islands = 0;
    bool inRun = false;
    for (int i = 0; i < sh.bins; i++) {
      final hasSnow =
          sh.displayHeights[i] > 0.045 && sh.archAt(sh.binCenterX(i)).retention > 0.06;
      if (hasSnow && !inRun) {
        islands++;
        inRun = true;
      } else if (!hasSnow) {
        inRun = false;
      }
    }
    return islands;
  }

  void dispose() {
    _disposed = true;
    activeListenable.dispose();
    _repaintNotifier.dispose();
  }
}

class _SnowShelfScopeInherited extends InheritedWidget {
  final ChatSnowShelfController controller;

  const _SnowShelfScopeInherited({
    required this.controller,
    required super.child,
  });

  @override
  bool updateShouldNotify(_SnowShelfScopeInherited oldWidget) =>
      !identical(oldWidget.controller, controller);
}

class _SnowShelfScopeBoundary extends SingleChildRenderObjectWidget {
  final ChatSnowShelfController controller;

  const _SnowShelfScopeBoundary({
    required this.controller,
    required super.child,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSnowShelfScopeBoundary(controller);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderSnowShelfScopeBoundary renderObject,
  ) {
    renderObject.controller = controller;
  }
}

class _RenderSnowShelfScopeBoundary extends RenderProxyBox {
  ChatSnowShelfController _controller;

  _RenderSnowShelfScopeBoundary(this._controller);

  set controller(ChatSnowShelfController value) {
    if (identical(_controller, value)) return;
    if (identical(_controller.scopeRenderBox, this)) {
      _controller.scopeRenderBox = null;
    }
    _controller = value;
    if (attached) {
      _controller.scopeRenderBox = this;
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _controller.scopeRenderBox = this;
  }

  @override
  void detach() {
    if (identical(_controller.scopeRenderBox, this)) {
      _controller.scopeRenderBox = null;
    }
    super.detach();
  }
}

/// Coordinates falling snow layers and foreground snow-shelf rendering
/// within one isolated screen or tiling viewport.
class ChatSnowShelfScope extends StatefulWidget {
  final String surface;
  final bool enabled;
  final ChatSnowShelfController? controller;
  final Widget child;

  const ChatSnowShelfScope({
    super.key,
    required this.surface,
    this.enabled = true,
    this.controller,
    required this.child,
  });

  /// Returns the enclosing [ChatSnowShelfController] without registering a rebuild dependency.
  static ChatSnowShelfController? maybeOf(BuildContext context) =>
      context
          .getInheritedWidgetOfExactType<_SnowShelfScopeInherited>()
          ?.controller;

  @override
  State<ChatSnowShelfScope> createState() => _ChatSnowShelfScopeState();
}

class _ChatSnowShelfScopeState extends State<ChatSnowShelfScope> {
  ChatSnowShelfController? _ownedController;

  ChatSnowShelfController get _controller =>
      widget.controller ?? (_ownedController ??= ChatSnowShelfController());

  @override
  void initState() {
    super.initState();
    _controller.scopeEnabled = widget.enabled;
  }

  @override
  void didUpdateWidget(covariant ChatSnowShelfScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller &&
        oldWidget.controller == null &&
        widget.controller != null) {
      _ownedController?.dispose();
      _ownedController = null;
    }
    _controller.scopeEnabled = widget.enabled;
  }

  @override
  void dispose() {
    _ownedController?.dispose();
    _ownedController = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _controller;
    return _SnowShelfScopeInherited(
      controller: ctrl,
      child: _SnowShelfScopeBoundary(
        controller: ctrl,
        child: widget.child,
      ),
    );
  }
}

/// Marks a static UI capsule or button as a snow-catching shelf.
///
/// Completely passive (`0` matrix calls) whenever `surface_accumulation` is inactive.
class ChatSnowShelf extends StatefulWidget {
  final String shelfId;
  final double cornerRadius;
  final int zIndex;
  final bool enabled;
  final bool shakeOnPointerDown;
  final EdgeInsets inset;
  final Widget child;

  const ChatSnowShelf({
    super.key,
    required this.shelfId,
    this.cornerRadius = 22.0,
    this.zIndex = 0,
    this.enabled = true,
    this.shakeOnPointerDown = true,
    this.inset = EdgeInsets.zero,
    required this.child,
  });

  @override
  State<ChatSnowShelf> createState() => _ChatSnowShelfState();
}

class _ChatSnowShelfState extends State<ChatSnowShelf> {
  ChatSnowShelfController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ChatSnowShelfScope.maybeOf(context);
    if (!identical(_controller, next)) {
      _controller?.deactivateShelf(widget.shelfId);
      _controller = next;
    }
  }

  @override
  void didUpdateWidget(covariant ChatSnowShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.shelfId != widget.shelfId ||
        (oldWidget.enabled && !widget.enabled)) {
      _controller?.deactivateShelf(oldWidget.shelfId);
    }
  }

  @override
  void dispose() {
    _controller?.deactivateShelf(widget.shelfId);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _controller;
    if (ctrl == null) {
      return widget.child;
    }

    final parentObserver = LiquidGlassDeformObserver.maybeOf(context)?.onDeform;
    Widget observedChild = LiquidGlassDeformObserver(
      onDeform: (deform, restSize) {
        if (widget.enabled) {
          ctrl.updateShelfDeform(widget.shelfId, deform);
        }
        parentObserver?.call(deform, restSize);
      },
      child: widget.child,
    );

    Widget content = _ChatSnowShelfRenderWidget(
      controller: ctrl,
      shelfId: widget.shelfId,
      cornerRadius: widget.cornerRadius,
      zIndex: widget.zIndex,
      enabled: widget.enabled,
      inset: widget.inset,
      child: observedChild,
    );

    if (widget.shakeOnPointerDown && widget.enabled) {
      content = Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (event) {
          ctrl.triggerImpulse(
            widget.shelfId,
            intensity: 0.22,
            localX: event.localPosition.dx,
          );
        },
        child: content,
      );
    }

    return content;
  }
}

class _ChatSnowShelfRenderWidget extends SingleChildRenderObjectWidget {
  final ChatSnowShelfController controller;
  final String shelfId;
  final double cornerRadius;
  final int zIndex;
  final bool enabled;
  final EdgeInsets inset;

  const _ChatSnowShelfRenderWidget({
    required this.controller,
    required this.shelfId,
    required this.cornerRadius,
    required this.zIndex,
    required this.enabled,
    required this.inset,
    required super.child,
  });

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderChatSnowShelf(
        controller: controller,
        shelfId: shelfId,
        cornerRadius: cornerRadius,
        zIndex: zIndex,
        enabled: enabled,
        inset: inset,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderChatSnowShelf renderObject,
  ) {
    renderObject
      ..controller = controller
      ..shelfId = shelfId
      ..cornerRadius = cornerRadius
      ..zIndex = zIndex
      ..enabled = enabled
      ..inset = inset;
  }
}

class _RenderChatSnowShelf extends RenderProxyBox {
  ChatSnowShelfController _controller;
  String _shelfId;
  double _cornerRadius;
  int _zIndex;
  bool _enabled;
  EdgeInsets _inset;

  _RenderChatSnowShelf({
    required ChatSnowShelfController controller,
    required String shelfId,
    required double cornerRadius,
    required int zIndex,
    required bool enabled,
    required EdgeInsets inset,
  })  : _controller = controller,
        _shelfId = shelfId,
        _cornerRadius = cornerRadius,
        _zIndex = zIndex,
        _enabled = enabled,
        _inset = inset;

  set controller(ChatSnowShelfController value) {
    if (identical(_controller, value)) return;
    if (attached) {
      _controller.activeListenable.removeListener(_handleActiveChanged);
    }
    _controller.deactivateShelf(_shelfId);
    _controller = value;
    if (attached) {
      _controller.activeListenable.addListener(_handleActiveChanged);
    }
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _controller.activeListenable.addListener(_handleActiveChanged);
  }

  @override
  void detach() {
    _controller.activeListenable.removeListener(_handleActiveChanged);
    super.detach();
  }

  void _handleActiveChanged() {
    if (_enabled && _controller.activeListenable.value) {
      markNeedsPaint();
    }
  }

  set shelfId(String value) {
    if (_shelfId == value) return;
    _controller.deactivateShelf(_shelfId);
    _shelfId = value;
    markNeedsPaint();
  }

  set cornerRadius(double value) {
    if (_cornerRadius == value) return;
    _cornerRadius = value;
    markNeedsPaint();
  }

  set zIndex(int value) {
    if (_zIndex == value) return;
    _zIndex = value;
    markNeedsPaint();
  }

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    if (!value) {
      _controller.deactivateShelf(_shelfId);
    } else {
      markNeedsPaint();
    }
  }

  set inset(EdgeInsets value) {
    if (_inset == value) return;
    _inset = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    if (!_enabled || !_controller.activeListenable.value) return;

    final ancestor = _controller.scopeRenderBox;
    if (ancestor == null || !ancestor.attached || !ancestor.hasSize || !hasSize) {
      return;
    }

    final topLeft = localToGlobal(Offset.zero, ancestor: ancestor);
    final bottomRight =
        localToGlobal(size.bottomRight(Offset.zero), ancestor: ancestor);
    final rawRect = Rect.fromPoints(topLeft, bottomRight);
    final rect = _inset == EdgeInsets.zero
        ? rawRect
        : Rect.fromLTRB(
            rawRect.left + _inset.left,
            rawRect.top + _inset.top,
            rawRect.right - _inset.right,
            rawRect.bottom - _inset.bottom,
          );
    if (!rect.left.isFinite ||
        !rect.top.isFinite ||
        rect.width < 14.0 ||
        rect.height < 10.0) {
      _controller.deactivateShelf(_shelfId);
      return;
    }

    _controller.updateShelfGeometry(
      _shelfId,
      rect: rect,
      cornerRadius: _cornerRadius,
      zIndex: _zIndex,
    );
  }
}

/// Marks a foreground panel or popup region that occludes snow on lower-Z shelves.
class ChatSnowShelfOccluder extends StatefulWidget {
  final String occluderId;
  final double cornerRadius;
  final int zIndex;
  final bool enabled;
  final bool plowSnow;
  final EdgeInsets inset;
  final Widget child;

  const ChatSnowShelfOccluder({
    super.key,
    required this.occluderId,
    this.cornerRadius = 24.0,
    this.zIndex = 10,
    this.enabled = true,
    this.plowSnow = false,
    this.inset = EdgeInsets.zero,
    required this.child,
  });

  @override
  State<ChatSnowShelfOccluder> createState() => _ChatSnowShelfOccluderState();
}

class _ChatSnowShelfOccluderState extends State<ChatSnowShelfOccluder> {
  ChatSnowShelfController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ChatSnowShelfScope.maybeOf(context);
    if (!identical(_controller, next)) {
      _controller?.deactivateOccluder(widget.occluderId);
      _controller = next;
    }
  }

  @override
  void didUpdateWidget(covariant ChatSnowShelfOccluder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.occluderId != widget.occluderId ||
        (oldWidget.enabled && !widget.enabled)) {
      _controller?.deactivateOccluder(oldWidget.occluderId);
    }
  }

  @override
  void dispose() {
    _controller?.deactivateOccluder(widget.occluderId);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _controller;
    if (ctrl == null) return widget.child;

    return _ChatSnowShelfOccluderRenderWidget(
      controller: ctrl,
      occluderId: widget.occluderId,
      cornerRadius: widget.cornerRadius,
      zIndex: widget.zIndex,
      enabled: widget.enabled,
      plowSnow: widget.plowSnow,
      inset: widget.inset,
      child: widget.child,
    );
  }
}

class _ChatSnowShelfOccluderRenderWidget extends SingleChildRenderObjectWidget {
  final ChatSnowShelfController controller;
  final String occluderId;
  final double cornerRadius;
  final int zIndex;
  final bool enabled;
  final bool plowSnow;
  final EdgeInsets inset;

  const _ChatSnowShelfOccluderRenderWidget({
    required this.controller,
    required this.occluderId,
    required this.cornerRadius,
    required this.zIndex,
    required this.enabled,
    required this.plowSnow,
    required this.inset,
    required super.child,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderChatSnowShelfOccluder(
        controller: controller,
        occluderId: occluderId,
        cornerRadius: cornerRadius,
        zIndex: zIndex,
        enabled: enabled,
        plowSnow: plowSnow,
        inset: inset,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderChatSnowShelfOccluder renderObject,
  ) {
    renderObject
      ..controller = controller
      ..occluderId = occluderId
      ..cornerRadius = cornerRadius
      ..zIndex = zIndex
      ..enabled = enabled
      ..plowSnow = plowSnow
      ..inset = inset;
  }
}

class _RenderChatSnowShelfOccluder extends RenderProxyBox {
  ChatSnowShelfController _controller;
  String _occluderId;
  double _cornerRadius;
  int _zIndex;
  bool _enabled;
  bool _plowSnow;
  EdgeInsets _inset;

  _RenderChatSnowShelfOccluder({
    required ChatSnowShelfController controller,
    required String occluderId,
    required double cornerRadius,
    required int zIndex,
    required bool enabled,
    required bool plowSnow,
    required EdgeInsets inset,
  })  : _controller = controller,
        _occluderId = occluderId,
        _cornerRadius = cornerRadius,
        _zIndex = zIndex,
        _enabled = enabled,
        _plowSnow = plowSnow,
        _inset = inset;

  set controller(ChatSnowShelfController value) {
    if (identical(_controller, value)) return;
    if (attached) {
      _controller.activeListenable.removeListener(_handleActiveChanged);
    }
    _controller.deactivateOccluder(_occluderId);
    _controller = value;
    if (attached) {
      _controller.activeListenable.addListener(_handleActiveChanged);
    }
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _controller.activeListenable.addListener(_handleActiveChanged);
  }

  @override
  void detach() {
    _controller.activeListenable.removeListener(_handleActiveChanged);
    _controller.deactivateOccluder(_occluderId);
    super.detach();
  }

  void _handleActiveChanged() {
    if (_enabled && _controller.activeListenable.value) {
      markNeedsPaint();
    }
  }

  set occluderId(String value) {
    if (_occluderId == value) return;
    _controller.deactivateOccluder(_occluderId);
    _occluderId = value;
    markNeedsPaint();
  }

  set cornerRadius(double value) {
    if (_cornerRadius == value) return;
    _cornerRadius = value;
    markNeedsPaint();
  }

  set zIndex(int value) {
    if (_zIndex == value) return;
    _zIndex = value;
    markNeedsPaint();
  }

  set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    if (!value) {
      _controller.deactivateOccluder(_occluderId);
    } else {
      markNeedsPaint();
    }
  }

  set plowSnow(bool value) {
    if (_plowSnow == value) return;
    _plowSnow = value;
    markNeedsPaint();
  }

  set inset(EdgeInsets value) {
    if (_inset == value) return;
    _inset = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    if (!_enabled || !_controller.activeListenable.value) {
      _controller.deactivateOccluder(_occluderId);
      return;
    }

    final ancestor = _controller.scopeRenderBox;
    if (ancestor == null || !ancestor.attached || !ancestor.hasSize || !hasSize) {
      return;
    }

    final topLeft = localToGlobal(Offset.zero, ancestor: ancestor);
    final bottomRight =
        localToGlobal(size.bottomRight(Offset.zero), ancestor: ancestor);
    final rawRect = Rect.fromPoints(topLeft, bottomRight);
    final rect = _inset == EdgeInsets.zero
        ? rawRect
        : Rect.fromLTRB(
            rawRect.left + _inset.left,
            rawRect.top + _inset.top,
            rawRect.right - _inset.right,
            rawRect.bottom - _inset.bottom,
          );
    if (!rect.left.isFinite ||
        !rect.top.isFinite ||
        rect.width < 10.0 ||
        rect.height < 10.0) {
      _controller.deactivateOccluder(_occluderId);
      return;
    }

    final effR =
        math.min(_cornerRadius, math.min(rect.width * 0.5, rect.height * 0.5));
    _controller.updateOccluder(
      _occluderId,
      rrect: RRect.fromRectAndRadius(rect, Radius.circular(effR)),
      zIndex: _zIndex,
      plowSnow: _plowSnow,
      softBevel: _plowSnow,
    );
  }
}

/// Animated occluder synced to `LiquidGlassMorph` open/close bounds so snow on
/// overlapped background pills stays clipped throughout the morph transition.
///
/// When [morphTracker] is provided, tracks live two-blob spring telemetry
/// directly from `LiquidGlassMorph.onMorphFrame` (with zero premature
/// cutoff and full spring overshoot). Falls back to a smooth curve in Matte /
/// Classic mode when [morphTracker] is `null`.
class ChatSnowMorphOccluder extends StatefulWidget {
  final String occluderId;
  final bool isOpen;
  final AlignmentGeometry alignment;
  final Size collapsedSize;
  final Size expandedSize;
  final double collapsedRadius;
  final double expandedRadius;
  final int zIndex;
  final Duration duration;
  final ChatSnowMorphTracker? morphTracker;
  final bool plowSnow;

  const ChatSnowMorphOccluder({
    super.key,
    required this.occluderId,
    required this.isOpen,
    required this.alignment,
    required this.collapsedSize,
    required this.expandedSize,
    this.collapsedRadius = 22.0,
    this.expandedRadius = 24.0,
    this.zIndex = 10,
    this.duration = const Duration(milliseconds: 340),
    this.morphTracker,
    this.plowSnow = true,
  });

  @override
  State<ChatSnowMorphOccluder> createState() => _ChatSnowMorphOccluderState();
}

class _ChatSnowMorphOccluderState extends State<ChatSnowMorphOccluder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  late Size _cachedExpandedSize;
  ChatSnowShelfController? _controller;

  @override
  void initState() {
    super.initState();
    _cachedExpandedSize = widget.expandedSize;
    _anim = AnimationController(
      vsync: this,
      duration: widget.duration,
      value: widget.isOpen ? 1.0 : 0.0,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ChatSnowShelfScope.maybeOf(context);
    if (!identical(_controller, next)) {
      _controller?.deactivateOccluder(widget.occluderId);
      _controller = next;
    }
  }

  @override
  void didUpdateWidget(covariant ChatSnowMorphOccluder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.occluderId != widget.occluderId) {
      _controller?.deactivateOccluder(oldWidget.occluderId);
    }
    if (widget.duration != oldWidget.duration) {
      _anim.duration = widget.duration;
    }
    if (widget.isOpen) {
      _cachedExpandedSize = widget.expandedSize;
    }
    if (widget.morphTracker == null && widget.isOpen != oldWidget.isOpen) {
      final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (reduceMotion) {
        _anim.value = widget.isOpen ? 1.0 : 0.0;
      } else if (widget.isOpen) {
        _anim.forward();
      } else {
        _anim.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller?.deactivateOccluder(widget.occluderId);
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tracker = widget.morphTracker;
    if (tracker != null) {
      final ctrl = _controller;
      if (ctrl == null) return const SizedBox.shrink();
      return IgnorePointer(
        child: _ChatSnowLiveMorphOccluderRenderWidget(
          controller: ctrl,
          tracker: tracker,
          occluderId: widget.occluderId,
          isOpen: widget.isOpen,
          zIndex: widget.zIndex,
          plowSnow: widget.plowSnow,
          child: const SizedBox.expand(),
        ),
      );
    }

    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _anim,
        builder: (context, _) {
          if (_anim.value <= 0.01) {
            return const SizedBox.shrink();
          }
          final t = widget.isOpen
              ? Curves.easeOutCubic.transform(_anim.value)
              : Curves.easeInOutCubic.transform(_anim.value);
          final w = ui.lerpDouble(
                widget.collapsedSize.width,
                _cachedExpandedSize.width,
                t,
              ) ??
              widget.collapsedSize.width;
          final h = ui.lerpDouble(
                widget.collapsedSize.height,
                _cachedExpandedSize.height,
                t,
              ) ??
              widget.collapsedSize.height;
          final r = ui.lerpDouble(
                widget.collapsedRadius,
                widget.expandedRadius,
                t,
              ) ??
              widget.expandedRadius;
          return Align(
            alignment: widget.alignment,
            widthFactor: 1.0,
            heightFactor: 1.0,
            child: ChatSnowShelfOccluder(
              occluderId: widget.occluderId,
              cornerRadius: r,
              zIndex: widget.zIndex,
              plowSnow: widget.plowSnow,
              child: SizedBox(width: w, height: h),
            ),
          );
        },
      ),
    );
  }
}

class _ChatSnowLiveMorphOccluderRenderWidget
    extends SingleChildRenderObjectWidget {
  final ChatSnowShelfController controller;
  final ChatSnowMorphTracker tracker;
  final String occluderId;
  final bool isOpen;
  final int zIndex;
  final bool plowSnow;

  const _ChatSnowLiveMorphOccluderRenderWidget({
    required this.controller,
    required this.tracker,
    required this.occluderId,
    required this.isOpen,
    required this.zIndex,
    required this.plowSnow,
    required super.child,
  });

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderChatSnowLiveMorphOccluder(
        controller: controller,
        tracker: tracker,
        occluderId: occluderId,
        isOpen: isOpen,
        zIndex: zIndex,
        plowSnow: plowSnow,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderChatSnowLiveMorphOccluder renderObject,
  ) {
    renderObject
      ..controller = controller
      ..tracker = tracker
      ..occluderId = occluderId
      ..isOpen = isOpen
      ..zIndex = zIndex
      ..plowSnow = plowSnow;
  }
}

class _RenderChatSnowLiveMorphOccluder extends RenderProxyBox {
  ChatSnowShelfController _controller;
  ChatSnowMorphTracker _tracker;
  String _occluderId;
  bool _isOpen;
  int _zIndex;
  bool _plowSnow;

  _RenderChatSnowLiveMorphOccluder({
    required ChatSnowShelfController controller,
    required ChatSnowMorphTracker tracker,
    required String occluderId,
    required bool isOpen,
    required int zIndex,
    required bool plowSnow,
  })  : _controller = controller,
        _tracker = tracker,
        _occluderId = occluderId,
        _isOpen = isOpen,
        _zIndex = zIndex,
        _plowSnow = plowSnow;

  set controller(ChatSnowShelfController value) {
    if (identical(_controller, value)) return;
    if (attached) {
      _controller.activeListenable.removeListener(_handleUpdate);
    }
    _controller.deactivateOccluder(_occluderId);
    _controller = value;
    if (attached) {
      _controller.activeListenable.addListener(_handleUpdate);
    }
    markNeedsPaint();
  }

  set tracker(ChatSnowMorphTracker value) {
    if (identical(_tracker, value)) return;
    if (attached) {
      _tracker.removeListener(_handleUpdate);
    }
    _tracker = value;
    if (attached) {
      _tracker.addListener(_handleUpdate);
    }
    markNeedsPaint();
  }

  set occluderId(String value) {
    if (_occluderId == value) return;
    _controller.deactivateOccluder(_occluderId);
    _occluderId = value;
    markNeedsPaint();
  }

  set isOpen(bool value) {
    if (_isOpen == value) return;
    _isOpen = value;
    markNeedsPaint();
  }

  set zIndex(int value) {
    if (_zIndex == value) return;
    _zIndex = value;
    markNeedsPaint();
  }

  set plowSnow(bool value) {
    if (_plowSnow == value) return;
    _plowSnow = value;
    markNeedsPaint();
  }

  void _handleUpdate() {
    if (attached && _controller.activeListenable.value) {
      markNeedsPaint();
    }
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _controller.activeListenable.addListener(_handleUpdate);
    _tracker.addListener(_handleUpdate);
  }

  @override
  void detach() {
    _controller.activeListenable.removeListener(_handleUpdate);
    _tracker.removeListener(_handleUpdate);
    _controller.deactivateOccluder(_occluderId);
    super.detach();
  }

  RRect? _toGlobalRRect(RRect localRr, RenderBox ancestor) {
    final topLeft = localToGlobal(localRr.outerRect.topLeft, ancestor: ancestor);
    final bottomRight =
        localToGlobal(localRr.outerRect.bottomRight, ancestor: ancestor);
    final rect = Rect.fromPoints(topLeft, bottomRight);
    if (!rect.left.isFinite ||
        !rect.top.isFinite ||
        rect.width < 4.0 ||
        rect.height < 4.0) {
      return null;
    }
    final double scaleX =
        localRr.width > 0 ? rect.width / localRr.width : 1.0;
    final double effR = math.min(
      localRr.tlRadiusX * scaleX,
      math.min(rect.width * 0.5, rect.height * 0.5),
    );
    return RRect.fromRectAndRadius(rect, Radius.circular(math.max(0.0, effR)));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    if (!_controller.activeListenable.value) {
      _controller.deactivateOccluder(_occluderId);
      return;
    }
    if (!_isOpen && _tracker.isSettled) {
      _controller.deactivateOccluder(_occluderId);
      return;
    }
    final localPrimary = _tracker.primaryBlob;
    if (localPrimary == null) return;
    final ancestor = _controller.scopeRenderBox;
    if (ancestor == null || !ancestor.attached || !ancestor.hasSize || !hasSize) {
      return;
    }
    final globalPrimary = _toGlobalRRect(localPrimary, ancestor);
    if (globalPrimary == null) {
      _controller.deactivateOccluder(_occluderId);
      return;
    }
    final localSecondary = _tracker.secondaryBlob;
    final globalSecondary = localSecondary != null
        ? _toGlobalRRect(localSecondary, ancestor)
        : null;
    _controller.updateOccluder(
      _occluderId,
      rrect: globalPrimary,
      secondaryRRect: globalSecondary,
      zIndex: _zIndex,
      plowSnow: _plowSnow,
      softBevel: true,
    );
  }
}

@immutable
class _SnowOverlayScene {
  final bool isDark;
  final double maxHeight;
  final int? minZIndex;
  final int? maxZIndex;
  final bool includeDislodgedFlakes;

  const _SnowOverlayScene({
    required this.isDark,
    required this.maxHeight,
    this.minZIndex,
    this.maxZIndex,
    this.includeDislodgedFlakes = true,
  });

  @override
  bool operator ==(Object other) =>
      other is _SnowOverlayScene &&
      other.isDark == isDark &&
      other.maxHeight == maxHeight &&
      other.minZIndex == minZIndex &&
      other.maxZIndex == maxZIndex &&
      other.includeDislodgedFlakes == includeDislodgedFlakes;

  @override
  int get hashCode => Object.hash(
        isDark,
        maxHeight,
        minZIndex,
        maxZIndex,
        includeDislodgedFlakes,
      );
}

/// Renders settled frost rims, resting surface sparkles, and shaken micro-flakes
/// strictly above UI capsules inside an isolated `IgnorePointer` + `RepaintBoundary`.
class ChatSnowShelfOverlay extends StatelessWidget {
  final int? minZIndex;
  final int? maxZIndex;
  final bool includeDislodgedFlakes;

  const ChatSnowShelfOverlay({
    super.key,
    this.minZIndex,
    this.maxZIndex,
    this.includeDislodgedFlakes = true,
  });

  @override
  Widget build(BuildContext context) {
    final controller = ChatSnowShelfScope.maybeOf(context);
    if (controller == null) return const SizedBox.shrink();
    if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
      return const SizedBox.shrink();
    }

    return AnimatedBuilder(
      animation: Listenable.merge([
        controller.activeListenable,
        PowerSavingProvider.instance,
      ]),
      builder: (context, _) {
        if (!controller.activeListenable.value ||
            !PowerSavingProvider.instance.allowAnimations) {
          return const SizedBox.shrink();
        }
        return IgnorePointer(
          child: ExcludeSemantics(
            child: RepaintBoundary(
              child: CustomPaint(
                size: Size.infinite,
                isComplex: false,
                willChange: true,
                painter: _ChatSnowShelfPainter(
                  controller: controller,
                  scene: _SnowOverlayScene(
                    isDark: controller.isDark,
                    maxHeight: controller.maxHeight,
                    minZIndex: minZIndex,
                    maxZIndex: maxZIndex,
                    includeDislodgedFlakes: includeDislodgedFlakes,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ChatSnowShelfPainter extends CustomPainter {
  final ChatSnowShelfController controller;
  final _SnowOverlayScene scene;

  // Hoisted Paths & Paints — zero heap allocations inside paint().
  final Path _rimPath = Path();
  final Path _holeClipPath = Path()..fillType = PathFillType.evenOdd;
  final Float32List _ptsX = Float32List(132);
  final Float32List _topY = Float32List(132);
  final Float32List _botY = Float32List(132);

  final Paint _rimFillPaint = Paint()..style = PaintingStyle.fill;
  final Paint _sparkleDotPaint = Paint()..style = PaintingStyle.fill;
  final Paint _sparkleCrystalPaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  static final Path _unitCrystal = _buildUnitCrystal();

  static Path _buildUnitCrystal() {
    final path = Path();
    const double branchAngle = math.pi / 3.0;
    for (int k = 0; k < 6; k++) {
      final ang = k * (math.pi / 3.0);
      final ux = math.cos(ang);
      final uy = math.sin(ang);
      path.moveTo(0.0, 0.0);
      path.lineTo(ux, uy);
      final ax = ux * 0.54;
      final ay = uy * 0.54;
      path.moveTo(ax, ay);
      path.lineTo(
        ax + math.cos(ang + branchAngle) * 0.36,
        ay + math.sin(ang + branchAngle) * 0.36,
      );
      path.moveTo(ax, ay);
      path.lineTo(
        ax + math.cos(ang - branchAngle) * 0.36,
        ay + math.sin(ang - branchAngle) * 0.36,
      );
    }
    return path;
  }

  _ChatSnowShelfPainter({
    required this.controller,
    required this.scene,
  }) : super(repaint: controller.repaintListenable);

  int _applyOcclusionClips(Canvas canvas, Size size, SnowShelfState sh) {
    int clipCount = 0;
    final inflRect = sh.deformedRect.inflate(8.0);
    for (final occ in controller._occluders.values) {
      if (!occ.active || occ.zIndex < sh.zIndex) continue;
      if (occ.rrect.outerRect.overlaps(inflRect)) {
        if (clipCount == 0) canvas.save();
        _holeClipPath
          ..reset()
          ..fillType = PathFillType.evenOdd
          ..addRect(Offset.zero & size)
          ..addRRect(occ.rrect);
        canvas.clipPath(_holeClipPath);
        clipCount++;
      }
      final sec = occ.secondaryRRect;
      if (sec != null && sec.outerRect.overlaps(inflRect)) {
        if (clipCount == 0) canvas.save();
        _holeClipPath
          ..reset()
          ..fillType = PathFillType.evenOdd
          ..addRect(Offset.zero & size)
          ..addRRect(sec);
        canvas.clipPath(_holeClipPath);
        clipCount++;
      }
    }
    final shelves = controller._sortedShelves;
    for (int i = 0; i < shelves.length; i++) {
      final other = shelves[i];
      if (identical(other, sh) || !other.active || other.zIndex <= sh.zIndex) {
        continue;
      }
      final oRect = other.deformedRect;
      if (!oRect.overlaps(inflRect)) continue;
      if (clipCount == 0) canvas.save();
      final r = math.min(
        other.effectiveRadius * other.stretchScaleX,
        math.min(oRect.width * 0.5, oRect.height * 0.5),
      );
      _holeClipPath
        ..reset()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRRect(RRect.fromRectAndRadius(oRect, Radius.circular(r)));
      canvas.clipPath(_holeClipPath);
      clipCount++;
    }
    return clipCount;
  }

  @override
  void paint(Canvas canvas, Size size) {
    controller._ensureSorted();
    final isDark = scene.isDark;
    const Color snowColor = Color(0xFFFFFFFF);
    final shelves = controller._sortedShelves;

    for (int s = 0; s < shelves.length; s++) {
      final sh = shelves[s];
      if ((scene.minZIndex != null && sh.zIndex < scene.minZIndex!) ||
          (scene.maxZIndex != null && sh.zIndex > scene.maxZIndex!)) {
        continue;
      }
      final bool clipped = _applyOcclusionClips(canvas, size, sh) > 0;
      final dRect = sh.deformedRect;
      final double binW = dRect.width / sh.bins;
      final double vScale = sh.volumeHeightScale;
      int i = 0;
      while (i < sh.bins) {
        final bx0 = sh.deformedBinCenterX(i);
        final arch0 = sh.deformedArchAt(bx0);
        final double eff0 = sh.displayHeights[i] *
            vScale *
            controller._contactBevelFactor(sh, bx0, arch0.archY);
        if (eff0 <= 0.045 || arch0.retention <= 0.06) {
          i++;
          continue;
        }
        final int runStart = i;
        double runPeak = 0.0;
        while (i < sh.bins) {
          final bx = sh.deformedBinCenterX(i);
          final arch = sh.deformedArchAt(bx);
          final eff = sh.displayHeights[i] *
              vScale *
              controller._contactBevelFactor(sh, bx, arch.archY);
          if (eff <= 0.045 || arch.retention <= 0.06) break;
          if (eff > runPeak) runPeak = eff;
          i++;
        }
        final int runEnd = i - 1;
        if (runPeak <= 0.045) continue;

        int n = 0;
        final double leftX = (sh.deformedBinCenterX(runStart) - binW * 0.65)
            .clamp(dRect.left + 1.0, dRect.right - 1.0);
        final leftArch = sh.deformedArchAt(leftX);
        _ptsX[n] = leftX;
        _topY[n] = leftArch.archY;
        _botY[n] = leftArch.archY + 0.12;
        n++;

        for (int b = runStart; b <= runEnd && n < _ptsX.length - 1; b++) {
          final bx = sh.deformedBinCenterX(b);
          final arch = sh.deformedArchAt(bx);
          final h = sh.displayHeights[b] *
              vScale *
              controller._contactBevelFactor(sh, bx, arch.archY);
          _ptsX[n] = bx;
          _topY[n] = arch.archY - h;
          _botY[n] = arch.archY + (h * 0.35).clamp(0.12, 0.70);
          n++;
        }

        final double rightX = (sh.deformedBinCenterX(runEnd) + binW * 0.65)
            .clamp(dRect.left + 1.0, dRect.right - 1.0);
        final rightArch = sh.deformedArchAt(rightX);
        _ptsX[n] = rightX;
        _topY[n] = rightArch.archY;
        _botY[n] = rightArch.archY + 0.12;
        n++;

        if (n >= 3) {
          _rimPath.reset();
          _rimPath.moveTo(_ptsX[0], _botY[0]);
          _rimPath.lineTo(_ptsX[0], _topY[0]);

          for (int k = 1; k < n - 1; k++) {
            final mx = (_ptsX[k] + _ptsX[k + 1]) * 0.5;
            final my = (_topY[k] + _topY[k + 1]) * 0.5;
            _rimPath.quadraticBezierTo(_ptsX[k], _topY[k], mx, my);
          }

          _rimPath.lineTo(_ptsX[n - 1], _topY[n - 1]);

          for (int k = n - 1; k >= 0; k--) {
            _rimPath.lineTo(_ptsX[k], _botY[k]);
          }
          _rimPath.close();

          final double t = ((runPeak - 0.04) / 0.10).clamp(0.0, 1.0);
          final double appear = t * t * (3.0 - 2.0 * t);

          _rimFillPaint.color = snowColor.withValues(alpha: appear);
          canvas.drawPath(_rimPath, _rimFillPaint);
        }
      }

      // Resting surface sparkles from fixed ring buffer
      for (int spIdx = 0; spIdx < SnowShelfState._sparkleCapacity; spIdx++) {
        final maxAge = sh._spMaxAge[spIdx];
        if (maxAge <= 0.0) continue;
        final t = (sh._spAge[spIdx] / maxAge).clamp(0.0, 1.0);
        final fade = t < 0.15 ? (t / 0.15) : (1.0 - (t - 0.15) / 0.85);
        final alpha = (fade * (isDark ? 0.72 : 0.62)).clamp(0.0, 1.0);
        if (alpha <= 0.02) continue;

        final sx = dRect.left + sh._spNormX[spIdx] * dRect.width;
        final arch = sh.deformedArchAt(sx);
        if (arch.retention <= 0.08) continue;
        final dispH = sh.displayHeights[sh.deformedBinForX(sx)] *
            vScale *
            controller._contactBevelFactor(sh, sx, arch.archY);
        if (dispH <= 0.045) continue;
        final sy = arch.archY - dispH * 0.82;
        final r = sh._spSize[spIdx];

        if (sh._spKind[spIdx] == 0) {
          _sparkleDotPaint.color = snowColor.withValues(alpha: alpha);
          canvas.drawCircle(Offset(sx, sy), r * 0.6, _sparkleDotPaint);
        } else {
          canvas.save();
          canvas.translate(sx, sy);
          canvas.rotate(sh._spRot[spIdx]);
          canvas.scale(r);
          _sparkleCrystalPaint
            ..color = snowColor.withValues(alpha: alpha)
            ..strokeWidth = 0.95 / r;
          canvas.drawPath(_unitCrystal, _sparkleCrystalPaint);
          canvas.restore();
        }
      }
      if (clipped) {
        canvas.restore();
      }
    }

    // Airborne dislodged micro-crystals from taps/send/shifts
    if (scene.includeDislodgedFlakes) {
      final pool = controller._dislodgedPool;
      for (int i = 0; i < pool.length; i++) {
        final df = pool[i];
        if (!df.alive) continue;
        final t = (df.age / df.maxLife).clamp(0.0, 1.0);
        final alpha = ((1.0 - t) * (isDark ? 0.84 : 0.76)).clamp(0.0, 1.0);
        if (alpha <= 0.02) continue;

        if (df.snowKind == 0) {
          _sparkleDotPaint.color = df.color.withValues(alpha: alpha);
          canvas.drawCircle(
            Offset(df.x, df.y),
            df.size * 0.65,
            _sparkleDotPaint,
          );
        } else {
          canvas.save();
          canvas.translate(df.x, df.y);
          canvas.rotate(df.rotation);
          canvas.scale(df.size);
          _sparkleCrystalPaint
            ..color = df.color.withValues(alpha: alpha)
            ..strokeWidth = 1.05 / df.size;
          canvas.drawPath(_unitCrystal, _sparkleCrystalPaint);
          canvas.restore();
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ChatSnowShelfPainter oldDelegate) =>
      !identical(oldDelegate.controller, controller) ||
      oldDelegate.scene != scene;
}
