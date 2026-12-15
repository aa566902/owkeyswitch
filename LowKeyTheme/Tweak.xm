#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <CoreFoundation/CoreFoundation.h>
#include <notify.h>
#include <unistd.h>
#include <stdarg.h>
#include <string.h>
#include <math.h>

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
- (id)icon;
- (id)currentIcon;
@end

static BOOL          gEnabled    = NO;
static NSString     *gThemeRoot  = nil;
static NSArray<NSString *> *gThemeRoots = nil;
static NSDictionary *gColors     = nil;
static NSDictionary *gIconIndex  = nil;
static NSCache      *gColorCache = nil;
static NSCache      *gImageCache = nil;
static NSUInteger    gReloadCount = 0;
static NSUInteger    gIconHits = 0;
static BOOL          gDiagHitWritten = NO;
static NSDictionary<NSString *, NSString *> *gUIGlobalIndex = nil;
static NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *gUIBundleIndex = nil;
static NSDictionary<NSString *, NSString *> *gMaskIndex = nil;
static BOOL          gDiagEnabled = NO;
static BOOL          gExtraHooksInstalled = NO;
static NSMutableArray<NSString *> *gHookedNames = nil;
static NSMutableArray<NSString *> *gTrace = nil;
static BOOL          gTraceFull = NO;
static BOOL          gTraceEnabled = NO;
static NSString     *gProcName = nil;
static NSString     *gDiagSbhDump = nil;
static NSString     *gDiagIVDump = nil;
static NSString     *gDiagClock = nil;
static NSString     *gDiagMaskFiles = nil;
static NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *gStats = nil;

static void LKTWriteDiag(void);
static id LKTIconForView(id view);
static BOOL LKTThemeHasIconForBundle(NSString *bundleID);
static NSString *LKTClockDiag(void);
static NSUInteger LKTUICount(void);

