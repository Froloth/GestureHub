// SimBridgeAX - iOS 시뮬레이터 앞 앱의 접근성(AX) 트리를 읽고 요소에 AX 동작을 보낸다.
//
// macOS의 비공개 AccessibilityPlatformTranslation(AXPTranslator)이 시뮬레이터 안 AX 요청을
// Mac 쪽 NSAccessibilityElement(AXPMacPlatformElement)로 옮겨 준다. 요청은 CoreSimulator SimDevice의
// sendAccessibilityRequestAsync:completionQueue:completionHandler:로 기기에 보낸다.
// 비공개 API라 모든 호출 전에 메서드를 정의한 클래스와 ObjC 타입 인코딩을 확인하고, 맞지 않으면 부르지 않는다.
// 포워딩 IMP(정의되지 않은 메서드)는 절대 부르지 않는다. ObjC 예외는 결과 상태(Exception)로 바꾼다.

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, GHSimAXStatus) {
    GHSimAXStatusOK = 0,
    /// 호출은 성공했지만 값이 없다.
    GHSimAXStatusNil,
    /// 받는 객체에 그 메서드가 정의돼 있지 않다.
    GHSimAXStatusUnsupportedSelector,
    /// 받는 객체의 클래스 계통, 메서드를 정의한 클래스, 타입 인코딩 중 하나가 기대와 다르다.
    GHSimAXStatusUnsupportedABI,
    /// 요소가 그 동작을 지금 알리지 않거나 꺼져 있다.
    GHSimAXStatusUnsupportedCapability,
    /// 돌려받은 값의 타입이 기대와 다르다.
    GHSimAXStatusInvalidResult,
    /// ObjC 예외가 났다. 어댑터를 버리고 새로 만든다.
    GHSimAXStatusException,
    /// 보호된 내용(비밀번호 입력란 등)이거나 보호 여부를 알 수 없어 값을 숨겼다.
    GHSimAXStatusRedacted,
    GHSimAXStatusInvalidInput,
    /// 문자열·목록이 상한을 넘었다.
    GHSimAXStatusLimitExceeded,
    /// 프레임워크나 클래스를 불러오지 못했다.
    GHSimAXStatusUnavailable,
    /// 기기가 제한 시간 안에 AX 요청에 답하지 않았다.
    GHSimAXStatusTimeout,
};

/// 요소에서 읽을 수 있는 값.
typedef NS_ENUM(NSInteger, GHSimAXField) {
    /// NSArray(AXPMacPlatformElement)
    GHSimAXFieldChildren = 0,
    /// NSString(예: AXButton)
    GHSimAXFieldRole,
    /// NSString(예: AXSecureTextField)
    GHSimAXFieldSubrole,
    GHSimAXFieldLabel,
    GHSimAXFieldIdentifier,
    /// NSString 또는 유한한 NSNumber. 보호 여부가 Clear로 확인된 요소만 읽는다.
    GHSimAXFieldValue,
    /// NSNumber(BOOL)
    GHSimAXFieldEnabled,
    /// NSValue(CGRect). 기기 화면 기준 포인트 좌표.
    GHSimAXFieldFrame,
    /// NSArray(NSString). 예: AXPress, AXIncrement
    GHSimAXFieldActions,
    /// NSNumber(BOOL)
    GHSimAXFieldProtectedContent,
    /// AXPTranslationObject
    GHSimAXFieldTranslation,
};

typedef NS_ENUM(NSInteger, GHSimAXAction) {
    GHSimAXActionPress = 0,
    GHSimAXActionIncrement,
    GHSimAXActionDecrement,
    /// 요소가 AXCancel을 알릴 때만 보낸다.
    GHSimAXActionEscape,
};

/// 요소 내용의 보호 여부. Clear가 아니면 값을 읽지 않는다(fail-closed).
typedef NS_ENUM(NSInteger, GHSimAXProtection) {
    GHSimAXProtectionUnknown = 0,
    GHSimAXProtectionClear,
    GHSimAXProtectionProtected,
};

@interface GHSimAXResult : NSObject
@property (nonatomic, readonly) GHSimAXStatus status;
@property (nonatomic, readonly, nullable, strong) id objectValue;
/// 동작 메서드까지 실제로 들어갔는지(동작 호출에만 의미가 있다).
@property (nonatomic, readonly) BOOL dispatched;
@property (nonatomic, readonly, copy) NSString *diagnostic;
@property (nonatomic, readonly) BOOL isOK;
+ (instancetype)resultWithStatus:(GHSimAXStatus)status value:(nullable id)value diagnostic:(nullable NSString *)diagnostic;
@end

/// 값을 읽어도 되는지 판단한다. 다음을 모두 만족할 때만 OK, 그 밖에는 Redacted:
/// protection이 Clear, protectedContent 결과가 OK이고 NO, subrole 결과가 OK(문자열)나 Nil이고 AXSecureTextField가 아님.
GHSimAXStatus GHSimAXValueGate(GHSimAXProtection protection, GHSimAXResult *protectedContent, GHSimAXResult *subrole);

/// 시뮬레이터 하나의 AX 연결. 모든 시뮬레이터가 AXPTranslator 하나를 나눠 쓰므로 호출은 전역으로 하나씩 처리된다.
/// 호출한 스레드를 기기 응답이 올 때까지 막는다. 메인 스레드에서 부르지 않는다.
@interface GHSimAXAdapter : NSObject
/// device: CoreSimulator SimDevice(GHDeviceSession.rawDevice).
+ (nullable instancetype)adapterForDevice:(id)device error:(NSError **)error;
- (instancetype)init NS_UNAVAILABLE;
/// AX 요청 하나를 기다리는 최대 시간(초). 기본 5.
@property (nonatomic) NSTimeInterval requestTimeout;
/// 앞에 있는 앱의 최상위 요소(AXPMacPlatformElement). displayID=0은 기본 화면.
- (GHSimAXResult *)frontmostApplicationElement;
- (GHSimAXResult *)frontmostApplicationElementForDisplayID:(uint32_t)displayID;
/// 앞에 있는 앱의 pid(NSNumber). displayID=0은 기본 화면.
- (GHSimAXResult *)frontmostProcessIdentifier;
- (GHSimAXResult *)frontmostProcessIdentifierForDisplayID:(uint32_t)displayID;
/// 요소의 보호 여부(NSNumber, GHSimAXProtection). 읽지 못하면 Unknown.
- (GHSimAXResult *)protectionForElement:(id)element;
- (GHSimAXResult *)read:(GHSimAXField)field element:(id)element protection:(GHSimAXProtection)protection;
/// 요소가 켜져 있고 그 동작을 지금 알릴 때만 보낸다. Press는 objectValue에 NSNumber(BOOL) 결과를 담는다.
- (GHSimAXResult *)perform:(GHSimAXAction)action element:(id)element;
/// 기기 등록을 푼다. 이후 호출은 Unavailable.
- (void)invalidate;
@end

NS_ASSUME_NONNULL_END
