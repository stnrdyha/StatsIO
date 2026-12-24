#ifndef StatsIO_Bridging_Header_h
#define StatsIO_Bridging_Header_h

#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <stdint.h>
#include <string.h>
#include <strings.h>

// MARK: - IOHID Private API (Suhu CPU, GPU, dan Baterai di Apple Silicon)

typedef struct __IOHIDEvent *IOHIDEventRef;
typedef struct __IOHIDServiceClient *IOHIDServiceClientRef;
typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;

extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
extern void IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef client, CFDictionaryRef match);
extern CFArrayRef IOHIDEventSystemClientCopyServices(IOHIDEventSystemClientRef client);
extern CFTypeRef IOHIDServiceClientCopyProperty(IOHIDServiceClientRef service, CFStringRef key);
extern IOHIDEventRef IOHIDServiceClientCopyEvent(IOHIDServiceClientRef service, int64_t type, int32_t options, int64_t timeout);
extern double IOHIDEventGetFloatValue(IOHIDEventRef event, int32_t field);

#define kStatsIOHIDEventTypeTemperature 15
#define kStatsIOHIDEventFieldTemperatureLevel (kStatsIOHIDEventTypeTemperature << 16)

typedef struct {
    double cpuAvg;
    double cpuMax;
    double gpuAvg;
    double gpuMax;
    double batteryAvg;
    int cpuCount;
    int gpuCount;
    int batteryCount;
} StatsTemperatureReading;

static inline void stats_read_hid_temperatures(StatsTemperatureReading *out) {
    if (!out) return;
    out->cpuAvg = 0; out->cpuMax = 0; out->cpuCount = 0;
    out->gpuAvg = 0; out->gpuMax = 0; out->gpuCount = 0;
    out->batteryAvg = 0; out->batteryCount = 0;

    static IOHIDEventSystemClientRef sClient = NULL;
    static CFArrayRef sServices = NULL;

    if (!sClient) {
        sClient = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
        if (!sClient) return;

        int pageVal = 0xff00;
        int usageVal = 5;
        CFNumberRef pageNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &pageVal);
        CFNumberRef usageNum = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &usageVal);
        const void *keys[2] = { CFSTR("PrimaryUsagePage"), CFSTR("PrimaryUsage") };
        const void *vals[2] = { pageNum, usageNum };
        CFDictionaryRef matching = CFDictionaryCreate(
            kCFAllocatorDefault, keys, vals, 2,
            &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks
        );
        IOHIDEventSystemClientSetMatching(sClient, matching);
        CFRelease(pageNum);
        CFRelease(usageNum);
        CFRelease(matching);
    }

    if (!sServices || CFArrayGetCount(sServices) == 0) {
        if (sServices) {
            CFRelease(sServices);
            sServices = NULL;
        }
        sServices = IOHIDEventSystemClientCopyServices(sClient);
        if (!sServices) return;
    }

    CFIndex count = CFArrayGetCount(sServices);
    double cpuSum = 0, gpuSum = 0, batSum = 0;
    double tdieSum = 0, tdieMax = 0;
    int tdieCount = 0;

    for (CFIndex i = 0; i < count; i++) {
        IOHIDServiceClientRef service = (IOHIDServiceClientRef)CFArrayGetValueAtIndex(sServices, i);
        if (!service) continue;

        CFTypeRef prodRef = IOHIDServiceClientCopyProperty(service, CFSTR("Product"));
        if (!prodRef) continue;
        if (CFGetTypeID(prodRef) != CFStringGetTypeID()) {
            CFRelease(prodRef);
            continue;
        }

        char name[128] = {0};
        Boolean ok = CFStringGetCString((CFStringRef)prodRef, name, sizeof(name), kCFStringEncodingUTF8);
        CFRelease(prodRef);
        if (!ok) continue;

        IOHIDEventRef event = IOHIDServiceClientCopyEvent(service, kStatsIOHIDEventTypeTemperature, 0, 0);
        if (!event) continue;

        double temp = IOHIDEventGetFloatValue(event, kStatsIOHIDEventFieldTemperatureLevel);
        CFRelease(event);

        if (temp <= 0 || temp >= 130) continue;

        if (strstr(name, "pACC MTR Temp") || strstr(name, "eACC MTR Temp")) {
            cpuSum += temp;
            out->cpuCount++;
            if (temp > out->cpuMax) out->cpuMax = temp;
        } else if (strstr(name, "PMU tdie")) {
            tdieSum += temp;
            tdieCount++;
            if (temp > tdieMax) tdieMax = temp;
        } else if (strstr(name, "GPU MTR Temp")) {
            gpuSum += temp;
            out->gpuCount++;
            if (temp > out->gpuMax) out->gpuMax = temp;
        } else if (strcasestr(name, "gas gauge") || strcasestr(name, "battery")) {
            batSum += temp;
            out->batteryCount++;
        }
    }

    if (out->cpuCount > 0) {
        out->cpuAvg = cpuSum / out->cpuCount;
    } else if (tdieCount > 0) {
        out->cpuAvg = tdieSum / tdieCount;
        out->cpuMax = tdieMax;
        out->cpuCount = tdieCount;
    }

    if (out->gpuCount > 0) out->gpuAvg = gpuSum / out->gpuCount;
    if (out->batteryCount > 0) out->batteryAvg = batSum / out->batteryCount;
}

