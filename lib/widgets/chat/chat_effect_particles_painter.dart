import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../models/chat_effect_models.dart';
import '../../services/chat_effects_service.dart';

/// Stateful 60fps parametric particle emitter widget for both continuous `ambient`
/// backgrounds and one-shot `burst` celebrations.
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
  State<ChatEffectParticlesView> createState() => _ChatEffectParticlesViewState();
}

class _ChatEffectParticlesViewState extends State<ChatEffectParticlesView>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final Ticker _ticker;
  final math.Random _rng = math.Random();
  final List<_Particle> _particles = <_Particle>[];
  final List<ui.Image?> _sprites = <ui.Image?>[];
  final Map<String, TextPainter> _emojiPainters = <String, TextPainter>{};

  Size _lastSize = Size.zero;
  Duration _lastElapsed = Duration.zero;
  double _elapsedSec = 0.0;
  int _spawnedWaves = 0;
  bool _appPaused = false;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSprites();
    _ticker = createTicker(_onTick)..start();
  }

  @override
  void didUpdateWidget(covariant ChatEffectParticlesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.config.spriteUrls != widget.config.spriteUrls) {
      _loadSprites();
    }
    if (oldWidget.config.emitter != widget.config.emitter ||
        oldWidget.config.count != widget.config.count ||
        oldWidget.isDark != widget.isDark) {
      _particles.clear();
      _spawnedWaves = 0;
      _elapsedSec = 0.0;
      _completed = false;
      if (_lastSize != Size.zero) {
        _seedInitial(_lastSize);
      }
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

    for (int i = 0; i < urls.length; i++) {
      final cached = ChatEffectsService.getCachedSpriteSync(urls[i]);
      if (cached != null) {
        _sprites[i] = cached;
      } else {
        final idx = i;
        ChatEffectsService.loadSpriteImage(urls[idx]).then((img) {
          if (!mounted || idx >= _sprites.length) return;
          _sprites[idx] = img;
        });
      }
    }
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

  void _seedInitial(Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    _particles.clear();
    if (widget.isBurst) {
      _spawnedWaves = 0;
      _spawnBurstWave(size);
    } else {
      final count = _clampedCount;
      for (int i = 0; i < count; i++) {
        _particles.add(_makeAmbientParticle(size, randomInitialY: true, index: i));
      }
    }
  }

  _Particle _makeAmbientParticle(Size size, {required bool randomInitialY, required int index}) {
    final cfg = widget.config;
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
        y = randomInitialY ? _rng.nextDouble() * size.height : size.height + sz * 2 + _rng.nextDouble() * 24;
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
        y = randomInitialY ? _rng.nextDouble() * size.height : -sz * 2 - _rng.nextDouble() * 28;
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
          rotationSpeed: cfg.rotationSpeed * (_rng.nextBool() ? 1 : -1) * (0.5 + _rng.nextDouble()),
          swayPhase: _rng.nextDouble() * math.pi * 2,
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
    if (_appPaused || _completed) return;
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

    bool anyAlive = false;
    for (int i = 0; i < _particles.length; i++) {
      final pt = _particles[i];
      pt.age += dt;
      if (widget.isBurst && pt.age >= pt.maxLife) {
        continue;
      }
      anyAlive = true;
      pt.vy += cfg.gravity * dt;
      pt.x += pt.vx * dt;
      pt.y += pt.vy * dt;
      pt.rotation += pt.rotationSpeed * dt;

      if (!widget.isBurst) {
        final margin = pt.size * 3 + 20;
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
            _particles[i] = _makeAmbientParticle(_lastSize, randomInitialY: false, index: i);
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

    if (widget.isBurst && !anyAlive && _spawnedWaves >= cfg.burstWaves.clamp(1, 6)) {
      _completed = true;
      _ticker.stop();
      widget.onCompleted?.call();
      return;
    }

    if (mounted) {
      setState(() {});
    }
  }

  static double _lerp(double a, double b, double t) => a + (b - a) * t;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    for (final tp in _emojiPainters.values) {
      tp.dispose();
    }
    _emojiPainters.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        if (size.width > 0 && size.height > 0 && size != _lastSize) {
          final wasZero = _lastSize == Size.zero;
          _lastSize = size;
          if (wasZero || _particles.isEmpty) {
            _seedInitial(size);
          }
        }
        return CustomPaint(
          size: Size.infinite,
          painter: _ChatEffectParticlesPainter(
            particles: _particles,
            config: widget.config,
            sprites: _sprites,
            isBurst: widget.isBurst,
            elapsedSec: _elapsedSec,
            opacityScale: widget.respectWallpaperContrast && !widget.isBurst ? 0.92 : 1.0,
            painterForEmoji: _painterForEmoji,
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
    required this.color,
    required this.emoji,
    required this.spriteIndex,
    required this.age,
    required this.maxLife,
  });
}

class _ChatEffectParticlesPainter extends CustomPainter {
  final List<_Particle> particles;
  final ChatEffectParticleConfig config;
  final List<ui.Image?> sprites;
  final bool isBurst;
  final double elapsedSec;
  final double opacityScale;
  final TextPainter Function(String emoji, double size) painterForEmoji;

  final Paint _fillPaint = Paint()..style = PaintingStyle.fill;
  final Paint _spritePaint = Paint()..filterQuality = FilterQuality.medium;

  _ChatEffectParticlesPainter({
    required this.particles,
    required this.config,
    required this.sprites,
    required this.isBurst,
    required this.elapsedSec,
    required this.opacityScale,
    required this.painterForEmoji,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final shape = config.shape;
    final swayAmp = config.swayAmplitude;
    final swayFreq = config.swayFrequency;

    for (final pt in particles) {
      if (isBurst && pt.age >= pt.maxLife) continue;
      double alpha = pt.baseOpacity * opacityScale;
      if (isBurst) {
        final lifeProgress = (pt.age / pt.maxLife).clamp(0.0, 1.0);
        // Smooth ease-out fade in the second half of particle life
        final fade = lifeProgress < 0.25 ? (lifeProgress / 0.25) : (1.0 - ((lifeProgress - 0.25) / 0.75));
        alpha *= fade.clamp(0.0, 1.0);
      }
      if (alpha <= 0.01) continue;

      final dx = pt.x +
          (swayAmp > 0
              ? math.sin(elapsedSec * swayFreq * math.pi * 2 + pt.swayPhase) * swayAmp
              : 0.0);
      final dy = pt.y;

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
        _spritePaint.color = Color.fromRGBO(255, 255, 255, alpha.clamp(0.0, 1.0));
        canvas.drawImageRect(
          img,
          Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
          Rect.fromCenter(center: Offset.zero, width: dstSize, height: dstSize),
          _spritePaint,
        );
      } else if (shape == 'emoji') {
        final tp = painterForEmoji(pt.emoji, pt.size);
        if (alpha < 0.99) {
          canvas.saveLayer(
            Rect.fromCenter(center: Offset.zero, width: tp.width + 4, height: tp.height + 4),
            Paint()..color = Color.fromRGBO(255, 255, 255, alpha.clamp(0.0, 1.0)),
          );
          tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
          canvas.restore();
        } else {
          tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
        }
      } else {
        _fillPaint.color = pt.color.withValues(alpha: alpha.clamp(0.0, 1.0));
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
            Rect.fromCenter(center: Offset.zero, width: r * 2.2, height: r * 0.85),
            Radius.circular(r * 0.25),
          ),
          _fillPaint,
        );
        break;
      case 'line':
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset.zero, width: math.max(1.2, r * 0.35), height: r * 3.0),
            Radius.circular(r * 0.2),
          ),
          _fillPaint,
        );
        break;
      case 'diamond':
        final path = Path()
          ..moveTo(0, -r * 1.25)
          ..lineTo(r * 0.85, 0)
          ..lineTo(0, r * 1.25)
          ..lineTo(-r * 0.85, 0)
          ..close();
        canvas.drawPath(path, _fillPaint);
        break;
      case 'petal':
        final path = Path()
          ..moveTo(0, -r * 1.3)
          ..quadraticBezierTo(r * 1.1, -r * 0.2, 0, r * 1.1)
          ..quadraticBezierTo(-r * 1.1, -r * 0.2, 0, -r * 1.3)
          ..close();
        canvas.drawPath(path, _fillPaint);
        break;
      case 'star':
      case 'spark':
        final points = shape == 'spark' ? 4 : 5;
        final inner = shape == 'spark' ? r * 0.32 : r * 0.45;
        final path = Path();
        for (int i = 0; i < points * 2; i++) {
          final rad = i.isEven ? r * 1.25 : inner;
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
        canvas.drawPath(path, _fillPaint);
        break;
      case 'circle':
      default:
        canvas.drawCircle(Offset.zero, r, _fillPaint);
        break;
    }
  }

  @override
  bool shouldRepaint(covariant _ChatEffectParticlesPainter oldDelegate) => true;
}
