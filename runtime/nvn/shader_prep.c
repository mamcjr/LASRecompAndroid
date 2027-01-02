// Shader variant records, the recorder, first-visit counts and the preparation run (see shader_prep.h). From LASRecomp
// beta_5's runtime/nvn/shader_prep.c; the game files' index reads the RomFS image the phone keeps (extracted/romfs.bin)
// instead of an extracted romfs folder. Android only (the desktop builds have none of it).
#ifdef __ANDROID__
#include <fcntl.h>
#include <inttypes.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include "nvn.h"
#include "shader_prep.h"
#include "../romfs_build.h"

uint64_t shader_code_hash(const uint8_t *code, size_t n) {  // FNV-1a, 64-bit
    uint64_t h = 0xcbf29ce484222325ull;
    for (size_t i = 0; i < n; i++) { h ^= code[i]; h *= 0x100000001B3ull; }
    return h;
}

uint64_t shader_stage_hash(const struct NvnShaderStage *s) {
    if (!s->code_addr || !s->const_offset) return 0;
    return shader_code_hash((const uint8_t *)(uintptr_t)s->code_addr, (size_t)s->const_offset + s->const_size);
}

uint8_t shader_topo_class(uint32_t mode) { return mode == 0 ? 0 : mode == 1 || mode == 3 ? 1 : 2; }

// ------------------------------------------------------------------ text form
// G vs=<hash> fs=<hash> f=<flags> a=<attrib,...> s=<stride/divisor,...> c=<format[:view],...> d=<depth> n=<samples>
//   m=<channel mask> b=<blend enables> B=<blend state of each target, 16 hex digits,...> k=<a2c> t=<topology> p=<fill>
// C cs=<hash> l=<x,y,z>
void shader_rec_format(const ShaderRec *r, char *out, size_t n) {
    size_t o = 0;
#define PUT(...) do { if (o < n) o += (size_t)snprintf(out + o, n - o, __VA_ARGS__); } while (0)
    if (r->kind == 'C') {
        PUT("C cs=%016" PRIx64 " l=%u,%u,%u", r->vs, r->local[0], r->local[1], r->local[2]);
        return;
    }
    PUT("G vs=%016" PRIx64 " fs=%016" PRIx64 " f=%x a=", r->vs, r->fs, r->flags);
    for (int i = 0; i < r->nattrib; i++) PUT("%s%x", i ? "," : "", r->attrib[i]);
    PUT(" s=");
    for (int i = 0; i < r->nstream; i++) PUT("%s%x/%x", i ? "," : "", r->stream[i][0], r->stream[i][1]);
    PUT(" c=");
    for (int i = 0; i < r->ncolor; i++) {
        PUT("%s%x", i ? "," : "", r->color[i]);
        if (r->cview[i]) PUT(":%x", r->cview[i]);
    }
    PUT(" d=%x n=%u m=%x b=%x B=", r->depth, r->samples, r->channel_mask, r->blend_on);
    bool first = true;
    for (int i = 0; i < 8; i++) {
        if (!((r->blend_on >> i) & 1)) continue;
        PUT("%s", first ? "" : ",");
        first = false;
        for (int k = 0; k < 8; k++) PUT("%02x", r->blend[i][k]);
    }
    PUT(" k=%u t=%u p=%u", r->a2c, r->topo, r->poly_fill);
#undef PUT
}

static const char *field(const char *line, const char *name) {  // value after " name=" (or at the start)
    size_t l = strlen(name);
    for (const char *p = line; (p = strstr(p, name)); p++)
        if ((p == line || p[-1] == ' ') && p[l] == '=') return p + l + 1;
    return NULL;
}

static int hex_list(const char *p, uint32_t *out, int max) {  // "a,b,c" (hex) up to a space / the end
    int n = 0;
    while (p && *p && *p != ' ' && *p != '\n' && *p != '\r' && n < max) {
        char *e;
        out[n++] = (uint32_t)strtoul(p, &e, 16);
        if (e == p) return -1;
        p = *e == ',' ? e + 1 : e;
    }
    return n;
}

