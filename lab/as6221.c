#include "as6221.h"

/* Candidate only. ams OSRAM DS000751 v5-00, §§5.1, 6.2.9–6.2.10.
 * https://www.mouser.com/datasheet/2/588/AS6221_DS000751_5_00-3576849.pdf */
enum as6221_status as6221_poll(as6221_read read, void *context, struct as6221_sample *out)
{
    if (!read || !out)
        return AS6221_INVALID;
    uint8_t tval[2];
    if (read(context, 0x00, tval, sizeof tval) != sizeof tval)
        return AS6221_IO_ERROR;

    int32_t raw = ((uint16_t)tval[0] << 8) | tval[1];
    out->raw = (uint16_t)raw;
    out->celsius_x128 = (int16_t)(raw > INT16_MAX ? raw - 65536 : raw);
    if (out->celsius_x128 < -40 * 128 || out->celsius_x128 > 125 * 128)
        return AS6221_OUT_OF_RANGE;
    return AS6221_IN_RANGE;
}
