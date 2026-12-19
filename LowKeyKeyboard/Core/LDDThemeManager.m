//
//  LDDThemeManager.m
//  低调键盘 (LowKeyKeyboard)
//

#import "LDDThemeManager.h"
#import "LDDZipArchive.h"
#import "LDDZipWriter.h"
#import "LDDWeChatSkinAdapter.h"
#import <CoreText/CoreText.h>

// Darwin notification 名称务必 <= 31 字符，否则 notify_register 会静默失败，
// 导致换肤/切换的跨进程通知发不出去（表现为"必须注销才生效"）。
NSString *const LDDThemeDidChangeNotification       = @"lk_theme_changed";
NSString *const LDDSwitchStateDidChangeNotification = @"lk_switch_changed";
NSString *const LDDSystemKeyCaptureRequestNotification  = @"lk_capture_keys";
NSString *const LDDSystemKeyCaptureFinishedNotification = @"lk_capture_done";
NSString *const LDDCaptureEnabledDidChangeNotification  = @"lk_capture_enabled";

static NSString *const kLDDDomain = @"com.lowkey.keyboard";
static NSString *const kLDDEnabledKey = @"enabled";
static NSString *const kLDDSelectedKey = @"selectedSkin";
// 抓取请求 / 结果。走和 enabled、selectedSkin 完全相同的偏好通道：
// 这条通道实测能在 Preferences 与各 App / kbd 之间即时同步，
// 而之前用的「请求文件」在某些进程里读不到，表现为点了没反应。
static NSString *const kLDDCaptureRequestKey = @"captureRequest";
static NSString *const kLDDCaptureHandledKey = @"captureHandled";
static NSString *const kLDDCaptureZipKey     = @"captureZip";
static NSString *const kLDDCaptureCountKey   = @"captureCount";
static NSString *const kLDDCaptureTimeKey    = @"captureTime";
static NSString *const kLDDCaptureErrorKey   = @"captureError";
static NSString *const kLDDDiagKey           = @"diagEnabled";
static NSString *const kLDDCaptureEnabledKey = @"captureEnabled";
// 自动抓取去重：记「最近一次自动抓到的平面 + 深浅」。开关打开后键盘每次
// 弹出都会触发布局回调，没有这个签名就会几秒钟生成十几条一模一样的记录。
static NSString *const kLDDAutoCaptureSigKey = @"autoCaptureSig";
static NSString *const kLDDAutoCaptureAtKey  = @"autoCaptureAt";
// 只记「最后一次」签名时，切到数字页再切回字母页，字母页的签名已被覆盖，
// 于是同一个键盘又抓一遍。改成按签名分别记时间，各平面互不影响。
static NSString *const kLDDAutoCaptureMapKey = @"autoCaptureMap";
// 抓取结果格式版本。1.0.34 及以前 skin.json / keys.json 读不回来，皮肤里
// 只剩最后一次抓的那一页；升级后清一次去重表，让各平面重新抓一遍补齐。
static NSString *const kLDDCaptureFormatKey   = @"captureFormat";
static const NSInteger kLDDCaptureFormatValue = 3;
// 系统表情包开关（1.0.44）。与「抓取系统键盘」完全独立：表情是从系统
// emoji 字体直接渲染的，不依赖 keyplane，也不依赖用的是哪家输入法。
static NSString *const kLDDEmojiPackEnabledKey = @"emojiPackEnabled";
// 按键外观微调（1.0.63）：全部默认关闭，写在偏好里，与皮肤无关
static NSString *const kLDDCandColorOnKey      = @"candColorOn";
static NSString *const kLDDCandColorKey        = @"candColor";
static NSString *const kLDDKeyBorderOnKey      = @"keyBorderOn";
static NSString *const kLDDKeyBorderColorKey   = @"keyBorderColor";
static NSString *const kLDDKeyBorderWidthKey   = @"keyBorderWidth";
static NSString *const kLDDKeyRadiusOnKey      = @"keyRadiusOn";
static NSString *const kLDDKeyRadiusKey        = @"keyRadius";
static NSString *const kLDDKeyGlowOnKey        = @"keyGlowOn";
static NSString *const kLDDKeyGlowRadiusKey    = @"keyGlowRadius";
static NSString *const kLDDKeyGlowRangeKey     = @"keyGlowRange";
static NSString *const kLDDKeyAnimOnKey        = @"keyAnimOn";
static NSString *const kLDDKeyAnimStrengthKey  = @"keyAnimStrength";
static NSString *const kLDDAdaptKeyPrimeXKey   = @"adaptKeyPrimeX";

// 1.0.76：神秘功能（移植自白衣168键盘 / KeyboardHook）
static NSString *const kLDDMysColorOnKey        = @"mysColorOn";
static NSString *const kLDDMysLightColorKey     = @"mysLightColor";
static NSString *const kLDDMysDarkColorKey      = @"mysDarkColor";
static NSString *const kLDDMysCornerOnKey       = @"mysCornerOn";
static NSString *const kLDDMysCornerRadiusKey   = @"mysCornerRadius";
static NSString *const kLDDMysCandColorOnKey    = @"mysCandColorOn";
static NSString *const kLDDMysCandColorKey      = @"mysCandColor";
static NSString *const kLDDMysCandGradientOnKey = @"mysCandGradientOn";
static NSString *const kLDDMysHideCnEnKey       = @"mysHideCnEn";
static NSString *const kLDDMysHideSeparatorKey  = @"mysHideSeparator";
static NSString *const kLDDMysHideSysKeyBgKey   = @"mysHideSysKeyBg";
static NSString *const kLDDMysShadowOnKey       = @"mysShadowOn";
static NSString *const kLDDMysShadowOpacityKey  = @"mysShadowOpacity";
static NSString *const kLDDMysShadowOffXKey     = @"mysShadowOffsetX";
static NSString *const kLDDMysShadowOffYKey     = @"mysShadowOffsetY";
static NSString *const kLDDMysShadowRadiusKey   = @"mysShadowRadius";
static NSString *const kLDDMysBorderOnKey       = @"mysBorderOn";
static NSString *const kLDDMysBorderWidthKey    = @"mysBorderWidth";
static NSString *const kLDDMysBorderOpacityKey  = @"mysBorderOpacity";
static NSString *const kLDDMysBorderLightKey    = @"mysBorderLightColor";
static NSString *const kLDDMysBorderDarkKey     = @"mysBorderDarkColor";
// 选中皮肤的「自包含快照」（base64 JSON：skin.json + 所有引用图片）。
// 为什么必须这么做：iOS 16 的系统键盘在独立进程 kbd 里渲染，kbd 的沙盒只放行
// /var/mobile/Library/Preferences（偏好 plist 能读，日志实测），但读不到我们自己的
// Skins 目录。结果就是设置里 theme=微信输入法、kbd 里 theme=原生，键盘一点不变。
// 把皮肤整包塞进 plist，kbd 就能在本地还原出一份可用皮肤。
static NSString *const kLDDRuntimeSnapshotKey = @"runtimeTheme";

// =====================================================================
//  跨进程偏好（v1.0.3 重写：多路径 + 诊断）
// ---------------------------------------------------------------------
//  根因复盘：设置面板运行在 Preferences 进程，tweak 注入在微信等沙盒 App。
//  CFPreferences 在非自身 domain 会被沙盒重定向；写死单一绝对路径又可能在
//  rootless 下因目录不存在而写入失败。任一环节断了都表现为"开关开着却无效"。
//
//  修复：
//   1) 读写覆盖 rootful / rootless 两套可能路径，取第一个真正存在值的；
//   2) CFPreferences 同时用 AppValue 与 AnyUser/AnyHost 两种方式兜底；
//   3) 全程写诊断日志，便于确认 tweak 进程到底读到了什么。
// =====================================================================

// 全局可写诊断日志。Tweak.xm 会写同一个文件。
// 注意：iOS 16 的系统键盘在独立进程 kbd 中渲染，kbd 的沙盒比 App 更严，
// 因此这里同时尝试多条路径（写成功哪条算哪条），设置页读取时也会全部扫一遍。
/// 诊断开关：直接读 plist，不走 LDDPreferencesCopy，避免它自己打日志造成递归。
/// 3 秒最多读一次：键盘回调频率很高，这个值只要「打开后几秒内生效」就够了。
static BOOL LDDDiagEnabledFast(void) {
    static BOOL cached = NO;
    static NSTimeInterval lastCheck = 0;
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    if (now - lastCheck < 3.0) return cached;
    lastCheck = now;
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:
        @"/var/mobile/Library/Preferences/com.lowkey.keyboard.plist"];
    if (![d isKindOfClass:[NSDictionary class]]) {
        d = [NSDictionary dictionaryWithContentsOfFile:
            @"/var/jb/var/mobile/Library/Preferences/com.lowkey.keyboard.plist"];
    }
    cached = [d[kLDDDiagKey] boolValue];
    return cached;
}

/// 只有真正需要看的进程才写全量日志。被注入的进程有几十个（壁纸扩展、
/// 各类 XPC 守护进程…），每个都往同一个文件里写 prefs / refresh 明细，
/// 注销瞬间几十个进程同时 fopen 同一个文件，本身就是一笔可观的开销。
static BOOL LDDVerboseLogProcess(void) {
    static NSString *proc = nil;
    if (!proc) proc = [NSProcessInfo processInfo].processName ?: @"";
    if ([proc isEqualToString:@"kbd"] ||
        [proc isEqualToString:@"Preferences"] ||
        [proc isEqualToString:@"Sileo"] ||
        [proc isEqualToString:@"Filza"] ||
        [proc isEqualToString:@"Zebra"]) {
        return YES;
    }
    if ([[NSFileManager defaultManager] fileExistsAtPath:
            @"/var/mobile/Library/LowKeyKeyboard/diag_verbose"]) {
        return YES;
    }
    // 1.0.67：打开「运行诊断」后，所有加载了 UIKit 键盘类的进程都要写全量日志。
    // 1.0.66 只给 kbd 写了 [global]/[overlay]/[refresh]，但 iOS 16/17 系统键盘
    // 实际渲染在宿主 App 进程（备忘录 / 微信…），那些日志全被过滤掉，所以诊断里
    // 只能看到 kbd 的 windows=0，完全看不到键盘侧到底画没画、画了几颗。
    // 这里不用 dispatch_once 缓存：UIKit 在进程启动后才加载的情况很常见。
    if (LDDDiagEnabledFast() && NSClassFromString(@"UIKBKeyView") != Nil) return YES;
    return NO;
}

/// 日志落盘路径（首次调用时算一次）。rootless：Dopamine 会给所有进程
/// /var/jb 的 sandbox extension；kbd 等守护进程通常只能沿 /var/jb 这个
/// bind mount 访问用户目录，所以两条都留着，写成功哪条算哪条。
static NSArray<NSString *> *LDDDiagPaths(void) {
    static NSArray<NSString *> *paths;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *arr = [NSMutableArray array];
        NSFileManager *fm = [NSFileManager defaultManager];
        if ([fm fileExistsAtPath:@"/var/jb"]) {
            [fm createDirectoryAtPath:@"/var/jb/tmp" withIntermediateDirectories:YES attributes:nil error:NULL];
            [arr addObject:@"/var/jb/tmp/lowkey_diag.log"];
            [fm createDirectoryAtPath:@"/var/jb/var/mobile/Library/Logs"
                withIntermediateDirectories:YES attributes:nil error:NULL];
            [arr addObject:@"/var/jb/var/mobile/Library/Logs/lowkey_diag.log"];
        }
        [fm createDirectoryAtPath:@"/var/mobile/Library/Logs"
            withIntermediateDirectories:YES attributes:nil error:NULL];
        [arr addObject:@"/var/mobile/Library/Logs/lowkey_diag.log"];
        [arr addObject:@"/tmp/lowkey_diag.log"];
        NSString *tmp = NSTemporaryDirectory();
        if (tmp.length) [arr addObject:[tmp stringByAppendingPathComponent:@"lowkey_diag.log"]];
        paths = [arr copy];
    });
    return paths;
}

void LDDDiagLog(NSString *fmt, ...) {
    // 诊断默认关闭：不打开就一个字节都不写。以前是常年全量记录，
    // 几十个注入进程往同一个文件追加，既拖慢注销也占空间。
    if (!LDDDiagEnabledFast()) return;
    // 限流：1 秒最多 300 条。键盘回调里若有循环写日志，不至于把主线程拖死。
    static NSTimeInterval windowStart;
    static NSUInteger windowCount;
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    if (now - windowStart > 1.0) { windowStart = now; windowCount = 0; }
    if (++windowCount > 300) return;

    va_list args; va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    if (!LDDVerboseLogProcess()) {
        // 非关键进程只留低频、有排查价值的那几类
        static NSArray<NSString *> *keep;
        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            keep = @[@"[ctor]", @"[capture]", @"[export]", @"[skin]", @"[diag]", @"[error]",
                     @"[global]", @"[overlay]", @"[refresh]", @"[hook]", @"[grid]", @"[dump]"];
        });
        BOOL keepIt = NO;
        for (NSString *prefix in keep) {
            if ([msg hasPrefix:prefix]) { keepIt = YES; break; }
        }
        if (!keepIt) return;
    }
    NSString *proc = [NSProcessInfo processInfo].processName ?: @"?";
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n", proc, msg];

    // 1.0.70：诊断日志改回同步落盘。
    // 为什么：1.0.67-1.0.69 为了性能改成了串行后台队列异步写，但备忘录这类
    // 宿主 App 在用户切回「设置」复制日志时会被系统立刻挂起，队列里还没执行
    // 的日志（refresh / global applied / overlay 这些最关键的行）全部丢失，
    // 拿到的日志正好卡在 [diag] proc 之后，根本看不出键盘侧到底画没画。
    // 诊断默认关闭，只有用户主动打开才写；限流仍保留 300 条/秒，开销可接受。
    @autoreleasepool {
        const char *utf8 = line.UTF8String;
        if (!utf8) return;
        size_t len = strlen(utf8);
        for (NSString *p in LDDDiagPaths()) {
            FILE *f = fopen(p.UTF8String, "a");
            if (!f) continue;
            fwrite(utf8, 1, len, f);
            fclose(f);
        }
    }
}

static NSArray<NSString *> *LDDSharedPrefsPaths(void) {
    static NSArray *paths;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        paths = @[
            @"/var/mobile/Library/Preferences/com.lowkey.keyboard.plist",
            @"/var/jb/var/mobile/Library/Preferences/com.lowkey.keyboard.plist",
        ];
    });
    return paths;
}

static id LDDPreferencesCopy(NSString *key);
static id LDDPreferencesCopyValue(NSString *key, BOOL quiet);
static void LDDPreferencesSet(NSString *key, id value);

// ---------------------------------------------------------------------
//  进程内偏好缓存：键盘每次 layoutSubviews 都会问一次 enabled/theme，
//  若每次都读 plist 会造成明显卡顿（尤其 kbd 进程）。这里按"代"缓存，
//  收到换肤通知时由 LDDInvalidatePrefsCache() 让缓存失效。
// ---------------------------------------------------------------------
static NSMutableDictionary<NSString *, id> *gLDDCache;
static NSInteger gLDDCacheGeneration = -1;
static NSInteger gLDDGeneration = 0;
// 同进程刚写进去的值。优先级高于磁盘：某些越狱环境下 Preferences 进程
// 对某一套候选路径没有写权限（写失败但另一套成功），或者 CFPreferences
// 又把手里的旧值同步回来，读盘会拿到上一次的值——表现就是「关了开关
// 又自己弹回开」「点了皮肤勾选不动」。这里写入即记，读时优先命中。
static NSMutableDictionary<NSString *, id> *gLDDWriteOverrides;

void LDDInvalidatePrefsCache(void) {
    gLDDGeneration += 1;
}

static id LDDPreferencesCopyCached(NSString *key) {
    if (!gLDDCache) gLDDCache = [NSMutableDictionary dictionary];
    if (gLDDCacheGeneration != gLDDGeneration) {
        [gLDDCache removeAllObjects];
        gLDDCacheGeneration = gLDDGeneration;
    }
    id hit = gLDDCache[key];
    if (hit) return hit;
    id value = LDDPreferencesCopy(key);
    if (value) gLDDCache[key] = value;
    return value;
}

static NSMutableDictionary *LDDReadSharedPrefsAtPath(NSString *path) {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:path];
    return d ? [d mutableCopy] : nil;
}

/// 两套镜像路径里，以「最后修改时间最新」的那份为准。
/// 为什么不用「第一个含 key 的」：旧版本曾把请求文件、开关值分别写进两棵树，
/// 一棵新一棵旧，遍历顺序固定就会一直读到旧值——「关了开关又自己弹回开」
/// 「点了皮肤勾不动」「抓完的状态面板看不见」都是这一个原因。
/// 也不用 CFPreferences：cfprefsd 在内存里缓存了整份 plist，两个进程各自
/// Set+Synchronize 会互相把对方刚写的 key 覆盖回旧值。
static NSString *LDDNewestPrefsPath(NSDictionary **outDict) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *bestPath = nil;
    NSTimeInterval bestTime = -1;
    NSDictionary *bestDict = nil;
    for (NSString *path in LDDSharedPrefsPaths()) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:NULL];
        if (!attrs) continue;
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:path];
        if (![d isKindOfClass:[NSDictionary class]]) continue;
        NSTimeInterval t = [attrs[NSFileModificationDate] timeIntervalSince1970];
        if (t > bestTime) {
            bestTime = t;
            bestPath = path;
            bestDict = d;
        }
    }
    if (outDict) *outDict = bestDict;
    return bestPath;
}

static id LDDPreferencesCopy(NSString *key) {
    return LDDPreferencesCopyValue(key, NO);
}

/// 日志里打印偏好值：皮肤快照有 100KB+ base64，整段打进去会把诊断文件撑爆。
static NSString *LDDLogSafeValue(id value) {
    if ([value isKindOfClass:[NSString class]] && [(NSString *)value length] > 80) {
        return [NSString stringWithFormat:@"<string %lu chars>", (unsigned long)[(NSString *)value length]];
    }
    if ([value isKindOfClass:[NSData class]] && [(NSData *)value length] > 80) {
        return [NSString stringWithFormat:@"<data %lu bytes>", (unsigned long)[(NSData *)value length]];
    }
    return value ? [value description] : @"(nil)";
}

/// quiet=YES 时不写「读了哪个文件」的日志。开关值每次键盘布局回调都要确认，
/// 写日志会把诊断文件刷满。
static id LDDPreferencesCopyValue(NSString *key, BOOL quiet) {
    // 0) 同进程刚写过的值优先，保证 UI 与用户最后一次操作一致
    id override = gLDDWriteOverrides[key];
    if (override) return override;

    // 1) 最新的那份文件优先
    NSDictionary *newest = nil;
    NSString *newestPath = LDDNewestPrefsPath(&newest);
    id value = newest[key];
    if (value != nil) {
        if (!quiet) LDDDiagLog(@"[prefs] %@ <- %@ = %@", key, newestPath ?: @"(none)", LDDLogSafeValue(value));
        return value;
    }

    // 2) 最新文件里没有这个 key，再在另一份里找（新文件可能刚建、字段不全）
    for (NSString *path in LDDSharedPrefsPaths()) {
        if ([path isEqualToString:newestPath]) continue;
        id alt = [NSDictionary dictionaryWithContentsOfFile:path][key];
        if (alt != nil) {
            if (!quiet) LDDDiagLog(@"[prefs] %@ <- %@ = %@", key, path, LDDLogSafeValue(alt));
            return alt;
        }
    }

    if (!quiet) LDDDiagLog(@"[prefs] %@ <- NOT FOUND (will use default)", key);
    return nil;
}

