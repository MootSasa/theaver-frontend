import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../models/chat_effect_models.dart';
import '../../services/chat_effects_service.dart';
import 'chat_snow_shelf.dart';

/// Lightweight `Listenable` used to drive 60/120 Hz canvas repaints without
/// calling `setState` or rebuilding the widget tree on each ticker frame.
class _FrameTickNotifier extends ChangeNotifier {
  void notify() => notifyListeners();
}

/// Immutable scene snapshot compared inside `shouldRepaint`.
/// Per-frame particle motion flows exclusively through [_FrameTickNotifier].
@immutable
class _ParticlesScene {
  final String emitter;
  final String shape;
  final int count;
  final bool isBurst;
  final bool isDark;
  final double opacityScale;
  final Size viewportSize;
  final int spritesReadyCount;

  const _ParticlesScene({
    required this.emitter,
    required this.shape,
    required this.count,
    required this.isBurst,
    required this.isDark,
    required this.opacityScale,
    required this.viewportSize,
    required this.spritesReadyCount,
  });

  @override
  bool operator ==(Object other) =>
      other is _ParticlesScene &&
      other.emitter == emitter &&
      other.shape == shape &&
      other.count == count &&
      other.isBurst == isBurst &&
      other.isDark == isDark &&
      other.opacityScale == opacityScale &&
      other.viewportSize == viewportSize &&
      other.spritesReadyCount == spritesReadyCount;

  @override
  int get hashCode => Object.hash(
        emitter,
        shape,
        count,
        isBurst,
        isDark,
        opacityScale,
        viewportSize,
        spritesReadyCount,
      );
}

/// Stateful 60/120fps parametric particle emitter widget for both continuous
/// `ambient` backgrounds and one-shot `burst` celebrations.
class ChatEffectParticlesView extends StatefulWidget {
  final ChatEffectParticleConfig config;
  final bool isBurst;
  final bool isDark;
  final bool respectWallpaperContrast;
  final VoidCallback? onCompleted;

  const ChatEffectParticlesView({
    super.key,
    required this.config,
    required this.isBurst,
    required this.isDark,
    this.respectWallpaperContrast = true,
    this.onCompleted,
  });

  @override
  State<ChatEffectParticlesView> createState() =>
      _ChatEffectParticlesViewState();
}

