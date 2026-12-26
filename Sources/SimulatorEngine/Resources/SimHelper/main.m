// GestureHubSimHelper - 시뮬레이터 안에서 실행되는 작은 도우미(`xcrun simctl spawn <UDID> <경로> ...`).
//
// 접는 기기(iPhone Duo)의 힌지는 호스트에서 보낼 HID 경로가 없어(DeviceHub는 CoreDevice HID를 쓴다)
// SpringBoard의 시험용 서비스 SBSDisplayToolService로 움직인다. 이 서비스는
// com.apple.springboard.sbdisplay.service 권한을 확인하므로, 빌드할 때 __TEXT,__entitlements 섹션에 넣는다
// (시뮬레이터 프로세스는 코드 서명이 아니라 이 섹션에서 권한을 읽는다).
//
//   hinge <0~1> [duration초]   힌지를 그 위치까지 움직인다(0 닫힘, 1 완전히 펼침 = 180°)
//   swap [duration초]          반대 화면으로 전환
//   unlock                     시험용 잠금(호출마다 10초)을 바로 푼다
//   hid <page> <usage> [hold초]  하드웨어 버튼 HID 이벤트를 backboardd에 직접 넣는다
//   hidserve                   표준 입력에서 한 줄씩 받아 바로 넣는다(앱이 띄워 두고 쓴다)
//       <page> <usage> <1|0> [sender]                 버튼·키
//       services                                      backboardd에 붙은 SimulatorHID 서비스 식별자
//       has <id>                                      그 서비스가 붙어 있는지(yes|no)
//       keyboard off                                  가상 키보드 서비스를 뗀다(키보드 sender로 온 키는 이 서비스로 넣는다)
//       digitizer <displayUUID>                       그 화면의 SimulatorHID 터치 서비스가 붙어 있는지
//       touch <displayUUID> <mask> <0|1> <n> x y ...  그 화면에 손가락 n개(0~1 비율)를 넣는다
//       hinge <0~1> <duration>                        힌지를 움직이고 끝나면 답한다(새로 띄우는 1초를 아낀다)
//
// 하드웨어 버튼을 HID 이벤트로 직접 넣는 이유: iOS 27 시뮬레이터의 SimulatorHID는 dtuhidd(DeviceHub가 쓰는
// CoreDevice HID)가 켜지면 버튼·키보드 서비스를 IOHIDEventSystem에서 떼고, 호스트 Indigo 이벤트가 오면
// 같은 서비스 객체를 다시 붙인다. 그런데 늦게 처리된 제거가 다시 붙인 서비스까지 지워(backboardd 로그
// "Service added" 바로 뒤 "Service removed") 그 뒤로는 기기를 재부팅할 때까지 Indigo 버튼이 사라진다.
// dtuhidd처럼 event-dispatch 권한으로 backboardd에 직접 넣으면 이 서비스를 거치지 않는다.
#import <Foundation/Foundation.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <mach/mach_time.h>
#include <notify.h>
#include <stdatomic.h>

typedef struct __IOHIDEventSystemClient *IOHIDEventSystemClientRef;
typedef struct __IOHIDEvent *IOHIDEventRef;
extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreateWithType(CFAllocatorRef, int type, CFDictionaryRef attributes);
extern IOHIDEventRef IOHIDEventCreateKeyboardEvent(CFAllocatorRef, uint64_t timeStamp, uint32_t usagePage, uint32_t usage, Boolean down, uint32_t flags);
extern void IOHIDEventSystemClientDispatchEvent(IOHIDEventSystemClientRef, IOHIDEventRef);
extern void IOHIDEventSetSenderID(IOHIDEventRef, uint64_t);
extern CFArrayRef IOHIDEventSystemClientCopyServices(IOHIDEventSystemClientRef);
extern CFTypeRef IOHIDEventSystemClientCopyServiceForRegistryID(IOHIDEventSystemClientRef, uint64_t registryID);
extern CFTypeRef IOHIDServiceClientGetRegistryID(CFTypeRef service);
extern CFTypeRef IOHIDServiceClientCopyProperty(CFTypeRef service, CFStringRef key);
extern IOHIDEventRef IOHIDEventCreateDigitizerFingerEvent(CFAllocatorRef, uint64_t timeStamp, uint32_t index, uint32_t identity, uint32_t eventMask,
                                                          double x, double y, double z, double tipPressure, double twist,
                                                          Boolean range, Boolean touch, uint32_t options);
