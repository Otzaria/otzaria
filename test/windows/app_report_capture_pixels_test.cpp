#include "app_report_capture_pixels.h"

#include <array>
#include <cassert>
#include <cstdint>

using otzaria::report_capture::CopyPixels;
using otzaria::report_capture::FitSize;

int main() {
  const auto landscape = FitSize(3840, 2160, 960, 540);
  assert(landscape.width == 960 && landscape.height == 540);
  const auto portrait = FitSize(1080, 1920, 960, 540);
  assert(portrait.width == 303 && portrait.height == 540);
  const auto small = FitSize(2, 1, 960, 540);
  assert(small.width == 2 && small.height == 1);
  assert(FitSize(0, 1, 960, 540).width == 0);
  assert(FitSize(1, -1, 960, 540).height == 0);
  assert(FitSize(1, 1, 0, 540).width == 0);
  const auto narrow = FitSize(1, 10000, 960, 540);
  assert(narrow.width == 1 && narrow.height == 540);

  // Crop a 2x2 client from a larger, padded GPU surface. Padding and the
  // non-client pixels must not leak into the output. Ignore source alpha.
  constexpr size_t pitch = 20;
  std::array<uint8_t, pitch * 4> surface{};
  const std::array<std::array<uint8_t, 4>, 4> bgra{{
      {0, 0, 0, 0}, {40, 80, 120, 1},
      {80, 120, 160, 2}, {120, 160, 200, 3}}};
  for (int y = 0; y < 2; ++y) {
    for (int x = 0; x < 2; ++x) {
      for (int c = 0; c < 4; ++c) {
        surface[(y + 1) * pitch + (x + 1) * 4 + c] = bgra[y * 2 + x][c];
      }
    }
  }
  std::array<uint8_t, 18> rgba{};
  rgba.front() = rgba.back() = 99;
  CopyPixels(surface.data(), pitch, 1, 1, {2, 2}, {2, 2}, rgba.data() + 1);
  assert(rgba.front() == 99 && rgba.back() == 99);
  for (int i = 0; i < 4; ++i) {
    assert(rgba[1 + i * 4] == bgra[i][2]);
    assert(rgba[2 + i * 4] == bgra[i][1]);
    assert(rgba[3 + i * 4] == bgra[i][0]);
    assert(rgba[4 + i * 4] == 255);
  }
  std::array<uint8_t, 4> pixel{};
  CopyPixels(surface.data(), pitch, 1, 1, {2, 2}, {1, 1}, pixel.data());
  assert((pixel == std::array<uint8_t, 4>{120, 90, 60, 255}));

  // A subsequent frame replaces all output channels and does not retain data.
  surface.fill(17);
  CopyPixels(surface.data(), pitch, 1, 1, {2, 2}, {1, 1}, pixel.data());
  assert((pixel == std::array<uint8_t, 4>{17, 17, 17, 255}));
}
