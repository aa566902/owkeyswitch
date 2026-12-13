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

// 设置面板用到的 Preferences.framework 私有类。这里只做编译期声明，
// 不产生任何实现；运行时它们在 Preferences 进程里由系统提供。
@interface PSListController : UIViewController
- (NSArray *)specifiers;
- (id)specifier;
- (id)parentController;
@end

@interface PSSpecifier : NSObject
+ (instancetype)preferenceSpecifierNamed:(NSString *)name
                                 target:(id)target
                                    set:(SEL)set
                                    get:(SEL)get
                                 detail:(Class)detail
                                   cell:(NSInteger)cell
                                   edit:(Class)edit;
- (NSString *)name;
- (id)propertyForKey:(NSString *)key;
- (void)setProperty:(id)value forKey:(NSString *)key;
@end

@interface PSTableCell : NSObject
+ (NSInteger)cellTypeFromString:(NSString *)string;
@end

static char kLDDAppliedVersionKey;
static char kLDDBackgroundImageViewKey;   // 覆盖层（键帽背景）
static char kLDDGlyphLabelKey;            // 自绘字符标签
static char kLDDBGKey;                    // 底板背景图
static char kLDDHostOrigColorKey;         // 底板原背景色
static char kLDDLayoutOrigColorKey;       // 键盘平面原背景色

static NSInteger gLDDApplyVersion = 1;
static BOOL gLDDDidDumpHierarchy = NO;

static NSArray<NSDictionary *> *LDDKeyplaneKeyRects(UIView *layout);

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

/// 严格识别"真正的一颗键帽"。
///
/// 1.0.5 用的是类名子串匹配（含 "KBKey" / "KeyView"），会把键盘里的容器视图、
/// 内容视图一并当成键帽——给容器加一层覆盖层，就等于把整块键盘刷成一整片纯色，
/// 于是"键盘消失"。这里改为：必须是 UIKBKeyView 及其子类，且尺寸落在一颗键的
/// 合理范围内，双条件同时满足才算键帽。宁可漏，不可误伤。
static BOOL LDDIsKeyCapView(UIView *view) {
    if (!view) return NO;
    NSString *cls = NSStringFromClass([view class]);
    // 只接受 UIKBKeyView 及其子类（不同 iOS 版本键帽类名会有后缀差异），
    // 前缀判断可覆盖 UIKBKeyViewiOS16 一类变体；UIKBKeyplaneView 前缀不同，天然排除。
    if (![cls hasPrefix:@"UIKBKeyView"]) return NO;
    if ([cls rangeOfString:@"Keyplane" options:NSCaseInsensitiveSearch].location != NSNotFound) return NO;

    // 按键预览气泡 / 放大镜 / 候选浮层：这些也是 UIKBKeyView，但尺寸会被
    // transform 或 frame 放大，套上我们的覆盖层就会变成一大块黑底，
    // 里面还显示内部布局名（Latin-Small-Letter-Small-Display）。
    static NSArray<NSString *> *excludedWords;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        excludedWords = @[@"Popup", @"Popover", @"Magnifier", @"Callout", @"Prediction", @"Overlay"];
    });
    for (NSString *word in excludedWords) {
        if ([cls rangeOfString:word options:NSCaseInsensitiveSearch].location != NSNotFound) return NO;
    }
    UIView *ancestor = view.superview;
    for (NSInteger depth = 0; ancestor && depth < 4; depth++, ancestor = ancestor.superview) {
        NSString *acls = NSStringFromClass([ancestor class]);
        for (NSString *word in excludedWords) {
            if ([acls rangeOfString:word options:NSCaseInsensitiveSearch].location != NSNotFound) return NO;
        }
    }
    // 被缩放过的键帽（预览气泡常用 transform 放大）：bounds 没变但视觉很大
    CATransform3D t = view.layer.transform;
    if (fabs(t.m11 - 1.0) > 0.12 || fabs(t.m22 - 1.0) > 0.12) return NO;

    CGSize size = view.bounds.size;
    if (size.width < 16.0 || size.width > 280.0) return NO;
    if (size.height < 22.0 || size.height > 120.0) return NO;
    return YES;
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
    // 兜底前先排掉 iOS 内部布局名：Latin-Small-Letter-Small-Display、
    // More-Key、Emoji-Key 之类。它们是键盘树里的节点名，不是给用户看的字符，
    // 原样画到键帽上就是用户看到的「一行代码」。
    if ([n rangeOfString:@"-"].location != NSNotFound) return nil;
    if (n.length > 8) return nil;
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

// 重入锁：覆盖层的 frame / 层级变更会再次触发布局，若不加锁，
// 布局回调 -> 改子视图 -> 触发布局 -> 布局回调 会形成无限递归，
// 直接把键盘进程 kbd 卡死（表现为"选了皮肤之后键盘整块不见了"）。
static BOOL gLDDInKeyStyle = NO;

/// 相对亮度（0 黑 ~ 1 白），用于自动修正"皮肤色和底板色撞色"的问题
static CGFloat LDDRelativeLuminance(UIColor *color) {
    if (!color || ![color isKindOfClass:[UIColor class]]) return -1;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 0, alpha = 0;
        if ([color getWhite:&w alpha:&alpha]) { r = g = b = w; }
        else return -1;
    }
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

