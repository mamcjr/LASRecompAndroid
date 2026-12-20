// GLSL -> SPIR-V (shaderc), descriptor layouts from the SPIR-V itself, translated NVN programs, built-in shaders.
#include <pthread.h>
#include <shaderc/shaderc.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include "shaders.h"
#include "shader_cache.h"

void vk_shaders_init(void) {  // (compilers are per thread: check shaderc works at all)
    shaderc_compiler_t c = shaderc_compiler_initialize();
    if (!c) FATAL("shaderc_compiler_initialize failed\n");
    shaderc_compiler_release(c);
}

static shaderc_shader_kind kind_of(int stage) {
    return stage == STAGE_VERTEX ? shaderc_vertex_shader : stage == STAGE_FRAGMENT ? shaderc_fragment_shader : shaderc_compute_shader;
}

// SPIR-V disk cache: cache/spirv/<hash of stage + source + compile mode>.spv, so a known shader costs a file read instead of a
// GLSL compile (the driver's pipeline cache only covers the step after this one).
#ifndef __ANDROID__  // (Android: shader_cache.h vk_shader_source_hash, which also keys LARECOMP_VK_OPT)
static uint64_t src_hash(const char *src, int stage) {
    uint64_t h = (0xcbf29ce484222325ull ^ (uint64_t)stage) + 3;  // + version of the post-processing (no_contraction)
    for (const char *p = src; *p; p++) { h ^= (uint8_t)*p; h *= 0x100000001B3ull; }
    return h;
}
#endif

static uint32_t *cache_load(uint64_t h, size_t *nwords) {
    char path[64];
    snprintf(path, sizeof path, "cache/spirv/%016llx.spv", (unsigned long long)h);
    FILE *f = fopen(path, "rb");
    if (!f) return NULL;
    if (fseek(f, 0, SEEK_END) != 0) { fclose(f); return NULL; }
    long n = ftell(f);
    if (fseek(f, 0, SEEK_SET) != 0) { fclose(f); return NULL; }
    uint32_t *d = n > 20 && n <= 16 * 1024 * 1024 && n % 4 == 0 ? malloc((size_t)n) : NULL;
    if (d && fread(d, 1, (size_t)n, f) != (size_t)n) { free(d); d = NULL; }
    fclose(f);
    if (d && !vk_shader_cache_framed(d, (size_t)n / 4)) {
        LOG("[shader-cache] ignoring malformed entry %016llx; recompiling\n", (unsigned long long)h);
        free(d); d = NULL;
    }
    if (d) *nwords = (size_t)n / 4;
    return d;
}

static pthread_once_t cache_dirs_once = PTHREAD_ONCE_INIT;
static void cache_dirs_init(void) { mkdir("cache", 0755); mkdir("cache/spirv", 0755); }
static void cache_store(uint64_t h, const uint32_t *spv, size_t nwords) {
    pthread_once(&cache_dirs_once, cache_dirs_init);
    char path[64], tmp[80];
    snprintf(path, sizeof path, "cache/spirv/%016llx.spv", (unsigned long long)h);
    snprintf(tmp, sizeof tmp, "%s.%llx", path, (unsigned long long)(uintptr_t)&cache_dirs_once ^ (unsigned long long)(uintptr_t)spv);
    FILE *f = fopen(tmp, "wb");
    if (!f) return;
    bool ok = fwrite(spv, 4, nwords, f) == nwords;
    if (fclose(f) != 0) ok = false;
    if (!ok || rename(tmp, path) != 0) remove(tmp);  // (another thread may have stored it first)
}

// Vertex shaders: every float add/sub/mul/div/fma gets NoContraction, so no compiler fuses or splits them. Depth
// pre-pass and colour pass are different shaders computing the same position, and the colour pass tests EQUAL:
// any difference in fusing leaves holes (foliage flickered black). GLSL's `precise gl_Position` only covers what
// glslang traces back from the position, which the translated register code defeats.
static bool float_arith(const uint32_t *w, uint32_t wc, uint32_t op) {
    switch (op) {
    case 127: case 129: case 131: case 133: case 136:  // FNegate FAdd FSub FMul FDiv
    case 142: case 143: case 144: case 145: case 146: case 148:  // vector/matrix products, Dot
        return true;
    case 12: return wc >= 5 && w[4] == 50;  // ExtInst GLSL.std.450 Fma
    default: return false;
    }
}

static uint32_t *no_contraction(uint32_t *spv, size_t *nwords) {
    enum { OP_DECORATE = 71, DEC_NO_CONTRACTION = 42 };
    size_t n = *nwords, insert = 0, count = 0;
    uint32_t bound = spv[3];
    uint8_t *done = calloc(bound, 1);  // already decorated (glslang does it for what it traces from precise)
    for (size_t i = 5; i < n;) {
        uint32_t wc = spv[i] >> 16, op = spv[i] & 0xFFFF;
        if (!wc) break;
        if (!insert && op >= 19 && op <= 39) insert = i;  // first type declaration: end of the annotations
        if (op == OP_DECORATE && wc >= 3 && spv[i + 2] == DEC_NO_CONTRACTION && spv[i + 1] < bound) done[spv[i + 1]] = 1;
        i += wc;
    }
    for (size_t i = 5; i < n;) {
        uint32_t wc = spv[i] >> 16, op = spv[i] & 0xFFFF;
        if (!wc) break;
        if (float_arith(spv + i, wc, op) && spv[i + 2] < bound && !done[spv[i + 2]]) count++;
        i += wc;
    }
    if (!insert || !count) { free(done); return spv; }
    uint32_t *out = malloc((n + count * 3) * 4);
    memcpy(out, spv, insert * 4);
    size_t o = insert;
    for (size_t i = 5; i < n;) {
        uint32_t wc = spv[i] >> 16, op = spv[i] & 0xFFFF;
        if (!wc) break;
        if (float_arith(spv + i, wc, op) && spv[i + 2] < bound && !done[spv[i + 2]]) {
            done[spv[i + 2]] = 1;
            out[o++] = 3u << 16 | OP_DECORATE;
            out[o++] = spv[i + 2];  // result id
            out[o++] = DEC_NO_CONTRACTION;
        }
        i += wc;
    }
    memcpy(out + o, spv + insert, (n - insert) * 4);
    *nwords = o + (n - insert);
    free(done);
    free(spv);
    return out;
}

// SPIR-V words of src, or NULL (error logged with the source). *nwords set on success. Thread-safe: one shaderc
// compiler per thread (a shared one behind a lock serialised all the pipeline workers).
// No spirv-opt by default: it rewrote the depth pre-pass and colour-pass vertex shaders differently enough that
// their depths stopped matching (EQUAL test: black holes in foliage), and it was most of the compile time; the
// driver optimises anyway. LARECOMP_VK_OPT=1 turns it back on (experiments).
#ifdef __ANDROID__
// Adreno 5xx's own driver (Snapdragon 835, 2019): a vector component picked by a computed index (cbr's
// cb[i][(off >> 2) & 3u]) read component 0 whatever the index - the intro movie's texture coordinates, looked up in its
// constant buffer, came out as (u, u): vertical stripes. There cbr picks the component with selects.
// LARECOMP_VK_CBR_SELECT=1 / 0.
bool vk_cbr_select(void) {
    static int on = -1;
    if (on < 0) {
        extern bool vk_is_adreno5xx(void);
        const char *e = getenv("LARECOMP_VK_CBR_SELECT");
        on = e ? atoi(e) != 0 : vk_is_adreno5xx();
        if (on) LOG("[vk] constant buffer components picked by selects (dynamic vector indexing mishandled)\n");
    }
    return on;
}

// ---- Adreno 5xx rewrites of the translator's GLSL (vk_cbr_select): no indexing by a computed value
typedef struct { char *p; size_t n, cap; } Sb;
static void sb_put(Sb *b, const char *s, size_t n) {
    if (b->n + n + 1 > b->cap) { b->cap = (b->n + n + 1) * 2; b->p = realloc(b->p, b->cap); }
    memcpy(b->p + b->n, s, n); b->n += n; b->p[b->n] = 0;
}
static void sb_str(Sb *b, const char *s) { sb_put(b, s, strlen(s)); }

