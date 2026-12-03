#!/bin/sh
H=/out/build/dap-sdk/core/json-c/config.h
sed -i 's|^#define HAVE_ARC4RANDOM$|/* #undef HAVE_ARC4RANDOM */|' $H
echo "ARC4=$(grep -c 'define HAVE_ARC4RANDOM' $H)"
