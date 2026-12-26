// SimNetInterceptor.dylib — Proxy-free in-process URLSession / NSURLConnection capture & HTTP/error mocker
// Loaded into target iOS Simulator apps via SIMCTL_CHILD_DYLD_INSERT_LIBRARIES when `net capture <bundleID> on` is active.

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <sys/stat.h>

static NSString *const kGHNetHandledKey = @"GHNetInterceptorHandled";
static NSString *gNetDir = nil;
static NSString *gBundleID = nil;
static dispatch_queue_t gLogQueue = nil;
static NSArray<NSDictionary *> *gCachedMocks = nil;
static struct timespec gMocksMtime = {0};
static NSLock *gMocksLock = nil;

@interface GHNetInterceptorProtocol : NSURLProtocol <NSURLSessionDataDelegate>
@property (nonatomic, strong) NSURLSessionDataTask *passTask;
@property (nonatomic, strong) NSMutableData *receivedData;
@property (nonatomic, strong) NSURLResponse *receivedResponse;
@property (nonatomic, assign) CFAbsoluteTime startedAt;
@end

static BOOL GHWildcardMatch(NSString *pattern, NSString *url) {
    if (pattern.length == 0) return NO;
    if ([pattern isEqualToString:@"*"] || [pattern isEqualToString:url]) return YES;
    if ([pattern rangeOfString:@"*"].location == NSNotFound) {
        return [url rangeOfString:pattern options:NSCaseInsensitiveSearch].location != NSNotFound;
    }
    NSArray<NSString *> *parts = [pattern componentsSeparatedByString:@"*"];
    NSUInteger pos = 0;
    for (NSUInteger i = 0; i < parts.count; i++) {
        NSString *part = parts[i];
        if (part.length == 0) continue;
        NSRange r = [url rangeOfString:part options:NSCaseInsensitiveSearch range:NSMakeRange(pos, url.length - pos)];
        if (r.location == NSNotFound) return NO;
        if (i == 0 && ![pattern hasPrefix:@"*"] && r.location != 0) return NO;
        pos = NSMaxRange(r);
    }
    if (![pattern hasSuffix:@"*"] && parts.lastObject.length > 0) {
        return [url.lowercaseString hasSuffix:parts.lastObject.lowercaseString];
    }
    return YES;
}

static NSArray<NSDictionary *> *GHLoadMocksIfNeeded(void) {
    if (!gNetDir) return @[];
    NSString *path = [gNetDir stringByAppendingPathComponent:@"mocks.json"];
    struct stat st;
    if (stat(path.fileSystemRepresentation, &st) != 0) {
        return @[];
    }
    [gMocksLock lock];
    if (gCachedMocks == nil || st.st_mtimespec.tv_sec != gMocksMtime.tv_sec ||
        st.st_mtimespec.tv_nsec != gMocksMtime.tv_nsec) {
        NSData *data = [NSData dataWithContentsOfFile:path];
        if (data) {
            id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([obj isKindOfClass:[NSArray class]]) {
                gCachedMocks = obj;
                gMocksMtime = st.st_mtimespec;
            }
        }
    }
    NSArray *res = gCachedMocks ?: @[];
    [gMocksLock unlock];
    return res;
}

static NSDictionary *GHMatchingMock(NSURLRequest *req) {
    NSString *urlStr = req.URL.absoluteString ?: @"";
    if (urlStr.length == 0) return nil;
    for (NSDictionary *rule in GHLoadMocksIfNeeded()) {
        NSString *pat = [rule[@"url"] isKindOfClass:[NSString class]] ? rule[@"url"] : @"";
        if (GHWildcardMatch(pat, urlStr)) {
            return rule;
        }
    }
    return nil;
}

static void GHAppendNetLog(NSDictionary *entry) {
    if (!gNetDir || !gLogQueue) return;
    dispatch_async(gLogQueue, ^{
        NSData *json = [NSJSONSerialization dataWithJSONObject:entry options:0 error:nil];
        if (!json) return;
        NSMutableData *line = [NSMutableData dataWithData:json];
        [line appendBytes:"\n" length:1];
        NSString *logPath = [gNetDir stringByAppendingPathComponent:@"requests.jsonl"];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:logPath];
        if (!fh) {
            [[NSFileManager defaultManager] createFileAtPath:logPath contents:line attributes:nil];
            return;
        }
        @try {
            [fh seekToEndOfFile];
            [fh writeData:line];
            [fh closeFile];
        } @catch (__unused NSException *e) {}
    });
}

