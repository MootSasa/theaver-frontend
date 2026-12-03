#include <flutter/runtime_effect.glsl>

precision highp float;

// Auto-bound by Flutter's ImageFilter.shader.
uniform vec2 u_size;
uniform sampler2D u_tex;

// [2..5]  Widget rect in surface physical pixels (left, top, width, height).
uniform vec4 u_rect;
// [6..9]  x=maxSigmaPx, y=progress(0..1), z=maskMode(0..6), w=flags (bit0: isLocal)
uniform vec4 u_params;
// [10..13] Edge: x=blurExtentFrac, y=dissolveExtentFrac, z=mirrorSplitFrac | Radial: x=cx, y=cy, z=innerR, w=outerR
uniform vec4 u_extra;
// [14..17] Optional clip rect (leftPx, topPx, widthPx, heightPx); z<=0 disables clip-origin check.
uniform vec4 u_clipRect;
// [18..25] 8-point LUT for blur falloff.
uniform vec4 u_blurCurveA;
uniform vec4 u_blurCurveB;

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

vec2 mirrorSampleUv(vec2 uv, float mode, float mirrorSplit, vec2 halfTexel) {
    if (mirrorSplit <= 0.001 || mirrorSplit >= 0.999) {
        return uv;
    }
    if (mode < 0.5) {
        // 0 = top mirror extension: real content lives in [mirrorSplit .. 1.0]
        float lo = min(1.0 - halfTexel.y, mirrorSplit + halfTexel.y);
        float y = uv.y < mirrorSplit ? (2.0 * mirrorSplit - uv.y) : uv.y;
        return vec2(uv.x, clamp(y, lo, 1.0 - halfTexel.y));
    } else if (mode < 1.5) {
        // 1 = bottom mirror extension: real content lives in [0.0 .. mirrorSplit]
        float hi = max(halfTexel.y, mirrorSplit - halfTexel.y);
        float y = uv.y > mirrorSplit ? (2.0 * mirrorSplit - uv.y) : uv.y;
        return vec2(uv.x, clamp(y, halfTexel.y, hi));
    } else if (mode < 2.5) {
        // 2 = left mirror extension: real content lives in [mirrorSplit .. 1.0]
        float lo = min(1.0 - halfTexel.x, mirrorSplit + halfTexel.x);
        float x = uv.x < mirrorSplit ? (2.0 * mirrorSplit - uv.x) : uv.x;
        return vec2(clamp(x, lo, 1.0 - halfTexel.x), uv.y);
    } else if (mode < 3.5) {
        // 3 = right mirror extension: real content lives in [0.0 .. mirrorSplit]
        float hi = max(halfTexel.x, mirrorSplit - halfTexel.x);
        float x = uv.x > mirrorSplit ? (2.0 * mirrorSplit - uv.x) : uv.x;
        return vec2(clamp(x, halfTexel.x, hi), uv.y);
    }
    return uv;
}

void main() {
    vec2 safeTexSize = max(u_size, vec2(1.0));
    bool isLocal = mod(u_params.w, 2.0) > 0.5;
    vec2 clipOrigin = isLocal ? vec2(0.0) : detectClipOrigin(safeTexSize);
    vec2 localFragPx = FlutterFragCoord().xy;
    vec2 fragPx = localFragPx + clipOrigin;

    vec2 rectOrigin = isLocal ? vec2(0.0) : u_rect.xy;
    vec2 rectSize = isLocal ? safeTexSize : max(u_rect.zw, vec2(1.0));
    vec2 localUv = clamp((fragPx - rectOrigin) / rectSize, 0.0, 1.0);

    float mode = u_params.z;
    float blurExtent = mode < 3.5 ? u_extra.x : 1.0;
    float mirrorSplit = (isLocal && mode < 3.5) ? u_extra.z : 0.0;
    float dBlur = computeMaskDistance(localUv, rectSize, mode, blurExtent);
    float blurWeight = evalCurve(dBlur, u_blurCurveA, u_blurCurveB);
    float sigma = u_params.x * clamp(u_params.y, 0.0, 1.0) * blurWeight;

    vec2 pxToUv = 1.0 / safeTexSize;
    vec2 halfTexel = 0.5 * pxToUv;
    vec2 baseUv = clamp(localFragPx * pxToUv, halfTexel, 1.0 - halfTexel);
    vec2 sampleBaseUv = mirrorSampleUv(baseUv, mode, mirrorSplit, halfTexel);

    if (sigma < 0.35) {
        vec4 c = texture(u_tex, renderTexUv(sampleBaseUv));
        if (!isLocal) c.a = 1.0;
        frag_color = c;
        return;
    }

    float halfTaps = clamp(ceil(sigma * 0.45), 3.0, float(MAX_HALF_TAPS));
    float stride = (2.6 * sigma) / halfTaps;
    // Gentle IGN jitter on wide strides eliminates discrete line ghosting;
    // the subsequent vertical pass smooths it into a clean 2D Gaussian.
    float jitterAmt = smoothstep(1.5, 4.0, stride);
    float jitter = (ign(fragPx) - 0.5) * stride * jitterAmt;
    float invTwoSigma2 = 0.5 / max(sigma * sigma, 0.0001);

    vec4 sum = texture(u_tex, renderTexUv(sampleBaseUv));
    float wSum = 1.0;

    for (int i = 1; i <= MAX_HALF_TAPS; i++) {
        if (float(i) > halfTaps) break;
        float offPos = float(i) * stride + jitter;
        float offNeg = float(i) * stride - jitter;
        float wPos = exp(-offPos * offPos * invTwoSigma2);
        float wNeg = exp(-offNeg * offNeg * invTwoSigma2);

        vec2 uvPos = mirrorSampleUv(
            clamp(
                sampleBaseUv + vec2(offPos * pxToUv.x, 0.0),
                halfTexel,
                1.0 - halfTexel
            ),
            mode,
            mirrorSplit,
            halfTexel
        );
        vec2 uvNeg = mirrorSampleUv(
            clamp(
                sampleBaseUv - vec2(offNeg * pxToUv.x, 0.0),
                halfTexel,
                1.0 - halfTexel
            ),
            mode,
            mirrorSplit,
            halfTexel
        );
        sum += texture(u_tex, renderTexUv(uvPos)) * wPos;
        sum += texture(u_tex, renderTexUv(uvNeg)) * wNeg;
        wSum += wPos + wNeg;
    }

    vec4 result = sum / wSum;
    if (!isLocal) result.a = 1.0;
    frag_color = result;
}