// ---------- 颜色解析（带缓存） ----------
// v1.7.9：与设置面板 LKTColorFromHex 统一——兼容可选 # 前缀、大小写、
// 6 位 RRGGBB 与 8 位 AARRGGBB/RRGGBBAA。旧版强制 sscanf("#%02x...")，
// 导致写不带 # 的 RRGGBB 时配色在注入端解析失败（设置页预览正常、实际不换肤）。
static UIColor *LKTHexColor(NSString *hex) {
    if (![hex isKindOfClass:[NSString class]]) return nil;
    NSString *s = [hex stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([s hasPrefix:@"#"]) s = [s substringFromIndex:1];
    NSUInteger n = s.length;
    if (n != 6 && n != 8) return nil;
    for (NSUInteger i = 0; i < n; i++) {
        unichar ch = [s characterAtIndex:i];
        if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f') || (ch >= 'A' && ch <= 'F'))) return nil;
    }
    NSCache *cache = gColorCache;
    UIColor *cached = [cache objectForKey:s];
    if (cached) return cached;
    unsigned int v = 0;
    NSScanner *scanner = [NSScanner scannerWithString:s];
    if (![scanner scanHexInt:&v]) return nil;
    CGFloat a = 1.0;
    unsigned int rgb = v;
    if (n == 8) {
        // 常见写法 AARRGGBB；也兼容 RRGGBBAA（末两位为 alpha 且明显不是 0xFF）。
        unsigned int first = (v >> 24) & 0xFF;
        unsigned int last = v & 0xFF;
        if (last < first) {  // 视作 RRGGBBAA
            a = last / 255.0;
            rgb = (v >> 8) & 0xFFFFFF;
        } else {             // 视作 AARRGGBB
            a = first / 255.0;
            rgb = v & 0xFFFFFF;
        }
    }
    CGFloat r = ((rgb >> 16) & 0xFF) / 255.0;
    CGFloat g = ((rgb >> 8) & 0xFF) / 255.0;
    CGFloat b = (rgb & 0xFF) / 255.0;
    UIColor *c = [UIColor colorWithRed:r green:g blue:b alpha:a];
    [cache setObject:c forKey:s];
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

static NSArray<NSString *> *LKTReadStringArray(CFStringRef key) {
    CFTypeRef v = CFPreferencesCopyAppValue(key, LKT_PREFS_ID);
    if (!v) return @[];
    NSArray<NSString *> *out = @[];
    if (CFGetTypeID(v) == CFArrayGetTypeID()) {
        NSMutableArray<NSString *> *items = [NSMutableArray array];
        for (id item in (__bridge NSArray *)v) {
            if ([item isKindOfClass:[NSString class]] && ((NSString *)item).length > 0) {
                [items addObject:item];
            }
        }
        out = [items copy];
    }
    CFRelease(v);
    return out;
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

static BOOL LKTLooksLikeThemeDir(NSString *path) {
    NSFileManager *fm = [NSFileManager defaultManager];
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

static NSString *LKTThemeRootForName(NSString *name) {
    if (!LKTIsSafeName(name)) return nil;
    for (NSString *dir in LKTThemeDirectoryList()) {
        NSString *root = [dir stringByAppendingPathComponent:name];
        if (LKTLooksLikeThemeDir(root)) return root;
    }
    return nil;
}

static NSArray<NSString *> *LKTThemeNamesSorted(void) {
    NSMutableSet *seen = [NSMutableSet set];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *dir in LKTThemeDirectoryList()) {
        for (NSString *name in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
            if (LKTLooksLikeThemeDir([dir stringByAppendingPathComponent:name])) {
                [seen addObject:name];
            }
        }
    }
    return [[seen allObjects] sortedArrayUsingSelector:@selector(compare:)];
}

// ---------- 诊断文件（设置页可查看） ----------
static void LKTStat(NSString *name, BOOL hit) {
    if (!gDiagEnabled || name.length == 0) return;
    @synchronized(gStats) {
        if (!gStats) gStats = [NSMutableDictionary dictionary];
        NSMutableArray<NSNumber *> *a = gStats[name];
        if (!a) {
            a = [NSMutableArray arrayWithObjects:@0, @0, nil];
            gStats[name] = a;
        }
        a[0] = @(a[0].unsignedIntegerValue + 1);
        if (hit) a[1] = @(a[1].unsignedIntegerValue + 1);
    }
}

static void LKTTrace(NSString *fmt, ...) {
    if (!gDiagEnabled || !gTraceEnabled || gTraceFull) return;
    @autoreleasepool {
        va_list ap;
        va_start(ap, fmt);
        NSString *line = [[NSString alloc] initWithFormat:fmt arguments:ap];
        va_end(ap);
        if (!gTrace) gTrace = [NSMutableArray array];
        [gTrace addObject:line];
        if (gTrace.count >= 80) gTraceFull = YES;
        LKTWriteDiag();
    }
}

static NSString *LKTMethodDump(Class cls, NSString *keyword, NSUInteger maxCount) {
    if (!cls) return @"(无)";
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    Class c = cls;
    while (c && c != [NSObject class]) {
        unsigned int count = 0;
        Method *methods = class_copyMethodList(c, &count);
        for (unsigned int i = 0; i < count; i++) {
            NSString *name = NSStringFromSelector(method_getName(methods[i]));
            if (keyword.length > 0 &&
                [name.lowercaseString rangeOfString:keyword].location == NSNotFound) continue;
            const char *enc = method_getTypeEncoding(methods[i]);
            [out addObject:[NSString stringWithFormat:@"%@ %s", name, enc ? enc : "?"]];
        }
        free(methods);
        c = class_getSuperclass(c);
    }
    if (out.count > maxCount) {
        NSArray<NSString *> *cut = [out subarrayWithRange:NSMakeRange(0, maxCount)];
        return [[cut componentsJoinedByString:@"; "] stringByAppendingFormat:@"; ...(共%lu)", (unsigned long)out.count];
    }
    return [out componentsJoinedByString:@"; "];
}

static NSString *LKTCacheClassNames(void) {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    unsigned int num = 0;
    Class *classes = objc_copyClassList(&num);
    if (classes) {
        for (unsigned int i = 0; i < num; i++) {
            const char *n = class_getName(classes[i]);
            if (n && strstr(n, "IconImageCache")) {
                [names addObject:[NSString stringWithUTF8String:n]];
            }
        }
        free(classes);
    }
    return names.count ? [[names sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","] : @"(无)";
}

static void LKTPrepareDiagDumps(void) {
    @autoreleasepool {
        Class sbh = NSClassFromString(@"SBHIconImageCache");
        Class iv = NSClassFromString(@"SBIconImageView");
        gDiagSbhDump = sbh
            ? [NSString stringWithFormat:@"classes=%@ | image=%@ | icon=%@",
               LKTCacheClassNames(),
               LKTMethodDump(sbh, @"image", 40),
               LKTMethodDump(sbh, @"icon", 40)]
            : @"(无 SBHIconImageCache)";
        gDiagIVDump = iv
            ? [NSString stringWithFormat:@"ivClass=1 iconSel=%d setImageDirect=%d image=%@",
               class_getInstanceMethod(iv, NSSelectorFromString(@"icon")) != NULL ? 1 : 0,
               class_getInstanceMethod(iv, NSSelectorFromString(@"setImage:")) != NULL ? 1 : 0,
               LKTMethodDump(iv, @"image", 30)]
            : @"ivClass=0";
    }
}

static NSString *LKTClockDiag(void) {
    @autoreleasepool {
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        NSArray<NSString *> *classNames = @[@"SBClockApplicationIcon", @"SBClockApplicationIconImageView",
                                            @"SBClockIconView", @"SBClockIconImageView", @"SBCalendarApplicationIcon"];
        for (NSString *cn in classNames) {
            Class c = NSClassFromString(cn);
            if (!c) {
                [parts addObject:[NSString stringWithFormat:@"%@=0", cn]];
                continue;
            }
            Class sup = class_getSuperclass(c);
            [parts addObject:[NSString stringWithFormat:@"%@=1(sup=%@)", cn, sup ? NSStringFromClass(sup) : @"nil"]];
        }
        Class clockCls = NSClassFromString(@"SBClockApplicationIcon");
        if (clockCls) {
            [parts addObject:[NSString stringWithFormat:@"clockMethods=%@", LKTMethodDump(clockCls, @"image", 20)]];
        }
        Class clockIV = NSClassFromString(@"SBClockApplicationIconImageView");
        if (clockIV) {
            [parts addObject:[NSString stringWithFormat:@"clockIVMethods=%@", LKTMethodDump(clockIV, @"", 30)]];
        }
        [parts addObject:[NSString stringWithFormat:@"themeClock=%d",
                          LKTThemeHasIconForBundle(@"com.apple.mobiletimer") ? 1 : 0]];
        return [parts componentsJoinedByString:@" | "];
    }
}

static void LKTWriteDiag(void) {
    if (!gDiagEnabled) return;
    @autoreleasepool {
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm createDirectoryAtPath:LKT_DIAG_DIR withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *proc = gProcName;
        if (proc.length == 0) proc = [[NSProcessInfo processInfo] processName];
        if (proc.length == 0) proc = @"unknown";
        NSString *safe = [[proc componentsSeparatedByCharactersInSet:
                           [[NSCharacterSet alphanumericCharacterSet] invertedSet]]
                          componentsJoinedByString:@"_"];
        if (safe.length == 0) safe = @"unknown";
        Class sbhCls = NSClassFromString(@"SBHIconImageCache");
        BOOL hasSbhIcon = sbhCls && class_getInstanceMethod(sbhCls, NSSelectorFromString(@"iconImageForIcon:")) != NULL;
        BOOL hasSbhImage = sbhCls && class_getInstanceMethod(sbhCls, NSSelectorFromString(@"imageForIcon:")) != NULL;
        BOOL hasSbhWithOpts = sbhCls && class_getInstanceMethod(sbhCls, NSSelectorFromString(@"iconImageForIcon:withOptions:")) != NULL;
        NSString *rootsDesc = gThemeRoots.count ? [gThemeRoots componentsJoinedByString:@","] : @"(none)";
        NSMutableString *text = [NSMutableString stringWithFormat:
            @"proc=%@\npid=%d\nenabled=%d\nthemeCount=%lu\nroots=%@\ncolors=%lu\nicons=%lu\nui=%lu\nmask=%lu\nsbhClass=%d\nsbhIcon=%d\nsbhImage=%d\nsbhWithOpts=%d\nextraHooks=%d\nhooked=%@\nhit=%lu\nreload=%lu\n",
            proc, (int)getpid(), gEnabled ? 1 : 0, (unsigned long)gThemeRoots.count, rootsDesc,
            (unsigned long)gColors.count, (unsigned long)gIconIndex.count,
            (unsigned long)LKTUICount(), (unsigned long)gMaskIndex.count,
            sbhCls != nil ? 1 : 0, hasSbhIcon ? 1 : 0, hasSbhImage ? 1 : 0,
            hasSbhWithOpts ? 1 : 0, gExtraHooksInstalled ? 1 : 0,
            gHookedNames.count ? [gHookedNames componentsJoinedByString:@","] : @"(none)",
            (unsigned long)gIconHits, (unsigned long)gReloadCount];
        if (gDiagMaskFiles.length) [text appendFormat:@"maskFiles=%@\n", gDiagMaskFiles];
        if (gDiagSbhDump.length) [text appendFormat:@"sbhDump=%@\n", gDiagSbhDump];
        if (gDiagIVDump.length) [text appendFormat:@"ivDump=%@\n", gDiagIVDump];
        if (!gDiagClock) gDiagClock = LKTClockDiag();
        if (gDiagClock.length) [text appendFormat:@"clock=%@\n", gDiagClock];
        if (gStats.count > 0) {
            NSMutableArray<NSString *> *lines = [NSMutableArray array];
            NSArray<NSString *> *keys = [[gStats allKeys] sortedArrayUsingSelector:@selector(compare:)];
            for (NSString *k in keys) {
                NSArray<NSNumber *> *a = gStats[k];
                [lines addObject:[NSString stringWithFormat:@"%@ 总调用=%lu 命中=%lu", k,
                                  (unsigned long)a[0].unsignedIntegerValue,
                                  (unsigned long)a[1].unsignedIntegerValue]];
            }
            [text appendFormat:@"stats=%@\n", [lines componentsJoinedByString:@"; "]];
        }
        if (gTrace.count > 0) {
            [text appendFormat:@"trace(%lu):\n", (unsigned long)gTrace.count];
            for (NSString *l in gTrace) [text appendFormat:@"  %@\n", l];
        } else {
            [text appendString:@"trace=(空)\n"];
        }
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

static BOOL LKTIsGenericMaskName(NSString *filename) {
    NSString *key = LKTNormalizeIconName(filename);
    if (key.length == 0) return NO;
    return ([key isEqualToString:@"mask"] || [key isEqualToString:@"iconmask"] ||
            [key isEqualToString:@"appiconmask"] || [key isEqualToString:@"maskimage"] ||
            [key isEqualToString:@"iconmaskimage"] || [key isEqualToString:@"icon_mask"] ||
            [key hasPrefix:@"iconmask"] || [key hasPrefix:@"appiconmask"] ||
            [key hasPrefix:@"icon_mask"]);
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
        // IconBundles 里的 IconMask/AppIconMask 是遮罩资源，不是应用图标。
        if (LKTIsGenericMaskName(f)) continue;
        NSString *key = LKTNormalizeIconName(f);
        if (key.length == 0) continue;
        NSInteger score = LKTIconFileScore(f);
        NSNumber *old = scores[key];
        if (old && old.integerValue >= score) continue;
        paths[key] = full;
        scores[key] = @(score);
    }
}

// ---------- 主题 UI / Bundles / Mask 资源索引 ----------
static void LKTScanAssetDir(NSString *dir, NSString *bundleID, NSInteger depth,
                            NSMutableDictionary<NSString *, NSString *> *global,
                            NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSString *> *> *bundles) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *items = [[fm contentsOfDirectoryAtPath:dir error:NULL]
                                  sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *f in items) {
        if (f.length == 0 || [f hasPrefix:@"."]) continue;
        NSString *full = [dir stringByAppendingPathComponent:f];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:full isDirectory:&isDir] && isDir) {
            if (depth > 0) {
                NSString *bid = bundleID;
                if (!bid && [f.lowercaseString hasPrefix:@"com."]) bid = f.lowercaseString;
                LKTScanAssetDir(full, bid, depth - 1, global, bundles);
            }
            continue;
        }
        NSString *ext = f.pathExtension.lowercaseString;
        if (![ext isEqualToString:@"png"] && ![ext isEqualToString:@"jpg"] &&
            ![ext isEqualToString:@"jpeg"]) continue;
        // 遮罩文件由独立索引处理，避免误计为 UI 图片。
        if (LKTIsGenericMaskName(f)) continue;
        NSString *key = LKTNormalizeIconName(f);
        if (key.length == 0) continue;
        if (bundleID.length == 0) {
            NSString *old = global[key];
            if (!old || LKTIconFileScore(old.lastPathComponent) <= LKTIconFileScore(f)) {
                global[key] = full;
            }
        } else {
            NSMutableDictionary *d = bundles[bundleID];
            if (!d) { d = [NSMutableDictionary dictionary]; bundles[bundleID] = d; }
            NSString *old = d[key];
            if (!old || LKTIconFileScore(old.lastPathComponent) <= LKTIconFileScore(f)) {
                d[key] = full;
            }
        }
    }
}

static void LKTScanMaskDir(NSString *dir, NSInteger depth, NSMutableDictionary<NSString *, NSString *> *masks) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *items = [[fm contentsOfDirectoryAtPath:dir error:NULL]
                                  sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *f in items) {
        if (f.length == 0 || [f hasPrefix:@"."]) continue;
        NSString *full = [dir stringByAppendingPathComponent:f];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:full isDirectory:&isDir] && isDir) {
            if (depth > 0) LKTScanMaskDir(full, depth - 1, masks);
            continue;
        }
        if (![f.pathExtension.lowercaseString isEqualToString:@"png"]) continue;
        NSString *key = LKTNormalizeIconName(f);
        if (key.length == 0) continue;
        BOOL generic = LKTIsGenericMaskName(f);
        if (generic) {
            masks[@"*"] = full;
        } else {
            NSString *old = masks[key];
            if (!old || LKTIconFileScore(old.lastPathComponent) <= LKTIconFileScore(f)) {
                masks[key] = full;
            }
        }
    }
    // 某些资源包在 Mask/ 里只放一张自定义名称的 png（例如“缺角.png”）。
    // 若该目录没有通用名文件，则把唯一图片当作全局遮罩。
    if (masks.count == 0) {
        NSMutableArray<NSString *> *images = [NSMutableArray array];
        for (NSString *f in items) {
            if ([f.pathExtension.lowercaseString isEqualToString:@"png"] &&
                ![f hasPrefix:@"."]) [images addObject:f];
        }
        if (images.count == 1) masks[@"*"] = [dir stringByAppendingPathComponent:images.firstObject];
    }
}

