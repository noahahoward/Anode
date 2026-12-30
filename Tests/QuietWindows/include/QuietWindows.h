#import <Foundation/Foundation.h>

/// Whether this process's windows are being kept out of sight (see QuietWindows.m).
FOUNDATION_EXPORT BOOL QuietWindowsIsOn(void);

/// The opacity the window server is given for the window, whatever `alphaValue` says it was asked for.
FOUNDATION_EXPORT double QuietWindowsRealAlpha(id window);