static void LDDPreferencesSet(NSString *key, id value) {
    // 0) 先记进本进程的覆盖表：即使后面写盘失败，本次运行的 UI 也不会跳回旧值
    if (!gLDDWriteOverrides) gLDDWriteOverrides = [NSMutableDictionary dictionary];
    if (value != nil) gLDDWriteOverrides[key] = value;
    else [gLDDWriteOverrides removeObjectForKey:key];

    // 1) 以最新文件为底，再合并另一份里独有的 key，避免把别的进程刚写的字段弄丢
    NSDictionary *newest = nil;
    LDDNewestPrefsPath(&newest);
    NSMutableDictionary *prefs = newest ? [newest mutableCopy] : [NSMutableDictionary dictionary];
    for (NSString *path in LDDSharedPrefsPaths()) {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:path];
        if (![d isKindOfClass:[NSDictionary class]]) continue;
        for (id k in d) {
            if (!prefs[k]) prefs[k] = d[k];
        }
    }
    if (value != nil) prefs[key] = value;
    else [prefs removeObjectForKey:key];

    // 2) 两套路径都写一遍：被 libroot 重定向到另一棵树的进程也能读到同一份。
    //    不再调用 CFPreferences，写入方只有我们自己，谁最后写谁赢。
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *path in LDDSharedPrefsPaths()) {
        NSString *dir = [path stringByDeletingLastPathComponent];
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        BOOL ok = [prefs writeToFile:path atomically:YES];
        LDDDiagLog(@"[prefs] write %@=%@ to %@ -> %@", key, LDDLogSafeValue(value), path, ok ? @"OK" : @"FAIL");
    }

    // 关键：同一进程内写完立刻让缓存失效。
    // 设置面板自己写 selectedSkin 后马上 reloadUI 读 currentTheme，
    // 如果不清缓存就会读回旧值，表现就是「点皮肤没反应、勾选不动」。
    LDDInvalidatePrefsCache();
}

static void LDDPostDarwinNotification(NSString *name) {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)name, NULL, NULL, true);
}

#pragma mark - 皮肤包适配（微信 / 百度 / 通用）

@interface LDDThemeAdapter : NSObject
+ (nullable NSDictionary *)skinDictionaryForDirectory:(NSString *)dir suggestedName:(NSString *)name;
@end

@implementation LDDThemeAdapter

static NSArray<NSString *> *LDDAllFiles(NSString *root) {
    NSMutableArray *result = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDirectoryEnumerator *en = [fm enumeratorAtPath:root];
    for (NSString *rel in en) {
        BOOL dir = NO;
        NSString *full = [root stringByAppendingPathComponent:rel];
        [fm fileExistsAtPath:full isDirectory:&dir];
        if (!dir) [result addObject:rel];
    }
    return result;
}

/// 从任意文本配置中提取“键 -> 颜色”的候选
static void LDDCollectColors(NSString *text, NSMutableDictionary *out) {
    if (text.length == 0) return;
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:
        @"[\"']?([A-Za-z0-9_\\-\\.]{2,32})[\"']?\\s*[:=]\\s*[\"']?(#[0-9a-fA-F]{6,8})" options:0 error:NULL];
    [regex enumerateMatchesInString:text options:0 range:NSMakeRange(0, text.length)
                         usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags flags, BOOL *stop) {
        if (m.numberOfRanges < 3) return;
        NSString *key = [[text substringWithRange:[m rangeAtIndex:1]] lowercaseString];
        NSString *value = [text substringWithRange:[m rangeAtIndex:2]];
        if (key.length && value.length) out[key] = value;
    }];
}

static NSString *LDDMatchColor(NSDictionary *colors, NSArray<NSString *> *keywords) {
    for (NSString *kw in keywords) {
        for (NSString *key in colors) {
            if ([key containsString:kw]) return colors[key];
        }
    }
    return nil;
}

static NSString *LDDMatchImage(NSArray<NSString *> *files, NSArray<NSString *> *keywords, NSArray<NSString *> *exclude) {
    for (NSString *file in files) {
        NSString *lower = file.lastPathComponent.lowercaseString;
        if (!([lower hasSuffix:@".png"] || [lower hasSuffix:@".jpg"] || [lower hasSuffix:@".jpeg"])) continue;
        BOOL blocked = NO;
        for (NSString *ex in exclude) {
            if ([lower containsString:ex]) { blocked = YES; break; }
        }
        if (blocked) continue;
        for (NSString *kw in keywords) {
            if ([lower containsString:kw]) return file;
        }
    }
    return nil;
}

+ (nullable NSDictionary *)skinDictionaryForDirectory:(NSString *)dir suggestedName:(NSString *)name {
    NSArray<NSString *> *files = LDDAllFiles(dir);
    if (files.count == 0) return nil;

    // 1) 优先看有没有我们自己的 skin.json
    for (NSString *rel in files) {
        if ([rel.lastPathComponent isEqualToString:@"skin.json"]) {
            NSData *d = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:rel]];
            id obj = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
            if ([obj isKindOfClass:[NSDictionary class]] && obj[@"key"]) return obj;
        }
    }

    // 2) 收集文本配置里的颜色
    NSMutableDictionary *colors = [NSMutableDictionary dictionary];
    for (NSString *rel in files) {
        NSString *ext = rel.pathExtension.lowercaseString;
        if (!([ext isEqualToString:@"json"] || [ext isEqualToString:@"plist"] ||
              [ext isEqualToString:@"xml"] || [ext isEqualToString:@"ini"] ||
              [ext isEqualToString:@"txt"] || [ext isEqualToString:@"cfg"])) continue;
        NSString *full = [dir stringByAppendingPathComponent:rel];
        NSData *d = [NSData dataWithContentsOfFile:full];
        if (d.length > 2 * 1024 * 1024) continue;
        NSString *text = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding];
        if (!text) text = [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding];
        LDDCollectColors(text, colors);
    }

    // 3) 图片槽位映射
    NSString *keyboardBG = LDDMatchImage(files, @[@"keyboard_bg", @"keyboard-bg", @"bg_keyboard", @"background", @"bg"], @[@"key_", @"btn"]);
    NSString *keyBG      = LDDMatchImage(files, @[@"key_bg", @"key-bg", @"btn_bg", @"button", @"key"], @[@"keyboard", @"return", @"space", @"shift", @"delete"]);
    NSString *returnBG   = LDDMatchImage(files, @[@"return", @"enter", @"send"], @[]);
    NSString *spaceBG    = LDDMatchImage(files, @[@"space"], @[]);

    NSString *bgColor = LDDMatchColor(colors, @[@"keyboardbackground", @"background", @"bgcolor", @"bg"]);
    NSString *keyColor = LDDMatchColor(colors, @[@"keybackground", @"keybg", @"buttonbackground", @"key"]);
    NSString *textColor = LDDMatchColor(colors, @[@"keytext", @"textcolor", @"fontcolor", @"text"]);
    NSString *returnColor = LDDMatchColor(colors, @[@"return", @"enter", @"send"]);

    // 一个图片都没有、也没有颜色，则认为不是皮肤包
    if (!keyboardBG && !keyBG && !bgColor && !keyColor) return nil;

    NSMutableDictionary *key = [NSMutableDictionary dictionary];
    if (keyColor) key[@"background"] = keyColor;
    if (textColor) key[@"text"] = textColor;
    if (keyBG) key[@"backgroundImage"] = [@"assets/" stringByAppendingString:keyBG.lastPathComponent];
    key[@"cornerRadius"] = @6;

    NSMutableDictionary *skin = [NSMutableDictionary dictionary];
    skin[@"id"] = [NSString stringWithFormat:@"imported.%@", [[NSUUID UUID] UUIDString]];
    skin[@"name"] = name.length ? name : @"导入皮肤";
    skin[@"author"] = @"导入";
    skin[@"version"] = @"1.0";
    skin[@"appearance"] = @"light";
    skin[@"key"] = key;

    NSMutableDictionary *keyboard = [NSMutableDictionary dictionary];
    if (bgColor) keyboard[@"background"] = bgColor;
    if (keyboardBG) keyboard[@"backgroundImage"] = [@"assets/" stringByAppendingString:keyboardBG.lastPathComponent];
    if (keyboard.count) skin[@"keyboard"] = keyboard;

    NSMutableDictionary *special = [NSMutableDictionary dictionary];
    if (keyColor) special[@"background"] = keyColor;
    if (textColor) special[@"text"] = textColor;
    if (spaceBG) special[@"backgroundImage"] = [@"assets/" stringByAppendingString:spaceBG.lastPathComponent];
    if (special.count) skin[@"specialKey"] = special;

    NSMutableDictionary *ret = [NSMutableDictionary dictionary];
    if (returnColor) ret[@"background"] = returnColor;
    if (returnBG) ret[@"backgroundImage"] = [@"assets/" stringByAppendingString:returnBG.lastPathComponent];
    ret[@"text"] = @"#FFFFFF";
    skin[@"returnKey"] = ret;

    return skin;
}

@end

#pragma mark - LDDThemeManager

@interface LDDThemeManager ()
@property (nonatomic, strong) NSMutableArray<LDDTheme *> *mutableThemes;
@property (nonatomic, copy) NSString *rootDirectory;
// 运行期快照：kbd 进程被沙盒限制，读不到 /var/mobile/Library/LowKeyKeyboard，
// 于是「设置里明明选中了皮肤，键盘里却回退成原生」。这里把当前皮肤（skin.json
// + 它引用的全部图片）打包成 base64 存进偏好 plist —— 这条通道 kbd 实测可读。
@property (nonatomic, copy) NSString *snapshotCacheKey;
@property (nonatomic, strong) LDDTheme *snapshotTheme;
- (NSString *)keyCaptureRequestPath;
- (NSString *)keyCaptureLastPath;
- (NSString *)writableRootDirectory;
- (NSArray<NSString *> *)captureFilePathsNamed:(NSString *)name;
- (nullable NSString *)exportEmojiPack:(NSArray<NSDictionary *> *)items error:(NSError **)error;
@end

@implementation LDDThemeManager

+ (LDDThemeManager *)shared {
    static LDDThemeManager *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [LDDThemeManager new];
        // 1.0.28：不再在单例创建时扫描皮肤目录。
        // 本插件会注入到很多进程，之前每个进程一启动都要枚举 Skins、
        // 解析每套 skin.json、并把 40~60 张 3x PNG 全部解码进内存。
        // 注销后几十个进程同时这么做，就是「图标慢慢冒、App 卡启动图」。
        // 现在改成首次真正需要皮肤时（键盘布局 / 设置面板）才加载。
    });
    return instance;
}

- (instancetype)init {
    if ((self = [super init])) {
        _mutableThemes = [NSMutableArray array];
    }
    return self;
}

/// 皮肤根目录候选：App 进程用 /var/mobile 正常路径；kbd 等被沙盒限制的
/// 守护进程只能沿 Dopamine 的 /var/jb bind mount 访问同一个目录。
+ (NSArray<NSString *> *)rootDirectoryCandidates {
    return @[@"/var/mobile/Library/LowKeyKeyboard",
             @"/var/jb/var/mobile/Library/LowKeyKeyboard"];
}

- (NSString *)rootDirectory {
    if (_rootDirectory) return _rootDirectory;
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *p in [LDDThemeManager rootDirectoryCandidates]) {
        if ([fm isReadableFileAtPath:p]) { _rootDirectory = p; break; }
    }
    if (!_rootDirectory) _rootDirectory = [LDDThemeManager rootDirectoryCandidates].firstObject;
    return _rootDirectory;
}

- (NSString *)skinsDirectory {
    return [self.rootDirectory stringByAppendingPathComponent:@"Skins"];
}

/// 所有可读取的皮肤目录（去重）
- (NSArray<NSString *> *)readableSkinsDirectories {
    NSMutableArray *result = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
        NSString *skins = [root stringByAppendingPathComponent:@"Skins"];
        if ([fm isReadableFileAtPath:skins] && ![result containsObject:skins]) {
            [result addObject:skins];
        }
    }
    if (result.count == 0) [result addObject:self.skinsDirectory];
    return result;
}

- (BOOL)enabled {
    id v = LDDPreferencesCopyCached(kLDDEnabledKey);
    if ([v respondsToSelector:@selector(boolValue)]) return [v boolValue];
    return NO; // 默认关闭，需用户手动开启
}

- (void)setEnabled:(BOOL)enabled {
    LDDPreferencesSet(kLDDEnabledKey, @(enabled));
    LDDPostDarwinNotification(LDDSwitchStateDidChangeNotification);
    LDDPostDarwinNotification(LDDThemeDidChangeNotification);
}

/// 诊断默认关闭。只有用户手动打开才写日志。
- (BOOL)diagnosticsEnabled {
    id v = LDDPreferencesCopyCached(kLDDDiagKey);
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : NO;
}

- (void)setDiagnosticsEnabled:(BOOL)on {
    LDDPreferencesSet(kLDDDiagKey, @(on));
    LDDPostDarwinNotification(LDDThemeDidChangeNotification);
}

/// 自动抓取开关默认关闭。打开后键盘一出现就自动逐键抓取并按键盘类型命名。
/// 这里刻意不走进程内缓存：面板刚把开关关掉时，kbd / App 进程里的缓存可能
/// 还是 1，键盘一弹又抓一次（日志里「captureEnabled=0 却 auto armed」就是这个）。
/// 只有键盘布局回调会问这个值，而且已限频到 1.2 秒一次，直接读盘可以接受。
- (BOOL)captureEnabled {
    id v = LDDPreferencesCopyValue(kLDDCaptureEnabledKey, YES);
    if (!v) return NO;
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : NO;
}

- (void)setCaptureEnabled:(BOOL)on {
    LDDPreferencesSet(kLDDCaptureEnabledKey, @(on));
    if (on) {
        // 重新打开开关 = 重新开始一轮：清掉旧的去重表，并把「现在就抓」的通知
        // 发给键盘进程，当前这块已经显示着的键盘立刻抓一次。
        [self resetAutoCaptureDedupe];
    } else {
        // 关掉时把挂着的请求一起撤掉，避免键盘进程还在等
        LDDPreferencesSet(kLDDCaptureRequestKey, @(0));
        LDDPreferencesSet(kLDDCaptureHandledKey, @(0));
    }
    LDDPostDarwinNotification(LDDThemeDidChangeNotification);
    if (on) LDDPostDarwinNotification(LDDCaptureEnabledDidChangeNotification);
}

/// 系统表情包开关（默认关闭）。和 captureEnabled 一样不吃进程内缓存：
/// 面板刚关掉时键盘进程里的缓存可能还是 1，键盘一弹又来问一句。
- (BOOL)emojiPackEnabled {
    id v = LDDPreferencesCopyValue(kLDDEmojiPackEnabledKey, YES);
    if (!v) return NO;
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : NO;
}

- (void)setEmojiPackEnabled:(BOOL)on {
    LDDPreferencesSet(kLDDEmojiPackEnabledKey, @(on));
    LDDPostDarwinNotification(LDDThemeDidChangeNotification);
}

- (BOOL)hasEmojiPackCapture {
    for (NSDictionary *e in [self systemKeyCaptures]) {
        NSString *title = e[@"title"];
        NSString *plane = e[@"plane"];
        // 只认「整套」这一种：表情键盘逐格截图的记录标题是「表情键盘 · 浅色」，
        // 那是另一条链路抓的，不能被当成「整套表情已经抓过了」。
        if ([title rangeOfString:@"全套"].location != NSNotFound) return YES;
        if ([plane isEqualToString:@"Apple-Emoji"]) return YES;
    }
    return NO;
}

#pragma mark - 按键外观微调（功能已移除：全部强制关闭，仅保留属性接口兼容旧调用）

// 1.0.67：走进程内缓存。以前这三兄弟每次都直接读盘，而 LDDApplyGlobalKeyStyle
// 每颗键要问 6 次（边框色/粗细/圆角/光效…），32 颗键就是 192 次同步读 plist，
// 而且正好在 layoutSubviews 主线程上。缓存由换肤通知统一失效，行为不变。
static BOOL LDDReadBoolPref(NSString *key, BOOL fallback) {
    id v = LDDPreferencesCopyCached(key);
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : fallback;
}

static CGFloat LDDReadFloatPref(NSString *key, CGFloat fallback) {
    id v = LDDPreferencesCopyCached(key);
    return [v respondsToSelector:@selector(doubleValue)] ? (CGFloat)[v doubleValue] : fallback;
}

static NSString *LDDReadStringPref(NSString *key, NSString *fallback) {
    id v = LDDPreferencesCopyCached(key);
    return ([v isKindOfClass:[NSString class]] && [v length]) ? v : fallback;
}

// 1.0.75：候选字颜色 / 边框 / 圆角 / 光效 / 动效 / KeyPrimeX 已从插件移除，
// 读取一律返回关闭、写入一律忽略，旧版本残留在偏好里的开关不会再生效。
- (BOOL)candidateColorEnabled { return NO; }
- (void)setCandidateColorEnabled:(BOOL)on { (void)on; }
- (NSString *)candidateColorHex { return LDDReadStringPref(kLDDCandColorKey, @"#C9B6E4,#A288E3,#E6D49F"); }
- (void)setCandidateColorHex:(NSString *)hex {
    LDDPreferencesSet(kLDDCandColorKey, hex.length ? hex : @"#C9B6E4,#A288E3,#E6D49F");
    LDDPostDarwinNotification(LDDThemeDidChangeNotification);
}

