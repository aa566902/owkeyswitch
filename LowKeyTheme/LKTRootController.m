#import <Preferences/PSViewController.h>
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <CoreFoundation/CoreFoundation.h>
#import <notify.h>
#import <spawn.h>
#import <dispatch/dispatch.h>
#import <objc/runtime.h>
#include <stdlib.h>
#include <dlfcn.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <signal.h>

#import "LKTPrefs.h"
#import "LKTCells.h"

extern char **environ;

typedef NS_ENUM(NSInteger, LKTSection) {
    LKTSectionMaster = 0,
    LKTSectionThemes,
    LKTSectionMore,
    LKTSectionActions,
    LKTSectionCount
};

static NSInteger LKTCountImagesRecursive(NSString *dir);
static BOOL LKTThemeHasMask(NSString *root);

#pragma mark - 主题目录与偏好

static NSFileManager *LKTFileManager(void) {
    return [NSFileManager defaultManager];
}

// 面板显示期间暂停主题图片/资源/图标 hook 替换，避免面板自身控件加载图片时
// 与主题引擎/其它插件相互干扰导致设置进程闪退。
static void LKTPanelBypass(BOOL on) {
    static void (*fn)(int) = NULL;
    static BOOL looked = NO;
    if (!looked) {
        looked = YES;
        fn = (void (*)(int))dlsym(RTLD_DEFAULT, "LKTSetPanelBypass");
    }
    if (fn) fn(on ? 1 : 0);
}

// 主题统计缓存（每个资源包只递归扫描一次，避免每次打开/刷新面板都全量遍历 Bundles）
static NSMutableDictionary<NSString *, NSDictionary *> *LKTThemeMetaCache(void) {
    static NSMutableDictionary<NSString *, NSDictionary *> *cache = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    return cache;
}

// v1.7.120：主题预览图全局缓存（按主题名）。此前只放在控制器实例的 _previewCache 里，
// 返回再进入面板时控制器是新建的，而全局 meta 缓存已存在导致跳过后台生成 → 图标消失只剩主题名。
static NSMutableDictionary<NSString *, UIImage *> *LKTThemePreviewCache(void) {
    static NSMutableDictionary<NSString *, UIImage *> *cache = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    return cache;
}
// v1.7.121：主题资源统计（图标数/UI 图数/是否含遮罩）磁盘缓存，避免每次打开设置面板都递归扫描
// 主题目录里几千个文件（CPU/发热的主要来源之一）。
static NSMutableDictionary<NSString *, id> *gThemeMetaDisk = nil;
static NSDictionary<NSString *, NSString *> *LKTThemeRootMap(void);
static NSObject *gThemeRegistryLock = nil;
static dispatch_queue_t LKTBackgroundQueue(void) {
    static dispatch_queue_t q = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("com.yg.lowkeytheme.panelbg", DISPATCH_QUEUE_SERIAL);
    });
    return q;
}
static NSString *LKTThemeRootStamp(NSString *root) {
    @try {
        NSDictionary *a = [LKTFileManager() attributesOfItemAtPath:root error:NULL];
        if ([a isKindOfClass:[NSDictionary class]]) {
            NSDate *m = a[NSFileModificationDate];
            return [NSString stringWithFormat:@"%.0f:%llu", (double)(m ? [m timeIntervalSince1970] : 0.0),
                    [a[NSFileSize] unsignedLongLongValue]];
        }
    } @catch (NSException *e) { (void)e; }
    return @"-";
}
static NSDictionary *LKTMetaDiskLookup(NSString *name, NSString *root) {
    if (name.length == 0 || root.length == 0) return nil;
    if (!gThemeRegistryLock) LKTThemeRootMap();
    @synchronized(gThemeRegistryLock ?: (id)[NSNull null]) {
        if (!gThemeMetaDisk) {
            NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:
                               @"/var/jb/Library/LowKeyTheme/metacache.plist"];
            gThemeMetaDisk = [d isKindOfClass:[NSDictionary class]] ? [d mutableCopy] : [NSMutableDictionary dictionary];
        }
        id entry = gThemeMetaDisk[name];
        if (![entry isKindOfClass:[NSDictionary class]]) return nil;
        NSString *st = entry[@"stamp"];
        id meta = entry[@"meta"];
        if ([st isKindOfClass:[NSString class]] && [meta isKindOfClass:[NSDictionary class]] &&
            [st isEqualToString:LKTThemeRootStamp(root)]) {
            return [meta copy];
        }
    }
    return nil;
}
static void LKTMetaDiskStore(NSString *name, NSString *root, NSDictionary *meta) {
    if (name.length == 0 || root.length == 0 || ![meta isKindOfClass:[NSDictionary class]]) return;
    if (!gThemeRegistryLock) LKTThemeRootMap();
    NSDictionary *snapshot = nil;
    NSString *stamp = LKTThemeRootStamp(root);
    @synchronized(gThemeRegistryLock ?: (id)[NSNull null]) {
        if (!gThemeMetaDisk) gThemeMetaDisk = [NSMutableDictionary dictionary];
        gThemeMetaDisk[name] = @{ @"stamp": stamp ?: @"-", @"meta": meta };
        if (gThemeMetaDisk.count > 200) {
            // 理论上不会超；超了只保留内存当前值不再瘦身
        }
        snapshot = [gThemeMetaDisk copy];
    }
    dispatch_async(LKTBackgroundQueue(), ^{
        @autoreleasepool {
            @try {
                NSData *data = [NSPropertyListSerialization dataWithPropertyList:snapshot
                                                                          format:NSPropertyListBinaryFormat_v1_0
                                                                         options:0 error:NULL];
                if (data.length > 0) {
                    [[NSFileManager defaultManager] createDirectoryAtPath:@"/var/jb/Library/LowKeyTheme"
                                              withIntermediateDirectories:YES attributes:nil error:NULL];
                    [data writeToFile:@"/var/jb/Library/LowKeyTheme/metacache.plist"
                              options:NSDataWritingAtomic error:NULL];
                }
            } @catch (NSException *e) { (void)e; }
        }
    });
}

static NSArray<NSString *> *LKTThemeDirectoryList(void) {
    NSMutableArray *dirs = [NSMutableArray array];
    for (NSString *dir in @[LKT_THEMES_DIR_JB, LKT_THEMES_DIR_LEGACY]) {
        BOOL isDir = NO;
        if ([LKTFileManager() fileExistsAtPath:dir isDirectory:&isDir] && isDir && ![dirs containsObject:dir]) {
            [dirs addObject:dir];
        }
    }
    return dirs;
}

static BOOL LKTLooksLikeThemeDir(NSString *path) {
    NSFileManager *fm = LKTFileManager();
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:path isDirectory:&isDir] || !isDir) return NO;
    NSSet<NSString *> *subs = [NSSet setWithArray:@[@"iconbundles", @"icons", @"ui", @"uiimages",
                                                    @"bundles", @"mask", @"masks", @"iconmask", @"maskimages"]];
    for (NSString *f in [fm contentsOfDirectoryAtPath:path error:NULL]) {
        NSString *lf = f.lowercaseString;
        if ([lf isEqualToString:@"theme.plist"]) return YES;
        if ([subs containsObject:lf]) {
            BOOL d = NO;
            if ([fm fileExistsAtPath:[path stringByAppendingPathComponent:f] isDirectory:&d] && d) return YES;
        }
    }
    return NO;
}

// v1.7.121：主题目录/plist 注册表缓存。之前每次 cellForRow/loadState 都会枚举 6 个主题根目录、
// 逐个主题目录 contentsOfDirectory + 读 theme.plist，列表滚动或拖动时主线程 I/O 卡顿明显。
static NSDictionary<NSString *, NSString *> *gThemeRootMapCache = nil;
static NSMutableDictionary<NSString *, id> *gThemePlistCache = nil;
static NSArray<NSString *> *gThemeNamesCache = nil;

static void LKTInvalidateThemeRegistry(void) {
    if (!gThemeRegistryLock) return;
    @synchronized(gThemeRegistryLock) {
        gThemeRootMapCache = nil;
        gThemePlistCache = nil;
        gThemeNamesCache = nil;
        gThemeMetaDisk = nil;
    }
}

static NSDictionary<NSString *, NSString *> *LKTThemeRootMap(void) {
    if (!gThemeRegistryLock) {
        static dispatch_once_t once;
        dispatch_once(&once, ^{ gThemeRegistryLock = [NSObject new]; });
    }
    @synchronized(gThemeRegistryLock) {
        if (gThemeRootMapCache) return gThemeRootMapCache;
        NSMutableDictionary<NSString *, NSString *> *m = [NSMutableDictionary dictionary];
        NSFileManager *fm = LKTFileManager();
        for (NSString *dir in LKTThemeDirectoryList()) {
            for (NSString *name in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
                if (name.length == 0 || m[name]) continue;
                NSString *root = [dir stringByAppendingPathComponent:name];
                if (LKTLooksLikeThemeDir(root)) m[name] = root;
            }
        }
        gThemeRootMapCache = [m copy] ?: @{};
        return gThemeRootMapCache;
    }
}

static NSString *LKTThemeDirectoryForName(NSString *name) {
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return nil;
    return LKTThemeRootMap()[name];
}

static NSDictionary *LKTThemePlistForName(NSString *name) {
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return nil;
    @synchronized(gThemeRegistryLock ?: (id)[NSNull null]) {
        id cached = gThemePlistCache[name];
        if (cached) return [cached isKindOfClass:[NSDictionary class]] ? (NSDictionary *)cached : nil;
    }
    NSString *root = LKTThemeDirectoryForName(name);
    NSDictionary *plist = nil;
    if (root) {
        NSDictionary *raw = [NSDictionary dictionaryWithContentsOfFile:
                             [root stringByAppendingPathComponent:@"theme.plist"]];
        if ([raw isKindOfClass:[NSDictionary class]]) plist = raw;
    }
    @synchronized(gThemeRegistryLock ?: (id)[NSNull null]) {
        if (!gThemePlistCache) gThemePlistCache = [NSMutableDictionary dictionary];
        if (gThemePlistCache.count > 200) [gThemePlistCache removeAllObjects];
        gThemePlistCache[name] = plist ?: (id)[NSNull null];
    }
    return plist;
}

static NSArray<NSString *> *LKTThemeNames(void) {
    if (!gThemeRegistryLock) LKTThemeRootMap(); // 初始化锁/注册表
    @synchronized(gThemeRegistryLock ?: (id)[NSNull null]) {
        if (gThemeNamesCache) return gThemeNamesCache;
    }
    NSArray<NSString *> *names = [[LKTThemeRootMap() allKeys] sortedArrayUsingSelector:@selector(compare:)];
    @synchronized(gThemeRegistryLock ?: (id)[NSNull null]) {
        if (!gThemeNamesCache) gThemeNamesCache = [names copy] ?: @[];
    }
    return gThemeNamesCache ?: names;
}

