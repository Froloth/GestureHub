// SimBridgeVision - Apple Vision Pro 시뮬레이터의 시선·손(핀치)·머리(카메라) 입력.
//
// Xcode의 Simulator(DeviceKit VisionDeviceKitExtension 플러그인)가 보내는 Indigo HID 메시지와 같은 배치로 만든다.
//   IndigoHIDMessageForPalomaPose(300, pose)        머리(카메라) 자세
//   IndigoHIDMessageForPalomaCollection(302, ...)   시선 광선 + 왼손·오른손(핀치·닿음·자세)
// 두 함수는 플러그인 번들에만 들어 있어(SimulatorKit에는 없다) 번들을 통째로 불러오지 않고 같은 배치를 직접 쓴다.
// 받는 쪽(visionOS 런타임 SimulatorHID __IOHIDEventFromIndigoHIDData)의 해석과 맞춰 확인했다.
//
// 좌표계(visionOS 월드): x 오른쪽, y 위, -z 앞(미터). 기본 머리 자세는 원점·회전 없음.

#import <Foundation/Foundation.h>
#import "SimBridge.h"

NS_ASSUME_NONNULL_BEGIN

/// 3차원 벡터(미터).
typedef struct {
    float x, y, z;
} GHVisionVector;

/// 회전 쿼터니언(x, y, z, w). 회전 없음은 (0, 0, 0, 1).
typedef struct {
    float x, y, z, w;
} GHVisionQuaternion;

/// 손 하나의 상태. 위치·회전은 월드 좌표.
typedef struct {
    /// 엄지와 검지를 붙였는지(핀치). 시선이 머무는 곳을 누르는 것과 같다.
    BOOL pinching;
    /// 손가락이 화면 요소에 직접 닿았는지(직접 터치). 보통 NO.
    BOOL touching;
    GHVisionVector position;
    GHVisionQuaternion orientation;
} GHVisionHand;

@interface GHDeviceSession (Vision)

/// 이 기기가 Apple Vision Pro 시뮬레이터인지. 아니면 아래 메시지를 보내지 않는다(다른 기기의 backboardd를 죽일 수 있다).
@property (nonatomic, readonly) BOOL isVisionDevice;

/// 머리(카메라) 자세를 보낸다. Indigo 대상 300(PalomaPose).
- (BOOL)sendVisionCameraPosition:(GHVisionVector)position
                     orientation:(GHVisionQuaternion)orientation
                           error:(NSError **)error;

/// 시선 광선과 양손 상태를 한 번에 보낸다. Indigo 대상 302(PalomaCollection, 이른바 manipulator).
/// origin: 시선 출발점(머리 위치), direction: 단위 방향 벡터(월드).
- (BOOL)sendVisionGazeOrigin:(GHVisionVector)origin
                   direction:(GHVisionVector)direction
                    leftHand:(GHVisionHand)left
                   rightHand:(GHVisionHand)right
                       error:(NSError **)error;

/// 디버깅용: 마지막으로 보낸 Vision 메시지 원본 바이트(0xC0).
@property (nonatomic, readonly, nullable) NSData *lastVisionMessage;

@end

NS_ASSUME_NONNULL_END
