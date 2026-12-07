// SimBridgeAX.m - SimBridgeAX.h 참고. ARC로 빌드한다.
//
// 흐름: AXPTranslator(공유 인스턴스)에 다리 대리자(GHSimAXBridge)를 한 번 건다. 번역기가 기기 안 정보가 필요하면
// 대리자에게 토큰으로 요청 블록을 받아 부르고, 블록은 토큰에 등록된 SimDevice로 요청을 보낸 뒤 답을 기다려 돌려준다.
// 어댑터마다 토큰이 하나씩 있어 여러 시뮬레이터를 함께 다룰 수 있다.
//
// 비공개 메서드는 부르기 전에 (1) 받는 객체가 기대한 클래스 계통인지 (2) 메서드를 정의한 클래스가 기대와 같은지
// (3) ObjC 타입 인코딩이 같은지 확인한다. 상위 클래스를 따라 실제로 정의된 Method만 찾으므로 포워딩 IMP는 부르지 않는다.

#import "SimBridgeAX.h"
#import "SimBridge.h"
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <math.h>

static NSString *const GHAXPImagePath =
    @"/System/Library/PrivateFrameworks/AccessibilityPlatformTranslation.framework/AccessibilityPlatformTranslation";

#define GHAX_T "AXPTranslator"
#define GHAX_O "AXPTranslationObject"
#define GHAX_E "AXPMacPlatformElement"
#define GHAX_BASE "NSAccessibilityElement"
#define GHAX_DEVICE "SimDevice"

static const NSUInteger GHAXMaxString = 65536;
static const NSUInteger GHAXMaxCollection = 1024;

typedef struct {
    const char *root;   // 받는 객체가 이어받아야 하는 클래스
    const char *sel;
    const char *owner;  // 메서드를 실제로 정의해야 하는 클래스
    const char *enc;    // 기대하는 ObjC 타입 인코딩
} GHAXSpec;

static const GHAXSpec GHAXSpecs[] = {
    {GHAX_E, "accessibilityChildren", GHAX_BASE, "@16@0:8"},
    {GHAX_E, "accessibilityRole", GHAX_E, "@16@0:8"},
    {GHAX_E, "accessibilitySubrole", GHAX_BASE, "@16@0:8"},
    {GHAX_E, "accessibilityLabel", GHAX_E, "@16@0:8"},
    {GHAX_E, "accessibilityIdentifier", GHAX_BASE, "@16@0:8"},
    {GHAX_E, "accessibilityValue", GHAX_BASE, "@16@0:8"},
    {GHAX_E, "isAccessibilityEnabled", GHAX_E, "B16@0:8"},
    {GHAX_E, "accessibilityFrame", GHAX_E, "{CGRect={CGPoint=dd}{CGSize=dd}}16@0:8"},
    {GHAX_E, "accessibilityActionNames", GHAX_E, "@16@0:8"},
    {GHAX_E, "isAccessibilityProtectedContent", GHAX_BASE, "B16@0:8"},
    {GHAX_E, "translation", GHAX_E, "@16@0:8"},
    {GHAX_E, "accessibilityPerformPress", GHAX_E, "B16@0:8"},
    {GHAX_E, "performIncrementAction", GHAX_E, "v16@0:8"},
    {GHAX_E, "performDecrementAction", GHAX_E, "v16@0:8"},
    {GHAX_E, "performEscapeAction", GHAX_E, "v16@0:8"},
    {GHAX_T, "frontmostApplicationWithDisplayId:bridgeDelegateToken:", GHAX_T, "@28@0:8I16@20"},
    {GHAX_T, "macPlatformElementFromTranslation:", GHAX_T, "@24@0:8@16"},
    {GHAX_T, "setBridgeTokenDelegate:", GHAX_T, "v24@0:8@16"},
    {GHAX_O, "setBridgeDelegateToken:", GHAX_O, "v24@0:8@16"},
    {GHAX_O, "pid", GHAX_O, "i16@0:8"},
};

