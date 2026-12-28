#include "motion.h"
#include "test_imu_fixture.h"
#include <stdio.h>

static void capture_wrap(void)
{
    struct motion_sample samples[3];
    struct motion_capture capture = {.samples = samples, .capacity = 3,
                                     .expected_ticks = 625, .tolerance_ticks = 2};
    struct imu_fixture f = imu_ready;
    struct icm45686 imu = {.read = imu_read_mock, .context = &f};
    f.reg[0x12] = 0;
    assert(motion_poll(&capture, &imu) == MOTION_EMPTY && capture.count == 0);
    f.reg[0x12] = 1;
    assert(motion_poll(&capture, &imu) == MOTION_OK);
    imu_set_timestamp(&f, 2);
    assert(motion_poll(&capture, &imu) == MOTION_OK);
    imu_set_timestamp(&f, 625);
    assert(motion_poll(&capture, &imu) == MOTION_OK);
    assert(samples[0].tick == 0xfd8f && samples[0].raw.accel[0] == -32767);
    assert(samples[1].tick == 65538 && samples[1].raw.timestamp == 2);
    assert(samples[2].tick == 66161 && samples[2].raw.gyro[2] == -32513);
    unsigned reads = f.reads;
    assert(motion_poll(&capture, &imu) == MOTION_FULL);
    assert(f.reads == reads && f.pops == 3 && capture.count == 3);
}

static void reject(uint16_t delta, uint8_t status, enum motion_status expected,
                   enum icm45686_status driver_fault)
{
    struct motion_sample samples[2] = {0};
    struct motion_capture capture = {.samples = samples, .capacity = 2,
                                     .expected_ticks = 625, .tolerance_ticks = 2};
    struct imu_fixture f = imu_ready;
    struct icm45686 imu = {.read = imu_read_mock, .context = &f};
    assert(motion_poll(&capture, &imu) == MOTION_OK);
    f.reg[0x19] = status;
    imu_set_timestamp(&f, (uint16_t)(0xfd8f + delta));
    assert(motion_poll(&capture, &imu) == expected && imu.fault == driver_fault);
    unsigned reads = f.reads;
    assert(motion_poll(&capture, &imu) == expected && f.reads == reads);
    assert(capture.count == 1 && samples[0].tick == 0xfd8f && samples[1].tick == 0);
}

int main(void)
{
    capture_wrap();
    reject(622, 0, MOTION_TIME_ERROR, ICM45686_OK);
    reject(628, 0, MOTION_GAP, ICM45686_OK);
    reject(0, 0, MOTION_DRIVER_ERROR, ICM45686_STALE);
    reject(625, 0x80, MOTION_DRIVER_ERROR, ICM45686_RESET);
    reject(625, 1, MOTION_DRIVER_ERROR, ICM45686_FIFO_FULL);

    struct imu_fixture f = imu_ready;
    struct icm45686 imu = {.read = imu_read_mock, .context = &f};
    struct motion_sample samples[2] = {0};
    struct motion_capture capture = {.samples = samples, .capacity = 2};
    assert(motion_poll(NULL, &imu) == MOTION_INVALID);
    assert(motion_poll(&capture, NULL) == MOTION_INVALID);
    assert(motion_poll(&capture, &imu) == MOTION_INVALID);
    capture.expected_ticks = INT16_MAX;
    capture.tolerance_ticks = 1;
    assert(motion_poll(&capture, &imu) == MOTION_INVALID && f.reads == 0);
    capture.expected_ticks = 625;
    imu_set_timestamp(&f, UINT16_MAX);
    assert(motion_poll(&capture, &imu) == MOTION_OK);
    samples[0].tick = UINT64_MAX;
    imu_set_timestamp(&f, 624);
    assert(motion_poll(&capture, &imu) == MOTION_TIME_ERROR && capture.count == 1);
    puts("Synthetic motion capture checks passed (host only)");
}
