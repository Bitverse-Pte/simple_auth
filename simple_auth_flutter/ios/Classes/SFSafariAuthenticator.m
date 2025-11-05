#import "SFSafariAuthenticator.h"
#import <AuthenticationServices/AuthenticationServices.h>
#import <UIKit/UIKit.h>

// 1. 核心修正：简化 redirect_uri（去掉 /oauthredirect，仅保留 scheme://，符合 Google 规范）
static NSString *const kCorrectGoogleScheme = @"com.googleusercontent.apps.312636396063-16psdvi2nk81t1qooebkcdql0vm6uvdc";
static NSString *const kCorrectGoogleClientId = @"312636396063-16psdvi2nk81t1qooebkcdql0vm6uvdc.apps.googleusercontent.com";
// 简化为：scheme://（无路径，Google 优先识别这种格式）
static NSString *const kCorrectRedirectUri = @"com.googleusercontent.apps.312636396063-16psdvi2nk81t1qooebkcdql0vm6uvdc://";

@implementation SFSafariAuthenticator {
    SFSafariViewController *controller;
    NSURL *controllerRedirectUrl;
    WebAuthenticator *_currentAuthenticator;
    UIWindow *_presentationWindow;
    NSURL *_capturedCallbackURL;
    BOOL _isWaitingForCallback;
    dispatch_source_t _callbackTimeoutTimer;
}

+ (SFSafariAuthenticator *)shared {
    static dispatch_once_t once;
    static SFSafariAuthenticator *sharedObject;
    dispatch_once(&once, ^{
        sharedObject = [[self alloc] init];
        [sharedObject setupCallbackInterceptor];
        [sharedObject setupTimeoutTimer];
    });
    return sharedObject;
}

+ (NSMutableDictionary *)authenticators {
    static dispatch_once_t once;
    static NSMutableDictionary *sharedObject;
    dispatch_once(&once, ^{
        sharedObject = [[NSMutableDictionary alloc] init];
    });
    return sharedObject;
}

- (void)setupCallbackInterceptor {
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onAppDidBecomeActive:)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];
}

