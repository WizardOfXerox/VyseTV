#version 460 core

// The top of a page in Liquid Glass (lib/widgets/liquid_lens.dart, [LiquidTop]): what scrolls up
// behind the clock melts away, blurred more the higher it is. Laid over the page twice, once
// across and once down.

precision highp float;

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;  // the page's picture, in pixels (set by the engine for a backdrop)
uniform vec4 uReach; // where it starts, where the blur begins to give way, where it is gone, how blurred at most
uniform vec4 uWay;   // across (1, 0) or down (0, 1); how much of the veil this pass lays
uniform vec4 uVeil;  // the page's colour, and how much of it at the very top
uniform sampler2D uPage;

out vec4 fragColor;

vec3 page(vec2 p) {
  vec2 uv = clamp(p, vec2(0.5), uSize - vec2(0.5)) / uSize;
#if defined(IMPELLER_TARGET_OPENGLES) && !defined(IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED)
  uv.y = 1.0 - uv.y;
#endif
  return texture(uPage, uv).rgb;
}

void main() {
  vec2 at = FlutterFragCoord().xy;
  float gone = clamp((uReach.z - at.y) / max(uReach.z - uReach.y, 1.0), 0.0, 1.0);
  gone = gone * gone * (3.0 - 2.0 * gone);
  float sigma = uReach.w * gone;
  vec3 c = page(at);
  if (sigma > 0.3) {
    float whole = 1.0;
    for (int i = 1; i <= 12; i++) {
      float k = float(i) / 12.0 * 2.4;
      float w = exp(-0.5 * k * k);
      c += w * (page(at + uWay.xy * k * sigma) + page(at - uWay.xy * k * sigma));
      whole += 2.0 * w;
    }
    c /= whole;
  }
  fragColor = vec4(mix(c, uVeil.rgb, uVeil.a * gone * uWay.z), 1.0);
}
