// 系统增强 (ToneEnhance)
// 适配：iPhone 13 Pro Max / iOS 15.0.2 / Dopamine RootHide
// 功能：
//   1) 截图：无预览、无声音、无闪屏，仅震动提示
//   2) 桌面双击空白处锁屏（可单独关闭）
//   3) 锁屏界面双击空白处息屏（子开关）
//   4) 点击桌面底部翻页点区域锁屏（翻页点隐藏时也生效）

#import <UIKit/UIKit.h>
#import <AudioToolbox/AudioToolbox.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dispatch/dispatch.h>
#import <string.h>
#import <stdio.h>
#import <stdarg.h>
#import <unistd.h>

extern "C" void MSHookFunction(void *symbol, void *replace, void **result);

static NSString * const kTEPrefsDomain = @"com.chinapost.toneenhance";
static NSString * const kShotKey         = @"shotEnhance";
static NSString * const kDoubleHomeKey   = @"doubleTapLockHome";
static NSString * const kDoubleLockKey   = @"doubleTapLockScreen";
static NSString * const kPageDotKey      = @"pageDotTapLock";

static void TELog(NSString *fmt, ...) {
    va_list ap;
    va_start(ap, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    FILE *f = fopen("/tmp/ToneEnhance.log", "a");
    if (f) {
        fputs(msg.UTF8String, f);
        fputc('\n', f);
        fclose(f);
    }
}

#pragma mark - 偏好读取

static BOOL TEPrefBool(NSString *key, BOOL defaultValue) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)kTEPrefsDomain);
    if (!value) return defaultValue;

    BOOL result = defaultValue;
    CFTypeID type = CFGetTypeID(value);
    if (type == CFBooleanGetTypeID()) {
        result = CFBooleanGetValue((CFBooleanRef)value);
    } else if (type == CFNumberGetTypeID()) {
        int n = 0;
        if (CFNumberGetValue((CFNumberRef)value, kCFNumberIntType, &n)) result = (n != 0);
    }
    CFRelease(value);
    return result;
}

#pragma mark - 通用工具

static BOOL TEViewClassNameContains(UIView *view, NSString *needle) {
    if (!view || needle.length == 0) return NO;
    const char *name = class_getName([view class]);
    if (!name) return NO;
    return strstr(name, needle.UTF8String) != NULL;
}

static BOOL TEClassNameContains(Class cls, const char *needle) {
    if (!cls || !needle) return NO;
    const char *name = class_getName(cls);
    return name && strstr(name, needle) != NULL;
}

static BOOL TEViewChainContainsBlocked(UIView *hit, NSArray<NSString *> *needles) {
    for (UIView *v = hit; v && [v isKindOfClass:[UIView class]]; v = v.superview) {
        for (NSString *needle in needles) {
            if (TEViewClassNameContains(v, needle)) return YES;
        }
    }
    return NO;
}

static UIView *TEFindViewInHierarchy(UIView *root, NSArray<NSString *> *needles, NSInteger depth) {
    if (!root || depth > 14) return nil;
    for (NSString *needle in needles) {
        if (TEViewClassNameContains(root, needle)) return root;
    }
    for (UIView *sub in root.subviews) {
        UIView *found = TEFindViewInHierarchy(sub, needles, depth + 1);
        if (found) return found;
    }
    return nil;
}

static NSArray<UIWindow *> *TEAllWindows(void) {
    UIApplication *app = [UIApplication sharedApplication];
    SEL windowsSel = NSSelectorFromString(@"windows");
    if ([app respondsToSelector:windowsSel]) {
        NSArray *windows = ((NSArray *(*)(id, SEL))objc_msgSend)(app, windowsSel);
        if (windows.count > 0) return windows;
    }
    NSMutableArray<UIWindow *> *result = [NSMutableArray array];
    for (UIScene *scene in app.connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            [result addObjectsFromArray:((UIWindowScene *)scene).windows];
        }
    }
    return result;
}

#pragma mark - 锁屏 / 息屏

static id TELockScreenManager(void) {
    Class cls = objc_getClass("SBLockScreenManager");
    if (!cls) return nil;
    SEL sel = NSSelectorFromString(@"sharedInstance");
    if ([cls respondsToSelector:sel]) {
        return ((id (*)(id, SEL))objc_msgSend)((id)cls, sel);
    }
    return nil;
}

static BOOL TEIsLocked(void) {
    id mgr = TELockScreenManager();
    if (!mgr) return NO;
    SEL sel = NSSelectorFromString(@"isUILocked");
    if ([mgr respondsToSelector:sel]) {
        return ((BOOL (*)(id, SEL))objc_msgSend)(mgr, sel);
    }
    return NO;
}

static void TESimulateLockButton(void) {
    UIApplication *app = [UIApplication sharedApplication];
    SEL down = NSSelectorFromString(@"_lockButtonDown:fromSource:");
    SEL up = NSSelectorFromString(@"_lockButtonUp:fromSource:");
    if ([app respondsToSelector:down] && [app respondsToSelector:up]) {
        ((void (*)(id, SEL, id, long))objc_msgSend)(app, down, nil, 1);
        ((void (*)(id, SEL, id, long))objc_msgSend)(app, up, nil, 1);
    }
}

