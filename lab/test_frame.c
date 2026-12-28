#include "record.h"
#include <assert.h>
#include <stdio.h>
#include <string.h>

/* Read a complete synthetic segment and emit a length-prefixed test stream.
 * Only the inner frame would occupy a characteristic value. */
int main(void)
{
    uint8_t segment[16000], frame[244], retry[244];
    size_t length = fread(segment, 1, sizeof segment, stdin);
    assert(feof(stdin) && length == 14008 && !memcmp(segment, "SIM1", 4));
    assert(!record_frame(NULL, length, 0, frame, sizeof frame));
    assert(!record_frame(segment, length, 0, NULL, sizeof frame));
    assert(!record_frame(segment, length, 0, frame, 12));
    assert(!record_frame(segment, length, length, frame, 20));
    assert(!record_frame(segment, length, SIZE_MAX, frame, 20));
    assert(!record_frame(segment, 67, 0, frame, 20));
    assert(!record_frame(segment, SIZE_MAX, 0, frame, 20));
    assert(record_frame(segment, length, length - 1, frame, 13) == 13);
    assert(frame[12] == segment[length - 1]);
    size_t offset = 0;
    unsigned number = 0;
    while (offset < length) {
        size_t capacity = number++ % 2 ? 244 : 20;
        size_t n = record_frame(segment, length, offset, frame, capacity);
        assert(n > 12 && n <= capacity && n - 12 <= length - offset);
        assert(!memcmp(frame, segment + length - 4, 4));
        assert(!memcmp(frame + 12, segment + offset, n - 12));
        /* Backpressure or disconnect before acceptance leaves offset unchanged. */
        assert(record_frame(segment, length, offset, retry, capacity) == n);
        assert(!memcmp(frame, retry, n));
        assert(putchar((int)(n & 255)) != EOF && putchar((int)(n >> 8)) != EOF);
        assert(fwrite(frame, 1, n, stdout) == n);
        offset += n - 12;
    }
    return fflush(stdout) != 0;
}
