#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include "CPrivate.h"

// Selectors of CoreBrightness's KeyboardBrightnessClient.
@interface NSObject (PadlarkKeyboardBacklight)
- (NSArray<NSNumber *> *)copyKeyboardBacklightIDs;
- (float)brightnessForKeyboard:(uint64_t)keyboard;
- (BOOL)setBrightness:(float)brightness forKeyboard:(uint64_t)keyboard;
@end

static id client(uint64_t *keyboard) {
    static id shared;
    static uint64_t identifier;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW);
        id candidate = [[NSClassFromString(@"KeyboardBrightnessClient") alloc] init];
        if (![candidate respondsToSelector:@selector(copyKeyboardBacklightIDs)] ||
            ![candidate respondsToSelector:@selector(brightnessForKeyboard:)] ||
            ![candidate respondsToSelector:@selector(setBrightness:forKeyboard:)]) return;
        NSArray<NSNumber *> *ids = [candidate copyKeyboardBacklightIDs];
        if (ids.count == 0) return;
        identifier = ids.firstObject.unsignedLongLongValue;
        shared = candidate;
    });
    *keyboard = identifier;
    return shared;
}

bool CTGetKeyboardBrightness(float *value) {
    uint64_t keyboard;
    id backlight = client(&keyboard);
    if (!backlight) return false;
    *value = [backlight brightnessForKeyboard:keyboard];
    return true;
}

bool CTSetKeyboardBrightness(float value) {
    uint64_t keyboard;
    id backlight = client(&keyboard);
    return backlight && [backlight setBrightness:value forKeyboard:keyboard];
}