static void LDDApplyStyleToKeyView(id object, LDDTheme *theme) {
    UIView *view = (UIView *)object;
    if (!view || !theme) return;
    // 原生皮肤：什么都不画。已存在的覆盖层由 LDDRefreshKeyboards 的还原分支清理。
    if (theme.systemDefault) return;
    if (gLDDInKeyStyle) return;
    if (!LDDIsKeyCapView(view)) {
        // 视图已经不再是普通键帽（按键预览气泡、放大镜、被放大的临时层）：
        // 必须把之前加的覆盖层藏掉。否则它的 autoresizingMask 会跟着放大，
        // 变成压在键盘上的一大块纯色面板。
        UIView *oldCover = objc_getAssociatedObject(view, &kLDDBackgroundImageViewKey);
        if (oldCover) oldCover.hidden = YES;
        UILabel *oldLabel = objc_getAssociatedObject(view, &kLDDGlyphLabelKey);
        if (oldLabel) oldLabel.hidden = YES;
        return;
    }

    gLDDInKeyStyle = YES;

    NSString *name = LDDKeyName(view);
    LDDKeyStyle *style = LDDStyleForKeyName(theme, name);

    // 先确定要绘制的字符：拿不到就保持系统原生，绝不画"有色无字"的空键帽
    NSString *glyph = LDDKeyGlyph(view);
    if (glyph.length == 0) glyph = LDDGlyphFromSystemSubviews(view, 0);

    // 逐键贴图（skin.json 的 keys）：图片本身已经包含键帽底色和字符。
    // 命中时不再自绘字符，否则会和图里的字叠成重影。
    NSMutableArray<NSString *> *imageCandidates = [NSMutableArray array];
    if (name.length) [imageCandidates addObject:name];
    if (glyph.length) [imageCandidates addObject:glyph];
    UIImage *keyImage = [theme keyImageForNames:imageCandidates];
    BOOL perKeyImage = (keyImage != nil);

    // 没有任何背景定义（色和贴图都缺）时不做覆盖，保留系统原生外观。
    // 否则会得到"透明键帽 + 孤立字符"，视觉上就是键盘消失了。
    BOOL hasBackground = (style.background != nil || style.backgroundImage != nil || perKeyImage);
    if ((glyph.length == 0 && !perKeyImage) || !style || !hasBackground) {
        UIView *oldCover = objc_getAssociatedObject(view, &kLDDBackgroundImageViewKey);
        if (oldCover) oldCover.hidden = YES;
        UILabel *oldLabel = objc_getAssociatedObject(view, &kLDDGlyphLabelKey);
        if (oldLabel) oldLabel.hidden = YES;
        gLDDInKeyStyle = NO;
        return;
    }

    // ---- 覆盖层：键帽背景（盖住系统位图绘制）----
    UIView *cover = objc_getAssociatedObject(view, &kLDDBackgroundImageViewKey);
    if (!cover) {
        cover = [[UIView alloc] initWithFrame:(CGRect){CGPointZero, view.bounds.size}];
        cover.userInteractionEnabled = NO;
        cover.tag = 7790;
        cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        cover.layer.masksToBounds = YES;
        // 用 zPosition 抬到同级最前，不调用 bringSubviewToFront：
        // 后者会改动子视图顺序并触发布局，是卡死键盘的主因之一。
        cover.layer.zPosition = 900;
        [view addSubview:cover];
        objc_setAssociatedObject(view, &kLDDBackgroundImageViewKey, cover, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!CGSizeEqualToSize(cover.frame.size, view.bounds.size)) {
        cover.frame = (CGRect){CGPointZero, view.bounds.size};
    }
    cover.layer.cornerRadius = perKeyImage ? 0.0 : style.cornerRadius;
    if (@available(iOS 13.0, *)) cover.layer.cornerCurve = kCACornerCurveContinuous;

    // 键帽色与键盘底板色撞色时自动补一条细描边，否则整块键盘会糊成一片、
    // 看起来就像"键盘不见了"。逐键贴图自带描边，不再重叠。
    UIColor *borderColor = style.border;
    CGFloat borderWidth = style.borderWidth;
    if (perKeyImage) {
        borderWidth = 0.0;
        borderColor = [UIColor clearColor];
    } else if (!borderColor) {
        CGFloat keyL = LDDRelativeLuminance(style.background);
        CGFloat kbL  = LDDRelativeLuminance(theme.keyboardBackground);
        if (keyL >= 0 && kbL >= 0 && fabs(keyL - kbL) < 0.05) {
            borderColor = (keyL > 0.5) ? [UIColor colorWithWhite:0.0 alpha:0.18]
                                       : [UIColor colorWithWhite:1.0 alpha:0.22];
            borderWidth = 0.8;
        }
    }
    cover.layer.borderWidth = borderWidth;
    cover.layer.borderColor = borderColor ? borderColor.CGColor : [UIColor clearColor].CGColor;

    UIImageView *iv = [cover viewWithTag:7788];
    UIImage *coverImage = perKeyImage ? keyImage : style.backgroundImage;
    if (coverImage) {
        if (!iv) {
            iv = [[UIImageView alloc] initWithFrame:cover.bounds];
            iv.tag = 7788;
            // 逐键贴图按原图铺满（抓取时尺寸就和键帽一致），不再裁切放大
            iv.contentMode = perKeyImage ? UIViewContentModeScaleToFill : UIViewContentModeScaleAspectFill;
            iv.clipsToBounds = YES;
            iv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [cover addSubview:iv];
        }
        if (!CGRectEqualToRect(iv.frame, cover.bounds)) iv.frame = cover.bounds;
        if (iv.contentMode != (perKeyImage ? UIViewContentModeScaleToFill : UIViewContentModeScaleAspectFill)) {
            iv.contentMode = perKeyImage ? UIViewContentModeScaleToFill : UIViewContentModeScaleAspectFill;
        }
        iv.image = coverImage;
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
        label = [[UILabel alloc] initWithFrame:(CGRect){CGPointZero, view.bounds.size}];
        label.textAlignment = NSTextAlignmentCenter;
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        label.userInteractionEnabled = NO;
        label.adjustsFontSizeToFitWidth = YES;
        label.minimumScaleFactor = 0.6;
        label.tag = 7789;
        label.layer.zPosition = 901;
        [view addSubview:label];
        objc_setAssociatedObject(view, &kLDDGlyphLabelKey, label, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!CGSizeEqualToSize(label.frame.size, view.bounds.size)) {
        label.frame = (CGRect){CGPointZero, view.bounds.size};
    }
    label.text = glyph;
    label.textColor = style.text ?: [UIColor labelColor];
    CGFloat size = theme.fontSize > 0 ? theme.fontSize : (LDDIsFunctionKey(view) ? 16.0 : 21.0);
    UIFont *font = theme.fontName.length ? [UIFont fontWithName:theme.fontName size:size] : nil;
    label.font = font ?: [UIFont systemFontOfSize:size weight:UIFontWeightMedium];
    label.hidden = perKeyImage;   // 逐键贴图里已经有字符，不能再叠一层

    // 首次成功渲染打一条明细，方便下次定位"为什么颜色不对"
    static BOOL loggedFirst = NO;
    if (!loggedFirst) {
        loggedFirst = YES;
        CGFloat bgL = LDDRelativeLuminance(style.background);
        CGFloat txL = LDDRelativeLuminance(label.textColor);
        LDDDiagLog(@"[render] first key cls=%@ size=%.0fx%.0f glyph=%@ bgL=%.2f txtL=%.2f image=%d",
                   NSStringFromClass([view class]),
                   view.bounds.size.width, view.bounds.size.height, glyph,
                   bgL, txL, style.backgroundImage ? 1 : 0);
    }

    gLDDInKeyStyle = NO;
}

#pragma mark - 键盘底板

static void LDDApplyKeyboardBackground(id object, LDDTheme *theme) {
    UIView *layout = (UIView *)object;
    if (!layout || !theme) return;
    // 原生皮肤：底板也不动，交给 LDDRefreshKeyboards 的还原分支。
    if (theme.systemDefault) return;

    UIView *host = layout.superview ?: layout;
    if (theme.keyboardBackground || theme.keyboardBackgroundImage) {
        UIColor *orig = objc_getAssociatedObject(host, &kLDDHostOrigColorKey);
        if (!orig) {
            objc_setAssociatedObject(host, &kLDDHostOrigColorKey,
                                     host.backgroundColor ?: [UIColor clearColor],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (theme.keyboardBackground) {
            // 值没变就不要重复赋值：每次 layout 都设 backgroundColor 会不断
            // 触发重绘 -> 再布局，是 kbd 卡死的另一个来源。
            if (![host.backgroundColor isEqual:theme.keyboardBackground]) {
                host.backgroundColor = theme.keyboardBackground;
            }
            if (!objc_getAssociatedObject(layout, &kLDDLayoutOrigColorKey)) {
                objc_setAssociatedObject(layout, &kLDDLayoutOrigColorKey,
                                         layout.backgroundColor ?: [UIColor clearColor],
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (![layout.backgroundColor isEqual:[UIColor clearColor]]) {
                layout.backgroundColor = [UIColor clearColor];
            }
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
        if (bgView.image != theme.keyboardBackgroundImage) bgView.image = theme.keyboardBackgroundImage;
        bgView.hidden = NO;
    } else if (bgView) {
        bgView.hidden = YES;
    }
}

#pragma mark - 逐键贴图叠加层

// 系统键盘的字母键没有独立视图（整块键帽是一张图），只有回车/大小写/删除
// 这类特殊键才有 UIKBKeyView。皮肤里带 keys 逐键图片时，按 keyplane 的几何
// 位置把每张图铺在键盘上，这样没有视图的键也能显示自定义皮肤。
static char kLDDKeyOverlayKey;
static char kLDDKeyOverlaySigKey;

static void LDDApplyKeyImageOverlay(id object, LDDTheme *theme) {
    UIView *layout = (UIView *)object;
    if (!layout || !theme) return;
    UIView *overlay = objc_getAssociatedObject(layout, &kLDDKeyOverlayKey);
    if (theme.keyImages.count == 0) {
        if (overlay) overlay.hidden = YES;
        return;
    }
    NSArray<NSDictionary *> *geo = LDDKeyplaneKeyRects(layout);
    if (geo.count < 8) {
        if (overlay) overlay.hidden = YES;
        return;
    }

    NSString *firstKey = geo.firstObject[@"name"] ?: @"";
    NSString *sig = [NSString stringWithFormat:@"%@|%.0fx%.0f|%lu|%@",
                     theme.identifier ?: @"", layout.bounds.size.width,
                     layout.bounds.size.height, (unsigned long)geo.count, firstKey];
    if (!overlay) {
        overlay = [[UIView alloc] initWithFrame:layout.bounds];
        overlay.backgroundColor = [UIColor clearColor];
        overlay.userInteractionEnabled = NO;
        overlay.tag = 7799;
        overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [layout addSubview:overlay];
        objc_setAssociatedObject(layout, &kLDDKeyOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!CGRectEqualToRect(overlay.frame, layout.bounds)) overlay.frame = layout.bounds;
    if ([objc_getAssociatedObject(layout, &kLDDKeyOverlaySigKey) isEqual:sig]) {
        overlay.hidden = NO;
        return;
    }
    objc_setAssociatedObject(layout, &kLDDKeyOverlaySigKey, sig, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (UIView *old in [overlay.subviews copy]) [old removeFromSuperview];

    NSInteger drawn = 0;
    for (NSDictionary *key in geo) {
        NSString *name = key[@"name"];
        NSString *display = key[@"display"];
        UIImage *image = [theme keyImageForNames:@[display ?: @"", name ?: @""]];
        if (!image) continue;
        CGRect rect = [(NSValue *)key[@"rect"] CGRectValue];
        if (rect.size.width < 4 || rect.size.height < 4) continue;
        UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectIntegral(rect)];
        iv.image = image;
        iv.contentMode = UIViewContentModeScaleAspectFill;
        iv.clipsToBounds = YES;
        iv.userInteractionEnabled = NO;
        [overlay addSubview:iv];
        drawn++;
    }
    overlay.hidden = (drawn == 0);
    LDDDiagLog(@"[overlay] key images drawn=%ld of %lu keys", (long)drawn, (unsigned long)geo.count);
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
    UIColor *layoutOrig = objc_getAssociatedObject(layout, &kLDDLayoutOrigColorKey);
    if (layoutOrig) {
        layout.backgroundColor = layoutOrig;
        objc_setAssociatedObject(layout, &kLDDLayoutOrigColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIImageView *bgView = objc_getAssociatedObject(host, &kLDDBGKey);
    bgView.hidden = YES;
    UIView *overlay = objc_getAssociatedObject(layout, &kLDDKeyOverlayKey);
    overlay.hidden = YES;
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
            // 只还原"曾经被我们改过"的宿主视图；没有记录就不要动它，
            // 否则会把系统键盘宿主刷成透明，出现"键盘消失"。
            UIColor *orig = objc_getAssociatedObject(view, &kLDDHostOrigColorKey);
            if (orig) {
                view.backgroundColor = orig;
                objc_setAssociatedObject(view, &kLDDHostOrigColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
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

    if (!enabled || theme.systemDefault) {
        // 关闭开关 / 选中「原生」：立即清理覆盖层与改色，恢复系统原生外观
        for (UIWindow *window in windows) {
            LDDRemoveOverridesInView(window);
            LDDApplyLayoutsRecursively(window, YES, nil);
            NSMutableSet *visited = [NSMutableSet set];
            LDDApplyHostViewBackground(window, nil, YES, visited);
        }
        for (UIView *keyView in [LDDKeyViewRegistry() allObjects]) {
            LDDRemoveOverrideForKeyView(keyView);
        }
        for (UIView *layout in [LDDLayoutRegistry() allObjects]) {
            LDDRestoreKeyboardBackground(layout);
        }
        return;
    }

    if (!theme) return;

    NSInteger version = gLDDApplyVersion;
    NSInteger totalKeys = 0;

    // 1) 键盘进程：按登记表直接应用（iOS 16 键盘真正所在处）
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

    // 2) App 进程：常规窗口遍历（设置面板里的小键盘预览等）
    for (UIWindow *window in windows) {
        LDDApplyLayoutsRecursively(window, NO, theme);
        LDDApplyRecursively(window, theme, version, force);
    }

    LDDDiagLog(@"[refresh] keycaps matched=%ld (registry=%lu)",
               (long)totalKeys, (unsigned long)LDDKeyViewRegistry().allObjects.count);
}

#pragma mark - 逐键抓取系统键盘

// 和微信输入法皮肤一致的命名：字母/数字用键面字符，功能键用中文。
static NSString *LDDCaptureFriendlyName(NSString *name, NSString *glyph) {
    NSString *n = [name stringByReplacingOccurrencesOfString:@"-Key" withString:@""];
    NSString *lower = n.lowercaseString ?: @"";
    if ([lower rangeOfString:@"space"].location != NSNotFound) return @"空格";
    if ([lower rangeOfString:@"delete"].location != NSNotFound ||
        [lower rangeOfString:@"backspace"].location != NSNotFound) return @"删";
    if ([lower rangeOfString:@"return"].location != NSNotFound ||
        [lower rangeOfString:@"enter"].location != NSNotFound ||
        [lower rangeOfString:@"send"].location != NSNotFound ||
        [lower rangeOfString:@"search"].location != NSNotFound ||
        [lower rangeOfString:@"done"].location != NSNotFound ||
        [lower rangeOfString:@"go"].location != NSNotFound) return @"换行";
    if ([lower rangeOfString:@"shift"].location != NSNotFound ||
        [lower rangeOfString:@"caps"].location != NSNotFound) return @"大小写";
    if ([lower rangeOfString:@"number"].location != NSNotFound) return @"123";
    if ([lower rangeOfString:@"letter"].location != NSNotFound) return @"中英";
    if ([lower rangeOfString:@"globe"].location != NSNotFound ||
        [lower rangeOfString:@"international"].location != NSNotFound) return @"中英";
    if ([lower rangeOfString:@"emoji"].location != NSNotFound) return @"表情";
    // 123 / #+= / 表情 这类键在系统里都叫 More-Key，键面字符比名字准
    if ([lower rangeOfString:@"more"].location != NSNotFound &&
        glyph.length >= 1 && glyph.length <= 4) return glyph;
    if ([lower rangeOfString:@"more"].location != NSNotFound ||
        [lower rangeOfString:@"symbol"].location != NSNotFound) return @"符号";
    if ([lower rangeOfString:@"dictation"].location != NSNotFound ||
        [lower rangeOfString:@"mic"].location != NSNotFound) return @"语音";
    if ([lower rangeOfString:@"tab"].location != NSNotFound) return @"切换";
    if ([lower rangeOfString:@"escape"].location != NSNotFound) return @"返回";
    if (glyph.length == 1) return glyph.lowercaseString;
    if (glyph.length > 1 && glyph.length <= 3) return glyph;
    if (n.length && n.length <= 8 && [n rangeOfString:@"-"].location == NSNotFound) return n;
    return @"key";
}

static BOOL LDDViewInside(CGRect inner, CGRect outer) {
    return CGRectIntersectsRect(inner, outer) &&
           inner.size.width <= outer.size.width + 1 &&
           inner.size.height <= outer.size.height + 1;
}

/// 抓取用的键帽判定：比绘制时宽松（辅助键只有 8pt 宽也要抓），
/// 但同样排除预览气泡 / 放大镜 / 候选浮层。
static BOOL LDDIsCaptureKeyView(UIView *view) {
    if (!view || !view.window || view.hidden || view.alpha <= 0.02) return NO;
    NSString *cls = NSStringFromClass([view class]);
    if (![cls hasPrefix:@"UIKBKeyView"]) return NO;
    if ([cls rangeOfString:@"Keyplane" options:NSCaseInsensitiveSearch].location != NSNotFound) return NO;
    static NSArray<NSString *> *excluded;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        excluded = @[@"Popup", @"Popover", @"Magnifier", @"Callout", @"Prediction", @"Overlay"];
    });
    for (NSString *w in excluded) {
        if ([cls rangeOfString:w options:NSCaseInsensitiveSearch].location != NSNotFound) return NO;
    }
    UIView *ancestor = view.superview;
    for (NSInteger d = 0; ancestor && d < 4; d++, ancestor = ancestor.superview) {
        NSString *acls = NSStringFromClass([ancestor class]);
        for (NSString *w in excluded) {
            if ([acls rangeOfString:w options:NSCaseInsensitiveSearch].location != NSNotFound) return NO;
        }
    }
    CATransform3D t = view.layer.transform;
    if (fabs(t.m11 - 1.0) > 0.12 || fabs(t.m22 - 1.0) > 0.12) return NO;
    CGSize s = view.bounds.size;
    if (s.width < 8.0 || s.height < 8.0) return NO;
    if (s.width > 600.0 || s.height > 240.0) return NO;
    return YES;
}

/// 直接扫窗口找键盘布局。不再依赖弱引用登记表：登记表由
/// UIKBKeyplaneView layoutSubviews 填充，键盘刚出现时常常还是空的，
/// 之前就是卡在这一步 —— 请求收得到，却永远不开始抓。
static NSArray<UIView *> *LDDVisibleKeyboardLayouts(void) {
    NSMutableArray<UIView *> *result = [NSMutableArray array];
    for (UIWindow *window in LDDAppWindows()) {
        if (!window || window.hidden || window.alpha < 0.05) continue;
        NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:window];
        NSInteger guard = 0;
        while (stack.count && guard++ < 4000) {
            UIView *v = stack.lastObject;
            [stack removeLastObject];
            if (!v || v.hidden || v.alpha <= 0.02) continue;
            NSString *cls = NSStringFromClass([v class]);
            if ([cls rangeOfString:@"KeyboardLayout" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                CGSize s = v.bounds.size;
                if (s.width >= 200.0 && s.height >= 100.0) {
                    [result addObject:v];
                    continue;
                }
            }
            [stack addObjectsFromArray:v.subviews];
        }
    }
    return result;
}

/// 取键盘平面对象。iOS 16 的字母键不是独立 UIView：整块键帽是一张图，
/// 只有回车 / 大小写 / 删除 / 地球这类「特殊键」才有 UIKBKeyView（一般 7~8 个）。
/// 所以逐键抓取必须从 keyplane 树里拿每颗键的 frame，光扫视图永远只有七八颗。
static id LDDKeyplaneObject(UIView *layout) {
    if (!layout) return nil;
    NSMutableArray<UIView *> *probe = [NSMutableArray arrayWithObject:layout];
    for (UIView *sub in layout.subviews) {
        [probe addObject:sub];
        for (UIView *inner in sub.subviews) [probe addObject:inner];
    }
    for (UIView *v in probe) {
        for (NSString *key in @[@"keyplane", @"currentKeyplane"]) {
            @try {
                id obj = [v valueForKey:key];
                if (obj && [obj respondsToSelector:@selector(valueForKey:)]) return obj;
            } @catch (__unused NSException *e) {}
        }
    }
    return nil;
}

/// 当前键盘平面的名字（如 Chinese-Pinyin-QWERTY / Numbers-And-Punctuation）。
/// 抓取时用它给 planes/ 子目录命名，全键盘、九宫格才不会互相覆盖。
static NSString *LDDKeyplaneName(UIView *layout) {
    id plane = LDDKeyplaneObject(layout);
    if (!plane) return @"";
    @try {
        id n = [plane valueForKey:@"name"];
        if ([n isKindOfClass:[NSString class]] && [n length]) return n;
    } @catch (__unused NSException *e) {}
    return @"";
}

/// 判断这一页属于哪种键盘：qwerty / nine（九宫格）/ numbers / symbols / emoji。
/// 名字里带线索就按名字，没线索就按「1~9 单字键 >= 9 颗」判断九宫格。
static NSString *LDDKeyboardKindForPlane(NSString *planeName, NSArray<NSDictionary *> *keys) {
    NSString *low = planeName.lowercaseString ?: @"";
    if ([low containsString:@"nine"] || [low containsString:@"numeric"] ||
        [low containsString:@"phone"]) return @"nine";
    if ([low containsString:@"number"]) return @"numbers";
    if ([low containsString:@"symbol"] || [low containsString:@"punctuation"]) return @"symbols";
    if ([low containsString:@"emoji"]) return @"emoji";
    if (keys.count <= 24) {
        NSInteger digits = 0;
        for (NSDictionary *k in keys) {
            NSString *g = k[@"display"];
            if (![g isKindOfClass:[NSString class]] || g.length != 1) continue;
            unichar c = [g characterAtIndex:0];
            if (c >= '1' && c <= '9') digits++;
        }
        if (digits >= 8) return @"nine";
    }
    return @"qwerty";
}

/// 从 keyplane 的 keys 数组读出每颗键的名字、键面字符和 rect。
/// rect 可能是点坐标，也可能是 0~1 归一化坐标，这里统一换算到布局坐标系。
static NSArray<NSDictionary *> *LDDKeyplaneKeyRects(UIView *layout) {
    NSMutableArray<NSDictionary *> *result = [NSMutableArray array];
    if (!layout) return result;
    id plane = LDDKeyplaneObject(layout);
    if (!plane) return result;

    NSArray *keys = nil;
    @try { keys = [plane valueForKey:@"keys"]; } @catch (__unused NSException *e) {}
    if (![keys isKindOfClass:[NSArray class]] || keys.count == 0) {
        // 有些版本键plane 用 subtrees 存子节点
        @try { keys = [plane valueForKey:@"subtrees"]; } @catch (__unused NSException *e) {}
    }
    if (![keys isKindOfClass:[NSArray class]] || keys.count == 0) return result;

    NSMutableArray<NSDictionary *> *raw = [NSMutableArray array];
    for (id key in keys) {
        if (!key) continue;
        NSString *name = nil, *display = nil;
        CGRect rect = CGRectZero;
        BOOL hasRect = NO;
        @try {
            id n = [key valueForKey:@"name"];
            if ([n isKindOfClass:[NSString class]]) name = n;
            id d = [key valueForKey:@"displayString"];
            if ([d isKindOfClass:[NSString class]]) display = d;
            id f = [key valueForKey:@"frame"];
            if ([f isKindOfClass:[NSValue class]]) {
                rect = [(NSValue *)f CGRectValue];
                hasRect = YES;
            }
        } @catch (__unused NSException *e) { continue; }
        if (!hasRect) continue;
        if (rect.size.width < 4.0 || rect.size.height < 4.0) continue;   // 不可见的占位键
        [raw addObject:@{ @"name": name ?: @"",
                          @"display": display ?: @"",
                          @"rect": [NSValue valueWithCGRect:rect] }];
    }
    if (raw.count < 6) return result;

    CGRect bounds = layout.bounds;
    CGRect unionRect = CGRectZero;
    for (NSDictionary *d in raw) {
        CGRect r = [(NSValue *)d[@"rect"] CGRectValue];
        unionRect = (unionRect.size.width <= 0 && unionRect.size.height <= 0)
                    ? r : CGRectUnion(unionRect, r);
    }
    CGFloat sx = 1.0, sy = 1.0;
    if (unionRect.size.width <= 1.6 && unionRect.size.height <= 1.6) {
        sx = bounds.size.width;                 // 归一化坐标
        sy = bounds.size.height;
    } else if (unionRect.size.height > 0 &&
               (unionRect.size.height < bounds.size.height * 0.5 ||
                unionRect.size.height > bounds.size.height * 1.5)) {
        sy = bounds.size.height / unionRect.size.height;   // 参考尺寸不同，按高度等比还原
        sx = sy;
    }
    for (NSDictionary *d in raw) {
        CGRect r = [(NSValue *)d[@"rect"] CGRectValue];
        CGRect scaled = CGRectMake(r.origin.x * sx, r.origin.y * sy,
                                   r.size.width * sx, r.size.height * sy);
        if (!CGRectIntersectsRect(scaled, bounds)) continue;
        [result addObject:@{ @"name": d[@"name"],
                             @"display": d[@"display"],
                             @"rect": [NSValue valueWithCGRect:scaled] }];
    }
    return result;
}

static NSArray<UIView *> *LDDCaptureKeysInLayout(UIView *layout) {
    NSMutableArray<UIView *> *keys = [NSMutableArray array];
    NSMutableSet<NSValue *> *seen = [NSMutableSet set];
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:layout];
    NSInteger guard = 0;
    while (stack.count && keys.count < 400 && guard++ < 8000) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        NSValue *token = [NSValue valueWithNonretainedObject:v];
        if ([seen containsObject:token]) continue;
        [seen addObject:token];
        if (LDDIsCaptureKeyView(v)) {
            [keys addObject:v];
            continue;   // 键帽内部不再往下找
        }
        [stack addObjectsFromArray:v.subviews];
    }
    return keys;
}

/// 缩小到 24x24 采样，判断图像里有没有实际内容（全透明 = 截图失败）
static BOOL LDDImageHasContent(UIImage *image) {
    CGImageRef cg = image.CGImage;
    if (!cg) return NO;
    const size_t w = 24, h = 24;
    unsigned char *buf = (unsigned char *)calloc(w * h, 4);
    if (!buf) return YES;
    BOOL has = NO;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, w, h, 8, w * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (ctx) {
        CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), cg);
        for (size_t i = 0; i < w * h; i++) {
            if (buf[i * 4 + 3] > 8) { has = YES; break; }
        }
        CGContextRelease(ctx);
    }
    free(buf);
    return has;
}

static UIImage *LDDSnapshotOfView(UIView *view, CGFloat scale) {
    if (!view) return nil;
    CGSize size = view.bounds.size;
    if (size.width < 2 || size.height < 2) return nil;
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.scale = scale > 0 ? scale : 3.0;
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        BOOL drawn = NO;
        @try {
            drawn = [view drawViewHierarchyInRect:view.bounds afterScreenUpdates:NO];
        } @catch (__unused NSException *e) {}
        if (!drawn) {
            @try { [view.layer renderInContext:ctx.CGContext]; } @catch (__unused NSException *e) {}
        }
    }];
    return LDDImageHasContent(image) ? image : nil;
}

/// 把当前键盘逐键截成 UIImage 并交给 ThemeManager 打包。
static BOOL LDDCaptureSystemKeysNow(void) {
    // 1) 找键盘布局（可能同时存在主键盘 + 候选栏）
    NSArray<UIView *> *layouts = LDDVisibleKeyboardLayouts();
    if (layouts.count == 0) {
        LDDDiagLog(@"[capture] no visible keyboard layout");
        [[LDDThemeManager shared] noteSystemKeyCaptureFailure:
            @"没找到系统键盘。请先把输入法切回「系统英文 / 拼音键盘」再点一次 —— 微信输入法、搜狗这类第三方输入法的键盘不归系统管。"];
        return NO;
    }

    UIView *layout = nil;
    NSArray<UIView *> *viewKeys = nil;
    NSArray<NSDictionary *> *planeKeys = nil;
    NSInteger bestScore = -1;
    for (UIView *cand in layouts) {
        NSArray<UIView *> *ks = LDDCaptureKeysInLayout(cand);
        NSArray<NSDictionary *> *ps = LDDKeyplaneKeyRects(cand);
        NSInteger score = MAX((NSInteger)ks.count, (NSInteger)ps.count);
        if (score > bestScore) {
            bestScore = score;
            layout = cand;
            viewKeys = ks;
            planeKeys = ps;
        }
    }

    NSInteger total = MAX((NSInteger)viewKeys.count, (NSInteger)planeKeys.count);
    // keyplane 几何一般有 30+ 颗；九宫格只有 9 个数字键 + 功能键，约 13~18 颗。
    // 门槛按「至少 8 颗」放行，避免九宫格被误判成「键盘没画完」而一直重试。
    if (!layout || (planeKeys.count < 8 && viewKeys.count < 12)) {
        LDDDiagLog(@"[capture] too few keys (views=%lu plane=%lu) in %lu layout(s)",
                   (unsigned long)viewKeys.count, (unsigned long)planeKeys.count,
                   (unsigned long)layouts.count);
        [[LDDThemeManager shared] noteSystemKeyCaptureFailure:
            [NSString stringWithFormat:@"只认出 %ld 颗键（视图 %lu / 平面 %lu）。键盘可能还没画完，或当前是第三方输入法；请切回系统键盘、等键盘完全弹出后再试。",
             (long)total, (unsigned long)viewKeys.count, (unsigned long)planeKeys.count]];
        return NO;
    }

    // 这一页是哪个平面、哪种键盘：抓取结果按 planes/<平面> 分开存，
    // 全键盘抓一次、九宫格抓一次，会自动合并到同一套皮肤。
    NSString *planeName = LDDKeyplaneName(layout);
    NSString *keyboardKind = LDDKeyboardKindForPlane(planeName, planeKeys);

    // 2) 合并：以 keyplane 几何为准（覆盖全部按键），有真视图的键再借它的字符/名字
    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    if (planeKeys.count >= 12) {
        for (NSDictionary *pk in planeKeys) {
            CGRect rect = [(NSValue *)pk[@"rect"] CGRectValue];
            NSString *name = pk[@"name"];
            NSString *glyph = pk[@"display"];
            UIView *hit = nil;
            CGFloat bestOverlap = 0;
            for (UIView *kv in viewKeys) {
                CGRect vr = [kv convertRect:kv.bounds toView:layout];
                if (!CGRectIntersectsRect(rect, vr)) continue;
                CGRect inter = CGRectIntersection(rect, vr);
                CGFloat area = inter.size.width * inter.size.height;
                CGFloat denom = MIN(rect.size.width * rect.size.height, vr.size.width * vr.size.height);
                CGFloat ratio = denom > 1 ? area / denom : 0;
                if (ratio > bestOverlap) { bestOverlap = ratio; hit = kv; }
            }
            if (bestOverlap >= 0.55 && hit) {
                NSString *vn = LDDKeyName(hit);
                if (vn.length) name = vn;
                NSString *vg = LDDKeyGlyph(hit);
                if (vg.length == 0) vg = LDDGlyphFromSystemSubviews(hit, 0);
                if (vg.length) glyph = vg;
            }
            [items addObject:@{ @"rect": [NSValue valueWithCGRect:rect],
                                @"name": name ?: @"",
                                @"glyph": glyph ?: @"",
                                @"view": hit ?: (id)[NSNull null] }];
        }
    } else {
        for (UIView *kv in viewKeys) {
            CGRect rect = [kv convertRect:kv.bounds toView:layout];
            NSString *name = LDDKeyName(kv);
            NSString *glyph = LDDKeyGlyph(kv);
            if (glyph.length == 0) glyph = LDDGlyphFromSystemSubviews(kv, 0);
            [items addObject:@{ @"rect": [NSValue valueWithCGRect:rect],
                                @"name": name ?: @"",
                                @"glyph": glyph ?: @"",
                                @"view": kv }];
        }
    }

    [items sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        CGRect ra = [(NSValue *)a[@"rect"] CGRectValue];
        CGRect rb = [(NSValue *)b[@"rect"] CGRectValue];
        if (fabs(ra.origin.y - rb.origin.y) > 8) return ra.origin.y < rb.origin.y ? NSOrderedAscending : NSOrderedDescending;
        return ra.origin.x < rb.origin.x ? NSOrderedAscending : NSOrderedDescending;
    }];

    // 3) 抓的是「系统原生键盘」：临时藏掉插件自己加的覆盖层、逐键贴图层和底板图
    NSMutableArray<UIView *> *hiddenViews = [NSMutableArray array];
    for (NSDictionary *item in items) {
        id v = item[@"view"];
        if (![v isKindOfClass:[UIView class]]) continue;
        UIView *kv = v;
        UIView *cover = objc_getAssociatedObject(kv, &kLDDBackgroundImageViewKey);
        if (cover && !cover.hidden) {
            cover.hidden = YES;
            [hiddenViews addObject:cover];
        }
        for (UIView *sub in kv.subviews) {
            if ((sub.tag == 7788 || sub.tag == 7789 || sub.tag == 7790) && !sub.hidden) {
                sub.hidden = YES;
                [hiddenViews addObject:sub];
            }
        }
    }
    UIView *host = layout.superview ?: layout;
    UIImageView *bgView = objc_getAssociatedObject(host, &kLDDBGKey);
    if (bgView && !bgView.hidden) {
        bgView.hidden = YES;
        [hiddenViews addObject:bgView];
    }
    for (UIView *sub in layout.subviews) {
        if (sub.tag == 7799 && !sub.hidden) {      // 逐键贴图叠加层
            sub.hidden = YES;
            [hiddenViews addObject:sub];
        }
    }

    // 4) 截图：优先截整个窗口（键盘布局自身 drawViewHierarchy 经常返回空白）
    CGFloat scale = layout.window.screen.scale;
    if (scale <= 0) scale = 3.0;
    UIView *snapshotRoot = layout.window ?: layout;
    UIImage *snapshot = LDDSnapshotOfView(snapshotRoot, scale);
    if (!snapshot && snapshotRoot != layout) snapshot = LDDSnapshotOfView(layout, scale);

    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    NSInteger blankCount = 0;
    for (NSDictionary *item in items) {
        CGRect rectInLayout = [(NSValue *)item[@"rect"] CGRectValue];
        UIImage *image = nil;

        if (snapshot) {
            CGRect rectInRoot = [layout convertRect:rectInLayout toView:snapshotRoot];
            CGFloat s = snapshot.scale;
            CGRect px = CGRectMake(rectInRoot.origin.x * s, rectInRoot.origin.y * s,
                                   rectInRoot.size.width * s, rectInRoot.size.height * s);
            px = CGRectIntegral(px);
            CGRect full = CGRectMake(0, 0, snapshot.size.width, snapshot.size.height);
            px = CGRectIntersection(px, full);
            if (px.size.width >= 2 && px.size.height >= 2) {
                CGImageRef cropped = CGImageCreateWithImageInRect(snapshot.CGImage, px);
                if (cropped) {
                    UIImage *piece = [UIImage imageWithCGImage:cropped scale:s orientation:UIImageOrientationUp];
                    CGImageRelease(cropped);
                    if (LDDImageHasContent(piece)) image = piece;
                }
            }
        }
        if (!image) {
            id v = item[@"view"];
            if ([v isKindOfClass:[UIView class]]) image = LDDSnapshotOfView(v, scale);
        }
        if (!image) { blankCount++; continue; }

        NSString *name = item[@"name"];
        NSString *glyph = item[@"glyph"];
        NSString *label = glyph.length ? glyph : (name ?: @"");
        NSString *file = LDDCaptureFriendlyName(name, glyph);
        [entries addObject:@{
            @"image": image,
            @"name": name ?: @"",
            @"label": label,
            @"file": file,
            @"rect": [NSValue valueWithCGRect:rectInLayout],
        }];
    }

    // 恢复显示
    for (UIView *v in hiddenViews) v.hidden = NO;

    LDDDiagLog(@"[capture] layouts=%lu views=%lu plane=%lu blank=%ld snapshot=%@ entry=%lu",
               (unsigned long)layouts.count, (unsigned long)viewKeys.count,
               (unsigned long)planeKeys.count, (long)blankCount,
               snapshot ? @"yes" : @"no", (unsigned long)entries.count);

    if (entries.count < 6) {
        LDDDiagLog(@"[capture] snapshot produced no keys");
        [[LDDThemeManager shared] noteSystemKeyCaptureFailure:
            [NSString stringWithFormat:@"找到 %lu 颗键，但只截出 %lu 张图（空白 %ld）。多为截图时机太早，请等键盘完全弹出后再点一次。",
             (unsigned long)items.count, (unsigned long)entries.count, (long)blankCount]];
        return NO;
    }

    NSString *appearance = @"light";
    @try {
        if (@available(iOS 12.0, *)) {
            appearance = (layout.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark) ? @"dark" : @"light";
        }
    } @catch (__unused NSException *e) {}

    NSError *error = nil;
    NSString *zip = [[LDDThemeManager shared] exportSystemKeyCapture:entries
                                                       keyboardSize:layout.bounds.size
                                                           appearance:appearance
                                                                scale:scale
                                                            planeName:planeName
                                                         keyboardKind:keyboardKind
                                                                error:&error];
    if (zip.length == 0) {
        LDDDiagLog(@"[capture] export failed: %@", error.localizedDescription ?: @"unknown");
        [[LDDThemeManager shared] noteSystemKeyCaptureFailure:
            error.localizedDescription ?: @"导出失败，请再试一次"];
        return NO;
    }
    LDDDiagLog(@"[capture] done, %lu keys, zip=%@", (unsigned long)entries.count, zip);
    return YES;
}

/// 抓取节奏控制：收到请求后开一个 20 秒窗口，窗口内每 0.5 秒试一次，
/// 键盘一出现就立刻抓；成功即停。
static BOOL gLDDCaptureRunning = NO;
static NSTimeInterval gLDDCaptureWindowUntil = 0;
static NSTimeInterval gLDDLastAttempt = 0;

static void LDDCaptureAttempt(NSString *reason);

static void LDDCaptureAttempt(NSString *reason) {
    if (gLDDCaptureRunning) return;
    NSTimeInterval attemptNow = [NSDate date].timeIntervalSince1970;
    if (attemptNow - gLDDLastAttempt < 0.8) return;   // 布局回调很密，限个速
    gLDDLastAttempt = attemptNow;
    if (LDDVisibleKeyboardLayouts().count == 0) {
        NSTimeInterval now = [NSDate date].timeIntervalSince1970;
        if (now >= gLDDCaptureWindowUntil) return;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ LDDCaptureAttempt(@"retry"); });
        return;
    }
    gLDDCaptureRunning = YES;
    // 等键盘弹出的动画结束再截，避免抓到半透明过渡帧
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        @try {
            LDDCaptureSystemKeysNow();
        } @catch (NSException *e) {
            LDDDiagLog(@"[capture] exception: %@", e.reason ?: @"?");
        }
        gLDDCaptureRunning = NO;
        NSTimeInterval now = [NSDate date].timeIntervalSince1970;
        if ([[LDDThemeManager shared] hasPendingSystemKeyCapture] && now < gLDDCaptureWindowUntil) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ LDDCaptureAttempt(@"retry"); });
        }
    });
}

