// GLSL ES 3.00 right-shift rewriter for Apple TV HD (A8 / PowerVR GX6450, GitHub #31).
//
// On the A8 GPU, a bit test on `v >> (31 - s)` (with a run-time shift amount `s`, uint or int,
// scalar or vector, `>>` or `>>=`) miscompiles and evaluates false. Masking the shift amount
// with `& 31` (`& 31u` for unsigned) via typed `highp` overloads avoids the bug without changing
// any GLSL-defined result (shifts >= 32 are undefined in GLSL ES 3.00 §5.9).
//
// Only `#version 300 es` shaders containing a non-constant runtime `>>` / `>>=` are rewritten;
// all others return NULL so the caller passes the original source straight to GL.
#include "CouchGLShim.h"
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct {
    char *data;
    size_t len;
    size_t cap;
    bool oom;
} StrBuf;

static bool sb_reserve(StrBuf *b, size_t extra) {
    if (b->oom) return false;
    if (extra > SIZE_MAX - b->len - 1) { b->oom = true; return false; }
    size_t need = b->len + extra + 1;
    if (need <= b->cap) return true;
    size_t cap = b->cap ? b->cap : 256;
    while (cap < need) {
        if (cap > SIZE_MAX / 2) { cap = need; break; }
        cap *= 2;
    }
    char *grown = realloc(b->data, cap);
    if (!grown) { b->oom = true; return false; }
    b->data = grown;
    b->cap = cap;
    return true;
}

static void sb_append(StrBuf *b, const char *s, size_t n) {
    if (!n || !sb_reserve(b, n)) return;
    memcpy(b->data + b->len, s, n);
    b->len += n;
    b->data[b->len] = '\0';
}

static void sb_append_cstr(StrBuf *b, const char *s) {
    sb_append(b, s, strlen(s));
}

static inline bool is_hspace(char c) { return c == ' ' || c == '\t' || c == '\r'; }
static inline bool is_glsl_ws(char c) {
    return is_hspace(c) || c == '\n' || c == '\v' || c == '\f';
}
static inline bool is_ident_start(char c) {
    unsigned char u = (unsigned char)c;
    return isalpha(u) || u == '_';
}
static inline bool is_ident_char(char c) {
    unsigned char u = (unsigned char)c;
    return isalnum(u) || u == '_';
}

// Advance past a `/* ... */` comment starting at `i` (where s[i..i+1] == "/*"), counting newlines.
static size_t skip_block_comment(const char *s, size_t limit, size_t i, size_t *newlines) {
    i += 2;
    while (i < limit) {
        if (s[i] == '\n' && newlines) (*newlines)++;
        if (s[i] == '*' && i + 1 < limit && s[i + 1] == '/') return i + 2;
        i++;
    }
    return limit;
}

// Advance past a `// ...` comment starting at `i` (stops at '\n' or limit without consuming '\n').
static size_t skip_line_comment(const char *s, size_t limit, size_t i) {
    i += 2;
    while (i < limit && s[i] != '\n') i++;
    return i;
}

// Advance past a logical preprocessor line starting at `i` (the '#'), honoring `\` + `\r?\n`
// continuations and comments. Consumes the terminating '\n' if present and counts every '\n'.
static size_t skip_pp_line(const char *s, size_t limit, size_t i, size_t *newlines) {
    while (i < limit) {
        if (s[i] == '\\') {
            if (i + 1 < limit && s[i + 1] == '\n') {
                if (newlines) (*newlines)++;
                i += 2;
                continue;
            }
            if (i + 2 < limit && s[i + 1] == '\r' && s[i + 2] == '\n') {
                if (newlines) (*newlines)++;
                i += 3;
                continue;
            }
        }
        if (s[i] == '/' && i + 1 < limit && s[i + 1] == '*') {
            i = skip_block_comment(s, limit, i, newlines);
            continue;
        }
        if (s[i] == '/' && i + 1 < limit && s[i + 1] == '/') {
            i = skip_line_comment(s, limit, i);
            continue;
        }
        if (s[i] == '\n') {
            if (newlines) (*newlines)++;
            return i + 1;
        }
        i++;
    }
    return limit;
}

static bool kw_eq(const char *s, size_t len, const char *kw) {
    size_t klen = strlen(kw);
    return len == klen && memcmp(s, kw, klen) == 0;
}

static bool is_non_cond_pp_directive(const char *s, size_t limit, size_t hashPos) {
    size_t k = hashPos + 1;
    while (k < limit) {
        if (is_glsl_ws(s[k]) && s[k] != '\n') {
            k++;
            continue;
        }
        if (s[k] == '\\') {
            if (k + 1 < limit && s[k + 1] == '\n') { k += 2; continue; }
            if (k + 2 < limit && s[k + 1] == '\r' && s[k + 2] == '\n') { k += 3; continue; }
        }
        if (s[k] == '/' && k + 1 < limit && s[k + 1] == '*') {
            size_t nl = 0;
            size_t after = skip_block_comment(s, limit, k, &nl);
            if (nl != 0 || after < k + 4 || s[after - 2] != '*' || s[after - 1] != '/') return false;
            k = after;
            continue;
        }
        break;
    }
    size_t st = k;
    while (k < limit && is_ident_char(s[k])) k++;
    size_t len = k - st;
    return kw_eq(s + st, len, "line") || kw_eq(s + st, len, "pragma") ||
           kw_eq(s + st, len, "extension") || kw_eq(s + st, len, "define") ||
           kw_eq(s + st, len, "undef") || kw_eq(s + st, len, "version") ||
           kw_eq(s + st, len, "error");
}

// Advance past whitespace and comments (strictly bounded by `limit`).
static size_t skip_ws_and_comments(const char *s, size_t limit, size_t i) {
    while (i < limit) {
        char c = s[i];
        if (is_glsl_ws(c)) { i++; continue; }
        if (c == '/' && i + 1 < limit && s[i + 1] == '/') { i = skip_line_comment(s, limit, i); continue; }
        if (c == '/' && i + 1 < limit && s[i + 1] == '*') { i = skip_block_comment(s, limit, i, NULL); continue; }
        break;
    }
    return i;
}

// Advance past whitespace, comments, and standalone non-conditional preprocessor directive lines (`#...` at line start).
static size_t skip_ws_comments_and_pp(const char *s, size_t limit, size_t i, bool lineStart) {
    while (i < limit) {
        char c = s[i];
        if (is_glsl_ws(c)) {
            if (c == '\n') lineStart = true;
            i++;
            continue;
        }
        if (c == '/' && i + 1 < limit && s[i + 1] == '/') { i = skip_line_comment(s, limit, i); continue; }
        if (c == '/' && i + 1 < limit && s[i + 1] == '*') {
            size_t nl = 0;
            i = skip_block_comment(s, limit, i, &nl);
            if (nl) lineStart = true;
            continue;
        }
        if (lineStart && c == '#') {
            if (!is_non_cond_pp_directive(s, limit, i)) break;
            i = skip_pp_line(s, limit, i, NULL);
            lineStart = true;
            continue;
        }
        break;
    }
    return i;
}

static bool next_token_is_kw(const char *s, size_t limit, size_t pos, const char *kw) {
    size_t p = skip_ws_comments_and_pp(s, limit, pos, false);
    if (p >= limit || !is_ident_start(s[p])) return false;
    size_t st = p;
    while (p < limit && is_ident_char(s[p])) p++;
    return kw_eq(s + st, p - st, kw);
}

static bool is_int_ctor_kw(const char *s, size_t len) {
    static const char *const kIntTypes[] = {
        "int", "uint", "ivec2", "ivec3", "ivec4", "uvec2", "uvec3", "uvec4",
    };
    for (size_t i = 0; i < sizeof(kIntTypes) / sizeof(kIntTypes[0]); i++) {
        if (kw_eq(s, len, kIntTypes[i])) return true;
    }
    return false;
}

static bool is_builtin_type_kw(const char *s, size_t len) {
    static const char *const kTypes[] = {
        "int", "uint", "float", "bool",
        "vec2", "vec3", "vec4", "ivec2", "ivec3", "ivec4", "uvec2", "uvec3", "uvec4", "bvec2", "bvec3", "bvec4",
        "mat2", "mat3", "mat4", "mat2x2", "mat2x3", "mat2x4", "mat3x2", "mat3x3", "mat3x4", "mat4x2", "mat4x3", "mat4x4",
    };
    for (size_t i = 0; i < sizeof(kTypes) / sizeof(kTypes[0]); i++) {
        if (kw_eq(s, len, kTypes[i])) return true;
    }
    return false;
}