static BOOL TEBacklightScreenIsOn(void) {
    Class cls = objc_getClass("SBBacklightController");
    if (!cls) return NO;
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    if (![cls respondsToSelector:sharedSel]) return NO;
    id controller = ((id (*)(id, SEL))objc_msgSend)((id)cls, sharedSel);
    SEL onSel = NSSelectorFromString(@"screenIsOn");
    if (controller && [controller respondsToSelector:onSel]) {
        return ((BOOL (*)(id, SEL))objc_msgSend)(controller, onSel);
    }
    return NO;
}

static void TETurnScreenOff(void);

static void TELockDevice(void) {
    UIApplication *app = [UIApplication sharedApplication];
    SEL simSel = NSSelectorFromString(@"_simulateLockButtonPress");
    if ([app respondsToSelector:simSel]) {
        TELog(@"[ToneEnhance] TELockDevice using _simulateLockButtonPress on %@ screenOnBefore=%d",
              NSStringFromClass([app class]), TEBacklightScreenIsOn());
        ((void (*)(id, SEL))objc_msgSend)(app, simSel);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            TELog(@"[ToneEnhance] after _simulateLockButtonPress locked=%d screenOn=%d",
                  TEIsLocked(), TEBacklightScreenIsOn());
        });
        return;
    }

    id mgr = TELockScreenManager();
    SEL lockSel = NSSelectorFromString(@"lockUIFromSource:withOptions:");
    BOOL responds = (mgr && [mgr respondsToSelector:lockSel]);
    TELog(@"[ToneEnhance] TELockDevice mgr=%@ responds=%d no _simulateLockButtonPress", mgr, responds);
    if (responds) {
        ((void (*)(id, SEL, long, id))objc_msgSend)(mgr, lockSel, 1, nil);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            TETurnScreenOff();
        });
        return;
    }
    TESimulateLockButton();
}

static void TEDumpInterestingMethods(Class cls, NSString *label) {
    if (!cls) {
        TELog(@"[ToneEnhance] dump %@: class nil", label);
        return;
    }
    unsigned int mcount = 0;
    Method *methods = class_copyMethodList(cls, &mcount);
    NSMutableString *out = [NSMutableString string];
    for (unsigned int i = 0; i < mcount; i++) {
        const char *name = sel_getName(method_getName(methods[i]));
        if (!name) continue;
        if (strstr(name, "creen") || strstr(name, "turn") || strstr(name, "Turn") ||
            strstr(name, "leep") || strstr(name, "ock") || strstr(name, "Lock") ||
            strstr(name, "dim") || strstr(name, "Dim") || strstr(name, "acklight") ||
            strstr(name, "hnson")) {
            [out appendFormat:@"%s ", name];
        }
    }
    if (methods) free(methods);
    TELog(@"[ToneEnhance] dump %@ (%@): %@", label, NSStringFromClass(cls), out);
}

static void TETurnScreenOff(void) {
    UIApplication *app = [UIApplication sharedApplication];
    SEL simSel = NSSelectorFromString(@"_simulateLockButtonPress");
    if ([app respondsToSelector:simSel]) {
        TELog(@"[ToneEnhance] TETurnScreenOff using _simulateLockButtonPress");
        ((void (*)(id, SEL))objc_msgSend)(app, simSel);
        return;
    }

    static BOOL dumped = NO;
    Class cls = objc_getClass("SBBacklightController");
    id controller = nil;
    if (cls) {
        SEL sharedSel = NSSelectorFromString(@"sharedInstance");
        if ([cls respondsToSelector:sharedSel]) {
            controller = ((id (*)(id, SEL))objc_msgSend)((id)cls, sharedSel);
        }
    }
    if (!dumped) {
        dumped = YES;
        TEDumpInterestingMethods(cls, @"SBBacklightController");
        TEDumpInterestingMethods(objc_getClass("SBLockScreenManager"), @"SBLockScreenManager");
        TEDumpInterestingMethods([app class], @"SpringBoardApp");
        TEDumpInterestingMethods(objc_getClass("SpringBoard"), @"SpringBoardClass");
    }
    SEL down = NSSelectorFromString(@"_lockButtonDown:fromSource:");
    SEL up = NSSelectorFromString(@"_lockButtonUp:fromSource:");
    BOOL appDown = [app respondsToSelector:down];
    BOOL appUp = [app respondsToSelector:up];
    TELog(@"[ToneEnhance] TETurnScreenOff controller=%@ appClass=%@ appDown=%d appUp=%d",
          controller, NSStringFromClass([app class]), appDown, appUp);

    if (appDown && appUp) {
        ((void (*)(id, SEL, id, long))objc_msgSend)(app, down, nil, 1);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            ((void (*)(id, SEL, id, long))objc_msgSend)(app, up, nil, 1);
        });
        return;
    }

    SEL offSel = NSSelectorFromString(@"turnOffScreen");
    if (controller && [controller respondsToSelector:offSel]) {
        ((void (*)(id, SEL))objc_msgSend)(controller, offSel);
        return;
    }
    SEL underOffSel = NSSelectorFromString(@"_turnOffScreen");
    if (controller && [controller respondsToSelector:underOffSel]) {
        ((void (*)(id, SEL))objc_msgSend)(controller, underOffSel);
        return;
    }
    SEL setOnSel = NSSelectorFromString(@"setScreenOn:");
    if (controller && [controller respondsToSelector:setOnSel]) {
        TELog(@"[ToneEnhance] call setScreenOn:NO");
        ((void (*)(id, SEL, BOOL))objc_msgSend)(controller, setOnSel, NO);
        return;
    }
    SEL underSetOnSel = NSSelectorFromString(@"_setScreenOn:");
    if (controller && [controller respondsToSelector:underSetOnSel]) {
        TELog(@"[ToneEnhance] call _setScreenOn:NO");
        ((void (*)(id, SEL, BOOL))objc_msgSend)(controller, underSetOnSel, NO);
        return;
    }
    TELog(@"[ToneEnhance] TETurnScreenOff no available selector");
}

