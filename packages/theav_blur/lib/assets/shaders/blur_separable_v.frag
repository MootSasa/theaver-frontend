#include <flutter/runtime_effect.glsl>

precision highp float;

// Auto-bound by Flutter's ImageFilter.shader.
uniform vec2 u_size;
uniform sampler2D u_tex;

// [2..5]  Widget rect in surface physical pixels (left, top, width, height).
uniform vec4 u_rect;
// [6..9]  x=maxSigmaPx, y=progress(0..1), z=maskMode(0..6), w=flags
//         bit0 (1.0): isLocal/ImageFiltered, bit1 (2.0): alphaDissolve
uniform vec4 u_params;
// [10..13] Edge: x=blurExtentFrac, y=dissolveExtentFrac | Radial: x=cx, y=cy, z=innerR, w=outerR
uniform vec4 u_extra;
// [14..17] Outer pass clip rect (leftPx, topPx, widthPx, heightPx) for fragOrigin detection.
uniform vec4 u_clipRect;
// [18..21] Straight-alpha tint color (r, g, b, maxAlpha).
uniform vec4 u_tintColor;
// [22..25] x=saturation, y=unused, z=dpr, w=tintProgress
uniform vec4 u_style;
// [26..33] 8-point LUT for blur falloff.
uniform vec4 u_blurCurveA;
uniform vec4 u_blurCurveB;
// [34..41] 8-point LUT for tint / alpha-dissolve falloff.
uniform vec4 u_tintCurveA;
uniform vec4 u_tintCurveB;

out vec4 frag_color;

#define MAX_HALF_TAPS 14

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

float computeMaskDistance(vec2 localUv, vec2 rectSize, float mode, float extentFrac) {
    float safeExt = max(extentFrac, 0.0001);
    if (mode < 0.5) return clamp(localUv.y / safeExt, 0.0, 1.0);
    if (mode < 1.5) return clamp((1.0 - localUv.y) / safeExt, 0.0, 1.0);
    if (mode < 2.5) return clamp(localUv.x / safeExt, 0.0, 1.0);
    if (mode < 3.5) return clamp((1.0 - localUv.x) / safeExt, 0.0, 1.0);
    if (mode < 5.5) {
        vec2 aspect = rectSize / max(min(rectSize.x, rectSize.y), 1.0);
        float dist = length((localUv - u_extra.xy) * aspect);
        float t = clamp((dist - u_extra.z) / max(u_extra.w - u_extra.z, 0.0001), 0.0, 1.0);
        return mode < 4.5 ? (1.0 - t) : t;
    }
    return 0.0;
}

vec2 detectClipOrigin(vec2 texSize) {
    if (u_clipRect.z <= 0.5) return vec2(0.0);
    vec2 clipFar = u_clipRect.xy + u_clipRect.zw;
    bool clipLocal = texSize.x < clipFar.x - 1.0 || texSize.y < clipFar.y - 1.0;
    return clipLocal ? u_clipRect.xy : vec2(0.0);
}

vec3 applySaturationPremul(vec3 rgb, float alpha, float saturation) {
    if (abs(saturation - 1.0) < 0.001) return rgb;
    float luma = dot(rgb, vec3(0.299, 0.587, 0.114));
    vec3 saturated = mix(vec3(luma), rgb, saturation);
    return clamp(saturated, vec3(0.0), vec3(alpha));
}

void main() {
    vec2 safeTexSize = max(u_size, vec2(1.0));
    float flags = u_params.w;
    bool isLocal = mod(flags, 2.0) > 0.5;
    bool hasAlphaDissolve = mod(floor(flags * 0.5), 2.0) > 0.5;

    vec2 clipOrigin = isLocal ? vec2(0.0) : detectClipOrigin(safeTexSize);
    vec2 localFragPx = FlutterFragCoord().xy;
    vec2 fragPx = localFragPx + clipOrigin;

    vec2 rectOrigin = isLocal ? vec2(0.0) : u_rect.xy;
    vec2 rectSize = isLocal ? safeTexSize : max(u_rect.zw, vec2(1.0));
    vec2 localUv = clamp((fragPx - rectOrigin) / rectSize, 0.0, 1.0);

    float mode = u_params.z;
    float blurExtent = mode < 3.5 ? u_extra.x : 1.0;
    float dissolveExtent = mode < 3.5 ? u_extra.y : 1.0;

    float dBlur = computeMaskDistance(localUv, rectSize, mode, blurExtent);
    float dTint = computeMaskDistance(localUv, rectSize, mode, dissolveExtent);

    float blurWeight = evalCurve(dBlur, u_blurCurveA, u_blurCurveB);
    float tintWeight = evalCurve(dTint, u_tintCurveA, u_tintCurveB);
    float sigma = u_params.x * clamp(u_params.y, 0.0, 1.0) * blurWeight;

    vec2 pxToUv = 1.0 / safeTexSize;
    vec2 halfTexel = 0.5 * pxToUv;
    vec2 baseUv = clamp(localFragPx * pxToUv, halfTexel, 1.0 - halfTexel);

    vec4 color;
    if (sigma < 0.35) {
        color = texture(u_tex, renderTexUv(baseUv));
    } else {
        float halfTaps = clamp(ceil(sigma * 0.45), 3.0, float(MAX_HALF_TAPS));
        float stride = (2.6 * sigma) / halfTaps;
        float jitterAmt = smoothstep(1.5, 4.0, stride);
        float jitter = (ign(fragPx + vec2(17.0, 31.0)) - 0.5) * stride * jitterAmt;
        float invTwoSigma2 = 0.5 / max(sigma * sigma, 0.0001);

        vec4 sum = texture(u_tex, renderTexUv(baseUv));
        float wSum = 1.0;

        for (int i = 1; i <= MAX_HALF_TAPS; i++) {
            if (float(i) > halfTaps) break;
            float offPos = float(i) * stride + jitter;
            float offNeg = float(i) * stride - jitter;
            float wPos = exp(-offPos * offPos * invTwoSigma2);
            float wNeg = exp(-offNeg * offNeg * invTwoSigma2);

            vec2 uvPos = clamp(
                baseUv + vec2(0.0, offPos * pxToUv.y),
                halfTexel,
                1.0 - halfTexel
            );
            vec2 uvNeg = clamp(
                baseUv - vec2(0.0, offNeg * pxToUv.y),
                halfTexel,
                1.0 - halfTexel
            );
            sum += texture(u_tex, renderTexUv(uvPos)) * wPos;
            sum += texture(u_tex, renderTexUv(uvNeg)) * wNeg;
            wSum += wPos + wNeg;
        }
        color = sum / wSum;
    }

    if (!isLocal) {
        color.a = 1.0;
    }

    color.rgb = applySaturationPremul(color.rgb, color.a, u_style.x);

    float tintAlpha = u_tintColor.a * clamp(u_style.w, 0.0, 1.0) * tintWeight;
    if (tintAlpha > 0.001) {
        if (isLocal) {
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
