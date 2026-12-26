#import "SimBridge.h"
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#include <dlfcn.h>
#include <time.h>

NSErrorDomain const GHSimBridgeErrorDomain = @"GHSimBridgeErrorDomain";

#pragma mark - Indigo HID 상수 (SimulatorKit 메시지 덤프로 확인한 값)

// 메시지: [헤더 0x20][페이로드 0xA0] × (손가락 수 + 1)
//   +0x18 u32  innerSize(페이로드 하나의 크기, 0xA0)
//   +0x1C u8   페이로드 개수
// 페이로드(P):
//   P+0x00 u32 0x0B(디지타이저 이벤트)        P+0x04 u64 타임스탬프(ns)
//   P+0x10 u32 0번은 0x00400002(손), k번은 k(손가락 id)
//   P+0x14 u32 0번은 1, k번은 k+1
//   P+0x18 u32 이벤트 마스크(누름·뗌 3, 이동 4) | 엣지 플래그
//   P+0x1C f64 x 비율  P+0x24 f64 y 비율
//   P+0x3C f64 90.0(손가락만)  P+0x58/0x60 f64 1.5  P+0x70 f64 4.6  P+0x78 f64 3.8 (손가락만)
//   P+0x44 u32 range  P+0x48 u32 touch  P+0x4C u32 target(0x32)  P+0x50 u32 1  P+0x54 u32 2
//   P+0x90 u32 0x1FF
static const size_t kIndigoHeaderSize = 0x20;
static const size_t kIndigoPayloadSize = 0xA0;
static const uint32_t kIndigoTargetTouch = 0x32;
static const uint32_t kIndigoTargetHardware = 0x33;

typedef void *(*IndigoMouseFn)(CGPoint *, CGPoint *, uint32_t, NSEventType, NSSize, uint32_t);
typedef void *(*IndigoButtonFn)(uint32_t, uint32_t, uint32_t);
typedef void *(*IndigoArbitraryFn)(uint32_t, uint32_t, uint32_t, uint32_t);
typedef void *(*IndigoKeyboardFn)(uint32_t, uint32_t);
typedef void *(*IndigoKeyEventFn)(NSEvent *);
typedef void *(*IndigoDeltaFn)(double);

static IndigoMouseFn gMouseFn;
static IndigoButtonFn gButtonFn;
static IndigoArbitraryFn gArbitraryFn;
static IndigoKeyboardFn gKeyboardFn;
static IndigoKeyEventFn gKeyEventFn;
static IndigoDeltaFn gCrownFn;
static IndigoDeltaFn gDialFn;
typedef uint32_t (*IndigoKeyboardTypeFn)(void);
static IndigoKeyboardTypeFn gKeyboardTypeFn;
/// Apple TV는 하드웨어 버튼 대상이 다르다(SimulatorKit SimDeviceScreen.buttonTarget과 같은 값).
static const uint32_t kIndigoTargetTVButtons = 0x15;
/// Vision Pro 디지털 크라운(다이얼) 누름 대상.
static const uint32_t kIndigoTargetDial = 0xC8;

static NSError *GHError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:GHSimBridgeErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: message}];
}

static id GHSend(id target, NSString *selector) {
    SEL sel = NSSelectorFromString(selector);
    if (!target || ![target respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(target, sel);
}

static NSString *GHResolveDeveloperDir(NSString *requested) {
    if (requested.length) return requested;
    NSString *env = NSProcessInfo.processInfo.environment[@"DEVELOPER_DIR"];
    if (env.length) return env;

    static NSString *cached = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSFileManager *fm = NSFileManager.defaultManager;
        // 1) /var/db/xcode_select_link 심볼릭 링크를 직접 읽어 NSTask/CFRunLoop 재진입 없이 0.01ms 안에 해석한다.
        NSString *linked = [fm destinationOfSymbolicLinkAtPath:@"/var/db/xcode_select_link" error:nil];
        if (linked.length && [fm fileExistsAtPath:linked]) {
            cached = linked;
            return;
        }
        if ([fm fileExistsAtPath:@"/Applications/Xcode.app/Contents/Developer"]) {
            cached = @"/Applications/Xcode.app/Contents/Developer";
            return;
        }
        // 2) 폴백: CFRunLoop을 펌핑하는 -[NSTask waitUntilExit] 대신 순수 POSIX popen/pclose를 사용한다.
        FILE *fp = popen("/usr/bin/xcode-select -p 2>/dev/null", "r");
        if (fp) {
            char buf[PATH_MAX] = {0};
            if (fgets(buf, sizeof(buf), fp)) {
                NSString *path = [[NSString stringWithUTF8String:buf]
                                  stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (path.length && [fm fileExistsAtPath:path]) {
                    cached = path;
                }
            }
            pclose(fp);
        }
        if (!cached.length) {
            cached = @"/Applications/Xcode.app/Contents/Developer";
        }
    });
    return cached;
}

/// 실패는 기억하지 않는다. 앱이 켜진 뒤에 Xcode를 설치하거나 처음 열면 다음 호출에서 불러온다.
static BOOL GHLoadFrameworks(NSString *developerDir, NSError **error) {
    static BOOL loaded = NO;
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("gesturehub.simbridge.load", DISPATCH_QUEUE_SERIAL); });
    __block NSString *failure = nil;
    __block BOOL ready = NO;
    dispatch_sync(queue, ^{
        ready = loaded;
        if (ready) return;
        NSArray *coreSimCandidates = @[
            @"/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator",
            [developerDir stringByAppendingPathComponent:@"Library/PrivateFrameworks/CoreSimulator.framework/CoreSimulator"],
        ];
        void *coreSim = NULL;
        for (NSString *path in coreSimCandidates) {
            coreSim = dlopen(path.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
            if (coreSim) break;
        }
        NSString *simKitPath = [[developerDir stringByDeletingLastPathComponent]
                                stringByAppendingPathComponent:@"SharedFrameworks/SimulatorKit.framework/SimulatorKit"];
        void *simKit = dlopen(simKitPath.fileSystemRepresentation, RTLD_NOW | RTLD_GLOBAL);
        if (!coreSim || !simKit) {
            failure = [NSString stringWithFormat:@"Could not load CoreSimulator and SimulatorKit (%s)", dlerror() ?: "unknown"];
            return;
        }
        gMouseFn = (IndigoMouseFn)dlsym(simKit, "IndigoHIDMessageForMouseNSEvent");
        gButtonFn = (IndigoButtonFn)dlsym(simKit, "IndigoHIDMessageForButton");
        gArbitraryFn = (IndigoArbitraryFn)dlsym(simKit, "IndigoHIDMessageForHIDArbitrary");
        gKeyboardFn = (IndigoKeyboardFn)dlsym(simKit, "IndigoHIDMessageForKeyboardArbitrary");
        gCrownFn = (IndigoDeltaFn)dlsym(simKit, "IndigoHIDMessageForDigitalCrownEvent");
        gDialFn = (IndigoDeltaFn)dlsym(simKit, "IndigoHIDMessageForDigitalDialEvent");
        gKeyboardTypeFn = (IndigoKeyboardTypeFn)dlsym(simKit, "IndigoHIDGetKeyboardType");
        gKeyEventFn = (IndigoKeyEventFn)dlsym(simKit, "IndigoHIDMessageForKeyboardNSEvent");
        if (!NSClassFromString(@"SimServiceContext")) {
            failure = @"The SimServiceContext class was not found";
            return;
        }
        ready = loaded = YES;
    });
    if (!ready && error) *error = GHError(1, failure ?: @"Could not load the simulator frameworks");
    return ready;
}

