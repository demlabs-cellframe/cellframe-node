#!/bin/sh
cmake -UHAVE_XLOCALE_H -UHAVE_ARC4RANDOM -UHAVE_DOPRNT -UHAVE_BSD_STDLIB_H /out/build >/dev/null 2>&1
cmake "-DHAVE_XLOCALE_H=0" "-DHAVE_ARC4RANDOM=0" "-DHAVE_DOPRNT=0" "-DHAVE_BSD_STDLIB_H=0" /out/build >/dev/null 2>&1
BAD=$(grep -cE 'define HAVE_XLOCALE_H|define HAVE_ARC4RANDOM|define HAVE_DOPRNT|define HAVE_BSD_STDLIB_H' /out/build/dap-sdk/core/json-c/config.h)
GOOD=$(grep -c 'define HAVE_STDARG_H' /out/build/dap-sdk/core/json-c/config.h)
echo "BAD=$BAD GOOD=$GOOD"
