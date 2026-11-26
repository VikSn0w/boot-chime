# Boot Chime for iPad

The iPad version of Boot Chime. It runs the same Leopard + Xcode 3.1 disk as
the Mac app, straight from the external SSD, with QEMU's JIT (near Mac speed).
It's for sideloading only: iPadOS allows JIT only to apps a debugger has
attached to, which the App Store doesn't permit.

## How it works

- iPadOS apps can't launch other programs, so QEMU is built as a library
  (`qemu-ppc-softmmu.framework`, from UTM's iOS-ready QEMU fork) and runs on a
  thread inside the app (`Sources/QEMULoader`).
- Same machine as on the Mac: `mac99,via=pmu`, G4, OpenBIOS, qemu_vga.ndrv.
  The disk is opened in place on the SSD through a Files bookmark.
- The screen comes over QEMU's VNC server on a local socket, using the Mac app's
  `VNCClient.swift`.
- The mouse is captured (pointer lock), and raw deltas go to the guest's USB
  mouse, so Leopard applies its own acceleration, like a real Mac. Keys go
  through as scancodes, and Leopard applies its own keyboard layout.
- When the app leaves the screen, the VM is paused, which also flushes the
  disk. iPadOS may end a backgrounded app, and the disk stays consistent.
- QEMU can only run once per launch. After Leopard shuts down, quit the app and
  open it again.

## Building

You only need to do this once, or after updating QEMU:

```bash
cd iPad/deps/build && ../../scripts/build-qemu-ios.sh -p ios -a arm64   # ~25 min
cd ../.. && scripts/stage-qemu.sh
```

This needs Homebrew's `meson`, `glib`, `gettext`, `bison`, `pkgconf`,
`ninja` and `xcodegen`. Sources land in `deps/` (not part of the project).
Build somewhere other than an exFAT drive if you can, and point the staging
step at it with `QEMU_SYSROOT=<build folder>/sysroot-iOS-arm64`.

Two patches go on top of UTM's QEMU:

- `patches/qemu-txm-optin.patch` makes QEMU's own `brk #0x69` request for
  JIT memory opt-in (`PPC_JIT_TXM=1`).
- `patches/qemu-jit-prealloc.patch` lets QEMU use a JIT region the app has
  already prepared (`PPC_JIT_PREALLOC`), see "Turning on JIT".

To test in the iPad Simulator instead of on the iPad, build with
`-p ios_simulator` and stage with `scripts/stage-qemu.sh iOS_Simulator`.

## Installing on the iPad

1. **Xcode › Settings › Accounts**: add your Apple ID (a free one works).
2. Copy `Signing.example.yml` to `Signing.yml` and put your team ID in it
   (Signing.yml stays out of git). Xcode shows it under Accounts as
   "Team ID". Then run `xcodegen generate`.
3. Plug the iPad into the Mac, unlock it, and tap **Trust**.
4. On the iPad, turn on **Settings › Privacy & Security › Developer Mode**.
5. Open `PPCStudioPad.xcodeproj`, pick the iPad as destination and press Run.
   The first time, the iPad asks you to trust the developer: **Settings ›
   General › VPN & Device Management**.

With a free Apple ID the app stops opening after 7 days. Press Run again to
renew it. Your Leopard disk is on the SSD, so nothing is lost.

### Without the Mac (SideStore)

To install and renew the app on the iPad alone, use
[SideStore](https://sidestore.io) instead of Xcode. It needs the Mac once:

1. On the Mac, run [iloader](https://github.com/nab138/iloader) with the iPad
   plugged in. It installs SideStore and places a pairing file for it and for
   StikDebug.
2. On the iPad, install **LocalDevVPN** from the App Store. SideStore and
   StikDebug use it to talk to the iPad itself.
3. In SideStore, install StikDebug, then `Boot Chime.ipa`. You can make the
   IPA with `scripts/make-ipa.sh`, and a copy is kept next to Leopard.qcow2 on
   the SSD. SideStore renews both every 7 days by itself, as long as
   LocalDevVPN is on.

Delete the Xcode-installed copy first. A free Apple ID allows only 3 sideloaded
apps (SideStore, StikDebug, Boot Chime).

## Turning on JIT (each launch)

Since iPadOS 27, every iPad except two old models (M1 included) uses the same
JIT protection as newer chips (TXM): generated code only runs in memory a
debugger prepared. Attaching and detaching straight away is no longer enough.
So Boot Chime, as soon as it launches under StikDebug, sets up QEMU's 256 MB
JIT region and asks the debugger to prepare it (`brk #0x69`, UTM's protocol;
`Sources/QEMULoader/QEMULoader.c`). StikDebug's script for UTM-style apps
(`jit/stikdebug-legacy.js`, bundled in the app) handles that and detaches.
QEMU then uses the prepared region. The first line of `qemu.log` says whether
it was prepared.

- **Inside LiveContainer** (tested on the M1 iPad Air, iPadOS 27.2.1):
  - Install StikDebug as a real app through SideStore, not inside
    LiveContainer.
  - In LiveContainer's settings, set the JIT enabler to **StikDebug**.
  - In Boot Chime's LiveContainer settings, turn on **Launch with JIT**, turn
    multitask off, and pick the script as **Script per avviare JIT** (a copy
    is in LiveContainer's folder on the iPad as `PPC Studio JIT script.js`).
- **As its own app:** tap **Enable JIT**. Boot Chime asks StikDebug
  (`stikjit://enable-jit?bundle-id=…&script-data=…`) to relaunch it with the
  bundled script. Not tested yet.
- **At the Mac:** launching from Xcode no longer gives working JIT on
  iPadOS 27. Xcode's debugger doesn't prepare JIT memory, and it stops at the
  launch-time `brk #0x69`. Use StikDebug.

LocalDevVPN must be on for StikDebug. Everything needs the `get-task-allow`
entitlement, which development signing (Xcode or SideStore) includes.

## Using it

1. Plug in the hub: SSD, keyboard, mouse (a powered hub is best).
2. Open Boot Chime with JIT (see above), then tap **Choose…** to pick
   `SIUME/PPCStudio/Leopard.qcow2` once. The app remembers it.
3. Choose **Start Leopard**. The mouse is captured right away. A two-finger tap
   on the screen shows the controls and frees the pointer.
4. Shut down from Leopard's Apple menu before unplugging the SSD.

Without a mouse, drag one finger to move the pointer and tap to click.
Apple Pencil works the same way on Leopard and Mac OS 9; on the Macintosh
128K it points exactly where it touches, and touching down holds the button
(drawing in MacPaint).

**Screen size** lists only the sizes Leopard offers with QEMU's Mac graphics
driver, best fit for the iPad first: 1440 × 1050 leaves thin bars (about 2 %
each side). None has the iPad's exact shape, and the driver ignores other
sizes. Leopard also switches, after the Apple logo, to the size last picked in
its **System Preferences › Displays**, so pick the same size there once.

If the app can't get enough memory for 2 GB, lower **Memory** on the setup
screen. Free (personal) Apple ID teams can't use the Extended Virtual
Addressing capability, so the app asks only for Increased Memory Limit.

QEMU's messages go to `qemu.log` in **Files › On My iPad › Boot Chime**.

## Mac OS 9

The setup screen switches between **Leopard** and **Mac OS 9**; each
remembers its own disk. The OS 9 disk is `MacOS9.qcow2` (on SIUME MINI for
the iPad; the Mac app uses its own copy on SIUME).

- Same G4 machine with USB keyboard and mouse (`via=pmu`). QEMU's ADB mouse
  makes the pointer jump to the screen corners once OS 9's desktop is up.
- At most 1.5 GB of memory, OS 9's limit.
- Sound: UTM's QEMU includes the Screamer sound chip, paced by emulated
  time, and its OpenBIOS describes it to OS 9. QEMU has no audio output on
  iPadOS, so Screamer plays into a silent backend (`-audiodev none`) and
  QEMU's VNC server streams the sound to the app (VNC audio extension,
  `-vnc …,audiodev=`). `AudioOutput.swift` plays it with AVAudioEngine and
  drops anything beyond 0.3 s of backlog, so it can't drift late.
- OS 9 starts at the screen size it saved last; set it in its **Monitors**
  control panel.
- Shut down from the **Special** menu.

## Macintosh 128K

The third choice on the setup screen. It runs Mini vMac 37.03 (GPL),
configured as a 128K, inside the app: `vmac/build-vmac.sh` downloads it,
generates the 128K configuration and gathers the core into `vmac/core`;
`vmac/OSGLUPPC.c` is Boot Chime's glue (frames, sound, input) and
`App/Sources/Mac128K.swift` the Swift side, shared with the Mac app.

- No JIT needed: Mini vMac interprets the 68000, which is easy at 8 MHz.
- Pick the ROM (64 KB, checksum 28BA61CE) and, optionally, a 400K System
  disk (System 1.x or 2.x; later Systems don't fit in 128 KB). Without a
  disk it shows the floppy with the question mark.
- The pointer follows the captured mouse or a dragged finger; any button
  clicks. Keys go through as Mac key codes (`HIDKeyMap.macKey`).
- Menus open only while the button is held, as in 1984: with a finger,
  touch and hold, then drag (on every machine, that drags with the button
  down). A quick drag just moves the pointer.
- More programs: Insert Floppy… in the controls (two-finger tap) puts
  another 400K disk in the 128K's second drive; eject it from the Finder.
- A 128K has no Shut Down: when its floppy is quiet, Force Stop is the power
  switch, and the setup screen comes back. Disk writes are saved at once.

