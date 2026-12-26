// SimBridge - Xcode 비공개 프레임워크(CoreSimulator, SimulatorKit)를 실행 중에 불러와
// iOS 시뮬레이터 화면을 읽고 HID 입력(터치, 버튼, 키보드, 스크롤)을 보내는 얇은 ObjC 계층.
//
// DeviceHub(DeviceKit)가 쓰는 경로와 같은 SimulatorKit의 Indigo HID 메시지를 쓴다.
// 비공개 API라 Xcode 버전이 바뀌면 깨질 수 있으므로, 모든 심볼은 dlsym/NSClassFromString으로 찾고
// 없으면 NSError로 알린다.

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <IOSurface/IOSurface.h>

NS_ASSUME_NONNULL_BEGIN

extern NSErrorDomain const GHSimBridgeErrorDomain;

typedef NS_ENUM(NSInteger, GHTouchPhase) {
    GHTouchPhaseBegan = 0,
    GHTouchPhaseMoved = 1,
    GHTouchPhaseEnded = 2,
};

/// 터치가 화면 가장자리에서 시작됐음을 시스템에 알리는 값(세로 기준 물리 가장자리).
/// 홈 인디케이터 스와이프(아래), 알림 센터 끌어내리기(위) 같은 시스템 엣지 제스처는 이 값이 있어야 동작한다.
/// 아래쪽 값을 붙이면 터치 위치와 상관없이 홈 제스처로 처리되니 주의한다.
typedef NS_ENUM(NSInteger, GHTouchEdge) {
    GHTouchEdgeNone = 0,
    GHTouchEdgeTop = 1,
    GHTouchEdgeBottom = 2,
    GHTouchEdgeLeft = 3,
    GHTouchEdgeRight = 4,
};

typedef NS_ENUM(NSInteger, GHHardwareButton) {
    GHHardwareButtonHome = 0,
    GHHardwareButtonLock = 1,
    GHHardwareButtonSide = 2,
    GHHardwareButtonSiri = 3,
    GHHardwareButtonApplePay = 4,
};

@interface GHSimDeviceInfo : NSObject
@property (nonatomic, readonly) NSString *udid;
@property (nonatomic, readonly) NSString *name;
@property (nonatomic, readonly) NSString *runtimeName;
@property (nonatomic, readonly) NSString *deviceTypeName;
@property (nonatomic, readonly) NSString *stateName;
@property (nonatomic, readonly) BOOL isBooted;
/// 기기군(iPhone, iPad, Apple Watch, Apple TV, Apple Vision 등).
@property (nonatomic, readonly) NSString *productFamily;
/// 예: com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro
@property (nonatomic, readonly) NSString *deviceTypeIdentifier;
/// 예: com.apple.CoreSimulator.SimRuntime.iOS-27-0
@property (nonatomic, readonly) NSString *runtimeIdentifier;
/// 기기 모델 식별자(예: iPhone19,4). 모르면 빈 문자열.
@property (nonatomic, readonly) NSString *modelIdentifier;
@end

/// 기기에 붙은 화면 하나(접는 기기는 바깥·안쪽 두 개).
@interface GHDisplayInfo : NSObject
@property (nonatomic) unsigned int screenID;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *uniqueID;
@property (nonatomic) CGSize pixelSize;
/// 지금 미러링·입력 대상으로 고른 화면인지.
@property (nonatomic) BOOL isCurrent;
/// 화면이 기기에 붙은 기본 회전(도). 예: iPhone Duo 안쪽 화면 270.
@property (nonatomic) int nativeRotation;
/// 이 화면의 모서리 마스크(PDF).
@property (nonatomic, copy, nullable) NSURL *maskURL;
@end

@class GHDeviceSession;

@interface GHSimulatorService : NSObject
/// Xcode의 Developer 디렉터리(예: /Applications/Xcode.app/Contents/Developer). nil이면 xcode-select 경로를 쓴다.
+ (nullable instancetype)serviceWithDeveloperDir:(nullable NSString *)developerDir error:(NSError **)error;
@property (nonatomic, readonly) NSString *developerDir;
- (NSArray<GHSimDeviceInfo *> *)devices;
- (nullable GHDeviceSession *)sessionForUDID:(NSString *)udid error:(NSError **)error;
/// 기기 하나가 지금 부팅된 상태인지. 목록 전체를 만들지 않아 자주 불러도 가볍다.
- (BOOL)isDeviceBooted:(NSString *)udid;
@end