static void LKTScanLooseMaskFiles(NSString *root, NSMutableDictionary<NSString *, NSString *> *masks) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    for (NSString *sub in [fm contentsOfDirectoryAtPath:root error:NULL]) {
        if ([sub hasPrefix:@"."]) continue;
        NSString *full = [root stringByAppendingPathComponent:sub];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:full isDirectory:&isDir]) continue;
        if (!isDir) {
            if ([sub.pathExtension.lowercaseString isEqualToString:@"png"] &&
                LKTIsGenericMaskName(sub)) masks[@"*"] = full;
            continue;
        }
        NSString *low = sub.lowercaseString;
        if ([low isEqualToString:@"bundles"]) {
            for (NSString *bd in [fm contentsOfDirectoryAtPath:full error:NULL]) {
                NSString *bdir = [full stringByAppendingPathComponent:bd];
                BOOL bdDir = NO;
                if (![fm fileExistsAtPath:bdir isDirectory:&bdDir] || !bdDir) continue;
                for (NSString *f in [fm contentsOfDirectoryAtPath:bdir error:NULL]) {
                    if ([f.pathExtension.lowercaseString isEqualToString:@"png"] &&
                        LKTIsGenericMaskName(f)) masks[@"*"] = [bdir stringByAppendingPathComponent:f];
                }
            }
        } else if ([low isEqualToString:@"icons"] || [low isEqualToString:@"iconbundles"] ||
                   [low isEqualToString:@"ui"] || [low isEqualToString:@"uiimages"]) {
            for (NSString *f in [fm contentsOfDirectoryAtPath:full error:NULL]) {
                NSString *path = [full stringByAppendingPathComponent:f];
                BOOL fileIsDir = NO;
                if ([fm fileExistsAtPath:path isDirectory:&fileIsDir] && fileIsDir) continue;
                if ([f.pathExtension.lowercaseString isEqualToString:@"png"]) {
                    if (LKTIsGenericMaskName(f)) masks[@"*"] = path;
                    else [candidates addObject:path];
                }
            }
        }
    }
    // 纯遮罩包经常只有一张图片，但文件名不叫 Mask；导入器还可能为它自动
    // 生成最小 theme.plist。因此按资源包名称 + 唯一图片识别，不依赖 plist。
    NSString *rootName = root.lastPathComponent.lowercaseString;
    if (masks[@"*"] == nil && candidates.count == 1 &&
        ([rootName rangeOfString:@"mask"].location != NSNotFound ||
         [rootName rangeOfString:@"遮罩"].location != NSNotFound)) {
        masks[@"*"] = candidates.firstObject;
    }
}

