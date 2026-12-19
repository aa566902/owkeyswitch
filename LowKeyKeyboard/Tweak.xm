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
#import <objc/message.h>
#import <unistd.h>
#import <mach-o/dyld.h>
#import <dlfcn.h>
#import "Core/LDDThemeManager.h"
#import "Core/LDDTheme.h"

// iOS 16 键盘窗口控制器（私有类）。键盘出现/布局时它是可靠入口，
// 社区多款 iOS 16 改色 tweak 均通过 hook 它来命中键盘视图层级。
@interface UIInputWindowController : NSObject
- (void)viewDidLoad;
- (void)viewDidAppear:(BOOL)animated;
@end

// 神秘功能（移植自白衣168键盘 / KeyboardHook）用到的私有类声明。
// 只做编译期声明，真正的 hook 由 Logos 在运行时按类名查找。
@interface UIPredictionViewController : UIViewController
- (id)currentTextSuggestions;
@end

@interface UIKeyboardDockView : UIView
@end

@interface UIKBVisualEffectView : UIView
- (void)setBackgroundEffects:(id)effects;
@end

@interface UIKBBackdropView : UIView
@end

@interface UIKBKeyBackgroundView : UIView
@end

@interface UIKBRenderConfig : NSObject
- (void)setKeyBackgroundType:(int)type;
- (void)setKeyBackgroundOpacity:(double)opacity;
@end

@interface UIKeyboardCandidateViewStyle : NSObject
- (UIColor *)arrowButtonBackgroundColor;
- (UIColor *)gridBackgroundColor;
- (UIColor *)highlightedBackgroundColor;
- (UIColor *)highlightedTextColor;
- (UIColor *)lineColor;
- (UIImage *)arrowButtonSeparatorImage;
@end

@interface WBMainInputView : UIView
@end

@interface WBKeyViewItem : NSObject
- (CGFloat)cornerRadius;
@end

@interface WBConfigManager : NSObject
- (UIColor *)candidateFocusedTextColor;
@end

@interface WBSecKeyboardKeyView : UIView
- (id)combineImages;
@end

@interface WBKeyView : UIView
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
static char kLDDKeyplaneScanTimeKey;      // 1.0.49：keyplane 子树上次扫描时间

static NSInteger gLDDApplyVersion = 1;
static BOOL gLDDDidDumpHierarchy = NO;

static NSArray<NSDictionary *> *LDDKeyplaneKeyRects(UIView *layout);
static NSArray<NSDictionary *> *LDDGeometryFromKeySubviews(UIView *layout);
static void LDDStyleKeySubviewsDirectly(UIView *layout, LDDTheme *theme);
static void LDDApplyGenericKeyStyleCoalesced(UIView *root);
static UIView *LDDGenericKeyAtPoint(UIView *root, CGPoint p);
static void LDDRefreshCustomKeyboard(void);
static BOOL LDDProcessMayHaveCustomKeyboard(void);
static UIView *LDDRegisterCustomRoot(UIView *view);
static NSString *LDDKeyplaneName(UIView *layout);
static id LDDKeyplaneObject(UIView *layout);
static NSString *LDDKeyplaneNameFromObject(id plane);
static NSArray<UIView *> *LDDVisibleKeyboardLayouts(void);
static void LDDCollectLayoutsInView(UIView *view, NSMutableOrderedSet<UIView *> *out);
static BOOL LDDIsLetterPlane(NSString *plane);
static NSArray<NSDictionary *> *LDDDefaultGridGeometry(UIView *layout);
static NSArray<NSDictionary *> *LDDComplete26GridGeometry(UIView *layout,
                                                          NSArray<NSDictionary *> *geo);

// 表情键盘（1.0.43）：表情页不是 keyplane，是 CollectionView 网格，
// 走单独的一条抓取链路，这里先声明，抓取入口要在文件靠前的位置用到。
static BOOL LDDEmojiKeyboardVisible(void);
static void LDDEmojiCaptureStart(BOOL automatic);

// 系统表情包（1.0.44）：直接从系统 emoji 字体渲染整套，不依赖键盘类型，
// 微信 / 搜狗这类第三方输入法上也能抓。
static void LDDAutoCaptureAskEmojiPack(void);
static void LDDEmojiPackStart(BOOL automatic);

#pragma mark - 基础

static BOOL LDDIsEnabled(void) {
    return [LDDThemeManager shared].enabled;
}

static LDDTheme *LDDCurrentTheme(void) {
    return [LDDThemeManager shared].currentTheme;
}

/// 诊断：把键盘视图层级的所有类名写进日志，用于确认 iOS 16.2 真实键帽类名
static void LDDDumpViewHierarchy(UIView *view, NSInteger depth, NSMutableArray<NSString *> *out, NSInteger *keycapCount) {
    // 只留关键几层：整棵树动辄两三百行，日志里根本读不完，
    // 真正有用的信息（有没有 UIKBKeyView / 布局类名）前 8 层就能看出来。
    if (!view || depth > 8 || out.count > 80) return;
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

// 1.0.68：窗口注册表。有些进程（尤其是 kbd）里 UIApplication.windows、
// connectedScenes、_allWindowsIncludingInternalWindows 都拿不到窗口，
// 只能靠 hook UIWindow 的初始化/显示时机自己登记。
static NSHashTable *LDDWindowRegistry(void) {
    static NSHashTable *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = [NSHashTable weakObjectsHashTable];
    });
    return table;
}

/// 安全获取窗口列表。1.0.67：
/// - App 进程：合并 UIApplication.windows + connectedScenes 的 windows；
/// - 再无条件合并 UIWindow 私有枚举（含内部窗口）。iOS 16 的候选栏 / 键盘
///   可能挂在 App 自己的内部窗口里，只扫 application.windows 会漏掉，
///   候选字改色 hitViews=0 就是这个原因；
/// - kbd 守护进程没有 UIApplication，这些来源都会返回空，所以不能只靠 kbd。
static NSArray<UIWindow *> *LDDAppWindows(void) {
    NSMutableArray<UIWindow *> *result = [NSMutableArray array];
    void (^addWin)(id) = ^(id w) {
        if (![w isKindOfClass:[UIWindow class]]) return;
        if ([result containsObject:w]) return;
        [result addObject:w];
    };
    @try {
        Class appCls = NSClassFromString(@"UIApplication");
        if (appCls && [appCls respondsToSelector:@selector(sharedApplication)]) {
            id app = [appCls performSelector:@selector(sharedApplication)];
            if (app) {
                NSArray *windows = nil;
                @try { windows = [app valueForKey:@"windows"]; } @catch (__unused NSException *e) {}
                if ([windows isKindOfClass:[NSArray class]]) {
                    for (id w in windows) addWin(w);
                }
                @try {
                    if ([app respondsToSelector:@selector(connectedScenes)]) {
                        NSSet *scenes = [app performSelector:@selector(connectedScenes)];
                        if ([scenes isKindOfClass:[NSSet class]]) {
                            for (id scene in scenes) {
                                if ([scene respondsToSelector:@selector(windows)]) {
                                    NSArray *sw = ((NSArray *(*)(id, SEL))objc_msgSend)(scene, @selector(windows));
                                    if ([sw isKindOfClass:[NSArray class]]) {
                                        for (id w in sw) addWin(w);
                                    }
                                }
                            }
                        }
                    }
                } @catch (__unused NSException *e) {}
            }
        }
    } @catch (__unused NSException *e) {}

    @try {
        Class wcls = NSClassFromString(@"UIWindow");
        SEL sel = NSSelectorFromString(@"_allWindowsIncludingInternalWindows:onlyVisibleWindows:");
        if (wcls && [wcls respondsToSelector:sel]) {
            NSArray *all = ((NSArray *(*)(id, SEL, BOOL, BOOL))objc_msgSend)(wcls, sel, YES, NO);
            if ([all isKindOfClass:[NSArray class]]) {
                for (id w in all) addWin(w);
            }
        }
    } @catch (__unused NSException *e) {}

    // 1.0.68：最后合并 hook UIWindow 时登记过的实例。kbd 这类守护进程
    // 上面的系统接口全都拿不到窗口，这一条是唯一可靠的来源。
    @try {
        for (id w in LDDWindowRegistry().allObjects) addWin(w);
    } @catch (__unused NSException *e) {}
    return result;
}

/// 1.0.74：第三方输入法键盘扩展（微信输入法 wxkb_plugin / com.tencent.wetype.keyboard）
/// 的根视图登记表。这类扩展进程里 UIApplication.windows 为 0，键盘视图也可能没有
/// UIWindow，只能靠 UIView / UIInputViewController 钩子把手上的视图登记进来。
static NSHashTable *LDDCustomRootRegistry(void) {
    static NSHashTable *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ table = [NSHashTable weakObjectsHashTable]; });
    return table;
}

static UIView *LDDTopmostAncestor(UIView *v) {
    UIView *p = v; NSInteger d = 0;
    while (p && p.superview && d++ < 24) {
        if ([p.superview isKindOfClass:[UIWindow class]]) break;
        p = p.superview;
    }
    return p;
}

static NSInteger gLDDCustomRootDumps = 0;
static UIView *LDDRegisterCustomRoot(UIView *view) {
    if (!view || ![view isKindOfClass:[UIView class]]) return nil;
    // 从当前视图向上找，取最外层的「键盘大小」祖先（排除全屏窗口/容器），
    // 避免键盘扩展顶层是全屏容器时把根视图判成非法尺寸。
    UIView *root = nil;
    UIView *p = view; NSInteger d = 0;
    while (p && d++ < 24) {
        if ([p isKindOfClass:[UIWindow class]]) break;
        CGSize s = p.bounds.size;
        if (s.width >= 150.0 && s.height >= 80.0 &&
            s.width <= 1200.0 && s.height <= 560.0) root = p;
        p = p.superview;
    }
    if (!root) return nil;
    BOOL isNew = ![LDDCustomRootRegistry() containsObject:root];
    [LDDCustomRootRegistry() addObject:root];
    if (isNew) {
        LDDDiagLog(@"[custom] root=%@ bounds=%.0fx%.0f subviews=%lu win=%@",
                   NSStringFromClass([root class]), root.bounds.size.width, root.bounds.size.height,
                   (unsigned long)root.subviews.count, root.window ? @"Y" : @"N");
        if (gLDDCustomRootDumps < 2) {
            gLDDCustomRootDumps++;
            NSMutableArray<NSString *> *lines = [NSMutableArray array];
            NSInteger kc = 0;
            LDDDumpViewHierarchy(root, 0, lines, &kc);
            LDDDiagLog(@"[custom] dump %@\n%@", NSStringFromClass([root class]),
                       [lines componentsJoinedByString:@"\n"]);
        }
    }
    return root;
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

static char kLDDDockOrigKey;
static char kLDDDockListKey;

/// 在子树里找「底部那条栏」：类名带 Dock（UIKeyboardDockView / _UIKeyboardDockView），
/// 或者类名带 Bottom 且高度在一条栏的范围内（不同 iOS 版本命名不一样）。
static void LDDCollectDockViews(UIView *root, NSInteger depth, NSMutableArray<UIView *> *out) {
    if (depth < 0 || out.count > 8) return;
    for (UIView *sub in root.subviews) {
        NSString *cn = NSStringFromClass([sub class]) ?: @"";
        BOOL byName = [cn rangeOfString:@"Dock" options:NSCaseInsensitiveSearch].location != NSNotFound;
        BOOL byGeom = [cn rangeOfString:@"Bottom" options:NSCaseInsensitiveSearch].location != NSNotFound;
        if (byName || byGeom) {
            if (sub.bounds.size.width > 120 && sub.bounds.size.height >= 20 && sub.bounds.size.height <= 100) {
                [out addObject:sub];
            }
        }
        LDDCollectDockViews(sub, depth - 1, out);
    }
}

/// 缓存找到的 dock 视图：键盘布局每次 layoutSubviews 都会走一遍，
/// 每次都全树扫一遍太贵，找到一次就记住，视图没了再重找。
static NSArray<UIView *> *LDDDockViewsForLayout(UIView *layout) {
    NSMutableArray<UIView *> *cached = objc_getAssociatedObject(layout, &kLDDDockListKey);
    if (cached.count) {
        BOOL alive = YES;
        for (UIView *v in cached) { if (!v.superview) { alive = NO; break; } }
        if (alive) return cached;
    }
    NSMutableArray<UIView *> *found = [NSMutableArray array];
    UIView *node = layout;
    for (NSInteger up = 0; node && up < 6; up++) {
        LDDCollectDockViews(node, 3, found);
        node = node.superview;
    }
    objc_setAssociatedObject(layout, &kLDDDockListKey, found, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return found;
}

/// 键盘底部那条「地球 / 麦克风」栏是独立的 dock 视图，不挂在
/// UIKeyboardLayoutStar 下面。只换键区的话，底下还是原生的浅灰，
/// 整体看起来就是「在原生键盘上叠了一层」。这里把它一起染成皮肤底色。
static void LDDApplyDockBackground(UIView *layout, LDDTheme *theme) {
    UIColor *color = theme.keyboardBackground ?: theme.keyStyle.background;
    if (!color) return;
    NSInteger n = 0;
    for (UIView *sub in LDDDockViewsForLayout(layout)) {
        if (!objc_getAssociatedObject(sub, &kLDDDockOrigKey)) {
            objc_setAssociatedObject(sub, &kLDDDockOrigKey,
                                     sub.backgroundColor ?: [UIColor clearColor],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (![sub.backgroundColor isEqual:color]) sub.backgroundColor = color;
        n++;
    }
    if (n > 0) {
        static NSInteger sLastDockCount = -1;
        if (n != sLastDockCount) {
            sLastDockCount = n;
            LDDDiagLog(@"[dock] tinted %ld views", (long)n);
        }
    }
}

static void LDDRestoreDockBackground(UIView *layout) {
    for (UIView *sub in LDDDockViewsForLayout(layout)) {
        UIColor *orig = objc_getAssociatedObject(sub, &kLDDDockOrigKey);
        if (orig) {
            sub.backgroundColor = orig;
            objc_setAssociatedObject(sub, &kLDDDockOrigKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    objc_setAssociatedObject(layout, &kLDDDockListKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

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

    LDDApplyDockBackground(layout, theme);
}

#pragma mark - 逐键贴图叠加层

// 系统键盘的字母键没有独立视图（整块键帽是一张图），只有回车/大小写/删除
// 这类特殊键才有 UIKBKeyView。皮肤里带 keys 逐键图片时，按 keyplane 的几何
// 位置把每张图铺在键盘上，这样没有视图的键也能显示自定义皮肤。
static char kLDDKeyOverlayKey;
static char kLDDKeyOverlaySigKey;
static char kLDDKeyOverlayPreSigKey;

/// 相对亮度（0 黑 ~ 1 白）。用来判断「底板色和键帽色是不是糊在一起」。
static CGFloat LDDColorLuma(UIColor *color) {
    if (!color) return 0.5;
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 0;
        if ([color getWhite:&w alpha:&a]) { r = g = b = w; }
    }
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

static UIColor *LDDShiftLuma(UIColor *color, CGFloat delta) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) return color;
    return [UIColor colorWithRed:MAX(0.0, MIN(1.0, r + delta))
                           green:MAX(0.0, MIN(1.0, g + delta))
                            blue:MAX(0.0, MIN(1.0, b + delta))
                           alpha:a];
}

#pragma mark - 全局按键微调（1.0.63：边框 / 圆角 / 光效 / 动效 / 候选字颜色）

/// 解析 #RGB / #RGBA / #RRGGBB / #RRGGBBAA
static UIColor *LDDColorFromHexString(NSString *hex) {
    if (![hex isKindOfClass:[NSString class]] || hex.length == 0) return nil;
    NSString *s = [hex stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([s hasPrefix:@"#"]) s = [s substringFromIndex:1];
    if ([s hasPrefix:@"0x"] || [s hasPrefix:@"0X"]) s = [s substringFromIndex:2];
    if (s.length == 3 || s.length == 4) {
        NSMutableString *dup = [NSMutableString string];
        for (NSUInteger i = 0; i < s.length; i++) {
            unichar c = [s characterAtIndex:i];
            [dup appendFormat:@"%C%C", c, c];
        }
        s = dup;
    }
    if (s.length != 6 && s.length != 8) return nil;
    unsigned int v = 0;
    NSScanner *sc = [NSScanner scannerWithString:s];
    if (![sc scanHexInt:&v]) return nil;
    if (s.length == 6) {
        return [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0
                               green:((v >> 8) & 0xFF) / 255.0
                                blue:(v & 0xFF) / 255.0
                               alpha:1.0];
    }
    return [UIColor colorWithRed:((v >> 24) & 0xFF) / 255.0
                           green:((v >> 16) & 0xFF) / 255.0
                            blue:((v >> 8) & 0xFF) / 255.0
                           alpha:(v & 0xFF) / 255.0];
}

#pragma mark - 神秘功能（移植自白衣168键盘 / KeyboardHook）—— 高性能缓存版（1.0.77）

// 热路径优化原则：
//   1) 所有开关 / 色值只在偏好变化通知里读一次，hook 里只读内存里的 BOOL / 指针；
//   2) 动态 UIColor、边框颜色、渐变色全部缓存，绝不在 layoutSubviews 里反复创建；
//   3) 判断深浅色不再遍历窗口 / 响应链，只读 traitCollection；
//   4) 离屏阴影的 UIBezierPath 按 bounds+圆角缓存，尺寸不变就不再重建；
//   5) 所有图层属性「值没变就不写」，避免每帧触发 CoreAnimation 重绘。

static BOOL gMysReady = NO;
static BOOL gMysColorOn = NO;
static BOOL gMysHideSysKeyBg = NO;
static BOOL gMysCornerOn = NO;
static BOOL gMysCandColorOn = NO;
static BOOL gMysCandGradientOn = NO;
static BOOL gMysHideCnEn = NO;
static BOOL gMysHideSep = NO;
static BOOL gMysShadowOn = NO;
static BOOL gMysBorderOn = NO;
static CGFloat gMysCornerRadius = 0.0;
static CGFloat gMysShadowOpacity = 0.0;
static CGFloat gMysShadowOffX = 0.0;
static CGFloat gMysShadowOffY = 0.0;
static CGFloat gMysShadowRadius = 0.0;
static CGFloat gMysBorderWidth = 0.0;
static CGFloat gMysScreenScale = 2.0;

static UIColor *gMysBgColor = nil;
static UIColor *gMysCandColor = nil;
static UIColor *gMysBorderLight = nil;
static UIColor *gMysBorderDark = nil;
static UIColor *gMysClearColor = nil;
static UIColor *gMysShadowUIColor = nil;

static void LDDMysRefreshState(void) {
    LDDThemeManager *m = [LDDThemeManager shared];

    gMysColorOn = m.mysteryColorEnabled;
    gMysHideSysKeyBg = gMysColorOn && m.mysteryHideSystemKeyBackground;
    gMysCornerOn = m.mysteryCornerEnabled;
    gMysCandColorOn = m.mysteryCandidateColorEnabled;
    gMysCandGradientOn = m.mysteryCandidateGradientEnabled;
    gMysHideCnEn = m.mysteryHideChineseEnglish;
    gMysHideSep = m.mysteryHideSeparatorLine;
    gMysShadowOn = m.mysteryShadowEnabled;
    gMysBorderOn = m.mysteryBorderEnabled;

    gMysCornerRadius = MAX(0.0, MIN(40.0, m.mysteryCornerRadius));
    gMysShadowOpacity = MAX(0.0, MIN(1.0, m.mysteryShadowOpacity));
    gMysShadowOffX = MAX(-5.0, MIN(5.0, m.mysteryShadowOffsetX));
    gMysShadowOffY = MAX(-5.0, MIN(5.0, m.mysteryShadowOffsetY));
    gMysShadowRadius = MAX(0.0, MIN(10.0, m.mysteryShadowRadius));
    gMysBorderWidth = MAX(0.0, MIN(5.0, m.mysteryBorderWidth));
    CGFloat borderOpacity = MAX(0.0, MIN(1.0, m.mysteryBorderOpacity));

    // 键盘背景色：动态色只创建一次，之后所有视图共用同一个对象
    if (gMysColorOn) {
        UIColor *fallback = [UIColor colorWithRed:0.92 green:0.92 blue:0.92 alpha:1.0];
        UIColor *light = LDDColorFromHexString(m.mysteryLightColorHex) ?: fallback;
        UIColor *dark = LDDColorFromHexString(m.mysteryDarkColorHex) ?: fallback;
        if (@available(iOS 13.0, *)) {
            gMysBgColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
                return tc.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light;
            }];
        } else {
            gMysBgColor = light;
        }
    } else {
        gMysBgColor = nil;
    }

    // 候选词颜色 / 边框浅深色：同样只在这里解析并缓存
    gMysCandColor = gMysCandColorOn
        ? (LDDColorFromHexString(m.mysteryCandidateColorHex) ?: [UIColor whiteColor])
        : nil;
    if (gMysBorderOn) {
        UIColor *bl = LDDColorFromHexString(m.mysteryBorderLightColorHex) ?: [UIColor blackColor];
        UIColor *bd = LDDColorFromHexString(m.mysteryBorderDarkColorHex) ?: [UIColor whiteColor];
        gMysBorderLight = [bl colorWithAlphaComponent:borderOpacity];
        gMysBorderDark = [bd colorWithAlphaComponent:borderOpacity];
    } else {
        gMysBorderLight = nil;
        gMysBorderDark = nil;
    }

    if (!gMysClearColor) gMysClearColor = [UIColor clearColor];
    if (!gMysShadowUIColor) gMysShadowUIColor = [UIColor blackColor];
    if (gMysScreenScale <= 0.0) gMysScreenScale = [UIScreen mainScreen].scale;

    gMysReady = YES;
}

static inline void LDDMysEnsureReady(void) {
    if (!gMysReady) LDDMysRefreshState();
}

/// 当前视图是不是深色模式：只查 traitCollection，不再遍历窗口 / 响应链
static inline BOOL LDDMysIsDark(UIView *view) {
    if (!view) return NO;
    UITraitCollection *tc = view.traitCollection;
    if (tc.userInterfaceStyle == UIUserInterfaceStyleUnspecified && view.window) {
        tc = view.window.traitCollection;
    }
    return tc.userInterfaceStyle == UIUserInterfaceStyleDark;
}

/// 键盘背景色（已缓存）
static inline UIColor *LDDMysBackgroundColor(void) {
    return gMysBgColor;
}

/// 按键边框颜色：直接取缓存的浅色 / 深色对象，不再每次解析 hex
static inline UIColor *LDDMysBorderColor(UIView *view) {
    return LDDMysIsDark(view) ? gMysBorderDark : gMysBorderLight;
}

/// 候选词自定义颜色（已缓存）
static inline UIColor *LDDMysCandidateColor(void) {
    return gMysCandColor;
}

/// 候选词渐变色：渐变图全局只画一次，pattern color 也只建一次
static UIColor *LDDMysGradientColor(void) {
    static UIColor *cached = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        CGSize size = CGSizeMake(240, 36);
        UIGraphicsBeginImageContextWithOptions(size, NO, 0);
        CGContextRef ctx = UIGraphicsGetCurrentContext();
        if (ctx) {
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            NSArray *colors = @[
                (__bridge id)[UIColor colorWithRed:0.98 green:0.60 blue:0.32 alpha:1.0].CGColor,
                (__bridge id)[UIColor colorWithRed:0.96 green:0.38 blue:0.48 alpha:1.0].CGColor,
                (__bridge id)[UIColor colorWithRed:0.70 green:0.42 blue:0.92 alpha:1.0].CGColor,
                (__bridge id)[UIColor colorWithRed:0.40 green:0.62 blue:0.96 alpha:1.0].CGColor,
            ];
            CGFloat locs[4] = {0.0, 0.34, 0.68, 1.0};
            CGGradientRef grad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)colors, locs);
            if (grad) {
                CGContextDrawLinearGradient(ctx, grad,
                    CGPointMake(0, size.height * 0.5), CGPointMake(size.width, size.height * 0.5), 0);
                CGGradientRelease(grad);
            }
            CGColorSpaceRelease(cs);
        }
        UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        cached = img ? [UIColor colorWithPatternImage:img] : nil;
    });
    return cached;
}

/// 隐藏系统按键灰色背景：把按键视图里的 Background 子视图透明化，并把自身底色清空
static inline void LDDMysApplyHideSystemKeyBackgroundToKey(UIView *key) {
    if (!key) return;
    LDDMysEnsureReady();
    if (!gMysHideSysKeyBg) return;

    static Class sBgCls = nil;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{ sBgCls = NSClassFromString(@"UIKBKeyBackgroundView"); });

    for (UIView *sub in key.subviews) {
        if ((sBgCls && [sub isKindOfClass:sBgCls]) ||
            [NSStringFromClass([sub class]) containsString:@"Background"]) {
            if (sub.alpha != 0.0) sub.alpha = 0.0;
        }
    }
    if (key.backgroundColor != gMysClearColor && ![key.backgroundColor isEqual:gMysClearColor]) {
        key.backgroundColor = gMysClearColor;
    }
}

/// 特殊输入视图（表情搜索 / 自动填充条）跟随键盘背景色
static inline void LDDMysApplyInputViewBackground(UIView *v) {
    if (!v) return;
    LDDMysEnsureReady();
    if (!gMysColorOn) return;

    static Class sEmojiCls = nil;
    static Class sAutoFillCls = nil;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        sEmojiCls = NSClassFromString(@"TUIEmojiSearchInputView");
        sAutoFillCls = NSClassFromString(@"_SFAutoFillInputView");
    });

    if ((sEmojiCls && [v isKindOfClass:sEmojiCls]) ||
        (sAutoFillCls && [v isKindOfClass:sAutoFillCls])) {
        if (v.backgroundColor != gMysBgColor && ![v.backgroundColor isEqual:gMysBgColor]) {
            v.backgroundColor = gMysBgColor;
        }
    }
}

/// 候选字色值支持多个颜色：「#C9B6E4,#A288E3,#E6D49F」逗号 / 空格分隔
static NSArray<UIColor *> *LDDColorListFromHexString(NSString *raw) {
    NSMutableArray<UIColor *> *out = [NSMutableArray array];
    if (![raw isKindOfClass:[NSString class]] || raw.length == 0) return out;
    NSCharacterSet *seps = [NSCharacterSet characterSetWithCharactersInString:@",;| \t\n"];
    for (NSString *part in [raw componentsSeparatedByCharactersInSet:seps]) {
        UIColor *c = LDDColorFromHexString(part);
        if (c) [out addObject:c];
    }
    return out;
}

/// 特别功能：适配 KeyPrimeX。参考插件开启时通过 Darwin 通知唤醒 KeyPrimeX。
/// 只做一次状态边沿判断，不扫描视图树，开销可忽略。
static void LDDApplyKeyPrimeXIfNeeded(void) {
    LDDThemeManager *m = [LDDThemeManager shared];
    static NSInteger lastKPX = -1;
    NSInteger kpx = m.adaptKeyPrimeX ? 1 : 0;
    if (kpx == lastKPX) return;
    lastKPX = kpx;
    if (kpx == 1) {
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             CFSTR("com.binglan.keyprimex.core.show"),
                                             NULL, NULL, YES);
        LDDDiagLog(@"[global] adaptKeyPrimeX on -> posted com.binglan.keyprimex.core.show");
    }
}

/// 参考插件光晕配色：arc4random_uniform(10) 从 10 个预设色相里取一个。
static UIColor *LDDReferenceGlowColor(void) {
    static const CGFloat hues[10] = {0.0, 0.09, 0.15, 0.29, 0.45, 0.54, 0.62, 0.73, 0.82, 0.92};
    uint32_t i = arc4random_uniform(10);
    return [UIColor colorWithHue:hues[i % 10] saturation:0.83 brightness:1.0 alpha:1.0];
}

/// 参考插件 0x39de4：双层圆角光晕（Far / Near），按下时以关键帧闪烁扩散。
/// Far：外扩 1.5*range，圆角 + 1.5*range，背景透明度 0.17，阴影半径 20*range，
///      shadowOpacity 0.9，opacity [0,0.7,0.53,0]，scale 0.94 -> 1.18。
/// Near：原尺寸，背景透明度 0.1，阴影半径 9*range，shadowOpacity 0.94，
///      opacity [0,0.92,0.55,0]，scale 0.94 -> 1.11。动画时长 0.42，easeOut。
static void LDDPlayReferenceHalo(UIView *keyView, UIColor *baseColor, CGFloat range) {
    if (!keyView || !keyView.layer || !keyView.layer.superlayer || !baseColor) return;
    range = MAX(0.0, MIN(3.0, range));
    if (range <= 0.001) return;
    CALayer *keyLayer = keyView.layer;
    CALayer *host = keyLayer.superlayer;
    for (CALayer *l in [host.sublayers copy]) {
        if ([l.name isEqualToString:@"BLWXFXRoundedGlowFar"] ||
            [l.name isEqualToString:@"BLWXFXRoundedGlowNear"]) {
            [l removeFromSuperlayer];
        }
    }
    CGFloat corner = keyLayer.cornerRadius;
    if (corner <= 0.01) corner = 14.0;
    CGRect kf = keyLayer.frame;
    if (CGRectIsEmpty(kf)) kf = keyView.frame;
    CGFloat inset = 1.5 * range;

    CALayer *far = [CALayer layer];
    far.name = @"BLWXFXRoundedGlowFar";
    far.frame = CGRectMake(kf.origin.x - inset, kf.origin.y - inset,
                           kf.size.width + inset * 2.0, kf.size.height + inset * 2.0);
    far.cornerRadius = corner + inset;
    far.backgroundColor = [baseColor colorWithAlphaComponent:0.17].CGColor;
    far.shadowColor = baseColor.CGColor;
    far.shadowOffset = CGSizeZero;
    far.shadowRadius = 20.0 * range;
    far.shadowOpacity = 0.9f;
    far.shadowPath = [UIBezierPath bezierPathWithRoundedRect:far.bounds cornerRadius:far.cornerRadius].CGPath;
    far.opacity = 0.0f;
    far.zPosition = -0.1f;

    CALayer *near = [CALayer layer];
    near.name = @"BLWXFXRoundedGlowNear";
    near.frame = kf;
    near.cornerRadius = corner;
    near.backgroundColor = [baseColor colorWithAlphaComponent:0.10].CGColor;
    near.shadowColor = baseColor.CGColor;
    near.shadowOffset = CGSizeZero;
    near.shadowRadius = 9.0 * range;
    near.shadowOpacity = 0.94f;
    near.shadowPath = [UIBezierPath bezierPathWithRoundedRect:near.bounds cornerRadius:near.cornerRadius].CGPath;
    near.opacity = 0.0f;
    near.zPosition = -0.1f;

    [host insertSublayer:far below:keyLayer];
    [host insertSublayer:near below:keyLayer];

    CAMediaTimingFunction *easeOut = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    CAKeyframeAnimation *fo = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    fo.values = @[@0.0, @0.7, @0.53, @0.0];
    fo.keyTimes = @[@0.0, @0.12, @0.39, @1.0];
    fo.duration = 0.42;
    [far addAnimation:fo forKey:@"BLWXFXHaloOpacity"];
    CABasicAnimation *fs = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    fs.fromValue = @0.94; fs.toValue = @1.18; fs.duration = 0.42;
    fs.timingFunction = easeOut;
    [far addAnimation:fs forKey:@"BLWXFXRoundedSpread"];

    CAKeyframeAnimation *no = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    no.values = @[@0.0, @0.92, @0.55, @0.0];
    no.keyTimes = @[@0.0, @0.12, @0.39, @1.0];
    no.duration = 0.42;
    [near addAnimation:no forKey:@"BLWXFXHaloOpacity"];
    CABasicAnimation *ns = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    ns.fromValue = @0.94; ns.toValue = @1.11; ns.duration = 0.42;
    ns.timingFunction = easeOut;
    [near addAnimation:ns forKey:@"BLWXFXRoundedSpread"];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.46 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [far removeFromSuperlayer];
        [near removeFromSuperlayer];
    });
}

/// 参考插件 0x394a4：按键缩放。按下 1.0 -> 1 - 0.08*bounceRange，
/// duration 0.095，easeOut，fillMode forwards，removedOnCompletion NO；
/// 松手用 BLWXFXWholeRelease 还原到 1.0。
static void LDDApplyReferenceBounce(UIView *view, BOOL pressed, CGFloat range) {
    if (!view || !view.layer) return;
    CALayer *layer = view.layer;
    [layer removeAnimationForKey:@"BLWXFXWholePress"];
    [layer removeAnimationForKey:@"BLWXFXWholeRelease"];
    range = MAX(0.0, MIN(2.0, range));
    CGFloat shrunk = MAX(0.0, 1.0 - 0.08 * range);
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    a.fromValue = @(pressed ? 1.0 : shrunk);
    a.toValue = @(pressed ? shrunk : 1.0);
    a.duration = pressed ? 0.095 : 0.12;
    a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    a.fillMode = kCAFillModeForwards;
    a.removedOnCompletion = NO;
    [layer addAnimation:a forKey:(pressed ? @"BLWXFXWholePress" : @"BLWXFXWholeRelease")];
}

