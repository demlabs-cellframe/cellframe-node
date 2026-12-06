#!/bin/sh
# A qemu crash on one file is tolerable, a -Werror cascade from the toolchain
# probes is not. Strip it only from flags.make files that still carry it:
# rewriting every flags.make would recompile everything on each retry.
find /out/build -name flags.make -exec grep -lZ -- '-Werror' {} + 2>/dev/null \
  | xargs -0 -r sed -i 's/ -Werror//g'
echo "flags stripped: $(grep -rl -- '-Werror' /out/build --include=flags.make | wc -l) left"
