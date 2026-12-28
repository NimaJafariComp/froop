#ifndef MG_MOTION_H
#define MG_MOTION_H

#include "icm45686.h"

struct motion_sample {
    struct icm45686_sample raw;
    uint64_t tick; /* First native counter value plus accepted forward deltas. */
};

enum motion_status {
    MOTION_OK,
    MOTION_EMPTY,
    MOTION_FULL,
    MOTION_DRIVER_ERROR,
    MOTION_GAP,
    MOTION_TIME_ERROR,
    MOTION_INVALID
};

struct motion_capture {
    struct motion_sample *samples;
    size_t capacity, count;
    uint16_t expected_ticks, tolerance_ticks;
    enum motion_status fault;
};

/* Use one fresh IMU and capture per run. Zero count and fault before starting.
 * The inclusive cadence band must lie in 1..32767. On MOTION_DRIVER_ERROR
 * inspect imu->fault. Only EMPTY can be retried without starting a new run. */
enum motion_status motion_poll(struct motion_capture *capture, struct icm45686 *imu);

#endif
