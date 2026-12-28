#include "runtime.h"
#include "test_imu_fixture.h"
#include <stdio.h>

#define ORIGIN UINT64_C(4294960000)
struct fixture {
    struct runtime rt;
    struct recorder r;
    struct optical_sample light[3];
    struct motion_sample axes[4];
    struct temperature_sample temperature[2];
    struct icm45686 imu;
    struct imu_fixture bus;
    unsigned power[3], reads, temperatures;
    bool empty, short_read;
    uint64_t tick;
    int fail_action;
};

static bool power(void *context, enum power_action action)
{
    struct fixture *f = context;
    f->power[action]++;
    return f->fail_action != (int)action;
}

static enum optical_status light(void *context, struct optical_sample *sample)
{
    struct fixture *f = context;
    f->reads++;
    if (f->empty)
        return OPTICAL_EMPTY;
    *sample = (struct optical_sample){.sequence = f->r.optical.count, .channel = 1,
                                      .tick = f->tick, .raw = 123};
    return OPTICAL_OK;
}

static size_t temperature(void *context, uint8_t reg, uint8_t *dst, size_t n)
{
    struct fixture *f = context;
    assert(!reg && n == 2);
    dst[0] = f->temperatures++ ? 0x80 : 0xff;
    dst[1] = 0x80;
    return f->short_read ? 1 : n;
}

static void prepare(struct fixture *f)
{
    *f = (struct fixture){
        .rt = {.recorder = &f->r, .optical_period = 20000, .skew = 2,
               .motion_origin = 64911, .motion_scale = 16,
               .temperature = {.read = temperature, .context = f, .period = 30000,
                               .samples = f->temperature, .capacity = 2},
               .power = power, .power_context = f},
        .r = {.profile = 2, .tick_hz = 1000000, .source = SIMULATED,
              .read = light, .context = f, .imu = &f->imu,
              .optical = {.samples = f->light, .capacity = 3, .channel = 1},
              .motion = {.samples = f->axes, .capacity = 4,
                         .expected_ticks = 625, .tolerance_ticks = 1}},
        .imu = {.read = imu_read_mock, .context = &f->bus},
        .bus = imu_ready, .tick = ORIGIN, .fail_action = -1
    };
}

static size_t sink(void *context, const uint8_t *bytes, size_t length)
{
    size_t *size = context;
    if (!size)
        return length - 1;
    if (!*size)
        assert(length == 64 && bytes[40] == 2 && bytes[44] == 4 && !bytes[48]);
    *size += length;
    return length;
}