- (void)setupTimeoutTimer {
    _callbackTimeoutTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(_callbackTimeoutTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
    dispatch_source_set_event_handler(_callbackTimeoutTimer, ^{
        if (self->_isWaitingForCallback && !self->_capturedCallbackURL) {
            NSLog(@"[simple_auth] Callback timeout, trigger fallback check");
            [self checkPendingCallbackURL];
        }
    });
    dispatch_resume(_callbackTimeoutTimer);
}

- (void)onAppDidBecomeActive:(NSNotification *)notification {
    if (!_isWaitingForCallback || _capturedCallbackURL) return;

    UIApplication *app = [UIApplication sharedApplication];
    NSURL *url = nil;

    // 1. 从启动参数获取
    id delegate = app.delegate;
    NSDictionary *launchOptions = nil;
    if ([delegate respondsToSelector:@selector(launchOptions)]) {
        launchOptions = [delegate performSelector:@selector(launchOptions)];
        url = launchOptions[UIApplicationLaunchOptionsURLKey];
    }

    // 2. 私有API兜底（低版本iOS）
    if (!url && [app respondsToSelector:NSSelectorFromString(@"_openURLs")]) {
        NSArray *openURLs = [app performSelector:NSSelectorFromString(@"_openURLs")];
        for (NSURL *openURL in openURLs) {
            if ([openURL.scheme isEqualToString:kCorrectGoogleScheme]) {
                url = openURL;
                break;
            }
        }
    }

    // 3. 验证正确Scheme + 正确格式（双斜杠）
    if (url && [url.scheme isEqualToString:kCorrectGoogleScheme] && [url.absoluteString hasPrefix:kCorrectRedirectUri]) {
        NSLog(@"[simple_auth] Captured valid callback URL: %@", url.absoluteString);
        _capturedCallbackURL = url;
        [self handleCallbackURL];
    } else if (url) {
        NSLog(@"[simple_auth] Invalid callback URL (scheme/format error): %@", url.absoluteString);
    }
}

- (void)handleCallbackURL {
    if (!_capturedCallbackURL || !_currentAuthenticator) return;

    WebAuthenticator *authenticator = [SFSafariAuthenticator.authenticators objectForKey:kCorrectGoogleScheme];
    if (!authenticator) {
        authenticator = _currentAuthenticator;
    }

    NSLog(@"[simple_auth] Handle callback with correct params: %@", _capturedCallbackURL.absoluteString);
    [authenticator checkUrl:_capturedCallbackURL forceComplete:YES];
    [self resetAuthState];
}

- (void)checkPendingCallbackURL {
    [self onAppDidBecomeActive:nil];
}

+ (void)presentAuthenticator:(WebAuthenticator *)authenticator {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSLog(@"[simple_auth] Presenting authenticator (force correct Google params)");

        // 步骤1：强制修正redirectUrl（简化为 scheme://）
        NSURL *correctRedirectUrl = [NSURL URLWithString:kCorrectRedirectUri];
        authenticator.redirectUrl = correctRedirectUrl;
        NSLog(@"[simple_auth] Corrected redirectUrl: %@", correctRedirectUrl.absoluteString);

        // 步骤2：强制修正授权URL（关键：确保redirect_uri编码正确，无多余参数）
        NSURL *correctedAuthUrl = [self fixAuthUrl:authenticator.initialUrl];
        if (!correctedAuthUrl) {
            [authenticator failed:@"Failed to fix auth URL (invalid format)"];
            return;
        }
        authenticator.initialUrl = correctedAuthUrl;
        NSLog(@"[simple_auth] Final auth URL: %@", correctedAuthUrl.absoluteString);

        // 步骤3：获取有效窗口（兼容Flutter）
        UIWindow *window = [self getActiveWindow];
        if (!window) {
            window = [self createTempWindow];
        }

        // 步骤4：获取顶层VC（无延迟弹出）
        UIViewController *topVC = [self getTopViewController:window.rootViewController];
        if (!topVC) {
            [authenticator failed:@"No valid top view controller"];
            return;
        }

        // 步骤5：初始化认证状态
        SFSafariAuthenticator *shared = [SFSafariAuthenticator shared];
        shared->_currentAuthenticator = authenticator;
        shared->_isWaitingForCallback = YES;
        shared->_presentationWindow = window;

        [SFSafariAuthenticator.authenticators removeAllObjects];
        [SFSafariAuthenticator.authenticators setObject:authenticator forKey:kCorrectGoogleScheme];

        // 步骤6：首次安装延迟（1秒，给Scheme注册时间）
        BOOL isFirstLaunch = ![NSUserDefaults.standardUserDefaults boolForKey:@"kAuthFirstLaunchCompleted"];
        if (isFirstLaunch) {
            NSLog(@"[simple_auth] First launch, wait 1s for Scheme registration");
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self startAuthFlow:authenticator viewController:topVC];
                [NSUserDefaults.standardUserDefaults setBool:YES forKey:@"kAuthFirstLaunchCompleted"];
            });
        } else {
            [self startAuthFlow:authenticator viewController:topVC];
        }
    });
}

