#version 460 core

// Liquid Glass's lens (lib/widgets/liquid_lens.dart): a drop of clear glass lying on the page, or
// two that melt into one another.
//
// Its middle is flat and shows the page as it is. Its rim is a dome that falls away steeply at
// the very end, and light through it is bent as through real glass: hardly at first, then within
// the last few pixels so far that the page folds in on itself and a line running to the edge
// turns and follows it. Each colour bends a little differently, so there it splits.

precision highp float;

#include <flutter/runtime_effect.glsl>

uniform vec2 uSize;  // the page's picture, in pixels (set by the engine for a backdrop)
uniform vec4 uBox;   // the drop: its centre, and half its size
uniform vec4 uOther; // a second one it runs into; no size: none
uniform vec4 uShape; // their corners' radii, how far they reach for each other, one point in pixels
uniform vec4 uBend;  // how wide the domed rim is, how far it pulls, how far the colours part, how small the page is seen
uniform vec4 uTone;  // light in the dark, how the bright is held down (a light page: how white), colour, brightness
uniform vec4 uLight; // light on the edge, light all the way round, how far it bleeds inwards, light page (0 or 1)
uniform vec4 uStain; // a colour in the glass, and how much of it
uniform vec4 uMore;  // which way the light comes from, how many looks, how much glass there is (0 to 1)
uniform vec4 uEdge;  // how much the edge takes from what is round it, the second light next to the first
uniform vec4 uMark;  // a place marked in the glass (the tab that is open): its centre, and half its size
uniform vec4 uMarked; // its corners' radius, how dark it is, how blurred, how much of it there is (0: none)
uniform sampler2D uPage;

out vec4 fragColor;

vec3 page(vec2 p) {
  vec2 uv = clamp(p, vec2(0.5), uSize - vec2(0.5)) / uSize;
// (up to Flutter 3.44 OpenGL's page came upside down. The macro that says it no longer does came
// with the change: turned over regardless, a phone on OpenGL saw the top of its screen in the
// glass at the foot of it.)
#if defined(IMPELLER_TARGET_OPENGLES) && !defined(IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED)
  uv.y = 1.0 - uv.y;
#endif
  return texture(uPage, uv).rgb;
}

// Between four pixels: a renderer that hands over the page gives its nearest one, and words seen
// larger or bent would have steps in them.
vec3 between(vec2 p) {
  vec2 q = p - 0.5;
  vec2 f = fract(q);
  q = floor(q) + 0.5;
  return mix(mix(page(q), page(q + vec2(1.0, 0.0)), f.x), mix(page(q + vec2(0.0, 1.0)), page(q + vec2(1.0, 1.0)), f.x), f.y);
}

float box(vec2 p, vec4 b, float r) {
  vec2 q = abs(p - b.xy) - b.zw + r;
  return min(max(q.x, q.y), 0.0) + length(max(q, vec2(0.0))) - r;
}

// How far outside the drop [p] is, its corners at least so [round].
float drop(vec2 p, float round) {
  float d = box(p, uBox, max(uShape.x, min(round, min(uBox.z, uBox.w))));
  if (uOther.z > 0.5) {
    float e = box(p, uOther, max(uShape.y, min(round, min(uOther.z, uOther.w))));
    float k = max(uShape.z, 0.001);
    float h = clamp(0.5 + 0.5 * (e - d) / k, 0.0, 1.0);
    d = mix(e, d, h) - k * h * (1.0 - h);
  }
  return d;
}