bool shader_rec_parse(const char *line, ShaderRec *r) {
    memset(r, 0, sizeof *r);
    while (*line == ' ' || *line == '\t') line++;
    if (line[0] != 'G' && line[0] != 'C') return false;
    r->kind = line[0];
    const char *v;
    if (r->kind == 'C') {
        if (!(v = field(line, "cs"))) return false;
        r->vs = strtoull(v, NULL, 16);
        if (!(v = field(line, "l"))) return false;
        for (int i = 0; i < 3; i++) {  // (decimal)
            char *e;
            r->local[i] = (uint32_t)strtoul(v, &e, 10);
            if (e == v) return false;
            v = *e == ',' ? e + 1 : e;
        }
        return r->vs != 0;
    }
    if (!(v = field(line, "vs"))) return false;
    r->vs = strtoull(v, NULL, 16);
    if (!(v = field(line, "fs"))) return false;
    r->fs = strtoull(v, NULL, 16);
    if ((v = field(line, "f"))) r->flags = (uint8_t)strtoul(v, NULL, 16);
    int n = (v = field(line, "a")) ? hex_list(v, r->attrib, 16) : 0;
    if (n < 0) return false;
    r->nattrib = (uint8_t)n;
    if ((v = field(line, "s"))) {
        while (*v && *v != ' ' && r->nstream < 16) {
            char *e;
            r->stream[r->nstream][0] = (uint32_t)strtoul(v, &e, 16);
            if (*e != '/') return false;
            r->stream[r->nstream][1] = (uint32_t)strtoul(e + 1, &e, 16);
            r->nstream++;
            v = *e == ',' ? e + 1 : e;
        }
    }
    if ((v = field(line, "c"))) {
        while (*v && *v != ' ' && r->ncolor < 8) {
            char *e;
            r->color[r->ncolor] = (uint32_t)strtoul(v, &e, 16);
            if (*e == ':') r->cview[r->ncolor] = (uint32_t)strtoul(e + 1, &e, 16);
            r->ncolor++;
            v = *e == ',' ? e + 1 : e;
        }
    }
    if ((v = field(line, "d"))) r->depth = (uint32_t)strtoul(v, NULL, 16);
    r->samples = (v = field(line, "n")) ? (uint32_t)strtoul(v, NULL, 16) : 1;
    if (!r->samples) r->samples = 1;
    if ((v = field(line, "m"))) r->channel_mask = (uint32_t)strtoul(v, NULL, 16);
    if ((v = field(line, "b"))) r->blend_on = (uint8_t)strtoul(v, NULL, 16);
    if ((v = field(line, "B"))) {
        for (int i = 0; i < 8; i++) {
            if (!((r->blend_on >> i) & 1)) continue;
            for (int k = 0; k < 8; k++) {
                unsigned b;
                if (sscanf(v, "%2x", &b) != 1) return false;
                r->blend[i][k] = (uint8_t)b;
                v += 2;
            }
            if (*v == ',') v++;
        }
    }
    if ((v = field(line, "k"))) r->a2c = (uint8_t)strtoul(v, NULL, 16);
    r->topo = (v = field(line, "t")) ? (uint8_t)strtoul(v, NULL, 16) : 2;
    r->poly_fill = (v = field(line, "p")) ? (uint8_t)strtoul(v, NULL, 16) : 1;
    return r->vs && r->fs;
}

// ------------------------------------------------------------------ recorder (LARECOMP_RECORD_KEYS)
static pthread_mutex_t rec_lock = PTHREAD_MUTEX_INITIALIZER;
static uint64_t *rec_seen;  // line hashes (open addressing, 0 = empty)
static size_t rec_cap, rec_n;

static bool seen_add(uint64_t h) {  // false: already there
    if (!h) h = 1;
    if (rec_n * 2 >= rec_cap) {
        size_t cap = rec_cap ? rec_cap * 2 : 4096;
        uint64_t *t = calloc(cap, sizeof *t);
        for (size_t i = 0; i < rec_cap; i++)
            if (rec_seen[i]) {
                size_t j = rec_seen[i] & (cap - 1);
                while (t[j]) j = (j + 1) & (cap - 1);
                t[j] = rec_seen[i];
            }
        free(rec_seen);
        rec_seen = t, rec_cap = cap;
    }
    size_t j = h & (rec_cap - 1);
    while (rec_seen[j]) {
        if (rec_seen[j] == h) return false;
        j = (j + 1) & (rec_cap - 1);
    }
    rec_seen[j] = h;
    rec_n++;
    return true;
}

