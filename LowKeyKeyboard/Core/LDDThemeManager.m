//
//  LDDThemeManager.m
//  低调键盘 (LowKeyKeyboard)
//

#import "LDDThemeManager.h"
#import "LDDZipArchive.h"
#import "LDDZipWriter.h"

// Darwin notification 名称务必 <= 31 字符，否则 notify_register 会静默失败，
// 导致换肤/切换的跨进程通知发不出去（表现为"必须注销才生效"）。
NSString *const LDDThemeDidChangeNotification       = @"lk_theme_changed";
NSString *const LDDSwitchStateDidChangeNotification = @"lk_switch_changed";
NSString *const LDDSystemKeyCaptureRequestNotification  = @"lk_capture_keys";
NSString *const LDDSystemKeyCaptureFinishedNotification = @"lk_capture_done";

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
void LDDDiagLog(NSString *fmt, ...) {
    va_list args; va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    NSString *proc = [NSProcessInfo processInfo].processName ?: @"?";
    NSString *line = [NSString stringWithFormat:@"[%@] %@\n", proc, msg];

    static NSArray<NSString *> *paths;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *arr = [NSMutableArray array];
        NSFileManager *fm = [NSFileManager defaultManager];
        // rootless：Dopamine 会给所有进程 /var/jb 的 sandbox extension
        if ([fm fileExistsAtPath:@"/var/jb"]) {
            [fm createDirectoryAtPath:@"/var/jb/tmp" withIntermediateDirectories:YES attributes:nil error:NULL];
            [arr addObject:@"/var/jb/tmp/lowkey_diag.log"];
            // kbd 等守护进程通常只能沿 /var/jb 这个 bind mount 访问用户目录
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

    const char *utf8 = line.UTF8String;
    size_t len = strlen(utf8);
    BOOL wroteAny = NO;
    for (NSString *p in paths) {
        FILE *f = fopen(p.UTF8String, "a");
        if (!f) continue;
        fwrite(utf8, 1, len, f);
        fclose(f);
        wroteAny = YES;
    }
    (void)wroteAny;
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
static void LDDPreferencesSet(NSString *key, id value);

// ---------------------------------------------------------------------
//  进程内偏好缓存：键盘每次 layoutSubviews 都会问一次 enabled/theme，
//  若每次都读 plist 会造成明显卡顿（尤其 kbd 进程）。这里按"代"缓存，
//  收到换肤通知时由 LDDInvalidatePrefsCache() 让缓存失效。
// ---------------------------------------------------------------------
static NSMutableDictionary<NSString *, id> *gLDDCache;
static NSInteger gLDDCacheGeneration = -1;
static NSInteger gLDDGeneration = 0;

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

static id LDDPreferencesCopy(NSString *key) {
    // 1) 遍历所有候选路径，取第一个真正含该 key 的值
    for (NSString *path in LDDSharedPrefsPaths()) {
        NSDictionary *d = LDDReadSharedPrefsAtPath(path);
        id value = d[key];
        if (value != nil) {
            LDDDiagLog(@"[prefs] %@ <- %@ = %@", key, path, value);
            return value;
        }
    }

    // 2) CFPreferences AppValue 兜底
    CFStringRef k = (__bridge CFStringRef)key;
    CFStringRef app = (__bridge CFStringRef)kLDDDomain;
    CFPreferencesAppSynchronize(app);
    id value = CFBridgingRelease(CFPreferencesCopyAppValue(k, app));
    if (value != nil) {
        LDDDiagLog(@"[prefs] %@ <- CFPreferencesAppValue = %@", key, value);
        return value;
    }

    // 3) AnyUser/AnyHost 兜底（部分越狱环境需要）
    id any = CFBridgingRelease(CFPreferencesCopyValue(k, app, kCFPreferencesAnyUser, kCFPreferencesAnyHost));
    if (any != nil) {
        LDDDiagLog(@"[prefs] %@ <- CFPreferencesAnyUser = %@", key, any);
        return any;
    }

    LDDDiagLog(@"[prefs] %@ <- NOT FOUND (will use default)", key);
    return nil;
}

static void LDDPreferencesSet(NSString *key, id value) {
    // 1) 写所有候选路径（找一个可写目录）
    for (NSString *path in LDDSharedPrefsPaths()) {
        NSMutableDictionary *prefs = LDDReadSharedPrefsAtPath(path);
        if (!prefs) prefs = [NSMutableDictionary dictionary];
        if (value != nil) prefs[key] = value;
        else [prefs removeObjectForKey:key];
        BOOL ok = [prefs writeToFile:path atomically:YES];
        LDDDiagLog(@"[prefs] write %@=%@ to %@ -> %@", key, value, path, ok ? @"OK" : @"FAIL");
    }

    // 2) 双写 CFPreferences（AppValue + AnyUser 兼容不同系统语义）
    CFStringRef k = (__bridge CFStringRef)key;
    CFStringRef app = (__bridge CFStringRef)kLDDDomain;
    CFPreferencesSetAppValue(k, (__bridge CFPropertyListRef)value, app);
    CFPreferencesSetValue(k, (__bridge CFPropertyListRef)value, app, kCFPreferencesAnyUser, kCFPreferencesAnyHost);
    CFPreferencesAppSynchronize(app);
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
- (NSString *)keyCaptureRequestPath;
- (NSString *)keyCaptureLastPath;
- (NSString *)writableRootDirectory;
- (NSArray<NSString *> *)captureFilePathsNamed:(NSString *)name;
@end

@implementation LDDThemeManager

+ (LDDThemeManager *)shared {
    static LDDThemeManager *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [LDDThemeManager new];
        [instance reloadThemes];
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

- (void)ensureDirectories {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:self.rootDirectory withIntermediateDirectories:YES attributes:nil error:NULL];
    [fm createDirectoryAtPath:self.skinsDirectory withIntermediateDirectories:YES attributes:nil error:NULL];
    [self writeTemplateSkinIfNeeded];
}

/// 首次运行时在 Skins 目录里放一份可直接改的模板皮肤 + 说明。
/// 用户照着改字段、换图片即可做出自己的皮肤，不用去翻文档。
- (void)writeTemplateSkinIfNeeded {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir  = [self.skinsDirectory stringByAppendingPathComponent:@"模板皮肤"];
    NSString *json = [dir stringByAppendingPathComponent:@"skin.json"];
    if ([fm fileExistsAtPath:json]) return;

    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    [fm createDirectoryAtPath:[dir stringByAppendingPathComponent:@"assets"]
  withIntermediateDirectories:YES attributes:nil error:NULL];

    NSString *manifest =
    @"{\n"
    @"  \"id\": \"template\",\n"
    @"  \"name\": \"模板皮肤（可复制修改）\",\n"
    @"  \"author\": \"你自己\",\n"
    @"  \"version\": \"1.0\",\n"
    @"  \"appearance\": \"light\",\n"
    @"  \"keyboard\": {\n"
    @"    \"background\": \"#D1D5DB\",\n"
    @"    \"backgroundImage\": \"keyboard.png\",\n"
    @"    \"blur\": 0\n"
    @"  },\n"
    @"  \"key\": {\n"
    @"    \"background\": \"#FFFFFF\",\n"
    @"    \"pressed\": \"#E5E7EB\",\n"
    @"    \"text\": \"#111111\",\n"
    @"    \"secondaryText\": \"#6B7280\",\n"
    @"    \"border\": \"#00000000\",\n"
    @"    \"shadow\": \"#00000022\",\n"
    @"    \"cornerRadius\": 6,\n"
    @"    \"borderWidth\": 0.5,\n"
    @"    \"backgroundImage\": \"key.png\"\n"
    @"  },\n"
    @"  \"specialKey\": {\n"
    @"    \"background\": \"#E5E7EB\",\n"
    @"    \"text\": \"#111111\",\n"
    @"    \"cornerRadius\": 6\n"
    @"  },\n"
    @"  \"returnKey\": {\n"
    @"    \"background\": \"#2563EB\",\n"
    @"    \"text\": \"#FFFFFF\",\n"
    @"    \"cornerRadius\": 6\n"
    @"  },\n"
    @"  \"font\": { \"name\": \"PingFangSC-Regular\", \"size\": 0 },\n"
    @"  \"metrics\": { \"keyGap\": 6, \"rowGap\": 11, \"inset\": 3 }\n"
    @"}\n";

    NSString *readme =
    @"低调键盘 · 皮肤格式说明\n"
    @"========================\n\n"
    @"目录结构：\n"
    @"  Skins/<皮肤文件夹>/skin.json        必需，清单文件\n"
    @"  Skins/<皮肤文件夹>/keyboard.png     可选，键盘背景图\n"
    @"  Skins/<皮肤文件夹>/key.png          可选，单个按键背景图\n"
    @"  Skins/<皮肤文件夹>/assets/          可选，图片也可以放这里\n\n"
    @"命名规则：\n"
    @"  1. skin.json 必须是这个名字；同时兼容 theme.json / manifest.json / config.json。\n"
    @"  2. 图片文件名任意，但要和 skin.json 里 backgroundImage 的值完全一致（区分大小写）。\n"
    @"  3. 相对路径按皮肤文件夹解析；写绝对路径也支持（如 /var/mobile/xxx.png）。\n"
    @"  4. 支持 png / jpg / jpeg，推荐 3x 图，按键图建议 120x120 像素左右。\n"
    @"  5. 文件夹名可以用中文，但建议用英文，避免某些解压工具乱码。\n\n"
    @"字段说明（都可省略，省略即用默认值）：\n"
    @"  id / name / author / version    皮肤标识与显示名\n"
    @"  appearance                      light 或 dark\n"
    @"  keyboard.background             键盘底色 #RRGGBB 或 #RRGGBBAA\n"
    @"  keyboard.backgroundImage        键盘背景图文件名\n"
    @"  keyboard.blur                   背景模糊半径，0 为不模糊\n"
    @"  key / specialKey / returnKey    普通键 / 功能键 / 回车键\n"
    @"    background / pressed          常态 / 按下时的底色\n"
    @"    text / secondaryText          主文字 / 次要文字颜色\n"
    @"    border / shadow               描边 / 阴影颜色（含 alpha）\n"
    @"    cornerRadius / borderWidth    圆角半径 / 描边宽度\n"
    @"    backgroundImage               按键背景图文件名\n"
    @"  font.name / font.size           字体名 / 字号（0 表示跟随系统）\n"
    @"  metrics.keyGap / rowGap / inset 按键间距 / 行间距 / 两侧留白\n\n"
    @"做完后在设置里选「最近导入的皮肤」即可套用。\n";

    [manifest writeToFile:json atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    [readme writeToFile:[dir stringByAppendingPathComponent:@"说明.txt"]
             atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    LDDDiagLog(@"[skin] template written to %@", dir);
}

- (void)reloadThemes {
    [self ensureDirectories];
    NSMutableArray *list = [NSMutableArray arrayWithArray:[LDDTheme builtinThemes]];

    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSString *skinsDir in [self readableSkinsDirectories]) {
        NSArray<NSString *> *dirs = [fm contentsOfDirectoryAtPath:skinsDir error:NULL];
        for (NSString *dir in dirs) {
            NSString *full = [skinsDir stringByAppendingPathComponent:dir];
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:full isDirectory:&isDir] || !isDir) continue;
            if ([seen containsObject:full]) continue;
            [seen addObject:full];
            LDDTheme *theme = [LDDTheme themeAtPath:full];
            if (theme) [list addObject:theme];
        }
    }

    [list sortUsingComparator:^NSComparisonResult(LDDTheme *a, LDDTheme *b) {
        // 原生永远置顶：它代表「不换皮」，放在第一项最符合直觉。
        if (a.systemDefault != b.systemDefault) return a.systemDefault ? NSOrderedAscending : NSOrderedDescending;
        if (a.builtin != b.builtin) return a.builtin ? NSOrderedAscending : NSOrderedDescending;
        return [a.name localizedCompare:b.name];
    }];
    self.mutableThemes = list;
}

- (NSArray<LDDTheme *> *)themes {
    if (self.mutableThemes.count == 0) [self reloadThemes];
    return [self.mutableThemes copy];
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

    for (LDDTheme *theme in self.themes) {
        if ([theme.identifier isEqualToString:selected]) return theme;
    }
    return self.themes.firstObject;
}

- (BOOL)selectThemeWithIdentifier:(NSString *)identifier {
    if (![identifier isKindOfClass:[NSString class]] || identifier.length == 0) return NO;
    LDDPreferencesSet(kLDDSelectedKey, identifier);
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
        if (![mirror isEqualToString:packageDir]) {
            [fm createDirectoryAtPath:skinRoot withIntermediateDirectories:YES attributes:nil error:NULL];
            [fm removeItemAtPath:mirror error:NULL];
            [fm copyItemAtPath:packageDir toPath:mirror error:NULL];
        }
        NSString *exportRoot = [root stringByAppendingPathComponent:@"Exports"];
        NSString *mirrorZip = [exportRoot stringByAppendingPathComponent:zipPath.lastPathComponent];
        if (![mirrorZip isEqualToString:zipPath]) {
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
    [self ensureDirectories];
    NSTimeInterval now = [NSDate date].timeIntervalSince1970;
    NSString *stamp = [NSString stringWithFormat:@"%.0f", now];

    // 主通道：偏好（和 enabled / selectedSkin 同一条，实测跨进程即时可见）
    LDDPreferencesSet(kLDDCaptureRequestKey, @(now));
    // 兜底：两套根目录都写一份请求文件，避免个别进程读不到偏好
    for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
        [[NSFileManager defaultManager] createDirectoryAtPath:root
                                  withIntermediateDirectories:YES attributes:nil error:NULL];
        [stamp writeToFile:[root stringByAppendingPathComponent:@"capture_request.plist"]
                atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }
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
    // 1) 偏好通道
    NSTimeInterval req = [self systemKeyCaptureRequestStamp];
    if (req > 0 && req > [self systemKeyCaptureHandledStamp] + 0.5) return YES;
    // 2) 文件通道兜底
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *p in [self captureFilePathsNamed:@"capture_request.plist"]) {
        if ([fm fileExistsAtPath:p]) return YES;
    }
    return NO;
}

- (void)clearSystemKeyCaptureRequest {
    for (NSString *p in [self captureFilePathsNamed:@"capture_request.plist"]) {
        [[NSFileManager defaultManager] removeItemAtPath:p error:NULL];
    }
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

/// 文件名安全化：去掉路径分隔符、冒号等，保留中文
static NSString *LDDCaptureSafeName(NSString *name) {
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return @"key";
    NSMutableString *s = [name mutableCopy];
    for (NSString *bad in @[@"/", @":", @"\\", @"\n", @"\r", @"?"]) {
        [s replaceOccurrencesOfString:bad withString:@"_" options:0 range:NSMakeRange(0, s.length)];
    }
    return s.length ? s : @"key";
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

- (nullable NSString *)exportSystemKeyCapture:(NSArray<NSDictionary *> *)keys
                                 keyboardSize:(CGSize)keyboardSize
                                     appearance:(NSString *)appearance
                                          scale:(CGFloat)scale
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

    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yyyyMMdd-HHmm";
    NSString *stamp = [fmt stringFromDate:[NSDate date]];
    NSString *baseName = [NSString stringWithFormat:@"系统键盘_逐键_%@", stamp];

    // 直接装成一套皮肤（Skins/ 下），装完在面板里就能选中，
    // 不用再手动把 zip 解压搬进 Skins —— 抓取的目的就是马上能用。
    NSString *exports = self.exportsDirectory;
    NSString *packageDir = [self.skinsDirectory stringByAppendingPathComponent:baseName];
    [fm removeItemAtPath:packageDir error:NULL];
    if (![fm createDirectoryAtPath:packageDir withIntermediateDirectories:YES attributes:nil error:error]) {
        return nil;
    }
    NSString *keysDir = [packageDir stringByAppendingPathComponent:@"keys"];
    [fm createDirectoryAtPath:keysDir withIntermediateDirectories:YES attributes:nil error:NULL];

    // ---- 1) 每颗键一张 PNG（抓取时已是原生 3x 像素，文件名带 @3x）
    NSMutableArray<NSDictionary *> *manifest = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSString *> *skinKeyMap = [NSMutableDictionary dictionary];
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
        NSInteger scaleInt = (NSInteger)llround(scale > 0 ? scale : 3.0);
        if (scaleInt < 1) scaleInt = 3;
        NSString *imageName = [NSString stringWithFormat:@"%@@%ldx.png", unique, (long)scaleInt];
        NSData *png = UIImagePNGRepresentation(image);
        if (!png.length) continue;
        NSString *imagePath = [keysDir stringByAppendingPathComponent:imageName];
        if (![png writeToFile:imagePath atomically:YES]) continue;

        NSString *relative = [@"keys/" stringByAppendingString:imageName];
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

        // skin.json 的 keys 映射：文件名、内部名、键面字符都指到同一张图，
        // 这样换图时无论按哪种名字都能命中。
        NSString *shortName = unique;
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

    // ---- 2) keys.json：内部名 / 键面字符 / 坐标（相对键盘左上角，单位 pt）
    NSDictionary *keysJSON = @{
        @"version": @1,
        @"deviceScale": @(scale > 0 ? scale : 3.0),
        @"appearance": appearance.length ? appearance : @"light",
        @"keyboard": @{ @"width": @(round(keyboardSize.width * 10) / 10.0),
                        @"height": @(round(keyboardSize.height * 10) / 10.0) },
        @"keys": manifest,
    };
    NSData *keysData = [NSJSONSerialization dataWithJSONObject:keysJSON
                                                       options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys)
                                                         error:NULL];
    [keysData writeToFile:[packageDir stringByAppendingPathComponent:@"keys.json"] atomically:YES];

    // ---- 3) skin.json：直接就是一套可用皮肤（逐键贴图，不再重复画字符）
    NSDictionary *skin = @{
        @"id": [NSString stringWithFormat:@"system-keys-%@", stamp],
        @"name": [NSString stringWithFormat:@"系统按键 %@", stamp],
        @"author": @"低调键盘 · 逐键抓取",
        @"version": @"1.0",
        @"appearance": appearance.length ? appearance : @"light",
        @"keyboard": @{ @"background": @"#00000000" },
        @"key": @{ @"cornerRadius": @0, @"borderWidth": @0 },
        @"keys": skinKeyMap,
    };
    NSData *skinData = [NSJSONSerialization dataWithJSONObject:skin
                                                       options:(NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys)
                                                         error:NULL];
    [skinData writeToFile:[packageDir stringByAppendingPathComponent:@"skin.json"] atomically:YES];

    // ---- 4) 说明.txt：把这套命名格式讲清楚
    NSMutableString *readme = [NSMutableString string];
    [readme appendString:@"低调键盘 · 系统键盘逐键抓取\n"];
    [readme appendString:@"========================================\n\n"];
    [readme appendFormat:@"键盘尺寸：%.0f x %.0f pt（%.0fx 图）\n", keyboardSize.width, keyboardSize.height, scale];
    [readme appendFormat:@"按键数量：%lu\n\n", (unsigned long)manifest.count];
    [readme appendString:@"目录结构：\n"];
    [readme appendString:@"  skin.json     皮肤清单（keys 里是「键名 -> 图片」映射）\n"];
    [readme appendString:@"  keys.json     每颗键的内部名、键面字符、坐标（相对键盘左上角，单位 pt）\n"];
    [readme appendString:@"  keys/         每颗键一张 PNG，命名见下\n\n"];
    [readme appendString:@"命名规则（与微信输入法皮肤一致）：\n"];
    [readme appendString:@"  字母键      q@3x.png  w@3x.png  …  （小写字母）\n"];
    [readme appendString:@"  数字键      1@3x.png  2@3x.png  …\n"];
    [readme appendString:@"  功能键      空格@3x.png  删@3x.png  换行@3x.png  大小写@3x.png\n"];
    [readme appendString:@"              123@3x.png  表情@3x.png  中英@3x.png  符号@3x.png  语音@3x.png\n"];
    [readme appendString:@"  同名重复    自动加 -2、-3 后缀\n\n"];
    [readme appendString:@"换皮只要两步：\n"];
    [readme appendString:@"  1. 用同样尺寸的图覆盖 keys/ 下的同名文件（文件名不要改，大小写敏感）；\n"];
    [readme appendString:@"  2. 回设置面板，选中这套皮肤即可（它已经装在 Skins 目录里了）。\n\n"];
    [readme appendString:@"图片已按 @3x 解释，像素尺寸 = pt 尺寸 x 3；换图时保持同样像素尺寸最稳。\n"];
    [readme appendString:@"这一版抓的是「系统原生键盘」：抓取前会自动隐藏插件自己的覆盖层。\n"];
    [readme writeToFile:[packageDir stringByAppendingPathComponent:@"说明.txt"]
             atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    [@"把每颗键的 PNG 放到这个目录，文件名与 skin.json 里 keys 的值保持一致。\n"
      writeToFile:[keysDir stringByAppendingPathComponent:@"README.txt"]
      atomically:YES encoding:NSUTF8StringEncoding error:NULL];

    // ---- 5) 打包（Exports 里留一份可直接分享的 zip）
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
        if (![mirror isEqualToString:packageDir]) {
            [fm createDirectoryAtPath:skinRoot withIntermediateDirectories:YES attributes:nil error:NULL];
            [fm removeItemAtPath:mirror error:NULL];
            [fm copyItemAtPath:packageDir toPath:mirror error:NULL];
        }
        NSString *exportRoot = [root stringByAppendingPathComponent:@"Exports"];
        NSString *mirrorZip = [exportRoot stringByAppendingPathComponent:zipPath.lastPathComponent];
        if (![mirrorZip isEqualToString:zipPath]) {
            [fm createDirectoryAtPath:exportRoot withIntermediateDirectories:YES attributes:nil error:NULL];
            [fm removeItemAtPath:mirrorZip error:NULL];
            [fm copyItemAtPath:zipPath toPath:mirrorZip error:NULL];
        }
    }

    NSTimeInterval now = [[NSDate date] timeIntervalSince1970];
    NSDictionary *info = @{
        @"time": @(now),
        @"count": @(manifest.count),
        @"zip": zipPath,
        @"directory": packageDir,
        @"appearance": appearance.length ? appearance : @"light",
    };
    NSData *infoData = [NSJSONSerialization dataWithJSONObject:info options:0 error:NULL];
    // 记录写到两套根目录，谁都能读到；再写一遍偏好，双保险
    for (NSString *root in [LDDThemeManager rootDirectoryCandidates]) {
        [infoData writeToFile:[root stringByAppendingPathComponent:@"capture_last.json"] atomically:YES];
    }
    LDDPreferencesSet(kLDDCaptureZipKey, zipPath);
    LDDPreferencesSet(kLDDCaptureCountKey, @(manifest.count));
    LDDPreferencesSet(kLDDCaptureTimeKey, @(now));
    LDDPreferencesSet(kLDDCaptureErrorKey, @"");

    // 请求标记为已处理，避免别的进程重复抓
    NSTimeInterval req = [self systemKeyCaptureRequestStamp];
    [self markSystemKeyCaptureHandled:req > 0 ? req : now];
    [self clearSystemKeyCaptureRequest];

    // 新皮肤立刻进列表，并通知所有进程重新读皮肤目录
    [self reloadThemes];
    LDDPostDarwinNotification(LDDThemeDidChangeNotification);
    LDDPostDarwinNotification(LDDSystemKeyCaptureFinishedNotification);

    LDDDiagLog(@"[capture] system keys exported, %lu keys -> %@ (skin dir %@)",
               (unsigned long)manifest.count, zipPath, packageDir);
    return zipPath;
}

@end