static bool is_decl_qualifier_kw(const char *s, size_t len) {
    static const char *const kQuals[] = {
        "const", "in", "out", "inout", "uniform", "highp", "mediump", "lowp", "flat", "smooth", "centroid",
    };
    for (size_t i = 0; i < sizeof(kQuals) / sizeof(kQuals[0]); i++) {
        if (kw_eq(s, len, kQuals[i])) return true;
    }
    return false;
}

static bool is_ctrl_kw(const char *s, size_t len) {
    static const char *const kCtrl[] = {
        "return", "case", "else", "do", "break", "continue", "discard", "if", "for", "while", "switch", "default",
    };
    for (size_t i = 0; i < sizeof(kCtrl) / sizeof(kCtrl[0]); i++) {
        if (kw_eq(s, len, kCtrl[i])) return true;
    }
    return false;
}

// Matches `#version 300 es` on the first line (GLSL ES 3.00 §3.3). On success sets `*afterLine`
// to the byte after the terminating '\n' and `*nextLine` to the 1-based line number there.
static bool match_version_300_es(const char *s, size_t len, size_t *afterLine, size_t *nextLine) {
    size_t i = 0;
    if (len >= 3 && (unsigned char)s[0] == 0xEF && (unsigned char)s[1] == 0xBB && (unsigned char)s[2] == 0xBF) i = 3;
    while (i < len && is_hspace(s[i])) i++;
    if (i >= len || s[i] != '#') return false;
    i++;
    while (i < len && is_hspace(s[i])) i++;
    if (len - i < 7 || memcmp(s + i, "version", 7) != 0) return false;
    i += 7;
    if (i >= len || !is_hspace(s[i])) return false;
    while (i < len && is_hspace(s[i])) i++;
    if (len - i < 3 || memcmp(s + i, "300", 3) != 0) return false;
    i += 3;
    if (i >= len || !is_hspace(s[i])) return false;
    while (i < len && is_hspace(s[i])) i++;
    if (len - i < 2 || memcmp(s + i, "es", 2) != 0) return false;
    i += 2;
    if (i < len && is_ident_char(s[i])) return false;
    size_t nl = 0;
    while (i < len && s[i] != '\n') {
        if (is_hspace(s[i])) { i++; continue; }
        if (s[i] == '/' && i + 1 < len && s[i + 1] == '/') { i = skip_line_comment(s, len, i); continue; }
        if (s[i] == '/' && i + 1 < len && s[i + 1] == '*') { i = skip_block_comment(s, len, i, &nl); continue; }
        return false;
    }
    if (i >= len) return false;  // no newline after #version 300 es -> empty body
    *afterLine = i + 1;
    *nextLine = 1 + nl + 1;
    return true;
}

// Scans leading preprocessor directives so helpers are always inserted after any `#extension`
// directives (GLSL ES 3.00 §3.5), including `#extension` inside `#ifdef ... #endif` blocks even
// when that block also contains `precision` or other tokens before `#endif`. Always inserts at
// `ppIfDepth == 0` so helpers are visible regardless of branch conditions.
static void find_insert_point(const char *s, size_t len, size_t start, size_t startLine,
                              size_t *insertPos, size_t *insertLine) {
    size_t i = start, line = startLine;
    size_t lastPos = start, lastLine = startLine;
    int ppIfDepth = 0;
    bool sawExtInBlock = false;
    bool sawCodeInBlock = false;
    bool lineStart = true;

    while (i < len) {
        char c = s[i];
        if (is_hspace(c)) { i++; continue; }
        if (c == '\n') { i++; line++; lineStart = true; continue; }
        if (c == '/' && i + 1 < len && s[i + 1] == '/') {
            i = skip_line_comment(s, len, i);
            continue;
        }
        if (c == '/' && i + 1 < len && s[i + 1] == '*') {
            size_t nl = 0;
            i = skip_block_comment(s, len, i, &nl);
            line += nl;
            if (nl) lineStart = true;
            continue;
        }
        if (lineStart && c == '#') {
            size_t k = i + 1;
            while (k < len && is_hspace(s[k])) k++;
            size_t kwStart = k;
            while (k < len && is_ident_char(s[k])) k++;
            size_t kwLen = k - kwStart;
            size_t ppNl = 0;
            size_t next = skip_pp_line(s, len, i, &ppNl);
            if (kw_eq(s + kwStart, kwLen, "line")) {
                size_t p = k;
                while (p < next && is_hspace(s[p])) p++;
                if (p < next && isdigit((unsigned char)s[p])) {
                    size_t parsed = 0;
                    while (p < next && isdigit((unsigned char)s[p]) && parsed < (SIZE_MAX / 10)) {
                        parsed = parsed * 10 + (size_t)(s[p] - '0');
                        p++;
                    }
                    line = parsed;
                } else {
                    line += ppNl;
                }
            } else {
                line += ppNl;
            }
            if (kw_eq(s + kwStart, kwLen, "extension")) {
                if (ppIfDepth == 0) {
                    lastPos = next;
                    lastLine = line;
                } else {
                    sawExtInBlock = true;
                }
            } else if (kw_eq(s + kwStart, kwLen, "if") ||
                       kw_eq(s + kwStart, kwLen, "ifdef") ||
                       kw_eq(s + kwStart, kwLen, "ifndef")) {
                ppIfDepth++;
            } else if (kw_eq(s + kwStart, kwLen, "endif")) {
                if (ppIfDepth > 0) ppIfDepth--;
                if (ppIfDepth == 0) {
                    if (sawExtInBlock) {
                        lastPos = next;
                        lastLine = line;
                        sawExtInBlock = false;
                    }
                    if (sawCodeInBlock) {
                        sawCodeInBlock = false;
                        break;
                    }
                }
            }
            i = next;
            lineStart = true;
            continue;
        }
        if (ppIfDepth == 0) break;
        sawCodeInBlock = true;
        lineStart = false;
        i++;
    }
    *insertPos = lastPos;
    *insertLine = lastLine;
}

// MARK: - Scoped const-variable tracking (protects constant expressions like `textureOffset(..., ivec2(4 >> K))`)

#define MAX_VAR_SCOPE 512
typedef struct {
    const char *name;
    size_t len;
    int depth;
    bool isConst;
} VarScopeEntry;

typedef struct {
    VarScopeEntry entries[MAX_VAR_SCOPE];
    size_t count;
} VarScope;

static void var_scope_push(VarScope *vs, const char *name, size_t len, int depth, bool isConst) {
    if (!vs || !len) return;
    // Update existing entry at the same depth if present.
    for (size_t i = vs->count; i > 0; i--) {
        VarScopeEntry *e = &vs->entries[i - 1];
        if (e->depth < depth) break;
        if (e->depth == depth && e->len == len && memcmp(e->name, name, len) == 0) {
            e->isConst = isConst;
            return;
        }
    }
    if (vs->count < MAX_VAR_SCOPE) {
        vs->entries[vs->count++] = (VarScopeEntry){ name, len, depth, isConst };
    }
}

static void var_scope_pop_above(VarScope *vs, int depth) {
    while (vs->count > 0 && vs->entries[vs->count - 1].depth > depth) {
        vs->count--;
    }
}

static bool var_scope_is_const(const VarScope *vs, const char *name, size_t len) {
    if (!vs) return false;
    for (size_t i = vs->count; i > 0; i--) {
        const VarScopeEntry *e = &vs->entries[i - 1];
        if (e->len == len && memcmp(e->name, name, len) == 0) return e->isConst;
    }
    return false;
}

// MARK: - Lexical-order macro tracking

typedef struct {
    char *name;
    size_t nameLen;
    char *body;
    size_t bodyLen;
    bool active;
    bool isFunc;
    bool ambiguous;      // defined or undefined inside #if
    bool lowPrec;        // body directly contains depth-0 op with precedence <= shift
    bool unwrappedFunc;  // function-like macro whose body is not outer-parenthesized (e.g. `#define ID(x) x`)
} MacroEntry;

typedef struct {
    MacroEntry *items;
    size_t count;
    size_t cap;
    bool oom;
} MacroTable;

static void macro_table_free(MacroTable *t) {
    for (size_t i = 0; i < t->count; i++) {
        free(t->items[i].name);
        free(t->items[i].body);
    }
    free(t->items);
    memset(t, 0, sizeof(*t));
}

