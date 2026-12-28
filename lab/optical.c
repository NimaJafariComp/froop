#include "optical.h"

enum optical_status optical_poll(struct optical_capture *capture,
                                 optical_read read_sample, void *context)
{
    if (!capture || !read_sample || !capture->samples || !capture->capacity ||
        capture->count > capture->capacity)
        return OPTICAL_INVALID;
    if (capture->fault != OPTICAL_OK)
        return capture->fault;
    if (capture->count == capture->capacity)
        return OPTICAL_FULL;

    struct optical_sample sample;
    enum optical_status status = read_sample(context, &sample);
    if (status == OPTICAL_EMPTY)
        return status;
    if (status == OPTICAL_OK && sample.channel != capture->channel)
        status = OPTICAL_WRONG_CHANNEL;
    if (status == OPTICAL_OK && capture->count) {
        const struct optical_sample *last = &capture->samples[capture->count - 1];
        if (sample.sequence <= last->sequence || sample.sequence - last->sequence != 1)
            status = OPTICAL_SEQUENCE_ERROR;
        else if (sample.tick <= last->tick)
            status = OPTICAL_TIME_ERROR;
    }

    if (status == OPTICAL_OK)
        capture->samples[capture->count++] = sample;
    else
        capture->fault = status;
    return status;
}