// ---- cbr(cbN, (rX) + C) with rX proven a multiple of 16 (adreno5_rewrite): the read becomes cbN[(rX >> 4) + C / 16]
// with a constant component - one vector load shared by the reads of the same base, no selects. The proof looks at the
// GLSL alone: the last assignment of rX before the read, in straight-line code (no branch, loop or label in between,
// braces balanced), must be a XMAD product by a constant multiple of 16 (plus a proven-aligned addend), a left shift,
// a sum of aligned values or a literal. Anything else: the general read (cbsel_), as before.
static int tz32(uint32_t v) { return v ? __builtin_ctz(v) : 32; }
static bool straight(const char *a, const char *b) {  // [a, b): no control flow, braces never below their start
    int depth = 0;
    static const char *const kw[] = {"if (", "for (", "while", "else", "case ", "default:", "break;", "continue;", "return",
                                     "do {", "switch", "discard"};
    for (const char *q = a; q < b; q++) {
        if (*q == '{') depth++;
        else if (*q == '}') { if (--depth < 0) return false; }
        else for (size_t k = 0; k < sizeof kw / sizeof kw[0]; k++) if (!strncmp(q, kw[k], strlen(kw[k]))) return false;
    }
    return depth == 0 || depth > 0;  // (opened scopes are xmad blocks the read sits in: fine)
}
// last "rN = " assignment before pos (statement start), NULL if none
static const char *last_assign(const char *src, const char *pos, int reg) {
    char pat[16];
    int l = snprintf(pat, sizeof pat, "r%d = ", reg);
    for (const char *q = pos - l; q >= src; q--) {
        if (strncmp(q, pat, (size_t)l)) continue;
        char pc = q > src ? q[-1] : ' ';
        if (pc == ' ' || pc == '\n' || pc == '{' || pc == ';') return q;
    }
    return NULL;
}
static int align_of(const char *src, const char *pos, int reg, int depth);
// (e is the whole expression: a literal or a register alone up to its end - ")"s, then ";" or "," - anything after it,
// "0u + -r2", isn't known: 0)
static bool expr_end(const char *t) {
    while (*t == ')' || *t == ' ') t++;
    return *t == ';' || *t == ',';
}
static int align_expr(const char *src, const char *at, const char *e, int depth) {  // known trailing zero bits of e
    unsigned v; int r, used = 0;
    while (*e == ' ' || *e == '(') e++;
    if (sscanf(e, "0x%xu%n", &v, &used) == 1 && used) return expr_end(e + used) ? tz32(v) : 0;
    used = 0;
    if (sscanf(e, "%uu%n", &v, &used) == 1 && used) return expr_end(e + used) ? tz32(v) : 0;
    used = 0;
    if (sscanf(e, "r%d%n", &r, &used) == 1 && used && expr_end(e + used)) return align_of(src, at, r, depth + 1);
    return 0;
}
// assignments of rN in the whole source ("uint rN = 0u;", its declaration, aside)
static int assign_count(const char *src, int reg) {
    char pat[16];
    int l = snprintf(pat, sizeof pat, "r%d = ", reg), n = 0;
    for (const char *q = src; (q = strstr(q, pat)); q += l) {
        char pc = q > src ? q[-1] : ' ';
        if (!(pc == ' ' || pc == '\n' || pc == '{' || pc == ';')) continue;
        if (q >= src + 5 && !strncmp(q - 5, "uint ", 5) && !strncmp(q + l, "0u;", 3)) continue;
        n++;
    }
    return n;
}
// The assignment at a reaches pos on every path, unchanged: no other assignment of rN in between, the block a sits in
// never left (braces never below a's depth), and no loop entered or case label crossed on the way (a loop body or a
// case could reach pos without passing a). break / continue / return in between only skip pos.
static bool dominates(const char *a, const char *pos, int reg) {
    // Walk from the assignment to the read. Blocks are tracked: an assignment of rN inside a block that closed before
    // pos still reaches pos (the block may have run) - except the "then" part of an if / else when pos is inside its
    // "else" part, and the part of an if whose condition is the exact negation of an if pos is in (if (!(pK)) {...}
    // and later if (!(!pK)) / if (pK) with pK not assigned in between: they never both run).
    char pat[16];
    int l = snprintf(pat, sizeof pat, "r%d = ", reg);
    enum { MAXD = 64 };
    struct { bool asg, sib; char cond[16]; } fr[MAXD];  // asg: rN assigned in it (or a closed child that may have run)
    int d = 0;
    memset(&fr[0], 0, sizeof fr[0]);
    struct { char cond[16]; bool asg; const char *end; } closed_if[32];  // ifs closed at this depth with an assignment
    int nci = 0;
    static const char *const kw[] = {"for (", "while (", "while(", "do {", "case ", "default:"};
    const char *q = strchr(a, ';');
    if (!q) return false;
    for (q++; q < pos; q++) {
        for (size_t k = 0; k < sizeof kw / sizeof kw[0]; k++) if (*q == kw[k][0] && !strncmp(q, kw[k], strlen(kw[k]))) return false;
        if (*q == 'r' && !strncmp(q, pat, (size_t)l) && (q[-1] == ' ' || q[-1] == '\n' || q[-1] == '{' || q[-1] == ';')) {
            if (d == 0) return false;
            fr[d].asg = true;
            continue;
        }
        if (*q == 'p' && q[1] >= '0' && q[1] <= '9') {  // a predicate assigned: forget the ifs testing it
            int pk, u = 0;
            if (sscanf(q, "p%d = %n", &pk, &u) == 1 && u && (q[-1] == ' ' || q[-1] == '\n' || q[-1] == '{')) {
                char c1[16];
                snprintf(c1, sizeof c1, "p%d", pk);
                for (int k = 0; k < nci; k++) if (strstr(closed_if[k].cond, c1)) closed_if[k].cond[0] = 0;
                for (int k = 1; k <= d; k++) if (strstr(fr[k].cond, c1)) fr[k].cond[0] = 0;  // (an open if testing it)
            }
        }
        if (*q == '{') {
            if (++d >= MAXD) return false;
            memset(&fr[d], 0, sizeof fr[d]);
            // the condition of an "if (...) {" just before
            const char *o = q - 1;
            while (o > a && *o == ' ') o--;
            if (*o == ')') {
                const char *st = o;
                int par = 0;
                for (; st > a; st--) { if (*st == ')') par++; else if (*st == '(' && --par == 0) break; }
                if (st - 3 >= a && !strncmp(st - 3, "if ", 3) && o - st - 1 < 15) {
                    memcpy(fr[d].cond, st + 1, (size_t)(o - st - 1)); fr[d].cond[o - st - 1] = 0;
                    // an exclusive if closed earlier at this depth (same predicate, negated): its assignments don't reach
                    for (int k = 0; k < nci; k++) {
                        int pk1, pk2;
                        const char *c1 = closed_if[k].cond, *c2 = fr[d].cond;
                        bool n1 = sscanf(c1, "!(p%d)", &pk1) == 1, n2 = sscanf(c2, "!(!p%d)", &pk2) == 1 || sscanf(c2, "p%d", &pk2) == 1;
                        if (!n1 || !n2 || pk1 != pk2) continue;
                        if (closed_if[k].asg && d - 1 >= 0) fr[d].sib = true;  // (marked: excluded below)
                    }
                }
            }
            continue;
        }
        if (*q == '}') {
            if (d == 0) return false;
            bool asg = fr[d].asg;
            const char *n = q + 1;
            if (!strncmp(n, " else {", 7)) {  // then part closes, else opens: its assignments don't reach the else part
                fr[d].asg = false; fr[d].sib = asg; fr[d].cond[0] = 0;
                q = n + 6;  // (at the '{')
                // (the else part continues at the same depth)
                continue;
            }
            // block closes: what it assigned may have run (merged into the parent) - unless it was an if remembered
            // for a later exclusive if
            if (fr[d].cond[0] && nci < 32) {
                strcpy(closed_if[nci].cond, fr[d].cond);
                closed_if[nci].asg = asg || fr[d].sib;
                nci++;
                // provisional: counted only if no exclusive if follows (resolved at the end)
                d--;
                fr[d].asg |= false;
                if (asg || fr[d + 1].sib) closed_if[nci - 1].end = q;
                else closed_if[nci - 1].asg = false;
                continue;
            }
            d--;
            fr[d].asg |= asg || fr[d + 1].sib;
        }
    }
    // pos: an enclosing open block that assigned rN (after a) - the value may differ
    for (int k = 0; k <= d; k++) if (fr[k].asg) return false;
    // closed ifs that assigned: they reach pos unless pos is inside an if exclusive with them (fr[..].sib marks it)
    for (int k = 0; k < nci; k++) {
        if (!closed_if[k].asg) continue;
        bool excluded = false;
        for (int j = 1; j <= d; j++) if (fr[j].sib) excluded = true;
        if (!excluded) return false;
    }
    return true;
}
// The assignment at a can't reach pos: the block holding it is the "then" part of an if / else with pos in the
// "else" part, or an "if (!(pK))" block followed (same level, pK not assigned in between) by an "if (!(!pK))" /
// "if (pK)" block holding pos.
static bool excluded(const char *src, const char *a, const char *pos) {
    int d = 0;
    const char *q;
    for (q = a; q < pos; q++) {
        if (*q == '{') d++;
        else if (*q == '}' && --d < 0) break;
    }
    if (q >= pos) return false;  // (a's block is still open at pos)
    // q: the '}' closing a's block. Its opening: the matching '{' before a
    int dd = 0;
    const char *o = a;
    for (; o > src; o--) {
        if (*o == '}') dd++;
        else if (*o == '{' && dd-- == 0) break;
    }
    if (*o != '{') return false;
    // else part right after, holding pos
    if (!strncmp(q + 1, " else {", 7)) {
        int e = 0;
        const char *r = q + 7;
        for (; r < pos; r++) { if (*r == '{') e++; else if (*r == '}' && --e < 0) break; }
        return r >= pos;  // (pos inside the else block)
    }
    // "if (!(pK)) {" closed, then at the same level "if (!(!pK)) {" / "if (pK) {" holding pos
    int pk;
    const char *c = o - 1;
    while (*c == ' ') c--;
    char cond[24] = "";
    {
        const char *ifp = NULL;
        for (const char *z = o - 1; z > o - 24 && z > src; z--) if (!strncmp(z, "if (", 4)) { ifp = z; break; }
        if (!ifp) return false;
        size_t n = (size_t)(c - (ifp + 4));
        if (n >= sizeof cond) return false;
        memcpy(cond, ifp + 4, n); cond[n] = 0;
    }
    if (sscanf(cond, "!(p%d)", &pk) != 1) return false;
    char want1[24], want2[24], pa[16];
    snprintf(want1, sizeof want1, "if (!(!p%d)) {", pk);
    snprintf(want2, sizeof want2, "if (p%d) {", pk);
    snprintf(pa, sizeof pa, "p%d = ", pk);
    // (pK assigned inside the "if (!(pK))" block itself - before or after a: the later if tests the new value, both
    // blocks can run)
    for (const char *r = o + 1; r < q; r++)
        if (!strncmp(r, pa, strlen(pa)) && (r[-1] == ' ' || r[-1] == '\n' || r[-1] == '{' || r[-1] == ';')) return false;
    int lv = 0;
    for (const char *r = q + 1; r < pos; r++) {
        if (!strncmp(r, pa, strlen(pa))) return false;
        if (*r == '{') {
            if (lv == 0 && (!strncmp(r - (strlen(want1) - 1), want1, strlen(want1)) || !strncmp(r - (strlen(want2) - 1), want2, strlen(want2)))) {
                int e = 0;
                const char *t = r + 1;
                for (; t < pos; t++) { if (*t == '{') e++; else if (*t == '}' && --e < 0) break; }
                if (t >= pos) return true;
            }
            lv++;
        } else if (*r == '}') { if (--lv < 0) return false; }
    }
    return false;
}
// the last assignment of rN before pos that can reach it
static const char *reaching_assign(const char *src, const char *pos, int reg) {
    const char *p = pos;
    for (int n = 0; n < 64; n++) {
        const char *a = last_assign(src, p, reg);
        if (!a) return NULL;
        if (!excluded(src, a, pos)) return a;
        p = a;
    }
    return NULL;
}
static int align_of(const char *src, const char *pos, int reg, int depth) {
    if (depth > 6) return 0;
    const char *a = reaching_assign(src, pos, reg);
    // the value at pos is that assignment's: straight-line code in between, or the only assignment of rN in the
    // shader (then rN is either it or its initial 0u, aligned too - loops and branches don't matter)
    if (!a || (!straight(a, pos) && !dominates(a, pos, reg) && assign_count(src, reg) != 1)) return 0;
    const char *rhs = a + snprintf(NULL, 0, "r%d = ", reg);
    unsigned sh; int rm, used = 0;
    // shift: rN = ((0xSu) >= 32u ? 0u : (rM << (0xSu)));
    if (sscanf(rhs, "((0x%xu) >= 32u ? 0u : (r%d << (0x%*xu)));%n", &sh, &rm, &used) == 2 && used) {
        int z = align_of(src, a, rm, depth + 1) + (int)sh;
        return z > 32 ? 32 : z;
    }
    // fused XMAD: rN = ((rM * 0xKu) + C);
    unsigned kk; int u2 = 0;
    if (sscanf(rhs, "((r%d * 0x%xu) + %n", &rm, &kk, &u2) == 2 && u2) {
        int z1 = align_of(src, a, rm, depth + 1) + tz32(kk);
        int z2 = align_expr(src, a, rhs + u2, depth);
        if (z1 > 32) z1 = 32;
        return z1 < z2 ? z1 : z2;
    }
    // sum: rN = (rA + rB);
    int ra, rb;
    if (sscanf(rhs, "(r%d + r%d);%n", &ra, &rb, &used) == 2 && used) {
        int za = align_of(src, a, ra, depth + 1), zb = align_of(src, a, rb, depth + 1);
        return za < zb ? za : zb;
    }
    if (!strncmp(rhs, "res;", 4)) {  // the end of a XMAD block: "{ uint xa = ...; uint xb = (B >> s) & 0xFFFFu; ..."
        const char *blk = NULL;
        for (const char *q = a; q >= src && a - q < 600; q--) if (!strncmp(q, "{ uint xa = ", 12)) { blk = q; break; }
        if (!blk) return 0;
        char body[600];
        size_t bl = (size_t)(a - blk) < sizeof body - 1 ? (size_t)(a - blk) : sizeof body - 1;
        memcpy(body, blk, bl); body[bl] = 0;
        if (strstr(body, "xa = uint(int(short") || strstr(body, "xb = uint(int(short") || strstr(body, "(cc & 1u)") ||
            strstr(body, "res & 0xFFFFu") || strstr(body, "((xa >> 31)")) return 0;
        const char *xbp = strstr(body, "uint xb = (");
        unsigned bv, bs;
        if (!xbp || sscanf(xbp, "uint xb = (0x%xu >> %u) & 0xFFFFu;", &bv, &bs) != 2) return 0;
        int zp = tz32((bv >> bs) & 0xFFFFu);
        if (strstr(body, "prod <<= 16;")) zp += 16;
        const char *ccp = strstr(body, "uint cc_ = ");
        if (!ccp) return 0;
        ccp += 11;
        int zc;
        if (!strncmp(ccp, "0u;", 3)) zc = 32;
        else if (sscanf(ccp, "r%d;%n", &rm, &used) == 1 && used) zc = align_of(src, blk, rm, depth + 1);
        else if (sscanf(ccp, "r%d + (xbu << 16);%n", &rm, &used) == 1 && used) {
            int z1 = align_of(src, blk, rm, depth + 1), z2 = 16 + tz32(bv);
            zc = z1 < z2 ? z1 : z2;
        } else return 0;
        int z = zp < zc ? zp : zc;
        return z > 32 ? 32 : z;
    }
    return align_expr(src, a, rhs, depth);
}

