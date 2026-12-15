#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <CoreFoundation/CoreFoundation.h>
#include <notify.h>
#include <unistd.h>

#define LKT_PREFS_ID   CFSTR("com.yg.lowkeytheme")
#define LKT_STATE_NAME        "com.yg.lowkeytheme.state"
#define LKT_RELOAD_NOTE_NAME  "com.yg.lowkeytheme.reload"
#define LKT_THEMES_DIR_JB     @"/var/jb/Library/LowKeyTheme/Themes"
#define LKT_THEMES_DIR_LEGACY @"/var/mobile/Library/Application Support/LowKeyTheme/Themes"
#define LKT_DIAG_DIR          @"/var/jb/Library/LowKeyTheme/diag"

// 让编译器知道这些私有 selector 存在（运行时用 respondsToSelector 保护）
@interface NSObject (LKTPrivateSelectors)
- (id)applicationBundleID;
- (id)bundleIdentifier;
- (id)leafIdentifier;
- (id)displayIdentifier;
- (id)application;
@end

static BOOL          gEnabled    = NO;
static NSString     *gThemeRoot  = nil;
static NSDictionary *gColors     = nil;
static NSDictionary *gIconIndex  = nil;
static NSCache      *gColorCache = nil;
static NSCache      *gImageCache = nil;
static NSUInteger    gReloadCount = 0;
static NSUInteger    gIconHits = 0;
static BOOL          gDiagHitWritten = NO;
static BOOL          gDiagEnabled = NO;
static BOOL          gExtraHooksInstalled = NO;

static void LKTWriteDiag(void);

// ---------- 颜色解析（带缓存） ----------
static UIColor *LKTHexColor(NSString *hex) {
    if (![hex isKindOfClass:[NSString class]] || hex.length < 7) return nil;
    NSCache *cache = gColorCache;
    UIColor *cached = [cache objectForKey:hex];
    if (cached) return cached;
    unsigned int r = 0, g = 0, b = 0;
    if (sscanf(hex.UTF8String, "#%02x%02x%02x", &r, &g, &b) != 3) return nil;
    UIColor *c = [UIColor colorWithRed:r/255.0 green:g/255.0 blue:b/255.0 alpha:1.0];
    [cache setObject:c forKey:hex];
    return c;
}

// ---------- 配置读取 ----------
static NSString *LKTReadString(CFStringRef key) {
    CFTypeRef v = CFPreferencesCopyAppValue(key, LKT_PREFS_ID);
    if (!v) return nil;
    NSString *s = nil;
    if (CFGetTypeID(v) == CFStringGetTypeID()) {
        s = [(__bridge NSString *)v copy];
    }
    CFRelease(v);
    return s;
}

// PSSwitchCell 存的是 CFBoolean / NSNumber，兼容字符串形式的 1/0/true
static BOOL LKTReadBool(CFStringRef key) {
    CFTypeRef v = CFPreferencesCopyAppValue(key, LKT_PREFS_ID);
    if (!v) return NO;
    BOOL b = NO;
    if (CFGetTypeID(v) == CFBooleanGetTypeID()) {
        b = CFBooleanGetValue((CFBooleanRef)v);
    } else if (CFGetTypeID(v) == CFNumberGetTypeID()) {
        b = [(__bridge NSNumber *)v boolValue];
    } else if (CFGetTypeID(v) == CFStringGetTypeID()) {
        b = [(__bridge NSString *)v boolValue];
    }
    CFRelease(v);
    return b;
}

static BOOL LKTIsSafeName(NSString *name) {
    if (![name isKindOfClass:[NSString class]]) return NO;
    if (name.length == 0 || name.length > 64) return NO;
    if ([name rangeOfString:@".."].location != NSNotFound) return NO;
    if ([name rangeOfString:@"/"].location != NSNotFound) return NO;
    if ([name rangeOfString:@"\\"].location != NSNotFound) return NO;
    return YES;
}

static NSArray<NSString *> *LKTThemeDirectoryList(void) {
    NSMutableArray *dirs = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *dir in @[LKT_THEMES_DIR_JB, LKT_THEMES_DIR_LEGACY]) {
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:dir isDirectory:&isDir] && isDir) [dirs addObject:dir];
    }
    return dirs;
}

static NSString *LKTThemeRootForName(NSString *name) {
    if (!LKTIsSafeName(name)) return nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *dir in LKTThemeDirectoryList()) {
        NSString *root = [dir stringByAppendingPathComponent:name];
        if ([fm fileExistsAtPath:[root stringByAppendingPathComponent:@"theme.plist"]]) return root;
    }
    return nil;
}