static const char *rec_path(void) {
    static const char *p;
    static int done;
    if (!done) { p = getenv("LARECOMP_RECORD_KEYS"); if (p && !*p) p = NULL; done = 1; }
    return p;
}

bool shader_rec_recording(void) { return rec_path() != NULL || shader_seen_on(); }

void shader_rec_note(const ShaderRec *r) {
    shader_seen_note(r);  // (the player's own list: queued, written off this thread)
    const char *path = rec_path();
    if (!path) return;
    char line[2048];
    shader_rec_format(r, line, sizeof line);
    pthread_mutex_lock(&rec_lock);
    static bool loaded;
    if (!loaded) {  // (an earlier run's records: appended to, never repeated)
        loaded = true;
        FILE *f = fopen(path, "r");
        char l[2048];
        while (f && fgets(l, sizeof l, f)) {
            l[strcspn(l, "\r\n")] = 0;
            if (l[0] == 'G' || l[0] == 'C') seen_add(shader_code_hash((const uint8_t *)l, strlen(l)));
        }
        if (f) fclose(f);
    }
    if (seen_add(shader_code_hash((const uint8_t *)line, strlen(line)))) {
        FILE *f = fopen(path, "a");
        if (f) { fprintf(f, "%s\n", line); fclose(f); }
    }
    pthread_mutex_unlock(&rec_lock);
}

// ------------------------------------------------------------------ first visits
// (once per program / pipeline / compute shader for the process)
void shader_first_visit(const char *what, uint64_t a, uint64_t b, uint64_t id) {
    static _Atomic int n;
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    static uint64_t *seen;
    static size_t cap, cnt;
    uint64_t h = id ^ (uint64_t)(uint8_t)what[1] << 56;
    if (!h) h = 1;
    pthread_mutex_lock(&lock);
    if (cnt * 2 >= cap) {
        size_t nc = cap ? cap * 2 : 1024;
        uint64_t *t = calloc(nc, sizeof *t);
        for (size_t i = 0; i < cap; i++)
            if (seen[i]) {
                size_t j = seen[i] & (nc - 1);
                while (t[j]) j = (j + 1) & (nc - 1);
                t[j] = seen[i];
            }
        free(seen);
        seen = t, cap = nc;
    }
    size_t j = h & (cap - 1);
    while (seen[j] && seen[j] != h) j = (j + 1) & (cap - 1);
    bool fresh = !seen[j];
    if (fresh) seen[j] = h, cnt++;
    pthread_mutex_unlock(&lock);
    if (!fresh) return;
    int k = ++n;
    if (k > 400 && !getenv("LARECOMP_LOG_FIRST_VISITS")) return;  // (the log of a cold run: the first 400)
    if (b) LOG("[shader] first visit %d: %s %016" PRIx64 " %016" PRIx64 "\n", k, what, a, b);
    else LOG("[shader] first visit %d: %s %016" PRIx64 "\n", k, what, a);
}

// ------------------------------------------------------------------ index of the game files' shaders
// Every shader in the player's game files, by code hash: the BNSH containers (nn::gfx shader files) in the shader
// archives (*.bfsha), the effects (*.ptcl) and the UI archives (*.arc), all inside the RomFS image here, and the main
// module's data. Only locations are kept (file, offset).
typedef struct { uint64_t hash; uint32_t file, off, size, const_offset, const_size; } IdxEnt;
static IdxEnt *idx_tab;
static size_t idx_cap, idx_n;
// a source: a file of the RomFS image (path = the image, base = where the file's data starts in it), or (the main
// module's data) memory
typedef struct { char *path; uint64_t base; uint8_t *mem; } IdxSrc;
static IdxSrc *idx_files;
static int idx_nfiles;

