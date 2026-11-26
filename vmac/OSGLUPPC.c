/*
	OSGLUPPC.c

	PPC Studio's platform glue for Mini vMac (the "OSGLU" layer every Mini
	vMac port provides), used on both the Mac and the iPad. Instead of
	opening its own window it hands frames and sound to the app through the
	callbacks in PPCVMac.h, and takes input the app queues from its own
	thread. Modelled on Mini vMac's OSGLUSDL.c.

	Copyright (C) 2020 Paul C. Pratt (Mini vMac); PPC Studio glue.
	Distributed under the GNU General Public License, version 2, like
	Mini vMac.
*/

#include "OSGCOMUI.h"
#include "OSGCOMUD.h"

#ifdef WantOSGLUPPC

#include <mach/mach_time.h>
#include <pthread.h>
#include <time.h>
#include <unistd.h>

#include "PPCVMac.h"

GLOBALOSGLUPROC MyMoveBytes(anyp srcPtr, anyp destPtr, si5b byteCount)
{
	(void) memcpy((char *)destPtr, (char *)srcPtr, byteCount);
}

#include "INTLCHAR.h"

#include "COMOSGLU.h"
#include "PBUFSTDC.h"
#include "CONTROLM.h"

/* --- app connection --- */

LOCALVAR ppc_vmac_frame_fn AppFrame = NULL;
LOCALVAR ppc_vmac_sound_fn AppSound = NULL;
LOCALVAR ppc_vmac_exit_fn AppExit = NULL;
LOCALVAR void *AppContext = NULL;

/* Input from the app's thread, applied on the emulator's at each tick. */

enum { kInKey, kInMouse, kInButton, kInDisk, kInPause, kInStop };

typedef struct {
	int kind;
	int a;
	int b;
	char *path;
} AppInput;

#define kAppInputMax 256
LOCALVAR AppInput AppInputs[kAppInputMax];
LOCALVAR int AppInputCount = 0;
LOCALVAR pthread_mutex_t AppInputLock = PTHREAD_MUTEX_INITIALIZER;
LOCALVAR pthread_cond_t AppInputCond = PTHREAD_COND_INITIALIZER;

LOCALPROC AppInputPush(int kind, int a, int b, const char *path)
{
	pthread_mutex_lock(&AppInputLock);
	if (AppInputCount < kAppInputMax) {
		AppInput *e = &AppInputs[AppInputCount++];
		e->kind = kind;
		e->a = a;
		e->b = b;
		e->path = path ? strdup(path) : NULL;
	}
	pthread_cond_signal(&AppInputCond);
	pthread_mutex_unlock(&AppInputLock);
}

/* --- files --- */

#define NotAfileRef NULL
#define MyFilePtr FILE *

LOCALVAR MyFilePtr Drives[NumDrives];

LOCALPROC InitDrives(void)
{
	tDrive i;

	for (i = 0; i < NumDrives; ++i) {
		Drives[i] = NotAfileRef;
	}
}

GLOBALOSGLUFUNC tMacErr vSonyTransfer(blnr IsWrite, ui3p Buffer,
	tDrive Drive_No, ui5r Sony_Start, ui5r Sony_Count,
	ui5r *Sony_ActCount)
{
	tMacErr err = mnvm_miscErr;
	MyFilePtr refnum = Drives[Drive_No];
	ui5r NewSony_Count = 0;

	if (fseek(refnum, Sony_Start, SEEK_SET) >= 0) {
		if (IsWrite) {
			NewSony_Count = fwrite(Buffer, 1, Sony_Count, refnum);
			fflush(refnum);
		} else {
			NewSony_Count = fread(Buffer, 1, Sony_Count, refnum);
		}
		if (NewSony_Count == Sony_Count) {
			err = mnvm_noErr;
		}
	}
	if (nullpr != Sony_ActCount) {
		*Sony_ActCount = NewSony_Count;
	}
	return err;
}

GLOBALOSGLUFUNC tMacErr vSonyGetSize(tDrive Drive_No, ui5r *Sony_Count)
{
	tMacErr err = mnvm_miscErr;
	MyFilePtr refnum = Drives[Drive_No];
	long v;

	if (fseek(refnum, 0, SEEK_END) >= 0) {
		v = ftell(refnum);
		if (v >= 0) {
			*Sony_Count = v;
			err = mnvm_noErr;
		}
	}
	return err;
}