#pragma mark - 截图反馈 / 隐藏预览

static CFAbsoluteTime gLastShotFeedback = 0;
static CFAbsoluteTime gShotWindowUntil = 0;

static void TEBeginShotWindow(NSString *why) {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now >= gShotWindowUntil) {
        TELog(@"[ToneEnhance] shot window begin (%@)", why);
    }
    gShotWindowUntil = now + 1.6;
}

static BOOL TEInShotWindow(void) __attribute__((unused));
static BOOL TEInShotWindow(void) {
    return CFAbsoluteTimeGetCurrent() < gShotWindowUntil;
}

typedef void (*TEPlaySystemSoundFunc)(SystemSoundID);
typedef void (*TEPlaySystemSoundCompletionFunc)(SystemSoundID, void (^)(void));
static TEPlaySystemSoundFunc gOrigPlaySystemSound = NULL;
static TEPlaySystemSoundFunc gOrigPlayAlertSound = NULL;
static TEPlaySystemSoundCompletionFunc gOrigPlaySystemSoundCompletion = NULL;
static TEPlaySystemSoundCompletionFunc gOrigPlayAlertSoundCompletion = NULL;

static void TEShotFeedbackOnce(void); // forward

// iOS 15.0.2 实测：系统截图的快门音由 SpringBoard 调 AudioServicesPlaySystemSound(1108) 播放
static const SystemSoundID kTEScreenshotSoundID = 1108;

static BOOL TEShouldBlockShotSound(SystemSoundID soundID, const char *fnName) {
    if (soundID != kTEScreenshotSoundID) return NO;
    if (!TEPrefBool(kShotKey, YES)) return NO;
    TELog(@"[ToneEnhance] blocked screenshot sound %s id=%u -> vibrate+hide", fnName, (unsigned int)soundID);
    TEShotFeedbackOnce();
    return YES;
}

static void TEHookedPlaySystemSound(SystemSoundID soundID) {
    if (TEShouldBlockShotSound(soundID, "AudioServicesPlaySystemSound")) return;
    if (gOrigPlaySystemSound) gOrigPlaySystemSound(soundID);
}

static void TEHookedPlayAlertSound(SystemSoundID soundID) {
    if (TEShouldBlockShotSound(soundID, "AudioServicesPlayAlertSound")) return;
    if (gOrigPlayAlertSound) gOrigPlayAlertSound(soundID);
}

static void TEHookedPlaySystemSoundCompletion(SystemSoundID soundID, void (^completion)(void)) {
    if (TEShouldBlockShotSound(soundID, "AudioServicesPlaySystemSoundWithCompletion")) {
        if (completion) dispatch_async(dispatch_get_main_queue(), completion);
        return;
    }
    if (gOrigPlaySystemSoundCompletion) gOrigPlaySystemSoundCompletion(soundID, completion);
}

static void TEHookedPlayAlertSoundCompletion(SystemSoundID soundID, void (^completion)(void)) {
    if (TEShouldBlockShotSound(soundID, "AudioServicesPlayAlertSoundWithCompletion")) {
        if (completion) dispatch_async(dispatch_get_main_queue(), completion);
        return;
    }
    if (gOrigPlayAlertSoundCompletion) gOrigPlayAlertSoundCompletion(soundID, completion);
}

static void TEInstallAudioHooks(void) {
    if (!gOrigPlaySystemSound) {
        MSHookFunction((void *)&AudioServicesPlaySystemSound,
                       (void *)&TEHookedPlaySystemSound,
                       (void **)&gOrigPlaySystemSound);
        TELog(@"[ToneEnhance] audio hook system=%p", gOrigPlaySystemSound);
    }
    if (!gOrigPlayAlertSound) {
        MSHookFunction((void *)&AudioServicesPlayAlertSound,
                       (void *)&TEHookedPlayAlertSound,
                       (void **)&gOrigPlayAlertSound);
        TELog(@"[ToneEnhance] audio hook alert=%p", gOrigPlayAlertSound);
    }
    if (!gOrigPlaySystemSoundCompletion) {
        MSHookFunction((void *)&AudioServicesPlaySystemSoundWithCompletion,
                       (void *)&TEHookedPlaySystemSoundCompletion,
                       (void **)&gOrigPlaySystemSoundCompletion);
        TELog(@"[ToneEnhance] audio hook systemCompletion=%p", gOrigPlaySystemSoundCompletion);
    }
    if (!gOrigPlayAlertSoundCompletion) {
        MSHookFunction((void *)&AudioServicesPlayAlertSoundWithCompletion,
                       (void *)&TEHookedPlayAlertSoundCompletion,
                       (void **)&gOrigPlayAlertSoundCompletion);
        TELog(@"[ToneEnhance] audio hook alertCompletion=%p", gOrigPlayAlertSoundCompletion);
    }
}

