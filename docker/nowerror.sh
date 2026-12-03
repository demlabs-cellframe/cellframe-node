#!/bin/sh
find /out/build -name flags.make -exec sed -i 's/ -Werror//g' {} +
echo "flags stripped: $(grep -rl -- '-Werror' /out/build --include=flags.make | wc -l) left"
