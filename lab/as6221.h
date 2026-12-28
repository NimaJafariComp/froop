#ifndef MG_AS6221_H
#define MG_AS6221_H

#include <stddef.h>
#include <stdint.h>

enum as6221_status {
    AS6221_IN_RANGE,
    AS6221_OUT_OF_RANGE,
    AS6221_IO_ERROR,
    AS6221_INVALID
};

struct as6221_sample {
    uint16_t raw;
    int16_t celsius_x128;
};

/* Return the byte count for one logical register read. On real hardware
 * any read can clear ALERT in interrupt mode. No bus adapter is supplied. */
typedef size_t (*as6221_read)(void *context, uint8_t reg, uint8_t *dst, size_t length);

/* Both range statuses preserve the complete TVAL word. Errors leave out
 * unchanged. TVAL cannot prove freshness and reads zero before first conversion. */
enum as6221_status as6221_poll(as6221_read read, void *context, struct as6221_sample *out);

#endif