@interface GHDeviceSession : NSObject
@property (nonatomic, readonly) NSString *udid;
@property (nonatomic, readonly) NSString *name;
/// 메인 화면(LCD)의 픽셀 크기.
@property (nonatomic, readonly) CGSize screenPixelSize;
/// 기기 화면 배율(예: iPhone 3.0, iPad 2.0). 알 수 없으면 0.
@property (nonatomic, readonly) double screenScale;
/// 기기 프레임(베젤) 식별자. 예: com.apple.dt.devicekit.chrome.phone11
@property (nonatomic, readonly, nullable) NSString *chromeIdentifier;
/// 화면 모서리 모양 마스크(PDF). 화면을 바꾸면 그 화면의 마스크로 바뀐다.
@property (nonatomic, readonly, nullable) NSURL *framebufferMaskURL;
/// 지금 고른 화면의 기본 회전(도).
@property (nonatomic, readonly) int currentNativeRotation;
@property (nonatomic, readonly) NSString *productFamily;
@property (nonatomic, readonly) NSString *modelIdentifier;
/// 기기가 지금도 부팅된 상태인지(호출할 때마다 실제 상태를 읽는다). 재부팅·종료되면 이 세션의 HID 연결과 화면은 더 쓸 수 없다.
@property (nonatomic, readonly) BOOL isBooted;
/// 기기 데이터 폴더(…/Devices/<UDID>/data). 모르면 nil.
@property (nonatomic, readonly, nullable) NSString *dataPath;
/// CoreSimulator의 SimDevice 객체 그대로. 접근성(SimBridgeAX) 등 다른 비공개 경로에 넘길 때 쓴다.
@property (nonatomic, readonly) id rawDevice;

/// 지금 앞에 있는 앱의 UI 방향(1 세로, 2 뒤집힘, 3·4 가로). 읽지 못하면 0. 호출마다 XPC 요청이 간다.
- (NSInteger)interfaceOrientation;

/// 기기에 붙은 화면 목록(screenID 순). 접는 기기는 2개.
- (NSArray<GHDisplayInfo *> *)integratedDisplays;
/// 특정 화면의 프레임버퍼(미러링 대상과 상관없이).
- (nullable IOSurfaceRef)copyFramebufferSurfaceForScreenID:(unsigned int)screenID CF_RETURNS_RETAINED;
/// 지금 고른 화면의 screenID.
- (unsigned int)currentScreenID;
/// 지금 미러링·입력 대상인 화면의 uniqueID(시뮬레이터 안 CADisplay uniqueId, 터치 서비스의 displayUUID와 같다).
- (nullable NSString *)currentDisplayUniqueID;
/// 터치를 보낼 Indigo 대상(화면이 하나면 0x32, 터치 화면이 둘 이상이면 0x40000000 | 지금 화면 screenID).
- (uint32_t)touchTarget;
/// 지금 화면의 기기 프레임 식별자(화면마다 다를 수 있음, 예: iPhone Duo). 없으면 nil.
- (nullable NSString *)currentChromeIdentifier;
/// 미러링할 화면을 바꾼다. 화면 갱신 중이면 새 화면으로 다시 등록하고 surfaceHandler를 부른다.
- (BOOL)selectScreenID:(unsigned int)screenID;

/// 디버깅용: 기기의 화면 포트마다 크기·상태·속성을 문자열로 돌려준다.
- (NSArray<NSString *> *)debugDisplays;

/// 메인 화면 프레임버퍼. 회전·해상도 변경 시 바뀔 수 있다.
- (nullable IOSurfaceRef)copyFramebufferSurface CF_RETURNS_RETAINED;

/// frameHandler: 화면 일부가 다시 그려질 때(damage). surfaceHandler: 프레임버퍼 자체가 바뀔 때(회전·해상도 변경).
/// 둘 다 main queue에서 호출된다.
- (void)startScreenUpdatesWithFrameHandler:(void (^)(void))frameHandler surfaceHandler:(void (^)(void))surfaceHandler;
- (void)stopScreenUpdates;
/// 여러 뷰(2D/3D 전환 등)가 서로의 콜백을 끊지 않고 독립적으로 화면 갱신을 구독한다.
- (NSUUID *)addScreenUpdateObserverWithFrameHandler:(void (^)(void))frameHandler surfaceHandler:(void (^)(void))surfaceHandler;
- (void)removeScreenUpdateObserver:(NSUUID *)token;