static void TEHideScreenshotViewsRecursive(UIView *view, NSInteger depth) {
    if (!view || depth > 12) return;

    const char *name = class_getName([view class]);
    if (name && (strstr(name, "Screenshot") || strstr(name, "ScreenShot") ||
                 strstr(name, "ScreenFlash") || strstr(name, "FlashView"))) {
        view.hidden = YES;
        view.alpha = 0.0;
        return;
    }

    for (UIView *sub in view.subviews) {
        TEHideScreenshotViewsRecursive(sub, depth + 1);
    }
}

static void TEHideScreenshotUINow(void) {
    for (UIWindow *window in TEAllWindows()) {
        const char *name = class_getName([window class]);
        if (name && (strstr(name, "Screenshot") || strstr(name, "ScreenShot") || strstr(name, "Flash"))) {
            window.hidden = YES;
            continue;
        }
        TEHideScreenshotViewsRecursive(window, 0);
    }
}

static void TEShotFeedbackOnce(void) {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - gLastShotFeedback < 0.7) return;
    gLastShotFeedback = now;
    TEBeginShotWindow(@"feedback");

    TELog(@"[ToneEnhance] TEShotFeedbackOnce vibrate+hide");
    AudioServicesPlaySystemSound(kSystemSoundID_Vibrate);

    NSArray<NSNumber *> *delays = @[@0.04, @0.12, @0.25, @0.50, @0.90];
    for (NSNumber *delay in delays) {
        int64_t when = (int64_t)([delay doubleValue] * NSEC_PER_SEC);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, when), dispatch_get_main_queue(), ^{
            TEHideScreenshotUINow();
        });
    }
}

#pragma mark - 动态 hook（按 selector 扫描 SpringBoard 内所有类）

typedef struct {
    Class cls;
    SEL sel;
    IMP imp;
} TEOrigHook;

static TEOrigHook gOrigHooks[256];
static int gOrigHookCount = 0;

static void TERecordOrigHook(Class cls, SEL sel, IMP imp) {
    if (gOrigHookCount >= 256) return;
    gOrigHooks[gOrigHookCount].cls = cls;
    gOrigHooks[gOrigHookCount].sel = sel;
    gOrigHooks[gOrigHookCount].imp = imp;
    gOrigHookCount++;
}

static IMP TEOriginalIMPFor(id self, SEL sel) {
    Class start = object_getClass(self);
    for (Class cls = start; cls; cls = class_getSuperclass(cls)) {
        for (int i = 0; i < gOrigHookCount; i++) {
            if (gOrigHooks[i].cls == cls && sel_isEqual(gOrigHooks[i].sel, sel)) {
                return gOrigHooks[i].imp;
            }
        }
    }
    return NULL;
}

static BOOL TEIsAlreadyHooked(Class cls, SEL sel) {
    for (int i = 0; i < gOrigHookCount; i++) {
        if (gOrigHooks[i].cls == cls && sel_isEqual(gOrigHooks[i].sel, sel)) return YES;
    }
    return NO;
}

static BOOL TEHookSelectorAllClasses(SEL sel, IMP replacement) {
    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return NO;
    Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
    if (!classes) return NO;
    count = objc_getClassList(classes, count);
    BOOL hooked = NO;
    NSMutableString *newClasses = [NSMutableString string];

    for (int i = 0; i < count; i++) {
        Class cls = classes[i];
        if (TEIsAlreadyHooked(cls, sel)) continue;
        unsigned int mcount = 0;
        Method *methods = class_copyMethodList(cls, &mcount);
        for (unsigned int j = 0; j < mcount; j++) {
            Method m = methods[j];
            if (sel_isEqual(method_getName(m), sel)) {
                IMP orig = method_getImplementation(m);
                TERecordOrigHook(cls, sel, orig);
                method_setImplementation(m, replacement);
                [newClasses appendFormat:@"%@ ", NSStringFromClass(cls)];
                hooked = YES;
                break;
            }
        }
        if (methods) free(methods);
    }

    free(classes);
    if (hooked) TELog(@"[ToneEnhance] hooked %@ on: %@", NSStringFromSelector(sel), newClasses);
    return hooked;
}

static void TEPlayScreenshotSoundHook(id self, SEL _cmd) {
    if (TEPrefBool(kShotKey, YES)) {
        TEShotFeedbackOnce();
        return;
    }
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
}

static void TEFlashWhiteHook(id self, SEL _cmd, id completion) {
    if (TEPrefBool(kShotKey, YES)) {
        TEBeginShotWindow(@"flashWhite");
        TEShotFeedbackOnce();
        TELog(@"[ToneEnhance] flashWhite blocked");
        return;
    }
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, completion);
}

