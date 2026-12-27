#ifndef PRISM_JIT_ENGINE_H
#define PRISM_JIT_ENGINE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    bool     ok;
    bool     used_map_jit;
    uint64_t elapsed_us;
    uint32_t returned_value;
    int      err;
    char     detail[160];
} prism_jit_probe_result_t;

typedef struct {
    bool     ok;
    bool     used_jit;
    int32_t  exit_code;
    uint64_t compile_us;
    uint64_t exec_us;
    char     error[256];
} prism_jit_exec_result_t;

typedef void (*prism_output_cb_t)(const char *data, size_t len, bool is_stderr, void *ctx);

/// Emits and executes a real native machine-code function (ARM64 on iOS, x86_64 on Linux tests)
/// inside a JIT-mapped page to verify W^X execution is genuinely active, not just flagged.
/// On Apple platforms, refuses safely with EPERM if CS_DEBUGGED is not set.
prism_jit_probe_result_t prism_jit_run_page_probe(void);

/// Returns true when compiled with the real upstream MIR AArch64/x86_64 JIT backend.
bool prism_jit_has_mir_backend(void);

/// Compiles and executes C11 source via upstream c2mir + MIR native JIT (or MIR interpreter
/// if require_jit is false and CS_DEBUGGED is not active).
prism_jit_exec_result_t prism_jit_run_c_source(
    const char *name,
    const char *c_source,
    bool require_jit,
    prism_output_cb_t output_cb,
    void *cb_ctx
);

/// Loads and executes MIR text IR via upstream MIR native JIT (or MIR interpreter
/// if require_jit is false and CS_DEBUGGED is not active).
prism_jit_exec_result_t prism_jit_run_mir_text(
    const char *name,
    const char *mir_text,
    bool require_jit,
    prism_output_cb_t output_cb,
    void *cb_ctx
);

/// Signals any running guest payload polling prism_should_stop() to stop cleanly.
void prism_jit_request_stop(void);

#ifdef __cplusplus
}
#endif

#endif /* PRISM_JIT_ENGINE_H */