- (BOOL)keyBorderEnabled { return NO; }
- (void)setKeyBorderEnabled:(BOOL)on { (void)on; }
/// 判断 8 位（#RRGGBBAA）或 4 位（#RGBA）色值的透明度是否低到几乎看不见。
/// 早期版本存过 "#11111110"（末两位是 alpha=0x10≈6%），画出来的边框/光效
/// 在屏幕上看不见，表现就是「打开神秘功能没反应」。透明度 < 15% 一律按默认
/// 不透明 #111111 处理，既修复老偏好，也避免用户手滑录入 8 位值后以为坏了。
static BOOL LDDHexAlphaIsInvisible(NSString *hex) {
    if (![hex isKindOfClass:[NSString class]]) return NO;
    NSString *s = [[hex stringByTrimmingCharactersInSet:
                    [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    if ([s hasPrefix:@"#"]) s = [s substringFromIndex:1];
    else if ([s hasPrefix:@"0x"]) s = [s substringFromIndex:2];
    if (s.length == 4) {
        unsigned int a = 0;
        NSScanner *sc = [NSScanner scannerWithString:[s substringWithRange:NSMakeRange(3, 1)]];
        if (![sc scanHexInt:&a]) return NO;
        return (a * 17) / 255.0 < 0.15;
    }
    if (s.length == 8) {
        unsigned int a = 0;
        NSScanner *sc = [NSScanner scannerWithString:[s substringWithRange:NSMakeRange(6, 2)]];
        if (![sc scanHexInt:&a]) return NO;
        return a / 255.0 < 0.15;
    }
    return NO;
}

- (NSString *)keyBorderColorHex {
    NSString *hex = LDDReadStringPref(kLDDKeyBorderColorKey, @"#111111");
    if (LDDHexAlphaIsInvisible(hex)) {
        LDDDiagLog(@"[prefs] keyBorderColor %@ has near-zero alpha, fallback to #111111", hex);
        return @"#111111";
    }
    return hex;
}
- (void)setKeyBorderColorHex:(NSString *)hex {
    LDDPreferencesSet(kLDDKeyBorderColorKey, hex.length ? hex : @"#111111");
    LDDPostDarwinNotification(LDDThemeDidChangeNotification);
}
- (CGFloat)keyBorderWidth {
    CGFloat v = LDDReadFloatPref(kLDDKeyBorderWidthKey, 2.0);
    return MAX(0.0, MIN(6.0, v));
}
- (void)setKeyBorderWidth:(CGFloat)w {
    LDDPreferencesSet(kLDDKeyBorderWidthKey, @(MAX(0.0, MIN(6.0, w))));
    LDDPostDarwinNotification(LDDThemeDidChangeNotification);
}

- (BOOL)keyRadiusEnabled { return NO; }
- (void)setKeyRadiusEnabled:(BOOL)on { (void)on; }
- (CGFloat)keyRadius {
    CGFloat v = LDDReadFloatPref(kLDDKeyRadiusKey, 15.0);
    return MAX(0.0, MIN(30.0, v));
}
- (void)setKeyRadius:(CGFloat)r {
    LDDPreferencesSet(kLDDKeyRadiusKey, @(MAX(0.0, MIN(30.0, r))));
    LDDPostDarwinNotification(LDDThemeDidChangeNotification);
}

- (BOOL)keyGlowEnabled { return NO; }
- (void)setKeyGlowEnabled:(BOOL)on { (void)on; }
- (CGFloat)keyGlowRadius {
    CGFloat v = LDDReadFloatPref(kLDDKeyGlowRadiusKey, 4.0);
    return MAX(0.0, MIN(30.0, v));
}
- (void)setKeyGlowRadius:(CGFloat)r {
    LDDPreferencesSet(kLDDKeyGlowRadiusKey, @(MAX(0.0, MIN(30.0, r))));
    LDDPostDarwinNotification(LDDThemeDidChangeNotification);
}

- (BOOL)keyAnimEnabled { return NO; }
- (void)setKeyAnimEnabled:(BOOL)on { (void)on; }
- (CGFloat)keyAnimStrength {
    CGFloat v = LDDReadFloatPref(kLDDKeyAnimStrengthKey, 1.0);
    return MAX(0.0, MIN(2.0, v));
}
- (void)setKeyAnimStrength:(CGFloat)s {
    LDDPreferencesSet(kLDDKeyAnimStrengthKey, @(MAX(0.0, MIN(2.0, s))));
    LDDPostDarwinNotification(LDDThemeDidChangeNotification);
}

/// 按键光效范围倍率：和参考插件 glowRange 对齐（默认 1.0）。
/// 老版本存的 keyGlowRadius 默认 4.0 是像素半径，这里做一次换算迁移（4.0 -> 1.0）。
- (CGFloat)keyGlowRange {
    id nv = LDDPreferencesCopyCached(kLDDKeyGlowRangeKey);
    if (nv && [nv respondsToSelector:@selector(doubleValue)])
        return MAX(0.0, MIN(3.0, (CGFloat)[nv doubleValue]));
    CGFloat old = LDDReadFloatPref(kLDDKeyGlowRadiusKey, 4.0);
    if (fabs(old - 4.0) < 0.001) return 1.0;
    return MAX(0.0, MIN(3.0, old / 4.0));
}
- (void)setKeyGlowRange:(CGFloat)r {
    LDDPreferencesSet(kLDDKeyGlowRangeKey, @(MAX(0.0, MIN(3.0, r))));
    LDDPostDarwinNotification(LDDThemeDidChangeNotification);
}

- (BOOL)adaptKeyPrimeX { return NO; }
- (void)setAdaptKeyPrimeX:(BOOL)on { (void)on; }

#pragma mark - 神秘功能（移植自白衣168键盘 / KeyboardHook）

static NSString *LDDMysString(NSString *key, NSString *fallback) {
    id v = LDDPreferencesCopyCached(key);
    if (![v isKindOfClass:[NSString class]]) return fallback;
    NSString *s = [(NSString *)v stringByTrimmingCharactersInSet:
                   [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return s.length ? s : fallback;
}

static void LDDMysSet(NSString *key, id value) {
    LDDPreferencesSet(key, value);
    LDDPostDarwinNotification(LDDThemeDidChangeNotification);
}

- (BOOL)mysteryColorEnabled { return LDDReadBoolPref(kLDDMysColorOnKey, NO); }
- (void)setMysteryColorEnabled:(BOOL)on { LDDMysSet(kLDDMysColorOnKey, @(on)); }
- (NSString *)mysteryLightColorHex { return LDDMysString(kLDDMysLightColorKey, @"#EAEAEA"); }
- (void)setMysteryLightColorHex:(NSString *)hex {
    LDDMysSet(kLDDMysLightColorKey, LDDMysString(kLDDMysLightColorKey, hex.length ? hex : @"#EAEAEA"));
}
- (NSString *)mysteryDarkColorHex { return LDDMysString(kLDDMysDarkColorKey, @"#202020"); }
- (void)setMysteryDarkColorHex:(NSString *)hex {
    LDDMysSet(kLDDMysDarkColorKey, hex.length ? hex : @"#202020");
}

- (BOOL)mysteryCornerEnabled { return LDDReadBoolPref(kLDDMysCornerOnKey, NO); }
- (void)setMysteryCornerEnabled:(BOOL)on { LDDMysSet(kLDDMysCornerOnKey, @(on)); }
- (CGFloat)mysteryCornerRadius {
    CGFloat v = LDDReadFloatPref(kLDDMysCornerRadiusKey, 11.5);
    return MAX(0.0, MIN(40.0, v));
}
- (void)setMysteryCornerRadius:(CGFloat)r {
    LDDMysSet(kLDDMysCornerRadiusKey, @(MAX(0.0, MIN(40.0, r))));
}

- (BOOL)mysteryCandidateColorEnabled { return LDDReadBoolPref(kLDDMysCandColorOnKey, NO); }
- (void)setMysteryCandidateColorEnabled:(BOOL)on { LDDMysSet(kLDDMysCandColorOnKey, @(on)); }
- (NSString *)mysteryCandidateColorHex { return LDDMysString(kLDDMysCandColorKey, @"#FFFFFF"); }
- (void)setMysteryCandidateColorHex:(NSString *)hex {
    LDDMysSet(kLDDMysCandColorKey, hex.length ? hex : @"#FFFFFF");
}
- (BOOL)mysteryCandidateGradientEnabled { return LDDReadBoolPref(kLDDMysCandGradientOnKey, NO); }
- (void)setMysteryCandidateGradientEnabled:(BOOL)on { LDDMysSet(kLDDMysCandGradientOnKey, @(on)); }

- (BOOL)mysteryHideChineseEnglish { return LDDReadBoolPref(kLDDMysHideCnEnKey, NO); }
- (void)setMysteryHideChineseEnglish:(BOOL)on { LDDMysSet(kLDDMysHideCnEnKey, @(on)); }
- (BOOL)mysteryHideSeparatorLine { return LDDReadBoolPref(kLDDMysHideSeparatorKey, NO); }
- (void)setMysteryHideSeparatorLine:(BOOL)on { LDDMysSet(kLDDMysHideSeparatorKey, @(on)); }
- (BOOL)mysteryHideSystemKeyBackground { return LDDReadBoolPref(kLDDMysHideSysKeyBgKey, NO); }
- (void)setMysteryHideSystemKeyBackground:(BOOL)on { LDDMysSet(kLDDMysHideSysKeyBgKey, @(on)); }

- (BOOL)mysteryShadowEnabled { return LDDReadBoolPref(kLDDMysShadowOnKey, NO); }
- (void)setMysteryShadowEnabled:(BOOL)on { LDDMysSet(kLDDMysShadowOnKey, @(on)); }
- (CGFloat)mysteryShadowOpacity {
    return MAX(0.0, MIN(1.0, LDDReadFloatPref(kLDDMysShadowOpacityKey, 0.5)));
}
- (void)setMysteryShadowOpacity:(CGFloat)v {
    LDDMysSet(kLDDMysShadowOpacityKey, @(MAX(0.0, MIN(1.0, v))));
}
- (CGFloat)mysteryShadowOffsetX {
    return MAX(-5.0, MIN(5.0, LDDReadFloatPref(kLDDMysShadowOffXKey, 1.0)));
}
- (void)setMysteryShadowOffsetX:(CGFloat)v {
    LDDMysSet(kLDDMysShadowOffXKey, @(MAX(-5.0, MIN(5.0, v))));
}
- (CGFloat)mysteryShadowOffsetY {
    return MAX(-5.0, MIN(5.0, LDDReadFloatPref(kLDDMysShadowOffYKey, 1.0)));
}
- (void)setMysteryShadowOffsetY:(CGFloat)v {
    LDDMysSet(kLDDMysShadowOffYKey, @(MAX(-5.0, MIN(5.0, v))));
}
- (CGFloat)mysteryShadowRadius {
    return MAX(0.0, MIN(10.0, LDDReadFloatPref(kLDDMysShadowRadiusKey, 3.0)));
}
- (void)setMysteryShadowRadius:(CGFloat)v {
    LDDMysSet(kLDDMysShadowRadiusKey, @(MAX(0.0, MIN(10.0, v))));
}

- (BOOL)mysteryBorderEnabled { return LDDReadBoolPref(kLDDMysBorderOnKey, NO); }
- (void)setMysteryBorderEnabled:(BOOL)on { LDDMysSet(kLDDMysBorderOnKey, @(on)); }
- (CGFloat)mysteryBorderWidth {
    return MAX(0.0, MIN(5.0, LDDReadFloatPref(kLDDMysBorderWidthKey, 1.0)));
}
- (void)setMysteryBorderWidth:(CGFloat)v {
    LDDMysSet(kLDDMysBorderWidthKey, @(MAX(0.0, MIN(5.0, v))));
}
- (CGFloat)mysteryBorderOpacity {
    return MAX(0.0, MIN(1.0, LDDReadFloatPref(kLDDMysBorderOpacityKey, 1.0)));
}
- (void)setMysteryBorderOpacity:(CGFloat)v {
    LDDMysSet(kLDDMysBorderOpacityKey, @(MAX(0.0, MIN(1.0, v))));
}
- (NSString *)mysteryBorderLightColorHex { return LDDMysString(kLDDMysBorderLightKey, @"#000000"); }
- (void)setMysteryBorderLightColorHex:(NSString *)hex {
    LDDMysSet(kLDDMysBorderLightKey, hex.length ? hex : @"#000000");
}
- (NSString *)mysteryBorderDarkColorHex { return LDDMysString(kLDDMysBorderDarkKey, @"#FFFFFF"); }
- (void)setMysteryBorderDarkColorHex:(NSString *)hex {
    LDDMysSet(kLDDMysBorderDarkKey, hex.length ? hex : @"#FFFFFF");
}

- (void)ensureDirectories {    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:self.rootDirectory withIntermediateDirectories:YES attributes:nil error:NULL];
    [fm createDirectoryAtPath:self.skinsDirectory withIntermediateDirectories:YES attributes:nil error:NULL];
    [self writeTemplateSkinIfNeeded];
}

/// 1.0.25 起不再自动生成「模板皮肤」：皮肤列表只保留内置的「原生」，
/// 需要模板时从面板的「导出皮肤格式」按钮生成。
- (void)writeTemplateSkinIfNeeded {
    return;
}

/// 1.0.54 生成的微信皮肤 skin.json 里只有 keys、没有任何颜色字段：
/// 一旦逐键贴图没命中，键盘就一点变化都没有（1.0.54 的实测现象）。
/// 1.0.55 起配色由适配器一起写出来，老皮肤在这里原地重建一次 ——
/// 原始素材（style.ini / t26_pinyin.ini / 背景.png）都还在目录里，
/// 重建后 fillMissingKeys 存在，之后每次都会直接跳过。
static void LDDRepairLegacyWeChatSkin(NSString *dir) {
    if (dir.length == 0) return;
    // 素材（t26_pinyin.ini / t9_pinyin.ini）不在，说明这份皮肤是早期版本
    // 只搬了图、没留 ini 的残骸，没法重建 —— 只能让用户重新导入。
    if (![LDDWeChatSkinAdapter isWeChatSkinAtDirectory:dir]) return;

    NSString *jsonPath = [dir stringByAppendingPathComponent:@"skin.json"];
    NSDictionary *old = nil;
    NSData *data = [NSData dataWithContentsOfFile:jsonPath];
    if (data.length) {
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        if ([obj isKindOfClass:[NSDictionary class]]) old = obj;
    }

    // 判断「完整」的标准不是 fillMissingKeys 这个标记，而是实际内容：
    // 有键图映射 + 有键帽底色，才算真的能用。1.0.54 生成的 skin.json
    // 两样都没有，装 1.0.55 后如果只认标记就会漏掉。
    NSDictionary *oldKeys = [old[@"keys"] isKindOfClass:[NSDictionary class]] ? old[@"keys"] : nil;
    NSDictionary *oldKeyStyle = [old[@"key"] isKindOfClass:[NSDictionary class]] ? old[@"key"] : nil;
    BOOL hasKeys = oldKeys.count > 0;
    BOOL hasColor = [oldKeyStyle[@"background"] isKindOfClass:[NSString class]] &&
                    [oldKeyStyle[@"background"] length] > 0;
    // 适配器版本：换了底板图搜索 / 配色的算法就要重算一遍，
    // 否则手机上那份旧 skin.json 永远停在老算法上。
    NSInteger adapterVer = [old[@"adapter"] isKindOfClass:[NSNumber class]]
                           ? [old[@"adapter"] integerValue] : 0;
    if (hasKeys && hasColor && adapterVer >= 4) return;

    NSDictionary *fresh = [LDDWeChatSkinAdapter skinDictionaryForDirectory:dir
                                                              suggestedName:old[@"name"]];
    if (![fresh isKindOfClass:[NSDictionary class]]) {
        LDDDiagLog(@"[repair] adapter nil: %@ (oldKeys=%lu oldColor=%d, ini=%d)",
                   dir.lastPathComponent, (unsigned long)oldKeys.count, hasColor ? 1 : 0,
                   [LDDWeChatSkinAdapter isWeChatSkinAtDirectory:dir] ? 1 : 0);
        return;
    }
    NSMutableDictionary *merged = [fresh mutableCopy];
    if ([old[@"id"] isKindOfClass:[NSString class]]) merged[@"id"] = old[@"id"];
    if ([old[@"name"] isKindOfClass:[NSString class]]) merged[@"name"] = old[@"name"];
    NSData *out = [NSJSONSerialization dataWithJSONObject:merged
                                                 options:NSJSONWritingPrettyPrinted
                                                   error:NULL];
    if ([out writeToFile:jsonPath atomically:YES]) {
        NSDictionary *nk = merged[@"keys"];
        LDDDiagLog(@"[repair] rebuilt %@ keys=%lu main=%@ special=%@",
                   dir.lastPathComponent, (unsigned long)nk.count,
                   merged[@"key"][@"background"], merged[@"specialKey"][@"background"]);
    } else {
        LDDDiagLog(@"[repair] write failed: %@", jsonPath);
    }
}

#pragma mark - 运行期皮肤快照（给 kbd 进程用）

/// 只有设置面板进程需要生成快照；kbd / 微信等被注入进程只负责读。
static BOOL LDDIsPreferencesProcess(void) {
    static BOOL isPrefs;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *bid = [NSBundle mainBundle].bundleIdentifier ?: @"";
        NSString *path = [NSBundle mainBundle].bundlePath ?: @"";
        isPrefs = [bid isEqualToString:@"com.apple.Preferences"] ||
                  [path rangeOfString:@"/Preferences.app/"].location != NSNotFound;
    });
    return isPrefs;
}

/// 把一套皮肤的 skin.json 连同它引用的全部图片打成 base64 JSON。
/// 只打包「被引用到的」图，避免把整个素材目录（微信皮肤 190 个文件）搬进 plist。
- (nullable NSString *)snapshotBase64ForTheme:(LDDTheme *)theme {
    if (theme.path.length == 0) return nil;
    NSString *jsonPath = [theme.path stringByAppendingPathComponent:@"skin.json"];
    NSData *jsonData = [NSData dataWithContentsOfFile:jsonPath];
    if (jsonData.length == 0) return nil;
    id obj = [NSJSONSerialization JSONObjectWithData:jsonData options:0 error:NULL];
    if (![obj isKindOfClass:[NSDictionary class]]) return nil;
    NSMutableDictionary *skin = [obj mutableCopy];

    NSMutableDictionary<NSString *, NSString *> *images = [NSMutableDictionary dictionary];
    __block NSUInteger total = 0;
    void (^pack)(id) = ^(id rel) {
        if (![rel isKindOfClass:[NSString class]] || [(NSString *)rel length] == 0) return;
        if (images[rel]) return;
        if (total > 6 * 1024 * 1024) return;                 // 上限保护
        NSString *full = [theme.path stringByAppendingPathComponent:rel];
        NSData *d = [NSData dataWithContentsOfFile:full];
        if (d.length == 0 || d.length > 3 * 1024 * 1024) return;
        total += d.length;
        images[rel] = [d base64EncodedStringWithOptions:0];
    };
    // keyboard.backgroundImage
    id kb = skin[@"keyboard"];
    if ([kb isKindOfClass:[NSDictionary class]]) pack(((NSDictionary *)kb)[@"backgroundImage"]);
    // keys：值可能是 "路径"，也可能是 {image:"路径"}
    void (^packMap)(id) = ^(id map) {
        if (![map isKindOfClass:[NSDictionary class]]) return;
        for (id k in (NSDictionary *)map) {
            id v = ((NSDictionary *)map)[k];
            if ([v isKindOfClass:[NSString class]]) pack(v);
            else if ([v isKindOfClass:[NSDictionary class]]) pack(((NSDictionary *)v)[@"image"]);
        }
    };
    packMap(skin[@"keys"]);
    packMap(skin[@"planes"]);
    id planes = skin[@"planes"];
    if ([planes isKindOfClass:[NSDictionary class]]) {
        for (id p in (NSDictionary *)planes) packMap(((NSDictionary *)planes)[p]);
    }
    if (images.count == 0) return nil;
    skin[@"__images"] = images;
    NSData *out = [NSJSONSerialization dataWithJSONObject:skin options:0 error:NULL];
    if (out.length == 0) return nil;
    return [out base64EncodedStringWithOptions:0];
}

/// kbd 侧：把 plist 里的快照还原成临时目录里的一套标准皮肤，再走正常解析。
/// 临时目录一定可写，图片和 skin.json 都在本地，不再依赖沙盒没放行的 Skins 目录。
- (nullable LDDTheme *)runtimeThemeFromSnapshot {
    NSString *b64 = LDDPreferencesCopyCached(kLDDRuntimeSnapshotKey);
    if (![b64 isKindOfClass:[NSString class]] || b64.length < 32) return nil;
    if ([b64 isEqualToString:self.snapshotCacheKey] && self.snapshotTheme) return self.snapshotTheme;

    NSData *json = [[NSData alloc] initWithBase64EncodedString:b64
                                                      options:NSDataBase64DecodingIgnoreUnknownCharacters];
    id obj = json.length ? [NSJSONSerialization JSONObjectWithData:json options:0 error:NULL] : nil;
    if (![obj isKindOfClass:[NSDictionary class]]) return nil;
    NSMutableDictionary *skin = [obj mutableCopy];
    NSDictionary *images = skin[@"__images"];
    if (![images isKindOfClass:[NSDictionary class]] || images.count == 0) return nil;

    NSString *ident = skin[@"id"];
    if (![ident isKindOfClass:[NSString class]] || ident.length == 0) ident = @"skin";
    ident = [ident stringByReplacingOccurrencesOfString:@"/" withString:@"_"];

    NSFileManager *fm = [NSFileManager defaultManager];

    /// 还原目录：kbd 的 tmp 有时只读，依次退到 /var/jb/tmp、/tmp。
    /// 这两个位置已被诊断日志验证过可写。
    NSString *dir = nil;
    for (NSString *base in @[ NSTemporaryDirectory() ?: @"/tmp",
                              @"/var/jb/tmp",
                              @"/tmp" ]) {
        NSString *cand = [base stringByAppendingPathComponent:
                          [@"lowkey-runtime-" stringByAppendingString:ident]];
        if ([fm createDirectoryAtPath:cand withIntermediateDirectories:YES attributes:nil error:NULL]) {
            dir = cand;
            break;
        }
    }
    if (dir.length == 0) return nil;

    for (NSString *rel in images) {
        NSString *full = [dir stringByAppendingPathComponent:rel];
        [fm createDirectoryAtPath:[full stringByDeletingLastPathComponent]
      withIntermediateDirectories:YES attributes:nil error:NULL];
        NSData *d = [[NSData alloc] initWithBase64EncodedString:images[rel]
                                                       options:NSDataBase64DecodingIgnoreUnknownCharacters];
        if (d.length) [d writeToFile:full atomically:YES];
    }

    [skin removeObjectForKey:@"__images"];
    NSData *plain = [NSJSONSerialization dataWithJSONObject:skin options:0 error:NULL];
    [plain writeToFile:[dir stringByAppendingPathComponent:@"skin.json"] atomically:YES];

    LDDTheme *t = [LDDTheme themeAtPath:dir];
    if (!t) return nil;
    self.snapshotCacheKey = b64;
    self.snapshotTheme = t;
    LDDDiagLog(@"[runtime] restored snapshot theme=%@ keys=%lu bg=%d images=%lu",
               t.name, (unsigned long)t.keyImagePaths.count,
               t.keyboardBackgroundImage ? 1 : 0, (unsigned long)images.count);
    return t;
}

/// 设置面板进程：把当前选中的皮肤发布成快照，供 kbd 读取。
- (void)publishRuntimeSnapshot {
    if (!LDDIsPreferencesProcess()) return;
    static BOOL publishing = NO;
    if (publishing) return;          // reloadThemes <-> publish 互相调用时的防重入
    publishing = YES;
    @try {
        LDDTheme *t = [self currentTheme];
        if (!t) return;
        // 快照自己还原出来的临时皮肤不能再打包回 plist（避免无限套娃）。
        // 真正的皮肤一定在 .../LowKeyKeyboard/Skins/<id> 下，按这个判。
        if ([t.path rangeOfString:@"/LowKeyKeyboard/Skins/"].location == NSNotFound) return;
        if (t.systemDefault || t.path.length == 0) {
            if (LDDPreferencesCopyCached(kLDDRuntimeSnapshotKey)) {
                LDDPreferencesSet(kLDDRuntimeSnapshotKey, nil);
                LDDDiagLog(@"[runtime] cleared snapshot (native selected)");
            }
            return;
        }
        NSString *b64 = [self snapshotBase64ForTheme:t];
        if (b64.length == 0) {
            LDDDiagLog(@"[runtime] publish skipped: no images for %@ (path=%@)", t.name, t.path);
            return;
        }
        NSString *old = LDDPreferencesCopyCached(kLDDRuntimeSnapshotKey);
        if ([old isEqualToString:b64]) return;              // 没变就不写，省 I/O
        LDDPreferencesSet(kLDDRuntimeSnapshotKey, b64);
        LDDDiagLog(@"[runtime] published snapshot %@ (%lu KB, keys=%lu)",
                   t.name, (unsigned long)(b64.length / 1024), (unsigned long)t.keyImagePaths.count);
    } @finally {
        publishing = NO;
    }
}

- (void)reloadThemes {
    [self ensureDirectories];
    NSMutableArray *list = [NSMutableArray arrayWithArray:[LDDTheme builtinThemes]];

    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    // 两套根目录（/var/mobile 与 /var/jb/var/mobile）互为镜像，同一套皮肤会
    // 以不同绝对路径出现两次，列表里就是两条同名同图。按 identifier 去重。
    NSMutableSet<NSString *> *seenIDs = [NSMutableSet set];
    for (LDDTheme *t in list) {
        if (t.identifier.length) [seenIDs addObject:t.identifier];
    }
    for (NSString *skinsDir in [self readableSkinsDirectories]) {
        NSArray<NSString *> *dirs = [fm contentsOfDirectoryAtPath:skinsDir error:NULL];
        for (NSString *dir in dirs) {
            NSString *full = [skinsDir stringByAppendingPathComponent:dir];
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:full isDirectory:&isDir] || !isDir) continue;
            if ([seen containsObject:full]) continue;
            // 旧版本（<=1.0.24）在每个被注入进程里自动生成「模板皮肤」，现在
            // 不再生成，但残留目录会在列表里一直挂着一项。直接忽略，不删盘。
            if ([dir rangeOfString:@"模板皮肤"].location != NSNotFound) continue;
            // 抓取产生的包不再进皮肤列表（1.0.35 起只导出 ZIP）。老版本装进
            // Skins 的「系统键盘_逐键_*」也一并忽略，避免列表里多出两套。
            if ([dir hasPrefix:@"系统键盘"]) continue;
            [seen addObject:full];
            LDDRepairLegacyWeChatSkin(full);
            LDDTheme *theme = [LDDTheme themeAtPath:full];
            if (!theme) continue;
            if (theme.identifier.length && [seenIDs containsObject:theme.identifier]) continue;
            if (theme.identifier.length) [seenIDs addObject:theme.identifier];
            [list addObject:theme];
        }
    }

    [list sortUsingComparator:^NSComparisonResult(LDDTheme *a, LDDTheme *b) {
        // 原生永远置顶：它代表「不换皮」，放在第一项最符合直觉。
        if (a.systemDefault != b.systemDefault) return a.systemDefault ? NSOrderedAscending : NSOrderedDescending;
        if (a.builtin != b.builtin) return a.builtin ? NSOrderedAscending : NSOrderedDescending;
        return [a.name localizedCompare:b.name];
    }];

    // 同名去重：内置只有一个「原生」，磁盘上若还留着同名皮肤（老版本导出、
    // 用户自己导入的副本），列表里就会并排出现两个「原生」。保留排在前面的
    // 那个（内置优先），其余不再显示。
    NSMutableArray<LDDTheme *> *unique = [NSMutableArray array];
    NSMutableSet<NSString *> *names = [NSMutableSet set];
    for (LDDTheme *t in list) {
        NSString *n = [t.name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (n.length == 0) n = t.identifier ?: @"";
        if ([names containsObject:n]) continue;
        [names addObject:n];
        [unique addObject:t];
    }
    self.mutableThemes = unique;

    // 设置面板进程顺手发布一次运行期快照：kbd 读不到 Skins 目录，
    // 只能靠这份塞在偏好 plist 里的自包含副本。
    [self publishRuntimeSnapshot];
}

- (NSArray<LDDTheme *> *)themes {
    if (self.mutableThemes.count == 0) [self reloadThemes];
    return [self.mutableThemes copy];
}

/// 当前系统的深浅。键盘进程里取 UIScreen 的 traitCollection 最准；
/// 扩展里 Screen 可能没有，退回进程当前的 traitCollection。
static NSString *LDDCurrentInterfaceStyle(void) {
    if (@available(iOS 12.0, *)) {
        UITraitCollection *tc = nil;
        @try { tc = [UIScreen mainScreen].traitCollection; } @catch (__unused NSException *e) {}
        if (!tc) tc = UITraitCollection.currentTraitCollection;
        if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) return @"dark";
    }
    return @"light";
}