static void TEFlashColorHook(id self, SEL _cmd, id color, id completion) {
    if (TEPrefBool(kShotKey, YES)) {
        TEBeginShotWindow(@"flashColor");
        TEShotFeedbackOnce();
        TELog(@"[ToneEnhance] flashColor blocked");
        return;
    }
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id, id))orig)(self, _cmd, color, completion);
}

// SBScreenFlash 内部真正把闪屏窗口提到最前的方法；直接在这里拦截，覆盖所有闪屏入口
static void TEOrderFlashWindowHook(id self, SEL _cmd, id window, id color) {
    if (TEPrefBool(kShotKey, YES)) {
        TEBeginShotWindow(@"orderFlashWindow");
        TEShotFeedbackOnce();
        TELog(@"[ToneEnhance] _orderWindowFrontAndThenOut:withColor: blocked");
        return;
    }
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id, id))orig)(self, _cmd, window, color);
}

static id TETakeScreenshotHook(id self, SEL _cmd) {
    TELog(@"[ToneEnhance] takeScreenshot hook fired on %@", NSStringFromClass([self class]));
    TEBeginShotWindow(@"takeScreenshot");
    IMP orig = TEOriginalIMPFor(self, _cmd);
    id result = nil;
    if (orig) result = ((id (*)(id, SEL))orig)(self, _cmd);
    if (TEPrefBool(kShotKey, YES)) TEShotFeedbackOnce();
    return result;
}

static void TEHandleShotShortcutHook(id self, SEL _cmd, id arg) {
    TELog(@"[ToneEnhance] _handleScreenShotShortcut hook fired on %@ arg=%@", NSStringFromClass([self class]), arg);
    TEBeginShotWindow(@"_handleScreenShotShortcut");
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, arg);
    if (TEPrefBool(kShotKey, YES)) TEShotFeedbackOnce();
}

static BOOL TEHookSelectorInClass(Class cls, SEL sel, IMP replacement) {
    if (!cls || TEIsAlreadyHooked(cls, sel)) return NO;
    unsigned int mcount = 0;
    Method *methods = class_copyMethodList(cls, &mcount);
    BOOL hooked = NO;
    for (unsigned int j = 0; j < mcount; j++) {
        Method m = methods[j];
        if (sel_isEqual(method_getName(m), sel)) {
            IMP orig = method_getImplementation(m);
            TERecordOrigHook(cls, sel, orig);
            method_setImplementation(m, replacement);
            hooked = YES;
            break;
        }
    }
    if (methods) free(methods);
    if (hooked) {
        TELog(@"[ToneEnhance] hooked %@ on %@", NSStringFromSelector(sel), NSStringFromClass(cls));
    }
    return hooked;
}

static void TEHookScreenshotEntryPoints(void) {
    Class sbCls = objc_getClass("SpringBoard");
    if (!sbCls) return;
    TEHookSelectorInClass(sbCls, NSSelectorFromString(@"takeScreenshot"), (IMP)TETakeScreenshotHook);
    TEHookSelectorInClass(sbCls, NSSelectorFromString(@"_handleScreenShotShortcut:"), (IMP)TEHandleShotShortcutHook);
}

static void TEHookTakeScreenshotOnScreenshotClasses(void) {
    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return;
    Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
    if (!classes) return;
    count = objc_getClassList(classes, count);
    SEL sel = NSSelectorFromString(@"takeScreenshot");
    NSMutableString *newClasses = [NSMutableString string];

    for (int i = 0; i < count; i++) {
        Class cls = classes[i];
        if (!TEClassNameContains(cls, "Screenshot")) continue;
        if (TEIsAlreadyHooked(cls, sel)) continue;
        unsigned int mcount = 0;
        Method *methods = class_copyMethodList(cls, &mcount);
        for (unsigned int j = 0; j < mcount; j++) {
            Method m = methods[j];
            if (sel_isEqual(method_getName(m), sel)) {
                IMP orig = method_getImplementation(m);
                TERecordOrigHook(cls, sel, orig);
                method_setImplementation(m, (IMP)TETakeScreenshotHook);
                [newClasses appendFormat:@"%@ ", NSStringFromClass(cls)];
                break;
            }
        }
        if (methods) free(methods);
    }
    if (newClasses.length > 0) TELog(@"[ToneEnhance] hooked takeScreenshot on: %@", newClasses);
    free(classes);
}