static MacroEntry *macro_find(MacroTable *t, const char *name, size_t nameLen) {
    for (size_t i = 0; i < t->count; i++) {
        if (t->items[i].nameLen == nameLen && memcmp(t->items[i].name, name, nameLen) == 0) {
            return &t->items[i];
        }
    }
    return NULL;
}

static bool has_depth0_low_prec(const char *s, size_t len, bool allowComma) {
    int depth = 0;
    size_t i = 0;
    while (i < len) {
        char c = s[i];
        if (is_hspace(c) || c == '\n') { i++; continue; }
        if (c == '/' && i + 1 < len && s[i + 1] == '/') { i = skip_line_comment(s, len, i); continue; }
        if (c == '/' && i + 1 < len && s[i + 1] == '*') { i = skip_block_comment(s, len, i, NULL); continue; }
        if (c == '(' || c == '[' || c == '{') { depth++; i++; continue; }
        if (c == ')' || c == ']' || c == '}') {
            if (depth == 0) return true;
            depth--;
            i++;
            continue;
        }
        if (depth > 0) { i++; continue; }
        if (c == '<' || c == '>' || c == '&' || c == '^' || c == '|' ||
            c == '?' || c == ':' || c == '=' || c == ';') return true;
        if (!allowComma && c == ',') return true;
        if ((c == '!' || c == '+' || c == '-' || c == '*' || c == '/' || c == '%') &&
            i + 1 < len && s[i + 1] == '=') return true;
        i++;
    }
    return depth != 0;
}

static bool is_outer_parenthesized(const char *s, size_t len) {
    if (len < 2 || s[0] != '(' || s[len - 1] != ')') return false;
    int depth = 0;
    for (size_t i = 0; i < len; i++) {
        if (s[i] == '(') depth++;
        else if (s[i] == ')') {
            depth--;
            if (depth == 0 && i + 1 < len) return false;
            if (depth < 0) return false;
        }
    }
    return depth == 0;
}

// Strips comments and backslash-newline splices from a `#define` body into a single-line string.
static char *clean_macro_body(const char *s, size_t start, size_t end, size_t *outLen) {
    StrBuf b = {0};
    size_t i = start;
    while (i < end && !b.oom) {
        if (s[i] == '\\') {
            if (i + 1 < end && s[i + 1] == '\n') { sb_append(&b, " ", 1); i += 2; continue; }
            if (i + 2 < end && s[i + 1] == '\r' && s[i + 2] == '\n') { sb_append(&b, " ", 1); i += 3; continue; }
        }
        if (s[i] == '/' && i + 1 < end && s[i + 1] == '/') { i = skip_line_comment(s, end, i); continue; }
        if (s[i] == '/' && i + 1 < end && s[i + 1] == '*') {
            sb_append(&b, " ", 1);
            i = skip_block_comment(s, end, i, NULL);
            continue;
        }
        if (s[i] == '\n' || s[i] == '\r') { i++; continue; }
        sb_append(&b, s + i, 1);
        i++;
    }
    if (b.oom) { free(b.data); *outLen = 0; return NULL; }
    size_t l = 0, r = b.len;
    while (l < r && is_hspace(b.data[l])) l++;
    while (r > l && is_hspace(b.data[r - 1])) r--;
    size_t n = r - l;
    char *res = malloc(n + 1);
    if (!res) { free(b.data); *outLen = 0; return NULL; }
    if (n) memcpy(res, b.data + l, n);
    res[n] = '\0';
    free(b.data);
    *outLen = n;
    return res;
}

// Dynamically resolves whether `m` expands to a depth-0 low-precedence operator at the current
// point in the shader (handles late-bound aliases such as `#define M N` followed by `#define N s & 1u`).
static bool macro_resolves_low_prec(MacroTable *t, const MacroEntry *m, int depth, bool *outUnexpandable) {
    if (!m || !m->active) return false;
    if (depth >= 8) { *outUnexpandable = true; return true; }
    if (m->lowPrec) {
        if (m->ambiguous || m->isFunc) *outUnexpandable = true;
        return true;
    }
    if (m->isFunc || !m->bodyLen) return false;
    int pdepth = 0;
    size_t p = 0;
    while (p < m->bodyLen) {
        char ch = m->body[p];
        if (ch == '(' || ch == '[' || ch == '{') { pdepth++; p++; continue; }
        if (ch == ')' || ch == ']' || ch == '}') { if (pdepth > 0) pdepth--; p++; continue; }
        if (pdepth == 0 && is_ident_start(ch)) {
            size_t st = p;
            while (p < m->bodyLen && is_ident_char(m->body[p])) p++;
            MacroEntry *ref = macro_find(t, m->body + st, p - st);
            if (ref && ref->active && macro_resolves_low_prec(t, ref, depth + 1, outUnexpandable)) {
                if (m->ambiguous) *outUnexpandable = true;
                return true;
            }
            continue;
        }
        p++;
    }
    return false;
}

// Updates `t` and `*ppIfDepth` for a single `#` directive spanning [i, next) in source order.
static void process_pp_directive(const char *s, size_t i, size_t next, MacroTable *t, int *ppIfDepth) {
    if (t->oom) return;
    size_t k = i + 1;
    while (k < next && is_hspace(s[k])) k++;
    size_t kwStart = k;
    while (k < next && is_ident_char(s[k])) k++;
    size_t kwLen = k - kwStart;

    if (kw_eq(s + kwStart, kwLen, "if") || kw_eq(s + kwStart, kwLen, "ifdef") || kw_eq(s + kwStart, kwLen, "ifndef")) {
        (*ppIfDepth)++;
    } else if (kw_eq(s + kwStart, kwLen, "endif")) {
        if (*ppIfDepth > 0) (*ppIfDepth)--;
    } else if (kw_eq(s + kwStart, kwLen, "undef")) {
        while (k < next && is_hspace(s[k])) k++;
        size_t nStart = k;
        while (k < next && is_ident_char(s[k])) k++;
        MacroEntry *e = macro_find(t, s + nStart, k - nStart);
        if (e) {
            if (*ppIfDepth == 0) e->active = false;
            else e->ambiguous = true;
        }
    } else if (kw_eq(s + kwStart, kwLen, "define")) {
        while (k < next && is_hspace(s[k])) k++;
        size_t nStart = k;
        if (k >= next || !is_ident_start(s[k])) return;
        while (k < next && is_ident_char(s[k])) k++;
        size_t nLen = k - nStart;
        bool isFunc = (k < next && s[k] == '(');
        size_t bodyStart = k;
        if (isFunc) {
            int d = 0;
            while (bodyStart < next) {
                if (s[bodyStart] == '(') d++;
                else if (s[bodyStart] == ')') { d--; bodyStart++; if (d == 0) break; continue; }
                bodyStart++;
            }
        }
        size_t bodyLen = 0;
        char *body = clean_macro_body(s, bodyStart, next, &bodyLen);
        if (!body) { t->oom = true; return; }
        bool lowPrec = has_depth0_low_prec(body, bodyLen, false);
        bool unwrappedFunc = isFunc && !is_outer_parenthesized(body, bodyLen);
        bool cond = (*ppIfDepth > 0);

        MacroEntry *existing = macro_find(t, s + nStart, nLen);
        if (existing) {
            if (cond) {
                existing->active = true;
                existing->ambiguous = true;
                if (lowPrec) existing->lowPrec = true;
                if (isFunc) existing->isFunc = true;
                if (unwrappedFunc) existing->unwrappedFunc = true;
                free(body);
            } else {
                free(existing->body);
                existing->body = body;
                existing->bodyLen = bodyLen;
                existing->active = true;
                existing->isFunc = isFunc;
                existing->ambiguous = false;
                existing->lowPrec = lowPrec;
                existing->unwrappedFunc = unwrappedFunc;
            }
            return;
        }
        if (t->count == t->cap) {
            size_t ncap = t->cap ? t->cap * 2 : 16;
            if (ncap > 4096) { free(body); return; }
            MacroEntry *grown = realloc(t->items, ncap * sizeof(MacroEntry));
            if (!grown) { free(body); t->oom = true; return; }
            t->items = grown;
            t->cap = ncap;
        }
        char *nameCopy = malloc(nLen + 1);
        if (!nameCopy) { free(body); t->oom = true; return; }
        memcpy(nameCopy, s + nStart, nLen);
        nameCopy[nLen] = '\0';
        MacroEntry *e = &t->items[t->count++];
        e->name = nameCopy;
        e->nameLen = nLen;
        e->body = body;
        e->bodyLen = bodyLen;
        e->active = true;
        e->isFunc = isFunc;
        e->ambiguous = cond;
        e->lowPrec = lowPrec;
        e->unwrappedFunc = unwrappedFunc;
    }
}

