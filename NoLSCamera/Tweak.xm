// NoLSCamera —— 隐藏锁屏右下角「相机」快捷按钮（保留手电筒）
// 适配：iPhone 13 Pro Max / iOS 15.0.2 / Dopamine rootless
// 只做「隐藏」：不处理左滑是否还能启动相机。

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static BOOL NLContains(NSString *haystack, NSString *needle) {
    if (haystack.length == 0 || needle.length == 0) return NO;
    return [haystack rangeOfString:needle options:NSCaseInsensitiveSearch].location != NSNotFound;
}

static BOOL NLIsIconLike(UIView *v) {
    NSString *c = NSStringFromClass(v.class);
    return NLContains(c, @"IconView") || NLContains(c, @"IconListView") || NLContains(c, @"SBIcon");
}

static BOOL NLIsCameraLabeled(UIView *v) {
    NSString *label = v.accessibilityLabel ?: @"";
    NSString *ident = v.accessibilityIdentifier ?: @"";
    if (NLContains(label, @"相机")) return YES;
    if (NLContains(label, @"camera")) return YES;
    if (NLContains(label, @"カメラ")) return YES;
    if (NLContains(ident, @"camera")) return YES;
    return NO;
}

static BOOL NLIsFlashlightLabeled(UIView *v) {
    NSString *label = v.accessibilityLabel ?: @"";
    NSString *ident = v.accessibilityIdentifier ?: @"";
    if (NLContains(label, @"手电筒")) return YES;
    if (NLContains(label, @"flashlight")) return YES;
    if (NLContains(ident, @"flashlight")) return YES;
    return NO;
}

static BOOL NLIsInteractive(UIView *v) {
    if ([v isKindOfClass:[UIControl class]]) return YES;
    if (v.gestureRecognizers.count > 0) return YES;
    NSString *c = NSStringFromClass(v.class);
    return NLContains(c, @"Button") || NLContains(c, @"Action");
}

static void NLHideView(UIView *v) {
    if (!v) return;
    if (v.hidden && v.alpha == 0.0) return;
    v.hidden = YES;
    v.alpha = 0.0;
    v.userInteractionEnabled = NO;
}

static void NLScan(UIView *root, NSInteger depth, BOOL allowGeneric) {
    if (!root || depth > 14) return;
    if (NLIsIconLike(root)) return;

    NSString *cls = NSStringFromClass(root.class);
    BOOL isQuickContainer = NLContains(cls, @"QuickAction");

    if (isQuickContainer) {
        NSMutableArray<UIView *> *cands = [NSMutableArray array];
        for (UIView *sub in root.subviews) {
            if (NLIsIconLike(sub)) continue;
            if (NLIsInteractive(sub)) [cands addObject:sub];
        }
        BOOL didHide = NO;
        for (UIView *c in cands) {
            if (NLIsCameraLabeled(c) && !NLIsFlashlightLabeled(c)) {
                NLHideView(c);
                didHide = YES;
            }
        }
        // 兜底：容器里恰好两个按钮且都读不到标签时，按位置判断右侧为相机
        if (!didHide && cands.count == 2) {
            UIView *a = cands[0];
            UIView *b = cands[1];
            UIView *right = (a.center.x >= b.center.x) ? a : b;
            UIView *left = (right == a) ? b : a;
            if (!NLIsFlashlightLabeled(left) && !NLIsFlashlightLabeled(right)) {
                NLHideView(right);
            }
        }
    } else if (allowGeneric && [root isKindOfClass:[UIControl class]]) {
        if (NLIsCameraLabeled(root) && !NLIsFlashlightLabeled(root)) {
            NLHideView(root);
        }
    }

    for (UIView *sub in root.subviews) NLScan(sub, depth + 1, allowGeneric);
}

static void (*orig_QA_layout)(id, SEL);
static void nl_QA_layout(id self, SEL _cmd) {
    if (orig_QA_layout) orig_QA_layout(self, _cmd);
    NLScan((UIView *)self, 0, YES);
}

static void (*orig_QAB_layout)(id, SEL);
static void nl_QAB_layout(id self, SEL _cmd) {
    if (orig_QAB_layout) orig_QAB_layout(self, _cmd);
    NLScan((UIView *)self, 0, YES);
}

static void (*orig_QA_move)(id, SEL);
static void nl_QA_move(id self, SEL _cmd) {
    if (orig_QA_move) orig_QA_move(self, _cmd);
    NLScan((UIView *)self, 0, YES);
}

static void (*orig_CSView_layout)(id, SEL);
static void nl_CSView_layout(id self, SEL _cmd) {
    if (orig_CSView_layout) orig_CSView_layout(self, _cmd);
    NLScan((UIView *)self, 0, YES);
}

static void (*orig_CSVC_layout)(id, SEL);
static void nl_CSVC_layout(id self, SEL _cmd) {
    if (orig_CSVC_layout) orig_CSVC_layout(self, _cmd);
    NLScan([(UIViewController *)self view], 0, YES);
}

static void NLHookOwnMethod(const char *clsName, SEL sel, IMP newImp, IMP *origOut) {
    Class cls = objc_getClass(clsName);
    if (!cls) return;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(cls, &count);
    for (unsigned int i = 0; i < count; i++) {
        if (sel_isEqual(method_getName(methods[i]), sel)) {
            if (origOut) *origOut = method_getImplementation(methods[i]);
            method_setImplementation(methods[i], newImp);
            break;
        }
    }
    free(methods);
}

%ctor {
    NLHookOwnMethod("CSQuickActionsView", @selector(layoutSubviews), (IMP)nl_QA_layout, (IMP *)&orig_QA_layout);
    NLHookOwnMethod("CSQuickActionsView", @selector(didMoveToWindow), (IMP)nl_QA_move, (IMP *)&orig_QA_move);
    NLHookOwnMethod("CSQuickActionButtonView", @selector(layoutSubviews), (IMP)nl_QAB_layout, (IMP *)&orig_QAB_layout);
    NLHookOwnMethod("CSCoverSheetView", @selector(layoutSubviews), (IMP)nl_CSView_layout, (IMP *)&orig_CSView_layout);
    NLHookOwnMethod("CSCoverSheetViewController", @selector(viewDidLayoutSubviews), (IMP)nl_CSVC_layout, (IMP *)&orig_CSVC_layout);
}