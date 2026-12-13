#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

// 微信转账气泡字体变黑
// 背景：液态玻璃/主题类插件会把微信文字统一设成白色以适配深色主题，
// 但转账卡片是浅绿底，白字看不清。本补丁把转账卡片内的近白色文字/图标改回黑色。
//
// 策略：
// 1) 不依赖具体类名，靠「文字含转账关键词 + 所在容器为浅色背景」识别转账卡片；
// 2) hook UIView 出现时机做一次扫描改色；
// 3) hook UILabel setTextColor: 拦截后续被重置为白色的情况，保证不被盖回去。
// 普通深绿聊天气泡背景暗，不会命中，保持原样。

static const void *kWXTFContainerScanKey = &kWXTFContainerScanKey;
static const void *kWXTFInTransferKey = &kWXTFInTransferKey;

#pragma mark - 颜色工具

static CGFloat WXTFLum(UIColor *color, UITraitCollection *tc) {
    if (!color) return -1;
    UIColor *c = color;
    if (tc && [color respondsToSelector:@selector(resolvedColorWithTraitCollection:)]) {
        @try { c = [color resolvedColorWithTraitCollection:tc]; } @catch (__unused id e) {}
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

static BOOL WXTFNearWhite(UIColor *c, UITraitCollection *tc) {
    return WXTFLum(c, tc) >= 0.80;
}

static BOOL WXTFLightColor(UIColor *c, UITraitCollection *tc) {
    CGFloat l = WXTFLum(c, tc);
    return l >= 0.55;
}

// 取 view 的背景色：优先 backgroundColor，其次 layer.backgroundColor
static UIColor *WXTFBgColor(UIView *v) {
    UIColor *bg = v.backgroundColor;
    if (bg) return bg;
    CGColorRef lbg = v.layer.backgroundColor;
    if (lbg) return [UIColor colorWithCGColor:lbg];
    return nil;
}

#pragma mark - 关键词

static NSArray<NSString *> *WXTFKeywords(void) {
    static NSArray<NSString *> *k;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        k = @[@"转账", @"已收款", @"已被接收", @"待收款", @"已转账",
              @"收款", @"退还", @"已退还", @"退回", @"已退回", @"待对方收款"];
    });
    return k;
}

static BOOL WXTFTextMatch(NSString *text) {
    if (!text || text.length == 0) return NO;
    for (NSString *kw in WXTFKeywords()) {
        if ([text rangeOfString:kw options:NSCaseInsensitiveSearch].location != NSNotFound)
            return YES;
    }
    return NO;
}

#pragma mark - 视图探测

// 取 view 的文字（兼容 UILabel 及不继承 UILabel 但有 text 的控件，如 MMUILabel）
static NSString *WXTFViewText(UIView *v) {
    if (!v) return nil;
    if ([v isKindOfClass:[UILabel class]]) return ((UILabel *)v).text;
    @try {
        if ([v respondsToSelector:@selector(text)]) {
            id t = [v valueForKey:@"text"];
            if ([t isKindOfClass:[NSString class]]) return t;
        }
    } @catch (__unused id e) {}
    return nil;
}

// 在子树中找第一个含转账关键词的文字控件
static UIView *WXTFFindKeywordView(UIView *v, int depth) {
    if (!v || depth > 20) return nil;
    NSString *t = WXTFViewText(v);
    if (WXTFTextMatch(t)) return v;
    for (UIView *s in v.subviews) {
        UIView *r = WXTFFindKeywordView(s, depth + 1);
        if (r) return r;
    }
    return nil;
}

// 从起点向上找最近的浅色（非透明）背景容器
static UIView *WXTFFindLightContainer(UIView *from, UITraitCollection *tc) {
    UIView *cur = from;
    int depth = 0;
    while (cur && depth++ < 20) {
        UIColor *bg = WXTFBgColor(cur);
        if (bg && WXTFLightColor(bg, tc)) return cur;
        cur = cur.superview;
    }
    return nil;
}