extern void IOHIDEventAppendEvent(IOHIDEventRef parent, IOHIDEventRef child, uint32_t options);
extern void IOHIDEventSetIntegerValue(IOHIDEventRef, uint32_t field, long value);
extern void IOHIDEventSetFloatValue(IOHIDEventRef, uint32_t field, double value);

// 디지타이저 필드(kIOHIDEventTypeDigitizer << 16 | 번호). SimulatorHID가 Indigo 터치를 바꿀 때 채우는 것과 같은 값을 넣는다.
enum {
    kFieldDigitizerType = 0xB0004,
    kFieldDigitizerQuality = 0xB0011,
    kFieldDigitizerDensity = 0xB0012,
    kFieldDigitizerMajorRadius = 0xB0014,
    kFieldDigitizerMinorRadius = 0xB0015,
    kFieldDigitizerIsDisplayIntegrated = 0xB0019,
};

// 화면 하나에 붙이는 가상 터치 서비스. dtuhidd와 같이 HID.framework의 HIDVirtualEventService로 만든다.
// SimulatorHID의 ScreenTouchService와 같은 속성을 줘서 backboardd가 그 화면의 내장 터치스크린으로 받는다.
@interface GHTouchServiceDelegate : NSObject
@property (nonatomic, copy) NSDictionary *properties;
@property (nonatomic, strong) NSMutableDictionary *assigned;
@end

@implementation GHTouchServiceDelegate
// backboardd·UIKit이 서비스에 쓰는 속성(입력 언어에 맞춘 키보드 자판 등)을 받아 두고 돌려준다.
// 버리면 키보드 자판이 처음 값(예: 한국어)에 머물러 영문으로 바꿔도 a가 ㅁ으로 들어갔다.
- (BOOL)setProperty:(id)value forKey:(NSString *)key forService:(id)service {
    @synchronized (self) {
        if (!self.assigned) self.assigned = [NSMutableDictionary dictionary];
        if (value) self.assigned[key] = value; else [self.assigned removeObjectForKey:key];
    }
    if (getenv("GESTUREHUB_HELPER_LOG")) NSLog(@"GestureHub virtual service setProperty %@ = %@", key, value);
    return YES;
}
- (id)propertyForKey:(NSString *)key forService:(id)service {
    @synchronized (self) {
        id value = self.assigned[key];
        if (value) return value;
    }
    return self.properties[key];
}
- (id)copyEventMatching:(NSDictionary *)matching forService:(id)service { return nil; }
// backboardd가 키보드에 보내는 출력(Caps Lock 표시등 등). 받지 않으면 HID.framework가 이 메서드를 불러 도우미가 죽는다.
- (BOOL)setOutputEvent:(id)event forService:(id)service {
    if (getenv("GESTUREHUB_HELPER_LOG")) NSLog(@"GestureHub virtual service output event %@", event);
    return YES;
}
- (void)notification:(NSInteger)type withProperty:(NSDictionary *)property forService:(id)service {}
@end

static NSMutableDictionary<NSString *, id> *gTouchServices;
static NSMutableArray *gTouchDelegates;
static NSMutableSet<NSNumber *> *gOwnServiceIDs;
static IOHIDEventSystemClientRef gHidClient;
static id gResetWatcherClient;
static atomic_bool gNeedsHIDReset = ATOMIC_VAR_INIT(false);

// SimulatorHID의 MainScreenButtonsService 식별자. 버튼 이벤트를 내장 버튼에서 온 것처럼 보이게 한다.
static const uint64_t kMainScreenButtonsSenderID = 0xACEFADE00000001ULL;
// SimulatorHID의 ExternalKeyboardService 식별자. 이 sender로 온 줄은 가상 키보드 서비스로 넣는다.
static const uint64_t kExternalKeyboardSenderID = 0xACEFADE00000002ULL;

// DeviceHub의 dtuhidd가 활성 상태인지(SimulatorHID 내장 버튼·키보드·터치 서비스를 떼어내는 신호).
static BOOL isDtuhiddActive(void) {
    static int token = -1;
    if (token < 0) {
        if (notify_register_check("com.apple.coredevice.dtuhidd.active", &token) != NOTIFY_STATUS_OK) {
            token = -1;
            return NO;
        }
    }
    uint64_t state = 0;
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) return NO;
    return state != 0;
}

