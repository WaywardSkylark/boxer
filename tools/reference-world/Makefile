# REF points to the pinned ioquake3 source tree.
Q := $(REF)/code/qcommon
OUT := build/reference-world
UNITS := world host cm_load cm_patch cm_polylib cm_test cm_trace q_math \
         q_shared md4 ioapi unzip sys_unix
OBJECTS := $(addprefix build/,$(addsuffix .o,$(UNITS)))
vpath %.c $(Q) $(Q)/../sys

$(OUT): $(OBJECTS)
	$(CC) -Wl,--gc-sections $^ -lm -lz -o $@

build/%.o: %.c Makefile
	mkdir -p $(@D)
	$(CC) -std=gnu11 -O2 -ffp-contract=off -ffunction-sections -fdata-sections \
	    -DNDEBUG -DDEDICATED -DNO_GZIP -I$(Q) -MMD -c $< -o $@

-include $(OBJECTS:.o=.d)

.PHONY: check
check: $(OUT)
	bash check.sh $(OUT)
