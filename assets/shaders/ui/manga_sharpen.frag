#version 460 core

// Lightweight unsharp-mask / crisp contrast enhancement shader for manga panels.
// Designed for fast Skia & Impeller rendering on mid-range mobile GPUs (e.g. Mali-G57).

precision mediump float;

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;
uniform float uStrength; // 0.0 (off) .. 1.0 (crisp)
uniform sampler2D uTex;

out vec4 fragColor;

vec3 sampleTex(vec2 p) {
  vec2 uv = clamp(p, vec2(0.5), uSize - vec2(0.5)) / uSize;
#if defined(IMPELLER_TARGET_OPENGLES) && !defined(IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED)
  uv.y = 1.0 - uv.y;
#endif
  return texture(uTex, uv).rgb;
}

void main() {
  vec2 pos = FlutterFragCoord().xy;
  vec3 c = sampleTex(pos);
  vec3 n = sampleTex(pos + vec2(0.0, -1.0));
  vec3 s = sampleTex(pos + vec2(0.0, 1.0));
  vec3 e = sampleTex(pos + vec2(1.0, 0.0));
  vec3 w = sampleTex(pos + vec2(-1.0, 0.0));
  vec3 blur = (n + s + e + w) * 0.25;
  vec3 sharpened = clamp(c + (c - blur) * (uStrength * 1.35), 0.0, 1.0);
  fragColor = vec4(sharpened, 1.0);
}
