#!/bin/sh
echo "O0-in-blocks: $(grep -c -- '-O0' /out/build/cellframe-sdk/modules/type/blocks/CMakeFiles/dap_chain_cs_blocks.dir/flags.make 2>/dev/null)"
echo "Werror-left: $(find /out/build -name flags.make -exec grep -l -- '-Werror' {} + 2>/dev/null | wc -l)"
echo "blocks-obj: $(ls -la /out/build/cellframe-sdk/modules/type/blocks/CMakeFiles/dap_chain_cs_blocks.dir/*.o 2>/dev/null | wc -l)"
