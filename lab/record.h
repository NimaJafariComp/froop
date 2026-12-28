#ifndef MG_RECORD_H
#define MG_RECORD_H

#include "marker.h"
#include "motion.h"
#include "optical.h"

enum ready { OPTICAL_READY = 1, MOTION_READY = 2 };
enum stop_reason { RUNNING, STOP_FULL, STOP_OPTICAL, STOP_MOTION, STOP_INVALID };

enum capture_source { SIMULATED = 1, UNVERIFIED };
struct recorder {
    enum capture_source source;
    uint32_t profile, tick_hz; /* Applied-settings record ID and optical clock. */
    struct optical_capture optical;
    optical_read read;
    void *context;
    struct motion_capture motion; /* Optional. Leave zeroed without an IMU. */
    struct icm45686 *imu;
    enum stop_reason stop;
};

/* Single consumer. Service at most one sample per indicated source. */
enum stop_reason service(struct recorder *r, unsigned ready);

typedef size_t (*write_bytes)(void *context, const uint8_t *bytes, size_t n);

/* Freeze both buffers before export. On short output
 * retain the buffers and retry to a fresh destination. */
bool write_record(const struct recorder *r, const struct marker *id,
                  write_bytes write, void *context);

/* Slice one immutable v1 recording into a caller-owned notification buffer.
 * Advance by the returned size minus 12 only after enqueue succeeds. */
size_t record_frame(const uint8_t *record, size_t length, size_t offset,
                    uint8_t *frame, size_t capacity);

#endif
