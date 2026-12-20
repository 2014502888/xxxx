// 系统增强 (ToneEnhance)
// 适配：iPhone 13 Pro Max / iOS 15.0.2 / Dopamine RootHide
// 功能：
//   1) 截图：无预览、无声音、无闪屏，仅震动提示（5 档强度可调）
//   2) 桌面双击空白处锁屏（可单独关闭）
//   3) 锁屏界面双击空白处息屏（子开关）
//   4) 点击桌面底部翻页点区域锁屏（翻页点隐藏时也生效）

#import <UIKit/UIKit.h>
#import <AudioToolbox/AudioToolbox.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dispatch/dispatch.h>
#import <string.h>
#import <math.h>

extern "C" void MSHookFunction(void *symbol, void *replace, void **result);

static NSString * const kTEPrefsDomain = @"com.chinapost.toneenhance";
static NSString * const kShotKey         = @"shotEnhance";
static NSString * const kDoubleHomeKey   = @"doubleTapLockHome";
static NSString * const kDoubleLockKey   = @"doubleTapLockScreen";
static NSString * const kPageDotKey      = @"pageDotTapLock";
static NSString * const kVibrationKey    = @"shotVibrationLevel";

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

static int TEPrefInt(NSString *key, int defaultValue) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)kTEPrefsDomain);
    if (!value) return defaultValue;

    int result = defaultValue;
    CFTypeID type = CFGetTypeID(value);
    if (type == CFNumberGetTypeID()) {
        double d = (double)defaultValue;
        if (CFNumberGetValue((CFNumberRef)value, kCFNumberDoubleType, &d)) {
            result = (int)llround(d); // 滑块可能写入 3.6 之类的小数，按最接近的档位取整
        }
    } else if (type == CFBooleanGetTypeID()) {
        result = CFBooleanGetValue((CFBooleanRef)value) ? 1 : 0;
    } else if (type == CFStringGetTypeID()) {
        result = [(__bridge NSString *)value intValue];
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

// iOS 15.0.2 实测：SpringBoard 的 _simulateLockButtonPress 等价于按一次侧边键，
// 会同时完成“锁屏 + 熄屏”，桌面双击和锁屏双击都走这里。
static void TELockDevice(void) {
    UIApplication *app = [UIApplication sharedApplication];
    SEL simSel = NSSelectorFromString(@"_simulateLockButtonPress");
    if ([app respondsToSelector:simSel]) {
        ((void (*)(id, SEL))objc_msgSend)(app, simSel);
        return;
    }

    id mgr = TELockScreenManager();
    SEL lockSel = NSSelectorFromString(@"lockUIFromSource:withOptions:");
    if (mgr && [mgr respondsToSelector:lockSel]) {
        ((void (*)(id, SEL, long, id))objc_msgSend)(mgr, lockSel, 1, nil);
        return;
    }

    SEL down = NSSelectorFromString(@"_lockButtonDown:fromSource:");
    SEL up = NSSelectorFromString(@"_lockButtonUp:fromSource:");
    if ([app respondsToSelector:down] && [app respondsToSelector:up]) {
        ((void (*)(id, SEL, id, long))objc_msgSend)(app, down, nil, 1);
        ((void (*)(id, SEL, id, long))objc_msgSend)(app, up, nil, 1);
    }
}

#pragma mark - 截图：静音 / 震动 / 隐藏闪屏与预览

static CFAbsoluteTime gLastShotFeedback = 0;
static UIImpactFeedbackGenerator *gShotHeavyGen = nil;

typedef void (*TEPlaySystemSoundFunc)(SystemSoundID);
typedef void (*TEPlaySystemSoundCompletionFunc)(SystemSoundID, void (^)(void));
static TEPlaySystemSoundFunc gOrigPlaySystemSound = NULL;
static TEPlaySystemSoundFunc gOrigPlayAlertSound = NULL;
static TEPlaySystemSoundCompletionFunc gOrigPlaySystemSoundCompletion = NULL;
static TEPlaySystemSoundCompletionFunc gOrigPlayAlertSoundCompletion = NULL;

static void TEShotFeedbackOnce(void); // forward

// iOS 15.0.2 实测：系统截图的快门音由 SpringBoard 调 AudioServicesPlaySystemSound(1108) 播放
static const SystemSoundID kTEScreenshotSoundID = 1108;

static BOOL TEShouldBlockShotSound(SystemSoundID soundID) {
    if (soundID != kTEScreenshotSoundID) return NO;
    if (!TEPrefBool(kShotKey, YES)) return NO;
    TEShotFeedbackOnce();
    return YES;
}

static void TEHookedPlaySystemSound(SystemSoundID soundID) {
    if (TEShouldBlockShotSound(soundID)) return;
    if (gOrigPlaySystemSound) gOrigPlaySystemSound(soundID);
}

static void TEHookedPlayAlertSound(SystemSoundID soundID) {
    if (TEShouldBlockShotSound(soundID)) return;
    if (gOrigPlayAlertSound) gOrigPlayAlertSound(soundID);
}

static void TEHookedPlaySystemSoundCompletion(SystemSoundID soundID, void (^completion)(void)) {
    if (TEShouldBlockShotSound(soundID)) {
        if (completion) dispatch_async(dispatch_get_main_queue(), completion);
        return;
    }
    if (gOrigPlaySystemSoundCompletion) gOrigPlaySystemSoundCompletion(soundID, completion);
}

static void TEHookedPlayAlertSoundCompletion(SystemSoundID soundID, void (^completion)(void)) {
    if (TEShouldBlockShotSound(soundID)) {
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
    }
    if (!gOrigPlayAlertSound) {
        MSHookFunction((void *)&AudioServicesPlayAlertSound,
                       (void *)&TEHookedPlayAlertSound,
                       (void **)&gOrigPlayAlertSound);
    }
    if (!gOrigPlaySystemSoundCompletion) {
        MSHookFunction((void *)&AudioServicesPlaySystemSoundWithCompletion,
                       (void *)&TEHookedPlaySystemSoundCompletion,
                       (void **)&gOrigPlaySystemSoundCompletion);
    }
    if (!gOrigPlayAlertSoundCompletion) {
        MSHookFunction((void *)&AudioServicesPlayAlertSoundWithCompletion,
                       (void *)&TEHookedPlayAlertSoundCompletion,
                       (void **)&gOrigPlayAlertSoundCompletion);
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

    // 震动强度 5~10 档：每次触发时实时读取偏好，设置里改动后立即生效，无需注销 SpringBoard
    //   5 档 = 单次最强震动（Heavy 1.0，等于上一版的 5 档），作为最轻档
    //   6~10 档 = 在 5 档基础上依次叠加 2~6 次同强度强震（间隔约 70ms）
    int level = TEPrefInt(kVibrationKey, 7);
    if (level < 5) level = 5;
    if (level > 10) level = 10;
    int pulseCount = level - 4; // 5→1 次 ... 10→6 次

    void (^haptic)(void) = ^{
        if (!gShotHeavyGen) {
            gShotHeavyGen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleHeavy];
        }
        [gShotHeavyGen prepare];
        SEL intensitySel = NSSelectorFromString(@"impactOccurredWithIntensity:");
        for (int i = 0; i < pulseCount; i++) {
            int64_t when = (int64_t)(i * 0.07 * NSEC_PER_SEC);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, when), dispatch_get_main_queue(), ^{
                if ([gShotHeavyGen respondsToSelector:intensitySel]) {
                    ((void (*)(id, SEL, CGFloat))objc_msgSend)(gShotHeavyGen, intensitySel, 1.0);
                } else {
                    [gShotHeavyGen impactOccurred];
                }
            });
        }
    };
    if ([NSThread isMainThread]) {
        haptic();
    } else {
        dispatch_async(dispatch_get_main_queue(), haptic);
    }

    NSArray<NSNumber *> *delays = @[@0.04, @0.12, @0.25, @0.50, @0.90, @1.30];
    for (NSNumber *delay in delays) {
        int64_t when = (int64_t)([delay doubleValue] * NSEC_PER_SEC);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, when), dispatch_get_main_queue(), ^{
            TEHideScreenshotUINow();
        });
    }
}

