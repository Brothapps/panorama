#pragma once
#include "cwalk.h"
#include <stdint.h>
#include <stdbool.h>

// Categories (low 5 bits of kind). Bit 7 = directory.
enum { CAT_OTHER, CAT_IMAGE, CAT_VIDEO, CAT_AUDIO, CAT_DOC, CAT_CODE, CAT_ARCHIVE, CAT_APP, CAT_DATA, CAT_COUNT };
#define KIND_DIR 0x80

// Nodes are in DFS pre-order, siblings sorted by size (largest first):
// the subtree of i is [i, i+sub[i]), its first child is i+1 and the next sibling is i+sub[i].
typedef struct {
    uint32_t count, dirs, files, errors;
    uint32_t *parent, *sub, *mtime;
    uint64_t *size;      // allocated bytes, aggregated for directories
    uint64_t *nameOff;
    uint8_t  *kind;
    char     *names;     // NUL-terminated UTF-8
    uint64_t  namesLen;
} CTree;

typedef struct CScan CScan;
CScan *cscan_start(const char *root, int threads);
bool   cscan_done(CScan *s);
void   cscan_progress(CScan *s, uint32_t *dirs, uint32_t *files, uint64_t *bytes, double *fraction, char *path, int cap);
void   cscan_cancel(CScan *s);
CTree *cscan_finish(CScan *s);     // joins threads, builds the tree, frees s. NULL if cancelled or unreadable
void   ctree_free(CTree *t);
bool   ctree_save(const CTree *t, const char *path);
CTree *ctree_load(const char *path);
int    cscan_category(const char *name);