// 判断容器子树是否含转账关键词（带缓存，避免重复遍历）
static BOOL WXTFContainerHasKeyword(UIView *container) {
    if (!container) return NO;
    NSNumber *cached = objc_getAssociatedObject(container, kWXTFContainerScanKey);
    if (cached) return cached.boolValue;
    BOOL has = (WXTFFindKeywordView(container, 0) != nil);
    objc_setAssociatedObject(container, kWXTFContainerScanKey, @(has), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return has;
}

// 判断 label 是否位于「转账浅色容器」内
static BOOL WXTFInTransferContainer(UILabel *label) {
    if (!label) return NO;
    NSNumber *cached = objc_getAssociatedObject(label, kWXTFInTransferKey);
    if (cached) return cached.boolValue;
    UIView *container = WXTFFindLightContainer(label, label.traitCollection);
    BOOL in = container && WXTFContainerHasKeyword(container);
    objc_setAssociatedObject(label, kWXTFInTransferKey, @(in), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return in;
}

#pragma mark - 改色

static void WXTFApplyBlack(UIView *v, UITraitCollection *tc, int depth) {
    if (!v || depth > 20) return;
    if ([v isKindOfClass:[UILabel class]]) {
        UILabel *l = (UILabel *)v;
        if (WXTFNearWhite(l.textColor, tc)) l.textColor = [UIColor blackColor];
        if (l.highlightedTextColor && WXTFNearWhite(l.highlightedTextColor, tc))
            l.highlightedTextColor = [UIColor blackColor];
    } else if ([v isKindOfClass:[UIButton class]]) {
        UIButton *b = (UIButton *)v;
        if (WXTFNearWhite([b titleColorForState:UIControlStateNormal], tc)) {
            [b setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
            [b setTitleColor:[UIColor blackColor] forState:UIControlStateHighlighted];
            [b setTitleColor:[UIColor blackColor] forState:UIControlStateSelected];
            [b setTitleColor:[UIColor blackColor] forState:UIControlStateDisabled];
        }
        if (b.titleLabel && WXTFNearWhite(b.titleLabel.textColor, tc))
            b.titleLabel.textColor = [UIColor blackColor];
    } else {
        @try {
            if ([v respondsToSelector:@selector(setTextColor:)] && [v respondsToSelector:@selector(textColor)]) {
                UIColor *cur = [v valueForKey:@"textColor"];
                if ([cur isKindOfClass:[UIColor class]] && WXTFNearWhite(cur, tc)) {
                    [v setValue:[UIColor blackColor] forKey:@"textColor"];
                }
            }
        } @catch (__unused id e) {}
    }
    UIColor *tint = v.tintColor;
    if (tint && WXTFNearWhite(tint, tc)) v.tintColor = [UIColor blackColor];
    for (UIView *s in v.subviews) WXTFApplyBlack(s, tc, depth + 1);
}

static void WXTFTryFix(UIView *view) {
    if (!view || !view.window) return;
    // 子树里没有转账关键词就立刻返回，保证非转账界面零额外开销
    UIView *kw = WXTFFindKeywordView(view, 0);
    if (!kw) return;
    UIView *container = WXTFFindLightContainer(kw, view.window.traitCollection);
    if (!container) return;
    if (!WXTFContainerHasKeyword(container)) return;
    WXTFApplyBlack(container, container.traitCollection, 0);
    NSLog(@"[WXTransferFont] fixed transfer container: %@", NSStringFromClass([container class]));
}

static void WXTFReschedule(UIView *view) {
    if (!view) return;
    // 文字可能在视图加入后才被设置，多点几次兜底
    NSArray<NSNumber *> *delays = @[@0.06, @0.30, @0.75];
    for (NSNumber *d in delays) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d.doubleValue * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            WXTFTryFix(view);
        });
    }
}

#pragma mark - Hook 安装（纯 runtime，不依赖 Substrate）

static IMP WXTFOrigDidMoveToWindow = NULL;
static IMP WXTFOrigDidMoveToSuperview = NULL;
static IMP WXTFOrigSetTextColor = NULL;

static void WXTFHookDidMoveToWindow(id self, SEL _cmd) {
    if (WXTFOrigDidMoveToWindow) ((void (*)(id, SEL))WXTFOrigDidMoveToWindow)(self, _cmd);
    UIView *v = (UIView *)self;
    if (v.window) WXTFReschedule(v);
}

static void WXTFHookDidMoveToSuperview(id self, SEL _cmd) {
    if (WXTFOrigDidMoveToSuperview) ((void (*)(id, SEL))WXTFOrigDidMoveToSuperview)(self, _cmd);
    UIView *v = (UIView *)self;
    if (v.window) WXTFReschedule(v);
}

// 拦截 UILabel setTextColor:：在转账浅色容器内，白色一律改成黑色
static void WXTFHookSetTextColor(id self, SEL _cmd, UIColor *color) {
    UILabel *l = (UILabel *)self;
    UIColor *use = color;
    if (color && WXTFNearWhite(color, l.traitCollection) && WXTFInTransferContainer(l)) {
        use = [UIColor blackColor];
    }
    if (WXTFOrigSetTextColor) {
        ((void (*)(id, SEL, UIColor *))WXTFOrigSetTextColor)(self, _cmd, use);
    }
}

static BOOL WXTFInstall(Class cls, SEL sel, IMP hook, IMP *out) {
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    const char *types = method_getTypeEncoding(m);
    IMP orig = method_getImplementation(m);
    if (class_addMethod(cls, sel, hook, types)) {
        *out = orig;
        return YES;
    }
    *out = method_setImplementation(m, hook);
    return YES;
}

__attribute__((constructor)) static void WXTFInit(void) {
    NSLog(@"[WXTransferFont] loaded");
    dispatch_async(dispatch_get_main_queue(), ^{
        Class uiview = objc_getClass("UIView");
        Class uilabel = objc_getClass("UILabel");
        if (!uiview || !uilabel) {
            NSLog(@"[WXTransferFont] UIView/UILabel not found");
            return;
        }
        WXTFInstall(uiview, @selector(didMoveToWindow),
                    (IMP)&WXTFHookDidMoveToWindow, &WXTFOrigDidMoveToWindow);
        WXTFInstall(uiview, @selector(didMoveToSuperview),
                    (IMP)&WXTFHookDidMoveToSuperview, &WXTFOrigDidMoveToSuperview);
        WXTFInstall(uilabel, @selector(setTextColor:),
                    (IMP)&WXTFHookSetTextColor, &WXTFOrigSetTextColor);
        NSLog(@"[WXTransferFont] installed");
    });
}