/// 把「边框 / 圆角 / 光效」叠到单颗键的容器视图上（容器不裁剪，光晕才画得出来）
static void LDDApplyGlobalKeyStyle(UIView *cellView, LDDTheme *theme) {
    if (!cellView) return;
    LDDThemeManager *m = [LDDThemeManager shared];
    CGFloat maxR = MIN(cellView.bounds.size.width, cellView.bounds.size.height) / 2.0;

    if (m.keyRadiusEnabled) {
        CGFloat r = MIN(MAX(0.0, m.keyRadius), maxR);
        cellView.layer.cornerRadius = r;
        for (UIView *sub in cellView.subviews) {
            if ([sub isKindOfClass:[UIImageView class]] || sub.backgroundColor) {
                sub.layer.cornerRadius = r;
            }
        }
    }
    if (m.keyBorderEnabled) {
        UIColor *bc = LDDColorFromHexString(m.keyBorderColorHex) ?: [UIColor blackColor];
        cellView.layer.borderWidth = m.keyBorderWidth;
        cellView.layer.borderColor = bc.CGColor;
    } else {
        cellView.layer.borderWidth = 0;
    }
    // 光效不再常驻阴影：参考插件的 Far/Near 双层光晕是按下时由手势触发的
    // 关键帧动画（opacity 0 -> 峰值 -> 0），按下时画在 cell.layer 的父层下方。
    cellView.layer.masksToBounds = NO;
    cellView.layer.shadowOpacity = 0.0f;
    cellView.layer.shadowPath = NULL;
}

/// 候选栏文字颜色（1.0.73：改为「登记缓存 + UILabel setter 即时上色」）。
/// 旧实现每次全窗口 BFS 最多 8000 个节点、还做 O(n²) 的 removeObjectAtIndex:0，
/// 开了候选色之后每次布局/刷新都扫全树，是键盘卡顿的主要来源之一；
/// 而且只识别系统 UIKeyboardCandidateView 的类名，微信输入法等自定义候选栏根本命中不了。
static char kLDDOrigCandidateColorKey;
static char kLDDOrigCandidateAttrKey;
static char kLDDCandidateMarkedKey;
static NSInteger gLDDCandHitViews = 0;
static NSInteger gLDDCandLabels = 0;
static BOOL gLDDInCandidateApply = NO;

static NSHashTable *LDDCandidateLabelRegistry(void) {
    static NSHashTable *t; static dispatch_once_t once;
    dispatch_once(&once, ^{ t = [NSHashTable weakObjectsHashTable]; });
    return t;
}

static BOOL LDDClassLooksLikeCandidate(NSString *s) {
    if (!s.length) return NO;
    static NSArray<NSString *> *keys;
    static dispatch_once_t once; dispatch_once(&once, ^{ keys = @[@"candidate",@"prediction",@"suggestion",@"typedstring",@"typebar"]; });
    NSString *low = s.lowercaseString;
    for (NSString *k in keys) if ([low rangeOfString:k].location != NSNotFound) return YES;
    return NO;
}

static BOOL LDDAncestorLooksLikeCandidate(UIView *v, UIView **outRoot) {
    UIView *p = v; NSInteger d = 0;
    while (p && d++ < 10) {
        NSString *cn = NSStringFromClass([p class]);
        if (LDDClassLooksLikeCandidate(cn) ||
            (p.layer.name.length && LDDClassLooksLikeCandidate(p.layer.name)) ||
            (p.accessibilityIdentifier.length && LDDClassLooksLikeCandidate(p.accessibilityIdentifier))) {
            if (outRoot) *outRoot = p;
            return YES;
        }
        p = p.superview;
    }
    return NO;
}

static BOOL LDDIsInKeyboardTree(UIView *v) {
    UIView *p = v; NSInteger d = 0;
    while (p && d++ < 14) {
        NSString *low = (NSStringFromClass([p class]) ?: @"").lowercaseString;
        if ([low rangeOfString:@"keyboard"].location != NSNotFound ||
            [low rangeOfString:@"candidate"].location != NSNotFound ||
            [low rangeOfString:@"prediction"].location != NSNotFound ||
            [low rangeOfString:@"suggestion"].location != NSNotFound ||
            [low rangeOfString:@"inputview"].location != NSNotFound ||
            [low rangeOfString:@"uiinput"].location != NSNotFound ||
            [low rangeOfString:@"uikb"].location != NSNotFound) return YES;
        p = p.superview;
    }
    return NO;
}

/// 1.0.74：找某个视图所在的「键盘根容器」。
/// 不依赖 UIWindow：第三方输入法扩展进程里 UIApplication.windows 为 0、
/// 视图也可能没有 window，但 superview 链和 bounds 始终在。
static UIView *LDDCandidateRootForView(UIView *v) {
    UIView *root = nil;
    UIView *p = v.superview; NSInteger d = 0;
    while (p && d++ < 18) {
        if ([p isKindOfClass:[UIWindow class]]) break;
        CGSize s = p.bounds.size;
        if (s.width >= 180.0 && s.height >= 80.0 && s.height <= 540.0 && s.width <= 900.0) root = p;
        p = p.superview;
    }
    if (root) return root;
    return LDDTopmostAncestor(v);
}

/// 第三方输入法（微信输入法 / 搜狗等）候选条类名五花八门，用几何位置兜底：
/// 位于键盘视图树顶部候选条区域的 UILabel。1.0.74 去掉 window 依赖，
/// 兼容 wxkb_plugin 这类无 UIWindow 的键盘扩展进程。
static BOOL LDDLabelLooksLikeCandidateStrip(UILabel *lab) {
    if (!lab || lab.hidden || lab.alpha < 0.05 || !lab.superview) return NO;
    if (lab.attributedText.length == 0 && lab.text.length == 0) return NO;
    CGSize ls = lab.bounds.size;
    if (ls.width < 2.0 || ls.height < 4.0) return NO;
    UIView *root = LDDCandidateRootForView(lab);
    if (!root || root == lab) return NO;
    // 键帽/按键/工具栏内部的 label 不是候选词
    UIView *p = lab.superview; NSInteger d = 0;
    while (p && p != root && d++ < 10) {
        NSString *low = (NSStringFromClass([p class]) ?: @"").lowercaseString;
        if ([low rangeOfString:@"toolbar"].location != NSNotFound ||
            [low rangeOfString:@"keycap"].location != NSNotFound ||
            [low rangeOfString:@"keyview"].location != NSNotFound ||
            [low rangeOfString:@"keybutton"].location != NSNotFound ||
            [low rangeOfString:@"keylabel"].location != NSNotFound ||
            [low rangeOfString:@"uikb"].location != NSNotFound) return NO;
        if ([low rangeOfString:@"key"].location != NSNotFound &&
            [low rangeOfString:@"keyboard"].location == NSNotFound &&
            [low rangeOfString:@"candidate"].location == NSNotFound) return NO;
        p = p.superview;
    }
    CGRect r = [lab convertRect:lab.bounds toView:root];
    if (r.size.width < 2.0 || r.size.height < 2.0) return NO;
    CGFloat W = root.bounds.size.width, H = root.bounds.size.height;
    if (r.origin.x + r.size.width < -8.0 || r.origin.x > W + 8.0) return NO;
    // 候选条本身是一个独立矮容器（高度 <= 96）：里面的 label 都是候选词
    if (H <= 96.0 && W >= 200.0) return YES;
    // 更大的键盘容器：只取顶部候选条区域（避开下面的按键区）
    CGFloat topLimit = MIN(110.0, H * 0.34);
    CGFloat midY = CGRectGetMidY(r);
    if (midY >= -8.0 && midY <= topLimit) return YES;
    return NO;
}

static void LDDCollectCandidateLabels(UIView *root, NSMutableArray<UILabel *> *out, NSInteger depth) {
    if (!root || depth > 10 || out.count > 80) return;
    if ([root isKindOfClass:[UILabel class]]) {
        UILabel *lab = (UILabel *)root;
        if (lab.attributedText.length > 0 || lab.text.length > 0) [out addObject:lab];
    }
    for (UIView *sub in root.subviews) LDDCollectCandidateLabels(sub, out, depth + 1);
}