static NSString *LKTImportBaseDirectory(void) {
    NSFileManager *fm = LKTFileManager();
    for (NSString *dir in @[LKT_THEMES_DIR_JB, LKT_THEMES_DIR_LEGACY]) {
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        if ([fm isWritableFileAtPath:dir]) return dir;
    }
    return nil;
}

// 从文件选择器 URL 读取 ZIP：兼容 iCloud 未下载文件 / 安全作用域 URL
static NSData *LKTReadPickedFile(NSURL *url, NSError **outErr) {
    if (!url) return nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:NULL];
    if (data.length > 0) return data;

    __block NSData *coordData = nil;
    __block NSError *coordErr = nil;
    NSFileCoordinator *coord = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    [coord coordinateReadingItemAtURL:url
                              options:NSFileCoordinatorReadingWithoutChanges
                                error:&coordErr
                           byAccessor:^(NSURL *newURL) {
        coordData = [NSData dataWithContentsOfURL:newURL options:0 error:NULL];
    }];
    if (coordData.length > 0) return coordData;

    NSString *tmpPath = [NSTemporaryDirectory() stringByAppendingPathComponent:
                         [NSString stringWithFormat:@"lkt_import_%@.zip", NSUUID.UUID.UUIDString]];
    NSError *cpErr = nil;
    if ([[NSFileManager defaultManager] copyItemAtURL:url
                                                toURL:[NSURL fileURLWithPath:tmpPath]
                                                error:&cpErr]) {
        coordData = [NSData dataWithContentsOfFile:tmpPath];
        [[NSFileManager defaultManager] removeItemAtPath:tmpPath error:NULL];
        if (coordData.length > 0) return coordData;
    }
    if (outErr) *outErr = coordErr ?: cpErr;
    return nil;
}

static BOOL LKTReadPrefBool(NSString *key) {
    CFTypeRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                            (__bridge CFStringRef)LKT_PREFS_ID);
    if (!v) return NO;
    BOOL b = NO;
    if (CFGetTypeID(v) == CFBooleanGetTypeID()) {
        b = CFBooleanGetValue((CFBooleanRef)v);
    } else if (CFGetTypeID(v) == CFNumberGetTypeID()) {
        b = [(__bridge NSNumber *)v boolValue];
    }
    CFRelease(v);
    return b;
}

static NSString *LKTReadPrefString(NSString *key) {
    CFTypeRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                            (__bridge CFStringRef)LKT_PREFS_ID);
    if (!v) return nil;
    NSString *s = nil;
    if (CFGetTypeID(v) == CFStringGetTypeID()) {
        s = [(__bridge NSString *)v copy];
    }
    CFRelease(v);
    return s;
}

static NSArray<NSString *> *LKTReadPrefStringArray(NSString *key) {
    CFTypeRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                            (__bridge CFStringRef)LKT_PREFS_ID);
    if (!v) return @[];
    NSArray<NSString *> *out = @[];
    if (CFGetTypeID(v) == CFArrayGetTypeID()) {
        NSMutableArray<NSString *> *items = [NSMutableArray array];
        for (id item in (__bridge NSArray *)v) {
            if ([item isKindOfClass:[NSString class]] && ((NSString *)item).length > 0) [items addObject:item];
        }
        out = [items copy];
    }
    CFRelease(v);
    return out;
}

static void LKTWriteCurrentSummary(void) {
    NSArray<NSString *> *themes = LKTReadPrefStringArray(@"LKTThemes");
    NSString *theme = LKTReadPrefString(@"LKTTheme");
    if (themes.count == 0 && theme.length > 0) themes = @[theme];
    NSDictionary *sum = @{
        @"Enabled": @(LKTReadPrefBool(@"Enabled")),
        @"LKTThemes": themes ?: @[],
        @"LKTTheme": theme ?: @"",
        @"Diagnostics": @(LKTReadPrefBool(@"Diagnostics")),
        @"RemoveSeparators": @(LKTReadPrefBool(@"RemoveSeparators"))
    };
    [[NSFileManager defaultManager] createDirectoryAtPath:@"/var/jb/Library/LowKeyTheme"
                              withIntermediateDirectories:YES attributes:nil error:NULL];
    [sum writeToFile:@"/var/jb/Library/LowKeyTheme/current.plist" atomically:YES];
}

static void LKTWritePref(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)value,
                             (__bridge CFStringRef)LKT_PREFS_ID);
    CFPreferencesAppSynchronize((__bridge CFStringRef)LKT_PREFS_ID);
    LKTWriteCurrentSummary();
}

static void LKTPostReloadNotification(void) {
    notify_post(LKT_RELOAD_NOTE.UTF8String);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)LKT_RELOAD_NOTE,
                                         NULL, NULL, true);
}

static void LKTPublishState(BOOL enabled, NSString *themeName) {
    NSArray<NSString *> *names = LKTThemeNames();
    NSInteger idx = themeName ? (NSInteger)[names indexOfObject:themeName] : NSNotFound;
    uint64_t low = (idx != NSNotFound && idx < 254) ? (uint64_t)(idx + 1) : 0;
    uint64_t state = ((uint64_t)(enabled ? 1 : 2) << 8) | low;

    // notifyd 状态不受 App 沙盒限制，第三方 App 的注入进程也能读到。
    int token = -1;
    if (notify_register_check(LKT_STATE_NAME, &token) == NOTIFY_STATUS_OK) {
        notify_set_state(token, state);
        notify_cancel(token);
    }
    notify_post(LKT_RELOAD_NOTE.UTF8String);
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)LKT_RELOAD_NOTE,
                                         NULL, NULL, true);
}

// v1.7.121：拖动排序后的偏好在后台串行队列落盘，主线程不等待磁盘写入与通知广播
static dispatch_queue_t LKTPrefsWriteQueue(void) {
    static dispatch_queue_t q = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("com.yg.lowkeytheme.prefswrite", DISPATCH_QUEUE_SERIAL);
    });
    return q;
}

#pragma mark - 诊断信息

