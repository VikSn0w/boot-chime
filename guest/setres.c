/* Runs inside Leopard. Lists the main display's modes, or switches to
 * WIDTHxHEIGHT permanently so the choice survives reboots.
 *   setres            list modes
 *   setres 1728 1116  switch
 * build: gcc -o setres setres.c -framework ApplicationServices
 */
#include <ApplicationServices/ApplicationServices.h>
#include <stdio.h>
#include <stdlib.h>

static long num(CFDictionaryRef mode, CFStringRef key) {
    long value = 0;
    CFNumberRef n = CFDictionaryGetValue(mode, key);
    if (n) CFNumberGetValue(n, kCFNumberLongType, &value);
    return value;
}

int main(int argc, char **argv) {
    CGDirectDisplayID display = CGMainDisplayID();

    if (argc < 3) {
        CFArrayRef modes = CGDisplayAvailableModes(display);
        CFIndex i;
        for (i = 0; i < CFArrayGetCount(modes); i++) {
            CFDictionaryRef m = CFArrayGetValueAtIndex(modes, i);
            printf("%ldx%ldx%ld\n", num(m, kCGDisplayWidth), num(m, kCGDisplayHeight),
                   num(m, kCGDisplayBitsPerPixel));
        }
        printf("current %zux%zu\n", CGDisplayPixelsWide(display), CGDisplayPixelsHigh(display));
        return 0;
    }

    size_t width = strtoul(argv[1], NULL, 10), height = strtoul(argv[2], NULL, 10);
    boolean_t exact = 0;
    CFDictionaryRef mode = CGDisplayBestModeForParameters(display, 32, width, height, &exact);
    if (!mode || !exact) {
        fprintf(stderr, "no exact %zux%zu mode\n", width, height);
        return 1;
    }
    CGDisplayConfigRef config;
    CGBeginDisplayConfiguration(&config);
    CGConfigureDisplayMode(config, display, mode);
    CGError err = CGCompleteDisplayConfiguration(config, kCGConfigurePermanently);
    printf("switched to %zux%zu (err %d)\n", width, height, err);
    return err != kCGErrorSuccess;
}