// freshClient에서 CoreDevice HID 서비스가 하나라도 붙어 있는지 확인한다.
static BOOL hasCoreDeviceServices(IOHIDEventSystemClientRef client) {
    if (!client) return NO;
    BOOL found = NO;
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    for (CFIndex i = 0; services && i < CFArrayGetCount(services) && !found; i++) {
        id transport = CFBridgingRelease(IOHIDServiceClientCopyProperty(CFArrayGetValueAtIndex(services, i), CFSTR("Transport")));
        if ([transport isKindOfClass:NSString.class] && [(NSString *)transport isEqualToString:@"CoreDevice"]) found = YES;
    }
    if (services) CFRelease(services);
    return found;
}

// backboardd가 재시작되면 기존 IOHIDEventSystemClient와 HIDVirtualEventService 연결이 끊어지므로
// reset 핸들러로 감지해 다음 이벤트 전송 전에 모두 새로 만든다.
static void startResetWatcher(void) {
    if (gResetWatcherClient) return;
    dlopen("/System/Library/PrivateFrameworks/HID.framework/HID", RTLD_NOW);
    Class clientClass = NSClassFromString(@"HIDEventSystemClient");
    if (!clientClass) return;
    id client = ((id (*)(id, SEL, long))objc_msgSend)([clientClass alloc], NSSelectorFromString(@"initWithType:"), 0 /* admin */);
    if (!client) return;
    SEL setQueueSel = NSSelectorFromString(@"setDispatchQueue:");
    SEL setResetSel = NSSelectorFromString(@"setResetHandler:");
    SEL activateSel = NSSelectorFromString(@"activate");
    if ([client respondsToSelector:setQueueSel] && [client respondsToSelector:setResetSel] && [client respondsToSelector:activateSel]) {
        dispatch_queue_t q = dispatch_queue_create("GestureHub.hidreset", DISPATCH_QUEUE_SERIAL);
        ((void (*)(id, SEL, id))objc_msgSend)(client, setQueueSel, q);
        void (^handler)(void) = ^{
            atomic_store(&gNeedsHIDReset, true);
            if (getenv("GESTUREHUB_HELPER_LOG")) NSLog(@"GestureHub HID client reset detected (backboardd restarted)");
        };
        ((void (*)(id, SEL, id))objc_msgSend)(client, setResetSel, handler);
        ((void (*)(id, SEL))objc_msgSend)(client, activateSel);
        gResetWatcherClient = client;
    }
}

static BOOL gHeldKeyboardUsages[256];

static void resetHIDIfNeeded(void) {
    if (!atomic_exchange(&gNeedsHIDReset, false)) return;
    memset(gHeldKeyboardUsages, 0, sizeof(gHeldKeyboardUsages));
    for (id service in gTouchServices.allValues) {
        ((void (*)(id, SEL))objc_msgSend)(service, NSSelectorFromString(@"cancel"));
    }
    [gTouchServices removeAllObjects];
    [gTouchDelegates removeAllObjects];
    [gOwnServiceIDs removeAllObjects];
    if (gHidClient) {
        CFRelease(gHidClient);
        gHidClient = NULL;
    }
}

static IOHIDEventSystemClientRef hidClient(void) {
    resetHIDIfNeeded();
    if (!gHidClient) gHidClient = IOHIDEventSystemClientCreateWithType(kCFAllocatorDefault, 0 /* admin */, NULL);
    return gHidClient;
}

static BOOL dispatchButton(uint32_t page, uint32_t usage, BOOL down, uint64_t sender) {
    IOHIDEventSystemClientRef client = hidClient();
    if (!client) return NO;
    IOHIDEventRef event = IOHIDEventCreateKeyboardEvent(kCFAllocatorDefault, mach_absolute_time(), page, usage, down, 0);
    if (!event) return NO;
    IOHIDEventSetSenderID(event, sender ? sender : kMainScreenButtonsSenderID);
    IOHIDEventSystemClientDispatchEvent(client, event);
    CFRelease(event);
    return YES;
}