GLOBALOSGLUFUNC tMacErr vSonyEject(tDrive Drive_No)
{
	MyFilePtr refnum = Drives[Drive_No];

	DiskEjectedNotify(Drive_No);
	fclose(refnum);
	Drives[Drive_No] = NotAfileRef;
	return mnvm_noErr;
}

LOCALPROC UnInitDrives(void)
{
	tDrive i;

	for (i = 0; i < NumDrives; ++i) {
		if (vSonyIsInserted(i)) {
			(void) vSonyEject(i);
		}
	}
}

LOCALFUNC blnr Sony_Insert1(const char *drivepath)
{
	tDrive Drive_No;
	blnr locked = falseblnr;
	MyFilePtr refnum = fopen(drivepath, "rb+");

	if (NULL == refnum) {
		locked = trueblnr;
		refnum = fopen(drivepath, "rb");
	}
	if (NULL == refnum) {
		MacMsg(kStrOpenFailTitle, kStrOpenFailMessage, falseblnr);
		return falseblnr;
	}
	if (! FirstFreeDisk(&Drive_No)) {
		MacMsg(kStrTooManyImagesTitle, kStrTooManyImagesMessage,
			falseblnr);
		fclose(refnum);
		return falseblnr;
	}
	Drives[Drive_No] = refnum;
	DiskInsertNotify(Drive_No, locked);
	return trueblnr;
}

LOCALFUNC tMacErr LoadMacRomFrom(const char *path)
{
	tMacErr err;
	MyFilePtr ROM_File = fopen(path, "rb");

	if (NULL == ROM_File) {
		err = mnvm_fnfErr;
	} else {
		size_t File_Size = fread(ROM, 1, kROM_Size, ROM_File);
		if (File_Size != kROM_Size) {
			MacMsgOverride(kStrShortROMTitle, kStrShortROMMessage);
			err = mnvm_eofErr;
		} else {
			err = ROM_IsValid();
		}
		fclose(ROM_File);
	}
	return err;
}

/* --- screen --- */

LOCALPROC MyDrawChangesAndClear(void)
{
	if (ScreenChangedBottom > ScreenChangedTop) {
		ScreenClearChanges();
		if (AppFrame) {
			AppFrame(GetCurDrawBuff(), AppContext);
		}
	}
}

GLOBALOSGLUPROC DoneWithDrawingForTick(void)
{
	MyDrawChangesAndClear();
}

/* --- time --- */

/* Mac ticks are 1/60.14742 s. Host time in nanoseconds. */
#define kNsPerTick 16625817ULL

LOCALVAR ui5b TrueEmulatedTime = 0;
LOCALVAR uint64_t NextTickNs;
LOCALVAR ui5b NewMacDateInSeconds;

LOCALFUNC uint64_t NowNs(void)
{
	return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
}

/* Seconds since midnight, January 1, 1904, local time. */
LOCALFUNC ui5b HostMacDate(void)
{
	time_t now = time(NULL);
	struct tm local;

	localtime_r(&now, &local);
	return (ui5b)(now + local.tm_gmtoff + 2082844800UL);
}

LOCALPROC StartUpTimeAdjust(void)
{
	NextTickNs = NowNs() + kNsPerTick;
}

LOCALFUNC blnr UpdateTrueEmulatedTime(void)
{
	uint64_t now = NowNs();

	if (now < NextTickNs) {
		return falseblnr;
	}
	if (now - NextTickNs > 16 * kNsPerTick) {
		/* emulation was interrupted (paused, backgrounded): forget it */
		++TrueEmulatedTime;
		NextTickNs = now + kNsPerTick;
	} else {
		do {
			++TrueEmulatedTime;
			NextTickNs += kNsPerTick;
		} while (now >= NextTickNs);
	}
	NewMacDateInSeconds = HostMacDate();
	return trueblnr;
}

LOCALFUNC blnr CheckDateTime(void)
{
	if (CurMacDateInSeconds != NewMacDateInSeconds) {
		CurMacDateInSeconds = NewMacDateInSeconds;
		return trueblnr;
	}
	return falseblnr;
}

