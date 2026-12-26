#pragma once
#include <stdint.h>
#include <stdbool.h>
/// What a folder holds: `bytes` is what deleting it would really give back (data shared with clones elsewhere is left out, hard-linked files count only their share), `apparent` is what Finder would say, number of files, and whether a finished installer (.apk, .ipa…) is inside. Never follows links or enters other volumes.
typedef struct { uint64_t bytes, apparent; uint32_t files; bool product; } CWSize;
CWSize cw_measure(const char *path);
/// Bytes of one file that no clone shares, or -1 if the disk cannot tell.
int64_t cw_private(const char *path);
