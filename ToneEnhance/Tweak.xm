// 临时探针：收集 4 个注入进程的类/方法信息，用完即替换为正式功能代码
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>

static NSArray<NSString *> *TEProbeSelectors(void) {
    return @[
        @"_allowsCapabilityTodayViewWithExplanation:",
        @"_allowsCapabilityLockScreenTodayViewWithExplanation:",
        @"spotlightPresenterAllowsPullToSearch:",
        @"_setUpSearchBar",
        @"_beginRequiringSearchBarPortalViewForReason:",
        @"isAppLibraryAllowed",
        @"isAppLibrarySupported",
        @"setAppLibraryEnabled:",
        @"appLibraryEnabled",
        @"isLibraryPodIconVisible",
        @"isLibraryPodIconEnabled",
        @"setRecentsEnabled:",
        @"recentsEnabled",
        @"dockListView",
        @"initWithDockListView:forSnapshot:",
        @"setBackgroundAlpha:",
        @"_isRecentlyUpdated",
        @"_setRecentlyUpdated:",
        @"bluetoothStateActionWithCompletion:",
        @"_airplaneModeEnabled",
        @"showFavoritesTab:recentsTab:contactsTab:keypadTab:voicemailTab:",
        @"showsPhoneVoicemail",
        @"_loadThirdPartySpecifiersWithCompletion:",
        @"setSeparatorStyle:",
        @"_setMainAlertController:",
        @"_handleMainAlertConfirmed:",
        @"_showOnetimeConfirmation",
        @"_handleOneTimeAlertConfirmed",
        @"deleteButtonAction:",
        @"deleteAssets:",
        @"trashAssets:",
        @"trashAssetsWithoutConfirmation:",
        @"_runDestructiveActionWithCompletion:",
        @"actionSheet"
    ];
}

static NSArray<NSString *> *TEProbeClassKeywords(NSString *bid) {
    if ([bid isEqualToString:@"com.apple.springboard"]) {
        return @[@"Wifi", @"WiFi", @"Bluetooth", @"Dock", @"AppLibrary", @"TodayView",
                 @"Spotlight", @"NotificationList", @"NoOlder", @"Earlier", @"RecentlyUpdated",
                 @"Connectivity", @"ControlCenter", @"PageControl", @"IconView"];
    }
    if ([bid isEqualToString:@"com.apple.mobileslideshow"]) {
        return @[@"PUDelete", @"DeletePhotos", @"PXDelete", @"AlertController", @"AssetsAction",
                 @"PhotoLibrary", @"PXAction", @"Expunge", @"Trash"];
    }
    if ([bid isEqualToString:@"com.apple.Preferences"]) {
        return @[@"PSListController", @"Prefs", @"Specifier", @"AppList"];
    }
    return @[@"Phone", @"TabBar", @"Voicemail", @"Favorites"];
}

static NSArray<NSString *> *TEProbeMethodKeywords(NSString *bid) {
    if ([bid isEqualToString:@"com.apple.springboard"]) {
        return @[@"background", @"Background", @"alpha", @"Alpha", @"dock", @"Dock",
                 @"library", @"Library", @"today", @"Today", @"search", @"Search",
                 @"bluetooth", @"Bluetooth", @"wifi", @"Wifi", @"WiFi", @"powered", @"Powered",
                 @"enabled", @"Enabled", @"recent", @"Recent", @"badge", @"Badge", @"dot", @"Dot",
                 @"alert", @"Alert", @"hidden", @"Hidden", @"layout"];
    }
    if ([bid isEqualToString:@"com.apple.mobileslideshow"]) {
        return @[@"delete", @"Delete", @"trash", @"Trash", @"expunge", @"Expunge",
                 @"alert", @"Alert", @"action", @"Action", @"confirm", @"Confirm", @"assets", @"Assets"];
    }
    if ([bid isEqualToString:@"com.apple.Preferences"]) {
        return @[@"separator", @"Separator", @"ThirdParty", @"App", @"specifier", @"Specifier", @"load"];
    }
    return @[@"favorite", @"Favorite", @"voicemail", @"Voicemail", @"Tab", @"show", @"Show"];
}

