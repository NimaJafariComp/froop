#include "afe.h"

/* Analog Devices MAX86140/MAX86141, Table 3 and FIFO registers (pp. 16–17),
 * FIFO data format (p. 20), SPI FIFO burst read (p. 54).
 * https://www.analog.com/media/en/technical-documentation/data-sheets/MAX86140-MAX86141.pdf */
enum optical_status max86140_read(void *context, struct optical_sample *out)
{
    struct max86140 *afe = context;
    if (!afe || !afe->read || !out)
        return OPTICAL_INVALID;
    if (afe->next_sequence == UINT64_MAX)
        return OPTICAL_SEQUENCE_ERROR;

    /* A pop clears the overflow counter. Check it immediately before data. */
    uint8_t count, overflow;
    if (afe->read(afe->context, 0x07, &count, 1, NULL) != 1 ||
        afe->read(afe->context, 0x06, &overflow, 1, NULL) != 1)
        return OPTICAL_IO_ERROR;
    if (overflow & 0x7f)
        return OPTICAL_OVERFLOW;
    if (count > 128 || (overflow & 0x80))
        return OPTICAL_IO_ERROR;
    if (!count)
        return OPTICAL_EMPTY;
    if (count > 1)
        return OPTICAL_TIME_ERROR; /* One ready event cannot date a backlog. */

    uint8_t bytes[3];
    uint64_t tick = UINT64_MAX;
    if (afe->read(afe->context, 0x08, bytes, sizeof bytes, &tick) != sizeof bytes)
        return OPTICAL_IO_ERROR;
    uint32_t word = (uint32_t)bytes[0] << 16 | (uint32_t)bytes[1] << 8 | bytes[2];
    uint32_t tag = word >> 19;
    if (tag < 1 || tag > 6)
        return OPTICAL_INVALID; /* Includes replacement, empty and timing tags. */
    if (tag != 1)
        return OPTICAL_WRONG_CHANNEL;
    if (tick == UINT64_MAX)
        return OPTICAL_TIME_ERROR;

    *out = (struct optical_sample){afe->next_sequence++, tick, word & 0x7ffff, tag};
    return OPTICAL_OK;
}
