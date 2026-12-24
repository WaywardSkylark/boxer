#!/bin/sh
set -eu
q=$1/code/qcommon
mkdir -p build
# Use the unmodified block-copy implementation without the filesystem loader.
sed -n '/^void VM_BlockCopy(/,/^}/p' "$q/vm.c" >build/vm-copy.inc
cc -O2 -c tools/reference-vm/host.c -o build/vm-host.o
cc -O2 -fwrapv -fno-strict-aliasing -ftrivial-auto-var-init=zero -ffunction-sections \
    -Wl,--gc-sections -I"$q" -Ibuild tools/reference-vm/reference.c build/vm-host.o \
    "$q/vm_interpreted.c" "$q/../asm/ftola.c" -o build/reference-vm
