// 临时探针 2：精确收集新功能所需的类/方法 + 通知文字 + 偏好跨进程读取测试
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>

static IMP gOrigUILabelSetText = NULL;

static void TEProbeUILabelSetText(id self, SEL _cmd, NSString *text) {
    if ([text isKindOfClass:[NSString class]] && ([text containsString:@"更早"] || [text containsString:@"通知"] || [text containsString:@"No Older"] || [text containsString:@"Earlier"])) {
        NSMutableString *chain = [NSMutableString string];
        UIView *v = (UIView *)self;
        for (int i = 0; i < 8 && v; i++) {
            [chain appendFormat:@"%@ <- ", NSStringFromClass([v class])];
            v = [v superview];
        }
        NSString *line = [NSString stringWithFormat:@"LABEL class=%@ text=%@ chain=%@\n", NSStringFromClass([self class]), text, chain];
        NSString *path = @"/tmp/tone_probe_labels.txt";
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!fh) {
            [line writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        } else {
            [fh seekToEndOfFile];
            [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
            [fh closeFile];
        }
    }
    if (gOrigUILabelSetText) {
        ((void (*)(id, SEL, id))gOrigUILabelSetText)(self, _cmd, text);
    }
}

static void TECaptureUILabelText(void) {
    Class cls = objc_getClass("UILabel");
    if (!cls) return;
    Method m = class_getInstanceMethod(cls, @selector(setText:));
    if (m) {
        gOrigUILabelSetText = method_setImplementation(m, (IMP)TEProbeUILabelSetText);
    }
}

static BOOL TEProbeNameMatch(NSString *name, NSArray<NSString *> *kw) {
    for (NSString *k in kw) if ([name containsString:k]) return YES;
    return NO;
}

static void TEProbeAppendAllMethods(NSMutableString *out, Class cls, NSInteger maxCount) {
    unsigned int mcount = 0;
    Method *methods = class_copyMethodList(cls, &mcount);
    NSInteger printed = 0;
    for (unsigned int i = 0; i < mcount && printed < maxCount; i++) {
        const char *s = sel_getName(method_getName(methods[i]));
        if (s) { [out appendFormat:@"    - %s\n", s]; printed++; }
    }
    if (methods) free(methods);
}

static void TEProbeDump2(void) {
    @autoreleasepool {
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier] ?: @"unknown";
        NSMutableString *out = [NSMutableString string];
        [out appendFormat:@"bundle=%@ tmp=%@\n", bid, NSTemporaryDirectory()];

        if ([bid isEqualToString:@"com.apple.mobilephone"]) {
            // 跨进程偏好读取测试
            CFPropertyListRef v0 = CFPreferencesCopyAppValue(CFSTR("shotVibrationLevel"), CFSTR("com.chinapost.toneenhance"));
            CFPropertyListRef v1 = CFPreferencesCopyValue(CFSTR("shotVibrationLevel"), CFSTR("com.chinapost.toneenhance"), kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
            CFPropertyListRef v2 = CFPreferencesCopyValue(CFSTR("shotVibrationLevel"), CFSTR("com.chinapost.toneenhance"), kCFPreferencesAnyUser, kCFPreferencesCurrentHost);
            CFPropertyListRef v3 = CFPreferencesCopyValue(CFSTR("shotVibrationLevel"), CFSTR("com.chinapost.toneenhance"), kCFPreferencesAnyUser, kCFPreferencesAnyHost);
            NSUserDefaults *ud = [[NSUserDefaults alloc] initWithSuiteName:@"com.chinapost.toneenhance"];
            id v4 = [ud objectForKey:@"shotVibrationLevel"];
            [out appendFormat:@"prefs app=%@ currentAnyHost=%@ anyUserCurrentHost=%@ anyAny=%@ suite=%@\n",
                v0 ? (__bridge id)v0 : @"nil", v1 ? (__bridge id)v1 : @"nil", v2 ? (__bridge id)v2 : @"nil", v3 ? (__bridge id)v3 : @"nil", v4 ?: @"nil"];
            int token = 0; notify_register_check("com.chinapost.toneenhance.test", &token);
            uint64_t state = 0; int rc = notify_get_state(token, &state);
            [out appendFormat:@"notify test state rc=%d state=%llu token=%d\n", rc, (unsigned long long)state, token];
        }

        if ([bid isEqualToString:@"com.apple.springboard"]) {
            int token = 0;
            notify_register_check("com.chinapost.toneenhance.test", &token);
            notify_set_state(token, 12345);
            notify_post("com.chinapost.toneenhance.test");
            [out appendString:@"notify set test=12345\n"];
            TECaptureUILabelText();
        }

        int count = objc_getClassList(NULL, 0);
        Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
        count = objc_getClassList(classes, count);

        NSArray<NSString *> *clsKw = nil;
        if ([bid isEqualToString:@"com.apple.springboard"]) {
            clsKw = @[@"Connectivity", @"BluetoothManager", @"WiFi", @"Wifi", @"Beta", @"Badge", @"Dot",
                      @"RecentlyUpdated", @"IconAccessory", @"AccessoryView", @"ControlCenter", @"CCUI",
                      @"SBWiFi", @"SBBluetooth", @"WFWiFi", @"WFControlCenter", @"SBDockView", @"SBIconController"];
        } else if ([bid isEqualToString:@"com.apple.mobilephone"]) {
            clsKw = @[@"PhoneTabBarController", @"PhoneApplication", @"MobilePhoneApplication"];
        } else if ([bid isEqualToString:@"com.apple.Preferences"]) {
            clsKw = @[@"PSUIPrefsListController", @"UITableView"];
        } else {
            clsKw = @[@"PUDeletePhotosActionController"];
        }

        NSInteger printedCls = 0;
        for (int i = 0; i < count && printedCls < 260; i++) {
            const char *cname = class_getName(classes[i]);
            if (!cname) continue;
            NSString *name = [NSString stringWithUTF8String:cname];
            if (!TEProbeNameMatch(name, clsKw)) continue;
            Class cls = classes[i];
            Class sup = class_getSuperclass(cls);
            [out appendFormat:@"\nCLASS %@ : %@\n", name, sup ? [NSString stringWithUTF8String:class_getName(sup)] : @"(root)"];
            unsigned int icount = 0;
            Ivar *ivars = class_copyIvarList(cls, &icount);
            [out appendString:@"  IVARS:"];
            for (unsigned int k = 0; k < icount; k++) [out appendFormat:@" %s", ivar_getName(ivars[k]) ?: "?"];
            if (ivars) free(ivars);
            [out appendString:@"\n"];
            TEProbeAppendAllMethods(out, cls, 160);
            printedCls++;
        }

        // SpringBoard：列一下实现 setAlpha: 且名称疑似角标/图标/标签的类
        if ([bid isEqualToString:@"com.apple.springboard"]) {
            SEL setAlphaSel = @selector(setAlpha:);
            [out appendString:@"\nSETALPHA_ICON_CLASSES:\n"];
            for (int i = 0; i < count; i++) {
                const char *cname = class_getName(classes[i]);
                if (!cname) continue;
                NSString *name = [NSString stringWithUTF8String:cname];
                if (!TEProbeNameMatch(name, @[@"Icon", @"Badge", @"Dot", @"LabelView", @"Accessory"])) continue;
                unsigned int mcount = 0;
                Method *methods = class_copyMethodList(classes[i], &mcount);
                for (unsigned int j = 0; j < mcount; j++) {
                    if (sel_isEqual(method_getName(methods[j]), setAlphaSel)) {
                        [out appendFormat:@" %@\n", name];
                        break;
                    }
                }
                if (methods) free(methods);
            }
        }
        if (classes) free(classes);

        NSString *name = [NSString stringWithFormat:@"tone_probe2_%@.txt", bid];
        NSString *p1 = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
        [out writeToFile:p1 atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [out writeToFile:[@"/tmp" stringByAppendingPathComponent:name] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

%ctor {
    if ([[NSBundle mainBundle].bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            TECaptureUILabelText();
        });
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TEProbeDump2();
    });
}