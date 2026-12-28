#ifndef MG_AFE_H
#define MG_AFE_H

#include "optical.h"

/* MAX86140 bench reference only. One PPG1 slot (LEDC1, tag 1), no in-band
 * timestamps, proximity or picket-fence replacement. Settings and timing
 * association must be established separately. No MG part is assumed. */
struct max86140 {
    void *context;
    /* Return the actual byte count for one register read or FIFO burst.
     * For FIFO only, supply the extended device ready-event tick for this
     * word, never receipt time. Leave UINT64_MAX if association is uncertain. */
    size_t (*read)(void *context, uint8_t reg, uint8_t *bytes, size_t length,
                   uint64_t *tick);
    uint64_t next_sequence; /* Software ordinal only. Start at zero per run. */
};

/* Pass to optical_poll. A successful read preserves the 24 FIFO bits as
 * (channel << 19) | raw. Reading FIFO_DATA consumes the item. */
enum optical_status max86140_read(void *context, struct optical_sample *out);

#endif