static void TEProbeAppendMethods(NSMutableString *out, Class cls, NSArray<NSString *> *keywords, NSInteger maxCount) {
    unsigned int mcount = 0;
    Method *methods = class_copyMethodList(cls, &mcount);
    NSInteger printed = 0;
    for (unsigned int i = 0; i < mcount && printed < maxCount; i++) {
        const char *selName = sel_getName(method_getName(methods[i]));
        if (!selName) continue;
        NSString *s = [NSString stringWithUTF8String:selName];
        BOOL match = NO;
        for (NSString *kw in keywords) {
            if ([s containsString:kw]) { match = YES; break; }
        }
        if (match) {
            [out appendFormat:@"    - %@\n", s];
            printed++;
        }
    }
    if (methods) free(methods);
}

static void TEProbeDump(void) {
    @autoreleasepool {
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier] ?: @"unknown";
        NSString *proc = [NSProcessInfo processInfo].processName ?: @"unknown";
        NSMutableString *out = [NSMutableString string];
        [out appendFormat:@"bundle=%@ proc=%@ tmp=%@\n", bid, proc, NSTemporaryDirectory()];

        // 偏好读取测试
        CFPropertyListRef pv = CFPreferencesCopyAppValue(CFSTR("shotVibrationLevel"), CFSTR("com.chinapost.toneenhance"));
        [out appendFormat:@"pref shotVibrationLevel=%@\n", pv ? (__bridge id)pv : @"(null)"];
        if (pv) CFRelease(pv);
        NSDictionary *filePref = [NSDictionary dictionaryWithContentsOfFile:@"/var/mobile/Library/Preferences/com.chinapost.toneenhance.plist"];
        [out appendFormat:@"filePref=%@\n", filePref ?: @"(null)"];

        int count = objc_getClassList(NULL, 0);
        Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
        count = objc_getClassList(classes, count);

        // 选择器实现类
        NSArray<NSString *> *selectors = TEProbeSelectors();
        for (NSString *selName in selectors) {
            SEL sel = NSSelectorFromString(selName);
            NSMutableArray<NSString *> *owners = [NSMutableArray array];
            for (int i = 0; i < count; i++) {
                unsigned int mcount = 0;
                Method *methods = class_copyMethodList(classes[i], &mcount);
                for (unsigned int j = 0; j < mcount; j++) {
                    if (sel_isEqual(method_getName(methods[j]), sel)) {
                        [owners addObject:[NSString stringWithUTF8String:class_getName(classes[i])]];
                        break;
                    }
                }
                if (methods) free(methods);
            }
            [out appendFormat:@"SEL %@ => %@\n", selName, [owners componentsJoinedByString:@", "] ?: @"(none)"];
        }

        // 关键字类 + 方法
        NSArray<NSString *> *clsKw = TEProbeClassKeywords(bid);
        NSArray<NSString *> *methKw = TEProbeMethodKeywords(bid);
        NSInteger clsPrinted = 0;
        for (int i = 0; i < count && clsPrinted < 260; i++) {
            const char *cname = class_getName(classes[i]);
            if (!cname) continue;
            NSString *name = [NSString stringWithUTF8String:cname];
            BOOL match = NO;
            for (NSString *kw in clsKw) {
                if ([name containsString:kw]) { match = YES; break; }
            }
            if (!match) continue;

            Class cls = classes[i];
            Class superCls = class_getSuperclass(cls);
            [out appendFormat:@"CLASS %@ : %@\n", name, superCls ? [NSString stringWithUTF8String:class_getName(superCls)] : @"(root)"];
            [out appendString:@"  IVARS:"];
            unsigned int icount = 0;
            Ivar *ivars = class_copyIvarList(cls, &icount);
            for (unsigned int k = 0; k < icount; k++) {
                [out appendFormat:@" %s", ivar_getName(ivars[k]) ?: "?"];
            }
            if (ivars) free(ivars);
            [out appendString:@"\n"];
            TEProbeAppendMethods(out, cls, methKw, 80);
            clsPrinted++;
        }
        if (classes) free(classes);

        NSString *content = out;
        NSString *name = [NSString stringWithFormat:@"tone_probe_%@.txt", bid];
        NSString *tmpPath = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
        NSError *err = nil;
        BOOL ok1 = [content writeToFile:tmpPath atomically:YES encoding:NSUTF8StringEncoding error:&err];
        NSString *slashTmp = [@"/tmp" stringByAppendingPathComponent:name];
        NSError *err2 = nil;
        BOOL ok2 = [content writeToFile:slashTmp atomically:YES encoding:NSUTF8StringEncoding error:&err2];
        NSLog(@"[TONE_PROBE] %@ write tmp=%@(%d %@) slashTmp=%@(%d %@)", bid, tmpPath, ok1, err, slashTmp, ok2, err2);
    }
}

%ctor {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        TEProbeDump();
    });
}