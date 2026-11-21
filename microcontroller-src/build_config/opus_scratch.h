// Force-included into every compilation unit by platformio.ini (-include).
//
// libopus is built with NONTHREADSAFE_PSEUDOSTACK and its opus_config.h hard-defines GLOBAL_STACK_SIZE
// 60000, so -DGLOBAL_STACK_SIZE has no effect and 60 KB of the ESP32's heap went to opus scratch space.
// Measured peak use on this firmware (16 kHz encoder at complexity 3, decoding 20-60 ms frames) is
// 11.4 KB, so the scratch allocator is overridden to allocate 24 KB.
#pragma once
#include <stdlib.h>
#define OVERRIDE_OPUS_ALLOC_SCRATCH
#define opus_alloc_scratch(size) malloc(24000)
