#include <flutter/runtime_effect.glsl>

precision highp float;

// Auto-bound by Flutter's ImageFilter.shader (slot 0..1 and sampler 0).
uniform vec2 u_size;
uniform sampler2D u_tex;

// [2..5]  Widget rect in surface physical pixels (left, top, width, height).
uniform vec4 u_rect;
// [6..9]  x=maxSigmaPx, y=progress(0..1), z=maskMode(0..6), w=flags
//         flags bit0 (1.0): local/ImageFiltered texture (preserve alpha, origin 0)
//         flags bit1 (2.0): alphaDissolve enabled
uniform vec4 u_params;
// [10..13] Edge mode (0..3): x=blurExtentFrac, y=dissolveExtentFrac, z=mirrorSplitFrac, w=unused
//          Radial mode (4..5): x=centerNormX, y=centerNormY, z=innerRadius, w=outerRadius
uniform vec4 u_extra;
// [14..17] Straight-alpha tint color (r, g, b, maxAlpha).
uniform vec4 u_tintColor;
// [18..21] x=saturation, y=maxTaps(6..20), z=dpr, w=tintProgress(0..1)
uniform vec4 u_style;
// [22..29] 8-point LUT for blur falloff (d=0 at edge -> 1.0, d=1 at boundary -> 0.0).
uniform vec4 u_blurCurveA;
uniform vec4 u_blurCurveB;
// [30..37] 8-point LUT for tint or alpha-dissolve falloff.
uniform vec4 u_tintCurveA;
uniform vec4 u_tintCurveB;

out vec4 frag_color;

#define MAX_TAPS 20

vec2 renderTexUv(vec2 uv) {
#if defined(IMPELLER_TARGET_OPENGLES) && !defined(IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED)
    uv.y = 1.0 - uv.y;
#endif
    return uv;
}

float ign(vec2 p) {
    return fract(52.9829189 * fract(dot(p, vec2(0.06711056, 0.00583715))));
}

float sampleLut(float idx, vec4 a, vec4 b) {
    if (idx < 0.5) return a.x;
    if (idx < 1.5) return a.y;
    if (idx < 2.5) return a.z;
    if (idx < 3.5) return a.w;
    if (idx < 4.5) return b.x;
    if (idx < 5.5) return b.y;
    if (idx < 6.5) return b.z;
    return b.w;
}

float evalCurve(float d, vec4 a, vec4 b) {
    float x = clamp(d, 0.0, 1.0) * 7.0;
    float i0 = floor(x);
    float i1 = min(i0 + 1.0, 7.0);
    return mix(sampleLut(i0, a, b), sampleLut(i1, a, b), x - i0);
}

// Normalized distance d in [0, 1] from the active edge/focus boundary:
// d = 0 -> full effect, d = 1 -> zero effect.
float computeMaskDistance(vec2 localUv, vec2 rectSize, float mode, float extentFrac) {
    float safeExt = max(extentFrac, 0.0001);
    if (mode < 0.5) {
        // 0 = top
        return clamp(localUv.y / safeExt, 0.0, 1.0);
    } else if (mode < 1.5) {
        // 1 = bottom
        return clamp((1.0 - localUv.y) / safeExt, 0.0, 1.0);
    } else if (mode < 2.5) {
        // 2 = left
        return clamp(localUv.x / safeExt, 0.0, 1.0);
    } else if (mode < 3.5) {
        // 3 = right
        return clamp((1.0 - localUv.x) / safeExt, 0.0, 1.0);
    } else if (mode < 5.5) {
        // 4 = radialOut (sharp center, blurred edges), 5 = radialIn (blurred center)
        vec2 aspect = rectSize / max(min(rectSize.x, rectSize.y), 1.0);
        vec2 delta = (localUv - u_extra.xy) * aspect;
        float dist = length(delta);
        float span = max(u_extra.w - u_extra.z, 0.0001);
        float t = clamp((dist - u_extra.z) / span, 0.0, 1.0);
        return mode < 4.5 ? (1.0 - t) : t;
    }
    // 6 = uniform
    return 0.0;
}

vec3 applySaturationPremul(vec3 rgb, float alpha, float saturation) {
    if (abs(saturation - 1.0) < 0.001) return rgb;
    float luma = dot(rgb, vec3(0.299, 0.587, 0.114));
    vec3 saturated = mix(vec3(luma), rgb, saturation);
    return clamp(saturated, vec3(0.0), vec3(alpha));
}

