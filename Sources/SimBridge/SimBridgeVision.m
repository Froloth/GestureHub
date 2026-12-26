#import "SimBridgeVision.h"
#import <objc/runtime.h>
#include <mach/mach_time.h>

#pragma mark - Paloma 메시지 배치
//
// Xcode DeviceKit 플러그인 VisionDeviceKitExtension의 내보낸 함수 두 개를 디스어셈블해 옮긴 배치다.
// 둘 다 calloc(1, 0xC0) 하나에 페이로드 1개를 채운다(헤더 0x20 + 페이로드 0xA0).
//
// 공통 헤더
//   +0x18 u32 0xA0(페이로드 크기)   +0x1C u8 1(페이로드 개수)
//   +0x20 u32 1(페이로드 종류)       +0x24 u64 mach_absolute_time()
//   +0x30 u32 대상(300 머리 자세, 302 시선·손)
//
// IndigoHIDMessageForPalomaPose(300, REPose)
//   +0x54 float3 위치  +0x64 float4 회전(x,y,z,w)
//
// IndigoHIDMessageForPalomaCollection(302, ray*, gazeOnly, pinchL, touchL, phaseL, pinchR, touchR, poseL, poseR, phaseR)
//   +0x34 u32 3
//   +0x38 u8 pinchL  +0x39 u8 2(왼손)  +0x3A u8 touchL   (받는 쪽: 크기 +0x34의 3바이트 vendor 데이터)
//   +0x3B u32 3
//   +0x3F u8 pinchR  +0x40 u8 1(오른손) +0x41 u8 touchR  (받는 쪽: 크기 +0x3B의 3바이트 vendor 데이터)
//   +0x42 u8 1이면 손을 빼고 시선만 보낸다(Xcode는 0)
//   +0x43 u16 왼손 phase  +0x45 u16 오른손 phase (Xcode는 둘 다 0)
//   +0x47 float3 시선 출발점  +0x57 float3 시선 방향(받는 쪽은 회전 이벤트 x,y,z로 읽는다)
//   +0x67 float3 왼손 위치    +0x77 float4 왼손 회전
//   +0x87 float3 오른손 위치  +0x97 float4 오른손 회전
//
// 받는 쪽(visionOS 런타임 SimulatorHID.framework __IOHIDEventFromIndigoHIDData)은 +0x30이 301·302면 손·시선,
// 300이면 머리 자세로 IOHIDEvent를 만든다. 그 밖의 대상 값은 보내지 않는다.

static const size_t kVisionMessageSize = 0xC0;
static const uint32_t kVisionTargetPose = 300;
static const uint32_t kVisionTargetCollection = 302;

static void GHVisionPut3(uint8_t *p, GHVisionVector v) {
    float f[3] = {v.x, v.y, v.z};
    memcpy(p, f, sizeof f);
}

static void GHVisionPut4(uint8_t *p, GHVisionQuaternion q) {
    float f[4] = {q.x, q.y, q.z, q.w};
    memcpy(p, f, sizeof f);
}

static uint8_t *GHVisionNewMessage(uint32_t target) {
    uint8_t *m = calloc(1, kVisionMessageSize);
    if (!m) return NULL;
    uint32_t payloadSize = 0xA0, kind = 1;
    memcpy(m + 0x18, &payloadSize, 4);
    m[0x1C] = 1;
    memcpy(m + 0x20, &kind, 4);
    uint64_t now = mach_absolute_time();
    memcpy(m + 0x24, &now, 8);
    memcpy(m + 0x30, &target, 4);
    return m;
}

static void *GHVisionPoseMessage(GHVisionVector position, GHVisionQuaternion orientation) {
    uint8_t *m = GHVisionNewMessage(kVisionTargetPose);
    if (!m) return NULL;
    GHVisionPut3(m + 0x54, position);
    GHVisionPut4(m + 0x64, orientation);
    return m;
}