/// GHSimAXField 순서와 같다. kind: 돌려받은 값을 검사하는 방식.
typedef struct { const char *sel; const char *kind; } GHAXFieldSpec;
static const GHAXFieldSpec GHAXFields[] = {
    {"accessibilityChildren", "elements"},
    {"accessibilityRole", "string"},
    {"accessibilitySubrole", "string"},
    {"accessibilityLabel", "string"},
    {"accessibilityIdentifier", "string"},
    {"accessibilityValue", "value"},
    {"isAccessibilityEnabled", "bool"},
    {"accessibilityFrame", "rect"},
    {"accessibilityActionNames", "strings"},
    {"isAccessibilityProtectedContent", "bool"},
    {"translation", GHAX_O},
};
_Static_assert(sizeof(GHAXFields) / sizeof(GHAXFields[0]) == GHSimAXFieldTranslation + 1, "GHAXFields must mirror GHSimAXField");

static const char *const GHAXActionSelectors[] = {
    "accessibilityPerformPress", "performIncrementAction", "performDecrementAction", "performEscapeAction",
};
static NSString *const GHAXActionNames[] = {@"AXPress", @"AXIncrement", @"AXDecrement", @"AXCancel"};

#pragma mark - Result

@interface GHSimAXResult ()
@property (nonatomic, readwrite) GHSimAXStatus status;
@property (nonatomic, readwrite, nullable, strong) id objectValue;
@property (nonatomic, readwrite) BOOL dispatched;
@property (nonatomic, readwrite, copy) NSString *diagnostic;
@end

@implementation GHSimAXResult
+ (instancetype)resultWithStatus:(GHSimAXStatus)status value:(id)value diagnostic:(NSString *)diagnostic {
    GHSimAXResult *r = [self new];
    r.status = status;
    r.objectValue = value;
    r.diagnostic = diagnostic ?: @"";
    return r;
}
- (BOOL)isOK { return _status == GHSimAXStatusOK; }
- (NSString *)description {
    return [NSString stringWithFormat:@"<GHSimAXResult status=%ld dispatched=%d %@>", (long)_status, _dispatched, _diagnostic];
}
@end

static GHSimAXResult *GHAXR(GHSimAXStatus st, id _Nullable val, NSString *_Nullable diag) {
    return [GHSimAXResult resultWithStatus:st value:val diagnostic:diag];
}

#pragma mark - Runtime validation

static BOOL GHAXLineage(id _Nullable obj, const char *name) {
    if (!obj) return NO;
    for (Class c = object_getClass(obj); c; c = class_getSuperclass(c)) {
        if (!strcmp(class_getName(c), name)) return YES;
    }
    return NO;
}

/// 상위 클래스를 따라 sel을 실제로 정의한 Method를 찾는다. 없으면 NULL(포워딩 IMP로 넘어가지 않는다).
static Method GHAXDefining(Class cls, SEL sel, Class *owner) {
    for (Class c = cls; c; c = class_getSuperclass(c)) {
        unsigned n = 0;
        Method *ms = class_copyMethodList(c, &n);
        Method found = NULL;
        for (unsigned i = 0; i < n && !found; ++i) {
            if (method_getName(ms[i]) == sel) found = ms[i];
        }
        free(ms);
        if (found) { *owner = c; return found; }
    }
    return NULL;
}

static BOOL GHAXCompatible(Method m, const char *enc) {
    NSMethodSignature *exp = [NSMethodSignature signatureWithObjCTypes:enc];
    if (!exp || method_getNumberOfArguments(m) != exp.numberOfArguments) return NO;
    char *ret = method_copyReturnType(m);
    BOOL ok = ret && !strcmp(ret, exp.methodReturnType);
    free(ret);
    for (unsigned i = 0; ok && i < exp.numberOfArguments; ++i) {
        char *arg = method_copyArgumentType(m, i);
        ok = arg && !strcmp(arg, [exp getArgumentTypeAtIndex:i]);
        free(arg);
    }
    return ok;
}