class _ChatEffectParticlesViewState extends State<ChatEffectParticlesView>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker;
  final _FrameTickNotifier _tickNotifier = _FrameTickNotifier();
  final math.Random _rng = math.Random();
  final List<_Particle> _particles = <_Particle>[];
  final List<ui.Image?> _sprites = <ui.Image?>[];
  final Map<String, TextPainter> _emojiPainters = <String, TextPainter>{};

  Size _lastSize = Size.zero;
  Duration _lastElapsed = Duration.zero;
  double _elapsedSec = 0.0;
  int _spawnedWaves = 0;
  int _spritesReadyCount = 0;
  bool _appPaused = false;
  bool _completed = false;
  ChatSnowShelfController? _shelfController;
  bool _ownsShelfActivation = false;

  bool get _shouldAccumulate =>
      !widget.isBurst &&
      widget.config.shape == 'snowflake' &&
      widget.config.surfaceAccumulation &&
      widget.config.emitter == 'fall';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSprites();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextShelf = ChatSnowShelfScope.maybeOf(context);
    if (!identical(nextShelf, _shelfController)) {
      if (_ownsShelfActivation) {
        final oldCtrl = _shelfController;
        _ownsShelfActivation = false;
        _deferDisableShelf(oldCtrl);
      }
      _shelfController = nextShelf;
      _scheduleShelfConfigSync();
    }
  }

  void _deferDisableShelf(ChatSnowShelfController? ctrl) {
    if (ctrl == null) return;
    void apply() {
      ctrl.configureFromEffect(
        active: false,
        maxHeight: 3.2,
        shakeEnabled: true,
        isDark: widget.isDark,
        colors: const [],
      );
    }

    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => apply());
    } else {
      apply();
    }
  }

  void _scheduleShelfConfigSync() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _applyShelfConfig();
      });
    } else {
      _applyShelfConfig();
    }
  }

  void _applyShelfConfig() {
    final ctrl = _shelfController;
    if (ctrl == null) {
      _ownsShelfActivation = false;
      return;
    }
    final active = _shouldAccumulate;
    _ownsShelfActivation = active;
    ctrl.configureFromEffect(
      active: active,
      maxHeight: widget.config.accumulationMaxHeight,
      shakeEnabled: widget.config.accumulationShake,
      isDark: widget.isDark,
      colors: widget.config.resolvedColors(isDark: widget.isDark),
    );
  }

  @override
  void didUpdateWidget(covariant ChatEffectParticlesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.config.spriteUrls != widget.config.spriteUrls) {
      _loadSprites();
    }
    if (oldWidget.config.emitter != widget.config.emitter ||
        oldWidget.config.shape != widget.config.shape ||
        oldWidget.config.count != widget.config.count ||
        oldWidget.isDark != widget.isDark) {
      _particles.clear();
      _spawnedWaves = 0;
      _elapsedSec = 0.0;
      _completed = false;
      if (_lastSize != Size.zero) {
        _seedInitial(_lastSize);
      }
      _tickNotifier.notify();
    }
    if (oldWidget.config.surfaceAccumulation != widget.config.surfaceAccumulation ||
        oldWidget.config.accumulationMaxHeight !=
            widget.config.accumulationMaxHeight ||
        oldWidget.config.accumulationShake != widget.config.accumulationShake ||
        oldWidget.config.shape != widget.config.shape ||
        oldWidget.config.emitter != widget.config.emitter ||
        oldWidget.isDark != widget.isDark ||
        oldWidget.isBurst != widget.isBurst) {
      _scheduleShelfConfigSync();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final shouldPause = state != AppLifecycleState.resumed;
    if (shouldPause == _appPaused) return;
    _appPaused = shouldPause;
    if (_appPaused) {
      _ticker.muted = true;
    } else {
      _lastElapsed = Duration.zero;
      _ticker.muted = false;
    }
  }

  Future<void> _loadSprites() async {
    final urls = widget.config.spriteUrls;
    _sprites
      ..clear()
      ..addAll(List<ui.Image?>.filled(urls.length, null));
    if (urls.isEmpty) return;

    int ready = 0;
    for (int i = 0; i < urls.length; i++) {
      final cached = ChatEffectsService.getCachedSpriteSync(urls[i]);
      if (cached != null) {
        _sprites[i] = cached;
        ready++;
      } else {
        final idx = i;
        ChatEffectsService.loadSpriteImage(urls[idx]).then((img) {
          if (!mounted || idx >= _sprites.length) return;
          _sprites[idx] = img;
          if (img != null) {
            setState(() {
              _spritesReadyCount++;
            });
          }
        });
      }
    }
    _spritesReadyCount = ready;
  }

  TextPainter _painterForEmoji(String emoji, double size) {
    final bucket = (size * 2.0).round().clamp(10, 84);
    final key = '$emoji:$bucket';
    return _emojiPainters.putIfAbsent(key, () {
      final tp = TextPainter(
        text: TextSpan(
          text: emoji,
          style: TextStyle(fontSize: bucket.toDouble()),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      return tp;
    });
  }

  int get _clampedCount {
    final cap = widget.isBurst ? 120 : 90;
    return widget.config.count.clamp(1, cap);
  }

  int _effectiveAmbientCount(Size size) {
    if (widget.isBurst) {
      return widget.config.count.clamp(1, 120);
    }
    if (widget.config.shape == 'snowflake' && size.width > 0) {
      final widthScale = (size.width / 390.0).clamp(1.0, 2.4);
      return (widget.config.count * widthScale).round().clamp(1, 160);
    }
    return widget.config.count.clamp(1, 90);
  }

  void _syncAmbientParticleCount(Size size) {
    if (widget.isBurst || widget.config.shape != 'snowflake') return;
    final target = _effectiveAmbientCount(size);
    while (_particles.length < target) {
      final idx = _particles.length;
      _particles.add(
        _makeAmbientParticle(size, randomInitialY: true, index: idx),
      );
    }
    if (_particles.length > target) {
      _particles.removeRange(target, _particles.length);
    }
  }

  void _seedInitial(Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    _particles.clear();
    if (widget.isBurst) {
      _spawnedWaves = 0;
      _spawnBurstWave(size);
    } else {
      final count = _effectiveAmbientCount(size);
      for (int i = 0; i < count; i++) {
        _particles
            .add(_makeAmbientParticle(size, randomInitialY: true, index: i));
      }
    }
  }

  _Particle _makeSnowflakeParticle(
    Size size, {
    required bool randomInitialY,
    required int index,
    required bool isBurst,
  }) {
    final cfg = widget.config;
    final colors = cfg.resolvedColors(isDark: widget.isDark);

    // Physical depth z in [0, 1] favoring background/midground slightly so large
    // foreground crystals stay airy and never clutter message text.
    final double z = math.pow(_rng.nextDouble(), 1.25).toDouble();
    final int snowKind;
    final double sz;
    final double speed;
    final double op;
    final double rotSpeed;
    final double strokeW;

    if (z < 0.34) {
      snowKind = 0; // Distant soft micro-dot
      final zn = z / 0.34;
      sz = _lerp(
        math.max(1.1, cfg.sizeMin * 0.52),
        math.max(2.15, cfg.sizeMin * 0.92),
        zn,
      );
      final rawSpeed = _lerp(cfg.speedMin, cfg.speedMax, 0.10 + z * 0.62) *
          (0.90 + _rng.nextDouble() * 0.20);
      speed = isBurst ? rawSpeed : math.max(26.0, rawSpeed * 1.18);
      op = _lerp(cfg.opacityMin, cfg.opacityMax, 0.22 + z * 0.65);
      rotSpeed = 0.0;
      strokeW = 1.0;
    } else {
      snowKind = _rng.nextDouble() < 0.55 ? 1 : 2; // 6-branch vector crystal
      final zn = (z - 0.34) / 0.66;
      final cMin = math.max(3.9, cfg.sizeMin * 1.45);
      final cMax = math.max(cMin + 1.4, cfg.sizeMax);
      sz = _lerp(cMin, cMax, zn);
      strokeW = _lerp(1.02, 1.36, zn);
      final rawSpeed = _lerp(cfg.speedMin, cfg.speedMax, 0.32 + zn * 0.68) *
          (0.88 + _rng.nextDouble() * 0.24);
      speed = isBurst ? rawSpeed : math.max(38.0, rawSpeed * 1.18);
      op = _lerp(cfg.opacityMin, cfg.opacityMax, 0.44 + zn * 0.56);
      rotSpeed = cfg.rotationSpeed *
          (_rng.nextBool() ? 1.0 : -1.0) *
          (0.32 + _rng.nextDouble() * 0.68);
    }

    // Individual slight diagonal fall angle (±7.5°) + depth-scaled ambient wind.
    final double angleOffset = (_rng.nextDouble() - 0.5) * 0.26;
    final double vx =
        cfg.wind * (0.50 + 0.65 * z) + math.sin(angleOffset) * speed;
    final double vy = math.cos(angleOffset) * speed;

    // Desynchronized dual-harmonic sway so particles never move like a pendulum.
    final double swayFreq1 =
        cfg.swayFrequency * (0.55 + _rng.nextDouble() * 0.85);
    final double swayFreq2 = swayFreq1 * (0.37 + _rng.nextDouble() * 0.19);
    final double swayAmp1 = cfg.swayAmplitude *
        (0.42 + 0.72 * z) *
        (0.72 + _rng.nextDouble() * 0.56);
    final double swayAmp2 = swayAmp1 * 0.34;

    final double maxLife;
    final double initialAge;
    final double x = _rng.nextDouble() * size.width;
    final double y;

    if (isBurst) {
      final lifeBase = (cfg.durationMs / 1000.0).clamp(0.6, 15.0);
      maxLife = lifeBase * (0.55 + _rng.nextDouble() * 0.45);
      initialAge = 0.0;
      y = -sz * 2.0 - _rng.nextDouble() * size.height * 0.25;
    } else {
      final traverseSec = (size.height + 40.0) / math.max(14.0, vy.abs());
      maxLife =
          (traverseSec * (0.92 + _rng.nextDouble() * 0.38)).clamp(7.5, 22.0);
      if (randomInitialY) {
        initialAge = _rng.nextDouble() * maxLife * 0.72;
        y = _rng.nextDouble() * size.height;
      } else {
        // 65% enter smoothly from above top edge; 35% materialize softly across
        // full height (fade-in) so bottom capsules receive uniform snowfall.
        initialAge = 0.0;
        if (_rng.nextDouble() < 0.65) {
          y = -sz * 2.0 - _rng.nextDouble() * 32.0;
        } else {
          y = _rng.nextDouble() * (size.height * 0.88);
        }
      }
    }

    return _Particle(
      x: x,
      y: y,
      vx: vx,
      vy: vy,
      size: sz,
      baseOpacity: op,
      rotation: _rng.nextDouble() * math.pi * 2,
      rotationSpeed: rotSpeed,
      swayPhase: _rng.nextDouble() * math.pi * 2,
      swayPhase2: _rng.nextDouble() * math.pi * 2,
      swayFreq1: swayFreq1,
      swayFreq2: swayFreq2,
      swayAmp1: swayAmp1,
      swayAmp2: swayAmp2,
      snowKind: snowKind,
      strokeWidth: strokeW,
      depth: z,
      driftTime: _rng.nextDouble() * 12.0,
      color: colors[index % colors.length],
      emoji: '',
      spriteIndex: -1,
      age: initialAge,
      maxLife: maxLife,
    );
  }

  _Particle _makeAmbientParticle(
    Size size, {
    required bool randomInitialY,
    required int index,
  }) {
    final cfg = widget.config;
    if (cfg.shape == 'snowflake') {
      return _makeSnowflakeParticle(
        size,
        randomInitialY: randomInitialY,
        index: index,
        isBurst: false,
      );
    }

    final colors = cfg.resolvedColors(isDark: widget.isDark);
    final emojis = cfg.resolvedEmojis;
    final speed = _lerp(cfg.speedMin, cfg.speedMax, _rng.nextDouble());
    final sz = _lerp(cfg.sizeMin, cfg.sizeMax, _rng.nextDouble());
    final op = _lerp(cfg.opacityMin, cfg.opacityMax, _rng.nextDouble());

    double x = _rng.nextDouble() * size.width;
    double y;
    double vx = cfg.wind;
    double vy;

    switch (cfg.emitter) {
      case 'rise':
        y = randomInitialY
            ? _rng.nextDouble() * size.height
            : size.height + sz * 2 + _rng.nextDouble() * 24;
        vy = -speed;
        break;
      case 'drift':
        final angle = _rng.nextDouble() * math.pi * 2;
        y = _rng.nextDouble() * size.height;
        vx = math.cos(angle) * speed * 0.55 + cfg.wind;
        vy = math.sin(angle) * speed * 0.55;
        break;
      case 'fountain':
        x = size.width * (0.25 + _rng.nextDouble() * 0.5);
        y = randomInitialY ? _rng.nextDouble() * size.height : size.height + sz;
        final ang = -math.pi / 2 + (_rng.nextDouble() - 0.5) * 0.85;
        vx = math.cos(ang) * speed + cfg.wind;
        vy = math.sin(ang) * speed;
        break;
      case 'fall':
      default:
        y = randomInitialY
            ? _rng.nextDouble() * size.height
            : -sz * 2 - _rng.nextDouble() * 28;
        vy = speed;
        break;
    }

    return _Particle(
      x: x,
      y: y,
      vx: vx,
      vy: vy,
      size: sz,
      baseOpacity: op,
      rotation: _rng.nextDouble() * math.pi * 2,
      rotationSpeed: cfg.rotationSpeed * (0.5 + _rng.nextDouble()),
      swayPhase: _rng.nextDouble() * math.pi * 2,
      swayPhase2: 0.0,
      swayFreq1: cfg.swayFrequency,
      swayFreq2: 0.0,
      swayAmp1: cfg.swayAmplitude,
      swayAmp2: 0.0,
      snowKind: 0,
      strokeWidth: 1.0,
      depth: 0.7,
      driftTime: 0.0,
      color: colors[index % colors.length],
      emoji: emojis[index % emojis.length],
      spriteIndex: _sprites.isEmpty ? -1 : index % _sprites.length,
      age: 0.0,
      maxLife: 9999.0,
    );
  }

  void _spawnBurstWave(Size size) {
    final cfg = widget.config;
    final waves = cfg.burstWaves.clamp(1, 6);
    _spawnedWaves++;
    final perWave = math.max(8, (_clampedCount / waves).round());
    final colors = cfg.resolvedColors(isDark: widget.isDark);
    final emojis = cfg.resolvedEmojis;
    final lifeBase = (cfg.durationMs / 1000.0).clamp(0.6, 15.0);

    final cx = size.width * (0.2 + _rng.nextDouble() * 0.6);
    final cy = size.height * (0.18 + _rng.nextDouble() * 0.34);

    for (int i = 0; i < perWave; i++) {
      if (cfg.shape == 'snowflake' && cfg.emitter == 'fall') {
        _particles.add(
          _makeSnowflakeParticle(
            size,
            randomInitialY: false,
            index: i,
            isBurst: true,
          ),
        );
        continue;
      }

      final speed = _lerp(cfg.speedMin, cfg.speedMax, _rng.nextDouble());
      final sz = _lerp(cfg.sizeMin, cfg.sizeMax, _rng.nextDouble());
      final op = _lerp(cfg.opacityMin, cfg.opacityMax, _rng.nextDouble());
      double x, y, vx, vy;

      switch (cfg.emitter) {
        case 'fountain':
          x = size.width * (0.28 + _rng.nextDouble() * 0.44);
          y = size.height + sz;
          final ang = -math.pi / 2 + (_rng.nextDouble() - 0.5) * 0.95;
          vx = math.cos(ang) * speed + cfg.wind;
          vy = math.sin(ang) * speed;
          break;
        case 'fall':
          x = _rng.nextDouble() * size.width;
          y = -sz * 2 - _rng.nextDouble() * size.height * 0.25;
          vx = cfg.wind + (_rng.nextDouble() - 0.5) * 35;
          vy = speed;
          break;
        case 'rise':
          x = _rng.nextDouble() * size.width;
          y = size.height + sz * 2 + _rng.nextDouble() * 40;
          vx = cfg.wind + (_rng.nextDouble() - 0.5) * 35;
          vy = -speed;
          break;
        case 'firework':
        default:
          final ang = _rng.nextDouble() * math.pi * 2;
          final radial = speed * (0.25 + _rng.nextDouble() * 0.75);
          x = cx;
          y = cy;
          vx = math.cos(ang) * radial;
          vy = math.sin(ang) * radial;
          break;
      }

      _particles.add(
        _Particle(
          x: x,
          y: y,
          vx: vx,
          vy: vy,
          size: sz,
          baseOpacity: op,
          rotation: _rng.nextDouble() * math.pi * 2,
          rotationSpeed: cfg.rotationSpeed *
              (_rng.nextBool() ? 1 : -1) *
              (0.5 + _rng.nextDouble()),
          swayPhase: _rng.nextDouble() * math.pi * 2,
          swayPhase2: 0.0,
          swayFreq1: cfg.swayFrequency,
          swayFreq2: 0.0,
          swayAmp1: cfg.swayAmplitude,
          swayAmp2: 0.0,
          snowKind: 0,
          depth: 0.5 + _rng.nextDouble() * 0.5,
          strokeWidth: 1.0,
          driftTime: 0.0,
          color: colors[i % colors.length],
          emoji: emojis[i % emojis.length],
          spriteIndex: _sprites.isEmpty ? -1 : i % _sprites.length,
          age: 0.0,
          maxLife: lifeBase * (0.55 + _rng.nextDouble() * 0.45),
        ),
      );
    }
  }

  void _onTick(Duration elapsed) {
    if (_appPaused || _completed || !mounted) return;
    if (MediaQuery.maybeDisableAnimationsOf(context) == true) return;

    final dt = _lastElapsed == Duration.zero
        ? 0.016
        : ((elapsed - _lastElapsed).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _lastElapsed = elapsed;
    _elapsedSec += dt;

    if (_lastSize == Size.zero) return;

    final cfg = widget.config;
    if (widget.isBurst) {
      final totalWaves = cfg.burstWaves.clamp(1, 6);
      if (_spawnedWaves < totalWaves) {
        final waveInterval = (cfg.durationMs / 1000.0) * 0.45 / totalWaves;
        if (_elapsedSec >= _spawnedWaves * waveInterval) {
          _spawnBurstWave(_lastSize);
        }
      }
    }

    final isSnowflake = cfg.shape == 'snowflake';
    final shelfCtrl = _shelfController;
    final accumulateActive = _shouldAccumulate &&
        shelfCtrl != null &&
        shelfCtrl.activeListenable.value;
    bool anyAlive = false;
    for (int i = 0; i < _particles.length; i++) {
      final pt = _particles[i];
      pt.age += dt;
      if (widget.isBurst && pt.age >= pt.maxLife) {
        continue;
      }
      anyAlive = true;
      final prevY = pt.y;
      pt.vy += cfg.gravity * dt;
      pt.x += pt.vx * dt;
      pt.y += pt.vy * dt;
      pt.rotation += pt.rotationSpeed * dt;
      pt.driftTime += dt;

      if (accumulateActive && pt.depth >= 0.16) {
        final swayOffset = math.sin(
                pt.driftTime * pt.swayFreq1 * math.pi * 2 + pt.swayPhase) *
            pt.swayAmp1 +
            math.sin(
                pt.driftTime * pt.swayFreq2 * math.pi * 2 + pt.swayPhase2) *
                pt.swayAmp2;
        if (shelfCtrl.tryCatchSnowflake(
          x: pt.x + swayOffset,
          prevY: prevY,
          nextY: pt.y,
          size: pt.size,
          snowKind: pt.snowKind,
          color: pt.color,
          catchProbability: 0.36,
        )) {
          _particles[i] = _makeAmbientParticle(
            _lastSize,
            randomInitialY: false,
            index: i,
          );
          continue;
        }
      }

      if (!widget.isBurst) {
        final margin = pt.size * 3 + 20;
        if (isSnowflake &&
            (pt.age >= pt.maxLife || pt.y > _lastSize.height + margin)) {
          _particles[i] = _makeAmbientParticle(
            _lastSize,
            randomInitialY: false,
            index: i,
          );
          continue;
        }
        if (cfg.emitter == 'rise') {
          if (pt.y < -margin) {
            pt.y = _lastSize.height + margin;
            pt.x = _rng.nextDouble() * _lastSize.width;
          }
        } else if (cfg.emitter == 'drift') {
          if (pt.y < -margin) pt.y = _lastSize.height + margin;
          if (pt.y > _lastSize.height + margin) pt.y = -margin;
        } else if (cfg.emitter == 'fountain') {
          if (pt.y > _lastSize.height + margin && pt.vy > 0) {
            _particles[i] = _makeAmbientParticle(
              _lastSize,
              randomInitialY: false,
              index: i,
            );
            continue;
          }
        } else {
          if (pt.y > _lastSize.height + margin) {
            pt.y = -margin;
            pt.x = _rng.nextDouble() * _lastSize.width;
          }
        }
        if (pt.x > _lastSize.width + margin) pt.x = -margin;
        if (pt.x < -margin) pt.x = _lastSize.width + margin;
      }
    }

    if (widget.isBurst &&
        !anyAlive &&
        _spawnedWaves >= cfg.burstWaves.clamp(1, 6)) {
      _completed = true;
      _ticker.stop();
      widget.onCompleted?.call();
      return;
    }

    if (accumulateActive) {
      shelfCtrl.stepSimulation(dt);
    }

    _tickNotifier.notify();
  }

  static double _lerp(double a, double b, double t) => a + (b - a) * t;

  @override
  void dispose() {
    if (_ownsShelfActivation) {
      _ownsShelfActivation = false;
      _deferDisableShelf(_shelfController);
    }
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _tickNotifier.dispose();
    for (final tp in _emojiPainters.values) {
      tp.dispose();
    }
    _emojiPainters.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final double opacityScale =
        widget.respectWallpaperContrast && !widget.isBurst ? 0.92 : 1.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        if (size.width > 0 && size.height > 0 && size != _lastSize) {
          final wasZero = _lastSize == Size.zero;
          _lastSize = size;
          if (wasZero || _particles.isEmpty) {
            _seedInitial(size);
          } else {
            _syncAmbientParticleCount(size);
          }
        }

        final scene = _ParticlesScene(
          emitter: widget.config.emitter,
          shape: widget.config.shape,
          count: _clampedCount,
          isBurst: widget.isBurst,
          isDark: widget.isDark,
          opacityScale: opacityScale,
          viewportSize: size,
          spritesReadyCount: _spritesReadyCount,
        );

        return CustomPaint(
          size: Size.infinite,
          isComplex: false,
          willChange: !_appPaused && !_completed,
          painter: _ChatEffectParticlesPainter(
            scene: scene,
            particles: _particles,
            config: widget.config,
            sprites: _sprites,
            elapsedSecRead: () => _elapsedSec,
            painterForEmoji: _painterForEmoji,
            repaint: _tickNotifier,
          ),
        );
      },
    );
  }
}

