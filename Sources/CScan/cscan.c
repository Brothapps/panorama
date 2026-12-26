#include <sys/mman.h>
// Parallel metadata-only disk scanner built on getattrlistbulk(2).
#include "cscan.h"
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/vnode.h>
#include <unistd.h>

#define NODIR 0xffffffffu
#define MAXT 16

typedef struct { uint32_t parentDir, dirId, mtime; uint32_t thread; uint64_t size, nameOff; } Entry;
typedef struct { char *path; uint32_t dirId; double frac; } Work;
typedef struct {
    Entry *e; size_t n, cap;
    char *names; size_t nl, ncap;
    double frac;
    pthread_t th; struct CScan *s; int idx;
} Worker;

struct CScan {
    char *root; int threads;
    Worker w[MAXT];
    pthread_mutex_t mu; pthread_cond_t cv;
    Work *stack; size_t sn, scap; int busy;
    _Atomic uint32_t dirs, files, errors; _Atomic uint64_t bytes;
    _Atomic int alive; _Atomic bool cancel, rootFailed;
    char cur[1024]; double frac;
    pthread_mutex_t hmu; uint64_t *hset; size_t hn, hcap;   // hard links already counted
};

static bool hard_seen(CScan *s, uint64_t id) {
    pthread_mutex_lock(&s->hmu);
    if (s->hn * 2 >= s->hcap) {
        size_t nc = s->hcap ? s->hcap * 2 : 4096; uint64_t *ns = calloc(nc, 8);
        for (size_t i = 0; i < s->hcap; i++) if (s->hset[i]) {
            size_t j = (s->hset[i] * 0x9E3779B97F4A7C15ull) & (nc - 1);
            while (ns[j]) j = (j + 1) & (nc - 1);
            ns[j] = s->hset[i];
        }
        free(s->hset); s->hset = ns; s->hcap = nc;
    }
    size_t j = (id * 0x9E3779B97F4A7C15ull) & (s->hcap - 1); bool seen = false;
    while (s->hset[j]) { if (s->hset[j] == id) { seen = true; break; } j = (j + 1) & (s->hcap - 1); }
    if (!seen) { s->hset[j] = id; s->hn++; }
    pthread_mutex_unlock(&s->hmu);
    return seen;
}

static void add_entry(Worker *w, uint32_t parent, uint32_t dirId, uint32_t mtime, uint64_t size, const char *name) {
    if (w->n == w->cap) { w->cap = w->cap ? w->cap * 2 : 65536; w->e = realloc(w->e, w->cap * sizeof(Entry)); }
    size_t l = strlen(name) + 1;
    if (w->nl + l > w->ncap) { w->ncap = w->ncap ? w->ncap * 2 : 1 << 20; w->names = realloc(w->names, w->ncap); }
    memcpy(w->names + w->nl, name, l);
    w->e[w->n++] = (Entry){ parent, dirId, mtime, (uint32_t)w->idx, size, w->nl };
    w->nl += l;
}

static bool excluded(const char *p) {
    return !strcmp(p, "/System/Volumes") || !strcmp(p, "/Volumes") || !strcmp(p, "/dev") ||
           !strcmp(p, "/net") || !strcmp(p, "/home");
}