static void LDDApplyCandidateColorToLabel(UILabel *lab, NSArray<UIColor *> *colors, NSUInteger idx) {
    if (!lab || colors.count == 0) return;
    UIColor *color = colors[idx % colors.count];
    BOOL oldGuard = gLDDInCandidateApply;
    gLDDInCandidateApply = YES;
    @try {
        NSAttributedString *curAttr = lab.attributedText;
        if (curAttr.length > 0) {
            NSAttributedString *origAttr = objc_getAssociatedObject(lab, &kLDDOrigCandidateAttrKey);
            if (!origAttr || (curAttr.string.length && ![origAttr.string isEqualToString:curAttr.string])) {
                objc_setAssociatedObject(lab, &kLDDOrigCandidateAttrKey, curAttr,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            NSMutableAttributedString *m = [curAttr mutableCopy];
            if (m.length) {
                [m addAttribute:NSForegroundColorAttributeName value:color range:NSMakeRange(0, m.length)];
                if (![lab.attributedText isEqualToAttributedString:m]) lab.attributedText = m;
            }
        } else if (lab.text.length > 0) {
            UIColor *oldColor = lab.textColor;
            if (!objc_getAssociatedObject(lab, &kLDDOrigCandidateColorKey)) {
                objc_setAssociatedObject(lab, &kLDDOrigCandidateColorKey,
                                         oldColor ?: [UIColor labelColor],
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            if (!oldColor || ![oldColor isEqual:color]) lab.textColor = color;
        }
    } @catch (__unused NSException *e) {}
    gLDDInCandidateApply = oldGuard;
}

static void LDDRestoreCandidateColors(void) {
    if (gLDDInCandidateApply) return;
    gLDDInCandidateApply = YES;
    @try {
        for (id obj in [LDDCandidateLabelRegistry().allObjects copy]) {
            if (![obj isKindOfClass:[UILabel class]]) continue;
            UILabel *lab = (UILabel *)obj;
            NSAttributedString *origAttr = objc_getAssociatedObject(lab, &kLDDOrigCandidateAttrKey);
            if (origAttr) {
                lab.attributedText = origAttr;
                objc_setAssociatedObject(lab, &kLDDOrigCandidateAttrKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            UIColor *orig = objc_getAssociatedObject(lab, &kLDDOrigCandidateColorKey);
            if (orig) {
                lab.textColor = orig;
                objc_setAssociatedObject(lab, &kLDDOrigCandidateColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            objc_setAssociatedObject(lab, &kLDDCandidateMarkedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        [LDDCandidateLabelRegistry() removeAllObjects];
    } @catch (__unused NSException *e) {}
    gLDDInCandidateApply = NO;
}

static NSArray<UILabel *> *LDDSortedCandidateLabels(NSArray<UILabel *> *src) {
    NSMutableArray<UILabel *> *arr = [NSMutableArray array];
    for (UILabel *l in src) {
        if ([l isKindOfClass:[UILabel class]] && (l.superview || l.window) &&
            !l.hidden && l.alpha > 0.05 &&
            (l.text.length > 0 || l.attributedText.length > 0)) [arr addObject:l];
    }
    [arr sortUsingComparator:^NSComparisonResult(UILabel *a, UILabel *b) {
        UIView *raRoot = a.window ?: LDDCandidateRootForView(a);
        UIView *rbRoot = b.window ?: LDDCandidateRootForView(b);
        CGRect ra = raRoot ? [a convertRect:a.bounds toView:raRoot] : a.bounds;
        CGRect rb = rbRoot ? [b convertRect:b.bounds toView:rbRoot] : b.bounds;
        if (fabs(CGRectGetMidY(ra) - CGRectGetMidY(rb)) > 12.0)
            return ra.origin.y < rb.origin.y ? NSOrderedAscending : NSOrderedDescending;
        if (fabs(ra.origin.x - rb.origin.x) < 0.5) return NSOrderedSame;
        return ra.origin.x < rb.origin.x ? NSOrderedAscending : NSOrderedDescending;
    }];
    return arr;
}

static void LDDApplyColorsToCandidateLabels(NSArray<UILabel *> *raw, NSArray<UIColor *> *colors) {
    NSArray<UILabel *> *sorted = LDDSortedCandidateLabels(raw);
    NSUInteger idx = 0;
    for (UILabel *lab in sorted) {
        objc_setAssociatedObject(lab, &kLDDCandidateMarkedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [LDDCandidateLabelRegistry() addObject:lab];
        LDDApplyCandidateColorToLabel(lab, colors, idx++);
    }
    gLDDCandLabels += (NSInteger)sorted.count;
}

/// 扫描窗口树找候选栏（限频、异步、O(n)），只有发现新候选栏时才跑。
static void LDDApplyCandidateColorScan(void) {
    LDDThemeManager *gm = [LDDThemeManager shared];
    if (!LDDIsEnabled() || !gm.candidateColorEnabled) {
        LDDRestoreCandidateColors();
        return;
    }
    NSArray<UIColor *> *colors = LDDColorListFromHexString(gm.candidateColorHex);
    if (colors.count == 0) colors = @[[UIColor labelColor]];
    gLDDCandHitViews = 0;
    gLDDCandLabels = 0;
    NSMutableArray<UILabel *> *found = [NSMutableArray array];
    NSMutableSet<UILabel *> *seen = [NSMutableSet set];
    NSMutableArray<UIView *> *roots = [NSMutableArray array];
    for (UIWindow *win in LDDAppWindows()) if (win && ![roots containsObject:win]) [roots addObject:win];
    for (id obj in [LDDCustomRootRegistry().allObjects copy]) {
        if ([obj isKindOfClass:[UIView class]] && ![roots containsObject:obj]) [roots addObject:obj];
    }
    for (UIView *win in roots) {
        if (!win) continue;
        NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:win];
        NSInteger guard = 0;
        while (stack.count && guard++ < 3500) {
            UIView *v = stack.lastObject;
            [stack removeLastObject];
            NSString *cls = NSStringFromClass([v class]) ?: @"";
            if (LDDClassLooksLikeCandidate(cls) ||
                (v.layer.name.length && LDDClassLooksLikeCandidate(v.layer.name))) {
                gLDDCandHitViews++;
                NSMutableArray<UILabel *> *sub = [NSMutableArray array];
                LDDCollectCandidateLabels(v, sub, 0);
                for (UILabel *l in sub) if (![seen containsObject:l]) { [seen addObject:l]; [found addObject:l]; }
                continue;
            }
            if ([v isKindOfClass:[UILabel class]]) {
                UILabel *lab = (UILabel *)v;
                if (objc_getAssociatedObject(lab, &kLDDCandidateMarkedKey) ||
                    LDDLabelLooksLikeCandidateStrip(lab)) {
                    if (lab.text.length > 0 || lab.attributedText.length > 0) {
                        if (![seen containsObject:lab]) { [seen addObject:lab]; [found addObject:lab]; }
                    }
                }
            }
            NSArray<UIView *> *subs = v.subviews;
            for (NSInteger i = (NSInteger)subs.count - 1; i >= 0; i--) [stack addObject:subs[i]];
        }
    }
    LDDApplyColorsToCandidateLabels(found, colors);
    static NSTimeInterval lastCandLog = 0;
    NSTimeInterval nowLog = [NSDate date].timeIntervalSince1970;
    if (nowLog - lastCandLog > 1.0 && (found.count > 0 || gLDDCandHitViews > 0)) {
        lastCandLog = nowLog;
        LDDDiagLog(@"[cand] scan roots=%lu hitViews=%ld labels=%lu",
                   (unsigned long)roots.count, (long)gLDDCandHitViews, (unsigned long)found.count);
    }
}

/// 候选栏自己刷新/布局时只重涂它这棵子树（很小，开销可忽略）。
static void LDDApplyCandidateColorInSubtree(UIView *view) {
    if (!view || !LDDIsEnabled()) return;
    @try {
        LDDThemeManager *gm = [LDDThemeManager shared];
        if (!gm.candidateColorEnabled) return;
        NSArray<UIColor *> *colors = LDDColorListFromHexString(gm.candidateColorHex);
        if (colors.count == 0) colors = @[[UIColor labelColor]];
        NSMutableArray<UILabel *> *sub = [NSMutableArray array];
        LDDCollectCandidateLabels(view, sub, 0);
        LDDApplyColorsToCandidateLabels(sub, colors);
    } @catch (__unused NSException *e) {}
}

/// 候选 label 文本更新（UILabel setter 钩子调用）：已登记或位于候选区域的直接重涂，
/// 不需要全窗口扫描；非候选 label 在这里快速返回。
static void LDDHandleCandidateLabelMaybe(UILabel *lab) {
    if (!lab || gLDDInCandidateApply) return;
    LDDThemeManager *gm = [LDDThemeManager shared];
    if (!LDDIsEnabled() || !gm.candidateColorEnabled) return;
    if (!lab.superview) return;
    if (lab.hidden || lab.alpha < 0.05) return;
    if (lab.attributedText.length == 0 && lab.text.length == 0) return;
    BOOL marked = objc_getAssociatedObject(lab, &kLDDCandidateMarkedKey) != nil;
    BOOL cand = marked || LDDAncestorLooksLikeCandidate(lab, NULL) || LDDLabelLooksLikeCandidateStrip(lab);
    if (!cand) return;
    NSArray<UIColor *> *colors = LDDColorListFromHexString(gm.candidateColorHex);
    if (colors.count == 0) colors = @[[UIColor labelColor]];
    objc_setAssociatedObject(lab, &kLDDCandidateMarkedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [LDDCandidateLabelRegistry() addObject:lab];
    // 计算它在这组候选词里的横向序号，多个颜色依次循环
    NSMutableArray<UILabel *> *group = [NSMutableArray array];
    for (id obj in [LDDCandidateLabelRegistry().allObjects copy]) {
        if ([obj isKindOfClass:[UILabel class]]) [group addObject:obj];
    }
    if (![group containsObject:lab]) [group addObject:lab];
    NSArray<UILabel *> *sorted = LDDSortedCandidateLabels(group);
    NSUInteger idx = 0;
    for (NSUInteger i = 0; i < sorted.count; i++) if (sorted[i] == lab) { idx = i; break; }
    LDDApplyCandidateColorToLabel(lab, colors, idx);
}

/// 1.0.73：合并 + 限频。布局回调里调用它只做极轻的调度；真正扫描最多 0.35s 一次，
/// 且放到主队列异步执行，不阻塞键盘首帧。
static void LDDApplyCandidateColorIfNeeded(BOOL force) {
    LDDThemeManager *gm = [LDDThemeManager shared];
    static BOOL wasOn = NO;
    if (!LDDIsEnabled() || !gm.candidateColorEnabled) {
        if (wasOn) {
            wasOn = NO;
            LDDRestoreCandidateColors();
        }
        return;
    }
    wasOn = YES;
    if (gLDDInCandidateApply) return;
    static BOOL scheduled = NO;
    static NSTimeInterval lastScan = 0;
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    if (scheduled) return;
    if (!force && now - lastScan < 0.35) return;
    if (force && now - lastScan < 0.05) return;
    lastScan = now;
    scheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        scheduled = NO;
        @autoreleasepool { LDDApplyCandidateColorScan(); }
    });
}

/// 兼容旧调用：restore=YES 还原，否则立即扫描一次。
static void LDDApplyCandidateTextColor(UIView *layout, NSArray<UIColor *> *colors, BOOL restore) {
    if (restore) { LDDRestoreCandidateColors(); return; }
    LDDApplyCandidateColorScan();
}

static void LDDApplyCandidateColorPass(void) {
    LDDThemeManager *gm = [LDDThemeManager shared];
    if (gm.candidateColorEnabled) LDDApplyCandidateColorScan();
    else LDDRestoreCandidateColors();
}

static char kLDDKeyAnimGestureKey;
static char kLDDAnimatingCellKey;

@interface LDDGesturePassthroughDelegate : NSObject <UIGestureRecognizerDelegate>
@end
@implementation LDDGesturePassthroughDelegate
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}
@end

@interface UIView (LDDKeyPressAnimation)
- (void)ldd_handleKeyPressGesture:(UILongPressGestureRecognizer *)gesture;
@end

@implementation UIView (LDDKeyPressAnimation)
- (void)ldd_handleKeyPressGesture:(UILongPressGestureRecognizer *)gesture {
    LDDThemeManager *m = [LDDThemeManager shared];
    UIView *overlay = objc_getAssociatedObject(self, &kLDDKeyOverlayKey);
    BOOL useOverlay = (overlay && !overlay.hidden);
    if (!useOverlay) {
        NSString *cls = NSStringFromClass([self class]) ?: @"";
        if ([cls rangeOfString:@"KeyboardLayout"].location != NSNotFound) return;
        if ([cls rangeOfString:@"LayoutStar"].location != NSNotFound) return;
    }
    if (!m.keyAnimEnabled && !m.keyGlowEnabled) return;
    CGFloat bounceRange = MAX(0.0, MIN(2.0, m.keyAnimStrength));
    CGFloat glowRange = MAX(0.0, MIN(3.0, m.keyGlowRange));

    if (gesture.state == UIGestureRecognizerStateBegan ||
        gesture.state == UIGestureRecognizerStateChanged) {
        UIView *hit = nil;
        if (useOverlay) {
            CGPoint p = [gesture locationInView:overlay];
            for (UIView *cell in overlay.subviews) {
                if (CGRectContainsPoint(cell.frame, p)) { hit = cell; break; }
            }
        } else {
            CGPoint p = [gesture locationInView:self];
            hit = LDDGenericKeyAtPoint(self, p);
        }
        UIView *prev = objc_getAssociatedObject(self, &kLDDAnimatingCellKey);
        if (prev && prev != hit) {
            if (m.keyAnimEnabled) LDDApplyReferenceBounce(prev, NO, bounceRange);
            objc_setAssociatedObject(self, &kLDDAnimatingCellKey, nil, OBJC_ASSOCIATION_ASSIGN);
        }
        if (hit && hit != prev) {
            objc_setAssociatedObject(self, &kLDDAnimatingCellKey, hit, OBJC_ASSOCIATION_ASSIGN);
            if (m.keyGlowEnabled) {
                LDDPlayReferenceHalo(hit, LDDReferenceGlowColor(), glowRange);
            }
            if (m.keyAnimEnabled) {
                LDDApplyReferenceBounce(hit, YES, bounceRange);
            }
        }
    } else if (gesture.state == UIGestureRecognizerStateEnded ||
               gesture.state == UIGestureRecognizerStateCancelled ||
               gesture.state == UIGestureRecognizerStateFailed) {
        UIView *prev = objc_getAssociatedObject(self, &kLDDAnimatingCellKey);
        objc_setAssociatedObject(self, &kLDDAnimatingCellKey, nil, OBJC_ASSOCIATION_ASSIGN);
        if (prev && m.keyAnimEnabled) {
            LDDApplyReferenceBounce(prev, NO, bounceRange);
        }
    }
}
@end

static void LDDInstallKeyAnimGesture(UIView *layout) {
    if (!layout) return;
    if (objc_getAssociatedObject(layout, &kLDDKeyAnimGestureKey)) return;
    // 透传手势：不拦截触摸，只是顺手看一眼前按下的是哪颗键，给画面里的键帽做缩放
    UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:layout
        action:@selector(ldd_handleKeyPressGesture:)];
    g.minimumPressDuration = 0.0;
    g.allowableMovement = 1000.0;
    g.cancelsTouchesInView = NO;
    g.delaysTouchesBegan = NO;
    g.delaysTouchesEnded = NO;
    LDDGesturePassthroughDelegate *del = [[LDDGesturePassthroughDelegate alloc] init];
    g.delegate = del;
    objc_setAssociatedObject(layout, &kLDDKeyAnimGestureKey, del, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [layout addGestureRecognizer:g];
}

/// =====================================================================
/// 1.0.73：通用键盘按键样式（第三方键盘 / 微信输入法）
/// ---------------------------------------------------------------------
/// 原生系统键盘的键帽是 UIKBKeyView，走上面的 overlay 网格；
/// 微信输入法等三方键盘自绘按键（UIButton/自定义 Key 视图），
/// 参考插件正是通过通用 UIView 钩子在它们的 layer 上写圆角/边框/动效。
/// 这里在 UIInputView（键盘根容器）布局后做一次限频扫描，按几何+类名识别按键，
/// 把神秘功能的圆角/边框/光效/动效直接作用在真实按键视图上。
/// =====================================================================
static char kLDDGenericOrigKey;
static char kLDDGenericTokenKey;
static NSHashTable *LDDGenericStyledViews(void) {
    static NSHashTable *t; static dispatch_once_t once;
    dispatch_once(&once, ^{ t = [NSHashTable weakObjectsHashTable]; });
    return t;
}

static NSMutableDictionary *LDDGenericSaveOrig(UIView *v) {
    if (!v) return nil;
    NSMutableDictionary *d = objc_getAssociatedObject(v, &kLDDGenericOrigKey);
    if (d) return d;
    d = [NSMutableDictionary dictionary];
    d[@"cr"] = @(v.layer.cornerRadius);
    d[@"mb"] = @(v.layer.masksToBounds);
    d[@"bw"] = @(v.layer.borderWidth);
    UIColor *bc = v.layer.borderColor ? [UIColor colorWithCGColor:v.layer.borderColor] : nil;
    d[@"bc"] = bc ?: [UIColor clearColor];
    objc_setAssociatedObject(v, &kLDDGenericOrigKey, d, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return d;
}

static void LDDGenericRestoreView(UIView *v) {
    if (!v) return;
    NSDictionary *d = objc_getAssociatedObject(v, &kLDDGenericOrigKey);
    if (d) {
        v.layer.cornerRadius = [d[@"cr"] doubleValue];
        v.layer.masksToBounds = [d[@"mb"] boolValue];
        v.layer.borderWidth = [d[@"bw"] doubleValue];
        UIColor *bc = d[@"bc"];
        v.layer.borderColor = bc ? bc.CGColor : [UIColor clearColor].CGColor;
    }
    objc_setAssociatedObject(v, &kLDDGenericOrigKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(v, &kLDDGenericTokenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void LDDRestoreGenericStyles(void) {
    for (UIView *v in [LDDGenericStyledViews().allObjects copy]) LDDGenericRestoreView(v);
    [LDDGenericStyledViews() removeAllObjects];
}

static BOOL LDDGenericViewLooksLikeKey(UIView *v, UIView *root) {
    if (!v || v == root || v.hidden || v.alpha < 0.05) return NO;
    if (v.tag == 7799) return NO;
    CGSize s = v.bounds.size;
    if (s.width < 20.0 || s.height < 24.0) return NO;
    if (s.width > root.bounds.size.width * 0.72 || s.height > 96.0) return NO;
    CGRect r = [v convertRect:v.bounds toView:root];
    if (r.size.width < 18.0 || r.size.height < 22.0) return NO;
    CGFloat midRel = CGRectGetMidY(r) / MAX(1.0, root.bounds.size.height);
    if (midRel < 0.34) return NO;   // 候选条 / 顶部工具栏区域
    // 一行/整块容器：子视图很多，继续往下找真正的按键
    if (v.subviews.count > 4) return NO;
    NSString *low = (NSStringFromClass([v class]) ?: @"").lowercaseString;
    if ([low rangeOfString:@"candidate"].location != NSNotFound ||
        [low rangeOfString:@"prediction"].location != NSNotFound ||
        [low rangeOfString:@"suggestion"].location != NSNotFound ||
        [low rangeOfString:@"toolbar"].location != NSNotFound) return NO;
    for (UIView *p = v.superview; p && p != root; p = p.superview) {
        if ([p isKindOfClass:[UIScrollView class]]) return NO;
    }
    BOOL clsKey = [low rangeOfString:@"key"].location != NSNotFound &&
                  [low rangeOfString:@"keyboard"].location == NSNotFound &&
                  [low rangeOfString:@"keyplane"].location == NSNotFound;
    BOOL control = [v isKindOfClass:[UIControl class]];
    BOOL hasBg = v.backgroundColor && CGColorGetAlpha(v.backgroundColor.CGColor) > 0.02;
    BOOL hasImg = v.layer.contents != NULL;
    // 1.0.74：微信输入法的按键多是自绘 UIButton/UIControl，自己不一定有
    // backgroundColor 或 contents（背景在子视图里），只按 UIControl 判定。
    if (!(clsKey || control || (hasBg && v.subviews.count <= 2) ||
          (hasImg && v.subviews.count <= 2))) return NO;
    return YES;
}

static void LDDCollectGenericKeys(UIView *v, UIView *root, NSMutableArray<UIView *> *out,
                                  NSInteger depth, NSInteger *guard) {
    if (!v || depth > 9 || ++(*guard) > 700 || out.count > 90) return;
    if (v != root && LDDGenericViewLooksLikeKey(v, root)) {
        [out addObject:v];
        return;
    }
    for (UIView *sub in v.subviews) LDDCollectGenericKeys(sub, root, out, depth + 1, guard);
}

static void LDDApplyGenericCornerRecursive(UIView *v, CGFloat r, NSInteger depth) {
    if (!v || depth > 2) return;
    LDDGenericSaveOrig(v);
    [LDDGenericStyledViews() addObject:v];
    v.layer.cornerRadius = r;
    v.layer.masksToBounds = YES;
    if (depth < 2) {
        for (UIView *sub in v.subviews) LDDApplyGenericCornerRecursive(sub, r, depth + 1);
    }
}

static void LDDApplyGenericStyleToView(UIView *v, LDDThemeManager *m, NSUInteger sig) {
    if (!v) return;
    NSNumber *tok = objc_getAssociatedObject(v, &kLDDGenericTokenKey);
    NSDictionary *d = objc_getAssociatedObject(v, &kLDDGenericOrigKey);
    CGFloat maxR = MIN(v.bounds.size.width, v.bounds.size.height) / 2.0;
    CGFloat wantR = m.keyRadiusEnabled ? MIN(MAX(0.0, m.keyRadius), maxR) : (d ? [d[@"cr"] doubleValue] : v.layer.cornerRadius);
    CGFloat wantBW = m.keyBorderEnabled ? MAX(0.0, MIN(6.0, m.keyBorderWidth)) : (d ? [d[@"bw"] doubleValue] : 0.0);
    UIColor *wantBC = m.keyBorderEnabled ? (LDDColorFromHexString(m.keyBorderColorHex) ?: [UIColor blackColor])
                                         : (d ? d[@"bc"] : [UIColor clearColor]);
    if (tok && tok.unsignedIntegerValue == sig && d) {
        // 已经按同一份配置处理过，再核对一次当前 layer 值：
        // 微信输入法会在按下/抬起时重置按键样式，只靠 token 会以为不用重涂。
        UIColor *curBC = v.layer.borderColor ? [UIColor colorWithCGColor:v.layer.borderColor] : nil;
        BOOL matches = fabs(v.layer.cornerRadius - wantR) < 0.02 &&
                       fabs(v.layer.borderWidth - wantBW) < 0.02 &&
                       (m.keyRadiusEnabled ? v.layer.masksToBounds : (v.layer.masksToBounds == [d[@"mb"] boolValue])) &&
                       curBC && wantBC && CGColorEqualToColor(curBC.CGColor, wantBC.CGColor);
        if (matches) return;
    }
    LDDGenericSaveOrig(v);
    [LDDGenericStyledViews() addObject:v];
    for (UIView *sub in v.subviews) {
        if (objc_getAssociatedObject(sub, &kLDDGenericOrigKey)) LDDGenericRestoreView(sub);
    }
    d = objc_getAssociatedObject(v, &kLDDGenericOrigKey);
    v.layer.cornerRadius = [d[@"cr"] doubleValue];
    v.layer.masksToBounds = [d[@"mb"] boolValue];
    v.layer.borderWidth = [d[@"bw"] doubleValue];
    UIColor *obc = d[@"bc"];
    v.layer.borderColor = obc ? obc.CGColor : [UIColor clearColor].CGColor;

    if (m.keyRadiusEnabled) {
        v.layer.cornerRadius = wantR;
        v.layer.masksToBounds = YES;
        // 按键里的背景图/色块/文字容器都一起收圆角，否则子视图直角会盖住外层圆角
        for (UIView *sub in v.subviews) LDDApplyGenericCornerRecursive(sub, wantR, 1);
    }
    if (m.keyBorderEnabled) {
        v.layer.borderWidth = wantBW;
        v.layer.borderColor = wantBC.CGColor;
    } else {
        v.layer.borderWidth = 0.0;
    }
    objc_setAssociatedObject(v, &kLDDGenericTokenKey, @(sig), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void LDDApplyGenericKeyStylesNow(UIView *root) {
    if (!root) return;
    LDDThemeManager *m = [LDDThemeManager shared];
    BOOL any = LDDIsEnabled() && (m.keyBorderEnabled || m.keyRadiusEnabled || m.keyGlowEnabled || m.keyAnimEnabled);
    if (!any) {
        if (LDDGenericStyledViews().allObjects.count) LDDRestoreGenericStyles();
        return;
    }
    if (root.bounds.size.width < 150.0 || root.bounds.size.height < 100.0) return;
    {
        NSMutableArray<UIView *> *probe = [NSMutableArray arrayWithObject:root];
        NSUInteger pq = 0; NSInteger pg = 0;
        while (pq < probe.count && pg++ < 250) {
            UIView *v = probe[pq++];
            NSString *cn = NSStringFromClass([v class]) ?: @"";
            if ([cn hasPrefix:@"UIKBKeyView"] || [cn rangeOfString:@"UIKeyboardLayout"].location != NSNotFound) return;
            for (UIView *sub in v.subviews) [probe addObject:sub];
        }
    }
    LDDInstallKeyAnimGesture(root);
    NSMutableArray<UIView *> *keys = [NSMutableArray array];
    NSInteger guard = 0;
    LDDCollectGenericKeys(root, root, keys, 0, &guard);
    if (keys.count == 0) {
        static NSInteger zeroLogs = 0;
        if (zeroLogs < 3) {
            zeroLogs++;
            LDDDiagLog(@"[generic] root=%@ bounds=%.0fx%.0f no keys found (subviews=%lu)",
                       NSStringFromClass([root class]), root.bounds.size.width, root.bounds.size.height,
                       (unsigned long)root.subviews.count);
        }
        return;
    }
    static NSInteger lastLoggedKeys = -1;
    if ((NSInteger)keys.count != lastLoggedKeys) {
        lastLoggedKeys = (NSInteger)keys.count;
        LDDDiagLog(@"[generic] root=%@ bounds=%.0fx%.0f keys=%lu radius=%d(%.1f) border=%d(%.1f)",
                   NSStringFromClass([root class]), root.bounds.size.width, root.bounds.size.height,
                   (unsigned long)keys.count, m.keyRadiusEnabled, m.keyRadius,
                   m.keyBorderEnabled, m.keyBorderWidth);
    }
    NSUInteger base = 1469598103934665603ULL;
#define LDD_GMIX(v) do { base ^= (NSUInteger)(v); base *= 1099511628211ULL; } while (0)
    LDD_GMIX(m.keyRadiusEnabled); LDD_GMIX((long)llround(m.keyRadius * 100.0));
    LDD_GMIX(m.keyBorderEnabled); LDD_GMIX((long)llround(m.keyBorderWidth * 100.0));
    LDD_GMIX(m.keyBorderColorHex.hash);
#undef LDD_GMIX
    for (UIView *k in keys) {
        NSUInteger sig = base;
        sig ^= (NSUInteger)(long)(k.bounds.size.width * 10.0 + 0.5);
        sig *= 1099511628211ULL;
        sig ^= (NSUInteger)(long)(k.bounds.size.height * 10.0 + 0.5);
        LDDApplyGenericStyleToView(k, m, sig);
    }
}

static void LDDApplyGenericKeyStyleCoalesced(UIView *root) {
    if (!root) return;
    LDDThemeManager *m = [LDDThemeManager shared];
    BOOL any = LDDIsEnabled() && (m.keyBorderEnabled || m.keyRadiusEnabled || m.keyGlowEnabled || m.keyAnimEnabled);
    if (!any) {
        if (LDDGenericStyledViews().allObjects.count) LDDRestoreGenericStyles();
        return;
    }
    static BOOL scheduled = NO;
    static NSMutableSet *pendingRoots = nil;
    if (!pendingRoots) pendingRoots = [NSMutableSet set];
    [pendingRoots addObject:root];
    if (scheduled) return;
    scheduled = YES;
    // 稍微延迟合并：键盘构建时 didAddSubview 会连续触发几十次，立即派发会把
    // 整棵树扫几十遍；延迟 0.15s 后只扫最后稳定下来的根视图。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        scheduled = NO;
        NSArray<UIView *> *roots = [pendingRoots allObjects];
        [pendingRoots removeAllObjects];
        for (UIView *r in roots) {
            @autoreleasepool { LDDApplyGenericKeyStylesNow(r); }
        }
    });
}

/// 1.0.74：第三方键盘扩展进程里定期/切换开关时刷新一次通用按键样式与候选色。
static void LDDRefreshCustomKeyboard(void) {
    if (!LDDProcessMayHaveCustomKeyboard()) return;
    LDDThemeManager *m = [LDDThemeManager shared];
    BOOL any = LDDIsEnabled() && (m.keyBorderEnabled || m.keyRadiusEnabled ||
                                  m.keyGlowEnabled || m.keyAnimEnabled);
    if (!any) {
        if (LDDGenericStyledViews().allObjects.count) LDDRestoreGenericStyles();
    } else {
        for (id obj in [LDDCustomRootRegistry().allObjects copy]) {
            if ([obj isKindOfClass:[UIView class]]) LDDApplyGenericKeyStyleCoalesced((UIView *)obj);
        }
    }
    LDDApplyCandidateColorIfNeeded(NO);
}

/// 触摸点下找一颗通用按键（取尺寸最小的命中）
static UIView *LDDGenericKeyAtPoint(UIView *root, CGPoint p) {
    if (!root) return nil;
    UIView *best = nil;
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:root];
    NSInteger guard = 0;
    while (stack.count && guard++ < 500) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        if (v != root) {
            CGRect r = [v convertRect:v.bounds toView:root];
            if (CGRectContainsPoint(r, p) && LDDGenericViewLooksLikeKey(v, root)) {
                if (!best || (v.bounds.size.width * v.bounds.size.height <
                              best.bounds.size.width * best.bounds.size.height)) best = v;
            }
        }
        for (UIView *sub in v.subviews) [stack addObject:sub];
    }
    return best;
}

static void LDDApplyKeyImageOverlay(id object, LDDTheme *theme) {
    UIView *layout = (UIView *)object;
    if (!layout) return;
    LDDThemeManager *gm = [LDDThemeManager shared];
    BOOL globalVisual = gm.keyBorderEnabled || gm.keyRadiusEnabled || gm.keyGlowEnabled || gm.keyAnimEnabled;
    BOOL skinActive = (theme != nil && !theme.systemDefault);
    BOOL hasSkin = skinActive && (theme.keyImagePaths.count > 0 || theme.planeKeyImagePaths.count > 0 ||
                                  theme.keyboardBackgroundImage != nil || theme.keyboardBackground != nil);
    UIView *overlay = objc_getAssociatedObject(layout, &kLDDKeyOverlayKey);

    // 候选字颜色 / 按键动效手势与皮肤无关：就算选的是「原生」也要生效。
    // 1.0.68：各自包一层 @try —— 以前任意一步抛异常都会被外层 hook 的
    // @catch 静默吞掉，整段绘制直接中断，日志里一条 [global] 都没有。
    @try {
        LDDInstallKeyAnimGesture(layout);
    } @catch (NSException *e) {
        LDDDiagLog(@"[error] install key anim gesture failed: %@", e);
    }
    @try {
        LDDApplyKeyPrimeXIfNeeded();
        LDDApplyCandidateColorIfNeeded(NO);
    } @catch (NSException *e) {
        LDDDiagLog(@"[error] candidate color pass failed: %@", e);
    }

    if (!hasSkin && !globalVisual) {
        if (overlay) overlay.hidden = YES;
        static char kLastOffKey;
        NSTimeInterval nowOff = [NSDate date].timeIntervalSince1970;
        NSNumber *lastOff = objc_getAssociatedObject(layout, &kLastOffKey);
        if (!lastOff || nowOff - lastOff.doubleValue > 2.0) {
            objc_setAssociatedObject(layout, &kLastOffKey, @(nowOff), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            LDDDiagLog(@"[global] evaluate layout=%@ enabled=%d theme=%@ systemDefault=%d hasSkin=%d global=%d border=%d radius=%d glow=%d anim=%d cand=%d -> nothing to draw",
                       NSStringFromClass([layout class]), LDDIsEnabled(), theme.name ?: @"(nil)",
                       theme ? theme.systemDefault : 1, hasSkin, globalVisual,
                       gm.keyBorderEnabled, gm.keyRadiusEnabled, gm.keyGlowEnabled, gm.keyAnimEnabled,
                       gm.candidateColorEnabled);
        }
        return;
    }

    // 1.0.73：先做一次极便宜的预签名判断。旧代码每次 layoutSubviews / 每 2 秒
    // 定时刷新都会先完整解析 keyplane 几何（遍历子树 + KVC 几百次），即使画面
    // 完全没变；开神秘功能后键盘弹出/打字明显卡顿，主要就是这里白算。
    id planeObj = LDDKeyplaneObject(layout);
    NSString *planeName = LDDKeyplaneNameFromObject(planeObj);
    NSUInteger pre = 1469598103934665603ULL;
#define LDD_PREMIX(v) do { pre ^= (NSUInteger)(v); pre *= 1099511628211ULL; } while (0)
    LDD_PREMIX((long)llround(layout.bounds.size.width * 10.0));
    LDD_PREMIX((long)llround(layout.bounds.size.height * 10.0));
    LDD_PREMIX(planeName.hash);
    LDD_PREMIX(globalVisual);
    LDD_PREMIX(hasSkin);
    LDD_PREMIX(skinActive ? theme.identifier.hash : 0);
    LDD_PREMIX(gm.keyBorderEnabled);
    LDD_PREMIX((long)llround(gm.keyBorderWidth * 100.0));
    LDD_PREMIX(gm.keyBorderColorHex.hash);
    LDD_PREMIX(gm.keyRadiusEnabled);
    LDD_PREMIX((long)llround(gm.keyRadius * 100.0));
    LDD_PREMIX(gm.keyGlowEnabled);
    LDD_PREMIX((long)llround(gm.keyGlowRange * 100.0));
    LDD_PREMIX(gm.keyAnimEnabled);
    LDD_PREMIX((long)llround(gm.keyAnimStrength * 100.0));
#undef LDD_PREMIX
    NSNumber *preCached = objc_getAssociatedObject(layout, &kLDDKeyOverlayPreSigKey);
    if (overlay && preCached && preCached.unsignedIntegerValue == pre) {
        overlay.hidden = NO;
        if (overlay.superview && overlay.superview.subviews.lastObject != overlay) {
            [overlay.superview bringSubviewToFront:overlay];
        }
        return;
    }

    NSArray<NSDictionary *> *geo = LDDKeyplaneKeyRects(layout);
    // iOS 16 的字母键多数没有独立 frame，只读得到零星几颗。补齐成整张 26 键
    // 网格，否则皮肤只盖住那几颗键，其余还是原生键帽，看起来就是「叠了一层」。
    if (geo.count < 30) geo = LDDComplete26GridGeometry(layout, geo);
    // 仍然不够（原生键盘一个锚点都没有 / 原生皮肤没有几何）：用标准 26 键比例兜底
    if (geo.count < 30 && (LDDIsLetterPlane(planeName) || (!skinActive && globalVisual))) {
        NSArray<NSDictionary *> *fallback = LDDDefaultGridGeometry(layout);
        if (fallback.count > geo.count) geo = fallback;
    }
    // 1.0.70：原生模式下如果连标准网格都没拿到，再用真正存在的键视图 frame 兜底。
    // iOS 16/17 不同小版本里 keyplane 结构变过，按类名/尺寸收集一遍比猜网格稳。
    if (geo.count < 8 && !skinActive) {
        NSArray<NSDictionary *> *byViews = LDDGeometryFromKeySubviews(layout);
        if (byViews.count > geo.count) geo = byViews;
    }
    // 几何拿不到（键盘还没排好 / 这版系统换了 keyplane 结构）也继续：
    // 纯配色皮肤只靠 overlay 铺底色就能生效，不该因为拿不到键位就直接放弃。
    BOOL hasPlaneBg = skinActive && (theme.keyboardBackground != nil || theme.keyboardBackgroundImage != nil);
    if (geo.count < 8 && !hasPlaneBg) {
        // 1.0.69 之前这里直接 return，且只有边框/光效靠透明键格时才可见。
        // 1.0.70 起：把边框/圆角/光晕直接画到已存在的键视图上作为最后兜底。
        if (globalVisual && !skinActive) {
            LDDStyleKeySubviewsDirectly(layout, theme);
        }
        if (overlay) overlay.hidden = YES;
        LDDDiagLog(@"[global] SKIP layout=%@ no geometry: plane=%@ bounds=%.0fx%.0f geo=%lu hasSkin=%d global=%d",
                   NSStringFromClass([layout class]), planeName ?: @"", layout.bounds.size.width,
                   layout.bounds.size.height, (unsigned long)geo.count, hasSkin, globalVisual);
        return;
    }

    {
        static char kEnterLogKey;
        NSTimeInterval nowE = [NSDate date].timeIntervalSince1970;
        NSNumber *lastE = objc_getAssociatedObject(layout, &kEnterLogKey);
        if (!lastE || nowE - lastE.doubleValue > 1.5) {
            objc_setAssociatedObject(layout, &kEnterLogKey, @(nowE), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            LDDDiagLog(@"[global] draw pass layout=%@ plane=%@ bounds=%.0fx%.0f geo=%lu skin=%d sd=%d border=%d radius=%d glow=%d anim=%d cand=%d",
                       NSStringFromClass([layout class]), planeName ?: @"",
                       layout.bounds.size.width, layout.bounds.size.height,
                       (unsigned long)geo.count, hasSkin, theme ? theme.systemDefault : 1,
                       gm.keyBorderEnabled, gm.keyRadiusEnabled, gm.keyGlowEnabled,
                       gm.keyAnimEnabled, gm.candidateColorEnabled);
        }
    }

    // 当前是哪一页：同一套皮肤里全键盘和九宫格都有 1~9、空格，尺寸差一倍。
    // 先按平面取图，取不到才回退全局表。
    NSString *firstKey = geo.firstObject[@"name"] ?: @"";
    // 微调参数也要进签名，否则改了边框粗细/圆角/光效会因为签名没变被跳过
    NSString *tweakSig = [NSString stringWithFormat:@"g%d|%d%@%.2f|%d%.2f|%d%.2f|%d%.2f",
                          globalVisual, gm.keyBorderEnabled, gm.keyBorderColorHex ?: @"", gm.keyBorderWidth,
                          gm.keyRadiusEnabled, gm.keyRadius, gm.keyGlowEnabled, gm.keyGlowRange,
                          gm.keyAnimEnabled, gm.keyAnimStrength];
    NSString *sig = [NSString stringWithFormat:@"%@|%@|%.0fx%.0f|%lu|%@|%@|%d",
                     (skinActive ? theme.identifier : @"native") ?: @"", planeName ?: @"",
                     layout.bounds.size.width,
                     layout.bounds.size.height, (unsigned long)geo.count, firstKey, tweakSig, hasSkin];
    if (!overlay) {
        overlay = [[UIView alloc] initWithFrame:layout.bounds];
        overlay.backgroundColor = [UIColor clearColor];
        overlay.userInteractionEnabled = NO;
        overlay.tag = 7799;
        overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        // 1.0.70：zPosition 拉高。只靠 bringSubviewToFront 不够 —— 系统在键盘
        // 刷新后会重新插入/重排 keyplane 位图视图，覆盖层会被压到下面看不见。
        // zPosition 属于图层排序，后插入的兄弟视图也盖不住它。
        overlay.layer.zPosition = 1000.0;
        overlay.layer.masksToBounds = NO;
        [layout addSubview:overlay];
        objc_setAssociatedObject(layout, &kLDDKeyOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    overlay.layer.zPosition = 1000.0;
    if (!CGRectEqualToRect(overlay.frame, layout.bounds)) overlay.frame = layout.bounds;

    if ([objc_getAssociatedObject(layout, &kLDDKeyOverlaySigKey) isEqual:sig]) {
        objc_setAssociatedObject(layout, &kLDDKeyOverlayPreSigKey, @(pre), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        overlay.hidden = NO;
        // 键盘重排时 keyplane 视图可能被重新插到上层，overlay 要保持在最上面
        if (overlay.superview && overlay.superview.subviews.lastObject != overlay) {
            [overlay.superview bringSubviewToFront:overlay];
        }
        return;
    }
    objc_setAssociatedObject(layout, &kLDDKeyOverlaySigKey, sig, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (UIView *old in [overlay.subviews copy]) [old removeFromSuperview];

    // overlay 铺一层皮肤底板色。系统键盘的键帽是位图，不是独立视图，只贴键帽
    // 等于「在原生键盘上盖一层」：键帽换了，底板/投影/高光还是原生的。
    UIColor *overlayBase = nil;
    if (skinActive && theme.keyboardBackgroundImage == nil && theme.keyboardBackground) {
        overlayBase = theme.keyboardBackground;
        UIColor *keyBg = theme.keyStyle.background;
        if (keyBg && fabs(LDDColorLuma(overlayBase) - LDDColorLuma(keyBg)) < 0.06) {
            overlayBase = LDDShiftLuma(overlayBase, LDDColorLuma(overlayBase) > 0.5 ? -0.08 : 0.08);
        }
    }
    if (overlayBase) {
        if (![overlay.backgroundColor isEqual:overlayBase]) overlay.backgroundColor = overlayBase;
    } else if (![overlay.backgroundColor isEqual:[UIColor clearColor]]) {
        overlay.backgroundColor = [UIColor clearColor];
    }

    // 底板图也贴在 overlay 里，而不是插到 host 的第 0 层。
    // 系统键盘的宿主视图上还有自带的不透明背景层，插在下面永远看不见 —
    // 这就是「皮肤只剩键帽、底板还是原生」的原因。overlay 在最上层，
    // 底板图放这里才真的铺得上去。
    if (skinActive && theme.keyboardBackgroundImage) {
        UIImageView *bg = [[UIImageView alloc] initWithFrame:overlay.bounds];
        bg.image = theme.keyboardBackgroundImage;
        bg.contentMode = UIViewContentModeScaleAspectFill;
        bg.clipsToBounds = YES;
        bg.userInteractionEnabled = NO;
        bg.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [overlay addSubview:bg];
    }

    NSInteger drawn = 0;
    NSInteger keyIndex = 0;
    for (NSDictionary *key in geo) {
        NSInteger thisKeyIndex = keyIndex++;
        (void)thisKeyIndex;
        NSString *name = key[@"name"];
        NSString *display = key[@"display"];
        UIImage *image = skinActive ? [theme keyImageForNames:@[display ?: @"", name ?: @""] plane:planeName] : nil;
        CGRect rect = [(NSValue *)key[@"rect"] CGRectValue];
        if (rect.size.width < 4 || rect.size.height < 4) continue;

        // 键帽按皮肤自己的网格留缝。微信皮肤的键帽比键位格子小（35/41），
        // 满铺会让相邻键帽粘在一起、看起来像一大块色带。
        CGRect cell = rect;
        if (skinActive && (theme.keyInsetX > 0 || theme.keyInsetY > 0)) {
            CGRect inset = CGRectInset(cell, cell.size.width * theme.keyInsetX,
                                             cell.size.height * theme.keyInsetY);
            if (inset.size.width >= 6 && inset.size.height >= 6) cell = inset;
        }

        if (image) {
            // 皮肤图自带透明边距（在微信上那就是键缝），铺到系统键盘上会
            // 透出底层原生键帽，两层叠在一起。先垫一块同色实心，透出来的
            // 就只会是皮肤自己的颜色。
            // 外面这层 cellView 同时承载边框 / 圆角 / 光效（它不裁剪，
            // 光晕才画得出来；里面的图片自己裁剪圆角）。
            LDDKeyStyle *cellStyle = LDDStyleForKeyName(theme, name ?: display ?: @"");
            UIColor *cellFill = cellStyle.background ?: theme.keyStyle.background;
            CGFloat cellRadius = cellStyle.cornerRadius > 0 ? cellStyle.cornerRadius
                                                            : MIN(cell.size.width, cell.size.height) * 0.16;
            cellRadius = MIN(cellRadius, MIN(cell.size.width, cell.size.height) / 2.0);

            UIView *cellView = [[UIView alloc] initWithFrame:CGRectIntegral(cell)];
            cellView.backgroundColor = cellFill;
            cellView.layer.cornerRadius = cellRadius;
            if (@available(iOS 13.0, *)) cellView.layer.cornerCurve = kCACornerCurveContinuous;
            cellView.userInteractionEnabled = NO;
            cellView.tag = 8000 + thisKeyIndex;

            UIImageView *iv = [[UIImageView alloc] initWithFrame:cellView.bounds];
            iv.image = image;
            // 合成图的宽高比就是 keyplane 的键位比例，用 ScaleToFill 正好铺满；
            // ScaleAspectFill 会按原图比例裁切，字符看起来就偏到一边去了。
            iv.contentMode = UIViewContentModeScaleToFill;
            iv.clipsToBounds = YES;
            iv.layer.cornerRadius = cellRadius;
            if (@available(iOS 13.0, *)) iv.layer.cornerCurve = kCACornerCurveContinuous;
            iv.userInteractionEnabled = NO;
            [cellView addSubview:iv];

            LDDApplyGlobalKeyStyle(cellView, theme);
            [overlay addSubview:cellView];
            drawn++;
            continue;
        }

        // 贴图没命中：这套皮肤要求「每颗键都得有皮肤样子」（如微信输入法
        // 皮肤只有键帽图 + 配色），就按 keyStyle 的底色补一块，绝不留原生键帽。
        if (skinActive && theme.fillMissingKeys) {
            LDDKeyStyle *style = LDDStyleForKeyName(theme, name ?: display ?: @"");
            UIColor *fill = style.background ?: theme.keyStyle.background;
            if (fill) {
                UIView *block = [[UIView alloc] initWithFrame:CGRectIntegral(cell)];
                block.backgroundColor = fill;
                CGFloat radius = style.cornerRadius > 0 ? style.cornerRadius : theme.keyStyle.cornerRadius;
                block.layer.cornerRadius = MIN(radius, MIN(cell.size.width, cell.size.height) / 2.0);
                if (@available(iOS 13.0, *)) block.layer.cornerCurve = kCACornerCurveContinuous;
                block.userInteractionEnabled = NO;
                block.tag = 8000 + thisKeyIndex;

                NSString *glyph = display;
                if ([glyph isEqualToString:@"空格"] || [glyph.lowercaseString isEqualToString:@"space"]) glyph = @"";
                if (glyph.length) {
                    UILabel *label = [[UILabel alloc] initWithFrame:block.bounds];
                    label.text = glyph;
                    label.textAlignment = NSTextAlignmentCenter;
                    label.textColor = style.text ?: [UIColor labelColor];
                    label.adjustsFontSizeToFitWidth = YES;
                    label.minimumScaleFactor = 0.5;
                    label.userInteractionEnabled = NO;
                    label.font = [UIFont systemFontOfSize:MAX(10.0, rect.size.height * 0.40) weight:UIFontWeightMedium];
                    [block addSubview:label];
                }
                LDDApplyGlobalKeyStyle(block, theme);
                [overlay addSubview:block];
                drawn++;
                continue;
            }
        }

        // 没有皮肤（或皮肤没给这颗键贴图），但开了边框 / 圆角 / 光效 / 动效：
        // 在这颗键的位置放一个透明容器，只画边框/圆角/光晕，不动原生键帽本身。
        if (globalVisual) {
            // 1.0.67：边框/光效的透明格稍微内缩一点，避免相邻两颗键的边框
            // 叠在一起变成双线；内缩量跟着边框粗细走，粗边框也不糊成一片。
            CGFloat inset = MAX(1.0, gm.keyBorderWidth * 0.5 + 0.5);
            CGRect cellRect = cell;
            if (cell.size.width > 12 && cell.size.height > 12) {
                cellRect = CGRectInset(cell, inset, inset);
            }
            UIView *cellView = [[UIView alloc] initWithFrame:CGRectIntegral(cellRect)];
            cellView.backgroundColor = [UIColor clearColor];
            CGFloat cellRadius = MIN(cellRect.size.width, cellRect.size.height) * 0.16;
            cellView.layer.cornerRadius = cellRadius;
            if (@available(iOS 13.0, *)) cellView.layer.cornerCurve = kCACornerCurveContinuous;
            cellView.userInteractionEnabled = NO;
            cellView.tag = 8000 + thisKeyIndex;
            LDDApplyGlobalKeyStyle(cellView, theme);
            [overlay addSubview:cellView];
            drawn++;
        }
    }
    if (drawn == 0 && globalVisual && !skinActive) {
        // 网格内容一个都没画出来时，退一步直接给真实键视图描边
        LDDStyleKeySubviewsDirectly(layout, theme);
    }
    overlay.hidden = (drawn == 0 && !(skinActive && theme.keyboardBackgroundImage) && overlayBase == nil);

    // overlay 永远置于 layout 最上层，避免被 keyplane 位图盖住
    if (overlay.superview) [overlay.superview bringSubviewToFront:overlay];
    overlay.layer.zPosition = 1000.0;
    objc_setAssociatedObject(layout, &kLDDKeyOverlayPreSigKey, @(pre), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    LDDDiagLog(@"[overlay] key images drawn=%ld of %lu keys, global=%d (border=%d r=%.1f radius=%d %.1f glow=%d %.1f anim=%d %.2f)",
               (long)drawn, (unsigned long)geo.count, globalVisual,
               gm.keyBorderEnabled, gm.keyBorderWidth,
               gm.keyRadiusEnabled, gm.keyRadius,
               gm.keyGlowEnabled, gm.keyGlowRange,
               gm.keyAnimEnabled, gm.keyAnimStrength);
    LDDDiagLog(@"[global] applied layout=%@ plane=%@ bounds=%.0fx%.0f geo=%lu drawn=%ld hasSkin=%d enabled=%d systemDefault=%d border=%d(%@ %.1f) radius=%d(%.1f) glow=%d(%.1f) anim=%d(%.1f) cand=%d(%@)",
               NSStringFromClass([layout class]), planeName ?: @"", layout.bounds.size.width,
               layout.bounds.size.height, (unsigned long)geo.count, (long)drawn, hasSkin,
               LDDIsEnabled(), theme ? theme.systemDefault : 1,
               gm.keyBorderEnabled, gm.keyBorderColorHex ?: @"", gm.keyBorderWidth,
               gm.keyRadiusEnabled, gm.keyRadius,
               gm.keyGlowEnabled, gm.keyGlowRange,
               gm.keyAnimEnabled, gm.keyAnimStrength,
               gm.candidateColorEnabled, gm.candidateColorHex ?: @"");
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
    LDDApplyCandidateColorIfNeeded(NO);
    LDDRestoreDockBackground(layout);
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
            LDDApplyKeyImageOverlay(view, theme);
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

static void LDDRefreshKeyboards(BOOL force);

/// 1.0.49：合并高频刷新。
/// setKeyboardState 在打字时会连续触发（每敲一个字、候选栏刷新一次），
/// 每次都全树遍历所有窗口 + 所有键帽，就是「有点卡」的直接来源。
/// 这里 120ms 内只跑最后一次 —— 键盘外观变化本来就慢于这个间隔。
static void LDDRefreshKeyboardsCoalesced(void) {
    static BOOL scheduled;
    if (scheduled) return;   // 只在主线程调用，无需加锁
    scheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        scheduled = NO;
        LDDRefreshKeyboards(NO);
    });
}

/// 1.0.73：记录上一次应用到的主题状态，原生模式下只有真正从皮肤切换回来
/// 时才需要整树清理；平时打字/刷新只做「无变化直接返回」的轻量 overlay 检查。
static NSString *gLDDLastAppliedThemeId = nil;
static BOOL gLDDLastAppliedSystemDefault = NO;
static BOOL gLDDLastAppliedEnabled = NO;

static void LDDRefreshKeyboards(BOOL force) {
    NSArray<UIWindow *> *windows = LDDAppWindows();
    LDDRefreshCustomKeyboard();

    BOOL enabled = LDDIsEnabled();
    LDDTheme *theme = LDDCurrentTheme();
    LDDDiagLog(@"[refresh] enabled=%d theme=%@ windows=%lu force=%d keys=%lu layouts=%lu",
               enabled, theme.name ?: @"(nil)", (unsigned long)windows.count, force,
               (unsigned long)LDDKeyViewRegistry().allObjects.count,
               (unsigned long)LDDLayoutRegistry().allObjects.count);

    if (!enabled) {
        // 总开关关闭：立即清理覆盖层与改色，恢复系统原生外观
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
        LDDApplyCandidateTextColor(nil, nil, YES);
        gLDDLastAppliedEnabled = NO;
        gLDDLastAppliedSystemDefault = NO;
        gLDDLastAppliedThemeId = nil;
        return;
    }

    if (!theme || theme.systemDefault) {
        // 选中「原生」：只清理皮肤层（背景 / 键帽贴图 / 配色），
        // 「神秘功能」里的边框 / 圆角 / 光效 / 动效 / 候选字颜色照样生效。
        // 1.0.73：清理只在「从皮肤切回原生 / 首次启用」时做一次。
        // 以前每次打字 setKeyboardState 和每 2 秒脉冲都会先拆 overlay 再重建，
        // 开任意神秘功能后呼出键盘、打字全都卡在反复重建 30+ 个覆盖格上。
        NSString *themeId = theme.identifier ?: @"native";
        BOOL needCleanup = !(gLDDLastAppliedEnabled && gLDDLastAppliedSystemDefault &&
                             gLDDLastAppliedThemeId && [gLDDLastAppliedThemeId isEqualToString:themeId]);
        if (needCleanup) {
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
        }
        // 1.0.68：还原完立刻把全局微调贴回「刚才同一批窗口里找到的布局」。
        NSMutableOrderedSet<UIView *> *layouts = [NSMutableOrderedSet orderedSet];
        if (needCleanup) {
            for (UIWindow *window in windows) {
                LDDCollectLayoutsInView(window, layouts);
            }
        }
        for (id obj in [LDDLayoutRegistry() allObjects]) {
            if ([obj isKindOfClass:[UIView class]]) [layouts addObject:obj];
        }
        if (needCleanup) {
            for (UIView *layout in LDDVisibleKeyboardLayouts()) {
                [layouts addObject:layout];
            }
        }
        for (UIView *layout in layouts) {
            @try {
                LDDRegisterLayout(layout);
                LDDApplyKeyImageOverlay(layout, nil);
            } @catch (NSException *e) {
                LDDDiagLog(@"[error] systemDefault apply %@: %@", NSStringFromClass([layout class]), e);
            }
        }
        LDDDiagLog(@"[global] systemDefault pass: windows=%lu layouts=%lu registry=%lu cleanup=%d",
                   (unsigned long)windows.count, (unsigned long)layouts.count,
                   (unsigned long)[LDDLayoutRegistry() allObjects].count, needCleanup);
        gLDDLastAppliedEnabled = YES;
        gLDDLastAppliedSystemDefault = YES;
        gLDDLastAppliedThemeId = [themeId copy];
        if (force) LDDApplyCandidateColorIfNeeded(NO);
        return;
    }

    if (!theme) return;
    gLDDLastAppliedEnabled = YES;
    gLDDLastAppliedSystemDefault = NO;
    gLDDLastAppliedThemeId = [theme.identifier ?: @"theme" copy];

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
        LDDApplyKeyImageOverlay(layout, theme);
    }

    // 2) App 进程：常规窗口遍历（设置面板里的小键盘预览等）
    // 只有强制刷新（切换皮肤/开关）才全树遍历；2 秒脉冲只走上面登记表。
    if (force) {
        for (UIWindow *window in windows) {
            LDDApplyLayoutsRecursively(window, NO, theme);
            LDDApplyRecursively(window, theme, version, force);
        }
    }

    LDDDiagLog(@"[refresh] keycaps matched=%ld (registry=%lu)",
               (long)totalKeys, (unsigned long)LDDKeyViewRegistry().allObjects.count);
}

/// 1.0.68：当前进程是不是键盘渲染进程 kbd。
static BOOL LDDProcessIsKbd(void) {
    static int cached = -1;
    if (cached < 0) {
        char p[1024] = {0};
        uint32_t sz = sizeof(p);
        _NSGetExecutablePath(p, &sz);
        cached = (strstr(p, "/TextInput/kbd") != NULL || strstr(p, "/kbd") != NULL) ? 1 : 0;
    }
    return cached == 1;
}

/// 1.0.68：启动后主动刷新几次。
/// 改开关时 kbd 往往还没启动（kbd 是弹出键盘时才拉起的），等它起来以后
/// 不会再有偏好广播，以前只能靠 layoutSubviews hook 碰运气。这里在 kbd
/// 里加一个 2 秒周期的自检，同时所有键盘进程在启动后 0.35~3.2 秒各补刷一次。
static void LDDStartRefreshPulse(void) {
    static BOOL started = NO;
    if (started) return;
    started = YES;
    static const double delays[] = { 0.35, 0.9, 1.8, 3.2 };
    for (size_t i = 0; i < sizeof(delays) / sizeof(delays[0]); i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (LDDIsEnabled()) LDDRefreshKeyboards(YES);
        });
    }
    if (LDDProcessIsKbd()) {
        static dispatch_source_t timer;
        if (!timer) {
            timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
            dispatch_source_set_timer(timer,
                                      dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                                      (uint64_t)(3.0 * NSEC_PER_SEC), (uint64_t)(0.5 * NSEC_PER_SEC));
            dispatch_source_set_event_handler(timer, ^{
                if (!LDDIsEnabled()) return;
                LDDRefreshKeyboards(NO);
            });
            dispatch_resume(timer);
        }
    }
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
    // 九宫格右下角那颗「切到英文 26 键」的键，键面和拼音的 ABC 键一模一样，
    // 以前两套都叫 ABC，一个包里出现 ABC.png 和 ABC-2.png，看不出哪个是哪个。
    if ([lower rangeOfString:@"roman"].location != NSNotFound) return @"英文";

    if ([lower rangeOfString:@"globe"].location != NSNotFound ||
        [lower rangeOfString:@"international"].location != NSNotFound) return @"中英";
    if ([lower rangeOfString:@"emoji"].location != NSNotFound) return @"表情";
    if ([lower rangeOfString:@"dictation"].location != NSNotFound ||
        [lower rangeOfString:@"mic"].location != NSNotFound) return @"语音";
    if ([lower rangeOfString:@"tab"].location != NSNotFound) return @"切换";
    if ([lower rangeOfString:@"escape"].location != NSNotFound) return @"返回";

    // 键面字符本身就是最好的文件名：字母 q…m、PQRS / WXYZ、，。？！ 都走这里。
    // 必须放在下面的 "letter" 判断之前 —— 26 键的名字是
    // Latin-Small-Letter-Small-Display-Q，里面带 "letter"，以前 26 张图全被
    // 命名成「中英」，一个键盘里 26 个同名文件，看起来就是抓乱了。
    if (glyph.length >= 1 && glyph.length <= 5) {
        if ([glyph.lowercaseString isEqualToString:@"more"]) return @"123";  // 26 键左下角那颗
        unichar c0 = [glyph characterAtIndex:0];
        if (c0 >= 0xE000 && c0 <= 0xF8FF) return @"表情";   // 私有区图标（表情键）
        NSCharacterSet *bad = [NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|"];
        NSString *g = [[glyph componentsSeparatedByCharactersInSet:bad]
                       componentsJoinedByString:@"_"];
        g = [g stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (g.length) return g;
    }

    // 名字最后一段就是键名：Latin-Small-Letter-Small-Display-Q -> Q。
    // 有些键盘的键视图取不到键面字符（glyph 为空），以前会落到下面的
    // "letter" 规则，26 个字母全叫「中英」，看着就是抓乱了。
    NSString *tailName = [n componentsSeparatedByString:@"-"].lastObject;
    if (tailName.length == 1) {
        unichar c = [tailName characterAtIndex:0];
        if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9'))
            return tailName.lowercaseString;
    }
    if (tailName.length >= 2 && tailName.length <= 5 &&
        [tailName rangeOfCharacterFromSet:[NSCharacterSet decimalDigitCharacterSet]].location == NSNotFound &&
        [tailName rangeOfCharacterFromSet:[[NSCharacterSet uppercaseLetterCharacterSet]
                                           invertedSet]].location == NSNotFound) {
        return tailName;      // PQRS / WXYZ / ABC / DEF 这类全大写组
    }

    if ([lower rangeOfString:@"number"].location != NSNotFound) return @"123";
    if ([lower rangeOfString:@"letter"].location != NSNotFound) return @"中英";
    // 123 / #+= / 表情 这类键在系统里都叫 More-Key，键面字符比名字准
    if ([lower rangeOfString:@"more"].location != NSNotFound ||
        [lower rangeOfString:@"symbol"].location != NSNotFound) return @"符号";
    if (glyph.length == 1) return glyph.lowercaseString;
    if (glyph.length > 1 && glyph.length <= 3) return glyph;
    if (n.length && n.length <= 8 && [n rangeOfString:@"-"].location == NSNotFound) return n;
    // 名字最后一段通常就是键名：TenKey-Chinese-Pinyin-PQRS -> PQRS
    NSString *tail = [n componentsSeparatedByString:@"-"].lastObject;
    if (tail.length > 1 && tail.length <= 10) return tail;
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
/// 布局视图在屏幕上的矩形。切换键盘 / 输入法时，新旧两套键盘会同时挂在窗口里
/// 做交叉淡入，位置和尺寸往往一模一样，只有层级不同 —— 光比 rect 分不出谁在前面。
static CGRect LDDLayoutScreenRect(UIView *layout) {
    UIWindow *win = layout.window;
    if (!win) return CGRectZero;
    CGRect inWin = [layout convertRect:layout.bounds toView:win];
    return CGRectOffset(inWin, win.frame.origin.x, win.frame.origin.y);
}

/// 这块布局是不是「用户眼前正在显示的那一块」。
/// 用窗口在最上层做命中测试：命中的视图若是 layout 自己或它的后代，说明它就在最上面；
/// 若命中的是另一套键盘的视图，说明它已经被盖住了（从 26 键切九宫格时，
/// 旧布局的 layoutSubviews 还在回调，以前会选中旧布局的坐标去裁新键盘的画面，
/// 于是文件名是 z、图里却是九宫格的 7）。
static BOOL LDDLayoutIsTopmost(UIView *layout) {
    UIWindow *win = layout.window;
    if (!win) return NO;
    CGPoint center = [layout convertPoint:CGPointMake(CGRectGetMidX(layout.bounds),
                                                      CGRectGetMidY(layout.bounds))
                                   toView:win];
    UIView *hit = nil;
    @try { hit = [win hitTest:center withEvent:nil]; } @catch (__unused NSException *e) {}
    if (!hit) return NO;
    if (hit == layout || [hit isDescendantOfView:layout]) return YES;
    // 命中点落在 layout 的祖先（键盘容器自己吃掉触摸）也算它在前
    for (UIView *a = hit; a && a != win; a = a.superview) {
        if (a == layout) return YES;
    }
    return NO;
}

/// 键盘这一层的外壳视图：只含键盘（含背景），不含整个 App。
/// 用它当截图根，画面里就不会混进另一套正在淡出的键盘。
static UIView *LDDKeyboardChromeView(UIView *layout) {
    UIWindow *win = layout.window;
    if (!win) return layout;
    CGRect layoutScreen = LDDLayoutScreenRect(layout);
    UIView *best = nil;
    UIView *v = layout;
    for (NSInteger depth = 0; depth < 3 && v.superview && v.superview != win; depth++) {
        UIView *p = v.superview;
        CGRect r = LDDLayoutScreenRect(p);
        if (r.size.height > win.bounds.size.height * 0.7) break;   // 已经扩到整个页面了
        if (r.size.height + 1.0 < layoutScreen.size.height) break;  // 比键盘还小，不是外壳
        if (r.size.width + 1.0 < layoutScreen.size.width) break;
        best = p;
        v = p;
    }
    return best ?: layout;
}

static NSArray<UIView *> *LDDVisibleKeyboardLayouts(void) {
    NSMutableOrderedSet<UIView *> *result = [NSMutableOrderedSet orderedSet];
    // 1.0.68：先收 hook 时登记过的布局视图。它们一定是真正的键盘布局，
    // 不再依赖「必须挂在 UIApplication 能枚举到的可见窗口里」这个前提。
    for (id obj in [LDDLayoutRegistry() allObjects]) {
        if (![obj isKindOfClass:[UIView class]]) continue;
        UIView *v = (UIView *)obj;
        if (v.hidden || v.alpha <= 0.02) continue;
        CGSize s = v.bounds.size;
        if (s.width >= 120.0 && s.height >= 60.0) [result addObject:v];
    }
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
                if (s.width >= 120.0 && s.height >= 60.0) {
                    [result addObject:v];
                    continue;
                }
            }
            [stack addObjectsFromArray:v.subviews];
        }
    }
    return result.array;
}

/// 1.0.68：收集子树里所有名字带 KeyboardLayout 的视图，不要求可见、不要求
/// 挂在窗口上。全局微调是叠在原生键盘上的透明层，哪怕键盘窗口处于过渡态
/// （hidden/alpha=0）也应该先把层画好，等窗口显出来就是对的。
static void LDDCollectLayoutsInView(UIView *view, NSMutableOrderedSet<UIView *> *out) {
    if (!view || !out) return;
    NSString *cls = NSStringFromClass([view class]);
    if ([cls rangeOfString:@"KeyboardLayout" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        [out addObject:view];
    }
    for (UIView *sub in view.subviews) {
        LDDCollectLayoutsInView(sub, out);
    }
}

/// 眼前最上层的那块键盘布局；没有就返回 nil。
static UIView *LDDTopmostLayout(void) {
    NSArray<UIView *> *vis = LDDVisibleKeyboardLayouts();
    for (UIView *v in vis) {
        if (LDDLayoutIsTopmost(v)) return v;
    }
    return vis.firstObject;
}

/// 当前是浅色还是深色。
///
/// 以前读 layout.traitCollection：键盘刚滑上来（或正在收起）时它可能还是
/// Unspecified / 上一帧的值，于是同一块深色键盘先被读成浅色、两秒后又变成深色 ——
/// 日志里就是「ask shown 全键盘 light … ask shown 全键盘 dark」，弹出两次问询，
/// 抓出来的 ZIP 还可能被命名成浅色。系统的深浅色是全局设置，UIScreen 的
/// traitCollection 最稳，优先用它，再退回窗口 / 布局。
static NSString *LDDAppearanceForLayout(UIView *layout) {
    UIUserInterfaceStyle style = UIUserInterfaceStyleUnspecified;
    if (@available(iOS 12.0, *)) {
        @try {
            UIScreen *screen = UIScreen.mainScreen;
            if (screen) style = screen.traitCollection.userInterfaceStyle;
            if (style == UIUserInterfaceStyleUnspecified && layout.window) {
                style = layout.window.traitCollection.userInterfaceStyle;
            }
            if (style == UIUserInterfaceStyleUnspecified && layout) {
                style = layout.traitCollection.userInterfaceStyle;
            }
        } @catch (__unused NSException *e) {}
    }
    return style == UIUserInterfaceStyleDark ? @"dark" : @"light";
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
static NSString *LDDKeyplaneNameFromObject(id plane) {
    if (!plane) return @"";
    @try {
        id n = [plane valueForKey:@"name"];
        if ([n isKindOfClass:[NSString class]] && [n length]) return n;
    } @catch (__unused NSException *e) {}
    return @"";
}
static NSString *LDDKeyplaneName(UIView *layout) {
    return LDDKeyplaneNameFromObject(LDDKeyplaneObject(layout));
}

/// 判断这一页属于哪种键盘：qwerty / nine（九宫格）/ numbers / symbols / emoji。
/// 名字里带线索就按名字，没线索就按「1~9 单字键 >= 9 颗」判断九宫格。
static NSString *LDDKeyboardKindForPlane(NSString *planeName, NSArray<NSDictionary *> *keys) {
    NSString *low = planeName.lowercaseString ?: @"";
    // 先把 "iphone" 抹掉再判断：平面名形如
    // 3145_PortraitTruffle_iPhone-Alphabetic-Keyboard_...，里面的 "iPhone"
    // 也含 "phone"，1.0.31 及以前会因此把 26 键全键盘一律判成九宫格，
    // 抓出来的 zip 名字、记录标题全错。
    NSString *bare = [low stringByReplacingOccurrencesOfString:@"iphone" withString:@""];
    if ([bare containsString:@"alphabetic"] || [bare containsString:@"qwerty"] ||
        [bare containsString:@"letters"] || [bare containsString:@"letter"]) return @"qwerty";
    if ([bare containsString:@"nine"] || [bare containsString:@"numeric"] ||
        [bare containsString:@"numpad"] || [bare containsString:@"phone-pad"] ||
        [bare containsString:@"phone pad"]) return @"nine";
    if ([bare containsString:@"number"]) return @"numbers";
    if ([bare containsString:@"symbol"] || [bare containsString:@"punctuation"]) return @"symbols";
    if ([bare containsString:@"emoji"]) return @"emoji";
    if (keys.count <= 26) {
        NSInteger digits = 0;
        CGFloat sumW = 0;
        NSInteger counted = 0;
        for (NSDictionary *k in keys) {
            NSString *g = k[@"display"];
            if ([g isKindOfClass:[NSString class]] && g.length == 1) {
                unichar c = [g characterAtIndex:0];
                if (c >= '1' && c <= '9') digits++;
            }
            NSValue *rv = k[@"rect"];
            if ([rv isKindOfClass:[NSValue class]]) {
                CGFloat w = rv.CGRectValue.size.width;
                if (w > 4) { sumW += w; counted++; }
            }
        }
        if (digits >= 8) return @"nine";
        // 名字里看不出（拼音九宫格的平面名就叫 Pinyin-Plane），用几何判：
        // 九宫格每颗键都很宽（≥ 键盘宽的 1/5），26 键只有三四十 pt。
        if (counted >= 6 && sumW / counted > 64.0) return @"nine";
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
    // 以前这里要求至少 6 个键才继续，结果 iOS 16 上字母键大多没有独立
    // frame，整块键区被当成「没几何」丢掉，皮肤一颗键都铺不上。
    // 现在有几个就用几个：先拿到零星锚点，再由网格补全把其余键填出来。
    if (raw.count == 0) return result;

    CGRect bounds = layout.bounds;
    CGRect unionRect = CGRectZero;
    for (NSDictionary *d in raw) {
        CGRect r = [(NSValue *)d[@"rect"] CGRectValue];
        // 个别占位键的 frame 会大得离谱，不能让它把整体范围撑坏
        if (r.size.width > bounds.size.width * 1.6 || r.size.height > bounds.size.height * 1.6) continue;
        unionRect = (unionRect.size.width <= 0 && unionRect.size.height <= 0)
                    ? r : CGRectUnion(unionRect, r);
    }

    // 键位 frame 是 keyplane 视图内部坐标，而 keyplane 往往按 375pt 参考宽度
    // 生成、再整体拉伸到 390/393pt（iPhone 12 以后全系）。只做平移校正时，
    // 左边对上了右边还会差十几点，裁出来就是「半颗键的切片」——26 键字母键
    // 全是这个问题。这里按 keyplane 视图的实际尺寸把整块键区缩回去。
    CGRect box = bounds;
    for (UIView *sub in layout.subviews) {
        NSString *cn = NSStringFromClass([sub class]) ?: @"";
        if ([cn rangeOfString:@"keyplane" options:NSCaseInsensitiveSearch].location == NSNotFound) continue;
        if (sub.bounds.size.width > 16 && sub.bounds.size.height > 16) {
            box = [sub convertRect:sub.bounds toView:layout];
            break;
        }
    }

    CGFloat sx = 1.0, sy = 1.0;
    if (unionRect.size.width <= 1.6 && unionRect.size.height <= 1.6) {
        sx = box.size.width;                 // 归一化坐标
        sy = box.size.height;
    } else if (unionRect.size.width > 1 && unionRect.size.height > 1) {
        CGFloat rx = box.size.width / unionRect.size.width;
        CGFloat ry = box.size.height / unionRect.size.height;
        // 只接受三五个百分点的拉伸（375 -> 390/393 这类）。差得多的多是
        // union 本身带边距或键盘还没画完，交给后面的锚点校正，别在这里硬拉。
        if (rx > 0.93 && rx < 1.08) sx = rx;
        if (ry > 0.93 && ry < 1.08) sy = ry;
        if (fabs(sx - 1.0) < 0.015) sx = 1.0;   // 一两个像素的抖动不校正
        if (fabs(sy - 1.0) < 0.015) sy = 1.0;
    }
    if (sx != 1.0 || sy != 1.0) {
        LDDDiagLog(@"[capture] plane geometry mapped: union=%.1fx%.1f box=%.1fx%.1f s=%.3f/%.3f",
                   unionRect.size.width, unionRect.size.height,
                   box.size.width, box.size.height, sx, sy);
    }
    for (NSDictionary *d in raw) {
        CGRect r = [(NSValue *)d[@"rect"] CGRectValue];
        CGRect mapped = CGRectMake(box.origin.x + (r.origin.x - unionRect.origin.x) * sx,
                                   box.origin.y + (r.origin.y - unionRect.origin.y) * sy,
                                   r.size.width * sx, r.size.height * sy);
        if (mapped.size.width < 4.0 || mapped.size.height < 4.0) continue;
        // 边界外一点点的键先留着：后面还有锚点校正，校正完再判断
        if (!CGRectIntersectsRect(CGRectInset(mapped, -2, -2), bounds)) continue;
        [result addObject:@{ @"name": d[@"name"],
                             @"display": d[@"display"],
                             @"rect": [NSValue valueWithCGRect:mapped] }];
    }
    return result;
}

#pragma mark - 26 键网格补全

// iOS 16 的字母键由整块 keyplane 位图渲染，UIKBTree 里大多没有独立 frame，
// LDDKeyplaneKeyRects 只能捞到零星几颗。皮肤于是只铺上这几颗，其余全是原生
// 键帽 —— 看起来就是「在原生键盘上叠了一层」。
// 下面用标准 26 键列网格把缺的键补出来：拿已知键的 (行, 列) 反推键距，再按
// 同样的键距把整张表铺满。网格是 QWERTY 的通用排法，跟具体皮肤无关。

typedef struct {
    const char *name;
    const char *display;
    CGFloat row;
    CGFloat col;      // 绝对列，以「一个字母键宽」为单位，每行共 10 列
    CGFloat span;     // 占几列
} LDDGridKey;

static const LDDGridKey kLDDGrid26Keys[] = {
    {"q", "q", 0, 0.0, 1}, {"w", "w", 0, 1.0, 1}, {"e", "e", 0, 2.0, 1}, {"r", "r", 0, 3.0, 1},
    {"t", "t", 0, 4.0, 1}, {"y", "y", 0, 5.0, 1}, {"u", "u", 0, 6.0, 1}, {"i", "i", 0, 7.0, 1},
    {"o", "o", 0, 8.0, 1}, {"p", "p", 0, 9.0, 1},
    {"a", "a", 1, 0.5, 1}, {"s", "s", 1, 1.5, 1}, {"d", "d", 1, 2.5, 1}, {"f", "f", 1, 3.5, 1},
    {"g", "g", 1, 4.5, 1}, {"h", "h", 1, 5.5, 1}, {"j", "j", 1, 6.5, 1}, {"k", "k", 1, 7.5, 1},
    {"l", "l", 1, 8.5, 1},
    {"z", "z", 2, 1.5, 1}, {"x", "x", 2, 2.5, 1}, {"c", "c", 2, 3.5, 1}, {"v", "v", 2, 4.5, 1},
    {"b", "b", 2, 5.5, 1}, {"n", "n", 2, 6.5, 1}, {"m", "m", 2, 7.5, 1},
    {"Shift-Key", "⇧", 2, 0.0, 1.5}, {"Delete-Key", "⌫", 2, 8.5, 1.5},
    {"More-Key", "123", 3, 0.0, 1.5}, {"International-Key", "🌐", 3, 1.5, 1.5},
    {"Space-Key", "空格", 3, 3.0, 4.0}, {"Return-Key", "换行", 3, 7.0, 3.0},
};

/// 一维最小二乘拟合 y = a + b*x
static BOOL LDDGridFit(const CGFloat *xs, const CGFloat *ys, NSInteger n,
                       CGFloat *aOut, CGFloat *bOut) {
    if (n < 2) return NO;
    CGFloat sumX = 0, sumY = 0, sumXX = 0, sumXY = 0;
    for (NSInteger i = 0; i < n; i++) {
        sumX += xs[i]; sumY += ys[i];
        sumXX += xs[i] * xs[i]; sumXY += xs[i] * ys[i];
    }
    CGFloat denom = (CGFloat)n * sumXX - sumX * sumX;
    if (fabs(denom) < 0.001) return NO;
    CGFloat b = ((CGFloat)n * sumXY - sumX * sumY) / denom;
    CGFloat a = (sumY - b * sumX) / (CGFloat)n;
    *aOut = a; *bOut = b;
    return YES;
}

/// 1.0.70：从布局子树里真实存在的键视图收集几何。
/// 用来兜底那些 keyplane.keys 没有 frame / 结构换代的系统版本。
static NSArray<NSDictionary *> *LDDGeometryFromKeySubviews(UIView *layout) {
    if (!layout) return @[];
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:layout];
    NSInteger guard = 0;
    CGRect bounds = layout.bounds;
    while (queue.count && guard++ < 1200) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (v != layout) {
            NSString *cls = NSStringFromClass([v class]) ?: @"";
            BOOL looksKey = ([cls rangeOfString:@"KeyView"].location != NSNotFound ||
                             [cls rangeOfString:@"KeyCap"].location != NSNotFound ||
                             [cls rangeOfString:@"KeyButton"].location != NSNotFound) &&
                            [cls rangeOfString:@"Keyplane"].location == NSNotFound &&
                            [cls rangeOfString:@"Keyboard"].location == NSNotFound;
            if (looksKey) {
                CGRect r = [v convertRect:v.bounds toView:layout];
                if (r.size.width >= 16 && r.size.width <= bounds.size.width &&
                    r.size.height >= 16 && r.size.height <= 120 &&
                    CGRectIntersectsRect(r, bounds)) {
                    [out addObject:@{ @"name": @"",
                                      @"display": @"",
                                      @"rect": [NSValue valueWithCGRect:r] }];
                }
                continue;
            }
        }
        for (UIView *sub in v.subviews) [queue addObject:sub];
    }
    if (out.count) {
        LDDDiagLog(@"[global] geometry from %lu key subviews (layout bounds=%.0fx%.0f)",
                   (unsigned long)out.count, bounds.size.width, bounds.size.height);
    }
    return out;
}

/// 1.0.70：最后兜底 —— 直接把圆角/边框/光晕设到真实键视图的 layer 上。
/// 不走 overlay 网格，哪怕几何提取彻底失败也能看到效果。
static void LDDStyleKeySubviewsDirectly(UIView *layout, LDDTheme *theme) {
    if (!layout) return;
    LDDThemeManager *m = [LDDThemeManager shared];
    BOOL any = m.keyBorderEnabled || m.keyRadiusEnabled || m.keyGlowEnabled;
    if (!any) return;
    CGRect bounds = layout.bounds;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:layout];
    NSInteger guard = 0, styled = 0;
    while (queue.count && guard++ < 1200) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if (v != layout) {
            NSString *cls = NSStringFromClass([v class]) ?: @"";
            BOOL looksKey = ([cls rangeOfString:@"KeyView"].location != NSNotFound ||
                             [cls rangeOfString:@"KeyCap"].location != NSNotFound ||
                             [cls rangeOfString:@"KeyButton"].location != NSNotFound) &&
                            [cls rangeOfString:@"Keyplane"].location == NSNotFound &&
                            [cls rangeOfString:@"Keyboard"].location == NSNotFound;
            CGRect r = [v convertRect:v.bounds toView:layout];
            if (looksKey && r.size.width >= 16 && r.size.width <= bounds.size.width &&
                r.size.height >= 16 && r.size.height <= 120) {
                CALayer *layer = v.layer;
                if (m.keyRadiusEnabled) {
                    CGFloat maxR = MIN(v.bounds.size.width, v.bounds.size.height) / 2.0;
                    layer.cornerRadius = MIN(MAX(0.0, m.keyRadius), maxR);
                }
                if (m.keyBorderEnabled) {
                    UIColor *bc = LDDColorFromHexString(m.keyBorderColorHex) ?: [UIColor blackColor];
                    layer.borderWidth = m.keyBorderWidth;
                    layer.borderColor = bc.CGColor;
                }
                if (m.keyGlowEnabled) {
                    CGFloat gr = MAX(0.0, MIN(3.0, m.keyGlowRange));
                    layer.masksToBounds = NO;
                    UIColor *glow = LDDReferenceGlowColor();
                    layer.shadowColor = glow.CGColor;
                    layer.shadowRadius = MAX(0.5, 20.0 * gr);
                    layer.shadowOpacity = 0.9f;
                    layer.shadowOffset = CGSizeZero;
                    layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:v.bounds
                                                                  cornerRadius:layer.cornerRadius].CGPath;
                }
                styled++;
                continue;
            }
        }
        for (UIView *sub in v.subviews) [queue addObject:sub];
    }
    LDDDiagLog(@"[global] direct key-subview style: styled=%ld layout=%@ bounds=%.0fx%.0f",
               (long)styled, NSStringFromClass([layout class]), bounds.size.width, bounds.size.height);
}

static NSArray<NSDictionary *> *LDDComplete26GridGeometry(UIView *layout,
                                                          NSArray<NSDictionary *> *geo) {
    if (!layout || geo.count >= 30) return geo;
    CGRect bounds = layout.bounds;
    if (bounds.size.width < 120 || bounds.size.height < 120) return geo;

    size_t total = sizeof(kLDDGrid26Keys) / sizeof(kLDDGrid26Keys[0]);
    NSMutableArray<NSDictionary *> *anchors = [NSMutableArray array];
    for (size_t i = 0; i < total; i++) {
        NSString *nm = [NSString stringWithUTF8String:kLDDGrid26Keys[i].name];
        for (NSDictionary *d in geo) {
            if (![d[@"name"] isEqualToString:nm]) continue;
            CGRect r = [(NSValue *)d[@"rect"] CGRectValue];
            if (r.size.width >= 8 && r.size.height >= 8) {
                [anchors addObject:@{ @"g": @(i), @"r": [NSValue valueWithCGRect:r] }];
            }
            break;
        }
    }
    if (anchors.count < 3) return geo;      // 锚点太少，宁可不补

    CGFloat cols[24], xs[24], rowIdx[24], ys[24];
    NSInteger nx = 0, ny = 0;
    CGFloat row0Y = -1;
    for (NSDictionary *a in anchors) {
        const LDDGridKey *g = &kLDDGrid26Keys[[a[@"g"] unsignedIntegerValue]];
        CGRect r = [(NSValue *)a[@"r"] CGRectValue];
        if (nx < 24) { cols[nx] = g->col; xs[nx] = r.origin.x; nx++; }
        if (ny < 24) { rowIdx[ny] = g->row; ys[ny] = r.origin.y; ny++; }
        if (g->row == 0 && row0Y < 0) row0Y = r.origin.y;
    }

    CGFloat ox = 0, px = 0, oy = 0, py = 0;
    BOOL okX = LDDGridFit(cols, xs, nx, &ox, &px);
    BOOL okY = LDDGridFit(rowIdx, ys, ny, &oy, &py);
    // 兜底：锚点全落在同一行/同一列时线性拟合退化，用键盘自己的宽高估键距
    if (!okX) { px = bounds.size.width / 10.0; ox = 0; okX = (px > 8); }
    if (!okY) {
        if (row0Y < 0) return geo;
        py = bounds.size.height / 4.05;
        oy = row0Y;
        okY = (py > 8);
    }
    if (!okX || !okY) return geo;
    // 合理性校验：键距必须落在正常键盘的量级里，否则说明锚点是别的平面
    if (px < bounds.size.width / 14.0 || px > bounds.size.width / 6.0) return geo;
    if (py < bounds.size.height / 7.0 || py > bounds.size.height / 2.8) return geo;
    if (ox < -12 || ox > bounds.size.width * 0.25) return geo;
    if (oy < -12 || oy > bounds.size.height * 0.30) return geo;

    CGFloat keyH = py * 0.88;
    CGFloat padY = (py - keyH) / 2.0;
    NSMutableArray<NSDictionary *> *out = [NSMutableArray arrayWithArray:geo];
    NSMutableArray<NSString *> *have = [NSMutableArray array];
    for (NSDictionary *d in geo) {
        if ([d[@"name"] length]) [have addObject:d[@"name"]];
    }
    NSInteger added = 0;
    for (size_t i = 0; i < total; i++) {
        const LDDGridKey *g = &kLDDGrid26Keys[i];
        NSString *nm = [NSString stringWithUTF8String:g->name];
        if ([have containsObject:nm]) continue;
        CGRect r = CGRectMake(ox + g->col * px, oy + g->row * py + padY, g->span * px, keyH);
        if (r.size.width < 8 || r.size.height < 8) continue;
        [out addObject:@{ @"name": nm,
                          @"display": [NSString stringWithUTF8String:g->display],
                          @"rect": [NSValue valueWithCGRect:r] }];
        added++;
    }
    if (added > 0) {
        LDDDiagLog(@"[grid] completed 26-key geometry: anchors=%lu px=%.1f py=%.1f origin=%.1f,%.1f added=%ld",
                   (unsigned long)anchors.count, px, py, ox, oy, (long)added);
    }
    return out;
}

/// 没有任何几何锚点时的兜底：按标准 26 键比例直接铺网格（只在字母平面用）
static BOOL LDDIsLetterPlane(NSString *plane) {
    if (plane.length == 0) return YES;
    NSString *low = plane.lowercaseString;
    return [low rangeOfString:@"letter"].location != NSNotFound ||
           [low rangeOfString:@"qwerty"].location != NSNotFound ||
           [low rangeOfString:@"alpha"].location != NSNotFound ||
           [low rangeOfString:@"pinyin"].location != NSNotFound;
}

static NSArray<NSDictionary *> *LDDDefaultGridGeometry(UIView *layout) {
    CGRect b = layout.bounds;
    if (b.size.width < 180 || b.size.height < 90 || b.size.height > 580) return @[];
    CGFloat px = b.size.width / 10.0;
    CGFloat py = b.size.height / 4.0;
    CGFloat keyH = py * 0.86;
    CGFloat gapX = MAX(2.0, px * 0.055);
    CGFloat padY = (py - keyH) / 2.0;
    size_t total = sizeof(kLDDGrid26Keys) / sizeof(kLDDGrid26Keys[0]);
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    for (size_t i = 0; i < total; i++) {
        const LDDGridKey *g = &kLDDGrid26Keys[i];
        CGFloat x = b.origin.x + g->col * px + gapX;
        CGFloat w = g->span * px - gapX * 2.0;
        if (w < 8) continue;
        CGRect r = CGRectMake(x, b.origin.y + g->row * py + padY, w, keyH);
        [out addObject:@{ @"name": [NSString stringWithUTF8String:g->name],
                          @"display": [NSString stringWithUTF8String:g->display],
                          @"rect": [NSValue valueWithCGRect:r] }];
    }
    return out;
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
            // afterScreenUpdates:YES：等当前这帧真正画完再取快照。
            // 键盘切换的瞬间用 NO 会拿到上一帧的位移画面，整片键错位半行。
            drawn = [view drawViewHierarchyInRect:view.bounds afterScreenUpdates:YES];
        } @catch (__unused NSException *e) {}
        if (!drawn) {
            @try {
                drawn = [view drawViewHierarchyInRect:view.bounds afterScreenUpdates:NO];
            } @catch (__unused NSException *e) {}
        }
        if (!drawn) {
            @try { [view.layer renderInContext:ctx.CGContext]; } @catch (__unused NSException *e) {}
        }
    }];
    return LDDImageHasContent(image) ? image : nil;
}

static CGFloat LDDMedianOf(NSArray<NSNumber *> *values) {
    if (values.count == 0) return 0;
    NSArray<NSNumber *> *sorted = [values sortedArrayUsingSelector:@selector(compare:)];
    NSUInteger n = sorted.count;
    if (n % 2 == 1) return sorted[n / 2].doubleValue;
    return (sorted[n / 2 - 1].doubleValue + sorted[n / 2].doubleValue) / 2.0;
}

/// 全屏截图里的键盘如果正处在滑入 / 换高度的动画里，画面整体会比 rect 低
/// 十几到二十几点，裁出来每张都「带着上一行的残影」。等待稳定能挡掉大部分，
/// 但总有赶不上的一帧。这里拿最宽的那几颗键（空格 / 回车）当探针，直接在
/// 截图里量它们的上下边界，反推整片 rect 该往上还是往下移多少。
/// 键块总比键盘底色亮（浅色 白/浅灰，深色 深灰/近黑），所以按行亮度找块。
static CGFloat LDDMeasureVerticalShift(UIImage *snapshot, UIView *layout, UIView *snapshotRoot,
                                       NSArray<NSDictionary *> *items) {
    if (!snapshot || !snapshot.CGImage) return 0;
    CGFloat imgW = (CGFloat)CGImageGetWidth(snapshot.CGImage);
    CGFloat imgH = (CGFloat)CGImageGetHeight(snapshot.CGImage);
    CGFloat s = snapshot.size.width > 0 ? imgW / snapshot.size.width : 3.0;
    if (s <= 0) return 0;

    NSMutableArray<NSNumber *> *shifts = [NSMutableArray array];
    for (NSDictionary *item in items) {
        id v = item[@"view"];
        if (![v isKindOfClass:[UIView class]]) continue;
        CGRect r = [(NSValue *)item[@"rect"] CGRectValue];
        if (r.size.width < 45 || r.size.height < 18) continue;   // 太窄的键量不准
        // 只信空格：⇧ / ⌫ / ↵ 的图标在键面中央，键内会造出一个比行间缝还强的
        // 「暗转亮」，被当成键帽顶边，于是整片 rect 被平白推下二十点。
        // 空格键面上没有任何字和图标，量出来的才是真正的键帽边界。
        NSString *nm = [(NSString *)item[@"name"] lowercaseString] ?: @"";
        if ([nm rangeOfString:@"space"].location == NSNotFound) continue;
        CGRect rr = [layout convertRect:r toView:snapshotRoot];
        CGFloat pad = 26;
        CGRect box = CGRectMake(rr.origin.x, rr.origin.y - pad, rr.size.width, rr.size.height + pad * 2);
        CGRect px = CGRectIntegral(CGRectMake(box.origin.x * s, box.origin.y * s,
                                              box.size.width * s, box.size.height * s));
        px = CGRectIntersection(px, CGRectMake(0, 0, imgW, imgH));
        if (px.size.width < 30 || px.size.height < 30) continue;

        size_t w = (size_t)px.size.width, h = (size_t)px.size.height;
        unsigned char *buf = (unsigned char *)calloc(w * h, 1);
        if (!buf) continue;
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
        CGContextRef ctx = CGBitmapContextCreate(buf, w, h, 8, w, cs, kCGImageAlphaNone);
        if (ctx) {
            CGImageRef sub = CGImageCreateWithImageInRect(snapshot.CGImage, px);
            if (sub) {
                CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), sub);
                CGImageRelease(sub);
            }
            CGContextRelease(ctx);
        }
        CGColorSpaceRelease(cs);

        // 每行平均亮度
        double *rows = (double *)calloc(h, sizeof(double));
        double lo = 255, hi = 0;
        for (size_t y = 0; y < h; y++) {
            double sum = 0;
            for (size_t x = 0; x < w; x++) sum += buf[y * w + x];
            rows[y] = sum / (double)w;
            lo = MIN(lo, rows[y]);
            hi = MAX(hi, rows[y]);
        }
        if (hi - lo < 6) { free(rows); free(buf); continue; }   // 整片一个颜色，量不出来

        // 目标键的上边界：在 box 里找「由暗转亮」最明显的那一行。
        // 键盘行与行之间有一条底色缝（占 6~7pt），缝下面就是这一行的键帽，
        // 所以最强的正梯度就落在键帽顶边上。用 3 行平滑，避免键面文字把单行
        // 亮度拉歪；box 只向上扩 26pt（不到半个行距），上一行的键帽顶进不来。
        double bestG = 0;
        NSInteger bestY = -1;
        for (size_t y = 3; y + 1 < h; y++) {
            double before = (rows[y - 3] + rows[y - 2] + rows[y - 1]) / 3.0;
            double after = (rows[y] + rows[y + 1]) / 2.0;
            double g = after - before;
            if (g > bestG) { bestG = g; bestY = (NSInteger)y; }
        }
        free(rows);
        free(buf);
        if (bestY < 0 || bestG < (hi - lo) * 0.22) continue;   // 边界不明显，不可信

        double shift = ((double)bestY - pad * s) / s;
        if (isfinite(shift) && fabs(shift) < 80) [shifts addObject:@(shift)];
    }
    if (shifts.count < 1) return 0;
    // 多个探针得说同一件事才敢动（空格通常只有一颗，一颗时直接采信）
    double lo = 1e9, hi = -1e9;
    for (NSNumber *n in shifts) { lo = MIN(lo, n.doubleValue); hi = MAX(hi, n.doubleValue); }
    if (hi - lo > 6.0) return 0;
    CGFloat shift = (CGFloat)LDDMedianOf(shifts);
    if (fabs(shift) < 8.0) return 0;   // 一两点的抖动不动它
    LDDDiagLog(@"[capture] screen shift %.1fpt detected by %lu probe(s), %.1f..%.1f",
               shift, (unsigned long)shifts.count, lo, hi);
    return shift;
}

/// 用真实键视图校正 keyplane 的 rect。
/// iOS 16 的键位数据给的是 keyplane 内部坐标，和键盘布局视图之间除了平移，
/// 还常差一个整体缩放（键位按 375pt 宽生成、键盘实际 390/393pt）。只修平移
/// 时左边对上了右边会差半颗键，26 键字母键就全裁成「切片」。
/// 这里用「视图尺寸 ÷ 平面尺寸」的中位数求 sx/sy（宽高各自算，空格这类
/// 特殊宽度也不会带偏），再按名字配对求平移；只有残留误差确实变小才采用。
static NSArray<NSDictionary *> *LDDAlignPlaneItems(NSArray<NSDictionary *> *items,
                                                   NSArray<UIView *> *viewKeys,
                                                   UIView *layout) {
    if (items.count < 6 || viewKeys.count < 2) return nil;

    NSMutableArray<NSDictionary *> *pairs = [NSMutableArray array];
    NSMutableArray<NSDictionary *> *fallbackPairs = [NSMutableArray array];
    for (UIView *kv in viewKeys) {
        if (!kv || kv.hidden || kv.alpha <= 0.02) continue;
        CGRect vr = [kv convertRect:kv.bounds toView:layout];
        if (vr.size.width < 8 || vr.size.height < 8) continue;
        NSString *kn = LDDKeyName(kv).lowercaseString ?: @"";

        NSDictionary *named = nil;
        CGFloat namedDist = CGFLOAT_MAX;
        NSDictionary *nearest = nil;
        CGFloat nearDist = CGFLOAT_MAX;
        for (NSDictionary *item in items) {
            CGRect r = [(NSValue *)item[@"rect"] CGRectValue];
            CGFloat dist = hypot(CGRectGetMidX(r) - CGRectGetMidX(vr),
                                 CGRectGetMidY(r) - CGRectGetMidY(vr));
            if (dist < nearDist) { nearDist = dist; nearest = item; }
            if (kn.length < 2) continue;
            NSString *in = [(NSString *)item[@"name"] lowercaseString] ?: @"";
            if (in.length < 2) continue;
            BOOL nameOK = [in isEqualToString:kn] ||
                          [in containsString:kn] || [kn containsString:in];
            if (nameOK && dist < namedDist) { namedDist = dist; named = item; }
        }
        if (named) {
            [pairs addObject:@{ @"plane": named[@"rect"],
                                @"view": [NSValue valueWithCGRect:vr] }];
        } else if (nearest && nearDist < 90.0) {
            // 键名对不上（有些版本视图名是空的）时用最近的键兜底：
            // 整体缩放只有几个百分点，最近邻不会配错行。
            [fallbackPairs addObject:@{ @"plane": nearest[@"rect"],
                                        @"view": [NSValue valueWithCGRect:vr] }];
        }
    }
    if (pairs.count < 2) pairs = fallbackPairs;
    if (pairs.count < 2) return nil;

    NSMutableArray<NSNumber *> *sxSamples = [NSMutableArray array];
    NSMutableArray<NSNumber *> *sySamples = [NSMutableArray array];
    for (NSDictionary *p in pairs) {
        CGRect pr = [(NSValue *)p[@"plane"] CGRectValue];
        CGRect vr = [(NSValue *)p[@"view"] CGRectValue];
        if (pr.size.width < 4 || pr.size.height < 4) continue;
        [sxSamples addObject:@(vr.size.width / pr.size.width)];
        [sySamples addObject:@(vr.size.height / pr.size.height)];
    }
    if (sxSamples.count < 2) return nil;
    CGFloat sx = LDDMedianOf(sxSamples);
    CGFloat sy = LDDMedianOf(sySamples);
    if (!isfinite(sx) || sx < 0.6 || sx > 1.6) sx = 1.0;
    if (!isfinite(sy) || sy < 0.6 || sy > 1.6) sy = 1.0;
    // 缩放要有多个锚点、而且彼此一致才敢用：特殊键（shift / 空格）的高度
    // 有时和字母键不同，一两个样本算出来的比例会把所有键都带歪。
    if (sxSamples.count >= 3) {
        CGFloat lo = 99, hi = 0;
        for (NSNumber *n in sxSamples) { lo = MIN(lo, n.doubleValue); hi = MAX(hi, n.doubleValue); }
        if (hi - lo > 0.05) sx = 1.0;
    } else {
        sx = 1.0;
    }
    if (sySamples.count >= 3) {
        CGFloat lo = 99, hi = 0;
        for (NSNumber *n in sySamples) { lo = MIN(lo, n.doubleValue); hi = MAX(hi, n.doubleValue); }
        if (hi - lo > 0.05) sy = 1.0;
    } else {
        sy = 1.0;
    }

    NSMutableArray<NSNumber *> *dxSamples = [NSMutableArray array];
    NSMutableArray<NSNumber *> *dySamples = [NSMutableArray array];
    NSMutableArray<NSNumber *> *distBefore = [NSMutableArray array];
    NSMutableArray<NSNumber *> *distAfter = [NSMutableArray array];
    for (NSDictionary *p in pairs) {
        CGRect pr = [(NSValue *)p[@"plane"] CGRectValue];
        CGRect vr = [(NSValue *)p[@"view"] CGRectValue];
        [dxSamples addObject:@(CGRectGetMidX(vr) - CGRectGetMidX(pr) * sx)];
        [dySamples addObject:@(CGRectGetMidY(vr) - CGRectGetMidY(pr) * sy)];
        [distBefore addObject:@(hypot(CGRectGetMidX(vr) - CGRectGetMidX(pr),
                                      CGRectGetMidY(vr) - CGRectGetMidY(pr)))];
    }
    CGFloat dx = LDDMedianOf(dxSamples);
    CGFloat dy = LDDMedianOf(dySamples);
    for (NSDictionary *p in pairs) {
        CGRect pr = [(NSValue *)p[@"plane"] CGRectValue];
        CGRect vr = [(NSValue *)p[@"view"] CGRectValue];
        [distAfter addObject:@(hypot(CGRectGetMidX(vr) - (CGRectGetMidX(pr) * sx + dx),
                                     CGRectGetMidY(vr) - (CGRectGetMidY(pr) * sy + dy)))];
    }
    CGFloat before = LDDMedianOf(distBefore), after = LDDMedianOf(distAfter);

    BOOL scaleChanged = fabs(sx - 1.0) > 0.012 || fabs(sy - 1.0) > 0.012;
    BOOL moved = fabs(dx) > 2.0 || fabs(dy) > 2.0;
    if (!scaleChanged && !moved) return nil;
    if (!(after < before - 0.5)) return nil;   // 校正后没变准就不动

    NSMutableArray<NSDictionary *> *aligned = [NSMutableArray arrayWithCapacity:items.count];
    CGRect bounds = layout.bounds;
    for (NSDictionary *item in items) {
        CGRect r = [(NSValue *)item[@"rect"] CGRectValue];
        // 有真实键视图的键：直接用视图自己在布局里的 rect，最准
        id v = item[@"view"];
        if ([v isKindOfClass:[UIView class]]) {
            UIView *kv = v;
            CGRect vr = [kv convertRect:kv.bounds toView:layout];
            if (!kv.hidden && vr.size.width >= 8 && vr.size.height >= 8) r = vr;
        } else {
            r = CGRectMake(r.origin.x * sx + dx, r.origin.y * sy + dy,
                           r.size.width * sx, r.size.height * sy);
        }
        if (r.size.width < 4 || r.size.height < 4) continue;
        if (!CGRectIntersectsRect(CGRectInset(r, -4, -4), bounds)) continue;
        NSMutableDictionary *m = [item mutableCopy];
        m[@"rect"] = [NSValue valueWithCGRect:r];
        [aligned addObject:m];
    }
    LDDDiagLog(@"[capture] aligned plane: sx=%.3f sy=%.3f dx=%.1f dy=%.1f anchors=%lu err %.1f->%.1f items=%lu",
               sx, sy, dx, dy, (unsigned long)pairs.count, before, after,
               (unsigned long)aligned.count);
    return aligned;
}

/// 同一行的键应当一样高、顶上沿一样齐；同一列的键应当一样宽。
/// keyplane 给的 frame 每颗都带 1~3pt 抖动（有的 42.3、有的 42.7，y 差 1），
/// 逐颗照着裁，图与图之间就会「这个偏左一点、那个上面多一点」。这里按行/列
/// 取中位数统一，只有差异很小的行（同一排普通键）才动，特殊键（空格、回车、
/// 九宫格那个跨两行的回车）自己成组，不会被拉平。
static NSArray<NSDictionary *> *LDDNormalizeKeyGrid(NSArray<NSDictionary *> *items) {
    if (items.count < 6) return nil;

    NSMutableArray<NSMutableDictionary *> *work = [NSMutableArray array];
    for (NSDictionary *it in items) [work addObject:[it mutableCopy]];

    // ---- 行：按 y 聚类
    NSArray<NSMutableDictionary *> *byY = [work sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [(NSValue *)a[@"rect"] CGRectValue].origin.y < [(NSValue *)b[@"rect"] CGRectValue].origin.y
               ? NSOrderedAscending : NSOrderedDescending;
    }];
    NSMutableArray<NSMutableArray<NSMutableDictionary *> *> *rows = [NSMutableArray array];
    for (NSMutableDictionary *it in byY) {
        CGRect r = [(NSValue *)it[@"rect"] CGRectValue];
        NSMutableArray<NSMutableDictionary *> *row = rows.lastObject;
        if (row.count) {
            CGRect rr = [(NSValue *)row.firstObject[@"rect"] CGRectValue];
            // 高度也要接近：九宫格那个跨两行的回车与同一 y 的数字键不是一类，
            // 混进同一行会把「高度不一致」判成整行跳过，白丢一次对齐机会。
            if (fabs(r.origin.y - rr.origin.y) <= 10.0 &&
                fabs(r.size.height - rr.size.height) <= 12.0) { [row addObject:it]; continue; }
        }
        [rows addObject:[NSMutableArray arrayWithObject:it]];
    }
    BOOL changed = NO;
    for (NSMutableArray<NSMutableDictionary *> *row in rows) {
        if (row.count < 2) continue;
        NSMutableArray<NSNumber *> *ys = [NSMutableArray array], *hs = [NSMutableArray array];
        for (NSDictionary *it in row) {
            CGRect r = [(NSValue *)it[@"rect"] CGRectValue];
            [ys addObject:@(r.origin.y)];
            [hs addObject:@(r.size.height)];
        }
        CGFloat y0 = LDDMedianOf(ys), h0 = LDDMedianOf(hs);
        CGFloat maxDY = 0, maxDH = 0;
        for (NSDictionary *it in row) {
            CGRect r = [(NSValue *)it[@"rect"] CGRectValue];
            maxDY = MAX(maxDY, fabs(r.origin.y - y0));
            maxDH = MAX(maxDH, fabs(r.size.height - h0));
        }
        if (maxDY > 4.0 || maxDH > 4.0) continue;   // 这一排混了不同高度的键
        for (NSMutableDictionary *it in row) {
            CGRect r = [(NSValue *)it[@"rect"] CGRectValue];
            r.origin.y = y0;
            r.size.height = h0;
            it[@"rect"] = [NSValue valueWithCGRect:r];
            changed = YES;
        }
    }

    // ---- 列：按 x 聚类，只统一宽度（不横向平移，避免破坏每行错位排布）
    NSArray<NSMutableDictionary *> *byX = [work sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [(NSValue *)a[@"rect"] CGRectValue].origin.x < [(NSValue *)b[@"rect"] CGRectValue].origin.x
               ? NSOrderedAscending : NSOrderedDescending;
    }];
    NSMutableArray<NSMutableArray<NSMutableDictionary *> *> *cols = [NSMutableArray array];
    for (NSMutableDictionary *it in byX) {
        CGRect r = [(NSValue *)it[@"rect"] CGRectValue];
        NSMutableArray<NSMutableDictionary *> *col = cols.lastObject;
        if (col.count) {
            CGRect cr = [(NSValue *)col.firstObject[@"rect"] CGRectValue];
            if (fabs(r.origin.x - cr.origin.x) <= 1.5) { [col addObject:it]; continue; }
        }
        [cols addObject:[NSMutableArray arrayWithObject:it]];
    }
    for (NSMutableArray<NSMutableDictionary *> *col in cols) {
        if (col.count < 2) continue;
        NSMutableArray<NSNumber *> *ws = [NSMutableArray array];
        for (NSDictionary *it in col) [ws addObject:@([(NSValue *)it[@"rect"] CGRectValue].size.width)];
        CGFloat w0 = LDDMedianOf(ws);
        BOOL ok = YES;
        for (NSDictionary *it in col) {
            if (fabs([(NSValue *)it[@"rect"] CGRectValue].size.width - w0) > 3.0) { ok = NO; break; }
        }
        if (!ok) continue;
        for (NSMutableDictionary *it in col) {
            CGRect r = [(NSValue *)it[@"rect"] CGRectValue];
            r.size.width = w0;
            it[@"rect"] = [NSValue valueWithCGRect:r];
            changed = YES;
        }
    }

    if (!changed) return nil;
    LDDDiagLog(@"[capture] normalized %lu keys to grid (%lu rows, %lu cols)",
               (unsigned long)work.count, (unsigned long)rows.count, (unsigned long)cols.count);
    return work;
}

// ---------------------------------------------------------------------------
// 键帽对位（1.0.42）
//
// keyplane 给的 rect 是「等距格子」：26 键 42.7x49，格子之间没有缝；真实键帽
// 只有 37.7x45.7。格子也并非正好套在键帽上 —— 这次浅色 26 键实测整片偏
// (右 1.3pt / 下 2pt)：每张裁图左边多一条背景、上沿直接压在键帽边缘，拼回
// 键盘时上下两排贴上、左右缝隙一宽一窄。深色键盘背景和键帽都近黑，这些差别
// 看不出来；浅色白键 + 浅灰背景一眼就能看到「每颗键被切开一点」。
//
// 所以这里不再相信 rect 的位置，只把它当搜索起点：按截图的 alpha 通道
// （键盘外壳视图背景透明、键帽不透明）在起点附近找真实键帽的边界，再把原格子
// 重新居中到这颗键帽上。尺寸不变、位置只动 1~3pt，裁出来的每张图都是
// 「一颗居中的键 + 四周等宽空隙」，拼回键盘和原生逐像素对齐。
// ---------------------------------------------------------------------------

static inline BOOL LDDCapOn(const unsigned char *buf, size_t stride, NSInteger x, NSInteger y) {
    // 阈值 80：键帽本体 alpha 255，浅色键的投影只有二三十，
    // 用高一点的阈值可以把投影排除在外，量到的是键帽而不是影子。
    return buf[(size_t)y * stride + (size_t)x * 4 + 3] >= 80;
}

/// 某列在 [y0,y1] 里不透明像素的占比（0..255）
static NSInteger LDDCapColCov(const unsigned char *buf, size_t stride,
                              NSInteger x, NSInteger y0, NSInteger y1) {
    if (y1 < y0) return 0;
    NSInteger n = 0;
    for (NSInteger y = y0; y <= y1; y++) if (LDDCapOn(buf, stride, x, y)) n++;
    return (NSInteger)lround((double)n * 255.0 / (double)(y1 - y0 + 1));
}

/// 某行在 [x0,x1] 里不透明像素的占比（0..255）
static NSInteger LDDCapRowCov(const unsigned char *buf, size_t stride,
                              NSInteger y, NSInteger x0, NSInteger x1) {
    if (x1 < x0) return 0;
    NSInteger n = 0;
    for (NSInteger x = x0; x <= x1; x++) if (LDDCapOn(buf, stride, x, y)) n++;
    return (NSInteger)lround((double)n * 255.0 / (double)(x1 - x0 + 1));
}

static NSArray<NSDictionary *> *LDDRefineItemsToCaps(NSArray<NSDictionary *> *items,
                                                     UIView *layout,
                                                     UIView *snapshotRoot,
                                                     UIImage *snapshot) {
    if (items.count == 0 || !layout || !snapshotRoot || !snapshot.CGImage) return items;
    CGImageRef cg = snapshot.CGImage;
    const NSInteger W = (NSInteger)CGImageGetWidth(cg);
    const NSInteger H = (NSInteger)CGImageGetHeight(cg);
    if (W < 64 || H < 64) return items;
    CGFloat s = snapshot.size.width > 0 ? (CGFloat)W / snapshot.size.width : 3.0;
    if (s < 1.0) return items;

    size_t stride = (size_t)W * 4;
    unsigned char *buf = (unsigned char *)calloc((size_t)H, stride);
    if (!buf) return items;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, (size_t)W, (size_t)H, 8, stride, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) { free(buf); return items; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, W, H), cg);
    CGContextRelease(ctx);

    // 背景透明的截图才好判键帽；退化成整窗截图（不透明）时直接走老逻辑。
    NSInteger hit = 0, sampled = 0;
    for (NSInteger y = 0; y < H; y += 4) {
        const unsigned char *row = buf + (size_t)y * stride;
        for (NSInteger x = 0; x < W; x += 4) {
            sampled++;
            if (row[x * 4 + 3] >= 80) hit++;
        }
    }
    if (sampled == 0) { free(buf); return items; }
    CGFloat opaqueFrac = (CGFloat)hit / (CGFloat)sampled;
    if (opaqueFrac > 0.92 || opaqueFrac < 0.03) {
        free(buf);
        return items;   // 整窗截图 / 全透明：没有可信的键帽轮廓
    }

    const NSInteger kCov = 72;              // 22%：键帽面积在搜索窗里约占六成，缝隙是 0
    CGFloat inflate = 11.0 * s;             // 搜索窗在格子外再放宽 11pt（缝只有 5pt）
    NSMutableArray<NSDictionary *> *out = [NSMutableArray arrayWithCapacity:items.count];
    NSInteger refined = 0, missed = 0;
    CGFloat sumDX = 0, sumDY = 0;

    for (NSDictionary *item in items) {
        CGRect cellL = [(NSValue *)item[@"rect"] CGRectValue];
        if (cellL.size.width < 6 || cellL.size.height < 6) { [out addObject:item]; continue; }

        CGRect cellR = [layout convertRect:cellL toView:snapshotRoot];
        CGRect cellPx = CGRectMake(cellR.origin.x * s, cellR.origin.y * s,
                                   cellR.size.width * s, cellR.size.height * s);
        if (cellPx.size.width < 6 || cellPx.size.height < 6) { [out addObject:item]; continue; }

        NSInteger cx = (NSInteger)lround(CGRectGetMidX(cellPx));
        NSInteger cy = (NSInteger)lround(CGRectGetMidY(cellPx));
        NSInteger wx0 = MAX(0, (NSInteger)floor(CGRectGetMinX(cellPx) - inflate));
        NSInteger wx1 = MIN(W - 1, (NSInteger)ceil(CGRectGetMaxX(cellPx) + inflate));
        NSInteger wy0 = MAX(0, (NSInteger)floor(CGRectGetMinY(cellPx) - 4.0 * s));
        NSInteger wy1 = MIN(H - 1, (NSInteger)ceil(CGRectGetMaxY(cellPx) + 4.0 * s));
        // 量列宽时只取格子这一条横带：26 键第 2 行是错位排布，窗口上下放开一截
        // 就会把上一行 / 下一行的键帽也算进「缝」里，缝再也断不开，整排连成一片。
        NSInteger colY0 = MAX(0, (NSInteger)floor(CGRectGetMinY(cellPx) - 1.0 * s));
        NSInteger colY1 = MIN(H - 1, (NSInteger)ceil(CGRectGetMaxY(cellPx) + 1.0 * s));
        if (wx1 - wx0 < 8 || wy1 - wy0 < 8) { [out addObject:item]; continue; }
        cx = MIN(MAX(cx, wx0), wx1);
        cy = MIN(MAX(cy, wy0), wy1);

        // ---- 横向：找包含格子中心的那一段不透明列
        NSInteger seedX = cx;
        if (LDDCapColCov(buf, stride, seedX, colY0, colY1) < kCov) {
            NSInteger found = -1;
            for (NSInteger d = 1; d <= 14 && found < 0; d++) {
                if (seedX - d >= wx0 && LDDCapColCov(buf, stride, seedX - d, colY0, colY1) >= kCov) found = seedX - d;
                else if (seedX + d <= wx1 && LDDCapColCov(buf, stride, seedX + d, colY0, colY1) >= kCov) found = seedX + d;
            }
            if (found < 0) { missed++; [out addObject:item]; continue; }
            seedX = found;
        }
        NSInteger x0 = seedX, x1 = seedX;
        while (x0 > wx0 && LDDCapColCov(buf, stride, x0 - 1, colY0, colY1) >= kCov) x0--;
        while (x1 < wx1 && LDDCapColCov(buf, stride, x1 + 1, colY0, colY1) >= kCov) x1++;

        // ---- 纵向：只在上面这段列里找
        NSInteger seedY = cy;
        if (LDDCapRowCov(buf, stride, seedY, x0, x1) < kCov) {
            NSInteger found = -1;
            for (NSInteger d = 1; d <= 14 && found < 0; d++) {
                if (seedY - d >= wy0 && LDDCapRowCov(buf, stride, seedY - d, x0, x1) >= kCov) found = seedY - d;
                else if (seedY + d <= wy1 && LDDCapRowCov(buf, stride, seedY + d, x0, x1) >= kCov) found = seedY + d;
            }
            if (found < 0) { missed++; [out addObject:item]; continue; }
            seedY = found;
        }
        NSInteger y0 = seedY, y1 = seedY;
        while (y0 > wy0 && LDDCapRowCov(buf, stride, y0 - 1, x0, x1) >= kCov) y0--;
        while (y1 < wy1 && LDDCapRowCov(buf, stride, y1 + 1, x0, x1) >= kCov) y1++;

        // ---- 拿到键帽上下边界后，再横向量一遍，边界更准
        x0 = seedX; x1 = seedX;
        while (x0 > wx0 && LDDCapColCov(buf, stride, x0 - 1, y0, y1) >= kCov) x0--;
        while (x1 < wx1 && LDDCapColCov(buf, stride, x1 + 1, y0, y1) >= kCov) x1++;

        CGFloat capW = (CGFloat)(x1 - x0 + 1), capH = (CGFloat)(y1 - y0 + 1);
        // 量到窗口边上说明这一段的另一头还在外面（多半是两键连成一片被窗口截断），
        // 不能拿这种半截数据去摆格子。
        BOOL touched = (x0 <= wx0 || x1 >= wx1 || y0 <= wy0 || y1 >= wy1);
        // 键帽永远比格子小一圈，量出来比格子还大就说明两键连成一片了
        // （空格和「中英」之间只有 1pt 缝，最容易并进去）。宁可这颗不居中，
        // 也不能让一张图里装两颗键。
        if (touched ||
            capW < cellPx.size.width * 0.55 || capW > cellPx.size.width * 1.12 + 3.0 ||
            capH < cellPx.size.height * 0.55 || capH > cellPx.size.height * 1.12 + 3.0) {
            missed++;
            [out addObject:item];
            continue;
        }

        // ---- 把格子重新居中到键帽上（尺寸不动）
        CGFloat w = floor(cellPx.size.width), h = floor(cellPx.size.height);
        CGRect fixedPx = CGRectMake(round((x0 + capW / 2.0) - w / 2.0),
                                    round((y0 + capH / 2.0) - h / 2.0), w, h);
        if (fixedPx.origin.x < 0) fixedPx.origin.x = 0;
        if (fixedPx.origin.y < 0) fixedPx.origin.y = 0;
        if (CGRectGetMaxX(fixedPx) > (CGFloat)W) fixedPx.origin.x = (CGFloat)W - w;
        if (CGRectGetMaxY(fixedPx) > (CGFloat)H) fixedPx.origin.y = (CGFloat)H - h;

        CGRect fixedRoot = CGRectMake(fixedPx.origin.x / s, fixedPx.origin.y / s, w / s, h / s);
        CGRect fixedL = [snapshotRoot convertRect:fixedRoot toView:layout];
        sumDX += CGRectGetMidX(fixedL) - CGRectGetMidX(cellL);
        sumDY += CGRectGetMidY(fixedL) - CGRectGetMidY(cellL);

        NSMutableDictionary *m = [item mutableCopy];
        m[@"rect"] = [NSValue valueWithCGRect:fixedL];
        [out addObject:m];
        refined++;
    }
    free(buf);

    // 大半颗都对不上就别改了：宁可留 1~3pt 的偏差，也不能把整页键位推乱。
    if (refined * 3 < (NSInteger)items.count * 2) {
        LDDDiagLog(@"[capture] cap align skipped (%ld/%lu matched, %ld missed)",
                   (long)refined, (unsigned long)items.count, (long)missed);
        return items;
    }
    LDDDiagLog(@"[capture] caps aligned %ld/%lu keys, avg move dx=%+.1fpt dy=%+.1fpt missed=%ld",
               (long)refined, (unsigned long)items.count,
               sumDX / (CGFloat)MAX((NSInteger)1, refined),
               sumDY / (CGFloat)MAX((NSInteger)1, refined), (long)missed);
    return out;
}

/// 按 items 里的 rect 从整屏截图裁出每颗键。裁不出来就退回键视图自绘。
static NSMutableArray<NSDictionary *> *LDDCropItems(NSArray<NSDictionary *> *items,
                                                    UIView *layout,
                                                    UIView *snapshotRoot,
                                                    UIImage *snapshot,
                                                    CGFloat scale,
                                                    NSInteger *blankOut) {
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    NSInteger blank = 0;
    for (NSDictionary *item in items) {
        CGRect rectInLayout = [(NSValue *)item[@"rect"] CGRectValue];
        UIImage *image = nil;

        if (snapshot && snapshot.CGImage) {
            CGRect rectInRoot = [layout convertRect:rectInLayout toView:snapshotRoot];
            // CGImage 的宽高是「像素」，snapshot.size 是「点」。1.0.31 及以前
            // 拿点当裁切边界，键盘在屏幕下半部分，26 键的像素坐标全部越界，
            // 于是 33 颗键只裁出 7 张（都是特殊键视图兜底）——这就是
            // 「九宫格能抓、26 键抓不到」的真正原因。
            CGFloat imgW = (CGFloat)CGImageGetWidth(snapshot.CGImage);
            CGFloat imgH = (CGFloat)CGImageGetHeight(snapshot.CGImage);
            CGFloat s = snapshot.size.width > 0 ? imgW / snapshot.size.width : (scale > 0 ? scale : 3.0);
            CGRect px = CGRectMake(rectInRoot.origin.x * s, rectInRoot.origin.y * s,
                                   rectInRoot.size.width * s, rectInRoot.size.height * s);
            px = CGRectIntegral(px);
            CGRect full = CGRectMake(0, 0, imgW, imgH);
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
        if (!image) { blank++; continue; }

        NSString *name = item[@"name"];
        NSString *glyph = item[@"glyph"];
        NSString *file = LDDCaptureFriendlyName(name, glyph);
        // label 给 keys.json / 记录看，取不到键面字符时用文件名，别把
        // Latin-Small-Letter-Small-Display-Q 这种长类名写进去。
        NSString *label = glyph.length ? glyph : file;
        [entries addObject:@{
            @"image": image,
            @"name": name ?: @"",
            @"label": label,
            @"file": file,
            @"rect": [NSValue valueWithCGRect:rectInLayout],
        }];
    }
    if (blankOut) *blankOut = blank;
    return entries;
}

/// 抓完在本进程提示一次。面板自己有刷新逻辑，不重复弹。
static __weak UIAlertController *gLDDCaptureAlert = nil;

static UIWindow *gLDDCardWindow = nil;

/// 找一个能挂 alert 的根视图控制器。
/// 不能直接取 isKeyWindow —— 键盘弹出时 key window 往往是键盘所在的系统窗口，
/// 它的 rootViewController 是 nil。要挑真正挂着自己 view 的那个窗口。
static UIViewController *LDDAlertHostViewController(void) {
    UIViewController *fallback = nil;
    for (UIWindow *w in LDDAppWindows()) {
        if (w.hidden || w.alpha <= 0.05) continue;
        if (w == gLDDCardWindow) continue;          // 卡片窗口不挂系统 alert
        UIViewController *vc = w.rootViewController;
        if (!vc) continue;
        while (vc.presentedViewController) vc = vc.presentedViewController;
        [vc loadViewIfNeeded];
        if (vc.view.window != w) continue;
        if (w.isKeyWindow) return vc;
        if (!fallback) fallback = vc;
    }
    return fallback;
}

static BOOL LDDCardVisible(void);

static void LDDShowCaptureSuccessAlert(NSInteger count, NSString *kindLabel, NSString *appearance) {
    // 卡片模式下由卡片自己展示 100% 进度，别再弹系统 alert
    // （alert 会 resign 第一响应者，键盘当场收起来）
    if (LDDCardVisible()) return;
    NSString *bundle = [NSBundle mainBundle].bundleIdentifier ?: @"";
    if ([bundle containsString:@"Preferences"]) return;
    NSString *title = @"已抓取成功";
    NSString *message = [NSString stringWithFormat:@"%@ · %@\n共 %ld 个按键，已保存到「抓取记录」。",
                         kindLabel ?: @"键盘",
                         [appearance isEqualToString:@"dark"] ? @"深色" : @"浅色",
                         (long)count];
    dispatch_async(dispatch_get_main_queue(), ^{
        // 上一个提示还没关：iOS 不允许在 alert 上再 present alert，之前
        // 直接再弹会被系统丢掉（深色那次就没提示）。这里改成把文案换成
        // 这一次的内容，保证每次抓取都有反馈。
        UIAlertController *existing = gLDDCaptureAlert;
        if (existing && existing.presentingViewController) {
            existing.title = title;
            existing.message = message;
            LDDDiagLog(@"[capture] alert refreshed (%ld keys)", (long)count);
            return;
        }
        // 键盘进程 / 扩展里没有 UIApplication，这里直接放弃；
        // 有 App 界面时挑一个真正挂着自己的根视图控制器的窗口来弹。
        UIViewController *host = LDDAlertHostViewController();
        if (!host) return;
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                  message:message
                                                           preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"确认" style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *action) {
            gLDDCaptureAlert = nil;
        }]];
        [host presentViewController:ac animated:YES completion:nil];
        gLDDCaptureAlert = ac;
        LDDDiagLog(@"[capture] success alert shown (%ld keys)", (long)count);
    });
}