static NSString *GHStateName(long state) {
    switch (state) {
        case 0: return @"Creating";
        case 1: return @"Shutdown";
        case 2: return @"Booting";
        case 3: return @"Booted";
        case 4: return @"ShuttingDown";
        default: return [NSString stringWithFormat:@"State(%ld)", state];
    }
}

BOOL GHIsDisconnectError(NSError *error) {
    if (!error) return NO;
    // SimulatorKit의 SimDeviceLegacyHIDClient가 내는 오류. Swift 오류라 도메인·코드가 버전마다 달라질 수 있어 문구로 가린다.
    //   "Mach port invalid, device disconnected": 기기가 재부팅·종료돼 HID 포트가 사라짐
    //   "Mach port not connected, device may not be ready yet": 부팅 직후 아직 준비 전
    NSString *text = error.localizedDescription ?: @"";
    if ([text rangeOfString:@"Mach port" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([text rangeOfString:@"device disconnected" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([error.domain isEqualToString:NSMachErrorDomain]) return YES;
    NSError *underlying = error.userInfo[NSUnderlyingErrorKey];
    return underlying ? GHIsDisconnectError(underlying) : NO;
}

#pragma mark - GHDisplayInfo

@implementation GHDisplayInfo
@end

#pragma mark - GHSimDeviceInfo

@interface GHSimDeviceInfo ()
@property (nonatomic, readwrite) NSString *udid;
@property (nonatomic, readwrite) NSString *name;
@property (nonatomic, readwrite) NSString *runtimeName;
@property (nonatomic, readwrite) NSString *deviceTypeName;
@property (nonatomic, readwrite) NSString *stateName;
@property (nonatomic, readwrite) BOOL isBooted;
@property (nonatomic, readwrite) NSString *productFamily;
@property (nonatomic, readwrite) NSString *deviceTypeIdentifier;
@property (nonatomic, readwrite) NSString *runtimeIdentifier;
@property (nonatomic, readwrite) NSString *modelIdentifier;
@end

@implementation GHSimDeviceInfo
- (NSString *)description {
    return [NSString stringWithFormat:@"%@ (%@, %@) %@ [%@]", self.name, self.deviceTypeName, self.runtimeName, self.udid, self.stateName];
}
@end

#pragma mark - GHDeviceSession

@interface GHDeviceSession ()
- (instancetype)initWithDevice:(id)device error:(NSError **)error;
@end

@interface GHSimulatorService ()
@property (nonatomic) id serviceContext;
@property (nonatomic) id deviceSet;
@property (nonatomic, readwrite) NSString *developerDir;
@end

@implementation GHSimulatorService

+ (instancetype)serviceWithDeveloperDir:(NSString *)developerDir error:(NSError **)error {
    NSString *dir = GHResolveDeveloperDir(developerDir);
    if (!GHLoadFrameworks(dir, error)) return nil;
    NSError *inner = nil;
    id ctx = ((id (*)(id, SEL, id, NSError **))objc_msgSend)(NSClassFromString(@"SimServiceContext"),
        NSSelectorFromString(@"sharedServiceContextForDeveloperDir:error:"), dir, &inner);
    if (!ctx) {
        if (error) *error = inner ?: GHError(2, @"Could not create SimServiceContext");
        return nil;
    }
    id set = ((id (*)(id, SEL, NSError **))objc_msgSend)(ctx, NSSelectorFromString(@"defaultDeviceSetWithError:"), &inner);
    if (!set) {
        if (error) *error = inner ?: GHError(3, @"Could not open the default simulator set");
        return nil;
    }
    GHSimulatorService *service = [GHSimulatorService new];
    service.serviceContext = ctx;
    service.deviceSet = set;
    service.developerDir = dir;
    return service;
}

- (NSArray *)rawDevices {
    NSArray *devices = GHSend(self.deviceSet, @"devices");
    return [devices isKindOfClass:NSArray.class] ? devices : @[];
}

- (NSArray<GHSimDeviceInfo *> *)devices {
    NSMutableArray *result = [NSMutableArray array];
    for (id device in [self rawDevices]) {
        GHSimDeviceInfo *info = [GHSimDeviceInfo new];
        info.udid = [GHSend(device, @"UDID") UUIDString] ?: @"";
        info.name = GHSend(device, @"name") ?: @"";
        id runtime = GHSend(device, @"runtime");
        info.runtimeName = GHSend(runtime, @"name") ?: @"";
        info.runtimeIdentifier = GHSend(runtime, @"identifier") ?: @"";
        id deviceType = GHSend(device, @"deviceType");
        info.deviceTypeName = GHSend(deviceType, @"name") ?: @"";
        info.deviceTypeIdentifier = GHSend(deviceType, @"identifier") ?: @"";
        id family = GHSend(deviceType, @"productFamily");
        info.productFamily = [family isKindOfClass:NSString.class] ? family : @"";
        id model = GHSend(deviceType, @"modelIdentifier");
        info.modelIdentifier = [model isKindOfClass:NSString.class] ? model : @"";
        long state = ((long (*)(id, SEL))objc_msgSend)(device, NSSelectorFromString(@"state"));
        info.stateName = GHStateName(state);
        info.isBooted = state == 3;
        [result addObject:info];
    }
    [result sortUsingComparator:^NSComparisonResult(GHSimDeviceInfo *a, GHSimDeviceInfo *b) {
        if (a.isBooted != b.isBooted) return a.isBooted ? NSOrderedAscending : NSOrderedDescending;
        NSComparisonResult r = [b.runtimeName compare:a.runtimeName options:NSNumericSearch];
        return r != NSOrderedSame ? r : [a.name compare:b.name options:NSNumericSearch];
    }];
    return result;
}

- (GHDeviceSession *)sessionForUDID:(NSString *)udid error:(NSError **)error {
    for (id device in [self rawDevices]) {
        if ([[GHSend(device, @"UDID") UUIDString] caseInsensitiveCompare:udid] == NSOrderedSame) {
            return [[GHDeviceSession alloc] initWithDevice:device error:error];
        }
    }
    if (error) *error = GHError(4, [NSString stringWithFormat:@"Simulator %@ was not found", udid]);
    return nil;
}

- (BOOL)isDeviceBooted:(NSString *)udid {
    for (id device in [self rawDevices]) {
        if ([[GHSend(device, @"UDID") UUIDString] caseInsensitiveCompare:udid] == NSOrderedSame) {
            return ((long (*)(id, SEL))objc_msgSend)(device, NSSelectorFromString(@"state")) == 3;
        }
    }
    return NO;
}

@end

@implementation GHDeviceSession {
    id _device;
    id _hidClient;
    id _screenDescriptor;
    NSMutableDictionary<NSNumber *, id> *_descriptorsByScreenID;
    unsigned int _currentScreenIDCache;
    uint32_t _touchTargetCache;
    BOOL _touchTargetValid;
    NSUUID *_callbackUUID;
    NSUUID *_legacyObserverToken;
    NSMutableDictionary<NSUUID *, void (^)(void)> *_frameObservers;
    NSMutableDictionary<NSUUID *, void (^)(void)> *_surfaceObservers;
    /// 기기 종류 capabilities.plist의 displays 항목(displayName → 항목).
    NSDictionary<NSString *, NSDictionary *> *_displayCaps;
    NSURL *_resourcesURL;
    /// 기기 종류의 기본 마스크(화면별 마스크가 없을 때 쓴다).
    NSURL *_defaultMaskURL;
    dispatch_queue_t _sendQueue;
}

static unsigned int GHScreenIDForDescriptor(id desc) {
    if (!desc) return 0;
    id props = GHSend(desc, @"screenProperties");
    SEL idSel = NSSelectorFromString(@"screenID");
    if (!props || ![props respondsToSelector:idSel]) return 0;
    return ((unsigned int (*)(id, SEL))objc_msgSend)(props, idSel);
}

- (instancetype)initWithDevice:(id)device error:(NSError **)error {
    if (!(self = [super init])) return nil;
    _device = device;
    _descriptorsByScreenID = [NSMutableDictionary dictionary];
    _frameObservers = [NSMutableDictionary dictionary];
    _surfaceObservers = [NSMutableDictionary dictionary];
    _udid = [GHSend(device, @"UDID") UUIDString] ?: @"";
    _name = GHSend(device, @"name") ?: @"";
    _useCustomTouchEncoder = YES;
    _sendQueue = dispatch_queue_create("gesturehub.hid.send", DISPATCH_QUEUE_SERIAL);

    long state = ((long (*)(id, SEL))objc_msgSend)(device, NSSelectorFromString(@"state"));
    if (state != 3) {
        if (error) *error = GHError(5, [NSString stringWithFormat:@"The simulator %@ is not booted", _name]);
        return nil;
    }

    Class hidClass = NSClassFromString(@"SimulatorKit.SimDeviceLegacyHIDClient")
                  ?: NSClassFromString(@"_TtC12SimulatorKit24SimDeviceLegacyHIDClient");
    if (!hidClass) {
        if (error) *error = GHError(6, @"The SimDeviceLegacyHIDClient class was not found");
        return nil;
    }
    NSError *inner = nil;
    _hidClient = ((id (*)(id, SEL, id, NSError **))objc_msgSend)([hidClass alloc],
        NSSelectorFromString(@"initWithDevice:error:"), device, &inner);
    if (!_hidClient) {
        if (error) *error = inner ?: GHError(7, @"Could not create the HID client");
        return nil;
    }

    id deviceType = GHSend(device, @"deviceType");
    id scale = [deviceType respondsToSelector:NSSelectorFromString(@"mainScreenScale")] ? [deviceType valueForKey:@"mainScreenScale"] : nil;
    _screenScale = [scale respondsToSelector:@selector(doubleValue)] ? [scale doubleValue] : 0;
    id chrome = GHSend(deviceType, @"chromeIdentifier");
    _chromeIdentifier = [chrome isKindOfClass:NSString.class] ? chrome : nil;
    id mask = GHSend(deviceType, @"framebufferMaskURL");
    _defaultMaskURL = [mask isKindOfClass:NSURL.class] ? mask : nil;
    id bundle = GHSend(deviceType, @"bundle");
    // deviceType.bundle은 NSBundle이 아니라 SimProfileBundle이다. 형 검사 대신 resourceURL·bundlePath를 직접 묻는다.
    // (예전에는 NSBundle 검사에서 걸러져 화면별 마스크·기본 회전을 읽지 못했고, Duo 안쪽 화면에 바깥 화면 마스크가 씌워졌다.)
    id resourceValue = GHSend(bundle, @"resourceURL");
    NSURL *resources = [resourceValue isKindOfClass:NSURL.class] ? resourceValue : nil;
    if (!resources) {
        id path = GHSend(bundle, @"bundlePath");
        if (![path isKindOfClass:NSString.class]) { id url = GHSend(bundle, @"bundleURL"); path = [url isKindOfClass:NSURL.class] ? [url path] : nil; }
        if ([path isKindOfClass:NSString.class]) resources = [NSURL fileURLWithPath:[path stringByAppendingPathComponent:@"Contents/Resources"] isDirectory:YES];
    }
    _resourcesURL = resources;
    NSDictionary *caps = resources ? [NSDictionary dictionaryWithContentsOfURL:[resources URLByAppendingPathComponent:@"capabilities.plist"]] : nil;
    NSMutableDictionary *byName = [NSMutableDictionary dictionary];
    id capsRoot = caps[@"capabilities"] ?: caps;
    for (NSDictionary *d in ([capsRoot isKindOfClass:NSDictionary.class] ? capsRoot[@"displays"] : nil)) {
        if ([d isKindOfClass:NSDictionary.class] && [d[@"displayName"] isKindOfClass:NSString.class]) byName[d[@"displayName"]] = d;
    }
    _displayCaps = byName;
    id family = GHSend(deviceType, @"productFamily");
    _productFamily = [family isKindOfClass:NSString.class] ? family : @"";
    id model = GHSend(deviceType, @"modelIdentifier");
    _modelIdentifier = [model isKindOfClass:NSString.class] ? model : @"";
    [self findMainScreen];
    // 고른 화면의 마스크·기본 회전을 capabilities에서 다시 읽는다.
    unsigned int initialScreen = [self currentScreenID];
    if (initialScreen) { _screenDescriptor = nil; [self selectScreenID:initialScreen]; }
    return self;
}

- (void)dealloc {
    [self _unregisterDescriptorCallbacksLocked];
}

- (NSString *)dataPath {
    id value = nil;
    @try { value = [_device valueForKey:@"dataPath"]; } @catch (__unused NSException *e) { value = nil; }
    if ([value isKindOfClass:[NSURL class]]) return [(NSURL *)value path];
    if ([value isKindOfClass:[NSString class]]) return value;
    return nil;
}

- (id)rawDevice {
    return _device;
}

- (BOOL)isBooted {
    return ((long (*)(id, SEL))objc_msgSend)(_device, NSSelectorFromString(@"state")) == 3;
}

#pragma mark Screen

- (void)findMainScreen {
    id io = GHSend(_device, @"io");
    NSArray *ports = GHSend(io, @"ioPorts");
    Protocol *surfaceProto = objc_getProtocol("SimDisplayIOSurfaceRenderable");
    id best = nil;
    double bestArea = 0;
    for (id port in ports) {
        id desc = GHSend(port, @"descriptor");
        if (!desc || (surfaceProto && ![desc conformsToProtocol:surfaceProto])) continue;
        unsigned int sid = GHScreenIDForDescriptor(desc);
        if (sid) _descriptorsByScreenID[@(sid)] = desc;
        CGSize size = CGSizeZero;
        if ([desc respondsToSelector:NSSelectorFromString(@"displaySize")]) {
            size = ((CGSize (*)(id, SEL))objc_msgSend)(desc, NSSelectorFromString(@"displaySize"));
        }
        // 메인 LCD가 가장 크다. 무선(CarPlay)·TVOut 화면은 0×0으로 나온다.
        double area = size.width * size.height;
        if (area > bestArea) {
            bestArea = area;
            best = desc;
            _screenPixelSize = size;
        }
    }
    _screenDescriptor = best;
    _currentScreenIDCache = GHScreenIDForDescriptor(best);
    _touchTargetValid = NO;
}

- (NSArray<NSString *> *)debugDisplays {
    NSMutableArray *out = [NSMutableArray array];
    id io = GHSend(_device, @"io");
    NSArray *ports = GHSend(io, @"ioPorts");
    Protocol *surfaceProto = objc_getProtocol("SimDisplayIOSurfaceRenderable");
    for (id port in ports) {
        id desc = GHSend(port, @"descriptor");
        if (!desc || (surfaceProto && ![desc conformsToProtocol:surfaceProto])) continue;
        CGSize size = CGSizeZero;
        if ([desc respondsToSelector:NSSelectorFromString(@"displaySize")]) {
            size = ((CGSize (*)(id, SEL))objc_msgSend)(desc, NSSelectorFromString(@"displaySize"));
        }
        id props = GHSend(desc, @"screenProperties");
        id state = GHSend(desc, @"state");
        id surface = GHSend(desc, @"framebufferSurface");
        NSMutableString *line = [NSMutableString stringWithFormat:@"%.0fx%.0f current=%d surface=%@", size.width, size.height, desc == _screenDescriptor, surface ? @"Y" : @"N"];
        for (id obj in @[props ?: NSNull.null, state ?: NSNull.null, desc]) {
            if (obj == NSNull.null) continue;
            unsigned pc = 0;
            Protocol * __unsafe_unretained *protos = class_copyProtocolList(object_getClass(obj), &pc);
            for (unsigned i = 0; i < pc; i++) [line appendFormat:@"\n  <%s>", protocol_getName(protos[i])];
            free(protos);
            for (NSString *key in @[@"name", @"screenID", @"displayClass", @"uiOrientation", @"powerState", @"backlightActive", @"isBacklightActive", @"displayBacklightActive", @"isPrimary", @"primary", @"displayType", @"screenType", @"isPowered", @"uniqueId", @"deviceName"]) {
                SEL sel = NSSelectorFromString(key);
                if (![obj respondsToSelector:sel]) continue;
                NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
                const char *t = sig.methodReturnType;
                if (t[0] == '@') [line appendFormat:@"\n  %@ = %@", key, ((id (*)(id, SEL))objc_msgSend)(obj, sel)];
                else [line appendFormat:@"\n  %@ = %ld (%s)", key, ((long (*)(id, SEL))objc_msgSend)(obj, sel), t];
            }
        }
        [out addObject:line];
    }
    return out;
}

- (NSInteger)interfaceOrientation {
    if (!_screenDescriptor) return 0;
    id props = GHSend(_screenDescriptor, @"screenProperties");
    SEL sel = NSSelectorFromString(@"uiOrientation");
    if (!props || ![props respondsToSelector:sel]) return 0;
    return ((long (*)(id, SEL))objc_msgSend)(props, sel);
}

- (IOSurfaceRef)copyFramebufferSurface {
    @synchronized (self) { return [self lockedCopyFramebufferSurface]; }
}

- (IOSurfaceRef)lockedCopyFramebufferSurface {
    if (!_screenDescriptor) [self findMainScreen];
    id surface = GHSend(_screenDescriptor, @"framebufferSurface");
    if (!surface) return NULL;
    IOSurfaceRef ref = (__bridge IOSurfaceRef)surface;
    _screenPixelSize = CGSizeMake(IOSurfaceGetWidth(ref), IOSurfaceGetHeight(ref));
    CFRetain(ref);
    return ref;
}

- (NSArray<GHDisplayInfo *> *)integratedDisplays {
    NSMutableArray *out = [NSMutableArray array];
    id io = GHSend(_device, @"io");
    Protocol *surfaceProto = objc_getProtocol("SimDisplayIOSurfaceRenderable");
    for (id port in GHSend(io, @"ioPorts")) {
        id desc = GHSend(port, @"descriptor");
        if (!desc || (surfaceProto && ![desc conformsToProtocol:surfaceProto])) continue;
        id props = GHSend(desc, @"screenProperties");
        if (!props) continue;
        SEL typeSel = NSSelectorFromString(@"screenType");
        // screenType 0 = 기기에 붙은 화면(LCD). TVOut·CarPlay·Resizable은 뺀다.
        if ([props respondsToSelector:typeSel] && ((unsigned long (*)(id, SEL))objc_msgSend)(props, typeSel) != 0) continue;
        CGSize size = CGSizeZero;
        if ([desc respondsToSelector:NSSelectorFromString(@"displaySize")]) {
            size = ((CGSize (*)(id, SEL))objc_msgSend)(desc, NSSelectorFromString(@"displaySize"));
        }
        if (size.width <= 0 || size.height <= 0) continue;
        GHDisplayInfo *info = [GHDisplayInfo new];
        SEL idSel = NSSelectorFromString(@"screenID");
        info.screenID = [props respondsToSelector:idSel] ? ((unsigned int (*)(id, SEL))objc_msgSend)(props, idSel) : 0;
        info.name = GHSend(props, @"name") ?: @"";
        id uid = GHSend(props, @"uniqueId");
        info.uniqueID = [uid isKindOfClass:NSString.class] ? uid : ([uid respondsToSelector:@selector(UUIDString)] ? [uid UUIDString] : @"");
        info.pixelSize = size;
        @synchronized (self) { info.isCurrent = desc == _screenDescriptor; }
        NSDictionary *cap = _displayCaps[info.name];
        info.nativeRotation = [cap[@"nativeRotation"] respondsToSelector:@selector(intValue)] ? [cap[@"nativeRotation"] intValue] : 0;
        NSString *maskID = cap[@"framebufferMaskIdentifier"];
        if ([maskID isKindOfClass:NSString.class] && _resourcesURL) {
            NSURL *url = [_resourcesURL URLByAppendingPathComponent:[maskID stringByAppendingPathExtension:@"pdf"]];
            if ([NSFileManager.defaultManager fileExistsAtPath:url.path]) info.maskURL = url;
        }
        [out addObject:info];
    }
    [out sortUsingComparator:^NSComparisonResult(GHDisplayInfo *a, GHDisplayInfo *b) { return a.screenID < b.screenID ? NSOrderedAscending : NSOrderedDescending; }];
    return out;
}

- (IOSurfaceRef)copyFramebufferSurfaceForScreenID:(unsigned int)screenID {
    if (!screenID) return NULL;
    id desc = nil;
    @synchronized (self) {
        desc = _descriptorsByScreenID[@(screenID)];
    }
    if (!desc) {
        id io = GHSend(_device, @"io");
        for (id port in GHSend(io, @"ioPorts")) {
            id candidate = GHSend(port, @"descriptor");
            unsigned int sid = GHScreenIDForDescriptor(candidate);
            if (!sid) continue;
            @synchronized (self) { _descriptorsByScreenID[@(sid)] = candidate; }
            if (sid == screenID) { desc = candidate; break; }
        }
    }
    if (!desc) return NULL;
    id surface = GHSend(desc, @"framebufferSurface");
    if (!surface) return NULL;
    IOSurfaceRef ref = (__bridge IOSurfaceRef)surface;
    CFRetain(ref);
    return ref;
}

- (unsigned int)currentScreenID {
    @synchronized (self) {
        if (_currentScreenIDCache) return _currentScreenIDCache;
        unsigned int sid = GHScreenIDForDescriptor(_screenDescriptor);
        _currentScreenIDCache = sid;
        return sid;
    }
}

/// 화면 포트(descriptor)의 capabilities 항목.
- (NSDictionary *)capForDescriptor:(id)desc {
    if (!desc) return nil;
    id name = GHSend(GHSend(desc, @"screenProperties"), @"name");
    return [name isKindOfClass:NSString.class] ? _displayCaps[name] : nil;
}

/// 지금 미러링하는 화면의 기기 프레임 식별자(capabilities의 화면별 chromeIdentifier). 없으면 nil.
- (NSString *)currentChromeIdentifier {
    @synchronized (self) {
        id value = [self capForDescriptor:_screenDescriptor][@"chromeIdentifier"];
        return [value isKindOfClass:NSString.class] ? value : nil;
    }
}

/// 터치를 보낼 Indigo 대상.
/// 화면이 하나뿐인 기기는 기본 내장 터치 장치(0x32)로 보낸다.
/// 터치 화면이 둘 이상인 기기(iPhone Duo)는 Xcode Simulator·DeviceHub처럼 지금 화면의 대상(0x40000000 | screenID)으로 보낸다.
/// 시뮬레이터 안 SimulatorHID는 화면마다 ScreenTouchService를 만들고 이 대상으로 찾는다. 0x32는 마지막에 만들어진
/// 내장 터치 장치(Duo에서는 안쪽 화면)로만 가서, 바깥 화면이 켜져 있어도 터치가 안쪽 화면으로 갔다.
/// 터치 장치가 없는 화면의 대상으로 보내면 backboardd가 죽으므로 capabilities의 hasDigitizer를 확인한다.
- (uint32_t)touchTarget {
    @synchronized (self) {
        if (_touchTargetValid) return _touchTargetCache;
        NSUInteger touchScreens = 0;
        for (NSDictionary *cap in _displayCaps.allValues) {
            if ([cap[@"displayType"] isEqual:@"integrated"] && [cap[@"hasDigitizer"] boolValue]) touchScreens++;
        }
        uint32_t resolved = kIndigoTargetTouch;
        if (touchScreens >= 2 && _screenDescriptor) {
            NSDictionary *cap = [self capForDescriptor:_screenDescriptor];
            if ([cap[@"hasDigitizer"] boolValue]) {
                unsigned int screenID = _currentScreenIDCache ?: GHScreenIDForDescriptor(_screenDescriptor);
                if (screenID) resolved = (0x40000000u | screenID);
            }
        }
        _touchTargetCache = resolved;
        _touchTargetValid = YES;
        return resolved;
    }
}

/// 마스크와 기본 회전은 따로 저장하지 않고, 지금 미러링하는 화면에서 그때그때 읽는다.
/// (따로 저장하면 화면 전환이 겹칠 때 안쪽 화면을 바깥 화면 마스크·회전으로 그리는 일이 생겼다.)
- (NSURL *)framebufferMaskURL {
    @synchronized (self) {
        NSString *maskID = [self capForDescriptor:_screenDescriptor][@"framebufferMaskIdentifier"];
        if ([maskID isKindOfClass:NSString.class] && _resourcesURL) {
            NSURL *url = [_resourcesURL URLByAppendingPathComponent:[maskID stringByAppendingPathExtension:@"pdf"]];
            if ([NSFileManager.defaultManager fileExistsAtPath:url.path]) return url;
        }
        return _defaultMaskURL;
    }
}

- (int)currentNativeRotation {
    @synchronized (self) {
        id value = [self capForDescriptor:_screenDescriptor][@"nativeRotation"];
        return [value respondsToSelector:@selector(intValue)] ? [value intValue] : 0;
    }
}

- (NSString *)currentDisplayUniqueID {
    id desc;
    @synchronized (self) { desc = _screenDescriptor; }
    if (!desc) return [self integratedDisplays].firstObject.uniqueID;
    id uid = GHSend(GHSend(desc, @"screenProperties"), @"uniqueId");
    if ([uid isKindOfClass:NSString.class]) return uid;
    return [uid respondsToSelector:@selector(UUIDString)] ? [uid UUIDString] : nil;
}

- (BOOL)selectScreenID:(unsigned int)screenID {
    @synchronized (self) {
        id targetDesc = screenID ? _descriptorsByScreenID[@(screenID)] : nil;
        if (!targetDesc) {
            id io = GHSend(_device, @"io");
            for (id port in GHSend(io, @"ioPorts")) {
                id desc = GHSend(port, @"descriptor");
                unsigned int sid = GHScreenIDForDescriptor(desc);
                if (!sid) continue;
                _descriptorsByScreenID[@(sid)] = desc;
                if (sid == screenID) targetDesc = desc;
            }
        }
        if (!targetDesc) return NO;
        if (targetDesc == _screenDescriptor) {
            _currentScreenIDCache = screenID;
            return YES;
        }
        BOOL streaming = _callbackUUID != nil || _frameObservers.count > 0;
        [self _unregisterDescriptorCallbacksLocked];
        _screenDescriptor = targetDesc;
        _currentScreenIDCache = screenID;
        _touchTargetValid = NO;
        if ([targetDesc respondsToSelector:NSSelectorFromString(@"displaySize")]) {
            _screenPixelSize = ((CGSize (*)(id, SEL))objc_msgSend)(targetDesc, NSSelectorFromString(@"displaySize"));
        }
        if (streaming && _frameObservers.count > 0) {
            [self _registerDescriptorCallbacksLocked];
            NSArray<void (^)(void)> *handlers = _surfaceObservers.allValues;
            if (handlers.count > 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    for (void (^h)(void) in handlers) h();
                });
            }
        }
        return YES;
    }
}

- (void)_registerDescriptorCallbacksLocked {
    if (_callbackUUID || _frameObservers.count == 0) return;
    if (!_screenDescriptor) [self findMainScreen];
    if (!_screenDescriptor) return;
    NSUUID *uuid = [NSUUID UUID];
    _callbackUUID = uuid;
    __weak GHDeviceSession *weakSelf = self;
    SEL damageSel = NSSelectorFromString(@"registerCallbackWithUUID:damageRectanglesCallback:");
    if ([_screenDescriptor respondsToSelector:damageSel]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(_screenDescriptor, damageSel, uuid, ^(id rects) {
            GHDeviceSession *strongSelf = weakSelf;
            if (!strongSelf) return;
            NSArray<void (^)(void)> *handlers = nil;
            @synchronized (strongSelf) {
                handlers = strongSelf->_frameObservers.allValues;
            }
            if (handlers.count > 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    for (void (^h)(void) in handlers) h();
                });
            }
        });
    }
    SEL surfaceSel = NSSelectorFromString(@"registerCallbackWithUUID:ioSurfacesChangeCallback:");
    if ([_screenDescriptor respondsToSelector:surfaceSel]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(_screenDescriptor, surfaceSel, uuid, ^(id surfaces) {
            GHDeviceSession *strongSelf = weakSelf;
            if (!strongSelf) return;
            NSArray<void (^)(void)> *handlers = nil;
            @synchronized (strongSelf) {
                handlers = strongSelf->_surfaceObservers.allValues;
            }
            if (handlers.count > 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    for (void (^h)(void) in handlers) h();
                });
            }
        });
    }
}

