/* Runs inside Leopard. Reads pointer commands from stdin, one per line, and
 * posts them as Quartz events so the guest pointer lands exactly where the
 * host clicked (the emulated USB tablet doesn't map absolutely on Leopard).
 *   m X Y        move (drag if a button is held)
 *   d X Y B      button B down (0 left, 1 right, 2 middle)
 *   u X Y B      button B up
 *   w DY DX      scroll wheel lines
 * build: gcc -o ppcinput ppcinput.c -framework ApplicationServices
 */
#include <ApplicationServices/ApplicationServices.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

static int held[3];

static void post(CGEventType type, CGPoint p, CGMouseButton button, int clicks) {
    CGEventRef e = CGEventCreateMouseEvent(NULL, type, p, button);
    if (clicks) CGEventSetIntegerValueField(e, kCGMouseEventClickState, clicks);
    CGEventPost(kCGHIDEventTap, e);
    CFRelease(e);
}

/* Moves become drags while a button is held. */
static void post_move(CGPoint p, const CGEventType *drags) {
    int i;
    for (i = 0; i < 3; i++) {
        if (held[i]) { post(drags[i], p, i, 0); return; }
    }
    post(kCGEventMouseMoved, p, 0, 0);
}

int main(void) {
    static const CGEventType downs[3] = {kCGEventLeftMouseDown, kCGEventRightMouseDown, kCGEventOtherMouseDown};
    static const CGEventType ups[3] = {kCGEventLeftMouseUp, kCGEventRightMouseUp, kCGEventOtherMouseUp};
    static const CGEventType drags[3] = {kCGEventLeftMouseDragged, kCGEventRightMouseDragged, kCGEventOtherMouseDragged};
    char buf[8192];
    size_t len = 0;
    ssize_t n;
    int has_move = 0;
    CGPoint move = CGPointZero;

    setvbuf(stdout, NULL, _IONBF, 0);
    printf("ready\n");
    /* Everything already queued is read at once, and consecutive moves in it
     * collapse into the last one, so the pointer never lags behind a backlog. */
    while ((n = read(0, buf + len, sizeof buf - len - 1)) > 0) {
        char *line = buf, *end;
        len += n;
        buf[len] = 0;
        while ((end = strchr(line, '\n'))) {
            char cmd;
            double x, y;
            int b = 0, clicks = 0;
            *end = 0;
            if (sscanf(line, "%c %lf %lf %d %d", &cmd, &x, &y, &b, &clicks) >= 3 && b >= 0 && b <= 2) {
                CGPoint p = CGPointMake(x, y);
                if (cmd == 'm') {
                    move = p;
                    has_move = 1;
                } else {
                    if (has_move) { post_move(move, drags); has_move = 0; }
                    switch (cmd) {
                    case 'd': held[b] = 1; post(downs[b], p, b, clicks ? clicks : 1); break;
                    case 'u': held[b] = 0; post(ups[b], p, b, clicks ? clicks : 1); break;
                    case 'w': {
                        /* x = vertical lines, y = horizontal lines */
                        CGEventRef e = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitLine, 2,
                                                                     (int32_t)x, (int32_t)y);
                        CGEventPost(kCGHIDEventTap, e);
                        CFRelease(e);
                        break;
                    }
                    }
                }
            }
            line = end + 1;
        }
        if (has_move) { post_move(move, drags); has_move = 0; }
        len = strlen(line);
        memmove(buf, line, len);
        if (len == sizeof buf - 1) len = 0; /* overlong garbage line */
    }
    return 0;
}