#pragma mark - 键盘上方的小卡片（询问 / 进度 / 完成）

/// 这里不用 UIAlertController：只要 present 一个 alert，输入框就会 resign 第一
/// 响应者，键盘当场收起来。用户点「是」的时候键盘已经不在屏幕上，抓到的只能是
/// 空白或上一个页面的残影 —— 日志里「user confirmed」后面什么都没有就是这个原因。
///
/// 改用独立 UIWindow 画一张卡片：不做 makeKey、不碰第一响应者，键盘一直留在原处。
/// 窗口空白处的 hitTest 返回 nil，触摸照常落到下面的键盘 / App 上。

static UIView *gLDDCardView = nil;
static NSTimer *gLDDCardTimer = nil;
static NSInteger gLDDCardTick = 0;

/// 用户点了「是」，这一次抓取要绕过「本次弹出已抓过」的去重。
static BOOL gLDDForceCaptureOnce = NO;
/// 抓到 / 放弃时回调一次（只对「点了是」的这次生效）。
typedef void (^LDDCaptureDoneBlock)(BOOL ok, NSInteger count);
static LDDCaptureDoneBlock gLDDCaptureDoneBlock = nil;

static void LDDNotifyCaptureDone(BOOL ok, NSInteger count) {
    LDDCaptureDoneBlock b = gLDDCaptureDoneBlock;
    gLDDCaptureDoneBlock = nil;
    if (b) b(ok, count);
}