static void seed_preamble_macros(const char *s, size_t limit, MacroTable *t, int *ppIfDepth) {
    size_t i = 0;
    bool lineStart = true;
    while (i < limit && !t->oom) {
        char c = s[i];
        if (is_hspace(c)) { i++; continue; }
        if (c == '\n') { i++; lineStart = true; continue; }
        if (c == '/' && i + 1 < limit && s[i + 1] == '/') { i = skip_line_comment(s, limit, i); continue; }
        if (c == '/' && i + 1 < limit && s[i + 1] == '*') {
            size_t nl = 0;
            i = skip_block_comment(s, limit, i, &nl);
            if (nl) lineStart = true;
            continue;
        }
        if (lineStart && c == '#') {
            size_t next = skip_pp_line(s, limit, i, NULL);
            process_pp_directive(s, i, next, t, ppIfDepth);
            i = next;
            lineStart = true;
            continue;
        }
        lineStart = false;
        i++;
    }
}

#define MAX_MACRO_CLASSIFY_DEPTH 32

// Inspects depth-0 identifiers inside [start, end) against active macros defined before this point.
// Returns: 0 = safe, 1 = expandable unambiguous object-like lowPrec macro(s), -1 = unexpandable unsafe macro.
static int classify_rhs_macros(const char *s, size_t start, size_t end, MacroTable *macros, int recDepth) {
    if (!macros || macros->count == 0) return 0;
    if (recDepth >= MAX_MACRO_CLASSIFY_DEPTH) return -1;
    int depth = 0;
    int status = 0;
    size_t i = start;
    while (i < end) {
        char c = s[i];
        if (c == '/' && i + 1 < end && s[i + 1] == '/') { i = skip_line_comment(s, end, i); continue; }
        if (c == '/' && i + 1 < end && s[i + 1] == '*') { i = skip_block_comment(s, end, i, NULL); continue; }
        if (c == '(' || c == '[' || c == '{') { depth++; i++; continue; }
        if (c == ')' || c == ']' || c == '}') { if (depth > 0) depth--; i++; continue; }
        if (depth == 0 && is_ident_start(c)) {
            size_t st = i;
            while (i < end && is_ident_char(s[i])) i++;
            MacroEntry *m = macro_find(macros, s + st, i - st);
            if (m && m->active) {
                bool unexpandable = false;
                if (macro_resolves_low_prec(macros, m, 0, &unexpandable)) {
                    if (unexpandable || m->isFunc || m->ambiguous) return -1;
                    status = 1;
                } else if (m->isFunc && m->unwrappedFunc) {
                    // Skip whitespace and comments between macro name and `(` (e.g. `ID/**/(s & 1u)`).
                    size_t p = skip_ws_and_comments(s, end, i);
                    if (p < end && s[p] == '(') {
                        size_t argStart = p + 1;
                        int d = 1;
                        p++;
                        while (p < end && d > 0) {
                            if (s[p] == '/' && p + 1 < end && s[p + 1] == '/') { p = skip_line_comment(s, end, p); continue; }
                            if (s[p] == '/' && p + 1 < end && s[p + 1] == '*') { p = skip_block_comment(s, end, p, NULL); continue; }
                            if (s[p] == '(') d++;
                            else if (s[p] == ')') d--;
                            p++;
                        }
                        size_t argEnd = (d == 0 && p > argStart) ? p - 1 : end;
                        if (has_depth0_low_prec(s + argStart, argEnd - argStart, true) ||
                            classify_rhs_macros(s, argStart, argEnd, macros, recDepth + 1) != 0) {
                            return -1;
                        }
                    }
                }
            }
            continue;
        }
        i++;
    }
    return status;
}

// Expands unambiguous active object-like low-precedence macros at depth 0 inside [start, end).
static char *expand_rhs_macros(const char *s, size_t start, size_t end, MacroTable *macros, size_t *outLen) {
    size_t curLen = end - start;
    char *cur = malloc(curLen + 1);
    if (!cur) return NULL;
    memcpy(cur, s + start, curLen);
    cur[curLen] = '\0';

    for (int pass = 0; pass < 8; pass++) {
        StrBuf next = {0};
        int depth = 0;
        bool expanded = false;
        size_t i = 0;
        while (i < curLen && !next.oom) {
            char c = cur[i];
            if (c == '/' && i + 1 < curLen && cur[i + 1] == '/') {
                size_t e = skip_line_comment(cur, curLen, i);
                sb_append(&next, cur + i, e - i);
                i = e;
                continue;
            }
            if (c == '/' && i + 1 < curLen && cur[i + 1] == '*') {
                size_t e = skip_block_comment(cur, curLen, i, NULL);
                sb_append(&next, cur + i, e - i);
                i = e;
                continue;
            }
            if (c == '(' || c == '[' || c == '{') { depth++; sb_append(&next, cur + i, 1); i++; continue; }
            if (c == ')' || c == ']' || c == '}') { if (depth > 0) depth--; sb_append(&next, cur + i, 1); i++; continue; }
            if (depth == 0 && is_ident_start(c)) {
                size_t st = i;
                while (i < curLen && is_ident_char(cur[i])) i++;
                MacroEntry *m = macro_find(macros, cur + st, i - st);
                bool unexp = false;
                if (m && m->active && macro_resolves_low_prec(macros, m, 0, &unexp)) {
                    if (unexp || m->isFunc || m->ambiguous || next.len + m->bodyLen > 4096) {
                        free(next.data);
                        free(cur);
                        return NULL;
                    }
                    sb_append(&next, m->body, m->bodyLen);
                    expanded = true;
                    continue;
                }
                sb_append(&next, cur + st, i - st);
                continue;
            }
            sb_append(&next, cur + i, 1);
            i++;
        }
        if (next.oom) { free(next.data); free(cur); return NULL; }
        free(cur);
        cur = next.data ? next.data : calloc(1, 1);
        curLen = next.len;
        if (!cur) return NULL;
        if (!expanded) break;
    }
    *outLen = curLen;
    return cur;
}

// MARK: - Constant-expression and operand checks

// True when [start, end) contains only compile-time constant tokens: integer literals, known
// in-scope `const` variables (not shadowed by a non-const local/parameter and not an active macro),
// integer type constructors (`int`, `uint`, `ivec2..4`, `uvec2..4`), parentheses, commas, and
// integer operators. Such expressions are compile-time constants in GLSL ES 3.00 and never need `ck_sa`.
static bool is_constant_expr(const char *s, size_t start, size_t end, const VarScope *vars, MacroTable *macros) {
    bool sawValue = false;
    size_t i = start;
    while (i < end) {
        char c = s[i];
        if (is_hspace(c) || c == '\n') { i++; continue; }
        if (c == '/' && i + 1 < end && s[i + 1] == '/') { i = skip_line_comment(s, end, i); continue; }
        if (c == '/' && i + 1 < end && s[i + 1] == '*') { i = skip_block_comment(s, end, i, NULL); continue; }
        if (isdigit((unsigned char)c)) {
            if (c == '0' && i + 1 < end && (s[i + 1] == 'x' || s[i + 1] == 'X')) {
                i += 2;
                size_t dStart = i;
                while (i < end && isxdigit((unsigned char)s[i])) i++;
                if (i == dStart) return false;
            } else {
                while (i < end && isdigit((unsigned char)s[i])) i++;
                if (i < end && (s[i] == '.' || s[i] == 'e' || s[i] == 'E')) return false;
            }
            if (i < end && (s[i] == 'u' || s[i] == 'U')) i++;
            if (i < end && is_ident_char(s[i])) return false;
            sawValue = true;
            continue;
        }
        if (is_ident_start(c)) {
            size_t st = i;
            while (i < end && is_ident_char(s[i])) i++;
            size_t wlen = i - st;
            if (macros) {
                MacroEntry *m = macro_find(macros, s + st, wlen);
                if (m && m->active) return false;
            }
            if (is_int_ctor_kw(s + st, wlen)) continue;
            if (var_scope_is_const(vars, s + st, wlen)) {
                sawValue = true;
                continue;
            }
            return false;
        }
        if (c == '(' || c == ')' || c == ',' || c == '+' || c == '-' || c == '*' || c == '/' || c == '%' ||
            c == '~' || c == '!' || c == '&' || c == '^' || c == '|' || c == '<' || c == '>' ||
            c == '=' || c == '?' || c == ':') {
            i++;
            continue;
        }
        return false;
    }
    return sawValue;
}