static NSUInteger LKTUICount(void) {
    NSUInteger n = gUIGlobalIndex.count;
    for (NSString *k in gUIBundleIndex) n += [gUIBundleIndex[k] count];
    return n;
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
    gThemeRoots = @[];
    gColors = nil;

    BOOL enabled = LKTReadBool(CFSTR("Enabled"));
    NSMutableArray<NSString *> *selectedNames = [NSMutableArray array];

    // 多主题：LKTThemes 保存启动顺序；兼容旧版单主题 LKTTheme。
    for (NSString *name in LKTReadStringArray(CFSTR("LKTThemes"))) {
        if (LKTIsSafeName(name) && ![selectedNames containsObject:name]) [selectedNames addObject:name];
    }
    if (selectedNames.count == 0) {
        NSString *legacy = LKTReadString(CFSTR("LKTTheme"));
        if (LKTIsSafeName(legacy)) [selectedNames addObject:legacy];
    }

    // notifyd 状态仅能编码单主题，作为旧版/沙盒兼容兜底。
    if (selectedNames.count == 0) {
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
                if ((index - 1) < names.count) [selectedNames addObject:names[index - 1]];
                enabled = YES;
            } else if (flag == 2) {
                enabled = NO;
            }
        }
    }

    NSMutableArray<NSString *> *roots = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSString *> *mergedColors = [NSMutableDictionary dictionary];
    if (enabled) {
        for (NSString *name in selectedNames) {
            NSString *root = LKTThemeRootForName(name);
            if (!root) continue;
            [roots addObject:root];
            NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:
                                   [root stringByAppendingPathComponent:@"theme.plist"]];
            NSDictionary *colors = [plist isKindOfClass:[NSDictionary class]] ? plist[@"Colors"] : nil;
            if ([colors isKindOfClass:[NSDictionary class]]) [mergedColors addEntriesFromDictionary:colors];
        }
    }

    gThemeRoots = [roots copy];
    gThemeRoot = roots.firstObject;
    gColors = mergedColors.count ? mergedColors : nil;
    gEnabled = roots.count > 0;

    // 合并所有已启动主题/资源包：后启动的同名资源覆盖先启动的。
    NSMutableDictionary<NSString *, NSString *> *paths = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *uiGlobal = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSString *> *> *uiBundles = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *masks = [NSMutableDictionary dictionary];

    for (NSString *root in roots) {
        NSFileManager *fm = [NSFileManager defaultManager];

        NSMutableDictionary *rootPaths = [NSMutableDictionary dictionary];
        NSMutableDictionary *rootScores = [NSMutableDictionary dictionary];
        for (NSString *sub in [fm contentsOfDirectoryAtPath:root error:NULL]) {
            NSString *lower = sub.lowercaseString;
            if ([lower isEqualToString:@"icons"] || [lower isEqualToString:@"iconbundles"]) {
                LKTScanIconDir([root stringByAppendingPathComponent:sub], rootPaths, rootScores, 1);
            }
        }

        NSMutableDictionary<NSString *, NSString *> *rootUIGlobal = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSString *> *> *rootUIBundles = [NSMutableDictionary dictionary];
        NSMutableDictionary<NSString *, NSString *> *rootMasks = [NSMutableDictionary dictionary];
        for (NSString *sub in [fm contentsOfDirectoryAtPath:root error:NULL]) {
            NSString *low = sub.lowercaseString;
            NSString *full = [root stringByAppendingPathComponent:sub];
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:full isDirectory:&isDir] || !isDir) continue;
            if ([low isEqualToString:@"ui"] || [low isEqualToString:@"uiimages"]) {
                LKTScanAssetDir(full, nil, 2, rootUIGlobal, rootUIBundles);
            } else if ([low isEqualToString:@"bundles"]) {
                for (NSString *bd in [fm contentsOfDirectoryAtPath:full error:NULL]) {
                    NSString *bdir = [full stringByAppendingPathComponent:bd];
                    BOOL bdDir = NO;
                    if ([fm fileExistsAtPath:bdir isDirectory:&bdDir] && bdDir) {
                        LKTScanAssetDir(bdir, bd.lowercaseString, 3, rootUIGlobal, rootUIBundles);
                    }
                }
            } else if ([low isEqualToString:@"mask"] || [low isEqualToString:@"masks"] ||
                       [low isEqualToString:@"iconmask"] || [low isEqualToString:@"maskimages"]) {
                LKTScanMaskDir(full, 2, rootMasks);
            }
        }
        // 兼容 IconBundles/IconMask.png、Bundles/.../IconMask.png 等散放格式。
        LKTScanLooseMaskFiles(root, rootMasks);
        NSString *rootName = root.lastPathComponent.lowercaseString;
        if (rootMasks[@"*"] && rootPaths.count == 1 &&
            ([rootName rangeOfString:@"mask"].location != NSNotFound ||
             [rootName rangeOfString:@"遮罩"].location != NSNotFound) &&
            [[rootPaths allValues] containsObject:rootMasks[@"*"]]) {
            [rootPaths removeAllObjects];
            [rootScores removeAllObjects];
        }
        [paths addEntriesFromDictionary:rootPaths];
        [uiGlobal addEntriesFromDictionary:rootUIGlobal];
        for (NSString *bid in rootUIBundles) {
            NSMutableDictionary *dest = uiBundles[bid];
            if (!dest) { dest = [NSMutableDictionary dictionary]; uiBundles[bid] = dest; }
            [dest addEntriesFromDictionary:rootUIBundles[bid]];
        }
        [masks addEntriesFromDictionary:rootMasks];
    }

    // Bundles/com.apple.springboard/IconMask*.png 也作为全局图标遮罩
    NSDictionary<NSString *, NSString *> *sbUI = uiBundles[@"com.apple.springboard"];
    if (sbUI && !masks[@"*"]) {
        for (NSString *mk in @[@"iconmask", @"appiconmask", @"mask", @"iconmaskimage"]) {
            if (sbUI[mk]) { masks[@"*"] = sbUI[mk]; break; }
        }
    }
    gIconIndex = [paths copy];
    gUIGlobalIndex = [uiGlobal copy];
    gUIBundleIndex = [uiBundles copy];
    gMaskIndex = [masks copy];
    gDiagMaskFiles = gMaskIndex.count
        ? [[[gMaskIndex allValues] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" | "]
        : nil;

    gDiagClock = nil;
    gReloadCount++;
    gIconHits = 0;
    gDiagHitWritten = NO;
    if (!gTrace) gTrace = [NSMutableArray array];
    [gTrace removeAllObjects];
    gTraceFull = NO;
    if (!gStats) gStats = [NSMutableDictionary dictionary];
    @synchronized(gStats) { [gStats removeAllObjects]; }
    [gColorCache removeAllObjects];
    [gImageCache removeAllObjects];
    LKTWriteDiag();
}

static UIColor *LKTColor(NSString *key, UIColor *fallback) {
    if (gThemeRoots.count == 0 || !gColors) return fallback;
    UIColor *c = LKTHexColor(gColors[key]);
    return c ?: fallback;
}

// ---------- 主题 UI 图片路径（UI / UIImages / Bundles 索引查找） ----------
static NSString *LKTUIPathForNameInBundle(NSString *name, NSString *bundleID) {
    if (gThemeRoots.count == 0 || ![name isKindOfClass:[NSString class]] || name.length == 0) return nil;
    if (gUIGlobalIndex.count == 0 && gUIBundleIndex.count == 0) return nil;
    NSString *stem = [[name lastPathComponent] stringByDeletingPathExtension];
    if (stem.length == 0) return nil;
    NSString *key = LKTNormalizeIconName(stem);
    if (key.length == 0) return nil;
    NSString *bid = [bundleID isKindOfClass:[NSString class]] ? bundleID.lowercaseString : nil;
    if (bid.length > 0) {
        NSString *p = gUIBundleIndex[bid][key];
        if (p) return p;
    }
    NSString *p = gUIGlobalIndex[key];
    if (p) return p;
    // 当前进程主 bundle 兜底（例如图片实际从 UIKit bundle 加载，但主题放在 Bundles/com.apple.springboard/）
    NSString *mainBid = [NSBundle mainBundle].bundleIdentifier.lowercaseString;
    if (mainBid.length > 0 && ![mainBid isEqualToString:bid]) {
        NSString *q = gUIBundleIndex[mainBid][key];
        if (q) return q;
    }
    return nil;
}

// ---------- 主题图标遮罩（Mask / Masks / IconMask 目录） ----------
static UIImage *LKTIconMaskForBundle(NSString *bundleID) {
    if (!gMaskIndex.count) return nil;
    NSString *path = nil;
    if ([bundleID isKindOfClass:[NSString class]] && bundleID.length > 0) {
        path = gMaskIndex[bundleID.lowercaseString];
    }
    if (!path) path = gMaskIndex[@"*"];
    if (!path) return nil;
    NSString *cacheKey = [@"mask:" stringByAppendingString:path];
    id cached = [gImageCache objectForKey:cacheKey];
    if (cached) return [cached isKindOfClass:[UIImage class]] ? cached : nil;
    UIImage *img = [UIImage imageWithContentsOfFile:path];
    if (img) [gImageCache setObject:img forKey:cacheKey];
    return img;
}

// ---------- 主题图标：索引查找 + 直接探测兜底 ----------
// 仅检查主题里是否存在该 bundle 的图标，不加载图片、不写缓存（供诊断用）
static BOOL LKTThemeHasIconForBundle(NSString *bundleID) {
    if (gThemeRoots.count == 0 || ![bundleID isKindOfClass:[NSString class]] || bundleID.length == 0) return NO;
    if (gIconIndex[bundleID.lowercaseString]) return YES;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *suffixes = @[@"@3x.png", @"-large.png", @"@2x.png", @".png"];
    for (NSString *root in gThemeRoots) {
        for (NSString *sub in @[@"Icons", @"IconBundles"]) {
            NSString *dir = [root stringByAppendingPathComponent:sub];
            for (NSString *suf in suffixes) {
                NSString *p = [dir stringByAppendingPathComponent:[bundleID stringByAppendingString:suf]];
                if ([fm fileExistsAtPath:p]) return YES;
            }
        }
    }
    return NO;
}

