// Test branch only. Sets the hinge angle or the orientation of an iPhone Duo simulator, because simctl has no command for it.
// Runs inside the simulator: xcrun simctl spawn <device> iphone_duo_hinge <0 (closed) to 180 (open) | portrait | landscape-left | landscape-right>
#include <CoreFoundation/CoreFoundation.h>
#include <mach/mach_time.h>
#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

extern CFDataRef IOCFSerialize(CFTypeRef object, CFOptionFlags options);
extern CFTypeRef IOHIDEventCreateVendorDefinedEvent(CFAllocatorRef allocator, uint64_t time, uint32_t usagePage, uint32_t usage,
                                                    uint32_t version, const uint8_t *data, CFIndex length, uint32_t options);
extern CFTypeRef IOHIDEventSystemClientCreateWithType(CFAllocatorRef allocator, int type, CFDictionaryRef attributes);
extern void IOHIDEventSystemClientDispatchEvent(CFTypeRef client, CFTypeRef event);

int main(int argc, const char *argv[]) {
    if (argc != 2) return 2;
    Boolean isAngle = isdigit(argv[1][0]) != 0;
    double degrees = atof(argv[1]);
    CFTypeRef value = isAngle ? (CFTypeRef)CFNumberCreate(NULL, kCFNumberDoubleType, &degrees)
                              : (CFTypeRef)CFStringCreateWithCString(NULL, argv[1], kCFStringEncodingUTF8);
    const void *keys[] = {CFSTR("provider"), CFSTR("source"), CFSTR("type"), CFSTR("value")};
    const void *values[] = {CFSTR("com.apple.Virtualization"), isAngle ? CFSTR("hinge-slider-control") : CFSTR("orientation-picker-control"),
                            isAngle ? CFSTR("range") : CFSTR("enum"), value};
    CFDictionaryRef payload = CFDictionaryCreate(NULL, keys, values, 4, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDataRef data = IOCFSerialize(payload, 1);
    CFTypeRef client = IOHIDEventSystemClientCreateWithType(NULL, 4, NULL);
    if (!data || !client) return 1;
    CFTypeRef event = IOHIDEventCreateVendorDefinedEvent(NULL, mach_absolute_time(), 0xFF61, 0x5B, 0, CFDataGetBytePtr(data), CFDataGetLength(data), 0);
    if (!event) return 1;
    IOHIDEventSystemClientDispatchEvent(client, event);
    // The event is sent asynchronously.
    usleep(200000);
    printf("device %s\n", argv[1]);
    return 0;
}