/// 표에 있는 메서드만, 계통·정의 클래스·인코딩이 모두 맞을 때 IMP를 돌려준다.
static IMP GHAXChecked(id _Nullable obj, const char *root, const char *name, GHSimAXResult *_Nullable *_Nonnull err) {
#if !defined(__arm64__)
    *err = GHAXR(GHSimAXStatusUnsupportedABI, nil, @"Simulator AX is qualified only for arm64");
    return NULL;
#endif
    const GHAXSpec *s = NULL;
    for (size_t i = 0; i < sizeof(GHAXSpecs) / sizeof(GHAXSpecs[0]) && !s; ++i) {
        if (!strcmp(GHAXSpecs[i].root, root) && !strcmp(GHAXSpecs[i].sel, name)) s = &GHAXSpecs[i];
    }
    if (!s || !GHAXLineage(obj, root)) {
        *err = GHAXR(GHSimAXStatusUnsupportedABI, nil, [NSString stringWithFormat:@"Unqualified receiver lineage for %s", name]);
        return NULL;
    }
    Class owner = Nil;
    Method m = GHAXDefining(object_getClass(obj), sel_registerName(name), &owner);
    if (!m) {
        *err = GHAXR(GHSimAXStatusUnsupportedSelector, nil, @(name));
        return NULL;
    }
    if (strcmp(class_getName(owner), s->owner) || !GHAXCompatible(m, s->enc)) {
        *err = GHAXR(GHSimAXStatusUnsupportedABI, nil,
                     [NSString stringWithFormat:@"%s owner=%s encoding=%s expected=%s/%s",
                      name, class_getName(owner), method_getTypeEncoding(m), s->owner, s->enc]);
        return NULL;
    }
    return method_getImplementation(m);
}

static GHSimAXResult *GHAXValidated(id _Nullable val, const char *kind) {
    if (!val) return GHAXR(GHSimAXStatusNil, nil, nil);
    BOOL isString = !strcmp(kind, "string"), isValue = !strcmp(kind, "value");
    if (isString || isValue) {
        if ([val isKindOfClass:NSString.class]) {
            return [(NSString *)val length] > GHAXMaxString ? GHAXR(GHSimAXStatusLimitExceeded, nil, @"String exceeds bound")
                                                            : GHAXR(GHSimAXStatusOK, [val copy], nil);
        }
        if (isValue && [val isKindOfClass:NSNumber.class] && isfinite([(NSNumber *)val doubleValue])) {
            return GHAXR(GHSimAXStatusOK, [val copy], nil);
        }
        return GHAXR(GHSimAXStatusInvalidResult, nil, isString ? @"Expected string" : @"Expected string or finite number");
    }
    if (!strcmp(kind, "strings") || !strcmp(kind, "elements")) {
        if (![val isKindOfClass:NSArray.class]) return GHAXR(GHSimAXStatusInvalidResult, nil, @"Expected array");
        NSArray *array = val;
        if (array.count > GHAXMaxCollection) return GHAXR(GHSimAXStatusLimitExceeded, nil, @"Collection exceeds bound");
        const char *el = !strcmp(kind, "strings") ? "string" : GHAX_E;
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:array.count];
        for (id x in array) {
            GHSimAXResult *r = GHAXValidated(x, el);
            if (!r.isOK) return r;
            [out addObject:r.objectValue];
        }
        return GHAXR(GHSimAXStatusOK, [out copy], nil);
    }
    return GHAXLineage(val, kind) ? GHAXR(GHSimAXStatusOK, val, nil)
                                  : GHAXR(GHSimAXStatusInvalidResult, nil, @"Invalid returned class lineage");
}

GHSimAXStatus GHSimAXValueGate(GHSimAXProtection protection, GHSimAXResult *protectedContent, GHSimAXResult *subrole) {
    if (protection != GHSimAXProtectionClear) return GHSimAXStatusRedacted;
    if (!protectedContent.isOK || ![protectedContent.objectValue isKindOfClass:NSNumber.class]) return GHSimAXStatusRedacted;
    if ([(NSNumber *)protectedContent.objectValue boolValue]) return GHSimAXStatusRedacted;
    if (subrole.status == GHSimAXStatusNil) return GHSimAXStatusOK;
    if (!subrole.isOK || ![subrole.objectValue isKindOfClass:NSString.class]) return GHSimAXStatusRedacted;
    return [(NSString *)subrole.objectValue isEqualToString:@"AXSecureTextField"] ? GHSimAXStatusRedacted : GHSimAXStatusOK;
}

