#ifndef MG_MARKER_H
#define MG_MARKER_H

#include <stdbool.h>
#include <stdint.h>

struct marker { uint64_t build, boot, run; };

/* A supported startup adapter must supply fresh nonzero identities. */
bool identify(struct marker *out, uint64_t boot, uint64_t run);

#endif