static void idx_add(uint64_t h, uint32_t file, uint32_t off, uint32_t size, uint32_t coff, uint32_t csize) {
    if (!h) return;
    if (idx_n * 2 >= idx_cap) {
        size_t cap = idx_cap ? idx_cap * 2 : 16384;
        IdxEnt *t = calloc(cap, sizeof *t);
        for (size_t i = 0; i < idx_cap; i++)
            if (idx_tab[i].hash) {
                size_t j = idx_tab[i].hash & (cap - 1);
                while (t[j].hash) j = (j + 1) & (cap - 1);
                t[j] = idx_tab[i];
            }
        free(idx_tab);
        idx_tab = t, idx_cap = cap;
    }
    size_t j = h & (idx_cap - 1);
    while (idx_tab[j].hash) {
        if (idx_tab[j].hash == h) return;
        j = (j + 1) & (idx_cap - 1);
    }
    idx_tab[j] = (IdxEnt){h, file, off, size, coff, csize};
    idx_n++;
}

static const IdxEnt *idx_find(uint64_t h) {
    if (!idx_cap || !h) return NULL;
    for (size_t j = h & (idx_cap - 1); idx_tab[j].hash; j = (j + 1) & (idx_cap - 1))
        if (idx_tab[j].hash == h) return &idx_tab[j];
    return NULL;
}

static uint32_t rd32(const uint8_t *d, size_t o) { uint32_t v; memcpy(&v, d + o, 4); return v; }
static uint64_t rd64(const uint8_t *d, size_t o) { uint64_t v; memcpy(&v, d + o, 8); return v; }

// Code offsets seen in the current file
static uint64_t *off_tab;
static size_t off_cap, off_n;
static void off_reset(void) { if (off_tab) memset(off_tab, 0, off_cap * sizeof *off_tab); off_n = 0; }
static bool off_add(uint64_t o) {  // false: seen
    o++;  // (0 = empty)
    if (off_n * 2 >= off_cap) {
        size_t cap = off_cap ? off_cap * 2 : 4096;
        uint64_t *t = calloc(cap, sizeof *t);
        for (size_t i = 0; i < off_cap; i++)
            if (off_tab[i]) {
                size_t j = (off_tab[i] * 0x9E3779B97F4A7C15ull >> 20) & (cap - 1);
                while (t[j]) j = (j + 1) & (cap - 1);
                t[j] = off_tab[i];
            }
        free(off_tab);
        off_tab = t, off_cap = cap;
    }
    size_t j = (o * 0x9E3779B97F4A7C15ull >> 20) & (off_cap - 1);
    while (off_tab[j]) {
        if (off_tab[j] == o) return false;
        j = (j + 1) & (off_cap - 1);
    }
    off_tab[j] = o;
    off_n++;
    return true;
}

// One BNSH container at d[b..]: its shader programs' stage codes. Every offset is checked against the container.
static void idx_bnsh(const uint8_t *d, size_t n, size_t b, uint32_t file) {
    if (b + 0x20 > n || memcmp(d + b + 0xC, "\xff\xfe", 2)) return;
    size_t fsz = rd32(d, b + 0x1C), first;
    if (fsz < 0x40 || b + fsz > n) return;
    first = (size_t)d[b + 0x16] | (size_t)d[b + 0x17] << 8;
    if (first + 0x28 > fsz || memcmp(d + b + first, "grsc", 4)) return;
    size_t c = first + 0x10;                      // container data: variation count +0xC, variations +0x10
    uint32_t nvar = rd32(d, b + c + 0xC);
    uint64_t pvar = rd64(d, b + c + 0x10);
    if (pvar >= fsz || nvar > (fsz - pvar) / 0x40) return;
    for (uint32_t v = 0; v < nvar; v++) {
        uint64_t pbin = rd64(d, b + pvar + (uint64_t)v * 0x40 + 0x10);  // variation: binary program
        if (!pbin || pbin + 0x38 > fsz) continue;
        for (int s = 0; s < 6; s++) {                                     // program: stage codes +8 (VS..CS)
            uint64_t pc = rd64(d, b + pbin + 8 + 8 * (uint64_t)s);
            if (!pc || pc + 0x20 > fsz) continue;
            uint64_t pctl = rd64(d, b + pc + 8), pcode = rd64(d, b + pc + 0x10);
            uint32_t csz = rd32(d, b + pc + 0x18);
            if (pctl + 0x750 > fsz || pcode >= fsz || csz > fsz - pcode) continue;
            uint32_t coff = rd32(d, b + pctl + 0x700), cs = rd32(d, b + pctl + 0x6FC);
            if (!coff || coff > csz || cs > csz - coff) continue;
            uint32_t len = coff + cs;
            if (!off_add(b + pcode)) continue;  // (variations share code: hash each once)
            idx_add(shader_code_hash(d + b + pcode, len), file, (uint32_t)(b + pcode), len, coff, cs);
        }
    }
}