#pragma mark - Device bridge

/// 기기 하나의 등록 정보. 요청 응답을 기다리다 시간이 지나면 timedOut을 세운다.
@interface GHSimAXRegistration : NSObject
@property (nonatomic, strong) id device;
@property (atomic) NSTimeInterval timeout;
@property (atomic) BOOL timedOut;
@end
@implementation GHSimAXRegistration
@end

/// 기기 응답 한 번을 받는 칸. 시간이 지난 뒤 도착한 응답은 버린다.
@interface GHSimAXReply : NSObject
- (void)finish:(id _Nullable)response;
- (id _Nullable)waitFor:(NSTimeInterval)seconds timedOut:(BOOL *)timedOut;
@end
@implementation GHSimAXReply {
    NSLock *_lock;
    dispatch_semaphore_t _done;
    BOOL _terminal;
    id _response;
}
- (instancetype)init {
    if ((self = [super init])) { _lock = [NSLock new]; _done = dispatch_semaphore_create(0); }
    return self;
}
- (void)finish:(id)response {
    [_lock lock];
    if (!_terminal) { _terminal = YES; _response = response; dispatch_semaphore_signal(_done); }
    [_lock unlock];
}
- (id)waitFor:(NSTimeInterval)seconds timedOut:(BOOL *)timedOut {
    long r = dispatch_semaphore_wait(_done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(seconds * NSEC_PER_SEC)));
    [_lock lock];
    BOOL late = r != 0 && !_terminal;
    _terminal = YES;
    id out = late ? nil : _response;
    _response = nil;
    [_lock unlock];
    *timedOut = late;
    return out;
}
@end

static GHSimAXResult *GHAXSendRequest(id device, id request, dispatch_queue_t queue, void (^completion)(id _Nullable)) {
    SEL sel = sel_registerName("sendAccessibilityRequestAsync:completionQueue:completionHandler:");
    Class owner = Nil;
    Method m = GHAXLineage(device, GHAX_DEVICE) ? GHAXDefining(object_getClass(device), sel, &owner) : NULL;
    if (!m || strcmp(class_getName(owner), GHAX_DEVICE) || !GHAXCompatible(m, "v40@0:8@16@24@?32")) {
        return GHAXR(GHSimAXStatusUnsupportedABI, nil, @"Unqualified SimDevice accessibility bridge ABI");
    }
    @try {
        ((void (*)(id, SEL, id, dispatch_queue_t, void (^)(id)))method_getImplementation(m))(device, sel, request, queue, completion);
    } @catch (NSException *ex) {
        return GHAXR(GHSimAXStatusException, nil, [NSString stringWithFormat:@"NSException %@", ex.name]);
    }
    return GHAXR(GHSimAXStatusOK, nil, nil);
}

/// AXPTranslator의 토큰 대리자(AXPTranslationTokenDelegateHelper). 토큰마다 기기를 하나 기억한다.
@interface GHSimAXBridge : NSObject
- (void)registerDevice:(GHSimAXRegistration *)registration token:(NSString *)token;
- (void)unregisterToken:(NSString *)token;
@end

