# Boot Chime

Classic Macs on a modern Mac and on the iPad. One app, three machines:

| Machine | What it is | Runs on |
|---|---|---|
| **Leopard** | Mac OS X 10.5 + Xcode 3.1.2 on an emulated Power Mac G4, for building PowerPC apps | QEMU |
| **Mac OS 9** | Mac OS 9.2.2 with sound | QEMU with the Screamer sound chip |
| **Macintosh 128K** | The 1984 Mac: 68000, 512 × 342, sound | Mini vMac's core, in-process |

- **Mac app** (`App/`, Swift Package): the guest screen in a native window, Suspend/Resume
  for Leopard, a shared folder and Terminal over SSH, and `scripts/ppcbuild` to build
  PowerPC binaries from the host.
- **iPad app** (`iPad/`, XcodeGen): the same disks straight from an external SSD, with
  QEMU's JIT. It's sideloaded only (SideStore + StikDebug + LiveContainer), with
  touch, trackpad, keyboard and Apple Pencil input. See [iPad/README.md](iPad/README.md).

## What's not in this repository

You supply these yourself:

- Disk images: `Leopard.qcow2`, `MacOS9.qcow2` (see `scripts/install-leopard.sh`).
- For the 128K: a Macintosh 128K ROM and System disk images in `Mac128K/`.
- Generated folders: QEMU builds, the gathered Mini vMac core (`vmac/build-vmac.sh`),
  and the iPad's Xcode project (`xcodegen generate`).

## Building

```bash
scripts/make-app.sh              # Mac app -> ~/Applications/Boot Chime.app
scripts/build-qemu-screamer.sh   # QEMU with sound, for Mac OS 9
vmac/build-vmac.sh               # Mini vMac core, for the 128K
iPad/scripts/make-ipa.sh         # iPad app -> Boot Chime.ipa, for SideStore
```

## Credits

- [QEMU](https://www.qemu.org), with [UTM](https://github.com/utmapp/UTM)'s iOS
  port and Mark Cave-Ayland's Screamer branch. Changes are in `patches/` and
  `iPad/patches/`.
- [Mini vMac](https://www.gryphel.com/c/minivmac/) by Paul C. Pratt; the glue is
  `vmac/OSGLUPPC.c`.

## License

GPL-2.0, the same as QEMU and Mini vMac. See [LICENSE](LICENSE).
