#include <flutter/runtime_effect.glsl>

// The first vec2 and sampler are bound by Impeller for ImageFilter.shader.
// Keep sampling and colour equations in sync with windows/ffmpeg/vf_pamfx.c.
uniform vec2 size;
uniform vec4 matrix;
uniform vec4 translationFocus;
uniform vec4 warp;
uniform vec4 style;
uniform vec4 color;
uniform vec4 finish;
uniform sampler2D source;
out vec4 fragColor;

vec3 at(vec2 p) {
  // Reflect at the frame edges so rotation and shake never expose black bars.
  vec2 q = 1.0 - abs(mod(p, 2.0) - 1.0);
  // The Windows runner supplies a top-left texture, including offscreen layers.
  return texture(source, q).rgb;
}

void main() {
  vec2 uv = FlutterFragCoord().xy / size;
  float aspect = size.x / size.y;
  if (warp.y > 0.0) {
    vec2 cell = vec2(warp.y / aspect, warp.y);
    uv = (floor(uv / cell) + 0.5) * cell;
  }
  if (warp.z > 0.0) {
    float band = floor(uv.y * 42.0);
    uv.x += warp.z * 0.075 * max(0.0, sin(band * 12.31 + style.y * 2.3) - 0.38)
            * sin(band * 4.7 + style.y * 3.0);
  }
  if (warp.w > 0.0) {
    uv.x += warp.w * 0.009 * sin(uv.y * 43.0 + style.y);
  }
  vec2 q = vec2(dot(matrix.xy, uv), dot(matrix.zw, uv)) + translationFocus.xy;
  if (warp.x > 0.0) {
    vec2 d = q - translationFocus.zw;
    vec2 s = d * vec2(aspect, 1.0);
    q += d * warp.x * min(2.0, dot(s, s));
  }
  if (finish.y >= 1.0) q.x = 1.0 - q.x;
  vec3 c = at(q);
  if (style.x > 0.0) {
    c.r = at(q + vec2(style.x, 0.0)).r;
    c.b = at(q - vec2(style.x, 0.0)).b;
  }
  if (finish.y > 0.0 && finish.y < 1.0) {
    c = mix(c, at(vec2(1.0 - q.x, q.y)), finish.y);
  }
  if (style.z > 0.0 || color.z > 0.0) {
    vec2 dx = vec2(0.0035 / aspect, 0.0);
    vec2 dy = vec2(0.0, 0.0035);
    vec3 b = (at(q + dx) + at(q - dx) + at(q + dy) + at(q - dy)) * 0.25;
    float edge = clamp(length(b - c) * 3.5, 0.0, 1.0);
    c = clamp(c + style.z * (b*b * 0.65 + edge * vec3(0.18, 0.7, 0.95)), 0.0, 1.0);
    c = mix(c, floor(c * 5.0 + 0.5) / 5.0 * (1.0 - edge * 0.9), color.z);
  }
  float y = dot(c, vec3(0.299, 0.587, 0.114));
  c = mix(c, vec3(y), style.w);
  c = mix(c, 1.0 - c, color.x);
  c = mix(c, vec3(min(1.0, y*1.65), y*0.18, y*0.22), color.y);
  if (warp.w > 0.0) c *= 1.0 - warp.w * (0.09 + 0.08 * sin(uv.y * 950.0));
  fragColor = vec4(mix(c, vec3(1.0), color.w) * (1.0 - finish.x), 1.0);
}