// 核心修复：确保redirect_uri编码正确，参数无冲突
+ (NSURL *)fixAuthUrl:(NSURL *)originalUrl {
    if (!originalUrl) return nil;

    NSURLComponents *components = [NSURLComponents componentsWithURL:originalUrl resolvingAgainstBaseURL:NO];
    if (!components) return nil;

    NSMutableArray *newQueryItems = [NSMutableArray array];
    BOOL clientIdUpdated = NO;
    BOOL redirectUriUpdated = NO;
    BOOL responseTypeUpdated = NO;
    BOOL scopeUpdated = NO;

    // 遍历参数，保留必要参数，替换关键参数
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"client_id"]) {
            // 替换为正确的client_id
            NSURLQueryItem *newItem = [NSURLQueryItem queryItemWithName:@"client_id" value:kCorrectGoogleClientId];
            [newQueryItems addObject:newItem];
            clientIdUpdated = YES;
        } else if ([item.name isEqualToString:@"redirect_uri"]) {
            // 替换为正确的redirect_uri（编码后）
            NSString *encodedRedirectUri = [kCorrectRedirectUri stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
            NSURLQueryItem *newItem = [NSURLQueryItem queryItemWithName:@"redirect_uri" value:encodedRedirectUri];
            [newQueryItems addObject:newItem];
            redirectUriUpdated = YES;
        } else if ([item.name isEqualToString:@"response_type"]) {
            // 确保response_type是code（OAuth 2.0授权码模式）
            NSURLQueryItem *newItem = [NSURLQueryItem queryItemWithName:@"response_type" value:@"code"];
            [newQueryItems addObject:newItem];
            responseTypeUpdated = YES;
        } else if ([item.name isEqualToString:@"scope"]) {
            // 确保scope格式正确（无多余空格）
            NSString *validScope = @"https://www.googleapis.com/auth/drive.file";
            NSURLQueryItem *newItem = [NSURLQueryItem queryItemWithName:@"scope" value:validScope];
            [newQueryItems addObject:newItem];
            scopeUpdated = YES;
        } else if (![item.name isEqualToString:@"state"] && ![item.name isEqualToString:@"nonce"]) {
            // 保留其他必要参数（code_challenge、code_challenge_method等）
            [newQueryItems addObject:item];
        }
    }

    // 补全缺失的必要参数
    if (!clientIdUpdated) {
        [newQueryItems addObject:[NSURLQueryItem queryItemWithName:@"client_id" value:kCorrectGoogleClientId]];
    }
    if (!redirectUriUpdated) {
        NSString *encodedRedirectUri = [kCorrectRedirectUri stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
        [newQueryItems addObject:[NSURLQueryItem queryItemWithName:@"redirect_uri" value:encodedRedirectUri]];
    }
    if (!responseTypeUpdated) {
        [newQueryItems addObject:[NSURLQueryItem queryItemWithName:@"response_type" value:@"code"]];
    }
    if (!scopeUpdated) {
        [newQueryItems addObject:[NSURLQueryItem queryItemWithName:@"scope" value:@"https://www.googleapis.com/auth/drive.file"]];
    }

    components.queryItems = newQueryItems;
    return components.URL;
}

+ (UIWindow *)getActiveWindow {
    if (@available(iOS 13.0, *)) {
        for (UIWindowScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]] &&
                scene.activationState == UISceneActivationStateForegroundActive) {
                for (UIWindow *window in scene.windows) {
                    if (window.isKeyWindow || (window.isHidden == NO && window.rootViewController)) {
                        return window;
                    }
                }
            }
        }
    }
    return [UIApplication sharedApplication].keyWindow;
}

+ (UIWindow *)createTempWindow {
    UIWindow *tempWindow = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    tempWindow.rootViewController = [[UIViewController alloc] init];
    tempWindow.windowLevel = UIWindowLevelAlert + 2;
    [tempWindow makeKeyAndVisible];
    NSLog(@"[simple_auth] Created temp window (active window not found)");
    return tempWindow;
}

+ (UIViewController *)getTopViewController:(UIViewController *)root {
    if (!root) return nil;

    if ([root isKindOfClass:NSClassFromString(@"FlutterNavigationController")] ||
        [root isKindOfClass:NSClassFromString(@"FlutterViewController")]) {
        UIViewController *current = root;
        while (current.presentedViewController) {
            current = current.presentedViewController;
        }
        return current;
    }

    if ([root isKindOfClass:[UINavigationController class]]) {
        return [self getTopViewController:[(UINavigationController *)root topViewController]];
    }
    if ([root isKindOfClass:[UITabBarController class]]) {
        return [self getTopViewController:[(UITabBarController *)root selectedViewController]];
    }

    UIViewController *current = root;
    while (current.presentedViewController) {
        current = current.presentedViewController;
    }
    return current;
}

