#!/bin/sh
# One file needs -O0 to keep qemu's cc1 from crashing on it. Guarded: only
# touch flags.make while it still carries -O2, otherwise make recompiles the
# whole target every retry.
F=/out/build/cellframe-sdk/modules/type/blocks/CMakeFiles/dap_chain_cs_blocks.dir/flags.make
if [ -f "$F" ] && grep -q -- '-O2' "$F"; then
  sed -i 's/-O2/-O0/g; s/ -g / /g' "$F"
fi
grep -m1 "C_FLAGS" "$F" 2>/dev/null | cut -c1-200