- (void)_unregisterDescriptorCallbacksLocked {
    if (!_callbackUUID || !_screenDescriptor) {
        _callbackUUID = nil;
        return;
    }
    SEL damage = NSSelectorFromString(@"unregisterDamageRectanglesCallbackWithUUID:");
    SEL surfaces = NSSelectorFromString(@"unregisterIOSurfacesChangeCallbackWithUUID:");
    if ([_screenDescriptor respondsToSelector:damage]) ((void (*)(id, SEL, id))objc_msgSend)(_screenDescriptor, damage, _callbackUUID);
    if ([_screenDescriptor respondsToSelector:surfaces]) ((void (*)(id, SEL, id))objc_msgSend)(_screenDescriptor, surfaces, _callbackUUID);
    _callbackUUID = nil;
}

- (NSUUID *)addScreenUpdateObserverWithFrameHandler:(void (^)(void))frameHandler surfaceHandler:(void (^)(void))surfaceHandler {
    NSUUID *token = [NSUUID UUID];
    @synchronized (self) {
        if (frameHandler) _frameObservers[token] = [frameHandler copy];
        if (surfaceHandler) _surfaceObservers[token] = [surfaceHandler copy];
        [self _registerDescriptorCallbacksLocked];
    }
    return token;
}

- (void)removeScreenUpdateObserver:(NSUUID *)token {
    if (!token) return;
    @synchronized (self) {
        [_frameObservers removeObjectForKey:token];
        [_surfaceObservers removeObjectForKey:token];
        if (_frameObservers.count == 0 && _surfaceObservers.count == 0) {
            [self _unregisterDescriptorCallbacksLocked];
        }
    }
}

