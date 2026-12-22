#ifndef OTZARIA_APP_REPORT_CAPTURE_PIXELS_H_
#define OTZARIA_APP_REPORT_CAPTURE_PIXELS_H_

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>

namespace otzaria::report_capture {
struct Size {
  int width;
  int height;
};

inline Size FitSize(int width, int height, int max_width, int max_height) {
  if (width <= 0 || height <= 0 || max_width <= 0 || max_height <= 0) {
    return {0, 0};
  }
  const double scale = std::min(
      {1.0, static_cast<double>(max_width) / width,
       static_cast<double>(max_height) / height});
  return {std::max(1, static_cast<int>(width * scale)),
          std::max(1, static_cast<int>(height * scale))};
}

// Read only the client crop, respecting GPU row padding, into a bounded RGBA image.
inline void CopyPixels(const uint8_t* bgra, size_t pitch, int left, int top,
                       Size source, Size output, uint8_t* rgba) {
  for (int y = 0; y < output.height; ++y) {
    const double sy = std::clamp(
        (y + 0.5) * source.height / output.height - 0.5,
        0.0, static_cast<double>(source.height - 1));
    const int y0 = static_cast<int>(sy);
    const int y1 = std::min(y0 + 1, source.height - 1);
    const double fy = sy - y0;
    for (int x = 0; x < output.width; ++x) {
      const double sx = std::clamp(
          (x + 0.5) * source.width / output.width - 0.5,
          0.0, static_cast<double>(source.width - 1));
      const int x0 = static_cast<int>(sx);
      const int x1 = std::min(x0 + 1, source.width - 1);
      const double fx = sx - x0;
      const auto* a = bgra + static_cast<size_t>(top + y0) * pitch + (left + x0) * 4;
      const auto* b = bgra + static_cast<size_t>(top + y0) * pitch + (left + x1) * 4;
      const auto* c = bgra + static_cast<size_t>(top + y1) * pitch + (left + x0) * 4;
      const auto* d = bgra + static_cast<size_t>(top + y1) * pitch + (left + x1) * 4;
      auto* pixel = rgba + (static_cast<size_t>(y) * output.width + x) * 4;
      for (int channel = 0; channel < 3; ++channel) {
        const double upper = a[channel] * (1 - fx) + b[channel] * fx;
        const double lower = c[channel] * (1 - fx) + d[channel] * fx;
        pixel[2 - channel] = static_cast<uint8_t>(
            std::lround(upper * (1 - fy) + lower * fy));
      }
      pixel[3] = 255;
    }
  }
}
}  // namespace otzaria::report_capture
#endif
