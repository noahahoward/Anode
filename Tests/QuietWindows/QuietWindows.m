// Keeps the windows of a TEST process out of the way of the person using the Mac, so the tests can run while they work.
//
// The windows are real: made by AppKit, on screen as far as the window server knows, with their size, place, level and
// Accessibility elements. Only three things differ:
//
//   * they are fully transparent, and so take no clicks. `alphaValue` still answers what the code under test set, so
//     fades and dimming are tested as before;
//   * the app does not come to the front, and an app it opens a file with (Terminal) does not either;
//   * the pointer is far off every screen with no key held, wherever the person's really is and whatever they hold down.
//
// It works from the moment it is loaded and needs no call, so a new test cannot forget it. It is loaded into the XCTest
// process (a dependency of the test target in Package.swift) and into the test copy of `installer-tests.sh --full`
// (DYLD_INSERT_LIBRARIES, after the copy is signed again). It is not part of the app.
//
// ANODE_TEST_SHOW_WINDOWS=1 leaves everything as AppKit has it, to watch a test.
#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import "QuietWindows.h"

static BOOL isOn = NO;
static char wantedAlphaKey;
static void (*realSetAlpha)(NSWindow *, SEL, CGFloat);
static CGFloat (*realAlpha)(NSWindow *, SEL);
static const void *appKit;
static const NSPoint farAway = {-30000, -30000};

BOOL QuietWindowsIsOn(void) { return isOn; }

double QuietWindowsRealAlpha(id window) {
    return isOn ? realAlpha(window, @selector(alphaValue)) : [(NSWindow *)window alphaValue];
}

/// Replaces a method the class has, and gives back what it was. A method that is gone stops the run: windows that
/// silently showed again would be found by the person, not by a test.
static IMP replace(Class cls, SEL selector, id block) {
    Method method = class_getInstanceMethod(cls, selector);
    if (!method) {
        fprintf(stderr, "QuietWindows: %s has no %s\n", class_getName(cls), sel_getName(selector));
        abort();
    }
    IMP before = method_getImplementation(method);
    class_replaceMethod(cls, selector, imp_implementationWithBlock(block), method_getTypeEncoding(method));
    return before;
}

__attribute__((constructor)) static void keepWindowsQuiet(void) {
    const char *show = getenv("ANODE_TEST_SHOW_WINDOWS");
    if (show && *show) return;
    @autoreleasepool {
        Class window = NSWindow.class;
        Dl_info info;
        if (dladdr((__bridge const void *)window, &info)) appKit = info.dli_fbase;
        realAlpha = (CGFloat (*)(NSWindow *, SEL))class_getMethodImplementation(window, @selector(alphaValue));

        realSetAlpha = (void (*)(NSWindow *, SEL, CGFloat))replace(window, @selector(setAlphaValue:), ^(NSWindow *w, CGFloat alpha) {
            objc_setAssociatedObject(w, &wantedAlphaKey, @(MIN(MAX(alpha, 0), 1)), OBJC_ASSOCIATION_RETAIN);
            realSetAlpha(w, @selector(setAlphaValue:), 0);
        });
        replace(window, @selector(alphaValue), ^CGFloat(NSWindow *w) {
            // AppKit puts what it reads here on screen when a window opens, so it is told the truth. (A fade reads its
            // start through Foundation's key-value coding, and so starts from the opacity that was asked for.)
            Dl_info caller;
            if (dladdr(__builtin_return_address(0), &caller) && caller.dli_fbase == appKit) return realAlpha(w, @selector(alphaValue));
            NSNumber *wanted = objc_getAssociatedObject(w, &wantedAlphaKey);
            return wanted ? wanted.doubleValue : 1;
        });

        // Every window is made here, NSPanel's and AppKit's own (alerts, sheets, menus) included.
        SEL make = @selector(initWithContentRect:styleMask:backing:defer:);
        __block id (*realMake)(NSWindow *, SEL, NSRect, NSWindowStyleMask, NSBackingStoreType, BOOL);
        realMake = (id (*)(NSWindow *, SEL, NSRect, NSWindowStyleMask, NSBackingStoreType, BOOL))
            replace(window, make, ^id(NSWindow *w, NSRect rect, NSWindowStyleMask style, NSBackingStoreType backing, BOOL defer) {
                NSWindow *made = realMake(w, make, rect, style, backing, defer);
                if (made) realSetAlpha(made, @selector(setAlphaValue:), 0);
                return made;
            });

        replace(NSApplication.class, @selector(activateIgnoringOtherApps:), ^(NSApplication *a, BOOL ignoring) {});
        if (@available(macOS 14.0, *)) replace(NSApplication.class, @selector(activate), ^(NSApplication *a) {});
        // A modal alert brings its app forward by itself when the app has another window. What it goes through is AppKit's own,
        // so a macOS without it is let be: the tests of this file and `anode-ui quiet` say if an app came forward after all.
        SEL inside = NSSelectorFromString(@"_activateWithInfo:");
        if (class_getInstanceMethod(NSApplication.class, inside)) replace(NSApplication.class, inside, ^(NSApplication *a, void *info) {});

        SEL open = @selector(openURLs:withApplicationAtURL:configuration:completionHandler:);
        __block void (*realOpen)(NSWorkspace *, SEL, NSArray *, NSURL *, NSWorkspaceOpenConfiguration *, id);
        realOpen = (void (*)(NSWorkspace *, SEL, NSArray *, NSURL *, NSWorkspaceOpenConfiguration *, id))
            replace(NSWorkspace.class, open, ^(NSWorkspace *s, NSArray *urls, NSURL *app, NSWorkspaceOpenConfiguration *how, id done) {
                how.activates = NO;
                realOpen(s, open, urls, app, how, done);
            });

        Class events = object_getClass(NSEvent.class);
        replace(events, @selector(mouseLocation), ^NSPoint(id e) { return farAway; });
        replace(events, @selector(modifierFlags), ^NSEventModifierFlags(id e) { return 0; });
        replace(events, @selector(pressedMouseButtons), ^NSUInteger(id e) { return 0; });
        replace(window, @selector(mouseLocationOutsideOfEventStream), ^NSPoint(NSWindow *w) { return [w convertPointFromScreen:farAway]; });
        isOn = YES;
    }
}
