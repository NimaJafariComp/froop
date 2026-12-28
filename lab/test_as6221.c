#include "as6221.h"
#include <assert.h>
#include <stdio.h>

struct fixture {
    uint16_t word;
    size_t count;
    unsigned reads;
};

static size_t read_mock(void *context, uint8_t reg, uint8_t *dst, size_t length)
{
    struct fixture *f = context;
    assert(reg == 0 && length == 2);
    f->reads++;
    if (f->count >= 1)
        dst[0] = (uint8_t)(f->word >> 8);
    if (f->count >= 2)
        dst[1] = (uint8_t)f->word;
    return f->count;
}

int main(void)
{
    struct fixture f = {0};
    struct as6221_sample out = {.raw = 0x2580, .celsius_x128 = 75 * 128};
    assert(as6221_poll(NULL, &f, &out) == AS6221_INVALID);
    assert(as6221_poll(read_mock, &f, NULL) == AS6221_INVALID);
    assert(!f.reads);
    for (size_t count = 0; count <= 3; count++) {
        if (count == 2)
            continue;
        f.count = count;
        assert(as6221_poll(read_mock, &f, &out) == AS6221_IO_ERROR);
        assert(out.raw == 0x2580 && out.celsius_x128 == 75 * 128);
    }

    f.count = 2;
    for (int32_t value = INT16_MIN; value <= INT16_MAX; value++) {
        f.word = (uint16_t)value;
        f.reads = 0;
        enum as6221_status expected = f.word <= 0x3e80 || f.word >= 0xec00
            ? AS6221_IN_RANGE : AS6221_OUT_OF_RANGE;
        assert(as6221_poll(read_mock, &f, &out) == expected);
        assert(f.reads == 1 && out.raw == f.word && out.celsius_x128 == value);
    }
    puts("Synthetic AS6221 register checks passed (host only)");
}