@implementation GHSimAXBridge {
    NSLock *_lock;
    NSMutableDictionary<NSString *, GHSimAXRegistration *> *_devices;
    dispatch_queue_t _completionQueue;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = [NSLock new];
        _devices = [NSMutableDictionary dictionary];
        _completionQueue = dispatch_queue_create("gesturehub.simax.completion", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)registerDevice:(GHSimAXRegistration *)registration token:(NSString *)token {
    [_lock lock]; _devices[token] = registration; [_lock unlock];
}

- (void)unregisterToken:(NSString *)token {
    [_lock lock]; [_devices removeObjectForKey:token]; [_lock unlock];
}

- (GHSimAXRegistration *)registrationForToken:(NSString *)token {
    if (![token isKindOfClass:NSString.class]) return nil;
    [_lock lock];
    GHSimAXRegistration *r = _devices[token];
    [_lock unlock];
    return r;
}

- (id (^)(id))accessibilityTranslationDelegateBridgeCallbackWithToken:(NSString *)token {
    __weak GHSimAXBridge *weakSelf = self;
    NSString *key = [token isKindOfClass:NSString.class] ? [token copy] : nil;
    return ^id(id request) {
        GHSimAXBridge *strongSelf = weakSelf;
        GHSimAXRegistration *reg = key ? [strongSelf registrationForToken:key] : nil;
        // 한 번 시간이 지나면 같은 호출 안의 나머지 요청은 바로 실패시켜 전체 대기 시간을 묶는다.
        if (!reg || reg.timedOut || !request) return nil;
        GHSimAXReply *reply = [GHSimAXReply new];
        GHSimAXResult *sent = GHAXSendRequest(reg.device, request, strongSelf->_completionQueue, ^(id response) { [reply finish:response]; });
        if (!sent.isOK) { [reply finish:nil]; return nil; }
        BOOL late = NO;
        id response = [reply waitFor:MAX(0.05, reg.timeout) timedOut:&late];
        if (late) reg.timedOut = YES;
        return response;
    };
}

- (CGRect)accessibilityTranslationConvertPlatformFrameToSystem:(CGRect)rect withToken:(NSString *)token {
    return rect;
}

- (id)accessibilityTranslationRootParentWithToken:(NSString *)token {
    return nil;
}

@end

#pragma mark - Shared translator

/// AXPTranslator와 대리자는 프로세스에 하나. 모든 어댑터 호출은 이 잠금 안에서 하나씩 처리한다.
static NSRecursiveLock *GHAXLock(void) {
    static NSRecursiveLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSRecursiveLock new]; });
    return lock;
}
static id GHAXTranslator;
static GHSimAXBridge *GHAXSharedBridge;

/// GHAXLock 안에서 부른다.
static GHSimAXResult *GHAXSetUpTranslator(void) {
    if (GHAXTranslator && GHAXSharedBridge) return GHAXR(GHSimAXStatusOK, nil, nil);
    @try {
        if (!dlopen(GHAXPImagePath.fileSystemRepresentation, RTLD_NOW)) {
            const char *e = dlerror();
            return GHAXR(GHSimAXStatusUnavailable, nil, [NSString stringWithFormat:@"AccessibilityPlatformTranslation unavailable: %s", e ?: "?"]);
        }
        Class cls = NSClassFromString(@GHAX_T);
        if (!cls) return GHAXR(GHSimAXStatusUnavailable, nil, @"AXPTranslator class missing");
        Class owner = Nil;
        Method m = GHAXDefining(object_getClass(cls), sel_registerName("sharedInstance"), &owner);
        if (!m || owner != object_getClass(cls) || !GHAXCompatible(m, "@16@0:8")) {
            return GHAXR(GHSimAXStatusUnsupportedABI, nil, @"Unqualified AXPTranslator singleton ABI");
        }
        GHSimAXResult *shared = GHAXValidated(((id (*)(id, SEL))method_getImplementation(m))(cls, sel_registerName("sharedInstance")), GHAX_T);
        if (!shared.isOK) return shared;
        GHSimAXBridge *bridge = [GHSimAXBridge new];
        Protocol *proto = objc_getProtocol("AXPTranslationTokenDelegateHelper");
        if (proto) class_addProtocol(GHSimAXBridge.class, proto);
        GHSimAXResult *err = nil;
        IMP set = GHAXChecked(shared.objectValue, GHAX_T, "setBridgeTokenDelegate:", &err);
        if (!set) return err;
        ((void (*)(id, SEL, id))set)(shared.objectValue, sel_registerName("setBridgeTokenDelegate:"), bridge);
        GHAXTranslator = shared.objectValue;
        GHAXSharedBridge = bridge;
        return GHAXR(GHSimAXStatusOK, nil, nil);
    } @catch (NSException *ex) {
        return GHAXR(GHSimAXStatusException, nil, [NSString stringWithFormat:@"NSException %@", ex.name]);
    }
}

