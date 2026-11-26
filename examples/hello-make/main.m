// A tiny Cocoa app without a nib, buildable with Xcode 3.1 for Mac OS X 10.4+.
#import <Cocoa/Cocoa.h>

@interface AppDelegate : NSObject
@end

@implementation AppDelegate
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app {
    return YES;
}
@end

static NSTextField *Label(NSString *text, NSRect frame, NSFont *font) {
    NSTextField *label = [[[NSTextField alloc] initWithFrame:frame] autorelease];
    [label setStringValue:text];
    [label setBezeled:NO];
    [label setDrawsBackground:NO];
    [label setEditable:NO];
    [label setSelectable:NO];
    [label setAlignment:NSCenterTextAlignment];
    [label setFont:font];
    return label;
}

int main(int argc, char *argv[]) {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSApplication *app = [NSApplication sharedApplication];

    NSMenu *menubar = [[[NSMenu alloc] init] autorelease];
    NSMenuItem *appItem = [[[NSMenuItem alloc] init] autorelease];
    NSMenu *appMenu = [[[NSMenu alloc] init] autorelease];
    [appMenu addItemWithTitle:@"Quit Hello PPC" action:@selector(terminate:) keyEquivalent:@"q"];
    [appItem setSubmenu:appMenu];
    [menubar addItem:appItem];
    [app setMainMenu:menubar];

    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 440, 170)
                                                   styleMask:NSTitledWindowMask | NSClosableWindowMask
                                                             | NSMiniaturizableWindowMask
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    [window setTitle:@"Hello PPC"];
    [window center];
#if defined(__ppc__) || defined(__ppc64__)
    NSString *arch = @"Running native PowerPC code";
#else
    NSString *arch = @"Running on Intel";
#endif
    [[window contentView] addSubview:Label(@"Hello from PowerPC!", NSMakeRect(20, 80, 400, 40),
                                           [NSFont boldSystemFontOfSize:26])];
    [[window contentView] addSubview:Label(arch, NSMakeRect(20, 45, 400, 24), [NSFont systemFontOfSize:13])];

    [app setDelegate:[[AppDelegate alloc] init]];
    [window makeKeyAndOrderFront:nil];
    [app activateIgnoringOtherApps:YES];
    [app run];
    [pool release];
    return 0;
}
