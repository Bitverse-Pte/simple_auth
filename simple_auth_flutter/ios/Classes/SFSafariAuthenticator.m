//
//  SFSafariAuthenticator.m
//  Pods-Runner
//
//  Created by James Clancey on 6/6/18.
//  Updated by Johnny on 11/28/25.
//

#import "SFSafariAuthenticator.h"

@implementation SFSafariAuthenticator

+ (SFSafariAuthenticator *)shared {
    static dispatch_once_t once;
    static SFSafariAuthenticator *sharedObj;
    dispatch_once(&once, ^{
        sharedObj = [[self alloc] init];
    });
    return sharedObj;
}

+ (NSMutableDictionary *)authenticators {
    static dispatch_once_t once;
    static NSMutableDictionary *obj;
    dispatch_once(&once, ^{
        obj = [[NSMutableDictionary alloc] init];
    });
    return obj;
}

#pragma mark - 获取当前 Window（iOS17/18 必须使用）
+ (UIWindow *)currentWindow {
    NSSet *scenes = UIApplication.sharedApplication.connectedScenes;
    for (UIScene *scene in scenes) {
        if (scene.activationState == UISceneActivationStateForegroundActive &&
            [scene isKindOfClass:[UIWindowScene class]]) {

            UIWindowScene *windowScene = (UIWindowScene *)scene;
            for (UIWindow *w in windowScene.windows) {
                if (w.isKeyWindow) {
                    return w;
                }
            }
        }
    }
    return UIApplication.sharedApplication.delegate.window;
}

#pragma mark - 展示认证
+ (void)presentAuthenticator:(WebAuthenticator *)auth {
    dispatch_async(dispatch_get_main_queue(), ^{

        [SFSafariAuthenticator.authenticators setObject:auth
                                                 forKey:auth.redirectUrl.scheme];

        UIWindow *window = [SFSafariAuthenticator currentWindow];
        UIViewController *root = window.rootViewController;

        if (root == nil) {
            NSLog(@"[SFSafariAuth] ⚠ 无 rootViewController");
            return;
        }

        // 直接使用真实 Safari 浏览器
        NSURL *url = auth.initialUrl;

        NSLog(@"[SFSafariAuth] 打开 Safari: %@", url.absoluteString);

        if (@available(iOS 10.0, *)) {
        [[UIApplication sharedApplication] openURL:url
                                           options:@{}
                                 completionHandler:^(BOOL success) {
                                     if (!success) {
                                         [auth failed:@"无法打开 Safari 浏览器"];
                                     }
                                 }];
    } else {
        BOOL ok = [[UIApplication sharedApplication] openURL:url];
        if (!ok) {
            [auth failed:@"无法打开 Safari 浏览器"];
        }
    }
    });
}

#pragma mark - 处理回调
- (BOOL)resumeAuth:(NSURL *)url {
    NSString *scheme = url.scheme;
    id obj = [SFSafariAuthenticator.authenticators objectForKey:scheme];

    if (![obj isKindOfClass:[WebAuthenticator class]]) {
        return NO;
    }

    WebAuthenticator *auth = (WebAuthenticator *)obj;

    NSLog(@"[SFSafariAuth] 收到回调 URL: %@", url.absoluteString);

    [auth checkUrl:url forceComplete:YES];
    [SFSafariAuthenticator.authenticators removeObjectForKey:scheme];

    return YES;
}

@end
