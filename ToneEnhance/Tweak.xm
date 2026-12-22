// 系统增强 (ToneEnhance)
// 适配：iPhone 13 Pro Max / iOS 15.0.2 / Dopamine RootHide
// 功能：
//   1) 截图：无预览、无声音、无闪屏，仅震动提示（5~10 档强度可调）
//   2) 桌面双击空白处锁屏（可单独关闭）
//   3) 锁屏界面 / 通知中心双击空白处息屏（子开关）
//   4) 点击桌面底部翻页点区域锁屏（翻页点隐藏时也生效）
//   5) 隐藏底部 Home 横条（不干预系统原生手势与保护逻辑）
//   6) 隐藏锁屏 / 通知栏右上角控制中心小横条
//   7) 文件夹背景透明化
//   8) 从文件夹内启动 App 后自动关闭文件夹
//   9) 禁用锁屏左滑打开相机
//  10) 隐藏应用间跳转后状态栏左上角“返回前一个 App”文字导航
//  11) 隐藏状态栏右上角相机 / 麦克风使用提示点
//  12) 隐藏控制中心顶部传感器使用记录（“相机，最近”）

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <AudioToolbox/AudioToolbox.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dispatch/dispatch.h>
#import <string.h>
#import <math.h>
#import <notify.h>
#import <dlfcn.h>
#import <execinfo.h>
#import <ifaddrs.h>
#import <net/if.h>
#import <net/if_var.h>
#import <IOKit/IOKitLib.h>
#import <syslog.h>
#import <stdarg.h>
#import "ToneEnhanceIcons.h"

extern "C" void MSHookFunction(void *symbol, void *replace, void **result);

static NSString * const kTEPrefsDomain = @"com.chinapost.toneenhance";

static NSString * const kShotKey         = @"shotEnhance";
static NSString * const kDoubleHomeKey   = @"doubleTapLockHome";
static NSString * const kDoubleLockKey   = @"doubleTapLockScreen";
static NSString * const kPageDotKey      = @"pageDotTapLock";
static NSString * const kVibrationKey    = @"shotVibrationLevel";

static void TEPrefsRefreshOverlaySettingsUI(id controller);
static void TEPrefsTableLayoutHook(id self, SEL _cmd);
static void TEInstallOverlayPrefActions(Class psListCls);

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

static double TEPrefDouble(NSString *key, double defaultValue) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)kTEPrefsDomain);
    if (!value) return defaultValue;

    double result = defaultValue;
    CFTypeID type = CFGetTypeID(value);
    if (type == CFNumberGetTypeID()) {
        double d = defaultValue;
        if (CFNumberGetValue((CFNumberRef)value, kCFNumberDoubleType, &d)) result = d;
    } else if (type == CFBooleanGetTypeID()) {
        result = CFBooleanGetValue((CFBooleanRef)value) ? 1.0 : 0.0;
    } else if (type == CFStringGetTypeID()) {
        result = [(__bridge NSString *)value doubleValue];
    }
    CFRelease(value);
    return result;
}

static BOOL TEPrefDoubleValue(NSString *key, double *outValue) {
    if (!outValue) return NO;
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)kTEPrefsDomain);
    if (!value) return NO;

    BOOL ok = NO;
    double d = 0.0;
    CFTypeID type = CFGetTypeID(value);
    if (type == CFNumberGetTypeID()) {
        if (CFNumberGetValue((CFNumberRef)value, kCFNumberDoubleType, &d)) {
            *outValue = d;
            ok = YES;
        }
    } else if (type == CFBooleanGetTypeID()) {
        *outValue = CFBooleanGetValue((CFBooleanRef)value) ? 1.0 : 0.0;
        ok = YES;
    } else if (type == CFStringGetTypeID()) {
        *outValue = [(__bridge NSString *)value doubleValue];
        ok = YES;
    }
    CFRelease(value);
    return ok;
}

static NSString *TEPrefString(NSString *key, NSString *defaultValue) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)kTEPrefsDomain);
    if (!value) return defaultValue;

    NSString *result = defaultValue;
    CFTypeID type = CFGetTypeID(value);
    if (type == CFStringGetTypeID()) {
        result = [NSString stringWithString:(__bridge NSString *)value];
    } else if (type == CFNumberGetTypeID()) {
        result = [(__bridge NSNumber *)value stringValue];
    }
    CFRelease(value);
    return result;
}

static void TESetPrefDouble(NSString *key, double value) {
    CFNumberRef num = CFNumberCreate(kCFAllocatorDefault, kCFNumberDoubleType, &value);
    if (!num) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key, num, (__bridge CFStringRef)kTEPrefsDomain);
    CFRelease(num);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kTEPrefsDomain);
}

static void TESetPrefString(NSString *key, NSString *value) {
    NSString *stringValue = value ?: @"";
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)stringValue,
                             (__bridge CFStringRef)kTEPrefsDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kTEPrefsDomain);
}

static void TEPostOverlayPrefsChanged(void) {
    notify_post("com.chinapost.toneenhance.prefsChanged");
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

static TEOrigHook gOrigHooks[512];
static int gOrigHookCount = 0;

static void TERecordOrigHook(Class cls, SEL sel, IMP imp) {
    if (gOrigHookCount >= 512) return;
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
        if (TEViewClassNameContains(v, @"ControlCenter") ||
            TEViewClassNameContains(v, @"CCUI")) return YES;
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

static BOOL TEControlCenterIsVisible(void) {
    Class cls = objc_getClass("SBControlCenterController");
    if (!cls) return NO;
    id cc = nil;
    SEL sharedSel = NSSelectorFromString(@"sharedInstanceIfExists");
    if ([(id)cls respondsToSelector:sharedSel]) {
        cc = ((id (*)(id, SEL))objc_msgSend)((id)cls, sharedSel);
    }
    if (!cc) {
        sharedSel = NSSelectorFromString(@"sharedInstance");
        if ([(id)cls respondsToSelector:sharedSel]) {
            cc = ((id (*)(id, SEL))objc_msgSend)((id)cls, sharedSel);
        }
    }
    if (!cc) return NO;

    NSArray<NSString *> *stateSels = @[@"isPresentedOrDismissing", @"isPresented", @"isVisible"];
    for (NSString *name in stateSels) {
        SEL sel = NSSelectorFromString(name);
        if ([cc respondsToSelector:sel]) {
            if (((BOOL (*)(id, SEL))objc_msgSend)(cc, sel)) return YES;
        }
    }
    return NO;
}

static void TEHandleSingleTap(UITapGestureRecognizer *recognizer) {
    if (!TEPrefBool(kPageDotKey, YES)) return;
    if (TEIsLocked()) return;
    // 控制中心自己的翻页点/空白区域会覆盖全屏 window，命中时不能触发桌面翻页点锁屏。
    if (TEControlCenterIsVisible()) return;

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

#pragma mark - 新增功能：偏好键与跨进程状态桥接

static NSString * const kHidePhoneFavoritesKey   = @"hidePhoneFavorites";
static NSString * const kHidePhoneVoicemailKey   = @"hidePhoneVoicemail";
static NSString * const kHideNoOlderHintKey      = @"hideNoOlderNotifications";
static NSString * const kHideSettingsAppListKey  = @"hideSettingsAppList";
static NSString * const kHideSettingsSeparatorKey= @"hideSettingsSeparators";
static NSString * const kPhotoPermanentDeleteKey = @"photoPermanentDelete";
static NSString * const kCCRealToggleKey         = @"ccRealToggleWiFiBT";
static NSString * const kDisableTodayViewKey     = @"disableTodayView";
static NSString * const kDisablePullSearchKey    = @"disablePullToSearch";
static NSString * const kDisableAppLibraryKey    = @"disableAppLibrary";
static NSString * const kTransparentDockKey      = @"transparentDock";
static NSString * const kHideIconDotsKey         = @"hideIconUpdateDots";
static NSString * const kHideHomeBarKey          = @"hideHomeBar";
static NSString * const kHideTopGrabberKey       = @"hideNotificationTopGrabber";
static NSString * const kTransparentFolderKey    = @"transparentFolderBackground";
static NSString * const kAutoCloseFolderKey      = @"autoCloseFolderAfterLaunch";
static NSString * const kDisableLSCameraKey      = @"disableLockScreenCamera";
static NSString * const kHideBackNavKey          = @"hideBackNavigation";
static NSString * const kHidePrivacyDotKey       = @"hidePrivacyIndicator";
static NSString * const kHideCCSensorRecordKey   = @"hideCCSensorRecord";
static const char * const kTERespingNotificationName = "com.chinapost.toneenhance.respring";

// Darwin notify 状态值：0 = 未发布（按默认值），1 = NO，2 = YES
static NSString *TENotifyStateName(NSString *key) {
    return [NSString stringWithFormat:@"com.chinapost.toneenhance.state.%@", key];
}

static void TEPublishBoolState(NSString *key, BOOL value) {
    int token = 0;
    NSString *name = TENotifyStateName(key);
    if (notify_register_check(name.UTF8String, &token) == NOTIFY_STATUS_OK) {
        notify_set_state(token, value ? 2 : 1);
        notify_post(name.UTF8String);
    }
}

static BOOL TEStateBool(NSString *key, BOOL defaultValue) {
    int token = 0;
    uint64_t state = 0;
    NSString *name = TENotifyStateName(key);
    if (notify_register_check(name.UTF8String, &token) == NOTIFY_STATUS_OK &&
        notify_get_state(token, &state) == NOTIFY_STATUS_OK && state != 0) {
        return state == 2;
    }
    return defaultValue;
}

static void TEPublishPhoneStates(void) {
    TEPublishBoolState(kHidePhoneFavoritesKey, TEPrefBool(kHidePhoneFavoritesKey, YES));
    TEPublishBoolState(kHidePhoneVoicemailKey, TEPrefBool(kHidePhoneVoicemailKey, YES));
}

#pragma mark - 新增功能：通用定向 Hook 基础设施

// 在指定类上安全覆盖方法：自身实现则替换；继承实现则 class_addMethod 只影响该类及其子类。
static BOOL TEHookMethodOnClass(Class cls, SEL sel, IMP replacement) {
    if (!cls || !sel || !replacement) return NO;
    if (TEIsAlreadyHooked(cls, sel)) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;

    IMP orig = method_getImplementation(m);
    Class sup = class_getSuperclass(cls);
    Method sm = sup ? class_getInstanceMethod(sup, sel) : NULL;
    IMP supImp = sm ? method_getImplementation(sm) : NULL;

    if (supImp && orig == supImp) {
        if (!class_addMethod(cls, sel, replacement, method_getTypeEncoding(m))) return NO;
        TERecordOrigHook(cls, sel, orig);
        return YES;
    }

    TERecordOrigHook(cls, sel, orig);
    method_setImplementation(m, replacement);
    return YES;
}

static BOOL TEHookClassSelector(const char *className, const char *selName, IMP replacement) {
    Class cls = objc_getClass(className);
    if (!cls) return NO;
    return TEHookMethodOnClass(cls, sel_getUid(selName), replacement);
}

// 仅用于 hook 类方法（如 +isAvailableForConfiguration）；记录到元类，TEOriginalIMPFor 可正常找回原实现。
static BOOL TEHookClassMethod(const char *className, const char *selName, IMP replacement) {
    Class cls = objc_getClass(className);
    if (!cls) return NO;
    Class meta = object_getClass((id)cls);
    if (!meta) return NO;
    return TEHookSelectorInClass(meta, sel_getUid(selName), replacement);
}

#pragma mark - 新增功能：电话 App 隐藏个人收藏与语音信箱

static BOOL TEPhonePrefBool(NSString *key, BOOL defaultValue) {
    return TEStateBool(key, defaultValue);
}

static void TETabBarShowHook(id self, SEL _cmd, BOOL favorites, BOOL recents, BOOL contacts, BOOL keypad, BOOL voicemail) {
    if (TEPhonePrefBool(kHidePhoneFavoritesKey, YES)) favorites = NO;
    if (TEPhonePrefBool(kHidePhoneVoicemailKey, YES)) voicemail = NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL, BOOL, BOOL, BOOL, BOOL))orig)(self, _cmd, favorites, recents, contacts, keypad, voicemail);
}

static BOOL TEShowVoicemailHook(id self, SEL _cmd) {
    if (TEPhonePrefBool(kHidePhoneVoicemailKey, YES)) return NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((BOOL (*)(id, SEL))orig)(self, _cmd);
    return NO;
}

static void TEInstallPhoneHooks(void) {
    TEHookClassSelector("PhoneTabBarController", "showFavoritesTab:recentsTab:contactsTab:keypadTab:voicemailTab:", (IMP)TETabBarShowHook);
    TEHookClassSelector("PhoneApplication", "showsPhoneVoicemail", (IMP)TEShowVoicemailHook);
    TEHookClassSelector("MobilePhoneApplication", "showsPhoneVoicemail", (IMP)TEShowVoicemailHook);
}

#pragma mark - 新增功能：通知栏“没有更早的通知”

static void TEHintSetAlphaHook(id self, SEL _cmd, CGFloat alpha) {
    if (TEPrefBool(kHideNoOlderHintKey, YES)) alpha = 0.0;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, CGFloat))orig)(self, _cmd, alpha);
}

static void TEHintSetHiddenHook(id self, SEL _cmd, BOOL hidden) {
    if (TEPrefBool(kHideNoOlderHintKey, YES)) hidden = YES;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, hidden);
}

static void TEHintDidMoveToWindowHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (TEPrefBool(kHideNoOlderHintKey, YES)) {
        ((UIView *)self).hidden = YES;
        ((UIView *)self).alpha = 0.0;
    }
}

#pragma mark - 新增功能：设置 App 隐藏底部 App 列表与列表分割线

// 折叠后的“应用设置”入口：点击后展示原本被隐藏的设置 App 底部第三方 App 列表。
static NSArray *gTEThirdPartySpecifiers = nil;
static Class gTEAppsListControllerClass = Nil;

static UIImage *TEAppSettingsFolderIcon(void) {
    static UIImage *gIcon = nil;
    static BOOL gTried = NO;
    if (!gTried) {
        gTried = YES;
        NSString *iconB64 = [NSString stringWithUTF8String:kTEAppSettingsIconBase64];
        NSData *data = [[NSData alloc] initWithBase64EncodedString:iconB64 options:0];
        UIImage *raw = data ? [UIImage imageWithData:data] : nil;
        [data release];
        if (raw) {
            if (raw.scale != 3.0) {
                raw = [UIImage imageWithCGImage:raw.CGImage scale:3.0 orientation:raw.imageOrientation];
            }
            gIcon = [raw retain];
        }
    }
    return gIcon;
}

static id TESettingsAppsListSpecifiersHook(id self, SEL _cmd) {
    (void)_cmd;
    if ([self isKindOfClass:[UIViewController class]]) {
        UIViewController *vc = (UIViewController *)self;
        if (![[vc title] isEqualToString:@"应用设置"]) vc.title = @"应用设置";
    }
    NSArray *specs = nil;
    @synchronized((id)objc_getClass("PSSpecifier")) {
        specs = gTEThirdPartySpecifiers ? [[gTEThirdPartySpecifiers retain] autorelease] : [NSArray array];
    }
    // PSListController 内部表格数据源直接读取 _specifiers ivar；只重写 specifiers 方法而不写回 ivar 会显示空白页。
    Class psListCls = objc_getClass("PSListController");
    Ivar specsIvar = psListCls ? class_getInstanceVariable(psListCls, "_specifiers") : NULL;
    if (specsIvar) {
        id old = object_getIvar(self, specsIvar);
        if (old != specs) {
            [specs retain];
            object_setIvar(self, specsIvar, specs);
            [old release];
        }
    }
    return specs;
}

static Class TETeAppsListControllerClass(void) {
    if (gTEAppsListControllerClass) return gTEAppsListControllerClass;
    Class superCls = objc_getClass("PSListController");
    if (!superCls) return Nil;

    Class cls = objc_getClass("TEAppsSettingsListController");
    if (!cls) {
        cls = objc_allocateClassPair(superCls, "TEAppsSettingsListController", 0);
        if (!cls) return Nil;

        SEL specsSel = NSSelectorFromString(@"specifiers");
        Method specsMethod = class_getInstanceMethod(superCls, specsSel);
        class_addMethod(cls, specsSel, (IMP)TESettingsAppsListSpecifiersHook,
                        specsMethod ? method_getTypeEncoding(specsMethod) : "@@:");
        objc_registerClassPair(cls);
    }
    gTEAppsListControllerClass = cls;
    return cls;
}

static id TECreateAppsFolderSpecifierFrom(NSArray *thirdParty) {
    (void)thirdParty;
    Class listCls = TETeAppsListControllerClass();
    if (!listCls) return nil;

    Class specCls = objc_getClass("PSSpecifier");
    if (!specCls) return nil;

    SEL createSel = NSSelectorFromString(@"preferenceSpecifierNamed:target:set:get:detail:cell:edit:");
    if (![(id)specCls respondsToSelector:createSel]) return nil;

    // 直接新建独立的入口 specifier，不复制第三方 App 的模板，避免带出第一个 App 的 bundle/图标。
    id spec = ((id (*)(id, SEL, id, id, SEL, SEL, Class, long long, Class))objc_msgSend)(
        (id)specCls, createSel, @"应用设置", nil, (SEL)0, (SEL)0, listCls, 1LL, Nil);
    if (!spec) return nil;

    SEL setPropSel = NSSelectorFromString(@"setProperty:forKey:");
    if ([spec respondsToSelector:setPropSel]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(spec, setPropSel, @"应用设置", @"label");
        ((void (*)(id, SEL, id, id))objc_msgSend)(spec, setPropSel, @"TEAppsSettingsEntry", @"id");
        UIImage *folderIcon = TEAppSettingsFolderIcon();
        if (folderIcon) {
            ((void (*)(id, SEL, id, id))objc_msgSend)(spec, setPropSel, folderIcon, @"icon");
            ((void (*)(id, SEL, id, id))objc_msgSend)(spec, setPropSel, folderIcon, @"iconImage");
        }
    }
    return spec;
}

// 保持系统原有的异步加载与回调时序：原实现拿到第三方列表后，我们在回调里同步缓存真实列表，
// 并把回调参数替换为单行“应用设置”，绝不 dispatch 到后续 runloop 再回调，避免设置 App 崩溃。
static void TESettingsLoadThirdPartyHook(id self, SEL _cmd, id completion) {
    if (!TEPrefBool(kHideSettingsAppListKey, YES)) {
        IMP orig = TEOriginalIMPFor(self, _cmd);
        if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, completion);
        return;
    }

    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (!orig) {
        if (completion) {
            void (^done)(id, id) = (void (^)(id, id))completion;
            done(@[], @{});
        }
        return;
    }

    void (^done)(id, id) = nil;
    if (completion) done = (void (^)(id, id))[completion copy];
    void (^wrapper)(id, id) = ^(id specs, id moved) {
        NSArray *specsArray = [specs isKindOfClass:[NSArray class]] ? (NSArray *)specs : nil;
        NSArray *specsCopy = specsArray ? [specsArray copy] : nil;
        @synchronized((id)objc_getClass("PSSpecifier")) {
            [gTEThirdPartySpecifiers release];
            gTEThirdPartySpecifiers = specsCopy;
        }

        id folder = (specsCopy && [specsCopy count] > 0)
                        ? TECreateAppsFolderSpecifierFrom(specsCopy)
                        : nil;
        NSArray *out = folder ? [NSArray arrayWithObject:folder] : [NSArray array];
        if (done) {
            done(out, moved ?: @{});
        }
    };
    void (^wrapperCopy)(id, id) = [wrapper copy];
    ((void (*)(id, SEL, id))orig)(self, _cmd, wrapperCopy);
    [wrapperCopy release];
    [done release];
}

static void TESettingsSetSeparatorStyleHook(id self, SEL _cmd, NSInteger style) {
    if (TEPrefBool(kHideSettingsSeparatorKey, YES)) style = 0; // UITableViewCellSeparatorStyleNone
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, NSInteger))orig)(self, _cmd, style);
}

static void TEPrefsSetPreferenceValueHook(id self, SEL _cmd, id value, id specifier) {
    NSString *key = nil;
    SEL keySel = NSSelectorFromString(@"propertyForKey:");
    if (specifier && [specifier respondsToSelector:keySel]) {
        key = ((id (*)(id, SEL, id))objc_msgSend)(specifier, keySel, @"key");
    }
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id, id))orig)(self, _cmd, value, specifier);

    BOOL boolValue = NO;
    if (value && [value respondsToSelector:NSSelectorFromString(@"boolValue")]) {
        boolValue = ((BOOL (*)(id, SEL))objc_msgSend)(value, NSSelectorFromString(@"boolValue"));
    }
    if ([key isEqualToString:kHidePhoneFavoritesKey] || [key isEqualToString:kHidePhoneVoicemailKey]) {
        TEPublishBoolState(key, boolValue);
    }
    notify_post("com.chinapost.toneenhance.prefsChanged");
}

static void TEPrefsEnsurePageControllers(void);

static void TEPrefsAddRespringButtonIfNeeded(id controller) {
    if (!controller || ![controller isKindOfClass:[UIViewController class]]) return;

    // 只给“系统增强”这个 PSListController 页面加按钮，避免影响设置里的其他页面。
    UIViewController *vc = (UIViewController *)controller;
    NSString *ctrlClsName = NSStringFromClass([controller class]) ?: @"";
    if ([ctrlClsName hasPrefix:@"TEPrefs"]) return;
    TEPrefsEnsurePageControllers();
    NSString *title = [vc title];
    BOOL titleMatches = [title isKindOfClass:[NSString class]] && [title isEqualToString:@"系统增强"];
    BOOL defaultsMatches = NO;
    SEL specifiersSel = NSSelectorFromString(@"specifiers");
    if ([controller respondsToSelector:specifiersSel]) {
        id specsObj = ((id (*)(id, SEL))objc_msgSend)(controller, specifiersSel);
        if ([specsObj isKindOfClass:[NSArray class]]) {
            BOOL isItemsController = [NSStringFromClass([controller class]) containsString:@"PSListItemsController"];
            if (!isItemsController) {
                for (id spec in (NSArray *)specsObj) {
                    SEL propertySel = NSSelectorFromString(@"propertyForKey:");
                    if (![spec respondsToSelector:propertySel]) continue;
                    id domain = ((id (*)(id, SEL, id))objc_msgSend)(spec, propertySel, @"defaults");
                    if ([domain isKindOfClass:[NSString class]] && [domain isEqualToString:kTEPrefsDomain]) {
                        defaultsMatches = YES;
                        break;
                    }
                }
            }
        }
    }
    if (!titleMatches && !defaultsMatches) return;

    static char kTEButtonAssocKey;
    if (objc_getAssociatedObject(controller, &kTEButtonAssocKey)) return;

    UINavigationItem *navItem = [vc navigationItem];
    if (!navItem) return;
    UIBarButtonItem *button = [[UIBarButtonItem alloc] initWithTitle:@"注销"
                                                               style:UIBarButtonItemStylePlain
                                                              target:controller
                                                              action:NSSelectorFromString(@"te_respringTapped")];
    if (!button) return;
    [navItem setRightBarButtonItem:button animated:NO];
    objc_setAssociatedObject(controller, &kTEButtonAssocKey, button, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [button release];
}

static void TEPrefsViewWillAppearHook(id self, SEL _cmd, BOOL animated) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, animated);
    TEPrefsAddRespringButtonIfNeeded(self);
    TEPrefsRefreshOverlaySettingsUI(self);
}

static void TEPrefsViewDidLoadHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    TEPrefsAddRespringButtonIfNeeded(self);
    TEPrefsRefreshOverlaySettingsUI(self);
}

// 设置页右上角“注销”按钮：通知 SpringBoard 进程自行退出，由 launchd 立即拉起（注销 SpringBoard）。
static void TERespingTappedAction(id self, SEL _cmd) {
    notify_post(kTERespingNotificationName);
}

static void TEPrefsEnsurePageControllers(void);
static void TEPrefsDidSelectRowHook(id self, SEL _cmd, id tableView, id indexPath);

static void TEInstallPreferencesHooks(void) {
    Class psListCls = objc_getClass("PSListController");
    if (psListCls) {
        SEL actionSel = NSSelectorFromString(@"te_respringTapped");
        if (!class_getInstanceMethod(psListCls, actionSel)) {
            class_addMethod(psListCls, actionSel, (IMP)TERespingTappedAction, "v@:");
        }
    }
    TEHookClassSelector("PSUIPrefsListController", "_loadThirdPartySpecifiersWithCompletion:", (IMP)TESettingsLoadThirdPartyHook);
    TEHookClassSelector("UITableView", "setSeparatorStyle:", (IMP)TESettingsSetSeparatorStyleHook);
    TEHookClassSelector("PSListController", "setPreferenceValue:specifier:", (IMP)TEPrefsSetPreferenceValueHook);
    TEHookClassSelector("PSListController", "viewWillAppear:", (IMP)TEPrefsViewWillAppearHook);
    TEHookClassSelector("PSListController", "viewDidLoad", (IMP)TEPrefsViewDidLoadHook);
    if (!TEHookClassSelector("PLCustomListController", "tableView:didSelectRowAtIndexPath:", (IMP)TEPrefsDidSelectRowHook)) {
        TEHookClassSelector("PSListController", "tableView:didSelectRowAtIndexPath:", (IMP)TEPrefsDidSelectRowHook);
    }
    // 不在 tableView:willDisplayCell: 里改 cell（iOS 16 设置滚动会触发 SIGSEGV）。
    // 改为在 Preferences 进程内监听 UITableView layoutSubviews，安全地给可见 cell 挂载内嵌控件。
    TEHookClassSelector("UITableView", "layoutSubviews", (IMP)TEPrefsTableLayoutHook);
    if (psListCls) TEInstallOverlayPrefActions(psListCls);
    TEPrefsEnsurePageControllers();
}

#pragma mark - 新增功能：照片 App 永久删除

static void TEPUSetMainAlertHook(id self, SEL _cmd, id alert) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, alert);

    if (!TEPrefBool(kPhotoPermanentDeleteKey, YES)) return;
    if (!alert || ![alert isKindOfClass:[UIAlertController class]]) return;

    SEL actionSel = NSSelectorFromString(@"action");
    NSInteger currentAction = 0;
    if ([self respondsToSelector:actionSel]) {
        currentAction = ((NSInteger (*)(id, SEL))objc_msgSend)(self, actionSel);
    }
    if (currentAction != 0) return;

    UIAlertController *alertController = (UIAlertController *)alert;
    NSArray<UIAlertAction *> *actions = [alertController actions];
    if (!actions || actions.count == 0) return;

    UIAlertAction *regularDelete = nil;
    if (actions.count > 1) regularDelete = actions[1];
    else regularDelete = actions.lastObject;

    void (^handler)(UIAlertAction *) = ^(UIAlertAction *action) {
        Ivar actionIvar = class_getInstanceVariable([self class], "_action");
        if (actionIvar) {
            *(NSInteger *)((char *)(void *)self + ivar_getOffset(actionIvar)) = 4;
        }
        SEL confirmSel = NSSelectorFromString(@"_handleMainAlertConfirmed:");
        if ([self respondsToSelector:confirmSel]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(self, confirmSel, YES);
        }
        if ([alertController respondsToSelector:NSSelectorFromString(@"_dismissWithCancelAction")]) {
            ((void (*)(id, SEL))objc_msgSend)(alertController, NSSelectorFromString(@"_dismissWithCancelAction"));
        } else {
            [alertController dismissViewControllerAnimated:YES completion:nil];
        }
    };

    Class alertActionClass = NSClassFromString(@"UIAlertAction");
    SEL createSel = NSSelectorFromString(@"actionWithTitle:style:handler:");
    if (!alertActionClass || ![alertActionClass respondsToSelector:createSel]) return;
    UIAlertAction *permanentAction = ((UIAlertAction * (*)(id, SEL, NSString *, NSInteger, id))objc_msgSend)(
        alertActionClass, createSel, @"永久删除照片", 2 /* UIAlertActionStyleDestructive */, (id)handler);
    if (!permanentAction) return;

    [alertController addAction:permanentAction];

    SEL internalActionsSel = NSSelectorFromString(@"_actions");
    if ([alertController respondsToSelector:internalActionsSel]) {
        id internalActions = ((id (*)(id, SEL))objc_msgSend)(alertController, internalActionsSel);
        if ([internalActions isKindOfClass:[NSMutableArray class]]) {
            NSMutableArray *arr = (NSMutableArray *)internalActions;
            NSUInteger regularIndex = [arr indexOfObjectIdenticalTo:regularDelete];
            NSUInteger newIndex = [arr indexOfObjectIdenticalTo:permanentAction];
            if (regularIndex != NSNotFound && newIndex != NSNotFound && newIndex > regularIndex) {
                [arr exchangeObjectAtIndex:newIndex withObjectAtIndex:regularIndex];
            }
        }
    }
}

static void TEInstallPhotosHooks(void) {
    TEHookClassSelector("PUDeletePhotosActionController", "_setMainAlertController:", (IMP)TEPUSetMainAlertHook);
}

#pragma mark - 新增功能：控制中心 Wi-Fi / 蓝牙真正关闭

static id TESharedInstanceOfClass(const char *className) {
    Class cls = objc_getClass(className);
    if (!cls) return nil;
    SEL sel = NSSelectorFromString(@"sharedInstance");
    if (class_respondsToSelector(object_getClass((id)cls), sel)) {
        return ((id (*)(id, SEL))objc_msgSend)((id)cls, sel);
    }
    return nil;
}

static BOOL TEWiFiIsOn(void) {
    id mgr = TESharedInstanceOfClass("SBWiFiManager");
    if (!mgr) return NO;
    SEL sel = NSSelectorFromString(@"isPowered");
    if ([mgr respondsToSelector:sel]) return ((BOOL (*)(id, SEL))objc_msgSend)(mgr, sel);
    sel = NSSelectorFromString(@"wiFiEnabled");
    if ([mgr respondsToSelector:sel]) return ((BOOL (*)(id, SEL))objc_msgSend)(mgr, sel);
    return NO;
}

static void TEWiFiForceOff(void) {
    id mgr = TESharedInstanceOfClass("SBWiFiManager");
    if (!mgr) return;
    SEL sel = NSSelectorFromString(@"setWiFiEnabled:");
    if ([mgr respondsToSelector:sel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(mgr, sel, NO);
    }
    // 有些系统上 setWiFiEnabled:NO 只断开用户自动加入，仍保留底层电源；再显式关闭一次
    sel = NSSelectorFromString(@"setPowered:");
    if ([mgr respondsToSelector:sel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(mgr, sel, NO);
    }
}

// 控制中心 Wi-Fi 一键完全关闭，不再走原生的“灰态/保持到明天”流程，避免第一次点只变灰
static void TEWiFiPerformActionHook(id self, SEL _cmd, id completion) {
    BOOL wasOn = TEWiFiIsOn();
    if (wasOn && TEPrefBool(kCCRealToggleKey, YES)) {
        TEWiFiForceOff();

        // 让 WFWiFiStateMonitor 同步刷新内部状态，保证下一次点击能正常打开 Wi-Fi
        SEL updateSel = NSSelectorFromString(@"_updateState");
        if ([self respondsToSelector:updateSel]) {
            ((void (*)(id, SEL))objc_msgSend)(self, updateSel);
        }

        // 直接回调关闭后的状态值 1（Off），让控制中心按钮一次到位显示为彻底关闭
        if (completion) {
            void (^done)(int64_t) = (void (^)(int64_t))completion;
            dispatch_async(dispatch_get_main_queue(), ^{
                done(1);
            });
        }
        return;
    }

    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, completion);
}

static void TEBluetoothForceOff(id mgr) {
    SEL setEnabledSel = NSSelectorFromString(@"setEnabled:");
    if ([mgr respondsToSelector:setEnabledSel]) {
        ((BOOL (*)(id, SEL, BOOL))objc_msgSend)(mgr, setEnabledSel, NO);
    }
    SEL setPoweredSel = NSSelectorFromString(@"setPowered:");
    if ([mgr respondsToSelector:setPoweredSel]) {
        ((BOOL (*)(id, SEL, BOOL))objc_msgSend)(mgr, setPoweredSel, NO);
    }
    SEL updateSel = NSSelectorFromString(@"_updateBluetoothState");
    if ([mgr respondsToSelector:updateSel]) {
        ((void (*)(id, SEL))objc_msgSend)(mgr, updateSel);
    }
    SEL postSel = NSSelectorFromString(@"postNotification:");
    if ([mgr respondsToSelector:postSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(mgr, postSel, @"BluetoothStateChangedNotification");
    }
}

// 控制中心蓝牙一键完全关闭：跳过原生的“断开到明天”（灰色过渡 + 弹窗提示），直接进入关闭态
static void TEBluetoothActionHook(id self, SEL _cmd, id completion) {
    BOOL wasOn = NO;
    SEL enabledSel = NSSelectorFromString(@"enabled");
    if ([self respondsToSelector:enabledSel]) {
        wasOn = ((BOOL (*)(id, SEL))objc_msgSend)(self, enabledSel);
    }
    if (!wasOn) {
        SEL poweredSel = NSSelectorFromString(@"powered");
        if ([self respondsToSelector:poweredSel]) {
            wasOn = ((BOOL (*)(id, SEL))objc_msgSend)(self, poweredSel);
        }
    }

    if (wasOn && TEPrefBool(kCCRealToggleKey, YES)) {
        TEBluetoothForceOff(self);
        if (completion) {
            void (^done)(int) = (void (^)(int))completion;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                done(1);
            });
        }
        return;
    }

    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, completion);
}

#pragma mark - 新增功能：禁用今日视图 / 下拉搜索 / 资源库 / Dock 透明 / 图标小点

static BOOL TEPolicyTodayAllowedHook(id self, SEL _cmd, id *explanation) {
    if (TEPrefBool(kDisableTodayViewKey, YES)) return NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((BOOL (*)(id, SEL, id *))orig)(self, _cmd, explanation);
    return YES;
}

// 禁用今日视图（负一屏）：iOS 15 主屏最左页“今日视图”不再只受 PolicyAggregator 控制，
// 还需要隐藏 SBRootFolder 的 leading custom page，并拦截 SBHomeScreenOverlayController 的从左侧滑出进度。
static BOOL TETodayViewHiddenBoolHook(id self, SEL _cmd) {
    if (TEPrefBool(kDisableTodayViewKey, YES)) return YES;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((BOOL (*)(id, SEL))orig)(self, _cmd);
    return NO;
}

static void TETodayViewForceHiddenSetterHook(id self, SEL _cmd, BOOL hidden) {
    if (TEPrefBool(kDisableTodayViewKey, YES)) hidden = YES;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, hidden);
}

// fromLeading=YES 是主屏最左侧的今日视图（负一屏）；fromLeading=NO 是主屏最右侧的资源库（尾部 overlay）。
static BOOL TEShouldBlockHomeOverlayDirection(BOOL fromLeading) {
    if (fromLeading) return TEPrefBool(kDisableTodayViewKey, YES);
    return TEPrefBool(kDisableAppLibraryKey, YES);
}

static BOOL TEHomeOverlayCurrentDirectionBlocked(id self) {
    if (!self) return NO;
    SEL ovSel = NSSelectorFromString(@"overlayViewController");
    if (![self respondsToSelector:ovSel]) return NO;
    id ov = ((id (*)(id, SEL))objc_msgSend)(self, ovSel);
    if (!ov) return NO;

    BOOL fromLeading = NO;
    SEL directionSel = NSSelectorFromString(@"isFromLeading");
    if ([ov respondsToSelector:directionSel]) {
        fromLeading = ((BOOL (*)(id, SEL))objc_msgSend)(ov, directionSel);
    } else if ([ov respondsToSelector:NSSelectorFromString(@"fromLeading")]) {
        fromLeading = ((BOOL (*)(id, SEL))objc_msgSend)(ov, NSSelectorFromString(@"fromLeading"));
    } else {
        return NO;
    }
    return TEShouldBlockHomeOverlayDirection(fromLeading);
}

static double TETodayViewOverlayProgressHook(id self, SEL _cmd, double translation, double initialProgress, BOOL fromLeading) {
    if (TEShouldBlockHomeOverlayDirection(fromLeading)) return 0.0;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((double (*)(id, SEL, double, double, BOOL))orig)(self, _cmd, translation, initialProgress, fromLeading);
    return 0.0;
}

static double TETodayViewOverlayFinalProgressHook(id self, SEL _cmd, double translation, double velocity, double initialProgress, BOOL fromLeading) {
    if (TEShouldBlockHomeOverlayDirection(fromLeading)) return 0.0;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((double (*)(id, SEL, double, double, double, BOOL))orig)(self, _cmd, translation, velocity, initialProgress, fromLeading);
    return 0.0;
}

static void TETodayViewOverlayPresentHook(id self, SEL _cmd, BOOL animated, BOOL fromLeading) {
    if (TEShouldBlockHomeOverlayDirection(fromLeading)) return;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL, BOOL))orig)(self, _cmd, animated, fromLeading);
}

static void TETodayViewOverlayPresentCompletionHook(id self, SEL _cmd, BOOL animated, BOOL fromLeading, id completion) {
    if (TEShouldBlockHomeOverlayDirection(fromLeading)) {
        if (completion) {
            void (^done)(BOOL) = (void (^)(BOOL))completion;
            dispatch_async(dispatch_get_main_queue(), ^{ done(NO); });
        }
        return;
    }
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL, BOOL, id))orig)(self, _cmd, animated, fromLeading, completion);
}

static void TEHomeOverlaySetProgressFromLeadingHook(id self, SEL _cmd, double progress, BOOL fromLeading, BOOL interactive, BOOL animated, id completion) {
    if (TEShouldBlockHomeOverlayDirection(fromLeading)) progress = 0.0;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, double, BOOL, BOOL, BOOL, id))orig)(self, _cmd, progress, fromLeading, interactive, animated, completion);
}

static void TEHomeOverlaySetProgressFromLeadingShortHook(id self, SEL _cmd, double progress, BOOL fromLeading) {
    if (TEShouldBlockHomeOverlayDirection(fromLeading)) progress = 0.0;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, double, BOOL))orig)(self, _cmd, progress, fromLeading);
}

static void TEHomeOverlaySetProgressHook(id self, SEL _cmd, double progress, BOOL interactive, BOOL animated, id completion) {
    if (TEHomeOverlayCurrentDirectionBlocked(self)) progress = 0.0;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, double, BOOL, BOOL, id))orig)(self, _cmd, progress, interactive, animated, completion);
}

static void TEHomeOverlaySetProgressPlainHook(id self, SEL _cmd, double progress) {
    if (TEHomeOverlayCurrentDirectionBlocked(self)) progress = 0.0;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, double))orig)(self, _cmd, progress);
}

static BOOL TEPolicySpotlightAllowedHook(id self, SEL _cmd, id *explanation) {
    if (TEPrefBool(kDisablePullSearchKey, YES)) return NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((BOOL (*)(id, SEL, id *))orig)(self, _cmd, explanation);
    return YES;
}

static BOOL TEPullSearchAllowedHook(id self, SEL _cmd, id arg) {
    if (TEPrefBool(kDisablePullSearchKey, YES)) return NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((BOOL (*)(id, SEL, id))orig)(self, _cmd, arg);
    return YES;
}

static void TESearchNoOpHook(id self, SEL _cmd) {
    if (TEPrefBool(kDisablePullSearchKey, YES)) return;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
}

static void TESearchNoOpArgHook(id self, SEL _cmd, id arg) {
    if (TEPrefBool(kDisablePullSearchKey, YES)) return;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, arg);
}

static void TESearchGestureSetDisabledHook(id self, SEL _cmd, BOOL disabled, id reason) {
    if (TEPrefBool(kDisablePullSearchKey, YES)) disabled = YES;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL, id))orig)(self, _cmd, disabled, reason);
}

static void TESearchGestureRevealHook(id self, SEL _cmd, BOOL animated) {
    if (TEPrefBool(kDisablePullSearchKey, YES)) return;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, animated);
}

static BOOL TEAppLibraryBoolNO(id self, SEL _cmd) {
    if (TEPrefBool(kDisableAppLibraryKey, YES)) return NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((BOOL (*)(id, SEL))orig)(self, _cmd);
    return YES;
}

static void TEAppLibrarySetterNoOp(id self, SEL _cmd, BOOL value) {
    if (TEPrefBool(kDisableAppLibraryKey, YES)) return;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, value);
}

// 禁用资源库时，除了隐藏 Dock 入口和策略开关，还要把主屏横向分页锁在最后一个正常桌面页，
// 否则向右滑到资源库尾页时仍会出现页面滑动/回弹视觉。
static BOOL TESBRootLastIconPageOffsetX(id rootView, CGFloat *outX) {
    if (!rootView || !outX) return NO;

    SEL lastIdxSel = NSSelectorFromString(@"lastIconPageIndex");
    if (![rootView respondsToSelector:lastIdxSel]) return NO;
    long long lastIdx = ((long long (*)(id, SEL))objc_msgSend)(rootView, lastIdxSel);
    if (lastIdx < 0 || lastIdx > 100) return NO;

    SEL offsetSel = NSSelectorFromString(@"_scrollOffsetForPageAtIndex:");
    if ([rootView respondsToSelector:offsetSel]) {
        CGPoint p = ((CGPoint (*)(id, SEL, long long))objc_msgSend)(rootView, offsetSel, lastIdx);
        *outX = p.x;
        return YES;
    }

    SEL offsetWidthSel = NSSelectorFromString(@"_scrollOffsetForPageAtIndex:pageWidth:");
    SEL pageWidthSel = NSSelectorFromString(@"_pageWidth");
    if ([rootView respondsToSelector:offsetWidthSel] && [rootView respondsToSelector:pageWidthSel]) {
        double pageWidth = ((double (*)(id, SEL))objc_msgSend)(rootView, pageWidthSel);
        if (pageWidth > 0.0) {
            CGPoint p = ((CGPoint (*)(id, SEL, long long, double))objc_msgSend)(rootView, offsetWidthSel, lastIdx, pageWidth);
            *outX = p.x;
            return YES;
        }
    }

    SEL trailingOffsetSel = NSSelectorFromString(@"trailingCustomViewPageScrollOffset");
    if ([rootView respondsToSelector:trailingOffsetSel] && [rootView respondsToSelector:pageWidthSel]) {
        double pageWidth = ((double (*)(id, SEL))objc_msgSend)(rootView, pageWidthSel);
        double trailingX = ((double (*)(id, SEL))objc_msgSend)(rootView, trailingOffsetSel);
        if (pageWidth > 0.0 && trailingX > pageWidth) {
            *outX = trailingX - pageWidth;
            return YES;
        }
    }
    return NO;
}

static BOOL TESBRootShouldPinScrollingHook(id self, SEL _cmd, CGPoint *proposed) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    BOOL pinned = orig ? ((BOOL (*)(id, SEL, CGPoint *))orig)(self, _cmd, proposed) : NO;
    if (!TEPrefBool(kDisableAppLibraryKey, YES)) return pinned;

    CGFloat maxX = 0.0;
    if (proposed && TESBRootLastIconPageOffsetX(self, &maxX) && proposed->x > maxX + 0.5) {
        proposed->x = maxX;
        return YES;
    }
    return pinned;
}

static BOOL TESBRootIconScrollViewShouldSetOffsetHook(id self, SEL _cmd, id scrollView, CGPoint *offset, BOOL animated) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    BOOL allowed = orig ? ((BOOL (*)(id, SEL, id, CGPoint *, BOOL))orig)(self, _cmd, scrollView, offset, animated) : YES;
    if (TEPrefBool(kDisableAppLibraryKey, YES) && offset) {
        CGFloat maxX = 0.0;
        if (TESBRootLastIconPageOffsetX(self, &maxX) && offset->x > maxX + 0.5) {
            offset->x = maxX;
        }
    }
    return allowed;
}

static CGPoint TESBRootAdjustedOffsetHook(id self, SEL _cmd, id scrollView,
                                          CGPoint offset, CGPoint translation,
                                          CGPoint startPoint, CGPoint location,
                                          double *horizontalVelocity, double *verticalVelocity) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    CGPoint result = orig ? ((CGPoint (*)(id, SEL, id, CGPoint, CGPoint, CGPoint, CGPoint, double *, double *))orig)(
        self, _cmd, scrollView, offset, translation, startPoint, location, horizontalVelocity, verticalVelocity) : offset;
    if (TEPrefBool(kDisableAppLibraryKey, YES)) {
        CGFloat maxX = 0.0;
        if (TESBRootLastIconPageOffsetX(self, &maxX) && result.x > maxX + 0.5) {
            result.x = maxX;
            if (horizontalVelocity && *horizontalVelocity > 0.0) *horizontalVelocity = 0.0;
        }
    }
    return result;
}

static void TESBRootWillEndDraggingHook(id self, SEL _cmd, id scrollView, CGPoint velocity, CGPoint *targetContentOffset) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id, CGPoint, CGPoint *))orig)(self, _cmd, scrollView, velocity, targetContentOffset);
    if (TEPrefBool(kDisableAppLibraryKey, YES) && targetContentOffset) {
        CGFloat maxX = 0.0;
        if (TESBRootLastIconPageOffsetX(self, &maxX) && targetContentOffset->x > maxX + 0.5) {
            targetContentOffset->x = maxX;
        }
    }
}

static BOOL TEIgnoreLastPageOverscrollHook(id self, SEL _cmd, long long orientation) {
    if (TEPrefBool(kDisableAppLibraryKey, YES)) return YES;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((BOOL (*)(id, SEL, long long))orig)(self, _cmd, orientation);
    return NO;
}

static BOOL TEIgnoreLastPageOverscrollCurrentHook(id self, SEL _cmd) {
    if (TEPrefBool(kDisableAppLibraryKey, YES)) return YES;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((BOOL (*)(id, SEL))orig)(self, _cmd);
    return NO;
}

static double TETrailingCustomProgressHook(id self, SEL _cmd) {
    if (TEPrefBool(kDisableAppLibraryKey, YES)) return 0.0;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((double (*)(id, SEL))orig)(self, _cmd);
    return 0.0;
}

static void TESetTrailingCustomProgressHook(id self, SEL _cmd, double progress) {
    if (TEPrefBool(kDisableAppLibraryKey, YES)) progress = 0.0;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, double))orig)(self, _cmd, progress);
}

static void TEDockSetBackgroundAlphaHook(id self, SEL _cmd, CGFloat alpha) {
    if (TEPrefBool(kTransparentDockKey, YES)) alpha = 0.0;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, CGFloat))orig)(self, _cmd, alpha);
}

static void TEAccSetAlphaHook(id self, SEL _cmd, CGFloat alpha) {
    if (TEPrefBool(kHideIconDotsKey, YES)) alpha = 0.0;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, CGFloat))orig)(self, _cmd, alpha);
}

static void TEAccSetHiddenHook(id self, SEL _cmd, BOOL hidden) {
    if (TEPrefBool(kHideIconDotsKey, YES)) hidden = YES;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, hidden);
}

static void TEAccDidMoveToWindowHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (TEPrefBool(kHideIconDotsKey, YES)) {
        ((UIView *)self).hidden = YES;
        ((UIView *)self).alpha = 0.0;
    }
}

static BOOL TERecentlyUpdatedHook(id self, SEL _cmd) {
    if (TEPrefBool(kHideIconDotsKey, YES)) return NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((BOOL (*)(id, SEL))orig)(self, _cmd);
    return NO;
}

static void TESetRecentlyUpdatedHook(id self, SEL _cmd, BOOL value) {
    if (TEPrefBool(kHideIconDotsKey, YES)) return;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, value);
}

#pragma mark - 新增功能：隐藏底部横条

// 只把横条的透明度压到 0，不改 hidden 状态，也不 hook 手势/edgeProtect：
// 系统仍认为横条存在，手势识别和系统原生保护逻辑完全按原样运行。
static void TEHomeGrabberSetAlphaHook(id self, SEL _cmd, CGFloat alpha) {
    if (TEPrefBool(kHideHomeBarKey, YES)) alpha = 0.0;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, CGFloat))orig)(self, _cmd, alpha);
}

static void TEHomeGrabberDidMoveToWindowHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (TEPrefBool(kHideHomeBarKey, YES)) ((UIView *)self).alpha = 0.0;
}

// 锁屏 / 通知中心的底部横条使用的是 CoverSheet 的 CSHomeAffordanceView，
// 与普通界面里的 SBHomeGrabberView 不是同一个类，这里单独隐藏。
static void TEHomeAffordanceLayoutSubviewsHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (TEPrefBool(kHideHomeBarKey, YES)) ((UIView *)self).alpha = 0.0;
}

#pragma mark - 新增功能：隐藏锁屏 / 通知栏右上角控制中心抓手

static void TECSHideControlCenterTutors(id self) {
    SEL sel = NSSelectorFromString(@"_setControlCenterTutorsHidden:");
    if ([self respondsToSelector:sel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(self, sel, YES);
    }
}

static void TECSTeachableViewDidLoadHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (TEPrefBool(kHideTopGrabberKey, YES)) TECSHideControlCenterTutors(self);
}

static void TECSSetTutorsHiddenHook(id self, SEL _cmd, BOOL hidden) {
    if (TEPrefBool(kHideTopGrabberKey, YES)) hidden = YES;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, hidden);
}

static void TECSTeachableAddTutorsHook(id self, SEL _cmd) {
    if (TEPrefBool(kHideTopGrabberKey, YES)) return;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
}

#pragma mark - 新增功能：文件夹背景透明化

static void TEFolderBackgroundApplyTransparent(id self) {
    UIView *view = (UIView *)self;
    view.alpha = 0.0;
    view.hidden = YES;
}

static void TEFolderBgSetAlphaHook(id self, SEL _cmd, CGFloat alpha) {
    if (TEPrefBool(kTransparentFolderKey, YES)) alpha = 0.0;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, CGFloat))orig)(self, _cmd, alpha);
}

static void TEFolderBgSetHiddenHook(id self, SEL _cmd, BOOL hidden) {
    if (TEPrefBool(kTransparentFolderKey, YES)) hidden = YES;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, hidden);
}

static void TEFolderBgDidMoveToWindowHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (TEPrefBool(kTransparentFolderKey, YES)) TEFolderBackgroundApplyTransparent(self);
}

static void TEFolderBgLayoutSubviewsHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (TEPrefBool(kTransparentFolderKey, YES)) TEFolderBackgroundApplyTransparent(self);
}

static void TEApplyTransparentToIvarView(id self, const char *ivarName) {
    Ivar ivar = class_getInstanceVariable(object_getClass(self), ivarName);
    if (!ivar) return;
    const char *type = ivar_getTypeEncoding(ivar);
    if (!type || type[0] != '@') return;
    id value = object_getIvar(self, ivar);
    if ([value isKindOfClass:[UIView class]]) {
        UIView *view = (UIView *)value;
        view.alpha = 0.0;
        view.hidden = YES;
    }
}

// 主界面文件夹图标的背景（圆角毛玻璃底和纯色底）也透明化，只保留里面的小图标宫格。
static void TEFolderIconApplyTransparentBackground(id self) {
    if (!TEPrefBool(kTransparentFolderKey, YES)) return;
    TEApplyTransparentToIvarView(self, "_backgroundView");
    TEApplyTransparentToIvarView(self, "_solidColorBackgroundView");
}

static void TEFolderIconLayoutSubviewsHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    TEFolderIconApplyTransparentBackground(self);
}

static void TEFolderIconDidMoveToWindowHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    TEFolderIconApplyTransparentBackground(self);
}

static void TEFolderIconUpdateBackgroundStyleHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    TEFolderIconApplyTransparentBackground(self);
}

static void TEFolderIconSetBackgroundAlphaHook(id self, SEL _cmd, CGFloat alpha) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, CGFloat))orig)(self, _cmd, alpha);
    TEFolderIconApplyTransparentBackground(self);
}

static void TEFolderIconSetBackgroundViewHook(id self, SEL _cmd, id view) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, view);
    TEFolderIconApplyTransparentBackground(self);
}

#pragma mark - 新增功能：从文件夹内启动 App 后自动关闭文件夹

static void TEActivateApplicationFromIconHook(id self, SEL _cmd, id application, id icon,
                                               long long location, id activationSettings, id actions) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) {
        ((void (*)(id, SEL, id, id, long long, id, id))orig)(self, _cmd, application, icon,
                                                              location, activationSettings, actions);
    }
    if (!TEPrefBool(kAutoCloseFolderKey, YES)) return;

    Class iconControllerCls = objc_getClass("SBIconController");
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    if (!iconControllerCls || ![iconControllerCls respondsToSelector:sharedSel]) return;
    id iconController = ((id (*)(id, SEL))objc_msgSend)((id)iconControllerCls, sharedSel);
    if (!iconController) return;

    SEL openFolderSel = NSSelectorFromString(@"_openFolderController");
    if (![iconController respondsToSelector:openFolderSel]) return;
    id folderController = ((id (*)(id, SEL))objc_msgSend)(iconController, openFolderSel);
    if (!folderController) return;

    SEL isOpenSel = NSSelectorFromString(@"isOpen");
    if (![folderController respondsToSelector:isOpenSel]) return;
    if (!((BOOL (*)(id, SEL))objc_msgSend)(folderController, isOpenSel)) return;

    SEL iconManagerSel = NSSelectorFromString(@"iconManager");
    if ([iconController respondsToSelector:iconManagerSel]) {
        id iconManager = ((id (*)(id, SEL))objc_msgSend)(iconController, iconManagerSel);
        SEL closeSel = NSSelectorFromString(@"closeFolderAnimated:withCompletion:");
        if (iconManager && [iconManager respondsToSelector:closeSel]) {
            ((void (*)(id, SEL, BOOL, id))objc_msgSend)(iconManager, closeSel, YES, nil);
            return;
        }
    }

    SEL prepareCloseSel = NSSelectorFromString(@"prepareToClose");
    if ([folderController respondsToSelector:prepareCloseSel]) {
        ((void (*)(id, SEL))objc_msgSend)(folderController, prepareCloseSel);
    }
    SEL closeFolderSel = NSSelectorFromString(@"_closeFolder");
    if ([folderController respondsToSelector:closeFolderSel]) {
        ((void (*)(id, SEL))objc_msgSend)(folderController, closeFolderSel);
    }
}

static void TERegisterFolderBackgroundHooks(const char *className) {
    TEHookClassSelector(className, "setAlpha:", (IMP)TEFolderBgSetAlphaHook);
    TEHookClassSelector(className, "setHidden:", (IMP)TEFolderBgSetHiddenHook);
    TEHookClassSelector(className, "didMoveToWindow", (IMP)TEFolderBgDidMoveToWindowHook);
    TEHookClassSelector(className, "layoutSubviews", (IMP)TEFolderBgLayoutSubviewsHook);
}

#pragma mark - 新增功能：禁用锁屏左滑相机

static BOOL TECameraPageAvailableHook(id self, SEL _cmd) {
    if (TEPrefBool(kDisableLSCameraKey, YES)) return NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((BOOL (*)(id, SEL))orig)(self, _cmd);
    return YES;
}

static BOOL TEIsCameraPageController(id obj) {
    if (!obj) return NO;
    Class camCls = objc_getClass("SBDashBoardCameraPageViewController");
    if (camCls && [obj isKindOfClass:camCls]) return YES;
    NSString *name = NSStringFromClass([obj class]);
    return [name containsString:@"CameraPage"];
}

static id TEFilterCameraPages(id pages) {
    if (![pages isKindOfClass:[NSArray class]]) return pages;
    NSMutableArray *filtered = [NSMutableArray arrayWithCapacity:[(NSArray *)pages count]];
    for (id page in (NSArray *)pages) {
        if (!TEIsCameraPageController(page)) [filtered addObject:page];
    }
    return filtered;
}

static id TEEligiblePagesHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    id result = orig ? ((id (*)(id, SEL))orig)(self, _cmd) : nil;
    if (!TEPrefBool(kDisableLSCameraKey, YES)) return result;
    return TEFilterCameraPages(result);
}

static void TESetAllowedPagesHook(id self, SEL _cmd, id pages) {
    if (TEPrefBool(kDisableLSCameraKey, YES)) pages = TEFilterCameraPages(pages);
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, pages);
}

// 禁用左滑相机后，仅移除相机页仍可能保留横向橡皮筋位移；这里把锁屏横向滚动夹在主页面，
// 让向左滑与负一屏禁用后的效果一致（完全无反应）。
static BOOL TECoverSheetMainPageOffsetX(id coverSheetView, CGFloat *outX) {
    if (!coverSheetView || !outX) return NO;
    SEL idxSel = NSSelectorFromString(@"_indexOfMainPage");
    if (![coverSheetView respondsToSelector:idxSel]) return NO;
    unsigned long long idx = ((unsigned long long (*)(id, SEL))objc_msgSend)(coverSheetView, idxSel);
    if (idx > 64) return NO;

    SEL svSel = NSSelectorFromString(@"scrollView");
    if (![coverSheetView respondsToSelector:svSel]) return NO;
    id sv = ((id (*)(id, SEL))objc_msgSend)(coverSheetView, svSel);
    if (!sv) return NO;

    SEL offSel = NSSelectorFromString(@"contentOffsetForPageAtIndex:");
    if (![sv respondsToSelector:offSel]) return NO;
    CGPoint p = ((CGPoint (*)(id, SEL, unsigned long long))objc_msgSend)(sv, offSel, idx);
    *outX = p.x;
    return YES;
}

static BOOL TECSScrollViewMainPageOffsetX(id scrollView, CGFloat *outX) {
    if (!scrollView || !outX) return NO;
    SEL delegateSel = NSSelectorFromString(@"delegate");
    if (![scrollView respondsToSelector:delegateSel]) return NO;
    id delegate = ((id (*)(id, SEL))objc_msgSend)(scrollView, delegateSel);
    if (delegate && TECoverSheetMainPageOffsetX(delegate, outX)) return YES;

    SEL pagesSel = NSSelectorFromString(@"pageViews");
    if (![scrollView respondsToSelector:pagesSel]) return NO;
    id pagesObj = ((id (*)(id, SEL))objc_msgSend)(scrollView, pagesSel);
    if (![pagesObj isKindOfClass:[NSArray class]]) return NO;
    NSArray *pages = (NSArray *)pagesObj;
    SEL offSel = NSSelectorFromString(@"contentOffsetForPageAtIndex:");
    if (![scrollView respondsToSelector:offSel]) return NO;
    for (NSUInteger i = 0; i < pages.count; i++) {
        NSString *clsName = NSStringFromClass([pages[i] class]);
        if (![clsName containsString:@"MainPage"]) continue;
        CGPoint p = ((CGPoint (*)(id, SEL, NSUInteger))objc_msgSend)(scrollView, offSel, i);
        *outX = p.x;
        return YES;
    }
    return NO;
}

static BOOL TECoverSheetShouldSetOffsetHook(id self, SEL _cmd, id scrollView, CGPoint offset, BOOL animated) {
    if (TEPrefBool(kDisableLSCameraKey, YES)) {
        SEL setIgnoreSel = NSSelectorFromString(@"setIgnoresOverscrollOnMainPage:");
        if ([self respondsToSelector:setIgnoreSel]) {
            ((void (*)(id, SEL, BOOL))objc_msgSend)(self, setIgnoreSel, YES);
        }
        CGFloat maxX = 0.0;
        if (TECoverSheetMainPageOffsetX(self, &maxX) && offset.x > maxX + 0.5) return NO;
    }
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((BOOL (*)(id, SEL, id, CGPoint, BOOL))orig)(self, _cmd, scrollView, offset, animated);
    return YES;
}

static CGPoint TECoverSheetAdjustedOffsetHook(id self, SEL _cmd, id scrollView,
                                               CGPoint offset, CGPoint translation,
                                               CGPoint startPoint, CGPoint location,
                                               double *horizontalVelocity, double *verticalVelocity) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    CGPoint result = orig ? ((CGPoint (*)(id, SEL, id, CGPoint, CGPoint, CGPoint, CGPoint, double *, double *))orig)(
        self, _cmd, scrollView, offset, translation, startPoint, location, horizontalVelocity, verticalVelocity) : offset;
    if (TEPrefBool(kDisableLSCameraKey, YES)) {
        CGFloat maxX = 0.0;
        if (TECoverSheetMainPageOffsetX(self, &maxX) && result.x > maxX + 0.5) {
            result.x = maxX;
            if (horizontalVelocity && *horizontalVelocity > 0.0) *horizontalVelocity = 0.0;
        }
    }
    return result;
}

static void TECoverSheetWillEndDraggingHook(id self, SEL _cmd, id scrollView, CGPoint velocity, CGPoint *targetContentOffset) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id, CGPoint, CGPoint *))orig)(self, _cmd, scrollView, velocity, targetContentOffset);
    if (TEPrefBool(kDisableLSCameraKey, YES) && targetContentOffset) {
        CGFloat maxX = 0.0;
        if (TECoverSheetMainPageOffsetX(self, &maxX) && targetContentOffset->x > maxX + 0.5) {
            targetContentOffset->x = maxX;
        }
    }
}

static void TECSScrollViewSetOffsetHook(id self, SEL _cmd, CGPoint offset) {
    if (TEPrefBool(kDisableLSCameraKey, YES)) {
        CGFloat maxX = 0.0;
        if (TECSScrollViewMainPageOffsetX(self, &maxX) && offset.x > maxX + 0.5) offset.x = maxX;
    }
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, CGPoint))orig)(self, _cmd, offset);
}

static void TECSScrollViewSetOffsetAnimatedHook(id self, SEL _cmd, CGPoint offset, BOOL animated) {
    if (TEPrefBool(kDisableLSCameraKey, YES)) {
        CGFloat maxX = 0.0;
        if (TECSScrollViewMainPageOffsetX(self, &maxX) && offset.x > maxX + 0.5) offset.x = maxX;
    }
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, CGPoint, BOOL))orig)(self, _cmd, offset, animated);
}

#pragma mark - 新增功能：隐藏返回前一个 App 文字导航

static BOOL TEBreadcrumbShouldAddHook(id self, SEL _cmd, id entity, id sceneHandle, id context) {
    if (TEPrefBool(kHideBackNavKey, YES)) return NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((BOOL (*)(id, SEL, id, id, id))orig)(self, _cmd, entity, sceneHandle, context);
    return NO;
}

static BOOL TEBreadcrumbHasHook(id self, SEL _cmd) {
    if (TEPrefBool(kHideBackNavKey, YES)) return NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((BOOL (*)(id, SEL))orig)(self, _cmd);
    return NO;
}

static id TEBreadcrumbTitleHook(id self, SEL _cmd) {
    if (TEPrefBool(kHideBackNavKey, YES)) return nil;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((id (*)(id, SEL))orig)(self, _cmd);
    return nil;
}

#pragma mark - 新增功能：隐藏状态栏相机 / 麦克风提示点

static void TERecordIndicatorSetVisibleHook(id self, SEL _cmd, BOOL visible) {
    if (TEPrefBool(kHidePrivacyDotKey, YES)) visible = NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, visible);
}

static void TERecordIndicatorSetVisibleDelayHook(id self, SEL _cmd, BOOL visible, BOOL allowDelay) {
    if (TEPrefBool(kHidePrivacyDotKey, YES)) visible = NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL, BOOL))orig)(self, _cmd, visible, allowDelay);
}

static BOOL TERecordIndicatorIsVisibleHook(id self, SEL _cmd) {
    if (TEPrefBool(kHidePrivacyDotKey, YES)) return NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((BOOL (*)(id, SEL))orig)(self, _cmd);
    return NO;
}

static void TERecordIndicatorVCUpdateHook(id self, SEL _cmd, BOOL visible) {
    if (TEPrefBool(kHidePrivacyDotKey, YES)) visible = NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, visible);
}

static void TERecordIndicatorVCUpdateSkipHook(id self, SEL _cmd, BOOL visible, BOOL skip) {
    if (TEPrefBool(kHidePrivacyDotKey, YES)) visible = NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL, BOOL))orig)(self, _cmd, visible, skip);
}

static void TESensorActivityViewApplyHidden(id self) {
    if (!TEPrefBool(kHidePrivacyDotKey, YES)) return;
    UIView *view = (UIView *)self;
    view.alpha = 0.0;
    view.hidden = YES;
}

static void TESensorActivityViewSetAlphaHook(id self, SEL _cmd, CGFloat alpha) {
    if (TEPrefBool(kHidePrivacyDotKey, YES)) alpha = 0.0;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, CGFloat))orig)(self, _cmd, alpha);
}

static void TESensorActivityViewSetHiddenHook(id self, SEL _cmd, BOOL hidden) {
    if (TEPrefBool(kHidePrivacyDotKey, YES)) hidden = YES;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, hidden);
}

static void TESensorActivityViewDidMoveHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    TESensorActivityViewApplyHidden(self);
}

static void TESensorActivityViewLayoutHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    TESensorActivityViewApplyHidden(self);
}

static CGSize TESensorActivityViewIntrinsicSizeHook(id self, SEL _cmd) {
    if (TEPrefBool(kHidePrivacyDotKey, YES)) return CGSizeZero;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) return ((CGSize (*)(id, SEL))orig)(self, _cmd);
    return CGSizeZero;
}

#pragma mark - 新增功能：隐藏控制中心传感器使用记录（“相机，最近”）

static void TEControlCenterSensorChangeHook(id self, SEL _cmd, id provider) {
    if (TEPrefBool(kHideCCSensorRecordKey, YES)) return;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, provider);
}

static void TECCOverlayUpdateSensorStatusHook(id self, SEL _cmd) {
    if (TEPrefBool(kHideCCSensorRecordKey, YES)) return;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
}

static void TECCPocketAddSensorStatusHook(id self, SEL _cmd, unsigned long long type, id data) {
    if (TEPrefBool(kHideCCSensorRecordKey, YES)) return;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, unsigned long long, id))orig)(self, _cmd, type, data);
}

static void TECCPocketSetSensorAlphaHook(id self, SEL _cmd, double alpha) {
    if (TEPrefBool(kHideCCSensorRecordKey, YES)) alpha = 0.0;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, double))orig)(self, _cmd, alpha);
}

static void TECCPocketLayoutHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (TEPrefBool(kHideCCSensorRecordKey, YES)) {
        TEApplyTransparentToIvarView(self, "_sensorStatusView");
    }
}

static void TECCSensorStatusConfigureHook(id self, SEL _cmd, unsigned long long type, id data) {
    if (TEPrefBool(kHideCCSensorRecordKey, YES)) return;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, unsigned long long, id))orig)(self, _cmd, type, data);
}

static void TECCSensorStatusSetDisplayingHook(id self, SEL _cmd, BOOL displaying) {
    if (TEPrefBool(kHideCCSensorRecordKey, YES)) displaying = NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, displaying);
}

static void TECCSensorStatusApplyHidden(id self) {
    if (!TEPrefBool(kHideCCSensorRecordKey, YES)) return;
    UIView *view = (UIView *)self;
    view.alpha = 0.0;
    view.hidden = YES;
}

static void TECCSensorStatusSetAlphaHook(id self, SEL _cmd, CGFloat alpha) {
    if (TEPrefBool(kHideCCSensorRecordKey, YES)) alpha = 0.0;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, CGFloat))orig)(self, _cmd, alpha);
}

static void TECCSensorStatusSetHiddenHook(id self, SEL _cmd, BOOL hidden) {
    if (TEPrefBool(kHideCCSensorRecordKey, YES)) hidden = YES;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, BOOL))orig)(self, _cmd, hidden);
}

static void TECCSensorStatusDidMoveHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    TECCSensorStatusApplyHidden(self);
}

// v2.8.4: 运营商名称隐藏（按 Flex3 补丁“运营商名称修改”的思路，把运营商名置为空格）
static NSString * const kHideCarrierNameKey = @"hideCarrierNameEnabled";
static NSArray<UIWindow *> *TEAllWindowsIncludingScenes(void);
static void TECarrierOperatorNameSetHook(id self, SEL _cmd, id name) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, TEPrefBool(kHideCarrierNameKey, YES) ? @" " : name);
}

static void TECarrierOperatorNameForSlotHook(id self, SEL _cmd, id name, id slot) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id, id))orig)(self, _cmd, TEPrefBool(kHideCarrierNameKey, YES) ? @" " : name, slot);
}

static id TECarrierOperatorNameGetHook(id self, SEL _cmd) {
    (void)self; (void)_cmd;
    return TEPrefBool(kHideCarrierNameKey, YES) ? @" " : nil;
}

// v2.8.6: iOS 15 锁屏左上角运营商文字实际由 UIStatusBarWindow 里的 _UIStatusBarStringView 显示，
// SBTelephonyManager 的运营商 setter 并不会更新它；直接拦截它的文本 setter 把非空文本置为空格。
static BOOL TEStringIsNonBlank(id obj) {
    if (![obj isKindOfClass:[NSString class]]) return NO;
    return [[(NSString *)obj stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] length] > 0;
}

static void TEStatusBarStringViewSetTextHook(id self, SEL _cmd, id text) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (!orig) return;
    id safe = text;
    if (TEPrefBool(kHideCarrierNameKey, YES) && TEStringIsNonBlank(text)) safe = @" ";
    ((void (*)(id, SEL, id))orig)(self, _cmd, safe);
}

static void TEStatusBarStringViewSetAttributedTextHook(id self, SEL _cmd, id text) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (!orig) return;
    id safe = text;
    if (TEPrefBool(kHideCarrierNameKey, YES) && [text isKindOfClass:[NSAttributedString class]] && TEStringIsNonBlank([(NSAttributedString *)text string])) {
        NSAttributedString *at = (NSAttributedString *)text;
        NSDictionary *attrs = at.length > 0 ? [at attributesAtIndex:0 effectiveRange:NULL] : nil;
        safe = [[[NSAttributedString alloc] initWithString:@" " attributes:attrs] autorelease];
    }
    ((void (*)(id, SEL, id))orig)(self, _cmd, safe);
}

static void TEHideCarrierStringViewsIfNeeded(void) {
    if (!TEPrefBool(kHideCarrierNameKey, YES)) return;
    Class sbStringCls = objc_getClass("_UIStatusBarStringView");
    if (!sbStringCls) return;
    for (UIWindow *w in TEAllWindowsIncludingScenes()) {
        NSString *wcls = NSStringFromClass([w class]) ?: @"";
        if ([wcls rangeOfString:@"StatusBarWindow"].location == NSNotFound) continue;
        NSMutableArray *q = [NSMutableArray arrayWithObject:w];
        NSUInteger head = 0;
        while (head < q.count && head < 300) {
            UIView *v = q[head++];
            for (UIView *sub in v.subviews) [q addObject:sub];
            if (![v isKindOfClass:sbStringCls]) continue;
            id t = nil;
            if ([v respondsToSelector:@selector(text)]) t = [v performSelector:@selector(text)];
            if (!TEStringIsNonBlank(t)) continue;
            if ([v respondsToSelector:@selector(setText:)]) {
                ((void (*)(id, SEL, id))objc_msgSend)(v, @selector(setText:), @" ");
            }
            if (v.alpha > 0.0) v.alpha = 0.0;
        }
    }
}

static void TEInstallSpringBoardFeatureHooks(void) {
    static BOOL sFrameworksLoaded = NO;
    if (!sFrameworksLoaded) {
        sFrameworksLoaded = YES;
        dlopen("/System/Library/PrivateFrameworks/CoverSheet.framework/CoverSheet", RTLD_NOW);
        dlopen("/System/Library/PrivateFrameworks/ControlCenterUI.framework/ControlCenterUI", RTLD_NOW);
    }

    // 2. 通知栏“没有更早的通知”
    TEHookClassSelector("NCNotificationListSectionRevealHintView", "setAlpha:", (IMP)TEHintSetAlphaHook);
    TEHookClassSelector("NCNotificationListSectionRevealHintView", "setHidden:", (IMP)TEHintSetHiddenHook);
    TEHookClassSelector("NCNotificationListSectionRevealHintView", "didMoveToWindow", (IMP)TEHintDidMoveToWindowHook);

    // 5. 控制中心 Wi-Fi / 蓝牙同步真正关闭
    TEHookClassSelector("WFControlCenterStateMonitor", "performAction:", (IMP)TEWiFiPerformActionHook);
    TEHookClassSelector("BluetoothManager", "bluetoothStateActionWithCompletion:", (IMP)TEBluetoothActionHook);

    // 6. 禁用今日视图（负一屏）
    TEHookClassSelector("SBMainDisplayPolicyAggregator", "_allowsCapabilityTodayViewWithExplanation:", (IMP)TEPolicyTodayAllowedHook);
    TEHookClassSelector("SBMainDisplayPolicyAggregator", "_allowsCapabilityLockScreenTodayViewWithExplanation:", (IMP)TEPolicyTodayAllowedHook);
    // iOS 15 主屏路径：隐藏根文件夹的 leading 自定义页（今日视图）
    TEHookClassSelector("SBRootFolderController", "isTodayViewPageHidden", (IMP)TETodayViewHiddenBoolHook);
    TEHookClassSelector("SBRootFolderController", "leadingCustomViewPageHidden", (IMP)TETodayViewHiddenBoolHook);
    TEHookClassSelector("SBRootFolderController", "setLeadingCustomViewPageHidden:", (IMP)TETodayViewForceHiddenSetterHook);
    TEHookClassSelector("SBRootFolderView", "isLeadingCustomViewPageHidden", (IMP)TETodayViewHiddenBoolHook);
    TEHookClassSelector("SBRootFolderView", "setLeadingCustomViewPageHidden:", (IMP)TETodayViewForceHiddenSetterHook);
    // iOS 15 另一种路径：从首屏向右滑出今日视图覆盖层 / 从末页向左滑出资源库覆盖层
    TEHookClassSelector("SBHomeScreenOverlayController", "presentationProgressForTranslation:initialPresentationProgress:fromLeading:", (IMP)TETodayViewOverlayProgressHook);
    TEHookClassSelector("SBHomeScreenOverlayController", "finalPresentationProgressForTranslation:velocity:initialPresentationProgress:fromLeading:", (IMP)TETodayViewOverlayFinalProgressHook);
    TEHookClassSelector("SBHomeScreenOverlayController", "presentAnimated:fromLeading:", (IMP)TETodayViewOverlayPresentHook);
    TEHookClassSelector("SBHomeScreenOverlayController", "presentAnimated:fromLeading:completionHandler:", (IMP)TETodayViewOverlayPresentCompletionHook);
    TEHookClassSelector("SBHomeScreenOverlayController", "setPresentationProgress:fromLeading:interactive:animated:completionHandler:", (IMP)TEHomeOverlaySetProgressFromLeadingHook);
    TEHookClassSelector("SBHomeScreenOverlayController", "setPresentationProgress:fromLeading:", (IMP)TEHomeOverlaySetProgressFromLeadingShortHook);
    TEHookClassSelector("SBHomeScreenOverlayController", "setPresentationProgress:interactive:animated:completionHandler:", (IMP)TEHomeOverlaySetProgressHook);
    TEHookClassSelector("SBHomeScreenOverlayController", "setPresentationProgress:", (IMP)TEHomeOverlaySetProgressPlainHook);

    // 7. 禁用桌面下拉搜索
    TEHookClassSelector("SBMainDisplayPolicyAggregator", "_allowsCapabilitySpotlightWithExplanation:", (IMP)TEPolicySpotlightAllowedHook);
    TEHookClassSelector("SBTodayViewController", "spotlightPresenterAllowsPullToSearch:", (IMP)TEPullSearchAllowedHook);
    TEHookClassSelector("CSCoverSheetViewController", "spotlightPresenterAllowsPullToSearch:", (IMP)TEPullSearchAllowedHook);
    TEHookClassSelector("SBTodayViewSpotlightPresenter", "_setUpSearchBar", (IMP)TESearchNoOpHook);
    TEHookClassSelector("SBTodayViewSpotlightPresenter", "_beginRequiringSearchBarPortalViewForReason:", (IMP)TESearchNoOpArgHook);
    TEHookClassSelector("SBSearchGesture", "setDisabled:forReason:", (IMP)TESearchGestureSetDisabledHook);
    TEHookClassSelector("SBSearchGesture", "revealAnimated:", (IMP)TESearchGestureRevealHook);

    // 8. 禁用桌面资源库
    TEHookClassSelector("SBIconController", "isAppLibraryAllowed", (IMP)TEAppLibraryBoolNO);
    TEHookClassSelector("SBIconController", "isAppLibrarySupported", (IMP)TEAppLibraryBoolNO);
    TEHookClassSelector("SBIconController", "isLibraryOverlayPresented", (IMP)TEAppLibraryBoolNO);
    TEHookClassSelector("SBFloatingDockDefaults", "appLibraryEnabled", (IMP)TEAppLibraryBoolNO);
    TEHookClassSelector("SBFloatingDockDefaults", "setAppLibraryEnabled:", (IMP)TEAppLibrarySetterNoOp);
    TEHookClassSelector("SBFloatingDockDefaults", "recentsEnabled", (IMP)TEAppLibraryBoolNO);
    TEHookClassSelector("SBFloatingDockDefaults", "setRecentsEnabled:", (IMP)TEAppLibrarySetterNoOp);
    TEHookClassSelector("SBFloatingDockViewController", "isLibraryPodIconVisible", (IMP)TEAppLibraryBoolNO);
    TEHookClassSelector("SBFloatingDockViewController", "isLibraryPodIconEnabled", (IMP)TEAppLibraryBoolNO);
    TEHookClassSelector("SBFloatingDockController", "isLibraryPodIconEnabled", (IMP)TEAppLibraryBoolNO);
    TEHookClassSelector("SBFloatingDockRootViewController", "isLibraryPodIconEnabled", (IMP)TEAppLibraryBoolNO);
    TEHookClassSelector("SBFloatingDockSuggestionsModel", "recentsEnabled", (IMP)TEAppLibraryBoolNO);
    TEHookClassSelector("SBFloatingDockSuggestionsModel", "setRecentsEnabled:", (IMP)TEAppLibrarySetterNoOp);
    // 锁住主屏末页，禁止向资源库尾页滑动或回弹；同时把资源库尾页可见进度钉在 0。
    TEHookClassSelector("SBRootFolderView", "shouldPinScrollingToFirstOrLastPageScrollOffsetForProposedScrollOffset:", (IMP)TESBRootShouldPinScrollingHook);
    TEHookClassSelector("SBRootFolderView", "iconScrollView:shouldSetContentOffset:animated:", (IMP)TESBRootIconScrollViewShouldSetOffsetHook);
    TEHookClassSelector("SBRootFolderView", "_scrollView:adjustedOffsetForOffset:translation:startPoint:locationInView:horizontalVelocity:verticalVelocity:", (IMP)TESBRootAdjustedOffsetHook);
    TEHookClassSelector("SBRootFolderView", "scrollViewWillEndDragging:withVelocity:targetContentOffset:", (IMP)TESBRootWillEndDraggingHook);
    TEHookClassSelector("SBRootFolderView", "_shouldIgnoreOverscrollOnLastPageForOrientation:", (IMP)TEIgnoreLastPageOverscrollHook);
    TEHookClassSelector("SBRootFolderView", "_shouldIgnoreOverscrollOnLastPageForCurrentOrientation", (IMP)TEIgnoreLastPageOverscrollCurrentHook);
    TEHookClassSelector("SBRootFolderView", "trailingCustomViewVisibilityProgress", (IMP)TETrailingCustomProgressHook);
    TEHookClassSelector("SBRootFolderView", "setTrailingCustomViewVisibilityProgress:", (IMP)TESetTrailingCustomProgressHook);
    TEHookClassSelector("SBRootFolderController", "_trailingCustomViewVisibilityProgress", (IMP)TETrailingCustomProgressHook);

    // 9. Dock 背景透明
    TEHookClassSelector("SBDockView", "setBackgroundAlpha:", (IMP)TEDockSetBackgroundAlphaHook);

    // 10. 隐藏图标橙色内测点 / 蓝色最近更新点
    TEHookClassSelector("SBIconDotLabelAccessoryView", "setAlpha:", (IMP)TEAccSetAlphaHook);
    TEHookClassSelector("SBIconDotLabelAccessoryView", "setHidden:", (IMP)TEAccSetHiddenHook);
    TEHookClassSelector("SBIconDotLabelAccessoryView", "didMoveToWindow", (IMP)TEAccDidMoveToWindowHook);
    TEHookClassSelector("SBApplication", "_isRecentlyUpdated", (IMP)TERecentlyUpdatedHook);
    TEHookClassSelector("SBApplication", "_setRecentlyUpdated:", (IMP)TESetRecentlyUpdatedHook);

    // 11. 隐藏底部 Home 横条（只隐藏视觉，不干预系统原生手势/保护逻辑）
    TEHookClassSelector("SBHomeGrabberView", "setAlpha:", (IMP)TEHomeGrabberSetAlphaHook);
    TEHookClassSelector("SBHomeGrabberView", "didMoveToWindow", (IMP)TEHomeGrabberDidMoveToWindowHook);
    TEHookClassSelector("CSHomeAffordanceView", "setAlpha:", (IMP)TEHomeGrabberSetAlphaHook);
    TEHookClassSelector("CSHomeAffordanceView", "didMoveToWindow", (IMP)TEHomeGrabberDidMoveToWindowHook);
    TEHookClassSelector("CSHomeAffordanceView", "layoutSubviews", (IMP)TEHomeAffordanceLayoutSubviewsHook);

    // 12. 隐藏锁屏 / 通知栏右上角控制中心抓手（小横条）
    TEHookClassSelector("CSTeachableMomentsContainerViewController", "viewDidLoad", (IMP)TECSTeachableViewDidLoadHook);
    TEHookClassSelector("CSTeachableMomentsContainerViewController", "_setControlCenterTutorsHidden:", (IMP)TECSSetTutorsHiddenHook);
    TEHookClassSelector("CSTeachableMomentsContainerView", "_addControlCenterTutors", (IMP)TECSTeachableAddTutorsHook);

    // 13. 文件夹背景透明化（打开文件夹面板/全屏背景 + 主界面文件夹图标背景）
    TERegisterFolderBackgroundHooks("SBFolderBackgroundView");
    TERegisterFolderBackgroundHooks("SBFolderControllerBackgroundView");
    TEHookClassSelector("SBFolderIconImageView", "layoutSubviews", (IMP)TEFolderIconLayoutSubviewsHook);
    TEHookClassSelector("SBFolderIconImageView", "didMoveToWindow", (IMP)TEFolderIconDidMoveToWindowHook);
    TEHookClassSelector("SBFolderIconImageView", "_updateCurrentBackgroundStyle", (IMP)TEFolderIconUpdateBackgroundStyleHook);
    TEHookClassSelector("SBFolderIconImageView", "setBackgroundAndIconGridImageAlpha:", (IMP)TEFolderIconSetBackgroundAlphaHook);
    TEHookClassSelector("SBFolderIconImageView", "setBackgroundView:", (IMP)TEFolderIconSetBackgroundViewHook);

    // 14. 从文件夹内启动 App 后自动关闭文件夹
    TEHookClassSelector("SBUIController", "activateApplication:fromIcon:location:activationSettings:actions:", (IMP)TEActivateApplicationFromIconHook);

    // 15. 禁用锁屏左滑相机
    TEHookClassMethod("SBDashBoardCameraPageViewController", "isAvailableForConfiguration", (IMP)TECameraPageAvailableHook);
    TEHookClassSelector("CSCoverSheetViewController", "_eligiblePageViewControllers", (IMP)TEEligiblePagesHook);
    TEHookClassSelector("CSCoverSheetViewController", "_setAllowedPageViewControllers:", (IMP)TESetAllowedPagesHook);
    // 锁屏横向分页夹在主页面，向左滑不再出现相机页回弹/位移
    TEHookClassSelector("CSCoverSheetView", "coverSheetScrollView:shouldSetContentOffset:animated:", (IMP)TECoverSheetShouldSetOffsetHook);
    TEHookClassSelector("CSCoverSheetView", "_scrollView:adjustedOffsetForOffset:translation:startPoint:locationInView:horizontalVelocity:verticalVelocity:", (IMP)TECoverSheetAdjustedOffsetHook);
    TEHookClassSelector("CSCoverSheetView", "scrollViewWillEndDragging:withVelocity:targetContentOffset:", (IMP)TECoverSheetWillEndDraggingHook);
    TEHookClassSelector("CSScrollView", "setContentOffset:", (IMP)TECSScrollViewSetOffsetHook);
    TEHookClassSelector("CSScrollView", "setContentOffset:animated:", (IMP)TECSScrollViewSetOffsetAnimatedHook);

    // 16. 隐藏应用间跳转后的“返回前一个 App”文字导航
    TEHookClassMethod("SBDeviceApplicationSceneStatusBarBreadcrumbProvider", "_shouldAddBreadcrumbToActivatingSceneEntity:sceneHandle:withTransitionContext:", (IMP)TEBreadcrumbShouldAddHook);
    TEHookClassSelector("SBDeviceApplicationSceneStatusBarBreadcrumbProvider", "hasBreadcrumb", (IMP)TEBreadcrumbHasHook);
    TEHookClassSelector("SBDeviceApplicationSceneStatusBarBreadcrumbProvider", "_hasPrimaryBreadcrumb", (IMP)TEBreadcrumbHasHook);
    TEHookClassSelector("SBDeviceApplicationSceneStatusBarBreadcrumbProvider", "_hasSecondaryBreadcrumb", (IMP)TEBreadcrumbHasHook);
    TEHookClassSelector("SBDeviceApplicationSceneStatusBarBreadcrumbProvider", "breadcrumbTitle", (IMP)TEBreadcrumbTitleHook);
    TEHookClassSelector("SBDeviceApplicationSceneStatusBarBreadcrumbProvider", "breadcrumbSecondaryTitle", (IMP)TEBreadcrumbTitleHook);

    // 17. 隐藏状态栏相机 / 麦克风提示点
    TEHookClassSelector("SBRecordingIndicatorManager", "setIndicatorVisible:", (IMP)TERecordIndicatorSetVisibleHook);
    TEHookClassSelector("SBRecordingIndicatorManager", "setIndicatorVisible:allowStatusBarDelayForCameraApp:", (IMP)TERecordIndicatorSetVisibleDelayHook);
    TEHookClassSelector("SBRecordingIndicatorManager", "isIndicatorVisible", (IMP)TERecordIndicatorIsVisibleHook);
    TEHookClassSelector("SBRecordingIndicatorViewController", "updateIndicatorVisibility:", (IMP)TERecordIndicatorVCUpdateHook);
    TEHookClassSelector("SBRecordingIndicatorViewController", "updateIndicatorVisibility:skipFadeOutAnimation:", (IMP)TERecordIndicatorVCUpdateSkipHook);
    TEHookClassSelector("SBRecordingIndicatorViewController", "updateIndicatorVisibilityWithFastFadeAnimation:", (IMP)TERecordIndicatorVCUpdateHook);
    TEHookClassSelector("_UIStatusBarSensorActivityView", "setAlpha:", (IMP)TESensorActivityViewSetAlphaHook);
    TEHookClassSelector("_UIStatusBarSensorActivityView", "setHidden:", (IMP)TESensorActivityViewSetHiddenHook);
    TEHookClassSelector("_UIStatusBarSensorActivityView", "didMoveToWindow", (IMP)TESensorActivityViewDidMoveHook);
    TEHookClassSelector("_UIStatusBarSensorActivityView", "layoutSubviews", (IMP)TESensorActivityViewLayoutHook);
    TEHookClassSelector("_UIStatusBarSensorActivityView", "intrinsicContentSize", (IMP)TESensorActivityViewIntrinsicSizeHook);

    // 18. 隐藏控制中心顶部传感器使用记录（“相机，最近” / “麦克风，最近”）
    TEHookClassSelector("SBControlCenterController", "activityDidChangeForSensorActivityDataProvider:", (IMP)TEControlCenterSensorChangeHook);
    TEHookClassSelector("CCUIModularControlCenterOverlayViewController", "_updateSensorActivityStatusForHeaderPocketView", (IMP)TECCOverlayUpdateSensorStatusHook);
    TEHookClassSelector("CCUIHeaderPocketView", "addSensorStatusForStatusType:sensorActivityData:", (IMP)TECCPocketAddSensorStatusHook);
    TEHookClassSelector("CCUIHeaderPocketView", "setSensorStatusViewAlpha:", (IMP)TECCPocketSetSensorAlphaHook);
    TEHookClassSelector("CCUIHeaderPocketView", "layoutSubviews", (IMP)TECCPocketLayoutHook);
    TEHookClassSelector("CCUISensorStatusView", "configureStatusForSensorType:sensorActivityData:", (IMP)TECCSensorStatusConfigureHook);
    TEHookClassSelector("CCUISensorStatusView", "setDisplayingSensorStatus:", (IMP)TECCSensorStatusSetDisplayingHook);
    TEHookClassSelector("CCUISensorStatusView", "setAlpha:", (IMP)TECCSensorStatusSetAlphaHook);
    TEHookClassSelector("CCUISensorStatusView", "setHidden:", (IMP)TECCSensorStatusSetHiddenHook);
    TEHookClassSelector("CCUISensorStatusView", "didMoveToWindow", (IMP)TECCSensorStatusDidMoveHook);

    // 19. 隐藏状态栏运营商名称（中国移动等）：SBTelephonyManager 置空格 + _UIStatusBarStringView 文本 setter 拦截
    TEHookClassSelector("SBTelephonyManager", "_reallySetOperatorName:", (IMP)TECarrierOperatorNameSetHook);
    TEHookClassSelector("SBTelephonyManager", "_reallySetOperatorName:forSlot:", (IMP)TECarrierOperatorNameForSlotHook);
    TEHookClassSelector("SBTelephonyManager", "operatorName", (IMP)TECarrierOperatorNameGetHook);
    TEHookClassSelector("_UIStatusBarStringView", "setText:", (IMP)TEStatusBarStringViewSetTextHook);
    TEHookClassSelector("_UIStatusBarStringView", "setAttributedText:", (IMP)TEStatusBarStringViewSetAttributedTextHook);
}
#pragma mark - 状态栏自定义（网速 / 电池温度电流 / 充电瓦数 / 自定义时间）

static NSString * const kNetSpeedEnabledKey = @"netSpeedEnabled";
static NSString * const kNetSpeedLayoutKey = @"netSpeedLayout";
static NSString * const kNetSpeedSwapKey = @"netSpeedSwap";
static NSString * const kNetSpeedShowOnLockKey = @"netSpeedShowOnLockScreen";
static NSString * const kNetSpeedFontSizeKey = @"netSpeedFontSize";
static NSString * const kNetSpeedWeightKey = @"netSpeedWeight";
static NSString * const kNetSpeedBoldKey = @"netSpeedBold";
static NSString * const kNetUpPrefixKey = @"netUpPrefix";
static NSString * const kNetDownPrefixKey = @"netDownPrefix";
static NSString * const kNetPrefixKey = @"netPrefix";

static NSString * const kBatteryInfoEnabledKey = @"batteryInfoEnabled";
static NSString * const kBatteryInfoLayoutKey = @"batteryInfoLayout";
static NSString * const kBatteryInfoSwapKey = @"batteryInfoSwap";
static NSString * const kBatteryInfoShowOnLockKey = @"batteryInfoShowOnLockScreen";
static NSString * const kBatteryInfoFontSizeKey = @"batteryInfoFontSize";
static NSString * const kBatteryInfoWeightKey = @"batteryInfoWeight";
static NSString * const kBatteryInfoBoldKey = @"batteryInfoBold";
static NSString * const kBatteryTempPrefixKey = @"batteryTempPrefix";
static NSString * const kBatteryCurrentPrefixKey = @"batteryCurrentPrefix";
static NSString * const kBatteryPrefixKey = @"batteryPrefix";
static NSString * const kBatteryPercent16Key = @"batteryPercent16Enabled";

static NSString * const kChargePowerEnabledKey = @"chargePowerEnabled";
static NSString * const kChargePowerShowOnLockKey = @"chargePowerShowOnLockScreen";
static NSString * const kChargePowerPrefixKey = @"chargePowerPrefix";
static NSString * const kChargePowerFontSizeKey = @"chargePowerFontSize";
static NSString * const kChargePowerWeightKey = @"chargePowerWeight";
static NSString * const kChargePowerBoldKey = @"chargePowerBold";

static NSString * const kTimeOverlayEnabledKey = @"timeOverlayEnabled";
static NSString * const kTimeOverlayShowOnLockKey = @"timeOverlayShowOnLockScreen";
static NSString * const kTimeOverlayFontSizeKey = @"timeOverlayFontSize";
static NSString * const kTimeOverlayWeightKey = @"timeOverlayWeight";
static NSString * const kTimeOverlayBoldKey = @"timeOverlayBold";

// 系统图标位置/缩放设置
static NSString * const kSysIconMoveStepKey = @"sysIconMoveStep";
static NSString * const kSysIconOffsetXKey = @"sysIconOffsetX";
static NSString * const kSysIconOffsetYKey = @"sysIconOffsetY";
static NSString * const kSysIconScaleKey = @"sysIconScale";

static NSString * const kOverlayMoveStepKey = @"overlayMoveStep";
static NSString * const kOverlayMetricsVersionKey = @"overlayMetricsVersion";
static const int kTEOverlayMetricsVersion = 2;

static const double kTEFontSizeMin = 5.0;
static const double kTEFontSizeMaxDefault = 15.0;
static const double kTEFontSizeMaxTime = 20.0;
static const double kTEDefaultFontSize = 12.0;
static const double kTEDefaultTimeFontSize = 20.0;
static const int kTEWeightMin = 5;
static const int kTEWeightMax = 15;
static const int kTEDefaultWeightLevel = 10;
static const int kTEDefaultTimeWeightLevel = 13;
static const double kTEPositionStepMin = 1.0;
static const double kTEPositionStepMax = 20.0;
static const double kTEPositionStepDefault = 1.0;
static const double kTEIconScaleMin = 50.0;
static const double kTEIconScaleMax = 200.0;
static const double kTEIconScaleDefault = 100.0;
static const double kTEIconScaleStep = 5.0;
static const CGFloat kTEIconOffsetXMin = -200.0;
static const CGFloat kTEIconOffsetXMax = 200.0;
static const CGFloat kTEIconOffsetYMin = -60.0;
static const CGFloat kTEIconOffsetYMax = 60.0;

static NSString * const kTENetGroupLabel = @"状态栏网速";
static NSString * const kTEBatteryGroupLabel = @"电池温度与实时电流";
static NSString * const kTEChargeGroupLabel = @"充电瓦数";
static NSString * const kTETimeGroupLabel = @"自定义时间";

typedef NS_ENUM(NSInteger, TEStatusOverlayKind) {
    TEStatusOverlayKindNetwork = 0,
    TEStatusOverlayKindBattery = 1,
    TEStatusOverlayKindCharge = 2,
    TEStatusOverlayKindTime = 3,
};
static const int kTEStatusOverlayKindCount = 4;

typedef struct {
    BOOL hasTemp;
    double tempC;
    BOOL hasCurrent;
    double currentMA;
    BOOL hasVoltage;
    double voltageMV;
    BOOL charging;
    BOOL externalConnected;
    BOOL hasPercent;
    double percent;
} TEBatteryMetrics;

typedef struct {
    char name[IFNAMSIZ];
    uint32_t ibytes;
    uint32_t obytes;
} TENetIfState;

static NSString *TEOverlayXKey(TEStatusOverlayKind kind);
static NSString *TEOverlayYKey(TEStatusOverlayKind kind);

static dispatch_source_t gTEOverlayTimer = NULL;
static dispatch_source_t gTEStatusCheckTimer = NULL;
static BOOL gTEOverlayServicesStarted = NO;

static TENetIfState gTENetIfStates[16];
static int gTENetIfStateCount = 0;
static CFAbsoluteTime gTENetLastSampleTime = 0.0;
static double gTENetUpBytesPerSec = 0.0;
static double gTENetDownBytesPerSec = 0.0;

static double TEFontSizeMaxForKey(NSString *key) {
    return [key isEqualToString:kTimeOverlayFontSizeKey] ? kTEFontSizeMaxTime : kTEFontSizeMaxDefault;
}

static double TEClampedFontSizeWithMax(double size, double defaultSize, double maxSize) {
    if (!isfinite(size) || size <= 0.0) return defaultSize;
    return MIN(MAX(size, kTEFontSizeMin), maxSize);
}

static int TEClampedWeightLevel(int level) {
    return MIN(MAX(level, kTEWeightMin), kTEWeightMax);
}

static UIFontWeight TEWeightValueForLevel(int level) {
    static const CGFloat weights[11] = {
        -0.80, -0.60, -0.40, -0.20, 0.00,
         0.10,  0.23,  0.30,  0.40, 0.50, 0.62
    };
    int idx = TEClampedWeightLevel(level) - kTEWeightMin;
    return (UIFontWeight)weights[idx];
}

static NSString *TEWeightNameForLevel(int level) {
    static NSArray<NSString *> *names = nil;
    if (!names) {
        names = [@[@"极细", @"很细", @"细", @"偏细", @"常规",
                   @"中等", @"稍粗", @"粗", @"很粗", @"特粗", @"最粗"] retain];
    }
    return names[TEClampedWeightLevel(level) - kTEWeightMin];
}

static void TEMigrateOverlayPrefsIfNeeded(void) {
    static BOOL sMigrated = NO;
    if (sMigrated) return;
    sMigrated = YES;
    if (TEPrefInt(kOverlayMetricsVersionKey, 0) >= kTEOverlayMetricsVersion) return;

    // 旧版粗细档位为 1~10，新版为 5~15；旧版 5（常规）对应新版 10（常规）。
    NSArray<NSString *> *weightKeys = @[kNetSpeedWeightKey, kBatteryInfoWeightKey,
                                        kChargePowerWeightKey, kTimeOverlayWeightKey];
    for (NSString *key in weightKeys) {
        double raw = 0.0;
        if (!TEPrefDoubleValue(key, &raw)) continue;
        int old = (int)llround(raw);
        if (old >= 1 && old <= 10) {
            int mapped = (old <= 4) ? (old + 4) : (old + 5);
            TESetPrefDouble(key, (double)TEClampedWeightLevel(mapped));
        }
    }

    // 旧版可手动拖动得到小数坐标，升级后统一取整，保证每次 +/- 步进显示整洁。
    for (int i = 0; i < kTEStatusOverlayKindCount; i++) {
        TEStatusOverlayKind kind = (TEStatusOverlayKind)i;
        double x = 0.0, y = 0.0;
        BOOL hasX = TEPrefDoubleValue(TEOverlayXKey(kind), &x);
        BOOL hasY = TEPrefDoubleValue(TEOverlayYKey(kind), &y);
        if (hasX) TESetPrefDouble(TEOverlayXKey(kind), round(x));
        if (hasY) TESetPrefDouble(TEOverlayYKey(kind), round(y));
    }
    TESetPrefDouble(kOverlayMetricsVersionKey, (double)kTEOverlayMetricsVersion);
}

static NSString *TEPrefixTrim(NSString *value) {
    return [(value ?: @"") stringByTrimmingCharactersInSet:
            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static BOOL TEPrefHasValue(NSString *key) {
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)kTEPrefsDomain);
    if (!value) return NO;
    CFRelease(value);
    return YES;
}

static NSString *TEPrefixCombineOldKeys(NSString *keyA, NSString *defaultA,
                                        NSString *keyB, NSString *defaultB) {
    NSString *a = TEPrefixTrim(TEPrefString(keyA, defaultA));
    NSString *b = TEPrefixTrim(TEPrefString(keyB, defaultB));
    if (a.length == 0 && b.length == 0) return @"";
    return [NSString stringWithFormat:@"%@,%@", a, b];
}

static void TEMigratePrefixKeysIfNeeded(void) {
    static BOOL sMigrated = NO;
    if (sMigrated) return;
    sMigrated = YES;

    if (!TEPrefHasValue(kNetPrefixKey)) {
        TESetPrefString(kNetPrefixKey,
                        TEPrefixCombineOldKeys(kNetUpPrefixKey, @"↑", kNetDownPrefixKey, @"↓"));
    }
    if (!TEPrefHasValue(kBatteryPrefixKey)) {
        TESetPrefString(kBatteryPrefixKey,
                        TEPrefixCombineOldKeys(kBatteryTempPrefixKey, @"温度",
                                               kBatteryCurrentPrefixKey, @"电流"));
    }
    if (!TEPrefHasValue(kChargePowerPrefixKey)) {
        TESetPrefString(kChargePowerPrefixKey, @"充电");
    } else {
        NSString *raw = TEPrefString(kChargePowerPrefixKey, @"充电");
        NSString *trimmed = TEPrefixTrim(raw);
        if (![trimmed isEqualToString:raw]) TESetPrefString(kChargePowerPrefixKey, trimmed);
    }
}

static NSArray<NSString *> *TEPrefixPairFromRaw(NSString *raw) {
    NSString *s = raw ?: @"";
    NSRange comma = [s rangeOfString:@","];
    if (comma.location == NSNotFound) {
        return @[TEPrefixTrim(s), @""];
    }
    NSString *first = TEPrefixTrim([s substringToIndex:comma.location]);
    NSString *second = TEPrefixTrim([s substringFromIndex:comma.location + 1]);
    return @[first ?: @"", second ?: @""];
}

static NSString *TEPrefixPartForKey(NSString *key, NSString *defaultRaw, NSUInteger index) {
    TEMigratePrefixKeysIfNeeded();
    NSArray<NSString *> *parts = TEPrefixPairFromRaw(TEPrefString(key, defaultRaw));
    return index < parts.count ? parts[index] : @"";
}

static NSString *TESinglePrefixForKey(NSString *key, NSString *defaultRaw) {
    TEMigratePrefixKeysIfNeeded();
    return TEPrefixTrim(TEPrefString(key, defaultRaw));
}

static NSString *TEPrefixDefaultForKey(NSString *key) {
    if ([key isEqualToString:kNetPrefixKey]) return @"↑,↓";
    if ([key isEqualToString:kBatteryPrefixKey]) return @"温度,电流";
    if ([key isEqualToString:kChargePowerPrefixKey]) return @"充电";
    return @"";
}

static int TEOverlayWeightPref(NSString *key, NSString *legacyBoldKey) {
    TEMigrateOverlayPrefsIfNeeded();
    double raw = 0.0;
    if (TEPrefDoubleValue(key, &raw)) {
        int v = (int)llround(raw);
        // 兼容极端旧值：仍落在 1~4 的值按旧档位换算
        if (v >= 1 && v <= 4) v += 4;
        return TEClampedWeightLevel(v);
    }
    int def = [key isEqualToString:kTimeOverlayWeightKey] ? kTEDefaultTimeWeightLevel : kTEDefaultWeightLevel;
    return TEPrefBool(legacyBoldKey, NO) ? kTEWeightMax : def;
}

static double TEOverlayFontSizePref(NSString *key) {
    double def = [key isEqualToString:kTimeOverlayFontSizeKey] ? kTEDefaultTimeFontSize : kTEDefaultFontSize;
    return round(TEClampedFontSizeWithMax(TEPrefDouble(key, def), def, TEFontSizeMaxForKey(key)));
}

static NSString *TEOverlayMoveStepKey(TEStatusOverlayKind kind) {
    switch (kind) {
        case TEStatusOverlayKindNetwork: return @"netSpeedMoveStep";
        case TEStatusOverlayKindBattery: return @"batteryInfoMoveStep";
        case TEStatusOverlayKindCharge: return @"chargePowerMoveStep";
        case TEStatusOverlayKindTime: return @"timeOverlayMoveStep";
    }
    return @"netSpeedMoveStep";
}

static double TEOverlayPositionStepPrefForKind(TEStatusOverlayKind kind) {
    TEMigrateOverlayPrefsIfNeeded();
    double step = 0.0;
    if (!TEPrefDoubleValue(TEOverlayMoveStepKey(kind), &step)) {
        step = TEPrefDouble(kOverlayMoveStepKey, kTEPositionStepDefault);
    }
    step = round(step);
    if (!isfinite(step) || step <= 0.0) step = kTEPositionStepDefault;
    return MIN(MAX(step, kTEPositionStepMin), kTEPositionStepMax);
}

static double TEIconMoveStepPref(void) {
    double step = round(TEPrefDouble(kSysIconMoveStepKey, kTEPositionStepDefault));
    if (!isfinite(step) || step <= 0.0) step = kTEPositionStepDefault;
    return MIN(MAX(step, kTEPositionStepMin), kTEPositionStepMax);
}

static double TEIconScalePref(void) {
    double v = round(TEPrefDouble(kSysIconScaleKey, kTEIconScaleDefault));
    if (!isfinite(v) || v <= 0.0) v = kTEIconScaleDefault;
    return MIN(MAX(v, kTEIconScaleMin), kTEIconScaleMax);
}

static CGPoint TEIconOffsetPref(void) {
    double x = round(TEPrefDouble(kSysIconOffsetXKey, 0.0));
    double y = round(TEPrefDouble(kSysIconOffsetYKey, 0.0));
    if (!isfinite(x)) x = 0.0;
    if (!isfinite(y)) y = 0.0;
    x = MIN(MAX(x, (double)kTEIconOffsetXMin), (double)kTEIconOffsetXMax);
    y = MIN(MAX(y, (double)kTEIconOffsetYMin), (double)kTEIconOffsetYMax);
    return CGPointMake((CGFloat)x, (CGFloat)y);
}

static void TEPrefsChangeIconMoveStep(double delta) {
    double step = TEIconMoveStepPref() + delta;
    step = MIN(MAX(round(step), kTEPositionStepMin), kTEPositionStepMax);
    TESetPrefDouble(kSysIconMoveStepKey, step);
}

static void TEPrefsChangeIconScale(double delta) {
    double v = TEIconScalePref() + delta;
    v = MIN(MAX(v, kTEIconScaleMin), kTEIconScaleMax);
    TESetPrefDouble(kSysIconScaleKey, v);
}

static void TEPrefsChangeIconOffset(CGFloat dx, CGFloat dy) {
    CGPoint p = TEIconOffsetPref();
    p.x = MIN(MAX(p.x + dx, kTEIconOffsetXMin), kTEIconOffsetXMax);
    p.y = MIN(MAX(p.y + dy, kTEIconOffsetYMin), kTEIconOffsetYMax);
    TESetPrefDouble(kSysIconOffsetXKey, (double)p.x);
    TESetPrefDouble(kSysIconOffsetYKey, (double)p.y);
}

static CGPoint TEOverlayDefaultOrigin(TEStatusOverlayKind kind) {
    switch (kind) {
        case TEStatusOverlayKindNetwork: return CGPointMake(6.0, 2.0);
        case TEStatusOverlayKindBattery: return CGPointMake(6.0, 34.0);
        case TEStatusOverlayKindCharge: return CGPointMake(356.0, 2.0);
        case TEStatusOverlayKindTime: return CGPointMake(6.0, 2.0);
    }
    return CGPointMake(6.0, 2.0);
}

static NSString *TEOverlayXKey(TEStatusOverlayKind kind) {
    switch (kind) {
        case TEStatusOverlayKindNetwork: return @"netSpeedX";
        case TEStatusOverlayKindBattery: return @"batteryInfoX";
        case TEStatusOverlayKindCharge: return @"chargePowerX";
        case TEStatusOverlayKindTime: return @"timeOverlayX";
    }
    return @"netSpeedX";
}

static NSString *TEOverlayYKey(TEStatusOverlayKind kind) {
    switch (kind) {
        case TEStatusOverlayKindNetwork: return @"netSpeedY";
        case TEStatusOverlayKindBattery: return @"batteryInfoY";
        case TEStatusOverlayKindCharge: return @"chargePowerY";
        case TEStatusOverlayKindTime: return @"timeOverlayY";
    }
    return @"netSpeedY";
}

static CGPoint TEOverlaySavedOrigin(TEStatusOverlayKind kind) {
    double x = 0.0;
    double y = 0.0;
    if (TEPrefDoubleValue(TEOverlayXKey(kind), &x) && TEPrefDoubleValue(TEOverlayYKey(kind), &y)) {
        return CGPointMake(x, y);
    }
    return TEOverlayDefaultOrigin(kind);
}

static void TEOverlaySaveOrigin(TEStatusOverlayKind kind, CGPoint origin) {
    TESetPrefDouble(TEOverlayXKey(kind), origin.x);
    TESetPrefDouble(TEOverlayYKey(kind), origin.y);
}

static CGFloat TETimeSmallFontSize(CGFloat bigSize) {
    return MAX(6.0, round(bigSize * 0.52));
}

static CGSize TEPrefsEstimatedOverlaySize(TEStatusOverlayKind kind) {
    if (kind == TEStatusOverlayKindTime) {
        CGFloat bigSize = (CGFloat)TEOverlayFontSizePref(kTimeOverlayFontSizeKey);
        CGFloat smallSize = TETimeSmallFontSize(bigSize);
        int weight = TEOverlayWeightPref(kTimeOverlayWeightKey, kTimeOverlayBoldKey);
        UIFont *bigFont = [UIFont monospacedDigitSystemFontOfSize:bigSize weight:TEWeightValueForLevel(weight)];
        UIFont *smallFont = [UIFont systemFontOfSize:smallSize weight:TEWeightValueForLevel(weight)];
        CGSize bigSz = [@"88:88" sizeWithAttributes:@{NSFontAttributeName: bigFont}];
        CGSize weekSz = [@"周日" sizeWithAttributes:@{NSFontAttributeName: smallFont}];
        CGSize dateSz = [@"88/88" sizeWithAttributes:@{NSFontAttributeName: smallFont}];
        CGSize lunarSz = [@"冬月廿八" sizeWithAttributes:@{NSFontAttributeName: smallFont}];
        CGFloat bigH = ceil(bigFont.lineHeight);
        CGFloat smallH = ceil(smallFont.lineHeight);
        CGFloat topRowW = ceil(bigSz.width) + 2.0 + ceil(weekSz.width);
        CGFloat bottomRowW = 2.0 + ceil(dateSz.width) + 2.0 + ceil(lunarSz.width);
        CGFloat w = MAX(topRowW, bottomRowW);
        CGFloat h = bigH + smallH - 2.0;
        return CGSizeMake(MAX(12.0, w + 12.0), MAX(10.0, h + 4.0));
    }

    NSString *sample = nil;
    BOOL multiline = NO;
    CGFloat fontSize = (CGFloat)kTEDefaultFontSize;
    int weightLevel = kTEDefaultWeightLevel;

    if (kind == TEStatusOverlayKindNetwork) {
        fontSize = (CGFloat)TEOverlayFontSizePref(kNetSpeedFontSizeKey);
        weightLevel = TEOverlayWeightPref(kNetSpeedWeightKey, kNetSpeedBoldKey);
        NSString *upPrefix = TEPrefixPartForKey(kNetPrefixKey, @"↑,↓", 0);
        NSString *downPrefix = TEPrefixPartForKey(kNetPrefixKey, @"↑,↓", 1);
        NSString *upLine = [NSString stringWithFormat:@"%@999.99MB/s", upPrefix ?: @""];
        NSString *downLine = [NSString stringWithFormat:@"%@999.99MB/s", downPrefix ?: @""];
        BOOL swap = TEPrefBool(kNetSpeedSwapKey, NO);
        NSString *first = swap ? downLine : upLine;
        NSString *second = swap ? upLine : downLine;
        int layout = TEPrefInt(kNetSpeedLayoutKey, 0);
        if (layout == 1) {
            sample = [NSString stringWithFormat:@"%@  %@", first, second];
            multiline = NO;
        } else {
            sample = [NSString stringWithFormat:@"%@\n%@", first, second];
            multiline = YES;
        }
    } else if (kind == TEStatusOverlayKindBattery) {
        fontSize = (CGFloat)TEOverlayFontSizePref(kBatteryInfoFontSizeKey);
        weightLevel = TEOverlayWeightPref(kBatteryInfoWeightKey, kBatteryInfoBoldKey);
        NSString *tempPrefix = TEPrefixPartForKey(kBatteryPrefixKey, @"温度,电流", 0);
        NSString *currPrefix = TEPrefixPartForKey(kBatteryPrefixKey, @"温度,电流", 1);
        NSString *line1 = [NSString stringWithFormat:@"%@99.9°", tempPrefix ?: @""];
        NSString *line2 = [NSString stringWithFormat:@"%@9999mA", currPrefix ?: @""];
        BOOL swap = TEPrefBool(kBatteryInfoSwapKey, NO);
        NSString *first = swap ? line2 : line1;
        NSString *second = swap ? line1 : line2;
        int layout = TEPrefInt(kBatteryInfoLayoutKey, 0);
        if (layout == 1) {
            sample = [NSString stringWithFormat:@"%@  %@", first, second];
            multiline = NO;
        } else {
            sample = [NSString stringWithFormat:@"%@\n%@", first, second];
            multiline = YES;
        }
    } else {
        fontSize = (CGFloat)TEOverlayFontSizePref(kChargePowerFontSizeKey);
        weightLevel = TEOverlayWeightPref(kChargePowerWeightKey, kChargePowerBoldKey);
        NSString *prefix = TESinglePrefixForKey(kChargePowerPrefixKey, @"充电");
        sample = [NSString stringWithFormat:@"%@99.9W", prefix ?: @""];
        multiline = NO;
    }

    UILabel *probe = [[UILabel alloc] initWithFrame:CGRectZero];
    probe.font = [UIFont monospacedDigitSystemFontOfSize:fontSize
                                                  weight:TEWeightValueForLevel(weightLevel)];
    probe.numberOfLines = multiline ? 0 : 1;
    probe.text = sample;
    CGSize natural = [probe sizeThatFits:CGSizeMake(1000.0, 1000.0)];
    [probe release];
    return CGSizeMake(MAX(12.0, ceil(natural.width) + 12.0),
                      MAX(10.0, ceil(natural.height) + 4.0));
}

static CGPoint TEClampPrefsPosition(TEStatusOverlayKind kind, CGPoint p) {
    CGSize screen = [UIScreen mainScreen].bounds.size;
    CGSize winSize = TEPrefsEstimatedOverlaySize(kind);
    CGFloat maxX = MAX(0.0, screen.width - winSize.width);
    CGFloat maxY = MAX(0.0, screen.height - winSize.height);
    p.x = MIN(MAX(0.0, p.x), maxX);
    p.y = MIN(MAX(0.0, p.y), maxY);
    return p;
}

#pragma mark 设置页：摘要 / 位图化调节面板

static void TEPrefsPresentPrefixEditor(id controller, NSString *key, NSString *title, NSString *placeholder) {
    if (![controller isKindOfClass:[UIViewController class]]) return;
    UIViewController *vc = (UIViewController *)controller;
    NSString *current = TEPrefString(key, TEPrefixDefaultForKey(key));
    NSString *message = [key isEqualToString:kChargePowerPrefixKey]
        ? @"留空表示不显示前缀，可填文字或符号"
        : @"多个前缀用英文逗号 , 分割，留空表示不显示前缀";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    __block UITextField *inputField = nil;
    __block UIViewController *blockVC = vc;
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.text = current;
        textField.placeholder = placeholder;
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
        inputField = textField;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        (void)action;
        NSString *newValue = inputField ? (inputField.text ?: @"") : @"";
        TESetPrefString(key, newValue);
        TEPostOverlayPrefsChanged();
        TEPrefsRefreshOverlaySettingsUI(blockVC);
    }]];
    [vc presentViewController:alert animated:YES completion:nil];
}

static void TEPrefsChangeFontSize(NSString *key, double delta) {
    double current = TEOverlayFontSizePref(key);
    double maxSize = TEFontSizeMaxForKey(key);
    double next = MIN(MAX(current + delta, kTEFontSizeMin), maxSize);
    TESetPrefDouble(key, next);
}

static void TEPrefsChangeWeight(NSString *key, NSString *legacyBoldKey, int delta) {
    int current = TEOverlayWeightPref(key, legacyBoldKey);
    int next = TEClampedWeightLevel(current + delta);
    TESetPrefDouble(key, (double)next);
}

static void TEPrefsChangePosition(TEStatusOverlayKind kind, CGFloat dx, CGFloat dy) {
    CGPoint p = TEOverlaySavedOrigin(kind);
    p.x = round(p.x + dx);
    p.y = round(p.y + dy);
    p = TEClampPrefsPosition(kind, p);
    TEOverlaySaveOrigin(kind, p);
}

static void TEPrefsChangeMoveStep(TEStatusOverlayKind kind, double delta) {
    double step = TEOverlayPositionStepPrefForKind(kind) + delta;
    step = MIN(MAX(step, kTEPositionStepMin), kTEPositionStepMax);
    TESetPrefDouble(TEOverlayMoveStepKey(kind), step);
}

static void TEPrefsGetKindPrefKeys(TEStatusOverlayKind kind, NSString **fontKey, NSString **weightKey,
                                   NSString **legacyBoldKey, NSString **title, NSString **prefixKey) {
    switch (kind) {
        case TEStatusOverlayKindNetwork:
            *fontKey = kNetSpeedFontSizeKey; *weightKey = kNetSpeedWeightKey;
            *legacyBoldKey = kNetSpeedBoldKey; *title = @"状态栏网速"; *prefixKey = nil; break;
        case TEStatusOverlayKindBattery:
            *fontKey = kBatteryInfoFontSizeKey; *weightKey = kBatteryInfoWeightKey;
            *legacyBoldKey = kBatteryInfoBoldKey; *title = @"电池温度与电流"; *prefixKey = nil; break;
        case TEStatusOverlayKindCharge:
            *fontKey = kChargePowerFontSizeKey; *weightKey = kChargePowerWeightKey;
            *legacyBoldKey = kChargePowerBoldKey; *title = @"充电瓦数"; *prefixKey = nil; break;
        case TEStatusOverlayKindTime:
            *fontKey = kTimeOverlayFontSizeKey; *weightKey = kTimeOverlayWeightKey;
            *legacyBoldKey = kTimeOverlayBoldKey; *title = @"自定义时间"; *prefixKey = nil; break;
    }
}

static void TEPrefsSetSpecifierProperty(id spec, id value, NSString *key) {
    if (!spec) return;
    SEL setSel = NSSelectorFromString(@"setProperty:forKey:");
    if ([spec respondsToSelector:setSel]) {
        ((void (*)(id, SEL, id, id))objc_msgSend)(spec, setSel, value, key);
    }
}

static void TEPrefsSetSpecifierLabel(id spec, NSString *label) {
    if (!spec || !label) return;
    SEL setNameSel = NSSelectorFromString(@"setName:");
    if ([spec respondsToSelector:setNameSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(spec, setNameSel, label);
    }
    TEPrefsSetSpecifierProperty(spec, label, @"label");
}

static NSString *TEPrefsPositionTitleForKind(TEStatusOverlayKind kind) {
    switch (kind) {
        case TEStatusOverlayKindNetwork: return @"网速显示位置";
        case TEStatusOverlayKindBattery: return @"电池显示位置";
        case TEStatusOverlayKindCharge: return @"充电显示位置";
        case TEStatusOverlayKindTime: return @"时间显示位置";
    }
    return @"显示位置";
}

// 网速 / 电池 / 充电 / 时间共用的精简调节面板。
@interface TEOverlayStylePanelController : UIViewController {
    TEStatusOverlayKind _kind;
    __unsafe_unretained UIViewController *_presenter;
    UIView *_cardView;
    UILabel *_summaryLabel;
    UILabel *_fontValueLabel;
    UILabel *_weightValueLabel;
    UILabel *_stepValueLabel;
    UIButton *_stepMinusButton;
    UIButton *_stepPlusButton;
    UIButton *_fontMinusButton;
    UIButton *_fontPlusButton;
    UIButton *_weightMinusButton;
    UIButton *_weightPlusButton;
}
- (id)initWithKind:(TEStatusOverlayKind)kind presenter:(UIViewController *)presenter;
@end

@implementation TEOverlayStylePanelController

- (id)initWithKind:(TEStatusOverlayKind)kind presenter:(UIViewController *)presenter {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _kind = kind;
        _presenter = presenter;
    }
    return self;
}

- (void)dealloc {
    [_cardView release];
    [_summaryLabel release];
    [_fontValueLabel release];
    [_weightValueLabel release];
    [_stepValueLabel release];
    [_stepMinusButton release];
    [_stepPlusButton release];
    [_fontMinusButton release];
    [_fontPlusButton release];
    [_weightMinusButton release];
    [_weightPlusButton release];
    [super dealloc];
}

- (UILabel *)te_labelWithFont:(UIFont *)font color:(UIColor *)color {
    UILabel *l = [[[UILabel alloc] initWithFrame:CGRectZero] autorelease];
    l.backgroundColor = [UIColor clearColor];
    l.font = font;
    l.textColor = color;
    l.numberOfLines = 1;
    return l;
}

- (UIButton *)te_arrowButtonWithTitle:(NSString *)title tag:(NSInteger)tag {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.tag = tag;
    b.backgroundColor = [UIColor secondarySystemFillColor];
    b.layer.cornerRadius = 10.0;
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:24.0 weight:UIFontWeightMedium];
    [b addTarget:self action:@selector(te_arrowTapped:) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (UIView *)te_pillWithMinusTag:(NSInteger)minusTag plusTag:(NSInteger)plusTag
                     minusButton:(UIButton **)outMinus plusButton:(UIButton **)outPlus {
    UIView *pill = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    pill.backgroundColor = [UIColor secondarySystemFillColor];
    pill.layer.cornerRadius = 9.0;
    pill.clipsToBounds = YES;

    UIButton *minus = [UIButton buttonWithType:UIButtonTypeCustom];
    minus.tag = minusTag;
    [minus setTitle:@"−" forState:UIControlStateNormal];
    [minus setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    minus.titleLabel.font = [UIFont systemFontOfSize:24.0 weight:UIFontWeightRegular];
    [minus addTarget:self action:@selector(te_pillTapped:) forControlEvents:UIControlEventTouchUpInside];
    [pill addSubview:minus];

    UIView *divider = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    divider.backgroundColor = [UIColor separatorColor];
    divider.tag = 9001;
    [pill addSubview:divider];

    UIButton *plus = [UIButton buttonWithType:UIButtonTypeCustom];
    plus.tag = plusTag;
    [plus setTitle:@"+" forState:UIControlStateNormal];
    [plus setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    plus.titleLabel.font = [UIFont systemFontOfSize:25.0 weight:UIFontWeightRegular];
    [plus addTarget:self action:@selector(te_pillTapped:) forControlEvents:UIControlEventTouchUpInside];
    [pill addSubview:plus];

    if (outMinus) *outMinus = minus;
    if (outPlus) *outPlus = plus;
    return pill;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];

    _cardView = [[UIView alloc] initWithFrame:CGRectZero];
    _cardView.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    _cardView.layer.cornerRadius = 16.0;
    _cardView.clipsToBounds = YES;
    [self.view addSubview:_cardView];

    UIColor *primary = [UIColor labelColor];
    UIColor *secondary = [UIColor secondaryLabelColor];

    UILabel *currentTag = [self te_labelWithFont:[UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold] color:primary];
    currentTag.text = @"当前";
    currentTag.tag = 1001;
    [_cardView addSubview:currentTag];

    _summaryLabel = [[self te_labelWithFont:[UIFont systemFontOfSize:12.0 weight:UIFontWeightRegular] color:secondary] retain];
    _summaryLabel.numberOfLines = 2;
    _summaryLabel.textAlignment = NSTextAlignmentRight;
    _summaryLabel.tag = 1002;
    [_cardView addSubview:_summaryLabel];

    UIView *sep1 = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    sep1.backgroundColor = [UIColor separatorColor];
    sep1.tag = 1010;
    [_cardView addSubview:sep1];

    UILabel *posTag = [self te_labelWithFont:[UIFont systemFontOfSize:16.0 weight:UIFontWeightRegular] color:primary];
    posTag.text = TEPrefsPositionTitleForKind(_kind);
    posTag.tag = 1011;
    [_cardView addSubview:posTag];

    UIView *sep2 = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    sep2.backgroundColor = [UIColor separatorColor];
    sep2.tag = 1020;
    [_cardView addSubview:sep2];

    UIButton *left = [self te_arrowButtonWithTitle:@"←" tag:201];
    UIButton *right = [self te_arrowButtonWithTitle:@"→" tag:202];
    UIButton *up = [self te_arrowButtonWithTitle:@"↑" tag:203];
    UIButton *down = [self te_arrowButtonWithTitle:@"↓" tag:204];
    [_cardView addSubview:left];
    [_cardView addSubview:right];
    [_cardView addSubview:up];
    [_cardView addSubview:down];

    _stepValueLabel = [[self te_labelWithFont:[UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular] color:secondary] retain];
    _stepValueLabel.textAlignment = NSTextAlignmentRight;
    _stepValueLabel.tag = 1022;
    [_cardView addSubview:_stepValueLabel];

    UIView *stepPill = [self te_pillWithMinusTag:301 plusTag:302 minusButton:&_stepMinusButton plusButton:&_stepPlusButton];
    [_stepMinusButton retain]; [_stepPlusButton retain];
    stepPill.tag = 1030;
    [_cardView addSubview:stepPill];

    _fontValueLabel = [[self te_labelWithFont:[UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular] color:secondary] retain];
    _fontValueLabel.textAlignment = NSTextAlignmentLeft;
    _fontValueLabel.tag = 1042;
    [_cardView addSubview:_fontValueLabel];

    UIView *fontPill = [self te_pillWithMinusTag:303 plusTag:304 minusButton:&_fontMinusButton plusButton:&_fontPlusButton];
    [_fontMinusButton retain]; [_fontPlusButton retain];
    fontPill.tag = 1050;
    [_cardView addSubview:fontPill];

    _weightValueLabel = [[self te_labelWithFont:[UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular] color:secondary] retain];
    _weightValueLabel.textAlignment = NSTextAlignmentLeft;
    _weightValueLabel.tag = 1062;
    [_cardView addSubview:_weightValueLabel];

    UIView *weightPill = [self te_pillWithMinusTag:305 plusTag:306 minusButton:&_weightMinusButton plusButton:&_weightPlusButton];
    [_weightMinusButton retain]; [_weightPlusButton retain];
    weightPill.tag = 1070;
    [_cardView addSubview:weightPill];

    UIButton *done = [UIButton buttonWithType:UIButtonTypeSystem];
    done.tag = 1080;
    [done setTitle:@"完成" forState:UIControlStateNormal];
    [done setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
    done.titleLabel.font = [UIFont systemFontOfSize:17.0 weight:UIFontWeightMedium];
    [done addTarget:self action:@selector(te_doneTapped:) forControlEvents:UIControlEventTouchUpInside];
    [_cardView addSubview:done];

    [self te_updateUI];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;
    CGFloat margin = 10.0;
    _cardView.frame = CGRectMake(margin, 8.0, MAX(100.0, w - margin * 2.0), MAX(200.0, h - 16.0));

    CGFloat cw = _cardView.bounds.size.width;
    CGFloat left = 16.0;
    CGFloat right = cw - 16.0;

    UIView *currentTag = [_cardView viewWithTag:1001];
    currentTag.frame = CGRectMake(left, 10.0, 46.0, 44.0);
    _summaryLabel.frame = CGRectMake(left + 48.0, 10.0, cw - left - 48.0 - 14.0, 44.0);

    UIView *sep1 = [_cardView viewWithTag:1010];
    sep1.frame = CGRectMake(left, 58.0, cw - left - 14.0, 0.5);

    UIView *posTag = [_cardView viewWithTag:1011];
    posTag.frame = CGRectMake(left, 66.0, 150.0, 40.0);
    UIView *stepPill = [_cardView viewWithTag:1030];
    stepPill.frame = CGRectMake(right - 86.0, 68.0, 86.0, 36.0);
    _stepValueLabel.frame = CGRectMake(stepPill.frame.origin.x - 6.0 - 62.0, 66.0, 62.0, 40.0);

    CGFloat contentW = cw - left - 14.0;
    CGFloat bw = floor((contentW - 3.0 * 8.0) / 4.0);
    CGFloat by = 112.0, bh = 46.0;
    NSInteger arrowTags[4] = {201, 202, 203, 204};
    for (int i = 0; i < 4; i++) {
        UIView *b = [_cardView viewWithTag:arrowTags[i]];
        b.frame = CGRectMake(left + i * (bw + 8.0), by, bw, bh);
    }

    UIView *sep2 = [_cardView viewWithTag:1020];
    sep2.frame = CGRectMake(left, 168.0, contentW, 0.5);

    CGFloat valueW = 64.0, pillW = 86.0, pairGap = 4.0, groupGap = 24.0;
    CGFloat totalGroupsW = valueW + pairGap + pillW + groupGap + valueW + pairGap + pillW;
    CGFloat groupX = left + floor(MAX(0.0, (contentW - totalGroupsW) * 0.5));
    _fontValueLabel.frame = CGRectMake(groupX, 178.0, valueW, 36.0);
    UIView *fontPill = [_cardView viewWithTag:1050];
    fontPill.frame = CGRectMake(groupX + valueW + pairGap, 180.0, pillW, 36.0);
    CGFloat weightX = groupX + valueW + pairGap + pillW + groupGap;
    _weightValueLabel.frame = CGRectMake(weightX, 178.0, valueW, 36.0);
    UIView *weightPill = [_cardView viewWithTag:1070];
    weightPill.frame = CGRectMake(weightX + valueW + pairGap, 180.0, pillW, 36.0);

    // 三个 pill 内部布局
    NSInteger pillTags[3] = {1030, 1050, 1070};
    for (int i = 0; i < 3; i++) {
        UIView *pill = [_cardView viewWithTag:pillTags[i]];
        CGFloat pw = pill.bounds.size.width;
        CGFloat ph = pill.bounds.size.height;
        UIView *div = [pill viewWithTag:9001];
        div.frame = CGRectMake(floor(pw * 0.5), 6.0, 0.5, ph - 12.0);
        NSInteger tags[2] = {0, 0};
        if (i == 0) { tags[0] = 301; tags[1] = 302; }
        else if (i == 1) { tags[0] = 303; tags[1] = 304; }
        else { tags[0] = 305; tags[1] = 306; }
        UIView *b0 = [pill viewWithTag:tags[0]];
        UIView *b1 = [pill viewWithTag:tags[1]];
        b0.frame = CGRectMake(0.0, 0.0, pw * 0.5, ph);
        b1.frame = CGRectMake(pw * 0.5, 0.0, pw * 0.5, ph);
    }

    UIView *done = [_cardView viewWithTag:1080];
    done.frame = CGRectMake(left, MIN(236.0, MAX(190.0, _cardView.bounds.size.height - 48.0)),
                            contentW, 44.0);
}

- (void)te_setStepperButton:(UIButton *)button enabled:(BOOL)enabled {
    if (!button) return;
    button.enabled = enabled;
    button.alpha = enabled ? 1.0 : 0.28;
}

- (void)te_updateUI {
    if (!_cardView) return;
    NSString *fontKey = nil, *weightKey = nil, *legacyBoldKey = nil, *title = nil, *prefixKey = nil;
    TEPrefsGetKindPrefKeys(_kind, &fontKey, &weightKey, &legacyBoldKey, &title, &prefixKey);
    (void)title; (void)prefixKey;
    double fontSize = TEOverlayFontSizePref(fontKey);
    int weight = TEOverlayWeightPref(weightKey, legacyBoldKey);
    double step = TEOverlayPositionStepPrefForKind(_kind);
    CGPoint pos = TEClampPrefsPosition(_kind, TEOverlaySavedOrigin(_kind));

    _summaryLabel.text = [NSString stringWithFormat:@"位置 X=%.0f · Y=%.0f ｜ 粗细 %d/15（%@） ｜ 字号 %.0f pt",
                          pos.x, pos.y, weight, TEWeightNameForLevel(weight), fontSize];
    _stepValueLabel.text = [NSString stringWithFormat:@"%.0fpt位移", step];
    _fontValueLabel.text = [NSString stringWithFormat:@"%.0fpt字号", fontSize];
    _weightValueLabel.text = [NSString stringWithFormat:@"%d加粗", weight];

    [self te_setStepperButton:_stepMinusButton enabled:step > kTEPositionStepMin];
    [self te_setStepperButton:_stepPlusButton enabled:step < kTEPositionStepMax];
    [self te_setStepperButton:_fontMinusButton enabled:fontSize > kTEFontSizeMin];
    [self te_setStepperButton:_fontPlusButton enabled:fontSize < TEFontSizeMaxForKey(fontKey)];
    [self te_setStepperButton:_weightMinusButton enabled:weight > kTEWeightMin];
    [self te_setStepperButton:_weightPlusButton enabled:weight < kTEWeightMax];
}

- (void)te_commitChange {
    TEPostOverlayPrefsChanged();
    [self te_updateUI];
    if (_presenter) TEPrefsRefreshOverlaySettingsUI(_presenter);
}

- (void)te_arrowTapped:(UIButton *)sender {
    double step = TEOverlayPositionStepPrefForKind(_kind);
    switch (sender.tag) {
        case 201: TEPrefsChangePosition(_kind, -step, 0.0); break;
        case 202: TEPrefsChangePosition(_kind, step, 0.0); break;
        case 203: TEPrefsChangePosition(_kind, 0.0, -step); break;
        case 204: TEPrefsChangePosition(_kind, 0.0, step); break;
        default: break;
    }
    [self te_commitChange];
}

- (void)te_pillTapped:(UIButton *)sender {
    NSString *fontKey = nil, *weightKey = nil, *legacyBoldKey = nil, *title = nil, *prefixKey = nil;
    TEPrefsGetKindPrefKeys(_kind, &fontKey, &weightKey, &legacyBoldKey, &title, &prefixKey);
    (void)title; (void)prefixKey;
    switch (sender.tag) {
        case 301: TEPrefsChangeMoveStep(_kind, -1.0); break;
        case 302: TEPrefsChangeMoveStep(_kind, 1.0); break;
        case 303: TEPrefsChangeFontSize(fontKey, -1.0); break;
        case 304: TEPrefsChangeFontSize(fontKey, 1.0); break;
        case 305: TEPrefsChangeWeight(weightKey, legacyBoldKey, -1); break;
        case 306: TEPrefsChangeWeight(weightKey, legacyBoldKey, 1); break;
        default: break;
    }
    [self te_commitChange];
}

- (void)te_doneTapped:(UIButton *)sender {
    (void)sender;
    UIViewController *presenter = _presenter;
    [self dismissViewControllerAnimated:YES completion:^{
        if (presenter) TEPrefsRefreshOverlaySettingsUI(presenter);
    }];
}

@end

static void TEPrefsPresentStylePanel(id controller, TEStatusOverlayKind kind) {
    if (![controller isKindOfClass:[UIViewController class]]) return;
    UIViewController *presenter = (UIViewController *)controller;
    TEOverlayStylePanelController *panel = [[TEOverlayStylePanelController alloc] initWithKind:kind presenter:presenter];
    panel.modalPresentationStyle = UIModalPresentationPageSheet;
    if (@available(iOS 15.0, *)) {
        UISheetPresentationController *sheet = panel.sheetPresentationController;
        if (sheet) {
            sheet.detents = @[[UISheetPresentationControllerDetent mediumDetent]];
            sheet.prefersGrabberVisible = YES;
            sheet.preferredCornerRadius = 18.0;
        }
    }
    [presenter presentViewController:panel animated:YES completion:nil];
    [panel release];
}

static void TERefreshInlineViewsFromView(UIView *view);
static NSString *TEPrefsSpecifierActionName(id spec);

static UILabel *TECreateInlineLabel(UIFont *font, UIColor *color, NSTextAlignment alignment) {
    UILabel *l = [[[UILabel alloc] initWithFrame:CGRectZero] autorelease];
    l.backgroundColor = [UIColor clearColor];
    l.font = font;
    l.textColor = color;
    l.textAlignment = alignment;
    l.numberOfLines = 1;
    l.lineBreakMode = NSLineBreakByClipping;
    return l;
}

// 设置页直接内嵌的「位置 / 位移步长 / 四方向 / 字号 / 加粗」调节视图
@interface TEOverlayInlineView : UIView {
    TEStatusOverlayKind _kind;
    UILabel *_posLabel;
    UILabel *_stepTitleLabel;
    UILabel *_stepValueLabel;
    UILabel *_fontTitleLabel;
    UILabel *_weightTitleLabel;
    UILabel *_fontValueLabel;
    UILabel *_weightValueLabel;
    UIView *_stepPill;
    UIView *_fontPill;
    UIView *_weightPill;
    UIButton *_stepMinusButton;
    UIButton *_stepPlusButton;
    UIButton *_fontMinusButton;
    UIButton *_fontPlusButton;
    UIButton *_weightMinusButton;
    UIButton *_weightPlusButton;
}
- (id)initWithKind:(TEStatusOverlayKind)kind;
- (TEStatusOverlayKind)kind;
- (void)refresh;
@end

@implementation TEOverlayInlineView

// 三段式步进控件：−  N  +
- (UIView *)te_makeValuePillMinusAction:(SEL)minusSel plusAction:(SEL)plusSel
                            minusButton:(UIButton **)outMinus plusButton:(UIButton **)outPlus
                             valueLabel:(UILabel **)outValue {
    UIView *pill = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    pill.backgroundColor = [UIColor secondarySystemFillColor];
    pill.layer.cornerRadius = 8.0;
    pill.clipsToBounds = YES;

    UIButton *minus = [UIButton buttonWithType:UIButtonTypeCustom];
    minus.tag = 9101;
    [minus setTitle:@"−" forState:UIControlStateNormal];
    [minus setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    minus.titleLabel.font = [UIFont systemFontOfSize:20.0 weight:UIFontWeightRegular];
    [minus addTarget:self action:minusSel forControlEvents:UIControlEventTouchUpInside];
    [pill addSubview:minus];

    UIView *divider = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    divider.backgroundColor = [UIColor separatorColor];
    divider.tag = 9001;
    [pill addSubview:divider];

    UILabel *value = TECreateInlineLabel([UIFont monospacedDigitSystemFontOfSize:15.0 weight:UIFontWeightMedium], [UIColor labelColor], NSTextAlignmentCenter);
    value.tag = 9103;
    [pill addSubview:value];

    UIView *divider2 = [[[UIView alloc] initWithFrame:CGRectZero] autorelease];
    divider2.backgroundColor = [UIColor separatorColor];
    divider2.tag = 9002;
    [pill addSubview:divider2];

    UIButton *plus = [UIButton buttonWithType:UIButtonTypeCustom];
    plus.tag = 9102;
    [plus setTitle:@"+" forState:UIControlStateNormal];
    [plus setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    plus.titleLabel.font = [UIFont systemFontOfSize:21.0 weight:UIFontWeightRegular];
    [plus addTarget:self action:plusSel forControlEvents:UIControlEventTouchUpInside];
    [pill addSubview:plus];

    if (outMinus) *outMinus = minus;
    if (outPlus) *outPlus = plus;
    if (outValue) *outValue = value;
    return pill;
}

static void TELayoutValueInlinePill(UIView *pill) {
    if (!pill) return;
    CGFloat pw = pill.bounds.size.width;
    CGFloat ph = pill.bounds.size.height;
    CGFloat side = 34.0;
    if (side * 2.0 > pw - 24.0) side = floor((pw - 24.0) * 0.5);
    UIView *minus = [pill viewWithTag:9101];
    UIView *plus = [pill viewWithTag:9102];
    UIView *value = [pill viewWithTag:9103];
    UIView *div1 = [pill viewWithTag:9001];
    UIView *div2 = [pill viewWithTag:9002];
    minus.frame = CGRectMake(0.0, 0.0, side, ph);
    value.frame = CGRectMake(side, 0.0, MAX(1.0, pw - side * 2.0), ph);
    plus.frame = CGRectMake(pw - side, 0.0, side, ph);
    div1.frame = CGRectMake(side, 5.0, 0.5, MAX(1.0, ph - 10.0));
    div2.frame = CGRectMake(pw - side, 5.0, 0.5, MAX(1.0, ph - 10.0));
}

- (UIButton *)te_makeArrowButton:(NSString *)title tag:(NSInteger)tag {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.tag = tag;
    b.backgroundColor = [UIColor secondarySystemFillColor];
    b.layer.cornerRadius = 8.0;
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:20.0 weight:UIFontWeightMedium];
    [b addTarget:self action:@selector(te_arrowTapped:) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (id)initWithKind:(TEStatusOverlayKind)kind {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _kind = kind;
        self.backgroundColor = [UIColor clearColor];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

        UIColor *primary = [UIColor labelColor];

        _posLabel = [TECreateInlineLabel([UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold], primary, NSTextAlignmentLeft) retain];
        _posLabel.adjustsFontSizeToFitWidth = YES;
        _posLabel.minimumScaleFactor = 0.8;
        _stepTitleLabel = [TECreateInlineLabel([UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium], primary, NSTextAlignmentLeft) retain];
        _stepTitleLabel.text = @"位移";
        _fontTitleLabel = [TECreateInlineLabel([UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium], primary, NSTextAlignmentLeft) retain];
        _fontTitleLabel.text = @"字号";
        _weightTitleLabel = [TECreateInlineLabel([UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium], primary, NSTextAlignmentRight) retain];
        _weightTitleLabel.text = @"加粗";
        [self addSubview:_posLabel];
        [self addSubview:_stepTitleLabel];
        [self addSubview:_fontTitleLabel];
        [self addSubview:_weightTitleLabel];

        UILabel *stepValue = nil;
        _stepPill = [[self te_makeValuePillMinusAction:@selector(te_stepMinus:) plusAction:@selector(te_stepPlus:)
                                           minusButton:&_stepMinusButton plusButton:&_stepPlusButton
                                            valueLabel:&stepValue] retain];
        _stepValueLabel = [stepValue retain];
        UILabel *fontValue = nil;
        UILabel *weightValue = nil;
        _fontPill = [[self te_makeValuePillMinusAction:@selector(te_fontMinus:) plusAction:@selector(te_fontPlus:)
                                          minusButton:&_fontMinusButton plusButton:&_fontPlusButton
                                           valueLabel:&fontValue] retain];
        _fontValueLabel = [fontValue retain];
        _weightPill = [[self te_makeValuePillMinusAction:@selector(te_weightMinus:) plusAction:@selector(te_weightPlus:)
                                            minusButton:&_weightMinusButton plusButton:&_weightPlusButton
                                             valueLabel:&weightValue] retain];
        _weightValueLabel = [weightValue retain];
        [self addSubview:_stepPill];
        [self addSubview:_fontPill];
        [self addSubview:_weightPill];

        NSArray<NSString *> *titles = @[@"←", @"→", @"↑", @"↓"];
        for (NSInteger i = 0; i < 4; i++) {
            UIButton *b = [self te_makeArrowButton:titles[(NSUInteger)i] tag:201 + i];
            [self addSubview:b];
        }
        [self refresh];
    }
    return self;
}

- (void)dealloc {
    [_posLabel release];
    [_stepTitleLabel release];
    [_stepValueLabel release];
    [_fontTitleLabel release];
    [_weightTitleLabel release];
    [_fontValueLabel release];
    [_weightValueLabel release];
    [_stepPill release];
    [_fontPill release];
    [_weightPill release];
    [super dealloc];
}

- (TEStatusOverlayKind)kind {
    return _kind;
}

- (void)refresh {
    NSString *fontKey = nil, *weightKey = nil, *legacyBoldKey = nil, *title = nil, *prefixKey = nil;
    TEPrefsGetKindPrefKeys(_kind, &fontKey, &weightKey, &legacyBoldKey, &title, &prefixKey);
    (void)title; (void)prefixKey;
    double step = TEOverlayPositionStepPrefForKind(_kind);
    double fontSize = TEOverlayFontSizePref(fontKey);
    int weight = TEOverlayWeightPref(weightKey, legacyBoldKey);

    _posLabel.text = TEPrefsPositionTitleForKind(_kind);
    _stepValueLabel.text = [NSString stringWithFormat:@"%.0fpt", step];
    _fontValueLabel.text = [NSString stringWithFormat:@"%.0f", fontSize];
    _weightValueLabel.text = [NSString stringWithFormat:@"%d", weight];

    _stepMinusButton.enabled = step > kTEPositionStepMin;
    _stepPlusButton.enabled = step < kTEPositionStepMax;
    _fontMinusButton.enabled = fontSize > kTEFontSizeMin;
    _fontPlusButton.enabled = fontSize < TEFontSizeMaxForKey(fontKey);
    _weightMinusButton.enabled = weight > kTEWeightMin;
    _weightPlusButton.enabled = weight < kTEWeightMax;
    _stepMinusButton.alpha = _stepMinusButton.enabled ? 1.0 : 0.28;
    _stepPlusButton.alpha = _stepPlusButton.enabled ? 1.0 : 0.28;
    _fontMinusButton.alpha = _fontMinusButton.enabled ? 1.0 : 0.28;
    _fontPlusButton.alpha = _fontPlusButton.enabled ? 1.0 : 0.28;
    _weightMinusButton.alpha = _weightMinusButton.enabled ? 1.0 : 0.28;
    _weightPlusButton.alpha = _weightPlusButton.enabled ? 1.0 : 0.28;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    if (w < 160.0) return;
    CGFloat left = 16.0;
    CGFloat right = w - 16.0;

    // 第 1 行：左侧位置标题 + 靠右紧贴「位移 − Npt +」（右侧 + 与第 3 行最右 + 对齐）
    CGFloat stepTitleW = 38.0, stepPillW = 108.0, stepGap = 6.0;
    CGFloat stepPillX = right - stepPillW;
    CGFloat stepTitleX = stepPillX - stepGap - stepTitleW;
    _stepTitleLabel.frame = CGRectMake(stepTitleX, 8.0, stepTitleW, 28.0);
    _stepPill.frame = CGRectMake(stepPillX, 8.0, stepPillW, 28.0);
    _posLabel.frame = CGRectMake(left, 6.0, MAX(40.0, stepTitleX - 6.0 - left), 30.0);

    // 第 2 行：← → ↑ ↓
    CGFloat gap = 6.0;
    CGFloat bw = floor((right - left - gap * 3.0) / 4.0);
    for (NSInteger i = 0; i < 4; i++) {
        UIView *b = [self viewWithTag:201 + i];
        b.frame = CGRectMake(left + i * (bw + gap), 45.0, bw, 32.0);
    }

    // 第 3 行：字号 − N +（“字”贴最左）   加粗 − N +（右侧 + 贴最右）
    CGFloat titleW = 38.0, valPillW = 108.0, pairGap = 6.0;
    _fontTitleLabel.frame = CGRectMake(left, 86.0, titleW, 28.0);
    _fontPill.frame = CGRectMake(left + titleW + pairGap, 86.0, valPillW, 28.0);
    _weightPill.frame = CGRectMake(right - valPillW, 86.0, valPillW, 28.0);
    _weightTitleLabel.frame = CGRectMake(right - valPillW - pairGap - titleW, 86.0, titleW, 28.0);

    TELayoutValueInlinePill(_stepPill);
    TELayoutValueInlinePill(_fontPill);
    TELayoutValueInlinePill(_weightPill);
}

- (void)te_stepMinus:(UIButton *)sender { (void)sender; TEPrefsChangeMoveStep(_kind, -1.0); TEPostOverlayPrefsChanged(); TERefreshInlineViewsFromView(self); }
- (void)te_stepPlus:(UIButton *)sender { (void)sender; TEPrefsChangeMoveStep(_kind, 1.0); TEPostOverlayPrefsChanged(); TERefreshInlineViewsFromView(self); }

- (void)te_fontMinus:(UIButton *)sender {
    (void)sender;
    NSString *fontKey = nil, *weightKey = nil, *legacyBoldKey = nil, *title = nil, *prefixKey = nil;
    TEPrefsGetKindPrefKeys(_kind, &fontKey, &weightKey, &legacyBoldKey, &title, &prefixKey);
    TEPrefsChangeFontSize(fontKey, -1.0);
    TEPostOverlayPrefsChanged();
    TERefreshInlineViewsFromView(self);
}

- (void)te_fontPlus:(UIButton *)sender {
    (void)sender;
    NSString *fontKey = nil, *weightKey = nil, *legacyBoldKey = nil, *title = nil, *prefixKey = nil;
    TEPrefsGetKindPrefKeys(_kind, &fontKey, &weightKey, &legacyBoldKey, &title, &prefixKey);
    TEPrefsChangeFontSize(fontKey, 1.0);
    TEPostOverlayPrefsChanged();
    TERefreshInlineViewsFromView(self);
}

- (void)te_weightMinus:(UIButton *)sender {
    (void)sender;
    NSString *fontKey = nil, *weightKey = nil, *legacyBoldKey = nil, *title = nil, *prefixKey = nil;
    TEPrefsGetKindPrefKeys(_kind, &fontKey, &weightKey, &legacyBoldKey, &title, &prefixKey);
    TEPrefsChangeWeight(weightKey, legacyBoldKey, -1);
    TEPostOverlayPrefsChanged();
    TERefreshInlineViewsFromView(self);
}

- (void)te_weightPlus:(UIButton *)sender {
    (void)sender;
    NSString *fontKey = nil, *weightKey = nil, *legacyBoldKey = nil, *title = nil, *prefixKey = nil;
    TEPrefsGetKindPrefKeys(_kind, &fontKey, &weightKey, &legacyBoldKey, &title, &prefixKey);
    TEPrefsChangeWeight(weightKey, legacyBoldKey, 1);
    TEPostOverlayPrefsChanged();
    TERefreshInlineViewsFromView(self);
}

- (void)te_arrowTapped:(UIButton *)sender {
    double step = TEOverlayPositionStepPrefForKind(_kind);
    switch (sender.tag) {
        case 201: TEPrefsChangePosition(_kind, -step, 0.0); break;
        case 202: TEPrefsChangePosition(_kind, step, 0.0); break;
        case 203: TEPrefsChangePosition(_kind, 0.0, -step); break;
        case 204: TEPrefsChangePosition(_kind, 0.0, step); break;
        default: break;
    }
    TEPostOverlayPrefsChanged();
}
@end

// 设置页直接内嵌的前缀输入行：自适应标签 + 输入框，不弹窗
@interface TEOverlayPrefixInlineView : UIView {
    TEStatusOverlayKind _kind;
    NSString *_prefKey;
    NSString *_defaultValue;
    NSString *_placeholderText;
    UILabel *_titleLabel;
    UITextField *_field;
}
- (id)initWithKind:(TEStatusOverlayKind)kind;
- (TEStatusOverlayKind)kind;
- (void)refresh;
@end

@implementation TEOverlayPrefixInlineView

- (id)initWithKind:(TEStatusOverlayKind)kind {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _kind = kind;
        NSString *title = @"";
        NSString *placeholder = @"";
        if (kind == TEStatusOverlayKindNetwork) {
            _prefKey = [kNetPrefixKey copy];
            _defaultValue = [@"↑,↓" copy];
            title = @"网速前缀标识：";
            placeholder = @"标识以英文下的，进行分割";
        } else if (kind == TEStatusOverlayKindBattery) {
            _prefKey = [kBatteryPrefixKey copy];
            _defaultValue = [@"温度,电流" copy];
            title = @"电池前缀标识：";
            placeholder = @"标识以英文下的，进行分割";
        } else {
            _prefKey = [kChargePowerPrefixKey copy];
            _defaultValue = [@"充电" copy];
            title = @"充电前缀标识：";
            placeholder = @"充电时显示文案";
        }
        _placeholderText = [placeholder copy];
        self.backgroundColor = [UIColor clearColor];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

        _titleLabel = [TECreateInlineLabel([UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular],
                                           [UIColor labelColor], NSTextAlignmentLeft) retain];
        _titleLabel.text = title;
        [self addSubview:_titleLabel];

        _field = [[UITextField alloc] initWithFrame:CGRectZero];
        _field.backgroundColor = [UIColor secondarySystemFillColor];
        _field.textColor = [UIColor labelColor];
        _field.font = [UIFont systemFontOfSize:15.0 weight:UIFontWeightRegular];
        _field.borderStyle = UITextBorderStyleNone;
        _field.layer.cornerRadius = 8.0;
        _field.clipsToBounds = YES;
        _field.clearButtonMode = UITextFieldViewModeWhileEditing;
        _field.autocorrectionType = UITextAutocorrectionTypeNo;
        _field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        _field.spellCheckingType = UITextSpellCheckingTypeNo;
        _field.returnKeyType = UIReturnKeyDone;
        _field.attributedPlaceholder = [[[NSAttributedString alloc] initWithString:_placeholderText
                                                                       attributes:@{NSForegroundColorAttributeName: [UIColor placeholderTextColor]}] autorelease];
        UIView *pad = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, 8.0, 30.0)];
        _field.leftView = pad;
        _field.leftViewMode = UITextFieldViewModeAlways;
        [pad release];
        [_field addTarget:self action:@selector(te_editingChanged:) forControlEvents:UIControlEventEditingChanged];
        [_field addTarget:self action:@selector(te_editingDone:) forControlEvents:UIControlEventEditingDidEndOnExit];
        [self addSubview:_field];
        [self refresh];
    }
    return self;
}

- (void)dealloc {
    [_prefKey release];
    [_defaultValue release];
    [_placeholderText release];
    [_titleLabel release];
    [_field release];
    [super dealloc];
}

- (TEStatusOverlayKind)kind {
    return _kind;
}

- (void)refresh {
    if (![_field isFirstResponder]) {
        _field.text = TEPrefString(_prefKey, _defaultValue);
    }
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    if (w < 120.0) return;
    UIFont *font = _titleLabel.font;
    CGSize ts = [_titleLabel.text sizeWithAttributes:@{NSFontAttributeName: font}];
    CGFloat titleW = ceil(ts.width);
    _titleLabel.frame = CGRectMake(16.0, 8.0, titleW, 30.0);
    CGFloat fx = 16.0 + titleW + 2.0;
    CGFloat fw = MAX(80.0, w - fx - 16.0);
    _field.frame = CGRectMake(fx, 7.0, fw, 32.0);
}

- (void)te_editingChanged:(UITextField *)sender {
    TESetPrefString(_prefKey, sender.text ?: @"");
    TEPostOverlayPrefsChanged();
}

- (void)te_editingDone:(UITextField *)sender {
    [sender resignFirstResponder];
}
@end

#define kTEInlineKindIcons 100

@interface TEIconInlineView : UIView {
    UILabel *_posLabel;
    UILabel *_stepTitleLabel;
    UILabel *_stepValueLabel;
    UILabel *_scaleTitleLabel;
    UILabel *_scaleValueLabel;
    UIView *_stepPill;
    UIView *_scalePill;
    UIButton *_stepMinusButton;
    UIButton *_stepPlusButton;
    UIButton *_scaleMinusButton;
    UIButton *_scalePlusButton;
}
- (void)refresh;
- (void)te_stepMinus:(UIButton *)sender;
- (void)te_stepPlus:(UIButton *)sender;
- (void)te_scaleMinus:(UIButton *)sender;
- (void)te_scalePlus:(UIButton *)sender;
- (void)te_arrowTapped:(UIButton *)sender;
@end

@implementation TEIconInlineView

- (UIView *)te_makeValuePillMinusAction:(SEL)minusAction plusAction:(SEL)plusAction
                            minusButton:(UIButton **)outMinus plusButton:(UIButton **)outPlus
                             valueLabel:(UILabel **)outValue {
    UIView *pill = [[UIView alloc] initWithFrame:CGRectZero];
    pill.backgroundColor = [UIColor secondarySystemFillColor];
    pill.layer.cornerRadius = 14.0;
    pill.clipsToBounds = YES;

    UIButton *minus = [UIButton buttonWithType:UIButtonTypeSystem];
    minus.frame = CGRectMake(0.0, 0.0, 34.0, 28.0);
    [minus setTitle:@"−" forState:UIControlStateNormal];
    [minus setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
    minus.titleLabel.font = [UIFont systemFontOfSize:20.0 weight:UIFontWeightMedium];
    [minus addTarget:self action:minusAction forControlEvents:UIControlEventTouchUpInside];

    UIButton *plus = [UIButton buttonWithType:UIButtonTypeSystem];
    plus.frame = CGRectMake(74.0, 0.0, 34.0, 28.0);
    [plus setTitle:@"+" forState:UIControlStateNormal];
    [plus setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
    plus.titleLabel.font = [UIFont systemFontOfSize:20.0 weight:UIFontWeightMedium];
    [plus addTarget:self action:plusAction forControlEvents:UIControlEventTouchUpInside];

    UILabel *value = [TECreateInlineLabel([UIFont monospacedDigitSystemFontOfSize:15.0 weight:UIFontWeightSemibold],
                                          [UIColor labelColor], NSTextAlignmentCenter) retain];
    value.frame = CGRectMake(34.0, 0.0, 40.0, 28.0);
    value.adjustsFontSizeToFitWidth = YES;
    value.minimumScaleFactor = 0.7;
    value.userInteractionEnabled = NO;

    [pill addSubview:minus];
    [pill addSubview:value];
    [pill addSubview:plus];
    if (outMinus) *outMinus = minus;
    if (outPlus) *outPlus = plus;
    if (outValue) *outValue = value;
    return pill;
}

- (UIButton *)te_makeArrowButton:(NSString *)title tag:(NSInteger)tag {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.tag = tag;
    b.backgroundColor = [UIColor secondarySystemFillColor];
    b.layer.cornerRadius = 8.0;
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:20.0 weight:UIFontWeightMedium];
    [b addTarget:self action:@selector(te_arrowTapped:) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (id)init {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        UIColor *primary = [UIColor labelColor];

        _posLabel = [TECreateInlineLabel([UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold], primary, NSTextAlignmentLeft) retain];
        _posLabel.text = @"图标显示位置";
        _posLabel.adjustsFontSizeToFitWidth = YES;
        _posLabel.minimumScaleFactor = 0.8;
        _stepTitleLabel = [TECreateInlineLabel([UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium], primary, NSTextAlignmentLeft) retain];
        _stepTitleLabel.text = @"位移";
        _scaleTitleLabel = [TECreateInlineLabel([UIFont systemFontOfSize:15.0 weight:UIFontWeightMedium], primary, NSTextAlignmentLeft) retain];
        _scaleTitleLabel.text = @"图标缩放";
        [self addSubview:_posLabel];
        [self addSubview:_stepTitleLabel];
        [self addSubview:_scaleTitleLabel];

        UILabel *stepValue = nil;
        _stepPill = [[self te_makeValuePillMinusAction:@selector(te_stepMinus:) plusAction:@selector(te_stepPlus:)
                                           minusButton:&_stepMinusButton plusButton:&_stepPlusButton
                                            valueLabel:&stepValue] retain];
        _stepValueLabel = [stepValue retain];
        UILabel *scaleValue = nil;
        _scalePill = [[self te_makeValuePillMinusAction:@selector(te_scaleMinus:) plusAction:@selector(te_scalePlus:)
                                            minusButton:&_scaleMinusButton plusButton:&_scalePlusButton
                                             valueLabel:&scaleValue] retain];
        _scaleValueLabel = [scaleValue retain];
        [self addSubview:_stepPill];
        [self addSubview:_scalePill];

        NSArray<NSString *> *titles = @[@"←", @"→", @"↑", @"↓"];
        for (NSInteger i = 0; i < 4; i++) {
            UIButton *b = [self te_makeArrowButton:titles[(NSUInteger)i] tag:201 + i];
            [self addSubview:b];
        }
        [self refresh];
    }
    return self;
}

- (void)dealloc {
    [_posLabel release];
    [_stepTitleLabel release];
    [_stepValueLabel release];
    [_scaleTitleLabel release];
    [_scaleValueLabel release];
    [_stepPill release];
    [_scalePill release];
    [super dealloc];
}

- (void)refresh {
    double step = TEIconMoveStepPref();
    double scale = TEIconScalePref();
    _stepValueLabel.text = [NSString stringWithFormat:@"%.0fpt", step];
    _scaleValueLabel.text = [NSString stringWithFormat:@"%.0f%%", scale];
    _stepMinusButton.enabled = step > kTEPositionStepMin;
    _stepPlusButton.enabled = step < kTEPositionStepMax;
    _scaleMinusButton.enabled = scale > kTEIconScaleMin;
    _scalePlusButton.enabled = scale < kTEIconScaleMax;
    _stepMinusButton.alpha = _stepMinusButton.enabled ? 1.0 : 0.28;
    _stepPlusButton.alpha = _stepPlusButton.enabled ? 1.0 : 0.28;
    _scaleMinusButton.alpha = _scaleMinusButton.enabled ? 1.0 : 0.28;
    _scalePlusButton.alpha = _scalePlusButton.enabled ? 1.0 : 0.28;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    if (w < 160.0) return;
    CGFloat left = 16.0;
    CGFloat right = w - 16.0;

    CGFloat stepTitleW = 38.0, stepPillW = 108.0, stepGap = 6.0;
    CGFloat stepPillX = right - stepPillW;
    CGFloat stepTitleX = stepPillX - stepGap - stepTitleW;
    _stepTitleLabel.frame = CGRectMake(stepTitleX, 8.0, stepTitleW, 28.0);
    _stepPill.frame = CGRectMake(stepPillX, 8.0, stepPillW, 28.0);
    _posLabel.frame = CGRectMake(left, 6.0, MAX(40.0, stepTitleX - 6.0 - left), 30.0);

    CGFloat gap = 6.0;
    CGFloat bw = floor((right - left - gap * 3.0) / 4.0);
    for (NSInteger i = 0; i < 4; i++) {
        UIView *b = [self viewWithTag:201 + i];
        b.frame = CGRectMake(left + i * (bw + gap), 45.0, bw, 32.0);
    }

    CGFloat scaleTitleW = 64.0, valPillW = 108.0;
    _scaleTitleLabel.frame = CGRectMake(left, 86.0, scaleTitleW, 28.0);
    _scalePill.frame = CGRectMake(right - valPillW, 86.0, valPillW, 28.0);

    TELayoutValueInlinePill(_stepPill);
    TELayoutValueInlinePill(_scalePill);
}

- (void)te_stepMinus:(UIButton *)sender { (void)sender; TEPrefsChangeIconMoveStep(-1.0); TEPostOverlayPrefsChanged(); TERefreshInlineViewsFromView(self); }
- (void)te_stepPlus:(UIButton *)sender { (void)sender; TEPrefsChangeIconMoveStep(1.0); TEPostOverlayPrefsChanged(); TERefreshInlineViewsFromView(self); }
- (void)te_scaleMinus:(UIButton *)sender { (void)sender; TEPrefsChangeIconScale(-kTEIconScaleStep); TEPostOverlayPrefsChanged(); TERefreshInlineViewsFromView(self); }
- (void)te_scalePlus:(UIButton *)sender { (void)sender; TEPrefsChangeIconScale(kTEIconScaleStep); TEPostOverlayPrefsChanged(); TERefreshInlineViewsFromView(self); }

- (void)te_arrowTapped:(UIButton *)sender {
    CGFloat step = (CGFloat)TEIconMoveStepPref();
    switch (sender.tag) {
        case 201: TEPrefsChangeIconOffset(-step, 0.0); break;
        case 202: TEPrefsChangeIconOffset(step, 0.0); break;
        case 203: TEPrefsChangeIconOffset(0.0, -step); break;
        case 204: TEPrefsChangeIconOffset(0.0, step); break;
        default: break;
    }
    TEPostOverlayPrefsChanged();
    TERefreshInlineViewsFromView(self);
}
@end

static int TEPrefsInlineKindForKey(NSString *key) {
    if (![key isKindOfClass:[NSString class]]) return -1;
    if ([key isEqualToString:@"te_netStyleInline"] || [key isEqualToString:@"te_netPrefixInline"]) return (int)TEStatusOverlayKindNetwork;
    if ([key isEqualToString:@"te_battStyleInline"] || [key isEqualToString:@"te_battPrefixInline"]) return (int)TEStatusOverlayKindBattery;
    if ([key isEqualToString:@"te_chargeStyleInline"] || [key isEqualToString:@"te_chargePrefixInline"]) return (int)TEStatusOverlayKindCharge;
    if ([key isEqualToString:@"te_timeStyleInline"]) return (int)TEStatusOverlayKindTime;
    if ([key isEqualToString:@"te_iconStyleInline"]) return kTEInlineKindIcons;
    return -1;
}

static BOOL TEPrefsCellKeyIsStyle(NSString *key) {
    return [key hasSuffix:@"StyleInline"];
}

static id TEPrefsSpecifierPropertyValue(id spec, NSString *key) {
    if (!spec || !key) return nil;
    SEL propSel = NSSelectorFromString(@"propertyForKey:");
    if (![spec respondsToSelector:propSel]) return nil;
    return ((id (*)(id, SEL, id))objc_msgSend)(spec, propSel, key);
}

#pragma mark - 设置页二级分类控制器（v2.8.7）

static void TEPrefsDiagLog(NSString *line) {
    if (!line) return;
    FILE *fp = fopen("/var/mobile/Library/Caches/te_prefs_diag.log", "a");
    if (!fp) fp = fopen("/private/var/mobile/Library/Caches/te_prefs_diag.log", "a");
    if (fp) { fputs([[line stringByAppendingString:@"\n"] UTF8String], fp); fclose(fp); }
}
static id TEPrefsCreateSpecifier(NSString *label, id target, SEL setSel, SEL getSel, Class detail, NSInteger cellType) {
    Class specCls = objc_getClass("PSSpecifier");
    if (!specCls) return nil;
    SEL createSel = NSSelectorFromString(@"preferenceSpecifierNamed:target:set:get:detail:cell:edit:");
    if (![(id)specCls respondsToSelector:createSel]) return nil;
    return ((id (*)(id, SEL, id, id, SEL, SEL, Class, long long, Class))objc_msgSend)(
        (id)specCls, createSel, label ?: @"", target, setSel, getSel, detail, (long long)cellType, Nil);
}

static void TEPrefsAddGroup(NSMutableArray *arr, NSString *header, NSString *footer) {
    if (!arr) return;
    id spec = TEPrefsCreateSpecifier(header ?: @"", nil, (SEL)0, (SEL)0, Nil, 0);
    if (!spec) return;
    if (header.length > 0) TEPrefsSetSpecifierProperty(spec, header, @"label");
    if (footer.length > 0) TEPrefsSetSpecifierProperty(spec, footer, @"footerText");
    [arr addObject:spec];
}

static void TEPrefsAddSwitch(NSMutableArray *arr, NSString *label, NSString *key, BOOL def, id target) {
    if (!arr || key.length == 0) return;
    id spec = TEPrefsCreateSpecifier(label, target,
                                     sel_registerName("setPreferenceValue:specifier:"),
                                     sel_registerName("readPreferenceValue:"),
                                     Nil, 6);
    if (!spec) return;
    TEPrefsSetSpecifierProperty(spec, label, @"label");
    TEPrefsSetSpecifierProperty(spec, key, @"key");
    TEPrefsSetSpecifierProperty(spec, kTEPrefsDomain, @"defaults");
    TEPrefsSetSpecifierProperty(spec, @(def), @"default");
    [arr addObject:spec];
}

static void TEPrefsAddActionButton(NSMutableArray *arr, NSString *label, NSString *actionName, id target) {
    if (!arr || actionName.length == 0) return;
    id spec = TEPrefsCreateSpecifier(label, target, (SEL)0, (SEL)0, Nil, 13);
    if (!spec) return;
    TEPrefsSetSpecifierProperty(spec, label, @"label");
    TEPrefsSetSpecifierProperty(spec, actionName, @"action");
    SEL sel = sel_registerName([actionName UTF8String]);
    Class specCls = objc_getClass("PSSpecifier");
    Ivar actionIvar = specCls ? class_getInstanceVariable(specCls, "action") : NULL;
    if (actionIvar) {
        *(SEL *)((char *)(__bridge void *)spec + ivar_getOffset(actionIvar)) = sel;
    }
    [arr addObject:spec];
}

static void TEPrefsAddInlineCell(NSMutableArray *arr, NSString *key, CGFloat height) {
    if (!arr || key.length == 0) return;
    id spec = TEPrefsCreateSpecifier(@"", nil, (SEL)0, (SEL)0, Nil, 4);
    if (!spec) return;
    TEPrefsSetSpecifierProperty(spec, @"", @"label");
    TEPrefsSetSpecifierProperty(spec, key, @"key");
    TEPrefsSetSpecifierProperty(spec, @(height), @"height");
    [arr addObject:spec];
}

static void TEPrefsAddLink(NSMutableArray *arr, NSString *label, NSString *controllerClassName) {
    if (!arr) return;
    Class detail = controllerClassName.length ? NSClassFromString(controllerClassName) : Nil;
    if (!detail) return;
    id spec = TEPrefsCreateSpecifier(label, nil, (SEL)0, (SEL)0, detail, 1);
    if (!spec) return;
    TEPrefsSetSpecifierProperty(spec, label, @"label");
    [arr addObject:spec];
}

static NSArray *TEPrefsBuildSystemPageSpecs(id target) {
    NSMutableArray *arr = [NSMutableArray array];
    TEPrefsAddGroup(arr, @"", nil);
    TEPrefsAddSwitch(arr, @"截图静音 / 无预览 / 震动", @"shotEnhance", YES, target);
    TEPrefsAddActionButton(arr, @"震动强度：3 次叠加", @"te_shotVibPick", target);
    TEPrefsAddSwitch(arr, @"桌面双击空白处锁屏", @"doubleTapLockHome", YES, target);
    TEPrefsAddSwitch(arr, @"锁屏 / 通知中心双击生效", @"doubleTapLockScreen", YES, target);
    TEPrefsAddSwitch(arr, @"点击翻页点区域锁屏", @"pageDotTapLock", YES, target);
    TEPrefsAddSwitch(arr, @"电话 App 隐藏个人收藏", @"hidePhoneFavorites", YES, target);
    TEPrefsAddSwitch(arr, @"电话 App 隐藏语音信箱", @"hidePhoneVoicemail", YES, target);
    TEPrefsAddSwitch(arr, @"通知栏隐藏“没有更早的通知”", @"hideNoOlderNotifications", YES, target);
    TEPrefsAddSwitch(arr, @"设置页APP折叠为 “应用设置”", @"hideSettingsAppList", YES, target);
    TEPrefsAddSwitch(arr, @"设置页隐藏列表分割线", @"hideSettingsSeparators", YES, target);
    TEPrefsAddSwitch(arr, @"照片 App 永久删除", @"photoPermanentDelete", YES, target);
    TEPrefsAddSwitch(arr, @"控制中心关闭 Wi‑Fi / 蓝牙", @"ccRealToggleWiFiBT", YES, target);
    TEPrefsAddSwitch(arr, @"禁用桌面今日视图（负一屏）", @"disableTodayView", YES, target);
    TEPrefsAddSwitch(arr, @"禁用桌面下拉搜索", @"disablePullToSearch", YES, target);
    TEPrefsAddSwitch(arr, @"禁用桌面资源库", @"disableAppLibrary", YES, target);
    TEPrefsAddSwitch(arr, @"桌面 Dock 背景透明", @"transparentDock", YES, target);
    TEPrefsAddSwitch(arr, @"隐藏图标橙色内测点 / 蓝色更新点", @"hideIconUpdateDots", YES, target);
    TEPrefsAddSwitch(arr, @"开启16系统电量显示", @"batteryPercent16Enabled", YES, target);
    TEPrefsAddSwitch(arr, @"隐藏运营商名称", @"hideCarrierNameEnabled", YES, target);
    TEPrefsAddSwitch(arr, @"隐藏底部横条（Home 指示条）", @"hideHomeBar", YES, target);
    TEPrefsAddSwitch(arr, @"隐藏通知栏右上角小横条", @"hideNotificationTopGrabber", YES, target);
    TEPrefsAddSwitch(arr, @"文件夹背景透明化", @"transparentFolderBackground", YES, target);
    TEPrefsAddSwitch(arr, @"文件夹内启动 App 自动关闭文件夹", @"autoCloseFolderAfterLaunch", YES, target);
    TEPrefsAddSwitch(arr, @"禁用锁屏左滑相机", @"disableLockScreenCamera", YES, target);
    TEPrefsAddSwitch(arr, @"隐藏“返回前一个 App”导航", @"hideBackNavigation", YES, target);
    TEPrefsAddSwitch(arr, @"隐藏状态栏相机 / 麦克风提示点", @"hidePrivacyIndicator", YES, target);
    TEPrefsAddSwitch(arr, @"控制中心隐藏最近相机/麦克风", @"hideCCSensorRecord", YES, target);
    return arr;
}

static NSArray *TEPrefsBuildStatusRootPageSpecs(void) {
    NSMutableArray *arr = [NSMutableArray array];
    TEPrefsAddGroup(arr, @"", nil);
    TEPrefsAddLink(arr, @"时间与网速", @"TEPrefsTimeNetController");
    TEPrefsAddLink(arr, @"状态栏电池", @"TEPrefsBatteryPageController");
    TEPrefsAddLink(arr, @"状态栏图标", @"TEPrefsIconsPageController");
    return arr;
}

static NSArray *TEPrefsBuildTimeNetPageSpecs(id target) {
    NSMutableArray *arr = [NSMutableArray array];
    TEPrefsAddGroup(arr, @"自定义时间", nil);
    TEPrefsAddSwitch(arr, @"显示自定义时间", @"timeOverlayEnabled", YES, target);
    TEPrefsAddSwitch(arr, @"锁屏与通知中心显示", @"timeOverlayShowOnLockScreen", NO, target);
    TEPrefsAddInlineCell(arr, @"te_timeStyleInline", 132.0);
    TEPrefsAddGroup(arr, @"状态栏网速", nil);
    TEPrefsAddSwitch(arr, @"状态栏显示网速", @"netSpeedEnabled", YES, target);
    TEPrefsAddSwitch(arr, @"锁屏与通知中心显示", @"netSpeedShowOnLockScreen", YES, target);
    TEPrefsAddActionButton(arr, @"网速显示方式：上下两行显示", @"te_netLayoutPick", target);
    TEPrefsAddSwitch(arr, @"对调上行/下载顺序", @"netSpeedSwap", NO, target);
    TEPrefsAddInlineCell(arr, @"te_netStyleInline", 132.0);
    TEPrefsAddInlineCell(arr, @"te_netPrefixInline", 48.0);
    return arr;
}

static NSArray *TEPrefsBuildBatteryPageSpecs(id target) {
    NSMutableArray *arr = [NSMutableArray array];
    TEPrefsAddGroup(arr, @"电池温度与实时电流", nil);
    TEPrefsAddSwitch(arr, @"显示电池温度与实时电流", @"batteryInfoEnabled", YES, target);
    TEPrefsAddSwitch(arr, @"锁屏与通知中心显示", @"batteryInfoShowOnLockScreen", YES, target);
    TEPrefsAddActionButton(arr, @"温度电流显示方式：上下两行显示", @"te_battLayoutPick", target);
    TEPrefsAddSwitch(arr, @"对调温度/电流顺序", @"batteryInfoSwap", NO, target);
    TEPrefsAddInlineCell(arr, @"te_battStyleInline", 132.0);
    TEPrefsAddInlineCell(arr, @"te_battPrefixInline", 48.0);
    TEPrefsAddGroup(arr, @"充电瓦数", nil);
    TEPrefsAddSwitch(arr, @"充电时显示充电瓦数", @"chargePowerEnabled", YES, target);
    TEPrefsAddSwitch(arr, @"锁屏与通知中心显示", @"chargePowerShowOnLockScreen", YES, target);
    TEPrefsAddInlineCell(arr, @"te_chargeStyleInline", 132.0);
    TEPrefsAddInlineCell(arr, @"te_chargePrefixInline", 48.0);
    return arr;
}

static NSArray *TEPrefsBuildIconsPageSpecs(id target) {
    NSMutableArray *arr = [NSMutableArray array];
    TEPrefsAddGroup(arr, @"", nil);
    TEPrefsAddSwitch(arr, @"显示定位图标", @"sysIconLocation", YES, target);
    TEPrefsAddSwitch(arr, @"显示蓝牙图标", @"sysIconBluetooth", YES, target);
    TEPrefsAddSwitch(arr, @"显示VPN图标", @"sysIconVPN", YES, target);
    TEPrefsAddSwitch(arr, @"显示锁定图标", @"sysIconRotationLock", YES, target);
    TEPrefsAddSwitch(arr, @"显示专注图标", @"sysIconQuietMode", YES, target);
    TEPrefsAddSwitch(arr, @"显示闹钟图标", @"sysIconAlarm", YES, target);
    TEPrefsAddSwitch(arr, @"显示耳机图标", @"sysIconHeadphones", YES, target);
    TEPrefsAddSwitch(arr, @"显示静音图标", @"sysIconMute", YES, target);
    TEPrefsAddInlineCell(arr, @"te_iconStyleInline", 132.0);
    return arr;
}

static id TEPrefsControllerSpecifierAtIndexPath(id controller, NSIndexPath *indexPath);

// 根页 plist 里的动态 detail 类名在 iOS 15 的 PreferenceLoader 下解析不到，改为拦截根页行点击，
// 手动 push 我们注册的页面控制器。
static BOOL TEPrefsTryOpenSubpage(id controller, id tableView, id indexPath) {
    if (!controller || ![controller isKindOfClass:[UIViewController class]]) return NO;
    UIViewController *vc = (UIViewController *)controller;
    NSString *title = [vc title];
    if (![title isKindOfClass:[NSString class]] || ![title isEqualToString:@"系统增强"]) return NO;
    id spec = TEPrefsControllerSpecifierAtIndexPath(controller, indexPath);
    NSString *label = nil;
    id labelObj = TEPrefsSpecifierPropertyValue(spec, @"label");
    if ([labelObj isKindOfClass:[NSString class]]) label = (NSString *)labelObj;
    NSString *clsName = nil;
    if ([label isEqualToString:@"系统功能"]) clsName = @"TEPrefsSystemPageController";
    else if ([label isEqualToString:@"状态栏功能"]) clsName = @"TEPrefsStatusRootController";
    if (!clsName) return NO;
    TEPrefsEnsurePageControllers();
    Class cls = NSClassFromString(clsName);
    if (!cls) {
        TEPrefsDiagLog([NSString stringWithFormat:@"subpage class missing %@", clsName]);
        return NO;
    }
    UIViewController *page = [[cls alloc] init];
    if (!page) return NO;
    SEL setSpecSel = NSSelectorFromString(@"setSpecifier:");
    if (spec && [page respondsToSelector:setSpecSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(page, setSpecSel, spec);
    }
    [page setTitle:label];
    UINavigationController *nav = [vc navigationController];
    if (!nav && [vc isKindOfClass:[UINavigationController class]]) nav = (UINavigationController *)vc;
    if (!nav) { [page release]; return NO; }
    if (tableView && [tableView isKindOfClass:[UITableView class]] && indexPath) {
        [(UITableView *)tableView deselectRowAtIndexPath:indexPath animated:NO];
    }
    TEPrefsDiagLog([NSString stringWithFormat:@"manual push %@ cls=%@", clsName, NSStringFromClass([page class])]);
    [nav pushViewController:page animated:YES];
    [page release];
    return YES;
}

static void TEPrefsDidSelectRowHook(id self, SEL _cmd, id tableView, id indexPath) {
    if (TEPrefsTryOpenSubpage(self, tableView, indexPath)) return;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id, id))orig)(self, _cmd, tableView, indexPath);
}

static id TEPrefsPageSpecifiersHook(id self, SEL _cmd) {
    (void)_cmd;
    TEPrefsDiagLog([NSString stringWithFormat:@"page seed cls=%@", NSStringFromClass([self class])]);
    Class psListCls = objc_getClass("PSListController");
    Ivar specsIvar = psListCls ? class_getInstanceVariable(psListCls, "_specifiers") : NULL;
    if (specsIvar) {
        id old = object_getIvar(self, specsIvar);
        if ([old isKindOfClass:[NSArray class]] && [(NSArray *)old count] > 0) return old;
    }
    NSString *clsName = NSStringFromClass([self class]) ?: @"";
    TEPrefsDiagLog([NSString stringWithFormat:@"page build cls=%@", clsName]);
    NSString *title = nil;
    NSArray *specs = nil;
    @try {
        if ([clsName isEqualToString:@"TEPrefsSystemPageController"]) {
            title = @"系统功能";
            specs = TEPrefsBuildSystemPageSpecs(self);
        } else if ([clsName isEqualToString:@"TEPrefsStatusRootController"]) {
            title = @"状态栏功能";
            specs = TEPrefsBuildStatusRootPageSpecs();
        } else if ([clsName isEqualToString:@"TEPrefsTimeNetController"]) {
            title = @"时间与网速";
            specs = TEPrefsBuildTimeNetPageSpecs(self);
        } else if ([clsName isEqualToString:@"TEPrefsBatteryPageController"]) {
            title = @"状态栏电池";
            specs = TEPrefsBuildBatteryPageSpecs(self);
        } else if ([clsName isEqualToString:@"TEPrefsIconsPageController"]) {
            title = @"状态栏图标";
            specs = TEPrefsBuildIconsPageSpecs(self);
        }
    } @catch (NSException *ex) {
        TEPrefsDiagLog([NSString stringWithFormat:@"page build EXC cls=%@ name=%@ reason=%@", clsName, ex.name, ex.reason]);
        specs = nil;
    }
    TEPrefsDiagLog([NSString stringWithFormat:@"page build done cls=%@ title=%@ count=%lu", clsName, title ?: @"(nil)", (unsigned long)specs.count]);
    if (!specs) specs = [NSArray array];
    if (title) {
        ((void (*)(id, SEL, id))objc_msgSend)(self, sel_registerName("setTitle:"), title);
    }
    if (specsIvar) {
        id old = object_getIvar(self, specsIvar);
        [specs retain];
        object_setIvar(self, specsIvar, specs);
        [old release];
    }
    return specs;
}

static Class TEPrefsRegisterPageClass(const char *name) {
    Class superCls = objc_getClass("PSListController");
    if (!superCls) return Nil;
    Class cls = objc_getClass(name);
    if (cls) return cls;
    cls = objc_allocateClassPair(superCls, name, 0);
    if (!cls) return Nil;
    SEL specsSel = NSSelectorFromString(@"specifiers");
    Method specsMethod = class_getInstanceMethod(superCls, specsSel);
    class_addMethod(cls, specsSel, (IMP)TEPrefsPageSpecifiersHook,
                    specsMethod ? method_getTypeEncoding(specsMethod) : "@@:");
    objc_registerClassPair(cls);
    return cls;
}

static void TEPrefsEnsurePageControllers(void) {
    Class sup = objc_getClass("PSListController");
    Class c1 = TEPrefsRegisterPageClass("TEPrefsSystemPageController");
    TEPrefsRegisterPageClass("TEPrefsStatusRootController");
    TEPrefsRegisterPageClass("TEPrefsTimeNetController");
    TEPrefsRegisterPageClass("TEPrefsBatteryPageController");
    TEPrefsRegisterPageClass("TEPrefsIconsPageController");
    TEPrefsDiagLog([NSString stringWithFormat:@"ensure sup=%p c1=%p", sup, c1]);
}
static id TEPrefsCellSpecifier(id cell) {
    if (!cell) return nil;
    SEL specSel = NSSelectorFromString(@"specifier");
    if (![cell respondsToSelector:specSel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(cell, specSel);
}

static id TEPrefsControllerSpecifierAtIndexPath(id controller, NSIndexPath *indexPath) {
    if (!controller || !indexPath) return nil;
    SEL specSel = NSSelectorFromString(@"specifierAtIndexPath:");
    if (![controller respondsToSelector:specSel]) return nil;
    return ((id (*)(id, SEL, id))objc_msgSend)(controller, specSel, indexPath);
}

static BOOL TEPrefsControllerHasOverlayRows(id controller) {
    SEL specsSel = NSSelectorFromString(@"specifiers");
    if (!controller || ![controller respondsToSelector:specsSel]) return NO;
    id specsObj = ((id (*)(id, SEL))objc_msgSend)(controller, specsSel);
    if (![specsObj isKindOfClass:[NSArray class]]) return NO;
    for (id spec in (NSArray *)specsObj) {
        id keyObj = TEPrefsSpecifierPropertyValue(spec, @"key");
        if ([keyObj isKindOfClass:[NSString class]] && TEPrefsInlineKindForKey((NSString *)keyObj) >= 0) return YES;
    }
    return NO;
}

static void TEPrefsResetInlineCell(UITableViewCell *cell) {
    if (!cell) return;
    UIView *v1 = [cell.contentView viewWithTag:8801];
    UIView *v2 = [cell.contentView viewWithTag:8802];
    if (!v1 && !v2) return;
    [v1 removeFromSuperview];
    [v2 removeFromSuperview];
    if ([cell respondsToSelector:@selector(textLabel)]) cell.textLabel.hidden = NO;
    if ([cell respondsToSelector:@selector(detailTextLabel)]) cell.detailTextLabel.hidden = NO;
}

static void TEPrefsAttachInlineViewToCell(UITableViewCell *cell, NSString *key) {
    if (!cell || ![key isKindOfClass:[NSString class]]) return;
    int kindInt = TEPrefsInlineKindForKey(key);
    if (kindInt < 0) return;
    TEStatusOverlayKind kind = (TEStatusOverlayKind)kindInt;
    BOOL isStyle = TEPrefsCellKeyIsStyle(key);

    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;
    if ([cell respondsToSelector:@selector(textLabel)]) {
        cell.textLabel.hidden = YES;
        cell.textLabel.text = @"";
    }
    if ([cell respondsToSelector:@selector(detailTextLabel)]) cell.detailTextLabel.hidden = YES;

    NSInteger wantedTag = isStyle ? 8801 : 8802;
    NSInteger otherTag = isStyle ? 8802 : 8801;
    UIView *other = [cell.contentView viewWithTag:otherTag];
    if (other) [other removeFromSuperview];

    UIView *v = [cell.contentView viewWithTag:wantedTag];
    if (v) {
        // cell 会被表格复用：同一个内嵌槽位换到别的功能组（如网速行→电池行）时，
        // 必须按新的 kind 重建，否则按钮会改错偏好项。
        BOOL sameKind = NO;
        if (kindInt == kTEInlineKindIcons) {
            sameKind = [v isKindOfClass:[TEIconInlineView class]];
        } else if (isStyle && [v isKindOfClass:[TEOverlayInlineView class]]) {
            sameKind = ([(TEOverlayInlineView *)v kind] == kind);
        } else if (!isStyle && [v isKindOfClass:[TEOverlayPrefixInlineView class]]) {
            sameKind = ([(TEOverlayPrefixInlineView *)v kind] == kind);
        }
        if (!sameKind) {
            [v removeFromSuperview];
            v = nil;
        }
    }
    if (!v) {
        if (kindInt == kTEInlineKindIcons) {
            v = [[TEIconInlineView alloc] init];
        } else if (isStyle) {
            v = [[TEOverlayInlineView alloc] initWithKind:kind];
        } else {
            v = [[TEOverlayPrefixInlineView alloc] initWithKind:kind];
        }
        v.tag = wantedTag;
        v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        v.frame = cell.contentView.bounds;
        [cell.contentView addSubview:v];
        [v release];
    } else {
        if ([v isKindOfClass:[TEIconInlineView class]]) [(TEIconInlineView *)v refresh];
        else if (isStyle) [(TEOverlayInlineView *)v refresh];
        else [(TEOverlayPrefixInlineView *)v refresh];
    }
    v.frame = cell.contentView.bounds;
}

static void TERefreshInlineViewsFromView(UIView *view) {
    UIView *root = view;
    while (root && ![root isKindOfClass:[UITableView class]]) root = root.superview;
    if (![root isKindOfClass:[UITableView class]]) return;
    for (UITableViewCell *cell in ((UITableView *)root).visibleCells) {
        UIView *sv = [cell.contentView viewWithTag:8801];
        if ([sv isKindOfClass:[TEOverlayInlineView class]]) [(TEOverlayInlineView *)sv refresh];
        else if ([sv isKindOfClass:[TEIconInlineView class]]) [(TEIconInlineView *)sv refresh];
        UIView *pv = [cell.contentView viewWithTag:8802];
        if ([pv isKindOfClass:[TEOverlayPrefixInlineView class]]) [(TEOverlayPrefixInlineView *)pv refresh];
    }
}

static BOOL gTEPrefsScanningInline = NO;

static const NSInteger kTEPickValueLabelTag = 8803;

static void TEPrefsResetPickCellStyle(UITableViewCell *cell) {
    if (!cell) return;
    UIView *v = [cell.contentView viewWithTag:kTEPickValueLabelTag];
    if (v) [v removeFromSuperview];
    if ([cell respondsToSelector:@selector(textLabel)]) {
        cell.textLabel.highlightedTextColor = nil;
    }
}

static UISwitch *TEPrefsFindSwitchInView(UIView *view) {
    if (!view) return nil;
    if ([view isKindOfClass:[UISwitch class]]) return (UISwitch *)view;
    for (UIView *sub in view.subviews) {
        UISwitch *found = TEPrefsFindSwitchInView(sub);
        if (found) return found;
    }
    return nil;
}

static CGFloat TEPrefsPickValueRightEdge(UITableViewCell *cell) {
    CGFloat cvW = cell.contentView.bounds.size.width;
    CGFloat fallback = cvW - 16.0;
    UIView *sv = cell.superview;
    while (sv && ![sv isKindOfClass:[UITableView class]]) sv = sv.superview;
    if (![sv isKindOfClass:[UITableView class]]) return fallback;
    UITableView *tv = (UITableView *)sv;
    for (UITableViewCell *c in tv.visibleCells) {
        if (![c isKindOfClass:[UITableViewCell class]] || c == cell) continue;
        UISwitch *sw = TEPrefsFindSwitchInView(c);
        if (!sw) continue;
        CGRect r = [sw convertRect:sw.bounds toView:cell.contentView];
        if (r.size.width > 1.0 && r.origin.x > cvW * 0.5) return r.origin.x + r.size.width;
    }
    return fallback;
}

static void TEPrefsApplyPickCellAttributedStyle(UITableViewCell *cell) {
    if (![cell respondsToSelector:@selector(textLabel)]) return;
    UILabel *label = cell.textLabel;
    NSString *full = label.text;
    if (![full isKindOfClass:[NSString class]] || full.length == 0) return;
    NSRange colon = [full rangeOfString:@"："];
    if (colon.location == NSNotFound || NSMaxRange(colon) >= full.length) return;
    NSString *prefix = [full substringToIndex:NSMaxRange(colon)];
    NSString *value = [full substringFromIndex:NSMaxRange(colon)];

    // 关闭高亮反馈，并把前缀与选项值全部设为白色（labelColor）
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UIFont *font = label.font ?: [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    UIColor *textColor = [UIColor labelColor];
    label.attributedText = nil;
    label.text = prefix;
    label.textColor = textColor;
    label.highlightedTextColor = textColor;

    UILabel *val = [cell.contentView viewWithTag:kTEPickValueLabelTag];
    if (![val isKindOfClass:[UILabel class]]) {
        val = [[UILabel alloc] initWithFrame:CGRectZero];
        val.tag = kTEPickValueLabelTag;
        val.userInteractionEnabled = NO;
        val.textAlignment = NSTextAlignmentRight;
        val.lineBreakMode = NSLineBreakByTruncatingTail;
        val.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleBottomMargin;
        [cell.contentView addSubview:val];
        [val release];
    }
    val.font = font;
    val.textColor = textColor;
    val.highlightedTextColor = textColor;
    val.text = value;
    val.hidden = NO;
    [cell.contentView bringSubviewToFront:val];

    CGFloat valueW = ceil([value sizeWithAttributes:@{NSFontAttributeName: font}].width) + 2.0;
    CGFloat cvH = cell.contentView.bounds.size.height;
    CGFloat textH = ceil(font.lineHeight);
    CGFloat y = cvH > 1.0 ? floor((cvH - textH) * 0.5) : 11.0;
    // 选项值右边缘与同一张表里的开关（UISwitch）右侧对齐；找不到开关时按 16pt 右边距
    CGFloat rightEdge = TEPrefsPickValueRightEdge(cell);
    val.frame = CGRectMake(MAX(label.frame.origin.x + 8.0, rightEdge - valueW), y, valueW, textH);
}

static UITableView *TEPrefsFindTableViewInView(UIView *view) {
    if (!view) return nil;
    if ([view isKindOfClass:[UITableView class]]) return (UITableView *)view;
    for (UIView *sub in view.subviews) {
        UITableView *found = TEPrefsFindTableViewInView(sub);
        if (found) return found;
    }
    return nil;
}

static UITableView *TEPrefsTableViewForController(id controller) {
    if (!controller) return nil;
    SEL tableSel = NSSelectorFromString(@"table");
    if ([controller respondsToSelector:tableSel]) {
        id table = ((id (*)(id, SEL))objc_msgSend)(controller, tableSel);
        if ([table isKindOfClass:[UITableView class]]) return (UITableView *)table;
    }
    if ([controller isKindOfClass:[UIViewController class]] && [(UIViewController *)controller isViewLoaded]) {
        return TEPrefsFindTableViewInView(((UIViewController *)controller).view);
    }
    return nil;
}

static void TEPrefsScanVisibleInlineCells(id controller, UITableView *tableView);

static void TEPrefsRescanPickCellsNow(id controller) {
    UITableView *tv = TEPrefsTableViewForController(controller);
    if (tv) TEPrefsScanVisibleInlineCells(controller, tv);
}

static void TEPrefsRescanPickCellsDelayed(id controller) {
    if (!controller) return;
    id ctrl = [controller retain];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
        TEPrefsRescanPickCellsNow(ctrl);
        [ctrl release];
    });
}

static void TEPrefsScanVisibleInlineCells(id controller, UITableView *tableView) {
    if (!controller || !tableView || gTEPrefsScanningInline) return;
    NSArray *visible = tableView.visibleCells;
    if (visible.count == 0) return;
    gTEPrefsScanningInline = YES;
    for (UITableViewCell *cell in visible) {
        if (![cell isKindOfClass:[UITableViewCell class]]) continue;
        NSIndexPath *ip = [tableView indexPathForCell:cell];
        id spec = TEPrefsCellSpecifier(cell);
        if (!spec && ip) spec = TEPrefsControllerSpecifierAtIndexPath(controller, ip);
        NSString *action = TEPrefsSpecifierActionName(spec);
        if ([action isEqualToString:@"te_netLayoutPick"] ||
            [action isEqualToString:@"te_battLayoutPick"] ||
            [action isEqualToString:@"te_shotVibPick"]) {
            TEPrefsApplyPickCellAttributedStyle(cell);
        } else {
            TEPrefsResetPickCellStyle(cell);
        }
        id keyObj = TEPrefsSpecifierPropertyValue(spec, @"key");
        NSString *key = [keyObj isKindOfClass:[NSString class]] ? (NSString *)keyObj : nil;
        if (key && TEPrefsInlineKindForKey(key) >= 0) {
            TEPrefsAttachInlineViewToCell(cell, key);
        } else {
            TEPrefsResetInlineCell(cell);
        }
    }
    gTEPrefsScanningInline = NO;
}

static BOOL gTEPrefsScanScheduled = NO;

static void TEPrefsTableLayoutHook(id self, SEL _cmd) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    if (![self isKindOfClass:[UITableView class]]) return;
    // 不在 layoutSubviews 调用栈里直接改 cell 子视图（会触发重排/递归，滚动时风险高）。
    // 合并到下一次主队列回调再挂载内嵌控件。
    if (gTEPrefsScanScheduled) return;
    UITableView *tableView = (UITableView *)self;
    id delegate = tableView.delegate;
    if (![delegate isKindOfClass:[UIViewController class]]) return;
    if (!TEPrefsControllerHasOverlayRows(delegate)) return;
    gTEPrefsScanScheduled = YES;
    id ctrl = [delegate retain];
    UITableView *tv = [tableView retain];
    dispatch_async(dispatch_get_main_queue(), ^{
        gTEPrefsScanScheduled = NO;
        if (ctrl && tv && tv.window) {
            TEPrefsScanVisibleInlineCells(ctrl, tv);
        }
        [ctrl release];
        [tv release];
    });
}

static void TEStyleAlertActionTitleColor(UIAlertAction *action, UIColor *color) {
    if (!action || !color) return;
    @try {
        [action setValue:color forKey:@"titleTextColor"];
    } @catch (NSException *ex) {
        (void)ex;
    }
}

static NSString *TEShotVibrationTitleForLevel(int level) {
    switch (level) {
        case 5: return @"单次强震";
        case 6: return @"2 次叠加";
        case 7: return @"3 次叠加";
        case 8: return @"4 次叠加";
        case 9: return @"5 次叠加";
        case 10: return @"6 次叠加";
    }
    return @"3 次叠加";
}

static void TEPrefsPickShotVibration(id controller) {
    if (![controller isKindOfClass:[UIViewController class]]) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"震动强度"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    int cur = TEPrefInt(kVibrationKey, 7);
    if (cur < 5 || cur > 10) cur = 7;
    for (int level = 5; level <= 10; level++) {
        int value = level;
        NSString *title = TEShotVibrationTitleForLevel(level);
        NSString *actionTitle = (cur == level) ? [NSString stringWithFormat:@"✓ %@", title] : title;
        UIAlertAction *act = [UIAlertAction actionWithTitle:actionTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            (void)action;
            TESetPrefDouble(kVibrationKey, (double)value);
            TEPostOverlayPrefsChanged();
            TEPrefsRefreshOverlaySettingsUI(controller);
        }];
        TEStyleAlertActionTitleColor(act, [UIColor labelColor]);
        [sheet addAction:act];
    }
    UIAlertAction *cancel = [UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil];
    TEStyleAlertActionTitleColor(cancel, [UIColor labelColor]);
    [sheet addAction:cancel];
    [((UIViewController *)controller) presentViewController:sheet animated:YES completion:nil];
}

static void TEPrefsPickOverlayLayout(id controller, NSString *key, NSString *title) {
    if (![controller isKindOfClass:[UIViewController class]]) return;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    int cur = TEPrefInt(key, 0);
    NSArray<NSString *> *titles = @[@"上下两行显示", @"同排一行显示"];
    for (NSInteger i = 0; i < titles.count; i++) {
        int value = (int)i;
        BOOL selected = (cur == value);
        NSString *actionTitle = selected ? [NSString stringWithFormat:@"✓ %@", titles[(NSUInteger)i]] : titles[(NSUInteger)i];
        UIAlertAction *act = [UIAlertAction actionWithTitle:actionTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            (void)action;
            TESetPrefDouble(key, (double)value);
            TEPostOverlayPrefsChanged();
            TEPrefsRefreshOverlaySettingsUI(controller);
        }];
        TEStyleAlertActionTitleColor(act, [UIColor labelColor]);
        [sheet addAction:act];
    }
    UIAlertAction *cancel = [UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil];
    TEStyleAlertActionTitleColor(cancel, [UIColor labelColor]);
    [sheet addAction:cancel];
    [((UIViewController *)controller) presentViewController:sheet animated:YES completion:nil];
}

static void TEPrefsOverlayButtonAction(id self, SEL _cmd) {
    NSString *name = NSStringFromSelector(_cmd);
    id controller = self;
    BOOL handled = YES;

    if ([name isEqualToString:@"te_netFontMinus"]) TEPrefsChangeFontSize(kNetSpeedFontSizeKey, -1);
    else if ([name isEqualToString:@"te_netFontPlus"]) TEPrefsChangeFontSize(kNetSpeedFontSizeKey, 1);
    else if ([name isEqualToString:@"te_netWeightMinus"]) TEPrefsChangeWeight(kNetSpeedWeightKey, kNetSpeedBoldKey, -1);
    else if ([name isEqualToString:@"te_netWeightPlus"]) TEPrefsChangeWeight(kNetSpeedWeightKey, kNetSpeedBoldKey, 1);
    else if ([name isEqualToString:@"te_netPosLeft"]) TEPrefsChangePosition(TEStatusOverlayKindNetwork, -TEOverlayPositionStepPrefForKind(TEStatusOverlayKindNetwork), 0);
    else if ([name isEqualToString:@"te_netPosRight"]) TEPrefsChangePosition(TEStatusOverlayKindNetwork, TEOverlayPositionStepPrefForKind(TEStatusOverlayKindNetwork), 0);
    else if ([name isEqualToString:@"te_netPosUp"]) TEPrefsChangePosition(TEStatusOverlayKindNetwork, 0, -TEOverlayPositionStepPrefForKind(TEStatusOverlayKindNetwork));
    else if ([name isEqualToString:@"te_netPosDown"]) TEPrefsChangePosition(TEStatusOverlayKindNetwork, 0, TEOverlayPositionStepPrefForKind(TEStatusOverlayKindNetwork));
    else if ([name isEqualToString:@"te_battFontMinus"]) TEPrefsChangeFontSize(kBatteryInfoFontSizeKey, -1);
    else if ([name isEqualToString:@"te_battFontPlus"]) TEPrefsChangeFontSize(kBatteryInfoFontSizeKey, 1);
    else if ([name isEqualToString:@"te_battWeightMinus"]) TEPrefsChangeWeight(kBatteryInfoWeightKey, kBatteryInfoBoldKey, -1);
    else if ([name isEqualToString:@"te_battWeightPlus"]) TEPrefsChangeWeight(kBatteryInfoWeightKey, kBatteryInfoBoldKey, 1);
    else if ([name isEqualToString:@"te_battPosLeft"]) TEPrefsChangePosition(TEStatusOverlayKindBattery, -TEOverlayPositionStepPrefForKind(TEStatusOverlayKindBattery), 0);
    else if ([name isEqualToString:@"te_battPosRight"]) TEPrefsChangePosition(TEStatusOverlayKindBattery, TEOverlayPositionStepPrefForKind(TEStatusOverlayKindBattery), 0);
    else if ([name isEqualToString:@"te_battPosUp"]) TEPrefsChangePosition(TEStatusOverlayKindBattery, 0, -TEOverlayPositionStepPrefForKind(TEStatusOverlayKindBattery));
    else if ([name isEqualToString:@"te_battPosDown"]) TEPrefsChangePosition(TEStatusOverlayKindBattery, 0, TEOverlayPositionStepPrefForKind(TEStatusOverlayKindBattery));
    else if ([name isEqualToString:@"te_chargeFontMinus"]) TEPrefsChangeFontSize(kChargePowerFontSizeKey, -1);
    else if ([name isEqualToString:@"te_chargeFontPlus"]) TEPrefsChangeFontSize(kChargePowerFontSizeKey, 1);
    else if ([name isEqualToString:@"te_chargeWeightMinus"]) TEPrefsChangeWeight(kChargePowerWeightKey, kChargePowerBoldKey, -1);
    else if ([name isEqualToString:@"te_chargeWeightPlus"]) TEPrefsChangeWeight(kChargePowerWeightKey, kChargePowerBoldKey, 1);
    else if ([name isEqualToString:@"te_chargePosLeft"]) TEPrefsChangePosition(TEStatusOverlayKindCharge, -TEOverlayPositionStepPrefForKind(TEStatusOverlayKindCharge), 0);
    else if ([name isEqualToString:@"te_chargePosRight"]) TEPrefsChangePosition(TEStatusOverlayKindCharge, TEOverlayPositionStepPrefForKind(TEStatusOverlayKindCharge), 0);
    else if ([name isEqualToString:@"te_chargePosUp"]) TEPrefsChangePosition(TEStatusOverlayKindCharge, 0, -TEOverlayPositionStepPrefForKind(TEStatusOverlayKindCharge));
    else if ([name isEqualToString:@"te_chargePosDown"]) TEPrefsChangePosition(TEStatusOverlayKindCharge, 0, TEOverlayPositionStepPrefForKind(TEStatusOverlayKindCharge));
    else if ([name isEqualToString:@"te_timeFontMinus"]) TEPrefsChangeFontSize(kTimeOverlayFontSizeKey, -1);
    else if ([name isEqualToString:@"te_timeFontPlus"]) TEPrefsChangeFontSize(kTimeOverlayFontSizeKey, 1);
    else if ([name isEqualToString:@"te_timeWeightMinus"]) TEPrefsChangeWeight(kTimeOverlayWeightKey, kTimeOverlayBoldKey, -1);
    else if ([name isEqualToString:@"te_timeWeightPlus"]) TEPrefsChangeWeight(kTimeOverlayWeightKey, kTimeOverlayBoldKey, 1);
    else if ([name isEqualToString:@"te_timePosLeft"]) TEPrefsChangePosition(TEStatusOverlayKindTime, -TEOverlayPositionStepPrefForKind(TEStatusOverlayKindTime), 0);
    else if ([name isEqualToString:@"te_timePosRight"]) TEPrefsChangePosition(TEStatusOverlayKindTime, TEOverlayPositionStepPrefForKind(TEStatusOverlayKindTime), 0);
    else if ([name isEqualToString:@"te_timePosUp"]) TEPrefsChangePosition(TEStatusOverlayKindTime, 0, -TEOverlayPositionStepPrefForKind(TEStatusOverlayKindTime));
    else if ([name isEqualToString:@"te_timePosDown"]) TEPrefsChangePosition(TEStatusOverlayKindTime, 0, TEOverlayPositionStepPrefForKind(TEStatusOverlayKindTime));
    else if ([name isEqualToString:@"te_netPrefixEdit"]) {
        TEPrefsPresentPrefixEditor(controller, kNetPrefixKey, @"修改网速前缀标识",
                                   @"↑,↓");
        return;
    } else if ([name isEqualToString:@"te_battPrefixEdit"]) {
        TEPrefsPresentPrefixEditor(controller, kBatteryPrefixKey, @"修改电池前缀标识",
                                   @"温度,电流");
        return;
    } else if ([name isEqualToString:@"te_chargePrefixEdit"]) {
        TEPrefsPresentPrefixEditor(controller, kChargePowerPrefixKey, @"修改充电前缀标识",
                                   @"充电");
        return;
    } else if ([name isEqualToString:@"te_netStyleEdit"]) {
        TEPrefsPresentStylePanel(controller, TEStatusOverlayKindNetwork);
        return;
    } else if ([name isEqualToString:@"te_battStyleEdit"]) {
        TEPrefsPresentStylePanel(controller, TEStatusOverlayKindBattery);
        return;
    } else if ([name isEqualToString:@"te_chargeStyleEdit"]) {
        TEPrefsPresentStylePanel(controller, TEStatusOverlayKindCharge);
        return;
    } else if ([name isEqualToString:@"te_timeStyleEdit"]) {
        TEPrefsPresentStylePanel(controller, TEStatusOverlayKindTime);
        return;
    } else if ([name isEqualToString:@"te_netLayoutPick"]) {
        TEPrefsPickOverlayLayout(controller, kNetSpeedLayoutKey, @"网速显示方式");
        return;
    } else if ([name isEqualToString:@"te_battLayoutPick"]) {
        TEPrefsPickOverlayLayout(controller, kBatteryInfoLayoutKey, @"温度电流显示方式");
        return;
    } else if ([name isEqualToString:@"te_shotVibPick"]) {
        TEPrefsPickShotVibration(controller);
        return;
    } else {
        handled = NO;
    }

    if (handled) {
        for (int i = 0; i < kTEStatusOverlayKindCount; i++) {
            TEStatusOverlayKind kind = (TEStatusOverlayKind)i;
            CGPoint cur = TEOverlaySavedOrigin(kind);
            CGPoint clamped = TEClampPrefsPosition(kind, cur);
            if (cur.x != clamped.x || cur.y != clamped.y) {
                TEOverlaySaveOrigin(kind, clamped);
            }
        }
        TEPostOverlayPrefsChanged();
        TEPrefsRefreshOverlaySettingsUI(controller);
    }
}

static void TEInstallOverlayPrefActions(Class psListCls) {
    if (!psListCls) return;
    static const char *actionNames[] = {
        "te_netFontMinus", "te_netFontPlus", "te_netWeightMinus", "te_netWeightPlus",
        "te_netPosLeft", "te_netPosRight", "te_netPosUp", "te_netPosDown",
        "te_netPrefixEdit", "te_netStyleEdit",
        "te_battFontMinus", "te_battFontPlus", "te_battWeightMinus", "te_battWeightPlus",
        "te_battPosLeft", "te_battPosRight", "te_battPosUp", "te_battPosDown",
        "te_battPrefixEdit", "te_battStyleEdit", "te_netLayoutPick", "te_battLayoutPick", "te_shotVibPick",
        "te_chargeFontMinus", "te_chargeFontPlus", "te_chargeWeightMinus", "te_chargeWeightPlus",
        "te_chargePosLeft", "te_chargePosRight", "te_chargePosUp", "te_chargePosDown",
        "te_chargePrefixEdit", "te_chargeStyleEdit",
        "te_timeFontMinus", "te_timeFontPlus", "te_timeWeightMinus", "te_timeWeightPlus",
        "te_timePosLeft", "te_timePosRight", "te_timePosUp", "te_timePosDown", "te_timeStyleEdit",
    };
    for (size_t i = 0; i < sizeof(actionNames) / sizeof(actionNames[0]); i++) {
        SEL sel = sel_registerName(actionNames[i]);
        if (!class_getInstanceMethod(psListCls, sel)) {
            class_addMethod(psListCls, sel, (IMP)TEPrefsOverlayButtonAction, "v@:");
        }
    }
}

static void TEPrefsReloadSpecifier(id controller, id spec) {
    if (!controller || !spec) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (![controller isKindOfClass:[UIViewController class]]) return;
        if (![(UIViewController *)controller isViewLoaded]) return;
        SEL reloadSel = NSSelectorFromString(@"reloadSpecifier:");
        if ([controller respondsToSelector:reloadSel]) {
            ((void (*)(id, SEL, id))objc_msgSend)(controller, reloadSel, spec);
        }
        TEPrefsRescanPickCellsDelayed(controller);
    });
    TEPrefsRescanPickCellsDelayed(controller);
}

static NSString *TEPrefsSpecifierActionName(id spec) {
    if (!spec) return nil;
    SEL propSel = NSSelectorFromString(@"propertyForKey:");
    if ([spec respondsToSelector:propSel]) {
        id actionObj = ((id (*)(id, SEL, id))objc_msgSend)(spec, propSel, @"action");
        if ([actionObj isKindOfClass:[NSString class]]) return (NSString *)actionObj;
        if ([actionObj isKindOfClass:[NSValue class]] &&
            strcmp([(NSValue *)actionObj objCType], @encode(SEL)) == 0) {
            SEL sel = (SEL)[(NSValue *)actionObj pointerValue];
            if (sel) return NSStringFromSelector(sel);
        }
    }
    SEL actionSel = NSSelectorFromString(@"action");
    if ([spec respondsToSelector:actionSel]) {
        SEL sel = ((SEL (*)(id, SEL))objc_msgSend)(spec, actionSel);
        if (sel) return NSStringFromSelector(sel);
    }
    return nil;
}

static BOOL TEPrefsLabelIsOverlayGroup(NSString *label, TEStatusOverlayKind *outKind) {
    if ([label isEqualToString:kTENetGroupLabel]) { if (outKind) *outKind = TEStatusOverlayKindNetwork; return YES; }
    if ([label isEqualToString:kTEBatteryGroupLabel]) { if (outKind) *outKind = TEStatusOverlayKindBattery; return YES; }
    if ([label isEqualToString:kTEChargeGroupLabel]) { if (outKind) *outKind = TEStatusOverlayKindCharge; return YES; }
    if ([label isEqualToString:kTETimeGroupLabel]) { if (outKind) *outKind = TEStatusOverlayKindTime; return YES; }
    return NO;
}

static void TEPrefsRefreshOverlaySettingsUI(id controller) {
    if (!controller || ![controller isKindOfClass:[UIViewController class]]) return;
    TEMigratePrefixKeysIfNeeded();
    SEL specsSel = NSSelectorFromString(@"specifiers");
    if (![controller respondsToSelector:specsSel]) return;
    id specsObj = ((id (*)(id, SEL))objc_msgSend)(controller, specsSel);
    if (![specsObj isKindOfClass:[NSArray class]]) return;
    NSArray *specs = (NSArray *)specsObj;

    BOOL hasOverlayRows = NO;
    for (id spec in specs) {
        NSString *action = TEPrefsSpecifierActionName(spec);
        if ([action hasPrefix:@"te_"]) {
            hasOverlayRows = YES;
            break;
        }
        SEL propSel = NSSelectorFromString(@"propertyForKey:");
        if (![spec respondsToSelector:propSel]) continue;
        id labelObj = ((id (*)(id, SEL, id))objc_msgSend)(spec, propSel, @"label");
        if ([labelObj isKindOfClass:[NSString class]] &&
            TEPrefsLabelIsOverlayGroup((NSString *)labelObj, NULL)) {
            hasOverlayRows = YES;
            break;
        }
    }
    if (!hasOverlayRows) return;

    BOOL viewLoaded = [(UIViewController *)controller isViewLoaded];
    for (id spec in specs) {
        SEL propSel = NSSelectorFromString(@"propertyForKey:");
        if (![spec respondsToSelector:propSel]) continue;

        id keyObj = ((id (*)(id, SEL, id))objc_msgSend)(spec, propSel, @"key");
        NSString *key = [keyObj isKindOfClass:[NSString class]] ? (NSString *)keyObj : nil;
        if (key && TEPrefsInlineKindForKey(key) >= 0) {
            BOOL isStyle = TEPrefsCellKeyIsStyle(key);
            TEPrefsSetSpecifierProperty(spec, @(isStyle ? 132.0 : 48.0), @"height");
            continue;
        }

        id labelObj = ((id (*)(id, SEL, id))objc_msgSend)(spec, propSel, @"label");
        NSString *action = TEPrefsSpecifierActionName(spec);
        NSString *labelText = [labelObj isKindOfClass:[NSString class]] ? (NSString *)labelObj : nil;
        if (labelText && TEPrefsLabelIsOverlayGroup(labelText, NULL)) {
            // 不再显示“当前：位置/字号/加粗”的摘要 footer。
            TEPrefsSetSpecifierProperty(spec, @"", @"footerText");
            continue;
        }
        if (action.length == 0) continue;

        NSString *newLabel = nil;
        if ([action isEqualToString:@"te_netLayoutPick"]) {
            int layout = TEPrefInt(kNetSpeedLayoutKey, 0);
            newLabel = [NSString stringWithFormat:@"网速显示方式：%@", layout == 0 ? @"上下两行显示" : @"同排一行显示"];
        } else if ([action isEqualToString:@"te_battLayoutPick"]) {
            int layout = TEPrefInt(kBatteryInfoLayoutKey, 0);
            newLabel = [NSString stringWithFormat:@"温度电流显示方式：%@", layout == 0 ? @"上下两行显示" : @"同排一行显示"];
        } else if ([action isEqualToString:@"te_shotVibPick"]) {
            int level = TEPrefInt(kVibrationKey, 7);
            if (level < 5 || level > 10) level = 7;
            newLabel = [NSString stringWithFormat:@"震动强度：%@", TEShotVibrationTitleForLevel(level)];
        }
        if (newLabel) {
            if (![labelText isEqualToString:newLabel]) {
                TEPrefsSetSpecifierLabel(spec, newLabel);
                if (viewLoaded) TEPrefsReloadSpecifier(controller, spec);
            }
        }
    }
    if (viewLoaded) TEPrefsRescanPickCellsDelayed(controller);
}

#pragma mark - 状态栏内嵌显示（随原生状态栏一起隐藏/显示）

static UIView *gTEOverlayContentView = nil;
static UIView *gTEOverlayHostView = nil; // 当前挂载的原生状态栏前景视图（不持有）
static UIView *gTEGraceWrapView = nil; // 过渡期挂到 SBAppSwitcherPageView 顶部的包装视图
static UIImageView *gTECoverMirrorView = nil;
static UIImageView *gTEStatusWinMirrorView = nil; // UIStatusBarWindow 顶层状态栏的预挂镜像（通知中心完全展开过渡用）
static void TECreateOverlayContentIfNeeded(void);
static void TEEnsureOverlayContentAndHost(void);
static UILabel *gTENetOverlayLabel = nil;
static UILabel *gTEBatteryOverlayLabel = nil;
static UILabel *gTEBatteryPercentLabel = nil;
static UIView *gTEBatteryNativeItemView = nil;
static int gTEBatteryPercentValue = -1;
static BOOL gTEBatteryPercentEnabled = YES;
static UILabel *gTEChargeOverlayLabel = nil;
static UIView *gTETimeOverlayContainer = nil;
static UILabel *gTETimeBigLabel = nil;
static UILabel *gTETimeWeekLabel = nil;
static UILabel *gTETimeDateLabel = nil;
static UILabel *gTETimeLunarLabel = nil;

static BOOL gTENetFeatureEnabled = YES;
static BOOL gTEBatteryFeatureEnabled = YES;
static BOOL gTEChargeFeatureEnabled = YES;
static BOOL gTETimeFeatureEnabled = YES;
static BOOL gTENetShowLockCached = YES;
static BOOL gTEBatteryShowLockCached = YES;
static BOOL gTEChargeShowLockCached = YES;
static BOOL gTETimeShowLockCached = NO;
static BOOL gTEPluggedCached = NO;

static BOOL TEOverlayCoverSheetPresented(void);
static BOOL TEControlCenterPresented(void);
static BOOL TEAppStatusBarVisibleNow(void);
static UIColor *TENativeClockOriginalColor(UIView *v);
static UIColor *TENativeClockOriginalShadowColor(UIView *v);
static CGSize TENativeClockOriginalShadowOffset(UIView *v);
static void TEOverlayTick(void);
static void TEUpdateAllOverlayLabels(TEBatteryMetrics metrics);
static void TERefreshOverlayVisibilityAndStyle(void);
static void TEScanNativeClockViews(void);
static void TEDiagLog(NSString *fmt, ...);
static void TEIconDiag3(NSString *fmt, ...);
static void TEApplyNativeClockHiding(BOOL hide);
static UIWindowScene *TEActiveOverlayWindowScene(void);
static CGSize TEOverlayScreenSize(void);
static CGRect TEClampedOverlayFrame(CGPoint origin, CGSize size);

static UIView *gTEStatusBarTimeView = nil;
static UIColor *gTEStatusBarTimeTextColor = nil;
static UIColor *gTEStatusBarTimeShadowColor = nil;
static CGSize gTEStatusBarTimeShadowOffset = {0.0, 0.0};
static BOOL gTEStatusBarTimeVisible = NO;
static UIWindowScene *gTEStatusBarTimeWindowScene = nil;
static CGFloat gTEStatusBarTimeWindowLevel = 0.0;

static NSArray<UIWindow *> *TEAllWindowsIncludingScenes(void) {
    NSMutableArray<UIWindow *> *result = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];

    Class uiWindowCls = NSClassFromString(@"UIWindow");
    SEL allWinSel = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
    if (uiWindowCls && [uiWindowCls respondsToSelector:allWinSel]) {
        NSArray *allWins = ((NSArray *(*)(id, SEL, BOOL, BOOL))objc_msgSend)(uiWindowCls, allWinSel, YES, NO);
        for (id obj in allWins) {
            if (![obj isKindOfClass:[UIWindow class]]) continue;
            UIWindow *w = (UIWindow *)obj;
            NSValue *key = [NSValue valueWithPointer:(__bridge const void *)w];
            if (![seen containsObject:key]) {
                [seen addObject:key];
                [result addObject:w];
            }
        }
    }

    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *w in ((UIWindowScene *)scene).windows) {
            if (!w) continue;
            NSValue *key = [NSValue valueWithPointer:(__bridge const void *)w];
            if (![seen containsObject:key]) {
                [seen addObject:key];
                [result addObject:w];
            }
        }
    }

    SEL windowsSel = NSSelectorFromString(@"windows");
    UIApplication *app = [UIApplication sharedApplication];
    if ([app respondsToSelector:windowsSel]) {
        NSArray *wins = ((NSArray *(*)(id, SEL))objc_msgSend)(app, windowsSel);
        for (UIWindow *w in wins) {
            if (!w) continue;
            NSValue *key = [NSValue valueWithPointer:(__bridge const void *)w];
            if (![seen containsObject:key]) {
                [seen addObject:key];
                [result addObject:w];
            }
        }
    }
    return result;
}

static BOOL TEViewIsInsideOverlayContent(UIView *v) {
    if (!v || !gTEOverlayContentView) return NO;
    for (UIView *cur = v; cur; cur = cur.superview) {
        if (cur == gTEOverlayContentView) return YES;
    }
    return NO;
}

static id TEViewTextValue(UIView *v) {
    SEL sel = NSSelectorFromString(@"text");
    if (!v || ![v respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(v, sel);
}

static UIColor *TEViewTextColorValue(UIView *v) {
    SEL sel = NSSelectorFromString(@"textColor");
    if (!v || ![v respondsToSelector:sel]) return nil;
    id value = ((id (*)(id, SEL))objc_msgSend)(v, sel);
    return [value isKindOfClass:[UIColor class]] ? (UIColor *)value : nil;
}

static UIColor *TEViewShadowColorValue(UIView *v) {
    SEL sel = NSSelectorFromString(@"shadowColor");
    if (!v || ![v respondsToSelector:sel]) return nil;
    id value = ((id (*)(id, SEL))objc_msgSend)(v, sel);
    return [value isKindOfClass:[UIColor class]] ? (UIColor *)value : nil;
}

static CGSize TEViewShadowOffsetValue(UIView *v) {
    SEL sel = NSSelectorFromString(@"shadowOffset");
    if (!v || ![v respondsToSelector:sel]) return CGSizeZero;
    return ((CGSize (*)(id, SEL))objc_msgSend)(v, sel);
}

static BOOL TETextLooksLikeStatusBarClock(id textObj) {
    if (![textObj isKindOfClass:[NSString class]]) return NO;
    NSString *text = [(NSString *)textObj stringByTrimmingCharactersInSet:
                      [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (text.length < 3 || text.length > 12) return NO;
    NSRange colon = [text rangeOfString:@":"];
    if (colon.location == NSNotFound) return NO;

    NSInteger before = (NSInteger)colon.location - 1;
    NSInteger digitsBefore = 0;
    while (before >= 0 && digitsBefore < 3) {
        unichar c = [text characterAtIndex:(NSUInteger)before];
        if (c < '0' || c > '9') break;
        digitsBefore++;
        before--;
    }
    NSInteger after = (NSInteger)colon.location + 1;
    NSInteger digitsAfter = 0;
    while (after < (NSInteger)text.length) {
        unichar c = [text characterAtIndex:(NSUInteger)after];
        if (c < '0' || c > '9') break;
        digitsAfter++;
        after++;
    }
    return (digitsBefore >= 1 && digitsBefore <= 2 && digitsAfter == 2);
}

static BOOL TEViewVisibleForStatusBar(UIView *v) {
    if (!v) return NO;
    UIWindow *win = v.window;
    if (!win || win.hidden || win.alpha <= 0.01) return NO;
    if (v.bounds.size.width < 1.0 || v.bounds.size.height < 1.0) return NO;
    for (UIView *cur = v; cur; cur = cur.superview) {
        if (cur.hidden || cur.alpha <= 0.01) return NO;
    }
    CGRect rect = [v convertRect:v.bounds toView:nil];
    if (CGRectIsNull(rect) || CGRectIsEmpty(rect)) return NO;
    if (!CGRectIntersectsRect(rect, win.bounds)) return NO;
    return YES;
}

static UIColor *TEResolvedColorForStatusBar(UIColor *color, UIView *v) {
    if (![color isKindOfClass:[UIColor class]]) return nil;
    if ([color respondsToSelector:@selector(resolvedColorWithTraitCollection:)] && v) {
        UIColor *resolved = [color resolvedColorWithTraitCollection:v.traitCollection];
        if (resolved) return resolved;
    }
    return color;
}

static BOOL TEUIColorUsable(UIColor *color) {
    if (![color isKindOfClass:[UIColor class]]) return NO;
    CGFloat r = 0.0, g = 0.0, b = 0.0, a = 0.0;
    if ([color getRed:&r green:&g blue:&b alpha:&a]) return a > 0.01;
    CGFloat white = 0.0;
    if ([color getWhite:&white alpha:&a]) return a > 0.01;
    return YES;
}

static UILabel *TEFindColoredLabelUnderView(UIView *v, NSInteger depth) {
    if (!v || depth > 6) return nil;
    for (UIView *sub in v.subviews) {
        if ([sub isKindOfClass:[UILabel class]] && TEViewVisibleForStatusBar(sub)) {
            UIColor *c = TEResolvedColorForStatusBar(((UILabel *)sub).textColor, sub);
            if (TEUIColorUsable(c)) return (UILabel *)sub;
        }
        UILabel *found = TEFindColoredLabelUnderView(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

typedef struct {
    UIView *view;
    CGFloat score;
    BOOL visible;
} TEStatusBarTimeCandidate;

static void TEConsiderStatusBarTimeCandidate(UIView *v, TEStatusBarTimeCandidate *best) {
    if (!v || !best || TEViewIsInsideOverlayContent(v)) return;
    id textObj = TEViewTextValue(v);
    if (![textObj isKindOfClass:[NSString class]]) return;
    NSString *text = (NSString *)textObj;
    NSString *cls = NSStringFromClass([v class]) ?: @"";
    BOOL textIsTime = TETextLooksLikeStatusBarClock(text);
    BOOL classHasTime = ([cls rangeOfString:@"Time"].location != NSNotFound);
    BOOL classHasStatusString = ([cls rangeOfString:@"StatusBarString"].location != NSNotFound);
    if (!textIsTime && !classHasTime && !classHasStatusString) return;
    if (!textIsTime && text.length > 0) return;

    CGRect rect = [v convertRect:v.bounds toView:nil];
    if (rect.size.width < 1.0 || rect.size.height < 1.0) return;
    if (rect.origin.y < -4.0 || rect.origin.y > 80.0) return;

    BOOL visible = TEViewVisibleForStatusBar(v);
    CGFloat score = 0.0;
    if (textIsTime) score += 100.0;
    if ([cls rangeOfString:@"StatusBarTime"].location != NSNotFound) score += 90.0;
    else if (classHasStatusString) score += 60.0;
    else if (classHasTime) score += 30.0;
    if ([v isKindOfClass:[UILabel class]]) score += 20.0;
    if (visible) score += 1000.0;
    if (v.window && v.window.windowLevel >= UIWindowLevelStatusBar - 1.0) score += 30.0;
    if (v.window && v.window.screen == [UIScreen mainScreen]) score += 15.0;
    UIColor *c = TEResolvedColorForStatusBar(TEViewTextColorValue(v), v);
    if (TEUIColorUsable(c)) score += 50.0;

    if (score > best->score) {
        best->view = v;
        best->score = score;
        best->visible = visible;
    }
}

static void TEScanStatusBarTimeViews(UIView *v, BOOL inStatusBarContext,
                                     NSInteger depth, NSInteger *budget,
                                     TEStatusBarTimeCandidate *best) {
    if (!v || depth > 20 || !budget || *budget <= 0) return;
    if (v == gTEOverlayContentView) return;
    (*budget)--;
    NSString *cls = NSStringFromClass([v class]) ?: @"";
    BOOL context = inStatusBarContext || ([cls rangeOfString:@"StatusBar"].location != NSNotFound);
    if (context) TEConsiderStatusBarTimeCandidate(v, best);
    for (UIView *sub in v.subviews) {
        TEScanStatusBarTimeViews(sub, context, depth + 1, budget, best);
    }
}

static UIView *TEFindStatusBarTimeView(void) {
    NSArray<UIWindow *> *wins = TEAllWindowsIncludingScenes();
    TEStatusBarTimeCandidate best = {nil, -1.0, NO};

    for (UIWindow *w in wins) {
        if (!w) continue;
        NSString *wcls = NSStringFromClass([w class]) ?: @"";
        if ([wcls rangeOfString:@"CoverSheet"].location != NSNotFound ||
            [wcls rangeOfString:@"ControlCenter"].location != NSNotFound) continue;
        BOOL statusWindow = ([wcls rangeOfString:@"StatusBar"].location != NSNotFound) ||
                            ([wcls rangeOfString:@"SceneLayout"].location != NSNotFound);
        if (!statusWindow) continue;
        NSInteger budget = 800;
        TEScanStatusBarTimeViews(w, YES, 1, &budget, &best);
    }
    if (best.view) return best.view;

    NSInteger budget = 2500;
    for (UIWindow *w in wins) {
        if (!w) continue;
        NSString *wcls = NSStringFromClass([w class]) ?: @"";
        if ([wcls rangeOfString:@"CoverSheet"].location != NSNotFound ||
            [wcls rangeOfString:@"ControlCenter"].location != NSNotFound) continue;
        if (budget <= 0) break;
        TEScanStatusBarTimeViews(w, NO, 1, &budget, &best);
    }
    return best.view;
}

static BOOL TEStatusBarTimeViewLooksValid(UIView *v) {
    if (!v || !v.window) return NO;
    id textObj = TEViewTextValue(v);
    if ([textObj isKindOfClass:[NSString class]] && TETextLooksLikeStatusBarClock(textObj)) return YES;
    NSString *cls = NSStringFromClass([v class]) ?: @"";
    if ([cls rangeOfString:@"StatusBarTime"].location != NSNotFound) return YES;
    if ([cls rangeOfString:@"StatusBar"].location != NSNotFound &&
        [cls rangeOfString:@"Time"].location != NSNotFound) return YES;
    return NO;
}

static id TESBStatusBarManagerInstance2(void) {
    Class cls = NSClassFromString(@"SBStatusBarManager");
    if (!cls) return nil;
    SEL sel = NSSelectorFromString(@"sharedInstance");
    if (![cls respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(cls, sel);
}

static BOOL TEFrontmostStatusBarInfo(BOOL *outHidden, NSInteger *outStyle,
                                     UIColor **outColor, CGFloat *outAlpha) {
    id mgr = TESBStatusBarManagerInstance2();
    if (!mgr) return NO;
    SEL hiddenSel = NSSelectorFromString(@"isFrontmostStatusBarHidden");
    if (![mgr respondsToSelector:hiddenSel]) return NO;
    BOOL hidden = ((BOOL (*)(id, SEL))objc_msgSend)(mgr, hiddenSel);
    NSInteger style = -1;
    UIColor *color = nil;
    CGFloat alpha = 1.0;
    SEL reqSel = NSSelectorFromString(@"frontmostStatusBarStyleRequest");
    if ([mgr respondsToSelector:reqSel]) {
        id req = ((id (*)(id, SEL))objc_msgSend)(mgr, reqSel);
        if (req) {
            SEL s = NSSelectorFromString(@"style");
            if ([req respondsToSelector:s]) style = ((NSInteger (*)(id, SEL))objc_msgSend)(req, s);
            s = NSSelectorFromString(@"foregroundColor");
            if ([req respondsToSelector:s]) {
                id c = ((id (*)(id, SEL))objc_msgSend)(req, s);
                if ([c isKindOfClass:[UIColor class]]) color = (UIColor *)c;
            }
            s = NSSelectorFromString(@"foregroundAlpha");
            if ([req respondsToSelector:s]) alpha = ((CGFloat (*)(id, SEL))objc_msgSend)(req, s);
        }
    }
    if (outHidden) *outHidden = hidden;
    if (outStyle) *outStyle = style;
    if (outColor) *outColor = color;
    if (outAlpha) *outAlpha = alpha;
    return YES;
}

static NSString *TEColorSignature(UIColor *c) {
    if (![c isKindOfClass:[UIColor class]]) return @"nil";
    CGFloat r = 0.0, g = 0.0, b = 0.0, a = 0.0;
    if ([c getRed:&r green:&g blue:&b alpha:&a]) {
        return [NSString stringWithFormat:@"%.2f,%.2f,%.2f,%.2f", r, g, b, a];
    }
    CGFloat w = 0.0;
    if ([c getWhite:&w alpha:&a]) return [NSString stringWithFormat:@"w%.2f,%.2f", w, a];
    return [c description] ?: @"?";
}

static NSString *gTELastAppliedSBSig = nil;
static BOOL gTECurrentCover = NO;

static NSString *TECurrentSBSignature(void) {
    return [NSString stringWithFormat:@"v%d|c%@|cv%d|sh%@|%.1f,%.1f|cc%d",
            (int)gTEStatusBarTimeVisible, TEColorSignature(gTEStatusBarTimeTextColor), (int)gTECurrentCover,
            TEColorSignature(gTEStatusBarTimeShadowColor),
            gTEStatusBarTimeShadowOffset.width, gTEStatusBarTimeShadowOffset.height,
            (int)TEControlCenterPresented()];
}

static void TEUpdateStatusBarTimeState(void) {
    BOOL cover = TEOverlayCoverSheetPresented();
    // v2.7.79: CoverSheet 窗口在收起动画期间仍可见，但 App 自己的状态栏已经恢复；
    // 此时不能再用通知中心的白色覆盖全局颜色，否则关闭通知中心会先白后黑闪一下。
    BOOL coverActive = cover && (TEIsLocked() || !TEAppStatusBarVisibleNow());
    NSTimeInterval now = CACurrentMediaTime();
    UIWindowScene *sbScene = nil;
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if ([sc isKindOfClass:[UIWindowScene class]]) {
            sbScene = (UIWindowScene *)sc;
            break;
        }
    }

    static BOOL sLastCoverForScan = NO;
    UIView *v = gTEStatusBarTimeView;
    if (v && !TEStatusBarTimeViewLooksValid(v)) {
        [gTEStatusBarTimeView release];
        gTEStatusBarTimeView = nil;
        v = nil;
    }
    if (!v) {
        BOOL allowScan = !cover || !sLastCoverForScan;
        if (allowScan) {
            UIView *found = TEFindStatusBarTimeView();
            if (found) {
                [found retain];
                gTEStatusBarTimeView = found;
                v = found;
            }
        }
    }
    sLastCoverForScan = cover;
    BOOL tvVisible = (v != nil) && TEViewVisibleForStatusBar(v);

    static BOOL sHasPrevTV = NO;
    static BOOL sPrevTVVisible = NO;
    static NSTimeInterval sAppTransitionHideUntil = 0.0;
    if (sHasPrevTV && sPrevTVVisible && !tvVisible) {
        sAppTransitionHideUntil = now + 0.28;
    }
    sPrevTVVisible = tvVisible;
    sHasPrevTV = YES;

    BOOL hidden = YES;
    NSInteger style = -1;
    UIColor *fgColor = nil;
    CGFloat fgAlpha = 1.0;
    BOOL fromMgr = TEFrontmostStatusBarInfo(&hidden, &style, &fgColor, &fgAlpha);
    if (fromMgr) {
        BOOL visible;
        if (coverActive) {
            visible = YES;
        } else if (hidden || fgAlpha <= 0.01) {
            visible = NO;
        } else if (tvVisible) {
            visible = YES;
        } else if (now < sAppTransitionHideUntil) {
            visible = NO;
        } else {
            visible = YES;
        }
        UIColor *textColor = nil;
        if (coverActive) {
            textColor = [UIColor whiteColor];
        } else if (fgColor && TEUIColorUsable(fgColor)) {
            textColor = fgColor;
        } else if (style == UIStatusBarStyleLightContent) {
            textColor = [UIColor whiteColor];
        } else if (style == UIStatusBarStyleDarkContent) {
            textColor = [UIColor blackColor];
        } else {
            // iOS 13+ 默认样式（UIStatusBarStyleDefault=0）会随系统浅/深色自动切换文字颜色；
            // 不能固定用黑色，否则深色模式下 App 内状态栏文字（白图标）位置会看不见。
            textColor = [UIColor labelColor];
        }
        gTEStatusBarTimeVisible = visible;
        gTEStatusBarTimeWindowLevel = UIWindowLevelStatusBar;
        if (sbScene != gTEStatusBarTimeWindowScene) {
            [sbScene retain];
            [gTEStatusBarTimeWindowScene release];
            gTEStatusBarTimeWindowScene = sbScene;
        }
        [textColor retain];
        [gTEStatusBarTimeTextColor release];
        gTEStatusBarTimeTextColor = textColor;
        if (gTEStatusBarTimeShadowColor) { [gTEStatusBarTimeShadowColor release]; gTEStatusBarTimeShadowColor = nil; }
        gTEStatusBarTimeShadowOffset = CGSizeZero;
        gTECurrentCover = cover;
        return;
    }

    if (!v) {
        UIStatusBarManager *mgr = sbScene ? sbScene.statusBarManager : nil;
        BOOL hidden2 = YES;
        UIColor *textColor = nil;
        if (mgr) {
            hidden2 = mgr.isStatusBarHidden || (mgr.statusBarFrame.size.height <= 0.5);
            if (mgr.statusBarStyle == UIStatusBarStyleLightContent) textColor = [UIColor whiteColor];
            else if (mgr.statusBarStyle == UIStatusBarStyleDarkContent) textColor = [UIColor blackColor];
            else textColor = [UIColor labelColor];
        }
        if (coverActive) textColor = [UIColor whiteColor];
        gTEStatusBarTimeVisible = (mgr != nil) && !hidden2;
        gTEStatusBarTimeWindowLevel = UIWindowLevelStatusBar;
        if (sbScene != gTEStatusBarTimeWindowScene) {
            [sbScene retain];
            [gTEStatusBarTimeWindowScene release];
            gTEStatusBarTimeWindowScene = sbScene;
        }
        [textColor retain];
        [gTEStatusBarTimeTextColor release];
        gTEStatusBarTimeTextColor = textColor;
        if (gTEStatusBarTimeShadowColor) { [gTEStatusBarTimeShadowColor release]; gTEStatusBarTimeShadowColor = nil; }
        gTEStatusBarTimeShadowOffset = CGSizeZero;
        gTECurrentCover = cover;
        return;
    }

    UIWindow *win = v.window;
    gTEStatusBarTimeVisible = tvVisible;
    gTEStatusBarTimeWindowLevel = win ? win.windowLevel : 0.0;
    UIWindowScene *scene = win ? win.windowScene : nil;
    if (scene != gTEStatusBarTimeWindowScene) {
        [scene retain];
        [gTEStatusBarTimeWindowScene release];
        gTEStatusBarTimeWindowScene = scene;
    }

    UIColor *textColor = TEResolvedColorForStatusBar(TEViewTextColorValue(v), v);
    if (!TEUIColorUsable(textColor)) {
        UIColor *savedColor = TENativeClockOriginalColor(v);
        if (TEUIColorUsable(savedColor)) textColor = TEResolvedColorForStatusBar(savedColor, v);
    }
    if (!TEUIColorUsable(textColor)) {
        UILabel *childLabel = TEFindColoredLabelUnderView(v, 0);
        if (childLabel) textColor = TEResolvedColorForStatusBar(childLabel.textColor, childLabel);
    }
    if (!TEUIColorUsable(textColor)) textColor = [UIColor whiteColor];

    UIColor *shadowColor = TEResolvedColorForStatusBar(TEViewShadowColorValue(v), v);
    if (!TEUIColorUsable(shadowColor)) {
        UIColor *savedShadow = TENativeClockOriginalShadowColor(v);
        if (TEUIColorUsable(savedShadow)) shadowColor = TEResolvedColorForStatusBar(savedShadow, v);
    }
    if (!TEUIColorUsable(shadowColor)) shadowColor = nil;
    CGSize shadowOffset = TEViewShadowOffsetValue(v);
    if (fabs(shadowOffset.width) > 8.0 || fabs(shadowOffset.height) > 8.0) shadowOffset = CGSizeZero;
    if (CGSizeEqualToSize(shadowOffset, CGSizeZero)) {
        CGSize savedOffset = TENativeClockOriginalShadowOffset(v);
        if (fabs(savedOffset.width) <= 8.0 && fabs(savedOffset.height) <= 8.0) shadowOffset = savedOffset;
    }

    if (coverActive) {
        textColor = [UIColor whiteColor];
        shadowColor = nil;
        shadowOffset = CGSizeZero;
    }

    [textColor retain];
    [gTEStatusBarTimeTextColor release];
    gTEStatusBarTimeTextColor = textColor;
    [shadowColor retain];
    [gTEStatusBarTimeShadowColor release];
    gTEStatusBarTimeShadowColor = shadowColor;
    gTEStatusBarTimeShadowOffset = shadowOffset;
    gTECurrentCover = cover;
}

static BOOL TEOverlayCoverSheetPresented(void) {
    if (TEIsLocked()) return YES;

    CGSize screen = TEOverlayScreenSize();
    CGRect screenRect = CGRectMake(0.0, 0.0, screen.width, screen.height);
    for (UIWindow *w in TEAllWindowsIncludingScenes()) {
        if (!w || w.hidden || w.alpha <= 0.01) continue;
        NSString *wcls = NSStringFromClass([w class]) ?: @"";
        if (![wcls containsString:@"CoverSheet"]) continue;
        CGRect frame = [w convertRect:w.bounds toWindow:nil];
        if (!CGRectIntersectsRect(frame, screenRect)) continue;
        return YES;
    }
    return NO;
}

static BOOL TEControlCenterPresented(void) {
    if (TEControlCenterIsVisible()) return YES;
    CGSize screen = TEOverlayScreenSize();
    CGRect screenRect = CGRectMake(0.0, 0.0, screen.width, screen.height);
    for (UIWindow *w in TEAllWindowsIncludingScenes()) {
        if (!w) continue;
        if (w.hidden || w.alpha <= 0.01) continue;
        NSString *wcls = NSStringFromClass([w class]) ?: @"";
        if ([wcls rangeOfString:@"ControlCenter"].location == NSNotFound &&
            [wcls rangeOfString:@"CCUI"].location == NSNotFound) continue;
        if (w.windowLevel < UIWindowLevelStatusBar - 80.0) continue;
        CGRect frame = [w convertRect:w.bounds toWindow:nil];
        if (frame.size.width < 20.0 || frame.size.height < 20.0) continue;
        if (!CGRectIntersectsRect(frame, screenRect)) continue;
        return YES;
    }
    return NO;
}

#pragma mark - 网速 / 电池 / 充电 文本

static void TEUpdateNetworkSpeedSample(void) {
    uint64_t totalUpDelta = 0;
    uint64_t totalDownDelta = 0;

    struct ifaddrs *ifaddr = NULL;
    if (getifaddrs(&ifaddr) != 0) return;

    TENetIfState newStates[16];
    int newCount = 0;
    for (struct ifaddrs *ifa = ifaddr; ifa != NULL; ifa = ifa->ifa_next) {
        if (!ifa->ifa_addr || ifa->ifa_addr->sa_family != AF_LINK) continue;
        if (!ifa->ifa_name || !(ifa->ifa_flags & IFF_UP)) continue;
        const char *name = ifa->ifa_name;
        if (strncmp(name, "en", 2) != 0 && strncmp(name, "pdp_ip", 6) != 0) continue;
        struct if_data *data = (struct if_data *)ifa->ifa_data;
        if (!data) continue;

        BOOL duplicate = NO;
        for (int j = 0; j < newCount; j++) {
            if (strncmp(newStates[j].name, name, IFNAMSIZ) == 0) {
                duplicate = YES;
                break;
            }
        }
        if (duplicate || newCount >= 16) continue;

        uint32_t ib = data->ifi_ibytes;
        uint32_t ob = data->ifi_obytes;
        for (int i = 0; i < gTENetIfStateCount; i++) {
            if (strncmp(gTENetIfStates[i].name, name, IFNAMSIZ) == 0) {
                totalUpDelta += (uint32_t)(ob - gTENetIfStates[i].obytes);
                totalDownDelta += (uint32_t)(ib - gTENetIfStates[i].ibytes);
                break;
            }
        }
        snprintf(newStates[newCount].name, IFNAMSIZ, "%s", name);
        newStates[newCount].ibytes = ib;
        newStates[newCount].obytes = ob;
        newCount++;
    }
    freeifaddrs(ifaddr);

    gTENetIfStateCount = newCount;
    for (int i = 0; i < newCount; i++) gTENetIfStates[i] = newStates[i];

    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    double elapsed = now - gTENetLastSampleTime;
    if (gTENetLastSampleTime <= 0.0) {
        gTENetUpBytesPerSec = 0.0;
        gTENetDownBytesPerSec = 0.0;
    } else if (elapsed > 0.05) {
        gTENetUpBytesPerSec = (double)totalUpDelta / elapsed;
        gTENetDownBytesPerSec = (double)totalDownDelta / elapsed;
    }
    gTENetLastSampleTime = now;
}

static NSString *TEFormatByteRate(double bytesPerSec) {
    if (bytesPerSec < 0.0 || !isfinite(bytesPerSec)) bytesPerSec = 0.0;
    double kb = bytesPerSec / 1024.0;
    if (kb > 1000.0) {
        return [NSString stringWithFormat:@"%.2fMB/s", kb / 1024.0];
    }
    return [NSString stringWithFormat:@"%.1fKB/s", kb];
}

static NSString *TENetworkOverlayText(void) {
    NSString *upPrefix = TEPrefixPartForKey(kNetPrefixKey, @"↑,↓", 0);
    NSString *downPrefix = TEPrefixPartForKey(kNetPrefixKey, @"↑,↓", 1);
    NSString *upLine = [NSString stringWithFormat:@"%@%@", upPrefix ?: @"", TEFormatByteRate(gTENetUpBytesPerSec)];
    NSString *downLine = [NSString stringWithFormat:@"%@%@", downPrefix ?: @"", TEFormatByteRate(gTENetDownBytesPerSec)];
    BOOL swap = TEPrefBool(kNetSpeedSwapKey, NO);
    NSString *first = swap ? downLine : upLine;
    NSString *second = swap ? upLine : downLine;
    int layout = TEPrefInt(kNetSpeedLayoutKey, 0);
    if (layout == 1) {
        return [NSString stringWithFormat:@"%@  %@", first, second];
    }
    return [NSString stringWithFormat:@"%@\n%@", first, second];
}

static NSDictionary *TEBatteryCopyProperties(void) {
    static io_service_t service = 0;
    if (!service) {
        service = IOServiceGetMatchingService(kIOMasterPortDefault, IOServiceMatching("AppleSmartBattery"));
        if (!service) return nil;
    }
    CFMutableDictionaryRef props = NULL;
    kern_return_t kr = IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0);
    if (kr != KERN_SUCCESS || !props) {
        if (kr != KERN_SUCCESS) {
            IOObjectRelease(service);
            service = 0;
        }
        return nil;
    }
    NSDictionary *dict = (__bridge NSDictionary *)props;
    NSDictionary *result = [[dict copy] autorelease];
    CFRelease(props);
    return result;
}

static TEBatteryMetrics TEGetBatteryMetrics(void) {
    TEBatteryMetrics m;
    memset(&m, 0, sizeof(m));

    NSDictionary *dict = TEBatteryCopyProperties();
    if (!dict) return m;

    NSDictionary *batteryData = [dict[@"BatteryData"] isKindOfClass:[NSDictionary class]]
                                    ? (NSDictionary *)dict[@"BatteryData"]
                                    : nil;

    id tempObj = dict[@"Temperature"];
    if (![tempObj isKindOfClass:[NSNumber class]]) tempObj = batteryData[@"Temperature"];
    if (![tempObj isKindOfClass:[NSNumber class]]) tempObj = dict[@"VirtualTemperature"];
    if (![tempObj isKindOfClass:[NSNumber class]]) tempObj = batteryData[@"VirtualTemperature"];
    if ([tempObj isKindOfClass:[NSNumber class]]) {
        double raw = [tempObj doubleValue];
        if (raw > 10000.0) raw = raw / 100.0 - 273.15;
        else if (raw > 200.0) raw = raw / 100.0;
        if (raw > -20.0 && raw < 120.0) {
            m.hasTemp = YES;
            m.tempC = raw;
        }
    }

    id voltageObj = dict[@"Voltage"];
    if (![voltageObj isKindOfClass:[NSNumber class]]) voltageObj = batteryData[@"Voltage"];
    if ([voltageObj isKindOfClass:[NSNumber class]]) {
        m.hasVoltage = YES;
        m.voltageMV = [voltageObj doubleValue];
    }

    id instantObj = dict[@"InstantAmperage"];
    if (![instantObj isKindOfClass:[NSNumber class]]) instantObj = batteryData[@"InstantAmperage"];
    id ampObj = dict[@"Amperage"];
    if (![ampObj isKindOfClass:[NSNumber class]]) ampObj = batteryData[@"Amperage"];
    BOOL gotCurrent = NO;
    double currentMA = 0.0;
    if ([instantObj isKindOfClass:[NSNumber class]] && [instantObj doubleValue] != 0.0) {
        currentMA = [instantObj doubleValue];
        gotCurrent = YES;
    } else if ([ampObj isKindOfClass:[NSNumber class]]) {
        currentMA = [ampObj doubleValue];
        gotCurrent = YES;
    } else if ([instantObj isKindOfClass:[NSNumber class]]) {
        currentMA = [instantObj doubleValue];
        gotCurrent = YES;
    }
    if (gotCurrent) {
        m.hasCurrent = YES;
        m.currentMA = currentMA;
    }

    id externalObj = dict[@"ExternalConnected"];
    if ([externalObj respondsToSelector:@selector(boolValue)]) {
        m.externalConnected = [externalObj boolValue];
    }
    id chargingObj = dict[@"IsCharging"];
    if ([chargingObj respondsToSelector:@selector(boolValue)]) {
        m.charging = [chargingObj boolValue];
    } else {
        m.charging = m.externalConnected && gotCurrent && currentMA > 20.0;
    }

    double curCap = -1.0, maxCap = -1.0;
    id curObj = dict[@"CurrentCapacity"];
    if (![curObj isKindOfClass:[NSNumber class]]) curObj = batteryData[@"CurrentCapacity"];
    id maxObj = dict[@"MaxCapacity"];
    if (![maxObj isKindOfClass:[NSNumber class]]) maxObj = batteryData[@"MaxCapacity"];
    if ([curObj isKindOfClass:[NSNumber class]] && [maxObj isKindOfClass:[NSNumber class]]) {
        curCap = [curObj doubleValue];
        maxCap = [maxObj doubleValue];
    }
    if (curCap < 0.0) {
        id rawCur = dict[@"AppleRawCurrentCapacity"];
        id rawMax = dict[@"AppleRawMaxCapacity"];
        if ([rawCur isKindOfClass:[NSNumber class]] && [rawMax isKindOfClass:[NSNumber class]]) {
            curCap = [rawCur doubleValue];
            maxCap = [rawMax doubleValue];
        }
    }
    static int sBattDiagOnce = 0;
    if (sBattDiagOnce < 3) {
        sBattDiagOnce++;
        TEIconDiag3(@"batt cur=%@ max=%@ rawcur=%@ rawmax=%@ nom=%@ keys=%lu",
                    dict[@"CurrentCapacity"], dict[@"MaxCapacity"], dict[@"AppleRawCurrentCapacity"],
                    dict[@"AppleRawMaxCapacity"], dict[@"NominalChargeCapacity"], (unsigned long)dict.count);
    }
    if (curCap >= 0.0) {
        double pct = -1.0;
        if (maxCap > 0.0) {
            pct = curCap / maxCap * 100.0;
            if (pct > 105.0 && curCap <= 100.0) pct = curCap;
        } else if (curCap <= 100.0) {
            pct = curCap;
        }
        if (pct >= 0.0 && pct <= 105.0) {
            m.hasPercent = YES;
            m.percent = MIN(100.0, MAX(0.0, pct));
        }
    }
    return m;
}

static NSString *TEFormatCurrent(double mA) {
    double absMA = fabs(mA);
    if (absMA > 1000.0) {
        return [NSString stringWithFormat:@"%.2fA", mA / 1000.0];
    }
    return [NSString stringWithFormat:@"%.0fmA", mA];
}

static NSString *TEBatteryOverlayText(TEBatteryMetrics m) {
    NSString *tempPrefix = TEPrefixPartForKey(kBatteryPrefixKey, @"温度,电流", 0);
    NSString *currPrefix = TEPrefixPartForKey(kBatteryPrefixKey, @"温度,电流", 1);
    NSString *tempText = m.hasTemp ? [NSString stringWithFormat:@"%.1f°", m.tempC] : @"--°";
    NSString *currText = m.hasCurrent ? TEFormatCurrent(m.currentMA) : @"--mA";
    NSString *line1 = [NSString stringWithFormat:@"%@%@", tempPrefix ?: @"", tempText];
    NSString *line2 = [NSString stringWithFormat:@"%@%@", currPrefix ?: @"", currText];
    BOOL swap = TEPrefBool(kBatteryInfoSwapKey, NO);
    NSString *first = swap ? line2 : line1;
    NSString *second = swap ? line1 : line2;
    int layout = TEPrefInt(kBatteryInfoLayoutKey, 0);
    if (layout == 1) {
        return [NSString stringWithFormat:@"%@  %@", first, second];
    }
    return [NSString stringWithFormat:@"%@\n%@", first, second];
}

static NSString *TEChargeOverlayText(TEBatteryMetrics m) {
    NSString *prefix = TESinglePrefixForKey(kChargePowerPrefixKey, @"充电");
    double watts = 0.0;
    BOOL hasPower = NO;
    if (m.hasVoltage && m.hasCurrent) {
        double chargeCurrent = MAX(0.0, m.currentMA);
        watts = m.voltageMV * chargeCurrent / 1000000.0;
        hasPower = YES;
    }
    NSString *powerText = hasPower ? [NSString stringWithFormat:@"%.1fW", watts] : @"--W";
    return [NSString stringWithFormat:@"%@%@", prefix ?: @"", powerText];
}

static UIWindowScene *TEActiveOverlayWindowScene(void) {
    UIApplication *app = [UIApplication sharedApplication];
    if (!app) return nil;

    UIWindowScene *fallback = nil;
    for (UIScene *scene in app.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        if (!fallback) fallback = (UIWindowScene *)scene;
        if (scene.activationState == UISceneActivationStateForegroundActive) {
            return (UIWindowScene *)scene;
        }
    }
    if (!fallback) {
        for (UIWindow *window in TEAllWindows()) {
            if (window.windowScene) return window.windowScene;
        }
    }
    return fallback;
}

static CGSize TEOverlayScreenSize(void) {
    UIWindowScene *scene = TEActiveOverlayWindowScene();
    if (scene) {
        CGRect bounds = scene.coordinateSpace.bounds;
        if (bounds.size.width > 0.0 && bounds.size.height > 0.0) return bounds.size;
    }
    return [UIScreen mainScreen].bounds.size;
}

static CGRect TEClampedOverlayFrame(CGPoint origin, CGSize size) {
    CGSize screen = TEOverlayScreenSize();
    CGFloat maxX = MAX(0.0, screen.width - size.width);
    CGFloat maxY = MAX(0.0, screen.height - size.height);
    CGFloat x = MIN(MAX(0.0, origin.x), maxX);
    CGFloat y = MIN(MAX(0.0, origin.y), maxY);
    return CGRectMake(x, y, size.width, size.height);
}

#pragma mark - 原生时间隐藏（自定义时间开启时替换系统时间）

#define kTENativeClockMax 12
typedef struct {
    UIView *view;
    UIColor *origTextColor;
    UIColor *origShadowColor;
    CGSize origShadowOffset;
    CFAbsoluteTime lastSeen;
    BOOL hiddenByUs;
} TENativeClockEntry;

static TENativeClockEntry gTENativeClocks[kTENativeClockMax];

static TENativeClockEntry *TENativeClockEntryForView(UIView *v, BOOL create) {
    if (!v) return NULL;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    for (int i = 0; i < kTENativeClockMax; i++) {
        if (gTENativeClocks[i].view == v) {
            gTENativeClocks[i].lastSeen = now;
            return &gTENativeClocks[i];
        }
    }
    if (!create) return NULL;

    for (int i = 0; i < kTENativeClockMax; i++) {
        UIView *old = gTENativeClocks[i].view;
        if (old && (!old.window || !old.superview)) {
            if (gTENativeClocks[i].hiddenByUs) {
                SEL restoreC = NSSelectorFromString(@"setTextColor:");
                if ([old respondsToSelector:restoreC] && gTENativeClocks[i].origTextColor) {
                    ((void (*)(id, SEL, id))objc_msgSend)(old, restoreC, gTENativeClocks[i].origTextColor);
                }
            }
            [gTENativeClocks[i].origTextColor release];
            [gTENativeClocks[i].origShadowColor release];
            [old release];
            memset(&gTENativeClocks[i], 0, sizeof(gTENativeClocks[i]));
        }
    }

    int slot = -1;
    for (int i = 0; i < kTENativeClockMax; i++) {
        if (!gTENativeClocks[i].view) { slot = i; break; }
    }
    if (slot < 0) {
        // 全部占满时替换最久未见的槽位
        CFAbsoluteTime oldest = now;
        for (int i = 0; i < kTENativeClockMax; i++) {
            if (gTENativeClocks[i].lastSeen < oldest) {
                oldest = gTENativeClocks[i].lastSeen;
                slot = i;
            }
        }
        if (slot < 0) return NULL;
        UIView *old = gTENativeClocks[slot].view;
        if (old && gTENativeClocks[slot].hiddenByUs) {
            SEL setC = NSSelectorFromString(@"setTextColor:");
            if ([old respondsToSelector:setC] && gTENativeClocks[slot].origTextColor) {
                ((void (*)(id, SEL, id))objc_msgSend)(old, setC, gTENativeClocks[slot].origTextColor);
            }
        }
        [gTENativeClocks[slot].origTextColor release];
        [gTENativeClocks[slot].origShadowColor release];
        [gTENativeClocks[slot].view release];
        memset(&gTENativeClocks[slot], 0, sizeof(gTENativeClocks[slot]));
    }

    TENativeClockEntry *e = &gTENativeClocks[slot];
    memset(e, 0, sizeof(*e));
    e->view = [v retain];
    e->lastSeen = now;
    e->origTextColor = [TEViewTextColorValue(v) retain];
    e->origShadowColor = [TEViewShadowColorValue(v) retain];
    e->origShadowOffset = TEViewShadowOffsetValue(v);
    return e;
}

static TENativeClockEntry *TENativeClockEntryLookup(UIView *v) {
    if (!v) return NULL;
    for (int i = 0; i < kTENativeClockMax; i++) {
        if (gTENativeClocks[i].view == v) return &gTENativeClocks[i];
    }
    return NULL;
}

static UIColor *TENativeClockOriginalColor(UIView *v) {
    TENativeClockEntry *e = TENativeClockEntryLookup(v);
    return (e && e->origTextColor) ? e->origTextColor : nil;
}

static UIColor *TENativeClockOriginalShadowColor(UIView *v) {
    TENativeClockEntry *e = TENativeClockEntryLookup(v);
    return (e && e->origShadowColor) ? e->origShadowColor : nil;
}

static CGSize TENativeClockOriginalShadowOffset(UIView *v) {
    TENativeClockEntry *e = TENativeClockEntryLookup(v);
    return e ? e->origShadowOffset : CGSizeZero;
}

static void TEScanClockViewsForHiding(UIView *v, NSInteger depth, NSInteger *budget) {
    if (!v || depth > 24 || !budget || *budget <= 0) return;
    if (v == gTEOverlayContentView) return;
    (*budget)--;
    NSString *cls = NSStringFromClass([v class]) ?: @"";
    if ([cls rangeOfString:@"StatusBarString"].location != NSNotFound ||
        [cls rangeOfString:@"StatusBarTime"].location != NSNotFound) {
        id t = TEViewTextValue(v);
        if ([t isKindOfClass:[NSString class]] && TETextLooksLikeStatusBarClock(t)) {
            TENativeClockEntryForView(v, YES);
            return;
        }
    }
    for (UIView *sub in v.subviews) {
        if (*budget <= 0) break;
        TEScanClockViewsForHiding(sub, depth + 1, budget);
    }
}

static void TEScanNativeClockViews(void) {
    for (UIWindow *w in TEAllWindowsIncludingScenes()) {
        if (!w) continue;
        NSString *wcls = NSStringFromClass([w class]) ?: @"";
        if ([wcls rangeOfString:@"CoverSheet"].location != NSNotFound ||
            [wcls rangeOfString:@"ControlCenter"].location != NSNotFound) continue;
        if ([wcls rangeOfString:@"StatusBar"].location != NSNotFound ||
            [wcls rangeOfString:@"SceneLayout"].location != NSNotFound ||
            [wcls rangeOfString:@"Switcher"].location != NSNotFound ||
            [wcls isEqualToString:@"UIWindow"]) {
            NSInteger budget = 3500;
            TEScanClockViewsForHiding(w, 0, &budget);
        }
    }


    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    for (int i = 0; i < kTENativeClockMax; i++) {
        TENativeClockEntry *e = &gTENativeClocks[i];
        if (!e->view) continue;
        if ((!e->view.window && !e->view.superview) || now - e->lastSeen > 4.0) {
            if (e->hiddenByUs) {
                SEL setC = NSSelectorFromString(@"setTextColor:");
                if (e->view && [e->view respondsToSelector:setC] && e->origTextColor) {
                    ((void (*)(id, SEL, id))objc_msgSend)(e->view, setC, e->origTextColor);
                }
            }
            [e->origTextColor release];
            [e->origShadowColor release];
            [e->view release];
            memset(e, 0, sizeof(*e));
        }
    }
}

static void TEApplyNativeClockHiding(BOOL hide) {
    SEL setTextColorSel = NSSelectorFromString(@"setTextColor:");
    SEL setShadowColorSel = NSSelectorFromString(@"setShadowColor:");
    SEL setShadowOffsetSel = NSSelectorFromString(@"setShadowOffset:");
    for (int i = 0; i < kTENativeClockMax; i++) {
        TENativeClockEntry *e = &gTENativeClocks[i];
        UIView *v = e->view;
        if (!v) continue;
        if (hide) {
            if (!e->hiddenByUs) {
                // 登记之后系统可能已更新颜色，隐藏前重新保存当前外观
                [e->origTextColor release];
                [e->origShadowColor release];
                e->origTextColor = [TEViewTextColorValue(v) retain];
                e->origShadowColor = [TEViewShadowColorValue(v) retain];
                e->origShadowOffset = TEViewShadowOffsetValue(v);
                e->hiddenByUs = YES;
            }
            UIColor *cur = TEViewTextColorValue(v);
            if (![cur isKindOfClass:[UIColor class]] || TEUIColorUsable(cur)) {
                if ([v respondsToSelector:setTextColorSel]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(v, setTextColorSel, [UIColor clearColor]);
                }
                if ([v respondsToSelector:setShadowColorSel]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(v, setShadowColorSel, [UIColor clearColor]);
                }
                if ([v respondsToSelector:setShadowOffsetSel]) {
                    CGSize zero = CGSizeZero;
                    ((void (*)(id, SEL, CGSize))objc_msgSend)(v, setShadowOffsetSel, zero);
                }
            }
        } else if (e->hiddenByUs) {
            if ([v respondsToSelector:setTextColorSel] && e->origTextColor) {
                ((void (*)(id, SEL, id))objc_msgSend)(v, setTextColorSel, e->origTextColor);
            }
            if ([v respondsToSelector:setShadowColorSel]) {
                ((void (*)(id, SEL, id))objc_msgSend)(v, setShadowColorSel, e->origShadowColor);
            }
            if ([v respondsToSelector:setShadowOffsetSel]) {
                ((void (*)(id, SEL, CGSize))objc_msgSend)(v, setShadowOffsetSel, e->origShadowOffset);
            }
            e->hiddenByUs = NO;
        }
    }
}

#pragma mark - 状态栏内嵌容器（挂到原生 _UIStatusBarForegroundView，跟随原生显隐）

// v2.7.18 TEMP DIAG: 列出当前所有“真正可见窗口”里落在顶部状态栏区域的视图
static NSInteger gTETopDiagCount = 0;
static void TEDiagSearchTopArea(UIView *v, NSString *win, NSInteger depth) {
    if (!v || depth > 26 || gTETopDiagCount >= 140) return;
    if (v == gTEOverlayContentView) return;
    if (v.hidden || v.alpha <= 0.01 || v.layer.hidden || v.layer.opacity <= 0.01) return;
    CGRect r = [v convertRect:v.bounds toView:nil];
    if (r.size.width >= 12.0 && r.size.height >= 8.0 &&
        r.origin.y < 47.0 && r.origin.y + r.size.height > 0.0 &&
        r.origin.x + r.size.width > 0.0 && r.origin.x < 428.0) {
        gTETopDiagCount++;
        TEDiagLog(@"TOP [%@] %@ f=(%.0f,%.0f,%.0f,%.0f)",
                  win ?: @"?", NSStringFromClass([v class]) ?: @"?",
                  r.origin.x, r.origin.y, r.size.width, r.size.height);
    }
    for (UIView *s in v.subviews) TEDiagSearchTopArea(s, win, depth + 1);
}

static UILabel *TENewFloatingOverlayLabel(void) {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.backgroundColor = [UIColor clearColor];
    label.textAlignment = NSTextAlignmentLeft;
    label.lineBreakMode = NSLineBreakByClipping;
    label.numberOfLines = 0;
    label.userInteractionEnabled = NO;
    label.hidden = YES;
    return label;
}

static BOOL TEColorsVisuallyEqual(UIColor *a, UIColor *b) {
    if (a == b) return YES;
    if (![a isKindOfClass:[UIColor class]] || ![b isKindOfClass:[UIColor class]]) return NO;
    CGFloat ar = 0.0, ag = 0.0, ab = 0.0, aa = 0.0;
    CGFloat br = 0.0, bg = 0.0, bb = 0.0, ba = 0.0;
    BOOL aok = [a getRed:&ar green:&ag blue:&ab alpha:&aa];
    BOOL bok = [b getRed:&br green:&bg blue:&bb alpha:&ba];
    if (!aok) { CGFloat w = 0.0; if ([a getWhite:&w alpha:&aa]) { ar = ag = ab = w; aok = YES; } }
    if (!bok) { CGFloat w = 0.0; if ([b getWhite:&w alpha:&ba]) { br = bg = bb = w; bok = YES; } }
    if (!aok || !bok) return [a isEqual:b];
    return fabs(ar - br) < 0.02 && fabs(ag - bg) < 0.02 && fabs(ab - bb) < 0.02 && fabs(aa - ba) < 0.02;
}

static void TEApplyOverlayLabelStyle(UILabel *label, UIColor *color, UIColor *shadow, CGSize offset) {
    if (!label) return;
    if (!TEColorsVisuallyEqual(label.textColor, color)) label.textColor = color;
    if (shadow) {
        if (!TEColorsVisuallyEqual(label.shadowColor, shadow)) label.shadowColor = shadow;
        label.shadowOffset = offset;
    } else {
        if (label.shadowColor) label.shadowColor = nil;
        label.shadowOffset = CGSizeZero;
    }
}


#pragma mark - 系统图标开关（电话助手内置主题图标自绘显示，v2.8.1 移植到状态栏内嵌覆盖层）

// 电话助手 CallAssist 的“系统图标”模块做法：读取 SpringBoard 状态栏条目的启用状态，
// 再用内置主题目录里的 PNG 自绘显示系统图标。这里把 System 主题的 13 个 PNG
// 随插件安装到 /Library/PreferenceLoader/Preferences/ToneEnhanceSystemIcons/，
// 由本插件读取并绘制对应的 7 个系统图标；原生状态栏图标始终拦截隐藏，避免重复。
typedef NS_ENUM(NSInteger, TESysIconKind) {
    TESysIconKindNone = 0,
    TESysIconKindLocation = 1,
    TESysIconKindBluetooth = 2,
    TESysIconKindVPN = 3,
    TESysIconKindRotationLock = 4,
    TESysIconKindQuietMode = 5,
    TESysIconKindAlarm = 6,
    TESysIconKindHeadphones = 7,
    TESysIconKindMute = 8,
};

static NSString * const kSysIconLocationKey     = @"sysIconLocation";
static NSString * const kSysIconBluetoothKey    = @"sysIconBluetooth";
static NSString * const kSysIconVPNKey          = @"sysIconVPN";
static NSString * const kSysIconRotationLockKey = @"sysIconRotationLock";
static NSString * const kSysIconQuietModeKey    = @"sysIconQuietMode";
static NSString * const kSysIconAlarmKey        = @"sysIconAlarm";
static NSString * const kSysIconHeadphonesKey   = @"sysIconHeadphones";
static NSString * const kSysIconMuteKey         = @"sysIconMute";

#define kTESysIconKindCount 8
#define kTESysIconAllShowMask ((1u << kTESysIconKindCount) - 1u)

static uint32_t gTESysIconShowMask = kTESysIconAllShowMask;
static TESysIconKind gTESysIconCurrentKind = TESysIconKindNone;
// 记录 SpringBoard 当前实际启用了哪些系统图标（与用户开关分离，用于自绘）
static uint32_t gTESysIconActiveMask = 0;
// v2.7.75: 延迟到 SpringBoard 启动完成后再查询 ringerControl，避免 %ctor 早期初始化 SpringBoard 私有单例导致安全模式
static BOOL gTESysIconRingerQueryReady = NO;

// 记录每个图标对应的 SpringBoard 内部 item 编号，供非上下文路径复用
static NSInteger gTESysIconItemIDs[9][6];
static int gTESysIconItemIDCounts[9];

// 主题图标缓存（按 TESysIconKind 索引）
static UIImage *gTESysIconCachedImages[9];
static BOOL gTESysIconImageTried[9];

// 系统图标自绘条（使用电话助手内置主题 System PNG）
static UIView *gTESysIconBarView = nil;
static UIImageView *gTESysIconBarImageViews[9] = {0};
static uint32_t gTESysIconBarRenderedMask = 0xFFFFFFFFu;
static UIColor *gTESysIconBarTintColor = nil;
static CGFloat gTESysIconBarRenderedScale = 100.0;
static CGPoint gTESysIconBarRenderedOffset = {0.0, 0.0};

// v2.8.2 图标顺序：定位 → VPN → 闹钟 → 锁定（固定第4）→ 静音 → 蓝牙 → 专注 → 耳机（缺省不占位）
static const TESysIconKind kTESysIconOrder[] = {
    TESysIconKindLocation,
    TESysIconKindVPN,
    TESysIconKindAlarm,
    TESysIconKindRotationLock,
    TESysIconKindMute,
    TESysIconKindBluetooth,
    TESysIconKindQuietMode,
    TESysIconKindHeadphones
};
#define kTESysIconOrderCount (sizeof(kTESysIconOrder) / sizeof(kTESysIconOrder[0]))

static NSString *TESysIconFileNameForKind(TESysIconKind kind) {
    switch (kind) {
        case TESysIconKindLocation: return @"Location.png";
        case TESysIconKindBluetooth: return @"Bluetooth.png";
        case TESysIconKindVPN: return @"VPN.png";
        case TESysIconKindRotationLock: return @"RotationLock.png";
        case TESysIconKindQuietMode: return @"QuietMode.png";
        case TESysIconKindAlarm: return @"Alarm.png";
        case TESysIconKindHeadphones: return @"BTHeadphones.png";
        case TESysIconKindMute: return @"Mute.png";
        default: return nil;
    }
}

#include "TEIconsData.h"

static UIImage *TESysIconImageForKind(TESysIconKind kind) {
    if (kind <= TESysIconKindNone || kind > kTESysIconKindCount) return nil;
    if (!gTESysIconImageTried[kind]) {
        gTESysIconImageTried[kind] = YES;
        NSString *file = TESysIconFileNameForKind(kind);
        NSArray<NSString *> *dirs = @[
            @"/Library/PreferenceLoader/Preferences/ToneEnhanceSystemIcons",
            @"/var/jb/Library/PreferenceLoader/Preferences/ToneEnhanceSystemIcons",
            @"/rootfs/Library/PreferenceLoader/Preferences/ToneEnhanceSystemIcons"
        ];
        for (NSString *dir in dirs) {
            if (!file) break;
            NSString *path = [dir stringByAppendingPathComponent:file];
            UIImage *img = [UIImage imageWithContentsOfFile:path];
            if (img) {
                gTESysIconCachedImages[kind] = [img retain];
                break;
            }
        }
        // SpringBoard 的沙箱可能读不到 /Library 下的 PNG，这里内嵌一份兜底数据确保图标必能显示
        if (!gTESysIconCachedImages[kind]) {
            const unsigned char *bytes = NULL;
            unsigned long len = 0;
            switch (kind) {
                case TESysIconKindLocation: bytes = kTEIconData_Location; len = kTEIconDataLen_Location; break;
                case TESysIconKindBluetooth: bytes = kTEIconData_Bluetooth; len = kTEIconDataLen_Bluetooth; break;
                case TESysIconKindVPN: bytes = kTEIconData_VPN; len = kTEIconDataLen_VPN; break;
                case TESysIconKindRotationLock: bytes = kTEIconData_RotationLock; len = kTEIconDataLen_RotationLock; break;
                case TESysIconKindQuietMode: bytes = kTEIconData_QuietMode; len = kTEIconDataLen_QuietMode; break;
                case TESysIconKindAlarm: bytes = kTEIconData_Alarm; len = kTEIconDataLen_Alarm; break;
                case TESysIconKindHeadphones: bytes = kTEIconData_BTHeadphones; len = kTEIconDataLen_BTHeadphones; break;
                case TESysIconKindMute: bytes = kTEIconData_Mute; len = kTEIconDataLen_Mute; break;
                default: break;
            }
            if (bytes && len > 0) {
                NSData *data = [NSData dataWithBytes:bytes length:(NSUInteger)len];
                UIImage *img = [UIImage imageWithData:data];
                if (img) gTESysIconCachedImages[kind] = [img retain];
            }
        }
    }
    return gTESysIconCachedImages[kind];
}

static BOOL TESysIconHasImage(TESysIconKind kind) {
    return TESysIconImageForKind(kind) != nil;
}

static uint32_t TESysIconReadShowMask(void) {
    uint32_t mask = 0;
    if (TEPrefBool(kSysIconLocationKey, YES)) mask |= (1u << (TESysIconKindLocation - 1));
    if (TEPrefBool(kSysIconBluetoothKey, YES)) mask |= (1u << (TESysIconKindBluetooth - 1));
    if (TEPrefBool(kSysIconVPNKey, YES)) mask |= (1u << (TESysIconKindVPN - 1));
    if (TEPrefBool(kSysIconRotationLockKey, YES)) mask |= (1u << (TESysIconKindRotationLock - 1));
    if (TEPrefBool(kSysIconQuietModeKey, YES)) mask |= (1u << (TESysIconKindQuietMode - 1));
    if (TEPrefBool(kSysIconAlarmKey, YES)) mask |= (1u << (TESysIconKindAlarm - 1));
    if (TEPrefBool(kSysIconHeadphonesKey, YES)) mask |= (1u << (TESysIconKindHeadphones - 1));
    if (TEPrefBool(kSysIconMuteKey, YES)) mask |= (1u << (TESysIconKindMute - 1));
    return mask;
}

static void TEIconDiag3(NSString *fmt, ...) {
    static int sCount = 0;
    if (sCount > 400 || !fmt) return;
    sCount++;
    va_list ap;
    va_start(ap, fmt);
    NSString *line = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSString *full = [NSString stringWithFormat:@"[%d] %@\n", sCount, line ?: @""];
    [line release];
    const char *utf8 = [full UTF8String];
    FILE *fp = fopen("/var/mobile/Library/Preferences/te_icon_diag3.log", "a");
    if (fp) { fputs(utf8, fp); fclose(fp); }
    else {
        fp = fopen("/private/var/mobile/Library/Preferences/te_icon_diag3.log", "a");
        if (fp) { fputs(utf8, fp); fclose(fp); }
    }
}

static BOOL TESysIconBluetoothIsOn(BOOL *outKnown) {
    if (outKnown) *outKnown = NO;
    Class cls = objc_getClass("BluetoothManager");
    if (!cls) return NO;
    id inst = nil;
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    if ([(id)cls respondsToSelector:sharedSel]) {
        inst = ((id (*)(id, SEL))objc_msgSend)((id)cls, sharedSel);
    }
    if (!inst) return NO;
    SEL poweredSel = NSSelectorFromString(@"powered");
    if ([inst respondsToSelector:poweredSel]) {
        if (outKnown) *outKnown = YES;
        return ((BOOL (*)(id, SEL))objc_msgSend)(inst, poweredSel);
    }
    return NO;
}

static BOOL TESysIconRingerMutedIsOn(BOOL *outKnown) {
    if (outKnown) *outKnown = NO;
    Class wsCls = objc_getClass("SBMainWorkspace");
    if (!wsCls) return NO;
    SEL sharedSel = NSSelectorFromString(@"sharedInstance");
    if (![(id)wsCls respondsToSelector:sharedSel]) return NO;
    id ws = ((id (*)(id, SEL))objc_msgSend)((id)wsCls, sharedSel);
    if (!ws) return NO;
    id rc = nil;
    SEL rcSel = NSSelectorFromString(@"ringerControl");
    if ([ws respondsToSelector:rcSel]) {
        rc = ((id (*)(id, SEL))objc_msgSend)(ws, rcSel);
    }
    if (!rc) return NO;
    SEL mSel = NSSelectorFromString(@"isRingerMuted");
    if ([rc respondsToSelector:mSel]) {
        if (outKnown) *outKnown = YES;
        return ((BOOL (*)(id, SEL))objc_msgSend)(rc, mSel);
    }
    mSel = NSSelectorFromString(@"ringerMuted");
    if ([rc respondsToSelector:mSel]) {
        if (outKnown) *outKnown = YES;
        return ((BOOL (*)(id, SEL))objc_msgSend)(rc, mSel);
    }
    mSel = NSSelectorFromString(@"lastSavedRingerMutedState");
    if ([rc respondsToSelector:mSel]) {
        if (outKnown) *outKnown = YES;
        return ((BOOL (*)(id, SEL))objc_msgSend)(rc, mSel);
    }
    Ivar iv = class_getInstanceVariable(object_getClass(rc), "_ringerMuted");
    if (iv) {
        if (outKnown) *outKnown = YES;
        return (*(BOOL *)((char *)(__bridge void *)rc + ivar_getOffset(iv))) ? YES : NO;
    }
    return NO;
}

static void TESysIconRingerRefreshSoon(void);

static void TESysIconSyncPrefs(void) {
    gTESysIconShowMask = TESysIconReadShowMask();
    BOOL btKnown = NO;
    BOOL btOn = TESysIconBluetoothIsOn(&btKnown);
    uint32_t btBit = (1u << (TESysIconKindBluetooth - 1));
    if (btKnown) {
        if (btOn) gTESysIconActiveMask |= btBit;
        else gTESysIconActiveMask &= ~btBit;
    }
    static int sLastBT = -1;
    int curBT = btKnown ? (btOn ? 1 : 0) : -1;
    if (curBT != sLastBT) {
        sLastBT = curBT;
        TEIconDiag3(@"BT sync known=%d on=%d cls=%d", btKnown ? 1 : 0, btOn ? 1 : 0, objc_getClass("BluetoothManager") ? 1 : 0);
    }
    if (gTESysIconRingerQueryReady) {
        BOOL ringerKnown = NO;
        BOOL ringerMuted = TESysIconRingerMutedIsOn(&ringerKnown);
        uint32_t muteBit = (1u << (TESysIconKindMute - 1));
        if (ringerKnown) {
            if (ringerMuted) gTESysIconActiveMask |= muteBit;
            else gTESysIconActiveMask &= ~muteBit;
        }
        static int sLastRinger = -1;
        int curRinger = ringerKnown ? (ringerMuted ? 1 : 0) : -1;
        if (curRinger != sLastRinger) {
            sLastRinger = curRinger;
            TEIconDiag3(@"ringer sync known=%d muted=%d ws=%d rc=%d", ringerKnown ? 1 : 0, ringerMuted ? 1 : 0,
                        objc_getClass("SBMainWorkspace") ? 1 : 0, objc_getClass("SBRingerControl") ? 1 : 0);
        }
    }
}

static void TESysIconRecordActive(TESysIconKind kind, BOOL active) {
    if (kind <= TESysIconKindNone || kind > kTESysIconKindCount) return;
    if (kind == TESysIconKindBluetooth) {
        BOOL btKnown = NO;
        BOOL btOn = TESysIconBluetoothIsOn(&btKnown);
        if (btKnown) active = btOn;
    }
    if (kind == TESysIconKindMute && gTESysIconRingerQueryReady) {
        BOOL ringerKnown = NO;
        BOOL ringerMuted = TESysIconRingerMutedIsOn(&ringerKnown);
        if (ringerKnown) active = ringerMuted;
    }
    uint32_t bit = (1u << (kind - 1));
    if (active) {
        gTESysIconActiveMask |= bit;
    } else {
        gTESysIconActiveMask &= ~bit;
    }
}

// 最终需要自绘显示的图标：系统当前启用 + 用户开关开启 + 对应主题 PNG 存在
static uint32_t TESysIconVisibleMask(void) {
    uint32_t mask = gTESysIconActiveMask & gTESysIconShowMask & kTESysIconAllShowMask;
    for (int k = 1; k <= kTESysIconKindCount; k++) {
        uint32_t bit = (1u << (k - 1));
        if ((mask & bit) && !TESysIconHasImage((TESysIconKind)k)) mask &= ~bit;
    }
    return mask;
}

static void TESysIconRememberItem(TESysIconKind kind, NSInteger item) {
    if (kind <= TESysIconKindNone || kind > kTESysIconKindCount) return;
    int count = gTESysIconItemIDCounts[kind];
    for (int i = 0; i < count; i++) {
        if (gTESysIconItemIDs[kind][i] == item) return;
    }
    if (count < 6) {
        gTESysIconItemIDs[kind][count] = item;
        gTESysIconItemIDCounts[kind] = count + 1;
    }
}

// 同一个 item 编号如果同时出现在多个图标组（例如蓝牙与耳机共用一个 item），
// 无法在无上下文时判断归属，返回 None 交给上下文路径处理，避免误隐藏。
static TESysIconKind TESysIconKindForItem(NSInteger item) {
    TESysIconKind found = TESysIconKindNone;
    for (int kind = 1; kind <= kTESysIconKindCount; kind++) {
        for (int i = 0; i < gTESysIconItemIDCounts[kind]; i++) {
            if (gTESysIconItemIDs[kind][i] == item) {
                if (found != TESysIconKindNone && found != (TESysIconKind)kind) return TESysIconKindNone;
                found = (TESysIconKind)kind;
            }
        }
    }
    return found;
}

static void TESysIconUpdateHook(id self, SEL _cmd, TESysIconKind kind) {
    TESysIconKind prev = gTESysIconCurrentKind;
    gTESysIconCurrentKind = kind;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL))orig)(self, _cmd);
    gTESysIconCurrentKind = prev;
}

#define TE_SYS_ICON_UPDATE_WRAPPER(name, kindValue) \
static void name(id self, SEL _cmd) { TESysIconUpdateHook(self, _cmd, kindValue); }

TE_SYS_ICON_UPDATE_WRAPPER(TESysIconUpdateLocationHook, TESysIconKindLocation)
TE_SYS_ICON_UPDATE_WRAPPER(TESysIconUpdateBluetoothHook, TESysIconKindBluetooth)
TE_SYS_ICON_UPDATE_WRAPPER(TESysIconUpdateHeadphonesHook, TESysIconKindHeadphones)
TE_SYS_ICON_UPDATE_WRAPPER(TESysIconUpdateVPNHook, TESysIconKindVPN)
TE_SYS_ICON_UPDATE_WRAPPER(TESysIconUpdateRotationLockHook, TESysIconKindRotationLock)
TE_SYS_ICON_UPDATE_WRAPPER(TESysIconUpdateQuietModeHook, TESysIconKindQuietMode)
TE_SYS_ICON_UPDATE_WRAPPER(TESysIconUpdateAlarmHook, TESysIconKindAlarm)
TE_SYS_ICON_UPDATE_WRAPPER(TESysIconUpdateMuteHook, TESysIconKindMute)
#undef TE_SYS_ICON_UPDATE_WRAPPER

// v2.7.69: iOS 的 _setItem:enabled: 原实现内部会继续调用 _setItem:enabled:inList:itemPostState:，
// 而我们两处都做了拦截并记录启用状态；短 hook 强制把 enabled 改成 NO 后原实现又把 NO 传给长 hook，
// 导致长 hook 把刚记下的“已启用”又覆盖成 0。这里用嵌套标记避免长 hook 误记短 hook 内部转发的强制 NO。
static BOOL gTESysIconForwardingShort = NO;

static void TESysIconSetItemEnabledHook(id self, SEL _cmd, NSInteger item, BOOL enabled) {
    TESysIconKind kind = gTESysIconCurrentKind;
    if (kind != TESysIconKindNone) {
        TESysIconRememberItem(kind, item);
    } else {
        kind = TESysIconKindForItem(item);
    }
    if (kind != TESysIconKindNone) TESysIconRecordActive(kind, enabled);
    // 用电话助手内置主题图标自绘替代原生图标；只有主题图标缺失时才保留原生显示
    if (kind != TESysIconKindNone && TESysIconHasImage(kind)) enabled = NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) {
        BOOL prev = gTESysIconForwardingShort;
        gTESysIconForwardingShort = YES;
        ((void (*)(id, SEL, NSInteger, BOOL))orig)(self, _cmd, item, enabled);
        gTESysIconForwardingShort = prev;
    }
}

static void TESysIconSetItemEnabledLongHook(id self, SEL _cmd, NSInteger item, BOOL enabled,
                                            id inList, id itemPostState) {
    if (gTESysIconForwardingShort) {
        // 短 hook 原实现内部转发过来的调用：enabled 已经被强制成 NO，只转发不再改状态
        IMP origFwd = TEOriginalIMPFor(self, _cmd);
        if (origFwd) ((void (*)(id, SEL, NSInteger, BOOL, id, id))origFwd)(self, _cmd, item, enabled, inList, itemPostState);
        return;
    }
    TESysIconKind kind = gTESysIconCurrentKind;
    if (kind != TESysIconKindNone) {
        TESysIconRememberItem(kind, item);
    } else {
        kind = TESysIconKindForItem(item);
    }
    if (kind != TESysIconKindNone) TESysIconRecordActive(kind, enabled);
    if (kind != TESysIconKindNone && TESysIconHasImage(kind)) enabled = NO;
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, NSInteger, BOOL, id, id))orig)(self, _cmd, item, enabled, inList, itemPostState);
}

static void TESysIconRingerRefreshSoon(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        TESysIconSyncPrefs();
        TERefreshOverlayVisibilityAndStyle();
    });
}

static void TESysIconRingerNotifyCallback(CFNotificationCenterRef center, void *observer,
                                          CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    (void)center; (void)observer; (void)name; (void)object; (void)userInfo;
    TESysIconRingerRefreshSoon();
}

static void TEInstallSystemIconHooks(void) {
    Class cls = objc_getClass("SBStatusBarStateAggregator");
    if (!cls) return;

    TEHookClassSelector("SBStatusBarStateAggregator", "_updateLocationItem", (IMP)TESysIconUpdateLocationHook);
    TEHookClassSelector("SBStatusBarStateAggregator", "_updateBluetoothItem", (IMP)TESysIconUpdateBluetoothHook);
    TEHookClassSelector("SBStatusBarStateAggregator", "_updateBluetoothHeadphonesItem", (IMP)TESysIconUpdateHeadphonesHook);
    TEHookClassSelector("SBStatusBarStateAggregator", "_updateBluetoothBatteryItem", (IMP)TESysIconUpdateHeadphonesHook);
    TEHookClassSelector("SBStatusBarStateAggregator", "_updateVPNItem", (IMP)TESysIconUpdateVPNHook);
    TEHookClassSelector("SBStatusBarStateAggregator", "_updateRotationLockItem", (IMP)TESysIconUpdateRotationLockHook);
    TEHookClassSelector("SBStatusBarStateAggregator", "_updateQuietModeItem", (IMP)TESysIconUpdateQuietModeHook);
    TEHookClassSelector("SBStatusBarStateAggregator", "_updateAlarmItem", (IMP)TESysIconUpdateAlarmHook);
    TEHookClassSelector("SBStatusBarStateAggregator", "_setItem:enabled:", (IMP)TESysIconSetItemEnabledHook);
    TEHookClassSelector("SBStatusBarStateAggregator", "_setItem:enabled:inList:itemPostState:", (IMP)TESysIconSetItemEnabledLongHook);
    TEHookClassSelector("SBStatusBarStateAggregator", "_updateMuteItem", (IMP)TESysIconUpdateMuteHook);
    // v2.7.75 静音图标：只监听系统的静音状态变化通知，不再 hook SBRingerControl/SBMediaController，
    // 也避免启动早期访问私有单例；状态查询延迟到 SpringBoard 启动完成后再做。
    static BOOL sRingerNotifyRegistered = NO;
    if (!sRingerNotifyRegistered) {
        sRingerNotifyRegistered = YES;
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                                        TESysIconRingerNotifyCallback, CFSTR("com.apple.springboard.ringerstate"),
                                        NULL, CFNotificationSuspensionBehaviorCoalesce);
    }

    // v2.7.64: 不再主动调用 SBStatusBarStateAggregator 的 _update*Item（启动期调用会卡死 SpringBoard 主线程，
    // Watchdog 120s 超时）。原生图标在系统正常刷新时由 hook 拦截隐藏并记录启用状态，用户开关只影响自绘显示。
    TESysIconSyncPrefs();
}

// 把自绘系统图标条画进当前状态栏内嵌的覆盖层（坐标与时间/网速/电池标签一致，随原生状态栏一起显隐）
static CGFloat TESysIconNativeRightItemsMinX(UIView *contentView, CGFloat screenWidth) {
    UIView *modern = contentView.superview;
    for (int i = 0; i < 5 && modern; i++) {
        NSString *cn = NSStringFromClass([modern class]) ?: @"";
        if ([cn rangeOfString:@"UIStatusBar_Modern"].location != NSNotFound) break;
        modern = modern.superview;
    }
    if (!modern) return screenWidth;
    NSMutableArray *queue = [NSMutableArray arrayWithObject:modern];
    NSUInteger head = 0;
    CGFloat minX = screenWidth;
    NSInteger budget = 600;
    while (head < queue.count && budget-- > 0) {
        UIView *v = (UIView *)[queue objectAtIndex:head];
        head++;
        for (UIView *sub in v.subviews) [queue addObject:sub];
        if (v == contentView || [v isDescendantOfView:contentView]) continue;
        NSString *cn = NSStringFromClass([v class]) ?: @"";
        if ([cn rangeOfString:@"ItemView"].location == NSNotFound) continue;
        if (v.hidden || v.alpha <= 0.01) continue;
        CGRect r = [v convertRect:v.bounds toView:contentView];
        if (r.size.width < 3.0 || r.size.width > 120.0) continue;
        if (r.size.height < 5.0 || r.size.height > 60.0) continue;
        if (r.origin.x < screenWidth * 0.5) continue;
        if (r.origin.x + r.size.width < 0.0 || r.origin.x > screenWidth) continue;
        if (r.origin.x < minX) minX = r.origin.x;
    }
    return minX;
}

static void TESysIconRenderBar(UIColor *color) {
    if (!gTESysIconBarView) return;
    uint32_t mask = TESysIconVisibleMask();
    double scalePref = TEIconScalePref();
    CGFloat scale = (CGFloat)(scalePref / 100.0);
    const CGFloat iconH = MAX(4.0, round(13.0 * scale));
    const CGFloat gap = MAX(1.0, round(3.0 * scale));
    CGPoint iconOffset = TEIconOffsetPref();
    CGFloat widths[9] = {0};
    int visibleCount = 0;

    // v2.8.2: 固定 8 槽布局：1定位 2VPN 3闹钟 4锁定(写死固定) 5静音 6蓝牙 7专注 8耳机。
    // 槽宽按全部 8 个图标计算，所以锁定槽的屏幕位置不随任何开关变化。
    for (int oi = 0; oi < (int)kTESysIconOrderCount; oi++) {
        int k = (int)kTESysIconOrder[oi];
        UIImage *slotImg = TESysIconImageForKind((TESysIconKind)k);
        widths[k] = slotImg ? MAX(6.0, round(iconH * slotImg.size.width / MAX(1.0, slotImg.size.height))) : iconH;
        if ((mask & (1u << (k - 1))) != 0 && TESysIconImageForKind((TESysIconKind)k)) visibleCount++;
    }

    if (visibleCount == 0) {
        for (int k = 1; k <= kTESysIconKindCount; k++) {
            if (gTESysIconBarImageViews[k]) gTESysIconBarImageViews[k].hidden = YES;
        }
        gTESysIconBarView.hidden = YES;
        gTESysIconBarRenderedMask = mask;
        gTESysIconBarRenderedScale = scalePref;
        gTESysIconBarRenderedOffset = iconOffset;
        if (gTESysIconBarTintColor != color) {
            [gTESysIconBarTintColor release];
            gTESysIconBarTintColor = [color copy];
        }
        return;
    }

    CGFloat totalSlotW = 0.0;
    for (int oi = 0; oi < (int)kTESysIconOrderCount; oi++) {
        int k = (int)kTESysIconOrder[oi];
        totalSlotW += widths[k] + (oi > 0 ? gap : 0.0);
    }

    CGSize screen = TEOverlayScreenSize();
    // 状态栏图标行内垂直居中（与原生 WiFi/电池/自定义时间同一行），缩放时保持中线不变
    const CGFloat centerY = 20.5;
    // 右侧对齐原生 WiFi/电池/信号左边；整行按 8 个槽位的固定宽度预留，锁定槽因此固定不动
    CGFloat rightEdge = screen.width - 96.0;
    if (gTEOverlayHostView) {
        CGFloat nativeMinX = TESysIconNativeRightItemsMinX(gTEOverlayContentView, screen.width);
        if (nativeMinX < rightEdge) rightEdge = nativeMinX - 4.0;
    }
    const CGFloat barH = iconH + 2.0;
    CGFloat rowX = MAX(2.0, rightEdge - totalSlotW + iconOffset.x);
    CGFloat originY = centerY - barH * 0.5 + iconOffset.y;

    CGFloat slotX[9] = {0};
    CGFloat cursor = rowX;
    for (int oi = 0; oi < (int)kTESysIconOrderCount; oi++) {
        int k = (int)kTESysIconOrder[oi];
        slotX[k] = cursor;
        cursor += widths[k] + gap;
    }

    BOOL show[9] = {NO};
    CGFloat absX[9] = {0};
    for (int k = 1; k <= kTESysIconKindCount; k++) {
        if ((mask & (1u << (k - 1))) != 0) show[k] = YES;
    }

    int lockSlot = 3;
    int lockKind = (int)kTESysIconOrder[lockSlot]; // RotationLock 固定第 4 槽
    CGFloat lockX = slotX[lockKind];
    if (show[lockKind]) absX[lockKind] = lockX;

    // 锁定左边三位（定位、VPN、闹钟）：开启的图标紧贴锁定向左排，缺省不占位、不把空位留在图标与锁定之间
    CGFloat preCursor = lockX - gap;
    for (int oi = lockSlot - 1; oi >= 0; oi--) {
        int k = (int)kTESysIconOrder[oi];
        if (!show[k]) continue;
        preCursor -= widths[k];
        absX[k] = preCursor;
        preCursor -= gap;
    }

    // 锁定右边四位（静音→蓝牙→专注→耳机）：从锁定右侧开始紧排，缺省不占位
    CGFloat postCursor = lockX + widths[lockKind] + gap;
    for (int oi = lockSlot + 1; oi < (int)kTESysIconOrderCount; oi++) {
        int k = (int)kTESysIconOrder[oi];
        if (!show[k]) continue;
        absX[k] = postCursor;
        postCursor += widths[k] + gap;
    }

    gTESysIconBarView.frame = CGRectMake(rowX, originY, totalSlotW, barH);
    for (int k = 1; k <= kTESysIconKindCount; k++) {
        UIImageView *iv = gTESysIconBarImageViews[k];
        if (!iv) continue;
        if (!show[k]) {
            iv.hidden = YES;
            continue;
        }
        UIImage *img = TESysIconImageForKind((TESysIconKind)k);
        if (!img) {
            iv.hidden = YES;
            continue;
        }
        iv.image = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        iv.tintColor = color ?: [UIColor whiteColor];
        iv.frame = CGRectMake(absX[k] - rowX, 1.0, widths[k], iconH);
        iv.hidden = NO;
    }
    gTESysIconBarView.hidden = NO;
    gTESysIconBarRenderedMask = mask;
    gTESysIconBarRenderedScale = scalePref;
    gTESysIconBarRenderedOffset = iconOffset;
    if (gTESysIconBarTintColor != color) {
        [gTESysIconBarTintColor release];
        gTESysIconBarTintColor = [color copy];
    }
}

static void TECreateOverlayContentIfNeeded(void) {
    if (gTEOverlayContentView) return;
    CGSize screen = TEOverlayScreenSize();
    CGRect screenRect = CGRectMake(0.0, 0.0, screen.width, screen.height);

    gTEOverlayContentView = [[UIView alloc] initWithFrame:screenRect];
    gTEOverlayContentView.backgroundColor = [UIColor clearColor];
    gTEOverlayContentView.clipsToBounds = NO;
    gTEOverlayContentView.userInteractionEnabled = NO;
    gTEOverlayContentView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    gTENetOverlayLabel = TENewFloatingOverlayLabel();
    gTEBatteryOverlayLabel = TENewFloatingOverlayLabel();
    gTEChargeOverlayLabel = TENewFloatingOverlayLabel();
    [gTEOverlayContentView addSubview:gTENetOverlayLabel];
    [gTEOverlayContentView addSubview:gTEBatteryOverlayLabel];
    [gTEOverlayContentView addSubview:gTEChargeOverlayLabel];

    gTETimeOverlayContainer = [[UIView alloc] initWithFrame:CGRectZero];
    gTETimeOverlayContainer.backgroundColor = [UIColor clearColor];
    gTETimeOverlayContainer.clipsToBounds = NO;
    gTETimeOverlayContainer.userInteractionEnabled = NO;
    gTETimeOverlayContainer.hidden = YES;
    gTETimeBigLabel = TENewFloatingOverlayLabel();
    gTETimeWeekLabel = TENewFloatingOverlayLabel();
    gTETimeDateLabel = TENewFloatingOverlayLabel();
    gTETimeLunarLabel = TENewFloatingOverlayLabel();
    gTETimeBigLabel.hidden = NO;
    gTETimeWeekLabel.hidden = NO;
    gTETimeDateLabel.hidden = NO;
    gTETimeLunarLabel.hidden = NO;
    gTETimeBigLabel.numberOfLines = 1;
    gTETimeWeekLabel.numberOfLines = 1;
    gTETimeDateLabel.numberOfLines = 1;
    gTETimeLunarLabel.numberOfLines = 1;
    [gTETimeOverlayContainer addSubview:gTETimeBigLabel];
    [gTETimeOverlayContainer addSubview:gTETimeWeekLabel];
    [gTETimeOverlayContainer addSubview:gTETimeDateLabel];
    [gTETimeOverlayContainer addSubview:gTETimeLunarLabel];
    [gTEOverlayContentView addSubview:gTETimeOverlayContainer];

    gTESysIconBarView = [[UIView alloc] initWithFrame:CGRectZero];
    gTESysIconBarView.backgroundColor = [UIColor clearColor];
    gTESysIconBarView.clipsToBounds = NO;
    gTESysIconBarView.userInteractionEnabled = NO;
    gTESysIconBarView.hidden = YES;
    for (int k = 1; k <= kTESysIconKindCount; k++) {
        UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectZero];
        iv.backgroundColor = [UIColor clearColor];
        iv.contentMode = UIViewContentModeScaleAspectFit;
        iv.clipsToBounds = NO;
        iv.hidden = YES;
        gTESysIconBarImageViews[k] = iv;
        [gTESysIconBarView addSubview:iv];
        [iv release];
    }
    gTESysIconBarRenderedMask = 0xFFFFFFFFu;
    [gTEOverlayContentView addSubview:gTESysIconBarView];

    gTEBatteryPercentLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    gTEBatteryPercentLabel.backgroundColor = [UIColor clearColor];
    gTEBatteryPercentLabel.textAlignment = NSTextAlignmentCenter;
    gTEBatteryPercentLabel.numberOfLines = 1;
    gTEBatteryPercentLabel.adjustsFontSizeToFitWidth = YES;
    gTEBatteryPercentLabel.minimumScaleFactor = 0.5;
    gTEBatteryPercentLabel.userInteractionEnabled = NO;
    gTEBatteryPercentLabel.hidden = YES;
    [gTEOverlayContentView addSubview:gTEBatteryPercentLabel];
}

static UIView *TEFindForegroundViewInStatusBar(UIView *v, NSInteger depth) {
    if (!v || depth > 8) return nil;
    NSString *cls = NSStringFromClass([v class]) ?: @"";
    if ([cls isEqualToString:@"_UIStatusBarForegroundView"]) return v;
    for (UIView *sub in v.subviews) {
        UIView *found = TEFindForegroundViewInStatusBar(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}

static UIView *TEFindVisibleStatusBarModernInView(UIView *v, NSInteger depth) {
    if (!v || depth > 8) return nil;
    NSString *cls = NSStringFromClass([v class]) ?: @"";
    if ([cls rangeOfString:@"UIStatusBar_Modern"].location != NSNotFound) {
        UIWindow *win = v.window;
        if (!win) return nil;
        // v2.7.13 TEST: 用 layer.hidden / layer.opacity 判断可见性；UIStatusBar_Modern 的 alpha
        // 在 App 前台时可能返回 0（实际图层仍在渲染），不再用 view.alpha 过滤。
        for (UIView *cur = v; cur && cur != win; cur = cur.superview) {
            CALayer *ly = cur.layer;
            if (cur.hidden || ly.hidden || ly.opacity <= 0.01) return nil;
        }
        CGRect r = [v convertRect:v.bounds toView:nil];
        CGSize screen = TEOverlayScreenSize();
        if (r.size.width < 20.0 || r.size.height < 8.0) return nil;
        if (!CGRectIntersectsRect(r, CGRectMake(0.0, 0.0, screen.width, screen.height))) return nil;
        return v;
    }
    for (UIView *sub in v.subviews) {
        UIView *found = TEFindVisibleStatusBarModernInView(sub, depth + 1);
        if (found) return found;
    }
    return nil;
}


static UIView *TEOverlayHostFromStatusBarModern(UIView *modern) {
    if (!modern) return nil;
    UIView *fg = TEFindForegroundViewInStatusBar(modern, 0);
    if (fg) return fg;
    for (UIView *sub in modern.subviews) {
        NSString *cls = NSStringFromClass([sub class]) ?: @"";
        if ([cls rangeOfString:@"_UIStatusBar"].location != NSNotFound) return sub;
    }
    return modern;
}

static BOOL TEStatusBarModernChainVisible(UIView *modern, UIWindow *win) {
    if (!modern || !win) return NO;
    if (modern.window != win) return NO;
    if (win.hidden || win.layer.hidden || win.alpha <= 0.01) return NO;
    for (UIView *cur = modern; cur; cur = cur.superview) {
        if (cur.hidden || cur.alpha <= 0.01) return NO;
        CALayer *ly = cur.layer;
        if (ly.hidden || ly.opacity <= 0.01) return NO;
        if (cur == win) break;
    }
    CGRect r = [modern convertRect:modern.bounds toView:nil];
    CGSize screen = TEOverlayScreenSize();
    if (r.size.width < 20.0 || r.size.height < 8.0) return NO;
    if (!CGRectIntersectsRect(r, CGRectMake(0.0, 0.0, screen.width, screen.height))) return NO;
    return YES;
}

static UIView *TEFindVisibleStatusBarModernDeep(UIView *root, UIWindow *win, NSInteger *outCount) {
    if (outCount) *outCount = 0;
    if (!root) return nil;
    NSMutableArray *queue = [NSMutableArray arrayWithObject:root];
    NSUInteger head = 0;
    NSInteger count = 0;
    while (head < queue.count && head < 40000) {
        UIView *v = (UIView *)[queue objectAtIndex:head];
        head++;
        NSString *cls = NSStringFromClass([v class]) ?: @"";
        if ([cls rangeOfString:@"UIStatusBar_Modern"].location != NSNotFound) {
            count++;
            if (TEStatusBarModernChainVisible(v, win)) {
                if (outCount) *outCount = count;
                return v;
            }
        }
        for (UIView *sub in v.subviews) [queue addObject:sub];
    }
    if (outCount) *outCount = count;
    return nil;
}

static UIView *TEFindSwitcherPageHostAncestor(UIWindow *switcherWin) {
    if (!switcherWin) return nil;
    // App 自带的状态栏（Switcher 窗口里的 UIStatusBar_Modern）在过渡期只是 alpha=0，本身仍在层级里；
    // 从它向上找所属的 SBAppSwitcherPageView，保证拿到的是当前 App 这一页，而不是其它页面。
    UIView *modern = nil;
    NSMutableArray *queue = [NSMutableArray arrayWithObject:switcherWin];
    NSUInteger head = 0;
    while (head < queue.count && head < 40000) {
        UIView *v = (UIView *)[queue objectAtIndex:head];
        head++;
        NSString *cls = NSStringFromClass([v class]) ?: @"";
        if ([cls rangeOfString:@"UIStatusBar_Modern"].location != NSNotFound) { modern = v; break; }
        for (UIView *sub in v.subviews) [queue addObject:sub];
    }
    UIView *best = nil;
    if (modern) {
        for (UIView *cur = modern; cur; cur = cur.superview) {
            NSString *cls = NSStringFromClass([cur class]) ?: @"";
            if ([cls rangeOfString:@"SBAppSwitcherPageView"].location != NSNotFound) { best = cur; break; }
        }
    }
    static int sLastPageDiag = -1;
    int pd = (best != nil) ? 1 : 0;
    if (pd != sLastPageDiag) {
        sLastPageDiag = pd;
        TEDiagLog(@"PAGEVIEW modern=%@ best=%@ b=(%.0f,%.0f,%.0f,%.0f) sw=%.0fx%.0f",
                  modern ? (NSStringFromClass([modern class]) ?: @"?") : @"nil",
                  best ? (NSStringFromClass([best class]) ?: @"?") : @"nil",
                  best ? best.bounds.origin.x : 0.0, best ? best.bounds.origin.y : 0.0,
                  best ? best.bounds.size.width : 0.0, best ? best.bounds.size.height : 0.0,
                  TEOverlayScreenSize().width, TEOverlayScreenSize().height);
    }
    return best;
}

static UIView *TEGraceWrapForPageView(UIView *pageView) {
    if (!pageView) return nil;
    CGSize screen = TEOverlayScreenSize();
    if (!gTEGraceWrapView) {
        gTEGraceWrapView = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, screen.width, 47.0)];
        gTEGraceWrapView.backgroundColor = [UIColor clearColor];
        gTEGraceWrapView.userInteractionEnabled = NO;
        gTEGraceWrapView.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    }
    gTEGraceWrapView.frame = CGRectMake(0.0, 0.0, pageView.bounds.size.width, 47.0);
    if (gTEGraceWrapView.superview != pageView) {
        [gTEGraceWrapView removeFromSuperview];
        [pageView addSubview:gTEGraceWrapView];
    } else if (pageView.subviews.lastObject != gTEGraceWrapView) {
        [pageView bringSubviewToFront:gTEGraceWrapView];
    }
    return gTEGraceWrapView;
}

static UIView *TEFindModernInWindow(UIWindow *win);

static UIView *TEFindStatusBarHostView(void) {
    // iOS 15 实测有四套状态栏实例：
    // 1) 主屏/锁屏：UIStatusBarWindow 里的 UIStatusBar_Modern（alpha=1）；
    // 2) App 内真正渲染的：SBMainSwitcherWindow -> ... -> SBDeviceApplicationSceneView
    //    -> ... -> UIStatusBar_Modern（alpha=1），嵌套极深（>20 层）；
    // 3) SBMainDisplaySceneLayoutWindow 里的 UIStatusBar_Modern：常驻可见，控制中心/App 转场
    //    期间 Switcher 那套先淡出约 1 秒，这段时间屏幕上出现的就是它（只有原生图标）。
    //    v2.7.27 起作为过渡兜底宿主，避免这段空窗期我们的内容缺失；
    // 4) 控制中心自己的窗口（跳过）。
    UIWindow *statusWin = nil;
    UIWindow *switcherWin = nil;
    UIWindow *coverWin = nil;
    for (UIWindow *w in TEAllWindowsIncludingScenes()) {
        if (!w) continue;
        NSString *wc = NSStringFromClass([w class]) ?: @"";
        if ([wc rangeOfString:@"CoverSheet"].location != NSNotFound) {
            if (!coverWin && !w.hidden && w.alpha > 0.01 && w.bounds.size.width > 20.0 && w.bounds.size.height > 20.0) coverWin = w;
            continue;
        }
        if ([wc rangeOfString:@"ControlCenter"].location != NSNotFound) continue;
        if ([wc rangeOfString:@"StatusBarWindow"].location != NSNotFound) {
            if (!statusWin) statusWin = w;
        } else if ([wc rangeOfString:@"SwitcherWindow"].location != NSNotFound) {
            if (!switcherWin) switcherWin = w;
        }
    }
    // v2.8.1: 通知中心展开期间（非锁屏），如果主内容当前挂在 App 自己的状态栏宿主上就保持不动，
    // 完全展开后由 UIStatusBarWindow 上的预挂镜像接管显示；收起时 App 状态栏里主内容早已就位，不再搬来搬去闪一下。
    if (TEOverlayCoverSheetPresented() && !TEIsLocked() && !TEAppStatusBarVisibleNow() &&
        gTEOverlayHostView && gTEOverlayHostView.window) {
        NSString *hwc = NSStringFromClass([gTEOverlayHostView.window class]) ?: @"";
        if ([hwc rangeOfString:@"SwitcherWindow"].location != NSNotFound) return gTEOverlayHostView;
    }
    if (statusWin && TEControlCenterPresented() && !({ NSInteger ccs = 0; switcherWin ? (TEFindVisibleStatusBarModernDeep(switcherWin, switcherWin, &ccs) != nil) : NO; })) {
        UIView *ccM = TEFindModernInWindow(statusWin);
        if (ccM) return TEOverlayHostFromStatusBarModern(ccM);
    }
    if (statusWin) {
        UIView *modern = TEFindVisibleStatusBarModernInView(statusWin, 0);
        if (modern) return TEOverlayHostFromStatusBarModern(modern);
    }
    if (switcherWin) {
        NSInteger swCount = 0;
        UIView *modern = TEFindVisibleStatusBarModernDeep(switcherWin, switcherWin, &swCount);
        static NSInteger sLastSwKey = -1;
        NSInteger swKey = swCount * 2 + (modern ? 1 : 0);
        if (swKey != sLastSwKey) {
            sLastSwKey = swKey;
            TEDiagLog(@"SWMODERN count=%ld visible=%d", (long)swCount, modern ? 1 : 0);
        }
        if (modern) return TEOverlayHostFromStatusBarModern(modern);
    }
    // 控制中心打开/收起过渡空窗期：App 自带状态栏（Switcher 窗口里的 Modern）被系统淡出约 1 秒，
    // 此时窗口本体仍可见。把内容临时挂到页面容器（SBAppSwitcherPageView）顶部：
    // CC 窗口盖在上面时看不到；CC 一消失立刻可见，不再等系统恢复 App 状态栏。
    UIView *pageView = TEFindSwitcherPageHostAncestor(switcherWin);
    UIView *wrap = TEGraceWrapForPageView(pageView);
    static int sLastGrace = -1;
    int grNow = wrap ? 1 : 0;
    if (grNow != sLastGrace) {
        sLastGrace = grNow;
        TEDiagLog(@"GRACEHOST page=%@ ok=%d", pageView ? (NSStringFromClass([pageView class]) ?: @"?") : @"nil", grNow);
    }
    if (wrap) return wrap;
    return nil;
}

static void TEAttachOverlayContentToStatusBarHost(void) {
    if (!gTEOverlayContentView) return;
    UIView *host = TEFindStatusBarHostView();
    static UIView *sPendingHost = nil;
    static int sPendingHostTicks = 0;
    static UIView *sLastLoggedHost = nil;

    UIView *curHost = gTEOverlayHostView;
    BOOL curUsable = (curHost != nil && curHost.window != nil && !curHost.hidden && curHost.alpha > 0.01);

    if (!host) {
        // v2.8.0: 状态栏实例切换的过渡空窗先保留当前仍可用的宿主，避免内容一帧消失/重挂引起闪烁
        if (curUsable) {
            if (sPendingHost) { [sPendingHost release]; sPendingHost = nil; sPendingHostTicks = 0; }
            return;
        }
        if (sPendingHost) { [sPendingHost release]; sPendingHost = nil; sPendingHostTicks = 0; }
        if (gTEOverlayHostView && gTEOverlayHostView.window && TEControlCenterPresented()) return;
        gTEOverlayHostView = nil;
        return;
    }

    // v2.8.0: 宿主去抖——新宿主必须连续 2 次（约 100ms）都选中才真正搬迁；
    // 旧宿主失效/内容还没挂上时立即切，避免通知中心反复滑动时状态栏实例抖动导致整组内容闪。
    if (host != curHost) {
        BOOL leavingPinnedAppBar = NO;
        if (curHost && curHost.window && host.window && TEOverlayCoverSheetPresented() && TEAppStatusBarVisibleNow()) {
            NSString *cwc = NSStringFromClass([curHost.window class]) ?: @"";
            NSString *hwc2 = NSStringFromClass([host.window class]) ?: @"";
            if ([cwc rangeOfString:@"SwitcherWindow"].location != NSNotFound &&
                [hwc2 rangeOfString:@"StatusBarWindow"].location != NSNotFound) leavingPinnedAppBar = YES;
        }
        BOOL mustSwitchNow = (!curUsable || gTEOverlayContentView.superview != curHost || leavingPinnedAppBar);
        if (!mustSwitchNow) {
            if (sPendingHost == host) {
                sPendingHostTicks++;
            } else {
                if (sPendingHost) [sPendingHost release];
                sPendingHost = [host retain];
                sPendingHostTicks = 1;
            }
            if (sPendingHostTicks < 2) return;
        }
        if (sPendingHost) { [sPendingHost release]; sPendingHost = nil; sPendingHostTicks = 0; }
    } else if (sPendingHost) {
        [sPendingHost release];
        sPendingHost = nil;
        sPendingHostTicks = 0;
    }

    if (host != sLastLoggedHost) {
        sLastLoggedHost = host;
        if (host) {
            UIWindow *hw = host.window;
            TEDiagLog(@"HOST choose=%@ super=%@ win=%@ f=(%.0f,%.0f,%.0f,%.0f)",
                      NSStringFromClass([host class]) ?: @"?",
                      host.superview ? (NSStringFromClass([host.superview class]) ?: @"?") : @"nil",
                      hw ? (NSStringFromClass([hw class]) ?: @"?") : @"nil",
                      host.bounds.origin.x, host.bounds.origin.y, host.bounds.size.width, host.bounds.size.height);
        } else {
            TEDiagLog(@"HOST none");
        }
    }
    if (gTEOverlayContentView.superview != host) {
        [gTEOverlayContentView removeFromSuperview];
        gTEOverlayContentView.frame = CGRectMake(0.0, 0.0, host.bounds.size.width, host.bounds.size.height);
        gTEOverlayContentView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [host addSubview:gTEOverlayContentView];
    } else {
        CGRect want = CGRectMake(0.0, 0.0, host.bounds.size.width, host.bounds.size.height);
        if (!CGRectEqualToRect(gTEOverlayContentView.frame, want)) gTEOverlayContentView.frame = want;
    }
    if (host.subviews.lastObject != gTEOverlayContentView) [host bringSubviewToFront:gTEOverlayContentView];
    gTEOverlayHostView = host;
}

static void TEEnsureOverlayContentAndHost(void) {
    TECreateOverlayContentIfNeeded();
    TEAttachOverlayContentToStatusBarHost();
}

static void TEReloadOverlayFeatureFlags(void) {
    TEMigrateOverlayPrefsIfNeeded();
    gTENetFeatureEnabled = TEPrefBool(kNetSpeedEnabledKey, YES);
    gTEBatteryFeatureEnabled = TEPrefBool(kBatteryInfoEnabledKey, YES);
    gTEChargeFeatureEnabled = TEPrefBool(kChargePowerEnabledKey, YES);
    gTETimeFeatureEnabled = TEPrefBool(kTimeOverlayEnabledKey, YES);
    gTEBatteryPercentEnabled = TEPrefBool(kBatteryPercent16Key, YES);
    gTENetShowLockCached = TEPrefBool(kNetSpeedShowOnLockKey, YES);
    gTEBatteryShowLockCached = TEPrefBool(kBatteryInfoShowOnLockKey, YES);
    gTEChargeShowLockCached = TEPrefBool(kChargePowerShowOnLockKey, YES);
    gTETimeShowLockCached = TEPrefBool(kTimeOverlayShowOnLockKey, NO);
}

// v2.7.57: App 自己的状态栏（SwitcherWindow 里的 modern）此刻是否可见；通知中心收起回 App 时，它先于 CoverSheet 消失而恢复，
// 用它来提前结束「通知中心白色样式」，避免 App 内从通知中心返回时先白一下再变黑。
static BOOL TEAppStatusBarVisibleNow(void) {
    for (UIWindow *w in TEAllWindowsIncludingScenes()) {
        if (!w) continue;
        NSString *wc = NSStringFromClass([w class]) ?: @"";
        if ([wc rangeOfString:@"SwitcherWindow"].location == NSNotFound) continue;
        if (w.hidden || w.alpha <= 0.01) continue;
        NSInteger c = 0;
        if (TEFindVisibleStatusBarModernDeep(w, w, &c)) return YES;
    }
    return NO;
}

static void TEOverlayCurrentStyle(UIColor **outColor, UIColor **outShadow, CGSize *outOffset) {
    // v2.7.60: 只有锁屏、或通知中心完全展开（顶层状态栏已被提到最上层）时才用白色；收起一开始（层级还原）立即回到 App/桌面自身的自适应颜色，不再等可见性轮询，消除返回时先白后黑的一帧
    BOOL cover = gTECurrentCover && !TEAppStatusBarVisibleNow();
    // v2.7.61: 显隐/宿主判定仍沿用 cover（避免收起途中内容短暂消失）；颜色只看层级：只有锁屏或通知中心完全展开（状态栏窗口被提到最上层）才用白色
    // v2.7.62: 颜色直接跟随「当前内容挂在哪个状态栏窗口」：挂在 UIStatusBarWindow（锁屏/通知中心顶层）才白色；挂在 App 自己的状态栏（SwitcherWindow 内）立即用 App 自适应颜色
    // v2.8.3: 通知中心下拉/展开期间（CoverSheet 生效且 App 状态栏已隐藏）统一用白色，
    // 不再要求宿主必须在 UIStatusBarWindow；否则测试 App 状态栏里主内容仍是黑色，图标/数字会先黑后白。
    BOOL coverWhite = cover;
    UIColor *shadow = coverWhite ? nil : gTEStatusBarTimeShadowColor;
    UIColor *color = coverWhite ? [UIColor whiteColor] : (gTEStatusBarTimeTextColor ?: [UIColor whiteColor]);
    CGSize offset = coverWhite ? CGSizeZero : gTEStatusBarTimeShadowOffset;
    if (!shadow) offset = CGSizeZero;
    if (outColor) *outColor = color;
    if (outShadow) *outShadow = shadow;
    if (outOffset) *outOffset = offset;
}

static void TERenderSimpleOverlayLabel(UILabel *label, NSString *text,
                                       NSString *fontKey, NSString *weightKey, NSString *legacyBoldKey,
                                       BOOL multiline, CGPoint origin,
                                       UIColor *color, UIColor *shadow, CGSize offset) {
    if (!label || !label.superview) return;
    CGFloat fontSize = (CGFloat)TEOverlayFontSizePref(fontKey);
    int weightLevel = TEOverlayWeightPref(weightKey, legacyBoldKey);
    label.font = [UIFont monospacedDigitSystemFontOfSize:fontSize weight:TEWeightValueForLevel(weightLevel)];
    label.text = text ?: @"";
    label.numberOfLines = multiline ? 0 : 1;
    label.textAlignment = NSTextAlignmentLeft;
    label.lineBreakMode = NSLineBreakByClipping;

    CGSize natural = [label sizeThatFits:CGSizeMake(1000.0, 1000.0)];
    CGFloat labelW = ceil(natural.width);
    CGFloat labelH = ceil(natural.height);
    CGRect wrect = TEClampedOverlayFrame(origin, CGSizeMake(MAX(12.0, labelW + 12.0), MAX(10.0, labelH + 4.0)));
    CGRect lrect = CGRectMake(wrect.origin.x + 6.0, wrect.origin.y + 2.0, labelW, labelH);
    if (!CGRectEqualToRect(label.frame, lrect)) label.frame = lrect;
    TEApplyOverlayLabelStyle(label, color, shadow, offset);
}

static NSString *TELunarMonthName(NSInteger m) {
    static NSArray<NSString *> *names = nil;
    if (!names) names = [@[@"正月", @"二月", @"三月", @"四月", @"五月", @"六月",
                           @"七月", @"八月", @"九月", @"十月", @"冬月", @"腊月"] retain];
    if (m < 1 || m > (NSInteger)names.count) return @"";
    return names[(NSUInteger)(m - 1)];
}

static NSString *TELunarDayName(NSInteger d) {
    static NSArray<NSString *> *names = nil;
    if (!names) {
        names = [@[@"", @"初一", @"初二", @"初三", @"初四", @"初五", @"初六", @"初七", @"初八", @"初九", @"初十",
                   @"十一", @"十二", @"十三", @"十四", @"十五", @"十六", @"十七", @"十八", @"十九", @"二十",
                   @"廿一", @"廿二", @"廿三", @"廿四", @"廿五", @"廿六", @"廿七", @"廿八", @"廿九", @"三十"] retain];
    }
    if (d < 1 || d > (NSInteger)names.count - 1) return @"";
    return names[(NSUInteger)d];
}

static void TECustomTimeStrings(NSString **outTime, NSString **outWeek,
                                NSString **outDate, NSString **outLunar) {
    static NSDateFormatter *timeFmt = nil;
    static NSDateFormatter *dateFmt = nil;
    static NSCalendar *lunarCal = nil;
    static NSCalendar *gregCal = nil;
    if (!timeFmt) {
        timeFmt = [[NSDateFormatter alloc] init];
        timeFmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        timeFmt.dateFormat = @"HH:mm";
        dateFmt = [[NSDateFormatter alloc] init];
        dateFmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        dateFmt.dateFormat = @"MM/dd";
        lunarCal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierChinese];
        lunarCal.timeZone = [NSTimeZone localTimeZone];
        gregCal = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
        gregCal.timeZone = [NSTimeZone localTimeZone];
    }
    static NSArray<NSString *> *weekNames = nil;
    if (!weekNames) weekNames = [@[@"周日", @"周一", @"周二", @"周三", @"周四", @"周五", @"周六"] retain];

    NSDate *now = [NSDate date];
    if (outTime) *outTime = [timeFmt stringFromDate:now];
    NSInteger weekday = [gregCal component:NSCalendarUnitWeekday fromDate:now];
    if (outWeek) *outWeek = (weekday >= 1 && weekday <= 7) ? weekNames[(NSUInteger)(weekday - 1)] : @"";
    if (outDate) *outDate = [dateFmt stringFromDate:now];
    if (outLunar) {
        NSDateComponents *lc = [lunarCal components:(NSCalendarUnitMonth | NSCalendarUnitDay) fromDate:now];
        *outLunar = [NSString stringWithFormat:@"%@%@", TELunarMonthName(lc.month), TELunarDayName(lc.day)];
    }
}

static void TERenderTimeLabels(CGPoint origin, UIColor *color, UIColor *shadow, CGSize offset) {
    if (!gTETimeOverlayContainer || !gTETimeOverlayContainer.superview) return;
    CGFloat bigSize = (CGFloat)TEOverlayFontSizePref(kTimeOverlayFontSizeKey);
    CGFloat smallSize = TETimeSmallFontSize(bigSize);
    int weightLevel = TEOverlayWeightPref(kTimeOverlayWeightKey, kTimeOverlayBoldKey);
    UIFont *bigFont = [UIFont monospacedDigitSystemFontOfSize:bigSize weight:TEWeightValueForLevel(weightLevel)];
    UIFont *smallFont = [UIFont systemFontOfSize:smallSize weight:TEWeightValueForLevel(weightLevel)];

    NSString *timeStr = nil, *weekStr = nil, *dateStr = nil, *lunarStr = nil;
    TECustomTimeStrings(&timeStr, &weekStr, &dateStr, &lunarStr);

    gTETimeBigLabel.font = bigFont;
    gTETimeBigLabel.text = timeStr ?: @"";
    gTETimeWeekLabel.font = smallFont;
    gTETimeWeekLabel.text = weekStr ?: @"";
    gTETimeDateLabel.font = smallFont;
    gTETimeDateLabel.text = dateStr ?: @"";
    gTETimeLunarLabel.font = smallFont;
    gTETimeLunarLabel.text = lunarStr ?: @"";

    CGSize bigSz = [gTETimeBigLabel sizeThatFits:CGSizeMake(1000.0, 1000.0)];
    CGSize weekSz = [gTETimeWeekLabel sizeThatFits:CGSizeMake(1000.0, 1000.0)];
    CGSize dateSz = [gTETimeDateLabel sizeThatFits:CGSizeMake(1000.0, 1000.0)];
    CGSize lunarSz = [gTETimeLunarLabel sizeThatFits:CGSizeMake(1000.0, 1000.0)];
    CGFloat bigW = ceil(bigSz.width);
    CGFloat bigH = ceil(bigSz.height);
    CGFloat weekW = ceil(weekSz.width);
    CGFloat dateW = ceil(dateSz.width);
    CGFloat dateH = ceil(dateSz.height);
    CGFloat lunarW = ceil(lunarSz.width);

    // 左下新历首字对齐左上时间首字；右下农历末字对齐右上“周N”的右边缘。
    // 不再使用固定 10px 列间距，避免时间块过宽压到网速位置。
    const CGFloat leftPad = 2.0;
    const CGFloat rowGap = 2.0;
    CGFloat topRowW = bigW + rowGap + weekW;
    CGFloat bottomRowW = leftPad + dateW + rowGap + lunarW;
    CGFloat totalW = MAX(topRowW, bottomRowW);
    CGFloat totalH = bigH + dateH - 2.0;
    CGRect wrect = TEClampedOverlayFrame(origin, CGSizeMake(MAX(12.0, totalW + 12.0), MAX(10.0, totalH + 4.0)));
    CGRect crect = CGRectMake(wrect.origin.x + 6.0, wrect.origin.y + 2.0, totalW, totalH);
    if (!CGRectEqualToRect(gTETimeOverlayContainer.frame, crect)) gTETimeOverlayContainer.frame = crect;

    gTETimeBigLabel.textAlignment = NSTextAlignmentLeft;
    gTETimeDateLabel.textAlignment = NSTextAlignmentLeft;
    gTETimeWeekLabel.textAlignment = NSTextAlignmentRight;
    gTETimeLunarLabel.textAlignment = NSTextAlignmentRight;
    gTETimeBigLabel.frame = CGRectMake(0.0, 0.0, bigW, bigH);
    gTETimeWeekLabel.frame = CGRectMake(totalW - weekW, bigH - ceil(weekSz.height) - 2.0, weekW, ceil(weekSz.height));
    gTETimeDateLabel.frame = CGRectMake(leftPad, bigH - 2.0, dateW, dateH);
    gTETimeLunarLabel.frame = CGRectMake(totalW - lunarW, bigH - 2.0, lunarW, dateH);

    TEApplyOverlayLabelStyle(gTETimeBigLabel, color, shadow, offset);
    TEApplyOverlayLabelStyle(gTETimeWeekLabel, color, shadow, offset);
    TEApplyOverlayLabelStyle(gTETimeDateLabel, color, shadow, offset);
    TEApplyOverlayLabelStyle(gTETimeLunarLabel, color, shadow, offset);
}

static UIColor *TEContrastColorForOverlay(UIColor *color) {
    CGFloat r = 1.0, g = 1.0, b = 1.0, a = 1.0;
    if (![color isKindOfClass:[UIColor class]] || ![color getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 1.0;
        if ([color isKindOfClass:[UIColor class]] && [color getWhite:&w alpha:&a]) {
            r = g = b = w;
        } else {
            r = g = b = 1.0;
        }
    }
    CGFloat lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    // v2.7.77: 白色状态栏图标/深蓝壁纸 -> #223C6D；黑色状态栏图标/浅色壁纸 -> 白色
    if (lum > 0.55) {
        return [UIColor colorWithRed:(34.0 / 255.0) green:(60.0 / 255.0) blue:(109.0 / 255.0) alpha:1.0];
    }
    return [UIColor whiteColor];
}

static BOOL TEViewIsOurOverlayTree(UIView *v) {
    if (!v) return YES;
    if (v == gTEOverlayContentView || v == gTECoverMirrorView || v == gTEStatusWinMirrorView) return YES;
    if (gTEOverlayContentView && [v isDescendantOfView:gTEOverlayContentView]) return YES;
    return NO;
}

// v2.8.1: 判断电池位置是否真的是状态栏右上角那个原生电池，拒绝切换状态栏/页面缩放时缓存到的错误 _UIBatteryView
static BOOL TEBatteryOverlayRectLooksValid(CGRect r) {
    if (r.size.width < 10.0 || r.size.width > 60.0) return NO;
    if (r.size.height < 6.0 || r.size.height > 32.0) return NO;
    CGFloat sw = TEOverlayScreenSize().width;
    if (r.origin.x < sw - 110.0 || r.origin.x > sw - 5.0) return NO;
    if (r.origin.y < -2.0 || r.origin.y > 60.0) return NO;
    return YES;
}

static UIView *TEFindNativeBatteryItemView(void) {
    UIView *host = gTEOverlayHostView ?: gTEOverlayContentView.superview;
    UIWindow *hostWin = host.window;
    if (!hostWin) return nil;

    if (gTEBatteryNativeItemView && gTEBatteryNativeItemView.window == hostWin &&
        TEViewVisibleForStatusBar(gTEBatteryNativeItemView)) {
        CGRect cachedR = [gTEBatteryNativeItemView convertRect:gTEBatteryNativeItemView.bounds toView:gTEOverlayContentView];
        if (TEBatteryOverlayRectLooksValid(cachedR)) return gTEBatteryNativeItemView;
    }

    NSMutableArray *windows = [NSMutableArray array];
    if (hostWin) [windows addObject:hostWin];
    for (UIWindow *w in TEAllWindowsIncludingScenes()) {
        if (!w || w == hostWin) continue;
        if (w.hidden || w.alpha <= 0.01 || w.bounds.size.width < 20.0) continue;
        NSString *wc = NSStringFromClass([w class]) ?: @"";
        if ([wc rangeOfString:@"ControlCenter"].location != NSNotFound) continue;
        [windows addObject:w];
    }

    static int sScanLogs = 0;
    NSMutableString *diagNear = [NSMutableString string];
    UIView *bestStrong = nil;
    UIView *bestBattery = nil;
    UIView *bestGeom = nil;
    UIWindow *bestGeomWin = nil;
    CGFloat bestGeomScore = -1.0;
    CGFloat screenW = TEOverlayScreenSize().width;

    for (UIWindow *w in windows) {
        if (!w || w.hidden || w.alpha <= 0.01) continue;
        NSMutableArray *queue = [NSMutableArray arrayWithObject:w];
        NSUInteger head = 0, scanned = 0;
        while (head < queue.count && scanned < 2200) {
            UIView *v = queue[head++];
            scanned++;
            if (TEViewIsOurOverlayTree(v)) continue;
            for (UIView *sub in v.subviews) [queue addObject:sub];
            if (!TEViewVisibleForStatusBar(v)) continue;
            CGRect r = [v convertRect:v.bounds toView:w];
            NSString *cls = NSStringFromClass([v class]) ?: @"";
            NSString *lcls = [cls lowercaseString];
            BOOL nearTopRight = (r.origin.x > screenW - 95.0 && r.origin.y < 52.0 &&
                                 r.origin.x < screenW + 10.0);
            BOOL smallBarSize = (r.size.width >= 12.0 && r.size.width <= 55.0 &&
                                 r.size.height >= 6.0 && r.size.height <= 30.0);
            if (!nearTopRight || !smallBarSize) continue;
            BOOL clsBattery = ([lcls rangeOfString:@"battery"].location != NSNotFound);
            if (sScanLogs < 24 && diagNear.length < 1200 && (clsBattery || w == hostWin)) {
                [diagNear appendFormat:@"%@|%@(%.1f,%.1f,%.1fx%.1f)%s ", cls, NSStringFromClass([w class]),
                 r.origin.x, r.origin.y, r.size.width, r.size.height, clsBattery ? "*" : ""];
            }
            if (clsBattery) {
                if ([lcls rangeOfString:@"charging"].location != NSNotFound) continue;
                if ([lcls rangeOfString:@"itemview"].location != NSNotFound) {
                    if (!bestStrong && w == hostWin) bestStrong = v;
                    if (!bestStrong) bestStrong = v;
                } else if (!bestBattery && w == hostWin) {
                    bestBattery = v;
                } else if (!bestBattery) {
                    bestBattery = v;
                }
                continue;
            }
            if (w == hostWin) {
                // 几何兜底：状态栏最右侧、电池比例的小视图
                CGFloat ratio = r.size.width / MAX(1.0, r.size.height);
                if (r.size.width >= 18.0 && r.size.width <= 44.0 &&
                    r.size.height >= 8.0 && r.size.height <= 24.0 &&
                    ratio >= 1.4 && ratio <= 3.2) {
                    CGFloat score = r.origin.x + (ratio >= 1.8 && ratio <= 2.6 ? 30.0 : 0.0);
                    if ([lcls rangeOfString:@"wifi"].location != NSNotFound) score -= 100.0;
                    if (score > bestGeomScore) { bestGeomScore = score; bestGeom = v; bestGeomWin = w; }
                }
            }
        }
    }

    UIView *best = bestStrong ?: bestBattery ?: bestGeom;
    (void)bestGeomWin;
    if (best && gTEOverlayContentView) {
        CGRect bestR = [best convertRect:best.bounds toView:gTEOverlayContentView];
        if (!TEBatteryOverlayRectLooksValid(bestR)) best = nil;
    }
    if (!best && gTEBatteryNativeItemView) {
        [gTEBatteryNativeItemView release];
        gTEBatteryNativeItemView = nil;
    }
    if (best) {
        if (sScanLogs < 24) {
            sScanLogs++;
            CGRect br = [best convertRect:best.bounds toView:hostWin];
            TEIconDiag3(@"bscan host=%@ hwin=%@ best=%@ f=(%.1f,%.1f,%.1fx%.1f) near=[%@]",
                        NSStringFromClass([host class]), NSStringFromClass([hostWin class]),
                        NSStringFromClass([best class]), br.origin.x, br.origin.y, br.size.width, br.size.height, diagNear);
        }
        if (best != gTEBatteryNativeItemView) {
            [gTEBatteryNativeItemView release];
            gTEBatteryNativeItemView = [best retain];
        }
    } else if (sScanLogs < 24) {
        sScanLogs++;
        NSMutableString *winInfo = [NSMutableString string];
        for (UIWindow *w in TEAllWindowsIncludingScenes()) {
            if (!w) continue;
            if (winInfo.length < 600) {
                [winInfo appendFormat:@"%@(h=%d a=%.2f lv=%.0f %.0fx%.0f) ",
                 NSStringFromClass([w class]), w.hidden ? 1 : 0, w.alpha, (double)w.windowLevel,
                 w.bounds.size.width, w.bounds.size.height];
            }
        }
        NSMutableString *allBatt = [NSMutableString string];
        for (UIWindow *w in TEAllWindowsIncludingScenes()) {
            if (!w) continue;
            NSMutableArray *q = [NSMutableArray arrayWithObject:w];
            NSUInteger h = 0, sc = 0;
            while (h < q.count && sc < 2500) {
                UIView *v = q[h++]; sc++;
                if (TEViewIsOurOverlayTree(v)) continue;
                for (UIView *sub in v.subviews) [q addObject:sub];
                NSString *cls = NSStringFromClass([v class]) ?: @"";
                NSString *lcls = [cls lowercaseString];
                if ([lcls rangeOfString:@"battery"].location == NSNotFound) continue;
                if (allBatt.length > 800) break;
                CGRect r = [v convertRect:v.bounds toView:w];
                [allBatt appendFormat:@"%@|%@(%.0f,%.0f,%.0fx%.0f,v%d) ",
                 cls, NSStringFromClass([w class]), r.origin.x, r.origin.y,
                 r.size.width, r.size.height, TEViewVisibleForStatusBar(v) ? 1 : 0];
            }
        }
        TEIconDiag3(@"bscan host=%@ hwin=%@ best=NIL near=[%@] wins=[%@] allBatt=[%@]",
                    NSStringFromClass([host class]), NSStringFromClass([hostWin class]), diagNear, winInfo, allBatt);
    }
    return gTEBatteryNativeItemView;
}

static void TERenderBatteryPercentOverlay(UIColor *statusColor) {
    if (!gTEBatteryPercentLabel) return;
    if (!gTEBatteryPercentEnabled || gTEBatteryPercentValue < 0) {
        gTEBatteryPercentLabel.hidden = YES;
        return;
    }
    // v2.7.79: 控制中心/通知中心过渡期系统会切换多套状态栏实例，扫不到原生 _UIBatteryView 时
    // 不要立刻隐藏数字，沿用最后一次有效的电池位置，跟网速/温度标签一起同步显示。
    static CGRect sLastValidBatteryRect;
    static BOOL sHasLastValidBatteryRect = NO;
    static CGSize sLastValidContentSize;
    UIView *item = TEFindNativeBatteryItemView();
    CGRect r = CGRectZero;
    BOOL hasRect = NO;
    if (item) {
        r = [item convertRect:item.bounds toView:gTEOverlayContentView];
        if (TEBatteryOverlayRectLooksValid(r)) {
            hasRect = YES;
            sLastValidBatteryRect = r;
            sHasLastValidBatteryRect = YES;
            sLastValidContentSize = gTEOverlayContentView.bounds.size;
        }
    }
    if (!hasRect && sHasLastValidBatteryRect) {
        CGSize curSize = gTEOverlayContentView.bounds.size;
        if (curSize.width > 1.0 && fabs(curSize.width - sLastValidContentSize.width) < 2.0 &&
            TEBatteryOverlayRectLooksValid(sLastValidBatteryRect)) {
            r = sLastValidBatteryRect;
            hasRect = YES;
        }
    }
    if (!hasRect) {
        gTEBatteryPercentLabel.hidden = YES;
        return;
    }
    // 电池图标右侧有正极小凸起，数字主体居中在左侧电池体内
    CGFloat nubW = MAX(2.0, round(r.size.height * 0.26));
    CGFloat bodyW = MAX(6.0, r.size.width - nubW);
    CGFloat fontSize = MIN(15.0, MAX(8.0, r.size.height * 0.80));
    UIFont *font = [UIFont monospacedDigitSystemFontOfSize:fontSize weight:UIFontWeightBold];
    NSString *text = [NSString stringWithFormat:@"%d", gTEBatteryPercentValue];
    gTEBatteryPercentLabel.font = font;
    if (![gTEBatteryPercentLabel.text isEqualToString:text]) gTEBatteryPercentLabel.text = text;
    UIColor *txtColor = TEContrastColorForOverlay(statusColor);
    TEApplyOverlayLabelStyle(gTEBatteryPercentLabel, txtColor, nil, CGSizeZero);
    CGSize fit = [text sizeWithAttributes:@{NSFontAttributeName: font}];
    CGFloat textW = MIN(MAX(4.0, fit.width), MAX(4.0, bodyW - 1.0));
    CGFloat textH = MIN(MAX(4.0, fit.height), r.size.height);
    gTEBatteryPercentLabel.frame = CGRectMake(r.origin.x + (bodyW - textW) * 0.5,
                                              r.origin.y + (r.size.height - textH) * 0.5 - 0.5,
                                              textW, textH);
    gTEBatteryPercentLabel.hidden = NO;
    static int sLabelLogCount = 0;
    NSString *nowKey = [NSString stringWithFormat:@"%@|%.0f,%.0f,%.0fx%.0f|%d|%@|%@|h%d",
                        text, r.origin.x, r.origin.y, r.size.width, r.size.height,
                        gTEBatteryPercentValue, txtColor, NSStringFromClass([item class]),
                        gTEBatteryPercentLabel.hidden ? 1 : 0];
    static NSString *sLastLabelKey = nil;
    if ((!sLastLabelKey || ![sLastLabelKey isEqualToString:nowKey]) && sLabelLogCount < 20) {
        sLabelLogCount++;
        [sLastLabelKey release];
        sLastLabelKey = [nowKey copy];
        TEIconDiag3(@"pct label %@ statusColor=%@ txt=%@ frame=(%.1f,%.1f,%.1fx%.1f) item=%@ r=(%.1f,%.1f,%.1fx%.1f)",
                    text, statusColor, txtColor,
                    gTEBatteryPercentLabel.frame.origin.x, gTEBatteryPercentLabel.frame.origin.y,
                    gTEBatteryPercentLabel.frame.size.width, gTEBatteryPercentLabel.frame.size.height,
                    NSStringFromClass([item class]), r.origin.x, r.origin.y, r.size.width, r.size.height);
    }
}

static void TEUpdateAllOverlayLabels(TEBatteryMetrics metrics) {
    TEEnsureOverlayContentAndHost();
    if (!gTEOverlayContentView) return;

    BOOL plugged = (metrics.charging || metrics.externalConnected);
    gTEPluggedCached = plugged;
    if (gTEBatteryPercentEnabled && metrics.hasPercent) {
        gTEBatteryPercentValue = (int)lround(metrics.percent);
        if (gTEBatteryPercentValue < 0) gTEBatteryPercentValue = 0;
        if (gTEBatteryPercentValue > 100) gTEBatteryPercentValue = 100;
    } else {
        gTEBatteryPercentValue = -1;
    }

    UIColor *color = nil, *shadow = nil;
    CGSize offset = CGSizeZero;
    TEOverlayCurrentStyle(&color, &shadow, &offset);

    if (gTENetFeatureEnabled) {
        NSString *text = TENetworkOverlayText();
        TERenderSimpleOverlayLabel(gTENetOverlayLabel, text,
                                   kNetSpeedFontSizeKey, kNetSpeedWeightKey, kNetSpeedBoldKey,
                                   TEPrefInt(kNetSpeedLayoutKey, 0) == 0,
                                   TEOverlaySavedOrigin(TEStatusOverlayKindNetwork), color, shadow, offset);
    }
    if (gTEBatteryFeatureEnabled) {
        NSString *text = TEBatteryOverlayText(metrics);
        TERenderSimpleOverlayLabel(gTEBatteryOverlayLabel, text,
                                   kBatteryInfoFontSizeKey, kBatteryInfoWeightKey, kBatteryInfoBoldKey,
                                   TEPrefInt(kBatteryInfoLayoutKey, 0) == 0,
                                   TEOverlaySavedOrigin(TEStatusOverlayKindBattery), color, shadow, offset);
    }
    if (gTEChargeFeatureEnabled && plugged) {
        NSString *text = TEChargeOverlayText(metrics);
        TERenderSimpleOverlayLabel(gTEChargeOverlayLabel, text,
                                   kChargePowerFontSizeKey, kChargePowerWeightKey, kChargePowerBoldKey,
                                   NO, TEOverlaySavedOrigin(TEStatusOverlayKindCharge), color, shadow, offset);
    }
    if (gTETimeFeatureEnabled) {
        TERenderTimeLabels(TEOverlaySavedOrigin(TEStatusOverlayKindTime), color, shadow, offset);
    }

    TERefreshOverlayVisibilityAndStyle();
}

static void TERefreshOverlayVisibilityAndStyle(void) {
    TEEnsureOverlayContentAndHost();
    if (!gTEOverlayContentView) return;

    BOOL cover = gTECurrentCover;

    BOOL timeAllowed = gTETimeFeatureEnabled && (!cover || gTETimeShowLockCached);
    BOOL netAllowed = gTENetFeatureEnabled && (!cover || gTENetShowLockCached) &&
                      gTENetOverlayLabel && gTENetOverlayLabel.text.length > 0;
    BOOL batAllowed = gTEBatteryFeatureEnabled && (!cover || gTEBatteryShowLockCached) &&
                      gTEBatteryOverlayLabel && gTEBatteryOverlayLabel.text.length > 0;
    BOOL chgAllowed = gTEChargeFeatureEnabled && gTEPluggedCached && (!cover || gTEChargeShowLockCached) &&
                      gTEChargeOverlayLabel && gTEChargeOverlayLabel.text.length > 0;

    UIColor *color = nil, *shadow = nil;
    CGSize offset = CGSizeZero;
    TEOverlayCurrentStyle(&color, &shadow, &offset);

    uint32_t sysVisibleMask = TESysIconVisibleMask();
    if (gTESysIconBarView) {
        double curScale = TEIconScalePref();
        CGPoint curOff = TEIconOffsetPref();
        if (sysVisibleMask != gTESysIconBarRenderedMask ||
            !gTESysIconBarTintColor || ![gTESysIconBarTintColor isEqual:color] ||
            curScale != gTESysIconBarRenderedScale ||
            !CGPointEqualToPoint(curOff, gTESysIconBarRenderedOffset)) {
            TESysIconRenderBar(color);
        }
    }
    BOOL sysAllowed = (sysVisibleMask != 0) && gTESysIconBarView != nil;

    for (UILabel *label in @[gTENetOverlayLabel && gTENetOverlayLabel ? gTENetOverlayLabel : (UILabel *)[NSNull null],
                             gTEBatteryOverlayLabel && gTEBatteryOverlayLabel ? gTEBatteryOverlayLabel : (UILabel *)[NSNull null],
                             gTEChargeOverlayLabel && gTEChargeOverlayLabel ? gTEChargeOverlayLabel : (UILabel *)[NSNull null],
                             gTETimeBigLabel && gTETimeBigLabel ? gTETimeBigLabel : (UILabel *)[NSNull null],
                             gTETimeWeekLabel && gTETimeWeekLabel ? gTETimeWeekLabel : (UILabel *)[NSNull null],
                             gTETimeDateLabel && gTETimeDateLabel ? gTETimeDateLabel : (UILabel *)[NSNull null],
                             gTETimeLunarLabel && gTETimeLunarLabel ? gTETimeLunarLabel : (UILabel *)[NSNull null]]) {
        if ([label isKindOfClass:[UILabel class]]) TEApplyOverlayLabelStyle(label, color, shadow, offset);
    }

    if (gTENetOverlayLabel) gTENetOverlayLabel.hidden = !netAllowed;
    if (gTEBatteryOverlayLabel) gTEBatteryOverlayLabel.hidden = !batAllowed;
    if (gTEChargeOverlayLabel) gTEChargeOverlayLabel.hidden = !chgAllowed;
    if (gTETimeOverlayContainer) gTETimeOverlayContainer.hidden = !timeAllowed;
    if (gTESysIconBarView) gTESysIconBarView.hidden = !sysAllowed;

    TERenderBatteryPercentOverlay(color);
    BOOL pctAllowed = gTEBatteryPercentEnabled && gTEBatteryPercentLabel && !gTEBatteryPercentLabel.hidden;

    BOOL showAny = (timeAllowed || netAllowed || batAllowed || chgAllowed || sysAllowed || pctAllowed);

    // 内容容器直接挂在原生状态栏的 _UIStatusBarForegroundView 内：
    // 系统隐藏状态栏时会把 UIStatusBar_Modern 根视图 alpha 淡到 0（App 上滑/滚动隐藏、
    // 进入某些全屏界面等），我们的内容作为其子视图一起继承淡出/恢复，与原生时间/WiFi/电池一致。
    // 这里只按功能开关 + 锁屏/通知中心开关控制内部内容显隐，不再用独立悬浮窗强制常显。
    // 控制中心是更高层级窗口盖在状态栏上方，不需要我们自己把内容 hidden；
    // 去掉按控制中心状态切换 hidden 后，收起控制中心时内容会跟原生电池/WiFi 同步淡入，不再延迟出现。
    BOOL showNow = showAny;
    if (gTEOverlayContentView) gTEOverlayContentView.hidden = !showNow;

    // v2.7.22 TEMP DIAG: 记录覆盖层容器可见性状态变化（排查控制中心/深浅切换后延迟出现）
    if (gTEOverlayContentView) {
        static NSString *sLastOvKey = nil;
        UIView *cv = gTEOverlayContentView;
        UIView *sv = cv.superview;
        NSString *key = [NSString stringWithFormat:@"h=%d sv=%@ svh=%d sva=%.2f svlh=%d svlo=%.2f win=%@ wina=%.2f f=%@ cover=%d",
                         cv.hidden ? 1 : 0,
                         sv ? (NSStringFromClass([sv class]) ?: @"?") : @"nil",
                         sv ? (sv.hidden ? 1 : 0) : -1,
                         sv ? sv.alpha : -1.0,
                         sv ? (sv.layer.hidden ? 1 : 0) : -1,
                         sv ? sv.layer.opacity : -1.0,
                         cv.window ? (NSStringFromClass([cv.window class]) ?: @"?") : @"nil",
                         cv.window ? cv.window.alpha : -1.0,
                         NSStringFromCGRect(cv.frame), cover ? 1 : 0];
        if (!sLastOvKey || ![key isEqualToString:sLastOvKey]) {
            [sLastOvKey release];
            sLastOvKey = [key copy];
            TEDiagLog(@"OVSTATE %@", key);
        }
    }
}

static void TECommitStatusBarSignature(void) {
    NSString *sig = TECurrentSBSignature();
    [gTELastAppliedSBSig release];
    gTELastAppliedSBSig = [sig copy];
}

// ===== 临时诊断：状态栏视图层级日志（定位原生隐藏逻辑，完成后移除） =====
static NSMutableString *gTEDiagBuffer = nil;
static void TEDiagFlush(void) {
    if (!gTEDiagBuffer) return;
    CFPreferencesSetAppValue(CFSTR("dump"), (__bridge CFStringRef)gTEDiagBuffer,
                             CFSTR("com.chinapost.toneenhance.diag"));
    CFPreferencesAppSynchronize(CFSTR("com.chinapost.toneenhance.diag"));
}
static void TEDiagLog(NSString *fmt, ...) {
    return; // v2.7.50: 关闭诊断日志，避免转场时写盘
    va_list ap;
    va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    if (!gTEDiagBuffer) gTEDiagBuffer = [[NSMutableString alloc] init];
    [gTEDiagBuffer appendFormat:@"%.3f %@\n", CFAbsoluteTimeGetCurrent(), s];
    if (gTEDiagBuffer.length > 180000) {
        [gTEDiagBuffer deleteCharactersInRange:NSMakeRange(0, gTEDiagBuffer.length - 140000)];
    }
    fprintf(stderr, "[TEDIAG] %s\n", s.UTF8String);
    [s release];
}

static void TEDiagDumpView(UIView *v, NSInteger depth, NSInteger maxDepth, NSInteger *budget) {
    if (!v || depth > maxDepth || !budget || *budget <= 0) return;
    (*budget)--;
    NSString *cls = NSStringFromClass([v class]) ?: @"?";
    CGRect r = [v convertRect:v.bounds toView:nil];
    NSString *extra = @"";
    id t = TEViewTextValue(v);
    if ([t isKindOfClass:[NSString class]] && [(NSString *)t length] > 0 && [(NSString *)t length] < 40) {
        NSString *flat = [(NSString *)t stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
        extra = [NSString stringWithFormat:@" text=%@", flat];
    }
    if ([v isKindOfClass:[UILabel class]]) {
        UIColor *tc = ((UILabel *)v).textColor;
        extra = [extra stringByAppendingFormat:@" tc=%@", TEColorSignature(tc)];
    }
    NSMutableString *pad = [NSMutableString string];
    for (NSInteger i = 0; i < depth; i++) [pad appendString:@"  "];
    TEDiagLog(@"V %@%@ f=(%.0f,%.0f,%.0f,%.0f) h=%d a=%.2f%@%@",
              pad, cls, r.origin.x, r.origin.y, r.size.width, r.size.height,
              v.hidden ? 1 : 0, v.alpha, v.clipsToBounds ? @" clip" : @"", extra);
    for (UIView *sub in v.subviews) {
        if (*budget <= 0) break;
        TEDiagDumpView(sub, depth + 1, maxDepth, budget);
    }
}

static void TEDiagSearchStatusViews(UIView *v, NSString *path, NSInteger depth,
                                    NSInteger *budget, NSString *winName, NSInteger *hits) {
    if (!v || depth > 14 || !budget || *budget <= 0 || !hits || *hits >= 160) return;
    (*budget)--;
    NSString *cls = NSStringFromClass([v class]) ?: @"?";
    NSString *cur = (path && path.length) ? [path stringByAppendingFormat:@"/%@", cls] : cls;
    BOOL match = ([cls rangeOfString:@"StatusBar"].location != NSNotFound) ||
                 ([cls rangeOfString:@"BatteryView"].location != NSNotFound) ||
                 ([cls rangeOfString:@"WifiSignal"].location != NSNotFound) ||
                 ([cls rangeOfString:@"CellularSignal"].location != NSNotFound) ||
                 ([cls rangeOfString:@"CCUIStatus"].location != NSNotFound);
    if (match) {
        (*hits)++;
        CGRect r = [v convertRect:v.bounds toView:nil];
        id t = TEViewTextValue(v);
        NSString *txt = @"";
        if ([t isKindOfClass:[NSString class]] && [(NSString *)t length] > 0 && [(NSString *)t length] < 24) {
            txt = [NSString stringWithFormat:@" text=%@", [(NSString *)t stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"]];
        }
        TEDiagLog(@"HIT [%@] %@ f=(%.0f,%.0f,%.0f,%.0f) h=%d a=%.2f%@",
                  winName ?: @"?", cur, r.origin.x, r.origin.y, r.size.width, r.size.height,
                  v.hidden ? 1 : 0, v.alpha, txt);
    }
    for (UIView *sub in v.subviews) {
        if (*budget <= 0 || *hits >= 160) break;
        TEDiagSearchStatusViews(sub, cur, depth + 1, budget, winName, hits);
    }
}

static void TEDiagDumpStatusBarTree(NSString *tag) {
    TEDiagLog(@"=== TREE %@ ===", tag ?: @"");
    NSArray<UIWindow *> *wins = TEAllWindowsIncludingScenes();
    TEDiagLog(@"windows=%lu", (unsigned long)wins.count);
    NSInteger totalHits = 0;
    for (UIWindow *w in wins) {
        if (!w) continue;
        NSString *wc = NSStringFromClass([w class]) ?: @"?";
        NSInteger searchBudget = 2500;
        for (UIView *sub in w.subviews) {
            if (searchBudget <= 0 || totalHits >= 160) break;
            TEDiagSearchStatusViews(sub, wc, 1, &searchBudget, wc, &totalHits);
        }
    }
    for (UIWindow *w in wins) {
        if (!w) continue;
        NSString *wc = NSStringFromClass([w class]) ?: @"?";
        BOOL interesting = ([wc rangeOfString:@"StatusBar"].location != NSNotFound) ||
                           ([wc rangeOfString:@"SceneLayout"].location != NSNotFound) ||
                           (w.windowLevel >= 900.0);
        CGRect wr = [w convertRect:w.bounds toWindow:nil];
        UIColor *bg = w.backgroundColor;
        TEDiagLog(@"WIN %@%@ lvl=%.1f f=(%.0f,%.0f,%.0f,%.0f) h=%d a=%.2f scene=%d bg=%@",
                  interesting ? @"* " : @"", wc, w.windowLevel,
                  wr.origin.x, wr.origin.y, wr.size.width, wr.size.height,
                  w.hidden ? 1 : 0, w.alpha, w.windowScene ? 1 : 0, bg ?: @"nil");
        if (!interesting) continue;
        NSInteger budget = ([wc rangeOfString:@"SceneLayout"].location != NSNotFound) ? 160 : 220;
        NSInteger maxDepth = ([wc rangeOfString:@"SceneLayout"].location != NSNotFound) ? 11 : 7;
        for (UIView *sub in w.subviews) {
            if (budget <= 0) break;
            TEDiagDumpView(sub, 1, maxDepth, &budget);
        }
    }
    // v2.7.18 TEMP DIAG: 顶部状态栏区域可见视图扫描
    gTETopDiagCount = 0;
    TEDiagLog(@"=== TOPSCAN start ===");
    for (UIWindow *w in wins) {
        if (!w) continue;
        if (w.hidden || w.alpha <= 0.01 || w.layer.hidden || w.layer.opacity <= 0.01) continue;
        NSString *wc = NSStringFromClass([w class]) ?: @"?";
        for (UIView *sub in w.subviews) TEDiagSearchTopArea(sub, wc, 1);
    }
    TEDiagLog(@"=== TOPSCAN end count=%ld ===", (long)gTETopDiagCount);
    BOOL mHidden = NO;
    CGRect mFrame = CGRectZero;
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if ([sc isKindOfClass:[UIWindowScene class]]) {
            UIStatusBarManager *m = ((UIWindowScene *)sc).statusBarManager;
            if (m) { mHidden = m.isStatusBarHidden; mFrame = m.statusBarFrame; break; }
        }
    }
    TEDiagLog(@"MGR hidden=%d frame=(%.0f,%.0f,%.0f,%.0f)", mHidden ? 1 : 0,
              mFrame.origin.x, mFrame.origin.y, mFrame.size.width, mFrame.size.height);
    id sbmgr = TESBStatusBarManagerInstance2();
    SEL hiddenSel = NSSelectorFromString(@"isFrontmostStatusBarHidden");
    if (sbmgr && [sbmgr respondsToSelector:hiddenSel]) {
        BOOL h = ((BOOL (*)(id, SEL))objc_msgSend)(sbmgr, hiddenSel);
        TEDiagLog(@"SBMGR frontHidden=%d", h ? 1 : 0);
    }
    TEDiagFlush();
}

static void TEDiagStateCheck(void) {
    static NSString *sLastKey = nil;
    BOOL mHidden = NO;
    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
        if ([sc isKindOfClass:[UIWindowScene class]]) {
            UIStatusBarManager *m = ((UIWindowScene *)sc).statusBarManager;
            if (m) { mHidden = m.isStatusBarHidden; break; }
        }
    }
    BOOL frontHidden = NO;
    id sbmgr = TESBStatusBarManagerInstance2();
    SEL hiddenSel = NSSelectorFromString(@"isFrontmostStatusBarHidden");
    if (sbmgr && [sbmgr respondsToSelector:hiddenSel]) {
        frontHidden = ((BOOL (*)(id, SEL))objc_msgSend)(sbmgr, hiddenSel);
    }
    BOOL cover = TEOverlayCoverSheetPresented();
    BOOL cc = TEControlCenterPresented();
    BOOL tvVis = gTEStatusBarTimeView ? TEViewVisibleForStatusBar(gTEStatusBarTimeView) : NO;
    NSString *key = [NSString stringWithFormat:@"m%d f%d c%d cc%d tv%d", mHidden, frontHidden, cover, cc, tvVis];
    if (!sLastKey || ![key isEqualToString:sLastKey]) {
        TEDiagLog(@"STATE %@", key);
        [sLastKey release];
        sLastKey = [key copy];
        TEDiagFlush();
    }
}

static void TEDiagTraceModernTick(void) {
    return; // v2.7.35 DIAG: 停用 TRACE 洪泛，避免冲掉诊断缓冲
    static CFAbsoluteTime sTraceUntil = 0.0;
    static int sLastCc = -1;
    static UIView *sLastHost = nil;
    static int sTraceTick = 0;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    int cc = TEControlCenterPresented() ? 1 : 0;
    if (cc != sLastCc) { sLastCc = cc; sTraceUntil = now + 3.0; sTraceTick = 0; }
    UIView *cv = gTEOverlayContentView;
    UIView *sv = cv ? cv.superview : nil;
    if (gTEOverlayHostView != sLastHost) { sLastHost = gTEOverlayHostView; sTraceUntil = now + 3.0; }
    if (now > sTraceUntil || !cv) return;
    sTraceTick++;

    NSMutableString *info = [NSMutableString string];
    NSArray *allWins = TEAllWindowsIncludingScenes();
    [info appendFormat:@" wins=%lu", (unsigned long)allWins.count];
    for (UIWindow *w in allWins) {
        if (!w) continue;
        NSMutableArray *q = [NSMutableArray arrayWithObject:w];
        NSUInteger head = 0;
        int mc = 0;
        while (head < q.count && head < 40000) {
            UIView *v = (UIView *)[q objectAtIndex:head];
            head++;
            NSString *cls = NSStringFromClass([v class]) ?: @"";
            if ([cls rangeOfString:@"UIStatusBar_Modern"].location != NSNotFound) {
                mc++;
                if (mc <= 4) {
                    CALayer *pl = v.layer.presentationLayer ?: v.layer;
                    BOOL hasCv = NO;
                    for (UIView *x = cv; x; x = x.superview) if (x == v) { hasCv = YES; break; }
                    CGRect fr = [v convertRect:v.bounds toView:nil];
                    [info appendFormat:@" M[win=%@ wl=%.0f wa=%.2f ptr=%p a=%.2f plo=%.2f h=%d f=(%.0f,%.0f,%.0f,%.0f) cv=%d]",
                     NSStringFromClass([w class]) ?: @"?", w.windowLevel, w.alpha, (__bridge void *)v,
                     v.alpha, pl.opacity, v.hidden ? 1 : 0, fr.origin.x, fr.origin.y, fr.size.width, fr.size.height, hasCv ? 1 : 0];
                }
            }
            for (UIView *s in v.subviews) [q addObject:s];
        }
    }
    NSMutableString *chain = [NSMutableString string];
    UIView *a = cv;
    for (int d = 0; a && d < 14; d++) {
        CALayer *l = a.layer;
        CALayer *pl = l.presentationLayer ?: l;
        [chain appendFormat:@" %@:a=%.2f,pl=%.2f,h=%d,lo=%.2f", NSStringFromClass([a class]) ?: @"?", a.alpha, pl.opacity, a.hidden ? 1 : 0, l.opacity];
        if ([a isKindOfClass:[UIWindow class]]) break;
        a = a.superview;
    }
    NSString *batInfo = @"bat=nil";
    if (sv) {
        NSMutableArray *bq = [NSMutableArray arrayWithObject:sv];
        NSUInteger bh = 0;
        while (bh < bq.count && bh < 5000) {
            UIView *v = (UIView *)[bq objectAtIndex:bh];
            bh++;
            NSString *cls = NSStringFromClass([v class]) ?: @"";
            if ([cls rangeOfString:@"BatteryView"].location != NSNotFound) {
                CALayer *bl = v.layer;
                CALayer *bpl = bl.presentationLayer ?: bl;
                batInfo = [NSString stringWithFormat:@"bat=%@:a=%.2f,pl=%.2f,bh=%d,blo=%.2f", cls, v.alpha, bpl.opacity, v.hidden ? 1 : 0, bl.opacity];
                break;
            }
            for (UIView *s in v.subviews) [bq addObject:s];
        }
    }
    TEDiagLog(@"TRACE t=%.2f cc=%d cvh=%d cvwin=%d same=%d %@ %@%@", now, cc, cv.hidden ? 1 : 0, cv.window ? 1 : 0, (sv && sv == gTEOverlayHostView) ? 1 : 0, batInfo, info, chain);
    if ((sTraceTick % 2) == 0) TEDiagFlush();
}

static BOOL gTESuppressSwitcherModernAlpha = NO;

static void TESBDiagSetAlphaHook(id self, SEL _cmd, CGFloat alpha) {
    if (gTESuppressSwitcherModernAlpha && alpha < 0.999) {
        NSString *vcls = NSStringFromClass([self class]) ?: @"";
        if ([vcls rangeOfString:@"UIStatusBar_Modern"].location != NSNotFound) {
            UIWindow *vw = ((UIView *)self).window;
            NSString *vwc = vw ? (NSStringFromClass([vw class]) ?: @"") : @"";
            if ([vwc rangeOfString:@"ControlCenter"].location == NSNotFound && [vwc rangeOfString:@"CCUI"].location == NSNotFound) {
                alpha = 1.0;
            }
        }
    }
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, CGFloat))orig)(self, _cmd, alpha);
}


static void TEDiagDumpModernChain(UIView *modern, NSString *tag) {
    if (!modern) { TEDiagLog(@"CCCHAIN %@ modern=nil", tag); return; }
    NSMutableString *s = [NSMutableString string];
    int depth = 0;
    for (UIView *cur = modern; cur && depth < 22; cur = cur.superview, depth++) {
        [s appendFormat:@"%@(a=%.2f,lo=%.2f,h=%d)", NSStringFromClass([cur class]) ?: @"?", cur.alpha, cur.layer.opacity, cur.hidden ? 1 : 0];
        if ([cur isKindOfClass:[UIWindow class]]) {
            UIWindow *w = (UIWindow *)cur;
            [s appendFormat:@"[win h=%d a=%.2f wl=%.0f]", w.hidden ? 1 : 0, w.alpha, w.windowLevel];
            break;
        }
        [s appendString:@" < "];
    }
    TEDiagLog(@"CCCHAIN %@ %@", tag, s);
    TEDiagFlush();
}

static void TEDiagCoverTick(void) {
    static int sLastCov = -1, sLastCC = -1;
    int cov = TEOverlayCoverSheetPresented() ? 1 : 0;
    int cc = TEControlCenterPresented() ? 1 : 0;
    if (cov == sLastCov && cc == sLastCC) return;
    sLastCov = cov; sLastCC = cc;
    NSMutableString *s = [NSMutableString string];
    int n = 0;
    for (UIWindow *w in TEAllWindowsIncludingScenes()) {
        if (!w || w.hidden || w.alpha <= 0.01) continue;
        [s appendFormat:@"%@(wl=%.0f,a=%.2f) ", NSStringFromClass([w class]) ?: @"?", w.windowLevel, w.alpha];
        if (++n >= 16) break;
    }
    TEDiagLog(@"COVT cov=%d cc=%d vis=[%@]", cov, cc, s);
    TEDiagFlush();
}

static UIView *TEFindModernInWindow(UIWindow *win) {
    if (!win) return nil;
    NSMutableArray *q = [NSMutableArray arrayWithObject:win];
    NSUInteger h = 0;
    while (h < q.count && h < 40000) {
        UIView *v = (UIView *)[q objectAtIndex:h];
        h++;
        if ([NSStringFromClass([v class]) rangeOfString:@"UIStatusBar_Modern"].location != NSNotFound) return v;
        for (UIView *sub in v.subviews) [q addObject:sub];
    }
    return nil;
}

static void TEForceSwitcherStatusBarVisibleDuringCC(void) {
    int ccNow = TEControlCenterPresented() ? 1 : 0;
    static int sLastCcSeen = -1;
    if (!ccNow) {
        if (sLastCcSeen == 1) { sLastCcSeen = 0; }
        gTESuppressSwitcherModernAlpha = NO;
        return;
    }
    gTESuppressSwitcherModernAlpha = YES;
    static UIView *sForceModern = nil;
    if (sForceModern && !sForceModern.window) sForceModern = nil;
    if (!sForceModern) {
        UIWindow *swWin = nil;
        for (UIWindow *w in TEAllWindowsIncludingScenes()) {
            NSString *wc = NSStringFromClass([w class]) ?: @"";
            if ([wc rangeOfString:@"SwitcherWindow"].location != NSNotFound) { swWin = w; break; }
        }
        if (swWin) {
        NSMutableArray *q = [NSMutableArray arrayWithObject:swWin];
        NSUInteger h = 0;
        while (h < q.count && h < 40000) {
            UIView *v = (UIView *)[q objectAtIndex:h];
            h++;
            if ([NSStringFromClass([v class]) rangeOfString:@"UIStatusBar_Modern"].location != NSNotFound) { sForceModern = v; break; }
            for (UIView *sub in v.subviews) [q addObject:sub];
        }
        }
    }
    if (sLastCcSeen != 1) {
        sLastCcSeen = 1;
        TEDiagDumpModernChain(sForceModern, @"ccEnter");
    }
    // v2.7.47: 同时保住 UIStatusBarWindow 那套 modern（桌面/主屏状态栏），控制中心返回桌面时也能同步恢复
    static UIView *sForceModernSB = nil;
    if (sForceModernSB && !sForceModernSB.window) sForceModernSB = nil;
    if (!sForceModernSB) {
        for (UIWindow *w in TEAllWindowsIncludingScenes()) {
            NSString *wc = NSStringFromClass([w class]) ?: @"";
            if ([wc rangeOfString:@"StatusBarWindow"].location != NSNotFound) { sForceModernSB = TEFindModernInWindow(w); break; }
        }
    }
    UIWindow *teFmWin = sForceModern ? sForceModern.window : nil;
    BOOL teAppCc = (sForceModern && teFmWin && !teFmWin.hidden && teFmWin.alpha > 0.01); // v2.7.52: 仅当 Switcher 窗口真可见（App 内）才动它
    if (teAppCc && sForceModern.alpha < 0.999) {
        [UIView performWithoutAnimation:^{
            sForceModern.alpha = 1.0;
        }];
    }
    if (!teAppCc && sForceModernSB && (sForceModernSB.alpha < 0.999 || sForceModernSB.hidden || sForceModernSB.layer.opacity < 0.99)) {
        [UIView performWithoutAnimation:^{
            sForceModernSB.alpha = 1.0;
            sForceModernSB.hidden = NO;
            sForceModernSB.layer.opacity = 1.0f;
        }];
    }
}



// v2.7.56: 通知中心自己的状态栏里常驻一份内容镜像（随 CoverSheet 窗口存在而存在，整段通知中心期间不移除、不重建）：
//  - 下拉途中系统显示 CoverSheet 自己那套状态栏 → 镜像跟着滑下来；
//  - 完全展开后系统把 UIStatusBarWindow 那套提到上层（主视图在里面，实时更新）→ 镜像虽被盖住但保留，
//    这样上拉一点点又取消时，顶层随时切回 CoverSheet 那套也不会出现空档/闪烁；
//  - 只在「文字/显隐/颜色」真的变化时重绘（约 1 次/秒），静态时零开销。
static void TERefreshCoverMirror(void) {
    UIWindow *coverWin = nil;
    for (UIWindow *w in TEAllWindowsIncludingScenes()) {
        if (!w) continue;
        NSString *wc = NSStringFromClass([w class]) ?: @"";
        if ([wc rangeOfString:@"CoverSheet"].location != NSNotFound) {
            if (!coverWin && !w.hidden && w.alpha > 0.01 && w.bounds.size.width > 20.0 && w.bounds.size.height > 20.0) coverWin = w;
        }
    }
    static BOOL sCoverMirrorWasFullyOpen = NO;
    BOOL active = (coverWin != nil && !TEIsLocked() && gTEOverlayContentView != nil && gTEOverlayContentView.subviews.count > 0);
    if (!active) {
        sCoverMirrorWasFullyOpen = NO;
        if (gTECoverMirrorView) {
            [gTECoverMirrorView removeFromSuperview];
            gTECoverMirrorView = nil;
        }
        if (gTEStatusWinMirrorView) {
            [gTEStatusWinMirrorView removeFromSuperview];
            gTEStatusWinMirrorView = nil;
        }
        return;
    }
    // v2.7.79: 通知中心完全展开后开始收起时，App 自己的状态栏已经恢复；
    // 立即隐藏 CoverSheet 里的白色镜像，避免收起动画中先闪一下白字再变回 App 的黑色。
    BOOL appStatusVisible = TEAppStatusBarVisibleNow();
    if (!appStatusVisible) {
        sCoverMirrorWasFullyOpen = YES;
    } else if (sCoverMirrorWasFullyOpen) {
        if (gTECoverMirrorView) gTECoverMirrorView.hidden = YES;
        if (gTEStatusWinMirrorView) gTEStatusWinMirrorView.hidden = YES;
        return;
    }
    UIView *modern = TEFindModernInWindow(coverWin);
    if (!modern) return;
    UIView *host = TEOverlayHostFromStatusBarModern(modern);
    if (!host) host = modern;
    if (!gTECoverMirrorView) {
        gTECoverMirrorView = [[UIImageView alloc] initWithFrame:CGRectZero];
        gTECoverMirrorView.backgroundColor = [UIColor clearColor];
        gTECoverMirrorView.userInteractionEnabled = NO;
        gTECoverMirrorView.contentMode = UIViewContentModeScaleToFill;
    }
    if (gTECoverMirrorView.superview != host) {
        [gTECoverMirrorView removeFromSuperview];
        gTECoverMirrorView.frame = CGRectMake(0.0, 0.0, host.bounds.size.width, host.bounds.size.height);
        gTECoverMirrorView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [host addSubview:gTECoverMirrorView];
    }
    if (host.subviews.lastObject != gTECoverMirrorView) [host bringSubviewToFront:gTECoverMirrorView];
    gTECoverMirrorView.hidden = NO;

    // v2.8.1: 在 UIStatusBarWindow 的状态栏上也预挂一份镜像。
    // 通知中心完全展开时系统切到这套顶层状态栏；镜像已经在上面，不会出现主内容还没搬过来的一帧空档。
    UIWindow *sbStatusWin = nil;
    for (UIWindow *w in TEAllWindowsIncludingScenes()) {
        if (!w) continue;
        NSString *wc = NSStringFromClass([w class]) ?: @"";
        if ([wc rangeOfString:@"StatusBarWindow"].location != NSNotFound) { sbStatusWin = w; break; }
    }
    UIView *topHost = nil;
    if (sbStatusWin) {
        UIView *topModern = TEFindModernInWindow(sbStatusWin);
        if (topModern) topHost = TEOverlayHostFromStatusBarModern(topModern) ?: topModern;
    }
    BOOL mainOnTopHost = (topHost && gTEOverlayContentView && [gTEOverlayContentView isDescendantOfView:topHost]);
    if (topHost && !mainOnTopHost) {
        if (!gTEStatusWinMirrorView) {
            gTEStatusWinMirrorView = [[UIImageView alloc] initWithFrame:CGRectZero];
            gTEStatusWinMirrorView.backgroundColor = [UIColor clearColor];
            gTEStatusWinMirrorView.userInteractionEnabled = NO;
            gTEStatusWinMirrorView.contentMode = UIViewContentModeScaleToFill;
        }
        if (gTEStatusWinMirrorView.superview != topHost) {
            [gTEStatusWinMirrorView removeFromSuperview];
            gTEStatusWinMirrorView.frame = CGRectMake(0.0, 0.0, topHost.bounds.size.width, topHost.bounds.size.height);
            gTEStatusWinMirrorView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [topHost addSubview:gTEStatusWinMirrorView];
        }
        if (topHost.subviews.lastObject != gTEStatusWinMirrorView) [topHost bringSubviewToFront:gTEStatusWinMirrorView];
        gTEStatusWinMirrorView.hidden = NO;
    } else if (gTEStatusWinMirrorView) {
        gTEStatusWinMirrorView.hidden = YES;
    }

    UIColor *mColor = nil, *mShadow = nil;
    CGSize mOff = CGSizeZero;
    TEOverlayCurrentStyle(&mColor, &mShadow, &mOff);
    NSString *key = [NSString stringWithFormat:@"%@|%@|%@|%@|%@|%@|%@|%d%d%d%d|%@|%@|%d",
                     gTENetOverlayLabel.text ?: @"",
                     gTEBatteryOverlayLabel.text ?: @"",
                     gTEChargeOverlayLabel.text ?: @"",
                     gTETimeBigLabel.text ?: @"",
                     gTETimeWeekLabel.text ?: @"",
                     gTETimeDateLabel.text ?: @"",
                     gTETimeLunarLabel.text ?: @"",
                     gTENetOverlayLabel.hidden ? 1 : 0,
                     gTEBatteryOverlayLabel.hidden ? 1 : 0,
                     gTEChargeOverlayLabel.hidden ? 1 : 0,
                     gTETimeOverlayContainer.hidden ? 1 : 0,
                     mColor ? [mColor description] : @"nil",
                     gTEBatteryPercentLabel.text ?: @"",
                     gTEBatteryPercentLabel.hidden ? 1 : 0];
    static NSString *sLastMirrorKey = nil;
    BOOL needRender = (!gTECoverMirrorView.image || !sLastMirrorKey || ![key isEqualToString:sLastMirrorKey]);
    if (needRender) {
        // 镜像始终按白色渲染（通知中心模糊背景上用白字），渲染完恢复主视图当前颜色
        for (UILabel *ml in @[gTENetOverlayLabel ?: (id)[NSNull null], gTEBatteryOverlayLabel ?: (id)[NSNull null], gTEChargeOverlayLabel ?: (id)[NSNull null], gTETimeBigLabel ?: (id)[NSNull null], gTETimeWeekLabel ?: (id)[NSNull null], gTETimeDateLabel ?: (id)[NSNull null], gTETimeLunarLabel ?: (id)[NSNull null]]) { if ([ml isKindOfClass:[UILabel class]]) TEApplyOverlayLabelStyle((UILabel *)ml, [UIColor whiteColor], nil, CGSizeZero); }
        if (gTEBatteryPercentLabel) TEApplyOverlayLabelStyle(gTEBatteryPercentLabel, TEContrastColorForOverlay([UIColor whiteColor]), nil, CGSizeZero);
        if (gTESysIconBarView) TESysIconRenderBar([UIColor whiteColor]);
        [sLastMirrorKey release];
        sLastMirrorKey = [key copy];
        UIView *cv = gTEOverlayContentView;
        if (cv.bounds.size.width > 1.0 && cv.bounds.size.height > 1.0) {
            BOOL wasHidden = cv.hidden;
            cv.hidden = NO;
            UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
            fmt.opaque = NO;
            UIGraphicsImageRenderer *ren = [[UIGraphicsImageRenderer alloc] initWithSize:cv.bounds.size format:fmt];
            UIImage *img = [ren imageWithActions:^(UIGraphicsImageRendererContext *rc) {
                [cv.layer renderInContext:rc.CGContext];
            }];
            cv.hidden = wasHidden;
            gTECoverMirrorView.image = img;
            if (gTEStatusWinMirrorView) gTEStatusWinMirrorView.image = img;
            for (UILabel *ml in @[gTENetOverlayLabel ?: (id)[NSNull null], gTEBatteryOverlayLabel ?: (id)[NSNull null], gTEChargeOverlayLabel ?: (id)[NSNull null], gTETimeBigLabel ?: (id)[NSNull null], gTETimeWeekLabel ?: (id)[NSNull null], gTETimeDateLabel ?: (id)[NSNull null], gTETimeLunarLabel ?: (id)[NSNull null]]) { if ([ml isKindOfClass:[UILabel class]]) TEApplyOverlayLabelStyle((UILabel *)ml, mColor, mShadow, mOff); }
            if (gTEBatteryPercentLabel) TEApplyOverlayLabelStyle(gTEBatteryPercentLabel, TEContrastColorForOverlay(mColor), nil, CGSizeZero);
            if (gTESysIconBarView) TESysIconRenderBar(mColor ?: [UIColor whiteColor]);
        }
    } else if (gTEStatusWinMirrorView) {
        gTEStatusWinMirrorView.image = gTECoverMirrorView.image;
    }
}
static void TECheckStatusBarChange(void) {
    TEHideCarrierStringViewsIfNeeded();
    TEDiagCoverTick();
    TEForceSwitcherStatusBarVisibleDuringCC();
    TEDiagStateCheck();
    BOOL prevCover = gTECurrentCover;
    TEUpdateStatusBarTimeState();

    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    static CFAbsoluteTime sLastNativeScan = 0.0;
    if (now - sLastNativeScan > 0.5 || gTECurrentCover != prevCover) {
        sLastNativeScan = now;
        if (gTETimeFeatureEnabled) TEScanNativeClockViews();
    }
    TEApplyNativeClockHiding(gTETimeFeatureEnabled);
    TERefreshOverlayVisibilityAndStyle();
    TERefreshCoverMirror();
    TEDiagTraceModernTick();

    NSString *sig = TECurrentSBSignature();
    if (gTELastAppliedSBSig && [sig isEqualToString:gTELastAppliedSBSig]) return;
    TEOverlayTick();
}

static void TEOverlayTick(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kTEPrefsDomain);
    TEMigrateOverlayPrefsIfNeeded();
    TEReloadOverlayFeatureFlags();
    TESysIconSyncPrefs();
    TEEnsureOverlayContentAndHost();
    TEUpdateStatusBarTimeState();

    if (gTENetFeatureEnabled) {
        TEUpdateNetworkSpeedSample();
    } else {
        gTENetIfStateCount = 0;
        gTENetLastSampleTime = 0.0;
        gTENetUpBytesPerSec = 0.0;
        gTENetDownBytesPerSec = 0.0;
    }

    BOOL needBattery = gTEBatteryFeatureEnabled || gTEChargeFeatureEnabled || gTEBatteryPercentEnabled;
    TEBatteryMetrics metrics;
    memset(&metrics, 0, sizeof(metrics));
    if (needBattery) metrics = TEGetBatteryMetrics();

    if (gTETimeFeatureEnabled) TEScanNativeClockViews();
    TEApplyNativeClockHiding(gTETimeFeatureEnabled);

    TEUpdateAllOverlayLabels(metrics);
    TECommitStatusBarSignature();
}

static BOOL TEViewIsInOurHostWindow(id v) {
    // v2.7.44: 还原为「只要不是控制中心窗口里的时钟就拦截」；窗口为 nil（视图刚创建、还没挂进窗口）时保持提前拦截，
    // 避免切 App/控制中心关闭瞬间原生时间闪出与我们文字重叠；控制中心窗口自己那套状态栏时钟不碰。
    UIView *uv = (UIView *)v;
    UIWindow *vw = uv.window;
    if (!vw) return YES;
    NSString *vwc = NSStringFromClass([vw class]) ?: @"";
    if ([vwc rangeOfString:@"ControlCenter"].location != NSNotFound || [vwc rangeOfString:@"CCUI"].location != NSNotFound) return NO;
    return YES;
}

static void TEForceNativeClockHiddenIfNeeded(id self) {
    if (!self || !gTETimeFeatureEnabled) return;
    id t = TEViewTextValue(self);
    if (![t isKindOfClass:[NSString class]]) return;
    if (!TETextLooksLikeStatusBarClock(t)) return;
    if (!TEViewIsInOurHostWindow(self)) return;
    TENativeClockEntryForView(self, YES);
    SEL setC = NSSelectorFromString(@"setTextColor:");
    if ([self respondsToSelector:setC]) {
        ((void (*)(id, SEL, id))objc_msgSend)(self, setC, [UIColor clearColor]);
    }
    SEL setSC = NSSelectorFromString(@"setShadowColor:");
    if ([self respondsToSelector:setSC]) {
        ((void (*)(id, SEL, id))objc_msgSend)(self, setSC, [UIColor clearColor]);
    }
}

// 原生状态栏时钟文本视图的颜色/文本 setter：系统每次更新样式都会立刻被拦下并保持透明，
// 避免“扫描间隔内原生时间闪一下”以及控制中心关闭时原生时间先出现。
static void TEStatusBarStringSetTextColorHook(id self, SEL _cmd, id color) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (!orig) return;
    if (gTETimeFeatureEnabled) {
        id t = TEViewTextValue(self);
        if ([t isKindOfClass:[NSString class]] && TETextLooksLikeStatusBarClock(t)) {
            if (!TEViewIsInOurHostWindow(self)) { ((void (*)(id, SEL, id))orig)(self, _cmd, color); return; }
            TENativeClockEntryForView(self, YES);
            ((void (*)(id, SEL, id))orig)(self, _cmd, [UIColor clearColor]);
            return;
        }
    }
    ((void (*)(id, SEL, id))orig)(self, _cmd, color);
}

static void TEStatusBarStringSetTextHook(id self, SEL _cmd, id text) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, text);
    TEForceNativeClockHiddenIfNeeded(self);
}

static void TEStatusBarStringSetAttributedTextHook(id self, SEL _cmd, id text) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, text);
    TEForceNativeClockHiddenIfNeeded(self);
}

static void TEStatusBarStringApplyStyleHook(id self, SEL _cmd, id attrs) {
    IMP orig = TEOriginalIMPFor(self, _cmd);
    if (orig) ((void (*)(id, SEL, id))orig)(self, _cmd, attrs);
    TEForceNativeClockHiddenIfNeeded(self);
}

static void TEInstallStatusBarStringHooks(void) {
    int count = objc_getClassList(NULL, 0);
    if (count <= 0) return;
    Class *classes = (Class *)malloc((size_t)count * sizeof(Class));
    if (!classes) return;
    count = objc_getClassList(classes, count);
    for (int i = 0; i < count; i++) {
        Class cls = classes[i];
        if (!cls) continue;
        const char *cname = class_getName(cls);
        if (!cname) continue;
        NSString *name = [NSString stringWithUTF8String:cname];
        if (!name) continue;
        if ([name rangeOfString:@"StatusBarString"].location == NSNotFound &&
            [name rangeOfString:@"StatusBarTimeItemView"].location == NSNotFound &&
            [name rangeOfString:@"StatusBarTimeView"].location == NSNotFound) continue;
        SEL setC = NSSelectorFromString(@"setTextColor:");
        SEL setT = NSSelectorFromString(@"setText:");
        SEL setA = NSSelectorFromString(@"setAttributedText:");
        SEL applyS = NSSelectorFromString(@"applyStyleAttributes:");
        if (class_getInstanceMethod(cls, setC)) TEHookMethodOnClass(cls, setC, (IMP)TEStatusBarStringSetTextColorHook);
        if (class_getInstanceMethod(cls, setT)) TEHookMethodOnClass(cls, setT, (IMP)TEStatusBarStringSetTextHook);
        if (class_getInstanceMethod(cls, setA)) TEHookMethodOnClass(cls, setA, (IMP)TEStatusBarStringSetAttributedTextHook);
        if (class_getInstanceMethod(cls, applyS)) TEHookMethodOnClass(cls, applyS, (IMP)TEStatusBarStringApplyStyleHook);
    }
    free(classes);
}

static void TEInstallStatusOverlayHooks(void) {
    // 状态栏自定义内容以内嵌子视图挂到主状态栏 _UIStatusBarForegroundView，
    // 由系统根视图 alpha 统一控制隐藏/恢复；这里只保留原生时钟隐藏所需的 setter hook。
    TEInstallStatusBarStringHooks();
    TEInstallSystemIconHooks();
    // v2.7.34 TEMP DIAG: Switcher 状态栏 alpha/hidden 调用栈
    // v2.7.40: 只保留 UIStatusBar_Modern setAlpha:（控制中心期间抑制隐藏）；其余诊断 hook 已移除
    TEHookClassSelector("UIStatusBar_Modern", "setAlpha:", (IMP)TESBDiagSetAlphaHook);
}

static void TEStartStatusOverlayServices(void) {
    if (gTEOverlayServicesStarted) return;
    gTEOverlayServicesStarted = YES;

    static int sPrefsChangedToken = 0;
    notify_register_dispatch("com.chinapost.toneenhance.prefsChanged", &sPrefsChangedToken,
                             dispatch_get_main_queue(), ^(int token) {
        (void)token;
        CFPreferencesAppSynchronize((__bridge CFStringRef)kTEPrefsDomain);
        TEMigrateOverlayPrefsIfNeeded();
        TEReloadOverlayFeatureFlags();
        TEOverlayTick();
    });

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        TEEnsureOverlayContentAndHost();
        TEUpdateStatusBarTimeState();
        TEReloadOverlayFeatureFlags();
        if (gTEStatusCheckTimer) return;
        gTEStatusCheckTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        if (!gTEStatusCheckTimer) return;
        dispatch_source_set_timer(gTEStatusCheckTimer,
                                  dispatch_time(DISPATCH_TIME_NOW, 0),
                                  (uint64_t)(0.05 * NSEC_PER_SEC),
                                  (uint64_t)(0.01 * NSEC_PER_SEC));
        dispatch_source_set_event_handler(gTEStatusCheckTimer, ^{
            TECheckStatusBarChange();
        });
        dispatch_resume(gTEStatusCheckTimer);
        TECheckStatusBarChange();
    });

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        TEDiagDumpStatusBarTree(@"startup2s");
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        TEOverlayTick();
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.55 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        TEOverlayTick();
    });

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        gTESysIconRingerQueryReady = YES;
        TESysIconSyncPrefs();
        TERefreshOverlayVisibilityAndStyle();
    });

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (gTEOverlayTimer) return;
        gTEOverlayTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        if (!gTEOverlayTimer) return;
        dispatch_source_set_timer(gTEOverlayTimer,
                                  dispatch_time(DISPATCH_TIME_NOW, 0),
                                  (uint64_t)(1.0 * NSEC_PER_SEC),
                                  (uint64_t)(0.1 * NSEC_PER_SEC));
        dispatch_source_set_event_handler(gTEOverlayTimer, ^{
            TEOverlayTick();
        });
        dispatch_resume(gTEOverlayTimer);
        TEOverlayTick();
    });
}


#pragma mark - 入口

static void TERegisterRespringListener(void) {
    static BOOL registered = NO;
    if (registered) return;
    registered = YES;
    static int sRespringToken = 0;
    notify_register_dispatch(kTERespingNotificationName, &sRespringToken, dispatch_get_main_queue(), ^(int token) {
        (void)token;
        // SpringBoard 退出后由 launchd 立即重新拉起，等同于注销 SpringBoard
        _exit(0);
    });
}

// ===== v2.7.14 TEMP DIAG: 在 App 进程内检查状态栏视图是否由 App 自己渲染 =====
static void TEDiagWalkForStatus(UIView *v, NSString *path, NSInteger depth, NSMutableString *out) {
    if (!v || depth > 30) return;
    NSString *cls = NSStringFromClass([v class]) ?: @"?";
    NSString *cur = [path stringByAppendingFormat:@"/%@", cls];
    if ([cls rangeOfString:@"StatusBar"].location != NSNotFound) {
        CGRect r = [v convertRect:v.bounds toView:nil];
        [out appendFormat:@"\nPH VIEW %@ f=(%.0f,%.0f,%.0f,%.0f) h=%d a=%.2f lh=%d lo=%.2f sub=%lu",
         cur, r.origin.x, r.origin.y, r.size.width, r.size.height,
         v.hidden ? 1 : 0, v.alpha, v.layer.hidden ? 1 : 0, v.layer.opacity, (unsigned long)v.subviews.count];
    }
    for (UIView *s in v.subviews) TEDiagWalkForStatus(s, cur, depth + 1, out);
}

static void TEDiagPhotosAppProcess(void) {
    NSMutableString *out = [NSMutableString string];
    [out appendFormat:@"PHOTODIAG start pid=%d bid=%@", getpid(), [NSBundle mainBundle].bundleIdentifier ?: @"?"];
    NSArray *wins = TEAllWindowsIncludingScenes();
    [out appendFormat:@"\nPH windows=%lu", (unsigned long)wins.count];
    for (UIWindow *w in wins) {
        NSString *wc = NSStringFromClass([w class]) ?: @"?";
        [out appendFormat:@"\nPH WIN %@ lvl=%.1f h=%d a=%.2f lh=%d lo=%.2f f=(%.0f,%.0f,%.0f,%.0f) scene=%d",
         wc, w.windowLevel, w.hidden ? 1 : 0, w.alpha, w.layer.hidden ? 1 : 0, w.layer.opacity,
         w.bounds.origin.x, w.bounds.origin.y, w.bounds.size.width, w.bounds.size.height, w.windowScene ? 1 : 0];
        TEDiagWalkForStatus(w, wc, 0, out);
    }
    NSString *line = out;
    while (line.length > 0) {
        NSUInteger n = MIN((NSUInteger)900, line.length);
        NSLog(@"[PHOTODIAG] %@", [line substringToIndex:n]);
        line = line.length > n ? [line substringFromIndex:n] : @"";
    }
}

%ctor {
    @autoreleasepool {
        NSString *bid = [NSBundle mainBundle].bundleIdentifier ?: @"";
        if ([bid isEqualToString:@"com.apple.springboard"]) {
            TERegisterRespringListener();
            TEPublishPhoneStates();
            TEInstallAudioHooks();
            TEInstallShotHooks();
            TEInstallPageControlHook();
            TEInstallGestureObservers();
            TEInstallSpringBoardFeatureHooks();
            TEInstallStatusOverlayHooks();
            TEStartStatusOverlayServices();

            // 部分框架类加载略晚，补扫（已 hook 的会跳过）
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                TEInstallShotHooks();
                TEInstallPageControlHook();
                TEInstallSpringBoardFeatureHooks();
                TEInstallStatusOverlayHooks();
            });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                TEInstallSpringBoardFeatureHooks();
                TEInstallStatusOverlayHooks();
                TEPublishPhoneStates();
            });
        } else if ([bid isEqualToString:@"com.apple.mobilephone"]) {
            TEInstallPhoneHooks();
        } else if ([bid isEqualToString:@"com.apple.Preferences"]) {
            TEPublishPhoneStates();
            TEInstallPreferencesHooks();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                TEInstallPreferencesHooks();
            });
        } else if ([bid isEqualToString:@"com.apple.mobileslideshow"]) {
            TEInstallPhotosHooks();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                TEDiagPhotosAppProcess();
            });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(7.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                TEDiagPhotosAppProcess();
            });
        }
    }
}