static void scan_dir(Worker *w, Work job, char *buf, size_t bufsz) {
    CScan *s = w->s;
    Work *subs = NULL; size_t ns = 0, cs = 0;
    int fd = open(job.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | (job.dirId ? O_NOFOLLOW : 0));
    if (fd < 0) {
        atomic_fetch_add(&s->errors, 1);
        if (job.dirId == 0) atomic_store(&s->rootFailed, true);
    } else {
        struct attrlist al = { .bitmapcount = ATTR_BIT_MAP_COUNT };
        al.commonattr = ATTR_CMN_RETURNED_ATTRS | ATTR_CMN_NAME | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_FILEID | ATTR_CMN_ERROR;
        al.dirattr = ATTR_DIR_MOUNTSTATUS;
        al.fileattr = ATTR_FILE_LINKCOUNT | ATTR_FILE_ALLOCSIZE;
        size_t pl = strlen(job.path); bool slash = pl && job.path[pl - 1] == '/';
        for (;;) {
            if (atomic_load_explicit(&s->cancel, memory_order_relaxed)) break;
            int n = getattrlistbulk(fd, &al, buf, bufsz, 0);
            if (n < 0) { if (errno == EINTR) continue; atomic_fetch_add(&s->errors, 1); break; }
            if (n == 0) break;
            char *p = buf; uint32_t nf = 0; uint64_t nb = 0;
            for (int i = 0; i < n; i++) {
                char *q = p; uint32_t len = *(uint32_t *)q; q += 4;
                attribute_set_t ret; memcpy(&ret, q, sizeof ret); q += sizeof ret;
                p += len;
                if (ret.commonattr & ATTR_CMN_ERROR) { uint32_t er; memcpy(&er, q, 4); q += 4; if (er) { atomic_fetch_add(&s->errors, 1); continue; } }
                const char *name = "?";
                if (ret.commonattr & ATTR_CMN_NAME) { attrreference_t r; memcpy(&r, q, sizeof r); name = q + r.attr_dataoffset; q += sizeof r; }
                fsobj_type_t type = VNON;
                if (ret.commonattr & ATTR_CMN_OBJTYPE) { memcpy(&type, q, 4); q += 4; }
                struct timespec mt = {0};
                if (ret.commonattr & ATTR_CMN_MODTIME) { memcpy(&mt, q, sizeof mt); q += sizeof mt; }
                uint64_t fid = 0;
                if (ret.commonattr & ATTR_CMN_FILEID) { memcpy(&fid, q, 8); q += 8; }
                uint32_t mtime = mt.tv_sec < 0 ? 0 : (uint32_t)mt.tv_sec;
                if (type == VDIR) {
                    uint32_t ms = 0;
                    if (ret.dirattr & ATTR_DIR_MOUNTSTATUS) memcpy(&ms, q, 4);
                    if (ms & (DIR_MNTSTATUS_MNTPOINT | DIR_MNTSTATUS_TRIGGER)) continue;
                    size_t nl = strlen(name); char *cp = malloc(pl + nl + 2);
                    memcpy(cp, job.path, pl); size_t o = pl; if (!slash) cp[o++] = '/';
                    memcpy(cp + o, name, nl + 1);
                    if (excluded(cp)) { free(cp); continue; }
                    uint32_t id = atomic_fetch_add(&s->dirs, 1);
                    add_entry(w, job.dirId, id, mtime, 0, name);
                    if (ns == cs) { cs = cs ? cs * 2 : 16; subs = realloc(subs, cs * sizeof(Work)); }
                    subs[ns++] = (Work){ cp, id, 0 };
                } else if (type == VREG) {
                    uint32_t links = 1; off_t alloc = 0;
                    if (ret.fileattr & ATTR_FILE_LINKCOUNT) { memcpy(&links, q, 4); q += 4; }
                    if (ret.fileattr & ATTR_FILE_ALLOCSIZE) { memcpy(&alloc, q, 8); q += 8; }
                    if (links > 1 && fid && hard_seen(s, fid)) alloc = 0;
                    add_entry(w, job.dirId, NODIR, mtime, (uint64_t)alloc, name);
                    nf++; nb += (uint64_t)alloc;
                }
            }
            atomic_fetch_add(&s->files, nf); atomic_fetch_add(&s->bytes, nb);
        }
        close(fd);
    }
    // Progress: a folder shares its slice equally between itself and its subfolders.
    double share = job.frac / (double)(ns + 1);
    pthread_mutex_lock(&s->mu);
    s->frac += share; strlcpy(s->cur, job.path, sizeof s->cur);
    if (s->sn + ns > s->scap) { while (s->sn + ns > s->scap) s->scap = s->scap ? s->scap * 2 : 1024; s->stack = realloc(s->stack, s->scap * sizeof(Work)); }
    for (size_t i = 0; i < ns; i++) { subs[i].frac = share; s->stack[s->sn++] = subs[i]; }
    if (ns > 1) pthread_cond_broadcast(&s->cv); else if (ns) pthread_cond_signal(&s->cv);
    pthread_mutex_unlock(&s->mu);
    free(subs); free(job.path);
}