vec2 mirrorSampleUv(vec2 uv, float mode, float mirrorSplit, vec2 halfTexel) {
    if (mirrorSplit <= 0.001 || mirrorSplit >= 0.999) {
        return uv;
    }
    if (mode < 0.5) {
        float lo = min(1.0 - halfTexel.y, mirrorSplit + halfTexel.y);
        float y = uv.y < mirrorSplit ? (2.0 * mirrorSplit - uv.y) : uv.y;
        return vec2(uv.x, clamp(y, lo, 1.0 - halfTexel.y));
    } else if (mode < 1.5) {
        float hi = max(halfTexel.y, mirrorSplit - halfTexel.y);
        float y = uv.y > mirrorSplit ? (2.0 * mirrorSplit - uv.y) : uv.y;
        return vec2(uv.x, clamp(y, halfTexel.y, hi));
    } else if (mode < 2.5) {
        float lo = min(1.0 - halfTexel.x, mirrorSplit + halfTexel.x);
        float x = uv.x < mirrorSplit ? (2.0 * mirrorSplit - uv.x) : uv.x;
        return vec2(clamp(x, lo, 1.0 - halfTexel.x), uv.y);
    } else if (mode < 3.5) {
        float hi = max(halfTexel.x, mirrorSplit - halfTexel.x);
        float x = uv.x > mirrorSplit ? (2.0 * mirrorSplit - uv.x) : uv.x;
        return vec2(clamp(x, halfTexel.x, hi), uv.y);
    }
    return uv;
}

void main() {
    vec2 safeTexSize = max(u_size, vec2(1.0));
    vec2 fragPx = FlutterFragCoord().xy;

    float flags = u_params.w;
    bool isLocal = mod(flags, 2.0) > 0.5;
    bool hasAlphaDissolve = mod(floor(flags * 0.5), 2.0) > 0.5;

    vec2 rectOrigin = isLocal ? vec2(0.0) : u_rect.xy;
    vec2 rectSize = isLocal ? safeTexSize : max(u_rect.zw, vec2(1.0));
    vec2 localUv = clamp((fragPx - rectOrigin) / rectSize, 0.0, 1.0);

    float mode = u_params.z;
    float blurExtent = mode < 3.5 ? u_extra.x : 1.0;
    float dissolveExtent = mode < 3.5 ? u_extra.y : 1.0;
    float mirrorSplit = (isLocal && mode < 3.5) ? u_extra.z : 0.0;

    float dBlur = computeMaskDistance(localUv, rectSize, mode, blurExtent);
    float dTint = computeMaskDistance(localUv, rectSize, mode, dissolveExtent);

    float blurWeight = evalCurve(dBlur, u_blurCurveA, u_blurCurveB);
    float tintWeight = evalCurve(dTint, u_tintCurveA, u_tintCurveB);

    float sigma = u_params.x * clamp(u_params.y, 0.0, 1.0) * blurWeight;

    vec2 pxToUv = 1.0 / safeTexSize;
    vec2 halfTexel = 0.5 * pxToUv;
    vec2 baseUv = clamp(fragPx * pxToUv, halfTexel, 1.0 - halfTexel);

    vec4 color;
    if (sigma < 0.35) {
        // Early-out: sharp region costs a single texture fetch.
        vec2 sampleUv = mirrorSampleUv(baseUv, mode, mirrorSplit, halfTexel);
        color = texture(u_tex, renderTexUv(sampleUv));
    } else {
        float logicalSigma = sigma / max(u_style.z, 1.0);
        float maxTaps = clamp(u_style.y, 6.0, float(MAX_TAPS));
        float n = clamp(floor(6.0 + 0.9 * logicalSigma), 6.0, maxTaps);
        float spin = 6.2831853 * ign(fragPx);
        float jitter = ign(fragPx + vec2(23.0, 61.0));

        vec4 sum = vec4(0.0);
        for (int k = 0; k < MAX_TAPS; k++) {
            if (float(k) >= n) break;
            // Inverse CDF of 2D Gaussian cut at ~2.8 sigma (98.0%).
            float u = (float(k) + jitter) / n * 0.9802;
            float r = sigma * sqrt(-2.0 * log(1.0 - u));
            float a = float(k) * 2.39996323 + spin;
            vec2 rawUv = clamp(
                baseUv + vec2(cos(a), sin(a)) * r * pxToUv,
                halfTexel,
                1.0 - halfTexel
            );
            vec2 sampleUv = mirrorSampleUv(rawUv, mode, mirrorSplit, halfTexel);
            sum += texture(u_tex, renderTexUv(sampleUv));
        }
        color = sum / n;
    }

    if (!isLocal) {
        // Live backdrop alpha is not authored transparency on Impeller.
        color.a = 1.0;
    }

    color.rgb = applySaturationPremul(color.rgb, color.a, u_style.x);

    float tintAlpha = u_tintColor.a * clamp(u_style.w, 0.0, 1.0) * tintWeight;
    if (tintAlpha > 0.001) {
        if (isLocal) {
            // SrcATop tint over widget alpha so transparent areas stay transparent.
            color.rgb = u_tintColor.rgb * (tintAlpha * color.a) +
                        color.rgb * (1.0 - tintAlpha);
        } else {
            color.rgb = mix(color.rgb, u_tintColor.rgb, tintAlpha);
        }
    }

    if (hasAlphaDissolve) {
        float dissolve = clamp(tintWeight * clamp(u_params.y, 0.0, 1.0), 0.0, 1.0);
        color *= (1.0 - dissolve);
    }

    frag_color = color;
}
