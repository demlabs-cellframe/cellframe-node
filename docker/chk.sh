#!/bin/sh
echo "--- cache:"
grep -E "HAVE_XLOCALE_H|HAVE_ARC4RANDOM|HAVE_DOPRNT|HAVE_BSD_STDLIB_H|HAVE_STDARG_H" /out/build/CMakeCache.txt | head -8
echo "--- config.h:"
grep -E "HAVE_XLOCALE_H|HAVE_ARC4RANDOM|HAVE_DOPRNT|HAVE_BSD_STDLIB_H|HAVE_STDARG_H" /out/build/dap-sdk/core/json-c/config.h
echo "--- config.h.in line:"
sed -n '30,40p' /src/dap-sdk/3rdparty/json-c/cmake/config.h.in
