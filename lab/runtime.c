#include "runtime.h"

bool runtime_stop(struct runtime *rt)
{
    if (!rt || (!rt->active && !rt->frozen))
        return false;
    if (rt->active) {
        rt->active = false;
        struct recorder *r = rt->recorder;
        /* An empty slot can no longer be retried after shutdown. */
        if (!r->stop && rt->now >= rt->optical_due) {
            r->optical.fault = OPTICAL_TIME_ERROR;
            r->stop = STOP_OPTICAL;
        }
        if (!r->stop && r->imu && rt->now >= rt->motion_due) {
            r->motion.fault = MOTION_GAP;
            r->stop = STOP_MOTION;
        }
        if (!rt->power(rt->power_context, POWER_STOP)) {
            rt->power_fault = true;
            if (!r->stop)
                r->stop = STOP_INVALID;
        }
        rt->frozen = true;
    }
    return rt->recorder->stop == RUNNING;
}

static bool fail(struct runtime *rt, enum stop_reason reason)
{
    if (!rt->recorder->stop)
        rt->recorder->stop = reason;
    return runtime_stop(rt);
}

bool runtime_start(struct runtime *rt, uint64_t origin)
{
    if (!rt || rt->active || rt->frozen || !rt->recorder || !rt->power)
        return false;
    struct recorder *r = rt->recorder;
    rt->motion_period = (uint32_t)r->motion.expected_ticks * rt->motion_scale;
    if (!r->read || !r->optical.capacity || !r->optical.samples ||
        r->optical.count || r->optical.fault || r->motion.count || r->motion.fault ||
        2ULL * rt->skew >= rt->optical_period ||
        (r->imu && (!r->imu->read || r->imu->have_timestamp || r->imu->fault ||
                    !r->motion.samples || !r->motion.capacity ||
                    r->motion.tolerance_ticks >= r->motion.expected_ticks ||
                    r->motion.expected_ticks + r->motion.tolerance_ticks > INT16_MAX ||
                    2ULL * rt->skew >= rt->motion_period)) ||
        (rt->temperature.read && (!rt->temperature.period || !rt->temperature.samples ||
                                  !rt->temperature.capacity || rt->temperature.count)) ||
        (rt->temperature.period && !rt->temperature.read) || service(r, 0) != RUNNING)
        return false;

    rt->now = rt->optical_due = rt->motion_due = rt->temperature_due = origin;
    rt->motion_tick = origin;
    rt->active = true;
    if (!rt->power(rt->power_context, POWER_START)) {
        rt->power_fault = true;
        return fail(rt, STOP_INVALID);
    }
    return true;
}

static bool late(uint64_t now, uint64_t due, uint32_t period)
{
    return now >= due && (now - due >= period || due > UINT64_MAX - period);
}

static bool aligned(uint64_t actual, uint64_t due, uint32_t skew)
{
    return (actual > due ? actual - due : due - actual) <= skew;
}

bool runtime_step(struct runtime *rt, uint64_t now)
{
    if (!rt || !rt->active)
        return false;
    struct recorder *r = rt->recorder;
    if (now < rt->now)
        return fail(rt, STOP_INVALID);
    rt->now = now;

    /* Never consume a later sample to fill an expired slot. */
    if (late(now, rt->optical_due, rt->optical_period)) {
        r->optical.fault = OPTICAL_TIME_ERROR;
        return fail(rt, STOP_OPTICAL);
    }
    if (r->imu && late(now, rt->motion_due, rt->motion_period)) {
        r->motion.fault = MOTION_GAP;
        return fail(rt, STOP_MOTION);
    }
    bool temperature = rt->temperature.read && now >= rt->temperature_due;
    if (temperature && late(now, rt->temperature_due, rt->temperature.period))
        return fail(rt, STOP_INVALID);
    if (temperature && rt->temperature.count == rt->temperature.capacity)
        return fail(rt, STOP_FULL);

    unsigned ready = (now >= rt->optical_due ? OPTICAL_READY : 0) |
                     (r->imu && now >= rt->motion_due ? MOTION_READY : 0);
    if (!ready && !temperature) {
        if (rt->power(rt->power_context, POWER_IDLE))
            return true;
        rt->power_fault = true;
        return fail(rt, STOP_INVALID);
    }

    size_t optics = r->optical.count, motion = r->motion.count;
    if (service(r, ready) != RUNNING)
        return runtime_stop(rt);
    if (r->optical.count != optics) {
        if (!aligned(r->optical.samples[optics].tick, rt->optical_due, rt->skew)) {
            r->optical.fault = OPTICAL_TIME_ERROR;
            return fail(rt, STOP_OPTICAL);
        }
        rt->optical_due += rt->optical_period;
    }
    if (r->motion.count != motion) {
        const struct motion_sample *samples = r->motion.samples;
        /* motion_poll already bounded each extended delta to 1..32767. */
        uint64_t delta = motion ? samples[motion].tick - samples[motion-1].tick : 0;
        uint64_t elapsed = delta * rt->motion_scale;
        if ((!motion && samples[0].tick != rt->motion_origin) ||
            elapsed > UINT64_MAX - rt->motion_tick ||
            !aligned(rt->motion_tick + elapsed, rt->motion_due, rt->skew)) {
            r->motion.fault = MOTION_TIME_ERROR;
            return fail(rt, STOP_MOTION);
        }
        rt->motion_tick += elapsed;
        rt->motion_due += rt->motion_period;
    }
    if (temperature) {
        struct temperature_sample *s = &rt->temperature.samples[rt->temperature.count];
        s->status = as6221_poll(rt->temperature.read, rt->temperature.context, &s->value);
        if (s->status != AS6221_IN_RANGE && s->status != AS6221_OUT_OF_RANGE)
            return fail(rt, STOP_INVALID);
        s->read_tick = now;
        rt->temperature.count++;
        rt->temperature_due += rt->temperature.period;
    }
    return true;
}

bool runtime_write(const struct runtime *rt, const struct marker *id,
                   write_bytes write, void *context)
{
    return rt && rt->frozen && write_record(rt->recorder, id, write, context);
}
