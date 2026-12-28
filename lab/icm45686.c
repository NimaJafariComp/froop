#include "icm45686.h"

/* TDK DS-000577 rev 1.0, §§6.1–6.2, 14.5, 15, 17.17–17.39, 17.79, 20.47, 20.50
 * https://invensense.tdk.com/wp-content/uploads/documentation/DS-000577_ICM-45686.pdf
 * One preconfigured profile. No hardware identification or setup of the MG. */
static const struct {
    uint16_t address;
    uint8_t mask, expected;
} profile[] = {
    {0x10, 0x0f, 0x0f},   /* Accel + gyro low noise */
    {0x1b, 0x7f, 0x19},   /* +/-16 g at 100 Hz */
    {0x1c, 0xff, 0x19},   /* +/-2000 dps at 100 Hz */
    {0x1d, 0xff, 0x87},   /* 2 KiB stop-on-full */
    {0x20, 0x80, 0x00},   /* No flush in progress */
    {0x21, 0x3f, 0x07},   /* FIFO interface, accel and gyro only */
    {0x22, 0x3f, 0x02},   /* Timestamp, no compression */
    {0x23, 0x60, 0x20},   /* Absolute counter, 16 us */
    {0x28, 0xff, 0x00},   /* No decimation */
    {0xa258, 0x03, 0x01}, /* Timestamp enabled, no FSYNC */
    {0xa267, 0x02, 0x00}, /* Little-endian FIFO and count */
    {0x16, 0xff, 0x81}    /* INT1 dedicated to reset and FIFO full */
};

static uint16_t little16(const uint8_t *p)
{
    return (uint16_t)(p[0] | ((uint16_t)p[1] << 8));
}

static int16_t axis(const uint8_t *p)
{
    int32_t raw = little16(p);
    return (int16_t)(raw > INT16_MAX ? raw - 65536 : raw);
}

static enum icm45686_status read_frame(struct icm45686 *imu, struct icm45686_sample *out)
{
    uint8_t value, count[2], frame[16];
    if (imu->read(imu->context, 0x72, &value, 1) != 1)
        return ICM45686_IO_ERROR;
    if (value != 0xe9)
        return ICM45686_WRONG_DEVICE;
    for (size_t i = 0; i < sizeof profile / sizeof profile[0]; i++) {
        if (imu->read(imu->context, profile[i].address, &value, 1) != 1)
            return ICM45686_IO_ERROR;
        if ((value & profile[i].mask) != profile[i].expected)
            return ICM45686_UNSUPPORTED;
    }

    /* TDK AN-000364 §2.2, use only the second FIFO count.
     * https://github.com/tdk-invn-oss/motion.mcu.icm45686.driver/blob/main/icm45686/imu/inv_imu_driver.c */
    if (imu->read(imu->context, 0x12, count, 2) != 2 ||
        imu->read(imu->context, 0x12, count, 2) != 2 ||
        imu->read(imu->context, 0x19, &value, 1) != 1)
        return ICM45686_IO_ERROR;
    if (value & 0x80)
        return ICM45686_RESET;
    if ((value & 1) || little16(count) >= 2048 / sizeof frame)
        return ICM45686_FIFO_FULL;
    if (!little16(count))
        return ICM45686_EMPTY;
    if (imu->read(imu->context, 0x14, frame, sizeof frame) != sizeof frame)
        return ICM45686_IO_ERROR;
    if (frame[0] != 0x68) /* Both sensors, timestamp, no format or ODR change */
        return ICM45686_BAD_FRAME;

    /* TDK INVALID_VALUE_FIFO
     * https://github.com/tdk-invn-oss/motion.mcu.icm45686.driver/blob/main/icm45686/imu/inv_imu_defs.h */
    for (size_t i = 1; i < 13; i += 2) {
        if (little16(frame + i) == 0x8000)
            return ICM45686_BAD_FRAME;
    }
    uint16_t timestamp = little16(frame + 14);
    uint16_t delta = (uint16_t)(timestamp - imu->last_timestamp);
    if (imu->have_timestamp && (!delta || delta > INT16_MAX))
        return ICM45686_STALE;
    imu->last_timestamp = timestamp;
    imu->have_timestamp = true;
    out->timestamp = timestamp;
    for (size_t i = 0; i < 3; i++) {
        out->accel[i] = axis(frame + 1 + 2 * i);
        out->gyro[i] = axis(frame + 7 + 2 * i);
    }
    return ICM45686_OK;
}

enum icm45686_status icm45686_poll(struct icm45686 *imu, struct icm45686_sample *out)
{
    if (!imu || !imu->read || !out)
        return ICM45686_INVALID;
    if (imu->fault != ICM45686_OK)
        return imu->fault;
    enum icm45686_status status = read_frame(imu, out);
    if (status != ICM45686_EMPTY)
        imu->fault = status;
    return status;
}
