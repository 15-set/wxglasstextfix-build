#import <UIKit/UIKit.h>
#import <objc/runtime.h>

// 微信液态玻璃字体修复
// 只处理插件 CCLiquidGlassView 覆盖的菜单区域：
// 长按消息菜单、右上角 + 面板。遇到 Cell / 气泡 / 导航栏 / 输入框一律跳过。

static CGFloat WXGTFLum(UIColor *color, UITraitCollection *tc) {
    if (!color) return -1;
    UIColor *c = color;
    if (tc && [color respondsToSelector:@selector(resolvedColorWithTraitCollection:)]) {
        c = [color resolvedColorWithTraitCollection:tc];
    }
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([c getRed:&r green:&g blue:&b alpha:&a]) {
        if (a < 0.05) return -1;
        return 0.2126 * r + 0.7152 * g + 0.0722 * b;
    }
    CGFloat w = 0;
    if ([c getWhite:&w alpha:&a]) {
        if (a < 0.05) return -1;
        return w;
    }
    return -1;
}

static BOOL WXGTFNearWhite(UIColor *c, UITraitCollection *tc) {
    CGFloat l = WXGTFLum(c, tc);
    return l >= 0.80;
}

static BOOL WXGTFNameHas(NSString *name, NSArray<NSString *> *keys) {
    for (NSString *k in keys) {
        if ([name rangeOfString:k options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return YES;
        }
    }
    return NO;
}

// 这些区域保持原样，绝不改色
static BOOL WXGTFExcluded(UIView *view) {
    static NSArray<NSString *> *bad;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        bad = @[@"Cell", @"Bubble", @"NavBar", @"NavigationBar", @"TabBar",
                @"Input", @"Keyboard", @"SearchBar", @"StatusBar", @"Toolbar"];
    });
    UIView *cur = view;
    int depth = 0;
    while (cur && depth++ < 12) {
        NSString *n = NSStringFromClass([cur class]);
        if (WXGTFNameHas(n, bad)) return YES;
        cur = cur.superview;
    }
    return NO;
}

// 从玻璃视图向上找到菜单容器，遇到窗口就停
static UIView *WXGTFRoot(UIView *glass) {
    UIView *cur = glass;
    for (int i = 0; i < 6; i++) {
        UIView *p = cur.superview;
        if (!p) break;
        if ([p isKindOfClass:[UIWindow class]]) break;
        NSString *n = NSStringFromClass([p class]);
        if ([n rangeOfString:@"Window" options:NSCaseInsensitiveSearch].location != NSNotFound) break;
        if ([n rangeOfString:@"Transition" options:NSCaseInsensitiveSearch].location != NSNotFound) break;
        cur = p;
    }
    return cur;
}

static BOOL WXGTFHasNearWhite(UIView *v, UITraitCollection *tc, int depth) {
    if (!v || depth > 12) return NO;
    if ([v isKindOfClass:[UILabel class]]) {
        if (WXGTFNearWhite(((UILabel *)v).textColor, tc)) return YES;
    } else if ([v isKindOfClass:[UIButton class]]) {
        UIButton *b = (UIButton *)v;
        if (WXGTFNearWhite([b titleColorForState:UIControlStateNormal], tc)) return YES;
        if (b.titleLabel && WXGTFNearWhite(b.titleLabel.textColor, tc)) return YES;
        if (WXGTFNearWhite(b.tintColor, tc)) return YES;
    } else if ([v isKindOfClass:[UITextField class]]) {
        if (WXGTFNearWhite(((UITextField *)v).textColor, tc)) return YES;
    }
    for (UIView *s in v.subviews) {
        if (WXGTFHasNearWhite(s, tc, depth + 1)) return YES;
    }
    return NO;
}