class _Particle {
  double x;
  double y;
  double vx;
  double vy;
  final double size;
  final double baseOpacity;
  double rotation;
  final double rotationSpeed;
  final double swayPhase;
  final double swayPhase2;
  final double swayFreq1;
  final double swayFreq2;
  final double swayAmp1;
  final double swayAmp2;
  final int snowKind;
  final double strokeWidth;
  final double depth;
  double driftTime;
  final Color color;
  final String emoji;
  final int spriteIndex;
  double age;
  final double maxLife;

  _Particle({
    required this.x,
    required this.y,
    required this.vx,
    required this.vy,
    required this.size,
    required this.baseOpacity,
    required this.rotation,
    required this.rotationSpeed,
    required this.swayPhase,
    required this.swayPhase2,
    required this.swayFreq1,
    required this.swayFreq2,
    required this.swayAmp1,
    required this.swayAmp2,
    required this.snowKind,
    required this.strokeWidth,
    required this.depth,
    required this.driftTime,
    required this.color,
    required this.emoji,
    required this.spriteIndex,
    required this.age,
    required this.maxLife,
  });
}

class _ChatEffectParticlesPainter extends CustomPainter {
  final _ParticlesScene scene;
  final List<_Particle> particles;
  final ChatEffectParticleConfig config;
  final List<ui.Image?> sprites;
  final double Function() elapsedSecRead;
  final TextPainter Function(String emoji, double size) painterForEmoji;

