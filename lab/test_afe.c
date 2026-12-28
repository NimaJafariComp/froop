#include "afe.h"
#include <assert.h>
#include <stdio.h>

struct fixture {
    uint8_t count, overflow, word[3];
    uint64_t tick;
    unsigned calls, short_read;
};

static size_t read_register(void *context, uint8_t reg, uint8_t *bytes,
                            size_t length, uint64_t *tick)
{
    struct fixture *f = context;
    ++f->calls;
    if (f->calls == 1) {
        assert(reg == 0x07 && length == 1 && !tick);
        bytes[0] = f->count;
    } else if (f->calls == 2) {
        assert(reg == 0x06 && length == 1 && !tick);
        bytes[0] = f->overflow;
    } else {
        assert(f->calls == 3 && reg == 0x08 && length == 3 && tick);
        for (size_t i = 0; i < length; ++i)
            bytes[i] = f->word[i];
        if (f->tick != UINT64_MAX)
            *tick = f->tick;
    }
    return f->calls == f->short_read ? length - 1 : length;
}

static void reject(struct fixture f, enum optical_status expected, unsigned calls)
{
    struct max86140 afe = {&f, read_register, 7};
    struct optical_sample out = {3, 4, 5, 6};
    assert(max86140_read(&afe, &out) == expected);
    assert(f.calls == calls && afe.next_sequence == 7);
    assert(out.sequence == 3 && out.tick == 4 && out.raw == 5 && out.channel == 6);
}

int main(void)
{
    struct fixture f = {0};
    struct max86140 afe = {&f, read_register, 0};
    struct optical_sample data[4] = {0};
    struct optical_capture capture = {.samples = data, .capacity = 4, .channel = 1};
    assert(optical_poll(&capture, max86140_read, &afe) == OPTICAL_EMPTY);
    assert(f.calls == 2 && capture.count == 0);
    f = (struct fixture){.count = 1, .word = {0x08, 0, 0}, .tick = UINT32_MAX};
    assert(optical_poll(&capture, max86140_read, &afe) == OPTICAL_OK);
    assert(data[0].sequence == 0 && data[0].tick == UINT32_MAX && data[0].raw == 0);
    f = (struct fixture){.count = 1, .word = {0x0d, 0x23, 0x45}, .tick = f.tick + 5};
    assert(optical_poll(&capture, max86140_read, &afe) == OPTICAL_OK);
    assert(data[1].sequence == 1 && data[1].tick == f.tick && data[1].channel == 1);
    assert(data[1].raw == 0x52345 && (data[1].channel << 19 | data[1].raw) == 0x0d2345);
    f = (struct fixture){.count = 1, .word = {0x0f, 0xff, 0xff}, .tick = f.tick + 5};
    assert(optical_poll(&capture, max86140_read, &afe) == OPTICAL_OK);
    assert(data[2].raw == 0x7ffff && data[2].sequence == 2);
    f = (struct fixture){.count = 128, .overflow = 127};
    assert(optical_poll(&capture, max86140_read, &afe) == OPTICAL_OVERFLOW);
    assert(optical_poll(&capture, max86140_read, &afe) == OPTICAL_OVERFLOW);
    assert(f.calls == 2 && capture.count == 3 && data[2].raw == 0x7ffff);

    reject((struct fixture){.overflow = 1}, OPTICAL_OVERFLOW, 2);
    reject((struct fixture){.count = 1, .overflow = 0x80}, OPTICAL_IO_ERROR, 2);
    reject((struct fixture){.count = 2}, OPTICAL_TIME_ERROR, 2);
    reject((struct fixture){.count = 129}, OPTICAL_IO_ERROR, 2);
    reject((struct fixture){.count = 1, .word = {0x08}, .tick = UINT64_MAX},
           OPTICAL_TIME_ERROR, 3);
    for (unsigned i = 1; i <= 3; ++i)
        reject((struct fixture){.count = 1, .short_read = i}, OPTICAL_IO_ERROR, i);
    for (uint8_t tag = 0; tag < 32; ++tag) {
        if (tag != 1)
            reject((struct fixture){.count = 1, .word = {(uint8_t)(tag << 3)}},
                   tag >= 2 && tag <= 6 ? OPTICAL_WRONG_CHANNEL : OPTICAL_INVALID, 3);
    }
    assert(max86140_read(NULL, data) == OPTICAL_INVALID);
    assert(max86140_read(&(struct max86140){0}, data) == OPTICAL_INVALID);
    assert(max86140_read(&afe, NULL) == OPTICAL_INVALID);
    afe.next_sequence = UINT64_MAX;
    assert(max86140_read(&afe, data) == OPTICAL_SEQUENCE_ERROR && f.calls == 2);
    puts("Synthetic MAX86140 bench FIFO checks passed (host only)");
}
