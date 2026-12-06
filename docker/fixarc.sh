#!/bin/sh
# glibc 2.31 has no arc4random (added in 2.36). Guarded: an unchanged
# config.h must keep its mtime or every json-c object rebuilds.
H=/out/build/dap-sdk/core/json-c/config.h
grep -q '^#define HAVE_ARC4RANDOM$' $H && sed -i 's|^#define HAVE_ARC4RANDOM$|/* #undef HAVE_ARC4RANDOM */|' $H
echo "ARC4=$(grep -c 'define HAVE_ARC4RANDOM' $H)"