int main(void)
{
    struct fixture f;
    struct runtime *rt = &f.rt;
    struct marker id;
    assert(identify(&id, 123, 456));
    size_t size = 0;
    prepare(&f);
    assert(runtime_start(rt, ORIGIN) && !runtime_start(rt, ORIGIN));
    assert(!runtime_write(rt, &id, sink, &size) && !size);
    f.empty = true;
    assert(runtime_step(rt, ORIGIN) && !f.r.optical.count && f.r.motion.count == 1);
    f.empty = false;
    assert(runtime_step(rt, ORIGIN + 4) && f.light[0].tick == ORIGIN);
    assert(runtime_step(rt, ORIGIN + 5) && f.power[POWER_IDLE] == 1);
    for (unsigned i = 1; i <= 3; i++) {
        imu_set_timestamp(&f.bus, (uint16_t)(64911 + i * 625));
        f.tick = ORIGIN + i * 10000 - 2;
        assert(runtime_step(rt, ORIGIN + i * 10000));
        assert(rt->motion_tick == ORIGIN + i * 10000);
    }
    assert(f.axes[1].tick == 65536 && !f.axes[1].raw.timestamp);
    assert(f.reads == 3 && f.bus.pops == 4 && f.temperatures == 2);
    assert(rt->temperature.count == 2 && f.temperature[0].value.celsius_x128 == -128);
    assert(f.temperature[1].value.raw == 0x8080 && f.temperature[1].read_tick == ORIGIN + 30000);
    assert(f.temperature[1].status == AS6221_OUT_OF_RANGE);
    assert(runtime_stop(rt) && runtime_stop(rt) && f.power[POWER_STOP] == 1);
    assert(!runtime_step(rt, ORIGIN + 40000) && !runtime_start(rt, ORIGIN));
    assert(!runtime_write(rt, &id, sink, NULL) && runtime_write(rt, &id, sink, &size));
    assert(size == 68 + 2 * 24 + 4 * 22);

    prepare(&f);
    rt->motion_scale = 0;
    assert(!runtime_start(rt, ORIGIN) && !f.power[POWER_START]);
    prepare(&f);
    assert(runtime_start(rt, ORIGIN) && !runtime_step(rt, ORIGIN + 10000));
    assert(!f.reads && !f.bus.pops && f.r.motion.fault == MOTION_GAP);
    prepare(&f);
    f.empty = true;
    assert(runtime_start(rt, ORIGIN) && runtime_step(rt, ORIGIN));
    assert(!runtime_stop(rt) && f.r.stop == STOP_OPTICAL && !f.r.optical.count);
    prepare(&f);
    f.bus.reg[0x12] = 0;
    assert(runtime_start(rt, ORIGIN) && runtime_step(rt, ORIGIN));
    assert(!runtime_stop(rt) && f.r.motion.fault == MOTION_GAP && !f.r.motion.count);
    prepare(&f);
    f.tick += 3;
    assert(runtime_start(rt, ORIGIN) && !runtime_step(rt, ORIGIN));
    assert(f.r.optical.fault == OPTICAL_TIME_ERROR && f.power[POWER_STOP] == 1);
    prepare(&f);
    assert(runtime_start(rt, ORIGIN) && runtime_step(rt, ORIGIN));
    imu_set_timestamp(&f.bus, 1); /* Cadence allowed, phase off by 16 device ticks. */
    assert(!runtime_step(rt, ORIGIN + 10000) && f.r.motion.fault == MOTION_TIME_ERROR);
    prepare(&f);
    assert(runtime_start(rt, ORIGIN) && !runtime_step(rt, ORIGIN - 1));
    assert(!f.reads && f.r.stop == STOP_INVALID);
    prepare(&f);
    assert(runtime_start(rt, UINT64_MAX) && !runtime_step(rt, UINT64_MAX));
    assert(!f.reads && f.r.stop == STOP_OPTICAL);
    prepare(&f);
    rt->temperature.capacity = 1;
    rt->temperature.period = 10000;
    assert(runtime_start(rt, ORIGIN) && runtime_step(rt, ORIGIN));
    assert(!runtime_step(rt, ORIGIN + 10000) && f.r.stop == STOP_FULL);
    assert(f.temperatures == 1 && f.bus.pops == 1);
    prepare(&f);
    f.short_read = true;
    assert(runtime_start(rt, ORIGIN) && !runtime_step(rt, ORIGIN));
    assert(f.r.stop == STOP_INVALID && !rt->temperature.count);
    for (int action = POWER_START; action <= POWER_STOP; action++) {
        prepare(&f);
        f.fail_action = action;
        if (action == POWER_START)
            assert(!runtime_start(rt, ORIGIN) && !f.reads);
        else {
            assert(runtime_start(rt, ORIGIN) && runtime_step(rt, ORIGIN));
            if (action == POWER_IDLE)
                assert(!runtime_step(rt, ORIGIN + 1));
        }
        assert(!runtime_stop(rt) && rt->power_fault && f.r.stop == STOP_INVALID);
        assert(!runtime_step(rt, ORIGIN + 1) && f.power[POWER_STOP] == 1);
    }
    puts("Runtime scheduling, clock alignment, temperature, power and export checks passed");
}