  // Hoisted Paints — zero allocations inside paint().
  final Paint _fillPaint = Paint()..style = PaintingStyle.fill;
  final Paint _strokePaint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final Paint _spritePaint = Paint()..filterQuality = FilterQuality.medium;
  final Paint _emojiLayerPaint = Paint();

  // Pre-built unit-radius (R = 1.0) vector crystal & primitive paths — zero Path() in paint().
  static final Path _unitCrystalA = _buildCrystalPath(
    twigs: const [(anchor: 0.54, len: 0.36)],
  );
  static final Path _unitCrystalB = _buildCrystalPath(
    twigs: const [
      (anchor: 0.46, len: 0.35),
      (anchor: 0.76, len: 0.19),
    ],
  );
  static final Path _unitDiamond = Path()
    ..moveTo(0, -1.25)
    ..lineTo(0.85, 0)
    ..lineTo(0, 1.25)
    ..lineTo(-0.85, 0)
    ..close();
  static final Path _unitPetal = Path()
    ..moveTo(0, -1.3)
    ..quadraticBezierTo(1.1, -0.2, 0, 1.1)
    ..quadraticBezierTo(-1.1, -0.2, 0, -1.3)
    ..close();
  static final Path _unitStar5 = _buildStarPath(5, 0.45);
  static final Path _unitSpark4 = _buildStarPath(4, 0.32);