static NSArray<NSString *> *LKTThemeNamesSorted(void) {
    NSMutableSet *seen = [NSMutableSet set];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *dir in LKTThemeDirectoryList()) {
        for (NSString *name in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
            if ([fm fileExistsAtPath:[[dir stringByAppendingPathComponent:name]
                                      stringByAppendingPathComponent:@"theme.plist"]]) {
                [seen addObject:name];
            }
        }
    }
    return [[seen allObjects] sortedArrayUsingSelector:@selector(compare:)];
}

// ---------- 诊断文件（设置页可查看） ----------
static void LKTWriteDiag(void) {
    if (!gDiagEnabled) return;
    @autoreleasepool {
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm createDirectoryAtPath:LKT_DIAG_DIR withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *proc = [[NSProcessInfo processInfo] processName];
        if (proc.length == 0) proc = @"unknown";
        NSString *safe = [[proc componentsSeparatedByCharactersInSet:
                           [[NSCharacterSet alphanumericCharacterSet] invertedSet]]
                          componentsJoinedByString:@"_"];
        if (safe.length == 0) safe = @"unknown";
        Class sbhCls = NSClassFromString(@"SBHIconImageCache");
        BOOL hasSbhIcon = sbhCls && class_getInstanceMethod(sbhCls, NSSelectorFromString(@"iconImageForIcon:"));
        BOOL hasSbhImage = sbhCls && class_getInstanceMethod(sbhCls, NSSelectorFromString(@"imageForIcon:"));
        BOOL hasSbhWithOpts = sbhCls && class_getInstanceMethod(sbhCls, NSSelectorFromString(@"iconImageForIcon:withOptions:"));
        NSString *text = [NSString stringWithFormat:
            @"pid=%d\nenabled=%d\nroot=%@\ncolors=%lu\nicons=%lu\nsbhClass=%d\nsbhIcon=%d\nsbhImage=%d\nsbhWithOpts=%d\nextraHooks=%d\nhit=%lu\nreload=%lu\n",
            (int)getpid(), gEnabled ? 1 : 0, gThemeRoot ?: @"(none)",
            (unsigned long)gColors.count, (unsigned long)gIconIndex.count,
            sbhCls != nil ? 1 : 0, hasSbhIcon ? 1 : 0, hasSbhImage ? 1 : 0,
            hasSbhWithOpts ? 1 : 0, gExtraHooksInstalled ? 1 : 0,
            (unsigned long)gIconHits, (unsigned long)gReloadCount];
        NSString *path = [LKT_DIAG_DIR stringByAppendingPathComponent:[safe stringByAppendingString:@".txt"]];
        [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }
}

// ---------- 图标索引 ----------
static NSString *LKTNormalizeIconName(NSString *filename) {
    NSString *stem = filename.stringByDeletingPathExtension;
    if (stem.length == 0 || [stem hasPrefix:@"._"]) return nil;
    NSArray<NSString *> *suffixes = @[@"@3x", @"@2x", @"@1x", @"-large", @"-small", @"~iphone", @"~ipad"];
    BOOL changed = YES;
    while (changed) {
        changed = NO;
        for (NSString *suf in suffixes) {
            if ([stem hasSuffix:suf]) {
                stem = [stem substringToIndex:stem.length - suf.length];
                changed = YES;
            }
        }
    }
    if (stem.length == 0) return nil;
    return stem.lowercaseString;
}

static NSInteger LKTIconFileScore(NSString *filename) {
    NSString *lower = filename.lowercaseString;
    if ([lower rangeOfString:@"@3x"].location != NSNotFound) return 4;
    if ([lower rangeOfString:@"-large"].location != NSNotFound) return 3;
    if ([lower rangeOfString:@"@2x"].location != NSNotFound) return 2;
    return 1;
}

static void LKTScanIconDir(NSString *dir, NSMutableDictionary *paths,
                           NSMutableDictionary *scores, NSInteger depth) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:dir error:NULL];
    for (NSString *f in items) {
        if (f.length == 0 || [f hasPrefix:@"."]) continue;
        NSString *full = [dir stringByAppendingPathComponent:f];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:full isDirectory:&isDir] && isDir) {
            if (depth > 0) LKTScanIconDir(full, paths, scores, depth - 1);
            continue;
        }
        NSString *ext = f.pathExtension.lowercaseString;
        if (![ext isEqualToString:@"png"] && ![ext isEqualToString:@"jpg"] &&
            ![ext isEqualToString:@"jpeg"]) continue;
        NSString *key = LKTNormalizeIconName(f);
        if (key.length == 0) continue;
        NSInteger score = LKTIconFileScore(f);
        NSNumber *old = scores[key];
        if (old && old.integerValue >= score) continue;
        paths[key] = full;
        scores[key] = @(score);
    }
}

