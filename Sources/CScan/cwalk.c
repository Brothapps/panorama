#include "cwalk.h"
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/mount.h>
#include <sys/resource.h>
#include <sys/vnode.h>
#include <unistd.h>

static bool product(const char *n) {
    const char *e = strrchr(n, '.'); if (!e) return false;
    static const char *k[] = { ".apk", ".aab", ".ipa", ".dmg", ".pkg", ".xcarchive" };
    for (int i = 0; i < 6; i++) if (!strcasecmp(e, k[i])) return true;
    return false;
}
// Asking how much of a file is not shared with a clone is slow. Big files are all asked; of the small ones, one in eight stands for the rest.
#define BIG (256 * 1024)
typedef struct { uint64_t small, asked, owned, n; } Mix;
static uint64_t own(int dir, const char *name, int64_t alloc) {
    struct attrlist al = { .bitmapcount = ATTR_BIT_MAP_COUNT, .forkattr = ATTR_CMNEXT_PRIVATESIZE }; struct __attribute__((packed)) { uint32_t len; int64_t size; } r = {0};
    if (getattrlistat(dir, name, &al, &r, sizeof r, FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW) || r.size < 0 || r.size > alloc) return (uint64_t)alloc;
    return (uint64_t)r.size;
}
static void walk(int fd, CWSize *o, Mix *m, int depth) {
    if (depth > 200) { close(fd); return; }
    struct attrlist al = { .bitmapcount = ATTR_BIT_MAP_COUNT, .commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_OBJTYPE | ATTR_CMN_ERROR, .dirattr = ATTR_DIR_MOUNTSTATUS, .fileattr = ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE };
    size_t sz = 64 * 1024; char *buf = malloc(sz); char **subs = NULL; size_t ns = 0, cap = 0;
    for (;;) {
        int n = getattrlistbulk(fd, &al, buf, sz, 0); if (n < 0 && errno == EINTR) continue; if (n <= 0) break;
        char *p = buf;
        for (int i = 0; i < n; i++) {
            char *q = p; uint32_t len; memcpy(&len, q, 4); q += 4; p += len; attribute_set_t r; memcpy(&r, q, sizeof r); q += sizeof r;
            if (r.commonattr & ATTR_CMN_ERROR) { uint32_t e; memcpy(&e, q, 4); q += 4; if (e) continue; }
            const char *name = ""; if (r.commonattr & ATTR_CMN_NAME) { attrreference_t a; memcpy(&a, q, sizeof a); name = q + a.attr_dataoffset; q += sizeof a; }
            fsobj_type_t t = VNON; if (r.commonattr & ATTR_CMN_OBJTYPE) { memcpy(&t, q, 4); q += 4; }
            if ((t == VREG || t == VDIR) && product(name)) o->product = true;
            if (t == VDIR) {
                uint32_t ms = 0; if (r.dirattr & ATTR_DIR_MOUNTSTATUS) memcpy(&ms, q, 4); if (ms & (DIR_MNTSTATUS_MNTPOINT | DIR_MNTSTATUS_TRIGGER)) continue;
                if (ns == cap) { cap = cap ? cap * 2 : 16; subs = realloc(subs, cap * sizeof *subs); } subs[ns++] = strdup(name);
            } else if (t == VREG) {
                uint32_t links = 1; int64_t a = 0; if (r.fileattr & ATTR_FILE_LINKCOUNT) { memcpy(&links, q, 4); q += 4; } if (r.fileattr & ATTR_FILE_ALLOCSIZE) { memcpy(&a, q, 8); q += 8; }
                uint64_t share = (uint64_t)a / (links ? links : 1); o->apparent += (uint64_t)a; o->files++;
                if (a >= BIG) o->bytes += own(fd, name, a) / (links ? links : 1);
                else if (a > 0) { m->small += share; if (m->n++ < 400 || m->n % 8 == 0) { m->asked += (uint64_t)a; m->owned += own(fd, name, a); } }
            }
        }
    }
    free(buf);
    for (size_t i = 0; i < ns; i++) { int f = openat(fd, subs[i], O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC); if (f >= 0) walk(f, o, m, depth + 1); free(subs[i]); }
    free(subs); close(fd);
}
CWSize cw_measure(const char *path) {
    CWSize o = {0}; setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF);
    int fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC); Mix m = {0}; if (fd >= 0) walk(fd, &o, &m, 0);
    if (m.asked) o.bytes += (uint64_t)((double)m.small * ((double)m.owned / (double)m.asked));
    return o;
}
int64_t cw_private(const char *path) {
    struct attrlist al = { .bitmapcount = ATTR_BIT_MAP_COUNT, .forkattr = ATTR_CMNEXT_PRIVATESIZE }; struct __attribute__((packed)) { uint32_t len; int64_t size; } r = {0};
    return getattrlist(path, &al, &r, sizeof r, FSOPT_ATTR_CMN_EXTENDED | FSOPT_NOFOLLOW) ? -1 : r.size;
}
