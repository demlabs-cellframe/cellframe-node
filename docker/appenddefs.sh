#!/bin/sh
# json-c define seeding for the qemu build. Every step is a no-op when the
# file already carries the right value: sed -i refreshes mtime even without a
# substitution, and a touched config.h rebuilds every json-c object on the
# next make run (which is what made the naive retry loop crawl).
H=/out/build/dap-sdk/core/json-c/config.h
for V in HAVE_DECL__FINITE HAVE_DECL_INFINITY HAVE_DECL_ISINF HAVE_DECL__ISNAN HAVE_DECL_ISNAN HAVE_DECL_NAN HAVE_DLFCN_H HAVE_ENDIAN_H HAVE_FCNTL_H HAVE_GETRANDOM HAVE_GETRUSAGE HAVE_INTTYPES_H HAVE_LIMITS_H HAVE_LOCALE_H HAVE_MEMORY_H HAVE_OPEN HAVE_REALLOC HAVE_SETLOCALE HAVE_SNPRINTF HAVE_STDARG_H HAVE_STDINT_H HAVE_STDLIB_H HAVE_STRCASECMP HAVE_STRDUP HAVE_STRERROR HAVE_STRING_H HAVE_STRINGS_H HAVE_STRNCASECMP HAVE_STRTOLL HAVE_STRTOULL HAVE_SYS_CDEFS_H HAVE_SYSLOG_H HAVE_SYS_PARAM_H HAVE_SYS_RANDOM_H HAVE_SYS_RESOURCE_H HAVE_SYS_STAT_H HAVE_SYS_TYPES_H HAVE_UNISTD_H HAVE_USELOCALE HAVE_VASPRINTF HAVE_VPRINTF HAVE_VSNPRINTF HAVE_VSYSLOG STDC_HEADERS; do
  grep -q "^#define $V" $H || echo "#define $V" >> $H
done
echo "FCNTL=$(grep -c 'define HAVE_FCNTL_H' $H) XLOC=$(grep -c 'define HAVE_XLOCALE_H' $H) DOPRNT=$(grep -c 'define HAVE_DOPRNT' $H) BSD=$(grep -c 'define HAVE_BSD_STDLIB_H' $H)"
# json-c's check_type_size(ssize_t) probe crashes under qemu, leaving the
# symbol undefined and json_object.c failing on "#error Unable to determine
# size of ssize_t". Both build targets are LP64, so the size is known.
grep -q '^#define SIZEOF_SSIZE_T' $H || sed -i 's|/\* #undef SIZEOF_SSIZE_T \*/|#define SIZEOF_SSIZE_T 8|' $H
echo "SSIZE_T=$(grep -c 'define SIZEOF_SSIZE_T' $H)"
