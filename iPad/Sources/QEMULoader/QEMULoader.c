#include "QEMULoader.h"

#include <dlfcn.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// Not in the public SDK, but part of libsystem (UTM uses the same check).
extern int csops(pid_t pid, unsigned int ops, void *useraddr, size_t usersize);
#define CS_OPS_STATUS 0
#define CS_DEBUGGED 0x10000000

#include <TargetConditionals.h>

bool ppc_jit_enabled(void) {
#if TARGET_OS_SIMULATOR
    return true;  // the Simulator runs as an ordinary Mac process
#endif
    int flags = 0;
    return csops(getpid(), CS_OPS_STATUS, &flags, sizeof(flags)) == 0 && (flags & CS_DEBUGGED);
}

typedef struct {
    int (*qemu_init)(int, const char **, const char **);
    int (*qemu_main_loop)(void);
    void (*qemu_cleanup)(int);
    int argc;
    const char **argv;
    void (*on_exit)(int);
} qemu_run_t;

static pthread_t qemu_thread;
static qemu_run_t run;

extern char **environ;

static void *qemu_thread_main(void *unused) {
    (void)unused;
    run.qemu_init(run.argc, run.argv, (const char **)environ);
    int status = run.qemu_main_loop();
    run.qemu_cleanup(status);
    if (run.on_exit) run.on_exit(status);
    return NULL;
}

// QEMU calls exit() on fatal errors. Only end its own thread, not the app.
static void at_exit_hook(void) {
    if (pthread_equal(pthread_self(), qemu_thread)) {
        if (run.on_exit) run.on_exit(1);
        pthread_exit(NULL);
    }
}

int ppc_qemu_start(const char *dylib_path, int argc, const char **argv,
                   void (*on_exit)(int status), char *error, int error_size) {
    static bool started = false;
    if (started) {
        snprintf(error, error_size, "QEMU already ran in this session");
        return -1;
    }
    void *lib = dlopen(dylib_path, RTLD_LOCAL | RTLD_NOW);
    if (!lib) {
        snprintf(error, error_size, "%s", dlerror());
        return -1;
    }
    run.qemu_init = dlsym(lib, "qemu_init");
    run.qemu_main_loop = dlsym(lib, "qemu_main_loop");
    run.qemu_cleanup = dlsym(lib, "qemu_cleanup");
    if (!run.qemu_init || !run.qemu_main_loop || !run.qemu_cleanup) {
        snprintf(error, error_size, "QEMU library is missing its entry points");
        return -1;
    }
    // QEMU's argv must outlive this call.
    run.argc = argc;
    run.argv = calloc(argc + 1, sizeof(char *));
    for (int i = 0; i < argc; i++) run.argv[i] = strdup(argv[i]);
    run.on_exit = on_exit;
    atexit(at_exit_hook);

    pthread_attr_t attr;
    pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr, 8 << 20);  // QEMU's main loop expects a main-thread-sized stack
    pthread_attr_set_qos_class_np(&attr, QOS_CLASS_USER_INTERACTIVE, 0);
    int rc = pthread_create(&qemu_thread, &attr, qemu_thread_main, NULL);
    pthread_attr_destroy(&attr);
    if (rc != 0) {
        snprintf(error, error_size, "could not start QEMU's thread (%d)", rc);
        return -1;
    }
    started = true;
    return 0;
}

#include <mach/mach.h>

// MARK: - JIT region

#include <errno.h>
#include <sys/mman.h>
#include <sys/sysctl.h>

extern kern_return_t mach_vm_remap(vm_map_t, mach_vm_address_t *, mach_vm_size_t, mach_vm_offset_t, int,
                                   vm_map_t, mach_vm_address_t, boolean_t, vm_prot_t *, vm_prot_t *, vm_inherit_t);

static char jit_region_status[160] = "not prepared";

static bool debugger_attached(void) {
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()};
    struct kinfo_proc info = {0};
    size_t size = sizeof(info);
    return sysctl(mib, 4, &info, &size, NULL, 0) == 0 && (info.kp_proc.p_flag & P_TRACED);
}

// On iPadOS 26+ (and on every iPad with iPadOS 27, M1 included) generated
// code only runs in memory that a debugger prepared. StikDebug's script for
// UTM-style apps waits for one "brk #0x69" with the region in x0/x1, prepares
// it, and detaches. QEMU itself starts much later, so the region is set up
// here, as soon as the app loads, and handed to QEMU (PPC_JIT_PREALLOC, see
// patches/qemu-jit-prealloc.patch). Same steps as UTM's QEMU.
__attribute__((constructor))
static void prepare_jit_region(void) {
    if (!debugger_attached()) {
        snprintf(jit_region_status, sizeof(jit_region_status), "no debugger attached at launch");
        return;
    }
    const size_t size = 256 << 20;  // matches -accel tcg,tb-size=256
    void *rw = mmap(NULL, size, PROT_READ | PROT_EXEC, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (rw == MAP_FAILED) {
        snprintf(jit_region_status, sizeof(jit_region_status), "mmap: %s", strerror(errno));
        return;
    }
    mach_vm_address_t rx = 0;
    vm_prot_t cur, max;
    kern_return_t kr = mach_vm_remap(mach_task_self(), &rx, size, 0, VM_FLAGS_ANYWHERE, mach_task_self(),
                                     (mach_vm_address_t)rw, false, &cur, &max, VM_INHERIT_NONE);
    if (kr != KERN_SUCCESS || mprotect((void *)rx, size, PROT_READ | PROT_EXEC) != 0) {
        snprintf(jit_region_status, sizeof(jit_region_status), "remap failed (%d)", kr);
        munmap(rw, size);
        return;
    }
    // The debugger's script handles this and moves past it.
    __asm__ volatile("mov x0, %0\n mov x1, %1\n brk #0x69" :: "r"(rx), "r"(size) : "x0", "x1");
    if (mprotect(rw, size, PROT_READ | PROT_WRITE) != 0) {
        snprintf(jit_region_status, sizeof(jit_region_status), "mprotect rw: %s", strerror(errno));
        return;
    }
    char value[64];
    snprintf(value, sizeof(value), "%llx,%llx,%llx", (unsigned long long)(uintptr_t)rw,
             (unsigned long long)rx, (unsigned long long)size);
    setenv("PPC_JIT_PREALLOC", value, 1);
    snprintf(jit_region_status, sizeof(jit_region_status), "prepared %s", value);
}

const char *ppc_jit_region_status(void) {
    return jit_region_status;
}