static NSString *LKTBuildDiagnosticsReport(void) {
    NSMutableString *r = [NSMutableString string];
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    [r appendFormat:@"LowKeyTheme 诊断报告 %@\n", [df stringFromDate:[NSDate date]]];
    Class rcCls = NSClassFromString(@"LKTRootController");
    NSBundle *pkgBundle = rcCls ? [NSBundle bundleForClass:rcCls] : nil;
    NSString *pkgVersion = pkgBundle
        ? [pkgBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] : nil;
    [r appendFormat:@"版本=%@\n", pkgVersion ?: @"(未知)"];
    BOOL enabled = LKTReadPrefBool(@"Enabled");
    BOOL diag = LKTReadPrefBool(@"Diagnostics");
    NSString *theme = LKTReadPrefString(@"LKTTheme");
    NSArray<NSString *> *active = LKTReadPrefStringArray(@"LKTThemes");
    if (active.count == 0 && theme.length > 0) active = @[theme];
    [r appendFormat:@"设置：Enabled=%d Diagnostics=%d 已启动=%lu 主题=%@\n",
        enabled ? 1 : 0, diag ? 1 : 0, (unsigned long)active.count,
        active.count ? [active componentsJoinedByString:@" | "] : @"(无)"];

    NSFileManager *fm = LKTFileManager();
    NSString *jbDir = @"/var/jb/Library/LowKeyTheme/Themes";
    NSString *lgDir = @"/var/mobile/Library/Application Support/LowKeyTheme/Themes";
    [r appendFormat:@"目录：JB存在=%d JB可写=%d Legacy存在=%d Legacy可写=%d\n",
        [fm fileExistsAtPath:jbDir] ? 1 : 0, [fm isWritableFileAtPath:jbDir] ? 1 : 0,
        [fm fileExistsAtPath:lgDir] ? 1 : 0, [fm isWritableFileAtPath:lgDir] ? 1 : 0];

    Class sbhCls = NSClassFromString(@"SBHIconImageCache");
    BOOL hasIcon = sbhCls && class_getInstanceMethod(sbhCls, NSSelectorFromString(@"iconImageForIcon:")) != NULL;
    BOOL hasImage = sbhCls && class_getInstanceMethod(sbhCls, NSSelectorFromString(@"imageForIcon:")) != NULL;
    BOOL hasWithOpts = sbhCls && class_getInstanceMethod(sbhCls, NSSelectorFromString(@"iconImageForIcon:withOptions:")) != NULL;
    [r appendFormat:@"Preferences进程：SBHIconImageCache=%d iconImageForIcon=%d imageForIcon=%d withOptions=%d\n",
        sbhCls != NULL ? 1 : 0, hasIcon ? 1 : 0, hasImage ? 1 : 0, hasWithOpts ? 1 : 0];

    NSMutableArray<NSString *> *activeRoots = [NSMutableArray array];
    for (NSString *name in active) {
        NSString *r = LKTThemeDirectoryForName(name);
        if (r) [activeRoots addObject:r];
    }
    [r appendFormat:@"已启动主题根目录：%@\n", activeRoots.count ? [activeRoots componentsJoinedByString:@" | "] : @"(无)"];
    [r appendString:@"--- 已启动资源包明细 ---\n"];
    for (NSString *name in active) {
        NSString *packageRoot = LKTThemeDirectoryForName(name);
        if (!packageRoot) continue;
        NSArray *packageTop = [[fm contentsOfDirectoryAtPath:packageRoot error:NULL]
                               sortedArrayUsingSelector:@selector(compare:)];
        [r appendFormat:@"包：%@\n顶层：%@\n", name, [packageTop componentsJoinedByString:@", "]];
        for (NSString *sub in @[@"Mask", @"Masks", @"IconMask", @"MaskImages"]) {
            NSString *dir = [packageRoot stringByAppendingPathComponent:sub];
            NSInteger count = LKTCountImagesRecursive(dir);
            if (count > 0) [r appendFormat:@"%@/：%ld 张\n", sub, (long)count];
        }
        for (NSString *sub in @[@"Icons", @"IconBundles", @"Bundles"]) {
            NSString *dir = [packageRoot stringByAppendingPathComponent:sub];
            for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
                NSString *low = f.lowercaseString;
                if ([low containsString:@"mask"] && [f.pathExtension.lowercaseString isEqualToString:@"png"]) {
                    [r appendFormat:@"遮罩候选：%@/%@\n", sub, f];
                }
            }
        }
        [r appendFormat:@"识别到遮罩=%d\n", LKTThemeHasMask(packageRoot) ? 1 : 0];
    }
    NSString *primaryTheme = active.firstObject;
    NSString *root = primaryTheme ? LKTThemeDirectoryForName(primaryTheme) : nil;
    if (root) {
        NSDictionary *plist = LKTThemePlistForName(primaryTheme) ?: @{};
        id display = plist[@"DisplayName"];
        id colors = plist[@"Colors"];
        NSUInteger colorCount = [colors isKindOfClass:[NSDictionary class]] ? [(NSDictionary *)colors count] : 0;
        [r appendFormat:@"主题根目录：%@\nDisplayName=%@ plist键=%@ Colors=%lu\n",
            root, [display isKindOfClass:[NSString class]] ? display : @"(无)",
            [[[plist allKeys] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","],
            (unsigned long)colorCount];
        NSArray *top = [[fm contentsOfDirectoryAtPath:root error:NULL] sortedArrayUsingSelector:@selector(compare:)];
        [r appendFormat:@"顶层内容：%@\n", [top componentsJoinedByString:@", "]];
        for (NSString *sub in @[@"Icons", @"IconBundles", @"UI", @"UIImages", @"Bundles", @"Mask", @"Masks"]) {
            NSString *dir = [root stringByAppendingPathComponent:sub];
            NSArray *files = [[fm contentsOfDirectoryAtPath:dir error:NULL] sortedArrayUsingSelector:@selector(compare:)];
            NSMutableArray *images = [NSMutableArray array];
            for (NSString *f in files) {
                NSString *ext = f.pathExtension.lowercaseString;
                if ([ext isEqualToString:@"png"] || [ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"]) {
                    [images addObject:f];
                }
            }
            [r appendFormat:@"%@/：%lu 张", sub, (unsigned long)images.count];
            if (images.count > 0) {
                NSUInteger n = MIN(images.count, (NSUInteger)10);
                NSArray *sample = [images subarrayWithRange:NSMakeRange(0, n)];
                [r appendFormat:@"，示例：%@", [sample componentsJoinedByString:@", "]];
            }
            [r appendString:@"\n"];
        }
    } else {
        [r appendString:@"主题根目录：未找到\n"];
    }

    // 各注入进程的诊断文件
    NSString *dir = @"/var/jb/Library/LowKeyTheme/diag";
    NSArray<NSString *> *files = [[fm contentsOfDirectoryAtPath:dir error:NULL] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        BOOL sa = [a rangeOfString:@"SpringBoard"].location != NSNotFound;
        BOOL sb = [b rangeOfString:@"SpringBoard"].location != NSNotFound;
        if (sa != sb) return sa ? NSOrderedAscending : NSOrderedDescending;
        return [a compare:b];
    }];
    [r appendString:@"\n--- 注入进程状态 ---\n"];
    if (files.count == 0) [r appendString:@"(暂无，需开启诊断并重启桌面后生成)\n"];
    for (NSString *f in files) {
        if (![f.pathExtension.lowercaseString isEqualToString:@"txt"]) continue;
        if ([f isEqualToString:@"report.txt"]) continue;
        NSString *c = [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:f]
                                                encoding:NSUTF8StringEncoding error:NULL];
        if (c.length == 0) continue;
        [r appendFormat:@"[%@]\n%@\n", f.stringByDeletingPathExtension, c];
    }

    // 沙盒 App 无法写 /var/jb 时，诊断落在各自容器 Library/Caches/LowKeyTheme/diag.txt
    NSMutableArray<NSString *> *appDiags = [NSMutableArray array];
    NSMutableArray<NSString *> *callLogs = [NSMutableArray array];
    for (NSString *baseDir in @[@"/var/mobile/Containers/Data/Application",
                                @"/var/mobile/Containers/Data/PluginKitPlugin"]) {
        for (NSString *uuid in [fm contentsOfDirectoryAtPath:baseDir error:NULL]) {
            if (uuid.length == 0 || [uuid hasPrefix:@"."]) continue;
            NSString *appBase = [[baseDir stringByAppendingPathComponent:uuid]
                stringByAppendingPathComponent:@"Library/Caches/LowKeyTheme"];
            NSString *c = [appBase stringByAppendingPathComponent:@"diag.txt"];
            NSString *txt = [NSString stringWithContentsOfFile:c encoding:NSUTF8StringEncoding error:NULL];
            if (txt.length > 0) [appDiags addObject:txt];
            NSString *cl = [appBase stringByAppendingPathComponent:@"calllog.txt"];
            NSString *cltxt = [NSString stringWithContentsOfFile:cl encoding:NSUTF8StringEncoding error:NULL];
            if (cltxt.length > 0) [callLogs addObject:cltxt];
        }
    }
    if (appDiags.count > 0) {
        [r appendString:@"\n--- 沙盒 App 诊断 ---\n"];
        [r appendString:[appDiags componentsJoinedByString:@"\n"]]; [r appendString:@"\n"];
    }
    if (callLogs.count > 0) {
        [r appendString:@"\n--- 通话图标加载日志 ---\n"];
        [r appendString:[callLogs componentsJoinedByString:@"\n"]]; [r appendString:@"\n"];
    }
    // v1.7.138：列出当前运行进程中与分享/图标服务相关的进程（确认分享面板是否由独立服务承载）
    {
        NSMutableArray<NSString *> *pn = [NSMutableArray array];
        int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
        size_t sz = 0;
        if (sysctl(mib, 4, NULL, &sz, NULL, 0) == 0 && sz > 0) {
            struct kinfo_proc *procs = (struct kinfo_proc *)malloc(sz);
            if (procs) {
                if (sysctl(mib, 4, procs, &sz, NULL, 0) == 0) {
                    int n = (int)(sz / sizeof(struct kinfo_proc));
                    NSArray *kws = @[@"Share", @"share", @"SpringBoard", @"sharing", @"Icon", @"icon",
                                     @"Activity", @"activity", @"Runner", @"WeChat", @"Photo", @"photo"];
                    for (int i = 0; i < n; i++) {
                        const char *p = procs[i].kp_proc.p_comm;
                        if (!p) continue;
                        NSString *ns = [NSString stringWithUTF8String:p] ?: @"";
                        for (NSString *k in kws) {
                            if ([ns rangeOfString:k].location != NSNotFound) {
                                NSString *e = [NSString stringWithFormat:@"%@(%d)", ns, (int)procs[i].kp_proc.p_pid];
                                if (![pn containsObject:e]) [pn addObject:e];
                                break;
                            }
                        }
                    }
                    [pn sortUsingSelector:@selector(compare:)];
                    [r appendFormat:@"\n--- 进程(分享相关, 共%d) ---\n%@\n", n, [pn componentsJoinedByString:@", "]];
                }
                free(procs);
            }
        }
    }
    return r;
}

static void LKTFlushInjectedDiagnostics(void) {
    // 注入端（LowKeyTheme.dylib）当前进程统计可能还在异步队列里，读取前先同步刷新一次
    void (*flush)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "LKTFlushDiagnosticSnapshot");
    if (flush) flush();
}

