#include "record.h"

static bool valid_profile(const struct recorder *r)
{
    if (!r->profile || !r->tick_hz)
        return false;
    if (r->source == UNVERIFIED)
        return true;
    return r->source == SIMULATED && r->profile == (r->imu ? 2u : 1u) &&
           r->tick_hz == 1000000 && r->optical.channel == 1;
}

enum stop_reason service(struct recorder *r, unsigned ready)
{
    if (!r)
        return STOP_INVALID;
    if (r->stop)
        return r->stop;
    if (!valid_profile(r) || (ready & ~(OPTICAL_READY | MOTION_READY)) ||
        ((ready & MOTION_READY) && !r->imu))
        return r->stop = STOP_INVALID;
    if (((ready & OPTICAL_READY) && r->optical.count == r->optical.capacity) ||
        ((ready & MOTION_READY) && r->motion.count == r->motion.capacity))
        return r->stop = STOP_FULL;
    if (ready & OPTICAL_READY) {
        enum optical_status s = optical_poll(&r->optical, r->read, r->context);
        if (s != OPTICAL_OK && s != OPTICAL_EMPTY)
            return r->stop = STOP_OPTICAL;
    }
    if (ready & MOTION_READY) {
        enum motion_status s = motion_poll(&r->motion, r->imu);
        if (s != MOTION_OK && s != MOTION_EMPTY)
            return r->stop = STOP_MOTION;
    }
    return RUNNING;
}

static void le(uint8_t *dst, uint64_t value, unsigned n)
{
    for (unsigned i = 0; i < n; i++, value >>= 8)
        dst[i] = (uint8_t)value;
}

static bool emit(write_bytes write, void *context, uint32_t *crc, const uint8_t *p, size_t n)
{
    if (write(context, p, n) != n)
        return false;
    for (size_t i = 0; i < n; i++) {
        *crc ^= p[i];
        for (unsigned bit = 0; bit < 8; bit++)
            *crc = (*crc >> 1) ^ ((*crc & 1) ? 0xedb88320u : 0);
    }
    return true;
}

bool write_record(const struct recorder *r, const struct marker *id,
                  write_bytes write, void *context)
{
    if (!r || !id || !write || !id->build || !id->boot || !id->run)
        return false;
    const struct optical_capture *o = &r->optical;
    const struct motion_capture *m = &r->motion;
    if (o->count > o->capacity || m->count > m->capacity ||
        o->count > UINT32_MAX || m->count > UINT32_MAX ||
        (o->count && !o->samples) || (m->count && (!m->samples || !r->imu)))
        return false;

    if (!valid_profile(r))
        return false;
    /* This format never certifies origin, settings or sensor continuity. */
    uint8_t header[64];
    le(header, r->source == SIMULATED ? 0x314d4953 : 0x31574152, 4); /* SIM1 / RAW1 */
    le(header + 4, id->build, 8);
    le(header + 12, id->boot, 8);
    le(header + 20, id->run, 8);
    le(header + 28, r->profile, 4);
    le(header + 32, o->channel, 4);
    le(header + 36, r->tick_hz, 4);
    le(header + 40, o->count, 4);
    le(header + 44, m->count, 4);
    le(header + 48, r->stop, 4);
    le(header + 52, o->fault, 4);
    le(header + 56, m->fault, 4);
    le(header + 60, r->imu ? r->imu->fault : 0, 4);
    uint32_t crc = UINT32_MAX;
    if (!emit(write, context, &crc, header, sizeof header))
        return false;
    uint8_t row[24];
    for (size_t i = 0; i < o->count; i++) {
        const struct optical_sample *s = &o->samples[i];
        le(row, s->sequence, 8);
        le(row + 8, s->tick, 8);
        le(row + 16, s->raw, 4);
        le(row + 20, s->channel, 4);
        if (!emit(write, context, &crc, row, sizeof row))
            return false;
    }
    for (size_t i = 0; i < m->count; i++) {
        const struct motion_sample *s = &m->samples[i];
        le(row, s->tick, 8);
        le(row + 8, s->raw.timestamp, 2);
        for (unsigned j = 0; j < 3; j++) {
            le(row + 10 + 2*j, (uint16_t)s->raw.accel[j], 2);
            le(row + 16 + 2*j, (uint16_t)s->raw.gyro[j], 2);
        }
        if (!emit(write, context, &crc, row, 22))
            return false;
    }
    le(row, ~crc, 4);
    return write(context, row, 4) == 4;
}

size_t record_frame(const uint8_t *record, size_t length, size_t offset,
                    uint8_t *frame, size_t capacity)
{
    if (!record || !frame || length < 68 || length > 16u * 1024 * 1024 ||
        offset >= length || capacity <= 12)
        return 0;
    size_t payload = length - offset;
    if (payload > capacity - 12)
        payload = capacity - 12;
    for (size_t i = 0; i < 4; i++)
        frame[i] = record[length - 4 + i];
    le(frame + 4, length, 4);
    le(frame + 8, offset, 4);
    for (size_t i = 0; i < payload; i++)
        frame[12+i] = record[offset+i];
    return 12 + payload;
}
