#ifndef MG_TEST_IMU_FIXTURE_H
#define MG_TEST_IMU_FIXTURE_H

#include "icm45686.h"

struct imu_fixture {
    uint8_t reg[0x73], smc, endian, frame[16];
    unsigned reads, counts, pops, fail;
};

static const struct imu_fixture imu_ready = {
    .reg = {
        [0x72] = 0xe9, [0x10] = 0x0f, [0x16] = 0x81,
        [0x1b] = 0x19, [0x1c] = 0x19, [0x1d] = 0x87,
        [0x20] = 0x20, [0x21] = 7, [0x22] = 2, [0x23] = 0x20,
        [0x12] = 1
    },
    .smc = 0x61,
    .frame = {0x68, 1, 0x80, 0xff, 0x7f, 0x34, 0x12,
              0xff, 0xff, 0, 0, 0xff, 0x80, 0xaa, 0x8f, 0xfd}
};

#if __STDC_HOSTED__
#include <assert.h>
#include <string.h>

static size_t imu_read_mock(void *context, uint16_t address, uint8_t *dst, size_t length)
{
    struct imu_fixture *f = context;
    if (++f->reads == f->fail)
        return length - 1;
    if (address == 0x14) {
        assert(length == sizeof f->frame && f->counts % 2 == 0);
        f->pops++;
        memcpy(dst, f->frame, length);
    } else if (address == 0x12) {
        assert(length == 2);
        /* The erratum makes the first count unreliable. */
        dst[0] = ++f->counts % 2 ? 0xff : f->reg[0x12];
        dst[1] = f->reg[0x13];
    } else if (address == 0xa258 || address == 0xa267) {
        assert(length == 1);
        *dst = address == 0xa258 ? f->smc : f->endian;
    } else {
        assert(address + length <= sizeof f->reg);
        memcpy(dst, f->reg + address, length);
    }
    return length;
}

static inline void imu_set_timestamp(struct imu_fixture *f, uint16_t timestamp)
{
    f->frame[14] = (uint8_t)timestamp;
    f->frame[15] = (uint8_t)(timestamp >> 8);
}

#endif
#endif