- (nullable LDDTheme *)currentTheme {
    NSString *selected = LDDPreferencesCopyCached(kLDDSelectedKey);
    if (![selected isKindOfClass:[NSString class]] || selected.length == 0) {
        return self.themes.firstObject;
    }

    // 设置页没有代码，无法枚举已导入的皮肤，因此提供一个虚拟选项：
    // selectedSkin == "imported-latest" 时自动取 Skins 目录里最后修改的那个皮肤。
    if ([selected isEqualToString:@"imported-latest"]) {
        LDDTheme *latest = nil;
        NSTimeInterval latestTime = 0;
        for (LDDTheme *theme in self.themes) {
            if (![theme.identifier hasPrefix:@"imported-"]) continue;
            NSDictionary *attrs = theme.path.length
                ? [[NSFileManager defaultManager] attributesOfItemAtPath:theme.path error:NULL]
                : nil;
            NSTimeInterval t = [attrs[NSFileModificationDate] timeIntervalSince1970];
            if (!latest || t > latestTime) { latest = theme; latestTime = t; }
        }
        return latest ?: self.themes.firstObject;
    }

    LDDTheme *hit = nil;
    for (LDDTheme *theme in self.themes) {
        if ([theme.identifier isEqualToString:selected]) { hit = theme; break; }
    }
    if (!hit) {
        // kbd 进程扫不到皮肤目录（沙盒只放行 Preferences），退到偏好 plist 里的
        // 自包含快照。这一条是「设置里选了微信皮肤、键盘里却还是原生」的正解。
        LDDTheme *snap = [self runtimeThemeFromSnapshot];
        if (snap) return snap;
        return self.themes.firstObject;
    }

    // 抓取出来的皮肤按「浅色 / 深色」分成两套。系统切深浅时自动挑对应的那套，
    // 否则浅色截图贴到深色键盘上会一片白块。
    if ([hit.identifier hasPrefix:@"system-keys-native"]) {
        NSString *want = [LDDCurrentInterfaceStyle() isEqualToString:@"dark"]
                       ? @"system-keys-native-dark" : @"system-keys-native-light";
        for (LDDTheme *theme in self.themes) {
            if ([theme.identifier isEqualToString:want]) return theme;
        }
    }
    return hit;
}

- (BOOL)selectThemeWithIdentifier:(NSString *)identifier {
    if (![identifier isKindOfClass:[NSString class]] || identifier.length == 0) return NO;
    LDDPreferencesSet(kLDDSelectedKey, identifier);
    // 选中一套皮肤（不是「原生」）= 用户明确要换肤。主开关这时还没开的话，
    // 直接替他打开 —— 否则就是「导入了、打勾了、键盘一点反应没有」。
    if (![identifier isEqualToString:@"lowkey.native"] && ![self enabled]) {
        self.enabled = YES;
    }
    // 立刻发布快照：kbd 收到换肤通知时就能拿到完整皮肤（含图片），
    // 不用等下次打开设置页。
    [self publishRuntimeSnapshot];
    LDDPostDarwinNotification(LDDThemeDidChangeNotification);
    return YES;
}

- (nullable LDDTheme *)importThemeFromZip:(NSString *)zipPath error:(NSError **)error {
    [self ensureDirectories];
    NSFileManager *fm = [NSFileManager defaultManager];

    NSString *temp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"lowkey-import-%@", [[NSUUID UUID] UUIDString]]];
    if (![LDDZipArchive extractArchiveAtPath:zipPath toPath:temp error:error]) return nil;

    // 若 zip 里只有一层目录，向下钻取
    NSString *skinRoot = temp;
    for (NSInteger depth = 0; depth < 3; depth++) {
        NSArray *items = [fm contentsOfDirectoryAtPath:skinRoot error:NULL];
        NSMutableArray *visible = [NSMutableArray array];
        for (NSString *item in items) {
            if ([item hasPrefix:@"."] || [item isEqualToString:@"__MACOSX"]) continue;
            [visible addObject:item];
        }
        if (visible.count == 1) {
            NSString *only = [skinRoot stringByAppendingPathComponent:visible.firstObject];
            BOOL isDir = NO;
            if ([fm fileExistsAtPath:only isDirectory:&isDir] && isDir) {
                skinRoot = only;
                continue;
            }
        }
        break;
    }

    NSString *displayName = zipPath.lastPathComponent.stringByDeletingPathExtension;

    // 只支持系统原生键盘皮肤。微信输入法 / 百度输入法的私有皮肤格式不再适配，
    // 认出来就直接拒绝，别退回通用解析器造一个「导入成功但没变化」的空皮肤。
    if ([LDDWeChatSkinAdapter isWeChatSkinAtDirectory:skinRoot]) {
        LDDDiagLog(@"[import] third-party input skin rejected: %@", skinRoot);
        [fm removeItemAtPath:temp error:NULL];
        if (error) {
            *error = [NSError errorWithDomain:@"com.lowkey.keyboard" code:13 userInfo:@{
                NSLocalizedDescriptionKey: @"仅支持系统原生键盘皮肤包，不支持微信输入法皮肤"
            }];
        }
        return nil;
    }
    NSDictionary *skinDict = [LDDThemeAdapter skinDictionaryForDirectory:skinRoot suggestedName:displayName];
    if (!skinDict) {
        [fm removeItemAtPath:temp error:NULL];
        if (error) {
            *error = [NSError errorWithDomain:@"com.lowkey.keyboard" code:10 userInfo:@{
                NSLocalizedDescriptionKey: @"这个 ZIP 里没有找到可用的皮肤配置或素材"
            }];
        }
        return nil;
    }

    NSString *identifier = [NSString stringWithFormat:@"imported-%@", [[NSUUID UUID] UUIDString]];
    NSMutableDictionary *finalDict = [skinDict mutableCopy];
    finalDict[@"id"] = identifier;
    if (![finalDict[@"name"] isKindOfClass:[NSString class]] || [finalDict[@"name"] length] == 0) {
        finalDict[@"name"] = displayName;
    }

    NSData *json = [NSJSONSerialization dataWithJSONObject:finalDict options:NSJSONWritingPrettyPrinted error:NULL];
    [json writeToFile:[skinRoot stringByAppendingPathComponent:@"skin.json"] atomically:YES];

    NSString *destination = [self.skinsDirectory stringByAppendingPathComponent:identifier];
    [fm removeItemAtPath:destination error:NULL];
    NSError *moveError = nil;
    if (![fm moveItemAtPath:skinRoot toPath:destination error:&moveError]) {
        [fm removeItemAtPath:temp error:NULL];
        if (error) *error = moveError;
        return nil;
    }
    [fm removeItemAtPath:temp error:NULL];

    [self reloadThemes];
    LDDTheme *theme = [LDDTheme themeAtPath:destination];
    if (theme) [self selectThemeWithIdentifier:theme.identifier];
    return theme;
}

- (BOOL)deleteTheme:(LDDTheme *)theme error:(NSError **)error {
    if (!theme || theme.builtin || theme.path.length == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"com.lowkey.keyboard" code:11 userInfo:@{
                NSLocalizedDescriptionKey: @"内置皮肤不能删除"
            }];
        }
        return NO;
    }
    BOOL ok = [[NSFileManager defaultManager] removeItemAtPath:theme.path error:error];
    if (ok) {
        if ([[self currentTheme].identifier isEqualToString:theme.identifier]) {
            LDDPreferencesSet(kLDDSelectedKey, self.themes.firstObject.identifier ?: @"");
        }
        [self reloadThemes];
        LDDPostDarwinNotification(LDDThemeDidChangeNotification);
    }
    return ok;
}

#pragma mark - 抓取皮肤格式

/// UIColor → #RRGGBB / #RRGGBBAA
static NSString *LDDHexStringFromColor(UIColor *color) {
    if (!color) return nil;
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 0;
        if ([color getWhite:&w alpha:&a]) {
            r = g = b = w;
        } else {
            return nil;
        }
    }
    int R = (int)lround(r * 255.0), G = (int)lround(g * 255.0), B = (int)lround(b * 255.0);
    int A = (int)lround(a * 255.0);
    if (A >= 255) return [NSString stringWithFormat:@"#%02X%02X%02X", R, G, B];
    return [NSString stringWithFormat:@"#%02X%02X%02X%02X", R, G, B, A];
}

static void LDDSetColor(NSMutableDictionary *dict, NSString *key, UIColor *color) {
    NSString *hex = LDDHexStringFromColor(color);
    if (hex) dict[key] = hex;
}

static NSDictionary *LDDKeyStyleDictionary(LDDKeyStyle *style, NSString *imageName) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    if (!style) return d;
    LDDSetColor(d, @"background", style.background);
    LDDSetColor(d, @"pressed", style.pressed);
    LDDSetColor(d, @"text", style.text);
    LDDSetColor(d, @"secondaryText", style.secondaryText);
    LDDSetColor(d, @"border", style.border);
    LDDSetColor(d, @"shadow", style.shadow);
    if (style.cornerRadius > 0) d[@"cornerRadius"] = @(style.cornerRadius);
    if (style.borderWidth > 0) d[@"borderWidth"] = @(style.borderWidth);
    if (imageName.length) d[@"backgroundImage"] = imageName;
    return d;
}

/// 生成一张示例键盘底图，保证导出的模板「直接能用」，也方便用户覆盖它
static NSData *LDDDemoBackgroundPNG(void) {
    CGSize size = CGSizeMake(1080, 620);
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = YES;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef c = ctx.CGContext;
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        NSArray *colors = @[(__bridge id)[UIColor colorWithRed:0.95 green:0.95 blue:0.97 alpha:1].CGColor,
                            (__bridge id)[UIColor colorWithRed:0.88 green:0.89 blue:0.93 alpha:1].CGColor];
        CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, NULL);
        CGContextDrawLinearGradient(c, gradient, CGPointMake(0, 0), CGPointMake(0, size.height), 0);
        CGGradientRelease(gradient);
        CGColorSpaceRelease(space);
    }];
    return UIImagePNGRepresentation(image);
}

