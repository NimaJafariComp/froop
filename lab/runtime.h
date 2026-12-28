#ifndef MG_RUNTIME_H
#define MG_RUNTIME_H

#include "as6221.h"
#include "record.h"

enum power_action { POWER_START, POWER_IDLE, POWER_STOP };

struct temperature_sample {
    uint64_t read_tick; /* Register read time, not a conversion timestamp. */
    struct as6221_sample value;
    enum as6221_status status;
};

/* One zero-initialized runtime per run. All buffers and callbacks remain
 * caller-owned and exclusive until export. All periods use optical clock ticks. */
struct runtime {
    struct recorder *recorder;
    uint32_t optical_period, skew; /* Maximum absolute phase error per stream. */
    uint16_t motion_origin, motion_scale; /* Paired first counter and ticks/count. */
    bool (*power)(void *context, enum power_action action);
    void *power_context;
    struct {
        as6221_read read;
        void *context;
        uint32_t period;
        struct temperature_sample *samples;
        size_t capacity, count;
    } temperature; /* Optional, retained separately from v1. */

    uint64_t now, optical_due, motion_due, temperature_due, motion_tick;
    uint32_t motion_period;
    bool active, frozen, power_fault;
};

/* Supply the extended device tick paired with motion_origin. Call step at
 * each deadline. Empty streams stay due for retry until the next period. */
bool runtime_start(struct runtime *rt, uint64_t origin);
bool runtime_step(struct runtime *rt, uint64_t now);
bool runtime_stop(struct runtime *rt);
bool runtime_write(const struct runtime *rt, const struct marker *id,
                   write_bytes write, void *context);

#endif