static UIImage *LKTIconForBundle(NSString *bundleID) {
    if (gThemeRoots.count == 0 || ![bundleID isKindOfClass:[NSString class]] || bundleID.length == 0) return nil;
    NSString *key = bundleID.lowercaseString;
    NSString *cacheKey = [@"icon:" stringByAppendingString:key];
    id cached = [gImageCache objectForKey:cacheKey];
    if (cached) return [cached isKindOfClass:[UIImage class]] ? cached : nil;

    NSString *path = gIconIndex[key];
    if (!path) {
        // 兜底：按启动顺序从后向前直接探测 Icons / IconBundles。
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray<NSString *> *suffixes = @[@"@3x.png", @"-large.png", @"@2x.png", @".png"];
        for (NSString *root in [[gThemeRoots reverseObjectEnumerator] allObjects]) {
            for (NSString *sub in @[@"Icons", @"IconBundles"]) {
                NSString *dir = [root stringByAppendingPathComponent:sub];
                for (NSString *suf in suffixes) {
                    NSString *p = [dir stringByAppendingPathComponent:[bundleID stringByAppendingString:suf]];
                    if ([fm fileExistsAtPath:p]) { path = p; break; }
                }
                if (path) break;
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
static UIImage *LKTImageNamedWithBundle(NSString *name, NSString *bundleID) {
    if (gThemeRoots.count == 0 || ![name isKindOfClass:[NSString class]] || name.length == 0) return nil;
    if (gUIGlobalIndex.count == 0 && gUIBundleIndex.count == 0) return nil;
    NSString *bid = [bundleID isKindOfClass:[NSString class]] ? bundleID.lowercaseString : @"";
    NSCache *cache = gImageCache;
    NSString *cacheKey = [NSString stringWithFormat:@"ui:%@|%@", bid ?: @"", name];
    id cached = [cache objectForKey:cacheKey];
    if (cached) return [cached isKindOfClass:[UIImage class]] ? cached : nil;
    NSString *path = LKTUIPathForNameInBundle(name, bundleID);
    UIImage *img = path ? LKTLoadImageAtPath(path, NO) : nil;
    [cache setObject:(img ?: (id)[NSNull null]) forKey:cacheKey];
    return img;
}

static UIImage *LKTImageNamed(NSString *name) {
    return LKTImageNamedWithBundle(name, nil);
}

// ---------- 从 SBIcon 取 bundleID（兼容多个 iOS 版本属性） ----------
static NSString *LKTBundleIDForIcon(id icon) {
    if (!icon) return nil;
    if ([icon isKindOfClass:[NSString class]]) return (NSString *)icon;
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
    // KVC 兜底（覆盖不同 iOS 版本里私有 ivar / getter 命名）
    for (NSString *key in @[@"applicationBundleID", @"bundleIdentifier", @"leafIdentifier",
                            @"displayIdentifier", @"iconIdentifier"]) {
        @try {
            id v = [icon valueForKey:key];
            if ([v isKindOfClass:[NSString class]] && ((NSString *)v).length > 0) return (NSString *)v;
        } @catch (NSException *e) { (void)e; }
    }
    return nil;
}

// ---------- 运行时通用图标缓存 hook（适配不同 iOS 版本 SBHIconImageCache 方法名） ----------
typedef struct {
    __unsafe_unretained Class cls;
    SEL sel;
    IMP orig;
    int argc;
} LKTHookSlot;

static LKTHookSlot gSlots[256];
static int gSlotCount = 0;

// v1.7.9 安全修复：彻底废弃 LKTOrigFor 按 [self class] 动态深度查找原实现的做法。
// 旧方案在“父类与子类同名方法都被 hook”时会无限递归：子类原实现里的 [super ...]
// 重入父类 hook，LKTOrigFor 又按 self 的动态类取回子类原 IMP，形成环 -> 安全模式崩溃。
// 现在每个 (class, selector) 用 imp_implementationWithBlock 生成独立 IMP，block 捕获
// 自己的原实现 orig，[super ...] 只会沿继承链走到父类的 orig，永不绕回子类。
// gSlots/gSlotCount 仅保留用于诊断计数，不再参与原实现查找。

// 主题未启用时零开销直通：避免每次图标取图都做 bundleID 的 KVC 遍历。
// 注意 gEnabled 由热重载实时更新，因此这些 hook 现在无条件安装也能正确门控。
// orig 由每个 block 捕获并显式传入，绝不再按 self 动态查找，避免父子 hook 递归。
static id LKTIconCacheHook1(id self, SEL _cmd, id arg1, IMP orig) {
    if (!gEnabled || gThemeRoots.count == 0) {
        if (orig) return ((id (*)(id, SEL, id))(void *)orig)(self, _cmd, arg1);
        return nil;
    }
    NSString *bid = LKTBundleIDForIcon(arg1);
    UIImage *themed = LKTIconForBundle(bid);
    LKTStat([NSString stringWithFormat:@"%@.%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd)], themed != nil);
    if (gDiagEnabled && gTraceEnabled) {
        LKTTrace(@"cache %@.%@ arg=%@ bid=%@ match=%d",
                 NSStringFromClass([self class]), NSStringFromSelector(_cmd),
                 [arg1 isKindOfClass:[NSString class]] ? arg1 : NSStringFromClass([arg1 class]),
                 bid ?: @"?", themed ? 1 : 0);
    }
    if (themed) return themed;
    return orig ? ((id (*)(id, SEL, id))(void *)orig)(self, _cmd, arg1) : nil;
}

static id LKTIconCacheHook2(id self, SEL _cmd, id arg1, id arg2, IMP orig) {
    if (!gEnabled || gThemeRoots.count == 0) {
        if (orig) return ((id (*)(id, SEL, id, id))(void *)orig)(self, _cmd, arg1, arg2);
        return nil;
    }
    NSString *bid = LKTBundleIDForIcon(arg1);
    UIImage *themed = LKTIconForBundle(bid);
    LKTStat([NSString stringWithFormat:@"%@.%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd)], themed != nil);
    if (gDiagEnabled && gTraceEnabled) {
        LKTTrace(@"cache %@.%@ arg=%@ arg2=%@ bid=%@ match=%d",
                 NSStringFromClass([self class]), NSStringFromSelector(_cmd),
                 [arg1 isKindOfClass:[NSString class]] ? arg1 : NSStringFromClass([arg1 class]),
                 [arg2 isKindOfClass:[NSString class]] ? arg2 : NSStringFromClass([arg2 class]),
                 bid ?: @"?", themed ? 1 : 0);
    }
    if (themed) return themed;
    return orig ? ((id (*)(id, SEL, id, id))(void *)orig)(self, _cmd, arg1, arg2) : nil;
}

static BOOL LKTIsObjectIconSignature(Method m, int *outArgc) {
    const char *types = method_getTypeEncoding(m);
    if (!types) return NO;
    @try {
        NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:types];
        if (!sig) return NO;
        const char *ret = sig.methodReturnType;
        if (!ret || ret[0] != '@') return NO;
        NSUInteger n = sig.numberOfArguments;
        if (n < 2 || n > 4) return NO;
        for (NSUInteger i = 2; i < n; i++) {
            const char *t = [sig getArgumentTypeAtIndex:i];
            if (!t || t[0] != '@') return NO;
        }
        *outArgc = (int)(n - 2);
        return YES;
    } @catch (NSException *e) {
        (void)e;
        return NO;
    }
}

static BOOL LKTSelectorLooksLikeIconImage(NSString *sel) {
    NSString *lower = sel.lowercaseString;
    if ([lower hasPrefix:@"set"] || [lower hasPrefix:@"purge"] || [lower hasPrefix:@"begin"] || [lower hasPrefix:@"end"]) return NO;
    if ([lower rangeOfString:@"imageforicon"].location != NSNotFound) return YES;
    if ([lower rangeOfString:@"iconimagefor"].location != NSNotFound) return YES;
    if ([lower rangeOfString:@"imageforapplication"].location != NSNotFound) return YES;
    return NO;
}

static void LKTInstallIconCacheHooks(void) {
    unsigned int num = 0;
    Class *classes = objc_copyClassList(&num);
    if (!classes) return;
    if (!gHookedNames) gHookedNames = [NSMutableArray array];
    for (unsigned int i = 0; i < num; i++) {
        Class cls = classes[i];
        const char *cn = class_getName(cls);
        if (!cn || !strstr(cn, "IconImageCache")) continue;
        unsigned int mcount = 0;
        Method *methods = class_copyMethodList(cls, &mcount);
        for (unsigned int j = 0; j < mcount; j++) {
            SEL sel = method_getName(methods[j]);
            NSString *name = NSStringFromSelector(sel);
            if (!LKTSelectorLooksLikeIconImage(name)) continue;
            int argc = 0;
            if (!LKTIsObjectIconSignature(methods[j], &argc)) continue;
            if (argc != 1 && argc != 2) continue;  // 仅处理已知签名的缓存取图方法
            if (gSlotCount >= 256) break;
            // 只 hook 该类“自己实现”的方法（class_copyMethodList 保证），继承来的方法
            // 由父类那份 hook 处理，避免同一 selector 在父子两处重复安装。
            IMP orig = method_getImplementation(methods[j]);
            if (!orig) continue;
            IMP repl = NULL;
            if (argc == 1) {
                id (^blk)(id, id) = ^id(id self, id arg1) {
                    return LKTIconCacheHook1(self, sel, arg1, orig);
                };
                repl = imp_implementationWithBlock([blk copy]);
            } else {
                id (^blk)(id, id, id) = ^id(id self, id arg1, id arg2) {
                    return LKTIconCacheHook2(self, sel, arg1, arg2, orig);
                };
                repl = imp_implementationWithBlock([blk copy]);
            }
            method_setImplementation(methods[j], repl);
            gSlots[gSlotCount].cls = cls;
            gSlots[gSlotCount].sel = sel;
            gSlots[gSlotCount].orig = orig;
            gSlots[gSlotCount].argc = argc;
            gSlotCount++;
            [gHookedNames addObject:[NSString stringWithFormat:@"%s.%@/%d", cn, name, argc]];
            gExtraHooksInstalled = YES;
        }
        free(methods);
    }
    free(classes);
}

// ---------- SBIconImageView 取图方法 hook（generateImage 等直接返回主题图） ----------
static char LKTMaskLayerKey;

static void LKTClearThemeMask(id view) {
    if (!view) return;
    if (!objc_getAssociatedObject(view, &LKTMaskLayerKey)) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            if (![view isKindOfClass:[UIView class]]) return;
            UIView *v = (UIView *)view;
            CALayer *old = objc_getAssociatedObject(v, &LKTMaskLayerKey);
            if (old) {
                if (v.layer.mask == old) v.layer.mask = nil;
                objc_setAssociatedObject(v, &LKTMaskLayerKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        } @catch (NSException *e) { (void)e; }
    });
}

static void LKTApplyThemeMask(id view, NSString *bid) {
    if (!view) return;
    if (!gMaskIndex.count) {
        LKTClearThemeMask(view);
        return;
    }
    UIImage *mask = LKTIconMaskForBundle(bid);
    if (!mask) {
        LKTClearThemeMask(view);
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            if (![view isKindOfClass:[UIView class]]) return;
            UIView *v = (UIView *)view;
            CALayer *old = objc_getAssociatedObject(v, &LKTMaskLayerKey);
            if (old && v.layer.mask == old) {
                old.frame = v.bounds;
                return;
            }
            CALayer *maskLayer = [CALayer layer];
            maskLayer.contents = (__bridge id)mask.CGImage;
            maskLayer.contentsGravity = kCAGravityResize;
            maskLayer.frame = v.bounds;
            v.layer.mask = maskLayer;
            objc_setAssociatedObject(v, &LKTMaskLayerKey, maskLayer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        } @catch (NSException *e) { (void)e; }
    });
}

static id LKTIconViewImageGetterHook(id self, SEL _cmd, IMP orig) {
    if (!gEnabled || gThemeRoots.count == 0) {
        if (gMaskIndex.count) LKTClearThemeMask(self);
        if (orig) return ((id (*)(id, SEL))(void *)orig)(self, _cmd);
        return nil;
    }
    id icon = LKTIconForView(self);
    NSString *bid = icon ? LKTBundleIDForIcon(icon) : nil;
    UIImage *themed = LKTIconForBundle(bid);
    NSString *statName = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd)];
    LKTStat(statName, themed != nil);
    if (gDiagEnabled && gTraceEnabled) {
        LKTTrace(@"IV.%@ iconCls=%@ bid=%@ match=%d",
                 NSStringFromSelector(_cmd),
                 icon ? NSStringFromClass([icon class]) : @"(nil)",
                 bid ?: @"?", themed ? 1 : 0);
    }
    if (themed) {
        LKTApplyThemeMask(self, bid);
        return themed;
    }
    if (gMaskIndex.count) LKTClearThemeMask(self);
    return orig ? ((id (*)(id, SEL))(void *)orig)(self, _cmd) : nil;
}

static void LKTInstallIconViewHooks(void) {
    Class ivCls = NSClassFromString(@"SBIconImageView");
    if (!ivCls) return;
    NSArray<NSString *> *sels = @[@"generateImage", @"displayedImage", @"contentsImage",
                                  @"squareContentsImage", @"_generateSquareContentsImage"];
    unsigned int num = 0;
    Class *classes = objc_copyClassList(&num);
    if (!classes) return;
    for (unsigned int i = 0; i < num; i++) {
        Class cls = classes[i];
        // v1.7.9：范围放宽到基类 + 所有后代类（覆盖时钟等自定义图标视图）。
        // 递归问题已由“每方法独立 block 捕获自身 orig”根治，不再需要靠缩小范围规避。
        // class_copyMethodList 只返回该类自己实现的方法，继承方法由父类那份 hook 处理。
        if (![cls isSubclassOfClass:ivCls]) continue;
        unsigned int mcount = 0;
        Method *methods = class_copyMethodList(cls, &mcount);
        for (unsigned int j = 0; j < mcount; j++) {
            SEL sel = method_getName(methods[j]);
            NSString *name = NSStringFromSelector(sel);
            if (![sels containsObject:name]) continue;
            int argc = 99;
            if (!LKTIsObjectIconSignature(methods[j], &argc) || argc != 0) continue;
            if (gSlotCount >= 256) break;
            IMP orig = method_getImplementation(methods[j]);
            if (!orig) continue;
            SEL capturedSel = sel;
            id (^blk)(id) = ^id(id self) {
                return LKTIconViewImageGetterHook(self, capturedSel, orig);
            };
            method_setImplementation(methods[j], imp_implementationWithBlock([blk copy]));
            gSlots[gSlotCount].cls = cls;
            gSlots[gSlotCount].sel = sel;
            gSlots[gSlotCount].orig = orig;
            gSlots[gSlotCount].argc = 0;
            gSlotCount++;
            [gHookedNames addObject:[NSString stringWithFormat:@"%s.%@/0", class_getName(cls), name]];
            gExtraHooksInstalled = YES;
        }
        free(methods);
    }
    free(classes);
}

// ---------- 应用图标模型层 hook（仅精确 hook SBLeafIcon / SBApplicationIcon，与 SnowBoard 一致，严格校验签名） ----------
typedef struct {
    CGSize size;
    CGFloat scale;
    CGFloat continuousCornerRadius;
} LKTIconImageInfo;

static BOOL LKTIsIconInfoMethod(Method m) {
    const char *types = method_getTypeEncoding(m);
    if (!types) return NO;
    @try {
        NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:types];
        if (!sig || sig.numberOfArguments != 3) return NO;
        const char *ret = sig.methodReturnType;
        if (!ret || ret[0] != '@') return NO;
        const char *arg = [sig getArgumentTypeAtIndex:2];
        if (!arg || arg[0] != '{' || !strstr(arg, "SBIconImageInfo")) return NO;
        return YES;
    } @catch (NSException *e) {
        (void)e;
        return NO;
    }
}

static id LKTIconModelInfoHook(id self, SEL _cmd, LKTIconImageInfo info, IMP orig) {
    if (!gEnabled || gThemeRoots.count == 0)
        return orig ? ((id (*)(id, SEL, LKTIconImageInfo))(void *)orig)(self, _cmd, info) : nil;
    @try {
        NSString *bid = LKTBundleIDForIcon(self);
        UIImage *themed = LKTIconForBundle(bid);
        NSString *statName = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd)];
        LKTStat(statName, themed != nil);
        if (gDiagEnabled && gTraceEnabled) {
            LKTTrace(@"model %@.%@ bid=%@ match=%d req=%.0fx%.0f@%.0f img=%.0fx%.0f@%.0f",
                     NSStringFromClass([self class]), NSStringFromSelector(_cmd), bid ?: @"?", themed ? 1 : 0,
                     (double)info.size.width, (double)info.size.height, (double)info.scale,
                     (double)themed.size.width, (double)themed.size.height, (double)themed.scale);
        }
        if (themed) return themed;
    } @catch (NSException *e) {
        (void)e;
    }
    return orig ? ((id (*)(id, SEL, LKTIconImageInfo))(void *)orig)(self, _cmd, info) : nil;
}