  static Path _buildCrystalPath({
    required List<({double anchor, double len})> twigs,
  }) {
    final path = Path();
    const double branchAngle = math.pi / 3.0;
    for (int k = 0; k < 6; k++) {
      final double ang = k * (math.pi / 3.0);
      final double ux = math.cos(ang);
      final double uy = math.sin(ang);
      path.moveTo(0.0, 0.0);
      path.lineTo(ux, uy);
      for (final twig in twigs) {
        final double ax = ux * twig.anchor;
        final double ay = uy * twig.anchor;
        final double angPlus = ang + branchAngle;
        final double angMinus = ang - branchAngle;
        path.moveTo(ax, ay);
        path.lineTo(
          ax + math.cos(angPlus) * twig.len,
          ay + math.sin(angPlus) * twig.len,
        );
        path.moveTo(ax, ay);
        path.lineTo(
          ax + math.cos(angMinus) * twig.len,
          ay + math.sin(angMinus) * twig.len,
        );
      }
    }
    return path;
  }

  static Path _buildStarPath(int points, double innerRatio) {
    final path = Path();
    for (int i = 0; i < points * 2; i++) {
      final rad = i.isEven ? 1.25 : innerRatio;
      final ang = (i * math.pi / points) - math.pi / 2;
      final px = math.cos(ang) * rad;
      final py = math.sin(ang) * rad;
      if (i == 0) {
        path.moveTo(px, py);
      } else {
        path.lineTo(px, py);
      }
    }
    path.close();
    return path;
  }

