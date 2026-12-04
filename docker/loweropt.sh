#!/bin/sh
F=/out/build/cellframe-sdk/modules/type/blocks/CMakeFiles/dap_chain_cs_blocks.dir/flags.make
sed -i 's/-O2/-O0/g; s/ -g / /g' $F
grep -m1 "C_FLAGS" $F | cut -c1-200