static char *adreno5_rewrite(const char *src, int stage) {
    (void)stage;
    static const char cbr_dyn[] = "#define cbr(cb, off) cb[min((off) >> 4, uint(cb.length() - 1))][((off) >> 2) & 3u]";
    static const char cbr_sel[] =
        "uint cbsel_(uvec4 v, uint c) { return c == 0u ? v.x : (c == 1u ? v.y : (c == 2u ? v.z : v.w)); }\n"
        "#define cbr(cb, off) cbsel_(cb[min((off) >> 4, uint(cb.length() - 1))], ((off) >> 2) & 3u)";
    // The state machine's loop also tests exit_now: the driver went on round the loop after "exit_now = true; break;"
    // (out of the switch) and "if (exit_now) break;" - every pixel ran its shader again until the guard (100000
    // rounds: 400 ms a frame for one 320x180 pass, then a GPU hang once a longer shader did it)
    static const char guard_txt[] = "guard < 100000u;";
    if (!strstr(src, cbr_dyn) && !strstr(src, guard_txt)) return NULL;
    Sb b = {0};
    for (const char *q = src; *q;) {
        {   // proven alignment (above; LARECOMP_VK_CBR_PROVE=0: never)
            static int prove = -1;
            if (prove < 0) prove = getenv("LARECOMP_VK_CBR_PROVE") ? atoi(getenv("LARECOMP_VK_CBR_PROVE")) : 1;
            unsigned cbn, rx, cc; int used = 0;
            if (prove && !strncmp(q, "cbr(cb", 6) && sscanf(q, "cbr(cb%u, (r%u) + %uu)%n", &cbn, &rx, &cc, &used) == 3 &&
                used > 0 && !(cc & 3) && align_of(src, q, (int)rx, 0) >= 4) {
                char t[160];
                snprintf(t, sizeof t, "cb%u[min((r%u >> 4u) + %uu, uint(cb%u.length() - 1))][%u]", cbn, rx, cc >> 4, cbn, (cc >> 2) & 3);
                sb_str(&b, t); q += used;
                static int nlog;
                if (nlog++ < 3) LOG("[shader] constant reads with a proven 16-byte base: read as vectors\n");
                continue;
            }
        }
        {   // not proven: the same read, fast when the base is a multiple of 16 at run time (in practice it always
            // is; the test is uniform across a draw's pixels) - exact either way. LARECOMP_VK_CBR_GUARD=0: off.
            static int guard_on = -1;
            if (guard_on < 0) guard_on = getenv("LARECOMP_VK_CBR_GUARD") ? atoi(getenv("LARECOMP_VK_CBR_GUARD")) : 1;
            unsigned cbn, rx, cc; int used = 0;
            if (guard_on && !strncmp(q, "cbr(cb", 6) && sscanf(q, "cbr(cb%u, (r%u) + %uu)%n", &cbn, &rx, &cc, &used) == 3 &&
                used > 0 && !(cc & 3)) {
                char t[320];
                snprintf(t, sizeof t, "((r%u & 0xF000000Fu) == 0u ? cb%u[min((r%u >> 4u) + %uu, uint(cb%u.length() - 1))][%u] : "
                                      "cbsel_(cb%u[min((r%u + %uu) >> 4, uint(cb%u.length() - 1))], ((r%u + %uu) >> 2) & 3u))",
                         rx, cbn, rx, cc >> 4, cbn, (cc >> 2) & 3, cbn, rx, cc, cbn, rx, cc);
                sb_str(&b, t); q += used; continue;
            }
        }
        if (!strncmp(q, cbr_dyn, sizeof cbr_dyn - 1)) { sb_str(&b, cbr_sel); q += sizeof cbr_dyn - 1; continue; }
        if (!strncmp(q, guard_txt, sizeof guard_txt - 1)) { sb_str(&b, "guard < 100000u && !exit_now;"); q += sizeof guard_txt - 1; continue; }
        sb_put(&b, q, 1); q++;
    }
    return b.p;
}