static BOOL LDDCardVisible(void) {
    return gLDDCardWindow != nil && !gLDDCardWindow.hidden;
}

@interface LDDOverlayWindow : UIWindow
@end

@implementation LDDOverlayWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *v = [super hitTest:point withEvent:event];
    if (v == self) return nil;
    if (v == self.rootViewController.view) return nil;   // 卡片以外的地方全部穿透
    return v;
}
@end

@interface LDDCaptureCard : UIView
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UILabel *percentLabel;
@property (nonatomic, strong) UIProgressView *progressView;
@property (nonatomic, strong) UIStackView *askRow;
@property (nonatomic, strong) UIButton *doneButton;
@property (nonatomic, copy) void (^onYes)(void);
@property (nonatomic, copy) void (^onNo)(void);
@property (nonatomic, copy) void (^onDone)(void);
- (instancetype)initWithWidth:(CGFloat)width;
- (void)showAskDetail:(NSString *)detail;
- (void)showProgressDetail:(NSString *)detail;
- (void)updateProgress:(CGFloat)value detail:(NSString *)detail;
- (void)showSuccessDetail:(NSString *)detail;
- (void)showFailureDetail:(NSString *)detail;
@end

@implementation LDDCaptureCard {
    UIStackView *_stack;
    UIColor *_fill;
    UIColor *_label;
    UIColor *_sub;
}

