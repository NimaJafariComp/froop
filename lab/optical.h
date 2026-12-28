#ifndef MG_OPTICAL_H
#define MG_OPTICAL_H

#include <stddef.h>
#include <stdint.h>

/* One channel per run. The driver extends hardware counter wraps, never resets. */
struct optical_sample {
    uint64_t sequence;
    uint64_t tick;
    uint32_t raw;
    uint32_t channel;
};

enum optical_status {
    OPTICAL_OK,
    OPTICAL_EMPTY,
    OPTICAL_OVERFLOW,
    OPTICAL_IO_ERROR,
    OPTICAL_FULL,
    OPTICAL_WRONG_CHANNEL,
    OPTICAL_SEQUENCE_ERROR,
    OPTICAL_TIME_ERROR,
    OPTICAL_INVALID
};

/* Read one unfiltered native word. Report overflow before returning later data. */
typedef enum optical_status (*optical_read)(void *context, struct optical_sample *out);

struct optical_capture {
    struct optical_sample *samples;
    size_t capacity;
    uint32_t channel;
    size_t count;
    enum optical_status fault;
};

/* Zero count and fault for a new run. Terminal faults require a new run. */
enum optical_status optical_poll(struct optical_capture *capture,
                                 optical_read read_sample, void *context);

#endif
