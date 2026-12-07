import 'package:flutter/material.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';
import 'package:provider/provider.dart';
import 'package:theav_blur/theav_blur.dart';
import 'glass_mode.dart';
import 'power_saving_provider.dart';
import 'settings_service.dart';

export 'glass_mode.dart';

/// Провайдер для реактивного управления состоянием Liquid Glass дизайна,
/// а также углом освещения и степенью размытия.
///
/// Поддерживает три режима стекла:
/// - [GlassMode.disabled] — классический дизайн без стекла
/// - [GlassMode.lite] — облегчённый стеклянный дизайн (FakeGlass)
/// - [GlassMode.full] — полноценный стеклянный дизайн (LiquidGlass)
///
/// Угол освещения: фиксированный/настраиваемый угол (по умолчанию 62°).
class LiquidGlassProvider extends ChangeNotifier {
  final SettingsService _settingsService = SettingsService();

  GlassMode _mode = GlassMode.disabled;
  double _lightAngle = 62.0;
  double _blur = 8.0;
  bool _shaderBlur = true;

  /// Текущий режим Liquid Glass дизайна.
  GlassMode get mode => _mode;

  /// Включено ли однопроходное размытие внутри шейдера (5.2.0) вместо Гаусса движка.
  bool get shaderBlur => _shaderBlur;

  /// Активен ли сейчас шейдерный блюр (учитывает режим full и энергосбережение).
  bool get isShaderBlurActive =>
      mode == GlassMode.full &&
      _shaderBlur &&
      PowerSavingProvider.instance.allowBlur;

  /// Включён ли какой-либо стеклянный дизайн (lite или full).
  bool get enabled => mode != GlassMode.disabled;

  /// Включён ли облегчённый режим (FakeGlass).
  bool get isLite => mode == GlassMode.lite;

  /// Включён ли полный режим (LiquidGlass).
  bool get isFull => mode == GlassMode.full;

  /// Доступность Liquid Glass на текущей платформе
  bool get isSupported => SettingsService.isLiquidGlassSupported;

  /// Угол освещения (в градусах, 0°..360°)
  double get lightAngle => _lightAngle;

  /// Для обратной совместимости
  double get manualLightAngle => _lightAngle;

  /// Степень размытия заднего плана (blur sigma)
  double get blur => PowerSavingProvider.instance.allowBlur ? _blur : 0.0;

  /// Степень размытия заднего плана (blur sigma) для передачи в LiquidGlassLens
  double get blurEffect => PowerSavingProvider.instance.allowBlur ? _blur : 0.0;

  /// Вычисляет итоговый угол освещения для передачи в шейдеры/виджеты.
  /// Стабилен и не вызывает ненужных перерисовок.
  double getEffectiveLightAngle({bool reduceMotion = false}) {
    if (reduceMotion || !PowerSavingProvider.instance.allowAnimations) {
      return 62.0;
    }
    return _lightAngle;
  }