#pragma mark - 动态 hook 基础设施

typedef struct {
    Class cls;
    SEL sel;
    IMP imp;
} TEOrigHook;

static TEOrigHook gOrigHooks[64];
static int gOrigHookCount = 0;

static void TERecordOrigHook(Class cls, SEL sel, IMP imp) {
    if (gOrigHookCount >= 64) return;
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
                hooked = YES;
                break;
            }
        }
        if (methods) free(methods);
    }

    free(classes);
    return hooked;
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
    return hooked;
}

#pragma mark - 截图 hook：关闭闪屏 / 触发反馈

static void TEFlashWhiteHook(id self, SEL _cmd, id completion) {
    if (TEPrefBool(kShotKey, YES)) {
        TEShotFeedbackOnce();
        return;
    }
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, completion);
}

static void TEFlashColorHook(id self, SEL _cmd, id color, id completion) {
    if (TEPrefBool(kShotKey, YES)) {
        TEShotFeedbackOnce();
        return;
    }
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id, id))orig)(self, _cmd, color, completion);
}

// SBScreenFlash 内部真正把闪屏窗口提到最前的方法，拦截它可覆盖所有闪屏入口
static void TEOrderFlashWindowHook(id self, SEL _cmd, id window, id color) {
    if (TEPrefBool(kShotKey, YES)) {
        TEShotFeedbackOnce();
        return;
    }
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id, id))orig)(self, _cmd, window, color);
}

