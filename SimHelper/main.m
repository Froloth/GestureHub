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
#import <Foundation/Foundation.h>
#import <objc/message.h>
#include <dlfcn.h>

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

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) return fail("usage: GestureHubSimHelper hinge <0~1> [duration] | swap [duration] | unlock");
        if (!dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_NOW)) {
            return fail("SpringBoardServices를 불러오지 못했습니다");
        }
        Class cls = NSClassFromString(@"SBSDisplayToolService");
        if (!cls) return fail("이 기기에는 SBSDisplayToolService가 없습니다(접는 기기가 아님)");
        id service = [[cls alloc] init];
        NSString *command = @(argv[1]);
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        // 완료 블록의 인자는 객체가 아니다. 받지 않는다.
        void (^completion)(void) = ^{ dispatch_semaphore_signal(done); };

        if ([command isEqualToString:@"hinge"] || [command isEqualToString:@"swap"]) {
            GHSwapSettings settings = {0};
            BOOL absolute = [command isEqualToString:@"hinge"];
            if (absolute) {
                if (argc < 3) return fail("hinge에는 위치(0~1)가 필요합니다");
                settings.targetMode = 1;
                settings.targetHingePosition = fmin(1, fmax(0, atof(argv[2])));
            }
            const char *durationArg = absolute ? (argc > 3 ? argv[3] : NULL) : (argc > 2 ? argv[2] : NULL);
            settings.duration = durationArg ? fmax(0, atof(durationArg)) : 0.4;
            settings.waitForCompletion = YES;
            ((void (*)(id, SEL, GHSwapSettings, id))objc_msgSend)(service, NSSelectorFromString(@"swapDisplayWithSettings:completion:"), settings, completion);
        } else if ([command isEqualToString:@"unlock"]) {
            ((void (*)(id, SEL, id))objc_msgSend)(service, NSSelectorFromString(@"unlockForTestingWithCompletion:"), completion);
        } else {
            return fail("알 수 없는 명령");
        }
        long timedOut = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC));
        ((void (*)(id, SEL))objc_msgSend)(service, NSSelectorFromString(@"invalidate"));
        if (timedOut) return fail("SpringBoard가 15초 안에 답하지 않았습니다");
        printf("ok\n");
        return 0;
    }
}
