#import <Foundation/Foundation.h>
#import <objc/runtime.h>
static void Dump(NSMutableString *out, NSString *clsName, NSArray *sels) {
    Class cls = NSClassFromString(clsName);
    [out appendFormat:@"\nCLASS %@ -> %p\n", clsName, cls];
    if (!cls) return;
    for (NSString *s in sels) {
        SEL sel = NSSelectorFromString(s);
        Method m = class_getInstanceMethod(cls, sel);
        [out appendFormat:@"  %@ => m=%p type=%s\n", s, m, m ? method_getTypeEncoding(m) : "(none)"];
        Class sup = class_getSuperclass(cls);
        Method sm = sup ? class_getInstanceMethod(sup, sel) : NULL;
        [out appendFormat:@"      super=%s type=%s implSame=%d\n", sup ? class_getName(sup) : "-", sm ? method_getTypeEncoding(sm) : "(none)", (m && sm) ? (method_getImplementation(m)==method_getImplementation(sm)) : -1];
    }
}
%ctor {
    NSString *bid = [NSBundle mainBundle].bundleIdentifier ?: @"";
    if ([bid isEqualToString:@"com.apple.Preferences"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            @autoreleasepool {
                NSMutableString *out = [NSMutableString string];
                Dump(out, @"PSUIPrefsListController", @[@"_loadThirdPartySpecifiersWithCompletion:"]);
                Dump(out, @"PSListController", @[@"setPreferenceValue:specifier:"]);
                Dump(out, @"UITableView", @[@"setSeparatorStyle:"]);
                [out writeToFile:[NSTemporaryDirectory() stringByAppendingPathComponent:@"tone_p6_prefs.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
            }
        });
    }
}