static id LKTIconModelNoArgHook(id self, SEL _cmd, IMP orig) {
    if (!gEnabled || gThemeRoots.count == 0)
        return orig ? ((id (*)(id, SEL))(void *)orig)(self, _cmd) : nil;
    @try {
        NSString *bid = LKTBundleIDForIcon(self);
        UIImage *themed = LKTIconForBundle(bid);
        NSString *statName = [NSString stringWithFormat:@"%@.%@", NSStringFromClass([self class]), NSStringFromSelector(_cmd)];
        LKTStat(statName, themed != nil);
        if (gDiagEnabled && gTraceEnabled) {
            LKTTrace(@"model %@.%@ bid=%@ match=%d", NSStringFromClass([self class]), NSStringFromSelector(_cmd),
                     bid ?: @"?", themed ? 1 : 0);
        }
        if (themed) return themed;
    } @catch (NSException *e) {
        (void)e;
    }
    return orig ? ((id (*)(id, SEL))(void *)orig)(self, _cmd) : nil;
}

static void LKTInstallSafeModelHooks(void) {
    // v1.7.9：保持 v1.7.2 的精确类范围，仅 hook 基类自己实现的方法，
    // 并改用“每方法独立 block 捕获自身 orig”——彻底消除父子 hook 递归导致的安全模式。
    NSDictionary<NSString *, NSArray<NSString *> *> *infoTargets = @{
        @"SBLeafIcon": @[@"generateIconImageWithInfo:"],
        @"SBApplicationIcon": @[@"generateIconImageWithInfo:", @"iconImageWithInfo:",
                                @"unmaskedIconImageWithInfo:", @"genericIconImageWithInfo:"],
    };
    for (NSString *clsName in infoTargets) {
        Class cls = NSClassFromString(clsName);
        if (!cls) continue;
        unsigned int mcount = 0;
        Method *methods = class_copyMethodList(cls, &mcount);
        if (!methods) continue;
        for (unsigned int j = 0; j < mcount; j++) {
            SEL sel = method_getName(methods[j]);
            NSString *name = NSStringFromSelector(sel);
            if (![infoTargets[clsName] containsObject:name]) continue;
            if (!LKTIsIconInfoMethod(methods[j])) continue;
            if (gSlotCount >= 256) break;
            IMP orig = method_getImplementation(methods[j]);
            if (!orig) continue;
            SEL capturedSel = sel;
            // LKTIconImageInfo 按值传递（arm64 结构体 ABI），block 签名需与之一致。
            id (^blk)(id, LKTIconImageInfo) = ^id(id self, LKTIconImageInfo info) {
                return LKTIconModelInfoHook(self, capturedSel, info, orig);
            };
            method_setImplementation(methods[j], imp_implementationWithBlock([blk copy]));
            gSlots[gSlotCount].cls = cls;
            gSlots[gSlotCount].sel = sel;
            gSlots[gSlotCount].orig = orig;
            gSlots[gSlotCount].argc = 1;
            gSlotCount++;
            [gHookedNames addObject:[NSString stringWithFormat:@"%s.%@/1", class_getName(cls), name]];
            gExtraHooksInstalled = YES;
        }
        free(methods);
    }
    Class appCls = NSClassFromString(@"SBApplicationIcon");
    if (appCls) {
        NSArray<NSString *> *noArgSels = @[@"generateIconImage", @"getUnmaskedIconImage"];
        unsigned int mcount = 0;
        Method *methods = class_copyMethodList(appCls, &mcount);
        if (methods) {
            for (unsigned int j = 0; j < mcount; j++) {
                SEL sel = method_getName(methods[j]);
                NSString *name = NSStringFromSelector(sel);
                if (![noArgSels containsObject:name]) continue;
                int argc = 99;
                if (!LKTIsObjectIconSignature(methods[j], &argc) || argc != 0) continue;
                if (gSlotCount >= 256) break;
                IMP orig = method_getImplementation(methods[j]);
                if (!orig) continue;
                SEL capturedSel = sel;
                id (^blk)(id) = ^id(id self) {
                    return LKTIconModelNoArgHook(self, capturedSel, orig);
                };
                method_setImplementation(methods[j], imp_implementationWithBlock([blk copy]));
                gSlots[gSlotCount].cls = appCls;
                gSlots[gSlotCount].sel = sel;
                gSlots[gSlotCount].orig = orig;
                gSlots[gSlotCount].argc = 0;
                gSlotCount++;
                [gHookedNames addObject:[NSString stringWithFormat:@"%s.%@/0", class_getName(appCls), name]];
                gExtraHooksInstalled = YES;
            }
            free(methods);
        }
    }
}

