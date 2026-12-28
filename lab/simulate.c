#include "afe.h"
#include "runtime.h"
#include "test_imu_fixture.h"
#include <stdio.h>

/* 50 Hz optical, 100 Hz IMU. Clock origin deliberately crosses 32 bits. */
#define ORIGIN UINT64_C(4294960000)
enum { WORDS = 41 * 5 };
static size_t optical_mock(void *ctx, uint8_t reg, uint8_t *dst, size_t n, uint64_t *tick)
{
    unsigned *index = ctx;
    if (reg == 7 || reg == 6) {
        assert(n == 1 && !tick);
        *dst = reg == 7;
        return 1;
    }
    assert(reg == 8 && tick && n == 3);
    unsigned i = (*index)++, window = i / 5;
    bool bright = window && window <= 20 && (window % 4 == 2 || window % 4 == 3);
    uint32_t word = (1u << 19) + 100000 + 500 * bright + i % 5;
    dst[0] = (uint8_t)(word >> 16);
    dst[1] = (uint8_t)(word >> 8);
    dst[2] = (uint8_t)word;
    *tick = ORIGIN + i * 20000;
    return n;
}

static bool power(void *context, enum power_action action)
{
    bool *on = context;
    if ((*on && action == POWER_START) || (!*on && action != POWER_START))
        return false;
    *on = action != POWER_STOP;
    return true;
}

static size_t output(void *context, const uint8_t *bytes, size_t length)
{
    return fwrite(bytes, 1, length, context);
}

int main(int argc, char **argv)
{
    bool optical_only = argc == 3 && !strcmp(argv[2], "optical");
    if ((!optical_only && argc != 2) || strlen(argv[1]) != 1 || !strchr("123", argv[1][0]))
        return 2;
    unsigned run = argv[1][0] - '0', index = 0;
    struct marker id;
    if (!identify(&id, 100 + run, run))
        return 2;
    struct max86140 afe = {.read = optical_mock, .context = &index};
    struct imu_fixture f = imu_ready;
    struct icm45686 imu = {.read = imu_read_mock, .context = &f};
    struct optical_sample light[WORDS];
    struct motion_sample axes[2 * WORDS];
    struct recorder r = {
        .source = SIMULATED, .profile = optical_only ? 1 : 2, .tick_hz = 1000000,
        .optical = {.samples = light, .capacity = WORDS, .channel = 1},
        .read = max86140_read, .context = &afe,
        .motion = {.samples = axes, .capacity = 2 * WORDS, .expected_ticks = 625},
        .imu = optical_only ? NULL : &imu
    };
    bool on = false;
    struct runtime rt = {
        .recorder = &r, .optical_period = 20000, .skew = 2,
        .motion_origin = 0xfd8f, .motion_scale = 16,
        .power = power, .power_context = &on
    };
    if (!runtime_start(&rt, ORIGIN))
        return 2;
    for (unsigned i = 0; i < 2 * WORDS; i++) {
        imu_set_timestamp(&f, (uint16_t)(0xfd8f + 625 * i));
        if (run == 3 && i == 12)
            f.reg[0x19] = 1; /* Preserve the prefix after a simulated FIFO fault. */
        if (optical_only && run == 3 && i == 12)
            afe.next_sequence = UINT64_MAX;
        if (!runtime_step(&rt, ORIGIN + i * 10000))
            break;
    }
    runtime_stop(&rt);
    return on || !runtime_write(&rt, &id, output, stdout) || fflush(stdout) != 0;
}