static NSError *GHSimulatedFailureError(NSString *kind, NSURL *url) {
    NSInteger code = NSURLErrorUnknown;
    NSString *desc = @"Simulated network error";
    if ([kind isEqualToString:@"timeout"]) {
        code = NSURLErrorTimedOut;
        desc = @"Simulated request timeout (GestureHub net mock)";
    } else if ([kind isEqualToString:@"offline"]) {
        code = NSURLErrorNotConnectedToInternet;
        desc = @"Simulated offline state (GestureHub net mock)";
    } else if ([kind isEqualToString:@"dns"]) {
        code = NSURLErrorCannotFindHost;
        desc = @"Simulated DNS lookup failure (GestureHub net mock)";
    } else if ([kind isEqualToString:@"reset"]) {
        code = NSURLErrorNetworkConnectionLost;
        desc = @"Simulated connection reset (GestureHub net mock)";
    } else if ([kind isEqualToString:@"tls"]) {
        code = NSURLErrorSecureConnectionFailed;
        desc = @"Simulated TLS handshake failure (GestureHub net mock)";
    } else if ([kind isEqualToString:@"refused"]) {
        code = NSURLErrorCannotConnectToHost;
        desc = @"Simulated connection refused (GestureHub net mock)";
    }
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:desc forKey:NSLocalizedDescriptionKey];
    if (url) info[NSURLErrorFailingURLErrorKey] = url;
    return [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:info];
}

@implementation GHNetInterceptorProtocol

+ (NSURLSession *)passthroughSession {
    static NSURLSession *sSession = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
        // Strip our interceptor from the internal passthrough session to avoid recursion
        NSMutableArray *classes = [NSMutableArray arrayWithArray:cfg.protocolClasses ?: @[]];
        [classes removeObject:[GHNetInterceptorProtocol class]];
        cfg.protocolClasses = classes;
        sSession = [NSURLSession sessionWithConfiguration:cfg];
    });
    return sSession;
}

+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    if ([NSURLProtocol propertyForKey:kGHNetHandledKey inRequest:request]) {
        return NO;
    }
    NSString *scheme = request.URL.scheme.lowercaseString;
    return [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"];
}

+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request {
    return request;
}

- (void)startLoading {
    self.startedAt = CFAbsoluteTimeGetCurrent();
    NSURLRequest *req = self.request;
    NSDictionary *mock = GHMatchingMock(req);
    if (mock) {
        NSInteger latencyMs = [mock[@"latencyMs"] respondsToSelector:@selector(integerValue)] ? [mock[@"latencyMs"] integerValue] : 0;
        NSString *failKind = [mock[@"fail"] isKindOfClass:[NSString class]] ? mock[@"fail"] : nil;
        NSInteger status = [mock[@"status"] respondsToSelector:@selector(integerValue)] ? [mock[@"status"] integerValue] : 200;
        NSString *bodyStr = [mock[@"body"] isKindOfClass:[NSString class]] ? mock[@"body"] : @"";

        void (^deliver)(void) = ^{
            double elapsedMs = (CFAbsoluteTimeGetCurrent() - self.startedAt) * 1000.0;
            if (failKind.length > 0) {
                NSError *err = GHSimulatedFailureError(failKind, req.URL);
                [self.client URLProtocol:self didFailWithError:err];
                GHAppendNetLog(@{
                    @"ts": @([[NSDate date] timeIntervalSince1970]),
                    @"bundleID": gBundleID ?: @"",
                    @"method": req.HTTPMethod ?: @"GET",
                    @"url": req.URL.absoluteString ?: @"",
                    @"status": @(0),
                    @"mocked": @YES,
                    @"fail": failKind,
                    @"durationMs": @(round(elapsedMs * 10.0) / 10.0),
                    @"bytes": @(0)
                });
                return;
            }
            NSData *bodyData = [bodyStr dataUsingEncoding:NSUTF8StringEncoding] ?: [NSData data];
            NSString *trimmed = [bodyStr stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            NSString *ctype = ([trimmed hasPrefix:@"{"] || [trimmed hasPrefix:@"["])
                ? @"application/json; charset=utf-8"
                : @"text/plain; charset=utf-8";
            NSDictionary *headers = @{
                @"Content-Type": ctype,
                @"Content-Length": [NSString stringWithFormat:@"%lu", (unsigned long)bodyData.length],
                @"X-GestureHub-Mock": @"1"
            };
            NSHTTPURLResponse *resp = [[NSHTTPURLResponse alloc] initWithURL:req.URL
                                                                  statusCode:status
                                                                 HTTPVersion:@"HTTP/1.1"
                                                                headerFields:headers];
            [self.client URLProtocol:self didReceiveResponse:resp cacheStoragePolicy:NSURLCacheStorageNotAllowed];
            if (bodyData.length > 0) {
                [self.client URLProtocol:self didLoadData:bodyData];
            }
            [self.client URLProtocolDidFinishLoading:self];
            GHAppendNetLog(@{
                @"ts": @([[NSDate date] timeIntervalSince1970]),
                @"bundleID": gBundleID ?: @"",
                @"method": req.HTTPMethod ?: @"GET",
                @"url": req.URL.absoluteString ?: @"",
                @"status": @(status),
                @"mocked": @YES,
                @"durationMs": @(round(elapsedMs * 10.0) / 10.0),
                @"bytes": @(bodyData.length)
            });
        };

        if (latencyMs > 0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)latencyMs * NSEC_PER_MSEC),
                           dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), deliver);
        } else {
            deliver();
        }
        return;
    }

    NSMutableURLRequest *tagged = [req mutableCopy];
    [NSURLProtocol setProperty:@YES forKey:kGHNetHandledKey inRequest:tagged];
    self.receivedData = [NSMutableData data];
    __weak typeof(self) weakSelf = self;
    self.passTask = [[[self class] passthroughSession] dataTaskWithRequest:tagged
                                                         completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) return;
        double elapsedMs = (CFAbsoluteTimeGetCurrent() - strongSelf.startedAt) * 1000.0;
        NSInteger statusCode = [response isKindOfClass:[NSHTTPURLResponse class]] ? [(NSHTTPURLResponse *)response statusCode] : 0;
        if (error) {
            [strongSelf.client URLProtocol:strongSelf didFailWithError:error];
            GHAppendNetLog(@{
                @"ts": @([[NSDate date] timeIntervalSince1970]),
                @"bundleID": gBundleID ?: @"",
                @"method": req.HTTPMethod ?: @"GET",
                @"url": req.URL.absoluteString ?: @"",
                @"status": @(statusCode),
                @"mocked": @NO,
                @"error": error.localizedDescription ?: @"error",
                @"durationMs": @(round(elapsedMs * 10.0) / 10.0),
                @"bytes": @(0)
            });
            return;
        }
        if (response) {
            [strongSelf.client URLProtocol:strongSelf didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageAllowed];
        }
        if (data.length > 0) {
            [strongSelf.client URLProtocol:strongSelf didLoadData:data];
        }
        [strongSelf.client URLProtocolDidFinishLoading:strongSelf];
        GHAppendNetLog(@{
            @"ts": @([[NSDate date] timeIntervalSince1970]),
            @"bundleID": gBundleID ?: @"",
            @"method": req.HTTPMethod ?: @"GET",
            @"url": req.URL.absoluteString ?: @"",
            @"status": @(statusCode),
            @"mocked": @NO,
            @"durationMs": @(round(elapsedMs * 10.0) / 10.0),
            @"bytes": @(data.length)
        });
    }];
    [self.passTask resume];
}