static void LKTGenerateAndWriteDiagnosticsReport(void) {
    NSString *dir = @"/var/jb/Library/LowKeyTheme/diag";
    LKTFlushInjectedDiagnostics();
    [LKTFileManager() createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *text = LKTBuildDiagnosticsReport();
    [text writeToFile:[dir stringByAppendingPathComponent:@"report.txt"]
           atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

static void LKTDiagWrite(NSString *name, NSString *text) {
    NSString *dir = @"/var/jb/Library/LowKeyTheme/diag";
    [LKTFileManager() createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    NSString *p = [dir stringByAppendingPathComponent:name];
    [text writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

#pragma mark - 颜色与预览图

static UIColor *LKTColorFromHex(NSString *hex) {
    if (![hex isKindOfClass:[NSString class]] || hex.length < 7) return nil;
    if ([hex hasPrefix:@"#"]) hex = [hex substringFromIndex:1];
    if (hex.length != 6) return nil;
    unsigned int v = 0;
    NSScanner *scanner = [NSScanner scannerWithString:hex];
    if (![scanner scanHexInt:&v]) return nil;
    return [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0
                           green:((v >> 8) & 0xFF) / 255.0
                            blue:(v & 0xFF) / 255.0
                           alpha:1.0];
}

static NSInteger LKTCountImagesInDirectory(NSString *dir) {
    NSInteger n = 0;
    for (NSString *f in [LKTFileManager() contentsOfDirectoryAtPath:dir error:NULL]) {
        if ([f.pathExtension.lowercaseString isEqualToString:@"png"] ||
            [f.pathExtension.lowercaseString isEqualToString:@"jpg"]) n++;
    }
    return n;
}

static NSInteger LKTCountImagesRecursive(NSString *dir) {
    NSFileManager *fm = LKTFileManager();
    NSInteger n = 0;
    for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
        if ([f hasPrefix:@"."]) continue;
        NSString *full = [dir stringByAppendingPathComponent:f];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:full isDirectory:&isDir] && isDir) {
            n += LKTCountImagesRecursive(full);
            continue;
        }
        NSString *ext = f.pathExtension.lowercaseString;
        if ([ext isEqualToString:@"png"] || [ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"]) n++;
    }
    return n;
}

static NSInteger LKTCountThemeUI(NSString *root) {
    NSInteger n = 0;
    NSFileManager *fm = LKTFileManager();
    for (NSString *sub in [fm contentsOfDirectoryAtPath:root error:NULL]) {
        BOOL isDir = NO;
        NSString *full = [root stringByAppendingPathComponent:sub];
        if (![fm fileExistsAtPath:full isDirectory:&isDir] || !isDir) continue;
        NSString *low = sub.lowercaseString;
        if ([low isEqualToString:@"ui"] || [low isEqualToString:@"uiimages"] || [low isEqualToString:@"bundles"]) {
            n += LKTCountImagesRecursive(full);
        }
    }
    return n;
}

static BOOL LKTIsMaskFilename(NSString *name) {
    NSString *key = [[name stringByDeletingPathExtension] lowercaseString];
    return ([key isEqualToString:@"mask"] || [key isEqualToString:@"iconmask"] ||
            [key isEqualToString:@"appiconmask"] || [key isEqualToString:@"maskimage"] ||
            [key isEqualToString:@"iconmaskimage"] || [key isEqualToString:@"icon_mask"] ||
            [key hasPrefix:@"iconmask"] || [key hasPrefix:@"appiconmask"] ||
            [key hasPrefix:@"icon_mask"] || [key hasPrefix:@"mask"]);
}

static BOOL LKTThemeHasMask(NSString *root) {
    NSFileManager *fm = LKTFileManager();
    NSMutableArray<NSString *> *looseCandidates = [NSMutableArray array];
    for (NSString *sub in [fm contentsOfDirectoryAtPath:root error:NULL]) {
        BOOL isDir = NO;
        NSString *full = [root stringByAppendingPathComponent:sub];
        if (![fm fileExistsAtPath:full isDirectory:&isDir]) continue;
        if (!isDir) {
            if ([sub.pathExtension.lowercaseString isEqualToString:@"png"] && LKTIsMaskFilename(sub)) return YES;
            continue;
        }
        NSString *low = sub.lowercaseString;
        if ([low isEqualToString:@"mask"] || [low isEqualToString:@"masks"] ||
            [low isEqualToString:@"iconmask"] || [low isEqualToString:@"maskimages"]) {
            if (LKTCountImagesRecursive(full) > 0) return YES;
        } else if ([low isEqualToString:@"icons"] || [low isEqualToString:@"iconbundles"] ||
                   [low isEqualToString:@"ui"] || [low isEqualToString:@"uiimages"]) {
            for (NSString *f in [fm contentsOfDirectoryAtPath:full error:NULL]) {
                if (![f.pathExtension.lowercaseString isEqualToString:@"png"]) continue;
                if (LKTIsMaskFilename(f)) return YES;
                [looseCandidates addObject:f];
            }
        } else if ([low isEqualToString:@"bundles"]) {
            for (NSString *bd in [fm contentsOfDirectoryAtPath:full error:NULL]) {
                NSString *bdir = [full stringByAppendingPathComponent:bd];
                BOOL bdDir = NO;
                if (![fm fileExistsAtPath:bdir isDirectory:&bdDir] || !bdDir) continue;
                for (NSString *f in [fm contentsOfDirectoryAtPath:bdir error:NULL]) {
                    if ([f.pathExtension.lowercaseString isEqualToString:@"png"] && LKTIsMaskFilename(f)) return YES;
                }
            }
        }
    }
    NSString *rootName = root.lastPathComponent.lowercaseString;
    return (looseCandidates.count == 1 &&
            ([rootName containsString:@"mask"] || [rootName containsString:@"遮罩"]));
}

static NSString *LKTTemplateIconPath(NSString *root) {
    for (NSString *sub in @[@"Icons", @"IconBundles"]) {
        NSString *dir = [root stringByAppendingPathComponent:sub];
        NSArray *items = [[LKTFileManager() contentsOfDirectoryAtPath:dir error:NULL]
                          sortedArrayUsingSelector:@selector(compare:)];
        for (NSString *f in items) {
            NSString *ext = f.pathExtension.lowercaseString;
            if ([ext isEqualToString:@"png"] || [ext isEqualToString:@"jpg"]) {
                return [dir stringByAppendingPathComponent:f];
            }
        }
    }
    return nil;
}

// 主题预览：优先用主题自带 preview.png，否则用配色 + 图标自动生成缩略图
// v1.7.90：改用纯 CoreGraphics 位图上下文（线程安全、不依赖 trait），
// 修复后台线程/深色模式下 UIGraphicsImageRenderer 偶发生成空白透明图，
// 导致设置面板里主题图标偶尔消失、深色模式下只剩主题名的问题。
static BOOL LKTThemeHasMask(NSString *root);
// v1.7.121：主题自带 preview 图可能是整屏截图（1000+ 像素），列表缩略图只要 64pt。
// 提前裁成 160x160 缩略图，避免滚动/拖动时反复按巨图合成，也避免拖拽预览把整张巨图带出来。
static UIImage *LKTPreviewThumbnail(UIImage *img) {
    if (!img || !img.CGImage) return img;
    CGSize sz = img.size;
    if (sz.width <= 200.0 && sz.height <= 200.0) return img;
    const size_t W = 160, H = 160;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    if (!cs) return img;
    CGContextRef ctx = CGBitmapContextCreate(NULL, W, H, 8, 0, cs,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return img;
    CGFloat k = MAX((CGFloat)W / sz.width, (CGFloat)H / sz.height);
    CGFloat dw = sz.width * k, dh = sz.height * k;
    CGRect r = CGRectMake(((CGFloat)W - dw) / 2.0, ((CGFloat)H - dh) / 2.0, dw, dh);
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
    CGContextTranslateCTM(ctx, 0, H);
    CGContextScaleCTM(ctx, 1.0, -1.0);
    CGContextDrawImage(ctx, r, img.CGImage);
    CGImageRef cg = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!cg) return img;
    UIImage *out = [UIImage imageWithCGImage:cg scale:1.0 orientation:UIImageOrientationUp];
    CGImageRelease(cg);
    return out ?: img;
}

static UIImage *LKTPreviewImageForTheme(NSString *name) {
    NSString *root = LKTThemeDirectoryForName(name);
    if (!root) return nil;

    for (NSString *file in @[@"preview@3x.png", @"preview@2x.png", @"preview.png",
                             @"Preview@3x.png", @"Preview@2x.png", @"Preview.png",
                             @"preview.jpg", @"thumbnail.png"]) {
        NSString *p = [root stringByAppendingPathComponent:file];
        if ([LKTFileManager() fileExistsAtPath:p]) {
            UIImage *img = [UIImage imageWithContentsOfFile:p];
            if (img) return LKTPreviewThumbnail(img);
        }
    }

    NSDictionary *plist = LKTThemePlistForName(name) ?: @{};
    NSDictionary *colors = [plist[@"Colors"] isKindOfClass:[NSDictionary class]] ? plist[@"Colors"] : @{};
    UIColor *accent = LKTColorFromHex(colors[@"Accent"])
        ?: [UIColor colorWithRed:0.0 green:0.478 blue:1.0 alpha:1.0];
    UIImage *icon = nil;
    NSString *iconPath = LKTTemplateIconPath(root);
    if (iconPath) {
        @try { icon = [UIImage imageWithContentsOfFile:iconPath]; } @catch (NSException *e) { icon = nil; }
    }

    const size_t W = 128, H = 128;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    if (!cs) return nil;
    CGContextRef ctx = CGBitmapContextCreate(NULL, W, H, 8, 0, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;

    // 透明底；翻转坐标系为左上角原点，按 UIKit 坐标绘制
    CGContextTranslateCTM(ctx, 0, H);
    CGContextScaleCTM(ctx, 1.0, -1.0);
    CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);

    CGRect iconRect = CGRectMake(12, 12, 104, 104);
    CGPathRef roundPath = CGPathCreateWithRoundedRect(iconRect, 24, 24, NULL);
    if (roundPath) {
        CGContextAddPath(ctx, roundPath);
        CGContextClip(ctx);
        CGPathRelease(roundPath);
    }

    if (icon && icon.CGImage) {
        CGContextDrawImage(ctx, iconRect, icon.CGImage);
    } else {
        CGContextSetFillColorWithColor(ctx, accent.CGColor);
        CGContextFillRect(ctx, iconRect);
        CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 0.55);
        CGContextFillEllipseInRect(ctx, CGRectMake(48, 48, 32, 32));
    }

    CGImageRef cg = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!cg) return nil;
    UIImage *out = [UIImage imageWithCGImage:cg scale:1.0 orientation:UIImageOrientationUp];
    CGImageRelease(cg);
    return out;
}

// v1.7.60：通话常驻进程 InCallService 不会随“重启桌面”重启，一直是旧版本插件。
// 在点击“重启桌面”时（与杀 splashboardd 相同的 posix_spawn(killall) 途径）一并结束它，
// 并记录 killall 的 waitpid 退出状态；再用 sysctl 枚举直接 kill 兜底。
static void LKTKillInCallOnRespring(NSMutableString *log) {
    const char *name = "InCallService";
    NSString *killPath = @"/var/jb/usr/bin/killall";
    if (![LKTFileManager() fileExistsAtPath:killPath]) killPath = @"/usr/bin/killall";
    if ([LKTFileManager() fileExistsAtPath:killPath]) {
        char *args[] = {(char *)"killall", (char *)"-9", (char *)name, NULL};
        pid_t cpid = 0;
        errno = 0;
        int rc = posix_spawn(&cpid, killPath.fileSystemRepresentation, NULL, NULL, args, environ);
        [log appendFormat:@"InCallService killall spawn=%d cpid=%d errno=%d", rc, (int)cpid, errno];
        if (rc == 0) {
            int st = 0;
            errno = 0;
            pid_t w = waitpid(cpid, &st, 0);
            if (w == cpid) {
                if (WIFEXITED(st)) [log appendFormat:@" exit=%d", WEXITSTATUS(st)];
                else if (WIFSIGNALED(st)) [log appendFormat:@" sig=%d", WTERMSIG(st)];
                else [log appendFormat:@" st=%d", st];
            } else {
                [log appendFormat:@" wait=%d werr=%d", (int)w, errno];
            }
        }
        [log appendString:@"\n"];
    }
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t sz = 0;
    if (sysctl(mib, 4, NULL, &sz, NULL, 0) == 0 && sz > 0) {
        struct kinfo_proc *procs = (struct kinfo_proc *)malloc(sz);
        if (procs) {
            if (sysctl(mib, 4, procs, &sz, NULL, 0) == 0) {
                int n = (int)(sz / sizeof(struct kinfo_proc));
                int found = 0;
                for (int i = 0; i < n; i++) {
                    const char *pn = procs[i].kp_proc.p_comm;
                    if (pn && strncasecmp(pn, name, 16) == 0) {
                        pid_t pid = procs[i].kp_proc.p_pid;
                        errno = 0;
                        int kr = kill(pid, SIGKILL);
                        [log appendFormat:@"sysctl kill(%d)=%d errno=%d; ", (int)pid, kr, errno];
                        found++;
                    }
                }
                [log appendFormat:@"InCallService found=%d total=%d\n", found, n];
            }
            free(procs);
        }
    }
}

#pragma mark - 控制器

// v1.7.110：Plain 样式下 UITableView 会把段落标题吸顶（上滑时浮在内容上），
// 这里把标题视图的纵坐标拉回它的自然位置，让标题随列表一起滚走。
@interface LKTPlainTableView : UITableView
- (void)unstickSectionHeaders;
@end

@implementation LKTPlainTableView
- (void)unstickSectionHeaders {
    NSInteger n = [self numberOfSections];
    for (NSInteger s = 0; s < n; s++) {
        UIView *hv = [self headerViewForSection:s];
        if (!hv) continue;
        CGRect natural = [self rectForHeaderInSection:s];
        CGRect f = hv.frame;
        if (fabs(f.origin.y - natural.origin.y) > 0.5) {
            f.origin.y = natural.origin.y;
            hv.frame = f;
        }
    }
}
- (void)layoutSubviews {
    [super layoutSubviews];
    [self unstickSectionHeaders];
}
@end

#pragma mark - 神秘功能（二级菜单）

@interface LKTMysteryController : PSViewController <UITableViewDataSource, UITableViewDelegate>
@end

@implementation LKTMysteryController {
    UITableView *_table;
    BOOL         _removeSeparators;
}

- (void)loadView {
    UIView *container = [[UIView alloc] initWithFrame:CGRectZero];
    container.backgroundColor = [UIColor clearColor];

    LKTPlainTableView *table = [[LKTPlainTableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    table.dataSource = self;
    table.delegate = self;
    table.backgroundColor = [UIColor clearColor];
    table.separatorStyle = UITableViewCellSeparatorStyleNone;
    table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    table.sectionHeaderTopPadding = 22.0;
    [container addSubview:table];
    _table = table;

    self.view = container;
}

- (void)viewDidLoad {
    @try {
        [super viewDidLoad];
    } @catch (NSException *e) {
        (void)e;
    }
    self.title = @"神秘功能";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    _removeSeparators = LKTReadPrefBool(@"RemoveSeparators");
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    LKTPanelBypass(YES);
    _removeSeparators = LKTReadPrefBool(@"RemoveSeparators");
    [_table reloadData];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    _table.frame = self.view.bounds;
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView == _table) [(LKTPlainTableView *)_table unstickSectionHeaders];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    // 返回动画结束后再同步：如果根页面仍在栈内，继续保持面板绕过。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        BOOL rootInStack = NO;
        Class rootCls = NSClassFromString(@"LKTRootController");
        for (UIViewController *vc in self.navigationController.viewControllers) {
            if (rootCls && [vc isKindOfClass:rootCls]) { rootInStack = YES; break; }
        }
        if (!rootInStack) LKTPanelBypass(NO);
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @"全局分割线";
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    return 68.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    LKTSwitchCell *cell = (LKTSwitchCell *)[tableView dequeueReusableCellWithIdentifier:@"sepSwitch"];
    if (!cell) cell = [[LKTSwitchCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"sepSwitch"];
    [cell configureTitle:@"全局分割线" subtitle:@"去除弹窗、界面、长按菜单等分割线"];
    [cell setOn:_removeSeparators animated:NO];
    __weak typeof(self) weakSelf = self;
    cell.onToggle = ^(BOOL on) { [weakSelf handleSeparatorChanged:on]; };
    return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    cell.backgroundColor = [UIColor clearColor];
    cell.contentView.backgroundColor = [UIColor clearColor];
    if (cell.backgroundView) cell.backgroundView.backgroundColor = [UIColor clearColor];
    cell.layer.cornerRadius = 0;
    cell.clipsToBounds = YES;
}

- (void)handleSeparatorChanged:(BOOL)on {
    _removeSeparators = on;
    LKTWritePref(@"RemoveSeparators", @(on));
    LKTPostReloadNotification();
}

- (void)reloadSpecifiers {
    _removeSeparators = LKTReadPrefBool(@"RemoveSeparators");
    [_table reloadData];
}

- (void)reloadSpecifier:(id)specifier {
    [self reloadSpecifiers];
}

@end

@interface LKTRootController : PSViewController <UITableViewDataSource, UITableViewDelegate, UITableViewDragDelegate, UITableViewDropDelegate, UIDocumentPickerDelegate>
@end

@implementation LKTRootController {
    UITableView *_table;
    UIView      *_bottomBar;
    BOOL         _enabled;
    BOOL         _diagnostics;
    NSString    *_themeName;
    NSArray<NSString *> *_activeThemes;
    NSArray<NSString *> *_themes;
    NSMutableDictionary<NSString *, UIImage *> *_previewCache;
    NSMutableSet<NSString *> *_pendingMeta;
    BOOL         _inactiveExpanded;
    NSSet<NSString *> *_activeSet;          // v1.7.121：O(1) 判断主题是否已启用
    NSArray<NSString *> *_inactiveThemes;   // v1.7.121：未启用主题有序缓存（拖动频繁调用）
}

- (void)loadView {
    // v1.7.93：容器 view +  tableView + 固定在屏幕底部的作者栏（不随列表滚动）
    UIView *container = [[UIView alloc] initWithFrame:CGRectZero];
    container.backgroundColor = [UIColor clearColor];

    // Plain 列表 + 全透明背景/无分隔线，去掉圆角卡片与白色底，让主题壁纸透出来
    LKTPlainTableView *table = [[LKTPlainTableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    table.dataSource = self;
    table.delegate = self;
    table.backgroundColor = [UIColor clearColor];
    table.separatorStyle = UITableViewCellSeparatorStyleNone;
    table.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    table.sectionHeaderTopPadding = 22.0;
    // 为底部固定栏留出空间，避免遮挡最后一行
    table.contentInset = UIEdgeInsetsMake(0, 0, 68.0, 0);
    table.scrollIndicatorInsets = table.contentInset;
    // v1.7.111：支持长按主题行拖动调整顺序（已启用主题顺序决定叠加优先级）
    table.dragInteractionEnabled = YES;
    table.dragDelegate = self;
    table.dropDelegate = self;
    [container addSubview:table];
    _table = table;

    // 作者信息固定栏：贴在容器底部，不随 tableView 滚动
    UIView *bar = [[UIView alloc] initWithFrame:CGRectZero];
    bar.backgroundColor = [UIColor clearColor];

    UILabel *author = [[UILabel alloc] initWithFrame:CGRectZero];
    author.text = @"作者：低调";
    author.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightMedium];
    author.textColor = [UIColor secondaryLabelColor];
    author.textAlignment = NSTextAlignmentCenter;
    author.tag = 8801;
    [bar addSubview:author];

    UILabel *slogan = [[UILabel alloc] initWithFrame:CGRectZero];
    slogan.text = @"不要为了越狱放弃升级的快乐";
    slogan.font = [UIFont systemFontOfSize:12.5];
    slogan.textColor = [UIColor tertiaryLabelColor];
    slogan.textAlignment = NSTextAlignmentCenter;
    slogan.tag = 8802;
    [bar addSubview:slogan];

    [container addSubview:bar];
    _bottomBar = bar;

    self.view = container;
}

- (void)viewDidLoad {
    // v1.7.116：PSViewController viewDidLoad 会调用 [[self rootController] logSettingsPath]。
    // 装有 AppProtect/OSTweaks 时根控制器被换成 OSTweaksListController（没有 logSettingsPath），
    // 这里直接调用 super 会抛 NSInvalidArgumentException 闪退；捕获后继续初始化本面板。
    @try {
        [super viewDidLoad];
    } @catch (NSException *e) {
        (void)e;
    }
    LKTWriteCurrentSummary();
    LKTPanelBypass(YES);
    self.title = @"低调系统主题";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    _previewCache = [NSMutableDictionary dictionary];
    _pendingMeta = [NSMutableSet set];
    [self loadState];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    LKTPanelBypass(YES);
    [self loadState];
    [_table reloadData];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = self.view.bounds;
    CGFloat w = CGRectGetWidth(b);
    CGFloat barH = 68.0;
    _table.frame = b;
    _bottomBar.frame = CGRectMake(0, CGRectGetHeight(b) - barH, w, barH);
    UILabel *author = (UILabel *)[_bottomBar viewWithTag:8801];
    UILabel *slogan = (UILabel *)[_bottomBar viewWithTag:8802];
    author.frame = CGRectMake(16.0, 10.0, w - 32.0, 20.0);
    slogan.frame = CGRectMake(16.0, 32.0, w - 32.0, 18.0);
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView == _table) [(LKTPlainTableView *)_table unstickSectionHeaders];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    // 不在返回动画开始时关闭绕过，避免主题 hook 在滑动过程中重绘 Preferences。
    // 只有本页面已经被弹出导航栈后，才恢复系统页面主题。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (![self.navigationController.viewControllers containsObject:self]) {
            LKTPanelBypass(NO);
        }
    });
}

- (void)loadState {
    _enabled = LKTReadPrefBool(@"Enabled");
    _diagnostics = LKTReadPrefBool(@"Diagnostics");
    _themes = LKTThemeNames();
    NSMutableArray<NSString *> *active = [NSMutableArray array];
    for (NSString *name in LKTReadPrefStringArray(@"LKTThemes")) {
        if ([_themes containsObject:name] && ![active containsObject:name]) [active addObject:name];
    }
    if (active.count == 0) {
        NSString *legacy = LKTReadPrefString(@"LKTTheme");
        if (legacy && [_themes containsObject:legacy]) [active addObject:legacy];
    }
    _activeThemes = active;
    _themeName = active.firstObject;
    // v1.7.86：已启动的主题统一排在上方（按启动优先级顺序），未启动的主题统一排在下方
    // v1.7.111：未启用主题支持长按拖动排序，顺序保存在 LKTThemeOrder，重启设置页后保持
    NSMutableArray<NSString *> *ordered = [NSMutableArray arrayWithArray:active];
    NSMutableArray<NSString *> *inactiveOrdered = [NSMutableArray array];
    NSSet<NSString *> *activeSet = [NSSet setWithArray:active];
    NSSet<NSString *> *allSet = [NSSet setWithArray:_themes];
    for (NSString *name in LKTReadPrefStringArray(@"LKTThemeOrder")) {
        if ([allSet containsObject:name] && ![activeSet containsObject:name] &&
            ![inactiveOrdered containsObject:name]) {
            [inactiveOrdered addObject:name];
        }
    }
    for (NSString *name in _themes) {
        if (![activeSet containsObject:name] && ![inactiveOrdered containsObject:name]) {
            [inactiveOrdered addObject:name];
        }
    }
    [ordered addObjectsFromArray:inactiveOrdered];
    _themes = [ordered copy];
    // v1.7.121：缓存派生集合，避免 cellForRow / 拖动回调里反复 containsObject 与重建数组
    _activeThemes = [active copy];
    _activeSet = activeSet;
    _inactiveThemes = [inactiveOrdered copy];
}

- (NSInteger)themeCount {
    return (NSInteger)_themes.count;
}

// v1.7.108：未启用的主题归类到二级菜单（可展开/收起）
- (NSArray<NSString *> *)inactiveThemeNames {
    if (_inactiveThemes) return _inactiveThemes;
    NSMutableArray<NSString *> *inactive = [NSMutableArray array];
    NSSet<NSString *> *act = _activeSet ?: [NSSet setWithArray:_activeThemes ?: @[]];
    for (NSString *name in _themes) {
        if (![act containsObject:name]) [inactive addObject:name];
    }
    return inactive;
}

- (NSInteger)themeRowCount {
    if (_themes.count == 0) return 1;
    NSInteger activeCount = (NSInteger)_activeThemes.count;
    NSInteger inactiveCount = (NSInteger)_themes.count - activeCount;
    if (inactiveCount < 0) inactiveCount = 0;
    if (inactiveCount == 0) return MAX(activeCount, 1);
    NSInteger rows = activeCount + 1; // 二级菜单行
    if (_inactiveExpanded) rows += inactiveCount;
    return rows;
}

// 返回某行对应的主题名；isGroupRow 为 YES 表示这是「未启用的主题」二级菜单行
- (NSString *)themeNameForRow:(NSInteger)row isGroupRow:(BOOL *)outGroup {
    if (outGroup) *outGroup = NO;
    if (_themes.count == 0) return nil;
    NSInteger activeCount = (NSInteger)_activeThemes.count;
    if (row < activeCount) return _activeThemes[(NSUInteger)row];
    NSArray<NSString *> *inactive = [self inactiveThemeNames];
    if (row == activeCount && inactive.count > 0) {
        if (outGroup) *outGroup = YES;
        return nil;
    }
    if (_inactiveExpanded && inactive.count > 0) {
        NSInteger idx = row - activeCount - 1;
        if (idx >= 0 && idx < (NSInteger)inactive.count) return inactive[(NSUInteger)idx];
    }
    return nil;
}

- (NSInteger)rowForThemeName:(NSString *)name {
    if (!name) return NSNotFound;
    NSUInteger a = [_activeThemes indexOfObject:name];
    if (a != NSNotFound) return (NSInteger)a;
    NSArray<NSString *> *inactive = [self inactiveThemeNames];
    NSUInteger i = [inactive indexOfObject:name];
    if (i != NSNotFound && _inactiveExpanded) {
        return (NSInteger)_activeThemes.count + 1 + (NSInteger)i;
    }
    return NSNotFound;
}

#pragma mark 数据源

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return LKTSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (section == LKTSectionMaster) return 2;
    if (section == LKTSectionThemes) return [self themeRowCount];
    if (section == LKTSectionMore) return 1;
    if (section == LKTSectionActions) return 2 + (_diagnostics ? 1 : 0);
    return 0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    switch (section) {
        case LKTSectionMaster: return @"主题开关";
        case LKTSectionThemes: return @"主题（左滑启用 / 禁用）";
        case LKTSectionMore: return @"功能";
        case LKTSectionActions: return @"操作";
        default: return nil;
    }
}

// v1.7.87：去掉所有段落下方的说明文字，避免文字遮挡主题列表
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    return nil;
}

- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == LKTSectionMaster) return 60.0;
    if (indexPath.section == LKTSectionThemes) {
        if (_themes.count == 0) return 74.0;
        BOOL isGroup = NO;
        [self themeNameForRow:indexPath.row isGroupRow:&isGroup];
        return isGroup ? 58.0 : 86.0;
    }
    if (indexPath.section == LKTSectionMore) return 58.0;
    return 48.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section == LKTSectionMaster) {
        __weak typeof(self) weakSelf = self;
        if (indexPath.row == 0) {
            LKTSwitchCell *cell = (LKTSwitchCell *)[self reusableCellOfClass:[LKTSwitchCell class] identifier:@"master"];
            // v1.7.88：去掉开关行下方的副标题文字
            [cell configureTitle:@"启用主题" subtitle:nil];
            [cell setOn:_enabled animated:NO];
            cell.onToggle = ^(BOOL on) { [weakSelf handleEnabledChanged:on]; };
            return cell;
        }
        LKTSwitchCell *cell = (LKTSwitchCell *)[self reusableCellOfClass:[LKTSwitchCell class] identifier:@"diagSwitch"];
        [cell configureTitle:@"运行诊断报告" subtitle:nil];
        [cell setOn:_diagnostics animated:NO];
        cell.onToggle = ^(BOOL on) { [weakSelf handleDiagnosticsChanged:on]; };
        return cell;
    }
    if (indexPath.section == LKTSectionThemes) {
        if (_themes.count == 0) {
            LKTThemeCell *cell = (LKTThemeCell *)[self reusableCellOfClass:[LKTThemeCell class] identifier:@"theme"];
            [cell configureTitle:@"暂无主题" subtitle:@"请先导入主题" preview:nil selected:NO];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }
        BOOL isGroup = NO;
        NSString *name = [self themeNameForRow:indexPath.row isGroupRow:&isGroup];
        if (isGroup) {
            LKTGroupCell *gcell = (LKTGroupCell *)[self reusableCellOfClass:[LKTGroupCell class] identifier:@"themeGroup"];
            NSArray<NSString *> *inactive = [self inactiveThemeNames];
            NSString *sub = [NSString stringWithFormat:@"共 %ld 个 · %@",
                             (long)inactive.count, _inactiveExpanded ? @"点击收起" : @"点击展开选择"];
            [gcell configureTitle:@"未启用的主题" subtitle:sub expanded:_inactiveExpanded];
            gcell.selectionStyle = UITableViewCellSelectionStyleDefault;
            return gcell;
        }
        LKTThemeCell *cell = (LKTThemeCell *)[self reusableCellOfClass:[LKTThemeCell class] identifier:@"theme"];
        BOOL isActiveRow = (name != nil && [(_activeSet ?: [NSSet setWithArray:_activeThemes]) containsObject:name]);
        cell.selectionStyle = isActiveRow ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
        @try {
            NSDictionary *plist = LKTThemePlistForName(name) ?: @{};
            NSString *display = [plist[@"DisplayName"] isKindOfClass:[NSString class]] ? plist[@"DisplayName"] : name;
            NSString *root = LKTThemeDirectoryForName(name);
            NSDictionary *meta = root ? LKTThemeMetaCache()[root] : nil;
            if (!meta && root) {
                // v1.7.121：内存没有则读磁盘统计缓存（校验主题目录修改戳），避免每次进面板重扫数千文件
                NSDictionary *dm = LKTMetaDiskLookup(name, root);
                if (dm) { LKTThemeMetaCache()[root] = dm; meta = dm; }
            }
            UIImage *preview = _previewCache[name];
            if (!preview) {
                preview = LKTThemePreviewCache()[name];
                if (preview) _previewCache[name] = preview;
            }
            // v1.7.120：即使 meta 已缓存（第二次进入面板），只要预览图缺失也重新在后台生成。
            BOOL needMeta = (meta == nil);
            BOOL needPreview = (preview == nil);
            if (root && (needMeta || needPreview)) {
                // v1.7.38：主题资源数量统计/预览图生成放到后台线程，避免首次滑到列表底部
                // 在主线程递归扫描几千个 PNG 造成数秒卡顿；完成后回主线程刷新该行。
                if (![_pendingMeta containsObject:root]) {
                    [_pendingMeta addObject:root];
                    NSString *nm = name;
                    NSString *rt = root;
                    __weak typeof(self) weakSelf = self;
                    dispatch_async(LKTBackgroundQueue(), ^{
                        @autoreleasepool {
                            NSInteger ic = 0, uc = 0;
                            BOOL hm = NO;
                            UIImage *pv = nil;
                            @try {
                                if (needMeta) {
                                    ic = LKTCountImagesInDirectory([rt stringByAppendingPathComponent:@"Icons"])
                                       + LKTCountImagesInDirectory([rt stringByAppendingPathComponent:@"IconBundles"]);
                                    uc = LKTCountThemeUI(rt);
                                    hm = LKTThemeHasMask(rt);
                                }
                                pv = LKTPreviewImageForTheme(nm);
                            } @catch (NSException *e) { (void)e; }
                            dispatch_async(dispatch_get_main_queue(), ^{
                                if (needMeta) {
                                    NSDictionary *m = @{@"icons": @(ic), @"ui": @(uc), @"mask": @(hm)};
                                    LKTThemeMetaCache()[rt] = m;
                                    LKTMetaDiskStore(nm, rt, m);
                                }
                                // 预览图写入全局缓存，返回/重进面板时直接从缓存取，不再消失
                                if (pv) LKTThemePreviewCache()[nm] = pv;
                                typeof(self) strongSelf = weakSelf;
                                if (!strongSelf) return;
                                if (pv) strongSelf->_previewCache[nm] = pv;
                                [strongSelf->_pendingMeta removeObject:rt];
                                // v1.7.108：主题可能位于已启用列表或二级菜单中，按主题名定位当前行再刷新
                                NSInteger row = [strongSelf rowForThemeName:nm];
                                if (row != NSNotFound) {
                                    [strongSelf->_table reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:row inSection:LKTSectionThemes]]
                                                              withRowAnimation:UITableViewRowAnimationNone];
                                }
                            });
                        }
                    });
                }
                if (!meta) meta = @{@"icons": @(-1), @"ui": @(-1), @"mask": @NO};
            }
            NSInteger iconCount = [meta[@"icons"] integerValue];
            NSInteger uiCount = [meta[@"ui"] integerValue];
            BOOL hasMask = [meta[@"mask"] boolValue];
            BOOL metaPending = (iconCount < 0);
            NSDictionary *colors = [plist[@"Colors"] isKindOfClass:[NSDictionary class]] ? plist[@"Colors"] : @{};
            NSMutableString *subtitle = nil;
            if (metaPending) {
                subtitle = [NSMutableString stringWithFormat:@"%@ · 正在统计资源…", name];
            } else {
                subtitle = [NSMutableString stringWithFormat:@"%@ · %ld 个图标 · %ld 项配色",
                            name, (long)iconCount, (long)colors.count];
                if (uiCount > 0) [subtitle appendFormat:@" · %ld 张界面图", (long)uiCount];
                if (hasMask) [subtitle appendString:@" · 含遮罩"];
            }
            BOOL selected = isActiveRow;
            [cell configureTitle:display subtitle:subtitle preview:preview selected:selected];
        } @catch (NSException *e) {
            [cell configureTitle:name ?: @"未知主题" subtitle:@"资源包信息读取失败" preview:nil
                        selected:(name != nil && [_activeThemes containsObject:name])];
        }
        return cell;
    }
    if (indexPath.section == LKTSectionMore) {
        LKTGroupCell *cell = (LKTGroupCell *)[self reusableCellOfClass:[LKTGroupCell class] identifier:@"more"];
        BOOL sepOn = LKTReadPrefBool(@"RemoveSeparators");
        [cell configureTitle:@"神秘功能" subtitle:(sepOn ? @"全局分割线 · 已开启" : @"全局分割线") expanded:NO];
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        return cell;
    }
    LKTActionCell *cell = (LKTActionCell *)[self reusableCellOfClass:[LKTActionCell class] identifier:@"action"];
    if (indexPath.row == 0) {
        [cell configureTitle:@"导入主题" accent:[UIColor systemBlueColor]];
    } else if (indexPath.row == 1) {
        [cell configureTitle:@"重启桌面（刷新图标缓存）" accent:[UIColor systemRedColor]];
    } else {
        [cell configureTitle:@"查看诊断报告" accent:[UIColor systemBlueColor]];
    }
    return cell;
}

