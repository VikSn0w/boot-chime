#ifndef PPCVMac_h
#define PPCVMac_h

#include <stdbool.h>
#include <stdint.h>

/// PPC Studio's interface to Mini vMac, built as a Macintosh 128K (see
/// vmac/build-vmac.sh). The emulator runs on a thread of its own; the app
/// gets frames and sound through callbacks (on that thread) and feeds input
/// through the functions below (from any thread).
///
/// Screen: 512 x 342, 1 bit per pixel, 64 bytes per row, most significant
/// bit first, 1 = black. Sound: 8-bit unsigned mono, centred on 0x80, at
/// PPC_VMAC_SOUND_RATE samples per second.

#define PPC_VMAC_WIDTH 512
#define PPC_VMAC_HEIGHT 342
#define PPC_VMAC_SOUND_RATE 22254.54

typedef void (*ppc_vmac_frame_fn)(const uint8_t *bits, void *context);
typedef void (*ppc_vmac_sound_fn)(const uint8_t *samples, int count, void *context);
typedef void (*ppc_vmac_exit_fn)(void *context);

/// Loads the ROM, inserts up to two floppy images (400K .dsk/.image files,
/// opened read-write if possible) and starts the 128K. Returns 0, or -1 with
/// a message in error. After ppc_vmac_stop, calling it again switches the
/// same machine back on with the given disks (the ROM is already loaded).
int ppc_vmac_start(const char *rom_path, const char *const *disk_paths, int disk_count,
                   ppc_vmac_frame_fn on_frame, ppc_vmac_sound_fn on_sound,
                   ppc_vmac_exit_fn on_exit, void *context,
                   char *error, int error_size);

/// key: a classic Mac virtual key code (the same as macOS's kVK_ values).
void ppc_vmac_key(int key, bool down);
/// Absolute position on the 512 x 342 screen.
void ppc_vmac_mouse(int h, int v);
void ppc_vmac_button(bool down);
/// Inserts another floppy image into a free drive.
void ppc_vmac_insert_disk(const char *path);
/// Pauses or resumes emulation (e.g. while the app is in the background).
void ppc_vmac_set_paused(bool paused);
/// Switches the Mac off (there is no shutdown on a 128K): resets it, ejects
/// the disks and pauses until ppc_vmac_start is called again. Disk writes
/// are flushed as they happen.
void ppc_vmac_stop(void);

#endif
