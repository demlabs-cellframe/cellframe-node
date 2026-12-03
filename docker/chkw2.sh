#!/bin/sh
N=$(find /out/build -name flags.make -exec grep -l -- ' -Werror ' {} + 2>/dev/null | wc -l)
M=$(find /out/build -name flags.make -exec grep -l -- '-Werror=' {} + 2>/dev/null | wc -l)
echo "Werror_space=$N Werror_eq=$M"
grep -c -- '-O0' /out/build/cellframe-sdk/modules/type/blocks/CMakeFiles/dap_chain_cs_blocks.dir/flags.make