/// 抓取一套皮肤的完整命名格式，导出成可直接改图的标准皮肤包（zip）。
/// theme 传 nil 时抓当前正在用的皮肤；返回 zip 的绝对路径。
- (nullable NSString *)exportFormatTemplateForTheme:(nullable LDDTheme *)theme error:(NSError **)error {
    [self ensureDirectories];
    NSFileManager *fm = [NSFileManager defaultManager];

    LDDTheme *source = theme ?: [self currentTheme];
    NSString *displayName = source.name.length ? source.name : @"我的皮肤";
    NSString *baseName = [NSString stringWithFormat:@"%@_格式包", displayName];
    // 文件名里去掉 / : 等非法字符
    for (NSString *bad in @[@"/", @":", @"\\", @"\n"]) {
        baseName = [baseName stringByReplacingOccurrencesOfString:bad withString:@"_"];
    }

    NSString *exports = [self.rootDirectory stringByAppendingPathComponent:@"Exports"];
    [fm createDirectoryAtPath:exports withIntermediateDirectories:YES attributes:nil error:NULL];

    NSString *packageDir = [exports stringByAppendingPathComponent:baseName];
    [fm removeItemAtPath:packageDir error:NULL];
    if (![fm createDirectoryAtPath:packageDir withIntermediateDirectories:YES attributes:nil error:error]) {
        return nil;
    }
    NSString *assetsDir = [packageDir stringByAppendingPathComponent:@"assets"];
    [fm createDirectoryAtPath:assetsDir withIntermediateDirectories:YES attributes:nil error:NULL];

    // ---- 1) 复制源皮肤里的图片素材，保留原文件名（这就是「抓取」的部分）
    NSMutableArray<NSString *> *copiedImages = [NSMutableArray array];
    NSString *bgImageName = nil;
    if (source.path.length && [fm fileExistsAtPath:source.path]) {
        NSArray *items = [fm contentsOfDirectoryAtPath:source.path error:NULL] ?: @[];
        for (NSString *item in items) {
            NSString *lower = item.lowercaseString;
            if (!([lower hasSuffix:@".png"] || [lower hasSuffix:@".jpg"] || [lower hasSuffix:@".jpeg"])) continue;
            NSString *src = [source.path stringByAppendingPathComponent:item];
            NSString *dst = [assetsDir stringByAppendingPathComponent:item];
            if ([fm copyItemAtPath:src toPath:dst error:NULL]) {
                [copiedImages addObject:item];
                if (!bgImageName) bgImageName = item;
            }
        }
        // assets 子目录里的图片也一并带上
        NSString *srcAssets = [source.path stringByAppendingPathComponent:@"assets"];
        NSArray *subItems = [fm contentsOfDirectoryAtPath:srcAssets error:NULL] ?: @[];
        for (NSString *item in subItems) {
            NSString *lower = item.lowercaseString;
            if (!([lower hasSuffix:@".png"] || [lower hasSuffix:@".jpg"] || [lower hasSuffix:@".jpeg"])) continue;
            NSString *src = [srcAssets stringByAppendingPathComponent:item];
            NSString *dst = [assetsDir stringByAppendingPathComponent:item];
            if ([fm copyItemAtPath:src toPath:dst error:NULL]) {
                [copiedImages addObject:[@"assets/" stringByAppendingString:item]];
                if (!bgImageName) bgImageName = [@"assets/" stringByAppendingString:item];
            }
        }
    }
    if (!bgImageName) {
        // 内置皮肤没有图片：给一张示例图，用户直接覆盖即可
        NSData *png = LDDDemoBackgroundPNG();
        if (png) {
            [png writeToFile:[assetsDir stringByAppendingPathComponent:@"keyboard_bg.png"] atomically:YES];
            bgImageName = @"assets/keyboard_bg.png";
        }
    }

    // ---- 2) skin.json：字段全部展开，值用当前皮肤的真实值
    NSMutableDictionary *root = [NSMutableDictionary dictionary];
    root[@"id"] = [NSString stringWithFormat:@"%@-copy", source.identifier ?: @"my-skin"];
    root[@"name"] = displayName;
    root[@"author"] = source.author.length ? source.author : @"你的名字";
    root[@"version"] = source.version.length ? source.version : @"1.0";
    root[@"appearance"] = source.appearance.length ? source.appearance : @"light";

    NSMutableDictionary *keyboard = [NSMutableDictionary dictionary];
    LDDSetColor(keyboard, @"background", source.keyboardBackground);
    if (bgImageName) keyboard[@"backgroundImage"] = bgImageName;
    keyboard[@"blur"] = @(source.keyboardBlur);
    root[@"keyboard"] = keyboard;

    root[@"key"] = LDDKeyStyleDictionary(source.keyStyle, nil);
    root[@"specialKey"] = LDDKeyStyleDictionary(source.specialKeyStyle, nil);
    root[@"returnKey"] = LDDKeyStyleDictionary(source.returnKeyStyle, nil);

    root[@"font"] = @{ @"name": source.fontName.length ? source.fontName : @"PingFangSC-Regular",
                       @"size": @(source.fontSize) };
    root[@"metrics"] = @{ @"keyGap": @(source.keyGap),
                          @"rowGap": @(source.rowGap),
                          @"inset": @(source.edgeInset) };

    NSData *json = [NSJSONSerialization dataWithJSONObject:root
                                                   options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys)
                                                     error:NULL];
    [json writeToFile:[packageDir stringByAppendingPathComponent:@"skin.json"] atomically:YES];

    // ---- 3) 说明.txt
    NSMutableString *readme = [NSMutableString string];
    [readme appendFormat:@"低调键盘 · 皮肤格式（从「%@」抓取）\n", displayName];
    [readme appendString:@"========================================\n\n"];
    [readme appendString:@"这个压缩包就是一套完整皮肤，解压后可直接改：\n"];
    [readme appendString:@"  · skin.json  改颜色、字号、间距\n"];
    [readme appendString:@"  · assets/    换图片（保持文件名不变最省事）\n\n"];
    [readme appendString:@"安装位置：\n"];
    [readme appendString:@"  /var/mobile/Library/LowKeyKeyboard/Skins/<文件夹名>/\n\n"];
    [readme appendString:@"命名规则：\n"];
    [readme appendString:@"  1. 清单文件必须叫 skin.json（同时兼容 theme.json / manifest.json / config.json）。\n"];
    [readme appendString:@"  2. 图片名任意，但必须和 skin.json 里 backgroundImage 的值完全一致，区分大小写。\n"];
    [readme appendString:@"  3. 相对路径按皮肤文件夹解析；也可以写绝对路径。\n"];
    [readme appendString:@"  4. 支持 png / jpg / jpeg，推荐 3x 图，按键图 120x120 左右。\n"];
    [readme appendString:@"  5. 文件夹名建议用英文，避免解压工具乱码。\n\n"];
    [readme appendString:@"字段（都可省略，省略即用默认值）：\n"];
    [readme appendString:@"  id / name / author / version   标识与显示名\n"];
    [readme appendString:@"  appearance                     light 或 dark\n"];
    [readme appendString:@"  keyboard.background            键盘底色 #RRGGBB / #RRGGBBAA\n"];
    [readme appendString:@"  keyboard.backgroundImage       键盘背景图\n"];
    [readme appendString:@"  keyboard.blur                  背景模糊半径，0 为不模糊\n"];
    [readme appendString:@"  key / specialKey / returnKey   普通键 / 功能键 / 回车键\n"];
    [readme appendString:@"    background / pressed         常态 / 按下底色\n"];
    [readme appendString:@"    text / secondaryText         主文字 / 次要文字颜色\n"];
    [readme appendString:@"    border / shadow              描边 / 阴影颜色\n"];
    [readme appendString:@"    cornerRadius / borderWidth   圆角 / 描边宽度\n"];
    [readme appendString:@"    backgroundImage              按键背景图\n"];
    [readme appendString:@"  font.name / font.size          字体名 / 字号（0 跟随系统）\n"];
    [readme appendString:@"  metrics.keyGap / rowGap / inset 键距 / 行距 / 两侧留白\n\n"];
    if (copiedImages.count) {
        [readme appendString:@"本包已抓取的图片：\n"];
        for (NSString *n in copiedImages) [readme appendFormat:@"  assets/%@\n", n];
        [readme appendString:@"\n"];
    }
    [readme appendString:@"改完把整个文件夹放到 Skins 下，回设置里选它即可。\n"];
    [readme writeToFile:[packageDir stringByAppendingPathComponent:@"说明.txt"]
             atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    [@"把图片放进这个目录，文件名与 skin.json 里 backgroundImage 的值保持一致。\n"
      writeToFile:[assetsDir stringByAppendingPathComponent:@"README.txt"]
      atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    // ---- 4) 打包
    NSString *zipPath = [exports stringByAppendingPathComponent:[baseName stringByAppendingString:@".zip"]];
    if (![LDDZipWriter writeZipAtPath:zipPath fromDirectory:packageDir error:error]) {
        return nil;
    }

    // 抓取多发生在 App 进程，它只写自己读得到的那套根目录（沙盒下是
    // /var/jb/var/mobile/...），而设置进程读的是 /var/mobile/...，
    // 不镜像的话面板里永远看不到刚抓到的这套皮肤。
    for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
        NSString *skinRoot = [root stringByAppendingPathComponent:@"Skins"];
        NSString *mirror = [skinRoot stringByAppendingPathComponent:baseName];
        // /var/jb/var/mobile 在某环境里是 /var/mobile 的软链：两边其实是同一个
        // 目录。这时绝不能「先删目标再拷贝」——删的就是刚写好的那份。
        NSString *realPkg = [packageDir stringByResolvingSymlinksInPath];
        NSString *realMirror = [mirror stringByResolvingSymlinksInPath];
        if (![mirror isEqualToString:packageDir] && ![realPkg isEqualToString:realMirror]) {
            [fm createDirectoryAtPath:skinRoot withIntermediateDirectories:YES attributes:nil error:NULL];
            [fm removeItemAtPath:mirror error:NULL];
            [fm copyItemAtPath:packageDir toPath:mirror error:NULL];
        }
        NSString *exportRoot = [root stringByAppendingPathComponent:@"Exports"];
        NSString *mirrorZip = [exportRoot stringByAppendingPathComponent:zipPath.lastPathComponent];
        NSString *realZip = [zipPath stringByResolvingSymlinksInPath];
        NSString *realMirrorZip = [mirrorZip stringByResolvingSymlinksInPath];
        if (![mirrorZip isEqualToString:zipPath] && ![realZip isEqualToString:realMirrorZip]) {
            [fm createDirectoryAtPath:exportRoot withIntermediateDirectories:YES attributes:nil error:NULL];
            [fm removeItemAtPath:mirrorZip error:NULL];
            [fm copyItemAtPath:zipPath toPath:mirrorZip error:NULL];
        }
    }
    LDDDiagLog(@"[export] skin format template -> %@", zipPath);
    return zipPath;
}

#pragma mark - 逐键抓取系统键盘

- (NSString *)exportsDirectory {
    NSString *dir = [[self writableRootDirectory] stringByAppendingPathComponent:@"Exports"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    return dir;
}

#pragma mark - 抓取记录索引

- (NSArray<NSDictionary *> *)captureIndex {
    NSMutableArray *all = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
        NSData *data = [NSData dataWithContentsOfFile:
            [root stringByAppendingPathComponent:@"captures.json"]];
        if (!data) continue;
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        if (![obj isKindOfClass:[NSArray class]]) continue;
        for (NSDictionary *e in obj) {
            if (![e isKindOfClass:[NSDictionary class]]) continue;
            NSString *zip = e[@"zip"];
            if (![zip isKindOfClass:[NSString class]] || zip.length == 0) continue;
            NSString *name = zip.lastPathComponent;
            if ([seen containsObject:name]) continue;
            [seen addObject:name];
            [all addObject:e];
        }
    }
    return all;
}

- (void)writeCaptureIndex:(NSArray *)list {
    NSData *data = [NSJSONSerialization dataWithJSONObject:list
                                                   options:NSJSONWritingPrettyPrinted
                                                     error:NULL];
    if (!data) return;
    for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
        [[NSFileManager defaultManager] createDirectoryAtPath:root
                                  withIntermediateDirectories:YES attributes:nil error:NULL];
        [data writeToFile:[root stringByAppendingPathComponent:@"captures.json"] atomically:YES];
    }
}

- (void)appendCaptureIndexEntry:(NSDictionary *)info {
    NSString *zip = info[@"zip"];
    if (![zip isKindOfClass:[NSString class]] || zip.length == 0) return;
    NSString *name = zip.lastPathComponent;

    NSMutableArray *list = [NSMutableArray array];
    for (NSDictionary *e in [self captureIndex]) {
        NSString *n = [e[@"zip"] lastPathComponent];
        if (n && [n isEqualToString:name]) continue;
        [list addObject:e];
    }
    [list insertObject:@{
        @"zip": zip,
        @"time": info[@"time"] ?: @(0),
        @"count": info[@"count"] ?: @(0),
        @"planes": info[@"planes"] ?: @[],
        @"kind": info[@"kind"] ?: @"qwerty",
        @"plane": info[@"plane"] ?: @"",
        @"appearance": info[@"appearance"] ?: @"",
        @"title": info[@"title"] ?: @"",
    } atIndex:0];

    // 现在浅色 / 深色分开存，一次切换深浅就会各留一条，12 条很容易撑满。
    // 留 30 条（约两周的正常使用），超出的连 zip 一起删掉。
    while (list.count > 30) {
        NSDictionary *oldest = list.lastObject;
        [list removeLastObject];
        NSString *oldZip = oldest[@"zip"];
        if (![oldZip isKindOfClass:[NSString class]]) continue;
        for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
            [[NSFileManager defaultManager] removeItemAtPath:
                [[root stringByAppendingPathComponent:@"Exports"]
                    stringByAppendingPathComponent:oldZip.lastPathComponent] error:NULL];
        }
    }
    [self writeCaptureIndex:list];
}

- (NSArray<NSDictionary *> *)systemKeyCaptures {
    NSFileManager *fm = [NSFileManager defaultManager];

    NSMutableDictionary<NSString *, NSDictionary *> *indexByName = [NSMutableDictionary dictionary];
    for (NSDictionary *e in [self captureIndex]) {
        NSString *zip = e[@"zip"];
        if ([zip isKindOfClass:[NSString class]] && zip.length) {
            indexByName[zip.lastPathComponent] = e;
        }
    }

    // 抓取发生在 App / kbd 进程，写的是它自己那套根目录；设置面板读的
    // 可能是另一套。两边都扫一遍，按文件名去重（镜像的同一份），取较新的
    // 那份，才不会出现「抓成功了但记录里没有」。
    NSMutableDictionary<NSString *, NSMutableDictionary *> *byName = [NSMutableDictionary dictionary];
    for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
        NSString *dir = [root stringByAppendingPathComponent:@"Exports"];
        for (NSString *name in ([fm contentsOfDirectoryAtPath:dir error:NULL] ?: @[])) {
            // 系统键盘 / 系统表情两套 zip 都要进记录（1.0.44 起有表情包）
            if (![name hasPrefix:@"系统"] ||
                ![name.pathExtension.lowercaseString isEqualToString:@"zip"]) continue;
            NSString *full = [dir stringByAppendingPathComponent:name];
            NSDictionary *attrs = [fm attributesOfItemAtPath:full error:NULL];
            if (!attrs) continue;
            NSTimeInterval mtime = [attrs[NSFileModificationDate] timeIntervalSince1970];
            NSDictionary *old = byName[name];
            if (old && [old[@"time"] doubleValue] >= mtime) continue;

            NSMutableDictionary *item = [NSMutableDictionary dictionary];
            item[@"zip"] = full;
            item[@"name"] = name;
            item[@"time"] = @(mtime);
            NSDictionary *meta = indexByName[name];
            if (meta) {
                if (meta[@"count"]) item[@"count"] = meta[@"count"];
                if (meta[@"planes"]) item[@"planes"] = meta[@"planes"];
                if (meta[@"kind"]) item[@"kind"] = meta[@"kind"];
                if (meta[@"title"]) item[@"title"] = meta[@"title"];
                if (meta[@"appearance"]) item[@"appearance"] = meta[@"appearance"];
                // 索引里的时间才是「抓取时间」；文件 mtime 可能被拷贝更新
                if (meta[@"time"]) item[@"time"] = meta[@"time"];
            }
            byName[name] = item;
        }
    }

    NSMutableArray<NSDictionary *> *out = [NSMutableArray arrayWithArray:byName.allValues];
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"time"] compare:a[@"time"]];
    }];
    return out;
}

- (BOOL)deleteSystemKeyCaptureAtZip:(NSString *)zipPath {
    if (zipPath.length == 0) return NO;
    NSString *name = zipPath.lastPathComponent;
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
        [fm removeItemAtPath:[[root stringByAppendingPathComponent:@"Exports"]
                                 stringByAppendingPathComponent:name] error:NULL];
    }
    NSMutableArray *list = [NSMutableArray array];
    for (NSDictionary *e in [self captureIndex]) {
        NSString *n = [e[@"zip"] lastPathComponent];
        if (n && [n isEqualToString:name]) continue;
        [list addObject:e];
    }
    [self writeCaptureIndex:list];
    return YES;
}

/// kbd 与设置进程的沙盒不同：同一个 /var/mobile 路径在两边可能一个可写一个只读。
/// 逐键抓取要在 kbd 里写文件，所以先在候选根目录里挑一个真正能写的。
- (NSString *)writableRootDirectory {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
        [fm createDirectoryAtPath:root withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *probe = [root stringByAppendingPathComponent:@".ldd_write_probe"];
        if ([@"ok" writeToFile:probe atomically:YES encoding:NSUTF8StringEncoding error:NULL]) {
            [fm removeItemAtPath:probe error:NULL];
            return root;
        }
    }
    return self.rootDirectory;
}

- (NSArray<NSString *> *)captureFilePathsNamed:(NSString *)name {
    NSMutableArray *paths = [NSMutableArray array];
    for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
        NSString *p = [root stringByAppendingPathComponent:name];
        if (![paths containsObject:p]) [paths addObject:p];
    }
    return paths;
}

- (NSString *)keyCaptureRequestPath {
    return [[self writableRootDirectory] stringByAppendingPathComponent:@"capture_request.plist"];
}

- (NSString *)keyCaptureLastPath {
    return [[self writableRootDirectory] stringByAppendingPathComponent:@"capture_last.json"];
}

- (void)requestSystemKeyCapture {
    // 手动抓取是一次明确的用户动作，不要求先打开自动抓取开关：
    // 1.0.30 及以前开关默认开、关掉后按钮直接变灰，用户想「就抓这一次」
    // 反而找不到入口。这里只要求开关不被用来拦截手动请求。
    [self ensureDirectories];
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    NSString *stamp = [NSString stringWithFormat:@"%.0f", now];

    // 只走偏好通道。1.0.23~1.0.28 还会顺手写一份 capture_request.plist 兜底，
    // 但那份文件从来没有被清掉过：只要它还在，之后每一个新启动的进程都会
    // 以为「有抓取请求」，各自开一个 20 秒重试窗口扫窗口找键盘。结果是
    // 几十个后台进程常年空转，注销后整机被拖住。这里顺手把残留文件删干净。
    [self clearSystemKeyCaptureRequest];
    LDDPreferencesSet(kLDDCaptureRequestKey, @(now));
    LDDPreferencesSet(kLDDCaptureHandledKey, @(0));
    LDDDiagLog(@"[capture] requested at %@", stamp);
}

