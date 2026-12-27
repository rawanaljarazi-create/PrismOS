#ifndef PRISM_CSOPS_H
#define PRISM_CSOPS_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define PRISM_CS_OPS_STATUS     0u
#define PRISM_CS_ADHOC          0x00000002u
#define PRISM_CS_GET_TASK_ALLOW 0x00000004u
#define PRISM_CS_DEBUGGED       0x10000000u

typedef struct {
    bool     supported;
    bool     is_debugged;
    bool     has_get_task_allow;
    bool     is_adhoc;
    bool     wx_write_protect_supported;
    uint32_t raw_flags;
    int      last_errno;
} prism_jit_status_t;

prism_jit_status_t prism_jit_query_status(void);
void prism_jit_set_write_protect(bool enable_exec);

#ifdef __cplusplus
}
#endif

#endif /* PRISM_CSOPS_H */