static size_t find_rhs_end(const char *s, size_t limit, size_t pos, bool isAssign) {
    int depth = 0;
    int qdepth = 0;
    bool ls = false;
    size_t j = pos;
    while (j < limit) {
        char c = s[j];
        if (is_hspace(c)) { j++; continue; }
        if (c == '\n') { j++; ls = true; continue; }
        if (c == '/' && j + 1 < limit && s[j + 1] == '/') {
            j = skip_line_comment(s, limit, j);
            continue;
        }
        if (c == '/' && j + 1 < limit && s[j + 1] == '*') {
            size_t nl = 0;
            j = skip_block_comment(s, limit, j, &nl);
            if (nl) ls = true;
            continue;
        }
        if (ls && c == '#') {
            j = skip_pp_line(s, limit, j, NULL);
            ls = true;
            continue;
        }
        ls = false;
        if (c == '(' || c == '[' || c == '{') { depth++; j++; continue; }
        if (c == ')' || c == ']' || c == '}') {
            if (depth == 0) break;
            depth--;
            j++;
            continue;
        }
        if (depth > 0) { j++; continue; }
        if (c == ',' || c == ';') break;
        if (isAssign) {
            if (c == '?') { qdepth++; j++; continue; }
            if (c == ':') {
                if (qdepth > 0) { qdepth--; j++; continue; }
                break;
            }
            j++;
            continue;
        }
        if (c == '<' || c == '>' || c == '&' || c == '^' || c == '|' || c == '?' || c == ':' || c == '=') break;
        if ((c == '!' || c == '+' || c == '-' || c == '*' || c == '/' || c == '%') &&
            j + 1 < limit && s[j + 1] == '=') break;
        j++;
    }
    return j;
}

static void trim_rhs(const char *s, size_t start, size_t end,
                     size_t *trimStart, size_t *trimEnd, bool *startsWithPP) {
    size_t i = start;
    bool ls = false;
    while (i < end) {
        if (is_hspace(s[i])) { i++; continue; }
        if (s[i] == '\n') { i++; ls = true; continue; }
        if (s[i] == '/' && i + 1 < end && s[i + 1] == '/') { i = skip_line_comment(s, end, i); continue; }
        if (s[i] == '/' && i + 1 < end && s[i + 1] == '*') {
            size_t nl = 0;
            i = skip_block_comment(s, end, i, &nl);
            if (nl) ls = true;
            continue;
        }
        break;
    }
    *trimStart = i;
    *startsWithPP = (i < end && ls && s[i] == '#');

    size_t lastEnd = i;
    size_t k = i;
    bool kls = ls;
    int ppDepth = 0;
    while (k < end) {
        if (is_hspace(s[k])) { k++; continue; }
        if (s[k] == '\n') { k++; kls = true; continue; }
        if (s[k] == '/' && k + 1 < end && s[k + 1] == '/') { k = skip_line_comment(s, end, k); continue; }
        if (s[k] == '/' && k + 1 < end && s[k + 1] == '*') {
            size_t nl = 0;
            k = skip_block_comment(s, end, k, &nl);
            if (nl) kls = true;
            continue;
        }
        if (kls && s[k] == '#') {
            size_t d = k + 1;
            while (d < end && is_hspace(s[d])) d++;
            size_t kwStart = d;
            while (d < end && is_ident_char(s[d])) d++;
            size_t kwLen = d - kwStart;
            bool isIf = kw_eq(s + kwStart, kwLen, "if") || kw_eq(s + kwStart, kwLen, "ifdef") || kw_eq(s + kwStart, kwLen, "ifndef");
            bool isEndif = kw_eq(s + kwStart, kwLen, "endif");
            size_t next = skip_pp_line(s, end, k, NULL);
            if (isIf) {
                ppDepth++;
            } else if (isEndif && ppDepth > 0) {
                ppDepth--;
                lastEnd = next;
            }
            k = next;
            kls = true;
            continue;
        }
        kls = false;
        k++;
        lastEnd = k;
    }
    *trimEnd = lastEnd;
}

#define MAX_REWRITE_DEPTH 64
#define MAX_STMT_STACK 64

typedef enum {
    STMT_FOR,
    STMT_IF,
    STMT_ELSE,
    STMT_WHILE,
    STMT_DO,
    STMT_SWITCH
} StmtKind;

typedef enum {
    STMT_WAIT_PAREN,
    STMT_IN_HEADER,
    STMT_WAIT_BODY,
    STMT_BODY_BRACED,
    STMT_BODY_SIMPLE,
    STMT_BODY_CHILD,
    STMT_IF_WAIT_ELSE,
    STMT_DO_WAIT_WHILE,
    STMT_DO_WAIT_SEMI
} StmtState;

typedef struct {
    StmtKind kind;
    StmtState state;
    int braceDepth;
    int parenDepth;
    int scopeDepthBefore;
    bool hasScope;
} StmtFrame;

typedef struct {
    const char *helper;
    MacroTable *macros;
    VarScope *vars;
    int ppIfDepth;
    StrBuf *out;
    size_t rewrites;
    bool bailout;
} EmitCtx;

static bool push_stmt_frame(StmtFrame *stack, int *depth, StmtKind kind, StmtState state,
                            int braceDepth, int parenDepth, int scopeDepth) {
    if (*depth >= MAX_STMT_STACK) return false;
    if (*depth > 0 && stack[*depth - 1].state == STMT_WAIT_BODY) {
        stack[*depth - 1].state = STMT_BODY_CHILD;
    }
    stack[(*depth)++] = (StmtFrame){
        .kind = kind,
        .state = state,
        .braceDepth = braceDepth,
        .parenDepth = parenDepth,
        .scopeDepthBefore = scopeDepth,
        .hasScope = false,
    };
    return true;
}

static void enter_simple_body(StmtFrame *f, int braceDepth, int parenDepth, int *scopeDepth) {
    f->state = STMT_BODY_SIMPLE;
    f->braceDepth = braceDepth;
    f->parenDepth = parenDepth;
    if (!f->hasScope) {
        f->scopeDepthBefore = *scopeDepth;
        f->hasScope = true;
        (*scopeDepth)++;
    }
}

static void finish_top_stmts(const char *s, size_t end, size_t nextPos,
                             StmtFrame *stack, int *depth, int *scopeDepth,
                             EmitCtx *ec, int recDepth) {
    while (*depth > 0) {
        StmtFrame *f = &stack[*depth - 1];
        if (f->kind == STMT_IF && f->state != STMT_IF_WAIT_ELSE &&
            next_token_is_kw(s, end, nextPos, "else")) {
            if (f->hasScope) {
                *scopeDepth = f->scopeDepthBefore;
                f->hasScope = false;
                if (recDepth == 0) var_scope_pop_above(ec->vars, *scopeDepth);
            }
            f->state = STMT_IF_WAIT_ELSE;
            return;
        }
        if (f->kind == STMT_DO && f->state != STMT_DO_WAIT_SEMI) {
            if (f->hasScope) {
                *scopeDepth = f->scopeDepthBefore;
                f->hasScope = false;
                if (recDepth == 0) var_scope_pop_above(ec->vars, *scopeDepth);
            }
            f->state = STMT_DO_WAIT_WHILE;
            return;
        }
        (*depth)--;
        if (f->hasScope) {
            *scopeDepth = f->scopeDepthBefore;
            if (recDepth == 0) var_scope_pop_above(ec->vars, *scopeDepth);
        }
        if (*depth == 0 || stack[*depth - 1].state != STMT_BODY_CHILD) {
            return;
        }
    }
}

