#ifndef QEMULoader_h
#define QEMULoader_h

#include <stdbool.h>

/// iPadOS can't launch helper programs, so QEMU is a library loaded into the
/// app and run on a thread of its own.
///
/// Loads the QEMU library at dylib_path and runs qemu_init + its main loop
/// with argv on a new thread. on_exit is called on that thread when QEMU
/// finishes (guest shut down, quit, or a fatal error), with QEMU's status.
/// Returns 0 if QEMU was started, or -1 with a message in error (if given).
/// QEMU keeps global state, so it can only run once per app launch.
int ppc_qemu_start(const char *dylib_path, int argc, const char **argv,
                   void (*on_exit)(int status), char *error, int error_size);

/// True once a debugger (StikDebug, or Xcode) has attached at least once
/// since launch, which is what lets QEMU's JIT map executable memory.
bool ppc_jit_enabled(void);

/// What happened to the JIT region Boot Chime prepares at launch; written
/// to qemu.log.
const char *ppc_jit_region_status(void);

#endif