  /// Создает унифицированный [LiquidGlassStyle] для приложения Theaver,
  /// адаптированный под текущую тему, угол освещения и режим (full/lite).
  LiquidGlassStyle createStyle({
    BuildContext? context,
    double cornerRadius = 0,
    LiquidGlassCornerStyle cornerStyle = LiquidGlassCornerStyle.continuousRoundedRectangle,
    LiquidGlassClipQuality clipQuality = LiquidGlassClipQuality.roundedRectangle,
    LiquidGlassShape? shape,
    Color? color,
    double? blur,
    LiquidGlassShadow? shadow,
    double refractionIndex = 1.1,
    double refractionWidth = 24.0,
    double dispersion = 0.0,
    double saturation = 1.2,
    double borderWidth = 1.25,
    Color? borderColor,
    bool includeGlow = false,
    bool? isLiteOverride,
    bool? isDarkOverride,
    LiquidGlassAdaptivity? adaptivity,
  }) {
    final powerSavingBlurDisabled = !PowerSavingProvider.instance.allowBlur;
    final powerSavingAnimDisabled =
        !PowerSavingProvider.instance.allowAnimations;
    final isDark = isDarkOverride ??
        (context != null
            ? Theme.of(context).brightness == Brightness.dark
            : true);
    final reduceMotion = powerSavingAnimDisabled ||
        (context != null ? MediaQuery.disableAnimationsOf(context) : false);
    final angle = getEffectiveLightAngle(reduceMotion: reduceMotion);
    final lite = powerSavingBlurDisabled ? true : (isLiteOverride ?? isLite);
    final bool isUltraDark = isDark &&
        context != null &&
        Theme.of(context).scaffoldBackgroundColor.computeLuminance() < 0.015;
    syncEngineConfiguration(isUltraDarkBackdrop: isUltraDark);

    final defaultColor = isDark
        ? const Color(0x33202025)
        : const Color(0x66FFFFFF);

    final effectiveShape = shape ??
        LiquidGlassShape(
          cornerRadius: cornerRadius,
          cornerStyle: cornerStyle,
          clipQuality: clipQuality,
        );

    // Адаптивная окантовка (specular):
    // - На тёмной теме: borderColor ?? null (при null шейдер автоматически берёт
    //   цвет фона под гранью и высветляет его через rimLift, создавая естественный блик)
    // - На светлой теме: borderColor ?? const Color(0xCC2C2C2E) (тёмно-графитовая окантовка,
    //   устраняющая белый ореол и формирующая тёмный оптический контур)
    final effectiveBorderColor =
        borderColor ?? (isDark ? null : const Color(0xCC2C2C2E));

    final specular = borderWidth > 0
        ? LiquidGlassLight.specular(
            thickness: borderWidth * 4.0,
            sharpness: 0.5,
            angle: angle,
            spread: 0.9,
            intensity: isDark ? 1.0 : 0.75,
            oppositeIntensity: 1.0,
            color: effectiveBorderColor,
          )
        : const LiquidGlassLight.specular(thickness: 0);

    final glow = (borderWidth > 0 && includeGlow)
        ? LiquidGlassLight.glow(
            thickness: borderWidth * 8.0,
            angle: angle + 90,
            spread: 0.5,
            intensity: isDark ? 0.3 : 0.2,
            color: effectiveBorderColor,
          )
        : null;

    return LiquidGlassStyle(
      shape: effectiveShape,
      color: color ?? defaultColor,
      blur: powerSavingBlurDisabled ? 0.0 : (blur ?? _blur),
      shadow: shadow,
      specular: specular,
      glow: glow,
      refractionIndex: refractionIndex,
      refractionWidth: refractionWidth,
      dispersion: dispersion,
      saturation: saturation,
      adaptivity: adaptivity,
      liteGlass: lite,
    );
  }

  /// Синхронизирует глобальную конфигурацию пакета `liquid_glass_easy` (5.2.0)
  /// и `theav_blur`.
  void syncEngineConfiguration({bool? isUltraDarkBackdrop}) {
    BlurConfig.enabled = PowerSavingProvider.instance.allowBlur;
    LiquidGlassConfiguration.shapeCache = true;
    final LiquidGlassBlurMethod method = isShaderBlurActive
        ? LiquidGlassBlurMethod.shader
        : LiquidGlassBlurMethod.engine;
    LiquidGlassConfiguration.blurMethod = method;
    LiquidGlassConfiguration.batchBlurMethod = method;
    if (isUltraDarkBackdrop != null) {
      LiquidGlassConfiguration.rimLiftOnDark = !isUltraDarkBackdrop;
    }
  }

