#import "SafariBridge.h"

#import <AppKit/AppKit.h>
#import <ScriptingBridge/ScriptingBridge.h>

// Hand-declared bindings for Safari, covering only the members this server sends.
//
// `sdef /Applications/Safari.app | sdp -fh` generates a full header for the whole
// dictionary; declaring the handful of members actually used is smaller and auditable.
// Every selector here was checked against Safari's scripting dictionary — confirm before
// adding one:
//
//     sdef /Applications/Safari.app | grep 'name="text"'
//
// `doJavaScript:in:` was confirmed the same way, against the generated header itself
// (`sdp -fh`), because the command's Objective-C shape is not obvious from the sdef XML
// alone: it is declared once, on the class-extension shared by every scriptable object,
// with the target as an explicit second argument rather than as an implicit receiver.
//
// Scripting Bridge camel-cases dictionary names: `current tab` becomes `currentTab`, and
// the command `add reading list item ... and preview text ... with title ...` becomes
// `addReadingListItem:andPreviewText:withTitle:`.
//
// One member is deliberately absent: `email contents`, which sends mail on the owner's
// behalf. Nothing else is declared "in case it is useful later" — every member here is one
// this server sends.

/// `close` takes a save option even for a tab, which never has one. Only the four-char
/// code for "no" is declared, because it is the only one this server passes.
typedef NS_ENUM(unsigned int, SafariSaveOptions) {
    SafariSaveOptionsNo = 'no  ',
};

@protocol SafariTab <NSObject>
@property (copy, readonly) NSString *name;
@property (copy) NSString *URL;
/// The tab's position from the left, counted from 1. `sdp -fh` declares it an NSNumber.
@property (copy, readonly) NSNumber *index;
/// The page as rendered — what the tab is displaying, not what the network would return.
@property (copy, readonly) NSString *text;
@property (copy, readonly) NSString *source;
- (void)closeSaving:(SafariSaveOptions)saving savingIn:(nullable NSURL *)savingIn;
@end

@protocol SafariWindow <NSObject>
@property (readonly) NSInteger id;
@property (copy, readonly) NSString *name;
@property (readonly) SBElementArray<id<SafariTab>> *tabs;
@property (copy) id<SafariTab> currentTab;
@end

@protocol SafariDocument <NSObject>
@property (copy) NSString *URL;
@end

@protocol SafariApplication <NSObject>
@property (readonly) SBElementArray<id<SafariWindow>> *windows;
@property (readonly) SBElementArray<id<SafariDocument>> *documents;
- (void)addReadingListItem:(NSString *)item
            andPreviewText:(nullable NSString *)previewText
                 withTitle:(nullable NSString *)title;
/// `do JavaScript "<script>" in <target>` — declared on the application because that is
/// where `sdp -fh` puts it, with the tab or document as an explicit target rather than an
/// implicit receiver. Returns whatever the script evaluates to.
- (nullable id)doJavaScript:(NSString *)script in:(nullable id)target;
@end

NSString *const SafariBridgeErrorDomain = @"codes.eneko.apple-safari-mcp";
NSString *const SafariBridgeCurrentURLKey = @"SafariBridgeCurrentURL";
NSString *const SafariBridgeEventErrorNumberKey = @"SafariBridgeEventErrorNumber";
static NSString *const SafariBundleIdentifier = @"com.apple.Safari";

/// The application's delegate for the length of one bridge call. Scripting Bridge sends
/// it every event that came back as an error (`SBApplicationDelegate`); without a
/// delegate it would raise instead. The first failure is kept, because it is the one that
/// explains every empty value read after it.
@interface SafariBridgeEventRecorder : NSObject <SBApplicationDelegate>
@property (nullable, strong) NSError *failure;
@end

@implementation SafariBridgeEventRecorder
- (nullable id)eventDidFail:(const AppleEvent *)event withError:(NSError *)error {
    if (!self.failure) self.failure = error;
    return nil;
}
@end

typedef id _Nullable (^SafariBridgeWork)(SBApplication<SafariApplication> *application,
                                         NSError **error);

@implementation SafariBridge

#pragma mark - Plumbing

+ (BOOL)isSafariRunning {
    return [NSRunningApplication
               runningApplicationsWithBundleIdentifier:SafariBundleIdentifier].count > 0;
}