- (NSTimeInterval)systemKeyCaptureRequestStamp {
    id v = LDDPreferencesCopy(kLDDCaptureRequestKey);
    return [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : 0;
}

- (NSTimeInterval)systemKeyCaptureHandledStamp {
    id v = LDDPreferencesCopy(kLDDCaptureHandledKey);
    return [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : 0;
}

- (void)markSystemKeyCaptureHandled:(NSTimeInterval)stamp {
    if (stamp <= 0) return;
    LDDPreferencesSet(kLDDCaptureHandledKey, @(stamp));
    LDDDiagLog(@"[capture] marked handled at %.0f", stamp);
}

- (BOOL)hasPendingSystemKeyCapture {
    NSTimeInterval req = [self systemKeyCaptureRequestStamp];
    if (req <= 0) return NO;
    // 过期请求自动作废：用户点完「抓取」后如果没弹键盘就退出去了，
    // 这条请求不该在几小时后再把所有进程叫起来。
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    if (now - req > 120.0) return NO;
    if (req > [self systemKeyCaptureHandledStamp] + 0.5) return YES;
    return NO;
}

- (void)clearSystemKeyCaptureRequest {
    for (NSString *p in [self captureFilePathsNamed:@"capture_request.plist"]) {
        [[NSFileManager defaultManager] removeItemAtPath:p error:NULL];
    }
}

#pragma mark - 自动抓取（开关打开后键盘一出现就抓）

/// 同一平面 + 同一深浅，一次键盘弹出期间只抓一次。
/// 键盘每次弹出、每次切输入框都会调 layoutSubviews，不去重会瞬间刷出
/// 十几条一样的记录；但换九宫格 / 切深色属于不同签名，仍会各抓一次。
///
/// 1.0.37 前这里是 30 分钟：用户关掉开关再打开、或者过一会儿重新弹键盘，
/// 日志里只会看到 `auto skip ... already captured`，看起来就是「开关开了却
/// 永远抓不到」。现在改成「一次弹出 = 一次抓取」：窗口缩到 12 秒只用来吞掉
/// 同一次弹出里的布局风暴，键盘收起时由键盘进程调 resetAutoCaptureDedupe 清零。
static const NSTimeInterval kLDDAutoCaptureWindow = 12.0;

- (void)migrateCaptureFormatIfNeeded {
    NSInteger value = [LDDPreferencesCopyCached(kLDDCaptureFormatKey) integerValue];
    if (value >= kLDDCaptureFormatValue) return;
    LDDPreferencesSet(kLDDAutoCaptureMapKey, @{});
    LDDPreferencesSet(kLDDAutoCaptureSigKey, @"");
    LDDPreferencesSet(kLDDAutoCaptureAtKey, @0);
    LDDPreferencesSet(kLDDCaptureFormatKey, @(kLDDCaptureFormatValue));
    LDDDiagLog(@"[capture] capture format migrated to %ld", (long)kLDDCaptureFormatValue);
}

- (BOOL)shouldAutoCapturePlane:(nullable NSString *)plane appearance:(nullable NSString *)appearance {
    if (!self.captureEnabled) return NO;
    [self migrateCaptureFormatIfNeeded];
    NSString *sig = [NSString stringWithFormat:@"%@|%@",
                     plane.length ? plane : @"",
                     [appearance isEqualToString:@"dark"] ? @"dark" : @"light"];
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;

    id mapValue = LDDPreferencesCopy(kLDDAutoCaptureMapKey);
    if ([mapValue isKindOfClass:[NSDictionary class]]) {
        id t = ((NSDictionary *)mapValue)[sig];
        if ([t respondsToSelector:@selector(doubleValue)] &&
            now - [t doubleValue] < kLDDAutoCaptureWindow) {
            return NO;
        }
    }
    // 兼容 1.0.31 及以前只存一条的记录
    id lastSig = LDDPreferencesCopy(kLDDAutoCaptureSigKey);
    id lastAt = LDDPreferencesCopy(kLDDAutoCaptureAtKey);
    NSTimeInterval at = [lastAt respondsToSelector:@selector(doubleValue)] ? [lastAt doubleValue] : 0;
    if ([lastSig isKindOfClass:[NSString class]] && [lastSig isEqualToString:sig] &&
        now - at < kLDDAutoCaptureWindow) {
        return NO;
    }
    return YES;
}

- (void)noteAutoCapturePlane:(nullable NSString *)plane appearance:(nullable NSString *)appearance {
    NSString *sig = [NSString stringWithFormat:@"%@|%@",
        plane.length ? plane : @"",
        [appearance isEqualToString:@"dark"] ? @"dark" : @"light"];
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;

    NSMutableDictionary<NSString *, NSNumber *> *map = [NSMutableDictionary dictionary];
    id old = LDDPreferencesCopy(kLDDAutoCaptureMapKey);
    if ([old isKindOfClass:[NSDictionary class]]) [map addEntriesFromDictionary:old];
    map[sig] = @(now);
    for (NSString *k in map.allKeys) {
        id v = map[k];
        if (![v respondsToSelector:@selector(doubleValue)] || now - [v doubleValue] > 86400.0) {
            [map removeObjectForKey:k];
        }
    }
    if (map.count > 40) {   // 极端情况下兜个底，只留最近的 40 个平面
        NSArray<NSString *> *keys = [map keysSortedByValueUsingSelector:@selector(compare:)];
        for (NSUInteger i = 0; i + 40 < keys.count; i++) [map removeObjectForKey:keys[i]];
    }
    LDDPreferencesSet(kLDDAutoCaptureMapKey, map);
    LDDPreferencesSet(kLDDAutoCaptureSigKey, sig);
    LDDPreferencesSet(kLDDAutoCaptureAtKey, @(now));
}

- (void)resetAutoCaptureDedupe {
    LDDPreferencesSet(kLDDAutoCaptureMapKey, @{});
    LDDPreferencesSet(kLDDAutoCaptureSigKey, @"");
    LDDPreferencesSet(kLDDAutoCaptureAtKey, @0);
    LDDDiagLog(@"[capture] dedupe reset");
}

- (nullable NSDictionary *)lastSystemKeyCaptureInfo {
    for (NSString *p in [self captureFilePathsNamed:@"capture_last.json"]) {
        NSData *data = [NSData dataWithContentsOfFile:p];
        if (!data) continue;
        id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        if (![obj isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *info = obj;
        // 另一个进程写下的路径可能带的是它自己的挂载前缀，换成当前进程能读的
        NSString *zip = info[@"zip"];
        if ([zip isKindOfClass:[NSString class]] &&
            ![[NSFileManager defaultManager] fileExistsAtPath:zip]) {
            NSString *name = zip.lastPathComponent;
            NSString *alt = [[self exportsDirectory] stringByAppendingPathComponent:name];
            if ([[NSFileManager defaultManager] fileExistsAtPath:alt]) {
                NSMutableDictionary *fixed = [info mutableCopy];
                fixed[@"zip"] = alt;
                info = fixed;
            }
        }
        return info;
    }

    // 文件通道读不到时退回偏好通道（抓取的进程写到 /var/jb 前缀时，
    // 设置进程可能看不到那个文件，但偏好是双写的，一定能读到）
    id errValue = LDDPreferencesCopy(kLDDCaptureErrorKey);
    if ([errValue isKindOfClass:[NSString class]] && [errValue length] > 0) {
        id tv = LDDPreferencesCopy(kLDDCaptureTimeKey);
        return @{
            @"time": [tv respondsToSelector:@selector(doubleValue)] ? tv : @0,
            @"count": @0,
            @"error": errValue,
        };
    }
    id timeValue = LDDPreferencesCopy(kLDDCaptureTimeKey);
    if (![timeValue respondsToSelector:@selector(doubleValue)]) return nil;
    NSTimeInterval t = [timeValue doubleValue];
    if (t <= 0) return nil;
    NSString *zip = LDDPreferencesCopy(kLDDCaptureZipKey);
    id count = LDDPreferencesCopy(kLDDCaptureCountKey);
    if (![zip isKindOfClass:[NSString class]] || zip.length == 0) return nil;
    if (![[NSFileManager defaultManager] fileExistsAtPath:zip]) return nil;
    return @{
        @"time": @(t),
        @"count": [count respondsToSelector:@selector(integerValue)] ? count : @0,
        @"zip": zip,
    };
}

// =====================================================================
//  系统表情包（1.0.44）：直接从系统 emoji 字体渲染
// ---------------------------------------------------------------------
//  1.0.43 是从表情键盘的 CollectionView 里一格一格截图。问题是第三方输入法
//  （微信 / 搜狗）根本没有那块系统网格，用户切到它们的表情页什么也抓不到。
//  表情本质上是字体里的一颗颗彩色字形，问字体要字符表、再逐颗画出来，
//  就与输入法、键盘布局、深浅色都无关了：同一套完整表情，哪台机器都一样。
// =====================================================================
static CTFontRef LDDEmojiPackProbeFont(void) {
    static CTFontRef font = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // 拿一个表情去问系统「该用哪个字体画」，比自己猜 PostScript 名可靠
        // （不同 iOS 版本里这个名字并不一定是 AppleColorEmoji）。
        CTFontRef base = CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, 12.0, NULL);
        if (base) {
            font = CTFontCreateForString(base, CFSTR("😀"), CFRangeMake(0, 2));
            CFRelease(base);
        }
        if (!font) font = CTFontCreateWithName(CFSTR("AppleColorEmoji"), 12.0, NULL);
    });
    return font;
}

/// 渲染用的字体候选。1.0.47 只靠 UIKit 的 `drawInRect:` 隐式 fallback，
/// 在 Preferences 里画出来是全透明的（用户日志 `first image is blank`）。
/// 1.0.48 改成「显式拿字体 + CoreText 画」，同时把另一个名字也留在表里：
/// CTFontCreateForString 给的是 .AppleColorEmojiUI（UI 变体），有些系统上
/// 它的位图 strike 只有在主线程 UIKit 上下文里才加载，需要退到 AppleColorEmoji。
static CTFontRef LDDEmojiPackFonts[2] = { NULL, NULL };
static int LDDEmojiPackFontCount = 0;
static dispatch_once_t LDDEmojiPackFontOnce;

// 前向声明：探测通道的日志里要打印码点文件名，而它定义在下面。
static NSString *LDDEmojiPackFileName(NSString *emoji);

static void LDDEmojiPackPrepareFonts(void) {
    dispatch_once(&LDDEmojiPackFontOnce, ^{
        CTFontRef f1 = LDDEmojiPackProbeFont();
        if (f1) LDDEmojiPackFonts[LDDEmojiPackFontCount++] = f1;  // 常驻，不释放
        CTFontRef f2 = CTFontCreateWithName(CFSTR("AppleColorEmoji"), 12.0, NULL);
        if (f2) {
            BOOL same = NO;
            if (f1) {
                CFStringRef a = CTFontCopyPostScriptName(f1);
                CFStringRef b = CTFontCopyPostScriptName(f2);
                same = (a && b && CFStringCompare(a, b, 0) == kCFCompareEqualTo);
                if (a) CFRelease(a);
                if (b) CFRelease(b);
            }
            if (same) {
                CFRelease(f2);
            } else {
                LDDEmojiPackFonts[LDDEmojiPackFontCount++] = f2;
            }
        }
        for (int i = 0; i < LDDEmojiPackFontCount; i++) {
            CFStringRef ps = CTFontCopyPostScriptName(LDDEmojiPackFonts[i]);
            LDDDiagLog(@"[emoji] font#%d=%@", i, ps ? (__bridge NSString *)ps : @"(nil)");
            if (ps) CFRelease(ps);
        }
    });
}

static BOOL LDDEmojiPackIsEmojiFont(CTFontRef font) {
    if (!font) return NO;
    CFStringRef ps = CTFontCopyPostScriptName(font);
    BOOL ok = NO;
    if (ps) {
        ok = CFStringFind(ps, CFSTR("Emoji"), 0).location != kCFNotFound;
        CFRelease(ps);
    }
    return ok;
}

static NSString *LDDEmojiPackString(uint32_t cp) {
    if (cp <= 0xFFFF) {
        unichar c = (unichar)cp;
        return [NSString stringWithCharacters:&c length:1];
    }
    uint32_t v = cp - 0x10000;
    unichar buf[2] = { (unichar)(0xD800 + (v >> 10)), (unichar)(0xDC00 + (v & 0x3FF)) };
    return [NSString stringWithCharacters:buf length:2];
}

/// 扫 Unicode 里的表情区段，用字体自己的字符集判断「这颗字真的存在」。
/// 不用 CTFontGetGlyphsForCharacters：它对代理对（U+1F600 以上）的返回值
/// 各版本不一致，容易把整套非 BMP 表情判成「字体没有」。
static NSArray<NSString *> *LDDEmojiPackCharacters(void) {
    static NSArray<NSString *> *chars = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        CTFontRef font = LDDEmojiPackProbeFont();
        CFStringRef psName = font ? CTFontCopyPostScriptName(font) : NULL;
        LDDDiagLog(@"[emoji] font=%@", psName ? (__bridge NSString *)psName : @"(nil)");
        if (psName) CFRelease(psName);
        if (!LDDEmojiPackIsEmojiFont(font)) { chars = @[]; return; }
        CFCharacterSetRef set = CTFontCopyCharacterSet(font);
        if (!set) { chars = @[]; return; }

        // 只扫真正的表情区段。1F1E6~1F1FF 是国旗用的区域指示符，单独一颗只是
        // 一个字母方块，凑不成国旗，扫进来反而多出 26 张没用的图，故跳过。
        static const uint32_t ranges[][2] = {
            {0x00A9, 0x00A9}, {0x00AE, 0x00AE}, {0x203C, 0x203C}, {0x2049, 0x2049},
            {0x2122, 0x2122}, {0x2139, 0x2139}, {0x2194, 0x2199}, {0x21A9, 0x21AA},
            {0x231A, 0x231B}, {0x2328, 0x2328}, {0x23CF, 0x23CF}, {0x23E9, 0x23F3},
            {0x23F8, 0x23FA}, {0x24C2, 0x24C2}, {0x25AA, 0x25AB}, {0x25B6, 0x25B6},
            {0x25C0, 0x25C0}, {0x25FB, 0x25FE}, {0x2600, 0x27BF}, {0x2934, 0x2935},
            {0x2B05, 0x2B07}, {0x2B1B, 0x2B1C}, {0x2B50, 0x2B50}, {0x2B55, 0x2B55},
            {0x3030, 0x3030}, {0x303D, 0x303D}, {0x3297, 0x3297}, {0x3299, 0x3299},
            {0x1F000, 0x1F0FF}, {0x1F100, 0x1F1E5}, {0x1F200, 0x1F2FF},
            {0x1F300, 0x1F5FF}, {0x1F600, 0x1F64F}, {0x1F650, 0x1F67F},
            {0x1F680, 0x1F6FF}, {0x1F700, 0x1F77F}, {0x1F780, 0x1F7FF},
            {0x1F800, 0x1F8FF}, {0x1F900, 0x1F9FF}, {0x1FA00, 0x1FAFF},
            {0x1FB00, 0x1FBFF},
        };
        NSMutableArray<NSString *> *out = [NSMutableArray array];
        for (size_t r = 0; r < sizeof(ranges) / sizeof(ranges[0]); r++) {
            for (uint32_t cp = ranges[r][0]; cp <= ranges[r][1]; cp++) {
                if (cp >= 0xD800 && cp <= 0xDFFF) continue;
                BOOL has = cp > 0xFFFF
                    ? CFCharacterSetIsLongCharacterMember(set, (UTF32Char)cp)
                    : CFCharacterSetIsCharacterMember(set, (UniChar)cp);
                if (!has) continue;
                [out addObject:LDDEmojiPackString(cp)];
            }
        }
        CFRelease(set);
        chars = out;
    });
    return chars;
}

/// 图片里 alpha 的最大值。emoji 字体没被正确绘制时，画出来的是一张全透明图，
/// 但不会报任何错 —— 用户拿到 1400 张空白 PNG 才发现就晚了。
/// 1.0.48 起返回具体数值，探测日志里直接写明「最大 alpha=0」，不用再猜。
static int LDDEmojiPackImageAlphaMax(UIImage *image) {
    CGImageRef cg = image.CGImage;
    if (!cg) return -1;
    CFDataRef data = CGDataProviderCopyData(CGImageGetDataProvider(cg));
    if (!data) return -1;
    const UInt8 *bytes = CFDataGetBytePtr(data);
    CFIndex length = CFDataGetLength(data);
    int best = 0;
    size_t bpp = CGImageGetBitsPerPixel(cg) / 8;
    if (bpp >= 4 && bytes) {
        // 取每像素最后一字节：UIGraphics 出来的 32bpp 位图 alpha 都在最后。
        for (CFIndex i = (CFIndex)bpp - 1; i < length; i += (CFIndex)bpp) {
            if (bytes[i] > best) { best = bytes[i]; if (best == 255) break; }
        }
    }
    CFRelease(data);
    return best;
}

static BOOL LDDEmojiPackImageHasInk(UIImage *image) {
    return LDDEmojiPackImageAlphaMax(image) > 8;
}
// （1.0.48 的空白检测挪进了 LDDEmojiPackProbeChannel：先用几颗必存在的表情
//   选通道，全空就当场报错，不像以前那样等第一颗字符表成员才暴露。）

/// 量一张图里"真的有颜色"的像素框（像素坐标，左上原点）。
/// 不直接读 CGImage 的 dataProvider —— 它的行序 / 通道位置在不同位图上不统一，
/// 拿到的 bbox 可能是上下颠倒的，裁剪就会错位。这里用自己创建的 RGBA 上下文
/// 重画一遍（alpha 固定在每像素第 4 字节），并翻转 CTM 让第 0 行就是图像顶部。
static CGRect LDDEmojiPackInkBounds(UIImage *image) {
    CGImageRef src = image.CGImage;
    if (!src) return CGRectNull;
    size_t w = CGImageGetWidth(src), h = CGImageGetHeight(src);
    if (w == 0 || h == 0) return CGRectNull;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    if (!cs) return CGRectNull;
    CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs,
                                           kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!c) return CGRectNull;
    CGContextClearRect(c, CGRectMake(0, 0, w, h));
    CGContextTranslateCTM(c, 0, h);
    CGContextScaleCTM(c, 1, -1);
    CGContextDrawImage(c, CGRectMake(0, 0, w, h), src);
    UInt8 *bytes = CGBitmapContextGetData(c);
    size_t minX = w, minY = h, maxX = 0, maxY = 0;
    BOOL found = NO;
    for (size_t y = 0; y < h; y++) {
        const UInt8 *row = bytes + y * (w * 4);
        for (size_t x = 0; x < w; x++) {
            if (row[x * 4 + 3] > 8) {
                found = YES;
                if (x < minX) minX = x;
                if (x > maxX) maxX = x;
                if (y < minY) minY = y;
                if (y > maxY) maxY = y;
            }
        }
    }
    CGContextRelease(c);
    if (!found) return CGRectNull;
    return CGRectMake((CGFloat)minX, (CGFloat)minY,
                      (CGFloat)(maxX - minX + 1), (CGFloat)(maxY - minY + 1));
}

/// 把 big 里真正有墨迹的部分裁出来，等比缩放到 pt 的 88%，居中贴到
/// pt×pt 的透明画布。留 6% 边距，避免相邻表情贴边、大小参差。
static UIImage *LDDEmojiPackCropAndCenter(UIImage *big, CGFloat pt, CGFloat scale) {
    CGRect inkPx = LDDEmojiPackInkBounds(big);
    if (CGRectIsNull(inkPx) || inkPx.size.width < 1 || inkPx.size.height < 1) return nil;
    CGImageRef bigCG = big.CGImage;
    if (!bigCG) return nil;
    // CGImageCreateWithImageInRect 用左下原点像素坐标；inkPx 是左上原点，转一下。
    size_t h = CGImageGetHeight(bigCG);
    CGRect crop = CGRectMake(inkPx.origin.x,
                             (CGFloat)h - CGRectGetMaxY(inkPx),
                             inkPx.size.width, inkPx.size.height);
    CGImageRef sub = CGImageCreateWithImageInRect(bigCG, crop);
    if (!sub) return nil;
    UIImage *uiSub = [UIImage imageWithCGImage:sub
                                         scale:(big.scale > 0 ? big.scale : scale)
                                   orientation:UIImageOrientationUp];
    CGImageRelease(sub);
    // 等比缩放居中，留 6% 边距；UIKit 的 drawInRect 是左上原点，朝向不会颠倒。
    CGFloat avail = pt * 0.88;
    CGFloat sw = uiSub.size.width, sh = uiSub.size.height;
    if (sw < 0.01 || sh < 0.01) return nil;
    CGFloat k = MIN(avail / sw, avail / sh);
    CGFloat dw = sw * k, dh = sh * k;
    CGRect dst = CGRectMake((pt - dw) / 2.0, (pt - dh) / 2.0, dw, dh);
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(pt, pt), NO, scale);
    [uiSub drawInRect:dst];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

/// CoreText 直画（1.0.50 重写）：先把字画到一张 3 倍大的中转画布上，量出
/// 真实墨迹框，再把墨迹等比缩放、居中贴回 pt×pt。
///
/// 1.0.49 用字体的 typographic bounds（asc/desc）算基线，看着 alpha=255 探测
/// 通过了，实则 emoji 是彩色位图，实际绘制位置和字体 metric 差一大截 —— 整颗
/// 字被推到画布下方，下半张脸画到框外被裁掉，用户看到的就是「表情不完整」。
/// 现在完全不依赖字体 metric：画布够大就不会裁，画完按真实像素框裁剪居中，
/// 无论系统怎么排字，出来的都是完整、居中、大小一致的表情。
static UIImage *LDDEmojiPackRenderCoreText(NSString *emoji, CGFloat pt, CGFloat scale, int fontIndex) {
    if (emoji.length == 0 || pt < 4) return nil;
    if (fontIndex < 0 || fontIndex >= LDDEmojiPackFontCount) return nil;
    CGFloat sc = scale > 0 ? scale : 3.0;
    CGFloat bigPt = pt * 3.0;   // 中转画布放大 3 倍，给排字偏移留足余量
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(bigPt, bigPt), NO, sc);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (ctx) {
        CGContextSetTextMatrix(ctx, CGAffineTransformIdentity);
        CGContextSetAllowsAntialiasing(ctx, true);
        CTFontRef sized = CTFontCreateCopyWithAttributes(LDDEmojiPackFonts[fontIndex], bigPt * 0.68, NULL, NULL);
        if (sized) {
            NSAttributedString *as = [[NSAttributedString alloc] initWithString:emoji
                attributes:@{ (__bridge id)kCTFontAttributeName: (__bridge id)sized }];
            CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)as);
            if (line) {
                // 这里只需粗略放中间：画布够大，偏一点也绝不会被裁。
                // 真正的对齐交给后面按墨迹框裁剪那一步。
                CGFloat asc = 0, desc = 0, lead = 0;
                double w = CTLineGetTypographicBounds(line, &asc, &desc, &lead);
                CGFloat bw = (CGFloat)w;
                if (bw <= 0.01) bw = bigPt * 0.68;
                CGContextSetTextPosition(ctx, (bigPt - bw) / 2.0, bigPt / 2.0 + (asc - desc) / 2.0);
                CTLineDraw(line, ctx);
                CFRelease(line);
            }
            CFRelease(sized);
        }
    }
    UIImage *big = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return LDDEmojiPackCropAndCenter(big, pt, sc);
}

/// UIKit 文本通道：必须回主线程。有些 iOS 上 .AppleColorEmojiUI 的位图
/// 只在主线程的 UIKit 渲染里加载，后台线程画就是空的 —— 1.0.47 撞的就是这个。
/// 主线程内部还有两条子路径：老 API + drawInRect，其次 ImageRenderer。
static UIImage *LDDEmojiPackRenderUIKitMain(NSString *emoji, CGFloat pt, CGFloat scale) {
    if (emoji.length == 0 || pt < 4) return nil;
    CGFloat sc = scale > 0 ? scale : 3.0;
    CGFloat bigPt = pt * 3.0;   // 和 CoreText 通道一致：大画布 + 按墨迹裁剪居中
    __block UIImage *img = nil;
    void (^work)(void) = ^{
        NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
        ps.alignment = NSTextAlignmentCenter;
        NSDictionary *attrs = @{
            NSFontAttributeName: [UIFont systemFontOfSize:bigPt * 0.68],
            NSParagraphStyleAttributeName: ps,
        };
        // A：老 API。色彩空间固定 sRGB/ARGB8888，emoji 位图不容易被丢。
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(bigPt, bigPt), NO, sc);
        [emoji drawInRect:CGRectMake(0, 0, bigPt, bigPt) withAttributes:attrs];
        UIImage *a = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        UIImage *chosen = (a && LDDEmojiPackImageAlphaMax(a) > 8) ? a : nil;
        if (!chosen) {
            // B：ImageRenderer（1.0.47 用的就是它，后台线程下可能全透明，主线程再试一次）
            UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
            fmt.scale = sc;
            fmt.opaque = NO;
            UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(bigPt, bigPt) format:fmt];
            chosen = [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
                [emoji drawInRect:CGRectMake(0, 0, bigPt, bigPt) withAttributes:attrs];
            }];
        }
        img = chosen ? LDDEmojiPackCropAndCenter(chosen, pt, sc) : nil;
    };
    if ([NSThread isMainThread]) {
        work();
    } else {
        dispatch_sync(dispatch_get_main_queue(), work);
    }
    return img;
}

