# Builds build/HelloPPC.app for PowerPC against the 10.4 Universal SDK.
APP := build/HelloPPC.app
CFLAGS := -arch ppc -isysroot /Developer/SDKs/MacOSX10.4u.sdk -mmacosx-version-min=10.4 -Os -Wall

all: $(APP)

$(APP): main.m Info.plist
	mkdir -p $(APP)/Contents/MacOS
	gcc $(CFLAGS) -o $(APP)/Contents/MacOS/HelloPPC main.m -framework Cocoa
	cp Info.plist $(APP)/Contents/

clean:
	rm -rf build

.PHONY: all clean
