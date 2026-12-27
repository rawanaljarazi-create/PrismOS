#include "PrismCSOps.h"

#include <errno.h>
#include <unistd.h>

#if defined(__APPLE__)
#include <dlfcn.h>
#include <sys/types.h>

extern int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);

typedef int (*prism_jit_sup_fn)(void);
typedef void (*prism_jit_prot_fn)(int);

static prism_jit_sup_fn resolve_jit_sup(void) {
    static prism_jit_sup_fn fn = NULL;
    static bool done = false;
    if (!done) {
        fn = (prism_jit_sup_fn)dlsym(RTLD_DEFAULT, "pthread_jit_write_protect_supported_np");
        done = true;
    }
    return fn;
}

static prism_jit_prot_fn resolve_jit_prot(void) {
    static prism_jit_prot_fn fn = NULL;
    static bool done = false;
    if (!done) {
        fn = (prism_jit_prot_fn)dlsym(RTLD_DEFAULT, "pthread_jit_write_protect_np");
        done = true;
    }
    return fn;
}
#endif

prism_jit_status_t prism_jit_query_status(void) {
    prism_jit_status_t status = {0};

#if defined(__APPLE__)
    status.supported = true;
    uint32_t flags = 0;
    errno = 0;
    int rc = csops(getpid(), PRISM_CS_OPS_STATUS, &flags, sizeof(flags));
    if (rc == 0) {
        status.raw_flags = flags;
        status.is_debugged = (flags & PRISM_CS_DEBUGGED) != 0;
        status.has_get_task_allow = (flags & PRISM_CS_GET_TASK_ALLOW) != 0;
        status.is_adhoc = (flags & PRISM_CS_ADHOC) != 0;
    } else {
        status.last_errno = errno;
    }

#if defined(__arm64__)
    prism_jit_sup_fn sup = resolve_jit_sup();
    status.wx_write_protect_supported = (sup != NULL) && (sup() != 0);
#endif
#else
    status.supported = false;
    status.last_errno = ENOTSUP;
#endif

    return status;
}

void prism_jit_set_write_protect(bool enable_exec) {
#if defined(__APPLE__) && defined(__arm64__)
    prism_jit_sup_fn sup = resolve_jit_sup();
    prism_jit_prot_fn prot = resolve_jit_prot();
    if (sup != NULL && prot != NULL && sup() != 0) {
        prot(enable_exec ? 1 : 0);
    }
#else
    (void)enable_exec;
#endif
}