- (void)startScreenUpdatesWithFrameHandler:(void (^)(void))frameHandler surfaceHandler:(void (^)(void))surfaceHandler {
    @synchronized (self) {
        if (_legacyObserverToken) {
            [_frameObservers removeObjectForKey:_legacyObserverToken];
            [_surfaceObservers removeObjectForKey:_legacyObserverToken];
            _legacyObserverToken = nil;
        }
        NSUUID *token = [NSUUID UUID];
        _legacyObserverToken = token;
        if (frameHandler) _frameObservers[token] = [frameHandler copy];
        if (surfaceHandler) _surfaceObservers[token] = [surfaceHandler copy];
        [self _registerDescriptorCallbacksLocked];
    }
}

- (void)stopScreenUpdates {
    @synchronized (self) {
        if (_legacyObserverToken) {
            [_frameObservers removeObjectForKey:_legacyObserverToken];
            [_surfaceObservers removeObjectForKey:_legacyObserverToken];
            _legacyObserverToken = nil;
        }
        if (_frameObservers.count == 0 && _surfaceObservers.count == 0) {
            [self _unregisterDescriptorCallbacksLocked];
        }
    }
}

#pragma mark Sending

- (BOOL)sendMessage:(void *)message error:(NSError **)error {
    if (!message) {
        if (error) *error = GHError(10, @"Could not create the HID message");
        return NO;
    }
    SEL sel = NSSelectorFromString(@"sendWithMessage:freeWhenDone:completionQueue:completion:");
    if (![_hidClient respondsToSelector:sel]) {
        free(message);
        if (error) *error = GHError(11, @"The HID client does not support sendWithMessage:");
        return NO;
    }
    // 메시지는 순서가 중요하므로 직렬 큐에서 완료를 기다린다. 기다리지 않으면 빠른 연속 이동에서 순서가 섞인다.
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block NSError *sendError = nil;
    ((void (*)(id, SEL, void *, BOOL, dispatch_queue_t, void (^)(NSError *)))objc_msgSend)(
        _hidClient, sel, message, YES, _sendQueue, ^(NSError *e) {
            sendError = e;
            dispatch_semaphore_signal(done);
        });
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC))) != 0) {
        if (error) *error = GHError(12, @"The HID message was not sent within 2 seconds");
        return NO;
    }
    if (sendError) {
        if (error) *error = sendError;
        return NO;
    }
    return YES;
}

