#!/bin/sh
H=/out/build/dap-sdk/core/json-c/config.h
sed -i 's|^#define HAVE_XLOCALE_H$|/* #undef HAVE_XLOCALE_H */|; s|^#define HAVE_ARC4RANDOM$|/* #undef HAVE_ARC4RANDOM */|; s|^#define HAVE_DOPRNT$|/* #undef HAVE_DOPRNT */|; s|^#define HAVE_BSD_STDLIB_H$|/* #undef HAVE_BSD_STDLIB_H */|' $H
grep -E "XLOCALE|ARC4|DOPRNT|BSD_STD" $H