static void *worker(void *arg) {
    Worker *w = arg; CScan *s = w->s;
    // Never download iCloud placeholders just to measure them.
    setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF);
    size_t bufsz = 256 * 1024; char *buf = malloc(bufsz);
    pthread_mutex_lock(&s->mu);
    for (;;) {
        while (!s->sn && s->busy && !s->cancel) pthread_cond_wait(&s->cv, &s->mu);
        if (s->cancel || (!s->sn && !s->busy)) break;
        Work j = s->stack[--s->sn]; s->busy++;
        pthread_mutex_unlock(&s->mu);
        scan_dir(w, j, buf, bufsz);
        pthread_mutex_lock(&s->mu);
        s->busy--;
        if (!s->busy && !s->sn) pthread_cond_broadcast(&s->cv);
    }
    pthread_cond_broadcast(&s->cv);
    pthread_mutex_unlock(&s->mu);
    free(buf); atomic_fetch_sub(&s->alive, 1);
    return NULL;
}

CScan *cscan_start(const char *root, int threads) {
    CScan *s = calloc(1, sizeof *s);
    s->root = strdup(root); s->threads = threads < 1 ? 1 : threads > MAXT ? MAXT : threads;
    pthread_mutex_init(&s->mu, NULL); pthread_cond_init(&s->cv, NULL); pthread_mutex_init(&s->hmu, NULL);
    s->scap = 1024; s->stack = malloc(s->scap * sizeof(Work));
    s->stack[s->sn++] = (Work){ strdup(root), 0, 1.0 };
    s->dirs = 1; s->alive = s->threads;
    pthread_attr_t at; pthread_attr_init(&at); pthread_attr_set_qos_class_np(&at, QOS_CLASS_USER_INITIATED, 0);
    for (int i = 0; i < s->threads; i++) { s->w[i].s = s; s->w[i].idx = i; pthread_create(&s->w[i].th, &at, worker, &s->w[i]); }
    return s;
}
bool cscan_done(CScan *s) { return s->alive == 0; }
void cscan_cancel(CScan *s) { pthread_mutex_lock(&s->mu); s->cancel = true; pthread_cond_broadcast(&s->cv); pthread_mutex_unlock(&s->mu); }
void cscan_progress(CScan *s, uint32_t *d, uint32_t *f, uint64_t *b, double *fr, char *path, int cap) {
    *d = s->dirs; *f = s->files; *b = s->bytes;
    pthread_mutex_lock(&s->mu); *fr = s->frac; strlcpy(path, s->cur, cap); pthread_mutex_unlock(&s->mu);
}

typedef struct { const char *ext; uint8_t cat; } Ext;
static const Ext EXTS[] = {   // sorted
{"7z",6},{"a",7},{"aac",3},{"ai",1},{"aif",3},{"aiff",3},{"apk",6},{"arw",1},{"avi",2},{"avif",1},{"bin",8},{"bmp",1},{"br",6},{"bz2",6},{"c",5},{"car",8},{"cc",5},{"class",7},{"cpp",5},{"cr2",1},{"cr3",1},{"cs",5},{"css",5},{"csv",8},{"dart",5},{"dat",8},{"db",8},{"dmg",6},{"dng",1},{"doc",4},{"docx",4},{"dylib",7},{"epub",4},{"exe",7},{"fig",1},{"flac",3},{"gguf",8},{"gif",1},{"go",5},{"gz",6},{"h",5},{"heic",1},{"heif",1},{"hpp",5},{"html",5},{"icns",1},{"ico",1},{"idx",8},{"img",6},{"ipa",6},{"ipsw",6},{"iso",6},{"jar",6},{"java",5},{"jpeg",1},{"jpg",1},{"js",5},{"json",8},{"jsx",5},{"key",4},{"kt",5},{"ktx",1},{"lua",5},{"m",5},{"m4a",3},{"m4v",2},{"map",5},{"md",4},{"metal",5},{"metallib",7},{"mid",3},{"mjs",5},{"mkv",2},{"mm",5},{"mov",2},{"mp3",3},{"mp4",2},{"mpg",2},{"nef",1},{"node",7},{"numbers",4},{"o",7},{"ogg",3},{"opus",3},{"otf",4},{"pack",6},{"pages",4},{"pcm",7},{"pdf",4},{"php",5},{"pkg",6},{"plist",8},{"png",1},{"ppt",4},{"pptx",4},{"psd",1},{"py",5},{"pyc",7},{"rar",6},{"raw",6},{"rb",5},{"rs",5},{"rtf",4},{"safetensors",8},{"scss",5},{"sh",5},{"so",7},{"sparsebundle",6},{"sql",8},{"sqlite",8},{"sqlite3",8},{"svg",1},{"swift",5},{"swiftmodule",7},{"tar",6},{"tbd",7},{"tgz",6},{"tif",1},{"tiff",1},{"ts",5},{"tsx",5},{"ttc",4},{"ttf",4},{"txt",4},{"vue",5},{"wasm",7},{"wav",3},{"webm",2},{"webp",1},{"woff",4},{"woff2",4},{"xip",6},{"xls",4},{"xlsx",4},{"xml",8},{"xz",6},{"yaml",8},{"yml",8},{"zip",6},{"zst",6}};
int cscan_category(const char *name) {
    const char *d = strrchr(name, '.');
    if (!d || d == name) return CAT_OTHER;
    char e[16]; size_t l = strlen(++d); if (!l || l > 15) return CAT_OTHER;
    for (size_t i = 0; i <= l; i++) e[i] = (d[i] >= 'A' && d[i] <= 'Z') ? d[i] + 32 : d[i];
    int lo = 0, hi = (int)(sizeof EXTS / sizeof *EXTS) - 1;
    while (lo <= hi) { int m = (lo + hi) / 2, c = strcmp(e, EXTS[m].ext); if (!c) return EXTS[m].cat; if (c < 0) hi = m - 1; else lo = m + 1; }
    return CAT_OTHER;
}