static id TETakeScreenshotHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    id result = nil;
    if (orig) result = ((id (*)(id, SEL))orig)(self, _cmd);
    if (TEPrefBool(kShotKey, YES)) TEShotFeedbackOnce();
    return result;
}

static void TEHandleShotShortcutHook(id self, SEL _cmd, id arg) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, arg);
    if (TEPrefBool(kShotKey, YES)) TEShotFeedbackOnce();
}

static void TEInstallShotHooks(void) {
    TEHookSelectorAllClasses(NSSelectorFromString(@"flashWhiteWithCompletion:"), (IMP)TEFlashWhiteHook);
    TEHookSelectorAllClasses(NSSelectorFromString(@"flashColor:withCompletion:"), (IMP)TEFlashColorHook);
    TEHookSelectorAllClasses(NSSelectorFromString(@"_orderWindowFrontAndThenOut:withColor:"), (IMP)TEOrderFlashWindowHook);

    Class sbCls = objc_getClass("SpringBoard");
    if (sbCls) {
        TEHookSelectorInClass(sbCls, NSSelectorFromString(@"takeScreenshot"), (IMP)TETakeScreenshotHook);
        TEHookSelectorInClass(sbCls, NSSelectorFromString(@"_handleScreenShotShortcut:"), (IMP)TEHandleShotShortcutHook);
    }
}

#pragma mark - 翻页点：屏蔽原始点击翻页

static IMP gPageControlOrigHitTest = NULL;

// 对 SBIconListPageControl 的命中测试返回 nil：
// 触摸不再交给翻页点控件（不会触发原始切页），但全屏窗口上的手势识别器仍能收到这次点击并锁屏。
static UIView *TEPageControlHitTest(id self, SEL _cmd, CGPoint point, id event) {
    if (TEPrefBool(kPageDotKey, YES)) {
        return nil;
    }
    if (gPageControlOrigHitTest) {
        return ((UIView *(*)(id, SEL, CGPoint, id))gPageControlOrigHitTest)(self, _cmd, point, event);
    }
    return nil;
}

static void TEInstallPageControlHook(void) {
    static BOOL installed = NO;
    if (installed) return;

    Class cls = objc_getClass("SBIconListPageControl");
    if (!cls) return;

    SEL sel = NSSelectorFromString(@"hitTest:withEvent:");
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;

    IMP currentImp = method_getImplementation(m);
    Class superCls = class_getSuperclass(cls);
    Method superMethod = superCls ? class_getInstanceMethod(superCls, sel) : NULL;
    IMP superImp = superMethod ? method_getImplementation(superMethod) : NULL;

    if (superImp && currentImp == superImp) {
        // 自身没有实现 hitTest:withEvent:，只在 SBIconListPageControl 上新增一个覆盖方法
        gPageControlOrigHitTest = superImp;
        class_addMethod(cls, sel, (IMP)TEPageControlHitTest, method_getTypeEncoding(superMethod));
    } else {
        gPageControlOrigHitTest = currentImp;
        method_setImplementation(m, (IMP)TEPageControlHitTest);
    }
    installed = YES;
}

#pragma mark - 手势：双击锁屏 / 点击翻页点锁屏

