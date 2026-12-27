#define _DARWIN_C_SOURCE 1
#define _GNU_SOURCE 1

#include "PrismJITEngine.h"
#include "PrismCSOps.h"

#include <errno.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#if defined(__APPLE__)
#include <libkern/OSCacheControl.h>
#endif

static void *const kPrismMmapFailed = MAP_FAILED;

#if defined(PRISM_HAVE_MIR)
#undef MAP_FAILED
#include "mir.h"
#include "mir-gen.h"
#include "c2mir.h"
#endif

static atomic_bool g_stop_requested = false;

static uint64_t prism_now_us(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000ULL + (uint64_t)ts.tv_nsec / 1000ULL;
}

static void prism_flush_icache(void *addr, size_t len) {
#if defined(__APPLE__)
    sys_icache_invalidate(addr, len);
#elif defined(__GNUC__) || defined(__clang__)
    __builtin___clear_cache((char *)addr, (char *)addr + len);
#else
    (void)addr;
    (void)len;
#endif
}

void prism_jit_request_stop(void) {
    atomic_store(&g_stop_requested, true);
}

bool prism_jit_has_mir_backend(void) {
#if defined(PRISM_HAVE_MIR)
    return true;
#else
    return false;
#endif
}

prism_jit_probe_result_t prism_jit_run_page_probe(void) {
    prism_jit_probe_result_t res;
    memset(&res, 0, sizeof(res));

#if defined(__APPLE__)
    prism_jit_status_t st = prism_jit_query_status();
    if (!st.is_debugged) {
        res.ok = false;
        res.err = EPERM;
        snprintf(res.detail, sizeof(res.detail),
                 "CS_DEBUGGED not set (flags=0x%08X); attach StikJIT or StikDebug first.",
                 st.raw_flags);
        return res;
    }
#endif

    long page_sz_l = sysconf(_SC_PAGESIZE);
    size_t page_sz = (page_sz_l > 0) ? (size_t)page_sz_l : 16384u;
    uint64_t t0 = prism_now_us();

    void *mem = kPrismMmapFailed;
    bool used_map_jit = false;

#if defined(__APPLE__) && defined(MAP_JIT)
    mem = mmap(NULL, page_sz, PROT_READ | PROT_WRITE | PROT_EXEC,
               MAP_PRIVATE | MAP_ANON | MAP_JIT, -1, 0);
    if (mem != kPrismMmapFailed) {
        used_map_jit = true;
    }
#endif

    if (mem == kPrismMmapFailed) {
        mem = mmap(NULL, page_sz, PROT_READ | PROT_WRITE,
                   MAP_PRIVATE | MAP_ANON, -1, 0);
        if (mem == kPrismMmapFailed) {
            res.ok = false;
            res.err = errno;
            snprintf(res.detail, sizeof(res.detail), "mmap failed (errno=%d)", errno);
            return res;
        }
    }

    if (used_map_jit) {
        prism_jit_set_write_protect(false);
    }

#if defined(__aarch64__) || defined(__arm64__)
    /* movz w0, #0x1337 ; ret */
    const uint32_t code[2] = { 0x528266E0u, 0xD65F03C0u };
    memcpy(mem, code, sizeof(code));
    size_t code_len = sizeof(code);
#elif defined(__x86_64__)
    /* mov eax, 0x1337 ; ret */
    const uint8_t code[6] = { 0xB8, 0x37, 0x13, 0x00, 0x00, 0xC3 };
    memcpy(mem, code, sizeof(code));
    size_t code_len = sizeof(code);
#else
    munmap(mem, page_sz);
    res.ok = false;
    res.err = ENOTSUP;
    snprintf(res.detail, sizeof(res.detail), "Unsupported CPU architecture for JIT probe");
    return res;
#endif

    if (used_map_jit) {
        prism_jit_set_write_protect(true);
    } else if (mprotect(mem, page_sz, PROT_READ | PROT_EXEC) != 0) {
        int e = errno;
        munmap(mem, page_sz);
        res.ok = false;
        res.err = e;
        snprintf(res.detail, sizeof(res.detail),
                 "mprotect(PROT_READ|PROT_EXEC) failed (errno=%d)", e);
        return res;
    }

    prism_flush_icache(mem, code_len);

    typedef uint32_t (*probe_fn_t)(void);
    probe_fn_t fn = NULL;
    memcpy(&fn, &mem, sizeof(fn));
    uint32_t val = fn();

    uint64_t t1 = prism_now_us();
    munmap(mem, page_sz);

    res.used_map_jit = used_map_jit;
    res.elapsed_us = (t1 >= t0) ? (t1 - t0) : 0;
    res.returned_value = val;
    res.ok = (val == 0x1337u);
    if (res.ok) {
        snprintf(res.detail, sizeof(res.detail),
                 "Native JIT page executed cleanly (0x%X in %llu us, %s).",
                 val, (unsigned long long)res.elapsed_us,
                 used_map_jit ? "MAP_JIT W^X" : "RW->RX mprotect");
    } else {
        res.err = EIO;
        snprintf(res.detail, sizeof(res.detail),
                 "JIT probe returned unexpected value 0x%X (expected 0x1337).", val);
    }
    return res;
}

