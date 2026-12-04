#ifndef SENSOR_SPI_H
#define SENSOR_SPI_H

#include <stdint.h>

enum {
    SENSOR_CAPTURE_IO_ERROR = -1,
    SENSOR_CAPTURE_TIMING_ERROR = -2
};

int sensor_initialize(void);
int sensor_begin_window(void);
int sensor_read_window_sample(unsigned index, uint64_t *previous_time,
                              int16_t *sample, uint32_t *interval_us);
int sensor_acquire_window(int16_t samples[64], uint32_t intervals_us[64]);

#endif
