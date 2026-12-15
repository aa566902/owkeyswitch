#import <UIKit/UIKit.h>
#import <CoreFoundation/CoreFoundation.h>

#define LKT_PREFS_ID   CFSTR("com.yg.lowkeytheme")
#define LKT_THEMES_DIR @"/var/mobile/Library/Application Support/LowKeyTheme/Themes"

static BOOL          gEnabled    = NO;
static NSString     *gThemeRoot  = nil;
static NSDictionary *gColors     = nil;
static NSCache      *gColorCache = nil;
static NSCache      *gImageCache = nil;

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

static void LKTLoadConfig(void) {
    // 总开关：读不到就是关闭（默认关闭状态）
    gEnabled = LKTReadBool(CFSTR("Enabled"));
    NSString *theme = LKTReadString(CFSTR("LKTTheme"));
    if (!LKTIsSafeName(theme)) theme = nil;   // 无内置主题：未选择/主题缺失时不生效
    NSString *root = theme ? [LKT_THEMES_DIR stringByAppendingPathComponent:theme] : nil;
    NSDictionary *plist = root ? [NSDictionary dictionaryWithContentsOfFile:[root stringByAppendingPathComponent:@"theme.plist"]] : nil;
    NSDictionary *colors = plist[@"Colors"];
    gColors = [colors isKindOfClass:[NSDictionary class]] ? colors : nil;
    // 只要存在合法的 theme.plist 就启用主题（纯图标主题可以没有 Colors）
    gThemeRoot = (gEnabled && root && [plist isKindOfClass:[NSDictionary class]]) ? root : nil;
    [gColorCache removeAllObjects];
    [gImageCache removeAllObjects];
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

// ---------- 主题图标：本插件规范 + SnowBoard/IconBundles 兼容 ----------
static UIImage *LKTIconForBundle(NSString *bundleID) {
    if (!gThemeRoot || ![bundleID isKindOfClass:[NSString class]] || bundleID.length == 0) return nil;
    NSString *cacheKey = [@"icon:" stringByAppendingString:bundleID];
    id cached = [gImageCache objectForKey:cacheKey];
    if (cached) return [cached isKindOfClass:[UIImage class]] ? cached : nil;
    NSFileManager *fm = [NSFileManager defaultManager];

    // 1) Icons/<bundleID>@3x.png → @2x → 无后缀（本插件规范）
    NSString *icons = [gThemeRoot stringByAppendingPathComponent:@"Icons"];
    for (NSString *suffix in @[@"@3x", @"@2x", @""]) {
        NSString *path = [icons stringByAppendingPathComponent:[bundleID stringByAppendingFormat:@"%@.png", suffix]];
        UIImage *img = [UIImage imageWithContentsOfFile:path];
        if (img) { [gImageCache setObject:img forKey:cacheKey]; return img; }
    }
    // 2) IconBundles 风格（SnowBoard 兼容）：xxx-<bundleID>-large.png / xxx-<bundleID>.png
    NSString *needleLarge = [bundleID stringByAppendingString:@"-large.png"];
    NSString *needle = [bundleID stringByAppendingString:@".png"];
    for (NSString *dir in @[icons, [gThemeRoot stringByAppendingPathComponent:@"IconBundles"]]) {
        for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
            if (![f isKindOfClass:[NSString class]]) continue;
            if ([f hasSuffix:needleLarge] || [f hasSuffix:needle]) {
                UIImage *img = [UIImage imageWithContentsOfFile:[dir stringByAppendingPathComponent:f]];
                if (img) { [gImageCache setObject:img forKey:cacheKey]; return img; }
            }
        }
    }
    [gImageCache setObject:(id)[NSNull null] forKey:cacheKey];
    return nil;
}

// ---------- 主题 UI 图片按名称查找 ----------
static UIImage *LKTImageNamed(NSString *name) {
    if (!gThemeRoot || ![name isKindOfClass:[NSString class]] || name.length == 0) return nil;
    NSCache *cache = gImageCache;
    NSString *cacheKey = [@"ui:" stringByAppendingString:name];
    id cached = [cache objectForKey:cacheKey];
    if (cached) return [cached isKindOfClass:[UIImage class]] ? cached : nil;
    NSString *path = LKTUIPathForName(name);
    UIImage *img = path ? [UIImage imageWithContentsOfFile:path] : nil;
    [cache setObject:(img ?: (id)[NSNull null]) forKey:cacheKey];
    return img;
}

static void LKTReloadNotification(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    @autoreleasepool { LKTLoadConfig(); }
}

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
        CFNotificationCenterRef nc = CFNotificationCenterGetDarwinNotifyCenter();
        CFNotificationCenterAddObserver(nc, NULL, LKTReloadNotification,
                                        CFSTR("com.yg.lowkeytheme.reload"), NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        // UIKit 全域注入，仅在主题开启时输出日志，避免刷屏
        if (gEnabled) {
            NSLog(@"[LowKeyTheme] 已加载到 %@ (pid %d)，当前主题=%@",
                  [[NSProcessInfo processInfo] processName], getpid(),
                  [gThemeRoot lastPathComponent]);
        }
    }
}