/// 选一条画得出来的通道。返回 0 = CoreText 字体 0，1 = CoreText 字体 1，
/// 2 = 主线程 UIKit，-1 = 全都画不出来。
/// 用几个「一定存在」的表情去试，比拿字符表第一颗（可能是 © 这种文本符号）稳。
static int LDDEmojiPackProbeChannel(NSArray<NSString *> *chars) {
    LDDEmojiPackPrepareFonts();
    NSMutableArray<NSString *> *probes = [NSMutableArray arrayWithObjects:@"😀", @"🔥", @"👍", @"❤️", @"©", @"☀", nil];
    for (NSUInteger i = 0; i < chars.count && probes.count < 10; i++) {
        if (![probes containsObject:chars[i]]) [probes addObject:chars[i]];
    }
    int best = 0;
    for (int f = 0; f < LDDEmojiPackFontCount; f++) {
        for (NSString *s in probes) {
            int a = LDDEmojiPackImageAlphaMax(LDDEmojiPackRenderCoreText(s, 42.0, 3.0, f));
            if (a > best) best = a;
            if (a > 8) {
                LDDDiagLog(@"[emoji] channel=coretext font#%d (alpha=%d on %@)", f, a, LDDEmojiPackFileName(s));
                return f;
            }
        }
        LDDDiagLog(@"[emoji] coretext font#%d blank (best alpha=%d)", f, best);
    }
    for (NSString *s in probes) {
        int a = LDDEmojiPackImageAlphaMax(LDDEmojiPackRenderUIKitMain(s, 42.0, 3.0));
        if (a > best) best = a;
        if (a > 8) {
            LDDDiagLog(@"[emoji] channel=uikit main (alpha=%d on %@)", a, LDDEmojiPackFileName(s));
            return 2;
        }
    }
    LDDDiagLog(@"[emoji] all channels blank, best alpha=%d, fonts=%d", best, LDDEmojiPackFontCount);
    return -1;
}

/// 文件名用码点，不用表情本身：ZWJ / 肤色组合会把文件名弄成不可见字符，
/// 拷到 Windows 或旧文件系统上直接报错。
static NSString *LDDEmojiPackFileName(NSString *emoji) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (NSUInteger i = 0; i < emoji.length; i++) {
        unichar c = [emoji characterAtIndex:i];
        if (CFStringIsSurrogateHighCharacter(c) && i + 1 < emoji.length) {
            unichar lo = [emoji characterAtIndex:i + 1];
            if (CFStringIsSurrogateLowCharacter(lo)) {
                uint32_t cp = (uint32_t)((c - 0xD800) * 0x400 + (lo - 0xDC00) + 0x10000);
                [parts addObject:[NSString stringWithFormat:@"%04X", cp]];
                i++;
                continue;
            }
        }
        [parts addObject:[NSString stringWithFormat:@"%04X", c]];
    }
    if (parts.count == 0) return @"emoji";
    return [@"emoji-" stringByAppendingString:[parts componentsJoinedByString:@"-"]];
}

/// 键盘类型 -> 中文名。抓取记录和 zip 文件名都用它，一眼能看出抓的是哪种键盘。
static NSString *LDDCaptureKindLabel(NSString *kind) {
    if ([kind isEqualToString:@"nine"]) return @"九宫格";
    if ([kind isEqualToString:@"numbers"]) return @"数字键盘";
    if ([kind isEqualToString:@"symbols"]) return @"符号键盘";
    if ([kind isEqualToString:@"emoji"]) return @"表情键盘";
    return @"全键盘";
}

/// 文件名安全化：去掉路径分隔符、冒号等，保留中文
static NSString *LDDCaptureSafeName(NSString *name) {    if (![name isKindOfClass:[NSString class]] || name.length == 0) return @"key";
    NSMutableString *s = [name mutableCopy];
    for (NSString *bad in @[@"/", @":", @"\\", @"\n", @"\r", @"?"]) {
        [s replaceOccurrencesOfString:bad withString:@"_" options:0 range:NSMakeRange(0, s.length)];
    }
    return s.length ? s : @"key";
}

/// 读 JSON 清单。skin.json / keys.json 都是 JSON，不是 plist：
/// [NSDictionary dictionaryWithContentsOfFile:] 读它们会返回 nil，
/// 于是「合并历史平面」每次都从空开始 —— 抓一次就只剩当前平面。
/// 日志里 total planes 永远是 1、最后抓的那次只有 6 颗键时皮肤里就只剩
/// 6 颗键，都是这个原因。
static NSDictionary *LDDJSONDictionaryAtPath(NSString *path) {
    if (path.length == 0) return nil;
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data.length == 0) return nil;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    return [obj isKindOfClass:[NSDictionary class]] ? obj : nil;
}

- (void)noteSystemKeyCaptureFailure:(nullable NSString *)reason {
    NSString *text = [reason isKindOfClass:[NSString class]] && reason.length ? reason : @"抓取失败，请再试一次";
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    NSDictionary *info = @{ @"time": @(now), @"count": @0, @"error": text };
    NSData *data = [NSJSONSerialization dataWithJSONObject:info options:0 error:NULL];
    for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
        [[NSFileManager defaultManager] createDirectoryAtPath:root
                                  withIntermediateDirectories:YES attributes:nil error:NULL];
        [data writeToFile:[root stringByAppendingPathComponent:@"capture_last.json"] atomically:YES];
    }
    LDDPreferencesSet(kLDDCaptureErrorKey, text);
    LDDPreferencesSet(kLDDCaptureTimeKey, @(now));
    LDDDiagLog(@"[capture] failed: %@", text);
}

#pragma mark - 系统表情包生成

- (void)generateEmojiPackWithProgress:(void (^)(CGFloat, NSInteger, NSInteger))progress
                           completion:(void (^)(NSString *, NSInteger, NSString *))completion {
    if (!completion) return;
    // 全程留日志：这条链路以前只在面板里点得到，出错时界面上只有一句「失败」，
    // 没有日志就无法判断是字体没找到、渲染空白，还是写盘失败。
    LDDDiagLog(@"[emoji] generate start");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @try {
            NSArray<NSString *> *chars = LDDEmojiPackCharacters();
            LDDDiagLog(@"[emoji] chars=%ld", (long)chars.count);
            if (chars.count == 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(nil, 0, @"这台设备上没找到系统表情字体（Apple Color Emoji），无法生成表情包");
                });
                return;
            }
            NSInteger total = (NSInteger)chars.count;
            // 先确认哪条渲染通道画得出来。画不出来就立刻报错，不生成 1400 张空图。
            int channel = LDDEmojiPackProbeChannel(chars);
            if (channel < 0) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(nil, 0, @"系统表情画不出来（字体在这个进程里没加载成彩色位图）。请把日志发给我，我会换一种渲染方式");
                });
                return;
            }
            NSMutableArray<NSDictionary *> *items = [NSMutableArray arrayWithCapacity:(NSUInteger)total];
            for (NSInteger i = 0; i < total; i++) {
                @autoreleasepool {
                    NSString *e = chars[(NSUInteger)i];
                    UIImage *img = channel == 2
                        ? LDDEmojiPackRenderUIKitMain(e, 42.0, 3.0)
                        : LDDEmojiPackRenderCoreText(e, 42.0, 3.0, channel);
                    // 立刻编码：1400 张 126x126 的 UIImage 常驻约 90MB，
                    // 在 Preferences 里很容易被 jetsam 干掉（表现为设置自己关掉、
                    // 什么都不留下）。PNG 数据一张 20KB 上下，体积差一个数量级。
                    NSData *png = img ? UIImagePNGRepresentation(img) : nil;
                    if (png.length) {
                        [items addObject:@{
                            @"png": png,
                            @"name": e,
                            @"label": e,
                            @"file": LDDEmojiPackFileName(e),
                            // 尺寸就是图的实际尺寸（42pt），方便换图时对齐
                            @"rect": [NSValue valueWithCGRect:CGRectMake(0, 0, 42, 42)],
                        }];
                    }
                }
                if (i % 200 == 0) {
                    LDDDiagLog(@"[emoji] render %ld/%ld", (long)(i + 1), (long)total);
                }
                // 每 24 颗回一次主线程：整包一千多个，回得太密反而拖慢渲染
                if (i % 24 == 0 || i == total - 1) {
                    NSInteger done = i + 1;
                    CGFloat p = total > 0 ? (CGFloat)done / (CGFloat)total : 1.0;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (progress) progress(p * 0.92, done, total);
                    });
                }
            }

            // 抽样质检：通道探测过了也可能中途失效（系统换字体、内存告急）。
            // 抽 5 张解出来看，全空就报错，别给用户一堆空白 PNG。
            NSInteger sampled = 0, blank = 0;
            for (NSInteger k = 0; k < 5 && items.count > 0; k++) {
                NSUInteger idx = (NSUInteger)((double)items.count * (double)(k + 1) / 6.0);
                if (idx >= items.count) idx = items.count - 1;
                UIImage *im = [UIImage imageWithData:items[idx][@"png"]];
                if (!im) continue;
                sampled++;
                if (!LDDEmojiPackImageHasInk(im)) blank++;
            }
            LDDDiagLog(@"[emoji] sample=%ld blank=%ld", (long)sampled, (long)blank);
            if (sampled > 0 && blank == sampled) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(nil, 0, @"表情画到一半变空白了，已放弃这次生成。请把日志发给我，我会换一种渲染方式");
                });
                return;
            }

            LDDDiagLog(@"[emoji] rendered %ld images, exporting", (long)items.count);
            NSError *error = nil;
            NSString *zip = [self exportEmojiPack:items error:&error];
            NSString *fail = zip.length ? nil : (error.localizedDescription ?: @"表情包导出失败");
            NSInteger count = (NSInteger)items.count;
            if (zip.length) {
                LDDDiagLog(@"[emoji] done %ld, zip=%@", (long)count, zip.lastPathComponent);
            } else {
                LDDDiagLog(@"[emoji] export failed: %@", fail ?: @"?");
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (progress) progress(1.0, count, total);
                completion(zip, count, fail);
            });
        } @catch (NSException *e) {
            // 表情字符来自系统字体，极端情况下取到空字符串会让文件名那步抛异常。
            // 不接住的话整个 Preferences 会闪退，用户只会看到设置自己关掉。
            LDDDiagLog(@"[emoji] exception: %@", e.reason ?: @"?");
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(nil, 0, [NSString stringWithFormat:@"生成时出错：%@", e.reason ?: @"未知原因"]);
            });
        }
    });
}

/// 把渲染好的表情写成和键盘抓取同一套结构的 zip：planes/Apple-Emoji/ + keys/
/// + keys.json + skin.json + 说明.txt，再往两套根目录各放一份并记进记录。
- (nullable NSString *)exportEmojiPack:(NSArray<NSDictionary *> *)items error:(NSError **)error {
    if (items.count == 0) {
        if (error) {
            *error = [NSError errorWithDomain:kLDDDomain code:41 userInfo:@{
                NSLocalizedDescriptionKey: @"没有渲染出任何表情，请再试一次"
            }];
        }
        return nil;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    [self ensureDirectories];

    NSString *packageDir = [[[self writableRootDirectory] stringByAppendingPathComponent:@"CaptureWork"]
                            stringByAppendingPathComponent:@"EmojiPack"];
    NSString *planeName = @"Apple-Emoji";
    NSString *planeDir = [[packageDir stringByAppendingPathComponent:@"planes"]
                          stringByAppendingPathComponent:planeName];
    NSString *keysDir = [packageDir stringByAppendingPathComponent:@"keys"];
    [fm createDirectoryAtPath:packageDir withIntermediateDirectories:YES attributes:nil error:NULL];
    [fm removeItemAtPath:planeDir error:NULL];
    [fm createDirectoryAtPath:planeDir withIntermediateDirectories:YES attributes:nil error:error];

    // 和键盘抓取一样：keys/ 只留最近这一套，避免上次多出来的旧表情混进去
    [fm createDirectoryAtPath:keysDir withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSString *old in ([fm contentsOfDirectoryAtPath:keysDir error:NULL] ?: @[])) {
        [fm removeItemAtPath:[keysDir stringByAppendingPathComponent:old] error:NULL];
    }

    NSInteger scaleInt = 3;
    NSMutableArray<NSDictionary *> *jobs = [NSMutableArray arrayWithCapacity:items.count];
    NSMutableSet<NSString *> *used = [NSMutableSet set];
    for (NSDictionary *entry in items) {
        NSData *png = entry[@"png"];
        if (![png isKindOfClass:[NSData class]] || png.length == 0) continue;
        NSString *base = LDDCaptureSafeName(entry[@"file"]);
        NSString *unique = base;
        NSInteger n = 1;
        while ([used containsObject:unique]) {
            unique = [NSString stringWithFormat:@"%@-%ld", base, (long)++n];
        }
        [used addObject:unique];

        NSString *imageName = [NSString stringWithFormat:@"%@@%ldx.png", unique, (long)scaleInt];
        [jobs addObject:@{
            @"entry": entry,
            @"png": png,
            @"relative": [NSString stringWithFormat:@"planes/%@/%@", planeName, imageName],
            @"inPlane": [planeDir stringByAppendingPathComponent:imageName],
            @"inKeys": [keysDir stringByAppendingPathComponent:imageName],
        }];
    }

    // 一千多张小图，串行落盘要好几秒，并行能压到一半以内
    dispatch_apply(jobs.count, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t i) {
        NSDictionary *job = jobs[i];
        NSData *png = job[@"png"];
        if (!png.length) return;
        if (![png writeToFile:job[@"inPlane"] atomically:YES]) return;
        [png writeToFile:job[@"inKeys"] atomically:YES];
    });

    NSMutableArray<NSDictionary *> *manifest = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSString *> *skinKeyMap = [NSMutableDictionary dictionary];
    for (NSDictionary *job in jobs) {
        if (![fm fileExistsAtPath:job[@"inPlane"]]) continue;
        NSDictionary *entry = job[@"entry"];
        NSString *relative = job[@"relative"];
        CGRect rect = [entry[@"rect"] isKindOfClass:[NSValue class]]
                    ? [entry[@"rect"] CGRectValue] : CGRectMake(0, 0, 42, 42);
        [manifest addObject:@{
            @"file": relative,
            @"name": entry[@"name"] ?: @"",
            @"label": entry[@"label"] ?: @"",
            @"x": @(round(rect.origin.x * 10) / 10.0),
            @"y": @(round(rect.origin.y * 10) / 10.0),
            @"w": @(round(rect.size.width * 10) / 10.0),
            @"h": @(round(rect.size.height * 10) / 10.0),
        }];
        // 换图时按表情本身或按文件名都能找到，和键盘皮肤的映射格式一致
        NSString *relativePath = job[@"relative"];
        if ([relativePath isKindOfClass:[NSString class]]) {
            skinKeyMap[relativePath.lastPathComponent.stringByDeletingPathExtension] = relative;
        }
        if ([entry[@"name"] isKindOfClass:[NSString class]] && [entry[@"name"] length]) {
            skinKeyMap[entry[@"name"]] = relative;
        }
    }

    if (manifest.count == 0) {
        if (error) {
            *error = [NSError errorWithDomain:kLDDDomain code:42 userInfo:@{
                NSLocalizedDescriptionKey: @"表情图片全部写入失败，请检查存储空间"
            }];
        }
        return nil;
    }

    NSDictionary *keyboardInfo = @{ @"width": @42, @"height": @42 };
    NSDictionary *keysJSON = @{
        @"version": @2,
        @"deviceScale": @(scaleInt),
        @"appearance": @"light",
        @"keyboard": keyboardInfo,
        @"planes": @[ @{ @"dir": planeName,
                         @"name": planeName,
                         @"kind": @"emoji",
                         @"keyboard": keyboardInfo,
                         @"keys": manifest } ],
        @"keys": manifest,
    };
    NSData *keysData = [NSJSONSerialization dataWithJSONObject:keysJSON
                                                       options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys)
                                                         error:NULL];
    [keysData writeToFile:[packageDir stringByAppendingPathComponent:@"keys.json"] atomically:YES];

    NSDictionary *skin = @{
        @"id": @"system-emoji-apple",
        @"name": @"系统表情（Apple）",
        @"author": @"低调键盘 · 系统表情",
        @"version": @"1.0",
        @"appearance": @"light",
        @"keyboard": @{ @"background": @"#00000000" },
        @"key": @{ @"cornerRadius": @0, @"borderWidth": @0 },
        @"keys": skinKeyMap,
        @"planes": @[ @"emoji" ],
    };
    NSData *skinData = [NSJSONSerialization dataWithJSONObject:skin
                                                       options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys)
                                                         error:NULL];
    [skinData writeToFile:[packageDir stringByAppendingPathComponent:@"skin.json"] atomically:YES];

    NSString *readmeText =
        @"低调键盘 · 系统表情包（整套）\n"
        @"========================================\n\n"
        @"来源：直接从系统 emoji 字体逐颗渲染，不依赖键盘 / 输入法。\n"
        @"数量：与这台 iOS 的 Apple Color Emoji 字体一致（iPhone 一般 1400 个左右）。\n\n"
        @"目录结构：\n"
        @"  planes/Apple-Emoji/   每个表情一张 PNG，命名 emoji-1F600@3x.png（按 Unicode 码点）\n"
        @"  keys/                  同一套图，方便只读 keys/ 的工具直接用\n"
        @"  keys.json              每颗表情的码点、文件名、尺寸\n"
        @"  skin.json              「文件名 -> 图片」映射（与键盘皮肤同格式）\n\n"
        @"尺寸：42x42pt @3x（126x126 像素），背景透明，四周留白对称。\n"
        @"换图时保持同样像素尺寸即可；文件名不要改（码点就是身份）。\n"
        @"组合表情（家庭 / 肤色 / 国旗）是多个码点拼出来的，这里只导出单个码点的表情。\n";
    [readmeText writeToFile:[packageDir stringByAppendingPathComponent:@"说明.txt"]
                 atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    NSString *exports = self.exportsDirectory;
    [fm createDirectoryAtPath:exports withIntermediateDirectories:YES attributes:nil error:NULL];
    NSDateFormatter *stampFmt = [[NSDateFormatter alloc] init];
    stampFmt.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *stampText = [stampFmt stringFromDate:[NSDate date]];
    NSString *zipBase = [NSString stringWithFormat:@"系统表情_Apple_全套_%@", stampText];
    NSString *zipName = [zipBase stringByAppendingString:@".zip"];
    NSString *zipPath = [exports stringByAppendingPathComponent:zipName];
    NSInteger dup = 2;
    while ([fm fileExistsAtPath:zipPath]) {
        zipName = [NSString stringWithFormat:@"%@-%ld.zip", zipBase, (long)dup++];
        zipPath = [exports stringByAppendingPathComponent:zipName];
    }
    if (![LDDZipWriter writeZipAtPath:zipPath fromDirectory:packageDir error:error]) {
        return nil;
    }

    for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
        NSString *exportRoot = [root stringByAppendingPathComponent:@"Exports"];
        NSString *mirrorZip = [exportRoot stringByAppendingPathComponent:zipPath.lastPathComponent];
        NSString *realZip = [zipPath stringByResolvingSymlinksInPath];
        NSString *realMirrorZip = [mirrorZip stringByResolvingSymlinksInPath];
        if (![mirrorZip isEqualToString:zipPath] && ![realZip isEqualToString:realMirrorZip]) {
            [fm createDirectoryAtPath:exportRoot withIntermediateDirectories:YES attributes:nil error:NULL];
            [fm removeItemAtPath:mirrorZip error:NULL];
            [fm copyItemAtPath:zipPath toPath:mirrorZip error:NULL];
        }
    }

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSDictionary *info = @{
        @"time": @(now),
        @"count": @(manifest.count),
        @"total": @1,
        @"plane": planeName,
        @"kind": @"emoji",
        @"planes": @[ @"emoji" ],
        @"zip": zipPath,
        @"appearance": @"light",
        @"title": @"系统表情 · 全套",
    };
    NSData *infoData = [NSJSONSerialization dataWithJSONObject:info options:0 error:NULL];
    for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
        [infoData writeToFile:[root stringByAppendingPathComponent:@"capture_last.json"] atomically:YES];
    }
    [self appendCaptureIndexEntry:info];
    LDDPreferencesSet(kLDDCaptureZipKey, zipPath);
    LDDPreferencesSet(kLDDCaptureCountKey, @(manifest.count));
    LDDPreferencesSet(kLDDCaptureTimeKey, @(now));
    LDDPreferencesSet(kLDDCaptureErrorKey, @"");
    LDDPostDarwinNotification(LDDSystemKeyCaptureFinishedNotification);

    LDDDiagLog(@"[capture] emoji pack exported, %lu emoji -> %@",
               (unsigned long)manifest.count, zipPath);
    return zipPath;
}