- (instancetype)initWithWidth:(CGFloat)width {
    if ((self = [super initWithFrame:CGRectMake(0, 0, width, 10)])) {
        _fill = [UIColor secondarySystemBackgroundColor];
        _label = [UIColor labelColor];
        _sub = [UIColor secondaryLabelColor];

        self.backgroundColor = _fill;
        self.layer.cornerRadius = 18;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.shadowColor = UIColor.blackColor.CGColor;
        self.layer.shadowOpacity = 0.18;
        self.layer.shadowRadius = 18;
        self.layer.shadowOffset = CGSizeMake(0, 6);

        _stack = [[UIStackView alloc] init];
        _stack.axis = UILayoutConstraintAxisVertical;
        _stack.spacing = 10;
        _stack.translatesAutoresizingMaskIntoConstraints = NO;
        [self addSubview:_stack];
        [NSLayoutConstraint activateConstraints:@[
            [_stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:18],
            [_stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-18],
            [_stack.topAnchor constraintEqualToAnchor:self.topAnchor constant:16],
            [_stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-16],
        ]];

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        _titleLabel.textColor = _label;
        _titleLabel.textAlignment = NSTextAlignmentCenter;
        _titleLabel.numberOfLines = 2;
        [_stack addArrangedSubview:_titleLabel];

        _detailLabel = [[UILabel alloc] init];
        _detailLabel.font = [UIFont systemFontOfSize:13];
        _detailLabel.textColor = _sub;
        _detailLabel.textAlignment = NSTextAlignmentCenter;
        _detailLabel.numberOfLines = 4;
        [_stack addArrangedSubview:_detailLabel];

        _progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        _progressView.progressTintColor = [UIColor systemBlueColor];
        _progressView.trackTintColor = [UIColor tertiarySystemFillColor];
        _progressView.layer.cornerRadius = 3;
        _progressView.clipsToBounds = YES;
        _progressView.hidden = YES;
        [_progressView.heightAnchor constraintEqualToConstant:6].active = YES;
        [_stack addArrangedSubview:_progressView];

        _percentLabel = [[UILabel alloc] init];
        _percentLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];
        _percentLabel.textColor = _sub;
        _percentLabel.textAlignment = NSTextAlignmentCenter;
        _percentLabel.hidden = YES;
        [_stack addArrangedSubview:_percentLabel];

        UIButton *no = [self makeButton:@"否" bg:[UIColor tertiarySystemFillColor] fg:_label];
        [no addTarget:self action:@selector(tapNo) forControlEvents:UIControlEventTouchUpInside];
        UIButton *yes = [self makeButton:@"是" bg:[UIColor systemBlueColor] fg:[UIColor whiteColor]];
        [yes addTarget:self action:@selector(tapYes) forControlEvents:UIControlEventTouchUpInside];

        _askRow = [[UIStackView alloc] init];
        _askRow.axis = UILayoutConstraintAxisHorizontal;
        _askRow.spacing = 10;
        _askRow.distribution = UIStackViewDistributionFillEqually;
        [_askRow addArrangedSubview:no];
        [_askRow addArrangedSubview:yes];
        [_stack addArrangedSubview:_askRow];

        _doneButton = [self makeButton:@"确认" bg:[UIColor systemBlueColor] fg:[UIColor whiteColor]];
        [_doneButton addTarget:self action:@selector(tapDone) forControlEvents:UIControlEventTouchUpInside];
        _doneButton.hidden = YES;
        [_stack addArrangedSubview:_doneButton];
    }
    return self;
}

- (UIButton *)makeButton:(NSString *)title bg:(UIColor *)bg fg:(UIColor *)fg {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:fg forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    b.backgroundColor = bg;
    b.layer.cornerRadius = 11;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.heightAnchor constraintEqualToConstant:42].active = YES;
    return b;
}

- (void)tapYes { if (self.onYes) self.onYes(); }
- (void)tapNo { if (self.onNo) self.onNo(); }
- (void)tapDone { if (self.onDone) self.onDone(); }

- (void)showAskDetail:(NSString *)detail {
    self.titleLabel.text = @"抓取当前键盘？";
    self.detailLabel.text = detail;
    self.progressView.hidden = YES;
    self.percentLabel.hidden = YES;
    [self.progressView setProgress:0 animated:NO];
    self.askRow.hidden = NO;
    self.doneButton.hidden = YES;
}

- (void)showProgressDetail:(NSString *)detail {
    self.titleLabel.text = @"正在抓取键盘…";
    self.detailLabel.text = detail;
    self.progressView.hidden = NO;
    self.percentLabel.hidden = NO;
    [self.progressView setProgress:0.02 animated:NO];
    self.percentLabel.text = @"2%";
    self.askRow.hidden = YES;
    self.doneButton.hidden = YES;
}

- (void)updateProgress:(CGFloat)value detail:(NSString *)detail {
    CGFloat v = MAX(0.0, MIN(1.0, value));
    if (!self.progressView.hidden) [self.progressView setProgress:v animated:YES];
    if (!self.percentLabel.hidden) {
        self.percentLabel.text = [NSString stringWithFormat:@"%ld%%", (long)lround(v * 100.0)];
    }
    if (detail.length) self.detailLabel.text = detail;
}

- (void)showSuccessDetail:(NSString *)detail {
    self.titleLabel.text = @"已抓取成功";
    self.detailLabel.text = detail;
    self.progressView.hidden = NO;
    self.percentLabel.hidden = NO;
    [self.progressView setProgress:1.0 animated:YES];
    self.percentLabel.text = @"100%";
    self.askRow.hidden = YES;
    self.doneButton.hidden = NO;
    [self.doneButton setTitle:@"确认" forState:UIControlStateNormal];
}

- (void)showFailureDetail:(NSString *)detail {
    self.titleLabel.text = @"这次没抓成";
    self.detailLabel.text = detail;
    self.progressView.hidden = YES;
    self.percentLabel.hidden = YES;
    self.askRow.hidden = YES;
    self.doneButton.hidden = NO;
    [self.doneButton setTitle:@"知道了" forState:UIControlStateNormal];
}

@end

static LDDCaptureCard *LDDCardEnsure(void) {
    if (gLDDCardView) return (LDDCaptureCard *)gLDDCardView;
    UIWindow *sceneWin = nil;
    for (UIWindow *w in LDDAppWindows()) {
        if (w.windowScene) { sceneWin = w; break; }
    }
    if (!sceneWin) return nil;

    LDDOverlayWindow *win = [[LDDOverlayWindow alloc] initWithFrame:sceneWin.bounds];
    win.windowScene = sceneWin.windowScene;
    win.windowLevel = UIWindowLevelAlert + 10;   // 在 App 之上；键盘窗口级别更高，互不影响
    win.backgroundColor = [UIColor clearColor];
    UIViewController *root = [[UIViewController alloc] init];
    root.view.backgroundColor = [UIColor clearColor];
    win.rootViewController = root;
    win.hidden = YES;                             // 不 makeKey，键盘才不会收
    gLDDCardWindow = win;

    CGFloat width = MIN(330.0, win.bounds.size.width - 40.0);
    LDDCaptureCard *card = [[LDDCaptureCard alloc] initWithWidth:width];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [root.view addSubview:card];
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:root.view.centerXAnchor],
        [card.topAnchor constraintEqualToAnchor:root.view.safeAreaLayoutGuide.topAnchor constant:24],
        [card.widthAnchor constraintEqualToConstant:width],
    ]];
    gLDDCardView = card;
    return card;
}

static void LDDCardAppear(void) {
    if (!gLDDCardWindow) return;
    gLDDCardWindow.hidden = NO;
    gLDDCardView.alpha = 0.0;
    gLDDCardView.transform = CGAffineTransformMakeTranslation(0, -8);
    [UIView animateWithDuration:0.18 animations:^{
        gLDDCardView.alpha = 1.0;
        gLDDCardView.transform = CGAffineTransformIdentity;
    }];
}

static void LDDCardHide(void) {
    [gLDDCardTimer invalidate];
    gLDDCardTimer = nil;
    gLDDCardTick = 0;
    gLDDCaptureDoneBlock = nil;
    if (!gLDDCardWindow) return;
    UIWindow *win = gLDDCardWindow;
    [UIView animateWithDuration:0.16 animations:^{
        gLDDCardView.alpha = 0.0;
    } completion:^(BOOL finished) {
        win.hidden = YES;
        gLDDCardView.alpha = 1.0;
    }];
}

/// 假进度条：真正裁图 / 编码是同步跑在主线程的，中途没法刷新 UI；
/// 这里在开始前和重试间隙把进度往前推，抓完立刻跳到 100%。
static void LDDCardStartTimer(void) {
    [gLDDCardTimer invalidate];
    gLDDCardTick = 0;
    __block CGFloat p = 0.04;
    gLDDCardTimer = [NSTimer scheduledTimerWithTimeInterval:0.08 repeats:YES block:^(NSTimer *t) {
        gLDDCardTick += 1;
        if (gLDDCardTick > 150) {                  // 12 秒还没结果：给个明确的失败
            [t invalidate];
            gLDDCardTimer = nil;
            LDDCaptureDoneBlock b = gLDDCaptureDoneBlock;
            gLDDCaptureDoneBlock = nil;
            if (b) b(NO, 0);
            return;
        }
        p += (0.92 - p) * 0.10;
        if (p > 0.92) p = 0.92;
        [(LDDCaptureCard *)gLDDCardView updateProgress:p detail:nil];
    }];
}

static void LDDCardShowAsk(NSString *detail, void (^yes)(void), void (^no)(void)) {
    LDDCaptureCard *card = LDDCardEnsure();
    if (!card) return;
    card.onYes = yes;
    card.onNo = no;
    card.onDone = ^{ LDDCardHide(); };
    [card showAskDetail:detail];
    LDDCardAppear();
}

static void LDDCardShowProgress(NSString *detail) {
    LDDCaptureCard *card = LDDCardEnsure();
    if (!card) return;
    [card showProgressDetail:detail];
    LDDCardAppear();
    LDDCardStartTimer();
}

/// 长任务（表情翻页要跑几十秒）：只显示进度条，不用那张 12 秒就判失败的假进度，
/// 进度由抓取流程自己按「第几类 / 翻到哪」推进。
static void LDDCardShowProgressLong(NSString *detail) {
    LDDCaptureCard *card = LDDCardEnsure();
    if (!card) return;
    [card showProgressDetail:detail];
    LDDCardAppear();
}

static void LDDCardShowSuccess(NSString *detail, void (^done)(void)) {
    [gLDDCardTimer invalidate];
    gLDDCardTimer = nil;
    gLDDCardTick = 0;
    LDDCaptureCard *card = LDDCardEnsure();
    if (!card) return;
    card.onDone = ^{ if (done) done(); LDDCardHide(); };
    [card showSuccessDetail:detail];
    LDDCardAppear();
}

static void LDDCardShowFailure(NSString *detail) {
    [gLDDCardTimer invalidate];
    gLDDCardTimer = nil;
    gLDDCardTick = 0;
    LDDCaptureCard *card = LDDCardEnsure();
    if (!card) return;
    card.onDone = ^{ LDDCardHide(); };
    [card showFailureDetail:detail];
    LDDCardAppear();
}

/// 键盘弹出 / 切换深浅色 / 换输入法时有一段两三百毫秒的滑入或高度动画。
/// 这段时间里 layoutSubviews 已经按**最终**位置吐出 rect，但屏幕上的键盘还在动，
/// 整屏截图抓到的是位移中的画面：每颗键都会整体错开半个键（「浅色对、深色全错」
/// 就是这么来的，两次的 keys.json 坐标一模一样，只有截图内容不同）。
/// 判断用「屏幕坐标」而不是「相对父视图」：键盘动画通常作用在 window 或它的
/// 父视图上，layout 在自己父视图里的 frame 一直不变，只有连 window.frame 一起算
/// 才能看出它其实还在滑。
static BOOL LDDLayoutHasSettled(UIView *layout) {
    static NSMutableDictionary<NSString *, NSValue *> *lastRects = nil;
    static NSMutableDictionary<NSString *, NSNumber *> *tries = nil;
    static NSMutableDictionary<NSString *, NSNumber *> *stamps = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        lastRects = [NSMutableDictionary dictionary];
        tries = [NSMutableDictionary dictionary];
        stamps = [NSMutableDictionary dictionary];
    });
    UIWindow *win = layout.window;
    if (!win) return YES;

    CGRect inWin = [layout convertRect:layout.bounds toView:win];
    CGRect winFrame = win.frame;
    CGRect onScreen = CGRectMake(winFrame.origin.x + inWin.origin.x,
                                 winFrame.origin.y + inWin.origin.y,
                                 inWin.size.width, inWin.size.height);

    NSString *key = [NSString stringWithFormat:@"%p", (__bridge void *)layout];
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    NSTimeInterval stamp = [stamps[key] doubleValue];
    BOOL freshRound = (now - stamp > 0.8);      // 隔了这么久，多半是收起后重新弹出
    stamps[key] = @(now);

    NSValue *prev = lastRects[key];
    lastRects[key] = [NSValue valueWithCGRect:onScreen];

    BOOL same = NO;
    if (prev) {
        CGRect p = prev.CGRectValue;
        same = fabs(p.origin.x - onScreen.origin.x) < 0.6 &&
               fabs(p.origin.y - onScreen.origin.y) < 0.6 &&
               fabs(p.size.width - onScreen.size.width) < 0.6 &&
               fabs(p.size.height - onScreen.size.height) < 0.6;
    }
    // 新的一轮：即使和上次留下的坐标一样，也再等一拍确认（键盘可能正从
    // 上一轮的位置滑回来，恰好路过同一个点）。
    if (same && !freshRound) { tries[key] = @0; return YES; }

    NSInteger t = [tries[key] integerValue];
    if (t >= 10) {
        tries[key] = @0;
        LDDDiagLog(@"[capture] layout still moving after %ld tries, capture anyway", (long)t);
        return YES;
    }
    tries[key] = @(t + 1);
    LDDDiagLog(@"[capture] layout settling %ld/10 screenY=%.1f (prev=%.1f, fresh=%d)",
               (long)(t + 1), onScreen.origin.y,
               prev ? prev.CGRectValue.origin.y : -1, freshRound ? 1 : 0);
    return NO;
}

/// 把当前键盘逐键截成 UIImage 并交给 ThemeManager 打包。
/// hintLayout：触发本次抓取的键盘布局视图（layoutSubviews 里的 self）。
///            iOS 16 系统键盘可能渲染在 kbd 进程里，那里拿不到
///            UIApplication.windows，只扫窗口会永远「找不到键盘」；
///            有触发点给的视图 + 登记表兜底，才算真的能抓到。
/// automatic：开关触发的自动抓取。失败不写「抓取失败」提示，也不弹任何东西，
///            等下一次布局回调再试；手动抓取才把失败原因写到面板。
static BOOL LDDCaptureSystemKeysNow(UIView *hintLayout, BOOL automatic) {
    LDDThemeManager *manager = [LDDThemeManager shared];
    if (automatic) {
        if (!manager.captureEnabled) return NO;
    } else if (![manager hasPendingSystemKeyCapture]) {
        // 别的进程可能已经抓完并写了 captureHandled，这里再看一眼，避免重复抓
        LDDDiagLog(@"[capture] request already handled, skip");
        return YES;
    }

    LDDDiagLog(@"[capture] begin automatic=%d hint=%d", automatic ? 1 : 0, hintLayout ? 1 : 0);

    // 1) 找键盘布局（可能同时存在主键盘 + 候选栏）
    NSMutableArray<UIView *> *layouts = [NSMutableArray array];
    if (hintLayout && hintLayout.window && !hintLayout.hidden) {
        [layouts addObject:hintLayout];
    }
    for (UIView *v in LDDVisibleKeyboardLayouts()) {
        if (![layouts containsObject:v]) [layouts addObject:v];
    }
    // 窗口扫不到时退回登记表：kbd 不是 UIApplication，只有 hook 见过的布局视图
    for (UIView *v in LDDLayoutRegistry().allObjects) {
        if (!v.window || v.hidden || v.alpha <= 0.02) continue;
        if (![layouts containsObject:v]) [layouts addObject:v];
    }
    if (layouts.count == 0) {
        LDDDiagLog(@"[capture] no visible keyboard layout");
        if (!automatic) {
            [manager noteSystemKeyCaptureFailure:
                @"没找到系统键盘。请先把输入法切回「系统英文 / 拼音键盘」再点一次 —— 微信输入法、搜狗这类第三方输入法的键盘不归系统管。"];
        }
        return NO;
    }

    UIView *layout = nil;
    NSArray<UIView *> *viewKeys = nil;
    NSArray<NSDictionary *> *planeKeys = nil;
    NSInteger bestScore = NSIntegerMin;
    for (UIView *cand in layouts) {
        NSArray<UIView *> *ks = LDDCaptureKeysInLayout(cand);
        NSArray<NSDictionary *> *ps = LDDKeyplaneKeyRects(cand);
        // 键数只说明这块布局有没有画完；决定用谁的应该是「谁在最上面」。
        // 26 键切九宫格时两套布局同时挂在窗口里，旧布局的 layoutSubviews 还在回调，
        // 如果按「触发者优先」选中旧布局，就会拿 26 键的 rect 去裁九宫格的画面 ——
        // 文件名是 z，图里却是九宫格的 7，每张还都带着上一行键的底边。
        NSInteger score = MAX((NSInteger)ks.count, (NSInteger)ps.count);
        BOOL top = LDDLayoutIsTopmost(cand);
        if (top) score += 400;
        if (cand.alpha >= 0.98) score += 30;
        if (hintLayout && cand == hintLayout) score += 8;
        if (score > bestScore) {
            bestScore = score;
            layout = cand;
            viewKeys = ks;
            planeKeys = ps;
        }
    }
    if (layout) {
        LDDDiagLog(@"[capture] picked layout=%@ topmost=%d alpha=%.2f views=%lu plane=%lu",
                   NSStringFromClass([layout class]), LDDLayoutIsTopmost(layout) ? 1 : 0,
                   layout.alpha, (unsigned long)viewKeys.count, (unsigned long)planeKeys.count);
    }

    NSInteger total = MAX((NSInteger)viewKeys.count, (NSInteger)planeKeys.count);
    // keyplane 几何一般有 30+ 颗；九宫格只有 9 个数字键 + 功能键，约 13~18 颗。
    // 门槛按「至少 8 颗」放行，避免九宫格被误判成「键盘没画完」而一直重试。
    if (!layout || (planeKeys.count < 8 && viewKeys.count < 12)) {
        LDDDiagLog(@"[capture] too few keys (views=%lu plane=%lu) in %lu layout(s)",
                   (unsigned long)viewKeys.count, (unsigned long)planeKeys.count,
                   (unsigned long)layouts.count);
        if (!automatic) {
            [manager noteSystemKeyCaptureFailure:
                [NSString stringWithFormat:@"只认出 %ld 颗键（视图 %lu / 平面 %lu）。键盘可能还没画完，或当前是第三方输入法；请切回系统键盘、等键盘完全弹出后再试。",
                 (long)total, (unsigned long)viewKeys.count, (unsigned long)planeKeys.count]];
        }
        return NO;
    }

    // 这一页是哪个平面、哪种键盘：抓取结果按 planes/<平面> 分开存，
    // 全键盘抓一次、九宫格抓一次，会自动合并到同一套皮肤。
    NSString *planeName = LDDKeyplaneName(layout);
    NSString *keyboardKind = LDDKeyboardKindForPlane(planeName, planeKeys);

    NSString *appearance = LDDAppearanceForLayout(layout);

    // 自动抓取去重：同一块键盘（同平面 + 同深浅）弹出期间只抓一次。
    // 键盘一弹出 layoutSubviews 会连调很多次，不去重会瞬间刷十几条；
    // 键盘收起后去重表会被清掉，下次弹出重新抓。
    if (automatic && !gLDDForceCaptureOnce &&
        ![manager shouldAutoCapturePlane:planeName appearance:appearance]) {
        LDDDiagLog(@"[capture] auto skip, plane=%@ appearance=%@ captured in this keyboard session",
                   planeName.length ? planeName : keyboardKind, appearance);
        return YES;
    }

    // 键盘还在滑入 / 换高度动画里就先别截，否则整屏截图和 rect 差半颗键。
    // 同一块键盘只留一条等待链：layoutSubviews 会反复触发这里，不挡住的话
    // 几条链最后同时「等到稳定」，一次弹出写出好几条一模一样的记录。
    static __weak UIView *gLDDSettleLayout = nil;
    static NSTimeInterval gLDDSettleAt = 0;
    NSTimeInterval kickNow = [NSDate date].timeIntervalSince1970;
    if (gLDDSettleLayout == layout && kickNow - gLDDSettleAt < 1.0) {
        LDDDiagLog(@"[capture] settle already queued for this layout");
        return NO;
    }
    if (!LDDLayoutHasSettled(layout)) {
        gLDDSettleLayout = layout;
        gLDDSettleAt = kickNow;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.09 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            gLDDSettleLayout = nil;
            LDDCaptureSystemKeysNow(layout, automatic);
        });
        return NO;
    }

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

    // 抓取不正时靠这几行定位：平面矩形和真实键视图差多少、是不是缩放没还原。
    if (items.count >= 3) {
        NSMutableString *gs = [NSMutableString string];
        for (NSUInteger i = 0; i < MIN(items.count, (NSUInteger)4); i++) {
            CGRect r = [(NSValue *)items[i][@"rect"] CGRectValue];
            [gs appendFormat:@"%@(%.1f,%.1f %.1fx%.1f) ", items[i][@"name"] ?: @"?",
             r.origin.x, r.origin.y, r.size.width, r.size.height];
        }
        LDDDiagLog(@"[capture] plane sample: %@", gs);
        NSMutableString *vs = [NSMutableString string];
        for (NSUInteger i = 0; i < MIN(viewKeys.count, (NSUInteger)4); i++) {
            UIView *kv = viewKeys[i];
            CGRect r = [kv convertRect:kv.bounds toView:layout];
            [vs appendFormat:@"%@(%.1f,%.1f %.1fx%.1f) ", LDDKeyName(kv) ?: @"?",
             r.origin.x, r.origin.y, r.size.width, r.size.height];
        }
        LDDDiagLog(@"[capture] view sample: %@", vs);
    }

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
    // 截图根用「键盘外壳」而不是整个窗口：切键盘时窗口里同时躺着两套键盘，
    // 截窗口会拍到正在淡入的新键盘，和当前这层的 rect 对不上。
    UIView *chrome = LDDKeyboardChromeView(layout);
    UIView *snapshotRoot = (chrome && chrome != layout) ? chrome : (layout.window ?: layout);
    UIImage *snapshot = LDDSnapshotOfView(snapshotRoot, scale);
    if (!snapshot && snapshotRoot != (layout.window ?: layout)) {
        snapshotRoot = layout.window ?: layout;
        snapshot = LDDSnapshotOfView(snapshotRoot, scale);
    }
    if (!snapshot && snapshotRoot != layout) snapshot = LDDSnapshotOfView(layout, scale);

    CGRect layoutInRoot = [layout convertRect:layout.bounds toView:snapshotRoot];
    LDDDiagLog(@"[capture] layout=%@ root=%@ layoutInRoot=(%.1f,%.1f %.1fx%.1f) bounds=(%.1fx%.1f)",
               NSStringFromClass([layout class]), NSStringFromClass([snapshotRoot class]),
               layoutInRoot.origin.x, layoutInRoot.origin.y,
               layoutInRoot.size.width, layoutInRoot.size.height,
               layout.bounds.size.width, layout.bounds.size.height);

    // 截图这一瞬万一 keyplane 已经换了页（26 键 <-> 九宫格、切符号页），
    // rect 和画面就不是同一页了。等一帧按新平面重新来，别把两页拼在一起。
    NSString *planeAfter = LDDKeyplaneName(layout);
    if (planeName.length && planeAfter.length && ![planeAfter isEqualToString:planeName]) {
        static NSInteger gLDDPlaneRetry = 0;
        gLDDPlaneRetry += 1;
        LDDDiagLog(@"[capture] plane switched during capture (%@ -> %@), retry %ld",
                   planeName, planeAfter, (long)gLDDPlaneRetry);
        NSInteger tries = gLDDPlaneRetry;
        if (tries > 6) { gLDDPlaneRetry = 0; return NO; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            LDDCaptureSystemKeysNow(layout, automatic);
        });
        return NO;
    }

    NSInteger blankCount = 0;

    // 测量：这张截图里的键盘是不是比 rect 低了/高了一截（滑动动画没等干净）。
    // 有偏移就整片 rect 跟着移，别让每张图都带着上一行的残影。
    CGFloat screenShift = LDDMeasureVerticalShift(snapshot, layout, snapshotRoot, items);
    if (fabs(screenShift) >= 5.0) {
        NSMutableArray<NSDictionary *> *moved = [NSMutableArray arrayWithCapacity:items.count];
        for (NSDictionary *it in items) {
            NSMutableDictionary *m = [it mutableCopy];
            m[@"rect"] = [NSValue valueWithCGRect:
                          CGRectOffset([(NSValue *)it[@"rect"] CGRectValue], 0, screenShift)];
            [moved addObject:m];
        }
        items = moved;
    }

    NSMutableArray<NSDictionary *> *entries = LDDCropItems(items, layout, snapshotRoot, snapshot, scale, &blankCount);
    // 26 键字母键没有真实视图，全靠 keyplane 几何。几何一旦带整体缩放，
    // 33 颗照样能裁出 33 张图（只是每张都是半颗键的切片），用「裁出几张」
    // 根本判断不出来。这里无条件试一次锚点校正（缩放 + 平移），校正后
    // 能裁出的键不比现在少，就用校正结果。
    NSArray<NSDictionary *> *aligned = LDDAlignPlaneItems(items, viewKeys, layout);
    if (aligned) {
        NSInteger blank2 = 0;
        NSMutableArray<NSDictionary *> *entries2 = LDDCropItems(aligned, layout, snapshotRoot,
                                                                snapshot, scale, &blank2);
        // 校正后的边缘键可能被裁掉一两颗（rect 已经贴到键盘边），只要差距在
        // 3 颗以内就采用：几何对了比多两颗垃圾图重要。
        if (entries2.count + 3 >= entries.count) {
            entries = entries2;
            items = [aligned mutableCopy];
            blankCount = blank2;
            LDDDiagLog(@"[capture] using aligned geometry (%lu keys)", (unsigned long)entries.count);
        }
    }

    // 最后一道精修：把同一行/同一列的键对齐（keyplane 每颗带 1~3pt 抖动）。
    // 只在整排键尺寸几乎一致时生效，特殊键不受影响。
    NSArray<NSDictionary *> *normalized = LDDNormalizeKeyGrid(items);
    if (normalized) {
        NSInteger blank3 = 0;
        NSMutableArray<NSDictionary *> *entries3 = LDDCropItems(normalized, layout, snapshotRoot,
                                                                snapshot, scale, &blank3);
        if (entries3.count + 2 >= entries.count) {
            entries = entries3;
            items = [normalized mutableCopy];
            blankCount = blank3;
        }
    }

    // 几何定下来以后，再把每颗键的格子按画面上的真实键帽重新居中（1.0.42）。
    // 前面的对齐解决「整片偏移」，这一步解决「格子和键帽不重合」导致的
    // 上沿压边、左右缝宽窄不一 —— 浅色键盘上就是这么看出来的。
    NSArray<NSDictionary *> *capsAligned = LDDRefineItemsToCaps(items, layout, snapshotRoot, snapshot);
    if (capsAligned != items) {
        NSInteger blank4 = 0;
        NSMutableArray<NSDictionary *> *entries4 = LDDCropItems(capsAligned, layout, snapshotRoot,
                                                                snapshot, scale, &blank4);
        if (entries4.count + 1 >= entries.count) {
            entries = entries4;
            items = [capsAligned mutableCopy];
            blankCount = blank4;
        }
    }

    // 恢复显示
    for (UIView *v in hiddenViews) v.hidden = NO;

    LDDDiagLog(@"[capture] layouts=%lu views=%lu plane=%lu blank=%ld snapshot=%@ entry=%lu",
               (unsigned long)layouts.count, (unsigned long)viewKeys.count,
               (unsigned long)planeKeys.count, (long)blankCount,
               snapshot ? @"yes" : @"no", (unsigned long)entries.count);

    if (entries.count < 6) {
        LDDDiagLog(@"[capture] snapshot produced no keys");
        if (!automatic) {
            [manager noteSystemKeyCaptureFailure:
                [NSString stringWithFormat:@"找到 %lu 颗键，但只截出 %lu 张图（空白 %ld）。多为截图时机太早，请等键盘完全弹出后再点一次。",
                 (unsigned long)items.count, (unsigned long)entries.count, (long)blankCount]];
        }
        return NO;
    }

    // 一页真实键数：26 键全键盘 33~34 颗，九宫格 / 数字页 10~18 颗。
    // 只截出六七颗的，基本都是键帽还没画完、或拿到的是占位布局（手写、
    // Uncased 键盘常见）。残缺页绝不能写进皮肤 —— 它会把已经抓好的整套图
    // 覆盖成这一页的几颗键，表现出来就是「皮肤只换了几颗键」。
    NSInteger minEntries = 10;
    if ([keyboardKind isEqualToString:@"qwerty"] && planeKeys.count >= 20) minEntries = 20;
    if (entries.count < minEntries) {
        LDDDiagLog(@"[capture] reject incomplete page: %lu keys < %ld (plane=%lu kind=%@)",
                   (unsigned long)entries.count, (long)minEntries,
                   (unsigned long)planeKeys.count, keyboardKind);
        if (!automatic) {
            [manager noteSystemKeyCaptureFailure:
                [NSString stringWithFormat:@"这一页只认出 %lu 颗键（应不少于 %ld 颗），多为键盘还没画完或当前是手写 / 第三方键盘。等键盘完全弹出后再抓一次，或在其它输入框再试。",
                 (unsigned long)entries.count, (long)minEntries]];
        }
        return NO;
    }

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
        if (!automatic) {
            [manager noteSystemKeyCaptureFailure:error.localizedDescription ?: @"导出失败，请再试一次"];
        }
        return NO;
    }
    NSString *doneKindLabel = [keyboardKind isEqualToString:@"nine"] ? @"九宫格"
                            : [keyboardKind isEqualToString:@"numbers"] ? @"数字键盘"
                            : [keyboardKind isEqualToString:@"symbols"] ? @"符号键盘"
                            : [keyboardKind isEqualToString:@"emoji"] ? @"表情键盘" : @"全键盘";
    // 卡片模式：把进度推到 100%，并让这次「是」的等待方收到成功回调
    LDDNotifyCaptureDone(YES, (NSInteger)entries.count);
    gLDDForceCaptureOnce = NO;
    LDDShowCaptureSuccessAlert((NSInteger)entries.count, doneKindLabel, appearance);
    LDDDiagLog(@"[capture] done, %lu keys, zip=%@", (unsigned long)entries.count, zip);
    return YES;
}

/// 抓取节奏控制：收到请求后开一个 8 秒窗口，窗口内每 0.5 秒试一次，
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
        // 表情页没有 keyplane（是 CollectionView 网格），别把它当成「键盘还没出来」
        if (LDDEmojiKeyboardVisible()) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                if ([[LDDThemeManager shared] hasPendingSystemKeyCapture] && !gLDDCaptureRunning) {
                    LDDEmojiCaptureStart(NO);
                }
            });
            return;
        }
        NSTimeInterval now = [NSDate date].timeIntervalSince1970;
        if (now >= gLDDCaptureWindowUntil) return;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ LDDCaptureAttempt(@"retry"); });
        return;
    }
    gLDDCaptureRunning = YES;
    // 等键盘弹出的动画结束再截，避免抓到半透明过渡帧
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        @try {
            LDDCaptureSystemKeysNow(nil, NO);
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
///
/// 1.0.29：这条函数会被插件注入到的每一个进程调用（壁纸扩展、healthappd、
/// 各种 XPC 守护进程…）。1.0.28 及以前只要偏好里挂着请求，它们就会各自
/// 开一个 20 秒窗口、每 0.5 秒扫一遍窗口找键盘，几十个进程同时空转，
/// 注销后整机被拖住。现在：本进程没有键盘界面时最多延后探测 3 次
/// （约 4 秒）就彻底放弃，只有真正有键盘的进程才会进入抓取。
static void LDDCaptureKick(NSString *reason) {
    // 完全没有界面的进程（几十个 XPC 守护进程都注入了插件）不必探测：
    // 它们既没有键盘也没有能截图的窗口，只会白等 3 次 × 1.2 秒。
    if (LDDAppWindows().count == 0) return;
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

    if (LDDVisibleKeyboardLayouts().count == 0 && !LDDEmojiKeyboardVisible()) {
        // 探测次数按「每次请求」重置：换一个新的请求戳就从 0 开始数，
        // 否则第一次放弃之后，用户之后再点抓取也永远不会再探测。
        static NSInteger probes = 0;
        static NSTimeInterval probeStamp = 0;
        NSTimeInterval req = [[LDDThemeManager shared] systemKeyCaptureRequestStamp];
        if (req != probeStamp) { probeStamp = req; probes = 0; }
        if (probes >= 3) return;                 // 这个进程里没有键盘，别再等了
        probes += 1;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ LDDCaptureKick(reason); });
        return;
    }

    gLDDCaptureWindowUntil = now + 8.0;
    LDDDiagLog(@"[capture] pending request detected (%@), start retry window", reason ?: @"layout");
    LDDCaptureAttempt(reason);
}