// MARK: - IOReport Dynamic Loader (Frekuensi E-Cluster & P-Cluster tanpa sudo)

typedef struct IOReportSubscription *StatsIORSubRef;
typedef CFDictionaryRef (*StatsIORCopyChannelsInGroupFn)(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
typedef StatsIORSubRef (*StatsIORCreateSubscriptionFn)(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
typedef CFDictionaryRef (*StatsIORCreateSamplesFn)(StatsIORSubRef, CFMutableDictionaryRef, CFTypeRef);
typedef CFDictionaryRef (*StatsIORCreateSamplesDeltaFn)(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
typedef CFStringRef (*StatsIORChannelGetNameFn)(CFDictionaryRef);
typedef int32_t (*StatsIORStateGetCountFn)(CFDictionaryRef);
typedef CFStringRef (*StatsIORStateGetNameFn)(CFDictionaryRef, int32_t);
typedef int64_t (*StatsIORStateGetResidencyFn)(CFDictionaryRef, int32_t);

typedef struct {
    int available;
    int ready;
    double eFreqMHz;
    double pFreqMHz;
    double eActivePct;
    double pActivePct;
} StatsCPUFreqSample;

static inline int stats_dict_has_channels(CFDictionaryRef dict) {
    if (!dict) return 0;
    CFTypeRef arr = CFDictionaryGetValue(dict, CFSTR("IOReportChannels"));
    return arr && CFGetTypeID(arr) == CFArrayGetTypeID() && CFArrayGetCount((CFArrayRef)arr) > 0;
}

static inline void stats_sample_cpu_freq(
    const double *eFreqsMHz, int eFreqCount,
    const double *pFreqsMHz, int pFreqCount,
    StatsCPUFreqSample *out
) {
    if (!out) return;
    memset(out, 0, sizeof(*out));

    static int sInitDone = 0;
    static int sAvailable = 0;

    static StatsIORCopyChannelsInGroupFn pCopyChannels = NULL;
    static StatsIORCreateSubscriptionFn pCreateSub = NULL;
    static StatsIORCreateSamplesFn pCreateSamples = NULL;
    static StatsIORCreateSamplesDeltaFn pCreateDelta = NULL;
    static StatsIORChannelGetNameFn pGetName = NULL;
    static StatsIORStateGetCountFn pStateCount = NULL;
    static StatsIORStateGetNameFn pStateName = NULL;
    static StatsIORStateGetResidencyFn pStateRes = NULL;

    static StatsIORSubRef sSub = NULL;
    static CFMutableDictionaryRef sSubbed = NULL;
    static CFDictionaryRef sPrevSample = NULL;

    if (!sInitDone) {
        sInitDone = 1;
        void *handle = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY);
        if (!handle) handle = dlopen("libIOReport.dylib", RTLD_LAZY);

        if (handle) {
            pCopyChannels = (StatsIORCopyChannelsInGroupFn)dlsym(handle, "IOReportCopyChannelsInGroup");
            pCreateSub = (StatsIORCreateSubscriptionFn)dlsym(handle, "IOReportCreateSubscription");
            pCreateSamples = (StatsIORCreateSamplesFn)dlsym(handle, "IOReportCreateSamples");
            pCreateDelta = (StatsIORCreateSamplesDeltaFn)dlsym(handle, "IOReportCreateSamplesDelta");
            pGetName = (StatsIORChannelGetNameFn)dlsym(handle, "IOReportChannelGetChannelName");
            pStateCount = (StatsIORStateGetCountFn)dlsym(handle, "IOReportStateGetCount");
            pStateName = (StatsIORStateGetNameFn)dlsym(handle, "IOReportStateGetNameForIndex");
            pStateRes = (StatsIORStateGetResidencyFn)dlsym(handle, "IOReportStateGetResidency");

            if (pCopyChannels && pCreateSub && pCreateSamples && pCreateDelta &&
                pGetName && pStateCount && pStateName && pStateRes) {
                CFDictionaryRef rawCh = pCopyChannels(
                    CFSTR("CPU Stats"),
                    CFSTR("CPU Complex Performance States"),
                    0, 0, 0
                );
                if (!stats_dict_has_channels(rawCh)) {
                    if (rawCh) CFRelease(rawCh);
                    rawCh = pCopyChannels(CFSTR("CPU Stats"), NULL, 0, 0, 0);
                }

                if (!stats_dict_has_channels(rawCh)) {
                    if (rawCh) CFRelease(rawCh);
                } else {
                    CFMutableDictionaryRef mutableCh = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, rawCh);
                    CFRelease(rawCh);
                    if (mutableCh) {
                        sSub = pCreateSub(NULL, mutableCh, &sSubbed, 0, NULL);
                        CFRelease(mutableCh);
                        if (sSub && sSubbed) {
                            sAvailable = 1;
                        }
                    }
                }
            }
        }
    }

    if (!sAvailable) return;
    out->available = 1;

    CFDictionaryRef curr = pCreateSamples(sSub, sSubbed, NULL);
    if (!curr) return;

    if (!sPrevSample) {
        sPrevSample = curr;
        return;
    }

    CFDictionaryRef delta = pCreateDelta(sPrevSample, curr, NULL);
    CFRelease(sPrevSample);
    sPrevSample = curr;
    if (!delta) return;

    out->ready = 1;
    double eWeighted = 0, eActive = 0, eIdle = 0;
    double pWeighted = 0, pActive = 0, pIdle = 0;

    CFTypeRef arrVal = CFDictionaryGetValue(delta, CFSTR("IOReportChannels"));
    if (arrVal && CFGetTypeID(arrVal) == CFArrayGetTypeID()) {
        CFArrayRef channels = (CFArrayRef)arrVal;
        CFIndex chCount = CFArrayGetCount(channels);

        for (CFIndex i = 0; i < chCount; i++) {
            CFDictionaryRef ch = (CFDictionaryRef)CFArrayGetValueAtIndex(channels, i);
            if (!ch || CFGetTypeID(ch) != CFDictionaryGetTypeID()) continue;

            CFStringRef nameRef = pGetName(ch);
            if (!nameRef) continue;
            char chName[64] = {0};
            if (!CFStringGetCString(nameRef, chName, sizeof(chName), kCFStringEncodingUTF8)) continue;

            int isE = (strcasestr(chName, "ECPU") != NULL);
            int isP = (strcasestr(chName, "PCPU") != NULL);
            if (!isE && !isP) continue;

            const double *freqs = isE ? eFreqsMHz : pFreqsMHz;
            int freqCount = isE ? eFreqCount : pFreqCount;
            int32_t stCount = pStateCount(ch);
            if (!freqs || freqCount <= 0 || stCount <= 0) continue;

            int activeIdx = 0;
            for (int32_t s = 0; s < stCount; s++) {
                CFStringRef stNameRef = pStateName(ch, s);
                int64_t res = pStateRes(ch, s);
                char stName[32] = {0};
                if (stNameRef) {
                    CFStringGetCString(stNameRef, stName, sizeof(stName), kCFStringEncodingUTF8);
                }

                if (strcasestr(stName, "IDLE") || strcasestr(stName, "OFF") || strcasestr(stName, "DOWN")) {
                    if (res > 0) {
                        if (isE) eIdle += (double)res; else pIdle += (double)res;
                    }
                } else {
                    if (activeIdx < freqCount && res > 0) {
                        if (isE) {
                            eWeighted += (double)res * freqs[activeIdx];
                            eActive += (double)res;
                        } else {
                            pWeighted += (double)res * freqs[activeIdx];
                            pActive += (double)res;
                        }
                    }
                    activeIdx++;
                }
            }
        }
    }

    if (eActive > 0) out->eFreqMHz = eWeighted / eActive;
    if (pActive > 0) out->pFreqMHz = pWeighted / pActive;
    if (eActive + eIdle > 0) out->eActivePct = (eActive / (eActive + eIdle)) * 100.0;
    if (pActive + pIdle > 0) out->pActivePct = (pActive / (pActive + pIdle)) * 100.0;

    CFRelease(delta);
}

#endif /* StatsIO_Bridging_Header_h */