+ (NSError *)errorWithCode:(SafariBridgeError)code message:(NSString *)message {
    return [NSError errorWithDomain:SafariBridgeErrorDomain
                               code:code
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

/// A failed Apple event as this bridge's error, carrying the event's error number. The
/// keys are the ones `SBApplicationDelegate` documents for the error it is handed.
+ (NSError *)errorForEventFailure:(NSError *)failure {
    id number = failure.userInfo[@"ErrorNumber"];
    NSNumber *errorNumber = [number isKindOfClass:[NSNumber class]] ? number : @(failure.code);
    id text = failure.userInfo[@"ErrorString"] ?: failure.userInfo[@"ErrorBriefMessage"];
    NSString *message = [text isKindOfClass:[NSString class]] ? text : failure.localizedDescription;
    return [NSError errorWithDomain:SafariBridgeErrorDomain
                               code:SafariBridgeErrorEventFailed
                           userInfo:@{
                               NSLocalizedDescriptionKey: message ?: @"An Apple event failed.",
                               SafariBridgeEventErrorNumberKey: errorNumber,
                           }];
}

/// `lastError` of the object that sent the last event, as this bridge's error, or nil.
+ (nullable NSError *)failureOf:(id)object {
    NSError *failure = [(SBObject *)object lastError];
    return failure ? [self errorForEventFailure:failure] : nil;
}

/// The application object, or nil with `error` set. Casting to the protocol is a
/// compile-time annotation in Objective-C: no runtime check, no metadata symbol, and so
/// none of the trouble the same line causes in Swift.
+ (nullable SBApplication<SafariApplication> *)applicationWithError:(NSError **)error {
    if (!self.isSafariRunning) {
        if (error) {
            *error = [self errorWithCode:SafariBridgeErrorSafariNotRunning
                                 message:@"Safari is not running."];
        }
        return nil;
    }
    SBApplication *application =
        [SBApplication applicationWithBundleIdentifier:SafariBundleIdentifier];
    if (!application) {
        if (error) {
            *error = [self errorWithCode:SafariBridgeErrorNotReachable
                                 message:@"Safari could not be reached."];
        }
        return nil;
    }
    application.timeout = SafariBridgeEventTimeoutSeconds * 60;
    // No launch flag is set to keep Safari from starting, because none exists: the guard
    // is the isSafariRunning check above. Launching an app on the owner's behalf is a
    // side effect they did not ask for, and Scripting Bridge offers no way to forbid it.
    return (SBApplication<SafariApplication> *)application;
}

/// Runs `work` against Safari and turns every way an event can fail into `error`.
///
/// Under one lock, because `applicationWithBundleIdentifier:` hands out a shared instance
/// and the recorder is set as its delegate for this call alone. An event failure the
/// recorder saw outranks whatever `work` concluded from the empty values that followed it.
+ (nullable id)performWithError:(NSError **)error work:(NS_NOESCAPE SafariBridgeWork)work {
    @synchronized(self) {
        SBApplication<SafariApplication> *application = [self applicationWithError:error];
        if (!application) return nil;

        SafariBridgeEventRecorder *recorder = [SafariBridgeEventRecorder new];
        application.delegate = recorder;
        id result = nil;
        NSError *workError = nil;
        @try {
            result = work(application, &workError);
        } @catch (NSException *exception) {
            result = nil;
            workError = [self
                errorWithCode:SafariBridgeErrorEventFailed
                      message:[NSString stringWithFormat:@"%@: %@", exception.name,
                                                          exception.reason ?: @"(no reason given)"]];
        } @finally {
            application.delegate = nil;
        }

        // A refusal of `do JavaScript` is already this command's own error, and says more
        // than the failed event behind it.
        BOOL workErrorIsSpecific = workError.code == SafariBridgeErrorJavaScriptRefused;
        NSError *failure = recorder.failure && !workErrorIsSpecific
            ? [self errorForEventFailure:recorder.failure] : workError;
        if (failure || !result) {
            if (error) {
                *error = failure ?: [self errorWithCode:SafariBridgeErrorEventFailed
                                                message:@"Safari returned nothing."];
            }
            return nil;
        }
        return result;
    }
}

/// The window with that id, or nil. The windows are materialised before being walked.
+ (nullable id<SafariWindow>)windowWithIdentifier:(NSInteger)identifier
                                    inApplication:(SBApplication<SafariApplication> *)application {
    for (id<SafariWindow> window in [application.windows get]) {
        if (window.id == identifier) return window;
    }
    return nil;
}

/// The tab at a 1-based position from the left, or nil with `error` set.
///
/// The element array is materialised with `get` before indexing: `objectAtIndex:` on a
/// live `SBElementArray` raises on an out-of-range position instead of returning nil, and
/// an id minted before a tab was closed is exactly the out-of-range case this has to
/// survive.
+ (nullable id<SafariTab>)tabAtIndex:(NSInteger)index
                      inWindowNumber:(NSInteger)windowIdentifier
                       ofApplication:(SBApplication<SafariApplication> *)application
                               error:(NSError **)error {
    id<SafariWindow> window = [self windowWithIdentifier:windowIdentifier
                                           inApplication:application];
    if (!window) {
        *error = [self errorWithCode:SafariBridgeErrorWindowNotFound
                             message:[NSString stringWithFormat:
                                                   @"Safari has no window with id %ld.",
                                                   (long)windowIdentifier]];
        return nil;
    }
    NSArray<id<SafariTab>> *tabs = [window.tabs get];
    if (index < 1 || index > (NSInteger)tabs.count) {
        *error = [self errorWithCode:SafariBridgeErrorTabNotFound
                             message:[NSString stringWithFormat:
                                                   @"That window has no tab at position %ld.",
                                                   (long)index]];
        return nil;
    }
    return tabs[index - 1];
}

/// The tab, after `matches` has accepted the URL read from this same tab object.
+ (nullable id<SafariTab>)matchingTabAtIndex:(NSInteger)index
                              inWindowNumber:(NSInteger)windowIdentifier
                               ofApplication:(SBApplication<SafariApplication> *)application
                                    matching:(NS_NOESCAPE SafariBridgeURLCheck)matches
                                       error:(NSError **)error {
    id<SafariTab> tab = [self tabAtIndex:index
                          inWindowNumber:windowIdentifier
                           ofApplication:application
                                   error:error];
    if (!tab) return nil;
    NSString *url = [self string:tab.URL];
    if (!matches(url)) {
        *error = [NSError errorWithDomain:SafariBridgeErrorDomain
                                     code:SafariBridgeErrorTabChanged
                                 userInfo:@{
                                     NSLocalizedDescriptionKey:
                                         @"The tab at that position shows another page.",
                                     SafariBridgeCurrentURLKey: url,
                                 }];
        return nil;
    }
    return tab;
}

/// A property value as text. Safari answers `missing value` for a title or URL a tab does
/// not have yet, which arrives as nil or NSNull; that is an empty string, not a failure,
/// because a failed event is caught by the recorder instead.
+ (NSString *)string:(nullable id)value {
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

#pragma mark - Reads

+ (nullable NSArray<NSDictionary<NSString *, id> *> *)windowsWithError:(NSError **)error {
    return [self performWithError:error work:^id(SBApplication<SafariApplication> *application,
                                                 NSError **workError) {
        NSMutableArray<NSDictionary<NSString *, id> *> *results = [NSMutableArray array];
        for (id<SafariWindow> window in [application.windows get]) {
            // One event per property for every tab of the window, rather than two per tab.
            SBElementArray<id<SafariTab>> *tabs = window.tabs;
            NSArray *names = [tabs arrayByApplyingSelector:@selector(name)];
            NSArray *urls = [tabs arrayByApplyingSelector:@selector(URL)];
            // A window with no tabs is not a browser window — the downloads panel, a
            // bookmarks editor — and has nothing to report.
            if (names.count == 0) continue;
            if (urls.count != names.count) {
                *workError = [self errorWithCode:SafariBridgeErrorEventFailed
                                         message:@"The tabs of a window changed while they were being read."];
                return nil;
            }

            NSMutableArray<NSDictionary<NSString *, id> *> *entries = [NSMutableArray array];
            for (NSUInteger position = 0; position < names.count; position++) {
                [entries addObject:@{
                    @"index": @(position + 1),
                    @"name": [self string:names[position]],
                    @"url": [self string:urls[position]],
                }];
            }
            [results addObject:@{
                @"id": @(window.id),
                @"name": [self string:window.name],
                @"currentTabIndex": @(window.currentTab.index.integerValue),
                @"tabs": entries,
            }];
        }
        return results;
    }];
}

+ (nullable NSDictionary<NSString *, id> *)tabAtIndex:(NSInteger)index
                                             inWindow:(NSInteger)windowIdentifier
                                          includeText:(BOOL)includeText
                                        includeSource:(BOOL)includeSource
                                             matching:(NS_NOESCAPE SafariBridgeURLCheck)matches
                                                error:(NSError **)error {
    return [self performWithError:error work:^id(SBApplication<SafariApplication> *application,
                                                 NSError **workError) {
        id<SafariTab> tab = [self matchingTabAtIndex:index
                                      inWindowNumber:windowIdentifier
                                       ofApplication:application
                                            matching:matches
                                               error:workError];
        if (!tab) return nil;

        NSMutableDictionary<NSString *, id> *result = [NSMutableDictionary dictionary];
        result[@"name"] = [self string:tab.name];
        result[@"url"] = [self string:tab.URL];
        // Read last, and only when asked. Both properties pull the whole page across the
        // Apple event boundary, which is the expensive part of every call in this file.
        // A page with no text answers an empty string; nil is a read that failed.
        if (includeText) {
            id text = tab.text;
            if (![text isKindOfClass:[NSString class]]) {
                *workError = [self errorWithCode:SafariBridgeErrorEventFailed
                                         message:@"Safari returned no text for that tab."];
                return nil;
            }
            result[@"text"] = text;
        }
        if (includeSource) {
            id source = tab.source;
            if (![source isKindOfClass:[NSString class]]) {
                *workError = [self errorWithCode:SafariBridgeErrorEventFailed
                                         message:@"Safari returned no source for that tab."];
                return nil;
            }
            result[@"source"] = source;
        }
        return result;
    }];
}

#pragma mark - Writes

+ (nullable NSDictionary<NSString *, id> *)openURL:(NSString *)url error:(NSError **)error {
    return [self performWithError:error work:^id(SBApplication<SafariApplication> *application,
                                                 NSError **workError) {
        id<SafariWindow> window = [application.windows get].firstObject;
        if (window && [window.tabs get].count > 0) {
            Class tabClass = [application classForScriptingClass:@"tab"];
            id<SafariTab> tab = [[tabClass alloc] initWithProperties:@{@"URL": url}];
            if (!tab) {
                *workError = [self errorWithCode:SafariBridgeErrorOpenRefused
                                         message:@"Safari would not create the tab."];
                return nil;
            }
            [window.tabs addObject:tab];

            // Scripting Bridge: an object "is not viable in the application until it has
            // been added to its container. Consequently, you cannot set or access its
            // properties until it's been added." The URL is passed at creation because
            // that is the dictionary's own idiom, and set again only if it did not take.
            NSArray<id<SafariTab>> *tabs = [window.tabs get];
            id<SafariTab> created = tabs.lastObject;
            if ([self string:created.URL].length == 0) created.URL = url;
            NSError *failure = [self failureOf:created];
            if (failure) {
                *workError = failure;
                return nil;
            }
            return @{
                @"windowId": @(window.id),
                @"index": @((NSInteger)tabs.count),
                @"name": [self string:created.name],
                @"url": [self string:created.URL].length > 0 ? created.URL : url,
            };
        }

        // Safari is running with no browser window — after the last one is closed, or
        // while only a downloads panel is open. A new document is the dictionary's way to
        // make one; it is still not a launch, because Safari is already running.
        Class documentClass = [application classForScriptingClass:@"document"];
        id<SafariDocument> document = [[documentClass alloc] initWithProperties:@{@"URL": url}];
        if (!document) {
            *workError = [self errorWithCode:SafariBridgeErrorOpenRefused
                                     message:@"Safari would not open a new window."];
            return nil;
        }
        [application.documents addObject:document];

        id<SafariWindow> opened = [application.windows get].firstObject;
        if (!opened) {
            *workError = [self errorWithCode:SafariBridgeErrorOpenRefused
                                     message:@"Safari opened nothing that can be addressed."];
            return nil;
        }
        id<SafariTab> current = opened.currentTab;
        return @{
            @"windowId": @(opened.id),
            @"index": @(current.index.integerValue > 0 ? current.index.integerValue : 1),
            @"name": [self string:current.name],
            @"url": [self string:current.URL].length > 0 ? current.URL : url,
        };
    }];
}

+ (nullable NSDictionary<NSString *, id> *)closeTabAtIndex:(NSInteger)index
                                                  inWindow:(NSInteger)windowIdentifier
                                                  matching:(NS_NOESCAPE SafariBridgeURLCheck)matches
                                                     error:(NSError **)error {
    return [self performWithError:error work:^id(SBApplication<SafariApplication> *application,
                                                 NSError **workError) {
        id<SafariTab> tab = [self matchingTabAtIndex:index
                                      inWindowNumber:windowIdentifier
                                       ofApplication:application
                                            matching:matches
                                               error:workError];
        if (!tab) return nil;

        // Read before closing: a closed tab is no longer there to be asked, and the
        // receipt should name what actually disappeared.
        NSDictionary<NSString *, id> *closed = @{
            @"name": [self string:tab.name],
            @"url": [self string:tab.URL],
        };
        [tab closeSaving:SafariSaveOptionsNo savingIn:nil];
        NSError *failure = [self failureOf:tab];
        if (failure) {
            *workError = failure;
            return nil;
        }
        return closed;
    }];
}

+ (BOOL)addReadingListItem:(NSString *)url
                     title:(nullable NSString *)title
               previewText:(nullable NSString *)previewText
                     error:(NSError **)error {
    id done = [self performWithError:error work:^id(SBApplication<SafariApplication> *application,
                                                    NSError **workError) {
        // Typed parameters, never text spliced into a script. There is no script source
        // here to splice into, which is the injection guarantee Scripting Bridge buys.
        [application addReadingListItem:url andPreviewText:previewText withTitle:title];
        NSError *failure = [self failureOf:application];
        if (failure) {
            *workError = failure;
            return nil;
        }
        return @YES;
    }];
    return done != nil;
}

+ (nullable id)runJavaScript:(NSString *)script
                inTabAtIndex:(NSInteger)index
                    inWindow:(NSInteger)windowIdentifier
                    matching:(NS_NOESCAPE SafariBridgeURLCheck)matches
                       error:(NSError **)error {
    return [self performWithError:error work:^id(SBApplication<SafariApplication> *application,
                                                 NSError **workError) {
        id<SafariTab> tab = [self matchingTabAtIndex:index
                                      inWindowNumber:windowIdentifier
                                       ofApplication:application
                                            matching:matches
                                               error:workError];
        if (!tab) return nil;

        // Scripting Bridge can raise an NSException instead of reporting the failure —
        // seen for `do JavaScript` specifically. `performWithError:work:` catches that, but
        // a raise from this one command is a refusal of the command, and is reported as
        // one rather than as a generic failed event.
        SafariBridgeEventRecorder *recorder = (SafariBridgeEventRecorder *)((SBApplication *)application).delegate;
        id result = nil;
        @try {
            result = [application doJavaScript:script in:(id)tab];
        } @catch (NSException *exception) {
            *workError = [self
                errorWithCode:SafariBridgeErrorJavaScriptRefused
                      message:[NSString stringWithFormat:@"%@: %@", exception.name,
                                                          exception.reason ?: @"(no reason given)"]];
            return nil;
        }

        // `do JavaScript` is a command sent by the application, so its failure reaches the
        // recorder and the application's `lastError`. A failed read before it ends the call
        // at the tab or URL check above, so a failure recorded by now is this command's. The one
        // cause on record is Safari's own "Allow JavaScript from Apple Events" developer
        // setting being off.
        NSError *failure = recorder.failure ?: [(SBApplication *)application lastError];
        if (failure) {
            *workError = [self errorWithCode:SafariBridgeErrorJavaScriptRefused
                                     message:failure.localizedDescription];
            return nil;
        }

        // A script whose completion value is `undefined` (the literal script `undefined`
        // reproduces it) comes back as a bare nil, with no error: an ordinary, successful
        // outcome. It must not cross into Swift as nil, because Swift's bridging of the
        // `NSError **` convention treats any nil return as a failed call. `NSNull` stands
        // in for it; `render(_:)` in BridgeSafariStore.swift shows it as "(no value)".
        //
        // The trade-off: every refusal on record (the developer setting being off, a
        // script's own exception) sets `lastError` or raises, both handled above, so this
        // line is only known to be reached for a genuine `undefined`. If
        // `safari_run_javascript` reports "(no value)" for a script that plainly returns
        // something, this is the first place to look.
        if (!result) return [NSNull null];

        // Guard the Objective-C/Swift boundary itself: only the classes `do JavaScript` is
        // documented to hand back are let through unchanged. Anything else crosses as its
        // `-description` rather than as an unexamined `id` Swift has never been asked to
        // bridge from this call.
        if (![result isKindOfClass:[NSString class]] && ![result isKindOfClass:[NSNumber class]]
            && ![result isKindOfClass:[NSArray class]]
            && ![result isKindOfClass:[NSDictionary class]]
            && ![result isKindOfClass:[NSNull class]]) {
            return [result description];
        }
        return result;
    }];
}

@end
