// The only door to Apple's private frameworks (MultitouchSupport, DisplayServices,
// CoreBrightness).
#pragma once
#include <stdbool.h>

typedef struct { float x, y; } CTPoint;
typedef struct { CTPoint position, velocity; } CTVector;

// Layout of one contact as MultitouchSupport delivers it.
typedef struct {
    int frame;
    double timestamp;
    int identifier;
    int state;             // 3 = making contact, 4 = touching; others hover or lift
    int fingerID, handID;
    CTVector normalized;   // position is 0..1, origin bottom-left
    float size;
    int zero1;
    float angle, majorAxis, minorAxis;
    CTVector millimeters;
    int zero2[2];
    float density;
} CTFinger;

// Called on a private framework thread. `fingers` is valid only during the call.
// `device` tells trackpads apart.
typedef void (*CTFrameHandler)(const void *device, const CTFinger *fingers, int count);

// Starts every multitouch device; calling it again (main thread) starts afresh. Returns the number started, or -1 if the
// framework or one of its symbols is missing.
int CTStart(CTFrameHandler handler);

// Width divided by height of the trackpad's surface, or 0 if unknown.
float CTAspect(const void *device);
// Surface size in millimetres; NULL means the first trackpad. False if unknown.
bool CTSurfaceSize(const void *device, float *width, float *height);
// The same for the first trackpad, for --selftest.
float CTFirstAspect(void);

// One click of the haptic actuator on every trackpad that has one.
// Returns the last actuator result (0 is success), or -1 with no actuator.
int CTHapticTick(void);
// How many actuators CTStart opened.
int CTHapticCount(void);

// Brightness (0..1) of the keyboard backlight. False if it cannot be read or set.
bool CTGetKeyboardBrightness(float *value);
bool CTSetKeyboardBrightness(float value);

// Brightness (0..1) of the built-in display. False if it cannot be read or set.
bool CTGetBrightness(float *value);
bool CTSetBrightness(float value);

// Sends a Dock notification such as "com.apple.expose.awake".
bool CTDockAvailable(void);
bool CTDockSend(const char *name);