static CGRect TEPageDotRegion(UIWindow *window) {
    if (!window) return CGRectZero;

    NSArray<NSString *> *pageNames = @[@"PageIndicator", @"PageControl"];
    UIView *indicator = TEFindViewInHierarchy(window, pageNames, 0);
    if (indicator && indicator.bounds.size.width > 0 && indicator.bounds.size.height > 0) {
        CGRect rect = [indicator convertRect:indicator.bounds toView:window];
        if (rect.size.width > 0 && rect.size.height > 0) {
            return CGRectInset(rect, -40.0, -16.0);
        }
    }

    UIView *dock = TEFindViewInHierarchy(window, @[@"Dock"], 0);
    if (dock && dock.bounds.size.width > 0) {
        CGRect rect = [dock convertRect:dock.bounds toView:window];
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
                                    @"Switcher", @"Spotlight", @"ControlCenter"];
    if (TEViewChainContainsBlocked(hit, common)) return YES;

    if (!locked) {
        NSArray<NSString *> *homeBlocked = @[@"PageIndicator", @"PageControl", @"TodayView"];
        if (TEViewChainContainsBlocked(hit, homeBlocked)) return YES;
    }

    // 通知中心空白区域命中的是 NCNotificationListView（滚动容器），必须允许双击锁屏。
    // 只拦截真正的通知卡片、通知操作按钮和所有控件，避免误触通知本身。
    NSArray<NSString *> *notifBlocked = @[@"NotificationListCell", @"NotificationShortLook",
                                          @"NotificationListCoalescing", @"NotificationListSectionHeader",
                                          @"NCNotificationAction", @"Platter"];
    if (TEViewChainContainsBlocked(hit, notifBlocked)) return YES;
    for (UIView *v = hit; v && [v isKindOfClass:[UIView class]]; v = v.superview) {
        if ([v isKindOfClass:[UIControl class]]) return YES;
    }
    return NO;
}

static CGPoint TETapPoint(UITapGestureRecognizer *recognizer, UIWindow *window) {
    CGPoint locNil = [recognizer locationInView:nil];
    CGPoint locWin = [recognizer locationInView:window];
    NSUInteger touches = recognizer.numberOfTouches;
    CGPoint locTouch = CGPointZero;
    if (touches > 0) locTouch = [recognizer locationOfTouch:0 inView:nil];
    if (!CGPointEqualToPoint(locNil, CGPointZero)) return locNil;
    if (!CGPointEqualToPoint(locTouch, CGPointZero)) return locTouch;
    return locWin;
}