static void LKTReloadNotification(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    @autoreleasepool { LKTLoadConfig(); }
}

// ================= 应用图标替换（主屏 / 通知 / Spotlight） =================
%hook UIImage
+ (id)_applicationIconImageForBundleIdentifier:(id)bundleIdentifier format:(int)format scale:(CGFloat)scale {
    NSString *bid = [bundleIdentifier isKindOfClass:[NSString class]] ? bundleIdentifier : nil;
    UIImage *themed = LKTIconForBundle(bid);
    LKTStat(@"UIImage.appIconScale", themed != nil);
    if (gDiagEnabled && gTraceEnabled) {
        LKTTrace(@"UIImage.appIconScale bid=%@ match=%d", bid ?: @"?", themed ? 1 : 0);
    }
    if (themed) return themed;
    return %orig;
}

+ (id)_applicationIconImageForBundleIdentifier:(id)bundleIdentifier format:(int)format {
    NSString *bid = [bundleIdentifier isKindOfClass:[NSString class]] ? bundleIdentifier : nil;
    UIImage *themed = LKTIconForBundle(bid);
    LKTStat(@"UIImage.appIcon", themed != nil);
    if (gDiagEnabled && gTraceEnabled) {
        LKTTrace(@"UIImage.appIcon bid=%@ match=%d", bid ?: @"?", themed ? 1 : 0);
    }
    if (themed) return themed;
    return %orig;
}

+ (UIImage *)imageNamed:(NSString *)name {
    UIImage *themed = LKTImageNamed(name);
    if (themed) return themed;
    return %orig;
}

+ (UIImage *)imageNamed:(NSString *)name inBundle:(NSBundle *)bundle {
    NSString *bid = nil;
    @try { bid = bundle.bundleIdentifier; } @catch (NSException *e) { (void)e; }
    UIImage *themed = LKTImageNamedWithBundle(name, bid);
    if (themed) return themed;
    return %orig;
}

+ (UIImage *)imageNamed:(NSString *)name inBundle:(NSBundle *)bundle compatibleWithTraitCollection:(id)traitCollection {
    NSString *bid = nil;
    @try { bid = bundle.bundleIdentifier; } @catch (NSException *e) { (void)e; }
    UIImage *themed = LKTImageNamedWithBundle(name, bid);
    if (themed) return themed;
    return %orig;
}

+ (UIImage *)_imageNamed:(NSString *)name withTrait:(id)traitCollection {
    UIImage *themed = LKTImageNamed(name);
    if (themed) return themed;
    return %orig;
}
%end

// ================= 主屏图标视图兜底层（不依赖具体取图 API） =================
static id LKTIconForView(id view) {
    id v = view;
    for (int depth = 0; depth < 4 && v; depth++) {
        @try {
            if ([v respondsToSelector:@selector(icon)]) {
                id ic = [v icon];
                if (ic) return ic;
            }
        } @catch (NSException *e) { (void)e; }
        @try {
            id ic = [v valueForKey:@"icon"];
            if (ic) return ic;
        } @catch (NSException *e) { (void)e; }
        @try {
            id ic = [v valueForKey:@"currentIcon"];
            if (ic) return ic;
        } @catch (NSException *e) { (void)e; }
        @try {
            v = [v superview];
        } @catch (NSException *e) { (void)e; v = nil; }
    }
    return nil;
}

