// 临时安全探针 3：不 swizzle 任何系统方法，仅枚举类和读取界面文本
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>

static BOOL TEProbeNameMatch(NSString *name, NSArray<NSString *> *kw) {
    for (NSString *k in kw) if ([name containsString:k]) return YES;
    return NO;
}

static void TEProbeDumpClasses(NSString *path, NSArray<NSString *> *clsKw, NSInteger maxPerClass) {
    @autoreleasepool {
        NSMutableString *out = [NSMutableString string];
        int count = objc_getClassList(NULL, 0);
        if (count <= 0) return;
        Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
        if (!classes) return;
        count = objc_getClassList(classes, count);
        NSInteger printed = 0;
        for (int i = 0; i < count && printed < 160; i++) {
            const char *cname = class_getName(classes[i]);
            if (!cname) continue;
            NSString *name = [NSString stringWithUTF8String:cname];
            if (!name || !TEProbeNameMatch(name, clsKw)) continue;
            Class cls = classes[i];
            Class sup = class_getSuperclass(cls);
            [out appendFormat:@"\nCLASS %@ : %@\n", name, sup ? [NSString stringWithUTF8String:class_getName(sup)] : @"(root)"];
            unsigned int icount = 0;
            Ivar *ivars = class_copyIvarList(cls, &icount);
            [out appendString:@"  IVARS:"];
            for (unsigned int k = 0; k < icount; k++) [out appendFormat:@" %s", ivar_getName(ivars[k]) ?: "?"];
            if (ivars) free(ivars);
            [out appendString:@"\n"];
            unsigned int mcount = 0;
            Method *methods = class_copyMethodList(cls, &mcount);
            NSInteger mp = 0;
            for (unsigned int j = 0; j < mcount && mp < maxPerClass; j++) {
                const char *s = sel_getName(method_getName(methods[j]));
                if (s) { [out appendFormat:@"    - %s\n", s]; mp++; }
            }
            if (methods) free(methods);
            printed++;
        }
        if (classes) free(classes);
        NSString *old = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
        NSString *final = old ? [old stringByAppendingString:out] : out;
        [final writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

static void TEProbeAppendLine(NSString *path, NSString *line) {
    NSString *old = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    NSString *final = old ? [old stringByAppendingString:line] : line;
    [final writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static void TEProbeScanView(UIView *v, NSInteger depth, NSMutableString *out) {
    if (!v || depth > 30) return;
    NSString *text = nil;
    if ([v isKindOfClass:[UILabel class]]) text = ((UILabel *)v).text;
    else if ([v isKindOfClass:[UIButton class]]) text = [((UIButton *)v) titleForState:UIControlStateNormal];
    if (text.length > 0 && ([text containsString:@"更早"] || [text containsString:@"Older"] || [text containsString:@"Earlier"])) {
        NSMutableString *chain = [NSMutableString string];
        UIView *p = v;
        for (int i = 0; i < 10 && p; i++) {
            [chain appendFormat:@"%@ <- ", NSStringFromClass([p class])];
            p = p.superview;
        }
        [out appendFormat:@"FOUND class=%@ text=%@ frame=%@ chain=%@\n", NSStringFromClass([v class]), text, NSStringFromCGRect(v.frame), chain];
    }
    for (UIView *sub in v.subviews) TEProbeScanView(sub, depth + 1, out);
}

static void TEProbeScanLabels(void) {
    @autoreleasepool {
        NSMutableString *out = [NSMutableString string];
        UIApplication *app = [UIApplication sharedApplication];
        SEL winsSel = NSSelectorFromString(@"windows");
        NSArray *wins = [app respondsToSelector:winsSel] ? ((NSArray *(*)(id, SEL))objc_msgSend)(app, winsSel) : nil;
        for (UIWindow *w in wins) {
            TEProbeScanView(w, 0, out);
        }
        if (out.length > 0) {
            NSString *path = @"/tmp/tone_p3_labels.txt";
            NSString *old = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"";
            // 去重，避免重复写相同行
            NSMutableArray *lines = [NSMutableArray arrayWithArray:[old componentsSeparatedByString:@"\n"]];
            BOOL added = NO;
            for (NSString *line in [out componentsSeparatedByString:@"\n"]) {
                if (line.length && ![lines containsObject:line]) {
                    [lines addObject:line]; added = YES;
                }
            }
            if (added) [[lines componentsJoinedByString:@"\n"] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
    }
}

static void TEProbeDumpSpringBoard(void) {
    NSArray<NSString *> *kw = @[@"Connectivity", @"CCUI", @"BluetoothManager", @"WiFiManager", @"WifiManager",
                                @"SBWiFi", @"SBBluetooth", @"SBDockView", @"Beta", @"Badge", @"RecentlyUpdated",
                                @"LabelAccessory", @"DotLabel", @"IconView"];
    TEProbeDumpClasses(@"/tmp/tone_p3_sb.txt", kw, 140);
}

%ctor {
    NSString *bid = [NSBundle mainBundle].bundleIdentifier ?: @"";
    if ([bid isEqualToString:@"com.apple.springboard"]) {
        int token = 0;
        notify_register_check("com.chinapost.toneenhance.test", &token);
        notify_set_state(token, 12345);
        notify_post("com.chinapost.toneenhance.test");
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            TEProbeDumpSpringBoard();
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            TEProbeDumpSpringBoard();
        });
        static dispatch_source_t timer = nil;
        timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC),
                                  1 * NSEC_PER_SEC, 0.1 * NSEC_PER_SEC);
        __block int ticks = 0;
        dispatch_source_set_event_handler(timer, ^{
            ticks++;
            if (ticks > 45) { dispatch_source_cancel(timer); return; }
            TEProbeScanLabels();
        });
        dispatch_resume(timer);
    } else if ([bid isEqualToString:@"com.apple.mobilephone"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @autoreleasepool {
                NSMutableString *out = [NSMutableString string];
                CFPropertyListRef v0 = CFPreferencesCopyAppValue(CFSTR("shotVibrationLevel"), CFSTR("com.chinapost.toneenhance"));
                CFPropertyListRef v1 = CFPreferencesCopyValue(CFSTR("shotVibrationLevel"), CFSTR("com.chinapost.toneenhance"), kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
                CFPropertyListRef v2 = CFPreferencesCopyValue(CFSTR("shotVibrationLevel"), CFSTR("com.chinapost.toneenhance"), kCFPreferencesAnyUser, kCFPreferencesCurrentHost);
                CFPropertyListRef v3 = CFPreferencesCopyValue(CFSTR("shotVibrationLevel"), CFSTR("com.chinapost.toneenhance"), kCFPreferencesAnyUser, kCFPreferencesAnyHost);
                [out appendFormat:@"prefs app=%@ curAnyHost=%@ anyCurHost=%@ anyAny=%@\n",
                    v0 ? (__bridge id)v0 : @"nil", v1 ? (__bridge id)v1 : @"nil", v2 ? (__bridge id)v2 : @"nil", v3 ? (__bridge id)v3 : @"nil"];
                int token = 0; notify_register_check("com.chinapost.toneenhance.test", &token);
                uint64_t state = 0; int rc = notify_get_state(token, &state);
                [out appendFormat:@"notify rc=%d state=%llu\n", rc, (unsigned long long)state];
                [out writeToFile:[NSTemporaryDirectory() stringByAppendingPathComponent:@"tone_p3_phone.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
                [out writeToFile:@"/tmp/tone_p3_phone.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
            }
        });
    }
}