static void TEHandleDoubleTapAtPoint(UIWindow *window, CGPoint point) {
    if (!window) return;

    UIView *hit = [window hitTest:point withEvent:nil];

    BOOL locked = TEIsLocked();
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

static void TEHandleDoubleTap(UITapGestureRecognizer *recognizer) {
    UIWindow *window = (UIWindow *)recognizer.view;
    if (!window) return;

    CGPoint point = TETapPoint(recognizer, window);
    TEHandleDoubleTapAtPoint(window, point);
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
    TEInstallPageControlHook();
    for (UIWindow *window in TEAllWindows()) {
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

#pragma mark - 调试：UI 层级 / 通知中心方法 dump（仅调试版）

static void TEDebugDumpVC(UIViewController *vc, int depth, NSMutableString *out) {
    if (!vc || depth > 8) return;
    for (int i = 0; i < depth; i++) [out appendString:@"  "];
    [out appendFormat:@"VC %s view=%@\n", class_getName([vc class]),
        NSStringFromCGRect([vc.view convertRect:vc.view.bounds toView:nil])];
    for (UIViewController *c in vc.childViewControllers) TEDebugDumpVC(c, depth + 1, out);
    if (vc.presentedViewController) TEDebugDumpVC(vc.presentedViewController, depth + 1, out);
}

static void TEDebugDumpView(UIView *v, int depth, NSMutableString *out, int *budget) {
    if (!v || v.hidden || v.alpha < 0.01 || depth > 7 || *budget <= 0) return;
    (*budget)--;
    for (int i = 0; i < depth; i++) [out appendString:@"  "];
    if ([v isKindOfClass:[UIScrollView class]]) {
        UIScrollView *sv = (UIScrollView *)v;
        [out appendFormat:@"V %s frame=%@ offset=%@ content=%@\n", class_getName([v class]),
            NSStringFromCGRect([v convertRect:v.bounds toView:nil]),
            NSStringFromCGPoint(sv.contentOffset), NSStringFromCGSize(sv.contentSize)];
    } else {
        [out appendFormat:@"V %s frame=%@\n", class_getName([v class]),
            NSStringFromCGRect([v convertRect:v.bounds toView:nil])];
    }
    for (UIView *sub in v.subviews) TEDebugDumpView(sub, depth + 1, out, budget);
}

static UIViewController *TEDebugFindVC(UIViewController *vc, Class cls) {
    if (!vc) return nil;
    if ([vc isKindOfClass:cls]) return vc;
    for (UIViewController *c in vc.childViewControllers) {
        UIViewController *r = TEDebugFindVC(c, cls);
        if (r) return r;
    }
    if (vc.presentedViewController) return TEDebugFindVC(vc.presentedViewController, cls);
    return nil;
}

static void TEDebugDumpHitChainAtPoint(UIWindow *w, CGPoint pt, NSMutableString *out) {
    UIView *hit = [w hitTest:pt withEvent:nil];
    [out appendFormat:@"HIT %s @(%.0f,%.0f): %s", class_getName([w class]), pt.x, pt.y,
        hit ? class_getName([hit class]) : "(nil)"];
    if (hit) {
        for (UIView *v = hit.superview; v && [v isKindOfClass:[UIView class]]; v = v.superview) {
            [out appendFormat:@" <- %s", class_getName([v class])];
        }
    }
    [out appendString:@"\n"];
}

static void TEDebugDumpUI(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"=== locked=%d ===\n", TEIsLocked()];
    Class csCls = objc_getClass("CSCoverSheetViewController");
    Class csMgrCls = objc_getClass("SBCoverSheetPresentationManager");
    id csMgr = nil;
    if (csMgrCls && [csMgrCls respondsToSelector:NSSelectorFromString(@"sharedInstance")]) {
        csMgr = ((id (*)(id, SEL))objc_msgSend)((id)csMgrCls, NSSelectorFromString(@"sharedInstance"));
    }
    if (csMgr) {
        BOOL mgrVisible = NO, mgrPresented = NO;
        if ([csMgr respondsToSelector:NSSelectorFromString(@"isVisible")])
            mgrVisible = ((BOOL (*)(id, SEL))objc_msgSend)(csMgr, NSSelectorFromString(@"isVisible"));
        if ([csMgr respondsToSelector:NSSelectorFromString(@"isPresented")])
            mgrPresented = ((BOOL (*)(id, SEL))objc_msgSend)(csMgr, NSSelectorFromString(@"isPresented"));
        [out appendFormat:@"MGR visible=%d presented=%d\n", mgrVisible, mgrPresented];
    }
    if (csCls) {
        for (UIWindow *w in TEAllWindows()) {
            UIViewController *cs = TEDebugFindVC(w.rootViewController, csCls);
            if (!cs) continue;
            BOOL mainPage = NO, defContent = NO, passcode = NO, longLook = NO, media = NO;
            if ([cs respondsToSelector:NSSelectorFromString(@"isMainPageVisible")])
                mainPage = ((BOOL (*)(id, SEL))objc_msgSend)(cs, NSSelectorFromString(@"isMainPageVisible"));
            if ([cs respondsToSelector:NSSelectorFromString(@"isLockScreenShowingDefaultContent")])
                defContent = ((BOOL (*)(id, SEL))objc_msgSend)(cs, NSSelectorFromString(@"isLockScreenShowingDefaultContent"));
            if ([cs respondsToSelector:NSSelectorFromString(@"isPasscodeLockVisible")])
                passcode = ((BOOL (*)(id, SEL))objc_msgSend)(cs, NSSelectorFromString(@"isPasscodeLockVisible"));
            if ([cs respondsToSelector:NSSelectorFromString(@"isPresentingNotificationInLongLook")])
                longLook = ((BOOL (*)(id, SEL))objc_msgSend)(cs, NSSelectorFromString(@"isPresentingNotificationInLongLook"));
            if ([cs respondsToSelector:NSSelectorFromString(@"isShowingMediaControls")])
                media = ((BOOL (*)(id, SEL))objc_msgSend)(cs, NSSelectorFromString(@"isShowingMediaControls"));
            [out appendFormat:@"CS mainPage=%d defaultContent=%d passcode=%d longLook=%d media=%d\n",
                mainPage, defContent, passcode, longLook, media];
            break;
        }
    }
    for (UIWindow *w in TEAllWindows()) {
        if (!w.hidden && w.bounds.size.width >= 400) {
            TEDebugDumpHitChainAtPoint(w, CGPointMake(214, 650), out);
            TEDebugDumpHitChainAtPoint(w, CGPointMake(214, 400), out);
            TEDebugDumpHitChainAtPoint(w, CGPointMake(214, 200), out);
        }
    }
    for (UIWindow *w in TEAllWindows()) {
        [out appendFormat:@"WIN %s level=%.0f hidden=%d alpha=%.2f bounds=%@\n",
            class_getName([w class]), w.windowLevel, w.hidden, w.alpha,
            NSStringFromCGRect(w.bounds)];
        if (w.rootViewController) TEDebugDumpVC(w.rootViewController, 1, out);
        int budget = 120;
        TEDebugDumpView(w, 1, out, &budget);
    }
    [out writeToFile:@"/tmp/tone_ui_dump.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static void TEDebugDumpClassesOnce(void) {
    NSMutableString *out = [NSMutableString string];
    int count = objc_getClassList(NULL, 0);
    Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
    count = objc_getClassList(classes, count);
    for (int i = 0; i < count; i++) {
        const char *name = class_getName(classes[i]);
        if (!name) continue;
        if (strstr(name, "CoverSheet") || strstr(name, "NotificationCenter") ||
            strstr(name, "CombinedList") || strstr(name, "NotificationList") ||
            strstr(name, "DashBoard") || strstr(name, "Backlight") ||
            strstr(name, "LockScreenManager") || strstr(name, "ScreenSleep") ||
            strstr(name, "IdleTimer") || strcmp(name, "SpringBoard") == 0) {
            [out appendFormat:@"CLASS %s\n", name];
            unsigned int mcount = 0;
            Method *methods = class_copyMethodList(classes[i], &mcount);
            unsigned int lim = (strcmp(name, "SpringBoard") == 0) ? 1500 : 300;
            for (unsigned int j = 0; j < mcount && j < lim; j++) {
                [out appendFormat:@"  - %s\n", sel_getName(method_getName(methods[j]))];
            }
            if (methods) free(methods);
            Class sup = class_getSuperclass(classes[i]);
            if (sup) {
                methods = class_copyMethodList(sup, &mcount);
                [out appendFormat:@"  SUPER %s\n", class_getName(sup)];
                for (unsigned int j = 0; j < mcount && j < 150; j++) {
                    [out appendFormat:@"  ^ %s\n", sel_getName(method_getName(methods[j]))];
                }
                if (methods) free(methods);
            }
        }
    }
    free(classes);
    [out writeToFile:@"/tmp/tone_class_dump.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static void TEScheduleUIDump(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        @autoreleasepool {
            if ([[NSFileManager defaultManager] fileExistsAtPath:@"/tmp/tone_selftest"]) {
                [[NSFileManager defaultManager] removeItemAtPath:@"/tmp/tone_selftest" error:nil];
                Class csWinCls = objc_getClass("SBCoverSheetWindow");
                for (UIWindow *w in TEAllWindows()) {
                    if (csWinCls && [w isKindOfClass:csWinCls]) {
                        CGPoint pt = CGPointMake(214, 650);
                        UIView *hit = [w hitTest:pt withEvent:nil];
                        BOOL prefLock = TEPrefBool(kDoubleLockKey, YES);
                        BOOL blocked = TEHitIsBlockedForDoubleTap(hit, TEIsLocked());
                        NSString *path = @"/tmp/tone_selftest_result.txt";
                        NSString *info = [NSString stringWithFormat:
                            @"before locked=%d prefLock=%d hit=%s blocked=%d\n",
                            TEIsLocked(), prefLock, hit ? class_getName([hit class]) : "(nil)", blocked];
                        [info writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
                        TEHandleDoubleTapAtPoint(w, pt);
                        NSString *after = [info stringByAppendingFormat:@"called; after locked=%d\n", TEIsLocked()];
                        [after writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
                        break;
                    }
                }
            }
            TEDebugDumpUI();
        }
        TEScheduleUIDump();
    });
}

#pragma mark - 入口

%ctor {
    @autoreleasepool {
        TEInstallAudioHooks();
        TEInstallShotHooks();
        TEInstallPageControlHook();
        TEInstallGestureObservers();
        TEDebugDumpClassesOnce();
        TEScheduleUIDump();

        // 部分框架类加载略晚，补扫一次（已 hook 的会跳过）
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            TEInstallShotHooks();
            TEInstallPageControlHook();
        });
    }
}