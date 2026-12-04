#ifndef APP_INFERENCE_H
#define APP_INFERENCE_H

#include <stdint.h>

enum {
    INFERENCE_TIMEOUT = -1,
    INFERENCE_STATUS_ERROR = -2
};

int inference_run_window(const char *source, const int16_t samples[64]);
int inference_run_live(const int16_t samples[64], uint32_t *class_id);

#endif