static UIImage *LKTLoadImageAtPath(NSString *path, BOOL isIcon) {
    if (path.length == 0) return nil;
    NSString *lower = path.lowercaseString;
    CGFloat scale = 1.0;
    if ([lower rangeOfString:@"@3x"].location != NSNotFound) scale = 3.0;
    else if ([lower rangeOfString:@"@2x"].location != NSNotFound) scale = 2.0;
    else if (isIcon) scale = 3.0;
    UIImage *raw = [UIImage imageWithContentsOfFile:path];
    if (!raw) return nil;
    if (raw.scale == scale) return raw;
    return [UIImage imageWithCGImage:raw.CGImage scale:scale orientation:raw.imageOrientation];
}

// ---------- 配置加载 ----------
static void LKTLoadConfig(void) {
    gDiagEnabled = LKTReadBool(CFSTR("Diagnostics"));
    gEnabled = NO;
    gThemeRoot = nil;
    gColors = nil;

    NSDictionary *plist = nil;
    NSString *root = nil;

    // 通道一：偏好域（系统 App / SpringBoard 可读）
    BOOL enabled = LKTReadBool(CFSTR("Enabled"));
    NSString *theme = LKTReadString(CFSTR("LKTTheme"));
    if (enabled && theme) {
        root = LKTThemeRootForName(theme);
        if (root) {
            plist = [NSDictionary dictionaryWithContentsOfFile:
                     [root stringByAppendingPathComponent:@"theme.plist"]];
        }
    }

    // 通道二：notifyd 状态（第三方沙盒 App 读不到偏好域时兜底）
    if (!root || ![plist isKindOfClass:[NSDictionary class]]) {
        uint64_t state = 0;
        int token = -1;
        if (notify_register_check(LKT_STATE_NAME, &token) == NOTIFY_STATUS_OK) {
            notify_get_state(token, &state);
            notify_cancel(token);
        }
        if (state != 0) {
            uint64_t flag = (state >> 8) & 0xffu;
            uint64_t index = state & 0xffu;
            if (flag == 1 && index >= 1 && index <= 254) {
                NSArray<NSString *> *names = LKTThemeNamesSorted();
                if ((index - 1) < names.count) {
                    NSString *n = names[index - 1];
                    root = LKTThemeRootForName(n);
                    if (root) {
                        plist = [NSDictionary dictionaryWithContentsOfFile:
                                 [root stringByAppendingPathComponent:@"theme.plist"]];
                        enabled = YES;
                    }
                }
            } else if (flag == 2) {
                enabled = NO;
                root = nil;
                plist = nil;
            }
        }
    }

    NSDictionary *colors = [plist isKindOfClass:[NSDictionary class]] ? plist[@"Colors"] : nil;
    gColors = [colors isKindOfClass:[NSDictionary class]] ? colors : nil;
    gEnabled = (enabled && root && [plist isKindOfClass:[NSDictionary class]]);
    // 只要存在合法的 theme.plist 就启用主题（纯图标主题可以没有 Colors）
    gThemeRoot = gEnabled ? root : nil;

    // 重建图标索引（一次性扫描，避免每次查图标都遍历目录）
    NSMutableDictionary *paths = [NSMutableDictionary dictionary];
    NSMutableDictionary *scores = [NSMutableDictionary dictionary];
    if (gThemeRoot) {
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *sub in [fm contentsOfDirectoryAtPath:gThemeRoot error:NULL]) {
            NSString *lower = sub.lowercaseString;
            if ([lower isEqualToString:@"icons"] || [lower isEqualToString:@"iconbundles"]) {
                LKTScanIconDir([gThemeRoot stringByAppendingPathComponent:sub], paths, scores, 1);
            }
        }
    }
    gIconIndex = [paths copy];

    gReloadCount++;
    gIconHits = 0;
    gDiagHitWritten = NO;
    [gColorCache removeAllObjects];
    [gImageCache removeAllObjects];
    LKTWriteDiag();
}

static UIColor *LKTColor(NSString *key, UIColor *fallback) {
    if (!gThemeRoot || !gColors) return fallback;
    UIColor *c = LKTHexColor(gColors[key]);
    return c ?: fallback;
}