- (nullable NSString *)exportSystemKeyCapture:(NSArray<NSDictionary *> *)keys
                                 keyboardSize:(CGSize)keyboardSize
                                     appearance:(NSString *)appearance
                                          scale:(CGFloat)scale
                                      planeName:(nullable NSString *)planeName
                                   keyboardKind:(nullable NSString *)kind
                                          error:(NSError **)error {
    if (keys.count == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"com.lowkey.keyboard" code:31 userInfo:@{
                NSLocalizedDescriptionKey: @"没有抓到任何按键，请先弹出系统键盘再试"
            }];
        }
        return nil;
    }
    [self ensureDirectories];
    NSFileManager *fm = [NSFileManager defaultManager];

    // 浅色 / 深色分开导出：文件名、皮肤 id 都带深浅，zip 导入时不会互相覆盖。
    NSString *appearanceValue = appearance.length ? appearance : @"light";
    BOOL isDark = [appearanceValue isEqualToString:@"dark"];
    NSString *appearanceLabel = isDark ? @"深色" : @"浅色";
    // ZIP 包内的皮肤 id：用户主动「导入 ZIP 素材」时才会用到。
    NSString *skinID = [NSString stringWithFormat:@"system-keys-native-%@", isDark ? @"dark" : @"light"];

    // 抓取只产出 ZIP，不装进皮肤列表。
    // 之前是把抓到的包直接写进 Skins 并自动选中，结果列表里多出一套
    // 「系统键盘（原生）· 浅色」，用户还以为是插件自带的皮肤；抓的图
    // 只是用来导出 / 分享 / 给别的输入法做素材，不该顶掉当前皮肤。
    // 需要当皮肤用时，走「导入 ZIP 素材」，由用户自己决定。
    //
    // 工作目录按深浅分开且持久化：全键盘、九宫格、数字页抓多次会累积到
    // 同一个包里，导出的 zip 才是完整的一套；放在 Skins 之外，皮肤列表
    // 不会多出条目。
    NSString *workRoot = [[self writableRootDirectory] stringByAppendingPathComponent:@"CaptureWork"];
    NSString *packageDir = [workRoot stringByAppendingPathComponent:appearanceLabel];
    [fm createDirectoryAtPath:packageDir withIntermediateDirectories:YES attributes:nil error:error];

    // 1.0.32 及以前抓取会把皮肤装进 Skins，升级后把这些残留目录清掉，
    // 免得列表里一直挂着「系统键盘（原生）· 浅色 / 深色」。
    for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
        NSString *skins = [root stringByAppendingPathComponent:@"Skins"];
        for (NSString *dir in ([fm contentsOfDirectoryAtPath:skins error:NULL] ?: @[])) {
            if (![dir hasPrefix:@"系统键盘"]) continue;
            [fm removeItemAtPath:[skins stringByAppendingPathComponent:dir] error:NULL];
        }
    }

    NSString *kindSafe = kind.length ? kind : @"qwerty";
    NSString *planeSafe = LDDCaptureSafeName(planeName.length ? planeName : kindSafe);
    if (planeSafe.length == 0) planeSafe = kindSafe;

    // 每个平面一个子目录，同名平面重抓直接覆盖，不产生重复文件
    NSString *planesRoot = [packageDir stringByAppendingPathComponent:@"planes"];
    NSString *planeDir = [planesRoot stringByAppendingPathComponent:planeSafe];
    [fm removeItemAtPath:planeDir error:NULL];
    [fm createDirectoryAtPath:planeDir withIntermediateDirectories:YES attributes:nil error:error];

    // 顶层 keys/ 始终是「最近一次抓取」的这套，方便只认 keys/ 的解析与手动换图
    NSString *keysDir = [packageDir stringByAppendingPathComponent:@"keys"];
    [fm createDirectoryAtPath:keysDir withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSString *old in ([fm contentsOfDirectoryAtPath:keysDir error:NULL] ?: @[])) {
        [fm removeItemAtPath:[keysDir stringByAppendingPathComponent:old] error:NULL];
    }

    NSInteger scaleInt = (NSInteger)llround(scale > 0 ? scale : 3.0);
    if (scaleInt < 1) scaleInt = 3;

    // ---- 1) 每颗键一张 PNG（抓取时已是原生 3x 像素，文件名带 @3x）
    // 先串行把文件名（含重名去重）算好，再并行编码写盘：33 张 3x 图的
    // PNG 编码是整条链路里最慢的一步，串行要三四百毫秒，并行能压到三分之一。
    NSMutableArray<NSDictionary *> *jobs = [NSMutableArray array];
    NSMutableSet<NSString *> *usedFiles = [NSMutableSet set];

    for (NSDictionary *entry in keys) {
        UIImage *image = entry[@"image"];
        if (![image isKindOfClass:[UIImage class]]) continue;
        NSString *file = LDDCaptureSafeName(entry[@"file"]);
        NSString *unique = file;
        NSInteger n = 1;
        while ([usedFiles containsObject:unique]) {
            unique = [NSString stringWithFormat:@"%@-%ld", file, (long)++n];
        }
        [usedFiles addObject:unique];

        // 文件名带 @3x：LDDKeyImageInDirectory 靠后缀还原 scale，
        // 不带后缀时 UIImage 会按 1x 解释，贴图会被放大三倍。
        NSString *imageName = [NSString stringWithFormat:@"%@@%ldx.png", unique, (long)scaleInt];
        [jobs addObject:@{
            @"entry": entry,
            @"image": image,
            @"unique": unique,
            @"name": imageName,
            @"relative": [NSString stringWithFormat:@"planes/%@/%@", planeSafe, imageName],
            @"inPlane": [planeDir stringByAppendingPathComponent:imageName],
            @"inKeys": [keysDir stringByAppendingPathComponent:imageName],
        }];
    }

    dispatch_apply(jobs.count, dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^(size_t i) {
        NSDictionary *job = jobs[i];
        UIImage *image = job[@"image"];
        NSData *png = UIImagePNGRepresentation(image);
        if (!png.length) return;
        if (![png writeToFile:job[@"inPlane"] atomically:YES]) return;
        [png writeToFile:job[@"inKeys"] atomically:YES];
    });

    NSMutableArray<NSDictionary *> *manifest = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSString *> *skinKeyMap = [NSMutableDictionary dictionary];
    for (NSDictionary *job in jobs) {
        if (![fm fileExistsAtPath:job[@"inPlane"]]) continue;   // 编码失败的跳过
        NSDictionary *entry = job[@"entry"];
        NSString *relative = job[@"relative"];
        NSValue *rectValue = entry[@"rect"];
        CGRect rect = [rectValue isKindOfClass:[NSValue class]] ? rectValue.CGRectValue : CGRectZero;

        [manifest addObject:@{
            @"file": relative,
            @"name": entry[@"name"] ?: @"",
            @"label": entry[@"label"] ?: @"",
            @"x": @(round(rect.origin.x * 10) / 10.0),
            @"y": @(round(rect.origin.y * 10) / 10.0),
            @"w": @(round(rect.size.width * 10) / 10.0),
            @"h": @(round(rect.size.height * 10) / 10.0),
        }];

        NSString *shortName = job[@"unique"];
        skinKeyMap[shortName] = relative;
        if ([entry[@"name"] isKindOfClass:[NSString class]] && [entry[@"name"] length]) {
            skinKeyMap[entry[@"name"]] = relative;
        }
        if ([entry[@"label"] isKindOfClass:[NSString class]] && [entry[@"label"] length]) {
            skinKeyMap[entry[@"label"]] = relative;
        }
    }

    if (manifest.count == 0) {
        if (error) {
            *error = [NSError errorWithDomain:@"com.lowkey.keyboard" code:32 userInfo:@{
                NSLocalizedDescriptionKey: @"按键图片写入失败"
            }];
        }
        return nil;
    }

    NSDictionary *keyboardInfo = @{ @"width": @(round(keyboardSize.width * 10) / 10.0),
                                    @"height": @(round(keyboardSize.height * 10) / 10.0) };

    // ---- 2) keys.json：合并历史平面，同一平面覆盖，不同平面共存
    NSString *keysJSONPath = [packageDir stringByAppendingPathComponent:@"keys.json"];
    NSDictionary *oldJSON = LDDJSONDictionaryAtPath(keysJSONPath);
    NSMutableArray *planes = [NSMutableArray array];
    if ([oldJSON[@"planes"] isKindOfClass:[NSArray class]]) {
        for (NSDictionary *p in oldJSON[@"planes"]) {
            if (![p isKindOfClass:[NSDictionary class]]) continue;
            id dir = p[@"dir"];
            if ([dir isKindOfClass:[NSString class]] && [dir isEqualToString:planeSafe]) continue;
            [planes addObject:p];
        }
    }
    [planes addObject:@{ @"dir": planeSafe,
                         @"name": planeName.length ? planeName : planeSafe,
                         @"kind": kindSafe,
                         @"keyboard": keyboardInfo,
                         @"keys": manifest }];

    NSDictionary *keysJSON = @{
        @"version": @2,
        @"deviceScale": @(scaleInt),
        @"appearance": appearanceValue,
        @"keyboard": keyboardInfo,
        @"planes": planes,
        @"keys": manifest,          // 兼容只读顶层 keys 的旧解析
    };
    NSData *keysData = [NSJSONSerialization dataWithJSONObject:keysJSON
                                                       options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys)
                                                         error:NULL];
    [keysData writeToFile:keysJSONPath atomically:YES];

    // ---- 3) skin.json：keys 映射合并。全键盘优先，避免九宫格的大键图覆盖掉
    //         全键盘同名键（1~9）导致正常打字时贴图错位。
    NSString *skinPath = [packageDir stringByAppendingPathComponent:@"skin.json"];
    NSDictionary *oldSkin = LDDJSONDictionaryAtPath(skinPath);
    NSMutableDictionary *mergedKeys = [NSMutableDictionary dictionary];
    if ([oldSkin[@"keys"] isKindOfClass:[NSDictionary class]]) {
        [mergedKeys addEntriesFromDictionary:oldSkin[@"keys"]];
    }
    BOOL preferNew = [kindSafe isEqualToString:@"qwerty"] || mergedKeys.count == 0;
    for (NSString *k in skinKeyMap) {
        if (preferNew || mergedKeys[k] == nil) mergedKeys[k] = skinKeyMap[k];
    }

    NSMutableArray *kinds = [NSMutableArray array];
    for (NSDictionary *p in planes) {
        NSString *k = p[@"kind"];
        if ([k isKindOfClass:[NSString class]] && k.length && ![kinds containsObject:k]) [kinds addObject:k];
    }

    NSDictionary *skin = @{
        @"id": skinID,
        @"name": [NSString stringWithFormat:@"系统键盘（原生）· %@", appearanceLabel],
        @"author": @"低调键盘 · 逐键抓取",
        @"version": @"1.0",
        @"appearance": appearanceValue,
        @"keyboard": @{ @"background": @"#00000000" },
        @"key": @{ @"cornerRadius": @0, @"borderWidth": @0 },
        @"keys": mergedKeys,
        @"planes": kinds,
    };
    NSData *skinData = [NSJSONSerialization dataWithJSONObject:skin
                                                       options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys)
                                                         error:NULL];
    [skinData writeToFile:skinPath atomically:YES];

    // ---- 4) 说明.txt：命名与多平面用法
    NSMutableString *readme = [NSMutableString string];
    [readme appendString:@"低调键盘 · 系统键盘逐键抓取\n"];
    [readme appendString:@"========================================\n\n"];
    [readme appendFormat:@"这次抓的平面：%@（%@）\n", planeSafe, kindSafe];
    [readme appendFormat:@"这次按键数量：%lu\n", (unsigned long)manifest.count];
    [readme appendFormat:@"已收录平面数：%lu\n\n", (unsigned long)planes.count];
    [readme appendString:@"目录结构：\n"];
    [readme appendString:@"  skin.json          皮肤清单（keys 里是「键名 -> 图片」映射）\n"];
    [readme appendString:@"  keys.json          所有平面的每颗键：内部名、键面字符、坐标\n"];
    [readme appendString:@"  keys/              最近一次抓取的图（换图就改这里）\n"];
    [readme appendString:@"  planes/<平面名>/   每个键盘平面各一套图，抓几次就有几个\n\n"];
    [readme appendString:@"命名规则（与微信输入法皮肤一致）：\n"];
    [readme appendString:@"  字母键      q@3x.png  w@3x.png  …  （小写字母）\n"];
    [readme appendString:@"  数字键      1@3x.png  2@3x.png  …（九宫格同样是 1~9）\n"];
    [readme appendString:@"  功能键      空格@3x.png  删@3x.png  换行@3x.png  大小写@3x.png\n"];
    [readme appendString:@"              123@3x.png  表情@3x.png  中英@3x.png  符号@3x.png  语音@3x.png\n"];
    [readme appendString:@"  同名重复    自动加 -2、-3 后缀\n"];
    [readme appendString:@"  表情键盘    emoji-1F600@3x.png …（按码点命名，避开 ZWJ 组合表情）\n\n"];
    if ([kindSafe isEqualToString:@"emoji"]) {
        [readme appendString:@"表情页说明：\n"];
        [readme appendString:@"  自动翻页 + 逐类切换抓的，一个表情一张图，背景透明；\n"];
        [readme appendString:@"  尺寸就是这个格子的尺寸（多为 40x40pt），换图保持同尺寸即可。\n\n"];
    }
    [readme appendString:@"全键盘和九宫格怎么抓全：\n"];
    [readme appendString:@"  1. 系统键盘切到 26 键全键盘，点一次「抓取系统按键」；\n"];
    [readme appendString:@"  2. 切到九宫格（拼音 9 键），再点一次；\n"];
    [readme appendString:@"  两次会合并到同一套皮肤，分别放在 planes/ 下，互不覆盖。\n"];
    [readme appendString:@"  数字页 / 符号页同理：切过去再抓一次即可。\n\n"];
    [readme appendString:@"换皮只要两步：\n"];
    [readme appendString:@"  1. 用同样尺寸的图覆盖 keys/ 下的同名文件（文件名不要改，大小写敏感）；\n"];
    [readme appendFormat:@"  2. 回设置面板，选中「系统键盘（原生）· %@」即可。\n\n", appearanceLabel];
    [readme appendString:@"图片已按 @3x 解释，像素尺寸 = pt 尺寸 x 3；换图时保持同样像素尺寸最稳。\n"];
    [readme appendString:@"抓的是「系统原生键盘」：抓取前会自动隐藏插件自己的覆盖层。\n"];
    [readme writeToFile:[packageDir stringByAppendingPathComponent:@"说明.txt"]
             atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    [@"把每颗键的 PNG 放到这个目录，文件名与 skin.json 里 keys 的值保持一致。\n"
      writeToFile:[keysDir stringByAppendingPathComponent:@"README.txt"]
      atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    // ---- 5) 打包：每次一个带时间戳的 zip，历史记录留在 Exports 里，
    //        面板下方可以逐条分享 / 左滑删除。以前固定同名，抓第二次就把
    //        第一次覆盖掉了。
    NSString *exports = self.exportsDirectory;
    [fm createDirectoryAtPath:exports withIntermediateDirectories:YES attributes:nil error:NULL];
    NSDateFormatter *stampFmt = [[NSDateFormatter alloc] init];
    stampFmt.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *stampText = [stampFmt stringFromDate:[NSDate date]];
    NSString *kindLabel = LDDCaptureKindLabel(kindSafe);
    // 名字里直接带键盘类型和深浅：系统键盘_九宫格_深色_20261213-213311.zip
    NSString *zipBase = [NSString stringWithFormat:@"系统键盘_%@_%@_%@",
                         kindLabel, appearanceLabel, stampText];
    NSString *zipName = [zipBase stringByAppendingString:@".zip"];
    NSString *zipPath = [exports stringByAppendingPathComponent:zipName];
    NSInteger dup = 2;
    while ([fm fileExistsAtPath:zipPath]) {
        zipName = [NSString stringWithFormat:@"%@-%ld.zip", zipBase, (long)dup++];
        zipPath = [exports stringByAppendingPathComponent:zipName];
    }
    if (![LDDZipWriter writeZipAtPath:zipPath fromDirectory:packageDir error:error]) {
        return nil;
    }

    // 抓取多发生在 App 进程，它只写自己读得到的那套根目录（沙盒下是
    // /var/jb/var/mobile/...），而设置进程读的是 /var/mobile/...。
    // zip 往两套根目录都放一份；面板的抓取记录也会同时扫这两处。
    for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
        NSString *exportRoot = [root stringByAppendingPathComponent:@"Exports"];
        NSString *mirrorZip = [exportRoot stringByAppendingPathComponent:zipPath.lastPathComponent];
        NSString *realZip = [zipPath stringByResolvingSymlinksInPath];
        NSString *realMirrorZip = [mirrorZip stringByResolvingSymlinksInPath];
        if (![mirrorZip isEqualToString:zipPath] && ![realZip isEqualToString:realMirrorZip]) {
            [fm createDirectoryAtPath:exportRoot withIntermediateDirectories:YES attributes:nil error:NULL];
            [fm removeItemAtPath:mirrorZip error:NULL];
            [fm copyItemAtPath:zipPath toPath:mirrorZip error:NULL];
        }
    }

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSDictionary *info = @{
        @"time": @(now),
        @"count": @(manifest.count),
        @"total": @(planes.count),
        @"plane": planeSafe,
        @"kind": kindSafe,
        @"planes": kinds,
        @"zip": zipPath,
        @"appearance": appearanceValue,
        @"title": [NSString stringWithFormat:@"%@ · %@", kindLabel, appearanceLabel],
    };
    // 记下这次自动抓的是哪个平面，30 分钟内同一个平面不再重复自动抓
    [self noteAutoCapturePlane:planeSafe appearance:appearanceValue];
    NSData *infoData = [NSJSONSerialization dataWithJSONObject:info options:0 error:NULL];
    // 记录写到两套根目录，谁都能读到；再写一遍偏好，双保险
    for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
        [infoData writeToFile:[root stringByAppendingPathComponent:@"capture_last.json"] atomically:YES];
    }
    // 历史记录索引：设置面板下方按时间列出，可逐条分享 / 左滑删除。
    // 这一步在通知之前完成，面板收到通知读到的就是已经写好的记录。
    [self appendCaptureIndexEntry:info];
    LDDPreferencesSet(kLDDCaptureZipKey, zipPath);
    LDDPreferencesSet(kLDDCaptureCountKey, @(manifest.count));
    LDDPreferencesSet(kLDDCaptureTimeKey, @(now));
    LDDPreferencesSet(kLDDCaptureErrorKey, @"");

    // 请求标记为已处理，避免别的进程重复抓
    NSTimeInterval req = [self systemKeyCaptureRequestStamp];
    [self markSystemKeyCaptureHandled:req > 0 ? req : now];
    [self clearSystemKeyCaptureRequest];

    // 抓取不碰皮肤列表，也不改当前选中的皮肤：只产出 ZIP 和一条记录。
    // 需要用抓到的图，去「导入 ZIP 素材」里自己导入。
    if ([LDDPreferencesCopyCached(kLDDSelectedKey) isKindOfClass:[NSString class]] &&
        [LDDPreferencesCopyCached(kLDDSelectedKey) hasPrefix:@"system-keys-native"]) {
        // 老版本自动选中过抓取皮肤，升级后回落到原生，避免选中一个已不存在的 id
        LDDPreferencesSet(kLDDSelectedKey, @"lowkey.native");
        LDDPostDarwinNotification(LDDThemeDidChangeNotification);
    }
    LDDPostDarwinNotification(LDDSystemKeyCaptureFinishedNotification);

    LDDDiagLog(@"[capture] system keys exported, %lu keys plane=%@ kind=%@ total planes=%lu -> %@",
               (unsigned long)manifest.count, planeSafe, kindSafe,
               (unsigned long)planes.count, zipPath);
    return zipPath;
}

@end
