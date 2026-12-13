//
//  Tweak.xm
//  低调键盘 (LowKeyKeyboard)
//
//  作者：低调
//  适配：iOS 16.0 – 17.x（arm64 / arm64e，rootless & rootful）
//
//  说明：
//  iOS 16 起，原生键盘的键帽背景与字符由 UIKBKeyView 通过 layer.contents
//  位图绘制（见 _keyLayers / displayLayer:），单纯改 backgroundColor 或垫
//  底层 UIView 会被系统位图盖住。因此这里采用"覆盖层 + 自绘字符"方案：
//  在每个按键视图最上层叠加一个圆角背景层与字符标签，完全接管按键外观，
//  不触碰输入逻辑，点击仍由系统按键视图处理。
//

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <unistd.h>
#import <mach-o/dyld.h>
#import "Core/LDDThemeManager.h"
#import "Core/LDDTheme.h"

// iOS 16 键盘窗口控制器（私有类）。键盘出现/布局时它是可靠入口，
// 社区多款 iOS 16 改色 tweak 均通过 hook 它来命中键盘视图层级。
@interface UIInputWindowController : NSObject
- (void)viewDidLoad;
- (void)viewDidAppear:(BOOL)animated;
@end

static char kLDDAppliedVersionKey;
static char kLDDBackgroundImageViewKey;   // 覆盖层（键帽背景）
static char kLDDGlyphLabelKey;            // 自绘字符标签
static char kLDDBGKey;                    // 底板背景图
static char kLDDHostOrigColorKey;         // 底板原背景色

static NSInteger gLDDApplyVersion = 1;
static BOOL gLDDDidDumpHierarchy = NO;

#pragma mark - 基础

static BOOL LDDIsEnabled(void) {
    return [LDDThemeManager shared].enabled;
}

static LDDTheme *LDDCurrentTheme(void) {
    return [LDDThemeManager shared].currentTheme;
}

/// 诊断：把键盘视图层级的所有类名写进日志，用于确认 iOS 16.2 真实键帽类名
static void LDDDumpViewHierarchy(UIView *view, NSInteger depth, NSMutableArray<NSString *> *out, NSInteger *keycapCount) {
    if (!view || depth > 10 || out.count > 250) return;
    NSString *cls = NSStringFromClass([view class]);
    [out addObject:[NSString stringWithFormat:@"%@%@", [@"" stringByPaddingToLength:depth * 2 withString:@" " startingAtIndex:0], cls]];
    if ([cls rangeOfString:@"KBKey"].location != NSNotFound ||
        [cls rangeOfString:@"KeyView"].location != NSNotFound) {
        (*keycapCount)++;
    }
    for (UIView *sub in view.subviews) {
        LDDDumpViewHierarchy(sub, depth + 1, out, keycapCount);
    }
}

/// iOS 16 键帽类不止 UIKBKeyView 一个：还有 UIKBKeyView 的父类/子类变体
/// （如 UIKBKeyViewBase 等）。认死单一类名会漏掉大量键帽。这里做动态识别。
/// 注意必须排除 UIKBKeyplaneView / UIKeyboard*：它们是整块键盘平面，
/// 类名同样含 "KBKey" / "Key"，误判会把整个键盘涂成一整块、字符全丢。
static BOOL LDDIsKeyCapView(UIView *view) {
    if (![view isKindOfClass:[UIView class]]) return NO;
    NSString *cls = NSStringFromClass([view class]);
    if ([cls rangeOfString:@"Keyplane" options:NSCaseInsensitiveSearch].location != NSNotFound) return NO;
    if ([cls rangeOfString:@"Keyboard" options:NSCaseInsensitiveSearch].location != NSNotFound) return NO;
    if ([cls rangeOfString:@"KBKey" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    if ([cls rangeOfString:@"KeyView" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    return NO;
}

static void LDDCountKeyCaps(UIView *view, NSInteger *count) {
    if (!view) return;
    if (LDDIsKeyCapView(view)) (*count)++;
    for (UIView *sub in view.subviews) LDDCountKeyCaps(sub, count);
}

#pragma mark - 弱引用注册表（iOS 16.2 关键）

// iOS 16 起系统键盘改为「进程外渲染」：App 进程里只剩
// UIInputSetHostView -> _UIRemoteKeyboardPlaceholderView 占位视图，
// 真正的 UIKeyboardLayoutStar / UIKBKeyView 在键盘进程（kbd）里。
// 而 kbd 不是 UIApplication 应用，拿不到 UIApplication.windows，
// 所以必须自己登记见过的键盘视图，刷新时直接按登记表来。
static NSHashTable *LDDKeyViewRegistry(void) {
    static NSHashTable *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = [NSHashTable weakObjectsHashTable];
    });
    return table;
}

static NSHashTable *LDDLayoutRegistry(void) {
    static NSHashTable *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = [NSHashTable weakObjectsHashTable];
    });
    return table;
}

