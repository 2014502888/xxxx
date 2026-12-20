// 临时安全探针 5：只读类信息与编码，不做 swizzle
#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

static void T5DumpClass(NSMutableString *out, Class cls) {
    Class sup = class_getSuperclass(cls);
    [out appendFormat:@"\nCLASS %s : %s\n", class_getName(cls), sup ? class_getName(sup) : "(root)"];
    unsigned int ic = 0; Ivar *ivs = class_copyIvarList(cls, &ic);
    [out appendString:@"  IVARS:"];
    for (unsigned int i = 0; i < ic; i++) [out appendFormat:@" %s", ivar_getName(ivs[i]) ?: "?"];
    if (ivs) free(ivs);
    [out appendString:@"\n"];
    unsigned int mc = 0; Method *ms = class_copyMethodList(cls, &mc);
    for (unsigned int i = 0; i < mc && i < 100; i++) {
        [out appendFormat:@"    - %s  [%s]\n", sel_getName(method_getName(ms[i])), method_getTypeEncoding(ms[i]) ?: ""];
    }
    if (ms) free(ms);
}

static void T5DumpTarget(NSMutableString *out, NSString *clsName) {
    Class cls = NSClassFromString(clsName);
    if (!cls) { [out appendFormat:@"\nNO CLASS %@\n", clsName]; return; }
    T5DumpClass(out, cls);
    Class sup = class_getSuperclass(cls);
    if (sup) T5DumpClass(out, sup);
}

%ctor {
    NSString *bid = [NSBundle mainBundle].bundleIdentifier ?: @"";
    if ([bid isEqualToString:@"com.apple.springboard"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @autoreleasepool {
                NSMutableString *out = [NSMutableString string];
                NSArray<NSString *> *targets = @[@"BluetoothManager", @"SBWiFiManager", @"WFControlCenterStateMonitor", @"WFWiFiStateMonitor", @"SBDockView", @"CCUIConnectivityModule", @"NCNotificationListSectionRevealHintView", @"SBTodayViewController", @"CSCoverSheetViewController", @"SBTodayViewSpotlightPresenter", @"SBMainDisplayPolicyAggregator", @"SBIconController", @"SBFloatingDockDefaults", @"SBFloatingDockViewController", @"SBApplication"];
                for (NSString *n in targets) T5DumpTarget(out, n);
                int count = objc_getClassList(NULL, 0);
                Class *classes = (Class *)malloc(sizeof(Class) * (size_t)count);
                if (classes) {
                    count = objc_getClassList(classes, count);
                    NSInteger printed = 0;
                    for (int i = 0; i < count && printed < 320; i++) {
                        const char *cn = class_getName(classes[i]);
                        if (!cn) continue;
                        NSString *n = [NSString stringWithUTF8String:cn];
                        if (!n) continue;
                        if ([n containsString:@"Dot"] || [n containsString:@"Beta"] || [n containsString:@"Recently"] ||
                            [n containsString:@"Updated"] || [n containsString:@"LabelAccessory"] || [n containsString:@"BadgeView"] ||
                            [n containsString:@"SBHIcon"] || [n containsString:@"SBIconLabel"] || [n containsString:@"SBIconView"]) {
                            if ([n containsString:@"Accessibility"] || [n containsString:@"Recipe"] || [n containsString:@"Document"] || [n containsString:@"Photo"] || [n containsString:@"Store"] || [n containsString:@"Asset"] || [n containsString:@"Attachments"]) continue;
                            T5DumpClass(out, classes[i]);
                            printed++;
                        }
                    }
                    free(classes);
                }
                [out writeToFile:@"/var/mobile/Library/Preferences/tone_p5_sb.txt" atomically:YES encoding:NSUTF8StringEncoding error:nil];
            }
        });
    }
}