  static double _smoothstep(double edge0, double edge1, double x) {
    final t = ((x - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
  }

  _ChatEffectParticlesPainter({
    required this.scene,
    required this.particles,
    required this.config,
    required this.sprites,
    required this.elapsedSecRead,
    required this.painterForEmoji,
    required Listenable repaint,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final shape = scene.shape;
    final isBurst = scene.isBurst;
    final opacityScale = scene.opacityScale;
    final swayAmp = config.swayAmplitude;
    final swayFreq = config.swayFrequency;
    final elapsedSec = elapsedSecRead();
    final isSnowflake = shape == 'snowflake';

    for (final pt in particles) {
      if (isBurst && pt.age >= pt.maxLife) continue;
      double alpha = pt.baseOpacity * opacityScale;

      if (isBurst) {
        final lifeProgress = (pt.age / pt.maxLife).clamp(0.0, 1.0);
        // Smooth ease-out fade in the second half of particle life
        final fade = lifeProgress < 0.25
            ? (lifeProgress / 0.25)
            : (1.0 - ((lifeProgress - 0.25) / 0.75));
        alpha *= fade.clamp(0.0, 1.0);
      } else if (isSnowflake) {
        final t = (pt.age / pt.maxLife).clamp(0.0, 1.0);
        final fadeIn = _smoothstep(0.0, 0.18, t);
        final fadeOut = 1.0 - _smoothstep(0.75, 1.0, t);
        final bottomFeather =
            1.0 - _smoothstep(size.height - 26.0, size.height + 12.0, pt.y);
        final glint = pt.snowKind > 0
            ? (0.94 + 0.06 * math.cos(pt.rotation * 3.0))
            : 1.0;
        alpha *= fadeIn * fadeOut * bottomFeather * glint;
      }

      if (alpha <= 0.01) continue;

      final double swayOffset;
      if (isSnowflake) {
        swayOffset = math.sin(
                pt.driftTime * pt.swayFreq1 * math.pi * 2 + pt.swayPhase) *
            pt.swayAmp1 +
            math.sin(
                pt.driftTime * pt.swayFreq2 * math.pi * 2 + pt.swayPhase2) *
                pt.swayAmp2;
      } else {
        swayOffset = swayAmp > 0
            ? math.sin(elapsedSec * swayFreq * math.pi * 2 + pt.swayPhase) *
                swayAmp
            : 0.0;
      }

      final dx = pt.x + swayOffset;
      final dy = pt.y;
      final clampedAlpha = alpha.clamp(0.0, 1.0);

      if (isSnowflake) {
        if (pt.snowKind == 0) {
          _fillPaint.color = pt.color.withValues(alpha: clampedAlpha);
          canvas.drawCircle(Offset(dx, dy), pt.size, _fillPaint);
        } else {
          canvas.save();
          canvas.translate(dx, dy);
          canvas.rotate(pt.rotation);
          canvas.scale(pt.size);
          _strokePaint
            ..color = pt.color.withValues(alpha: clampedAlpha)
            ..strokeWidth = pt.strokeWidth / pt.size;
          canvas.drawPath(
            pt.snowKind == 2 ? _unitCrystalB : _unitCrystalA,
            _strokePaint,
          );
          canvas.restore();
        }
        continue;
      }

      canvas.save();
      canvas.translate(dx, dy);
      if (pt.rotation != 0) {
        canvas.rotate(pt.rotation);
      }

      if (shape == 'sprite' &&
          pt.spriteIndex >= 0 &&
          pt.spriteIndex < sprites.length &&
          sprites[pt.spriteIndex] != null) {
        final img = sprites[pt.spriteIndex]!;
        final dstSize = pt.size * 2.6;
        _spritePaint.color = Color.fromRGBO(255, 255, 255, clampedAlpha);
        canvas.drawImageRect(
          img,
          Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
          Rect.fromCenter(center: Offset.zero, width: dstSize, height: dstSize),
          _spritePaint,
        );
      } else if (shape == 'emoji') {
        final tp = painterForEmoji(pt.emoji, pt.size);
        if (clampedAlpha < 0.99) {
          _emojiLayerPaint.color = Color.fromRGBO(255, 255, 255, clampedAlpha);
          canvas.saveLayer(
            Rect.fromCenter(
                center: Offset.zero,
                width: tp.width + 4,
                height: tp.height + 4),
            _emojiLayerPaint,
          );
          tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
          canvas.restore();
        } else {
          tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
        }
      } else {
        _fillPaint.color = pt.color.withValues(alpha: clampedAlpha);
        _drawPrimitive(canvas, shape, pt.size);
      }

      canvas.restore();
    }
  }

  void _drawPrimitive(Canvas canvas, String shape, double r) {
    switch (shape) {
      case 'ribbon':
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
                center: Offset.zero, width: r * 2.2, height: r * 0.85),
            Radius.circular(r * 0.25),
          ),
          _fillPaint,
        );
        break;
      case 'line':
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
                center: Offset.zero,
                width: math.max(1.2, r * 0.35),
                height: r * 3.0),
            Radius.circular(r * 0.2),
          ),
          _fillPaint,
        );
        break;
      case 'diamond':
        canvas.scale(r);
        canvas.drawPath(_unitDiamond, _fillPaint);
        break;
      case 'petal':
        canvas.scale(r);
        canvas.drawPath(_unitPetal, _fillPaint);
        break;
      case 'star':
        canvas.scale(r);
        canvas.drawPath(_unitStar5, _fillPaint);
        break;
      case 'spark':
        canvas.scale(r);
        canvas.drawPath(_unitSpark4, _fillPaint);
        break;
      case 'circle':
      default:
        canvas.drawCircle(Offset.zero, r, _fillPaint);
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _ChatEffectParticlesPainter oldDelegate) =>
      oldDelegate.scene != scene;
}