/// 安全获取 App 窗口列表：kbd / 守护进程里 UIApplication 可能不存在。
static NSArray<UIWindow *> *LDDAppWindows(void) {
    Class appCls = NSClassFromString(@"UIApplication");
    if (!appCls || ![appCls respondsToSelector:@selector(sharedApplication)]) return @[];
    @try {
        id app = [appCls performSelector:@selector(sharedApplication)];
        if (!app) return @[];
        NSArray *windows = [app valueForKey:@"windows"];
        if ([windows isKindOfClass:[NSArray class]]) return windows;
    } @catch (__unused NSException *e) {}
    return @[];
}

/// 登记键盘布局视图（UIKeyboardLayoutStar 等）
static void LDDRegisterLayout(UIView *view) {
    if (!view) return;
    NSString *cls = NSStringFromClass([view class]);
    if ([cls rangeOfString:@"KeyboardLayout" options:NSCaseInsensitiveSearch].location == NSNotFound) return;
    [LDDLayoutRegistry() addObject:view];
}

/// 递归登记某个子树里的全部键帽
static void LDDRegisterKeyViewsIn(UIView *view) {
    if (!view) return;
    if (LDDIsKeyCapView(view)) [LDDKeyViewRegistry() addObject:view];
    for (UIView *sub in view.subviews) LDDRegisterKeyViewsIn(sub);
}

#pragma mark - 按键名 / 字符

/// 读取按键的 UIKBTree.name（Return-Key / Shift-Key / a / 1 ...）
static NSString *LDDKeyName(id object) {
    @try {
        id key = [object valueForKey:@"key"];
        if (!key) return nil;
        id name = [key valueForKey:@"name"];
        if ([name isKindOfClass:[NSString class]]) return name;
    } @catch (__unused NSException *e) {}
    return nil;
}