/* --- sound --- */

#if MySoundEnabled

/* 370 samples per tick; hand the app one tick's worth at a time. */
#define kSoundBlock 370
LOCALVAR tbSoundSamp SoundBuffer[kSoundBlock];
LOCALVAR ui4r SoundFill = 0;

GLOBALOSGLUFUNC tpSoundSamp MySound_BeginWrite(ui4r n, ui4r *actL)
{
	ui4r room = kSoundBlock - SoundFill;

	if (n > room) {
		n = room;
	}
	*actL = n;
	return SoundBuffer + SoundFill;
}

GLOBALOSGLUPROC MySound_EndWrite(ui4r actL)
{
	SoundFill += actL;
	if (SoundFill >= kSoundBlock) {
		if (AppSound) {
			AppSound(SoundBuffer, SoundFill, AppContext);
		}
		SoundFill = 0;
	}
}

#endif

/* --- input --- */

LOCALVAR blnr Paused = falseblnr;

LOCALPROC ApplyAppInputs(void)
{
	AppInput local[kAppInputMax];
	int n;
	int i;

	pthread_mutex_lock(&AppInputLock);
	n = AppInputCount;
	memcpy(local, AppInputs, n * sizeof(AppInput));
	AppInputCount = 0;
	pthread_mutex_unlock(&AppInputLock);

	for (i = 0; i < n; ++i) {
		AppInput *e = &local[i];
		switch (e->kind) {
			case kInKey:
				Keyboard_UpdateKeyMap2(e->a, e->b != 0);
				break;
			case kInMouse:
				MyMousePositionSet(e->a, e->b);
				break;
			case kInButton:
				MyMouseButtonSet(e->a != 0);
				break;
			case kInDisk:
				(void) Sony_Insert1(e->path);
				break;
			case kInPause:
				Paused = e->a != 0;
				if (! Paused) {
					StartUpTimeAdjust();
				}
				break;
			case kInStop:
				/*
					"Power off": reset the machine, take the disks out
					and wait. The core can't be set up twice in one
					process, so a later ppc_vmac_start resumes here.
				*/
				UnInitDrives();
				WantMacReset = trueblnr;
				Paused = trueblnr;
				break;
		}
		free(e->path);
	}
}

GLOBALOSGLUFUNC blnr ExtraTimeNotOver(void)
{
	UpdateTrueEmulatedTime();
	return TrueEmulatedTime == OnTrueTime;
}

GLOBALOSGLUPROC WaitForNextTick(void)
{
label_retry:
	ApplyAppInputs();
	if (MyEvtQNeedRecover) {
		MyEvtQNeedRecover = falseblnr;
		MyEvtQTryRecoverFromFull();
	}
	if (ForceMacOff) {
		return;
	}
	if (NeedWholeScreenDraw) {
		NeedWholeScreenDraw = falseblnr;
		ScreenChangedAll();
	}
	if (Paused || SpeedStopped) {
		DoneWithDrawingForTick();
		pthread_mutex_lock(&AppInputLock);
		if (0 == AppInputCount) {
			pthread_cond_wait(&AppInputCond, &AppInputLock);
		}
		pthread_mutex_unlock(&AppInputLock);
		StartUpTimeAdjust();
		goto label_retry;
	}
	if (ExtraTimeNotOver()) {
		uint64_t now = NowNs();
		if (NextTickNs > now) {
			struct timespec ts;
			uint64_t delay = NextTickNs - now;
			ts.tv_sec = delay / 1000000000ULL;
			ts.tv_nsec = delay % 1000000000ULL;
			nanosleep(&ts, NULL);
		}
		goto label_retry;
	}
	(void) CheckDateTime();
	OnTrueTime = TrueEmulatedTime;
}

/* --- clipboard: not shared with the host --- */

#if IncludeHostTextClipExchange
GLOBALOSGLUFUNC tMacErr HTCEexport(tPbuf i)
{
	PbufDispose(i);
	return mnvm_miscErr;
}

GLOBALOSGLUFUNC tMacErr HTCEimport(tPbuf *r)
{
	(void) r;
	return mnvm_miscErr;
}
#endif

/* --- start up --- */

