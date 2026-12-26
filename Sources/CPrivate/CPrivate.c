#include "CPrivate.h"
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <IOKit/IOReturn.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdint.h>

typedef void *MTDeviceRef;
typedef int (*MTContactCallback)(MTDeviceRef, CTFinger *, int, double, int);

_Static_assert(sizeof(CTFinger) == 96, "unexpected CTFinger layout");

static CTFrameHandler gHandler;
static CFTypeRef gActuators[8];
static int gActuatorCount;
// Actuators are replaced on restart while ticks arrive from another thread.
static pthread_mutex_t gActuatorLock = PTHREAD_MUTEX_INITIALIZER;
static CFArrayRef gDevices;
static IOReturn (*gActuate)(CFTypeRef, int32_t, uint32_t, float, float);

static int (*gDimensions)(MTDeviceRef, int *, int *);

float CTAspect(const void *device) {
    int width = 0, height = 0;
    if (!gDimensions || gDimensions((MTDeviceRef)device, &width, &height) != 0 || height <= 0) return 0;
    return (float)width / (float)height;
}

static const void *gFirstDevice;

float CTFirstAspect(void) { return gFirstDevice ? CTAspect(gFirstDevice) : 0; }

bool CTSurfaceSize(const void *device, float *width, float *height) {
    int w = 0, h = 0;
    MTDeviceRef target = device ? (MTDeviceRef)device : (MTDeviceRef)gFirstDevice;
    if (!target || !gDimensions || gDimensions(target, &w, &h) != 0 || w <= 0 || h <= 0) return false;
    *width = w / 100.0f;    // reported in hundredths of a millimetre
    *height = h / 100.0f;
    return true;
}

static int contactFrame(MTDeviceRef device, CTFinger *fingers, int count, double timestamp, int frame) {
    gHandler(device, fingers, count);
    return 0;
}

static void addActuator(void *lib, MTDeviceRef device) {
    int (*deviceID)(MTDeviceRef, uint64_t *) = dlsym(lib, "MTDeviceGetDeviceID");
    CFTypeRef (*create)(uint64_t) = dlsym(lib, "MTActuatorCreateFromDeviceID");
    IOReturn (*open)(CFTypeRef) = dlsym(lib, "MTActuatorOpen");
    gActuate = dlsym(lib, "MTActuatorActuate");
    uint64_t id = 0;
    if (!deviceID || !create || !open || !gActuate || gActuatorCount == 8 || deviceID(device, &id) != 0) return;
    CFTypeRef actuator = create(id);
    if (!actuator) return;
    if (open(actuator) != kIOReturnSuccess) { CFRelease(actuator); return; }
    pthread_mutex_lock(&gActuatorLock);
    gActuators[gActuatorCount++] = actuator;
    pthread_mutex_unlock(&gActuatorLock);
}

// Detaches from the previous devices. The list is deliberately not released: a
// callback may still be running, and restarts are rare (wake, reconnect).
static void stopDevices(void *lib) {
    void (*unregister)(MTDeviceRef, MTContactCallback) = dlsym(lib, "MTUnregisterContactFrameCallback");
    int (*stop)(MTDeviceRef) = dlsym(lib, "MTDeviceStop");
    int (*close)(CFTypeRef) = dlsym(lib, "MTActuatorClose");
    for (CFIndex i = 0; gDevices && i < CFArrayGetCount(gDevices); i++) {
        MTDeviceRef device = (MTDeviceRef)CFArrayGetValueAtIndex(gDevices, i);
        if (unregister) unregister(device, contactFrame);
        if (stop) stop(device);
    }
    gDevices = NULL;
    gFirstDevice = NULL;
    pthread_mutex_lock(&gActuatorLock);
    for (int i = 0; i < gActuatorCount; i++) {
        if (close) close(gActuators[i]);
        CFRelease(gActuators[i]);
    }
    gActuatorCount = 0;
    pthread_mutex_unlock(&gActuatorLock);
}

int CTStart(CTFrameHandler handler) {
    void *lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW);
    if (!lib) return -1;
    CFArrayRef (*createList)(void) = dlsym(lib, "MTDeviceCreateList");
    void (*registerCallback)(MTDeviceRef, MTContactCallback) = dlsym(lib, "MTRegisterContactFrameCallback");
    int (*start)(MTDeviceRef, int) = dlsym(lib, "MTDeviceStart");
    if (!createList || !registerCallback || !start) return -1;

    stopDevices(lib);
    gHandler = handler;
    gDimensions = dlsym(lib, "MTDeviceGetSensorSurfaceDimensions");
    gDevices = createList();
    if (!gDevices) return 0;
    int started = 0;
    for (CFIndex i = 0; i < CFArrayGetCount(gDevices); i++) {
        MTDeviceRef device = (MTDeviceRef)CFArrayGetValueAtIndex(gDevices, i);
        if (!gFirstDevice) gFirstDevice = device;
        registerCallback(device, contactFrame);
        if (start(device, 0) == 0) started++;
        addActuator(lib, device);
    }
    return started;
}

int CTHapticTick(void) {
    int result = -1;
    pthread_mutex_lock(&gActuatorLock);
    for (int i = 0; i < gActuatorCount; i++) result = gActuate(gActuators[i], 3, 0, 0, 0);
    pthread_mutex_unlock(&gActuatorLock);
    return result;
}

int CTHapticCount(void) { return gActuatorCount; }

static void *displayServices(const char *symbol) {
    static void *lib;
    if (!lib) lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW);
    return lib ? dlsym(lib, symbol) : NULL;
}

static CGDirectDisplayID builtinDisplay(void) {
    CGDirectDisplayID ids[16];
    uint32_t count = 0;
    CGGetOnlineDisplayList(16, ids, &count);
    for (uint32_t i = 0; i < count; i++)
        if (CGDisplayIsBuiltin(ids[i])) return ids[i];
    return CGMainDisplayID();
}

bool CTGetBrightness(float *value) {
    int (*get)(CGDirectDisplayID, float *) = displayServices("DisplayServicesGetBrightness");
    return get && get(builtinDisplay(), value) == 0;
}

bool CTSetBrightness(float value) {
    int (*set)(CGDirectDisplayID, float) = displayServices("DisplayServicesSetBrightness");
    return set && set(builtinDisplay(), value) == 0;
}

// Mission Control and friends, through the Dock.
static void (*dockNotify(void))(CFStringRef, int) {
    void *lib = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices", RTLD_NOW);
    return lib ? dlsym(lib, "CoreDockSendNotification") : NULL;
}

bool CTDockAvailable(void) { return dockNotify() != NULL; }

bool CTDockSend(const char *name) {
    void (*send)(CFStringRef, int) = dockNotify();
    if (!send) return false;
    CFStringRef string = CFStringCreateWithCString(NULL, name, kCFStringEncodingUTF8);
    send(string, 0);
    CFRelease(string);
    return true;
}