+ (void)startAuthFlow:(WebAuthenticator *)authenticator viewController:(UIViewController *)viewController {
    SFSafariAuthenticator *shared = [SFSafariAuthenticator shared];
    [shared beginAuthentication:authenticator viewController:viewController];

    dispatch_source_set_timer(shared->_callbackTimeoutTimer,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)),
                              DISPATCH_TIME_FOREVER,
                              0);
}

+ (void)presentAuthenticatorFromViewController:(WebAuthenticator *)authenticator viewController:(UIViewController *)viewController {
    [self startAuthFlow:authenticator viewController:viewController];
}

- (void)setPresentationWindow:(UIWindow *)window {
    _presentationWindow = window;
}

- (void)beginAuthentication:(WebAuthenticator *)authenticator viewController:(UIViewController *)viewController {
    @try {
        if (controller) {
            [controller dismissViewControllerAnimated:NO completion:nil];
            controller = nil;
        }

        NSURL *authUrl = authenticator.initialUrl;
        controllerRedirectUrl = authenticator.redirectUrl;
        NSLog(@"[simple_auth] Starting auth with final URL: %@", authUrl.absoluteString);

        if (@available(iOS 9.0, *)) {
            controller = [[SFSafariViewController alloc] initWithURL:authUrl entersReaderIfAvailable:NO];
            controller.delegate = self;

            if (@available(iOS 13.0, *)) {
                controller.modalPresentationStyle = UIModalPresentationFullScreen;
                controller.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
            }

            [viewController presentViewController:controller animated:YES completion:^{
                NSLog(@"[simple_auth] Safari VC presented successfully (no delay)");
            }];
            return;
        }

        if (@available(iOS 10.0, *)) {
            [[UIApplication sharedApplication] openURL:authUrl options:@{} completionHandler:^(BOOL success) {
                if (!success) [authenticator failed:@"Failed to open Safari"];
            }];
        } else {
            BOOL opened = [[UIApplication sharedApplication] openURL:authUrl];
            if (!opened) [authenticator failed:@"Failed to open Safari"];
        }
    } @catch (NSException *ex) {
        [authenticator failed:ex.reason];
        [self resetAuthState];
    }
}

#pragma mark - SFSafariViewControllerDelegate
- (void)safariViewControllerDidFinish:(SFSafariViewController *)ctrl {
    if (controller != ctrl) return;
    NSLog(@"[simple_auth] Safari VC closed by user");
    if (_currentAuthenticator) {
        [_currentAuthenticator cancel];
    }
    [self resetAuthState];
}

- (BOOL)resumeAuth:(NSURL *)url {
    if (!url || ![_capturedCallbackURL.scheme isEqualToString:kCorrectGoogleScheme]) {
        [self resetAuthState];
        return NO;
    }

    _capturedCallbackURL = url;
    [self handleCallbackURL];
    return YES;
}

- (void)dismissController {
    if (controller && controller.presentingViewController) {
        [controller dismissViewControllerAnimated:YES completion:^{
            NSLog(@"[simple_auth] Safari VC dismissed");
        }];
        controller = nil;
        controllerRedirectUrl = nil;
    }
}

- (void)resetAuthState {
    _currentAuthenticator = nil;
    _capturedCallbackURL = nil;
    _isWaitingForCallback = NO;
    _presentationWindow = nil;
    [self dismissController];
    [SFSafariAuthenticator.authenticators removeAllObjects];
    dispatch_source_set_timer(_callbackTimeoutTimer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
}

+ (BOOL)verifyHasScheme:(NSString *)scheme {
    return YES;
}

+ (NSArray *)getUrlSchemes {
    NSMutableArray *returnArray = [[NSMutableArray alloc] init];
    [returnArray addObject:kCorrectGoogleScheme];
    return returnArray;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    if (_callbackTimeoutTimer) {
        dispatch_source_cancel(_callbackTimeoutTimer);
        _callbackTimeoutTimer = nil;
    }
    [self resetAuthState];
}

@end