// ---------- 主题 UI 图片路径：UI/<name>@3x.png → @2x → .png ----------
static NSString *LKTUIPathForName(NSString *name) {
    if (!gThemeRoot || ![name isKindOfClass:[NSString class]] || name.length == 0) return nil;
    NSString *base = [name lastPathComponent];
    NSString *stem = [base stringByDeletingPathExtension];
    if (stem.length == 0) return nil;
    NSString *ui = [gThemeRoot stringByAppendingPathComponent:@"UI"];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *suffix in @[@"@3x", @"@2x", @""]) {
        NSString *path = [ui stringByAppendingPathComponent:[stem stringByAppendingFormat:@"%@.png", suffix]];
        if ([fm fileExistsAtPath:path]) return path;
    }
    return nil;
}

// ---------- 主题图标：索引查找 + 直接探测兜底 ----------
static UIImage *LKTIconForBundle(NSString *bundleID) {
    if (!gThemeRoot || ![bundleID isKindOfClass:[NSString class]] || bundleID.length == 0) return nil;
    NSString *key = bundleID.lowercaseString;
    NSString *cacheKey = [@"icon:" stringByAppendingString:key];
    id cached = [gImageCache objectForKey:cacheKey];
    if (cached) return [cached isKindOfClass:[UIImage class]] ? cached : nil;

    NSString *path = gIconIndex[key];
    if (!path) {
        // 兜底：Icons / IconBundles 下常见命名直接探测
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray<NSString *> *dirs = @[[gThemeRoot stringByAppendingPathComponent:@"Icons"],
                                      [gThemeRoot stringByAppendingPathComponent:@"IconBundles"]];
        NSArray<NSString *> *suffixes = @[@"@3x.png", @"-large.png", @"@2x.png", @".png"];
        for (NSString *dir in dirs) {
            for (NSString *suf in suffixes) {
                NSString *p = [dir stringByAppendingPathComponent:[bundleID stringByAppendingString:suf]];
                if ([fm fileExistsAtPath:p]) { path = p; break; }
            }
            if (path) break;
        }
    }
    UIImage *img = path ? LKTLoadImageAtPath(path, YES) : nil;
    [gImageCache setObject:(img ?: (id)[NSNull null]) forKey:cacheKey];
    if (img) {
        gIconHits++;
        if (!gDiagHitWritten) {
            gDiagHitWritten = YES;
            LKTWriteDiag();
        }
    }
    return img;
}

// ---------- 主题 UI 图片按名称查找 ----------
static UIImage *LKTImageNamed(NSString *name) {
    if (!gThemeRoot || ![name isKindOfClass:[NSString class]] || name.length == 0) return nil;
    NSCache *cache = gImageCache;
    NSString *cacheKey = [@"ui:" stringByAppendingString:name];
    id cached = [cache objectForKey:cacheKey];
    if (cached) return [cached isKindOfClass:[UIImage class]] ? cached : nil;
    NSString *path = LKTUIPathForName(name);
    UIImage *img = path ? LKTLoadImageAtPath(path, NO) : nil;
    [cache setObject:(img ?: (id)[NSNull null]) forKey:cacheKey];
    return img;
}

// ---------- 从 SBIcon 取 bundleID（兼容多个 iOS 版本属性） ----------
static NSString *LKTBundleIDForIcon(id icon) {
    if (!icon) return nil;
    if ([icon respondsToSelector:@selector(applicationBundleID)]) {
        id v = [icon applicationBundleID];
        if ([v isKindOfClass:[NSString class]] && ((NSString *)v).length > 0) return (NSString *)v;
    }
    if ([icon respondsToSelector:@selector(bundleIdentifier)]) {
        id v = [icon bundleIdentifier];
        if ([v isKindOfClass:[NSString class]] && ((NSString *)v).length > 0) return (NSString *)v;
    }
    if ([icon respondsToSelector:@selector(leafIdentifier)]) {
        id v = [icon leafIdentifier];
        if ([v isKindOfClass:[NSString class]] && ((NSString *)v).length > 0) return (NSString *)v;
    }
    if ([icon respondsToSelector:@selector(displayIdentifier)]) {
        id v = [icon displayIdentifier];
        if ([v isKindOfClass:[NSString class]] && ((NSString *)v).length > 0) return (NSString *)v;
    }
    @try {
        if ([icon respondsToSelector:@selector(application)]) {
            id app = [icon application];
            if ([app respondsToSelector:@selector(bundleIdentifier)]) {
                id v = [app bundleIdentifier];
                if ([v isKindOfClass:[NSString class]] && ((NSString *)v).length > 0) return (NSString *)v;
            }
        }
    } @catch (NSException *e) {
        (void)e;
    }
    return nil;
}

