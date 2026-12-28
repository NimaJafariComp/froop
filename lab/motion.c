#include "motion.h"

enum motion_status motion_poll(struct motion_capture *capture, struct icm45686 *imu)
{
    if (!capture || !capture->samples || !capture->capacity ||
        capture->count > capture->capacity || !imu || !imu->read ||
        capture->tolerance_ticks >= capture->expected_ticks ||
        (uint32_t)capture->expected_ticks + capture->tolerance_ticks > INT16_MAX)
        return MOTION_INVALID;
    if (capture->fault != MOTION_OK)
        return capture->fault;
    if (capture->count == capture->capacity)
        return MOTION_FULL;

    struct icm45686_sample raw;
    enum icm45686_status status = icm45686_poll(imu, &raw);
    if (status == ICM45686_EMPTY)
        return MOTION_EMPTY;
    if (status != ICM45686_OK)
        return capture->fault = MOTION_DRIVER_ERROR;

    uint64_t tick = raw.timestamp;
    if (capture->count) {
        const struct motion_sample *last = &capture->samples[capture->count - 1];
        uint16_t delta = (uint16_t)(raw.timestamp - last->raw.timestamp);
        if (delta > capture->expected_ticks + capture->tolerance_ticks)
            return capture->fault = MOTION_GAP;
        if (delta < capture->expected_ticks - capture->tolerance_ticks ||
            last->tick > UINT64_MAX - delta)
            return capture->fault = MOTION_TIME_ERROR;
        tick = last->tick + delta;
    }
    /* Field copies avoid a freestanding Arm runtime dependency on memmove. */
    struct motion_sample *sample = &capture->samples[capture->count];
    sample->tick = tick;
    sample->raw.timestamp = raw.timestamp;
    for (size_t i = 0; i < 3; i++) {
        sample->raw.accel[i] = raw.accel[i];
        sample->raw.gyro[i] = raw.gyro[i];
    }
    capture->count++;
    return MOTION_OK;
}
