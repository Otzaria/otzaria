#version 460 core

#include <flutter/runtime_effect.glsl>

// The text of a page at three times the output width. Every output pixel is how
// much ink covers its red, green and blue subpixels.
uniform vec2 uSize;
uniform float uOrder; // 1: RGB, -1: BGR
uniform float uInks;  // 1, or 2 to paint the text twice
uniform sampler2D uWide;

out vec4 fragColor;

// The ink [offset] subpixels to the red side (negative) or the blue side.
float wide(float offset) {
  vec2 at = FlutterFragCoord().xy;
  float ink = texture(uWide, vec2(at.x + offset * uOrder / 3.0, at.y) / uSize).a;
  return uInks > 1.5 ? ink * (2.0 - ink) : ink;
}

// FreeType's default LCD filter.
float lcd(float a, float b, float c, float d, float e) {
  return (8.0 * (a + e) + 77.0 * (b + d) + 86.0 * c) / 256.0;
}

void main() {
  float a = wide(-3.0), b = wide(-2.0), c = wide(-1.0), d = wide(0.0),
        e = wide(1.0), f = wide(2.0), g = wide(3.0);
  fragColor = vec4(lcd(a, b, c, d, e), lcd(b, c, d, e, f), lcd(c, d, e, f, g), 1.0);
}