// v1.7.87：单元格透明，去掉白色卡片填充
- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    cell.backgroundColor = [UIColor clearColor];
    cell.contentView.backgroundColor = [UIColor clearColor];
    if (cell.backgroundView) cell.backgroundView.backgroundColor = [UIColor clearColor];
    cell.layer.cornerRadius = 0;
    // v1.7.121：clipsToBounds=YES，避免拖拽/快照时子视图内容（大预览图）溢出 cell 边界
    cell.clipsToBounds = YES;
}

- (UITableViewCell *)reusableCellOfClass:(Class)cls identifier:(NSString *)identifier {
    UITableViewCell *cell = [_table dequeueReusableCellWithIdentifier:identifier];
    if (!cell) cell = [[cls alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
    return cell;
}

#pragma mark 交互

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == LKTSectionThemes) {
        if (_themes.count == 0) return;
        BOOL isGroup = NO;
        NSString *name = [self themeNameForRow:indexPath.row isGroupRow:&isGroup];
        if (isGroup) {
            // 点击二级菜单：展开/收起未启用的主题
            _inactiveExpanded = !_inactiveExpanded;
            [_table reloadSections:[NSIndexSet indexSetWithIndex:LKTSectionThemes]
                  withRowAnimation:UITableViewRowAnimationAutomatic];
            return;
        }
        if (!name) return;
        // v1.7.120：点击主题行不再直接启用/替换主题；启用/停用必须左滑后点「启动」/「禁用」。
    } else if (indexPath.section == LKTSectionMore) {
        LKTMysteryController *vc = [[LKTMysteryController alloc] init];
        if (self.navigationController) {
            [self.navigationController pushViewController:vc animated:YES];
        } else {
            UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
            [self presentViewController:nav animated:YES completion:nil];
        }
    } else if (indexPath.section == LKTSectionActions) {
        if (indexPath.row == 0) {
            [self presentImportPicker];
        } else if (indexPath.row == 1) {
            [self respring];
        } else {
            [self showDiagnosticsReport];
        }
    }
}