static void emit_range(const char *s, size_t start, size_t end, EmitCtx *ec,
                       bool lineStart, int braceDepth, int recDepth) {
    bool sawConst = false;
    bool inConstInit = false;
    int constDepth = 0;
    bool inCaseExpr = false;
    int caseDepth = 0, caseQDepth = 0;
    bool sawLayout = false;
    bool inLayout = false;
    int layoutDepth = 0;
    bool sawStruct = false;
    int structBodyDepth = 0;
    bool justClosedStruct = false;
    bool prevWasTypeOrIdent = false;
    bool prevWasBuiltinType = false;
    bool inDecl = false;
    bool declIsConst = false;
    bool inDeclInit = false;
    int declDepth = 0;
    int parenDepth = 0;
    bool inArrayDim = false;
    int arrayDimDepth = 0;
    bool justClosedDeclDim = false;
    int scopeDepth = braceDepth;
    StmtFrame stmtStack[MAX_STMT_STACK];
    int stmtDepth = 0;

    size_t i = start;
    while (i < end && !ec->out->oom && !ec->bailout) {
        char c = s[i];
        if (is_glsl_ws(c)) {
            sb_append(ec->out, s + i, 1);
            if (c == '\n') lineStart = true;
            i++;
            continue;
        }
        if (c == '/' && i + 1 < end && s[i + 1] == '/') {
            size_t next = skip_line_comment(s, end, i);
            sb_append(ec->out, s + i, next - i);
            i = next;
            continue;
        }
        if (c == '/' && i + 1 < end && s[i + 1] == '*') {
            size_t nl = 0;
            size_t next = skip_block_comment(s, end, i, &nl);
            sb_append(ec->out, s + i, next - i);
            if (nl) lineStart = true;
            i = next;
            continue;
        }
        if (lineStart && c == '#') {
            size_t next = skip_pp_line(s, end, i, NULL);
            sb_append(ec->out, s + i, next - i);
            if (recDepth == 0) process_pp_directive(s, i, next, ec->macros, &ec->ppIfDepth);
            lineStart = true;
            i = next;
            continue;
        }
        lineStart = false;

        // Inside `struct { ... }`: members cannot introduce local variables or runtime shifts,
        // and the body must not disturb an enclosing `const` qualifier before trailing declarators.
        if (structBodyDepth > 0) {
            if (c == '{') {
                structBodyDepth++;
            } else if (c == '}') {
                structBodyDepth--;
                if (structBodyDepth == 0) {
                    prevWasTypeOrIdent = true;
                    prevWasBuiltinType = false;
                    justClosedStruct = true;
                }
            }
            sb_append(ec->out, s + i, 1);
            i++;
            continue;
        }

        if (stmtDepth > 0 && stmtStack[stmtDepth - 1].state == STMT_WAIT_PAREN && c != '(') {
            stmtDepth--;
        }

        if (is_ident_start(c)) {
            size_t st = i;
            while (i < end && is_ident_char(s[i])) i++;
            size_t wlen = i - st;
            bool wasDeclDim = justClosedDeclDim;
            bool wasStruct = justClosedStruct;
            justClosedDeclDim = false;
            justClosedStruct = false;
            if (!inConstInit && !inCaseExpr && !inLayout && !inArrayDim) {
                if (stmtDepth > 0 && stmtStack[stmtDepth - 1].state == STMT_IF_WAIT_ELSE &&
                    kw_eq(s + st, wlen, "else")) {
                    stmtStack[stmtDepth - 1].kind = STMT_ELSE;
                    stmtStack[stmtDepth - 1].state = STMT_WAIT_BODY;
                    sawLayout = false; sawStruct = false;
                    prevWasTypeOrIdent = false; prevWasBuiltinType = false; inDecl = false; declIsConst = false;
                    sb_append(ec->out, s + st, wlen);
                    continue;
                }
                if (stmtDepth > 0 && stmtStack[stmtDepth - 1].state == STMT_DO_WAIT_WHILE &&
                    kw_eq(s + st, wlen, "while")) {
                    stmtStack[stmtDepth - 1].state = STMT_WAIT_PAREN;
                    sawLayout = false; sawStruct = false;
                    prevWasTypeOrIdent = false; prevWasBuiltinType = false; inDecl = false; declIsConst = false;
                    sb_append(ec->out, s + st, wlen);
                    continue;
                }
                if (braceDepth > 0) {
                    StmtKind ctrlKind = STMT_FOR;
                    StmtState ctrlState = STMT_WAIT_PAREN;
                    bool isCtrl = false;
                    if (kw_eq(s + st, wlen, "for")) {
                        ctrlKind = STMT_FOR; ctrlState = STMT_WAIT_PAREN; isCtrl = true;
                    } else if (kw_eq(s + st, wlen, "if")) {
                        ctrlKind = STMT_IF; ctrlState = STMT_WAIT_PAREN; isCtrl = true;
                    } else if (kw_eq(s + st, wlen, "while")) {
                        ctrlKind = STMT_WHILE; ctrlState = STMT_WAIT_PAREN; isCtrl = true;
                    } else if (kw_eq(s + st, wlen, "do")) {
                        ctrlKind = STMT_DO; ctrlState = STMT_WAIT_BODY; isCtrl = true;
                    } else if (kw_eq(s + st, wlen, "switch")) {
                        ctrlKind = STMT_SWITCH; ctrlState = STMT_WAIT_PAREN; isCtrl = true;
                    }
                    if (isCtrl) {
                        // Reuse a tail `else` frame for `else if` chains so flat chains stay O(1) depth.
                        if (ctrlKind == STMT_IF && stmtDepth > 0 &&
                            stmtStack[stmtDepth - 1].kind == STMT_ELSE &&
                            stmtStack[stmtDepth - 1].state == STMT_WAIT_BODY &&
                            !stmtStack[stmtDepth - 1].hasScope) {
                            stmtStack[stmtDepth - 1] = (StmtFrame){
                                .kind = STMT_IF,
                                .state = STMT_WAIT_PAREN,
                                .braceDepth = braceDepth,
                                .parenDepth = parenDepth,
                                .scopeDepthBefore = scopeDepth,
                                .hasScope = false,
                            };
                        } else if (!push_stmt_frame(stmtStack, &stmtDepth, ctrlKind, ctrlState,
                                                    braceDepth, parenDepth, scopeDepth)) {
                            ec->bailout = true;
                            return;
                        }
                        sawLayout = false; sawStruct = false;
                        prevWasTypeOrIdent = false; prevWasBuiltinType = false; inDecl = false; declIsConst = false;
                        sb_append(ec->out, s + st, wlen);
                        continue;
                    }
                }
                if (stmtDepth > 0 && stmtStack[stmtDepth - 1].state == STMT_WAIT_BODY) {
                    enter_simple_body(&stmtStack[stmtDepth - 1], braceDepth, parenDepth, &scopeDepth);
                }

                if (kw_eq(s + st, wlen, "const")) {
                    sawConst = true;
                    sawStruct = false;
                    prevWasTypeOrIdent = true;
                    prevWasBuiltinType = false;
                } else if (kw_eq(s + st, wlen, "struct")) {
                    sawStruct = true;
                    sawLayout = false;
                    prevWasTypeOrIdent = true;
                    prevWasBuiltinType = false;
                } else if (kw_eq(s + st, wlen, "case")) {
                    inCaseExpr = true; caseDepth = 0; caseQDepth = 0;
                    sawStruct = false;
                    prevWasTypeOrIdent = false; prevWasBuiltinType = false; inDecl = false; declIsConst = false;
                } else if (kw_eq(s + st, wlen, "layout")) {
                    sawLayout = true; sawStruct = false;
                    prevWasTypeOrIdent = false; prevWasBuiltinType = false;
                } else if (is_ctrl_kw(s + st, wlen)) {
                    sawLayout = false; sawStruct = false;
                    prevWasTypeOrIdent = false; prevWasBuiltinType = false; inDecl = false; declIsConst = false;
                } else if (is_decl_qualifier_kw(s + st, wlen)) {
                    sawLayout = false; sawStruct = false;
                    prevWasTypeOrIdent = true; prevWasBuiltinType = false;
                } else if (is_builtin_type_kw(s + st, wlen)) {
                    sawLayout = false; sawStruct = false;
                    prevWasTypeOrIdent = true; prevWasBuiltinType = true;
                } else if (sawStruct) {
                    sawLayout = false;
                    size_t la = skip_ws_and_comments(s, end, i);
                    sawStruct = (la < end && s[la] == '{');
                    prevWasTypeOrIdent = true;
                    prevWasBuiltinType = false;
                } else {
                    sawLayout = false;
                    // Look ahead past whitespace and comments to see if `(` follows (function declarator).
                    size_t la = skip_ws_and_comments(s, end, i);
                    bool followedByParen = (la < end && s[la] == '(');
                    if ((prevWasTypeOrIdent || wasDeclDim || wasStruct) && !inDecl) {
                        if (!followedByParen) {
                            inDecl = true; inDeclInit = false; declDepth = 0;
                            // Parameters inside `(...)` at braceDepth==0 belong to the function body (depth 1)
                            // and are never compile-time constants even if qualified `const`.
                            bool isFuncParam = (braceDepth == 0 && parenDepth > 0);
                            declIsConst = sawConst && !isFuncParam;
                            if (recDepth == 0) {
                                var_scope_push(ec->vars, s + st, wlen, isFuncParam ? 1 : scopeDepth, declIsConst);
                            }
                        }
                        prevWasTypeOrIdent = false; prevWasBuiltinType = false;
                    } else if (inDecl && !inDeclInit && declDepth == 0 && !followedByParen) {
                        // Comma-separated declarator (`const int A = 1, B = 2;` or `int a, b;`).
                        if (recDepth == 0) {
                            var_scope_push(ec->vars, s + st, wlen, scopeDepth, declIsConst);
                        }
                        prevWasTypeOrIdent = false; prevWasBuiltinType = false;
                    } else if (!inDecl) {
                        prevWasTypeOrIdent = true; prevWasBuiltinType = false;
                    } else {
                        prevWasTypeOrIdent = false; prevWasBuiltinType = false;
                    }
                }
            }
            sb_append(ec->out, s + st, wlen);
            continue;
        }

        if (c == '{' && sawStruct) {
            sawStruct = false;
            sawLayout = false;
            prevWasTypeOrIdent = false; prevWasBuiltinType = false;
            justClosedDeclDim = false; justClosedStruct = false;
            structBodyDepth = 1;
            sb_append(ec->out, "{", 1);
            i++;
            continue;
        }
        sawStruct = false;

        if (sawLayout && c == '(') {
            sawLayout = false;
            inLayout = true;
            layoutDepth = 1;
            parenDepth++;
            prevWasTypeOrIdent = false; prevWasBuiltinType = false;
            justClosedDeclDim = false; justClosedStruct = false;
            sb_append(ec->out, "(", 1);
            i++;
            continue;
        }
        sawLayout = false;

        if (stmtDepth > 0 && stmtStack[stmtDepth - 1].state == STMT_WAIT_BODY && c != '{' && c != ';') {
            enter_simple_body(&stmtStack[stmtDepth - 1], braceDepth, parenDepth, &scopeDepth);
        }

        if (c == '[') {
            if (!inArrayDim && (prevWasBuiltinType || justClosedStruct ||
                                (inDecl && !inDeclInit && declDepth == 0) || justClosedDeclDim)) {
                inArrayDim = true;
                arrayDimDepth = 1;
            } else if (inArrayDim) {
                arrayDimDepth++;
            }
            if (inConstInit) constDepth++;
            if (inCaseExpr) caseDepth++;
            if (inDecl) declDepth++;
            prevWasTypeOrIdent = false; prevWasBuiltinType = false;
            justClosedDeclDim = false; justClosedStruct = false;
            sb_append(ec->out, "[", 1);
            i++;
            continue;
        }
        if (c == ']') {
            if (inArrayDim && --arrayDimDepth == 0) {
                inArrayDim = false;
                justClosedDeclDim = true;
            } else {
                justClosedDeclDim = false;
            }
            justClosedStruct = false;
            if (inConstInit && constDepth > 0) constDepth--;
            if (inCaseExpr && caseDepth > 0) caseDepth--;
            if (inDecl && declDepth > 0) declDepth--;
            prevWasTypeOrIdent = false; prevWasBuiltinType = false;
            sb_append(ec->out, "]", 1);
            i++;
            continue;
        }

        justClosedDeclDim = false;
        justClosedStruct = false;
        prevWasTypeOrIdent = false;
        prevWasBuiltinType = false;

        if (c == '{') {
            if (stmtDepth > 0 && stmtStack[stmtDepth - 1].state == STMT_WAIT_BODY) {
                stmtStack[stmtDepth - 1].state = STMT_BODY_BRACED;
                stmtStack[stmtDepth - 1].braceDepth = braceDepth;
            }
            braceDepth++;
            scopeDepth++;
            sawConst = false; inDecl = false; declIsConst = false; inDeclInit = false;
            if (inConstInit) constDepth++;
            if (inCaseExpr) inCaseExpr = false;
        } else if (c == '}') {
            while (stmtDepth > 0 && stmtStack[stmtDepth - 1].braceDepth >= braceDepth) {
                stmtDepth--;
                if (stmtStack[stmtDepth].hasScope) {
                    scopeDepth = stmtStack[stmtDepth].scopeDepthBefore;
                }
            }
            if (braceDepth > 0) braceDepth--;
            if (scopeDepth > 0) scopeDepth--;
            if (braceDepth == 0) scopeDepth = 0;
            if (recDepth == 0) var_scope_pop_above(ec->vars, scopeDepth);
            if (stmtDepth > 0 &&
                stmtStack[stmtDepth - 1].state == STMT_BODY_BRACED &&
                stmtStack[stmtDepth - 1].braceDepth == braceDepth) {
                finish_top_stmts(s, end, i + 1, stmtStack, &stmtDepth, &scopeDepth, ec, recDepth);
            }
            sawConst = false; inDecl = false; declIsConst = false; inDeclInit = false;
            if (inConstInit) {
                if (constDepth > 0) constDepth--;
                else inConstInit = false;
            }
            if (inCaseExpr) inCaseExpr = false;
        } else if (c == '(') {
            if (stmtDepth > 0 && stmtStack[stmtDepth - 1].state == STMT_WAIT_PAREN) {
                StmtFrame *f = &stmtStack[stmtDepth - 1];
                f->state = STMT_IN_HEADER;
                f->parenDepth = parenDepth;
                if (f->kind == STMT_FOR || f->kind == STMT_WHILE) {
                    f->scopeDepthBefore = scopeDepth;
                    f->hasScope = true;
                    scopeDepth++;
                }
            }
            parenDepth++;
            if (inConstInit) constDepth++;
            if (inCaseExpr) caseDepth++;
            if (inDecl) declDepth++;
            if (inLayout) layoutDepth++;
        } else if (c == ')') {
            if (parenDepth > 0) parenDepth--;
            if (!inArrayDim && !inLayout && !inConstInit && !inCaseExpr) {
                sawConst = false;
            }
            if (inConstInit && constDepth > 0) constDepth--;
            if (inCaseExpr && caseDepth > 0) caseDepth--;
            if (inDecl && declDepth > 0) declDepth--;
            if (inLayout && --layoutDepth == 0) inLayout = false;
            if (stmtDepth > 0 &&
                stmtStack[stmtDepth - 1].state == STMT_IN_HEADER &&
                parenDepth == stmtStack[stmtDepth - 1].parenDepth) {
                StmtFrame *f = &stmtStack[stmtDepth - 1];
                f->state = (f->kind == STMT_DO) ? STMT_DO_WAIT_SEMI : STMT_WAIT_BODY;
                sawConst = false; inDecl = false; declIsConst = false; inDeclInit = false;
            }
        } else if (c == ';') {
            if (recDepth == 0 && braceDepth == 0) var_scope_pop_above(ec->vars, 0);  // drop prototype params
            sawConst = false; inDecl = false; declIsConst = false; inDeclInit = false;
            if (inConstInit && constDepth == 0) inConstInit = false;
            if (inCaseExpr) inCaseExpr = false;
            if (stmtDepth > 0) {
                StmtFrame *f = &stmtStack[stmtDepth - 1];
                if (f->state == STMT_WAIT_BODY ||
                    f->state == STMT_DO_WAIT_SEMI ||
                    (f->state == STMT_BODY_SIMPLE &&
                     f->braceDepth == braceDepth && f->parenDepth == parenDepth)) {
                    finish_top_stmts(s, end, i + 1, stmtStack, &stmtDepth, &scopeDepth, ec, recDepth);
                }
            }
        } else if (c == ',') {
            // A depth-0 comma ends the current initializer so the next declarator name is scanned.
            if (inConstInit && constDepth == 0) inConstInit = false;
            if (inDecl && declDepth == 0) {
                inDeclInit = false;
                if (braceDepth == 0 && parenDepth > 0) {
                    // Next function parameter starts fresh (`void f(const int a, int b)`).
                    inDecl = false; declIsConst = false; sawConst = false;
                }
            }
        } else if (inCaseExpr && caseDepth == 0) {
            if (c == '?') caseQDepth++;
            else if (c == ':') {
                if (caseQDepth > 0) caseQDepth--;
                else inCaseExpr = false;
            }
        } else if (c == '=' &&
                   !(i + 1 < end && s[i + 1] == '=') &&
                   !(i > start && (s[i - 1] == '=' || s[i - 1] == '!' || s[i - 1] == '<' || s[i - 1] == '>'))) {
            if (!inArrayDim && !inCaseExpr && !inLayout && declDepth == 0) {
                if (sawConst || (inDecl && declIsConst)) {
                    sawConst = false;
                    inConstInit = true;
                    constDepth = 0;
                }
                if (inDecl) inDeclInit = true;
            }
        }

        bool inConstCtx = (braceDepth == 0) || inConstInit || inCaseExpr || inLayout || inArrayDim;

        if (!inConstCtx && c == '>' && i + 1 < end && s[i + 1] == '>' && recDepth < MAX_REWRITE_DEPTH) {
            bool isAssign = (i + 2 < end && s[i + 2] == '=');
            size_t opLen = isAssign ? 3 : 2;
            sb_append(ec->out, s + i, opLen);
            size_t rhsStart = i + opLen;
            size_t rhsEnd = find_rhs_end(s, end, rhsStart, isAssign);
            size_t trimStart = rhsStart, trimEnd = rhsStart;
            bool startsWithPP = false;
            trim_rhs(s, rhsStart, rhsEnd, &trimStart, &trimEnd, &startsWithPP);

            bool shouldRewrite = (trimStart < trimEnd) && !is_constant_expr(s, trimStart, trimEnd, ec->vars, ec->macros);
            if (shouldRewrite) {
                int macroKind = classify_rhs_macros(s, trimStart, trimEnd, ec->macros, 0);
                if (macroKind < 0) {
                    sb_append(ec->out, s + rhsStart, rhsEnd - rhsStart);
                } else if (macroKind == 1 && !startsWithPP) {
                    size_t expLen = 0;
                    char *exp = expand_rhs_macros(s, trimStart, trimEnd, ec->macros, &expLen);
                    if (exp) {
                        size_t expRhsEnd = find_rhs_end(exp, expLen, 0, isAssign);
                        size_t etStart = 0, etEnd = 0;
                        bool etPP = false;
                        trim_rhs(exp, 0, expRhsEnd, &etStart, &etEnd, &etPP);
                        sb_append(ec->out, s + rhsStart, trimStart - rhsStart);
                        if (etStart < etEnd && !is_constant_expr(exp, etStart, etEnd, ec->vars, ec->macros)) {
                            ec->rewrites++;
                            sb_append(ec->out, exp, etStart);
                            sb_append_cstr(ec->out, ec->helper);
                            sb_append(ec->out, "(", 1);
                            emit_range(exp, etStart, etEnd, ec, false, braceDepth, recDepth + 1);
                            sb_append(ec->out, ")", 1);
                            sb_append(ec->out, exp + etEnd, expRhsEnd - etEnd);
                        } else {
                            sb_append(ec->out, exp, expRhsEnd);
                        }
                        if (expRhsEnd < expLen) {
                            emit_range(exp, expRhsEnd, expLen, ec, false, braceDepth, recDepth + 1);
                        }
                        sb_append(ec->out, s + trimEnd, rhsEnd - trimEnd);
                        free(exp);
                    } else {
                        sb_append(ec->out, s + rhsStart, rhsEnd - rhsStart);
                    }
                } else {
                    ec->rewrites++;
                    if (startsWithPP) {
                        size_t hs = rhsStart;
                        while (hs < trimStart && is_hspace(s[hs])) hs++;
                        sb_append(ec->out, s + rhsStart, hs - rhsStart);
                        sb_append_cstr(ec->out, ec->helper);
                        sb_append(ec->out, "(", 1);
                        emit_range(s, hs, trimEnd, ec, false, braceDepth, recDepth + 1);
                        sb_append(ec->out, ")", 1);
                        sb_append(ec->out, s + trimEnd, rhsEnd - trimEnd);
                    } else {
                        sb_append(ec->out, s + rhsStart, trimStart - rhsStart);
                        sb_append_cstr(ec->out, ec->helper);
                        sb_append(ec->out, "(", 1);
                        emit_range(s, trimStart, trimEnd, ec, false, braceDepth, recDepth + 1);
                        sb_append(ec->out, ")", 1);
                        sb_append(ec->out, s + trimEnd, rhsEnd - trimEnd);
                    }
                }
            } else {
                sb_append(ec->out, s + rhsStart, rhsEnd - rhsStart);
            }
            size_t tail = rhsEnd;
            while (tail > rhsStart && is_hspace(s[tail - 1])) tail--;
            lineStart = (tail > rhsStart && s[tail - 1] == '\n');
            i = rhsEnd;
            continue;
        }

        sb_append(ec->out, s + i, 1);
        i++;
    }
}