static void WXGTFApply(UIView *v, UITraitCollection *tc, int depth) {
    if (!v || depth > 12) return;
    if ([v isKindOfClass:[UILabel class]]) {
        UILabel *l = (UILabel *)v;
        if (WXGTFNearWhite(l.textColor, tc)) l.textColor = [UIColor blackColor];
        if (l.highlightedTextColor && WXGTFNearWhite(l.highlightedTextColor, tc)) {
            l.highlightedTextColor = [UIColor blackColor];
        }
    } else if ([v isKindOfClass:[UIButton class]]) {
        UIButton *b = (UIButton *)v;
        if (WXGTFNearWhite([b titleColorForState:UIControlStateNormal], tc)) {
            [b setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
            [b setTitleColor:[UIColor blackColor] forState:UIControlStateHighlighted];
            [b setTitleColor:[UIColor blackColor] forState:UIControlStateSelected];
            [b setTitleColor:[UIColor blackColor] forState:UIControlStateDisabled];
        }
        if (b.titleLabel && WXGTFNearWhite(b.titleLabel.textColor, tc)) {
            b.titleLabel.textColor = [UIColor blackColor];
        }
        if (WXGTFNearWhite(b.tintColor, tc)) b.tintColor = [UIColor blackColor];
    } else if ([v isKindOfClass:[UITextField class]]) {
        UITextField *t = (UITextField *)v;
        if (WXGTFNearWhite(t.textColor, tc)) t.textColor = [UIColor blackColor];
    }
    if (WXGTFNearWhite(v.tintColor, tc)) v.tintColor = [UIColor blackColor];
    for (UIView *s in v.subviews) {
        WXGTFApply(s, tc, depth + 1);
    }
}

static void WXGTFFixGlass(UIView *glass) {
    if (!glass || !glass.window) return;
    if (WXGTFExcluded(glass)) return;

    UIView *root = WXGTFRoot(glass);
    if (!root) return;

    UITraitCollection *tc = root.traitCollection;
    if (!WXGTFHasNearWhite(root, tc, 0)) return;

    // 容器本身是深色背景时说明白字是故意搭配的，跳过
    CGFloat bg = WXGTFLum(root.backgroundColor, tc);
    if (bg >= 0 && bg < 0.35) return;

    root.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
    WXGTFApply(root, root.traitCollection, 0);
    NSLog(@"[WXGlassTextFix] fixed menu glass: %@", NSStringFromClass([root class]));
}

static void WXGTFSchedule(UIView *glass) {
    if (!glass) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        WXGTFFixGlass(glass);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        WXGTFFixGlass(glass);
    });
}

static IMP WXGTFOrigDidMoveToWindow = NULL;
static IMP WXGTFOrigDidMoveToSuperview = NULL;

static void WXGTFHookDidMoveToWindow(id self, SEL _cmd) {
    if (WXGTFOrigDidMoveToWindow) {
        ((void (*)(id, SEL))WXGTFOrigDidMoveToWindow)(self, _cmd);
    }
    UIView *v = (UIView *)self;
    if (v.window) WXGTFSchedule(v);
}

static void WXGTFHookDidMoveToSuperview(id self, SEL _cmd) {
    if (WXGTFOrigDidMoveToSuperview) {
        ((void (*)(id, SEL))WXGTFOrigDidMoveToSuperview)(self, _cmd);
    }
    UIView *v = (UIView *)self;
    if (v.window) WXGTFSchedule(v);
}

// 只在 CCLiquidGlassView 上新增覆盖方法，不依赖 Substrate，也不影响其它 UIView
static BOOL WXGTFInstallMethod(Class cls, SEL sel, IMP hook, IMP *origOut) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    const char *types = method_getTypeEncoding(m);
    IMP orig = method_getImplementation(m);
    if (class_addMethod(cls, sel, hook, types)) {
        *origOut = orig;
        return YES;
    }
    *origOut = method_setImplementation(m, hook);
    return YES;
}

static BOOL WXGTFInstalled = NO;
static int WXGTFRetries = 0;

static void WXGTFTryInstall(void) {
    if (WXGTFInstalled) return;

    Class cls = objc_getClass("CCLiquidGlassView");
    if (cls) {
        WXGTFInstallMethod(cls, @selector(didMoveToWindow),
                           (IMP)&WXGTFHookDidMoveToWindow, &WXGTFOrigDidMoveToWindow);
        WXGTFInstallMethod(cls, @selector(didMoveToSuperview),
                           (IMP)&WXGTFHookDidMoveToSuperview, &WXGTFOrigDidMoveToSuperview);
        WXGTFInstalled = YES;
        NSLog(@"[WXGlassTextFix] hooked CCLiquidGlassView");
        return;
    }

    if (++WXGTFRetries > 80) {
        NSLog(@"[WXGlassTextFix] CCLiquidGlassView not found, stop retry");
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        WXGTFTryInstall();
    });
}

__attribute__((constructor)) static void WXGTFInit(void) {
    NSLog(@"[WXGlassTextFix] loaded");
    dispatch_async(dispatch_get_main_queue(), ^{
        WXGTFTryInstall();
    });
}