// Whole pages straight from the system: malloc keeps large freed blocks counted against the app.
// The first page of each block holds its length.
#define PAGE 16384ull
static void *pages(uint64_t n) {
    uint64_t len = PAGE + ((n + PAGE - 1) & ~(PAGE - 1));
    uint64_t *p = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (p == MAP_FAILED) { fprintf(stderr, "Panorama: out of memory\n"); abort(); }
    p[0] = len; return (char *)p + PAGE;
}
static void unpages(void *q) { if (q) { uint64_t *p = (uint64_t *)((char *)q - PAGE); munmap(p, p[0]); } }
static CTree *tree_alloc(uint32_t n, uint64_t nl) {
    CTree *t = calloc(1, sizeof *t); t->count = n; t->namesLen = nl;
    t->parent = pages(4ull * n); t->sub = pages(4ull * n); t->mtime = pages(4ull * n);
    t->size = pages(8ull * n); t->nameOff = pages(8ull * n); t->kind = pages(n); t->names = pages(nl ? nl : 1);
    return t;
}
void ctree_free(CTree *t) {
    if (!t) return;
    unpages(t->parent); unpages(t->sub); unpages(t->mtime); unpages(t->size); unpages(t->nameOff); unpages(t->kind); unpages(t->names); free(t);
}

typedef struct { uint64_t size; uint32_t entry, pad; } Kid;
static int kidcmp(const void *a, const void *b) {
    const Kid *x = a, *y = b;
    if (x->size != y->size) return x->size < y->size ? 1 : -1;
    return x->entry < y->entry ? -1 : x->entry > y->entry;
}

