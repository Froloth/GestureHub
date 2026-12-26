// SimBridgeLibrary - 설치된 런타임·기기 종류 목록과 기기 세트 변화 알림.
//
// CoreSimulator에서 확인한 경로(Xcode 27.2, CoreSimulator 런타임 검사):
//   - SimServiceContext -supportedRuntimes / -supportedDeviceTypes: 설치된 런타임·기기 종류(SimRuntime, SimDeviceType)
//   - SimRuntime -supportsDeviceType:: 런타임과 기기 종류 짝이 맞는지
//   - SimDeviceSet -registerNotificationHandlerOnQueue:handler: (반환 regID, unsigned long long)
//     / -unregisterNotificationHandler:error:
//     알림 사전: notification = device_added | device_removed | device_renamed | device_state ...,
//     device = SimDevice. 기기 하나의 알림(이름 변경·상태 변경)도 세트 처리기로 함께 온다.
// 비공개 API라 선택자가 없으면 NO를 돌려주고, 쓰는 쪽은 주기 확인으로 대신한다.

#import <Foundation/Foundation.h>
#import "SimBridge.h"

NS_ASSUME_NONNULL_BEGIN

/// 설치된 시뮬레이터 런타임 하나.
@interface GHSimRuntimeInfo : NSObject
/// 예: com.apple.CoreSimulator.SimRuntime.iOS-27-0
@property (nonatomic, readonly) NSString *identifier;
/// 예: iOS 27.0
@property (nonatomic, readonly) NSString *name;
/// 예: 27.0
@property (nonatomic, readonly) NSString *version;
/// 예: 24A434
@property (nonatomic, readonly) NSString *buildVersion;
/// 예: com.apple.platform.iphonesimulator
@property (nonatomic, readonly) NSString *platformIdentifier;
@property (nonatomic, readonly) BOOL isAvailable;
/// 이 런타임으로 만들 수 있는 기기 종류 식별자.
@property (nonatomic, readonly) NSArray<NSString *> *supportedDeviceTypeIdentifiers;
@end

/// 기기 종류 하나(SimDeviceType).
@interface GHSimDeviceTypeInfo : NSObject
@property (nonatomic, readonly) NSString *identifier;
@property (nonatomic, readonly) NSString *name;
@property (nonatomic, readonly) NSString *productFamily;
/// 1 iPhone, 2 iPad, 3 Apple TV, 4 Apple Watch, 7 Apple Vision 등.
@property (nonatomic, readonly) NSInteger productFamilyID;
/// 예: iPhone19,4
@property (nonatomic, readonly) NSString *modelIdentifier;
@property (nonatomic, readonly) BOOL hasActionButton;
/// 기기 프레임 식별자(없으면 빈 문자열).
@property (nonatomic, readonly) NSString *chromeIdentifier;
/// 지원하는 가장 낮은 런타임 버전(예: 27.0). 모르면 빈 문자열.
@property (nonatomic, readonly) NSString *minRuntimeVersion;
@end

@interface GHSimulatorService (GHLibrary)
/// 설치된 런타임(셸 호출 없음, 프로세스 안의 CoreSimulator 상태).
- (NSArray<GHSimRuntimeInfo *> *)runtimes;
/// 알고 있는 기기 종류(셸 호출 없음).
- (NSArray<GHSimDeviceTypeInfo *> *)deviceTypes;
/// 런타임·기기 종류 목록의 지문. 값이 바뀌면 목록이 바뀐 것이다. 가볍다.
- (NSString *)librarySignature;
/// 기기 목록의 지문(UDID·이름·상태·런타임). 값이 바뀌면 목록을 다시 읽어야 한다.
- (NSString *)deviceSetSignature;
/// 기기 세트 알림을 받기 시작한다. handler는 queue에서 (알림 종류, 기기 UDID)로 불린다.
/// 이미 받고 있으면 처리기를 바꾼다. 선택자가 없어 받을 수 없으면 NO.
- (BOOL)startObservingDeviceSetOnQueue:(dispatch_queue_t)queue
                               handler:(void (^)(NSString *kind, NSString *_Nullable udid))handler;
- (void)stopObservingDeviceSet;
@end

@interface GHDeviceSession (GHIdentity)
/// 예: com.apple.CoreSimulator.SimDeviceType.iPhone-Duo
@property (nonatomic, readonly) NSString *deviceTypeIdentifier;
@property (nonatomic, readonly) NSString *deviceTypeName;
/// 예: com.apple.CoreSimulator.SimRuntime.iOS-27-0
@property (nonatomic, readonly) NSString *runtimeIdentifier;
@end

NS_ASSUME_NONNULL_END