#if defined(PRISM_HAVE_MIR)

typedef struct {
    prism_output_cb_t cb;
    void *ctx;
} prism_exec_io_t;

static _Thread_local prism_exec_io_t t_io = { NULL, NULL };

static void prism_emit_output(const char *s, size_t len, bool is_stderr) {
    if (t_io.cb != NULL && s != NULL && len > 0) {
        t_io.cb(s, len, is_stderr, t_io.ctx);
    }
}

/* Host functions exported to JIT-compiled guest C / MIR modules */
static int prism_guest_print(const char *s) {
    if (s == NULL) return 0;
    size_t len = strlen(s);
    prism_emit_output(s, len, false);
    return (int)len;
}

static int prism_guest_println(const char *s) {
    int n = 0;
    if (s != NULL) {
        size_t len = strlen(s);
        prism_emit_output(s, len, false);
        n = (int)len;
    }
    prism_emit_output("\n", 1, false);
    return n + 1;
}

static int prism_guest_printf(const char *fmt, ...) {
    char buf[1024];
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(buf, sizeof(buf), fmt, ap);
    va_end(ap);
    if (n > 0) {
        size_t out_len = ((size_t)n < sizeof(buf)) ? (size_t)n : (sizeof(buf) - 1);
        prism_emit_output(buf, out_len, false);
    }
    return n;
}

static uint64_t prism_guest_time_us(void) {
    return prism_now_us();
}

static int prism_guest_should_stop(void) {
    return atomic_load(&g_stop_requested) ? 1 : 0;
}

/* Custom W^X MIR code allocator safe for iOS StikJIT / Apple Silicon / Linux */
typedef struct {
    bool use_map_jit;
} prism_code_alloc_state_t;