// 엣지 플래그(이벤트 마스크 상위 비트). SimulatorKit의 IndigoHIDEdge 1~4가 만드는 값을 그대로 쓴다.
// 실험으로 확인한 대응(세로 기준 물리 가장자리): 1=위 0x02, 2=왼쪽 0x08, 3=아래 0x01, 4=오른쪽 0x04.
// 아래쪽 플래그가 붙으면 위치와 상관없이 홈 인디케이터 제스처(홈·앱 전환)로 처리된다.
static uint32_t GHEdgeFlags(GHTouchEdge edge) {
    switch (edge) {
        case GHTouchEdgeTop: return 0x02040000;
        case GHTouchEdgeLeft: return 0x08040000;
        case GHTouchEdgeBottom: return 0x01040000;
        case GHTouchEdgeRight: return 0x04040000;
        default: return 0;
    }
}

static uint32_t GHIndigoEdge(GHTouchEdge edge) {
    switch (edge) {
        case GHTouchEdgeTop: return 1;
        case GHTouchEdgeLeft: return 2;
        case GHTouchEdgeBottom: return 3;
        case GHTouchEdgeRight: return 4;
        default: return 0;
    }
}

static void *GHBuildTouchMessage(NSArray<NSValue *> *points, GHTouchPhase phase, GHTouchEdge edge, uint32_t target, size_t *outSize) {
    NSUInteger fingers = points.count;
    size_t count = fingers + 1;
    size_t size = kIndigoHeaderSize + kIndigoPayloadSize * count;
    uint8_t *msg = calloc(1, size);
    if (!msg) return NULL;
    *(uint32_t *)(msg + 0x18) = (uint32_t)kIndigoPayloadSize;
    *(uint8_t *)(msg + 0x1C) = (uint8_t)count;
    uint64_t timestamp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    uint32_t mask = GHEdgeFlags(edge) | (phase == GHTouchPhaseMoved ? 0x4 : 0x3);
    uint32_t touching = phase == GHTouchPhaseEnded ? 0 : 1;
    for (size_t k = 0; k < count; k++) {
        uint8_t *p = msg + kIndigoHeaderSize + kIndigoPayloadSize * k;
        CGPoint pt = points[k == 0 ? 0 : k - 1].pointValue;
        *(uint32_t *)(p + 0x00) = 0x0B;
        *(uint64_t *)(p + 0x04) = timestamp;
        *(uint32_t *)(p + 0x10) = k == 0 ? 0x00400002 : (uint32_t)k;
        *(uint32_t *)(p + 0x14) = (uint32_t)(k + 1);
        *(uint32_t *)(p + 0x18) = mask;
        *(double *)(p + 0x1C) = pt.x;
        *(double *)(p + 0x24) = pt.y;
        if (k > 0) {
            *(double *)(p + 0x3C) = 90.0;
            *(double *)(p + 0x58) = 1.5;
            *(double *)(p + 0x60) = 1.5;
            *(double *)(p + 0x70) = 4.6;
            *(double *)(p + 0x78) = 3.8;
        }
        *(uint32_t *)(p + 0x44) = touching;
        *(uint32_t *)(p + 0x48) = touching;
        *(uint32_t *)(p + 0x4C) = target;
        *(uint32_t *)(p + 0x50) = 1;
        *(uint32_t *)(p + 0x54) = 2;
        *(uint32_t *)(p + 0x90) = 0x1FF;
    }
    if (outSize) *outSize = size;
    return msg;
}

