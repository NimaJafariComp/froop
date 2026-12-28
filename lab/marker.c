#include "marker.h"
#include "build_id.h"

bool identify(struct marker *out, uint64_t boot, uint64_t run)
{
    if (!out || !boot || !run)
        return false;
    *out = (struct marker){BUILD_ID, boot, run};
    return true;
}