// The BNSH containers in one buffer (a game file's bytes); true when there were any (the buffer's source is kept)
static bool idx_buffer(const uint8_t *d, size_t n) {
    uint32_t file = (uint32_t)idx_nfiles;
    bool any = false;
    off_reset();
    for (size_t i = 0; i + 8 <= n; i += 8)  // (containers are aligned)
        if (!memcmp(d + i, "BNSH\0\0\0\0", 8)) { any = true; idx_bnsh(d, n, i, file); }
    return any;
}

static bool shader_file(const char *name) {
    size_t l = strlen(name);
    return (l > 6 && !strcmp(name + l - 6, ".bfsha")) || (l > 5 && !strcmp(name + l - 5, ".ptcl")) ||
           (l > 4 && !strcmp(name + l - 4, ".arc"));
}

// The RomFS image (runtime/services/fs.c rom_index reads the same tables): its files whose names say they may hold
// shaders. header: size, dir hash (off, size), dir meta (off, size), file hash (off, size), file meta (off, size), data
// off. A file entry: parent +0, data +8, size +0x10, name length +0x1C, name +0x20.
// The game files used in place from the player's romfs/ folder (<root>/romfs.link): the image made up from it
// (romfs_build.h romfs_virtual), read where an image file would be; its sources' path is VIRT_PATH.
static RomfsVirtual *prep_virt;
static const char VIRT_PATH[] = "<romfs.link>";
static ssize_t src_pread(int fd, const char *path, void *dst, size_t n, uint64_t off) {
    if (path && !strcmp(path, VIRT_PATH)) return prep_virt ? (ssize_t)romfs_virtual_read(prep_virt, dst, n, off) : -1;
    return pread(fd, dst, n, (off_t)off);
}

static void idx_romfs_image(const char *path) {
    struct stat ps;
    bool folder = stat(path, &ps) == 0 && S_ISDIR(ps.st_mode);
    if (folder && !prep_virt) {
        char why[256];
        if (!(prep_virt = romfs_virtual_open(path, why, sizeof why))) { LOG("[shader] preparation: %s\n", why); return; }
    }
    if (folder) path = VIRT_PATH;
    int fd = folder ? -3 : open(path, O_RDONLY);
    if (fd == -1) { LOG("[shader] preparation: no %s\n", path); return; }
    uint64_t h[10];
    uint8_t *fmeta = NULL;
    if (src_pread(fd, path, h, sizeof h, 0) == (ssize_t)sizeof h && h[8] && h[8] < (64u << 20)) {
        uint64_t foff = h[7], fsz = h[8], data_off = h[9];
        fmeta = malloc(fsz);
        if (fmeta && src_pread(fd, path, fmeta, fsz, foff) == (ssize_t)fsz) {
            for (uint64_t o = 0; o + 0x20 <= fsz;) {
                uint64_t data = rd64(fmeta, o + 8), size = rd64(fmeta, o + 0x10);
                uint32_t namelen = rd32(fmeta, o + 0x1C);
                if (namelen > 255 || o + 0x20 + namelen > fsz) break;
                char name[256];
                memcpy(name, fmeta + o + 0x20, namelen), name[namelen] = 0;
                o += 0x20 + ((namelen + 3) & ~3u);
                if (!shader_file(name) || !size || size > (512u << 20)) continue;
                uint8_t *d = malloc(size);
                if (d && src_pread(fd, path, d, size, data_off + data) == (ssize_t)size && idx_buffer(d, size)) {
                    idx_files = realloc(idx_files, sizeof *idx_files * (size_t)(idx_nfiles + 1));
                    idx_files[idx_nfiles++] = (IdxSrc){strdup(path), data_off + data, NULL};
                }
                free(d);
            }
        }
    }
    free(fmeta);
    if (fd >= 0) close(fd);
}

