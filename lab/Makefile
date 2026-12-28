CC ?= cc
CFLAGS = -std=c11 -Wall -Wextra -Werror -pedantic
OUT = build
SHA256 = $(shell command -v sha256sum || echo shasum -a 256)
CORE = optical.c afe.c as6221.c icm45686.c motion.c marker.c record.c runtime.c
HEADERS = $(CORE:.c=.h)
TESTS = $(addprefix $(OUT)/test_,optical afe as6221 icm45686 motion record runtime)
HOST = $(CC) $(CFLAGS) $(EXTRA)

.PHONY: check host sanitize frames FORCE
check: host
	MG_BUILD=$(OUT) python3 -B -m unittest discover -v

host: $(TESTS) frames
	@set -e; for t in $(TESTS); do $$t; done

frames: $(OUT)/simulate $(OUT)/test_frame
	$(OUT)/simulate 1 > $(OUT)/original.sim
	$(OUT)/test_frame < $(OUT)/original.sim > $(OUT)/frames.bin

# Fingerprint the portable sources and the actual compiler recipe.
$(OUT)/host/build_id.h: FORCE $(CORE) $(HEADERS) Makefile
	@mkdir -p $(@D)
	@set -e; cmd='$(HOST)'; \
	$$cmd --version > $@.input; echo "$$cmd" >> $@.input; \
	$(SHA256) $(CORE) $(HEADERS) Makefile simulate.c test_imu_fixture.h >> $@.input; \
	python3 -c 'import hashlib,sys; print("#define BUILD_ID 0x" + hashlib.sha256(sys.stdin.buffer.read()).hexdigest()[:16] + "ULL")' < $@.input > $@.tmp; \
	if ! cmp -s $@.tmp $@; then mv $@.tmp $@; else rm $@.tmp; fi

$(TESTS) $(OUT)/simulate $(OUT)/test_frame: $(OUT)/%: %.c $(CORE) $(HEADERS) test_imu_fixture.h $(OUT)/host/build_id.h
	$(HOST) -I$(OUT)/host $(CORE) $< -o $@

sanitize:
	$(MAKE) -B check OUT=build/asan EXTRA="-g -O1 -fsanitize=address,undefined -fno-sanitize-recover=all"
