#import "SimBridgeLibrary.h"
#import <objc/runtime.h>
#import <objc/message.h>

// 런타임·기기 종류 목록과 기기 세트 변화 알림. SimBridge.m과 따로 둔다(다른 작업과 겹치지 않게).

@interface GHSimulatorService (GHLibraryPrivate)
- (id)serviceContext;
- (id)deviceSet;
@end

static id GHLibSend(id target, NSString *selector) {
    SEL sel = NSSelectorFromString(selector);
    if (!target || ![target respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(target, sel);
}

static NSString *GHLibString(id target, NSString *selector) {
    id value = GHLibSend(target, selector);
    return [value isKindOfClass:NSString.class] ? value : @"";
}

static BOOL GHLibBool(id target, NSString *selector) {
    SEL sel = NSSelectorFromString(selector);
    if (!target || ![target respondsToSelector:sel]) return NO;
    return ((BOOL (*)(id, SEL))objc_msgSend)(target, sel);
}

static long GHLibLong(id target, NSString *selector) {
    SEL sel = NSSelectorFromString(selector);
    if (!target || ![target respondsToSelector:sel]) return 0;
    return ((long (*)(id, SEL))objc_msgSend)(target, sel);
}

/// CoreSimulator의 묶음 버전(0xMMmmpp)을 "27.0" 꼴로.
static NSString *GHLibPackedVersion(unsigned int packed) {
    if (packed == 0) return @"";
    unsigned int major = packed >> 16, minor = (packed >> 8) & 0xFF, patch = packed & 0xFF;
    return patch ? [NSString stringWithFormat:@"%u.%u.%u", major, minor, patch] : [NSString stringWithFormat:@"%u.%u", major, minor];
}

static NSArray *GHLibArray(id value) {
    return [value isKindOfClass:NSArray.class] ? value : @[];
}

#pragma mark - GHSimRuntimeInfo

@interface GHSimRuntimeInfo ()
@property (nonatomic, readwrite) NSString *identifier;
@property (nonatomic, readwrite) NSString *name;
@property (nonatomic, readwrite) NSString *version;
@property (nonatomic, readwrite) NSString *buildVersion;
@property (nonatomic, readwrite) NSString *platformIdentifier;
@property (nonatomic, readwrite) BOOL isAvailable;
@property (nonatomic, readwrite) NSArray<NSString *> *supportedDeviceTypeIdentifiers;
@end

@implementation GHSimRuntimeInfo
- (NSString *)description {
    return [NSString stringWithFormat:@"%@ (%@) %@", self.name, self.buildVersion, self.identifier];
}
@end

#pragma mark - GHSimDeviceTypeInfo

@interface GHSimDeviceTypeInfo ()
@property (nonatomic, readwrite) NSString *identifier;
@property (nonatomic, readwrite) NSString *name;
@property (nonatomic, readwrite) NSString *productFamily;
@property (nonatomic, readwrite) NSInteger productFamilyID;
@property (nonatomic, readwrite) NSString *modelIdentifier;
@property (nonatomic, readwrite) BOOL hasActionButton;
@property (nonatomic, readwrite) NSString *chromeIdentifier;
@property (nonatomic, readwrite) NSString *minRuntimeVersion;
@end

@implementation GHSimDeviceTypeInfo
- (NSString *)description {
    return [NSString stringWithFormat:@"%@ (%@) %@", self.name, self.modelIdentifier, self.identifier];
}
@end

#pragma mark - GHSimulatorService (GHLibrary)

static const void *kGHLibRegistrationKey = &kGHLibRegistrationKey;

@implementation GHSimulatorService (GHLibrary)

- (NSArray *)ghRawRuntimes {
    return GHLibArray(GHLibSend(self.serviceContext, @"supportedRuntimes"));
}

- (NSArray *)ghRawDeviceTypes {
    return GHLibArray(GHLibSend(self.serviceContext, @"supportedDeviceTypes"));
}

- (NSArray<GHSimRuntimeInfo *> *)runtimes {
    NSArray *types = [self ghRawDeviceTypes];
    SEL supports = NSSelectorFromString(@"supportsDeviceType:");
    NSMutableArray *result = [NSMutableArray array];
    for (id runtime in [self ghRawRuntimes]) {
        GHSimRuntimeInfo *info = [GHSimRuntimeInfo new];
        info.identifier = GHLibString(runtime, @"identifier");
        info.name = GHLibString(runtime, @"name");
        info.version = GHLibString(runtime, @"versionString");
        info.buildVersion = GHLibString(runtime, @"buildVersionString");
        info.platformIdentifier = GHLibString(runtime, @"platformIdentifier");
        info.isAvailable = [runtime respondsToSelector:NSSelectorFromString(@"available")] ? GHLibBool(runtime, @"available") : YES;
        NSMutableArray *supported = [NSMutableArray array];
        if ([runtime respondsToSelector:supports]) {
            for (id type in types) {
                BOOL ok = NO;
                @try { ok = ((BOOL (*)(id, SEL, id))objc_msgSend)(runtime, supports, type); }
                @catch (__unused NSException *e) { ok = NO; }
                if (ok) [supported addObject:GHLibString(type, @"identifier")];
            }
        }
        info.supportedDeviceTypeIdentifiers = supported;
        [result addObject:info];
    }
    [result sortUsingComparator:^NSComparisonResult(GHSimRuntimeInfo *a, GHSimRuntimeInfo *b) {
        NSComparisonResult r = [a.platformIdentifier compare:b.platformIdentifier];
        return r != NSOrderedSame ? r : [b.version compare:a.version options:NSNumericSearch];
    }];
    return result;
}

- (NSArray<GHSimDeviceTypeInfo *> *)deviceTypes {
    NSMutableArray *result = [NSMutableArray array];
    for (id type in [self ghRawDeviceTypes]) {
        GHSimDeviceTypeInfo *info = [GHSimDeviceTypeInfo new];
        info.identifier = GHLibString(type, @"identifier");
        info.name = GHLibString(type, @"name");
        info.productFamily = GHLibString(type, @"productFamily");
        info.productFamilyID = [type respondsToSelector:NSSelectorFromString(@"productFamilyID")]
            ? ((int (*)(id, SEL))objc_msgSend)(type, NSSelectorFromString(@"productFamilyID")) : 0;
        info.modelIdentifier = GHLibString(type, @"modelIdentifier");
        info.hasActionButton = GHLibBool(type, @"hasActionButton");
        info.chromeIdentifier = GHLibString(type, @"chromeIdentifier");
        unsigned int minVersion = [type respondsToSelector:NSSelectorFromString(@"minRuntimeVersion")]
            ? ((unsigned int (*)(id, SEL))objc_msgSend)(type, NSSelectorFromString(@"minRuntimeVersion")) : 0;
        info.minRuntimeVersion = GHLibPackedVersion(minVersion);
        [result addObject:info];
    }
    return result;
}

- (NSString *)librarySignature {
    NSMutableArray *parts = [NSMutableArray array];
    for (id runtime in [self ghRawRuntimes]) {
        [parts addObject:[NSString stringWithFormat:@"r:%@:%@:%d", GHLibString(runtime, @"identifier"),
                          GHLibString(runtime, @"buildVersionString"), (int)GHLibBool(runtime, @"available")]];
    }
    for (id type in [self ghRawDeviceTypes]) {
        [parts addObject:[@"t:" stringByAppendingString:GHLibString(type, @"identifier")]];
    }
    [parts sortUsingSelector:@selector(compare:)];
    return [parts componentsJoinedByString:@"|"];
}

- (NSString *)deviceSetSignature {
    NSArray *devices = GHLibArray(GHLibSend(self.deviceSet, @"devices"));
    NSMutableArray *parts = [NSMutableArray arrayWithCapacity:devices.count];
    for (id device in devices) {
        NSString *udid = [GHLibSend(device, @"UDID") UUIDString] ?: @"";
        id runtime = GHLibSend(device, @"runtime");
        [parts addObject:[NSString stringWithFormat:@"%@:%@:%ld:%@", udid, GHLibString(device, @"name"),
                          GHLibLong(device, @"state"), GHLibString(runtime, @"identifier")]];
    }
    [parts sortUsingSelector:@selector(compare:)];
    return [parts componentsJoinedByString:@"|"];
}

- (BOOL)startObservingDeviceSetOnQueue:(dispatch_queue_t)queue
                               handler:(void (^)(NSString *kind, NSString *udid))handler {
    [self stopObservingDeviceSet];
    id set = self.deviceSet;
    SEL reg = NSSelectorFromString(@"registerNotificationHandlerOnQueue:handler:");
    if (!set || ![set respondsToSelector:reg]) return NO;
    void (^callback)(NSDictionary *) = ^(NSDictionary *info) {
        NSString *kind = @"unknown";
        NSString *udid = nil;
        if ([info isKindOfClass:NSDictionary.class]) {
            id name = info[@"notification"];
            if ([name isKindOfClass:NSString.class]) kind = name;
            id device = info[@"device"];
            id uuid = GHLibSend(device, @"UDID");
            if ([uuid isKindOfClass:NSUUID.class]) udid = [(NSUUID *)uuid UUIDString];
        }
        handler(kind, udid);
    };
    unsigned long long regID = 0;
    @try {
        regID = ((unsigned long long (*)(id, SEL, dispatch_queue_t, id))objc_msgSend)(set, reg, queue, callback);
    } @catch (__unused NSException *e) {
        return NO;
    }
    if (regID == 0) return NO;
    objc_setAssociatedObject(self, kGHLibRegistrationKey, @(regID), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return YES;
}

- (void)stopObservingDeviceSet {
    NSNumber *regID = objc_getAssociatedObject(self, kGHLibRegistrationKey);
    if (!regID) return;
    objc_setAssociatedObject(self, kGHLibRegistrationKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    id set = self.deviceSet;
    SEL unreg = NSSelectorFromString(@"unregisterNotificationHandler:error:");
    if (![set respondsToSelector:unreg]) return;
    NSError *error = nil;
    @try {
        ((BOOL (*)(id, SEL, unsigned long long, NSError **))objc_msgSend)(set, unreg, regID.unsignedLongLongValue, &error);
    } @catch (__unused NSException *e) {}
}

@end

#pragma mark - GHDeviceSession (GHIdentity)

@implementation GHDeviceSession (GHIdentity)

- (id)ghUnderlyingDevice {
    Ivar ivar = class_getInstanceVariable(GHDeviceSession.class, "_device");
    return ivar ? object_getIvar(self, ivar) : nil;
}

- (NSString *)deviceTypeIdentifier {
    return GHLibString(GHLibSend([self ghUnderlyingDevice], @"deviceType"), @"identifier");
}

- (NSString *)deviceTypeName {
    return GHLibString(GHLibSend([self ghUnderlyingDevice], @"deviceType"), @"name");
}

- (NSString *)runtimeIdentifier {
    return GHLibString(GHLibSend([self ghUnderlyingDevice], @"runtime"), @"identifier");
}

@end