// ---------- iOS 16+ 主屏图标缓存补充 hook（运行时探测，方法不存在则跳过） ----------
typedef UIImage *(*LKTIconOneIMP)(id, SEL, id);
typedef UIImage *(*LKTIconTwoIMP)(id, SEL, id, uintptr_t);
static LKTIconOneIMP gOrigImageForIcon = NULL;
static LKTIconTwoIMP gOrigIconWithOptions = NULL;
static LKTIconTwoIMP gOrigIconOptions = NULL;

static UIImage *LKTImageForIconHook(id self, SEL _cmd, id icon) {
    UIImage *themed = LKTIconForBundle(LKTBundleIDForIcon(icon));
    if (themed) return themed;
    return gOrigImageForIcon ? gOrigImageForIcon(self, _cmd, icon) : nil;
}

static UIImage *LKTIconWithOptionsHook(id self, SEL _cmd, id icon, uintptr_t options) {
    UIImage *themed = LKTIconForBundle(LKTBundleIDForIcon(icon));
    if (themed) return themed;
    return gOrigIconWithOptions ? gOrigIconWithOptions(self, _cmd, icon, options) : nil;
}

static UIImage *LKTIconOptionsHook(id self, SEL _cmd, id icon, uintptr_t options) {
    UIImage *themed = LKTIconForBundle(LKTBundleIDForIcon(icon));
    if (themed) return themed;
    return gOrigIconOptions ? gOrigIconOptions(self, _cmd, icon, options) : nil;
}

static void LKTInstallExtraIconHooks(void) {
    Class cls = NSClassFromString(@"SBHIconImageCache");
    if (!cls) return;
    Method m = class_getInstanceMethod(cls, NSSelectorFromString(@"imageForIcon:"));
    if (m) {
        gOrigImageForIcon = (LKTIconOneIMP)(void *)method_setImplementation(m, (IMP)(void *)LKTImageForIconHook);
        gExtraHooksInstalled = YES;
    }
    m = class_getInstanceMethod(cls, NSSelectorFromString(@"iconImageForIcon:withOptions:"));
    if (m) {
        gOrigIconWithOptions = (LKTIconTwoIMP)(void *)method_setImplementation(m, (IMP)(void *)LKTIconWithOptionsHook);
        gExtraHooksInstalled = YES;
    }
    m = class_getInstanceMethod(cls, NSSelectorFromString(@"iconImageForIcon:options:"));
    if (m) {
        gOrigIconOptions = (LKTIconTwoIMP)(void *)method_setImplementation(m, (IMP)(void *)LKTIconOptionsHook);
        gExtraHooksInstalled = YES;
    }
}

static void LKTReloadNotification(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    @autoreleasepool { LKTLoadConfig(); }
}

// ================= 主屏图标缓存（iOS 16+ SpringBoardHome） =================
%hook SBHIconImageCache
- (UIImage *)iconImageForIcon:(id)icon {
    UIImage *themed = LKTIconForBundle(LKTBundleIDForIcon(icon));
    if (themed) return themed;
    return %orig;
}
%end

// ================= 应用图标替换（主屏 / 通知 / Spotlight） =================
%hook UIImage
+ (id)_applicationIconImageForBundleIdentifier:(id)bundleIdentifier format:(int)format scale:(CGFloat)scale {
    UIImage *themed = LKTIconForBundle((NSString *)bundleIdentifier);
    if (themed) return themed;
    return %orig;
}

+ (id)_applicationIconImageForBundleIdentifier:(id)bundleIdentifier format:(int)format {
    UIImage *themed = LKTIconForBundle((NSString *)bundleIdentifier);
    if (themed) return themed;
    return %orig;
}

+ (UIImage *)imageNamed:(NSString *)name {
    UIImage *themed = LKTImageNamed(name);
    if (themed) return themed;
    return %orig;
}

+ (UIImage *)imageNamed:(NSString *)name inBundle:(NSBundle *)bundle {
    UIImage *themed = LKTImageNamed(name);
    if (themed) return themed;
    return %orig;
}