// The main module (exefs/main, an NSO) holds a few shaders of its own in its data (LZ4-compressed in the file): its
// read-only and read-write data segments are kept decompressed for the run when they have any
size_t rt_lz4_decompress(const uint8_t *src, size_t srclen, uint8_t *dst, size_t dstlen);  // runtime/loader.c
static void idx_nso(const char *path) {
    FILE *f = fopen(path, "rb");
    if (!f) return;
    fseek(f, 0, SEEK_END);
    long n = ftell(f);
    fseek(f, 0, SEEK_SET);
    uint8_t *raw = n > 0x100 && n < 0x7FFFFFFF ? malloc((size_t)n) : NULL;
    if (raw && fread(raw, 1, (size_t)n, f) == (size_t)n && !memcmp(raw, "NSO0", 4)) {
        uint32_t flags = rd32(raw, 0xC);
        for (int sg = 1; sg < 3; sg++) {  // header: segment {file offset, memory offset, size} at 0x10 + 16 * i,
            uint32_t foff = rd32(raw, 0x10 + 16 * sg), size = rd32(raw, 0x18 + 16 * sg), csize = rd32(raw, 0x60 + 4 * sg);
            uint8_t *seg = size && size < (256u << 20) ? malloc(size) : NULL;  // file sizes at 0x60 + 4 * i
            bool ok = seg && (uint64_t)foff + csize <= (uint64_t)n;
            if (ok && (flags & (1u << sg))) ok = rt_lz4_decompress(raw + foff, csize, seg, size) == size;
            else if (ok) ok = csize >= size, memcpy(seg, raw + foff, ok ? size : 0);
            if (ok && idx_buffer(seg, size)) {
                idx_files = realloc(idx_files, sizeof *idx_files * (size_t)(idx_nfiles + 1));
                idx_files[idx_nfiles++] = (IdxSrc){NULL, 0, seg};
            } else free(seg);
        }
    }
    free(raw);
    fclose(f);
}

// The shader's code (+ its constants), read from the game files; NULL: not there
static uint8_t *blob_read(const IdxEnt *e, ShaderBlob *b, int *fds) {
    uint8_t *d = calloc(1, (size_t)e->size + 0x100);  // (zero padding past the constants)
    const IdxSrc *s = &idx_files[e->file];
    if (s->mem) memcpy(d, s->mem + e->off, e->size);
    else {
        int *fd = &fds[e->file];
        bool virt = !strcmp(s->path, VIRT_PATH);
        if (!virt && *fd < 0 && (*fd = open(s->path, O_RDONLY)) < 0) { free(d); return NULL; }
        if (src_pread(*fd, s->path, d, e->size, s->base + e->off) != (ssize_t)e->size) { free(d); return NULL; }
    }
    *b = (ShaderBlob){d, e->size, NULL, e->const_offset, e->const_size};
    return d;
}

bool shader_cache_write(const char *path, const void *data, size_t n) {
    char tmp[1100];
    snprintf(tmp, sizeof tmp, "%s.tmp", path);
    mkdir("cache", 0755);
    FILE *f = fopen(tmp, "wb");
    if (!f) return false;
    bool ok = fwrite(data, 1, n, f) == n;
    ok &= fclose(f) == 0;
    if (ok) ok = rename(tmp, path) == 0;
    if (!ok) remove(tmp);
    return ok;
}

// ------------------------------------------------------------------ when (shader_prep_due)
#define PREP_TAG_FILE "cache/shader_prep.tag"
bool shader_prep_due(const char *tag) {
    const char *e = getenv("LARECOMP_SHADER_PREP");
    if (e && *e && atoi(e) == 0) return false;  // (tests: never)
    if (e && atoi(e) == 2) return true;         // (tests: every start)
    FILE *f = fopen(PREP_TAG_FILE, "rb");
    if (!f) return true;
    char have[1024];
    size_t got = fread(have, 1, sizeof have - 1, f);
    fclose(f);
    have[got] = 0;
    return strcmp(have, tag) != 0;
}
void shader_prep_done(const char *tag) { shader_cache_write(PREP_TAG_FILE, tag, strlen(tag)); }

// ------------------------------------------------------------------ the run
static const char shipped_list[] =
#include "shader_variants.inc"
    ;

const char *shader_prep_shipped_list(void) { return shipped_list; }

