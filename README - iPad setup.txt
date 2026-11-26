LEOPARD ON THE iPAD (Boot Chime for iPad)
=========================================

Leopard.qcow2 in this folder is the same Mac OS X 10.5 + Xcode 3.1.2 system
that Boot Chime uses on the Mac. Both devices run it straight from this SSD.


GOLDEN RULE
-----------
Before unplugging the SSD, SHUT LEOPARD DOWN (Apple menu > Shut Down).
- Don't pull the drive while Leopard is running or paused.
- On the Mac, quitting Boot Chime SUSPENDS Leopard instead of shutting it
  down. Use More > Shut Down there before moving the drive. (If you forget,
  Boot Chime notices the disk was used elsewhere and boots normally instead
  of resuming, so nothing gets rolled back, but that session is lost.)


HARDWARE
--------
- A POWERED USB-C hub: SSD + keyboard + mouse draw more than the iPad likes
  to supply.
- Any USB keyboard and mouse, including original Apple USB ones.


INSTALLING THE APP
------------------
Once, with the Mac: run iloader with the iPad plugged in to install SideStore
and pairing files. On the iPad, install LocalDevVPN from the App Store, then in
SideStore install StikDebug and "Boot Chime.ipa" (in this folder). After that
the Mac isn't needed: SideStore renews the apps every 7 days by itself while
LocalDevVPN is on. Details: iPad/README.md.


EACH TIME
---------
1. Turn on LocalDevVPN. In LiveContainer, tap Avvia/Launch on Boot Chime.
   (Its LiveContainer settings: Launch with JIT on, multitask off, and
   "PPC Studio JIT script.js" as the JIT script; iPadOS 27 needs the
   script.) StikDebug opens, then Boot Chime comes back with "JIT enabled"
   ticked. (If Boot Chime is installed as its own app instead of inside
   LiveContainer, tap Enable JIT in it.)
2. The first time only: tap Choose... and pick SIUME > PPCStudio >
   Leopard.qcow2.
3. Tap Start Leopard. The mouse is captured for Leopard; a two-finger tap on
   the screen shows Boot Chime's controls and frees the pointer.
4. When done: Apple menu > Shut Down, then quit Boot Chime. QEMU runs once per
   launch, so open the app again to restart Leopard.

If you switch away from Boot Chime, Leopard pauses until you come back.

Screen size: Boot Chime's setup screen lists the sizes Leopard supports,
best fit first (1440 x 1050 on the iPad Air; thin bars remain, none of
Leopard's sizes has the iPad's shape). Leopard switches to the size last
picked in its own System Preferences > Displays after the Apple logo, so pick
the same size there once on each disk.


MAC OS 9
--------
Boot Chime also runs Mac OS 9.2.2 with sound. Pick "Mac OS 9" at the top of
the setup screen (on the Mac: in Boot Chime's window while stopped), then
choose its disk: MacOS9.qcow2 in this folder. The Mac and the iPad each have
their own copy (SIUME and SIUME MINI). Shut it down from its Special menu.
Its screen size is set in OS 9's Monitors control panel.


MACINTOSH 128K
--------------
The third choice: an original 1984 Macintosh 128K (Mini vMac). It needs
its ROM, Mac128K/Mac128K.ROM in this folder, and optionally a 400K System
disk (System 1.x or 2.x) in the same folder. On the Mac it loads both from
there; on the iPad pick them on the setup screen. No JIT needed. It has no
Shut Down: when the floppy is quiet, Switch Off / Force Stop is its power
switch.
Menus stay open only while the mouse button is held (with a finger: touch
and hold, then drag). To add programs, insert another floppy while it runs:
More > Insert Disk... on the Mac, Insert Floppy... in the iPad's controls.


BACK ON THE MAC
---------------
Shut Leopard down on the iPad, plug the SSD into the Mac and press Start in
Boot Chime. It boots this same disk, with everything you did on the iPad.