/// 键盘每次布局 / 弹出 / 收到请求时调用。没有请求时几乎没有开销。
static void LDDCaptureKick(NSString *reason) {
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    if (gLDDCaptureWindowUntil > now) {          // 窗口期内直接试
        LDDCaptureAttempt(reason);
        return;
    }
    // 探测节流：确认有请求后才记时间，避免把重试窗口白白消耗掉
    static NSTimeInterval lastProbe = 0;
    if (now - lastProbe < 1.0) return;
    if (![[LDDThemeManager shared] hasPendingSystemKeyCapture]) return;
    lastProbe = now;
    gLDDCaptureWindowUntil = now + 20.0;
    LDDDiagLog(@"[capture] pending request detected (%@), start retry window", reason ?: @"layout");
    LDDCaptureAttempt(reason);
}

static void LDDCaptureRequested(CFNotificationCenterRef center, void *observer,
                                CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    LDDInvalidatePrefsCache();
    LDDCaptureKick(@"notification");
}

static void LDDPreferencesChanged(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object, CFDictionaryRef userInfo) {    gLDDApplyVersion += 1;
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
        // 只做登记，绝不在这里递归刷整棵子树：keyplane 是整块键盘，
        // 从这里往下刷一旦命中容器视图就会把整个键盘涂成一色。
        LDDRegisterKeyViewsIn((UIView *)self);
        if (!gLDDLoggedKeyHook) {
            gLDDLoggedKeyHook = YES;
            LDDDiagLog(@"[hook] UIKBKeyplaneView layoutSubviews first fired");
        }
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
        // 已按当前版本渲染过、且尺寸没变 -> 直接跳过，避免每帧重复布局
        NSNumber *applied = objc_getAssociatedObject(self, &kLDDAppliedVersionKey);
        UIView *cover = objc_getAssociatedObject(self, &kLDDBackgroundImageViewKey);
        if (applied.integerValue == gLDDApplyVersion && cover &&
            CGSizeEqualToSize(cover.frame.size, ((UIView *)self).bounds.size)) return;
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
    LDDCaptureKick(@"layout");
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
        // 只负责整块键盘的底色/底图；键帽交给 UIKBKeyView 自己处理，
        // 避免从布局根节点整树重刷误伤容器视图。
        LDDTheme *t = LDDCurrentTheme();
        LDDApplyKeyboardBackground(self, t);
        LDDApplyKeyImageOverlay(self, t);
    } @catch (__unused NSException *e) {}
}