- (BOOL)sendTouches:(NSArray<NSValue *> *)normalizedPoints phase:(GHTouchPhase)phase edge:(GHTouchEdge)edge error:(NSError **)error {
    if (normalizedPoints.count == 0 || normalizedPoints.count > 20) {
        if (error) *error = GHError(20, @"The number of fingers must be 1 to 20");
        return NO;
    }
    void *message = NULL;
    size_t size = 0;
    uint32_t target = [self touchTarget];
    if (_useCustomTouchEncoder || normalizedPoints.count > 2 || !gMouseFn) {
        message = GHBuildTouchMessage(normalizedPoints, phase, edge, target, &size);
    } else {
        CGPoint p0 = normalizedPoints[0].pointValue;
        CGPoint p1 = normalizedPoints.count > 1 ? normalizedPoints[1].pointValue : CGPointZero;
        NSEventType type = phase == GHTouchPhaseBegan ? NSEventTypeLeftMouseDown
                         : phase == GHTouchPhaseMoved ? NSEventTypeLeftMouseDragged : NSEventTypeLeftMouseUp;
        message = gMouseFn(&p0, normalizedPoints.count > 1 ? &p1 : NULL, target, type, NSMakeSize(1, 1), (uint32_t)GHIndigoEdge(edge));
        size = kIndigoHeaderSize + kIndigoPayloadSize * (normalizedPoints.count + 1);
        // Apple 함수는 앞 메시지에서 16ms가 안 지난 이동을 NULL로 버린다. 버리지 않고 같은 형식의 자체 메시지로 보낸다.
        if (!message && phase == GHTouchPhaseMoved) {
            message = GHBuildTouchMessage(normalizedPoints, phase, edge, target, &size);
        }
    }
    if (message) _lastTouchMessage = [NSData dataWithBytes:message length:size];
    return [self sendMessage:message error:error];
}