static void TEDumpShotRelatedClasses(void) {
    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return;
    Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
    if (!classes) return;
    count = objc_getClassList(classes, count);
    NSMutableString *names = [NSMutableString string];

    for (int i = 0; i < count; i++) {
        Class cls = classes[i];
        const char *name = class_getName(cls);
        if (!name) continue;
        BOOL relevant = strstr(name, "Screenshot") || strstr(name, "ScreenShot") ||
                        strstr(name, "ScreenFlash") || strstr(name, "Shotter");
        if (!relevant) continue;
        [names appendFormat:@"%s ", name];

        unsigned int mcount = 0;
        Method *methods = class_copyMethodList(cls, &mcount);
        NSMutableString *mout = [NSMutableString string];
        for (unsigned int j = 0; j < mcount; j++) {
            const char *mname = sel_getName(method_getName(methods[j]));
            if (!mname) continue;
            BOOL allMethods = strstr(name, "ScreenFlash") != NULL;
            if (allMethods || strstr(mname, "ound") || strstr(mname, "lay") ||
                strstr(mname, "lash") || strstr(mname, "hoot") || strstr(mname, "hot") ||
                strstr(mname, "apture") || strstr(mname, "ave") || strstr(mname, "ake")) {
                [mout appendFormat:@"%s ", mname];
            }
        }
        if (methods) free(methods);

        unsigned int icount = 0;
        Ivar *ivars = class_copyIvarList(cls, &icount);
        NSMutableString *iout = [NSMutableString string];
        for (unsigned int j = 0; j < icount; j++) {
            const char *iname = ivar_getName(ivars[j]);
            const char *itype = ivar_getTypeEncoding(ivars[j]);
            [iout appendFormat:@"%s(%s) ", iname ?: "?", itype ?: "?"];
        }
        if (ivars) free(ivars);
        TELog(@"[ToneEnhance] SHOTCLASS %s methods=[%@] ivars=[%@]", name, mout, iout);
    }
    TELog(@"[ToneEnhance] SHOTCLASS names: %@", names);
    free(classes);
}

#pragma mark - 手势：双击锁屏 / 点击翻页点锁屏

static UIView *TEFindViewInHierarchy(UIView *root, NSArray<NSString *> *needles, NSInteger depth); // forward

static CGRect TEPageDotRegion(UIWindow *window) {
    if (!window) return CGRectZero;

    NSArray<NSString *> *pageNames = @[@"PageIndicator", @"PageControl"];
    UIView *indicator = TEFindViewInHierarchy(window, pageNames, 0);
    if (indicator && indicator.bounds.size.width > 0 && indicator.bounds.size.height > 0) {
        CGRect rect = [indicator convertRect:indicator.bounds toView:window];
        TELog(@"[ToneEnhance] pageIndicator class=%@ rect=%@", NSStringFromClass([indicator class]), NSStringFromCGRect(rect));
        if (rect.size.width > 0 && rect.size.height > 0) {
            return CGRectInset(rect, -40.0, -16.0);
        }
    }

    UIView *dock = TEFindViewInHierarchy(window, @[@"Dock"], 0);
    if (dock && dock.bounds.size.width > 0) {
        CGRect rect = [dock convertRect:dock.bounds toView:window];
        TELog(@"[ToneEnhance] dock class=%@ rect=%@", NSStringFromClass([dock class]), NSStringFromCGRect(rect));
        if (rect.origin.y > window.bounds.size.height * 0.5) {
            CGFloat w = 200.0;
            return CGRectMake(window.bounds.size.width * 0.5 - w * 0.5,
                              rect.origin.y - 44.0, w, 50.0);
        }
    }

    CGFloat w = 200.0;
    return CGRectMake(window.bounds.size.width * 0.5 - w * 0.5,
                      window.bounds.size.height - 170.0, w, 55.0);
}

static BOOL TEHitIsPageControlView(UIView *hit) {
    for (UIView *v = hit; v && [v isKindOfClass:[UIView class]]; v = v.superview) {
        if (TEViewClassNameContains(v, @"PageIndicator") ||
            TEViewClassNameContains(v, @"PageControl")) {
            return YES;
        }
    }
    return NO;
}

static BOOL TEHitIsDockOrIconOrControl(UIView *hit, BOOL allowPageIndicator) {
    if (allowPageIndicator && TEHitIsPageControlView(hit)) return NO;
    for (UIView *v = hit; v && [v isKindOfClass:[UIView class]]; v = v.superview) {
        if (TEViewClassNameContains(v, @"IconView")) return YES;
        if (TEViewClassNameContains(v, @"Dock")) return YES;
        if ([v isKindOfClass:[UIControl class]]) {
            if (allowPageIndicator &&
                (TEViewClassNameContains(v, @"PageIndicator") || TEViewClassNameContains(v, @"PageControl"))) {
                continue;
            }
            return YES;
        }
    }
    return NO;
}

static BOOL TEHitIsBlockedForDoubleTap(UIView *hit, BOOL locked) {
    if (!hit) return YES;

    NSArray<NSString *> *common = @[@"IconView", @"Dock", @"Button", @"Slider",
                                    @"Switcher", @"Spotlight", @"ControlCenter",
                                    @"NotificationCenter"];
    if (TEViewChainContainsBlocked(hit, common)) return YES;

    if (!locked) {
        NSArray<NSString *> *homeBlocked = @[@"PageIndicator", @"PageControl", @"TodayView"];
        if (TEViewChainContainsBlocked(hit, homeBlocked)) return YES;
    }

    int depth = 0;
    for (UIView *v = hit; v && [v isKindOfClass:[UIView class]] && depth < 4; v = v.superview, depth++) {
        if ([v isKindOfClass:[UIControl class]]) return YES;
        if (TEViewClassNameContains(v, @"Notification") || TEViewClassNameContains(v, @"Platter")) return YES;
    }
    return NO;
}

static NSString *TEHitChainString(UIView *hit, int maxDepth) {
    NSMutableString *c = [NSMutableString string];
    int d = 0;
    for (UIView *v = hit; v && d < maxDepth; v = v.superview, d++) {
        [c appendFormat:@"%@ > ", NSStringFromClass([v class])];
    }
    return c;
}