// The game files' shaders as one id (order-independent): another game version has another
static uint64_t idx_game_id(void) {
    uint64_t g = idx_n;
    for (size_t i = 0; i < idx_cap; i++)
        if (idx_tab[i].hash) g += (idx_tab[i].hash ^ (idx_tab[i].hash >> 31)) * 0x9E3779B97F4A7C15ull;
    return g ? g : 1;
}

static double ms_now(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1e3 + ts.tv_nsec / 1e6;
}

static int queued0;  // (renderer_prepare_queued when this run began)
// Progress: the builds finished against those the whole list will queue (estimated from the records done so far - a
// record queues its program's compile when that's new, and its pipeline's build)
static void report(void (*progress)(int done, int total), int records, int total) {
    int queued = renderer_prepare_queued() - queued0, built = queued - renderer_prepare_pending();
    long long expected = records ? (long long)queued * total / records : total;
    if (expected < 1) expected = 1;
    if (built < 0) built = 0;
    if (built > expected) built = (int)expected;
    progress(built, (int)expected + 1);
}

static bool prep_run_locked(const char *root, void (*progress)(int done, int total), const volatile int *cancel, char only);
static pthread_mutex_t prep_one = PTHREAD_MUTEX_INITIALIZER;  // (one run at a time: the index, the translator)
bool shader_prep_run(const char *root, void (*progress)(int done, int total), const volatile int *cancel) {
    pthread_mutex_lock(&prep_one);
    bool ok = prep_run_locked(root, progress, cancel, 0);
    pthread_mutex_unlock(&prep_one);
    return ok;
}

// only: the records of that kind ('C': compute), 0: all
static bool prep_run_locked(const char *root, void (*progress)(int done, int total), const volatile int *cancel, char only) {
    double t0 = ms_now();
    char *list = NULL;
    if (getenv("LARECOMP_SHADER_LIST")) {
        FILE *f = fopen(getenv("LARECOMP_SHADER_LIST"), "rb");
        if (f) {
            fseek(f, 0, SEEK_END);
            long n = ftell(f);
            fseek(f, 0, SEEK_SET);
            list = calloc(1, (size_t)(n > 0 ? n : 0) + 1);
            if (n > 0 && fread(list, 1, (size_t)n, f) != (size_t)n) list[0] = 0;
            fclose(f);
        }
    } else list = strdup(shipped_list);
    if (!list || !*list) { free(list); LOG("[shader] preparation: no variant list\n"); return false; }
    if (!renderer_prepare_begin()) { free(list); LOG("[shader] preparation: no GPU device yet\n"); return false; }
    uint64_t seen_game;
    char *seen = shader_seen_read(&seen_game);  // (the player's own list: after the shipped one)
    int total = 0;
    for (char *p = list; *p; p++) total += *p == '\n';
    for (char *p = seen; p && *p; p++) total += *p == '\n';
    if (progress) progress(0, total + 1);
    queued0 = renderer_prepare_queued();
    if (!idx_n) {
        char p[1100];
        if (!romfs_link_read(root, p, sizeof p))  // (the game files used in place: what romfs.link names)
            snprintf(p, sizeof p, "%s/romfs.bin", root);
        idx_romfs_image(p);
        snprintf(p, sizeof p, "%s/exefs/main", root);
        idx_nso(p);
    }
    double t_idx = ms_now() - t0;
    if (idx_n) {  // (the player's list of other game files - none yet, or an update: only what this game has)
        uint64_t game = idx_game_id();
        char *keep = NULL;
        if (seen && seen_game != game) {
            size_t n = 0;
            keep = calloc(1, strlen(seen) + 1);
            for (char *line = seen, *next; *line; line = next) {
                next = strchr(line, '\n');
                size_t l = next ? (size_t)(next - line) : strlen(line);
                next = next ? next + 1 : line + l;
                char one[2048];
                ShaderRec r;
                if (l >= sizeof one) continue;
                memcpy(one, line, l), one[l] = 0;
                if (!shader_rec_parse(one, &r) || !idx_find(r.vs) || (r.kind == 'G' && !idx_find(r.fs))) continue;
                memcpy(keep + n, line, l), n += l, keep[n++] = '\n';
            }
            free(seen);
            seen = strdup(keep);
        }
        shader_seen_prep_done(game, keep);
        free(keep);
    }
    int *fds = malloc(sizeof *fds * ((size_t)idx_nfiles + 1));
    for (int i = 0; i <= idx_nfiles; i++) fds[i] = -1;
    int done = 0, prepared = 0, missing = 0, failed = 0, prepared_seen = 0;
    for (int own = 0; own < 2; own++)  // the shipped list, then the player's own
    for (char *line = own ? seen : list, *next; line && *line && !(cancel && *cancel); line = next) {
        next = strchr(line, '\n');
        if (next) *next++ = 0;
        else next = line + strlen(line);
        ShaderRec r;
        if (!shader_rec_parse(line, &r) || (only && r.kind != only)) continue;
        if (own && !getenv("LARECOMP_SHADER_LIST") && shader_seen_shipped(line)) continue;  // (prepared already)
        const IdxEnt *ev = idx_find(r.vs), *ef = r.kind == 'G' ? idx_find(r.fs) : NULL;
        ShaderBlob bv = {0}, bf = {0};
        uint8_t *dv = ev ? blob_read(ev, &bv, fds) : NULL, *df = ef ? blob_read(ef, &bf, fds) : NULL;
        if (!dv || (r.kind == 'G' && !df)) missing++;
        else if (renderer_prepare(&r, &bv, &bf)) *(own ? &prepared_seen : &prepared) += 1;
        else failed++;
        free(dv);
        free(df);
        if (progress && (++done & 7) == 0) report(progress, done, total);
    }
    // (the last builds; LARECOMP_PREP_NO_DRAIN, tests: not waited for - PLAY again on the start screen)
    while (!(cancel && *cancel) && !getenv("LARECOMP_PREP_NO_DRAIN") && renderer_prepare_pending()) {
        if (progress) report(progress, done, total);
        struct timespec ts = {0, 5000000};
        nanosleep(&ts, NULL);
    }
    if (!(cancel && *cancel)) renderer_prepare_end();
    if (progress) progress(total + 1, total + 1);
    for (int i = 0; i < idx_nfiles; i++) if (fds[i] >= 0) close(fds[i]);
    free(fds);
    free(list);
    free(seen);
    LOG("[shader] prepared %d + %d seen before, not found %d%s%s (%d failed; index %zu shaders in %d files, %.0f ms; "
        "total %.0f ms)\n", prepared, prepared_seen, missing, cancel && *cancel ? ", " : "", cancel && *cancel ? "skipped" : "",
        failed, idx_n, idx_nfiles, t_idx, ms_now() - t0);
    return true;
}