#pragma mark Keyboard

- (unsigned int)macKeyboardType {
    return gKeyboardTypeFn ? gKeyboardTypeFn() : 0;
}

- (BOOL)setHardwareKeyboardConnected:(BOOL)connected error:(NSError **)error {
    SEL sel = NSSelectorFromString(@"setHardwareKeyboardEnabled:keyboardType:error:");
    if (![_device respondsToSelector:sel]) {
        if (error) *error = GHError(40, @"CoreSimulator of this Xcode does not support the hardware keyboard setting");
        return NO;
    }
    NSError *inner = nil;
    BOOL ok = ((BOOL (*)(id, SEL, BOOL, unsigned char, NSError **))objc_msgSend)(_device, sel, connected, (unsigned char)[self macKeyboardType], &inner);
    if (!ok && error) *error = inner ?: GHError(41, @"Could not change the hardware keyboard setting");
    return ok;
}

- (BOOL)postDarwinNotification:(NSString *)name error:(NSError **)error {
    SEL sel = NSSelectorFromString(@"postDarwinNotification:error:");
    if (![_device respondsToSelector:sel]) {
        if (error) *error = GHError(44, @"CoreSimulator of this Xcode does not support Darwin notifications");
        return NO;
    }
    NSError *inner = nil;
    BOOL ok = ((BOOL (*)(id, SEL, id, NSError **))objc_msgSend)(_device, sel, name, &inner);
    if (!ok && error) *error = inner ?: GHError(45, @"Could not send the Darwin notification");
    return ok;
}