static CGPoint TETapPoint(UITapGestureRecognizer *recognizer, UIWindow *window) {
    CGPoint locNil = [recognizer locationInView:nil];
    CGPoint locWin = [recognizer locationInView:window];
    NSUInteger touches = recognizer.numberOfTouches;
    CGPoint locTouch = CGPointZero;
    if (touches > 0) locTouch = [recognizer locationOfTouch:0 inView:nil];
    TELog(@"[ToneEnhance] tapInfo state=%ld touches=%lu locNil=%@ locWin=%@ locTouch0=%@ win=%@",
          (long)recognizer.state, (unsigned long)touches,
          NSStringFromCGPoint(locNil), NSStringFromCGPoint(locWin), NSStringFromCGPoint(locTouch),
          NSStringFromClass([window class]));
    if (!CGPointEqualToPoint(locNil, CGPointZero)) return locNil;
    if (!CGPointEqualToPoint(locTouch, CGPointZero)) return locTouch;
    return locWin;
}

static void TEHandleDoubleTap(UITapGestureRecognizer *recognizer) {
    UIWindow *window = (UIWindow *)recognizer.view;
    if (!window) return;

    CGPoint point = TETapPoint(recognizer, window);
    UIView *hit = [window hitTest:point withEvent:nil];

    BOOL locked = TEIsLocked();
    NSString *chain = TEHitChainString(hit, 20);
    TELog(@"[ToneEnhance] doubleTap locked=%d point=%@ hitChain=%@", locked, NSStringFromCGPoint(point), chain);
    if (locked) {
        if (!TEPrefBool(kDoubleLockKey, YES)) return;
        if (TEHitIsBlockedForDoubleTap(hit, YES)) return;
        TELockDevice();
        return;
    }

    if (!TEPrefBool(kDoubleHomeKey, YES)) return;
    if (TEHitIsBlockedForDoubleTap(hit, NO)) return;
    TELockDevice();
}

static void TEHandleSingleTap(UITapGestureRecognizer *recognizer) {
    if (!TEPrefBool(kPageDotKey, YES)) return;
    if (TEIsLocked()) return;

    UIWindow *window = (UIWindow *)recognizer.view;
    if (!window) return;

    CGPoint point = TETapPoint(recognizer, window);
    CGRect region = TEPageDotRegion(window);
    BOOL inRegion = CGRectContainsPoint(region, point);
    UIView *hit = [window hitTest:point withEvent:nil];
    BOOL blocked = TEHitIsDockOrIconOrControl(hit, YES);
    TELog(@"[ToneEnhance] singleTap point=%@ region=%@ inRegion=%d hit=%@ blocked=%d hitChain=%@",
          NSStringFromCGPoint(point), NSStringFromCGRect(region), inRegion,
          NSStringFromClass([hit class]), blocked, TEHitChainString(hit, 20));
    if (!inRegion) return;
    if (blocked) return;

    TELockDevice();
}

@interface TEGestureDelegate : NSObject <UIGestureRecognizerDelegate>
@end

@implementation TEGestureDelegate

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (void)handleDoubleTap:(UITapGestureRecognizer *)recognizer {
    TEHandleDoubleTap(recognizer);
}

- (void)handleSingleTap:(UITapGestureRecognizer *)recognizer {
    TEHandleSingleTap(recognizer);
}

@end

static TEGestureDelegate *gGestureDelegate = nil;
static char kTEAttachedKey;

static void TEAttachGesturesToWindow(UIWindow *window) {
    if (!window || ![window isKindOfClass:[UIWindow class]]) return;
    if (objc_getAssociatedObject(window, &kTEAttachedKey)) return;

    CGSize screenSize = UIScreen.mainScreen.bounds.size;
    CGSize windowSize = window.bounds.size;
    if (screenSize.width > 0 && (windowSize.width < screenSize.width * 0.85 ||
                                 windowSize.height < screenSize.height * 0.85)) {
        return;
    }

    if (!gGestureDelegate) {
        gGestureDelegate = [[TEGestureDelegate alloc] init];
    }
    objc_setAssociatedObject(window, &kTEAttachedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    TELog(@"[ToneEnhance] attach gestures to %@ bounds=%@", NSStringFromClass([window class]), NSStringFromCGRect(window.bounds));

    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:gGestureDelegate
                                                                               action:@selector(handleDoubleTap:)];
    doubleTap.numberOfTapsRequired = 2;
    doubleTap.numberOfTouchesRequired = 1;
    doubleTap.cancelsTouchesInView = NO;
    doubleTap.delaysTouchesBegan = NO;
    doubleTap.delaysTouchesEnded = NO;
    doubleTap.delegate = gGestureDelegate;
    [window addGestureRecognizer:doubleTap];

    UITapGestureRecognizer *singleTap = [[UITapGestureRecognizer alloc] initWithTarget:gGestureDelegate
                                                                               action:@selector(handleSingleTap:)];
    singleTap.numberOfTapsRequired = 1;
    singleTap.numberOfTouchesRequired = 1;
    singleTap.cancelsTouchesInView = NO;
    singleTap.delaysTouchesBegan = NO;
    singleTap.delaysTouchesEnded = NO;
    singleTap.delegate = gGestureDelegate;
    [window addGestureRecognizer:singleTap];
}