#include "PROGMAIN.h"

LOCALPROC ReserveAllocAll(void)
{
	ReserveAllocOneBlock(&ROM, kROM_Size, 5, falseblnr);
	ReserveAllocOneBlock(&screencomparebuff,
		vMacScreenNumBytes, 5, trueblnr);
	EmulationReserveAlloc();
}

LOCALFUNC blnr AllocMyMemory(void)
{
	uimr n;

	ReserveAllocOffset = 0;
	ReserveAllocBigBlock = nullpr;
	ReserveAllocAll();
	n = ReserveAllocOffset;
	ReserveAllocBigBlock = (ui3p)calloc(1, n);
	if (NULL == ReserveAllocBigBlock) {
		return falseblnr;
	}
	ReserveAllocOffset = 0;
	ReserveAllocAll();
	return n == ReserveAllocOffset;
}

typedef struct {
	char *rom;
	char *disks[NumDrives];
	int disk_count;
} StartArgs;

LOCALVAR StartArgs Args;

LOCALPROC *EmulatorThread(void *unused)
{
	int i;

	(void) unused;
	for (i = 0; i < Args.disk_count; ++i) {
		(void) Sony_Insert1(Args.disks[i]);
	}
	NewMacDateInSeconds = HostMacDate();
	CurMacDateInSeconds = NewMacDateInSeconds;
	StartUpTimeAdjust();
	ScreenChangedAll();

	ProgramMain();

	UnInitDrives();
	if (AppExit) {
		AppExit(AppContext);
	}
	return NULL;
}

GLOBALFUNC int ppc_vmac_start(const char *rom_path,
	const char *const *disk_paths, int disk_count,
	ppc_vmac_frame_fn on_frame, ppc_vmac_sound_fn on_sound,
	ppc_vmac_exit_fn on_exit, void *context,
	char *error, int error_size)
{
	static blnr started = falseblnr;
	pthread_t thread;
	int i;

	if (started) {
		/* Switched off by ppc_vmac_stop: insert the disks and switch on. */
		AppFrame = on_frame;
		AppSound = on_sound;
		AppExit = on_exit;
		AppContext = context;
		for (i = 0; i < disk_count && i < NumDrives; ++i) {
			AppInputPush(kInDisk, 0, 0, disk_paths[i]);
		}
		AppInputPush(kInPause, 0, 0, NULL);
		return 0;
	}
	InitDrives();
	if (! AllocMyMemory()) {
		snprintf(error, error_size, "not enough memory");
		return -1;
	}
	InitKeyCodes();
	if (mnvm_noErr != LoadMacRomFrom(rom_path)) {
		snprintf(error, error_size,
			"%s isn't a Macintosh 128K ROM (or can't be read)", rom_path);
		return -1;
	}

	AppFrame = on_frame;
	AppSound = on_sound;
	AppExit = on_exit;
	AppContext = context;
	Args.rom = strdup(rom_path);
	Args.disk_count = disk_count < NumDrives ? disk_count : NumDrives;
	for (i = 0; i < Args.disk_count; ++i) {
		Args.disks[i] = strdup(disk_paths[i]);
	}

	if (0 != pthread_create(&thread, NULL, EmulatorThread, NULL)) {
		snprintf(error, error_size, "couldn't start the emulator's thread");
		return -1;
	}
	pthread_detach(thread);
	started = trueblnr;
	return 0;
}

GLOBALPROC ppc_vmac_key(int key, bool down)
{
	AppInputPush(kInKey, key, down, NULL);
}

GLOBALPROC ppc_vmac_mouse(int h, int v)
{
	AppInputPush(kInMouse, h, v, NULL);
}

GLOBALPROC ppc_vmac_button(bool down)
{
	AppInputPush(kInButton, down, 0, NULL);
}

GLOBALPROC ppc_vmac_insert_disk(const char *path)
{
	AppInputPush(kInDisk, 0, 0, path);
}

GLOBALPROC ppc_vmac_set_paused(bool paused)
{
	AppInputPush(kInPause, paused, 0, NULL);
}

GLOBALPROC ppc_vmac_stop(void)
{
	AppInputPush(kInStop, 0, 0, NULL);
}

#endif /* WantOSGLUPPC */
