#include "record.h"
#include <assert.h>
#include <stdio.h>

static size_t accept(void *context, const uint8_t *p, size_t n)
{
    unsigned *calls = context;
    assert(p && n);
    return ++*calls == 2 ? n - 1 : n;
}

static size_t collect(void *context, const uint8_t *p, size_t n)
{
    size_t *length = context;
    if (!*length) {
        assert(n == 64 && p[0] == 'R' && p[1] == 'A' && p[2] == 'W' && p[3] == '1');
        assert(p[28] == 77 && p[36] == 0 && p[37] == 128 && p[48] == STOP_FULL);
    }
    *length += n;
    return n;
}

static enum optical_status next(void *context, struct optical_sample *out)
{
    unsigned *calls = context;
    *out = (struct optical_sample){.tick = 1, .channel = 1};
    return ++*calls == 1 ? OPTICAL_EMPTY : OPTICAL_OK;
}

int main(void)
{
    struct marker a, b;
    assert(!identify(&a, 0, 1) && !identify(&a, 1, 0) && !identify(NULL, 1, 1));
    assert(identify(&a, 1, 2) && identify(&b, 2, 3));
    assert(a.build && a.build == b.build && a.boot != b.boot && a.run != b.run);

    unsigned calls = 0;
    struct optical_sample data[1];
    struct recorder r = {.optical = {.samples = data, .capacity = 1, .channel = 1},
                         .read = next, .context = &calls};
    assert(service(&r, OPTICAL_READY) == STOP_INVALID && !calls);
    r.stop = 0;
    r.source = UNVERIFIED;
    r.profile = 77;
    assert(service(&r, OPTICAL_READY) == STOP_INVALID && !calls);
    r.stop = 0;
    r.tick_hz = 32768;
    struct recorder wrong = r;
    wrong.source = SIMULATED;
    assert(service(&wrong, OPTICAL_READY) == STOP_INVALID && !calls);
    assert(service(&r, MOTION_READY) == STOP_INVALID && !calls);
    r.stop = 0;
    assert(service(&r, OPTICAL_READY) == RUNNING && !r.optical.count);
    assert(service(&r, OPTICAL_READY) == RUNNING && r.optical.count == 1);
    assert(service(&r, OPTICAL_READY) == STOP_FULL && calls == 2);
    assert(service(&r, OPTICAL_READY) == STOP_FULL && calls == 2);
    calls = 0;
    struct recorder invalid = r;
    invalid.profile = 0;
    assert(!write_record(&invalid, &a, accept, &calls) && !calls);
    assert(!write_record(&r, &a, accept, &calls) && calls == 2);
    size_t length = 0;
    assert(write_record(&r, &a, collect, &length) && length == 64 + 24 + 4);
    r.optical.count++;
    assert(!write_record(&r, &a, accept, &calls) && calls == 2);
    puts("Recorder marker, capacity and short output checks passed");
}