- (BOOL)setKeyboardLanguage:(NSString *)language error:(NSError **)error {
    SEL sel = NSSelectorFromString(@"setKeyboardLanguage:error:");
    if (![_device respondsToSelector:sel]) {
        if (error) *error = GHError(42, @"CoreSimulator of this Xcode does not support the keyboard language setting");
        return NO;
    }
    NSError *inner = nil;
    BOOL ok = ((BOOL (*)(id, SEL, id, NSError **))objc_msgSend)(_device, sel, language, &inner);
    if (!ok && error) *error = inner ?: GHError(43, @"Could not change the keyboard language");
    return ok;
}

- (uint32_t)hardwareTarget {
    return [_productFamily rangeOfString:@"TV" options:NSCaseInsensitiveSearch].location != NSNotFound ? kIndigoTargetTVButtons : kIndigoTargetHardware;
}

- (BOOL)sendDigitalCrownDelta:(double)delta error:(NSError **)error {
    if (!gCrownFn) {
        if (error) *error = GHError(35, @"IndigoHIDMessageForDigitalCrownEvent was not found");
        return NO;
    }
    return [self sendMessage:gCrownFn(delta) error:error];
}

- (BOOL)sendDigitalDialDelta:(double)delta error:(NSError **)error {
    if (!gDialFn) {
        if (error) *error = GHError(36, @"IndigoHIDMessageForDigitalDialEvent was not found");
        return NO;
    }
    return [self sendMessage:gDialFn(delta) error:error];
}

- (BOOL)sendDialPressDown:(BOOL)down error:(NSError **)error {
    if (!gButtonFn) {
        if (error) *error = GHError(30, @"IndigoHIDMessageForButton was not found");
        return NO;
    }
    return [self sendMessage:gButtonFn(0, down ? 1 : 2, kIndigoTargetDial) error:error];
}

static uint32_t GHButtonKeyCode(GHHardwareButton button) {
    switch (button) {
        case GHHardwareButtonHome: return 0x0;
        case GHHardwareButtonLock: return 0x1;
        case GHHardwareButtonSide: return 0xBB8;
        case GHHardwareButtonSiri: return 0x400002;
        case GHHardwareButtonApplePay: return 0x1F4;
    }
    return 0;
}

- (BOOL)sendButton:(GHHardwareButton)button down:(BOOL)down error:(NSError **)error {
    if (!gButtonFn) {
        if (error) *error = GHError(30, @"IndigoHIDMessageForButton was not found");
        return NO;
    }
    return [self sendMessage:gButtonFn(GHButtonKeyCode(button), down ? 1 : 2, [self hardwareTarget]) error:error];
}

- (BOOL)sendHIDUsagePage:(uint32_t)page usage:(uint32_t)usage down:(BOOL)down error:(NSError **)error {
    if (!gArbitraryFn) {
        if (error) *error = GHError(31, @"IndigoHIDMessageForHIDArbitrary was not found");
        return NO;
    }
    return [self sendMessage:gArbitraryFn([self hardwareTarget], page, usage, down ? 1 : 2) error:error];
}

- (BOOL)sendKeyUsage:(uint32_t)usage down:(BOOL)down error:(NSError **)error {
    if (!gKeyboardFn) {
        if (error) *error = GHError(32, @"IndigoHIDMessageForKeyboardArbitrary was not found");
        return NO;
    }
    return [self sendMessage:gKeyboardFn(usage, down ? 1 : 2) error:error];
}

- (BOOL)sendKeyboardEvent:(id)nsEvent error:(NSError **)error {
    if (![nsEvent isKindOfClass:NSEvent.class]) {
        if (error) *error = GHError(34, @"Cannot send keyboard events");
        return NO;
    }
    NSEvent *event = (NSEvent *)nsEvent;
    if (event.type == NSEventTypeFlagsChanged) {
        // SimulatorKit의 IndigoHIDMessageForKeyboardNSEvent는 NSEventTypeKeyDown(10)만 누름(1)으로 보내고
        // NSEventTypeFlagsChanged(12)는 항상 뗌(2)으로 보내 Shift·Option·Control 누름이 유실되므로 직접 변환한다.
        uint32_t usage = 0;
        BOOL down = NO;
        NSEventModifierFlags flags = event.modifierFlags;
        NSUInteger raw = (NSUInteger)flags;
        switch (event.keyCode) {
            case 0x38: usage = 0xE1; down = (raw & 0x00000002) ? YES : ((raw & 0x00000006) == 0 && (flags & NSEventModifierFlagShift) != 0); break;
            case 0x3C: usage = 0xE5; down = (raw & 0x00000004) ? YES : ((raw & 0x00000006) == 0 && (flags & NSEventModifierFlagShift) != 0); break;
            case 0x3B: usage = 0xE0; down = (raw & 0x00000001) ? YES : ((raw & 0x00200001) == 0 && (flags & NSEventModifierFlagControl) != 0); break;
            case 0x3E: usage = 0xE4; down = (raw & 0x00200000) ? YES : ((raw & 0x00200001) == 0 && (flags & NSEventModifierFlagControl) != 0); break;
            case 0x3A: usage = 0xE2; down = (raw & 0x00000020) ? YES : ((raw & 0x00000060) == 0 && (flags & NSEventModifierFlagOption) != 0); break;
            case 0x3D: usage = 0xE6; down = (raw & 0x00000040) ? YES : ((raw & 0x00000060) == 0 && (flags & NSEventModifierFlagOption) != 0); break;
            case 0x37: usage = 0xE3; down = (raw & 0x00000008) ? YES : ((raw & 0x00000018) == 0 && (flags & NSEventModifierFlagCommand) != 0); break;
            case 0x36: usage = 0xE7; down = (raw & 0x00000010) ? YES : ((raw & 0x00000018) == 0 && (flags & NSEventModifierFlagCommand) != 0); break;
            case 0x39:
                return [self sendKeyUsage:0x39 down:YES error:error] && [self sendKeyUsage:0x39 down:NO error:error];
            default:
                return NO;
        }
        return [self sendKeyUsage:usage down:down error:error];
    }
    if (!gKeyEventFn) {
        if (error) *error = GHError(34, @"Cannot send keyboard events");
        return NO;
    }
    void *message = gKeyEventFn(event);
    if (!message) return NO;
    return [self sendMessage:message error:error];
}


@end

NSData *GHDebugAppleTouchMessage(CGPoint p0, BOOL hasSecond, CGPoint p1, NSInteger eventType, NSInteger edge) {
    if (!gMouseFn) return nil;
    void *m = gMouseFn(&p0, hasSecond ? &p1 : NULL, kIndigoTargetTouch, (NSEventType)eventType, NSMakeSize(1, 1), (uint32_t)edge);
    if (!m) return nil;
    size_t size = kIndigoHeaderSize + kIndigoPayloadSize * (hasSecond ? 3 : 2);
    NSData *data = [NSData dataWithBytes:m length:size];
    free(m);
    return data;
}