static void TESetupGesturesNow(void) {
    NSArray<UIWindow *> *windows = TEAllWindows();
    TELog(@"[ToneEnhance] TEAllWindows count=%lu", (unsigned long)windows.count);
    for (UIWindow *window in windows) {
        TEAttachGesturesToWindow(window);
    }
}

static void TEInstallGestureObservers(void) {
    [[NSNotificationCenter defaultCenter] addObserverForName:UIWindowDidBecomeKeyNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
        TESetupGesturesNow();
    }];
    [[NSNotificationCenter defaultCenter] addObserverForName:UIWindowDidBecomeVisibleNotification
                                                      object:nil
                                                       queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
        TESetupGesturesNow();
    }];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        TESetupGesturesNow();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        TESetupGesturesNow();
    });
}

#pragma mark - 入口

static void TERetryScreenshotHooks(int stage) {
    BOOL h1 = TEHookSelectorAllClasses(NSSelectorFromString(@"playScreenshotSound"), (IMP)TEPlayScreenshotSoundHook);
    BOOL h2 = TEHookSelectorAllClasses(NSSelectorFromString(@"flashWhiteWithCompletion:"), (IMP)TEFlashWhiteHook);
    BOOL h3 = TEHookSelectorAllClasses(NSSelectorFromString(@"flashColor:withCompletion:"), (IMP)TEFlashColorHook);
    BOOL h4 = TEHookSelectorAllClasses(NSSelectorFromString(@"_orderWindowFrontAndThenOut:withColor:"), (IMP)TEOrderFlashWindowHook);
    TEHookTakeScreenshotOnScreenshotClasses();
    TEHookScreenshotEntryPoints();
    TELog(@"[ToneEnhance] hook retry stage=%d newly h1=%d h2=%d h3=%d h4=%d", stage, h1, h2, h3, h4);
    if (stage == 4) TEDumpShotRelatedClasses();
}

#ifdef TE_DEBUG_TRIGGER
static void TEStartDebugShotTrigger(void) {
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 0),
                              400 * NSEC_PER_MSEC, 100 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(timer, ^{
        if (access("/tmp/tone_shot_test2", F_OK) == 0) {
            unlink("/tmp/tone_shot_test2");
            id app = [UIApplication sharedApplication];
            SEL sel2 = NSSelectorFromString(@"_handleScreenShotShortcut:");
            TELog(@"[ToneEnhance] DEBUG trigger _handleScreenShotShortcut: responds=%d", [app respondsToSelector:sel2]);
            if ([app respondsToSelector:sel2]) {
                ((void (*)(id, SEL, id))objc_msgSend)(app, sel2, nil);
                TELog(@"[ToneEnhance] DEBUG _handleScreenShotShortcut returned");
            }
            return;
        }
        if (access("/tmp/tone_shot_test", F_OK) != 0) return;
        unlink("/tmp/tone_shot_test");
        id app = [UIApplication sharedApplication];
        SEL sel = NSSelectorFromString(@"takeScreenshot");
        TELog(@"[ToneEnhance] DEBUG trigger takeScreenshot responds=%d", [app respondsToSelector:sel]);
        if ([app respondsToSelector:sel]) {
            ((void (*)(id, SEL))objc_msgSend)(app, sel);
            TELog(@"[ToneEnhance] DEBUG takeScreenshot returned");
        }
    });
    dispatch_resume(timer);
}
#endif

%ctor {
    @autoreleasepool {
        FILE *f = fopen("/tmp/ToneEnhance.log", "w");
        if (f) fclose(f);
        TEInstallAudioHooks();
        BOOL h1 = TEHookSelectorAllClasses(NSSelectorFromString(@"playScreenshotSound"), (IMP)TEPlayScreenshotSoundHook);
        BOOL h2 = TEHookSelectorAllClasses(NSSelectorFromString(@"flashWhiteWithCompletion:"), (IMP)TEFlashWhiteHook);
        BOOL h3 = TEHookSelectorAllClasses(NSSelectorFromString(@"flashColor:withCompletion:"), (IMP)TEFlashColorHook);
        BOOL h4 = TEHookSelectorAllClasses(NSSelectorFromString(@"_orderWindowFrontAndThenOut:withColor:"), (IMP)TEOrderFlashWindowHook);
        TEHookTakeScreenshotOnScreenshotClasses();
        TEHookScreenshotEntryPoints();
        TELog(@"[ToneEnhance] ctor loaded h1=%d h2=%d h3=%d h4=%d", h1, h2, h3, h4);
        TEInstallGestureObservers();

        NSArray<NSNumber *> *hookDelays = @[@0.8, @1.8, @3.5, @7.0];
        int stage = 0;
        for (NSNumber *delay in hookDelays) {
            stage++;
            int capturedStage = stage;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)([delay doubleValue] * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                TERetryScreenshotHooks(capturedStage);
            });
        }
#ifdef TE_DEBUG_TRIGGER
        TEStartDebugShotTrigger();
#endif
    }
}