#import "SimpleAuthFlutterPlugin.h"
#import "WebAuthenticator.h"
#import <Foundation/Foundation.h>
#import "SFSafariAuthenticator.h"
#import "AuthStorage.h"

@interface SimpleAuthFlutterPlugin () <FlutterStreamHandler>
@property (nonatomic, strong) NSMutableDictionary<NSString *, WebAuthenticator *> *authenticators;
@property (nonatomic, copy) FlutterEventSink eventSink;
@end

@implementation SimpleAuthFlutterPlugin

#pragma mark - Flutter Plugin registration

+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar>*)registrar {
    // 注册 Method Channel
    FlutterMethodChannel *channel = [FlutterMethodChannel
            methodChannelWithName:@"simple_auth_flutter/showAuthenticator"
                  binaryMessenger:[registrar messenger]];

    SimpleAuthFlutterPlugin *instance = [[SimpleAuthFlutterPlugin alloc] init];
    [registrar addMethodCallDelegate:instance channel:channel];

    NSLog(@"[SimpleAuth] Registered plugin on iOS ✅");

    // 注册 Event Channel
    FlutterEventChannel *eventChannel =
            [FlutterEventChannel eventChannelWithName:@"simple_auth_flutter/urlChanged"
                                      binaryMessenger:[registrar messenger]];
    [eventChannel setStreamHandler:instance];
}

#pragma mark - URL Scheme 回调处理

+ (BOOL)checkUrl:(NSURL *)url {
    if (!url) return NO;
    NSLog(@"[SimpleAuth] Received checkUrl: %@", url.absoluteString);
    return [SFSafariAuthenticator.shared resumeAuth:url];
}

#pragma mark - MethodChannel 调用分发

- (void)handleMethodCall:(FlutterMethodCall*)call result:(FlutterResult)result {
    if ([@"showAuthenticator" isEqualToString:call.method]) {
        NSDictionary *args = call.arguments;
        if (!args || ![args isKindOfClass:[NSDictionary class]]) {
            result([FlutterError errorWithCode:@"invalid_args" message:@"Arguments missing" details:nil]);
            return;
        }

        WebAuthenticator *authenticator = [[WebAuthenticator alloc] initFromDictionary:args];
        authenticator.eventSink = self.eventSink;

        if (!authenticator.identifier) {
            NSLog(@"[SimpleAuth][WARN] Authenticator identifier is nil");
            result([FlutterError errorWithCode:@"invalid_authenticator" message:@"Missing identifier" details:nil]);
            return;
        }

        if (!self.authenticators) {
            self.authenticators = [NSMutableDictionary dictionary];
        }
        self.authenticators[authenticator.identifier] = authenticator;

        NSLog(@"[SimpleAuth] Showing authenticator with id=%@, url=%@", authenticator.identifier, authenticator.initialUrl);

        dispatch_async(dispatch_get_main_queue(), ^{
            [SFSafariAuthenticator presentAuthenticator:authenticator];
        });

        result(@"success");
        return;
    }

    if ([@"completed" isEqualToString:call.method]) {
        NSString *identifier = call.arguments[@"identifier"];
        WebAuthenticator *auth = self.authenticators[identifier];
        if (auth) {
            [auth foundToken];
            NSLog(@"[SimpleAuth] Authentication completed for id=%@", identifier);
            // 清理已完成的认证器
            [self.authenticators removeObjectForKey:identifier];
        }
        result(@"success");
        return;
    }

    if ([@"saveKey" isEqualToString:call.method]) {
        NSDictionary *args = call.arguments;
        NSString *key = args[@"key"];
        NSString *value = args[@"value"];
        if (key && value) {
            [AuthStorage.shared saveValue:value for:key];
            NSLog(@"[SimpleAuth] Saved key %@ successfully", key);
            result(@"success");
        } else {
            result([FlutterError errorWithCode:@"invalid_args" message:@"Missing key or value" details:nil]);
        }
        return;
    }

    if ([@"getValue" isEqualToString:call.method]) {
        NSDictionary *args = call.arguments;
        NSString *key = args[@"key"];
        NSString *val = [AuthStorage.shared getValueForKey:key];
        result(val ?: @"");
        return;
    }

    if ([@"getPlatformVersion" isEqualToString:call.method]) {
        result([@"iOS " stringByAppendingString:[[UIDevice currentDevice] systemVersion]]);
        return;
    }

    result(FlutterMethodNotImplemented);
}

#pragma mark - FlutterStreamHandler 实现

- (FlutterError*)onListenWithArguments:(id)arguments eventSink:(FlutterEventSink)eventSink {
    self.eventSink = eventSink;
    NSLog(@"[SimpleAuth] EventSink registered");
    for (NSString *key in self.authenticators) {
        WebAuthenticator *auth = self.authenticators[key];
        auth.eventSink = eventSink;
    }
    return nil;
}

- (FlutterError*)onCancelWithArguments:(id)arguments {
    NSLog(@"[SimpleAuth] EventSink canceled");
    for (NSString *key in self.authenticators) {
        WebAuthenticator *auth = self.authenticators[key];
        auth.eventSink = nil;
    }
    self.eventSink = nil;
    // 清理所有认证器
    [self.authenticators removeAllObjects];
    return nil;
}

@end