// 判断 view 是否属于主屏图标视图（SBIconImageView 本身或其内部 _iconImageView）
static id LKTIconViewOwner(id view) {
    Class ivCls = NSClassFromString(@"SBIconImageView");
    if (!ivCls) return nil;
    if ([view isKindOfClass:ivCls]) return view;
    id sup = nil;
    @try { sup = [view superview]; } @catch (NSException *e) { (void)e; }
    if (sup && [sup isKindOfClass:ivCls]) {
        id inner = nil;
        for (NSString *key in @[@"_iconImageView", @"iconImageView"]) {
            @try {
                id v = [sup valueForKey:key];
                if (v) { inner = v; break; }
            } @catch (NSException *e) { (void)e; }
        }
        if (!inner || inner == view) return sup;
    }
    return nil;
}

// 在布局完成后直接刷新内部 UIImageView，解决“缓存 hook 命中但屏幕仍显示原图”的问题。
static char LKTLastRefreshImageKey;

static void LKTRefreshIconImageView(id view) {
    if (!gEnabled || gThemeRoots.count == 0 || !view) return;
    @autoreleasepool {
        id icon = LKTIconForView(view);
        NSString *bid = icon ? LKTBundleIDForIcon(icon) : nil;
        UIImage *themed = LKTIconForBundle(bid);
        if (!themed) {
            if (objc_getAssociatedObject(view, &LKTLastRefreshImageKey)) {
                objc_setAssociatedObject(view, &LKTLastRefreshImageKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            return;
        }
        UIImage *last = objc_getAssociatedObject(view, &LKTLastRefreshImageKey);
        if (last == themed) return;
        objc_setAssociatedObject(view, &LKTLastRefreshImageKey, themed, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        LKTStat(@"SBIconImageView.layoutRefresh", YES);
        __weak id weakView = view;
        dispatch_async(dispatch_get_main_queue(), ^{
            @try {
                id v = weakView;
                if (![v isKindOfClass:[UIView class]]) return;
                id imageView = nil;
                for (NSString *key in @[@"_iconImageView", @"iconImageView", @"_imageView", @"imageView"]) {
                    @try {
                        id candidate = [v valueForKey:key];
                        if (candidate && candidate != v && [candidate isKindOfClass:[UIImageView class]]) {
                            imageView = candidate;
                            break;
                        }
                    } @catch (NSException *e) { (void)e; }
                }
                if (imageView) {
                    [(UIImageView *)imageView setImage:themed];
                    [(UIView *)imageView setNeedsLayout];
                    [(UIView *)imageView setNeedsDisplay];
                }
                [(UIView *)v setNeedsLayout];
                [(UIView *)v setNeedsDisplay];
            } @catch (NSException *e) { (void)e; }
        });
    }
}

@interface SBIconImageView : UIView
@end

%hook SBIconImageView
- (void)layoutSubviews {
    %orig;
    LKTRefreshIconImageView(self);
}

- (void)didMoveToWindow {
    %orig;
    LKTRefreshIconImageView(self);
}

// 最终绘制兜底：部分 iOS 版本不会重新读取 contentsImage，而是沿用已有图层。
// 在真正的绘制入口直接画主题图，避免“缓存命中但屏幕不变”。
- (void)drawRect:(CGRect)rect {
    if (gEnabled && gThemeRoots.count > 0) {
        id icon = LKTIconForView(self);
        NSString *bid = icon ? LKTBundleIDForIcon(icon) : nil;
        UIImage *themed = LKTIconForBundle(bid);
        LKTStat(@"SBIconImageView.drawRect", themed != nil);
        if (themed) {
            LKTApplyThemeMask(self, bid);
            [themed drawInRect:self.bounds];
            return;
        }
        if (gMaskIndex.count) LKTClearThemeMask(self);
    }
    %orig;
}
%end

%hook UIImageView
- (void)setImage:(UIImage *)image {
    if (gEnabled && gThemeRoots.count > 0) {
        id owner = LKTIconViewOwner(self);
        if (owner) {
            id icon = LKTIconForView(owner);
            NSString *bid = icon ? LKTBundleIDForIcon(icon) : nil;
            UIImage *themed = LKTIconForBundle(bid);
            LKTStat(@"IV.setImage", themed != nil);
            if (gDiagEnabled && gTraceEnabled) {
                LKTTrace(@"IV.setImage view=%@ owner=%@ iconCls=%@ bid=%@ match=%d",
                         NSStringFromClass([self class]), NSStringFromClass([owner class]),
                         icon ? NSStringFromClass([icon class]) : @"(nil)",
                         bid ?: @"?", themed ? 1 : 0);
            }
            if (themed) {
                %orig(themed);
                return;
            }
        }
    }
    %orig;
}
%end

// ================= 资源路径重定向（SnowBoard 同款思路） =================
// 有些系统图片不走 imageNamed:，而是直接通过 NSBundle 取 png 路径；
// 命中主题 UI/<name>.png 时把路径指到主题文件，图片加载即自动替换。
%hook NSBundle
- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)ext {
    if (ext.length == 0 || [ext caseInsensitiveCompare:@"png"] == NSOrderedSame) {
        NSString *bid = nil;
        @try { bid = self.bundleIdentifier; } @catch (NSException *e) { (void)e; }
        NSString *p = LKTUIPathForNameInBundle(name, bid);
        if (p) return p;
    }
    return %orig;
}

- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)ext inDirectory:(NSString *)subpath {
    if (ext.length == 0 || [ext caseInsensitiveCompare:@"png"] == NSOrderedSame) {
        NSString *bid = nil;
        @try { bid = self.bundleIdentifier; } @catch (NSException *e) { (void)e; }
        NSString *p = LKTUIPathForNameInBundle(name, bid);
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
        gProcName = [[NSProcessInfo processInfo] processName] ?: @"unknown";
        // 仅在这三个系统进程里工作；即使被注入到其它 App（如微信）也直接跳过，
        // 不做初始化、不写诊断，避免拖慢启动或触发第三方 App 的注入检测。
        if (![gProcName isEqualToString:@"SpringBoard"] &&
            ![gProcName isEqualToString:@"Preferences"] &&
            ![gProcName isEqualToString:@"Spotlight"]) {
            return;
        }
        gTraceEnabled = [gProcName isEqualToString:@"SpringBoard"];
        gColorCache = [[NSCache alloc] init];
        gImageCache = [[NSCache alloc] init];
        gTrace = [NSMutableArray array];
        gHookedNames = [NSMutableArray array];
        gStats = [NSMutableDictionary dictionary];
        LKTLoadConfig();
        // v1.7.9：所有运行时 hook 无条件安装，由各 hook 入口的 gEnabled 门控实时生效。
        // 旧版仅当启动时 gEnabled 才装 model hook，导致设置面板热重载启用主题后，
        // 这些图标生成 hook 永不安装（“主题开着但部分图标不生效”，须重启桌面才行）。
        LKTInstallIconCacheHooks();
        LKTInstallIconViewHooks();
        LKTInstallSafeModelHooks();
        if (gDiagEnabled) {
            LKTPrepareDiagDumps();
            LKTWriteDiag();
        }
        CFNotificationCenterRef nc = CFNotificationCenterGetDarwinNotifyCenter();
        CFNotificationCenterAddObserver(nc, NULL, LKTReloadNotification,
                                        CFSTR(LKT_RELOAD_NOTE_NAME), NULL,
                                        CFNotificationSuspensionBehaviorDeliverImmediately);
        // UIKit 全域注入，仅在主题开启时输出日志，避免刷屏
        if (gEnabled) {
            NSLog(@"[LowKeyTheme] 已加载到 %@ (pid %d)，当前主题=%@",
                  gProcName, getpid(),
                  [gThemeRoot lastPathComponent]);
        }
    }
}
