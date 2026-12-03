#!/bin/sh
find /out/build -name flags.make -exec grep -l -- '-Werror' {} + 2>/dev/null | head -3
grep -m2 -o -- "-Werror[^ ]*" $(find /out/build -name flags.make -exec grep -l -- '-Werror' {} + 2>/dev/null | head -1) 2>/dev/null