// 가상 HID 서비스를 만들어 backboardd에 붙인다(key마다 하나). properties는 delegate가 backboardd에 알려 준다.
static id virtualService(NSString *key, NSDictionary *properties) {
    resetHIDIfNeeded();
    if (!gTouchServices) {
        gTouchServices = [NSMutableDictionary dictionary];
        gTouchDelegates = [NSMutableArray array];
        gOwnServiceIDs = [NSMutableSet set];
        dlopen("/System/Library/PrivateFrameworks/HID.framework/HID", RTLD_NOW);
    }
    id existing = gTouchServices[key];
    if (existing) return existing;
    Class serviceClass = NSClassFromString(@"HIDVirtualEventService"), clientClass = NSClassFromString(@"HIDEventSystemClient");
    if (!serviceClass || !clientClass) return nil;
    GHTouchServiceDelegate *delegate = [GHTouchServiceDelegate new];
    delegate.properties = properties;
    id client = ((id (*)(id, SEL, long))objc_msgSend)([clientClass alloc], NSSelectorFromString(@"initWithType:"), 0 /* admin */);
    id service = [[serviceClass alloc] init];
    ((void (*)(id, SEL, id))objc_msgSend)(service, NSSelectorFromString(@"setClient:"), client);
    ((void (*)(id, SEL, id))objc_msgSend)(service, NSSelectorFromString(@"setDelegate:"), delegate);
    ((void (*)(id, SEL, id))objc_msgSend)(service, NSSelectorFromString(@"setDispatchQueue:"), dispatch_queue_create("GestureHub.virtual", DISPATCH_QUEUE_SERIAL));
    ((void (*)(id, SEL))objc_msgSend)(service, NSSelectorFromString(@"activate"));
    uint64_t sid = ((uint64_t (*)(id, SEL))objc_msgSend)(service, NSSelectorFromString(@"serviceID"));
    if (sid) [gOwnServiceIDs addObject:@(sid)];
    gTouchServices[key] = service;
    [gTouchDelegates addObject:delegate];
    if (getenv("GESTUREHUB_HELPER_LOG")) NSLog(@"GestureHub virtual service created %@ id 0x%llX", key, sid);
    // backboardd가 새 서비스를 붙일 때까지 조금 기다린다.
    usleep(150000);
    return service;
}

static id touchService(NSString *displayUUID) {
    return virtualService(displayUUID, @{
        @"Built-In": @1, @"DisplayIntegrated": @1, @"PrimaryUsagePage": @13, @"PrimaryUsage": @4,
        @"DeviceUsagePairs": @[@{@"DeviceUsagePage": @13, @"DeviceUsage": @4}],
        @"displayUUID": displayUUID, @"Product": @"GestureHub Touch", @"Transport": @"GestureHub",
    });
}

// 하드웨어 키보드. SimulatorHID ExternalKeyboardService와 같은 속성(PrimaryUsagePage 1, PrimaryUsage 6)에
// 화면 키보드 토글(Eject, 소비자 페이지 0x0C)을 위한 Consumer Control(0x0C/0x01)도 함께 선언한다.
// 지워진 키보드 서비스의 식별자로 이벤트만 넣으면 backboardd는 영문 키로만 다뤄 한글 조합(r k → 가)이 되지 않았다.
// 실제로 붙은 키보드 서비스에서 온 키여야 입력 언어의 하드웨어 자판이 적용된다.
static NSString *const kKeyboardServiceKey = @"keyboard";

static id keyboardService(void) {
    return virtualService(kKeyboardServiceKey, @{
        @"PrimaryUsagePage": @1, @"PrimaryUsage": @6,
        @"DeviceUsagePairs": @[
            @{@"DeviceUsagePage": @1, @"DeviceUsage": @6},
            @{@"DeviceUsagePage": @12, @"DeviceUsage": @1},
        ],
        @"Product": @"GestureHub Keyboard", @"Transport": @"GestureHub",
    });
}

static BOOL dispatchKey(uint32_t page, uint32_t usage, BOOL down) {
    id service = keyboardService();
    if (!service) return NO;
    IOHIDEventRef event = IOHIDEventCreateKeyboardEvent(kCFAllocatorDefault, mach_absolute_time(), page, usage, down, 0);
    if (!event) return NO;
    BOOL ok = ((BOOL (*)(id, SEL, id))objc_msgSend)(service, NSSelectorFromString(@"dispatchEvent:"), (__bridge id)event);
    if (!ok) {
        // backboardd 재시작 직후 등 기존 가상 서비스가 거절하면 한 번만 새로 만들어 보낸다.
        atomic_store(&gNeedsHIDReset, true);
        service = keyboardService();
        if (service) ok = ((BOOL (*)(id, SEL, id))objc_msgSend)(service, NSSelectorFromString(@"dispatchEvent:"), (__bridge id)event);
    }
    if (ok && page == 0x07 && usage < 256) {
        gHeldKeyboardUsages[usage] = down;
    }
    CFRelease(event);
    return ok;
}

