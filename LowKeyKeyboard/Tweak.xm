//
//  Tweak.xm
//  低调键盘 (LowKeyKeyboard)
//
//  作者：低调
//  适配：iOS 16.0 – 17.x（arm64 / arm64e，rootless & rootful）
//
//  说明：
//  原生键盘的按键由 UIKBKeyView 绘制，键盘底板由 UIKeyboardLayout(Star) 承载。
//  这里不替换键盘逻辑，只重绘“外观”，因此不会影响输入、联想、候选栏。
//

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "Core/LDDThemeManager.h"
#import "Core/LDDTheme.h"

static NSInteger const LDDApplyVersionKey = 0;
static char kLDDAppliedVersionKey;
static char kLDDBackgroundImageViewKey;
static char kLDDOriginalBackgroundColorKey;

static NSInteger gLDDApplyVersion = 1;

#pragma mark - 工具

static BOOL LDDIsEnabled(void) {
    return [LDDThemeManager shared].enabled;
}

static LDDTheme *LDDCurrentTheme(void) {
    return [LDDThemeManager shared].currentTheme;
}

/// 读取按键名（UIKBTree.name）：Return-Key / Shift-Key / Delete-Key / Space-Key ...
static NSString *LDDKeyName(id object) {
    UIView *view = (UIView *)object;
    @try {
        id key = [view valueForKey:@"key"];
        if (!key) return nil;
        id name = [key valueForKey:@"name"];
        if ([name isKindOfClass:[NSString class]]) return name;
        id displayName = [key valueForKey:@"displayName"];
        if ([displayName isKindOfClass:[NSString class]]) return displayName;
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

static void LDDApplyTextColorToView(UIView *view, UIColor *color, UIFont *font) {
    if (!color && !font) return;
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *label = (UILabel *)view;
        if (color) {
            if (label.attributedText.length > 0) {
                NSMutableAttributedString *attr = [label.attributedText mutableCopy];
                [attr addAttribute:NSForegroundColorAttributeName value:color
                             range:NSMakeRange(0, attr.length)];
                label.attributedText = attr;
            }
            label.textColor = color;
        }
        if (font) label.font = font;
        return;
    }
    for (UIView *sub in view.subviews) {
        LDDApplyTextColorToView(sub, color, font);
    }
}

static void LDDApplyStyleToKeyView(id object, LDDTheme *theme) {
    UIView *view = (UIView *)object;
    if (!view || !theme) return;

    NSString *name = LDDKeyName(view);
    LDDKeyStyle *style = LDDStyleForKeyName(theme, name);
    if (!style) return;

    view.backgroundColor = [UIColor clearColor];
    view.opaque = NO;

    CALayer *layer = view.layer;
    layer.cornerRadius = style.cornerRadius;
    if (@available(iOS 13.0, *)) {
        layer.cornerCurve = kCACornerCurveContinuous;
    }
    layer.borderWidth = style.borderWidth;
    layer.borderColor = style.border ? style.border.CGColor : [UIColor clearColor].CGColor;
    layer.masksToBounds = NO;

    // 背景图
    UIImageView *imageView = objc_getAssociatedObject(view, &kLDDBackgroundImageViewKey);
    if (style.backgroundImage) {
        if (!imageView) {
            imageView = [[UIImageView alloc] initWithFrame:view.bounds];
            imageView.contentMode = UIViewContentModeScaleAspectFill;
            imageView.clipsToBounds = YES;
            imageView.userInteractionEnabled = NO;
            imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            imageView.layer.cornerRadius = style.cornerRadius;
            imageView.layer.masksToBounds = YES;
            [view insertSubview:imageView atIndex:0];
            objc_setAssociatedObject(view, &kLDDBackgroundImageViewKey, imageView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        imageView.image = style.backgroundImage;
        imageView.layer.cornerRadius = style.cornerRadius;
        imageView.hidden = NO;
    } else if (imageView) {
        imageView.hidden = YES;
    }

    // 无背景图时用纯色（垫一层子视图，避免覆盖键盘自身的绘制）
    if (!style.backgroundImage) {
        if (!view.backgroundColor || CGColorGetAlpha(view.backgroundColor.CGColor) < 0.01) {
            static char kLDDFillKey;
            UIView *fill = objc_getAssociatedObject(view, &kLDDFillKey);
            if (!fill) {
                fill = [[UIView alloc] initWithFrame:view.bounds];
                fill.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                fill.userInteractionEnabled = NO;
                [view insertSubview:fill atIndex:0];
                objc_setAssociatedObject(view, &kLDDFillKey, fill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            fill.backgroundColor = style.background;
            fill.layer.cornerRadius = style.cornerRadius;
            if (@available(iOS 13.0, *)) fill.layer.cornerCurve = kCACornerCurveContinuous;
            fill.layer.masksToBounds = YES;
        }
    }

    UIFont *font = nil;
    if (theme.fontSize > 0) {
        font = [UIFont fontWithName:theme.fontName ?: @".SFUI-Regular" size:theme.fontSize] ?:
               [UIFont systemFontOfSize:theme.fontSize];
    }
    LDDApplyTextColorToView(view, style.text, font);
    view.tintColor = style.text ?: view.tintColor;
}

/// 键盘底板
static void LDDApplyKeyboardBackground(id object, LDDTheme *theme) {
    UIView *layout = (UIView *)object;
    if (!layout || !theme) return;

    UIView *host = layout.superview ?: layout;
    if (theme.keyboardBackground) {
        host.backgroundColor = theme.keyboardBackground;
        layout.backgroundColor = [UIColor clearColor];
    }

    static char kLDDBGKey;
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

#pragma mark - 刷新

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

static void LDDRefreshKeyboards(BOOL force) {
    if (!LDDIsEnabled()) return;
    LDDTheme *theme = LDDCurrentTheme();
    if (!theme) return;

    NSInteger version = gLDDApplyVersion;
    for (UIWindow *window in [UIApplication sharedApplication].windows) {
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
    LDDTheme *theme = LDDCurrentTheme();
    LDDKeyStyle *style = LDDStyleForKeyName(theme, LDDKeyName(self));
    if (!style) return;
    UIColor *color = highlighted ? (style.pressed ?: style.background) : style.background;
    if (style.backgroundImage) return; // 有贴图时交给系统高亮
    static char kLDDFillKey;
    UIView *fill = objc_getAssociatedObject(self, &kLDDFillKey);
    if (fill) fill.backgroundColor = color;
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
    if (!LDDIsEnabled()) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        LDDRefreshKeyboards(YES);
    });
}

%end

#pragma mark - 初始化

%ctor {
    @autoreleasepool {
        // 只注入包含键盘类的进程，避免无谓地挂在守护进程上
        if (!NSClassFromString(@"UIKeyboardImpl") && !NSClassFromString(@"UIKeyboardLayoutStar")) return;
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