static BOOL LDDNameContains(NSString *name, NSArray<NSString *> *keys) {
    if (name.length == 0) return NO;
    for (NSString *k in keys) {
        if ([name rangeOfString:k options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }
    return NO;
}

/// 功能键名 -> 显示的符号
static NSString *LDDGlyphForName(NSString *name) {
    if (!name) return nil;
    NSString *n = [name stringByReplacingOccurrencesOfString:@"-Key" withString:@""];
    NSDictionary *map = @{
        @"Return": @"↵", @"Enter": @"↵", @"Send": @"↵", @"Go": @"↵",
        @"Search": @"↵", @"Done": @"↵",
        @"Shift": @"⇧", @"Delete": @"⌫", @"Backspace": @"⌫",
        @"Globe": @"🌐", @"International": @"🌐", @"Dictation": @"🎤",
        @"Space": @"", @"Caps": @"⇪", @"Caps-Lock": @"⇪", @"Tab": @"⇥"
    };
    NSString *m = map[n];
    if (m) return m;
    if ([n rangeOfString:@"Numbers"].location != NSNotFound) return @"123";
    if ([n rangeOfString:@"Letters"].location != NSNotFound) return @"ABC";
    return n;
}

/// 是否功能键（用于选择样式与字号）
static BOOL LDDIsFunctionKey(id keyView) {
    @try {
        id key = [keyView valueForKey:@"key"];
        id name = [key valueForKey:@"name"];
        if (![name isKindOfClass:[NSString class]]) return NO;
        NSString *n = (NSString *)name;
        if ([n rangeOfString:@"-Key"].location != NSNotFound) return YES;
        if (LDDNameContains(n, @[@"Return", @"Shift", @"Delete", @"Space", @"Globe",
                                 @"Numbers", @"Letters", @"International", @"Dictation",
                                 @"More", @"Caps", @"Tab"])) return YES;
        return n.length > 1; // 多字符的一般是功能键名，单字符才是字母/数字
    } @catch (__unused NSException *e) {}
    return NO;
}

/// 取得按键最终显示的字符
static NSString *LDDKeyGlyph(id keyView) {
    @try {
        id key = [keyView valueForKey:@"key"];
        if (!key) return nil;
        // 功能键：优先用 name 映射成符号，保证统一
        if (LDDIsFunctionKey(keyView)) {
            id name = [key valueForKey:@"name"];
            if ([name isKindOfClass:[NSString class]]) {
                return LDDGlyphForName((NSString *)name);
            }
        }
        // 字符键：representedString / displayString 是用户实际看到的字符
        for (NSString *k in @[@"representedString", @"displayString", @"overrideDisplayString"]) {
            id s = [key valueForKey:k];
            if ([s isKindOfClass:[NSString class]] && ((NSString *)s).length > 0) {
                return (NSString *)s;
            }
        }
        id name = [key valueForKey:@"name"];
        if ([name isKindOfClass:[NSString class]]) return LDDGlyphForName((NSString *)name);
    } @catch (__unused NSException *e) {}
    return nil;
}

/// 兜底取字符：直接读系统键帽内部已有的文字（UILabel / CATextLayer）。
/// iOS 16 上个别键的 UIKBTree.name / representedString 可能取不到，
/// 若不兜底就会画出"有色无字"的空键帽。
static NSString *LDDGlyphFromSystemSubviews(UIView *view, NSInteger depth) {
    if (!view || depth > 4) return nil;
    for (UIView *sub in view.subviews) {
        if (sub.tag == 7788 || sub.tag == 7789 || sub.tag == 7790) continue; // 跳过我们自己的覆盖层/标签
        if ([sub isKindOfClass:[UILabel class]]) {
            NSString *t = ((UILabel *)sub).text;
            if (t.length) return t;
        }
        // CATextLayer（iOS 16 键帽文字常见实现）
        CALayer *layer = sub.layer;
        if ([layer isKindOfClass:[CATextLayer class]]) {
            id s = [(CATextLayer *)layer string];
            if ([s isKindOfClass:[NSString class]] && ((NSString *)s).length) return s;
        }
        NSString *r = LDDGlyphFromSystemSubviews(sub, depth + 1);
        if (r.length) return r;
    }
    // 自身 layer 如果就是 CATextLayer
    if ([view.layer isKindOfClass:[CATextLayer class]]) {
        id s = [(CATextLayer *)view.layer string];
        if ([s isKindOfClass:[NSString class]]) return s;
    }
    return nil;
}

static LDDKeyStyle *LDDStyleForKeyName(LDDTheme *theme, NSString *name) {    if (!theme) return nil;
    if (LDDNameContains(name, @[@"Return", @"Enter", @"Send", @"Go", @"Search", @"Done"])) {
        return theme.returnKeyStyle;
    }
    if (LDDNameContains(name, @[@"Shift", @"Delete", @"Backspace", @"More", @"International",
                                @"Dictation", @"Emoji", @"Keyboard", @"Numbers", @"Letters",
                                @"Symbol", @"Caps"])) {
        return theme.specialKeyStyle;
    }
    return theme.keyStyle;
}

#pragma mark - 键帽渲染（覆盖层 + 自绘字符）

static void LDDApplyStyleToKeyView(id object, LDDTheme *theme) {
    UIView *view = (UIView *)object;
    if (!view || !theme) return;

    // 先确定要绘制的字符：拿不到就保持系统原生，绝不画"有色无字"的空键帽
    NSString *glyph = LDDKeyGlyph(view);
    if (glyph.length == 0) glyph = LDDGlyphFromSystemSubviews(view, 0);
    if (glyph.length == 0) {
        UIView *oldCover = objc_getAssociatedObject(view, &kLDDBackgroundImageViewKey);
        if (oldCover) oldCover.hidden = YES;
        UILabel *oldLabel = objc_getAssociatedObject(view, &kLDDGlyphLabelKey);
        if (oldLabel) oldLabel.hidden = YES;
        return;
    }

    NSString *name = LDDKeyName(view);
    LDDKeyStyle *style = LDDStyleForKeyName(theme, name);
    if (!style) return;

    // ---- 覆盖层：键帽背景（放在最上层，盖住系统位图绘制）----
    UIView *cover = objc_getAssociatedObject(view, &kLDDBackgroundImageViewKey);
    if (!cover) {
        cover = [[UIView alloc] initWithFrame:view.bounds];
        cover.userInteractionEnabled = NO;
        cover.tag = 7790;
        cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        cover.layer.masksToBounds = YES;
        [view addSubview:cover];
        objc_setAssociatedObject(view, &kLDDBackgroundImageViewKey, cover, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // iOS 16 系统在 layoutSubviews 里会把键帽图层重新置顶，这里强制把覆盖层
    // 与字符标签提到最前，确保真正盖住系统位图。
    [view bringSubviewToFront:cover];
    cover.frame = view.bounds;
    cover.layer.cornerRadius = style.cornerRadius;
    if (@available(iOS 13.0, *)) cover.layer.cornerCurve = kCACornerCurveContinuous;
    cover.layer.borderWidth = style.borderWidth;
    cover.layer.borderColor = style.border ? style.border.CGColor : [UIColor clearColor].CGColor;

    UIImageView *iv = [cover viewWithTag:7788];
    if (style.backgroundImage) {
        if (!iv) {
            iv = [[UIImageView alloc] initWithFrame:cover.bounds];
            iv.tag = 7788;
            iv.contentMode = UIViewContentModeScaleAspectFill;
            iv.clipsToBounds = YES;
            iv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [cover addSubview:iv];
        }
        iv.image = style.backgroundImage;
        iv.hidden = NO;
        cover.backgroundColor = [UIColor clearColor];
    } else {
        if (iv) iv.hidden = YES;
        cover.backgroundColor = style.background ?: [UIColor clearColor];
    }
    cover.hidden = NO;

    // ---- 自绘字符 ----
    UILabel *label = objc_getAssociatedObject(view, &kLDDGlyphLabelKey);
    if (!label) {
        label = [[UILabel alloc] initWithFrame:view.bounds];
        label.textAlignment = NSTextAlignmentCenter;
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        label.userInteractionEnabled = NO;
        label.adjustsFontSizeToFitWidth = YES;
        label.minimumScaleFactor = 0.6;
        label.tag = 7789;
        [view addSubview:label];
        objc_setAssociatedObject(view, &kLDDGlyphLabelKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [view bringSubviewToFront:label];
    label.frame = view.bounds;
    label.text = glyph;
    label.textColor = style.text ?: [UIColor labelColor];
    CGFloat size = theme.fontSize > 0 ? theme.fontSize : (LDDIsFunctionKey(view) ? 16.0 : 21.0);
    UIFont *font = theme.fontName.length ? [UIFont fontWithName:theme.fontName size:size] : nil;
    label.font = font ?: [UIFont systemFontOfSize:size weight:UIFontWeightMedium];
    label.hidden = (glyph.length == 0);
}

#pragma mark - 键盘底板

static void LDDApplyKeyboardBackground(id object, LDDTheme *theme) {
    UIView *layout = (UIView *)object;
    if (!layout || !theme) return;

    UIView *host = layout.superview ?: layout;
    if (theme.keyboardBackground || theme.keyboardBackgroundImage) {
        UIColor *orig = objc_getAssociatedObject(host, &kLDDHostOrigColorKey);
        if (!orig) {
            objc_setAssociatedObject(host, &kLDDHostOrigColorKey,
                                     host.backgroundColor ?: [UIColor clearColor],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (theme.keyboardBackground) {
            host.backgroundColor = theme.keyboardBackground;
            layout.backgroundColor = [UIColor clearColor];
        }
    }

    UIImageView *bgView = objc_getAssociatedObject(host, &kLDDBGKey);
    if (theme.keyboardBackgroundImage) {
        if (!bgView) {
            bgView = [[UIImageView alloc] initWithFrame:host.bounds];
            bgView.contentMode = UIViewContentModeScaleAspectFill;
            bgView.clipsToBounds = YES;
            bgView.userInteractionEnabled = NO;
            bgView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [host insertSubview:bgView atIndex:0];
            objc_setAssociatedObject(host, &kLDDBGKey, bgView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        bgView.image = theme.keyboardBackgroundImage;
        bgView.hidden = NO;
    } else if (bgView) {
        bgView.hidden = YES;
    }
}

static void LDDRestoreKeyboardBackground(id object) {
    UIView *layout = (UIView *)object;
    if (!layout) return;
    UIView *host = layout.superview ?: layout;
    UIColor *orig = objc_getAssociatedObject(host, &kLDDHostOrigColorKey);
    if (orig) {
        host.backgroundColor = orig;
        objc_setAssociatedObject(host, &kLDDHostOrigColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIImageView *bgView = objc_getAssociatedObject(host, &kLDDBGKey);
    bgView.hidden = YES;
}

#pragma mark - 刷新 / 清理

static void LDDApplyRecursively(id object, LDDTheme *theme, NSInteger version, BOOL force) {
    UIView *view = (UIView *)object;
    if (!view) return;
    if (LDDIsKeyCapView(view)) {
        NSNumber *applied = objc_getAssociatedObject(view, &kLDDAppliedVersionKey);
        if (force || applied.integerValue != version) {
            LDDApplyStyleToKeyView(view, theme);
            objc_setAssociatedObject(view, &kLDDAppliedVersionKey, @(version), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    for (UIView *sub in [view.subviews copy]) {
        LDDApplyRecursively(sub, theme, version, force);
    }
}

static void LDDRemoveOverridesInView(UIView *view) {
    if (LDDIsKeyCapView(view)) {
        UIView *cover = objc_getAssociatedObject(view, &kLDDBackgroundImageViewKey);
        [cover removeFromSuperview];
        objc_setAssociatedObject(view, &kLDDBackgroundImageViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UILabel *label = objc_getAssociatedObject(view, &kLDDGlyphLabelKey);
        [label removeFromSuperview];
        objc_setAssociatedObject(view, &kLDDGlyphLabelKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(view, &kLDDAppliedVersionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    for (UIView *sub in [view.subviews copy]) {
        LDDRemoveOverridesInView(sub);
    }
}

/// 递归查找键盘布局视图（UIKeyboardLayoutStar / UIKeyboardLayout）并应用底板。
/// iOS 16 里键盘布局视图可能嵌在多层级容器下，直接遍历 window.subviews 会漏。
static void LDDApplyLayoutsRecursively(UIView *view, BOOL restore, LDDTheme *theme) {
    if (!view) return;
    NSString *cls = NSStringFromClass([view class]);
    BOOL isLayout = ([cls rangeOfString:@"UIKeyboardLayout"].location != NSNotFound);
    if (isLayout) {
        if (restore) {
            LDDRestoreKeyboardBackground(view);
        } else {
            LDDApplyKeyboardBackground(view, theme);
        }
    }
    for (UIView *sub in [view.subviews copy]) {
        LDDApplyLayoutsRecursively(sub, restore, theme);
    }
}

/// 社区在 iOS 16 无根越狱上验证有效的兜底：直接改 UIInputSetHostView（键盘容器）
/// 的背景色。即使键帽覆盖层未能命中，底板颜色也会立刻变化，作为可见反馈与
/// hook/偏好链路的活体检测。
static void LDDApplyHostViewBackground(UIView *view, UIColor *color, BOOL restore,
                                       NSMutableSet *visited) {
    if (!view || [visited containsObject:view]) return;
    [visited addObject:view];
    NSString *cls = NSStringFromClass([view class]);
    if ([cls rangeOfString:@"UIInputSetHostView"].location != NSNotFound) {
        if (restore) {
            UIColor *orig = objc_getAssociatedObject(view, &kLDDHostOrigColorKey);
            view.backgroundColor = orig ?: [UIColor clearColor];
        } else {
            UIColor *orig = objc_getAssociatedObject(view, &kLDDHostOrigColorKey);
            if (!orig) {
                objc_setAssociatedObject(view, &kLDDHostOrigColorKey,
                                         view.backgroundColor ?: [UIColor clearColor],
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (color) view.backgroundColor = color;
        }
    }
    for (UIView *sub in view.subviews) {
        LDDApplyHostViewBackground(sub, color, restore, visited);
    }
}

static void LDDRemoveOverrideForKeyView(UIView *view) {
    if (!view) return;
    UIView *cover = objc_getAssociatedObject(view, &kLDDBackgroundImageViewKey);
    [cover removeFromSuperview];
    objc_setAssociatedObject(view, &kLDDBackgroundImageViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UILabel *label = objc_getAssociatedObject(view, &kLDDGlyphLabelKey);
    [label removeFromSuperview];
    objc_setAssociatedObject(view, &kLDDGlyphLabelKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(view, &kLDDAppliedVersionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void LDDRefreshKeyboards(BOOL force) {
    NSArray<UIWindow *> *windows = LDDAppWindows();

    BOOL enabled = LDDIsEnabled();
    LDDTheme *theme = LDDCurrentTheme();
    LDDDiagLog(@"[refresh] enabled=%d theme=%@ windows=%lu force=%d keys=%lu layouts=%lu",
               enabled, theme.name ?: @"(nil)", (unsigned long)windows.count, force,
               (unsigned long)LDDKeyViewRegistry().allObjects.count,
               (unsigned long)LDDLayoutRegistry().allObjects.count);

    if (!enabled) {
        // 关闭开关：立即清理覆盖层，恢复系统原生外观
        for (UIWindow *window in windows) {
            LDDRemoveOverridesInView(window);
            LDDApplyLayoutsRecursively(window, YES, nil);
            NSMutableSet *visited = [NSMutableSet set];
            LDDApplyHostViewBackground(window, nil, YES, visited);
        }
        for (UIView *keyView in [LDDKeyViewRegistry() allObjects]) {
            LDDRemoveOverrideForKeyView(keyView);
            objc_setAssociatedObject(keyView, &kLDDAppliedVersionKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        for (UIView *layout in [LDDLayoutRegistry() allObjects]) {
            LDDRestoreKeyboardBackground(layout);
        }
        return;
    }

    if (!theme) return;

    NSInteger version = gLDDApplyVersion;
    NSInteger totalKeys = 0;

    // 1) App 进程：常规窗口遍历（按钮、宿主视图等）
    for (UIWindow *window in windows) {
        LDDApplyRecursively(window, theme, version, force);
        LDDApplyLayoutsRecursively(window, NO, theme);
        NSMutableSet *visited = [NSMutableSet set];
        LDDApplyHostViewBackground(window, theme.keyboardBackground, NO, visited);
    }

    // 2) 键盘进程：按登记表直接应用（这里是 iOS 16 键盘真正所在处）
    for (UIView *keyView in [LDDKeyViewRegistry() allObjects]) {
        if (![keyView isKindOfClass:[UIView class]]) continue;
        if (!keyView.window) continue;   // 已退场的键帽不再处理
        NSNumber *applied = objc_getAssociatedObject(keyView, &kLDDAppliedVersionKey);
        if (force || applied.integerValue != version) {
            LDDApplyStyleToKeyView(keyView, theme);
            objc_setAssociatedObject(keyView, &kLDDAppliedVersionKey, @(version),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        totalKeys++;
    }
    for (UIView *layout in [LDDLayoutRegistry() allObjects]) {
        if (![layout isKindOfClass:[UIView class]]) continue;
        LDDApplyKeyboardBackground(layout, theme);
    }

    LDDDiagLog(@"[refresh] keycaps matched=%ld (registry=%lu)",
               (long)totalKeys, (unsigned long)LDDKeyViewRegistry().allObjects.count);
}

static void LDDPreferencesChanged(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    gLDDApplyVersion += 1;
    LDDInvalidatePrefsCache();
    dispatch_async(dispatch_get_main_queue(), ^{
        [[LDDThemeManager shared] reloadThemes];
        LDDRefreshKeyboards(YES);
    });
}

#pragma mark - Hooks

static BOOL gLDDLoggedKeyHook = NO;
static BOOL gLDDLoggedLayoutDump = NO;

// 键帽容器：比逐个 UIKBKeyView 更可靠。iOS 16 的键帽可能由子类实现
// layoutSubviews，基类 hook 不一定被调用；从 keyplane 往下整棵子树刷一遍，
// 类名识别用启发式，能覆盖不同版本的真实类名差异。
%hook UIKBKeyplaneView

- (void)layoutSubviews {
    %orig;
    @try {
        LDDRegisterKeyViewsIn((UIView *)self);
        if (!gLDDLoggedKeyHook) {
            gLDDLoggedKeyHook = YES;
            LDDDiagLog(@"[hook] UIKBKeyplaneView layoutSubviews first fired");
        }
        if (!LDDIsEnabled()) return;
        LDDTheme *theme = LDDCurrentTheme();
        if (!theme) return;
        LDDApplyRecursively((UIView *)self, theme, gLDDApplyVersion, NO);
    } @catch (__unused NSException *e) {}
}

%end

%hook UIKBKeyView

- (void)didMoveToWindow {
    %orig;
    [LDDKeyViewRegistry() addObject:self];
}

- (void)layoutSubviews {
    %orig;
    [LDDKeyViewRegistry() addObject:self];
    if (!gLDDLoggedKeyHook) {
        gLDDLoggedKeyHook = YES;
        LDDDiagLog(@"[hook] UIKBKeyView layoutSubviews first fired (this process owns keyboard views)");
    }
    @try {
        if (!LDDIsEnabled()) return;
        LDDTheme *theme = LDDCurrentTheme();
        if (!theme) return;
        LDDApplyStyleToKeyView(self, theme);
        objc_setAssociatedObject(self, &kLDDAppliedVersionKey, @(gLDDApplyVersion), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } @catch (__unused NSException *e) {}
}

- (void)setHighlighted:(BOOL)highlighted {
    %orig;
    if (!LDDIsEnabled()) return;
    UIView *cover = objc_getAssociatedObject(self, &kLDDBackgroundImageViewKey);
    if (!cover || [cover viewWithTag:7788]) return; // 贴图时交给系统高亮
    LDDTheme *theme = LDDCurrentTheme();
    if (!theme) return;
    LDDKeyStyle *style = LDDStyleForKeyName(theme, LDDKeyName(self));
    if (!style) return;
    cover.backgroundColor = highlighted ? (style.pressed ?: style.background) : style.background;
}

%end

%hook UIKeyboardLayoutStar

- (void)layoutSubviews {
    %orig;
    LDDRegisterLayout((UIView *)self);
    if (!gLDDLoggedLayoutDump) {
        gLDDLoggedLayoutDump = YES;
        NSMutableArray *lines = [NSMutableArray array];
        NSInteger keycaps = 0;
        LDDDumpViewHierarchy((UIView *)self, 0, lines, &keycaps);
        LDDDiagLog(@"[dump] keyboard layout tree, keycap-like=%ld, total lines=%lu\n%@",
                   (long)keycaps, (unsigned long)lines.count,
                   [lines componentsJoinedByString:@"\n"]);
    }
    @try {
        if (!LDDIsEnabled()) return;
        LDDApplyKeyboardBackground(self, LDDCurrentTheme());
        LDDApplyRecursively(self, LDDCurrentTheme(), gLDDApplyVersion, NO);
    } @catch (__unused NSException *e) {}
}

%end

%hook UIKeyboardLayout

- (void)layoutSubviews {
    %orig;
    LDDRegisterLayout((UIView *)self);
    @try {
        if (!LDDIsEnabled()) return;
        LDDApplyKeyboardBackground(self, LDDCurrentTheme());
    } @catch (__unused NSException *e) {}
}

%end

%hook UIKeyboardImpl

- (void)setKeyboardState:(id)state {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        LDDRefreshKeyboards(YES);
    });
}

%end

// iOS 16 键盘视图由 UIInputWindowController 承载。这是社区多款改色 tweak
// 在 iOS 16 验证有效的入口：键盘显示 / 布局变化后从这里向下遍历整个层级，
// 比只 hook 键帽 view 更可靠，能覆盖更换输入法、弹出/收起等场景。
%hook UIInputWindowController

- (void)viewDidLoad {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{
        LDDRefreshKeyboards(YES);
    });
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    LDDDiagLog(@"[hook] UIInputWindowController viewDidAppear, enabled=%d", LDDIsEnabled());
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            // 记录当前输入法标识：若是 com.tencent.xin.keyboard / com.baidu... 等
            // 第三方输入法，键盘根本不是系统键盘，任何 UIKBKeyView 主题都不会生效。
            Class c = NSClassFromString(@"UIKeyboardInputModeController");
            if (c && [c respondsToSelector:@selector(sharedInputModeController)]) {
                id ctrl = [c performSelector:@selector(sharedInputModeController)];
                id mode = [ctrl valueForKey:@"currentInputMode"];
                id ident = [mode valueForKey:@"identifier"];
                LDDDiagLog(@"[diag] current inputMode=%@", ident ?: @"(nil)");
            }
            BOOL remote = NSClassFromString(@"_UIRemoteKeyboardPlaceholderView") != Nil;
            if (remote) LDDDiagLog(@"[diag] keyboard is out-of-process (placeholder exists)");
        } @catch (__unused NSException *e) {}

        LDDRefreshKeyboards(YES);
        // 只 dump 一次 App 侧键盘视图层级，确认真实类名
        if (!gLDDDidDumpHierarchy) {
            gLDDDidDumpHierarchy = YES;
            NSMutableArray *lines = [NSMutableArray array];
            NSInteger keycaps = 0;
            for (UIWindow *window in LDDAppWindows()) {
                [lines addObject:[NSString stringWithFormat:@"WINDOW %@", NSStringFromClass([window class])]];
                LDDDumpViewHierarchy(window, 0, lines, &keycaps);
            }
            LDDDiagLog(@"[dump] keycap-like classes=%ld\n%@", (long)keycaps,
                       [lines componentsJoinedByString:@"\n"]);
        }
    });
}

%end

#pragma mark - 初始化

%ctor {
    @autoreleasepool {
        char exePath[1024] = {0};
        uint32_t exeSize = sizeof(exePath);
        _NSGetExecutablePath(exePath, &exeSize);
        NSString *bundleID = [NSBundle mainBundle].bundleIdentifier ?: @"(nil)";
        LDDDiagLog(@"[ctor] pid=%d exe=%s bundle=%@ uiapp=%d keyview=%d",
                   getpid(), exePath, bundleID,
                   NSClassFromString(@"UIApplication") ? 1 : 0,
                   NSClassFromString(@"UIKBKeyView") ? 1 : 0);
        // 注意：不能在启动时因"键盘类尚未加载"而早退，否则 Darwin 通知
        // 无法注册，导致换肤必须注销才生效。通知注册与类是否加载无关。
        [LDDThemeManager shared];
        LDDDiagLog(@"[ctor] manager ready, enabled=%d theme=%@",
                   [LDDThemeManager shared].enabled, [LDDThemeManager shared].currentTheme.name ?: @"nil");
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL, LDDPreferencesChanged,
                                        (__bridge CFStringRef)LDDThemeDidChangeNotification,
                                        NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL, LDDPreferencesChanged,
                                        (__bridge CFStringRef)LDDSwitchStateDidChangeNotification,
                                        NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    }
}