static bool pick_helper_name(const char *src, char out[24]) {
    if (!strstr(src, "ck_sa")) {
        memcpy(out, "ck_sa", 6);
        return true;
    }
    for (unsigned n = 0; n < 100000; n++) {
        snprintf(out, 24, "ck_sa%u", n);
        if (!strstr(src, out)) return true;
    }
    return false;
}

char *couch_gl_rewrite_a8_shifts(const char *src) {
    if (!src || !strstr(src, ">>")) return NULL;
    size_t len = strlen(src);
    size_t afterVersion = 0, versionNextLine = 0;
    if (!match_version_300_es(src, len, &afterVersion, &versionNextLine)) return NULL;

    size_t insertPos = 0, insertLine = 0;
    find_insert_point(src, len, afterVersion, versionNextLine, &insertPos, &insertLine);
    if (insertPos >= len) return NULL;

    char helper[24];
    if (!pick_helper_name(src, helper)) return NULL;

    MacroTable macros = {0};
    int ppIfDepth = 0;
    seed_preamble_macros(src, insertPos, &macros, &ppIfDepth);
    if (macros.oom) {
        macro_table_free(&macros);
        return NULL;
    }

    VarScope vars = {0};
    StrBuf body = {0};
    EmitCtx ec = { .helper = helper, .macros = &macros, .vars = &vars, .ppIfDepth = ppIfDepth, .out = &body, .rewrites = 0 };
    emit_range(src, insertPos, len, &ec, true, 0, 0);
    bool macroOom = macros.oom;
    macro_table_free(&macros);
    if (body.oom || macroOom || ec.bailout || ec.rewrites == 0) {
        free(body.data);
        return NULL;
    }

    // Use `%s_p` for the parameter name so a preamble `#define n 1` cannot corrupt helper signatures.
    char prologue[1024];
    int pn = snprintf(prologue, sizeof(prologue),
        "highp uint %s(highp uint %s_p){return %s_p&31u;}\n"
        "highp int %s(highp int %s_p){return %s_p&31;}\n"
        "highp uvec2 %s(highp uvec2 %s_p){return %s_p&31u;}\n"
        "highp uvec3 %s(highp uvec3 %s_p){return %s_p&31u;}\n"
        "highp uvec4 %s(highp uvec4 %s_p){return %s_p&31u;}\n"
        "highp ivec2 %s(highp ivec2 %s_p){return %s_p&31;}\n"
        "highp ivec3 %s(highp ivec3 %s_p){return %s_p&31;}\n"
        "highp ivec4 %s(highp ivec4 %s_p){return %s_p&31;}\n"
        "#line %zu\n",
        helper, helper, helper,
        helper, helper, helper,
        helper, helper, helper,
        helper, helper, helper,
        helper, helper, helper,
        helper, helper, helper,
        helper, helper, helper,
        helper, helper, helper,
        insertLine);
    if (pn < 0 || (size_t)pn >= sizeof(prologue)) {
        free(body.data);
        return NULL;
    }

    StrBuf full = {0};
    sb_reserve(&full, insertPos + (size_t)pn + body.len);
    sb_append(&full, src, insertPos);
    sb_append(&full, prologue, (size_t)pn);
    sb_append(&full, body.data, body.len);
    free(body.data);
    if (full.oom) {
        free(full.data);
        return NULL;
    }
    return full.data;
}
