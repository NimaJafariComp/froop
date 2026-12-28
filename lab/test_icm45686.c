#include "test_imu_fixture.h"
#include <stdio.h>

static void reject(struct imu_fixture f, enum icm45686_status status)
{
    struct icm45686 imu = {.read = imu_read_mock, .context = &f};
    struct icm45686_sample out = {.timestamp = 42, .gyro = {7}};
    assert(icm45686_poll(&imu, &out) == status);
    assert(out.timestamp == 42 && out.gyro[0] == 7 && !imu.have_timestamp);
    assert(f.pops == (status == ICM45686_BAD_FRAME ? 1u : 0u));
    unsigned reads = f.reads;
    assert(icm45686_poll(&imu, &out) == status && f.reads == reads);
}

int main(void)
{
    struct imu_fixture f = imu_ready;
    struct icm45686 imu = {.read = imu_read_mock, .context = &f};
    struct icm45686_sample out = {0};
    assert(icm45686_poll(NULL, &out) == ICM45686_INVALID);
    assert(icm45686_poll(&imu, NULL) == ICM45686_INVALID);
    assert(icm45686_poll(&(struct icm45686){0}, &out) == ICM45686_INVALID);
    assert(icm45686_poll(&imu, &out) == ICM45686_OK);
    assert(out.accel[0] == -32767 && out.accel[1] == 32767 && out.accel[2] == 0x1234);
    assert(out.gyro[0] == -1 && out.gyro[1] == 0 && out.gyro[2] == -32513);
    assert(out.timestamp == 0xfd8f && f.pops == 1);
    for (unsigned i = 1; i <= f.reads; i++) {
        struct imu_fixture short_read = imu_ready;
        short_read.fail = i;
        reject(short_read, ICM45686_IO_ERROR);
    }
    f.reg[0x12] = 0;
    assert(icm45686_poll(&imu, &out) == ICM45686_EMPTY);
    assert(f.pops == 1 && out.timestamp == 0xfd8f);
    f.reg[0x12] = 1;
    imu_set_timestamp(&f, 0); /* +625 ticks across wrap */
    assert(icm45686_poll(&imu, &out) == ICM45686_OK && out.timestamp == 0);
    struct icm45686 wrapped = imu;
    assert(icm45686_poll(&imu, &out) == ICM45686_STALE);
    imu_set_timestamp(&f, UINT16_MAX);
    assert(icm45686_poll(&wrapped, &out) == ICM45686_STALE && out.timestamp == 0);

    f = imu_ready;
    f.reg[0x72] = 0;
    reject(f, ICM45686_WRONG_DEVICE);
    const struct { uint8_t address, bit; } config[] = {
        {0x10, 1}, {0x16, 1}, {0x1b, 1}, {0x1c, 1}, {0x1d, 0x40},
        {0x20, 0x80}, {0x21, 8}, {0x22, 4}, {0x23, 0x40}, {0x28, 1}
    };
    for (size_t i = 0; i < sizeof config / sizeof config[0]; i++) {
        f = imu_ready;
        f.reg[config[i].address] ^= config[i].bit;
        reject(f, ICM45686_UNSUPPORTED);
    }
    f = imu_ready;
    f.endian = 2;
    reject(f, ICM45686_UNSUPPORTED);
    f = imu_ready;
    f.smc &= 0xfe;
    reject(f, ICM45686_UNSUPPORTED);
    f = imu_ready;
    f.reg[0x19] = 1;
    reject(f, ICM45686_FIFO_FULL);
    f.reg[0x19] = 0x80;
    reject(f, ICM45686_RESET);
    f = imu_ready;
    f.reg[0x12] = 128;
    reject(f, ICM45686_FIFO_FULL);
    for (unsigned bit = 0; bit < 8; bit++) {
        f = imu_ready;
        f.frame[0] ^= 1u << bit;
        reject(f, ICM45686_BAD_FRAME);
    }
    for (unsigned i = 1; i <= 11; i += 2) {
        f = imu_ready;
        f.frame[i] = 0;
        f.frame[i + 1] = 0x80;
        reject(f, ICM45686_BAD_FRAME);
    }
    puts("Synthetic candidate ICM-45686 FIFO checks passed (host only)");
}