// 가상 키보드에 눌린 채 남아 있는 일반 키와 수정 키(Shift 등)를 모두 뗀다.
static void releaseHeldKeyboardKeys(void) {
    if (!gTouchServices[kKeyboardServiceKey]) {
        memset(gHeldKeyboardUsages, 0, sizeof(gHeldKeyboardUsages));
        return;
    }
    for (uint32_t u = 0; u < 256; u++) {
        if (gHeldKeyboardUsages[u] && !(u >= 0xE0 && u <= 0xE7)) {
            dispatchKey(0x07, u, NO);
        }
    }
    for (uint32_t u = 0xE0; u <= 0xE7; u++) {
        if (gHeldKeyboardUsages[u]) {
            dispatchKey(0x07, u, NO);
        }
    }
    memset(gHeldKeyboardUsages, 0, sizeof(gHeldKeyboardUsages));
}

// 하드웨어 키보드를 뗐을 때 가상 키보드도 떼어, 화면 키보드가 뜨게 한다.
static void cancelKeyboardService(void) {
    id service = gTouchServices[kKeyboardServiceKey];
    if (!service) return;
    releaseHeldKeyboardKeys();
    ((void (*)(id, SEL))objc_msgSend)(service, NSSelectorFromString(@"cancel"));
    [gTouchServices removeObjectForKey:kKeyboardServiceKey];
    if (getenv("GESTUREHUB_HELPER_LOG")) NSLog(@"GestureHub virtual service keyboard cancelled");
}

static void cancelTouchServices(void) {
    // 마지막 뗌이 앱까지 가기 전에 서비스를 없애면 backboardd가 그 터치를 취소로 바꾼다. 잠시 기다린다.
    if (gTouchServices.count) usleep(600000);
    for (id service in gTouchServices.allValues) ((void (*)(id, SEL))objc_msgSend)(service, NSSelectorFromString(@"cancel"));
    [gTouchServices removeAllObjects];
}

// SimulatorHID가 Indigo 디지타이저 메시지를 바꾸는 방식을 따른다: 손(index 0x400002)과 손가락(index k)을
// 모두 손가락 이벤트로 만들고, 손가락들을 손 이벤트 아래에 붙인다.
static BOOL dispatchTouch(NSString *displayUUID, uint32_t mask, BOOL touching, int count, const double *xy) {
    id service = touchService(displayUUID);
    if (!service) return NO;
    uint64_t now = mach_absolute_time();
    IOHIDEventRef hand = NULL;
    for (int k = 0; k <= count; k++) {
        double x = xy[2 * (k == 0 ? 0 : k - 1)], y = xy[2 * (k == 0 ? 0 : k - 1) + 1];
        IOHIDEventRef event = IOHIDEventCreateDigitizerFingerEvent(kCFAllocatorDefault, now, k == 0 ? 0x00400002 : (uint32_t)k, (uint32_t)(k + 1), mask,
                                                                   x, y, 0, 0, k == 0 ? 0 : 90.0, touching, touching, 0);
        if (!event) { if (hand) CFRelease(hand); return NO; }
        IOHIDEventSetIntegerValue(event, kFieldDigitizerType, 2);
        IOHIDEventSetIntegerValue(event, kFieldDigitizerIsDisplayIntegrated, 1);
        if (k > 0) {
            IOHIDEventSetFloatValue(event, kFieldDigitizerMajorRadius, 4.6);
            IOHIDEventSetFloatValue(event, kFieldDigitizerMinorRadius, 3.8);
            IOHIDEventSetFloatValue(event, kFieldDigitizerQuality, 1.5);
            IOHIDEventSetFloatValue(event, kFieldDigitizerDensity, 1.5);
            IOHIDEventAppendEvent(hand, event, 0);
            CFRelease(event);
        } else {
            hand = event;
        }
    }
    BOOL ok = ((BOOL (*)(id, SEL, id))objc_msgSend)(service, NSSelectorFromString(@"dispatchEvent:"), (__bridge id)hand);
    if (!ok) {
        atomic_store(&gNeedsHIDReset, true);
        service = touchService(displayUUID);
        if (service) ok = ((BOOL (*)(id, SEL, id))objc_msgSend)(service, NSSelectorFromString(@"dispatchEvent:"), (__bridge id)hand);
    }
    CFRelease(hand);
    return ok;
}