// (renderer_prepare_compute_at_boot: a driver whose pipeline cache keeps no compute pipeline) the list's compute
// shaders, in the background from the start: built before the game asks for them
static void *prep_compute_thread(void *arg) {
    char *root = arg;
    pthread_mutex_lock(&prep_one);
    prep_run_locked(root, NULL, NULL, 'C');
    pthread_mutex_unlock(&prep_one);
    free(root);
    return NULL;
}

void shader_prep_boot(const char *romfs) {
    const char *e = getenv("LARECOMP_SHADER_PREP");
    extern bool renderer_prepare_compute_at_boot(void);
    if (!(e && *e && atoi(e) == 0) && (!e || (atoi(e) != 1 && atoi(e) != 2)) && romfs && renderer_prepare_compute_at_boot()) {
        char *root = malloc(1100);
        snprintf(root, 1100, "%s", romfs);
        size_t l = strlen(root);
        if (l >= 6 && !strcmp(root + l - 6, "/romfs")) root[l - 6] = 0;
        pthread_t t;
        if (pthread_create(&t, NULL, prep_compute_thread, root) == 0) pthread_detach(t);
        else free(root);
        return;
    }
    if (!e || (atoi(e) != 1 && atoi(e) != 2) || !romfs) return;
    char tag[1024];
    renderer_prepare_tag(tag, sizeof tag);
    if (!shader_prep_due(tag)) { LOG("[shader] preparation not due (%s)\n", tag); return; }
    char root[1100];
    snprintf(root, sizeof root, "%s", romfs);
    size_t l = strlen(root);
    if (l >= 6 && !strcmp(root + l - 6, "/romfs")) root[l - 6] = 0;
    if (shader_prep_run(root, NULL, NULL)) shader_prep_done(tag);
}
#endif