// ---- XMAD chains fused (exact): Maxwell builds a 32-bit multiply out of 16-bit XMADs, which the translator emits one
// by one. Recognized (as the translator writes them, adjacent):
//   2 blocks, B an immediate (< 0x10000):  T = A.lo * B + C;  R = (A.hi * B) << 16 + T          ->  R = A * B + C
//   3 blocks, B a register:  T = A.lo * B.lo + C;  M = mrg(A.lo * B.hi);  R = (A.hi * M.hi) << 16 + T + (M << 16)
//                                                                                                  ->  R = A * B + C
// (mod 2^32: the same bits). The earlier blocks stay (their registers may be read later; unread, the compiler drops
// them); the last one becomes the multiply, its operands read before the first block. LARECOMP_VK_XMAD_FUSE=0: off.
typedef struct {
    const char *at, *end;  // block text [at, end)
    char A[48], B[48], C[64], xbu[48];
    int sa, sb, dst;       // shifts; destination register (-1: none)
    bool sign, psl, mrg, ext, wcc, cc_full, cc_cbcc;
    char cbcc_reg[16];
} XBlk;
static bool xblk_parse(const char *q, XBlk *k) {
    memset(k, 0, sizeof *k);
    int used = 0;
    if (strncmp(q, "    { uint xa = (", 17)) return false;
    if (sscanf(q, "    { uint xa = (%47[^ ] >> %d) & 0xFFFFu; uint xb = (%47[^ ] >> %d) & 0xFFFFu; uint xbu = %47[^;];%n",
               k->A, &k->sa, k->B, &k->sb, k->xbu, &used) != 5 || !used) return false;
    const char *e = strstr(q, "\n    }\n");
    if (!e) return false;
    k->at = q; k->end = e + 7;
    char body[1024];
    size_t n = (size_t)(e - q);
    if (n >= sizeof body) return false;
    memcpy(body, q, n); body[n] = 0;
    k->sign = strstr(body, "uint(int(short") != NULL;
    k->psl = strstr(body, "prod <<= 16;") != NULL;
    k->mrg = strstr(body, "res = (res & 0xFFFFu) | (xbu << 16);") != NULL;
    k->ext = strstr(body, "(cc & 1u)") != NULL;
    k->wcc = strstr(body, "cc = (res < prod)") != NULL;
    const char *c = strstr(body, "uint cc_ = ");
    if (!c) return false;
    c += 11;
    const char *ce = strchr(c, ';');
    if (!ce || ce - c >= 63) return false;
    char cc[64];
    memcpy(cc, c, (size_t)(ce - c)); cc[ce - c] = 0;
    if (sscanf(cc, "%15s + (xbu << 16)", k->cbcc_reg) == 1 && strstr(cc, " + (xbu << 16)")) k->cc_cbcc = true;
    else if (!strstr(cc, "&") && !strstr(cc, ">>") && !strstr(cc, "xa") && !strstr(cc, "xb")) { k->cc_full = true; strcpy(k->C, cc); }
    k->dst = -1;
    for (const char *d = body; (d = strstr(d, "\n      r")); d++)
        if (sscanf(d, "\n      r%d = res;", &k->dst) == 1) break;
    return true;
}
static int reg_of(const char *s) { int r, u = 0; return sscanf(s, "r%d%n", &r, &u) == 1 && !s[u] ? r : -1; }
static bool xdig(char c) { return c >= '0' && c <= '9'; }
static bool xword(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c == '_' || xdig(c); }
// The registers an expression reads (r<N> words, at most max): the count, or -1 if it reads anything else by name (a
// local, a function, an input...), or more than max registers. Numbers (0x1Fu, 3u, 1.5) are skipped whole.
static int xexpr_regs(const char *e, int *regs, int max) {
    int n = 0;
    for (const char *p = e; *p;) {
        if (xdig(*p) || (*p == '.' && xdig(p[1]))) {
            while (xword(*p) || *p == '.') p++;
            continue;
        }
        if (!xword(*p) || xdig(*p)) { p++; continue; }
        const char *w = p;
        while (xword(*p)) p++;
        if (*w != 'r' || p - w < 2) return -1;
        int r = 0;
        for (const char *d = w + 1; d < p; d++) {
            if (!xdig(*d)) return -1;
            r = r * 10 + (*d - '0');
        }
        if (n == max) return -1;
        regs[n++] = r;
    }
    return n;
}
static bool xexpr_reads(const char *e, int r) {  // (false only when e reads registers alone, r not among them)
    int regs[8], n = xexpr_regs(e, regs, 8);
    if (n < 0) return true;
    for (int i = 0; i < n; i++) if (regs[i] == r) return true;
    return false;
}
static bool imm16(const char *s, unsigned *v) { int u = 0; return sscanf(s, "0x%xu%n", v, &u) == 1 && !s[u] && *v < 0x10000; }
static char *xmad_fuse(const char *src) {
    static int on = -1;
    if (on < 0) { const char *e = getenv("LARECOMP_VK_XMAD_FUSE"); on = e ? atoi(e) != 0 : 1; }
    if (!on || !strstr(src, "{ uint xa = (")) return NULL;
    Sb b = {0};
    int nf = 0;
    for (const char *q = src; *q;) {
        XBlk k1, k2, k3;
        if (q[0] == ' ' && xblk_parse(q, &k1) && !k1.sign && !k1.psl && !k1.mrg && !k1.ext && !k1.wcc && k1.cc_full &&
            k1.sa == 0 && k1.sb == 0 && k1.dst >= 0 && xblk_parse(k1.end, &k2) && !k2.sign && !k2.ext && !k2.wcc) {
            int rA = reg_of(k1.A);
            unsigned iv;
            // 2 blocks, immediate B
            if (rA >= 0 && imm16(k1.B, &iv) && !strcmp(k2.A, k1.A) && !strcmp(k2.B, k1.B) && k2.sa == 16 && k2.sb == 0 &&
                k2.psl && !k2.mrg && k2.cc_full && reg_of(k2.C) == k1.dst && k2.dst >= 0 && k1.dst != rA &&
                !xexpr_reads(k1.C, k1.dst)) {  // (C read after the first block wrote k1.dst: it must not read it)
                char t[256];
                sb_put(&b, k1.at, (size_t)(k1.end - k1.at));
                snprintf(t, sizeof t, "    r%d = ((r%d * 0x%xu) + %s);\n", k2.dst, rA, iv, k1.C);
                sb_str(&b, t);
                q = k2.end; nf++;
                continue;
            }
            // 3 blocks, register B
            int rB = reg_of(k1.B);
            if (rA >= 0 && rB >= 0 && !strcmp(k2.A, k1.A) && !strcmp(k2.B, k1.B) && k2.sa == 0 && k2.sb == 16 && !k2.psl &&
                k2.mrg && k2.cc_full && !strcmp(k2.C, "0u") && k2.dst >= 0 && k1.dst != rA && k1.dst != rB &&
                xblk_parse(k2.end, &k3) && !k3.sign && !k3.ext && !k3.wcc && !k3.mrg && k3.psl && k3.cc_cbcc &&
                !strcmp(k3.A, k1.A) && k3.sa == 16 && reg_of(k3.B) == k2.dst && k3.sb == 16 && reg_of(k3.xbu) == k2.dst &&
                reg_of(k3.cbcc_reg) == k1.dst && k2.dst != rA && k2.dst != k1.dst && k3.dst >= 0) {
                char t[256];
                snprintf(t, sizeof t, "    uint xmf%d_ = (r%d * r%d) + %s;\n", nf, rA, rB, k1.C);
                sb_str(&b, t);
                sb_put(&b, k1.at, (size_t)(k2.end - k1.at));
                snprintf(t, sizeof t, "    r%d = xmf%d_;\n", k3.dst, nf);
                sb_str(&b, t);
                q = k3.end; nf++;
                continue;
            }
        }
        // the high half of a 2-block chain whose low half came earlier, straight-line code in between that leaves its
        // operands and the low half's result alone
        if (q[0] == ' ' && xblk_parse(q, &k2) && !k2.sign && !k2.ext && !k2.wcc && !k2.mrg && k2.psl && k2.sa == 16 &&
            k2.sb == 0 && k2.cc_full && k2.dst >= 0) {
            unsigned iv;
            int rA = reg_of(k2.A), rT = reg_of(k2.C);
            if (rA >= 0 && rT >= 0 && imm16(k2.B, &iv)) {
                char pat[96];
                snprintf(pat, sizeof pat, "    { uint xa = (r%d >> 0) & 0xFFFFu; uint xb = (%s >> 0) & 0xFFFFu;", rA, k2.B);
                const char *lo = NULL;
                for (const char *z = q - 1; z >= src && q - z < 4000; z--)
                    if (*z == ' ' && !strncmp(z, pat, strlen(pat))) { lo = z; break; }
                if (lo && xblk_parse(lo, &k1) && !k1.sign && !k1.psl && !k1.mrg && !k1.ext && !k1.wcc && k1.cc_full &&
                    k1.dst == rT && k1.end <= q) {
                    // (C read here, after the low half wrote rT and the code in between ran: registers only, none
                    // of them rT nor written in between)
                    int rcs[8], nc = xexpr_regs(k1.C, rcs, 8);
                    bool ok = nc >= 0 && !xexpr_reads(k1.C, rT) && rA != rT;
                    char pa[16], pt[16], pc[8][16];
                    snprintf(pa, sizeof pa, "r%d = ", rA); snprintf(pt, sizeof pt, "r%d = ", rT);
                    for (int i = 0; i < nc; i++) snprintf(pc[i], sizeof pc[i], "r%d = ", rcs[i]);
                    static const char *const kw[] = {"if (", "for (", "while", "else", "case ", "default:", "break;",
                                                     "continue;", "return", "do {", "switch", "discard", "#"};
                    int dep = 0;
                    for (const char *z = k1.end; z < q && ok; z++) {
                        if (*z == '{') dep++;
                        else if (*z == '}' && --dep < 0) ok = false;
                        if ((z[-1] == ' ' || z[-1] == '\n' || z[-1] == '{' || z[-1] == ';') &&
                            (!strncmp(z, pa, strlen(pa)) || !strncmp(z, pt, strlen(pt))))
                            ok = false;
                        for (int i = 0; i < nc && ok; i++)
                            if ((z[-1] == ' ' || z[-1] == '\n' || z[-1] == '{' || z[-1] == ';') && !strncmp(z, pc[i], strlen(pc[i])))
                                ok = false;
                        for (size_t k = 0; k < sizeof kw / sizeof kw[0] && ok; k++) if (!strncmp(z, kw[k], strlen(kw[k]))) ok = false;
                    }
                    if (ok && dep == 0) {
                        char t[256];
                        snprintf(t, sizeof t, "    r%d = ((r%d * 0x%xu) + %s);\n", k2.dst, rA, iv, k1.C);
                        sb_str(&b, t);
                        q = k2.end; nf++;
                        continue;
                    }
                }
            }
        }
        sb_put(&b, q, 1); q++;
    }
    if (!nf) { free(b.p); return NULL; }
    static int nlog;
    if (nlog++ < 3) LOG("[shader] XMAD chains fused into 32-bit multiplies (%d in this shader)\n", nf);
    return b.p;
}

