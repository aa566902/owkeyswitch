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
#import "Core/LDDThemeManager.h"
#import "Core/LDDTheme.h"

static char kLDDAppliedVersionKey;
static char kLDDBackgroundImageViewKey;   // 覆盖层（键帽背景）
static char kLDDGlyphLabelKey;            // 自绘字符标签
static char kLDDBGKey;                    // 底板背景图
static char kLDDHostOrigColorKey;         // 底板原背景色

static NSInteger gLDDApplyVersion = 1;

#pragma mark - 基础

static BOOL LDDIsEnabled(void) {
    return [LDDThemeManager shared].enabled;
}

static LDDTheme *LDDCurrentTheme(void) {
    return [LDDThemeManager shared].currentTheme;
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

static LDDKeyStyle *LDDStyleForKeyName(LDDTheme *theme, NSString *name) {
    if (!theme) return nil;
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

    NSString *name = LDDKeyName(view);
    LDDKeyStyle *style = LDDStyleForKeyName(theme, name);
    if (!style) return;

    // ---- 覆盖层：键帽背景（放在最上层，盖住系统位图绘制）----
    UIView *cover = objc_getAssociatedObject(view, &kLDDBackgroundImageViewKey);
    if (!cover) {
        cover = [[UIView alloc] initWithFrame:view.bounds];
        cover.userInteractionEnabled = NO;
        cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        cover.layer.masksToBounds = YES;
        [view addSubview:cover];
        objc_setAssociatedObject(view, &kLDDBackgroundImageViewKey, cover, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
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
    NSString *glyph = LDDKeyGlyph(view);
    UILabel *label = objc_getAssociatedObject(view, &kLDDGlyphLabelKey);
    if (!label) {
        label = [[UILabel alloc] initWithFrame:view.bounds];
        label.textAlignment = NSTextAlignmentCenter;
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        label.userInteractionEnabled = NO;
        label.adjustsFontSizeToFitWidth = YES;
        label.minimumScaleFactor = 0.6;
        [view addSubview:label];
        objc_setAssociatedObject(view, &kLDDGlyphLabelKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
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
    if ([view isKindOfClass:NSClassFromString(@"UIKBKeyView")]) {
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
    if ([view isKindOfClass:NSClassFromString(@"UIKBKeyView")]) {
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

static void LDDRefreshKeyboards(BOOL force) {
    NSArray<UIWindow *> *windows = [UIApplication sharedApplication].windows;

    if (!LDDIsEnabled()) {
        // 关闭开关：立即清理覆盖层，恢复系统原生外观
        for (UIWindow *window in windows) {
            LDDRemoveOverridesInView(window);
            for (UIView *sub in window.subviews) {
                if ([sub isKindOfClass:NSClassFromString(@"UIKeyboardLayoutStar")] ||
                    [sub isKindOfClass:NSClassFromString(@"UIKeyboardLayout")]) {
                    LDDRestoreKeyboardBackground(sub);
                }
            }
        }
        return;
    }

    LDDTheme *theme = LDDCurrentTheme();
    if (!theme) return;

    NSInteger version = gLDDApplyVersion;
    for (UIWindow *window in windows) {
        LDDApplyRecursively(window, theme, version, force);
        for (UIView *sub in window.subviews) {
            if ([sub isKindOfClass:NSClassFromString(@"UIKeyboardLayoutStar")] ||
                [sub isKindOfClass:NSClassFromString(@"UIKeyboardLayout")]) {
                LDDApplyKeyboardBackground(sub, theme);
            }
        }
    }
}

static void LDDPreferencesChanged(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    gLDDApplyVersion += 1;
    dispatch_async(dispatch_get_main_queue(), ^{
        LDDRefreshKeyboards(YES);
    });
}

#pragma mark - Hooks

%hook UIKBKeyView

- (void)layoutSubviews {
    %orig;
    if (!LDDIsEnabled()) return;
    LDDTheme *theme = LDDCurrentTheme();
    if (!theme) return;
    LDDApplyStyleToKeyView(self, theme);
    objc_setAssociatedObject(self, &kLDDAppliedVersionKey, @(gLDDApplyVersion), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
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
    if (!LDDIsEnabled()) return;
    LDDApplyKeyboardBackground(self, LDDCurrentTheme());
    LDDApplyRecursively(self, LDDCurrentTheme(), gLDDApplyVersion, NO);
}

%end

%hook UIKeyboardLayout

- (void)layoutSubviews {
    %orig;
    if (!LDDIsEnabled()) return;
    LDDApplyKeyboardBackground(self, LDDCurrentTheme());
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

#pragma mark - 初始化

%ctor {
    @autoreleasepool {
        // 注意：不能在启动时因"键盘类尚未加载"而早退，否则 Darwin 通知
        // 无法注册，导致换肤必须注销才生效。通知注册与类是否加载无关。
        [LDDThemeManager shared];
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