CTree *cscan_finish(CScan *s) {
    for (int i = 0; i < s->threads; i++) pthread_join(s->w[i].th, NULL);
    CTree *t = NULL;
    size_t n = 1, nl = strlen(s->root) + 1, base[MAXT], nbase[MAXT];
    for (int i = 0; i < s->threads; i++) { base[i] = n; nbase[i] = nl; n += s->w[i].n; nl += s->w[i].nl; }
    if (!s->cancel && !s->rootFailed && n < 0xfffffff0u) {
        uint32_t D = s->dirs;
        uint64_t *dsize = calloc(D, 8); uint32_t *dsub = calloc(D, 4), *dpar = calloc(D, 4), *start = calloc((size_t)D + 1, 4);
        #define EACH(...) for (int ti = 0; ti < s->threads; ti++) for (size_t k = 0; k < s->w[ti].n; k++) { Entry *e = &s->w[ti].e[k]; uint32_t gi = (uint32_t)(base[ti] + k); (void)gi; __VA_ARGS__ }
        EACH( start[e->parentDir + 1]++; dsub[e->parentDir]++; dsize[e->parentDir] += e->size; if (e->dirId != NODIR) dpar[e->dirId] = e->parentDir; )
        for (uint32_t d = D; d-- > 1;) { dsize[dpar[d]] += dsize[d]; dsub[dpar[d]] += dsub[d]; }  // a parent id is always lower than its children's
        for (uint32_t d = 0; d < D; d++) start[d + 1] += start[d];
        Kid *kids = malloc((n ? n : 1) * sizeof(Kid)); uint32_t *fill = malloc(4ull * D); memcpy(fill, start, 4ull * D);
        Entry **ep = malloc(n * sizeof(Entry *));
        EACH( ep[gi] = e; kids[fill[e->parentDir]++] = (Kid){ e->dirId == NODIR ? e->size : dsize[e->dirId], gi, 0 }; )
        dispatch_apply(D / 4096 + 1, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t b) {
            for (size_t d = b * 4096; d < (b + 1) * 4096 && d < D; d++)
                if (start[d + 1] - start[d] > 1) qsort(kids + start[d], start[d + 1] - start[d], sizeof(Kid), kidcmp);
        });
        t = tree_alloc((uint32_t)n, nl); t->dirs = D; t->files = s->files; t->errors = s->errors;
        strcpy(t->names, s->root);
        for (int i = 0; i < s->threads; i++) if (s->w[i].nl) memcpy(t->names + nbase[i], s->w[i].names, s->w[i].nl);
        uint32_t *didx = calloc(D, 4);
        t->parent[0] = 0; t->sub[0] = dsub[0] + 1; t->mtime[0] = 0; t->size[0] = dsize[0]; t->nameOff[0] = 0; t->kind[0] = KIND_DIR;
        for (uint32_t d = 0; d < D; d++) {
            uint32_t pi = didx[d], at = pi + 1, newest = 0;
            for (uint32_t k = start[d]; k < start[d + 1]; k++) {
                Entry *e = ep[kids[k].entry]; bool dir = e->dirId != NODIR;
                t->parent[at] = pi; t->mtime[at] = e->mtime; t->size[at] = kids[k].size;
                t->nameOff[at] = nbase[e->thread] + e->nameOff;
                t->kind[at] = dir ? KIND_DIR : (uint8_t)cscan_category(t->names + t->nameOff[at]);
                t->sub[at] = dir ? dsub[e->dirId] + 1 : 1;
                if (dir) didx[e->dirId] = at;
                if (e->mtime > newest) newest = e->mtime;
                at += t->sub[at];
            }
            if (!d) t->mtime[0] = newest;
        }
        free(didx); free(ep); free(kids); free(fill); free(dsize); free(dsub); free(dpar); free(start);
    }
    for (int i = 0; i < s->threads; i++) { free(s->w[i].e); free(s->w[i].names); }
    for (size_t i = 0; i < s->sn; i++) free(s->stack[i].path);
    free(s->stack); free(s->hset); free(s->root); free(s);
    return t;
}

#define MAGIC 0x314f4e4150ull
static bool io(FILE *f, void *p, size_t sz, bool wr) { return !sz || (wr ? fwrite(p, 1, sz, f) : fread(p, 1, sz, f)) == sz; }
static bool body(FILE *f, CTree *t, bool wr) {
    size_t n = t->count;
    return io(f, t->parent, 4*n, wr) && io(f, t->sub, 4*n, wr) && io(f, t->mtime, 4*n, wr) && io(f, t->size, 8*n, wr) &&
           io(f, t->nameOff, 8*n, wr) && io(f, t->kind, n, wr) && io(f, t->names, t->namesLen, wr);
}
bool ctree_save(const CTree *t, const char *path) {
    FILE *f = fopen(path, "wb"); if (!f) return false;
    uint64_t h[6] = { MAGIC, t->count, t->namesLen, t->dirs, t->files, t->errors };
    bool ok = io(f, h, sizeof h, true) && body(f, (CTree *)t, true);
    return (fclose(f) == 0) && ok;
}
CTree *ctree_load(const char *path) {
    FILE *f = fopen(path, "rb"); if (!f) return NULL;
    uint64_t h[6]; CTree *t = NULL;
    if (io(f, h, sizeof h, false) && h[0] == MAGIC && h[1] && h[1] < 0xfffffff0u) {
        t = tree_alloc((uint32_t)h[1], h[2]); t->dirs = (uint32_t)h[3]; t->files = (uint32_t)h[4]; t->errors = (uint32_t)h[5];
        if (!body(f, t, false)) { ctree_free(t); t = NULL; }
    }
    fclose(f); return t;
}