void main() {
  vec2 at = FlutterFragCoord().xy;
  float px = uShape.w;
  float depth = -drop(at, 0.0);

  // which way the edge lies (round corners wider than the rim: tighter ones would leave a crease
  // where the two sides' slopes meet)
  vec2 e = vec2(0.75, 0.0);
  vec2 way = vec2(drop(at + e.xy, uBend.x * 2.0) - drop(at - e.xy, uBend.x * 2.0), drop(at + e.yx, uBend.x * 2.0) - drop(at - e.yx, uBend.x * 2.0));
  way /= 2.0 * e.x;
  float firm = length(way); // (where two drops meet the surface levels out, and bends nothing)
  way /= max(firm, 0.0001);

  // the dome's slope: nothing on the flat, without end at the edge; the pull levels out where it
  // has reached the drop's own middle, so the very rim is one soft band and not a second picture
  float u = 1.0 - clamp(depth / uBend.x, 0.0, 1.0);
  float u2 = u * u;
  float slope = u2 * u / pow(max(1.0 - u2 * u2, 0.0005), 0.75);
  float s = slope * 1.75;
  s = s / pow(1.0 + s * s * s, 0.33333);
  float pull = uBend.y * s * smoothstep(0.0, 1.0, firm);

  // the page through it, each colour from its own place
  vec2 seen = uBox.xy + (at - uBox.xy) * uBend.w;
  vec3 c = vec3(0.0);
  // (where the bend has levelled out there is nothing left to part, but in glass made to)
  float spread = pull * uBend.z * (uBend.z < 0.05 ? 1.0 - s * s : 1.0);
  if (spread < 0.4) {
    c = between(seen - way * pull);
  } else {
    vec3 whole = vec3(0.0);
    const int kMost = 16;
    for (int i = 0; i < kMost; i++) {
      if (float(i) >= uMore.z) break;
      float k = (float(i) + 0.5) / uMore.z * 2.0 - 1.0;
      vec3 w = max(vec3(0.0), 1.0 - abs(vec3(k + 0.62, k, k - 0.62)) / 0.62);
      whole += w;
      c += w * page(seen - way * (pull + spread * k));
    }
    c /= max(whole, vec3(0.001));
  }

  // the marked place: the same glass, cloudier and darker
  float marked = 0.0;
  if (uMarked.w > 0.0) {
    marked = uMarked.w * smoothstep(0.75, -0.75, box(at, uMark, uMarked.x));
    if (marked > 0.0 && uMarked.z > 0.5) {
      vec2 from = seen - way * pull, to = vec2(1.0, 0.0);
      vec3 cloud = page(from);
      for (int i = 0; i < 20; i++) {
        to = vec2(-0.737369 * to.x - 0.675490 * to.y, 0.675490 * to.x - 0.737369 * to.y);
        cloud += page(from + to * uMarked.z * sqrt((float(i) + 0.5) / 20.0));
      }
      c = mix(c, cloud / 21.0, marked);
    }
  }

  // clear, but words must be read on it: colours a little fuller, the bright held down gently, a
  // breath of light in the dark
  float light = dot(c, vec3(0.2126, 0.7152, 0.0722));
  c = max(vec3(0.0), mix(vec3(light), c, uTone.z));
  if (uLight.w > 0.5) {
    c = mix(c, vec3(1.0), uTone.y);
  } else {
    c /= 1.0 + uTone.y * light;
    c += uTone.x * (1.0 - c);
  }
  c = mix(c * uTone.w, uStain.rgb, uStain.a);
  c *= 1.0 - uMarked.y * marked;

  // light: a hair of it on the edge, gone within a point or two of it, from two sides: where it
  // strikes and, across from there, where it leaves
  float facing = min(firm, 1.0) * dot(way, normalize(uMore.xy));
  float near = max(facing, 0.0), far = max(-facing, 0.0);
  float bleed = max(uLight.z, 0.3);
  float line = smoothstep(-0.3 * px, 0.35 * px, depth) * exp(-max(depth - 0.4 * px, 0.0) / bleed);
  float lit = (uLight.y + 0.66 * near * sqrt(near) + 0.66 * uEdge.y * far * sqrt(far)) * (line + 0.12 * exp(-max(depth, 0.0) / (bleed * 5.0)));
  vec3 tinge = vec3(1.0);
  if (uEdge.x > 0.0 && lit > 0.004) {
    // it is the light of what lies round the glass: brighter beside something bright, dim in the
    // dark, and a little of its colour
    vec2 along = vec2(-way.y, way.x) * 7.0 * px;
    vec2 by = at + way * (depth + 5.0 * px);
    vec3 round = (page(by) * 2.0 + page(by + along) + page(by - along) + page(by + way * 6.0 * px)) / 5.0;
    float most = max(max(round.r, round.g), max(round.b, 0.001));
    tinge = mix(vec3(1.0), (0.72 + 1.0 * dot(round, vec3(0.2126, 0.7152, 0.0722))) * mix(vec3(1.0), round / most, 0.45 * smoothstep(0.05, 0.3, most)), min(uEdge.x, 2.0));
    tinge = max(tinge, vec3(0.0));
  }
  // (the hair splits the light a little on its way round, as an edge of glass does)
  tinge *= 1.0 + min(uBend.z, 0.06) * 1.6 * far * vec3(sin(at.x * 0.012 / px), sin(at.x * 0.012 / px + 2.1), sin(at.x * 0.012 / px + 4.2));
  c += (1.0 - c) * clamp(uLight.x * lit * tinge, 0.0, 1.0);
  // (and just behind the hair the dome turns away from it)
  float shade = smoothstep(4.5 * px, 1.2 * px, abs(depth - 2.6 * px));
  c *= 1.0 - 0.05 * shade * (1.0 - near) * min(1.0, uLight.x);

  fragColor = vec4(mix(page(at), clamp(c, 0.0, 1.0), uMore.w), 1.0);
}
