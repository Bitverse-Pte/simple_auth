#import "WebAuthenticator.h"
#import <AuthenticationServices/AuthenticationServices.h>
#import <UIKit/UIKit.h>
#import <Flutter/Flutter.h>

@interface WebAuthenticator()
@property(nonatomic, strong) ASWebAuthenticationSession *session;
@end

@implementation WebAuthenticator

- (id)initFromDictionary:(NSDictionary *)data_ {
    self = [super init];
    if (self) {
        NSLog(@"[SimpleAuth] WebAuthenticator created ✅");
        self.identifier = [data_ valueForKey:@"identifier"];
        self.allowsCancel = [[data_ valueForKey:@"allowsCancel"] boolValue];
        self.useEmbeddedBrowser = [[data_ valueForKey:@"useEmbeddedBrowser"] boolValue];
        self.useSSO = [[data_ valueForKey:@"useSSO"] boolValue];
        self.initialUrl = [NSURL URLWithString:[data_ valueForKey:@"initialUrl"]];
        self.redirectUrl = [NSURL URLWithString:[data_ valueForKey:@"redirectUrl"]];
        self.title = [data_ valueForKey:@"title"];
    }
    return self;
}

- (void)cancel {
    if (self.eventSink) {
        self.eventSink(@{
                               @"identifier" : self.identifier ?: @"",
                               @"url" : @"canceled"
                       });
    }
    // 取消会话
    if (self.session) {
        [self.session cancel];
        self.session = nil;
    }
}

- (void)foundToken {
    self.isCompleted = YES;
    if (self.onTokenFound) {
        self.onTokenFound();
    }
    // 清理会话
    self.session = nil;
}

- (void)failed:(NSString *)error {
    if (self.eventSink) {
        self.eventSink(@{
                               @"identifier" : self.identifier ?: @"",
                               @"url" : @"error",
                               @"description": error ?: @"Unknown error",
                               @"forceComplete" : @"true"
                       });
    }
    // 清理会话
    self.session = nil;
}

#pragma mark - 处理回调 URL

- (void)checkUrl:(NSURL *)url forceComplete:(BOOL)force {
    if (!url) {
        [self failed:@"Invalid URL"];
        return;
    }

    dispatch_async(dispatch_get_main_queue(), ^{
        NSString *callbackScheme = self.redirectUrl.scheme;
        if (!callbackScheme || callbackScheme.length == 0) {
            [self failed:@"Missing redirect URL scheme"];
            return;
        }

        NSLog(@"[SimpleAuth] Handling callback URL: %@", url.absoluteString);

        // 直接通过 eventSink 传递 URL 给 Flutter 层处理
        if (self.eventSink) {
            self.eventSink(@{
                           @"identifier" : self.identifier ?: @"",
                           @"url" : url.absoluteString ?: @"",
                           @"forceComplete" : force ? @"true" : @"false"
                   });
        }

        // 如果是强制完成，清理资源
        if (force) {
            self.session = nil;
        }
    });
}

@end