static void *GHVisionCollectionMessage(GHVisionVector origin, GHVisionVector direction, GHVisionHand left, GHVisionHand right) {
    uint8_t *m = GHVisionNewMessage(kVisionTargetCollection);
    if (!m) return NULL;
    uint32_t three = 3;
    memcpy(m + 0x34, &three, 4);
    m[0x38] = left.pinching ? 1 : 0;
    m[0x39] = 2;
    m[0x3A] = left.touching ? 1 : 0;
    memcpy(m + 0x3B, &three, 4);
    m[0x3F] = right.pinching ? 1 : 0;
    m[0x40] = 1;
    m[0x41] = right.touching ? 1 : 0;
    m[0x42] = 0;
    // +0x43, +0x45 phase는 Xcode처럼 0으로 둔다.
    GHVisionPut3(m + 0x47, origin);
    GHVisionPut3(m + 0x57, direction);
    GHVisionPut3(m + 0x67, left.position);
    GHVisionPut4(m + 0x77, left.orientation);
    GHVisionPut3(m + 0x87, right.position);
    GHVisionPut4(m + 0x97, right.orientation);
    return m;
}

static BOOL GHVisionFinite(float v) { return isfinite(v); }

static BOOL GHVisionValidVector(GHVisionVector v) {
    return GHVisionFinite(v.x) && GHVisionFinite(v.y) && GHVisionFinite(v.z);
}

static BOOL GHVisionValidQuaternion(GHVisionQuaternion q) {
    return GHVisionFinite(q.x) && GHVisionFinite(q.y) && GHVisionFinite(q.z) && GHVisionFinite(q.w)
        && (q.x * q.x + q.y * q.y + q.z * q.z + q.w * q.w) > 0.5f;
}

#pragma mark - GHDeviceSession (Vision)

// SimBridge.m에 있는 전송 메서드(직렬 큐에서 완료를 기다린다).
@interface GHDeviceSession (GHVisionSending)
- (BOOL)sendMessage:(void *)message error:(NSError **)error;
@end

static const void *kLastVisionMessageKey = &kLastVisionMessageKey;

static NSError *GHVisionError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:GHSimBridgeErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: message}];
}

@implementation GHDeviceSession (Vision)

- (BOOL)isVisionDevice {
    NSString *family = self.productFamily ?: @"";
    NSString *model = self.modelIdentifier ?: @"";
    return [family rangeOfString:@"Vision" options:NSCaseInsensitiveSearch].location != NSNotFound
        || [model hasPrefix:@"RealityDevice"];
}

- (NSData *)lastVisionMessage {
    return objc_getAssociatedObject(self, kLastVisionMessageKey);
}

- (BOOL)ghSendVisionMessage:(void *)message error:(NSError **)error {
    if (!message) {
        if (error) *error = GHVisionError(60, @"Could not create the Vision message");
        return NO;
    }
    objc_setAssociatedObject(self, kLastVisionMessageKey, [NSData dataWithBytes:message length:kVisionMessageSize],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return [self sendMessage:message error:error];
}

- (BOOL)ghVisionGuard:(NSError **)error {
    if (self.isVisionDevice) return YES;
    if (error) *error = GHVisionError(61, @"Gaze and hand input needs an Apple Vision Pro simulator");
    return NO;
}

- (BOOL)sendVisionCameraPosition:(GHVisionVector)position orientation:(GHVisionQuaternion)orientation error:(NSError **)error {
    if (![self ghVisionGuard:error]) return NO;
    if (!GHVisionValidVector(position) || !GHVisionValidQuaternion(orientation)) {
        if (error) *error = GHVisionError(62, @"The head pose is not valid");
        return NO;
    }
    return [self ghSendVisionMessage:GHVisionPoseMessage(position, orientation) error:error];
}

- (BOOL)sendVisionGazeOrigin:(GHVisionVector)origin direction:(GHVisionVector)direction
                    leftHand:(GHVisionHand)left rightHand:(GHVisionHand)right error:(NSError **)error {
    if (![self ghVisionGuard:error]) return NO;
    if (!GHVisionValidVector(origin) || !GHVisionValidVector(direction)
        || !GHVisionValidVector(left.position) || !GHVisionValidVector(right.position)
        || !GHVisionValidQuaternion(left.orientation) || !GHVisionValidQuaternion(right.orientation)) {
        if (error) *error = GHVisionError(63, @"The gaze or hand value is not valid");
        return NO;
    }
    return [self ghSendVisionMessage:GHVisionCollectionMessage(origin, direction, left, right) error:error];
}

@end
