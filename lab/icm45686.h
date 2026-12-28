#ifndef MG_ICM45686_H
#define MG_ICM45686_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum icm45686_status {
    ICM45686_OK,
    ICM45686_EMPTY,
    ICM45686_IO_ERROR,
    ICM45686_WRONG_DEVICE,
    ICM45686_UNSUPPORTED,
    ICM45686_FIFO_FULL,
    ICM45686_RESET,
    ICM45686_BAD_FRAME,
    ICM45686_STALE,
    ICM45686_INVALID
};

/* Candidate profile only. Nominal 100 Hz LN, +/-16 g and +/-2000 dps. */
struct icm45686_sample {
    int16_t accel[3];
    int16_t gyro[3];
    uint16_t timestamp; /* Native wrapping counter, nominal 16 us per tick. */
};

/* Return bytes transferred. Logical addresses include IPREG_TOP1 (0xA2xx).
 * A FIFO read consumes one frame in a single burst. INT1 status clears on read. */
typedef size_t (*icm45686_read)(void *context, uint16_t address,
                                uint8_t *dst, size_t length);

struct icm45686 {
    icm45686_read read;
    void *context;
    uint16_t last_timestamp;
    bool have_timestamp;
    enum icm45686_status fault;
};

/* Start a known fresh, stable run with only read/context set. Sole reader.
 * Only OK updates out. EMPTY is retryable. A stream fault ends this run.
 * Timestamp order assumes less than half a counter cycle between frames. */
enum icm45686_status icm45686_poll(struct icm45686 *imu, struct icm45686_sample *out);

#endif