#pragma mark 长按拖动排序

- (NSArray<UIDragItem *> *)tableView:(UITableView *)tableView
        itemsForBeginningDragSession:(id<UIDragSession>)session
                         atIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section != LKTSectionThemes || _themes.count == 0) return @[];
    BOOL isGroup = NO;
    NSString *name = [self themeNameForRow:indexPath.row isGroupRow:&isGroup];
    if (isGroup || !name) return @[];
    NSItemProvider *provider = [[NSItemProvider alloc] initWithObject:name];
    UIDragItem *item = [[UIDragItem alloc] initWithItemProvider:provider];
    item.localObject = name;
    return @[item];
}

- (BOOL)tableView:(UITableView *)tableView canHandleDropSession:(id<UIDropSession>)session {
    if (!session.localDragSession) return NO;
    id obj = session.items.firstObject.localObject;
    return [obj isKindOfClass:[NSString class]];
}

- (UITableViewDropProposal *)tableView:(UITableView *)tableView
                 dropSessionDidUpdate:(id<UIDropSession>)session
             withDestinationIndexPath:(NSIndexPath *)destinationIndexPath {
    UITableViewDropProposal *forbid =
        [[UITableViewDropProposal alloc] initWithDropOperation:UIDropOperationForbidden
                                                        intent:UITableViewDropIntentUnspecified];
    if (!session.localDragSession || !destinationIndexPath) return forbid;
    if (destinationIndexPath.section != LKTSectionThemes) return forbid;
    id obj = session.items.firstObject.localObject;
    if (![obj isKindOfClass:[NSString class]]) return forbid;
    NSString *name = (NSString *)obj;
    NSInteger activeCount = (NSInteger)_activeThemes.count;
    if ([(_activeSet ?: [NSSet setWithArray:_activeThemes]) containsObject:name]) {
        // 已启用主题只能在上方已启用区域内移动（含拖到最后一个之后）
        if (destinationIndexPath.row > activeCount) return forbid;
    } else {
        // 未启用主题只能在展开的二级菜单列表内移动
        if (!_inactiveExpanded) return forbid;
        NSInteger inactiveCount = (_inactiveThemes.count > 0) ? (NSInteger)_inactiveThemes.count
                                                              : (NSInteger)[self inactiveThemeNames].count;
        NSInteger start = activeCount + 1;
        if (destinationIndexPath.row < start ||
            destinationIndexPath.row > start + inactiveCount) return forbid;
    }
    return [[UITableViewDropProposal alloc] initWithDropOperation:UIDropOperationMove
                                                           intent:UITableViewDropIntentInsertAtDestinationIndexPath];
}

- (void)tableView:(UITableView *)tableView
    performDropWithCoordinator:(id<UITableViewDropCoordinator>)coordinator {
    UIDragItem *dragItem = coordinator.items.firstObject.dragItem;
    id obj = dragItem.localObject;
    if (![obj isKindOfClass:[NSString class]]) return;
    NSString *name = (NSString *)obj;
    NSIndexPath *dest = coordinator.destinationIndexPath;
    NSSet<NSString *> *actSet = _activeSet ?: [NSSet setWithArray:_activeThemes];

    if ([actSet containsObject:name]) {
        // v1.7.121：拖动排序改为「内存更新 + 局部 moveRow 动画 + 后台落盘」。
        // 旧实现在 performDrop 里同步写 4 次偏好文件 + loadState 重读加密偏好 + 全表 reloadData，
        // 每次松手都卡一下，且 reloadData 与 UIKit 拖拽收尾动画冲突导致预览错位/出现异常大图。
        NSInteger from = (NSInteger)[_activeThemes indexOfObject:name];
        if (from == NSNotFound) return;
        NSMutableArray<NSString *> *active = [_activeThemes mutableCopy];
        NSInteger to = dest ? dest.row : (NSInteger)active.count;
        [active removeObjectAtIndex:(NSUInteger)from];
        if (to < 0) to = 0;
        if (to > (NSInteger)active.count) to = (NSInteger)active.count;
        [active insertObject:name atIndex:(NSUInteger)to];
        if ([active isEqualToArray:_activeThemes]) return;
        NSArray<NSString *> *inactiveCopy = _inactiveThemes ?: @[];
        _activeThemes = [active copy];
        _activeSet = [NSSet setWithArray:_activeThemes];
        _themeName = _activeThemes.firstObject;
        NSMutableArray<NSString *> *ordered = [NSMutableArray arrayWithArray:_activeThemes];
        [ordered addObjectsFromArray:inactiveCopy];
        _themes = [ordered copy];
        if (from != to && to >= 0 && to < (NSInteger)_activeThemes.count) {
            [_table beginUpdates];
            [_table moveRowAtIndexPath:[NSIndexPath indexPathForRow:from inSection:LKTSectionThemes]
                           toIndexPath:[NSIndexPath indexPathForRow:to inSection:LKTSectionThemes]];
            [_table endUpdates];
        }
        NSArray *persistActive = _activeThemes;
        NSString *persistTheme = _themeName ?: @"";
        BOOL persistEnabled = _enabled;
        dispatch_async(LKTPrefsWriteQueue(), ^{
            @autoreleasepool {
                LKTWritePref(@"LKTThemes", persistActive);
                LKTWritePref(@"LKTTheme", persistTheme);
                LKTPublishState(persistEnabled, persistTheme.length ? persistTheme : nil);
            }
        });
        return;
    }

    NSMutableArray<NSString *> *inactive = [(_inactiveThemes ?: @[]) mutableCopy];
    NSInteger from = (NSInteger)[inactive indexOfObject:name];
    if (from == NSNotFound) return;
    NSInteger start = (NSInteger)_activeThemes.count + 1;
    NSInteger to = dest ? (dest.row - start) : (NSInteger)inactive.count;
    [inactive removeObjectAtIndex:(NSUInteger)from];
    if (to < 0) to = 0;
    if (to > (NSInteger)inactive.count) to = (NSInteger)inactive.count;
    [inactive insertObject:name atIndex:(NSUInteger)to];
    if ([inactive isEqualToArray:(_inactiveThemes ?: @[])]) return;
    _inactiveThemes = [inactive copy];
    NSMutableArray<NSString *> *ordered = [NSMutableArray arrayWithArray:_activeThemes];
    [ordered addObjectsFromArray:_inactiveThemes];
    _themes = [ordered copy];
    if (_inactiveExpanded && from != to) {
        NSInteger fromRow = start + from, toRow = start + to;
        [_table beginUpdates];
        [_table moveRowAtIndexPath:[NSIndexPath indexPathForRow:fromRow inSection:LKTSectionThemes]
                       toIndexPath:[NSIndexPath indexPathForRow:toRow inSection:LKTSectionThemes]];
        [_table endUpdates];
    }
    NSArray *persistInactive = _inactiveThemes;
    BOOL persistEnabled = _enabled;
    NSString *persistTheme = _themeName ?: @"";
    dispatch_async(LKTPrefsWriteQueue(), ^{
        @autoreleasepool {
            LKTWritePref(@"LKTThemeOrder", persistInactive);
            LKTPublishState(persistEnabled, persistTheme.length ? persistTheme : nil);
        }
    });
}

// v1.7.121：显式指定拖拽预览的裁剪路径，只绘制 cell 自身圆角区域，避免透明 cell 快照把
// 主题预览大图/背景内容带进拖拽浮层造成白色大块与错位。
- (UIDragPreviewParameters *)tableView:(UITableView *)tableView
 dragPreviewParametersForRowAtIndexPath:(NSIndexPath *)indexPath {
    UIDragPreviewParameters *params = [[UIDragPreviewParameters alloc] init];
    UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
    if (cell) {
        params.visiblePath = [UIBezierPath bezierPathWithRoundedRect:cell.bounds cornerRadius:16.0];
        params.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.82];
    }
    return params;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section != LKTSectionThemes || _themes.count == 0) return NO;
    BOOL isGroup = NO;
    NSString *name = [self themeNameForRow:indexPath.row isGroupRow:&isGroup];
    return (name != nil && !isGroup);
}