#pragma mark - Adapter

@implementation GHSimAXAdapter {
    NSString *_token;
    GHSimAXRegistration *_registration;
    BOOL _invalidated;
}

+ (instancetype)adapterForDevice:(id)device error:(NSError **)error {
    if (!GHAXLineage(device, GHAX_DEVICE)) {
        if (error) *error = [NSError errorWithDomain:GHSimBridgeErrorDomain code:100 + GHSimAXStatusInvalidInput
                                            userInfo:@{NSLocalizedDescriptionKey: @"Not a SimDevice"}];
        return nil;
    }
    NSRecursiveLock *lock = GHAXLock();
    [lock lock];
    GHSimAXResult *setup = GHAXSetUpTranslator();
    [lock unlock];
    if (!setup.isOK) {
        if (error) *error = [NSError errorWithDomain:GHSimBridgeErrorDomain code:100 + setup.status
                                            userInfo:@{NSLocalizedDescriptionKey: setup.diagnostic}];
        return nil;
    }
    GHSimAXAdapter *adapter = [[self alloc] initWithDevice:device];
    [GHAXSharedBridge registerDevice:adapter->_registration token:adapter->_token];
    return adapter;
}

- (instancetype)initWithDevice:(id)device {
    if ((self = [super init])) {
        _token = [NSUUID UUID].UUIDString;
        _registration = [GHSimAXRegistration new];
        _registration.device = device;
        _registration.timeout = 5;
    }
    return self;
}

- (void)dealloc {
    [GHAXSharedBridge unregisterToken:_token];
}

- (NSTimeInterval)requestTimeout { return _registration.timeout; }
- (void)setRequestTimeout:(NSTimeInterval)t { _registration.timeout = isfinite(t) ? MIN(60, MAX(0.05, t)) : 5; }

- (void)invalidate {
    NSRecursiveLock *lock = GHAXLock();
    [lock lock];
    _invalidated = YES;
    _registration.device = nil;
    [GHAXSharedBridge unregisterToken:_token];
    [lock unlock];
}

/// 전역 잠금, 예외 가드, 시간 초과 판정을 한 곳에서 처리한다.
- (GHSimAXResult *)guarded:(GHSimAXResult * (^)(void))body {
    NSRecursiveLock *lock = GHAXLock();
    [lock lock];
    GHSimAXResult *r = nil;
    @try {
        if (_invalidated || !GHAXTranslator) {
            r = GHAXR(GHSimAXStatusUnavailable, nil, @"Adapter invalidated");
        } else {
            _registration.timedOut = NO;
            r = body();
            if (_registration.timedOut) r = GHAXR(GHSimAXStatusTimeout, nil, @"Simulator did not answer the AX request in time");
        }
    } @catch (NSException *ex) {
        r = GHAXR(GHSimAXStatusException, nil, [NSString stringWithFormat:@"NSException %@; recreate the adapter", ex.name]);
    } @finally {
        [lock unlock];
    }
    return r;
}

static GHSimAXResult *GHAXObj0(id obj, const char *root, const char *sel, const char *kind) {
    GHSimAXResult *err = nil;
    IMP f = GHAXChecked(obj, root, sel, &err);
    if (!f) return err;
    return GHAXValidated(((id (*)(id, SEL))f)(obj, sel_registerName(sel)), kind);
}

static GHSimAXResult *GHAXBool0(id obj, const char *sel) {
    GHSimAXResult *err = nil;
    IMP f = GHAXChecked(obj, GHAX_E, sel, &err);
    if (!f) return err;
    return GHAXR(GHSimAXStatusOK, @(((BOOL (*)(id, SEL))f)(obj, sel_registerName(sel))), nil);
}

