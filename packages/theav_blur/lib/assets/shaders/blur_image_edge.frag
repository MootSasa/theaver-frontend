#include <flutter/runtime_effect.glsl>

precision highp float;

// Direct Paint.shader over a decoded ui.Image (works on Impeller AND Skia/Web,
// zero BackdropFilter, zero saveLayer).
// [0..1]   Canvas draw box size in logical px (explicitly set by Dart).
uniform vec2 u_size;
// [2..5]   Normalized UV rect inside source image (left, top, width, height) for BoxFit + Alignment.
uniform vec4 u_srcUvRect;
// [6..9]   x=maxSigmaLogical, y=progress(0..1), z=maskMode(0..5), w=maxTaps(6..20)
uniform vec4 u_params;
// [10..13] x=blurExtentFrac, y=dissolveExtentFrac, z=topScrimExtentFrac, w=saturation
uniform vec4 u_extra;
// [14..17] Radial params: x=centerNormX, y=centerNormY, z=innerRadius, w=outerRadius
uniform vec4 u_radial;
// [18..21] Edge tint color (r, g, b, maxAlpha).
uniform vec4 u_tintColor;
// [22..25] Optional top scrim color (r, g, b, maxAlpha).
uniform vec4 u_topScrimColor;
// [26..33] 8-point LUT for blur falloff.
uniform vec4 u_blurCurveA;
uniform vec4 u_blurCurveB;
// [34..41] 8-point LUT for dissolve / tint falloff.
uniform vec4 u_dissolveCurveA;
uniform vec4 u_dissolveCurveB;
// [42..45] x=imgWidthPx, y=imgHeightPx, z=dpr, w=flags (bit0: alphaDissolve)
uniform vec4 u_texInfo;

uniform sampler2D u_tex;

out vec4 frag_color;

#define MAX_TAPS 20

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

float computeMaskDistance(vec2 localUv, vec2 boxSize, float mode, float extentFrac) {
    float safeExt = max(extentFrac, 0.0001);
    if (mode < 0.5) return clamp(localUv.y / safeExt, 0.0, 1.0);
    if (mode < 1.5) return clamp((1.0 - localUv.y) / safeExt, 0.0, 1.0);
    if (mode < 2.5) return clamp(localUv.x / safeExt, 0.0, 1.0);
    if (mode < 3.5) return clamp((1.0 - localUv.x) / safeExt, 0.0, 1.0);
    if (mode < 5.5) {
        vec2 aspect = boxSize / max(min(boxSize.x, boxSize.y), 1.0);
        float dist = length((localUv - u_radial.xy) * aspect);
        float t = clamp((dist - u_radial.z) / max(u_radial.w - u_radial.z, 0.0001), 0.0, 1.0);
        return mode < 4.5 ? (1.0 - t) : t;
    }
    return 0.0;
}

void main() {
    vec2 boxSize = max(u_size, vec2(1.0));
    vec2 fragPos = FlutterFragCoord().xy;
    vec2 localUv = clamp(fragPos / boxSize, 0.0, 1.0);

    float mode = u_params.z;
    float progress = clamp(u_params.y, 0.0, 1.0);
    float blurExtent = mode < 3.5 ? u_extra.x : 1.0;
    float dissolveExtent = mode < 3.5 ? u_extra.y : 1.0;

    float dBlur = computeMaskDistance(localUv, boxSize, mode, blurExtent);
    float dDissolve = computeMaskDistance(localUv, boxSize, mode, dissolveExtent);

    float blurWeight = evalCurve(dBlur, u_blurCurveA, u_blurCurveB);
    float dissolveWeight = evalCurve(dDissolve, u_dissolveCurveA, u_dissolveCurveB);
    float sigmaLogical = u_params.x * progress * blurWeight;

    vec2 imgSize = max(u_texInfo.xy, vec2(1.0));
    vec2 halfTexel = 0.5 / imgSize;
    vec2 uvMin = max(u_srcUvRect.xy, halfTexel);
    vec2 uvMax = min(u_srcUvRect.xy + u_srcUvRect.zw, 1.0 - halfTexel);
    vec2 baseUv = clamp(u_srcUvRect.xy + localUv * u_srcUvRect.zw, uvMin, uvMax);

    // Map logical pixels in box space to image UV offset.
    vec2 logicalToUv = u_srcUvRect.zw / boxSize;

    vec4 color;
    if (sigmaLogical < 0.25) {
        color = texture(u_tex, baseUv);
    } else {
        float maxTaps = clamp(u_params.w, 6.0, float(MAX_TAPS));
        float n = clamp(floor(6.0 + 0.9 * sigmaLogical), 6.0, maxTaps);
        vec2 noiseSeed = fragPos * max(u_texInfo.z, 1.0);
        float spin = 6.2831853 * ign(noiseSeed);
        float jitter = ign(noiseSeed + vec2(23.0, 61.0));

        vec4 sum = vec4(0.0);
        for (int k = 0; k < MAX_TAPS; k++) {
            if (float(k) >= n) break;
            float u = (float(k) + jitter) / n * 0.9802;
            float r = sigmaLogical * sqrt(-2.0 * log(1.0 - u));
            float a = float(k) * 2.39996323 + spin;
            vec2 sampleUv = clamp(
                baseUv + vec2(cos(a), sin(a)) * r * logicalToUv,
                uvMin,
                uvMax
            );
            sum += texture(u_tex, sampleUv);
        }
        color = sum / n;
    }

    // Optional saturation adjustment.
    if (abs(u_extra.w - 1.0) > 0.001) {
        float luma = dot(color.rgb, vec3(0.299, 0.587, 0.114));
        color.rgb = clamp(mix(vec3(luma), color.rgb, u_extra.w), vec3(0.0), vec3(color.a));
    }

    // Optional edge tint.
    float tintAlpha = u_tintColor.a * progress * dissolveWeight;
    if (tintAlpha > 0.001) {
        color.rgb = u_tintColor.rgb * (tintAlpha * color.a) +
                    color.rgb * (1.0 - tintAlpha);
    }

    // Optional top scrim (e.g. for status bar / story indicators).
    if (u_topScrimColor.a > 0.001 && u_extra.z > 0.0001) {
        float topT = 1.0 - clamp(localUv.y / u_extra.z, 0.0, 1.0);
        float scrimA = u_topScrimColor.a * topT;
        if (scrimA > 0.001) {
            color.rgb = u_topScrimColor.rgb * (scrimA * color.a) +
                        color.rgb * (1.0 - scrimA);
        }
    }

    // Optional alpha dissolve at edge.
    bool hasAlphaDissolve = mod(u_texInfo.w, 2.0) > 0.5;
    if (hasAlphaDissolve) {
        float dissolve = clamp(dissolveWeight * progress, 0.0, 1.0);
        color *= (1.0 - dissolve);
    }

    frag_color = color;
}