// 그 화면에 SimulatorHID(또는 다른) 내장 터치 서비스가 backboardd에 붙어 있는지. 이 도우미와 CoreDevice가 만든 것은 빼고 본다.
// 오래 들고 있는 IOHIDEventSystemClient는 런루프가 없어 서비스 제거 알림을 받지 못하므로 조회마다 새 클라이언트로 묻는다.
static BOOL hasSystemDigitizer(NSString *displayUUID) {
    if (isDtuhiddActive()) return NO;
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreateWithType(kCFAllocatorDefault, 0, NULL);
    if (!client) return NO;
    BOOL found = NO;
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    for (CFIndex i = 0; services && i < CFArrayGetCount(services) && !found; i++) {
        CFTypeRef service = CFArrayGetValueAtIndex(services, i);
        CFTypeRef rid = IOHIDServiceClientGetRegistryID(service);
        uint64_t value = 0;
        if (rid && CFGetTypeID(rid) == CFNumberGetTypeID()) CFNumberGetValue(rid, kCFNumberSInt64Type, &value);
        if ([gOwnServiceIDs containsObject:@(value)]) continue;
        id transport = CFBridgingRelease(IOHIDServiceClientCopyProperty(service, CFSTR("Transport")));
        if ([transport isKindOfClass:NSString.class] && [(NSString *)transport isEqualToString:@"CoreDevice"]) continue;
        id page = CFBridgingRelease(IOHIDServiceClientCopyProperty(service, CFSTR("PrimaryUsagePage")));
        id usage = CFBridgingRelease(IOHIDServiceClientCopyProperty(service, CFSTR("PrimaryUsage")));
        id uuid = CFBridgingRelease(IOHIDServiceClientCopyProperty(service, CFSTR("displayUUID")));
        if ([page isEqual:@13] && [usage isEqual:@4] && [uuid isKindOfClass:NSString.class]
            && [(NSString *)uuid caseInsensitiveCompare:displayUUID] == NSOrderedSame) found = YES;
    }
    if (services) CFRelease(services);
    CFRelease(client);
    return found;
}

// -[SBSDisplayToolService swapDisplayWithSettings:completion:]의 인자 {q d q q B q d d}.
// 실험으로 확인한 뜻: duration, deviceOrientation, profileOverride(0 기본 1 fade 2 continuous), wait,
// targetMode(0 반대 화면, 1 절대 위치), targetHingePosition(0~1). 첫 칸과 마지막 칸은 쓰지 않는다.
typedef struct {
    long long reserved0;
    double duration;
    long long deviceOrientation;
    long long profileOverride;
    BOOL waitForCompletion;
    long long targetMode;
    double targetHingePosition;
    double reserved1;
} GHSwapSettings;

static int fail(const char *message) {
    fprintf(stderr, "%s\n", message);
    return 1;
}


/// SpringBoard 시험용 화면 도구(SBSDisplayToolService)로 힌지를 움직이거나(hinge·swap) 시험 잠금을 푼다(unlock).
/// 끝날 때까지 기다린다. 실패하면 이유를 돌려준다.
static NSString *runDisplayTool(NSString *command, double position, double duration) {
    if (!isfinite(duration) || duration + 10.0 >= (double)INT64_MAX / NSEC_PER_SEC) return @"invalid duration";
    static BOOL loaded = NO;
    if (!loaded) {
        if (!dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_NOW)) {
            return @"could not load SpringBoardServices";
        }
        loaded = YES;
    }
    Class cls = NSClassFromString(@"SBSDisplayToolService");
    if (!cls) return @"this device has no SBSDisplayToolService (it does not fold)";
    id service = [[cls alloc] init];
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    // 완료 블록의 인자는 객체가 아니다. 받지 않는다.
    void (^completion)(void) = ^{ dispatch_semaphore_signal(done); };
    if ([command isEqualToString:@"hinge"] || [command isEqualToString:@"swap"]) {
        GHSwapSettings settings = {0};
        if ([command isEqualToString:@"hinge"]) {
            settings.targetMode = 1;
            settings.targetHingePosition = fmin(1, fmax(0, position));
        }
        settings.duration = fmax(0, duration);
        settings.waitForCompletion = YES;
        ((void (*)(id, SEL, GHSwapSettings, id))objc_msgSend)(service, NSSelectorFromString(@"swapDisplayWithSettings:completion:"), settings, completion);
    } else if ([command isEqualToString:@"unlock"]) {
        ((void (*)(id, SEL, id))objc_msgSend)(service, NSSelectorFromString(@"unlockForTestingWithCompletion:"), completion);
    } else {
        return @"unknown command";
    }
    double timeout = fmax(15.0, duration + 10.0);
    dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC));
    long timedOut = dispatch_semaphore_wait(done, deadline);
    ((void (*)(id, SEL))objc_msgSend)(service, NSSelectorFromString(@"invalidate"));
    return timedOut ? [NSString stringWithFormat:@"SpringBoard did not answer within %.1f seconds", timeout] : nil;
}