/// 번역 객체에 토큰을 단다. 번역기가 이 객체로 기기에 물을 때 어느 기기인지 알 수 있게 한다.
static GHSimAXResult *GHAXSetToken(id translation, NSString *token) {
    GHSimAXResult *err = nil;
    IMP f = GHAXChecked(translation, GHAX_O, "setBridgeDelegateToken:", &err);
    if (!f) return err;
    ((void (*)(id, SEL, id))f)(translation, sel_registerName("setBridgeDelegateToken:"), token);
    return GHAXR(GHSimAXStatusOK, nil, nil);
}

- (GHSimAXResult *)frontTranslationForDisplayID:(uint32_t)displayID {
    GHSimAXResult *err = nil;
    const char *name = "frontmostApplicationWithDisplayId:bridgeDelegateToken:";
    IMP f = GHAXChecked(GHAXTranslator, GHAX_T, name, &err);
    if (!f) return err;
    GHSimAXResult *t = GHAXValidated(((id (*)(id, SEL, uint32_t, id))f)(GHAXTranslator, sel_registerName(name), displayID, _token), GHAX_O);
    if (!t.isOK) return t;
    GHSimAXResult *set = GHAXSetToken(t.objectValue, _token);
    return set.isOK ? t : set;
}

- (GHSimAXResult *)frontmostApplicationElement {
    return [self frontmostApplicationElementForDisplayID:0];
}

- (GHSimAXResult *)frontmostApplicationElementForDisplayID:(uint32_t)displayID {
    return [self guarded:^GHSimAXResult * {
        GHSimAXResult *t = [self frontTranslationForDisplayID:displayID];
        if (!t.isOK) return t;
        GHSimAXResult *err = nil;
        const char *name = "macPlatformElementFromTranslation:";
        IMP f = GHAXChecked(GHAXTranslator, GHAX_T, name, &err);
        if (!f) return err;
        return GHAXValidated(((id (*)(id, SEL, id))f)(GHAXTranslator, sel_registerName(name), t.objectValue), GHAX_E);
    }];
}

- (GHSimAXResult *)frontmostProcessIdentifier {
    return [self frontmostProcessIdentifierForDisplayID:0];
}

- (GHSimAXResult *)frontmostProcessIdentifierForDisplayID:(uint32_t)displayID {
    return [self guarded:^GHSimAXResult * {
        GHSimAXResult *t = [self frontTranslationForDisplayID:displayID];
        if (!t.isOK) return t;
        GHSimAXResult *err = nil;
        IMP f = GHAXChecked(t.objectValue, GHAX_O, "pid", &err);
        if (!f) return err;
        int32_t pid = ((int32_t (*)(id, SEL))f)(t.objectValue, sel_registerName("pid"));
        return pid > 0 ? GHAXR(GHSimAXStatusOK, @(pid), nil) : GHAXR(GHSimAXStatusInvalidResult, nil, @"Invalid pid");
    }];
}

/// 요소를 읽기 전에 그 번역 객체에 이 어댑터의 토큰을 단다.
- (GHSimAXResult *)prepareElement:(id)element {
    if (!GHAXLineage(element, GHAX_E)) return GHAXR(GHSimAXStatusInvalidInput, nil, @"Not an AXPMacPlatformElement");
    GHSimAXResult *t = GHAXObj0(element, GHAX_E, "translation", GHAX_O);
    if (!t.isOK) return t;
    return GHAXSetToken(t.objectValue, _token);
}

- (GHSimAXResult *)protectionForElement:(id)element {
    return [self guarded:^GHSimAXResult * {
        GHSimAXResult *p = [self prepareElement:element];
        if (!p.isOK) return GHAXR(GHSimAXStatusOK, @(GHSimAXProtectionUnknown), p.diagnostic);
        GHSimAXResult *r = GHAXBool0(element, "isAccessibilityProtectedContent");
        if (!r.isOK) return GHAXR(GHSimAXStatusOK, @(GHSimAXProtectionUnknown), r.diagnostic);
        return GHAXR(GHSimAXStatusOK, @([r.objectValue boolValue] ? GHSimAXProtectionProtected : GHSimAXProtectionClear), nil);
    }];
}

