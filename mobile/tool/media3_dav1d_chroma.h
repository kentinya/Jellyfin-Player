// SPDX-License-Identifier: Apache-2.0
#pragma once

#include <algorithm>
#include <cstdint>

namespace cinema {
inline void ChromaTo420(const uint8_t* src, int src_stride, uint8_t* dst,
                       int dst_stride, int width, int height, bool full_width) {
  for (int y = 0; y < height; y += 2) {
    const uint8_t* top = src + y * src_stride;
    const uint8_t* bottom = src + std::min(y + 1, height - 1) * src_stride;
    for (int x = 0; x < (width + 1) / 2; ++x) {
      if (full_width) {
        const int first = x * 2;
        const int last = std::min(first + 1, width - 1);
        dst[x] = (top[first] + top[last] + bottom[first] + bottom[last] + 2) / 4;
      } else {
        dst[x] = (top[x] + bottom[x] + 1) / 2;
      }
    }
    dst += dst_stride;
  }
}
}  // namespace cinema
