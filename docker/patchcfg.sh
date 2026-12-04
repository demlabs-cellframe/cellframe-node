#!/bin/sh
# Undo the define seeds that are wrong for bullseye's glibc 2.31: no
# xlocale.h, no arc4random (glibc 2.36+), no _doprnt, no bsd/stdlib.h.
# Guarded: rewriting an unchanged config.h would rebuild all of json-c.
H=/out/build/dap-sdk/core/json-c/config.h
grep -q '^#define HAVE_XLOCALE_H$' $H && sed -i 's|^#define HAVE_XLOCALE_H$|/* #undef HAVE_XLOCALE_H */|' $H
grep -q '^#define HAVE_ARC4RANDOM$' $H && sed -i 's|^#define HAVE_ARC4RANDOM$|/* #undef HAVE_ARC4RANDOM */|' $H
grep -q '^#define HAVE_DOPRNT$' $H && sed -i 's|^#define HAVE_DOPRNT$|/* #undef HAVE_DOPRNT */|' $H
grep -q '^#define HAVE_BSD_STDLIB_H$' $H && sed -i 's|^#define HAVE_BSD_STDLIB_H$|/* #undef HAVE_BSD_STDLIB_H */|' $H
grep -E "XLOCALE|ARC4|DOPRNT|BSD_STD" $H