  /// Масштабирует [base] при использовании [LiquidGlassLens.opacity] (< 1.0):
  /// при активном [LiquidGlassBlurMethod.engine] пропорционально ослабляет
  /// движковый Gaussian `blur` и прозрачность контактной тени [LiquidGlassShadow].
  LiquidGlassStyle scaleStyleForLensOpacity(
    LiquidGlassStyle base,
    double opacity,
  ) {
    final double op = opacity.clamp(0.0, 1.0);
    if (op >= 0.999) return base;
    final bool isEngineBlur = !isShaderBlurActive;
    final LiquidGlassShadow? scaledShadow = base.shadow == null
        ? null
        : LiquidGlassShadow(
            key: base.shadow!.key,
            blur: base.shadow!.blur,
            opacity: base.shadow!.opacity * op,
            color: base.shadow!.color,
            offset: base.shadow!.offset,
            cornerRadius: base.shadow!.cornerRadius,
            scale: base.shadow!.scale,
            inset: base.shadow!.inset,
            visible: base.shadow!.visible,
            insideGlass: base.shadow!.insideGlass,
            child: base.shadow!.child,
          );
    return base.copyWith(
      blur: isEngineBlur ? base.blur * op : base.blur,
      shadow: scaledShadow,
    );
  }

  /// Инициализация из SettingsService
  void init() {
    _mode = _settingsService.glassMode;
    _lightAngle = _settingsService.manualLightAngle;
    _blur = _settingsService.glassBlur;
    _shaderBlur = _settingsService.glassShaderBlur;
    syncEngineConfiguration();
    notifyListeners();
  }

  /// Установить режим Liquid Glass дизайна
  Future<void> setMode(GlassMode value) async {
    if (_mode == value) {
      syncEngineConfiguration();
      return;
    }
    _mode = value;
    syncEngineConfiguration();
    await _settingsService.saveGlassMode(value);
    notifyListeners();
  }

  /// Переключить метод размытия (шейдерное зерно vs классический Гаусс)
  Future<void> setShaderBlur(bool value) async {
    if (_shaderBlur == value) {
      syncEngineConfiguration();
      return;
    }
    _shaderBlur = value;
    syncEngineConfiguration();
    await _settingsService.saveGlassShaderBlur(value);
    notifyListeners();
  }

  /// Переключить между disabled и последним активным режимом
  Future<void> toggle() async {
    if (_mode == GlassMode.disabled) {
      await setMode(GlassMode.full);
    } else {
      await setMode(GlassMode.disabled);
    }
  }

  /// Задать угол освещения (0°..360°)
  Future<void> setManualLightAngle(double angle, {bool persist = true}) async {
    final clamped = angle.clamp(0.0, 360.0);
    final changed = _lightAngle != clamped;
    if (!changed && !persist) return;
    _lightAngle = clamped;
    if (changed) {
      notifyListeners();
    }
    if (persist) {
      await _settingsService.saveManualLightAngle(clamped);
    }
  }

  /// Задать степень размытия стекла (0..30)
  Future<void> setBlur(double blur, {bool persist = true}) async {
    final clamped = blur.clamp(0.0, 30.0);
    final changed = _blur != clamped;
    if (!changed && !persist) return;
    _blur = clamped;
    syncEngineConfiguration();
    if (changed) {
      notifyListeners();
    }
    if (persist) {
      await _settingsService.saveGlassBlur(clamped);
    }
  }

  /// Safely looks up [LiquidGlassProvider] in [context] without throwing
  /// [ProviderNotFoundException] when rendered outside the main provider tree.
  static LiquidGlassProvider? maybeOf(
    BuildContext context, {
    bool listen = true,
  }) {
    try {
      return Provider.of<LiquidGlassProvider>(context, listen: listen);
    } catch (_) {
      return null;
    }
  }

  /// Returns the effective [GlassMode] for [context], falling back to
  /// [GlassMode.disabled] if no provider exists or hardware glass is unsupported.
  static GlassMode glassModeOf(
    BuildContext context, {
    bool listen = true,
  }) {
    final provider = maybeOf(context, listen: listen);
    if (provider == null || !provider.isSupported) {
      return GlassMode.disabled;
    }
    return provider.mode;
  }
}