/// 손가락 여러 개의 위치를 한 번에 보낸다. 좌표는 화면 기준 0~1 비율이다(세로 기준 좌상단 원점).
/// 손가락 수는 한 제스처 안에서 바뀌지 않아야 한다(바꿀 때는 Ended 후 Began).
- (BOOL)sendTouches:(NSArray<NSValue *> *)normalizedPoints
              phase:(GHTouchPhase)phase
               edge:(GHTouchEdge)edge
              error:(NSError **)error;

- (BOOL)sendButton:(GHHardwareButton)button down:(BOOL)down error:(NSError **)error;
/// 하드웨어 키보드가 연결된 것으로 할지(YES면 화면 키보드가 뜨지 않는다). Mac 키보드 종류(ANSI·ISO·JIS)를 함께 알린다.
- (BOOL)setHardwareKeyboardConnected:(BOOL)connected error:(NSError **)error;
/// 하드웨어 키보드 입력 언어(CoreSimulator setKeyboardLanguage:).
- (BOOL)setKeyboardLanguage:(NSString *)language error:(NSError **)error;
/// 기기 안에 다윈 알림을 보낸다(CoreSimulator postDarwinNotification:).
- (BOOL)postDarwinNotification:(NSString *)name error:(NSError **)error;
/// Mac 키보드 종류(Carbon KbdType: ANSI 40, ISO 41, JIS 42 등). 모르면 0.
- (unsigned int)macKeyboardType;
/// Apple Watch 디지털 크라운 회전(한 번 돌린 양. 양수 = 위로).
- (BOOL)sendDigitalCrownDelta:(double)delta error:(NSError **)error;
/// Apple Vision Pro 디지털 크라운(다이얼) 회전.
- (BOOL)sendDigitalDialDelta:(double)delta error:(NSError **)error;
/// Apple Vision Pro 디지털 크라운 누르기·떼기.
- (BOOL)sendDialPressDown:(BOOL)down error:(NSError **)error;
/// 임의의 HID usage(page/usage) 누르기/떼기. 볼륨 등 소비자 키(page 0x0C)에 쓴다.
- (BOOL)sendHIDUsagePage:(uint32_t)page usage:(uint32_t)usage down:(BOOL)down error:(NSError **)error;
/// 키보드 HID usage(page 0x07) 누르기/떼기.
- (BOOL)sendKeyUsage:(uint32_t)usage down:(BOOL)down error:(NSError **)error;
/// 맥 키보드 이벤트(keyDown/keyUp/flagsChanged)를 그대로 전달한다. 처리할 수 없는 이벤트면 NO.
- (BOOL)sendKeyboardEvent:(id)nsEvent error:(NSError **)error;

/// 디버깅용: 마지막으로 보낸 터치 메시지의 원본 바이트.
@property (nonatomic, readonly, nullable) NSData *lastTouchMessage;
/// N손가락 메시지를 직접 조립할지(YES) Apple의 1~2손가락 생성 함수를 쓸지(NO). 기본 YES.
@property (nonatomic) BOOL useCustomTouchEncoder;
@end

/// HID 전송 오류가 기기와의 연결이 끊겨서 난 것인지(재부팅·종료, 부팅 직후 아직 준비 전).
/// 이 오류가 나면 세션을 새로 열어야 한다.
BOOL GHIsDisconnectError(NSError *_Nullable error);

/// 디버깅용: SimulatorKit의 IndigoHIDMessageForMouseNSEvent로 만든 메시지 바이트를 돌려준다.
NSData *_Nullable GHDebugAppleTouchMessage(CGPoint p0, BOOL hasSecond, CGPoint p1, NSInteger eventType, NSInteger edge);

NS_ASSUME_NONNULL_END

// 런타임·기기 종류 목록과 기기 세트 변화 알림(SimBridgeLibrary.m).
#import "SimBridgeLibrary.h"

// Apple Vision Pro 시선·손·머리 입력(SimBridgeVision.m).
#import "SimBridgeVision.h"

// 시뮬레이터 접근성(AX) 트리 읽기와 요소 동작(SimBridgeAX.m).
#import "SimBridgeAX.h"