static void LDDCaptureRequested(CFNotificationCenterRef center, void *observer,
                                CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    LDDInvalidatePrefsCache();
    LDDCaptureKick(@"notification");
}

#pragma mark - 自动抓取（开关打开后，键盘一出现就抓）

/// 自动抓取：0.45 秒后截（等键盘弹出动画结束）。
/// 失败时最多再试 2 次 —— layoutSubviews 在键盘停稳后就不再调用，
/// 只靠回调重试会在「第一次截太早」时彻底错过。
static void LDDAutoCapturePerform(UIView *layout, NSInteger attempt) {
    LDDThemeManager *manager = [LDDThemeManager shared];
    if (!manager.captureEnabled) return;
    if (gLDDCaptureRunning) {
        // 上一次还没收尾（截图 + 编码要几百毫秒）。以前这里静默 return，
        // 用户点「是」正好撞上就完全没有日志，看起来像没反应。
        if (attempt == 0) LDDDiagLog(@"[capture] busy, confirmed kick ignored");
        return;
    }

    UIView *target = layout;
    if (!target || !target.window || target.hidden || target.alpha <= 0.05) {
        target = LDDTopmostLayout();
    }
    if (!target) {
        // 以前这里一声不响地重试 12 次（约 4 秒），日志里只剩 user confirmed，
        // 完全看不出是「没找到键盘」。留一行，次数也降下来，不再空转。
        LDDDiagLog(@"[capture] no layout yet (%ld/12), wait", (long)attempt);
        if (attempt < 12) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ LDDAutoCapturePerform(layout, attempt + 1); });
        } else {
            LDDDiagLog(@"[capture] give up: keyboard disappeared (12 tries)");
            LDDNotifyCaptureDone(NO, 0);
        }
        return;
    }

    gLDDCaptureRunning = YES;
    BOOL ok = NO;
    @try {
        ok = LDDCaptureSystemKeysNow(target, YES);
    } @catch (NSException *e) {
        LDDDiagLog(@"[capture] auto exception: %@", e.reason ?: @"?");
    } @finally {
        gLDDCaptureRunning = NO;
    }

    // 键盘刚弹出时，键帽往往还没画完（keyplane 只有几颗占位键），这一轮会
    // 被「残缺页」挡回来。以前只重试 3 次（约 1 秒）就放弃，于是 26 键要等
    // 用户切一次键盘才抓到。现在给足 4 秒左右，26 键 / 九宫格一出现就抓到。
    if (!ok && attempt < 12) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ LDDAutoCapturePerform(target, attempt + 1); });
    } else if (!ok) {
        LDDDiagLog(@"[capture] give up after %ld tries", (long)attempt);
        LDDNotifyCaptureDone(NO, 0);
    }
}

#pragma mark - 表情键盘（CollectionView 网格，1.0.43）

/// 表情页没有 keyplane（不是 UIKeyboardLayoutStar），整页是一块
/// UICollectionView，一格一个表情。所以「抓系统表情包」只能从视图层走：
/// 找到这块网格 → 逐个格子截图 → 自动往下翻页 → 抓完一类切到下一类，
/// 直到所有分类都翻到底。表情图直接用格子自己的渲染（背景透明），
/// 不用整屏截图裁，省得把分类栏、搜索框拼进来。

static UICollectionView *gLDDEmojiCV = nil;
static NSMutableArray<NSDictionary *> *gLDDEmojiOrder = nil;      // 保序
static NSMutableDictionary<NSString *, NSNumber *> *gLDDEmojiSeen = nil;
static NSArray<UIControl *> *gLDDEmojiCats = nil;
static NSInteger gLDDEmojiCatIndex = 0;
static NSInteger gLDDEmojiIdle = 0;
static NSTimeInterval gLDDEmojiDeadline = 0;
static NSString *gLDDEmojiAppearance = nil;
static CGFloat gLDDEmojiScale = 3.0;

/// 这块网格是不是「键盘里的」：往上能找到 UIInputSetHostView 这类键盘容器，
/// 或者它所在的窗口就是键盘窗口。App 自带的 emoji 面板（类名里也带 emoji）
/// 不能被抓成系统表情，靠这一条排除。
static BOOL LDDEmojiHostedByKeyboard(UIView *v) {
    for (UIView *p = v.superview; p; p = p.superview) {
        NSString *cls = NSStringFromClass([p class]).lowercaseString;
        if ([cls rangeOfString:@"inputset"].location != NSNotFound) return YES;
    }
    NSString *w = NSStringFromClass([v.window class]).lowercaseString;
    return [w rangeOfString:@"texteffects"].location != NSNotFound;
}

/// 找表情键盘那块网格：类名带 emoji 的 collection view，落在屏幕下半部分、
/// 尺寸接近键盘（宽 >= 200pt、高 >= 80pt）。键盘还在动画里时也认，
/// 调用方自己等停稳。
static UICollectionView *LDDEmojiCollectionView(void) {
    for (UIWindow *window in LDDAppWindows()) {
        if (!window || window.hidden || window.alpha < 0.05) continue;
        NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:window];
        NSInteger guard = 0;
        while (stack.count && guard++ < 6000) {
            UIView *v = stack.lastObject;
            [stack removeLastObject];
            if (!v || v.hidden || v.alpha <= 0.02) continue;
            if ([v isKindOfClass:[UICollectionView class]]) {
                NSString *cls = NSStringFromClass([v class]).lowercaseString;
                if ([cls rangeOfString:@"emoji"].location != NSNotFound) {
                    CGSize s = v.bounds.size;
                    CGRect r = [v convertRect:v.bounds toView:window];
                    if (s.width >= 200.0 && s.height >= 80.0 &&
                        CGRectGetMaxY(r) > window.bounds.size.height * 0.45 &&
                        r.origin.y > 0 && LDDEmojiHostedByKeyboard(v)) {
                        return (UICollectionView *)v;
                    }
                }
            }
            [stack addObjectsFromArray:v.subviews];
        }
    }
    return nil;
}

static BOOL LDDEmojiKeyboardVisible(void) {
    return LDDEmojiCollectionView() != nil;
}

/// 取格子的表情字符。私有实现里表情文本挂在 cell / 内部 label 上，
/// 名字各版本不一样，这里按「先 KVC、再翻子视图的 text、最后读无障碍标签」试。
static NSString *LDDEmojiTextForCell(UICollectionViewCell *cell) {
    if (!cell) return nil;
    for (NSString *key in @[@"emojiString", @"emoji", @"_emojiString", @"_emoji", @"text"]) {
        @try {
            id v = [cell valueForKey:key];
            if ([v isKindOfClass:[NSString class]] && [(NSString *)v length]) return v;
        } @catch (__unused NSException *e) {}
    }
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:cell];
    NSInteger guard = 0;
    while (stack.count && guard++ < 160) {
        UIView *v = stack.lastObject;
        [stack removeLastObject];
        if ([v isKindOfClass:[UILabel class]]) {
            NSString *t = ((UILabel *)v).text;
            if (t.length) return t;
        }
        @try {
            id t = [v valueForKey:@"text"];
            if ([t isKindOfClass:[NSString class]] && [(NSString *)t length]) return t;
        } @catch (__unused NSException *e) {}
        [stack addObjectsFromArray:v.subviews];
    }
    NSString *a = cell.accessibilityLabel;
    if (a.length && a.length <= 12) return a;
    return nil;
}

/// 表情字符 → 文件名：表情本身不能当文件名（组合表情还带 ZWJ），
/// 这里按码点拼成 emoji-1F600 / emoji-1F468-200D-1F469-200D-1F467。
static NSString *LDDEmojiFileName(NSString *text) {
    if (!text.length) return @"emoji";
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSUInteger i = 0;
    while (i < text.length) {
        unichar c = [text characterAtIndex:i];
        uint32_t cp = c;
        NSUInteger step = 1;
        if (CFStringIsSurrogateHighCharacter(c) && i + 1 < text.length) {
            unichar lo = [text characterAtIndex:i + 1];
            if (CFStringIsSurrogateLowCharacter(lo)) {
                cp = CFStringGetLongCharacterForSurrogatePair(c, lo);
                step = 2;
            }
        }
        [parts addObject:[NSString stringWithFormat:@"%X", cp]];
        i += step;
    }
    return [@"emoji-" stringByAppendingString:[parts componentsJoinedByString:@"-"]];
}

/// 分类栏上的按钮。表情键盘底部那排「笑脸 / 动物 / 食物…」是 UIControl，
/// 类名带 category；找不到就只抓当前这一类的全部表情（也不会漏当前类）。
static NSArray<UIControl *> *LDDEmojiCategoryControls(UICollectionView *cv) {
    UIView *container = cv.superview;
    for (NSInteger depth = 0; depth < 4 && container; depth++, container = container.superview) {
        NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:container];
        NSInteger guard = 0;
        while (stack.count && guard++ < 900) {
            UIView *v = stack.lastObject;
            [stack removeLastObject];
            if (v == cv) continue;                 // 网格自己不算
            NSString *cls = NSStringFromClass([v class]).lowercaseString;
            if ([cls rangeOfString:@"category"].location != NSNotFound) {
                NSMutableArray<UIControl *> *out = [NSMutableArray array];
                NSMutableArray<UIView *> *s2 = [NSMutableArray arrayWithObject:v];
                NSInteger g2 = 0;
                while (s2.count && g2++ < 400) {
                    UIView *b = s2.lastObject;
                    [s2 removeLastObject];
                    if ([b isKindOfClass:[UIControl class]]) { [out addObject:(UIControl *)b]; continue; }
                    [s2 addObjectsFromArray:b.subviews];
                }
                if (out.count >= 2 && out.count <= 14) return out;
            }
            [stack addObjectsFromArray:v.subviews];
        }
    }
    return nil;
}

static void LDDEmojiUpdateProgress(void) {
    if (!gLDDCardView) return;
    CGFloat within = 0;
    UICollectionView *cv = gLDDEmojiCV;
    if (cv) {
        CGFloat span = cv.contentSize.height - cv.bounds.size.height;
        if (span > 1.0) within = (cv.contentOffset.y + cv.adjustedContentInset.top) / span;
        within = MAX(0.0, MIN(1.0, within));
    }
    CGFloat cats = gLDDEmojiCats.count > 0 ? (CGFloat)gLDDEmojiCats.count : 1.0;
    CGFloat p = (gLDDEmojiCatIndex + within) / cats;
    p = MAX(0.03, MIN(0.97, p));
    [(LDDCaptureCard *)gLDDCardView updateProgress:p
                                            detail:[NSString stringWithFormat:@"已抓 %lu 个表情（第 %ld/%ld 类）",
                                                    (unsigned long)gLDDEmojiOrder.count,
                                                    (long)(gLDDEmojiCatIndex + 1), (long)cats]];
}

/// 抓一屏里可见的格子；返回这一屏新增了几个。
/// 表情格子很小，用 layer render 就够：drawViewHierarchy 每格都要等一次
/// 屏幕更新，一页三十格要等半秒，整套一千多个表情要一分多钟。
/// 这里只渲染格子自己，背景透明、尺寸就是格子尺寸。
static UIImage *LDDEmojiSnapshotOfCell(UICollectionViewCell *cell, CGFloat scale) {
    if (!cell || cell.bounds.size.width < 2 || cell.bounds.size.height < 2) return nil;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = scale > 0 ? scale : 3.0;
    fmt.opaque = NO;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:cell.bounds.size format:fmt];
    UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        @try { [cell.layer renderInContext:ctx.CGContext]; } @catch (__unused NSException *e) {}
    }];
    return LDDImageHasContent(img) ? img : nil;
}

static NSInteger LDDEmojiCaptureVisibleCells(void) {
    UICollectionView *cv = gLDDEmojiCV;
    if (!cv) return 0;
    NSInteger added = 0;
    for (UICollectionViewCell *cell in [cv visibleCells]) {
        if (![cell isKindOfClass:[UICollectionViewCell class]]) continue;
        NSString *text = LDDEmojiTextForCell(cell);
        // 取不到表情字符时用「分类 + indexPath」当身份：翻页回来还是同一格，
        // 不会重复；也不会因为取不到字符就整页都抓不到（那样一个都存不下来）。
        NSIndexPath *ip = [cv indexPathForCell:cell];
        NSString *key = text.length
            ? [NSString stringWithFormat:@"t:%@", text]
            : [NSString stringWithFormat:@"c:%ld.%ld.%ld", (long)gLDDEmojiCatIndex,
               (long)ip.section, (long)ip.item];
        if (gLDDEmojiSeen[key]) continue;
        UIImage *img = LDDEmojiSnapshotOfCell(cell, gLDDEmojiScale);
        if (!img) continue;
        CGSize pt = cell.bounds.size;
        NSString *name = text.length ? text : [NSString stringWithFormat:@"emoji-%ld-%ld", (long)ip.section, (long)ip.item];
        NSString *file = text.length ? LDDEmojiFileName(text)
                                     : [NSString stringWithFormat:@"emoji-c%ld-%ld-%ld", (long)gLDDEmojiCatIndex, (long)ip.section, (long)ip.item];
        [gLDDEmojiOrder addObject:@{
            @"image": img,
            @"name": name,
            @"label": name,
            @"file": file,
            @"rect": [NSValue valueWithCGRect:CGRectMake(0, 0, pt.width, pt.height)],
        }];
        gLDDEmojiSeen[key] = @1;
        added++;
    }
    return added;
}

static void LDDEmojiCaptureStep(void);

static void LDDEmojiCaptureFinish(BOOL ok) {
    UICollectionView *cv = gLDDEmojiCV;
    @try {
        if (cv) [cv setContentOffset:CGPointMake(cv.contentOffset.x, -cv.adjustedContentInset.top) animated:NO];
    } @catch (__unused NSException *e) {}

    NSArray<NSDictionary *> *entries = [gLDDEmojiOrder copy] ?: @[];
    NSString *appearance = gLDDEmojiAppearance ?: @"light";
    CGFloat scale = gLDDEmojiScale > 0 ? gLDDEmojiScale : 3.0;
    CGSize kbSize = cv ? cv.bounds.size : CGSizeMake(430.0, 260.0);

    gLDDEmojiCV = nil;
    gLDDEmojiOrder = nil;
    gLDDEmojiSeen = nil;
    gLDDEmojiCats = nil;
    gLDDEmojiCatIndex = 0;
    gLDDEmojiIdle = 0;
    gLDDEmojiAppearance = nil;

    if (!ok || entries.count == 0) {
        gLDDCaptureRunning = NO;
        LDDDiagLog(@"[capture] emoji: nothing captured");
        LDDNotifyCaptureDone(NO, 0);
        return;
    }

    NSError *err = nil;
    NSString *zip = [[LDDThemeManager shared] exportSystemKeyCapture:entries
                                                        keyboardSize:kbSize
                                                            appearance:appearance
                                                                 scale:scale
                                                             planeName:@"Emoji-Keyboard"
                                                          keyboardKind:@"emoji"
                                                                 error:&err];
    gLDDCaptureRunning = NO;
    if (zip.length == 0) {
        LDDDiagLog(@"[capture] emoji export failed: %@", err.localizedDescription ?: @"unknown");
        LDDNotifyCaptureDone(NO, 0);
        return;
    }
    gLDDForceCaptureOnce = NO;
    LDDNotifyCaptureDone(YES, (NSInteger)entries.count);
    LDDDiagLog(@"[capture] emoji done, %lu emoji, zip=%@", (unsigned long)entries.count, zip);
}

/// 抓完一类：切下一个分类按钮，再从顶部翻一遍。
static void LDDEmojiNextCategory(void) {
    gLDDEmojiCatIndex += 1;
    if (gLDDEmojiCatIndex >= (NSInteger)gLDDEmojiCats.count) {
        LDDDiagLog(@"[capture] emoji: all categories done (%lu)", (unsigned long)gLDDEmojiOrder.count);
        LDDEmojiCaptureFinish(YES);
        return;
    }
    UICollectionView *cv = gLDDEmojiCV;
    UIControl *c = gLDDEmojiCats[(NSUInteger)gLDDEmojiCatIndex];
    @try {
        if (cv) [cv setContentOffset:CGPointMake(cv.contentOffset.x, -cv.adjustedContentInset.top) animated:NO];
        [c sendActionsForControlEvents:UIControlEventTouchUpInside];
    } @catch (__unused NSException *e) {}
    gLDDEmojiIdle = 0;
    LDDDiagLog(@"[capture] emoji: switch category %ld/%lu",
               (long)(gLDDEmojiCatIndex + 1), (unsigned long)gLDDEmojiCats.count);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ LDDEmojiCaptureStep(); });
}

static void LDDEmojiCaptureStepBody(void) {
    UICollectionView *cv = gLDDEmojiCV;
    if (!cv || !cv.window || !gLDDEmojiOrder) {
        LDDDiagLog(@"[capture] emoji: grid gone");
        LDDEmojiCaptureFinish(NO);
        return;
    }
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    if (now > gLDDEmojiDeadline) {
        LDDDiagLog(@"[capture] emoji: 180s deadline, keep %lu", (unsigned long)gLDDEmojiOrder.count);
        LDDEmojiCaptureFinish(YES);
        return;
    }

    NSInteger added = LDDEmojiCaptureVisibleCells();
    gLDDEmojiIdle = added > 0 ? 0 : gLDDEmojiIdle + 1;
    LDDEmojiUpdateProgress();

    CGFloat top = -cv.adjustedContentInset.top;
    CGFloat pageH = cv.bounds.size.height - cv.adjustedContentInset.top - cv.adjustedContentInset.bottom;
    CGFloat step = MAX(pageH - 8.0, 60.0);
    CGFloat maxY = cv.contentSize.height - cv.bounds.size.height + cv.adjustedContentInset.bottom;
    if (maxY < top) maxY = top;
    CGFloat y = cv.contentOffset.y;

    if (y + step <= maxY + 1.0) {
        @try { [cv setContentOffset:CGPointMake(cv.contentOffset.x, MIN(y + step, maxY)) animated:NO]; }
        @catch (__unused NSException *e) {}
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.13 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ LDDEmojiCaptureStep(); });
        return;
    }

    // 到底了。连着一屏都没新增，说明这一类真的翻完了
    if (added == 0 || gLDDEmojiIdle >= 1) {
        LDDEmojiNextCategory();
        return;
    }
    // 最后一屏刚抓完，再走一轮把底部半屏补齐
    @try { [cv setContentOffset:CGPointMake(cv.contentOffset.x, maxY) animated:NO]; }
    @catch (__unused NSException *e) {}
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.13 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ LDDEmojiCaptureStep(); });
}

/// 步进壳：任何一步抛异常都要把 gLDDCaptureRunning 放掉，
/// 否则键盘一收、日志就此卡住，之后再点抓取全被「busy」挡掉。
static void LDDEmojiCaptureStep(void) {
    @try {
        LDDEmojiCaptureStepBody();
    } @catch (NSException *e) {
        LDDDiagLog(@"[capture] emoji exception: %@", e.reason ?: @"?");
        LDDEmojiCaptureFinish(NO);
    }
}

static void LDDEmojiCaptureStart(BOOL automatic) {
    if (gLDDCaptureRunning) {
        LDDDiagLog(@"[capture] emoji: busy, ignored");
        return;
    }
    UICollectionView *cv = LDDEmojiCollectionView();
    if (!cv) {
        LDDDiagLog(@"[capture] emoji: no grid");
        if (!automatic) LDDNotifyCaptureDone(NO, 0);
        return;
    }
    gLDDCaptureRunning = YES;
    gLDDEmojiCV = cv;
    gLDDEmojiOrder = [NSMutableArray array];
    gLDDEmojiSeen = [NSMutableDictionary dictionary];
    gLDDEmojiAppearance = LDDAppearanceForLayout(cv);
    CGFloat sc = cv.window.screen.scale;
    gLDDEmojiScale = sc > 0 ? sc : 3.0;
    gLDDEmojiCats = LDDEmojiCategoryControls(cv) ?: @[];
    gLDDEmojiCatIndex = 0;
    gLDDEmojiIdle = 0;
    gLDDEmojiDeadline = [NSDate date].timeIntervalSince1970 + 180.0;
    @try { [cv setContentOffset:CGPointMake(cv.contentOffset.x, -cv.adjustedContentInset.top) animated:NO]; }
    @catch (__unused NSException *e) {}
    LDDDiagLog(@"[capture] emoji: start grid=%@ cats=%lu size=%.0fx%.0f scroll=%.0f",
               NSStringFromClass([cv class]), (unsigned long)gLDDEmojiCats.count,
               cv.bounds.size.width, cv.bounds.size.height, cv.contentSize.height);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.22 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ LDDEmojiCaptureStep(); });
}

#pragma mark - 系统表情包（1.0.44，字体渲染）

/// 卡片式进度。渲染在 LDDThemeManager 的后台队列里跑，这里只负责把
/// 每一批的进度写到卡片上 —— 和抓键盘的卡片是同一个，用户不用学新界面。
static void LDDEmojiPackStart(BOOL automatic) {
    static BOOL running = NO;
    if (running) {
        LDDDiagLog(@"[capture] emoji pack already running");
        return;
    }
    running = YES;
    LDDDiagLog(@"[capture] emoji pack start (automatic=%d)", automatic ? 1 : 0);
    LDDCardShowProgressLong(@"正在生成系统表情…");

    [[LDDThemeManager shared] generateEmojiPackWithProgress:^(CGFloat progress, NSInteger done, NSInteger total) {
        LDDCaptureCard *card = (LDDCaptureCard *)gLDDCardView;
        if (!card) return;
        [card updateProgress:progress
                      detail:[NSString stringWithFormat:@"正在生成系统表情… %ld/%ld", (long)done, (long)total]];
    } completion:^(NSString *zip, NSInteger count, NSString *errorText) {
        running = NO;
        if (zip.length) {
            LDDDiagLog(@"[capture] emoji pack done, %ld, zip=%@", (long)count, zip);
            LDDCardShowSuccess([NSString stringWithFormat:@"系统表情 · 整套\n共 %ld 个表情，已保存到「抓取记录」。", (long)count], ^{
                LDDDiagLog(@"[capture] emoji pack success confirmed");
            });
        } else {
            LDDDiagLog(@"[capture] emoji pack failed: %@", errorText ?: @"?");
            LDDCardShowFailure(errorText.length ? errorText : @"生成失败，请再试一次");
        }
    }];
}

/// 表情包的询问。和抓键盘不同，这一步跟当前是哪种键盘、哪家输入法都无关，
/// 所以文案里要写清楚「不用切键盘」。
static void LDDAutoCaptureAskEmojiPack(void) {
    LDDThemeManager *manager = [LDDThemeManager shared];
    NSString *detail = @"系统表情 · 整套\n直接从系统字体生成，与当前输入法无关，约 10 秒。\n生成后可在「抓取记录」里查看。";

    // 没有 App 界面（kbd 这类进程）画不了卡片，直接生成
    if (!LDDCardEnsure()) {
        LDDDiagLog(@"[capture] emoji pack: no card window, start directly");
        LDDEmojiPackStart(YES);
        return;
    }

    LDDCardShowAsk(detail, ^{
        LDDDiagLog(@"[capture] emoji pack confirmed");
        LDDEmojiPackStart(YES);
    }, ^{
        // 点「否」顺便把开关关掉：否则以后每次弹键盘都问一遍，很快就烦了。
        // 想再抓，在面板里把「抓系统表情包」重新打开即可。
        LDDDiagLog(@"[capture] emoji pack declined, switch off");
        manager.emojiPackEnabled = NO;
        LDDCardHide();
    });
    LDDDiagLog(@"[capture] emoji pack ask shown");
}

#pragma mark - 抓取前询问（是 / 否）

/// 键盘一出现先问一句：「抓这块吗？」
/// 点「是」才真正截屏 —— 抓的一定是用户眼前正在看的那一块。
/// 卡片是独立窗口画的，不 present 任何控制器，键盘全程留在屏幕上。
static __weak UIView *gLDDAskLayout = nil;
static NSString *gLDDAskSig = nil;
static NSMutableSet<NSString *> *gLDDAskAsked = nil;
static __weak UIView *gLDDAskWaitLayout = nil;
static NSTimeInterval gLDDAskWaitAt = 0;
static NSInteger gLDDAskWaitTries = 0;

static void LDDResetAskSession(void) {
    gLDDAskAsked = nil;
    gLDDAskSig = nil;
    gLDDAskLayout = nil;
    gLDDAskWaitLayout = nil;
    gLDDAskWaitTries = 0;
    gLDDForceCaptureOnce = NO;
    LDDCardHide();
}

static BOOL LDDAskAlreadyAsked(NSString *sig) {
    if (!sig.length) return NO;
    if (!gLDDAskAsked) gLDDAskAsked = [NSMutableSet set];
    return [gLDDAskAsked containsObject:sig];
}

/// 表情键盘的询问。文案必须说清「会自动翻页、要几十秒」，
/// 否则用户点完「是」以为没反应。
static void LDDAutoCaptureAskEmoji(void) {
    LDDThemeManager *manager = [LDDThemeManager shared];
    if (!manager.captureEnabled) return;
    UICollectionView *cv = LDDEmojiCollectionView();
    if (!cv) return;
    // 网格刚挂上去时 contentSize 还是 0，这时问「要不要抓」会抓到半页，等它铺开
    static NSInteger settleTries = 0;
    if (!cv.window || cv.contentSize.height < cv.bounds.size.height) {
        if (settleTries < 10) {
            settleTries += 1;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ LDDAutoCaptureAskEmoji(); });
        }
        return;
    }
    settleTries = 0;
    NSString *appearance = LDDAppearanceForLayout(cv);
    NSString *sig = [NSString stringWithFormat:@"emoji|%@", appearance];
    if (LDDAskAlreadyAsked(sig)) return;
    if (![manager shouldAutoCapturePlane:@"emoji" appearance:appearance]) {
        LDDDiagLog(@"[capture] emoji ask skip, already captured");
        [gLDDAskAsked addObject:sig];
        return;
    }
    NSString *appearanceLabel = [appearance isEqualToString:@"dark"] ? @"深色" : @"浅色";
    NSInteger cats = (NSInteger)[LDDEmojiCategoryControls(cv) count];
    NSString *detail = [NSString stringWithFormat:
        @"表情键盘 · %@%@\n自动翻页抓全套，约 30~60 秒，键盘请不要收起。\n只生成 ZIP 记录，不会更换当前皮肤。",
        appearanceLabel, cats > 1 ? [NSString stringWithFormat:@" · %ld 类", (long)cats] : @""];

    // 没有 App 界面（kbd 这类进程）就画不了卡片：退化为直接抓
    if (!LDDCardEnsure()) {
        LDDDiagLog(@"[capture] emoji: no card window, capture directly");
        [gLDDAskAsked addObject:sig];
        gLDDForceCaptureOnce = YES;
        LDDEmojiCaptureStart(YES);
        return;
    }

    gLDDAskSig = sig;
    [gLDDAskAsked addObject:sig];
    LDDCardShowAsk(detail, ^{
        LDDDiagLog(@"[capture] emoji confirmed");
        LDDCardShowProgressLong(@"正在翻页抓取表情…");
        gLDDForceCaptureOnce = YES;
        gLDDCaptureDoneBlock = ^(BOOL ok, NSInteger count) {
            if (ok) {
                LDDCardShowSuccess([NSString stringWithFormat:@"表情键盘 · %@\n共 %ld 个表情，已保存到「抓取记录」。",
                                    appearanceLabel, (long)count], ^{
                    LDDDiagLog(@"[capture] emoji success card confirmed");
                });
            } else {
                LDDCardShowFailure(@"没找到表情键盘，或者表情键盘已经收起。\n让表情键盘留在屏幕上，再点一次「抓取当前键盘」。");
            }
        };
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{ LDDEmojiCaptureStart(YES); });
    }, ^{
        [[LDDThemeManager shared] noteAutoCapturePlane:@"emoji" appearance:appearance];
        LDDDiagLog(@"[capture] emoji skipped by user");
        LDDCardHide();
    });
    LDDDiagLog(@"[capture] emoji ask shown (%@) cats=%ld", sig, (long)cats);
}

/// 点「是」之后真正开抓。抓取本身有 12 次重试（约 4 秒），这里只负责在
/// 上一次抓取还没收尾、或键盘正在重建时等一下再进。
static void LDDConfirmedCaptureRun(UIView *fallback, NSInteger attempt) {
    if (![LDDThemeManager shared].captureEnabled) {
        LDDNotifyCaptureDone(NO, 0);
        return;
    }
    if (gLDDCaptureRunning) {
        if (attempt < 40) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                LDDConfirmedCaptureRun(fallback, attempt + 1);
            });
        } else {
            LDDNotifyCaptureDone(NO, 0);
        }
        return;
    }
    UIView *target = LDDTopmostLayout();
    if (!target) target = fallback;
    if (!target || !target.window || target.hidden) {
        if (attempt < 20) {
            if (gLDDCardView) [(LDDCaptureCard *)gLDDCardView updateProgress:0.35 detail:@"等键盘重新出现…"];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                LDDConfirmedCaptureRun(fallback, attempt + 1);
            });
        } else {
            LDDNotifyCaptureDone(NO, 0);
        }
        return;
    }
    LDDAutoCapturePerform(target, 0);
}

