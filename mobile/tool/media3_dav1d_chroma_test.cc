// SPDX-License-Identifier: Apache-2.0
#include "media3_dav1d_chroma.h"
#include <cassert>
int main() {
  const uint8_t i444[] = {0, 0, 200, 200, 0, 0, 200, 200,
                          100, 100, 240, 240, 100, 100, 240, 240};
  const uint8_t i422[] = {0, 200, 0, 200, 100, 240, 100, 240};
  for (bool full : {false, true}) {
    uint8_t out[] = {255, 255, 255, 255, 255, 255};
    cinema::ChromaTo420(full ? i444 : i422, full ? 4 : 2, out, 3, 4, 4, full);
    assert(out[0] == 0 && out[1] == 200 && out[3] == 100 && out[4] == 240);
    assert(out[2] == 255 && out[5] == 255);  // Respect destination stride.
  }
  const uint8_t odd[] = {0, 0, 200, 0, 0, 200, 100, 100, 240};
  uint8_t out[4] = {};
  cinema::ChromaTo420(odd, 3, out, 2, 3, 3, true);
  assert(out[0] == 0 && out[1] == 200 && out[2] == 100 && out[3] == 240);
}