static uint32_t *glsl_to_spirv(const char *src, int stage, const char *name, size_t *nwords);
// (Adreno 5xx: vk_cbr_select) the GLSL rewritten for its driver before SPIR-V
uint32_t *vk_glsl_to_spirv(const char *src, int stage, const char *name, size_t *nwords) {
    if (!vk_cbr_select()) return glsl_to_spirv(src, stage, name, nwords);
    char *f = NULL;
    if (stage == STAGE_VERTEX || stage == STAGE_FRAGMENT) f = xmad_fuse(src);
    char *a = adreno5_rewrite(f ? f : src, stage);
    uint32_t *res = glsl_to_spirv(a ? a : f ? f : src, stage, name, nwords);
    free(a);
    free(f);
    return res;
}
static uint32_t *glsl_to_spirv(const char *src, int stage, const char *name, size_t *nwords) {
#else
uint32_t *vk_glsl_to_spirv(const char *src, int stage, const char *name, size_t *nwords) {
#endif
    bool optimized = getenv("LARECOMP_VK_OPT") != NULL;
#ifdef __ANDROID__
    uint64_t h = vk_shader_source_hash(src, stage, optimized);
    uint32_t api = g_vk.api ? g_vk.api : VK_API_VERSION_1_3;  // (0: no device yet - as 1.3)
    if (api < VK_API_VERSION_1_3) h ^= (uint64_t)api << 32;  // (older SPIR-V for a device below 1.3, below)
#else
    uint64_t h = src_hash(src, stage);
#endif
    bool nocache = getenv("LARECOMP_VK_NO_SPIRV_CACHE") != NULL;
    uint32_t *out = nocache ? NULL : cache_load(h, nwords);
    if (out) return out;
    static __thread shaderc_compiler_t comp;
    if (!comp) comp = shaderc_compiler_initialize();
    shaderc_compile_options_t o = shaderc_compile_options_initialize();
#ifdef __ANDROID__  // (SPIR-V 1.6 for 1.3; 1.5 / 1.3 / 1.0 for a device below it, device.c COMPAT_EXT)
    shaderc_compile_options_set_target_env(o, shaderc_target_env_vulkan,
                                           api >= VK_API_VERSION_1_3 ? shaderc_env_version_vulkan_1_3
                                           : api >= VK_API_VERSION_1_2 ? shaderc_env_version_vulkan_1_2
                                           : api >= VK_API_VERSION_1_1 ? shaderc_env_version_vulkan_1_1
                                                                       : shaderc_env_version_vulkan_1_0);
#else
    shaderc_compile_options_set_target_env(o, shaderc_target_env_vulkan, shaderc_env_version_vulkan_1_3);
#endif
    shaderc_compile_options_set_optimization_level(o, optimized ? shaderc_optimization_level_performance
                                                                                  : shaderc_optimization_level_zero);
#ifdef __ANDROID__
    uint64_t fpcr = vk_fp_host("shaderc");  // (its optimizer folds constants in the thread's FP mode)
#endif
    shaderc_compilation_result_t r = shaderc_compile_into_spv(comp, src, strlen(src), kind_of(stage), name, "main", o);
#ifdef __ANDROID__
    vk_fp_put(fpcr);
#endif
    shaderc_compile_options_release(o);
    if (shaderc_result_get_compilation_status(r) != shaderc_compilation_status_success) {
        static int nlog;
        if (nlog++ < 20) LOG("[shader] %s: GLSL compile failed:\n%s\n%s\n", name, shaderc_result_get_error_message(r), src);
    } else {
        size_t n = shaderc_result_get_length(r);
        out = malloc(n);
        memcpy(out, shaderc_result_get_bytes(r), n);
        *nwords = n / 4;
        if (stage == STAGE_VERTEX) out = no_contraction(out, nwords);
        if (!nocache) cache_store(h, out, *nwords);
    }
    shaderc_result_release(r);
    return out;
}

VkShaderModule vk_module(const uint32_t *spv, size_t nwords) {
    VkShaderModuleCreateInfo ci = {.sType = VK_STRUCTURE_TYPE_SHADER_MODULE_CREATE_INFO, .codeSize = nwords * 4, .pCode = spv};
    VkShaderModule m;
    VkResult result = vkCreateShaderModule(g_vk.dev, &ci, NULL, &m);
    if (result != VK_SUCCESS) LOG("[shader] vkCreateShaderModule failed: %d (%zu words)\n", result, nwords);
    return result == VK_SUCCESS ? m : VK_NULL_HANDLE;
}

VkShaderModule vk_compile_glsl(const char *src, int stage, const char *name) {
    size_t n;
    uint32_t *spv = vk_glsl_to_spirv(src, stage, name, &n);
    if (!spv) return VK_NULL_HANDLE;
    VkShaderModule m = vk_module(spv, n);
    free(spv);
    return m;
}

// ================================================================== reflection
// Just enough SPIR-V parsing to list the descriptor bindings a module declares (set, binding, type).
enum { OP_TYPE_IMAGE = 25, OP_TYPE_SAMPLER = 26, OP_TYPE_SAMPLED_IMAGE = 27, OP_TYPE_ARRAY = 28, OP_TYPE_RUNTIME_ARRAY = 29,
       OP_TYPE_STRUCT = 30, OP_TYPE_POINTER = 32, OP_VARIABLE = 59, OP_DECORATE = 71 };
enum { DEC_BLOCK = 2, DEC_BUFFER_BLOCK = 3, DEC_BINDING = 33, DEC_SET = 34 };
enum { SC_UNIFORM_CONSTANT = 0, SC_UNIFORM = 2, SC_STORAGE_BUFFER = 12 };

int vk_reflect(const uint32_t *spv, size_t n, VkBindingInfo *out, int max) {
    if (n < 5 || spv[0] != 0x07230203) return 0;
    uint32_t bound = spv[3];
    int32_t *binding = malloc(bound * sizeof *binding), *set = malloc(bound * sizeof *set);
    uint8_t *flags = calloc(bound, 1);    // 1 Block, 2 BufferBlock
    uint32_t *op = calloc(bound, sizeof *op), *ref = calloc(bound, sizeof *ref), *sc = calloc(bound, sizeof *sc);
    for (uint32_t i = 0; i < bound; i++) binding[i] = set[i] = -1;
    for (size_t i = 5; i < n;) {
        uint32_t wc = spv[i] >> 16, o = spv[i] & 0xFFFF;
        if (!wc) break;
        const uint32_t *w = spv + i;
        if (o == OP_DECORATE && wc >= 3 && w[1] < bound) {
            if (w[2] == DEC_BINDING && wc >= 4) binding[w[1]] = (int32_t)w[3];
            else if (w[2] == DEC_SET && wc >= 4) set[w[1]] = (int32_t)w[3];
            else if (w[2] == DEC_BLOCK) flags[w[1]] |= 1;
            else if (w[2] == DEC_BUFFER_BLOCK) flags[w[1]] |= 2;
        } else if ((o == OP_TYPE_IMAGE || o == OP_TYPE_SAMPLER || o == OP_TYPE_SAMPLED_IMAGE || o == OP_TYPE_STRUCT) && wc >= 2 && w[1] < bound) {
            op[w[1]] = o;
        } else if ((o == OP_TYPE_ARRAY || o == OP_TYPE_RUNTIME_ARRAY) && wc >= 3 && w[1] < bound) {
            op[w[1]] = o;
            ref[w[1]] = w[2];
        } else if (o == OP_TYPE_POINTER && wc >= 4 && w[1] < bound) {
            op[w[1]] = o;
            sc[w[1]] = w[2];
            ref[w[1]] = w[3];
        } else if (o == OP_VARIABLE && wc >= 4 && w[2] < bound && w[1] < bound) {
            op[w[2]] = o;
            ref[w[2]] = w[1];  // pointer type
            sc[w[2]] = w[3];
        }
        i += wc;
    }
    int cnt = 0;
    for (uint32_t id = 0; id < bound && cnt < max; id++) {
        if (op[id] != OP_VARIABLE || binding[id] < 0) continue;
        uint32_t t = ref[ref[id]];  // pointee
        while (t < bound && (op[t] == OP_TYPE_ARRAY || op[t] == OP_TYPE_RUNTIME_ARRAY)) t = ref[t];
        VkDescriptorType dt;
        if (t >= bound) continue;
        if (op[t] == OP_TYPE_SAMPLED_IMAGE) dt = VK_DESCRIPTOR_TYPE_COMBINED_IMAGE_SAMPLER;
        else if (op[t] == OP_TYPE_IMAGE) dt = VK_DESCRIPTOR_TYPE_SAMPLED_IMAGE;
        else if (op[t] == OP_TYPE_SAMPLER) dt = VK_DESCRIPTOR_TYPE_SAMPLER;
        else if (op[t] == OP_TYPE_STRUCT && (sc[id] == SC_STORAGE_BUFFER || (flags[t] & 2))) dt = VK_DESCRIPTOR_TYPE_STORAGE_BUFFER;
        else if (op[t] == OP_TYPE_STRUCT && sc[id] == SC_UNIFORM) dt = VK_DESCRIPTOR_TYPE_UNIFORM_BUFFER;
        else continue;
        out[cnt++] = (VkBindingInfo){(uint32_t)(set[id] < 0 ? 0 : set[id]), (uint32_t)binding[id], dt};
    }
    free(binding); free(set); free(flags); free(op); free(ref); free(sc);
    return cnt;
}

VkDescriptorSetLayout vk_set_layout(const VkBindingInfo *b, int n, uint32_t set, VkShaderStageFlags stages) {
    VkDescriptorSetLayoutBinding lb[96];
    uint32_t k = 0;
    for (int i = 0; i < n && k < 96; i++)
        if (b[i].set == set) lb[k++] = (VkDescriptorSetLayoutBinding){b[i].binding, b[i].type, 1, stages, NULL};
    VkDescriptorSetLayoutCreateInfo ci = {.sType = VK_STRUCTURE_TYPE_DESCRIPTOR_SET_LAYOUT_CREATE_INFO, .bindingCount = k, .pBindings = lb};
    VkDescriptorSetLayout l;
    VK_CHECK(vkCreateDescriptorSetLayout(g_vk.dev, &ci, NULL, &l));
    return l;
}

// ================================================================== built-in shaders
static const char *builtin_src(const char *name, int *stage) {
#ifdef __ANDROID__
    // pv[0].z: 0 the picture as it is; > 0 the bars' backdrop (device.c bars_backdrop): a 4x4 box of taps spread wide
    // over the sampled strip (soft, no detail - a narrower spread left streaks), that much light. From
    // LASRecomp-Android-Plus (MIT), where it was 7x7: 49 taps a pixel over the bars cost a Mali-G57 frames (issue #2).
    if (!strcmp(name, "present.vert")) {
        *stage = STAGE_VERTEX;
        return "#version 450\n"
               "layout(push_constant) uniform P { vec4 a; vec4 crop; } pc;\n"
               "layout(location = 0) out vec2 uv;\n"
               "layout(location = 1) out vec2 fx;\n"
               "void main() {\n"
               "  vec2 p = vec2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2);\n"
               "  gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0);\n"
               "  vec2 u = vec2(p.x, pc.a.x > 0.5 ? 1.0 - p.y : p.y);\n"
               "  uv = pc.crop.xy + u * pc.crop.zw;\n"
               "  fx = vec2(pc.a.z, length(pc.crop.zw));\n"
               "}\n";
    }
    if (!strcmp(name, "present.frag")) {
        *stage = STAGE_FRAGMENT;
        return "#version 450\n"
               "layout(set = 0, binding = 0) uniform sampler2D t;\n"
               "layout(location = 0) in vec2 uv;\n"
               "layout(location = 1) in vec2 fx;\n"
               "layout(location = 0) out vec4 o;\n"
               "void main() {\n"
               "  if (fx.x <= 0.0) { o = vec4(texture(t, uv).rgb, 1.0); return; }\n"
               "  vec3 c = vec3(0.0);\n"
               "  float r = 0.16 * fx.y;\n"
               "  for (int j = 0; j < 4; j++)\n"
               "    for (int i = 0; i < 4; i++) c += textureLod(t, uv + (vec2(i, j) - 1.5) * (r / 1.5), 0.0).rgb;\n"
               "  o = vec4(c / 16.0 * fx.x, 1.0);\n"
               "}\n";
    }
    // Upscaler "Bicubic" (exec.c vk_present_draw, only when the image is scaled up to the window): Catmull-Rom
    // (B = 0, C = 0.5) over the 4x4 texels around uv, in 9 bilinear reads - each pair of middle texels shares one read
    // placed by their weights, so the sampler blends them (Sigg & Hadwiger, GPU Gems 2 ch. 20; written from the
    // formula). Its negative lobes overshoot at hard edges (a light rim around the HUD's text): the result is kept
    // inside the 2x2 texels around uv, so the edge stays steep and no halo is drawn.
    if (!strcmp(name, "present_bicubic.frag")) {
        *stage = STAGE_FRAGMENT;
        return "#version 450\n"
               "layout(set = 0, binding = 0) uniform sampler2D t;\n"
               "layout(location = 0) in vec2 uv;\n"
               "layout(location = 0) out vec4 o;\n"
               "vec3 rd(float x, float y) { return texture(t, vec2(x, y)).rgb; }\n"
               "void main() {\n"
               "  vec2 size = vec2(textureSize(t, 0)), inv = 1.0 / size;\n"
               "  vec2 p = uv * size - 0.5, c = floor(p), f = p - c;\n"
               "  vec2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));\n"
               "  vec2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);\n"
               "  vec2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));\n"
               "  vec2 w3 = f * f * (-0.5 + 0.5 * f);\n"
               "  vec2 w12 = w1 + w2;\n"  // (1 + f/2 - f^2/2: never 0)
               "  vec2 a = (c - 0.5) * inv, m = (c + 0.5 + w2 / w12) * inv, b = (c + 2.5) * inv;\n"
               "  vec3 r = (rd(a.x, a.y) * w0.x + rd(m.x, a.y) * w12.x + rd(b.x, a.y) * w3.x) * w0.y\n"
               "         + (rd(a.x, m.y) * w0.x + rd(m.x, m.y) * w12.x + rd(b.x, m.y) * w3.x) * w12.y\n"
               "         + (rd(a.x, b.y) * w0.x + rd(m.x, b.y) * w12.x + rd(b.x, b.y) * w3.x) * w3.y;\n"
               "  ivec2 i = ivec2(c), hi = ivec2(size) - 1;\n"
               "  vec3 t00 = texelFetch(t, clamp(i, ivec2(0), hi), 0).rgb;\n"
               "  vec3 t10 = texelFetch(t, clamp(i + ivec2(1, 0), ivec2(0), hi), 0).rgb;\n"
               "  vec3 t01 = texelFetch(t, clamp(i + ivec2(0, 1), ivec2(0), hi), 0).rgb;\n"
               "  vec3 t11 = texelFetch(t, clamp(i + ivec2(1, 1), ivec2(0), hi), 0).rgb;\n"
               "  o = vec4(clamp(r, min(min(t00, t10), min(t01, t11)), max(max(t00, t10), max(t01, t11))), 1.0);\n"
               "}\n";
    }
#endif
    if (!strcmp(name, "present.vert")) {
        *stage = STAGE_VERTEX;
        // pv[0].x: flip (lower-left origin), pv[1]: uv crop (origin, size). Fullscreen triangle; Vulkan NDC y points down.
        return "#version 450\n"
               "layout(push_constant) uniform P { vec4 a; vec4 crop; } pc;\n"
               "layout(location = 0) out vec2 uv;\n"
               "void main() {\n"
               "  vec2 p = vec2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2);\n"
               "  gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0);\n"
               "  vec2 u = vec2(p.x, pc.a.x > 0.5 ? 1.0 - p.y : p.y);\n"
               "  uv = pc.crop.xy + u * pc.crop.zw;\n"
               "}\n";
    }
    if (!strcmp(name, "present.frag")) {
        *stage = STAGE_FRAGMENT;
        return "#version 450\n"
               "layout(set = 0, binding = 0) uniform sampler2D t;\n"
               "layout(location = 0) in vec2 uv;\n"
               "layout(location = 0) out vec4 o;\n"
               "void main() { o = vec4(texture(t, uv).rgb, 1.0); }\n";
    }
    // ---- post passes before the present (Video tab "Anti-aliasing" / "Upscaler"): exec.c vk_present_draw.
    // Each draws a fullscreen triangle into an image the size of its output; push constants: two vec4.
    if (!strcmp(name, "post.vert")) {
        *stage = STAGE_VERTEX;
        return "#version 450\n"
               "void main() {\n"
               "  vec2 p = vec2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2);\n"
               "  gl_Position = vec4(p * 2.0 - 1.0, 0.0, 1.0);\n"
               "}\n";
    }
    // SMAA 1x (third_party/smaa, runtime/nvn/smaa_data.c): the reference SMAA.hlsl in its GLSL mode, High preset,
    // with an entry point per pass. a = SMAA_RT_METRICS (1 / size, size). The vertex-stage offset helpers run per
    // pixel here. Luma edges (t0 = colour) -> blending weights (t0 = edges, t1 = area, t2 = search) -> neighbourhood
    // blending (t0 = colour, t1 = weights). Vulkan's texture origin is top-left, as SMAA expects (no flips).
    if (!strncmp(name, "smaa_", 5)) {
        *stage = STAGE_FRAGMENT;
        static char *src[3];
        int k = !strcmp(name, "smaa_edge.frag") ? 0 : !strcmp(name, "smaa_weight.frag") ? 1 : !strcmp(name, "smaa_blend.frag") ? 2 : -1;
        if (k < 0) return NULL;
        if (!src[k]) {
            extern const char smaa_hlsl_src[];
            static const char *head =
                "#version 450\n"
                "layout(push_constant) uniform P { vec4 a; vec4 b; } pc;\n"
                "#define SMAA_RT_METRICS pc.a\n"
                "#define SMAA_GLSL_4\n"
                "#define SMAA_PRESET_HIGH\n";
            static const char *mains[3] = {
                "layout(set = 0, binding = 0) uniform sampler2D t0;\n"
                "layout(location = 0) out vec4 o;\n"
                "void main() {\n"
                "  vec2 uv = gl_FragCoord.xy * SMAA_RT_METRICS.xy;\n"
                "  vec4 off[3];\n"
                "  SMAAEdgeDetectionVS(uv, off);\n"
                "  o = vec4(SMAALumaEdgeDetectionPS(uv, off, t0), 0.0, 0.0);\n"
                "}\n",
                "layout(set = 0, binding = 0) uniform sampler2D t0;\n"
                "layout(set = 0, binding = 1) uniform sampler2D t1;\n"
                "layout(set = 0, binding = 2) uniform sampler2D t2;\n"
                "layout(location = 0) out vec4 o;\n"
                "void main() {\n"
                "  vec2 uv = gl_FragCoord.xy * SMAA_RT_METRICS.xy, pix;\n"
                "  vec4 off[3];\n"
                "  SMAABlendingWeightCalculationVS(uv, pix, off);\n"
                "  o = SMAABlendingWeightCalculationPS(uv, pix, off, t0, t1, t2, vec4(0.0));\n"
                "}\n",
                "layout(set = 0, binding = 0) uniform sampler2D t0;\n"
                "layout(set = 0, binding = 1) uniform sampler2D t1;\n"
                "layout(location = 0) out vec4 o;\n"
                "void main() {\n"
                "  vec2 uv = gl_FragCoord.xy * SMAA_RT_METRICS.xy;\n"
                "  vec4 off;\n"
                "  SMAANeighborhoodBlendingVS(uv, off);\n"
                "  o = vec4(SMAANeighborhoodBlendingPS(uv, off, t0, t1).rgb, 1.0);\n"
                "}\n"};
            size_t n = strlen(head) + strlen(smaa_hlsl_src) + strlen(mains[k]) + 1;
            src[k] = malloc(n);
            snprintf(src[k], n, "%s%s%s", head, smaa_hlsl_src, mains[k]);
        }
        return src[k];
    }
    // AMD FidelityFX Super Resolution 1 (MIT), EASU: edge-adaptive upscale. a = (in / out scale xy, offset zw),
    // b.xy = input size. 12 taps around the source pixel, direction / edge length from luma, Lanczos-2-like
    // weights stretched along the edge, clamped to the nearest 4 (no ringing).
    if (!strcmp(name, "easu.frag")) {
        *stage = STAGE_FRAGMENT;
        return "#version 450\n"
               "layout(set = 0, binding = 0) uniform sampler2D t;\n"
               "layout(push_constant) uniform P { vec4 a; vec4 b; } pc;\n"
               "layout(location = 0) out vec4 o;\n"
               "vec3 tap(ivec2 p) { return texelFetch(t, clamp(p, ivec2(0), ivec2(pc.b.xy) - 1), 0).rgb; }\n"
               "float lum(vec3 c) { return c.g + 0.5 * (c.r + c.b); }\n"
               "void setf(inout vec2 dir, inout float len, float w, float lA, float lB, float lC, float lD, float lE) {\n"
               "  float dx = lD - lB, dy = lE - lA;\n"
               "  float lx = clamp(abs(dx) / max(max(abs(lD - lC), abs(lC - lB)), 1.0 / 65536.0), 0.0, 1.0);\n"
               "  float ly = clamp(abs(dy) / max(max(abs(lE - lC), abs(lC - lA)), 1.0 / 65536.0), 0.0, 1.0);\n"
               "  dir += vec2(dx, dy) * w;\n"
               "  len += (lx * lx + ly * ly) * w;\n"
               "}\n"
               "void tapf(inout vec3 ac, inout float aw, vec2 off, vec2 dir, vec2 len2, float lob, float clp, vec3 c) {\n"
               "  vec2 v = vec2(dot(off, dir), dot(off, vec2(-dir.y, dir.x))) * len2;\n"
               "  float d2 = min(dot(v, v), clp);\n"
               "  float wb = 0.4 * d2 - 1.0, wa = lob * d2 - 1.0;\n"
               "  wb *= wb; wa *= wa;\n"
               "  float w = (1.5625 * wb - 0.5625) * wa;\n"
               "  ac += c * w; aw += w;\n"
               "}\n"
               "void main() {\n"
               "  vec2 pp = floor(gl_FragCoord.xy) * pc.a.xy + pc.a.zw;\n"
               "  vec2 fpf = floor(pp); pp -= fpf;\n"
               "  ivec2 fp = ivec2(fpf);\n"
               "  //    b c\n"
               "  //  e f g h\n"
               "  //  i j k l\n"
               "  //    n o\n"
               "  vec3 bC = tap(fp + ivec2(0, -1)), cC = tap(fp + ivec2(1, -1));\n"
               "  vec3 eC = tap(fp + ivec2(-1, 0)), fC = tap(fp), gC = tap(fp + ivec2(1, 0)), hC = tap(fp + ivec2(2, 0));\n"
               "  vec3 iC = tap(fp + ivec2(-1, 1)), jC = tap(fp + ivec2(0, 1)), kC = tap(fp + ivec2(1, 1)), lC = tap(fp + ivec2(2, 1));\n"
               "  vec3 nC = tap(fp + ivec2(0, 2)), oC = tap(fp + ivec2(1, 2));\n"
               "  float bL = lum(bC), cL = lum(cC), eL = lum(eC), fL = lum(fC), gL = lum(gC), hL = lum(hC);\n"
               "  float iL = lum(iC), jL = lum(jC), kL = lum(kC), lL = lum(lC), nL = lum(nC), oL = lum(oC);\n"
               "  vec2 dir = vec2(0.0);\n"
               "  float len = 0.0;\n"
               "  setf(dir, len, (1.0 - pp.x) * (1.0 - pp.y), bL, eL, fL, gL, jL);\n"
               "  setf(dir, len, pp.x * (1.0 - pp.y), cL, fL, gL, hL, kL);\n"
               "  setf(dir, len, (1.0 - pp.x) * pp.y, fL, iL, jL, kL, nL);\n"
               "  setf(dir, len, pp.x * pp.y, gL, jL, kL, lL, oL);\n"
               "  float dr = dot(dir, dir);\n"
               "  bool zro = dr < 1.0 / 32768.0;\n"
               "  dir = zro ? vec2(1.0, 0.0) : dir * inversesqrt(dr);\n"
               "  len = len * 0.5; len *= len;\n"
               "  float stretch = dot(dir, dir) / max(abs(dir.x), abs(dir.y));\n"
               "  vec2 len2 = vec2(1.0 + (stretch - 1.0) * len, 1.0 - 0.5 * len);\n"
               "  float lob = 0.5 - 0.29 * len, clp = 1.0 / lob;\n"
               "  vec3 mn = min(min(fC, gC), min(jC, kC)), mx = max(max(fC, gC), max(jC, kC));\n"
               "  vec3 ac = vec3(0.0);\n"
               "  float aw = 0.0;\n"
               "  tapf(ac, aw, vec2(0.0, -1.0) - pp, dir, len2, lob, clp, bC);\n"
               "  tapf(ac, aw, vec2(1.0, -1.0) - pp, dir, len2, lob, clp, cC);\n"
               "  tapf(ac, aw, vec2(-1.0, 1.0) - pp, dir, len2, lob, clp, iC);\n"
               "  tapf(ac, aw, vec2(0.0, 1.0) - pp, dir, len2, lob, clp, jC);\n"
               "  tapf(ac, aw, vec2(0.0, 0.0) - pp, dir, len2, lob, clp, fC);\n"
               "  tapf(ac, aw, vec2(-1.0, 0.0) - pp, dir, len2, lob, clp, eC);\n"
               "  tapf(ac, aw, vec2(1.0, 1.0) - pp, dir, len2, lob, clp, kC);\n"
               "  tapf(ac, aw, vec2(2.0, 1.0) - pp, dir, len2, lob, clp, lC);\n"
               "  tapf(ac, aw, vec2(2.0, 0.0) - pp, dir, len2, lob, clp, hC);\n"
               "  tapf(ac, aw, vec2(1.0, 0.0) - pp, dir, len2, lob, clp, gC);\n"
               "  tapf(ac, aw, vec2(1.0, 2.0) - pp, dir, len2, lob, clp, oC);\n"
               "  tapf(ac, aw, vec2(0.0, 2.0) - pp, dir, len2, lob, clp, nC);\n"
               "  o = vec4(min(mx, max(mn, ac / aw)), 1.0);\n"
               "}\n";
    }
    // FSR 1 RCAS: contrast-adaptive sharpening of the EASU output (same size). a.x = sharpness (exp2(-stops)),
    // b.xy = image size. The lobe is limited so the result stays inside the neighbours' range; noise is damped.
    if (!strcmp(name, "rcas.frag")) {
        *stage = STAGE_FRAGMENT;
        return "#version 450\n"
               "layout(set = 0, binding = 0) uniform sampler2D t;\n"
               "layout(push_constant) uniform P { vec4 a; vec4 b; } pc;\n"
               "layout(location = 0) out vec4 o;\n"
               "vec3 tap(ivec2 p) { return texelFetch(t, clamp(p, ivec2(0), ivec2(pc.b.xy) - 1), 0).rgb; }\n"
               "float lum(vec3 c) { return c.g + 0.5 * (c.r + c.b); }\n"
               "void main() {\n"
               "  ivec2 ip = ivec2(gl_FragCoord.xy);\n"
               "  //    b\n"
               "  //  d e f\n"
               "  //    h\n"
               "  vec3 b = tap(ip + ivec2(0, -1)), d = tap(ip + ivec2(-1, 0)), e = tap(ip), f = tap(ip + ivec2(1, 0)), h = tap(ip + ivec2(0, 1));\n"
               "  float bL = lum(b), dL = lum(d), eL = lum(e), fL = lum(f), hL = lum(h);\n"
               "  float nz = 0.25 * (bL + dL + fL + hL) - eL;\n"
               "  float rng = max(max(max(bL, dL), max(eL, fL)), hL) - min(min(min(bL, dL), min(eL, fL)), hL);\n"
               "  nz = 1.0 - 0.5 * clamp(abs(nz) / max(rng, 1.0 / 65536.0), 0.0, 1.0);\n"
               "  vec3 mn4 = min(min(b, d), min(f, h)), mx4 = max(max(b, d), max(f, h));\n"
               "  vec3 hitMin = min(mn4, e) / max(4.0 * mx4, vec3(1.0 / 65536.0));\n"
               "  vec3 hitMax = (1.0 - max(mx4, e)) / min(4.0 * mn4 - 4.0, vec3(-1.0 / 65536.0));\n"
               "  vec3 lobeRGB = max(-hitMin, hitMax);\n"
               "  float lobe = max(-(0.25 - 1.0 / 16.0), min(max(lobeRGB.r, max(lobeRGB.g, lobeRGB.b)), 0.0)) * pc.a.x * nz;\n"
               "  o = vec4((lobe * (b + d + f + h) + e) / (4.0 * lobe + 1.0), 1.0);\n"
               "}\n";
    }
    // Qualcomm Snapdragon Game Super Resolution 1 (BSD-3-Clause, third_party/sgsr/LICENSE; SnapdragonStudios/
    // snapdragon-gsr sgsr/v1/include/glsl/sgsr1_shader_mobile.frag at d926f074, RGBA mode: green as luma, no edge
    // direction): a single-pass edge-adaptive upscale, Lanczos-2-like weights over 12 taps where the green channel has
    // an edge, the bilinear sample elsewhere. a = (1 / input size, input size) - its ViewportInfo; b.xy = output size.
    // Its four textureGather()s are fetched as texels instead (the same 2x2 footprints): a gather-based shader hard-reset
    // a phone in LASRecomp-Android-Plus's frame generation.
    if (!strcmp(name, "sgsr1.frag")) {
        *stage = STAGE_FRAGMENT;
        return "#version 450\n"
               "layout(set = 0, binding = 0) uniform sampler2D t;\n"
               "layout(push_constant) uniform P { vec4 a; vec4 b; } pc;\n"
               "layout(location = 0) out vec4 o;\n"
               "float fastLanczos2(float x) { float wA = x - 4.0; float wB = x * wA - wA; wA *= wA; return wB * wA; }\n"
               "vec2 weightY(float dx, float dy, float c, float std) {\n"
               "  float x = (dx * dx + dy * dy) * 0.55 + clamp(abs(c) * std, 0.0, 1.0);\n"
               "  float w = fastLanczos2(x);\n"
               "  return vec2(w, w * c);\n"
               "}\n"
               "float G(ivec2 p) { return texelFetch(t, clamp(p, ivec2(0), ivec2(pc.a.zw) - 1), 0).g; }\n"
               // textureGather(t, p / size, 1) at the texel corner p: the four texels around it, in gather order
               "vec4 gatherG(ivec2 p) { return vec4(G(p + ivec2(-1, 0)), G(p), G(p + ivec2(0, -1)), G(p + ivec2(-1, -1))); }\n"
               "void main() {\n"
               "  vec2 uv = gl_FragCoord.xy / pc.b.xy;\n"
               "  vec4 color = vec4(textureLod(t, uv, 0.0).rgb, 0.0);\n"
               "  vec2 imgCoord = uv * pc.a.zw + vec2(-0.5, 0.5);\n"
               "  vec2 imgCoordPixel = floor(imgCoord);\n"
               "  ivec2 coord = ivec2(imgCoordPixel);\n"
               "  vec2 pl = imgCoord - imgCoordPixel;\n"
               "  vec4 left = gatherG(coord);\n"
               "  float edgeVote = abs(left.z - left.y) + abs(color.y - left.y) + abs(color.y - left.z);\n"
               "  if (edgeVote > 8.0 / 255.0) {\n"
               "    coord.x += 1;\n"
               "    vec4 right = gatherG(coord + ivec2(1, 0));\n"
               "    vec4 upDown;\n"
               "    upDown.xy = gatherG(coord + ivec2(0, -1)).wz;\n"
               "    upDown.zw = gatherG(coord + ivec2(0, 1)).yx;\n"
               "    float mean = (left.y + left.z + right.x + right.w) * 0.25;\n"
               "    left -= mean; right -= mean; upDown -= mean;\n"
               "    color.w = color.y - mean;\n"
               "    float sum = abs(left.x) + abs(left.y) + abs(left.z) + abs(left.w) + abs(right.x) + abs(right.y) +\n"
               "                abs(right.z) + abs(right.w) + abs(upDown.x) + abs(upDown.y) + abs(upDown.z) + abs(upDown.w);\n"
               "    float sumMean = 1.014185e+01 / sum;\n"
               "    float std = sumMean * sumMean;\n"
               "    vec2 aWY = weightY(pl.x, pl.y + 1.0, upDown.x, std);\n"
               "    aWY += weightY(pl.x - 1.0, pl.y + 1.0, upDown.y, std);\n"
               "    aWY += weightY(pl.x - 1.0, pl.y - 2.0, upDown.z, std);\n"
               "    aWY += weightY(pl.x, pl.y - 2.0, upDown.w, std);\n"
               "    aWY += weightY(pl.x + 1.0, pl.y - 1.0, left.x, std);\n"
               "    aWY += weightY(pl.x, pl.y - 1.0, left.y, std);\n"
               "    aWY += weightY(pl.x, pl.y, left.z, std);\n"
               "    aWY += weightY(pl.x + 1.0, pl.y, left.w, std);\n"
               "    aWY += weightY(pl.x - 1.0, pl.y - 1.0, right.x, std);\n"
               "    aWY += weightY(pl.x - 2.0, pl.y - 1.0, right.y, std);\n"
               "    aWY += weightY(pl.x - 2.0, pl.y, right.z, std);\n"
               "    aWY += weightY(pl.x - 1.0, pl.y, right.w, std);\n"
               "    float finalY = aWY.y / aWY.x;\n"
               "    float maxY = max(max(left.y, left.z), max(right.x, right.w));\n"
               "    float minY = min(min(left.y, left.z), min(right.x, right.w));\n"
               "    float deltaY = clamp(2.0 * finalY, minY, maxY) - color.w;\n"  // (EdgeSharpness 2.0)
               "    deltaY = clamp(deltaY, -23.0 / 255.0, 23.0 / 255.0);\n"  // (smooth high contrast input)
               "    color.rgb = clamp(color.rgb + deltaY, 0.0, 1.0);\n"
               "  }\n"
               "  o = vec4(color.rgb, 1.0);\n"
               "}\n";
    }
    if (!strcmp(name, "clear.vert")) {
        *stage = STAGE_VERTEX;
        return "#version 450\n"
               "layout(push_constant) uniform P { vec4 c; vec4 d; } pc;\n"
               "void main() {\n"
               "  vec2 p = vec2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2);\n"
               "  gl_Position = vec4(p * 2.0 - 1.0, pc.d.x, 1.0);\n"
               "}\n";
    }
    // clear.frag.<f|i|u><index>: writes the push-constant colour to colour target <index>
    if (!strncmp(name, "clear.frag.", 11)) {
        *stage = STAGE_FRAGMENT;
        static __thread char buf[512];
        char k = name[11];
        int idx = atoi(name + 12);
        const char *ty = k == 'i' ? "ivec4" : k == 'u' ? "uvec4" : "vec4";
        const char *cv = k == 'i' ? "floatBitsToInt(pc.c)" : k == 'u' ? "floatBitsToUint(pc.c)" : "pc.c";
        snprintf(buf, sizeof buf,
                 "#version 450\n"
                 "layout(push_constant) uniform P { vec4 c; vec4 d; } pc;\n"
                 "layout(location = %d) out %s o;\n"
                 "void main() { o = %s; }\n", idx, ty, cv);
        return buf;
    }
    if (!strcmp(name, "clear.frag.none")) {
        *stage = STAGE_FRAGMENT;
        return "#version 450\nvoid main() {}\n";
    }
    return NULL;
}

VkShaderModule vk_builtin_shader(const char *name) {
    static struct { char name[32]; VkShaderModule m; } cache[64];
    static int n;
    for (int i = 0; i < n; i++) if (!strcmp(cache[i].name, name)) return cache[i].m;
    int stage = 0;
    const char *src = builtin_src(name, &stage);
    if (!src) FATAL("no built-in shader %s\n", name);
    VkShaderModule m = vk_compile_glsl(src, stage, name);
    if (!m) FATAL("built-in shader %s failed to compile\n", name);
    if (n < 64) { snprintf(cache[n].name, sizeof cache[n].name, "%s", name); cache[n++].m = m; }
    return m;
}