static void LDDAutoCaptureAsk(UIView *layout) {
    LDDThemeManager *manager = [LDDThemeManager shared];

    // 表情包不再在键盘弹出时询问：它跟当前键盘、输入法都无关，打开面板里的
    // 开关就已经在 Preferences 里生成完了。留着这个询问只会在每次弹键盘时
    // 冒出一张卡（而且是在「抓键盘」开关关着的时候也会弹），非常吵。

    if (!manager.captureEnabled) return;

    // 表情页没有 keyplane，是一块 CollectionView：走单独的一条链路。
    // 放在最前面判，避免表情页里残留的旧布局把询问带偏。
    if (LDDEmojiKeyboardVisible()) {
        LDDAutoCaptureAskEmoji();
        return;
    }

    // 有些入口（键盘外观变化 / 状态切换）拿不到具体布局，这里自己找一块：
    // 优先「最上层」的那块，和真正抓取时的选择保持一致。
    UIView *target = layout;
    if (!target || !target.window || target.hidden || target.alpha <= 0.05) {
        target = LDDTopmostLayout();
    }
    if (!target || !target.window || target.hidden || target.alpha <= 0.05) return;

    // 键盘还在滑入 / 换高度动画里：这时读到的深浅色、键数都可能是上一帧的。
    // 先等它停稳再问，免得文案写错、甚至因为深浅色不同连问两次。
    if (!LDDLayoutHasSettled(target)) {
        NSTimeInterval t = [NSDate date].timeIntervalSince1970;
        if (gLDDAskWaitLayout == target && t - gLDDAskWaitAt < 0.5) return;   // 已排过一条链
        if (gLDDAskWaitTries >= 8) {
            gLDDAskWaitTries = 0;
            LDDDiagLog(@"[capture] ask: layout still moving, ask anyway");
        } else {
            gLDDAskWaitTries += 1;
            gLDDAskWaitLayout = target;
            gLDDAskWaitAt = t;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.09 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ LDDAutoCaptureAsk(target); });
            return;
        }
    } else {
        gLDDAskWaitTries = 0;
        gLDDAskWaitLayout = nil;
    }

    NSString *plane = LDDKeyplaneName(target);
    NSArray<NSDictionary *> *ps = LDDKeyplaneKeyRects(target);

    // 第三方输入法（微信键盘实测 plane=0、views=2）在系统里只留一个空壳布局，
    // 等多久都不会长出键来。1.0.43 在这里照样弹「全键盘 · 0 个键」，点「是」
    // 再空转 12 次才放弃 —— 用户看到的是一堆没用的弹窗和失败卡片。
    // 先等 0.65 秒复查一次（原生键盘刚弹出时也可能短暂为 0），确认还是空就安静跳过。
    if (ps.count < 4) {
        static NSTimeInterval emptyAt = 0;
        static __weak UIView *emptyLayout = nil;
        NSTimeInterval emptyNow = [NSDate date].timeIntervalSince1970;
        if (emptyLayout != target || emptyNow - emptyAt > 3.0) {
            emptyLayout = target;
            emptyAt = emptyNow;
            __weak UIView *weakTarget = target;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.65 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                UIView *t = weakTarget;
                if (t) LDDAutoCaptureAsk(t);
            });
            return;
        }
        if (emptyNow - emptyAt >= 0.5) {
            NSString *appearanceNow = LDDAppearanceForLayout(target) ?: @"light";
            NSString *emptySig = [NSString stringWithFormat:@"nokeyplane|%@", appearanceNow];
            if (!LDDAskAlreadyAsked(emptySig)) {
                [gLDDAskAsked addObject:emptySig];
                LDDDiagLog(@"[capture] skip: no keyplane (third-party keyboard?), views=%lu plane=%@",
                           (unsigned long)ps.count, plane.length ? plane : @"-");
            }
            emptyLayout = nil;
            return;
        }
        return;
    }

    NSString *kind = LDDKeyboardKindForPlane(plane, ps);
    NSString *appearance = LDDAppearanceForLayout(target);
    NSString *sig = [NSString stringWithFormat:@"%@|%@", plane ?: kind ?: @"", appearance];

    // 这个键盘本次弹出已经问过了：静默返回（日志里也不再刷屏）
    if (LDDAskAlreadyAsked(sig)) return;

    if (![manager shouldAutoCapturePlane:plane appearance:appearance]) {
        LDDDiagLog(@"[capture] ask skip, already captured (%@)", sig);
        [gLDDAskAsked addObject:sig];
        return;
    }

    NSString *kindLabel = [kind isEqualToString:@"nine"] ? @"九宫格"
                        : [kind isEqualToString:@"numbers"] ? @"数字键盘"
                        : [kind isEqualToString:@"symbols"] ? @"符号键盘"
                        : [kind isEqualToString:@"emoji"] ? @"表情键盘" : @"全键盘";
    NSString *detail = [NSString stringWithFormat:@"%@ · %@%@\n只生成 ZIP 记录，不会更换当前皮肤。",
                        kindLabel, [appearance isEqualToString:@"dark"] ? @"深色" : @"浅色",
                        ps.count >= 6 ? [NSString stringWithFormat:@" · %lu 个键", (unsigned long)ps.count] : @""];

    // 没有 App 界面（kbd 这类进程）就画不了卡片：退化为直接抓
    if (!LDDCardEnsure()) {
        LDDDiagLog(@"[capture] no card window, capture directly");
        [gLDDAskAsked addObject:sig];
        gLDDForceCaptureOnce = YES;
        LDDAutoCapturePerform(target, 0);
        return;
    }

    gLDDAskLayout = target;
    gLDDAskSig = sig;
    [gLDDAskAsked addObject:sig];

    __weak UIView *weakTarget = target;
    LDDCardShowAsk(detail, ^{
        LDDDiagLog(@"[capture] user confirmed, keyboard stays on screen");
        LDDCardShowProgress(@"正在截取每一颗按键…");
        gLDDForceCaptureOnce = YES;
        gLDDCaptureDoneBlock = ^(BOOL ok, NSInteger count) {
            if (ok) {
                NSString *d = [NSString stringWithFormat:@"%@ · %@\n共 %ld 个按键，已保存到「抓取记录」。",
                               kindLabel, [appearance isEqualToString:@"dark"] ? @"深色" : @"浅色",
                               (long)count];
                LDDCardShowSuccess(d, ^{
                    LDDDiagLog(@"[capture] success card confirmed");
                });
            } else {
                LDDCardShowFailure(@"键盘还没画完，或者已经收起。\n让键盘留在屏幕上，再点一次「抓取当前键盘」。");
            }
        };
        UIView *t = weakTarget;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            LDDConfirmedCaptureRun(t, 0);
        });
    }, ^{
        [[LDDThemeManager shared] noteAutoCapturePlane:(plane ?: @"") appearance:appearance];
        LDDDiagLog(@"[capture] user skipped");
        LDDCardHide();
    });
    LDDDiagLog(@"[capture] ask shown (%@ %@) keys=%lu", kindLabel, appearance, (unsigned long)ps.count);
}

/// 键盘布局每次 layoutSubviews / 键盘出现时调用。
/// 开关关着时只读一次最新的开关值就返回，开销可以忽略。
static void LDDAutoCaptureKick(UIView *layout, NSString *reason) {
    // 1.0.49：先限频，再碰偏好。
    // 以前顺序是「读 captureEnabled（读盘）→ 读 emojiPackEnabled（读盘）→
    // hasEmojiPackCapture（读整份抓取记录）→ 最后才限频」，而键盘每来一次
    // layoutSubviews 就调一次这个函数，等于每帧好几次磁盘 I/O —— 这是
    // 用户反馈「打字卡顿」的最大单项。现在 1.2 秒内只探一次。
    static NSTimeInterval lastProbe = 0;
    static NSTimeInterval lastOffLog = 0;
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    if (now - lastProbe < 1.2) return;
    lastProbe = now;

    LDDThemeManager *manager = [LDDThemeManager shared];
    BOOL captureOn = manager.captureEnabled;
    // 表情包是独立开关：抓键盘关着也能单独来一次（表情不走键盘视图）
    BOOL emojiOn = !captureOn && manager.emojiPackEnabled && ![manager hasEmojiPackCapture];
    if (!captureOn && !emojiOn) {
        // 关着的时候也留一行：下次日志里能直接看出「是开关关着」，
        // 而不是「开了却没反应」。10 秒最多一行，不刷屏。
        if (now - lastOffLog > 10.0) {
            lastOffLog = now;
            LDDDiagLog(@"[capture] auto off (switch disabled), skip %@", reason ?: @"?");
        }
        return;
    }
    if (reason) LDDDiagLog(@"[capture] auto armed (%@)", reason);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.26 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{ LDDAutoCaptureAsk(layout); });
}

static void LDDPreferencesChanged(CFNotificationCenterRef center, void *observer,
                                  CFStringRef name, const void *object, CFDictionaryRef userInfo) {    gLDDApplyVersion += 1;
    @try {
        LDDThemeManager *m = [LDDThemeManager shared];
        LDDDiagLog(@"[global] prefs notify: enabled=%d border=%d(%@ %.1f) radius=%d(%.1f) glow=%d(%.1f) anim=%d(%.1f) cand=%d(%@)",
                   m.enabled, m.keyBorderEnabled, m.keyBorderColorHex ?: @"", m.keyBorderWidth,
                   m.keyRadiusEnabled, m.keyRadius, m.keyGlowEnabled, m.keyGlowRange,
                   m.keyAnimEnabled, m.keyAnimStrength, m.candidateColorEnabled, m.candidateColorHex ?: @"");
    } @catch (__unused NSException *e) {}
    LDDInvalidatePrefsCache();
    LDDMysRefreshState();
    dispatch_async(dispatch_get_main_queue(), ^{
        [[LDDThemeManager shared] reloadThemes];
        LDDRefreshKeyboards(YES);
    });
}

/// 用户刚把「抓取系统键盘」开关打开：当前这块键盘可能早就显示着、不会再调
/// layoutSubviews，这里主动抓一次，做到「打开开关就抓当前这块」。
static void LDDCaptureEnableChanged(CFNotificationCenterRef center, void *observer,
                                    CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    LDDInvalidatePrefsCache();
    dispatch_async(dispatch_get_main_queue(), ^{
        LDDThemeManager *m = [LDDThemeManager shared];
        if (!m.captureEnabled) return;
        NSArray<UIView *> *vis = LDDVisibleKeyboardLayouts();
        // 开关是全局偏好，所有注入进程都会收到这条通知。没有键盘的进程
        // 直接安静退出 —— 以前每个守护进程都写一行 "visible layouts=0"，
        // 一份日志里六十多行全是这句话。
        if (vis.count == 0) return;
        LDDDiagLog(@"[capture] switch on -> kick, visible layouts=%lu", (unsigned long)vis.count);
        LDDAutoCaptureKick(vis.firstObject, @"switch-on");
    });
}

#pragma mark - Hooks

static BOOL gLDDLoggedKeyHook = NO;
static BOOL gLDDLoggedLayoutDump = NO;

/// 1.0.73：当前进程是否可能是键盘进程 / 第三方输入法扩展。
/// 1.0.74：精确匹配微信输入法键盘扩展 wxkb_plugin / com.tencent.wetype.keyboard
/// 等；以前用 "input"/"ime" 做子串会把普通 App（如 com.apple.mobiletimer）
/// 误判成键盘进程，每个子视图插入都触发扫描。
static BOOL LDDProcessMayHaveCustomKeyboard(void) {
    static int cached = -1;
    if (cached < 0) {
        char p[1024] = {0};
        uint32_t sz = sizeof(p);
        _NSGetExecutablePath(p, &sz);
        NSString *bid = ([NSBundle mainBundle].bundleIdentifier ?: @"").lowercaseString;
        NSString *proc = ([NSProcessInfo processInfo].processName ?: @"").lowercaseString;
        NSString *exe = [[NSString stringWithUTF8String:p] ?: @"" lowercaseString];
        NSString *all = [NSString stringWithFormat:@"%@|%@|%@", bid, proc, exe];
        cached = ([all rangeOfString:@"keyboard"].location != NSNotFound ||
                  [all rangeOfString:@"wetype"].location != NSNotFound ||
                  [all rangeOfString:@"wxkb"].location != NSNotFound ||
                  [all rangeOfString:@"/kbd"].location != NSNotFound ||
                  [all rangeOfString:@"sogou"].location != NSNotFound ||
                  [all rangeOfString:@"inputmethod"].location != NSNotFound ||
                  [all rangeOfString:@"iflytek"].location != NSNotFound ||
                  [all rangeOfString:@"baidu.input"].location != NSNotFound) ? 1 : 0;
    }
    return cached == 1;
}

/// 1.0.68：窗口实例登记。kbd 进程里 UIApplication.windows 是 0，
// 靠这里兜住所有 UIWindow，刷新时才能从窗口树里扫到键盘布局/候选栏。
/// 1.0.73：候选字上色钩子。
/// 参考插件通过 UILabel 的 setText:/setAttributedText:/setTextColor: 捕获候选词刷新，
/// 这里做同样的事：微信输入法等三方键盘的候选词也是 UILabel，更新时立即上色，
/// 不再依赖系统专属的 UIKeyboardCandidateView 类名。
%hook UILabel
- (void)setText:(NSString *)text {
    %orig;
    if (gLDDInCandidateApply) return;
    LDDHandleCandidateLabelMaybe(self);
}
- (void)setAttributedText:(NSAttributedString *)attributedText {
    %orig;
    if (gLDDInCandidateApply) return;
    LDDHandleCandidateLabelMaybe(self);
}
- (void)setTextColor:(UIColor *)textColor {
    %orig;
    if (gLDDInCandidateApply) return;
    objc_setAssociatedObject(self, &kLDDOrigCandidateColorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    LDDHandleCandidateLabelMaybe(self);
}
%end

%hook UIView
- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (gLDDInCandidateApply) return;
    if ([subview isKindOfClass:[UILabel class]]) {
        LDDHandleCandidateLabelMaybe((UILabel *)subview);
    } else if (subview.layer.name.length && LDDClassLooksLikeCandidate(subview.layer.name)) {
        LDDApplyCandidateColorIfNeeded(NO);
    }
    // 1.0.74：第三方键盘扩展（微信输入法 wxkb_plugin）里没有可枚举的 UIWindow，
    // 靠 didAddSubview 捕获键盘根容器，再驱动通用按键样式与候选字上色。
    if (LDDProcessMayHaveCustomKeyboard() && LDDIsEnabled()) {
        UIView *root = LDDRegisterCustomRoot(self);
        if (root) {
            LDDThemeManager *gm = [LDDThemeManager shared];
            if (gm.keyBorderEnabled || gm.keyRadiusEnabled || gm.keyGlowEnabled || gm.keyAnimEnabled) {
                LDDApplyGenericKeyStyleCoalesced(root);
            }
            if (gm.candidateColorEnabled) LDDApplyCandidateColorIfNeeded(NO);
        }
    }
}
%end

%hook UIInputView
- (void)layoutSubviews {
    %orig;
    LDDMysApplyInputViewBackground((UIView *)self);
    if (LDDProcessMayHaveCustomKeyboard()) LDDRegisterCustomRoot((UIView *)self);
    LDDApplyCandidateColorIfNeeded(NO);
    LDDApplyGenericKeyStyleCoalesced((UIView *)self);
}
- (void)didMoveToWindow {
    %orig;
    if (LDDProcessMayHaveCustomKeyboard()) LDDRegisterCustomRoot((UIView *)self);
    LDDApplyCandidateColorIfNeeded(NO);
    LDDApplyGenericKeyStyleCoalesced((UIView *)self);
}
%end

%hook UIInputViewController
- (void)viewDidLoad {
    %orig;
    UIView *v = self.view;
    if (v && LDDProcessMayHaveCustomKeyboard()) {
        LDDRegisterCustomRoot(v);
        LDDApplyGenericKeyStyleCoalesced(v);
        LDDApplyCandidateColorIfNeeded(NO);
    }
}
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *v = self.view;
    if (v) {
        if (LDDProcessMayHaveCustomKeyboard()) LDDRegisterCustomRoot(v);
        LDDApplyCandidateColorIfNeeded(NO);
        LDDApplyGenericKeyStyleCoalesced(v);
    }
}
%end

%hook UIWindow
- (instancetype)initWithFrame:(CGRect)frame {
    id w = %orig;
    if (w) [LDDWindowRegistry() addObject:w];
    return w;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    id w = %orig;
    if (w) [LDDWindowRegistry() addObject:w];
    return w;
}
- (void)makeKeyAndVisible {
    %orig;
    [LDDWindowRegistry() addObject:self];
    dispatch_async(dispatch_get_main_queue(), ^{ LDDRefreshKeyboardsCoalesced(); });
}
%end

// 键帽容器：比逐个 UIKBKeyView 更可靠。iOS 16 的键帽可能由子类实现
// layoutSubviews，基类 hook 不一定被调用；从 keyplane 往下整棵子树刷一遍，
// 类名识别用启发式，能覆盖不同版本的真实类名差异。
%hook UIKBKeyplaneView

- (void)didMoveToWindow {
    %orig;
    dispatch_async(dispatch_get_main_queue(), ^{ LDDRefreshKeyboardsCoalesced(); });
}

- (void)layoutSubviews {
    %orig;
    @try {
        // 1.0.49：同一块 keyplane 200ms 内只扫一次。
        // 原来每次布局都递归整棵子树，每个节点做一次类名字符串比较；一屏 30+
        // 键帽、打字时布局回调又密，这部分开销能明显感觉到。
        NSTimeInterval now = [NSDate date].timeIntervalSince1970;
        NSNumber *last = objc_getAssociatedObject(self, &kLDDKeyplaneScanTimeKey);
        if (last && now - last.doubleValue < 0.2) return;
        objc_setAssociatedObject(self, &kLDDKeyplaneScanTimeKey, @(now),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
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
    LDDMysApplyHideSystemKeyBackgroundToKey((UIView *)self);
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

- (void)didMoveToWindow {
    %orig;
    LDDRegisterLayout((UIView *)self);
    // 1.0.70：键盘刚挂到窗口时系统可能还没触发 layoutSubviews，
    // 补一次合并刷新，保证 overlay 在第一次可见前就准备好。
    dispatch_async(dispatch_get_main_queue(), ^{ LDDRefreshKeyboardsCoalesced(); });
}

- (void)layoutSubviews {
    %orig;
    LDDRegisterLayout((UIView *)self);
    {
        static BOOL logged = NO;
        if (!logged) {
            logged = YES;
            LDDDiagLog(@"[hook] LayoutStar layoutSubviews first: bounds=%.0fx%.0f window=%d enabled=%d",
                       ((UIView *)self).bounds.size.width, ((UIView *)self).bounds.size.height,
                       ((UIView *)self).window ? 1 : 0, LDDIsEnabled());
        }
    }
    LDDCaptureKick(@"layout");
    LDDAutoCaptureKick((UIView *)self, @"layout");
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
    } @catch (NSException *e) {
        LDDDiagLog(@"[error] LayoutStar layoutSubviews: %@", e);
    }
}

%end

%hook UIKeyboardLayout

- (void)layoutSubviews {
    %orig;
    LDDRegisterLayout((UIView *)self);
    {
        static BOOL logged = NO;
        if (!logged) {
            logged = YES;
            LDDDiagLog(@"[hook] UIKeyboardLayout layoutSubviews first: class=%@ bounds=%.0fx%.0f window=%d",
                       NSStringFromClass([(UIView *)self class]),
                       ((UIView *)self).bounds.size.width, ((UIView *)self).bounds.size.height,
                       ((UIView *)self).window ? 1 : 0);
        }
    }
    LDDCaptureKick(@"baselayout");
    LDDAutoCaptureKick((UIView *)self, @"baselayout");
    @try {
        if (!LDDIsEnabled()) return;
        LDDTheme *t = LDDCurrentTheme();
        LDDApplyKeyboardBackground(self, t);
        LDDApplyKeyImageOverlay(self, t);
    } @catch (NSException *e) {
        LDDDiagLog(@"[error] UIKeyboardLayout layoutSubviews: %@", e);
    }
}

%end

%hook UIKeyboardImpl

- (void)setKeyboardState:(id)state {
    %orig;
    // 1.0.49：原来这里是 dispatch_async(main) + 每次全树刷新。打字时
    // setKeyboardState 会被连续调用（每个字符一次），全树遍历上千个视图，
    // 主线程直接卡住。改成 120ms 合并。
    dispatch_async(dispatch_get_main_queue(), ^{
        LDDRefreshKeyboardsCoalesced();
        // 切页面（全键盘 <-> 九宫格 / 数字 / 符号）不一定触发 layoutSubviews，
        // 这里补一次自动抓取，保证「显示哪一页就抓哪一页」。
        LDDAutoCaptureKick(nil, @"state");
    });
}

%end

// iOS 16 键盘视图由 UIInputWindowController 承载。这是社区多款改色 tweak
// 在 iOS 16 验证有效的入口：键盘显示 / 布局变化后从这里向下遍历整个层级，
// 比只 hook 键帽 view 更可靠，能覆盖更换输入法、弹出/收起等场景。
// 候选栏刷新（打字换候选词）时立刻重涂候选字颜色
%hook UIKeyboardCandidateView
- (void)layoutSubviews {
    %orig;
    LDDApplyCandidateColorInSubtree((UIView *)self);
}
%end

%hook UIKeyboardPredictionView
- (void)layoutSubviews {
    %orig;
    LDDApplyCandidateColorInSubtree((UIView *)self);
}
%end

%hook UIKBHandwritingCandidateView
- (void)layoutSubviews {
    %orig;
    LDDApplyCandidateColorInSubtree((UIView *)self);
}
%end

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
    LDDAutoCaptureKick(nil, @"appear");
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
            // 1.0.67：以前这里只判断 _UIRemoteKeyboardPlaceholderView 类是否存在，
            // 这个类在 iOS 13+ 的 UIKit 里永远存在，于是每个 App 都误报
            // "keyboard is out-of-process"，排查方向被带偏到 kbd 守护进程。
            // 现在如实报告本进程能看到的窗口/布局数量，再结合 [global] applied 判断。
            NSArray<UIWindow *> *diagWins = LDDAppWindows();
            NSArray<UIView *> *diagLayouts = LDDVisibleKeyboardLayouts();
            LDDDiagLog(@"[diag] proc=%@ windows=%lu visibleLayouts=%lu layoutReg=%lu winReg=%lu hasLayoutStar=%d hasKeyView=%d",
                       [NSProcessInfo processInfo].processName ?: @"?",
                       (unsigned long)diagWins.count, (unsigned long)diagLayouts.count,
                       (unsigned long)LDDLayoutRegistry().allObjects.count,
                       (unsigned long)LDDWindowRegistry().allObjects.count,
                       NSClassFromString(@"UIKeyboardLayoutStar") != Nil ? 1 : 0,
                       NSClassFromString(@"UIKBKeyView") != Nil ? 1 : 0);
        } @catch (__unused NSException *e) {}

        LDDRefreshKeyboards(YES);
        LDDStartRefreshPulse();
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

- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    // 键盘收起 = 这一轮结束：清掉去重表，下次弹出同一块键盘时还会再抓一次。
    // 不清的话，用户关掉键盘再打开，只会在日志里看到一句 already captured。
    [[LDDThemeManager shared] resetAutoCaptureDedupe];
    // 同时清掉「这次已经问过」的标记，并收掉还挂着的询问框
    LDDResetAskSession();
}

%end

#pragma mark - 神秘功能钩子（移植自白衣168键盘 / KeyboardHook）—— 1.0.77 轻量化

%hook UIPredictionViewController
- (id)currentTextSuggestions {
    id result = %orig;
    LDDMysEnsureReady();
    if (gMysColorOn && result) {
        UIView *v = self.view;
        if (v.backgroundColor != gMysBgColor && ![v.backgroundColor isEqual:gMysBgColor]) {
            v.backgroundColor = gMysBgColor;
        }
    }
    return result;
}
%end

%hook UIKeyboardDockView
- (void)layoutSubviews {
    %orig;
    LDDMysEnsureReady();
    if (gMysColorOn && self.backgroundColor != gMysBgColor &&
        ![self.backgroundColor isEqual:gMysBgColor]) {
        self.backgroundColor = gMysBgColor;
    }
}
%end

%hook UIKBVisualEffectView
- (void)layoutSubviews {
    %orig;
    LDDMysEnsureReady();
    if (!gMysColorOn) return;
    // 参考插件只在深色模式下替换模糊背景
    if (!LDDMysIsDark((UIView *)self)) return;
    UIView *v = (UIView *)self;
    if (v.backgroundColor != gMysBgColor && ![v.backgroundColor isEqual:gMysBgColor]) {
        [self setBackgroundEffects:nil];
        v.backgroundColor = gMysBgColor;
    }
}
%end

%hook UIKeyboardCandidateViewStyle
- (UIColor *)arrowButtonBackgroundColor {
    UIColor *orig = %orig;
    LDDMysEnsureReady();
    return gMysColorOn ? gMysBgColor : orig;
}
- (UIColor *)gridBackgroundColor {
    UIColor *orig = %orig;
    LDDMysEnsureReady();
    return gMysColorOn ? gMysBgColor : orig;
}
- (UIColor *)highlightedBackgroundColor {
    UIColor *orig = %orig;
    LDDMysEnsureReady();
    return gMysColorOn ? gMysBgColor : orig;
}
- (UIColor *)highlightedTextColor {
    UIColor *orig = %orig;
    LDDMysEnsureReady();
    if (gMysCandColorOn) return gMysCandColor;
    if (gMysCandGradientOn) {
        UIColor *g = LDDMysGradientColor();
        if (g) return g;
    }
    return orig;
}
- (UIColor *)lineColor {
    UIColor *orig = %orig;
    LDDMysEnsureReady();
    return gMysHideSep ? nil : orig;
}
- (UIImage *)arrowButtonSeparatorImage {
    UIImage *orig = %orig;
    LDDMysEnsureReady();
    return gMysHideSep ? nil : orig;
}
%end

%hook WBMainInputView
- (void)layoutSubviews {
    %orig;
    LDDMysEnsureReady();
    if (gMysColorOn && self.backgroundColor != gMysBgColor &&
        ![self.backgroundColor isEqual:gMysBgColor]) {
        self.backgroundColor = gMysBgColor;
    }
}
%end

%hook WBKeyViewItem
- (CGFloat)cornerRadius {
    LDDMysEnsureReady();
    if (gMysCornerOn) return gMysCornerRadius;
    return %orig;
}
%end

%hook WBConfigManager
- (UIColor *)candidateFocusedTextColor {
    UIColor *orig = %orig;
    LDDMysEnsureReady();
    if (gMysCandColorOn) return gMysCandColor;
    if (gMysCandGradientOn) {
        UIColor *g = LDDMysGradientColor();
        if (g) return g;
    }
    return orig;
}
%end

%hook WBSecKeyboardKeyView
- (id)combineImages {
    LDDMysEnsureReady();
    if (gMysHideCnEn) return nil;
    return %orig;
}
%end

// 阴影路径缓存：同一个按键视图 bounds / 圆角没变时，不再每帧重建 UIBezierPath
typedef struct {
    CGFloat x, y, w, h, r;
} LDDMysShadowGeom;
static char kLDDMysShadowGeomKey;

static inline CGPathRef LDDMysCachedShadowPath(UIView *view, CGFloat radius) {
    CGRect b = view.bounds;
    LDDMysShadowGeom old;
    memset(&old, 0x7f, sizeof(old));
    NSValue *val = objc_getAssociatedObject(view, &kLDDMysShadowGeomKey);
    if (val) [val getValue:&old size:sizeof(old)];
    if (val && view.layer.shadowPath &&
        old.x == b.origin.x && old.y == b.origin.y &&
        old.w == b.size.width && old.h == b.size.height && old.r == radius) {
        return view.layer.shadowPath;
    }
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:b cornerRadius:radius];
    LDDMysShadowGeom g = { b.origin.x, b.origin.y, b.size.width, b.size.height, radius };
    objc_setAssociatedObject(view, &kLDDMysShadowGeomKey,
                             [NSValue valueWithBytes:&g objCType:@encode(LDDMysShadowGeom)],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return path.CGPath;
}

%hook WBKeyView
- (void)layoutSubviews {
    %orig;
    LDDMysEnsureReady();
    if (!gMysCornerOn && !gMysBorderOn && !gMysShadowOn) return;

    CALayer *layer = self.layer;
    CGFloat radius = gMysCornerOn ? gMysCornerRadius : 0.0;

    if (gMysCornerOn) {
        if (radius > 0.0 && layer.cornerRadius != radius) layer.cornerRadius = radius;
        if (layer.masksToBounds) layer.masksToBounds = NO;
        if (!layer.drawsAsynchronously) layer.drawsAsynchronously = YES;
        if (!layer.allowsEdgeAntialiasing) layer.allowsEdgeAntialiasing = YES;
    }

    if (gMysBorderOn) {
        UIColor *bc = LDDMysBorderColor((UIView *)self);
        CGColorRef cg = bc.CGColor;
        if (layer.borderWidth != gMysBorderWidth) layer.borderWidth = gMysBorderWidth;
        if (!layer.borderColor || !CGColorEqualToColor(layer.borderColor, cg)) {
            layer.borderColor = cg;
        }
    } else if (layer.borderWidth != 0.0) {
        layer.borderWidth = 0.0;
    }

    if (gMysShadowOn) {
        CGPathRef path = LDDMysCachedShadowPath((UIView *)self, radius > 0.0 ? radius : 0.0);
        if (layer.shadowPath != path) layer.shadowPath = path;
        if (layer.shadowOpacity != (float)gMysShadowOpacity) layer.shadowOpacity = (float)gMysShadowOpacity;
        CGSize off = CGSizeMake(gMysShadowOffX, gMysShadowOffY);
        if (!CGSizeEqualToSize(layer.shadowOffset, off)) layer.shadowOffset = off;
        if (layer.shadowRadius != gMysShadowRadius) layer.shadowRadius = gMysShadowRadius;
        CGColorRef sc = gMysShadowUIColor.CGColor;
        if (!layer.shadowColor || !CGColorEqualToColor(layer.shadowColor, sc)) layer.shadowColor = sc;
        if (!layer.shouldRasterize) layer.shouldRasterize = YES;
        if (layer.rasterizationScale != gMysScreenScale) layer.rasterizationScale = gMysScreenScale;
    } else if (layer.shadowOpacity != 0.0 || layer.shouldRasterize || layer.shadowPath) {
        layer.shadowOpacity = 0.0;
        layer.shouldRasterize = NO;
        layer.shadowPath = NULL;
    }
}
%end

%hook UIKBKeyBackgroundView
- (void)layoutSubviews {
    %orig;
    LDDMysEnsureReady();
    if (!gMysHideSysKeyBg) return;
    if (self.alpha != 0.0) self.alpha = 0.0;
    if (self.backgroundColor != gMysClearColor && ![self.backgroundColor isEqual:gMysClearColor]) {
        self.backgroundColor = gMysClearColor;
    }
}
%end

%hook UIKBBackdropView
- (void)layoutSubviews {
    %orig;
    LDDMysEnsureReady();
    if (gMysHideSysKeyBg && self.alpha != 0.0) self.alpha = 0.0;
}
%end

%hook UIKBRenderConfig
- (void)setKeyBackgroundType:(int)type {
    LDDMysEnsureReady();
    if (gMysHideSysKeyBg) type = 0;
    %orig(type);
}
- (void)setKeyBackgroundOpacity:(double)opacity {
    LDDMysEnsureReady();
    if (gMysHideSysKeyBg) opacity = 0.0;
    %orig(opacity);
}
%end

#pragma mark - 初始化

static NSString *LDDIMPImageName(Class cls, SEL sel) {
    if (!cls) return @"noclass";
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return @"nomethod";
    IMP imp = method_getImplementation(m);
    Dl_info info;
    if (dladdr((void *)imp, &info) && info.dli_fname) {
        return [[NSString stringWithUTF8String:info.dli_fname] lastPathComponent];
    }
    return @"?";
}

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
        // dpkg / apt / sh 这类安装期进程一律不进：它们不需要换肤，
        // 但注入后一旦占用或干扰 fd 6，Sileo 的「注销生效 / 稍后注销」
        // 就收不到 finish:restart；同时也能避免影响别的插件安装。
        static const char *skips[] = {
            "/dpkg", "/apt", "/bin/sh", "/bin/bash", "/bin/zsh",
            "/killall", "/sbreload", "/usr/bin/env"
        };
        for (size_t i = 0; i < sizeof(skips) / sizeof(skips[0]); i++) {
            if (strstr(sbPath, skips[i]) != NULL) {
                LDDDiagLog(@"[ctor] skip command-line tool %s", sbPath);
                return;
            }
        }
    }
    // 1.0.49：不进没有键盘的系统守护进程。
    // 实测日志里 runningboardd / backboardd / WebKit 的网络与渲染进程都被注入
    // 并装上了全套 hook：每个进程白背一份镜像、多注册 4 个 Darwin 通知，对换肤
    // 毫无用处，却实打实拖慢开机和后台（用户反馈「手机有点卡」）。这些进程的
    // exe 路径是固定的，在 %init 之前直接判掉，hook 一个都不装。
    {
        char np[1024] = {0};
        uint32_t npSize = sizeof(np);
        _NSGetExecutablePath(np, &npSize);
        static const char *noKeyboard[] = {
            "/runningboardd", "/backboardd", "/launchd", "/cfprefsd", "/distnoted",
            "/WebKit.Networking", "/WebKit.WebContent", "/WebKit.GPU", "/WebKit.NetworkingXPC",
            "/securityd", "/logd", "/powerd", "/assertiond", "/watchdogd", "/sysdiagnosed",
            "/avatarsd", "/AvatarPersistence", "/animoji", "/IDSService", "/imagent", "/apsd",
        };
        for (size_t i = 0; i < sizeof(noKeyboard) / sizeof(noKeyboard[0]); i++) {
            if (strstr(np, noKeyboard[i]) != NULL) {
                LDDDiagLog(@"[ctor] skip non-keyboard daemon %s", np);
                return;
            }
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
        // 1.0.28：这里不再取 currentTheme（那会触发整轮皮肤扫描 + 图片解码）。
        // 启动阶段只读一个开关值，成本几乎为零；皮肤等键盘真出现时再加载。
        BOOL enabled = [LDDThemeManager shared].enabled;
        LDDMysRefreshState();
        LDDDiagLog(@"[ctor] manager ready, enabled=%d build=1.0.77", enabled ? 1 : 0);
        if (LDDProcessIsKbd() || [bundleID isEqualToString:@"com.apple.kbd"] ||
            LDDProcessMayHaveCustomKeyboard()) {
            // 键盘渲染进程：登录窗口/布局都要靠 hook 登记，进来就开始自检刷新
            LDDStartRefreshPulse();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                NSArray<UIWindow *> *ws = LDDAppWindows();
                NSArray<UIView *> *ls = LDDVisibleKeyboardLayouts();
                LDDDiagLog(@"[diag] kbd probe: windows=%lu visibleLayouts=%lu layoutReg=%lu winReg=%lu",
                           (unsigned long)ws.count, (unsigned long)ls.count,
                           (unsigned long)LDDLayoutRegistry().allObjects.count,
                           (unsigned long)LDDWindowRegistry().allObjects.count);
                for (UIWindow *w in ws) {
                    LDDDiagLog(@"[diag] kbd window %@ bounds=%.0fx%.0f hidden=%d subviews=%lu",
                               NSStringFromClass([w class]), w.bounds.size.width, w.bounds.size.height,
                               w.hidden ? 1 : 0, (unsigned long)w.subviews.count);
                }
            });
        }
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

        // 自动抓取开关刚被打开 -> 立刻抓当前这块键盘（不用等下一次布局回调）
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                        NULL, LDDCaptureEnableChanged,
                                        (__bridge CFStringRef)LDDCaptureEnabledDidChangeNotification,
                                        NULL, CFNotificationSuspensionBehaviorDeliverImmediately);

        // 1.0.68：确认各键盘类的 layoutSubviews 到底 hook 上了没有
        // （nil 类会让 MSHookMessageEx 静默失败，这是「一行日志都没有」的嫌疑之一）
        LDDDiagLog(@"[hookcheck] LayoutStar=%@ KeyView=%@ Keyplane=%@ Layout=%@ InputWin=%@",
                   LDDIMPImageName(objc_getClass("UIKeyboardLayoutStar"), @selector(layoutSubviews)),
                   LDDIMPImageName(objc_getClass("UIKBKeyView"), @selector(layoutSubviews)),
                   LDDIMPImageName(objc_getClass("UIKBKeyplaneView"), @selector(layoutSubviews)),
                   LDDIMPImageName(objc_getClass("UIKeyboardLayout"), @selector(layoutSubviews)),
                   LDDIMPImageName(objc_getClass("UIInputWindowController"), @selector(viewDidAppear:)));
    }
}
