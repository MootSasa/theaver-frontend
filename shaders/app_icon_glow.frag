#include <flutter/runtime_effect.glsl>

precision highp float;

uniform vec2 uSize;
uniform vec2 uCenter;
uniform vec4 uPrimary;
uniform vec4 uSecondary;
uniform float uBoost;

out vec4 fragColor;

// Interleaved Gradient Noise (Jorge Jimenez) for banding-free dark gradients.
float ignDither(vec2 p) {
  vec3 magic = vec3(0.06711056, 0.00583715, 52.9829189);
  return fract(magic.z * fract(dot(p, magic.xy))) - 0.5;
}

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 safeSize = max(uSize, vec2(1.0));
  vec2 uv = fragCoord / safeSize;

  float aspect = safeSize.x / safeSize.y;
  vec2 delta = uv - uCenter;
  vec2 scaled = vec2(delta.x * aspect, delta.y);
  float dist2 = dot(scaled, scaled);

  // Broad upper-center ambient dome.
  float wideGlow = exp(-dist2 * 2.15);

  // Tighter luminous core directly behind the hero squircle.
  vec2 coreDelta = uv - vec2(uCenter.x, uCenter.y + 0.015);
  vec2 coreScaled = vec2(coreDelta.x * aspect, coreDelta.y);
  float coreGlow = exp(-dot(coreScaled, coreScaled) * 9.5);

  // Soft vertical base vignette from subtle midnight top to deep obsidian bottom.
  vec3 baseTop = vec3(0.043, 0.045, 0.065);
  vec3 baseBottom = vec3(0.026, 0.027, 0.039);
  vec3 color = mix(baseTop, baseBottom, smoothstep(0.0, 1.0, uv.y));

  // Blend primary ambient dome + secondary rim/core lift.
  float boost = clamp(uBoost, 0.0, 1.0);
  color += uPrimary.rgb * (wideGlow * (0.74 + 0.10 * boost));
  color += uSecondary.rgb * (coreGlow * (0.30 + 0.14 * boost));

  // Gentle soft shoulder to prevent blown-out saturation on bright icons.
  color = color / (1.0 + color * 0.22);

  // Subtle dither to eliminate 8-bit banding in dark glow tails.
  color += ignDither(fragCoord) * (1.35 / 255.0);
  color = clamp(color, 0.0, 1.0);

  fragColor = vec4(color, 1.0);
}
