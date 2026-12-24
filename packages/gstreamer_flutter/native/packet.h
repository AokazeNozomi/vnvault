#pragma once
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#ifdef _WIN32
#define STREAM_API __declspec(dllexport)
#else
#define STREAM_API __attribute__((visibility("default"), used))
#endif

// Returns 0 on success, 1 for backpressure, -1 for a closed player,
// -2 for invalid input, -3 for a streaming error. Data is copied before return.
STREAM_API int32_t stream_push_packet(int64_t player, int32_t audio,
                                      const uint8_t* data, int32_t length,
                                      int64_t timestamp_us);
#ifdef __cplusplus
}
#endif