// v1.7.109：左滑操作按钮精简为「禁用」/「启动」
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
    trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (indexPath.section != LKTSectionThemes || _themes.count == 0) return nil;
    BOOL isGroup = NO;
    NSString *name = [self themeNameForRow:indexPath.row isGroupRow:&isGroup];
    if (isGroup || !name) return nil;
    BOOL active = [(_activeSet ?: [NSSet setWithArray:_activeThemes]) containsObject:name];
    __weak typeof(self) weakSelf = self;
    UIContextualAction *action = [UIContextualAction
        contextualActionWithStyle:(active ? UIContextualActionStyleDestructive : UIContextualActionStyleNormal)
                            title:(active ? @"禁用" : @"启动")
                          handler:^(UIContextualAction *a, UIView *sourceView, void (^completionHandler)(BOOL)) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            completionHandler(NO);
            return;
        }
        // 先结束侧滑动画，再刷新列表，避免在侧滑会话内直接 reloadData 引发列表异常
        completionHandler(YES);
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self2 = weakSelf;
            if (!self2) return;
            if (active) [self2 deactivateTheme:name];
            else [self2 activateTheme:name];
        });
    }];
    action.backgroundColor = active ? [UIColor systemRedColor] : [UIColor systemGreenColor];
    UISwipeActionsConfiguration *cfg = [UISwipeActionsConfiguration configurationWithActions:@[action]];
    cfg.performsFirstActionWithFullSwipe = NO;
    return cfg;
}

- (void)handleEnabledChanged:(BOOL)on {
    _enabled = on;
    // v1.7.120：打开总开关不再自动启用排在第一位的主题；切换主题必须左滑点「启动」。
    LKTWritePref(@"Enabled", @(on));
    LKTPublishState(_enabled, _themeName);
    [self loadState];
    [_table reloadData];
}

- (void)handleDiagnosticsChanged:(BOOL)on {
    _diagnostics = on;
    LKTWritePref(@"Diagnostics", @(on));
    if (on) {
        LKTGenerateAndWriteDiagnosticsReport();
        LKTPublishState(_enabled, _themeName);
        __weak typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (!weakSelf) return;
            [weakSelf reloadSpecifiers];
            if (LKTReadPrefBool(@"Diagnostics")) LKTGenerateAndWriteDiagnosticsReport();
        });
    } else {
        LKTPublishState(_enabled, _themeName);
        [LKTFileManager() removeItemAtPath:@"/var/jb/Library/LowKeyTheme/diag" error:NULL];
    }
    [self loadState];
    [_table reloadData];
}

- (void)showDiagnosticsReport {
    LKTFlushInjectedDiagnostics();
    LKTGenerateAndWriteDiagnosticsReport();
    NSString *report = LKTBuildDiagnosticsReport();
    NSString *shown = report.length > 3500 ? [[report substringToIndex:3500] stringByAppendingString:@"\n...(已截断，复制可获取全文)"] : report;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"诊断报告"
                                                                   message:shown
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"复制全文" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [UIPasteboard generalPasteboard].string = report;
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)activateTheme:(NSString *)name {
    if (!name || ![_themes containsObject:name]) return;
    if ([_activeThemes containsObject:name]) return;
    NSMutableArray<NSString *> *active = [_activeThemes mutableCopy] ?: [NSMutableArray array];
    // 后启动的资源包优先级更高，因此追加到末尾。
    [active addObject:name];
    _activeThemes = active;
    _themeName = active.firstObject;
    _enabled = YES;
    LKTWritePref(@"LKTThemes", _activeThemes);
    LKTWritePref(@"LKTTheme", _themeName ?: @"");
    LKTWritePref(@"Enabled", @(YES));
    LKTPublishState(_enabled, _themeName);
    [self loadState];
    [_table reloadData];
}

- (void)deactivateTheme:(NSString *)name {
    if (!name || ![_themes containsObject:name]) return;
    if (![_activeThemes containsObject:name]) return;
    NSMutableArray<NSString *> *active = [_activeThemes mutableCopy] ?: [NSMutableArray array];
    [active removeObject:name];
    _activeThemes = active;
    _themeName = active.firstObject;
    _enabled = active.count > 0;
    LKTWritePref(@"LKTThemes", _activeThemes);
    LKTWritePref(@"LKTTheme", _themeName ?: @"");
    LKTWritePref(@"Enabled", @(_enabled));
    LKTPublishState(_enabled, _themeName);
    [self loadState];
    [_table reloadData];
}

- (void)toggleTheme:(NSString *)name {
    if (!name || ![_themes containsObject:name]) return;
    if ([_activeThemes containsObject:name]) [self deactivateTheme:name];
    else [self activateTheme:name];
}

#pragma mark 导入主题

- (void)presentImportPicker {
    UTType *zipType = [UTType typeWithFilenameExtension:@"zip"];
    NSArray<UTType *> *types = zipType ? @[ zipType ] : @[];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    BOOL scoped = [url startAccessingSecurityScopedResource];

    NSError *readErr = nil;
    NSData *data = LKTReadPickedFile(url, &readErr);
    NSString *name = [[[url lastPathComponent] stringByDeletingPathExtension]
                      stringByReplacingOccurrencesOfString:@" " withString:@"_"];
    NSMutableString *safe = [NSMutableString string];
    for (NSUInteger i = 0; i < name.length; i++) {
        unichar ch = [name characterAtIndex:i];
        if ([[NSCharacterSet alphanumericCharacterSet] characterIsMember:ch] ||
            ch == '-' || ch == '_' || ch == '.') {
            [safe appendFormat:@"%C", ch];
        }
    }
    if (safe.length == 0) safe = [@"ImportedTheme" mutableCopy];

    NSError *err = nil;
    NSString *base = LKTImportBaseDirectory();
    BOOL ok = NO;
    if (!data) {
        NSString *detail = readErr.localizedDescription
            ? [NSString stringWithFormat:@"（%@）", readErr.localizedDescription] : @"";
        err = [NSError errorWithDomain:@"com.yg.lowkeytheme" code:1 userInfo:@{
            NSLocalizedDescriptionKey: [NSString stringWithFormat:
                @"无法读取所选 ZIP 文件%@。请先把文件下载到「文件」App 本机目录，或换一个 ZIP 再试。", detail]}];
    } else if (!base) {
        err = [NSError errorWithDomain:@"com.yg.lowkeytheme" code:1 userInfo:@{
            NSLocalizedDescriptionKey: @"无法写入主题目录（/var/jb/Library/LowKeyTheme/Themes 权限不足），请重新安装插件后再试。"}];
    } else {
        NSString *dest = [base stringByAppendingPathComponent:safe];
        ok = LKTUnzipDataNamed(data, dest, safe, &err);
    }

    if (scoped) [url stopAccessingSecurityScopedResource];

    if (ok) {
        // 导入即生效：追加到当前组合并自动开启总开关，不关闭其他已启动资源包。
        NSMutableArray<NSString *> *active = [_activeThemes mutableCopy] ?: [NSMutableArray array];
        [active removeObject:safe];
        [active addObject:safe];
        _activeThemes = active;
        _themeName = active.firstObject;
        _enabled = YES;
        LKTWritePref(@"LKTThemes", _activeThemes);
        LKTWritePref(@"LKTTheme", safe);
        LKTWritePref(@"Enabled", @(YES));
        [_previewCache removeAllObjects];
        [LKTThemePreviewCache() removeAllObjects];
        [LKTThemeMetaCache() removeAllObjects];
        LKTInvalidateThemeRegistry();
        LKTPublishState(_enabled, _themeName);
        [self loadState];
        [_table reloadData];

        NSDictionary *plist = LKTThemePlistForName(safe) ?: @{};
        NSString *display = [plist[@"DisplayName"] isKindOfClass:[NSString class]] ? plist[@"DisplayName"] : safe;
        NSString *message = [NSString stringWithFormat:@"主题「%@」已导入并立即生效。", display];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"导入成功"
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    } else {
        NSString *message = err.localizedDescription ?: @"ZIP 无法解析，请确认包含 theme.plist";
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"导入失败"
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}

#pragma mark 兼容与重启桌面

- (void)reloadSpecifiers {
    [self loadState];
    [_table reloadData];
}

- (void)reloadSpecifier:(id)specifier {
    [self reloadSpecifiers];
}

- (void)respring {
    // v1.7.121：重启前等待拖动排序的后台偏好写入完成，避免最后顺序丢失
    dispatch_sync(LKTPrefsWriteQueue(), ^{});
    NSMutableString *log = [NSMutableString string];
    // v1.7.37：清掉崩溃/超时熔断标记，允许这次重启桌面正常加载主题 hook
    [[NSFileManager defaultManager] removeItemAtPath:@"/var/jb/Library/LowKeyTheme/panic.flag" error:NULL];
    [[NSFileManager defaultManager] removeItemAtPath:@"/var/jb/Library/LowKeyTheme/boot.marker" error:NULL];
    // Spotlight 的图标由独立守护进程缓存；只重启 SpringBoard 会留下旧图标。
    // 先重启 splashboardd，launchd 会自动拉起新进程并读取多主题配置。
    NSString *searchKill = @"/var/jb/usr/bin/killall";
    if (![LKTFileManager() fileExistsAtPath:searchKill]) searchKill = @"/usr/bin/killall";
    if ([LKTFileManager() fileExistsAtPath:searchKill]) {
        char *searchArgs[] = {(char *)"killall", (char *)"-9", (char *)"splashboardd", NULL};
        pid_t searchPid = 0;
        int searchRc = posix_spawn(&searchPid, searchKill.fileSystemRepresentation, NULL, NULL, searchArgs, environ);
        [log appendFormat:@"重启 splashboardd : rc=%d\n", searchRc];
    }
    LKTKillInCallOnRespring(log);
    NSArray<NSArray *> *attempts = @[
        @[@"/var/jb/usr/bin/sbreload", @[@"sbreload"]],
        @[@"/usr/bin/sbreload",        @[@"sbreload"]],
        @[@"/var/jb/usr/bin/killall",  @[@"killall", @"-9", @"SpringBoard"]],
        @[@"/usr/bin/killall",         @[@"killall", @"-9", @"SpringBoard"]]
    ];
    for (NSArray *attempt in attempts) {
        NSString *path = (NSString *)attempt[0];
        NSArray *args = (NSArray *)attempt[1];
        if (![LKTFileManager() fileExistsAtPath:path]) {
            [log appendFormat:@"%@ : 不存在\n", path];
            continue;
        }
        char **argv = calloc(args.count + 1, sizeof(char *));
        if (!argv) {
            [log appendFormat:@"%@ : 内存分配失败\n", path];
            break;
        }
        for (NSUInteger i = 0; i < args.count; i++) argv[i] = (char *)[args[i] UTF8String];
        argv[args.count] = NULL;
        pid_t pid = 0;
        int rc = posix_spawn(&pid, [path UTF8String], NULL, NULL, argv, environ);
        free(argv);
        [log appendFormat:@"%@ : rc=%d\n", path, rc];
        if (rc == 0) break;
    }
    LKTDiagWrite(@"zz_respring.txt", log);
}

@end
