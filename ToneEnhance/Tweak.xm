#import <Foundation/Foundation.h>
#import <objc/runtime.h>
static void W(NSString *name, NSString *text) {
    NSString *p = [NSTemporaryDirectory() stringByAppendingPathComponent:name];
    [text writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:nil];
    const char *td = getenv("TMPDIR");
    if (td) { FILE *f = fopen([[NSString stringWithFormat:@"%s/raw_%@", td, name] UTF8String], "w"); if (f) { fputs([text UTF8String], f); fclose(f); } }
}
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
    NSString *bid = [NSBundle mainBundle].bundleIdentifier ?: @"nil";
    NSString *safe = [bid stringByReplacingOccurrencesOfString:@"." withString:@"_"];
    W([NSString stringWithFormat:@"tone_p7_ctor_%@.txt", safe], [NSString stringWithFormat:@"ctor bid=%@ tmp=%@\n", bid, NSTemporaryDirectory()]);
    if ([bid isEqualToString:@"com.apple.Preferences"]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSMutableString *out = [NSMutableString stringWithString:@"after 0.8s\n"];
            Dump(out, @"PSUIPrefsListController", @[@"_loadThirdPartySpecifiersWithCompletion:"]);
            Dump(out, @"PSListController", @[@"setPreferenceValue:specifier:"]);
            Dump(out, @"UITableView", @[@"setSeparatorStyle:"]);
            W(@"tone_p7_prefs.txt", out);
        });
    }
}