- (void)stopLoading {
    [self.passTask cancel];
    self.passTask = nil;
}

@end

static IMP gOrigDefaultConfig = NULL;
static IMP gOrigEphemeralConfig = NULL;

static NSURLSessionConfiguration *GHInjectProtocol(NSURLSessionConfiguration *cfg) {
    if (!cfg) return cfg;
    NSMutableArray *classes = [NSMutableArray arrayWithArray:cfg.protocolClasses ?: @[]];
    if (![classes containsObject:[GHNetInterceptorProtocol class]]) {
        [classes insertObject:[GHNetInterceptorProtocol class] atIndex:0];
        cfg.protocolClasses = classes;
    }
    return cfg;
}

static NSURLSessionConfiguration *GHSwizzledDefaultConfig(id self, SEL _cmd) {
    NSURLSessionConfiguration *cfg = ((NSURLSessionConfiguration *(*)(id, SEL))gOrigDefaultConfig)(self, _cmd);
    return GHInjectProtocol(cfg);
}

static NSURLSessionConfiguration *GHSwizzledEphemeralConfig(id self, SEL _cmd) {
    NSURLSessionConfiguration *cfg = ((NSURLSessionConfiguration *(*)(id, SEL))gOrigEphemeralConfig)(self, _cmd);
    return GHInjectProtocol(cfg);
}

__attribute__((constructor))
static void GHNetInterceptorInit(void) {
    const char *dirEnv = getenv("GESTUREHUB_NET_DIR");
    if (!dirEnv || dirEnv[0] == '\0') return;
    gNetDir = [NSString stringWithUTF8String:dirEnv];
    const char *bidEnv = getenv("GESTUREHUB_BUNDLE_ID");
    gBundleID = bidEnv ? [NSString stringWithUTF8String:bidEnv] : ([[NSBundle mainBundle] bundleIdentifier] ?: @"unknown");
    gMocksLock = [[NSLock alloc] init];
    gLogQueue = dispatch_queue_create("gesturehub.net.log", DISPATCH_QUEUE_SERIAL);

    [[NSFileManager defaultManager] createDirectoryAtPath:gNetDir withIntermediateDirectories:YES attributes:nil error:nil];
    [NSURLProtocol registerClass:[GHNetInterceptorProtocol class]];

    Class meta = object_getClass([NSURLSessionConfiguration class]);
    Method mDef = class_getClassMethod([NSURLSessionConfiguration class], @selector(defaultSessionConfiguration));
    if (mDef) {
        gOrigDefaultConfig = method_setImplementation(mDef, (IMP)GHSwizzledDefaultConfig);
    }
    Method mEph = class_getClassMethod([NSURLSessionConfiguration class], @selector(ephemeralSessionConfiguration));
    if (mEph && meta) {
        gOrigEphemeralConfig = method_setImplementation(mEph, (IMP)GHSwizzledEphemeralConfig);
    }
}