+ (UIImage *)imageNamed:(NSString *)name inBundle:(NSBundle *)bundle compatibleWithTraitCollection:(id)traitCollection {
    UIImage *themed = LKTImageNamed(name);
    if (themed) return themed;
    return %orig;
}

+ (UIImage *)_imageNamed:(NSString *)name withTrait:(id)traitCollection {
    UIImage *themed = LKTImageNamed(name);
    if (themed) return themed;
    return %orig;
}
%end

// ================= 资源路径重定向（SnowBoard 同款思路） =================
// 有些系统图片不走 imageNamed:，而是直接通过 NSBundle 取 png 路径；
// 命中主题 UI/<name>.png 时把路径指到主题文件，图片加载即自动替换。
%hook NSBundle
- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)ext {
    if (ext.length == 0 || [ext caseInsensitiveCompare:@"png"] == NSOrderedSame) {
        NSString *p = LKTUIPathForName(name);
        if (p) return p;
    }
    return %orig;
}

- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)ext inDirectory:(NSString *)subpath {
    if (ext.length == 0 || [ext caseInsensitiveCompare:@"png"] == NSOrderedSame) {
        NSString *p = LKTUIPathForName(name);
        if (p) return p;
    }
    return %orig;
}
%end

// ================= 资源目录（_UIAssetManager）图片替换 =================
%hook _UIAssetManager
- (UIImage *)imageNamed:(NSString *)name configuration:(id)configuration cachingOptions:(unsigned long long)cachingOptions attachCatalogImage:(BOOL)attachCatalogImage {
    UIImage *themed = LKTImageNamed(name);
    if (themed) return themed;
    return %orig;
}
%end

// ================= 系统配色换肤 =================
%hook UIColor
+ (UIColor *)systemBackgroundColor             { return LKTColor(@"SystemBackground", %orig); }
+ (UIColor *)secondarySystemBackgroundColor   { return LKTColor(@"SecondarySystemBackground", %orig); }
+ (UIColor *)tertiarySystemBackgroundColor    { return LKTColor(@"TertiarySystemBackground", %orig); }
+ (UIColor *)systemGroupedBackgroundColor     { return LKTColor(@"GroupedBackground", %orig); }
+ (UIColor *)secondarySystemGroupedBackgroundColor { return LKTColor(@"SecondaryGroupedBackground", %orig); }
+ (UIColor *)tertiarySystemGroupedBackgroundColor  { return LKTColor(@"TertiaryGroupedBackground", %orig); }
+ (UIColor *)labelColor                       { return LKTColor(@"Label", %orig); }
+ (UIColor *)secondaryLabelColor              { return LKTColor(@"SecondaryLabel", %orig); }
+ (UIColor *)separatorColor                   { return LKTColor(@"Separator", %orig); }
+ (UIColor *)systemBlueColor                  { return LKTColor(@"Accent", %orig); }
+ (UIColor *)systemRedColor                   { return LKTColor(@"Red", %orig); }
+ (UIColor *)systemGreenColor                 { return LKTColor(@"Green", %orig); }
+ (UIColor *)systemOrangeColor                { return LKTColor(@"Orange", %orig); }
+ (UIColor *)systemIndigoColor                { return LKTColor(@"Indigo", %orig); }
+ (UIColor *)systemPurpleColor                { return LKTColor(@"Purple", %orig); }
+ (UIColor *)systemPinkColor                  { return LKTColor(@"Pink", %orig); }
+ (UIColor *)systemTealColor                  { return LKTColor(@"Teal", %orig); }
+ (UIColor *)systemYellowColor                { return LKTColor(@"Yellow", %orig); }
+ (UIColor *)systemGrayColor                  { return LKTColor(@"Gray", %orig); }
%end

%ctor {
    @autoreleasepool {
        gColorCache = [[NSCache alloc] init];
        gImageCache = [[NSCache alloc] init];
        LKTLoadConfig();
        LKTInstallExtraIconHooks();
        if (gDiagEnabled) LKTWriteDiag();
        CFNotificationCenterRef nc = CFNotificationCenterGetDarwinNotifyCenter();
        CFNotificationCenterAddObserver(nc, NULL, LKTReloadNotification,
                                        CFSTR(LKT_RELOAD_NOTE_NAME), NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        // UIKit 全域注入，仅在主题开启时输出日志，避免刷屏
        if (gEnabled) {
            NSLog(@"[LowKeyTheme] 已加载到 %@ (pid %d)，当前主题=%@",
                  [[NSProcessInfo processInfo] processName], getpid(),
                  [gThemeRoot lastPathComponent]);
        }
    }
}