%end

%hook UIKeyboardLayout

- (void)layoutSubviews {
    %orig;
    LDDRegisterLayout((UIView *)self);
    LDDCaptureKick(@"baselayout");
    @try {
        if (!LDDIsEnabled()) return;
        LDDTheme *t = LDDCurrentTheme();
        LDDApplyKeyboardBackground(self, t);
        LDDApplyKeyImageOverlay(self, t);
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
    LDDCaptureKick(@"appear");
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

#pragma mark - 设置入口兜底（不依赖 PreferenceLoader 扫描目录）

// rootless 的 plist 在 /var/jb/Library/PreferenceLoader/Preferences；
// rootful 的装在 /Library/PreferenceLoader/Preferences。两个都试。
static NSString *LDDPrefsDirectory(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *jb = @"/var/jb/Library/PreferenceLoader/Preferences";
    if ([fm fileExistsAtPath:[jb stringByAppendingPathComponent:@"LowKeyKeyboard.plist"]]) {
        return jb;
    }
    return @"/Library/PreferenceLoader/Preferences";
}

%group LDDPreferencesEntry

%hook PSListController

- (NSArray *)specifiers {
    NSArray *result = %orig;
    @try {
        // 只处理设置 App 的最外层列表：子页面都有 parentController 或 specifier。
        id parent = [self respondsToSelector:@selector(parentController)] ? [self parentController] : nil;
        id spec = [self respondsToSelector:@selector(specifier)] ? [self specifier] : nil;
        if (spec) return result;   // 只有最外层列表没有 specifier
        // 根列表在部分 iOS 版本上 parentController 不为 nil，用类名再兜一层。
        BOOL rootLike = (parent == nil) ||
                        [NSStringFromClass([self class]) rangeOfString:@"Root"].location != NSNotFound;
        if (!rootLike) return result;

        Class plc = NSClassFromString(@"PLCustomListController");   // PreferenceLoader 自带
        Class psSpec = NSClassFromString(@"PSSpecifier");
        Class psCell = NSClassFromString(@"PSTableCell");
        if (!plc || !psSpec || !psCell) return result;

        Ivar iv = class_getInstanceVariable([self class], "_specifiers");
        NSMutableArray *list = iv ? object_getIvar(self, iv) : nil;
        if (![list isKindOfClass:[NSMutableArray class]]) return result;

        // 已经有入口（PreferenceLoader 生成的那条，通常在列表最底部）就把它挪到第一行，
        // 避免用户滚不到底而以为没装；没有就自己插一条到第一行。
        NSUInteger existing = NSNotFound;
        for (NSUInteger i = 0; i < list.count; i++) {
            PSSpecifier *s = (PSSpecifier *)list[i];
            // 入口名字是「低调键盘」，版本号会变，所以不能只看前缀；
            // 只要名字里含「低调键盘」就认为已经是同一条，避免插出两个入口。
            if ([[s name] rangeOfString:@"低调键盘"].location != NSNotFound) { existing = i; break; }
        }
        if (existing != NSNotFound) {
            if (existing > 0) {
                PSSpecifier *s = (PSSpecifier *)list[existing];
                [list removeObjectAtIndex:existing];
                [list insertObject:s atIndex:0];
                LDDDiagLog(@"[prefs] moved existing entry from %lu to top", (unsigned long)existing);
            }
            return result;
        }

        NSBundle *bundle = [NSBundle bundleWithPath:LDDPrefsDirectory()];
        if (!bundle) return result;

        // 这里用 PreferenceLoader 自己的 PLCustomListController 当详情页，
        // 通过 pl_bundle + pl_alt_plist_name 告诉它去哪读 items —— 与
        // PreferenceLoader 内部生成入口时用的是同一套私有键。
        NSInteger cell = [psCell cellTypeFromString:@"PSLinkCell"];
        PSSpecifier *entry = [psSpec preferenceSpecifierNamed:@"低调键盘" target:self set:NULL get:NULL
                                                      detail:plc cell:cell edit:NULL];
        [entry setProperty:bundle forKey:@"pl_bundle"];
        [entry setProperty:@"LowKeyKeyboard" forKey:@"pl_alt_plist_name"];
        [entry setProperty:@"icon.png" forKey:@"icon"];
        [list insertObject:entry atIndex:0];
        LDDDiagLog(@"[prefs] injected entry at top of root list (%lu items)", (unsigned long)list.count);
    } @catch (__unused NSException *e) {}
    return result;
}


// 改完开关/皮肤后立刻通知键盘进程。
// PSSwitchCell / PSLinkListCell 只把值写进 com.lowkey.keyboard 域，并在
// Preferences 进程内发 NSNotification；kbd 是另一个进程，收不到这个通知。
// 所以这里显式落盘 + 发 Darwin 通知，否则要等用户重启键盘才生效。
- (void)setPreferenceValue:(id)value specifier:(id)specifier {
    %orig;
    @try {
        NSString *key = nil;
        if ([specifier respondsToSelector:@selector(propertyForKey:)]) {
            key = [specifier propertyForKey:@"key"];
        }
        if (![key isEqualToString:@"enabled"] && ![key isEqualToString:@"selectedSkin"]) return;

        // 先 flush，保证 kbd 收到通知后读到的已经是新值
        CFPreferencesAppSynchronize(CFSTR("com.lowkey.keyboard"));
        CFStringRef name = [key isEqualToString:@"enabled"]
                               ? (__bridge CFStringRef)LDDSwitchStateDidChangeNotification
                               : (__bridge CFStringRef)LDDThemeDidChangeNotification;
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             name, NULL, NULL, true);
        LDDDiagLog(@"[prefs] %@ changed -> %@", key, value);
    } @catch (__unused NSException *e) {}
}

%end

%end

#pragma mark - 初始化

%ctor {
    // 安全阀：绝不进入 SpringBoard。
    // SpringBoard 是 arm64e，一旦我们的镜像格式与它的 dyld 期望不符，
    // 崩溃就是整机进安全模式（1.0.13 的教训）。键盘渲染全部发生在 kbd 与
    // App 进程内，SpringBoard 完全不需要本插件。
    {
        char sbPath[1024] = {0};
        uint32_t sbSize = sizeof(sbPath);
        _NSGetExecutablePath(sbPath, &sbSize);
        if (strstr(sbPath, "/SpringBoard") != NULL) {
            LDDDiagLog(@"[ctor] SpringBoard detected, skip");
            return;
        }
    }
    %init;   // 默认分组（键盘渲染相关 hook）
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
        LDDDiagLog(@"[ctor] manager ready, enabled=%d theme=%@ build=1.0.26",
                   [LDDThemeManager shared].enabled, [LDDThemeManager shared].currentTheme.name ?: @"nil");
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL, LDDPreferencesChanged,
                                        (__bridge CFStringRef)LDDThemeDidChangeNotification,
                                        NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL, LDDPreferencesChanged,
                                        (__bridge CFStringRef)LDDSwitchStateDidChangeNotification,
                                        NULL, CFNotificationSuspensionBehaviorDeliverImmediately);

        // 逐键抓取：设置面板点按钮 -> 这里收到 -> 等键盘布局稳定后截图打包
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL, LDDCaptureRequested,
                                        (__bridge CFStringRef)LDDSystemKeyCaptureRequestNotification,
                                        NULL, CFNotificationSuspensionBehaviorDeliverImmediately);

        // 设置入口兜底：Preferences 进程里 PSListController 一定存在。
        // 即使 PreferenceLoader 没扫描到 /var/jb 的 plist，我们也能自己插一条。
        if (NSClassFromString(@"PSListController")) {
            %init(LDDPreferencesEntry);
            LDDDiagLog(@"[ctor] preferences process -> fallback entry group installed");
        }
    }
}