static int serveHID(void) {
    if (!hidClient()) { printf("error could not create the HID client\n"); fflush(stdout); return 1; }
    startResetWatcher();
    printf("ready\n");
    fflush(stdout);
    char line[1024];
    while (fgets(line, sizeof line, stdin)) @autoreleasepool {
        if (strncmp(line, "touch ", 6) == 0) {
            char uuid[64] = {0};
            unsigned int mask = 0, touching = 0;
            int count = 0, consumed = 0;
            if (sscanf(line + 6, "%63s %i %u %d%n", uuid, (int *)&mask, &touching, &count, &consumed) < 4 || count < 1 || count > 10) {
                printf("error invalid touch line\n");
            } else {
                double xy[20] = {0};
                const char *cursor = line + 6 + consumed;
                int read = 0;
                for (; read < count * 2; read++) {
                    char *end = NULL;
                    xy[read] = strtod(cursor, &end);
                    if (end == cursor) break;
                    cursor = end;
                }
                if (read < count * 2) printf("error too few coordinates\n");
                else printf(dispatchTouch(@(uuid), mask, touching != 0, count, xy) ? "ok\n" : "error could not send the touch\n");
            }
            fflush(stdout);
            continue;
        }
        // "hinge <0~1> <duration>": 힌지를 그 위치까지 움직이고 끝나면 답한다.
        if (strncmp(line, "hinge ", 6) == 0) {
            double position = 0, duration = 0.4;
            if (sscanf(line + 6, "%lf %lf", &position, &duration) < 1) {
                printf("error invalid hinge line\n");
            } else {
                NSString *error = runDisplayTool(@"hinge", position, duration);
                printf("%s\n", error ? [@"error " stringByAppendingString:error].UTF8String : "ok");
            }
            fflush(stdout);
            continue;
        }
        if (strncmp(line, "digitizer ", 10) == 0) {
            char uuid[64] = {0};
            sscanf(line + 10, "%63s", uuid);
            printf("digitizer %s\n", hasSystemDigitizer(@(uuid)) ? "yes" : "no");
            fflush(stdout);
            continue;
        }
        // "keyboard off": 가상 키보드 서비스를 뗀다(하드웨어 키보드 연결을 끌 때).
        if (strncmp(line, "keyboard off", 12) == 0) {
            cancelKeyboardService();
            printf("ok\n");
            fflush(stdout);
            continue;
        }
        // "keyboard reset": 가상 키보드에 눌려 있던 모든 일반 키·수정 키를 뗀다.
        if (strncmp(line, "keyboard reset", 14) == 0) {
            releaseHeldKeyboardKeys();
            printf("ok\n");
            fflush(stdout);
            continue;
        }
        // "has <id>": 그 서비스가 backboardd에 붙어 있는지.
        // 오래 들고 있는 IOHIDEventSystemClient는 서비스 제거 알림을 받지 못하므로 조회마다 새 클라이언트로 묻는다.
        // dtuhidd가 켜졌거나 CoreDevice HID 서비스가 붙어 있으면 SimulatorHID의 버튼·키보드 서비스는 좀비 상태이므로 항상 no로 답한다.
        if (strncmp(line, "has ", 4) == 0) {
            unsigned long long rid = strtoull(line + 4, NULL, 0);
            BOOL simHIDService = (rid == kMainScreenButtonsSenderID || rid == kExternalKeyboardSenderID);
            if (simHIDService && isDtuhiddActive()) {
                printf("has no\n");
                fflush(stdout);
                continue;
            }
            IOHIDEventSystemClientRef queryClient = IOHIDEventSystemClientCreateWithType(kCFAllocatorDefault, 0, NULL);
            if (!queryClient) {
                printf("has no\n");
                fflush(stdout);
                continue;
            }
            if (simHIDService && hasCoreDeviceServices(queryClient)) {
                CFRelease(queryClient);
                printf("has no\n");
                fflush(stdout);
                continue;
            }
            CFTypeRef service = rid ? IOHIDEventSystemClientCopyServiceForRegistryID(queryClient, rid) : NULL;
            printf("has %s\n", service ? "yes" : "no");
            if (service) CFRelease(service);
            CFRelease(queryClient);
            fflush(stdout);
            continue;
        }
        // "services": backboardd에 지금 붙어 있는 SimulatorHID 서비스(0xACEFADE…) 식별자를 알려 준다.
        if (strncmp(line, "services", 8) == 0) {
            NSMutableString *reply = [NSMutableString stringWithString:@"services"];
            IOHIDEventSystemClientRef queryClient = IOHIDEventSystemClientCreateWithType(kCFAllocatorDefault, 0, NULL);
            CFArrayRef services = queryClient ? IOHIDEventSystemClientCopyServices(queryClient) : NULL;
            for (CFIndex i = 0; services && i < CFArrayGetCount(services); i++) {
                CFTypeRef rid = IOHIDServiceClientGetRegistryID(CFArrayGetValueAtIndex(services, i));
                uint64_t value = 0;
                if (rid && CFGetTypeID(rid) == CFNumberGetTypeID() && CFNumberGetValue(rid, kCFNumberSInt64Type, &value)
                    && (value >> 32) == 0x0ACEFADE) {
                    [reply appendFormat:@" 0x%llX", value];
                }
            }
            if (services) CFRelease(services);
            if (queryClient) CFRelease(queryClient);
            printf("%s\n", reply.UTF8String);
            fflush(stdout);
            continue;
        }
        // "<page> <usage> <1|0> [sender]" (sender를 빼면 내장 버튼)
        unsigned long long page = 0, usage = 0, down = 0, sender = 0;
        int fields = sscanf(line, "%lli %lli %llu %lli", (long long *)&page, (long long *)&usage, &down, (long long *)&sender);
        if (fields < 3) {
            printf("error invalid line\n");
        } else {
            BOOL sent = (fields >= 4 && sender == kExternalKeyboardSenderID)
                ? dispatchKey((uint32_t)page, (uint32_t)usage, down != 0)
                : dispatchButton((uint32_t)page, (uint32_t)usage, down != 0, fields >= 4 ? sender : 0);
            printf(sent ? "ok\n" : "error could not send the event\n");
        }
        fflush(stdout);
    }
    cancelTouchServices();
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) return fail("usage: GestureHubSimHelper hinge <0~1> [duration] | swap [duration] | unlock | hid <page> <usage> [hold] | hidserve");
        if (strcmp(argv[1], "hidserve") == 0) return serveHID();
        if (strcmp(argv[1], "hid") == 0) {
            if (argc < 4) return fail("hid needs a page and a usage");
            uint32_t page = (uint32_t)strtoul(argv[2], NULL, 0), usage = (uint32_t)strtoul(argv[3], NULL, 0);
            double hold = argc > 4 ? fmax(0.02, atof(argv[4])) : 0.1;
            if (!dispatchButton(page, usage, YES, 0)) return fail("could not send the HID event");
            usleep((useconds_t)(hold * 1e6));
            dispatchButton(page, usage, NO, 0);
            printf("ok\n");
            return 0;
        }
        NSString *command = @(argv[1]);
        BOOL absolute = [command isEqualToString:@"hinge"];
        if (absolute && argc < 3) return fail("hinge needs a position (0 to 1)");
        const char *durationArg = absolute ? (argc > 3 ? argv[3] : NULL) : (argc > 2 ? argv[2] : NULL);
        NSString *error = runDisplayTool(command, absolute ? atof(argv[2]) : 0, durationArg ? atof(durationArg) : 0.4);
        if (error) return fail(error.UTF8String);
        printf("ok\n");
        return 0;
    }
}