- (GHSimAXResult *)read:(GHSimAXField)field element:(id)element protection:(GHSimAXProtection)protection {
    return [self guarded:^GHSimAXResult * {
        if (field < GHSimAXFieldChildren || field > GHSimAXFieldTranslation) return GHAXR(GHSimAXStatusInvalidInput, nil, @"Invalid field");
        GHSimAXResult *p = [self prepareElement:element];
        if (!p.isOK) return p;
        const GHAXFieldSpec *s = &GHAXFields[field];
        if (field == GHSimAXFieldValue) {
            if (protection != GHSimAXProtectionClear) {
                return GHAXR(GHSimAXStatusRedacted, nil, @"Protected, secure or unknown-protection content");
            }
            GHSimAXResult *prot = GHAXBool0(element, "isAccessibilityProtectedContent");
            GHSimAXResult *sub = GHAXObj0(element, GHAX_E, "accessibilitySubrole", "string");
            if (GHSimAXValueGate(protection, prot, sub) != GHSimAXStatusOK) {
                return GHAXR(GHSimAXStatusRedacted, nil, @"Protected, secure or unknown-protection content");
            }
        }
        if (!strcmp(s->kind, "bool")) return GHAXBool0(element, s->sel);
        if (!strcmp(s->kind, "rect")) {
            GHSimAXResult *err = nil;
            IMP f = GHAXChecked(element, GHAX_E, s->sel, &err);
            if (!f) return err;
            CGRect r = ((CGRect (*)(id, SEL))f)(element, sel_registerName(s->sel));
            BOOL finite = isfinite(r.origin.x) && isfinite(r.origin.y) && isfinite(r.size.width) && isfinite(r.size.height);
            return finite ? GHAXR(GHSimAXStatusOK, [NSValue valueWithRect:NSRectFromCGRect(r)], nil)
                          : GHAXR(GHSimAXStatusInvalidResult, nil, @"Nonfinite frame");
        }
        return GHAXObj0(element, GHAX_E, s->sel, s->kind);
    }];
}

- (GHSimAXResult *)perform:(GHSimAXAction)action element:(id)element {
    return [self guarded:^GHSimAXResult * {
        if (action < GHSimAXActionPress || action > GHSimAXActionEscape) return GHAXR(GHSimAXStatusInvalidInput, nil, @"Invalid action");
        GHSimAXResult *p = [self prepareElement:element];
        if (!p.isOK) return p;
        GHSimAXResult *enabled = GHAXBool0(element, "isAccessibilityEnabled");
        if (!enabled.isOK) return enabled;
        if (![enabled.objectValue boolValue]) return GHAXR(GHSimAXStatusUnsupportedCapability, nil, @"Disabled element");
        GHSimAXResult *names = GHAXObj0(element, GHAX_E, "accessibilityActionNames", "strings");
        if (!names.isOK) return names;
        if (![names.objectValue containsObject:GHAXActionNames[action]]) {
            return GHAXR(GHSimAXStatusUnsupportedCapability, nil, [NSString stringWithFormat:@"%@ not advertised", GHAXActionNames[action]]);
        }
        const char *sel = GHAXActionSelectors[action];
        GHSimAXResult *err = nil;
        IMP f = GHAXChecked(element, GHAX_E, sel, &err);
        if (!f) return err;
        GHSimAXResult *r;
        if (action == GHSimAXActionPress) {
            BOOL ok = ((BOOL (*)(id, SEL))f)(element, sel_registerName(sel));
            r = GHAXR(ok ? GHSimAXStatusOK : GHSimAXStatusUnsupportedCapability, @(ok), ok ? nil : @"AXPress rejected");
        } else {
            ((void (*)(id, SEL))f)(element, sel_registerName(sel));
            r = GHAXR(GHSimAXStatusOK, nil, nil);
        }
        r.dispatched = YES;
        return r;
    }];
}

@end