static void *prism_mir_mem_map(size_t len, void *user_data) {
    prism_code_alloc_state_t *st = (prism_code_alloc_state_t *)user_data;
    void *p = kPrismMmapFailed;
#if defined(__APPLE__) && defined(MAP_JIT)
    p = mmap(NULL, len, PROT_READ | PROT_WRITE | PROT_EXEC,
             MAP_PRIVATE | MAP_ANON | MAP_JIT, -1, 0);
    if (p != kPrismMmapFailed) {
        if (st) st->use_map_jit = true;
        return p;
    }
#endif
    if (st) st->use_map_jit = false;
    p = mmap(NULL, len, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
    return (p == kPrismMmapFailed) ? NULL : p;
}

static int prism_mir_mem_unmap(void *addr, size_t len, void *user_data) {
    (void)user_data;
    return munmap(addr, len);
}

static int prism_mir_mem_protect(void *addr, size_t len, MIR_mem_protect_t prot, void *user_data) {
    prism_code_alloc_state_t *st = (prism_code_alloc_state_t *)user_data;
    if (st != NULL && st->use_map_jit) {
        if (prot == PROT_WRITE_EXEC) {
            prism_jit_set_write_protect(false);
        } else {
            prism_jit_set_write_protect(true);
            prism_flush_icache(addr, len);
        }
        return 0;
    }
    int native_prot = (prot == PROT_WRITE_EXEC)
        ? (PROT_READ | PROT_WRITE)
        : (PROT_READ | PROT_EXEC);
    int rc = mprotect(addr, len, native_prot);
    if (rc == 0 && prot == PROT_READ_EXEC) {
        prism_flush_icache(addr, len);
    }
    return rc;
}

typedef struct {
    const char *src;
    size_t pos;
    size_t len;
} prism_str_reader_t;

static int prism_str_getc(void *data) {
    prism_str_reader_t *r = (prism_str_reader_t *)data;
    if (r->pos >= r->len) return EOF;
    return (unsigned char)r->src[r->pos++];
}

static void prism_c2mir_log(void *instance, c2mir_log_type type, const c2mir_pos *pos,
                            const char *message, va_list args) {
    (void)instance;
    char body[512];
    vsnprintf(body, sizeof(body), message, args);
    char line[640];
    const char *prefix = (type == c2mir_log_warning) ? "warning" : "error";
    int n;
    if (pos != NULL && pos->fname != NULL) {
        n = snprintf(line, sizeof(line), "%s:%d:%d: %s: %s\n",
                     pos->fname, pos->lno, pos->ln_pos, prefix, body);
    } else {
        n = snprintf(line, sizeof(line), "c2mir: %s: %s\n", prefix, body);
    }
    if (n > 0) {
        size_t len = ((size_t)n < sizeof(line)) ? (size_t)n : (sizeof(line) - 1);
        prism_emit_output(line, len, true);
    }
}

static void prism_register_externals(MIR_context_t ctx) {
    MIR_load_external(ctx, "prism_print", (void *)prism_guest_print);
    MIR_load_external(ctx, "prism_println", (void *)prism_guest_println);
    MIR_load_external(ctx, "prism_printf", (void *)prism_guest_printf);
    MIR_load_external(ctx, "prism_time_us", (void *)prism_guest_time_us);
    MIR_load_external(ctx, "prism_should_stop", (void *)prism_guest_should_stop);
    MIR_load_external(ctx, "puts", (void *)prism_guest_println);
    MIR_load_external(ctx, "printf", (void *)prism_guest_printf);
    MIR_load_external(ctx, "malloc", (void *)malloc);
    MIR_load_external(ctx, "calloc", (void *)calloc);
    MIR_load_external(ctx, "realloc", (void *)realloc);
    MIR_load_external(ctx, "free", (void *)free);
    MIR_load_external(ctx, "memcpy", (void *)memcpy);
    MIR_load_external(ctx, "memset", (void *)memset);
    MIR_load_external(ctx, "strlen", (void *)strlen);
    MIR_load_external(ctx, "snprintf", (void *)snprintf);
}

static MIR_item_t prism_find_main(MIR_context_t ctx) {
    DLIST(MIR_module_t) *mods = MIR_get_module_list(ctx);
    for (MIR_module_t m = DLIST_HEAD(MIR_module_t, *mods);
         m != NULL;
         m = DLIST_NEXT(MIR_module_t, m)) {
        for (MIR_item_t item = DLIST_HEAD(MIR_item_t, m->items);
             item != NULL;
             item = DLIST_NEXT(MIR_item_t, item)) {
            if (item->item_type == MIR_func_item &&
                strcmp(item->u.func->name, "main") == 0) {
                return item;
            }
        }
    }
    return NULL;
}

static prism_jit_exec_result_t prism_run_mir_internal(
    const char *name,
    const char *source,
    bool is_c_source,
    bool require_jit,
    prism_output_cb_t output_cb,
    void *cb_ctx
) {
    prism_jit_exec_result_t res;
    memset(&res, 0, sizeof(res));

    if (source == NULL || source[0] == '\0') {
        snprintf(res.error, sizeof(res.error), "Empty source payload.");
        return res;
    }

    bool can_jit = true;
#if defined(__APPLE__)
    prism_jit_status_t st = prism_jit_query_status();
    can_jit = st.is_debugged;
#endif

    if (require_jit && !can_jit) {
        snprintf(res.error, sizeof(res.error),
                 "StikJIT (CS_DEBUGGED) is required for native ARM64 JIT execution.");
        return res;
    }

    atomic_store(&g_stop_requested, false);
    t_io.cb = output_cb;
    t_io.ctx = cb_ctx;

    prism_code_alloc_state_t alloc_state = { false };
    struct MIR_code_alloc code_alloc = {
        .mem_map = prism_mir_mem_map,
        .mem_unmap = prism_mir_mem_unmap,
        .mem_protect = prism_mir_mem_protect,
        .user_data = &alloc_state
    };

    uint64_t t_compile_start = prism_now_us();
    MIR_context_t ctx = MIR_init2(NULL, &code_alloc);
    if (ctx == NULL) {
        t_io.cb = NULL;
        t_io.ctx = NULL;
        snprintf(res.error, sizeof(res.error), "MIR_init2 failed.");
        return res;
    }

    if (is_c_source) {
        c2mir_init(ctx);
        struct c2mir_options ops;
        memset(&ops, 0, sizeof(ops));
        ops.console_log = prism_c2mir_log;
        prism_str_reader_t reader = { source, 0, strlen(source) };
        int compiled = c2mir_compile(ctx, &ops, prism_str_getc, &reader,
                                     (name && name[0]) ? name : "guest.c", NULL);
        c2mir_finish(ctx);
        if (!compiled) {
            MIR_finish(ctx);
            t_io.cb = NULL;
            t_io.ctx = NULL;
            snprintf(res.error, sizeof(res.error), "C11 compilation failed (see console stderr).");
            return res;
        }
    } else {
        MIR_scan_string(ctx, source);
    }

    DLIST(MIR_module_t) *mods = MIR_get_module_list(ctx);
    for (MIR_module_t m = DLIST_HEAD(MIR_module_t, *mods);
         m != NULL;
         m = DLIST_NEXT(MIR_module_t, m)) {
        MIR_load_module(ctx, m);
    }

    MIR_item_t main_item = prism_find_main(ctx);
    if (main_item == NULL) {
        MIR_finish(ctx);
        t_io.cb = NULL;
        t_io.ctx = NULL;
        snprintf(res.error, sizeof(res.error), "No 'int main(void)' entry point found.");
        return res;
    }

    prism_register_externals(ctx);

    if (can_jit) {
        MIR_gen_init(ctx);
        MIR_link(ctx, MIR_set_gen_interface, NULL);
        typedef int (*main_fn_t)(void);
        void *fn_ptr = MIR_gen(ctx, main_item);
        uint64_t t_compile_end = prism_now_us();
        res.compile_us = (t_compile_end >= t_compile_start) ? (t_compile_end - t_compile_start) : 0;

        if (fn_ptr == NULL) {
            MIR_gen_finish(ctx);
            MIR_finish(ctx);
            t_io.cb = NULL;
            t_io.ctx = NULL;
            snprintf(res.error, sizeof(res.error), "MIR_gen returned NULL for main().");
            return res;
        }

        main_fn_t main_fn = NULL;
        memcpy(&main_fn, &fn_ptr, sizeof(main_fn));

        uint64_t t_exec_start = prism_now_us();
        int rc = main_fn();
        uint64_t t_exec_end = prism_now_us();

        res.exec_us = (t_exec_end >= t_exec_start) ? (t_exec_end - t_exec_start) : 0;
        res.exit_code = (int32_t)rc;
        res.used_jit = true;
        res.ok = true;

        MIR_gen_finish(ctx);
    } else {
        MIR_link(ctx, MIR_set_interp_interface, NULL);
        uint64_t t_compile_end = prism_now_us();
        res.compile_us = (t_compile_end >= t_compile_start) ? (t_compile_end - t_compile_start) : 0;

        MIR_val_t ret_val;
        memset(&ret_val, 0, sizeof(ret_val));
        uint64_t t_exec_start = prism_now_us();
        MIR_interp(ctx, main_item, &ret_val, 0);
        uint64_t t_exec_end = prism_now_us();

        res.exec_us = (t_exec_end >= t_exec_start) ? (t_exec_end - t_exec_start) : 0;
        res.exit_code = (int32_t)ret_val.i;
        res.used_jit = false;
        res.ok = true;
    }

    MIR_finish(ctx);
    t_io.cb = NULL;
    t_io.ctx = NULL;
    return res;
}

#endif /* PRISM_HAVE_MIR */

prism_jit_exec_result_t prism_jit_run_c_source(
    const char *name,
    const char *c_source,
    bool require_jit,
    prism_output_cb_t output_cb,
    void *cb_ctx
) {
#if defined(PRISM_HAVE_MIR)
    return prism_run_mir_internal(name, c_source, true, require_jit, output_cb, cb_ctx);
#else
    (void)name; (void)c_source; (void)require_jit; (void)output_cb; (void)cb_ctx;
    prism_jit_exec_result_t res;
    memset(&res, 0, sizeof(res));
    snprintf(res.error, sizeof(res.error),
             "MIR backend not linked (build libmir.a via scripts/build_mir_ios.sh).");
    return res;
#endif
}

prism_jit_exec_result_t prism_jit_run_mir_text(
    const char *name,
    const char *mir_text,
    bool require_jit,
    prism_output_cb_t output_cb,
    void *cb_ctx
) {
#if defined(PRISM_HAVE_MIR)
    return prism_run_mir_internal(name, mir_text, false, require_jit, output_cb, cb_ctx);
#else
    (void)name; (void)mir_text; (void)require_jit; (void)output_cb; (void)cb_ctx;
    prism_jit_exec_result_t res;
    memset(&res, 0, sizeof(res));
    snprintf(res.error, sizeof(res.error),
             "MIR backend not linked (build libmir.a via scripts/build_mir_ios.sh).");
    return res;
#endif
}
