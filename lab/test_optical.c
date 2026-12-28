#include "optical.h"
#include <assert.h>
#include <stdio.h>

struct fixture {
    enum optical_status status;
    struct optical_sample next;
    unsigned reads;
};

static enum optical_status fake_read(void *context, struct optical_sample *out)
{
    struct fixture *source = context;
    source->reads++;
    *out = source->next;
    return source->status;
}

static void replay(void)
{
    struct optical_sample data[2];
    struct optical_capture capture = {.samples = data, .capacity = 2, .channel = 7};
    struct fixture source = {OPTICAL_EMPTY, {UINT32_MAX, UINT32_MAX, UINT32_MAX, 7}, 0};
    assert(optical_poll(&capture, fake_read, &source) == OPTICAL_EMPTY);
    assert(capture.count == 0);
    source.status = OPTICAL_OK;
    assert(optical_poll(&capture, fake_read, &source) == OPTICAL_OK);
    source.next.sequence++;
    source.next.tick += 3;
    source.next.raw = 0;
    assert(optical_poll(&capture, fake_read, &source) == OPTICAL_OK);
    assert(capture.count == 2 && data[0].raw == UINT32_MAX && data[1].raw == 0);
    assert(data[0].sequence == UINT32_MAX && data[0].tick == UINT32_MAX);
    assert(data[1].tick == source.next.tick && data[1].sequence == source.next.sequence);
    assert(data[0].channel == 7 && data[1].channel == 7);
    assert(optical_poll(&capture, fake_read, &source) == OPTICAL_FULL);
    assert(source.reads == 3 && capture.count == 2);
}

static void reject(enum optical_status status, struct optical_sample bad,
                   enum optical_status expected)
{
    struct optical_sample data[2] = {0};
    struct optical_capture capture = {.samples = data, .capacity = 2, .channel = 7};
    struct fixture source = {OPTICAL_OK, {3, 20, 42, 7}, 0};
    assert(optical_poll(&capture, fake_read, &source) == OPTICAL_OK);
    source.status = status;
    source.next = bad;
    assert(optical_poll(&capture, fake_read, &source) == expected);
    assert(capture.count == 1 && data[0].raw == 42 && data[1].raw == 0);
    source.status = OPTICAL_OK;
    assert(optical_poll(&capture, fake_read, &source) == expected);
    assert(source.reads == 2);
}

int main(void)
{
    replay();
    replay();
    struct optical_sample next = {4, 21, 99, 7};
    reject(OPTICAL_OVERFLOW, next, OPTICAL_OVERFLOW);
    reject(OPTICAL_IO_ERROR, next, OPTICAL_IO_ERROR);
    reject(OPTICAL_OK, (struct optical_sample){4, 21, 99, 8}, OPTICAL_WRONG_CHANNEL);
    reject(OPTICAL_OK, (struct optical_sample){3, 21, 99, 7}, OPTICAL_SEQUENCE_ERROR);
    reject(OPTICAL_OK, (struct optical_sample){2, 21, 99, 7}, OPTICAL_SEQUENCE_ERROR);
    reject(OPTICAL_OK, (struct optical_sample){5, 21, 99, 7}, OPTICAL_SEQUENCE_ERROR);
    reject(OPTICAL_OK, (struct optical_sample){4, 20, 99, 7}, OPTICAL_TIME_ERROR);
    reject(OPTICAL_OK, (struct optical_sample){4, 19, 99, 7}, OPTICAL_TIME_ERROR);
    struct optical_capture empty = {0};
    assert(optical_poll(NULL, fake_read, NULL) == OPTICAL_INVALID);
    assert(optical_poll(&empty, fake_read, NULL) == OPTICAL_INVALID);
    assert(optical_poll(&empty, NULL, NULL) == OPTICAL_INVALID);
    puts("Synthetic optical capture checks passed (host only)");
}
