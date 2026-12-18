#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#include <substrate.h>
#import <objc/message.h>
#import <CoreFoundation/CoreFoundation.h>
#include <notify.h>
#include <unistd.h>
#include <stdarg.h>
#include <string.h>
#include <math.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <signal.h>
#include <execinfo.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <spawn.h>
#include <sys/wait.h>
#include <sys/proc.h>
#include <mach-o/dyld.h>
#include <ctype.h>
#include <stdlib.h>
extern char **environ;

// ================= 安全防护：字符串混淆 / 反调试 / 反注入工具 =================
// 关键路径与检测特征不以明文出现在二进制中，运行时按位置相关密钥还原。
static volatile uintptr_t gLKTGuardCanary = 0x4C4B5447;
static BOOL gLKTGuardBlocked = NO;
static BOOL gEnabled = NO;
static BOOL gDiagEnabled = NO;
static BOOL gRemoveSeparators = NO;   // v1.7.161：神秘功能——全局去除弹窗/UI/长按菜单分割线

static const unsigned char kLKTDecTok1[] = { 0x3C, 0x0B, 0xF1, 0xD3, 0xB7 };
static const unsigned char kLKTDecTok2[] = { 0x5F, 0x22, 0x19, 0xEB, 0xD1, 0xA7, 0x82 };
static const unsigned char kLKTDecTok3[] = { 0x03, 0xF5, 0xD9, 0xAB, 0x8C, 0x60 };
static const unsigned char kLKTDecTok4[] = { 0x46, 0x2A, 0x0D, 0xE3, 0xC6, 0xB0, 0x8A, 0x6D, 0x4F };
static const unsigned char kLKTDecTok5[] = { 0xE0, 0xD6, 0xAF, 0x91, 0x64, 0x7A, 0x5D, 0x2F, 0x05, 0xEB, 0xCE, 0xBC, 0x9C };
static const unsigned char kLKTDecTok6[] = { 0x20, 0x07, 0xE1, 0xC3, 0xA6, 0x96 };
static const unsigned char kLKTDecPathThemeJB[] = { 0x42, 0xFA, 0xCA, 0xB8, 0xC6, 0x62, 0x45, 0x69, 0x29, 0xED, 0xC1, 0xB0, 0x80, 0x72, 0x66, 0x11, 0x11, 0x13, 0xEC, 0xF1, 0xBC, 0x81, 0x43, 0x5E, 0x30, 0x19, 0xF6, 0x9D, 0x85, 0x98, 0x6A, 0x43, 0x28, 0x1F };
static const unsigned char kLKTDecPathThemeLegacy[] = { 0x8C, 0xB4, 0x80, 0x72, 0x30, 0x53, 0x32, 0x1E, 0xF2, 0xD6, 0xBC, 0xD7, 0x5B, 0x5F, 0x37, 0x06, 0xF2, 0xC0, 0xA8, 0xDF, 0x4E, 0x5E, 0x3D, 0x00, 0xE2, 0xC9, 0xA8, 0x9C, 0x6E, 0x49, 0x2B, 0x44, 0xD0, 0xD7, 0xB1, 0x90, 0x90, 0x6C, 0x49, 0x73, 0x37, 0xF5, 0xCE, 0x93, 0x92, 0x6F, 0x61, 0x3C, 0x16, 0xFF, 0xD4, 0xFF, 0xBB, 0x66, 0x48, 0x21, 0x0E, 0xF9 };
static const unsigned char kLKTDecPathDiag[] = { 0x31, 0x4B, 0x3D, 0x09, 0xB5, 0xD3, 0xBA, 0xD8, 0x5A, 0x5C, 0x36, 0x01, 0xF3, 0xC3, 0xA9, 0xC0, 0x42, 0x42, 0x3B, 0x20, 0xEF, 0xD0, 0x9C, 0x8F, 0x63, 0x48, 0x21, 0x4C, 0xE6, 0xC8, 0xA1, 0xB8 };
static const unsigned char kLKTDecPathCustom[] = { 0x99, 0xA3, 0x95, 0x61, 0x1D, 0x3B, 0x12, 0xA0, 0xE2, 0xA4, 0x8E, 0x79, 0x4B, 0x3B, 0x11, 0xA8, 0xEA, 0xAA, 0x93, 0x48, 0x47, 0x38, 0x34, 0x17, 0xFB, 0xD0, 0xB9, 0xD4, 0x59, 0x4C, 0x2B, 0x03, 0xF9, 0xD8, 0x9D, 0x90, 0x7D, 0x5F, 0x23 };
static const unsigned char kLKTDecPathOverrides[] = { 0x77, 0x01, 0xF7, 0xC7, 0xFB, 0x99, 0x70, 0x1E, 0x1C, 0x06, 0xEC, 0xDF, 0xAD, 0x99, 0x73, 0x06, 0x04, 0x08, 0xF1, 0xEE, 0xA1, 0x9A, 0x56, 0x49, 0x25, 0x32, 0x1B, 0xB2, 0xF5, 0xB8, 0x95, 0x77, 0x77, 0x21, 0x13, 0xE7, 0xC6, 0xBA, 0x96, 0x74, 0x43, 0x61, 0x1E, 0xE1, 0xC5, 0xB8, 0x9E };

static __attribute__((noinline)) NSString *LKTSecDecodeString(const unsigned char *enc, size_t len, unsigned char seed) {
    if (!enc || len == 0) return @"";
    unsigned char *buf = (unsigned char *)malloc(len + 1);
    if (!buf) return @"";
    volatile unsigned char k = seed;
    for (size_t i = 0; i < len; i++) {
        buf[i] = (unsigned char)(enc[i] ^ (unsigned char)(k + (unsigned char)(i * 31)));
    }
    buf[len] = 0;
    NSString *out = [[NSString alloc] initWithBytes:buf length:len encoding:NSUTF8StringEncoding];
    memset(buf, 0, len);
    free(buf);
    return out ?: @"";
}

static __attribute__((noinline)) BOOL LKTSecHasToken(const char *haystack, const unsigned char *enc, size_t len, unsigned char seed) {
    if (!haystack || !enc || len == 0 || len >= 48) return NO;
    char tok[48];
    volatile unsigned char k = seed;
    for (size_t i = 0; i < len; i++) {
        tok[i] = (char)tolower((int)(enc[i] ^ (unsigned char)(k + (unsigned char)(i * 31))));
    }
    tok[len] = 0;
    for (const char *p = haystack; *p; p++) {
        size_t j = 0;
        while (j < len && p[j] && tolower((unsigned char)p[j]) == tok[j]) j++;
        if (j == len) return YES;
    }
    return NO;
}

static NSString *LKTThemesDirJBValue(void) {
    static NSString *v = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        v = LKTSecDecodeString(kLKTDecPathThemeJB, sizeof(kLKTDecPathThemeJB), 0x6D);
    });
    return v;
}
static NSString *LKTThemesDirLegacyValue(void) {
    static NSString *v = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        v = LKTSecDecodeString(kLKTDecPathThemeLegacy, sizeof(kLKTDecPathThemeLegacy), 0xA3);
    });
    return v;
}
static NSString *LKTCustomIconsDirValue(void) {
    static NSString *v = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        v = LKTSecDecodeString(kLKTDecPathCustom, sizeof(kLKTDecPathCustom), 0xB6);
    });
    return v;
}
static NSString *LKTDiagDirValue(void) {
    static NSString *v = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        v = LKTSecDecodeString(kLKTDecPathDiag, sizeof(kLKTDecPathDiag), 0x1E);
    });
    return v;
}
static NSString *LKTIconOverridesPathValue(void) {
    static NSString *v = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        v = LKTSecDecodeString(kLKTDecPathOverrides, sizeof(kLKTDecPathOverrides), 0x58);
    });
    return v;
}

// 反调试：检查进程是否处于被跟踪状态（sysctl），并拒绝调试器后续附加。
static __attribute__((noinline)) BOOL LKTIsDebuggerAttached(void) {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid() };
    struct kinfo_proc info;
    memset(&info, 0, sizeof(info));
    size_t size = sizeof(info);
    if (sysctl(mib, 4, &info, &size, NULL, 0) == 0) {
        if ((info.kp_proc.p_flag & P_TRACED) != 0) return YES;
    }
    return NO;
}

// 反动态注入/反调试工具探测：扫描已加载镜像路径与环境变量。
static __attribute__((noinline)) BOOL LKTHasInjectedTools(void) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        if (LKTSecHasToken(name, kLKTDecTok1, sizeof(kLKTDecTok1), 0x5A) ||
            LKTSecHasToken(name, kLKTDecTok2, sizeof(kLKTDecTok2), 0x3C) ||
            LKTSecHasToken(name, kLKTDecTok3, sizeof(kLKTDecTok3), 0x71) ||
            LKTSecHasToken(name, kLKTDecTok4, sizeof(kLKTDecTok4), 0x29) ||
            LKTSecHasToken(name, kLKTDecTok5, sizeof(kLKTDecTok5), 0x84) ||
            LKTSecHasToken(name, kLKTDecTok6, sizeof(kLKTDecTok6), 0x47)) {
            return YES;
        }
    }
    const char *env = getenv("DYLD_INSERT_LIBRARIES");
    if (env) {
        if (LKTSecHasToken(env, kLKTDecTok1, sizeof(kLKTDecTok1), 0x5A) ||
            LKTSecHasToken(env, kLKTDecTok2, sizeof(kLKTDecTok2), 0x3C) ||
            LKTSecHasToken(env, kLKTDecTok3, sizeof(kLKTDecTok3), 0x71) ||
            LKTSecHasToken(env, kLKTDecTok4, sizeof(kLKTDecTok4), 0x29) ||
            LKTSecHasToken(env, kLKTDecTok6, sizeof(kLKTDecTok6), 0x47)) {
            return YES;
        }
    }
    return NO;
}

// 被动安全检测：检测到调试/注入环境时仅关闭诊断输出（防止敏感信息泄露），
// 不影响主题正常加载与显示，避免不同越狱环境下误判导致主题整体失效。
static __attribute__((noinline)) void LKTSecurityCheckPassive(void) {
    volatile uintptr_t canary = gLKTGuardCanary;
    if (canary != 0x4C4B5447) gLKTGuardBlocked = YES;
    @try {
        if (LKTIsDebuggerAttached() || LKTHasInjectedTools()) gLKTGuardBlocked = YES;
    } @catch (NSException *e) {
        // 忽略检测异常，保证正常功能
    }
    if (gLKTGuardBlocked) gDiagEnabled = NO;
}

#define LKT_PREFS_ID   CFSTR("com.yg.lowkeytheme")
#define LKT_STATE_NAME        "com.yg.lowkeytheme.state"
#define LKT_RELOAD_NOTE_NAME  "com.yg.lowkeytheme.reload"
#define LKT_MIRROR_REQ_NAME   "com.yg.lowkeytheme.mirrorreq"
#define LKT_MIRROR_READY_NAME "com.yg.lowkeytheme.mirrorready"
#define LKT_THEMES_DIR_JB        LKTThemesDirJBValue()
#define LKT_THEMES_DIR_LEGACY    LKTThemesDirLegacyValue()
#define LKT_DIAG_DIR             LKTDiagDirValue()
// 自定义图标（长按抖动后双击替换）
#define LKT_CUSTOM_ICONS_DIR     LKTCustomIconsDirValue()
// v1.7.152：记录每个 App 手动选择的图标路径（"Original-<bid>" 表示恢复系统原图）
#define LKT_ICON_OVERRIDES_PATH  LKTIconOverridesPathValue()

#define LKT_VERSION           "1.7.162"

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

static NSString     *gThemeRoot  = nil;
static NSArray<NSString *> *gThemeRoots = nil;
static NSDictionary *gColors     = nil;
static NSDictionary *gIconIndex  = nil;
// v1.7.98：锁屏/实时活动/灵动岛 App 图标底层资源出口替换（不构造 IFImage）
static NSMutableDictionary<NSString *, id> *gAppIconPathCache = nil; // App 图标文件路径 -> UIImage/NSNull
// v1.7.98：双击编辑图标——缓存某 App 在主题里的所有可用图标变体
static NSMutableDictionary<NSString *, NSArray<NSString *> *> *gAltIconCache = nil; // bundleID -> 图标路径数组
static NSCache      *gColorCache = nil;
static NSCache      *gImageCache = nil;
static NSUInteger    gReloadCount = 0;
static NSUInteger    gIconHits = 0;
static BOOL          gDiagHitWritten = NO;
static NSDictionary<NSString *, NSString *> *gUIGlobalIndex = nil;
static NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *gUIBundleIndex = nil;
static NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *gUIFoldersIndex = nil;
static NSDictionary<NSString *, NSString *> *gBundleNormMap = nil;
static NSDictionary<NSString *, NSString *> *gFolderNormMap = nil;
static NSMutableDictionary<NSString *, NSArray<NSString *> *> *gAppKeyCache = nil;
static NSString *gMainBid = nil;
static NSString *gMainExeNorm = nil;
static NSString *gMainDisplayNorm = nil;
static NSString *LKTAppNorm(NSString *s);
static void LKTClearThemeImageCaches(void);
static NSDictionary<NSString *, NSString *> *LKTFindBundleUIMap(NSString *bid);
static BOOL LKTAllowsNonAppleBundle(NSString *bid);
static NSDictionary<NSString *, NSString *> *gMaskIndex = nil;
static BOOL          gExtraHooksInstalled = NO;
static NSMutableArray<NSString *> *gHookedNames = nil;
static NSMutableArray<NSString *> *gTrace = nil;
static NSMutableArray<NSString *> *gShareIconTrace = nil; // v1.7.133：分享图标取图路径与调用栈诊断
static NSString *gShareClsDump = nil; // v1.7.137：分享面板相关运行类/方法转储（诊断）
static NSString *gShareVCChain = nil; // v1.7.138：分享面板出现时的界面呈现链（判断是否远程视图）
static BOOL          gShareTraceEnabled = NO; // v1.7.134：分享图标诊断在所有进程生效（不再仅限核心进程）
static __thread const char *tLKTCurrentHook = NULL; // v1.7.135：当前取图 hook 名（诊断用）
static __thread NSInteger tLKTCurrentFmt = -1;      // v1.7.135：当前取图 format（诊断用）
static NSMutableDictionary<NSString *, NSNumber *> *gExtBidCache = nil; // v1.7.134：扩展/插件 bundleID 判定缓存
static BOOL          gTraceFull = NO;
static BOOL          gTraceEnabled = NO;
static NSString     *gProcName = nil;
static NSString     *gDiagSbhDump = nil;
static NSString     *gDiagIVDump = nil;
static NSString     *gDiagClock = nil;
static NSString     *gDiagMaskFiles = nil;
static NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *gStats = nil;
static NSMutableArray<NSString *> *gUIMissNames = nil;
static NSMutableArray<NSString *> *gUIReqNames = nil;  // 记录系统实际请求过的图片名（含命中/未命中）
static NSMutableArray<NSString *> *gIconReqNames = nil; // 记录请求过的图标 bundleID（含命中/未命中）
static NSMutableArray<NSString *> *gUIPathNames = nil;  // 记录文件路径形式的系统图片请求（完整路径 + 判定）
static NSMutableDictionary<NSString *, NSNumber *> *gUIReqIndex = nil; // name -> index，O(1) 去重
static NSMutableSet<NSString *> *gUIPathSeen = nil;
static NSMutableSet<NSString *> *gUIMissSeen = nil;
static NSMutableSet<NSString *> *gIconReqSeen = nil;
static NSMutableArray<NSString *> *gResReqNames = nil; // NSBundle 图片/资源请求明细（诊断）
static NSMutableSet<NSString *> *gResReqSeen = nil;
static NSMutableArray<NSString *> *gPKKeyNames = nil;   // PKIconImageCache imageForKey: 的 key 记录（诊断）
static NSMutableSet<NSString *> *gPKKeySeen = nil;
static NSMutableArray<NSString *> *gSetTitleNames = nil; // PSTableCell setIcon: 的标题记录（诊断）
static NSMutableSet<NSString *> *gSetTitleSeen = nil;
static NSMutableDictionary<NSString *, id> *gPathCache = nil; // 系统路径 -> UIImage/NSNull，避免重复匹配与读盘
static NSMutableDictionary<NSString *, id> *gImageKeep = nil; // 强持有返回给系统的图像，绝不自动驱逐（防 UAF）
static NSMutableDictionary<NSString *, UIImage *> *gSetIconTitleCache = nil; // 设置行标题 -> 已缩放主题图标（缓存）
static NSMutableDictionary<NSString *, id> *gSettingsIconCache = nil; // v1.7.120：设置图标 key -> 主题原始 UIImage/NSNull（避免滚动时重复查索引）
static NSMutableDictionary<NSString *, id> *gPKIconResultCache = nil; // v1.7.120：PKIconImageCache 最终图缓存（避免滚动时重复缩放/读盘）
// v1.7.121：UI 资源名查找缓存（name -> 路径/NSNull），系统每次 systemImageNamed/imageNamed 不再重复拼候选名、扫描多层字典
static NSMutableDictionary<NSString *, id> *gUIPathLookupCache = nil;
// v1.7.121：App 图标查找结果缓存（bundleID -> UIImage/NSNull），未命中不再反复读盘/查 LSApplicationProxy
static NSMutableDictionary<NSString *, id> *gIconResultCache = nil;
// v1.7.121：预解析后的 UIColor 配色表（LKTColor 热路径只做一次字典查找）
static NSDictionary<NSString *, UIColor *> *gResolvedColors = nil;
// v1.7.121：进程类型缓存（热路径不再反复 rangeOfString / isEqualToString）
static BOOL          gIsSpringBoardProc = NO;
static BOOL          gInCallContextProc = NO;
static BOOL          gPureInCallProcCache = NO;
static BOOL          gSettingsIconHooksInited = NO;
static BOOL          gTableCellHooksInited = NO;
static BOOL          gCoreUIHooksInited = NO;
static BOOL          gPrefsVCHooksInited = NO;
static BOOL          gIconEditHooksInited = NO;
static BOOL          gClockIconHooksInited = NO; // v1.7.154：iOS 26 时钟图标专用 hook 是否已安装
static BOOL          gClockViewHooksInited = NO; // v1.7.155：时钟图标视图（SBHClockApplicationIconImageView）专用 hook 是否已安装
static BOOL          gBBSectionIconHooksInited = NO; // v1.7.81：通知图标（BBSectionIcon）hook 是否已安装
static BOOL          gNCIconHookInited = NO; // v1.7.83：通知图标 C 函数 NCIconImageForApplicationIdentifierWithFormat hook
static BOOL          gISIconHookInited = NO; // v1.7.84：IconServices / 实时活动图标 hook
static UIImage *(*gOrigNCIconFn)(NSString *bid, long long format, long long style) = NULL;
static BOOL          gExtraUIKitHooksInited = NO;
static BOOL          gEditControlHooksInited = NO;
static BOOL          gShareUIHooksInited = NO;
static BOOL          gShareHelperHooksInited = NO;  // v1.7.113：_UIActivityBundleHelper 分享面板 App 图标
static BOOL          gShareBundleHelperHooksInited = NO; // v1.7.133：_UIActivityBundleHelper 仅作原生字形作用域守卫
static BOOL          gSFUIActivityProviderHooksInited = NO; // v1.7.139：iOS 26 SharingUI.SFUIActivityImageProvider 动作行图标请求识别
static BOOL          gSearchPillHooksInited = NO;  // v1.7.115：搜索胶囊居中（仅 SpringBoard 安装）
static BOOL          gPrefsCrashGuardHooksInited = NO; // v1.7.115：Preferences controllerForSpecifier 闪退兜底
static BOOL          gPrefsListAnimGuardInited = NO; // v1.7.118：Preferences 列表 cell 变换屏蔽（防第三方列表动效歪斜）
static BOOL          gSeparatorHooksInited = NO; // v1.7.161：全局去分割线 hook 是否已安装
static BOOL          gShareActivityHooksInited = NO; // v1.7.97：UIActivity 分享面板图标 hook（独立组，所有进程安装）
static BOOL          gShareCfgHooksInited = NO;      // v1.7.97：_UIActivityBundleImageConfiguration hook
static BOOL          gAppProxyHooksInited = NO;      // v1.7.97：LSApplicationProxy 图标 hook
static BOOL          gAPWUtilHooksInited = NO;       // v1.7.97：APWUtil 分享面板/预测 App 图标 hook
static BOOL          gShareVCHooksInited = NO;       // v1.7.103：UIActivityViewController 分享面板出现时触发懒加载 hook 安装
static dispatch_source_t gShareHookTimer = NULL;     // v1.7.97：分享面板 hook 延迟安装定时器（所有进程）
static dispatch_source_t gShareBurstTimer = NULL;    // v1.7.103：分享面板显示期间的短时安装定时器
static volatile int  gPKEnterCount = 0;   // PKIconImageCache imageForKey: 进入次数（诊断 hook 是否生效）
static volatile int  gTCEnterCount = 0;   // PSTableCell setIcon: 进入次数
static volatile int  gTCNilCount = 0;     // setIcon 传入 nil 次数
static volatile int  gTCNoTextCount = 0;  // setIcon 取不到标题次数
static dispatch_source_t gHookInstallTimer = NULL;
static NSArray<NSString *> *gSortedBundleIDs = nil;
static dispatch_queue_t gDiagQueue = NULL;
static NSString *gPendingDiagText = nil;
static NSString *gPendingDiagPath = nil;
static BOOL gDiagScheduled = NO;
static BOOL gDiagForceSync = NO; // 报告/诊断被读取前强制同步写盘，避免读到启动时的旧快照
static NSString     *gDiagCuiInfo = nil;
static dispatch_source_t gDiagTimer = NULL;
static NSString *gDiagIndexDumpCache = nil; // v1.7.80：诊断用大段索引摘要缓存（配置重载时失效）
static BOOL          gCoreProc = NO;      // SpringBoard / Preferences / Spotlight（写诊断）
// v1.7.75：冷启动快路径与耗时统计（内置冷启动快照）
static BOOL          gAppDiagEnabled = NO;
static BOOL          gLKTLaunchCacheHit = NO;
static BOOL          gLKTDeferredBootLoad = NO; // v1.7.147：SpringBoard 无缓存时延迟后台构建，避免启动黑屏
static CFAbsoluteTime gLKTCtorStart = 0;
static double        gLKTCfgMs = 0;
static double        gLKTCtorMs = 0;
static __thread BOOL tLKTLoading = NO;    // 防止加载主题图片时递归进入图片 hook
// v1.7.32：图片/资源 hook 防重入标记。1.7.30 起 hook 里会先算主题图再调 %orig，
// 而 UIKit 各图片接口之间会互相调用；若两层 hook 同时命中主题图就会反复进入造成栈溢出
// （表现为点刷新桌面后 SpringBoard 启动即崩、黑屏、重启越狱直接进安全模式）。
// 进入 hook 时置位，期间嵌套触发的 hook 直接走 %orig，不再做主题替换/缩放。
static __thread BOOL tLKTInHook = NO;
// v1.7.133：分享面板「动作行」图标必须由系统从原生 App 图标提取单色字形。
// 若这条链路里 App 图标被换成主题整块方块，IconServices 会把整块当字形染成纯黑圆角块。
// 在动作图标出口 hook（_UIActivityBundleImageConfiguration/SUIHostActivityProxy/UIActivity
// 的 _activityImage 系列）执行期间置位，底层 App 图标 hook 见到它就放行系统原生图。
static __thread BOOL tLKTActionIconPath = NO;
// v1.7.49：UIKit 的 _UIAssetManager 在持有内部资源锁期间调用我们的 hook，此时若再调用
// [UIImage systemImageNamed:] 探测 SF Symbol 会递归抢占同一把锁触发 _os_unfair_lock_recursive_abort
// （SIGTRAP）。进入资源管理 hook 时置位该标记，禁止再回调 UIKit 探测。
static __thread BOOL tLKTAssetLockHeld = NO;
static NSMutableDictionary *gFitCache = nil;
static volatile BOOL gPanelBypass = NO;    // 设置面板显示期间暂停图片/资源/图标替换，面板自身资源完全走系统原逻辑
static char gProcCName[64] = "unknown";
static char gCrashSigPath[512] = "/var/jb/Library/LowKeyTheme/diag/crash_signals.txt";
static char gCrashExcPath[512] = "/var/jb/Library/LowKeyTheme/diag/crash_exception.txt";
// v1.7.39：App Extension（键盘扩展等）内存上限很低，打开剪贴板/收藏夹这类面板时
// 大量图片加载+缩放+永久缓存会迅速触发 Jetsam 被系统杀掉（表现为点键盘功能后注销）。
// 轻量进程里不再缩放/额外加载原图，并限制所有图片强引用缓存上限。
static BOOL gLightProcess = NO;
// v1.7.55：通话界面（InCallService 进程）按主题素材自然尺寸显示，
// 主题图比系统原图大时不再缩小，避免通话按钮图标偏小。
static BOOL gCallProcess = NO;
// v1.7.101：微信输入法（WeType）键盘扩展进程。该扩展的候选栏/工具栏图标是扩展自身 bundle
// 里的 icon_*.png，且与主题里某个「未适配 App」占位图标同名/同 bundle，被任何一层资源替换
// 命中都会让 5 个按钮全部变成同一张灰色占位图。这里对该进程彻底关闭主题 UI 资源替换，
// 保证微信输入法候选栏图标始终走系统/自身原生资源。
static BOOL gWeTypeExtProcess = NO;
static NSMutableArray<NSString *> *gKeepOrder = nil;

// 设置面板进入/离开时调用：暂停/恢复主题 hook 替换（由 LKTRootController 通过 dlsym 调用）
#ifdef __cplusplus
extern "C"
#endif
void LKTSetPanelBypass(int on) {
    gPanelBypass = (on != 0);
}

// 自动复位 tLKTInHook 的 RAII 守卫（任意 return 都会恢复）
struct LKTNoProbeGuard {
    BOOL old;
    LKTNoProbeGuard() : old(tLKTAssetLockHeld) { tLKTAssetLockHeld = YES; }
    ~LKTNoProbeGuard() { tLKTAssetLockHeld = old; }
};
struct LKTReentryGuard {
    BOOL active;
    LKTReentryGuard() : active(tLKTInHook ? NO : YES) {
        if (active) tLKTInHook = YES;
    }
    ~LKTReentryGuard() {
        if (active) tLKTInHook = NO;
    }
};
// v1.7.135：记录当前进入的是哪个取图 hook / format，供 THEME 诊断行标注来源
struct LKTHookTagGuard {
    const char *oldHook;
    NSInteger oldFmt;
    LKTHookTagGuard(const char *h, NSInteger f) : oldHook(tLKTCurrentHook), oldFmt(tLKTCurrentFmt) {
        tLKTCurrentHook = h;
        tLKTCurrentFmt = f;
    }
    ~LKTHookTagGuard() { tLKTCurrentHook = oldHook; tLKTCurrentFmt = oldFmt; }
};
// v1.7.133：动作图标出口 hook 执行期间置位，令底层 App 图标 hook 放行原生。
struct LKTActionIconPathGuard {
    BOOL old;
    LKTActionIconPathGuard() : old(tLKTActionIconPath) { tLKTActionIconPath = YES; }
    ~LKTActionIconPathGuard() { tLKTActionIconPath = old; }
};

// v1.7.132：撤销 v1.7.131 的“调用栈含分享帧就放行”判断（v1.7.133 起改用精确栈标记+原生图特征区分）。
// 顶部应用行（微信/TrollStore 等）也在分享面板内取图标，调用栈同样含 ShareSheet/ShareUI/UIActivity，
// 按栈放行会把顶部横排的主题图标一起退回原生（v1.7.131 的回归）。动作行模板图标改用 format 区分：
// format >= 8（动作单色字形为 format=10）才放行原生，顶部应用行的常规 App 图标 format 保持主题替换。

// 崩溃落盘：信号崩溃写入 diag/crash_signals.txt，未捕获 NSException 写入 diag/crash_exception.txt
static void LKTCrashSignalHandler(int sig) {
    // v1.7.32：记录崩溃标记，下一次 SpringBoard 启动先跳过全部 hook 保证能进桌面，
    // 避免持续崩溃导致黑屏/安全模式。v1.7.39：仅 SpringBoard 写标记，扩展崩溃不触发安全启动。
    if (strcmp(gProcCName, "SpringBoard") == 0) {
        int pfd = open("/var/jb/Library/LowKeyTheme/panic.flag",
                       O_WRONLY | O_CREAT | O_TRUNC, 0644);
        if (pfd >= 0) {
            char pb[96];
            int pn = snprintf(pb, sizeof(pb), "signal=%d proc=%s pid=%d\n", sig, gProcCName, (int)getpid());
            if (pn > 0) (void)write(pfd, pb, (size_t)pn);
            close(pfd);
        }
    }
    int fd = open(gCrashSigPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        char buf[160];
        int n = snprintf(buf, sizeof(buf), "\n=== signal=%d proc=%s pid=%d ===\n",
                         sig, gProcCName, (int)getpid());
        if (n > 0) (void)write(fd, buf, (size_t)n);
        void *frames[48];
        int cnt = backtrace(frames, 48);
        if (cnt > 0) backtrace_symbols_fd(frames, cnt, fd);
        close(fd);
    }
    signal(sig, SIG_DFL);
    raise(sig);
}

static void LKTCrashExceptionHandler(NSException *e) {
    @autoreleasepool {
        if (strcmp(gProcCName, "SpringBoard") == 0) {
            int pfd = open("/var/jb/Library/LowKeyTheme/panic.flag",
                           O_WRONLY | O_CREAT | O_TRUNC, 0644);
            if (pfd >= 0) {
                char pb[96];
                int pn = snprintf(pb, sizeof(pb), "exception proc=%s pid=%d\n", gProcCName, (int)getpid());
                if (pn > 0) (void)write(pfd, pb, (size_t)pn);
                close(pfd);
            }
        }
        NSMutableString *s = [NSMutableString string];
        [s appendFormat:@"\n=== exception proc=%s pid=%d ===\nname=%@\nreason=%@\n",
         gProcCName, (int)getpid(), e.name, e.reason];
        for (NSString *l in e.callStackSymbols) [s appendFormat:@"%@\n", l];
        NSString *p = [NSString stringWithUTF8String:gCrashExcPath];
        NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
        if (!d) return;
        int fd = open(p.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (fd >= 0) {
            (void)write(fd, d.bytes, d.length);
            close(fd);
        }
    }
}
static NSMutableDictionary *gCGKeep = nil; // 持有已替换给系统的 CGImage，避免生命周期问题

// 私有类 CUINamedImage 的属性名（运行时用 respondsToSelector 保护）
@interface NSObject (LKTPrivateNamedImage)
- (NSString *)imageName;
- (NSString *)name;
- (NSString *)renditionName;
- (id)key;
- (id)renditionKey;
@end

static void LKTWriteDiag(void);
static void LKTInstallSettingsHooks(void);
static void LKTInstallSeparatorHooks(void);
static void LKTRefreshSeparatorsAfterToggle(BOOL enabled);
static BOOL LKTThemeHasIconForBundle(NSString *bundleID);
static NSString *LKTClockDiag(void);
static NSUInteger LKTUICount(void);

// 记录系统请求过、但主题里没匹配到的图片名（用于下一次诊断定位 UI 主题为何不生效）
static void LKTNoteUIMiss(NSString *name, NSString *bid) {
    if (!gDiagEnabled || !gEnabled || ![name isKindOfClass:[NSString class]] || name.length == 0) return;
    @synchronized(gStats) {
        if (!gUIMissNames) { gUIMissNames = [NSMutableArray array]; gUIMissSeen = [NSMutableSet set]; }
        if (gUIMissNames.count >= 80) return;
        NSString *s = (bid.length > 0) ? [NSString stringWithFormat:@"%@|%@", name, bid] : name;
        if ([gUIMissSeen containsObject:s]) return;
        [gUIMissSeen addObject:s];
        [gUIMissNames addObject:s];
    }
}

// 记录请求过的图标 bundleID（诊断用）
static void LKTNoteIconReq(NSString *bid, BOOL hit) {
    if (!gDiagEnabled) return;
    if (![bid isKindOfClass:[NSString class]] || bid.length == 0) bid = @"(nil)";
    if (bid.length > 60) bid = [bid substringToIndex:60];
    @synchronized(gStats) {
        if (!gIconReqNames) { gIconReqNames = [NSMutableArray array]; gIconReqSeen = [NSMutableSet set]; }
        if (gIconReqNames.count >= 120) return;
        if ([gIconReqSeen containsObject:bid]) return;
        [gIconReqSeen addObject:bid];
        [gIconReqNames addObject:[NSString stringWithFormat:@"%@=%@", hit ? @"H" : @"M", bid]];
    }
}

// 记录文件路径形式（imageWithContentsOfFile:/imageAtPath:）的请求及判定
static void LKTNoteUIPath(NSString *path, BOOL hit, NSString *bid) {
    if (!gDiagEnabled || !gEnabled) return;
    if (![path isKindOfClass:[NSString class]] || path.length == 0) return;
    NSString *p = path;
    if (p.length > 180) p = [p substringFromIndex:p.length - 180];
    NSString *shortBid = (bid.length ? bid : @"-");
    @synchronized(gStats) {
        if (!gUIPathNames) { gUIPathNames = [NSMutableArray array]; gUIPathSeen = [NSMutableSet set]; }
        if (gUIPathNames.count >= 150) return;
        NSString *entry = [NSString stringWithFormat:@"%@|%@|%@", hit ? @"H" : @"M", shortBid, p];
        if ([gUIPathSeen containsObject:entry]) return;
        [gUIPathSeen addObject:entry];
        [gUIPathNames addObject:entry];
    }
}

// 记录 NSBundle 资源请求明细（含 bundle、资源名、扩展名、命中）
static void LKTNoteResReq(NSString *tag, NSString *bid, NSString *name, NSString *ext, BOOL hit) {
    if (!gDiagEnabled || !gEnabled) return;
    NSString *b = [bid isKindOfClass:[NSString class]] && bid.length ? bid.lowercaseString : @"-";
    NSString *n = [name isKindOfClass:[NSString class]] ? name : @"(nil)";
    NSString *e = [ext isKindOfClass:[NSString class]] ? ext : @"";
    if (b.length > 50) b = [b substringToIndex:50];
    if (n.length > 60) n = [n substringToIndex:60];
    NSString *base = [NSString stringWithFormat:@"%@|%@|%@", b, n, e];
    @synchronized(gStats) {
        if (!gResReqNames) { gResReqNames = [NSMutableArray array]; gResReqSeen = [NSMutableSet set]; }
        if (gResReqNames.count >= 160) return;
        NSString *entry = [NSString stringWithFormat:@"%@:%@=%@", tag, base, hit ? @"H" : @"M"];
        NSString *seenKey = [tag stringByAppendingString:base];
        if ([gResReqSeen containsObject:seenKey]) return;
        [gResReqSeen addObject:seenKey];
        [gResReqNames addObject:entry];
    }
}

// 记录 PKIconImageCache imageForKey: 的 key（设置主列表图标入口诊断）
static void LKTNotePKKey(NSString *key, BOOL hit) {
    if (!gDiagEnabled || !gEnabled) return;
    if (![key isKindOfClass:[NSString class]] || key.length == 0) key = @"(nil)";
    if (key.length > 80) key = [key substringToIndex:80];
    @synchronized(gStats) {
        if (!gPKKeyNames) { gPKKeyNames = [NSMutableArray array]; gPKKeySeen = [NSMutableSet set]; }
        if (gPKKeyNames.count >= 160) return;
        NSString *k = [NSString stringWithFormat:@"%@|%@", hit ? @"H" : @"M", key];
        if ([gPKKeySeen containsObject:k]) return;
        [gPKKeySeen addObject:k];
        [gPKKeyNames addObject:k];
    }
}

// 记录 PSTableCell setIcon: 的标题文本（设置列表行图标匹配依据）
static void LKTNoteSetTitle(NSString *title, BOOL hit) {
    if (!gDiagEnabled || !gEnabled) return;
    if (![title isKindOfClass:[NSString class]] || title.length == 0) return;
    if (title.length > 60) title = [title substringToIndex:60];
    @synchronized(gStats) {
        if (!gSetTitleNames) { gSetTitleNames = [NSMutableArray array]; gSetTitleSeen = [NSMutableSet set]; }
        if (gSetTitleNames.count >= 120) return;
        NSString *k = [NSString stringWithFormat:@"%@|%@", hit ? @"H" : @"M", title];
        if ([gSetTitleSeen containsObject:k]) return;
        [gSetTitleSeen addObject:k];
        [gSetTitleNames addObject:k];
    }
}

// 记录系统实际请求过的图片名（按名字去重，最多 300 条），O(1) 去重，避免高频图片请求时线性扫描拖死主线程
static void LKTNoteUIReq(NSString *tag, NSString *name, BOOL hit) {
    if (!gDiagEnabled || !gEnabled || ![name isKindOfClass:[NSString class]] || name.length == 0) return;
    if (name.length > 80) name = [name substringToIndex:80];
    NSString *base = [NSString stringWithFormat:@"%@:%@", tag, name];
    @synchronized(gStats) {
        if (!gUIReqNames) { gUIReqNames = [NSMutableArray array]; gUIReqIndex = [NSMutableDictionary dictionary]; }
        NSNumber *idx = gUIReqIndex[base];
        if (idx) {
            if (hit) {
                NSUInteger i = idx.unsignedIntegerValue;
                if (i < gUIReqNames.count && [gUIReqNames[i] hasSuffix:@"=M"]) {
                    gUIReqNames[i] = [base stringByAppendingString:@"=H"];
                }
            }
            return;
        }
        if (gUIReqNames.count >= 520) return;
        gUIReqIndex[base] = @(gUIReqNames.count);
        [gUIReqNames addObject:[NSString stringWithFormat:@"%@=%@", base, hit ? @"H" : @"M"]];
    }
}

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

// ---------- App 沙盒兼容：容器镜像 / 配置回退 ----------
// iOS 沙盒 App（微信、照片、电话、文件、ShareUI 等）里 cfprefsd 可能拒绝跨域读取
// com.yg.lowkeytheme，直接访问 /var/jb 也可能被沙盒拦截。为此：
//  - 面板每次写偏好都会同步一份 /var/jb/Library/LowKeyTheme/current.plist；
//  - SpringBoard 收到 App 的镜像请求后，把当前主题 UI 资源镜像到该 App 自己的容器
//    Library/Caches/LowKeyTheme/ 下（App 读自己容器永远允许）；
//  - 配置读取依次尝试 CFPreferences → 自身容器镜像 config.plist → current.plist / prefs 文件。
static NSString *LKTAppContainerRoot(void) {
    static NSString *root = nil;
    static BOOL once = NO;
    if (!once) {
        once = YES;
        @try {
            NSString *home = NSHomeDirectory();
            if (home.length > 0 &&
                ([home rangeOfString:@"/Containers/Data/Application/"].location != NSNotFound ||
                 [home rangeOfString:@"/Containers/Data/PluginKitPlugin/"].location != NSNotFound)) {
                root = [home copy];
            }
        } @catch (NSException *e) { (void)e; }
    }
    return root;
}

static NSString *LKTMirrorBaseDir(void) {
    NSString *c = LKTAppContainerRoot();
    return c.length ? [c stringByAppendingPathComponent:@"Library/Caches/LowKeyTheme"] : nil;
}

static id LKTReadPListValueAtPath(NSString *path, NSString *key) {
    if (path.length == 0 || key.length == 0) return nil;
    @try {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:path];
        if ([d isKindOfClass:[NSDictionary class]]) return d[key];
    } @catch (NSException *e) { (void)e; }
    return nil;
}

static id LKTRawPrefValueFromFiles(CFStringRef key) {
    NSString *ks = (__bridge NSString *)key;
    // 1) 自身容器镜像配置（由 SpringBoard 写入，沙盒内一定可读）
    NSString *mirror = LKTMirrorBaseDir();
    if (mirror.length) {
        id m = LKTReadPListValueAtPath([mirror stringByAppendingPathComponent:@"config.plist"], ks);
        if (m != nil) return m;
    }
    // 2) 全局总结文件 / prefs 文件直接读取（沙盒中 cfprefsd 可能拒绝）
    for (NSString *p in @[@"/var/jb/Library/LowKeyTheme/current.plist",
                          @"/var/jb/var/mobile/Library/Preferences/com.yg.lowkeytheme.plist",
                          @"/var/mobile/Library/Preferences/com.yg.lowkeytheme.plist"]) {
        id val = LKTReadPListValueAtPath(p, ks);
        if (val != nil) return val;
    }
    return nil;
}

static id LKTSummaryPrefValue(CFStringRef key) {
    NSString *ks = (__bridge NSString *)key;
    // current.plist 只保存这几个随面板操作同步写入的权威字段
    if (![ks isEqualToString:@"Enabled"] && ![ks isEqualToString:@"LKTThemes"] &&
        ![ks isEqualToString:@"LKTTheme"] && ![ks isEqualToString:@"Diagnostics"] &&
        ![ks isEqualToString:@"RemoveSeparators"]) return nil;
    return LKTReadPListValueAtPath(@"/var/jb/Library/LowKeyTheme/current.plist", ks);
}

static id LKTRawPrefValue(CFStringRef key) {
    // v1.7.121：进程冷启动（含重启/注销后 SpringBoard 首次加载）优先读面板每次写入的 current.plist。
    // 重启后 cfprefsd 可能还没预热或缓存了旧值（Enabled=NO/空主题列表），会导致本次启动主题不生效，
    // 必须手动再点“重启桌面”才恢复。current.plist 是同步落盘的权威快照，优先它可避免读到旧偏好。
    if (gCoreProc) {
        id sv = LKTSummaryPrefValue(key);
        if (sv != nil) return sv;
    }
    // 沙盒 App（微信/电话/照片/文件等）里 cfprefsd 经常拒绝读取别的域，
    // 因此非核心进程先读文件（容器镜像 -> current.plist -> prefs plist），
    // 核心进程（SpringBoard/Preferences）仍以 CFPreferences 为准。
    if (!gCoreProc) {
        id fv = LKTRawPrefValueFromFiles(key);
        if (fv != nil) return fv;
    }
    CFTypeRef v = CFPreferencesCopyAppValue(key, LKT_PREFS_ID);
    if (v) return CFBridgingRelease(v);
    if (gCoreProc) return LKTRawPrefValueFromFiles(key);
    return nil;
}

// ---------- 配置读取 ----------
static NSString *LKTReadString(CFStringRef key) {
    id v = LKTRawPrefValue(key);
    if ([v isKindOfClass:[NSString class]]) return [(NSString *)v copy];
    return nil;
}

// PSSwitchCell 存的是 CFBoolean / NSNumber，兼容字符串形式的 1/0/true
static BOOL LKTReadBool(CFStringRef key) {
    id v = LKTRawPrefValue(key);
    if (!v) return NO;
    if ([v isKindOfClass:[NSNumber class]] || [v isKindOfClass:[NSString class]]) return [v boolValue];
    return NO;
}

static NSArray<NSString *> *LKTReadStringArray(CFStringRef key) {
    id v = LKTRawPrefValue(key);
    if (![v isKindOfClass:[NSArray class]]) return @[];
    NSMutableArray<NSString *> *items = [NSMutableArray array];
    for (id item in (NSArray *)v) {
        if ([item isKindOfClass:[NSString class]] && ((NSString *)item).length > 0) [items addObject:item];
    }
    return [items copy];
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
        if ([fm fileExistsAtPath:dir isDirectory:&isDir] && isDir && ![dirs containsObject:dir]) [dirs addObject:dir];
    }
    NSString *mb = LKTMirrorBaseDir();
    if (mb.length) {
        NSString *md = [mb stringByAppendingPathComponent:@"Themes"];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:md isDirectory:&isDir] && isDir) {
            // v1.7.74：沙盒 App 始终优先使用自己容器内的镜像主题（一定可读、且与预热的索引缓存路径一致）
            if (!gCoreProc) [dirs insertObject:md atIndex:0];
            else [dirs addObject:md];
        }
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
        @synchronized(gStats) {
            if (!gTrace) gTrace = [NSMutableArray array];
            if (gTrace.count < 80) [gTrace addObject:line];
            if (gTrace.count >= 80) gTraceFull = YES;
        }
        // v1.7.107：热路径不再同步写盘（原实现每次图标查询都整份重写 diag 文件，
        // 开启诊断时会把 SpringBoard 主线程拖慢数秒，导致 AppTools 等插件的联网激活校验超时）。
    }
}

// v1.7.133：分享面板图标取图路径诊断 + 顶部应用行/动作行区分。
// 1.7.131 证明动作行单色字形由系统从原生 App 图标生成（返回主题整块图会被模板染黑）；
// 但顶部应用行（微信/TrollStore 等）同样走 App 图标接口，按 format 或宽泛分享栈都会把它
// 一起放行成原生。这里改为：format>=8 时先取 %orig 原生图，依次按
// 1) 调用栈顶部应用行标记 2) 动作行标记 3) 原生图是否小尺寸/template 字形
// 判断：只有像「动作单色字形」才放行原生，其余继续走主题替换；同时把每次判定与调用栈
// 写入诊断（icontrace），下一份诊断可确认两行各自的实际栈。
static void LKTWriteAppDiag(NSString *tag);
static BOOL LKTIsExtensionBundleID(NSString *bid);
static NSString *LKTISIconBundleIdentifier(id icon);
static UIImage *LKTThemedIconForBid(NSString *bid);
static UIImage *LKTClockComponentImage(NSString *name);
static BOOL LKTFrameHasAny(NSString *s, NSArray<NSString *> *keys) {
    if (s.length == 0) return NO;
    for (NSString *k in keys) {
        if (k.length && [s rangeOfString:k].location != NSNotFound) return YES;
    }
    return NO;
}
static NSString *LKTShortStackFrame(NSString *s) {
    @try {
        NSRange r = [s rangeOfString:@"0x"];
        NSUInteger p = (r.location == NSNotFound) ? 0 : r.location + r.length;
        while (p < s.length) {
            unichar c = [s characterAtIndex:p];
            if (c == ' ' || c == '\t') break;
            p++;
        }
        while (p < s.length) {
            unichar c = [s characterAtIndex:p];
            if (c != ' ' && c != '\t') break;
            p++;
        }
        if (p >= s.length) return @"?";
        NSUInteger end = p;
        while (end < s.length && end - p < 78 && [s characterAtIndex:end] != '\n') end++;
        return [s substringWithRange:NSMakeRange(p, end - p)];
    } @catch (NSException *e) { return @"?"; }
}
static void LKTShareIconTraceAdd(NSString *line) {
    if (!gShareTraceEnabled || line.length == 0) return;
    if (line.length > 900) line = [line substringToIndex:900];
    @synchronized(gStats) {
        if (!gShareIconTrace) gShareIconTrace = [NSMutableArray array];
        if (gShareIconTrace.count >= 120) [gShareIconTrace removeObjectsInRange:NSMakeRange(0, 40)];
        [gShareIconTrace addObject:line];
    }
    if (!gCoreProc) {
        static int sWrites = 0;
        if (sWrites < 20) { sWrites++; LKTWriteAppDiag(@"icontrace"); }
    }
}
// v1.7.135：每次进入取图 hook 都记录（不再只记 format>=8）；去重后最多 80 条。
// 1.7.134 报告里零 icontrace，是因为分享流程实际走 format=0 的取图调用，
// 而旧埋点只记 format>=8 的路径，导致完全看不到顶部行/动作行的真实调用。
static NSString *LKTShareTraceTS(void) {
    time_t now = time(NULL);
    struct tm tmv;
    localtime_r(&now, &tmv);
    return [NSString stringWithFormat:@"%02d:%02d:%02d", tmv.tm_hour, tmv.tm_min, tmv.tm_sec];
}
// v1.7.137：ISBundleIdentifierIcon（进程内 IconServices）路径此前完全没有埋点。
// 1.7.136 报告显示分享时只有 LSDocumentProxy 的 resProxy 调用，UIImage/LSApplicationProxy
// 等 hook 全部未触发，说明顶部行/动作行图标是在 App 进程内经 IconServices 的 ISIcon 路径取图。
// 这里记录 bundleID + 描述器全部可读字段，用于区分「顶部应用行彩色图标」与「动作行模板字形」。
static NSString *LKTISDescriptorSummary(id desc) {
    if (!desc) return @"nil";
    NSMutableString *s = [NSMutableString stringWithFormat:@"%@", NSStringFromClass([desc class])];
    @try {
        SEL szSel = NSSelectorFromString(@"size");
        if ([desc respondsToSelector:szSel]) {
            CGSize sz = ((CGSize (*)(id, SEL))objc_msgSend)(desc, szSel);
            [s appendFormat:@" sz=%.1fx%.1f", sz.width, sz.height];
        }
        SEL scSel = NSSelectorFromString(@"scale");
        if ([desc respondsToSelector:scSel]) {
            double sc = ((double (*)(id, SEL))objc_msgSend)(desc, scSel);
            if (sc > 0.01) [s appendFormat:@" sc=%.2f", sc];
        }
        for (NSString *k in @[@"variant", @"appearance", @"tintColor", @"drawBorder", @"shape",
                              @"languageIdentifier", @"tintColorConfig", @"background", @"foreground",
                              @"iconFormat", @"format", @"style", @"mask", @"isTemplate", @"template"]) {
            @try {
                SEL ks = NSSelectorFromString(k);
                if (![desc respondsToSelector:ks]) continue;
                id v = ((id (*)(id, SEL))objc_msgSend)(desc, ks);
                if (!v) continue;
                NSString *vs = [v isKindOfClass:[NSString class]] ? (NSString *)v : [NSString stringWithFormat:@"%@", v];
                if (vs.length > 56) vs = [vs substringToIndex:56];
                [s appendFormat:@" %@=%@", k, vs];
            } @catch (NSException *e) { (void)e; }
        }
        // ivar 反射：私有描述器字段（_variant/_tintColor/_appearance 等）不在公开属性里
        unsigned int ic = 0;
        Ivar *ivars = class_copyIvarList([desc class], &ic);
        for (unsigned int i = 0; i < ic && i < 18; i++) {
            const char *nm = ivar_getName(ivars[i]);
            const char *enc = ivar_getTypeEncoding(ivars[i]);
            if (!nm || !enc || enc[0] != '@') continue;
            NSString *n = [NSString stringWithUTF8String:nm];
            if (n.length == 0 || [s rangeOfString:n].location != NSNotFound) continue;
            id v = object_getIvar(desc, ivars[i]);
            if (!v) continue;
            NSString *vs = [v isKindOfClass:[NSString class]] ? (NSString *)v : [NSString stringWithFormat:@"%@", v];
            if (vs.length > 44) vs = [vs substringToIndex:44];
            [s appendFormat:@" %@=%@", n, vs];
        }
        if (ivars) free(ivars);
        NSString *d = [desc description];
        if (d.length > 0) {
            d = [[d componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]
                 componentsJoinedByString:@" "];
            if (d.length > 170) d = [d substringToIndex:170];
            [s appendFormat:@" d=%@", d];
        }
    } @catch (NSException *e) { (void)e; }
    return s.length > 520 ? [s substringToIndex:520] : s;
}
static void LKTISIconTrace(NSString *hook, id iconObj, id desc) {
    if (!gShareTraceEnabled || gCoreProc || hook.length == 0) return;
    NSString *bid = LKTISIconBundleIdentifier(iconObj);
    NSString *ds = LKTISDescriptorSummary(desc);
    NSString *key = [NSString stringWithFormat:@"I|%@|%@|%@", hook, bid ?: @"-", ds];
    static NSMutableSet<NSString *> *sSeenI = nil;
    @synchronized(gStats) {
        if (!sSeenI) sSeenI = [NSMutableSet set];
        if ([sSeenI containsObject:key]) return;
        if (sSeenI.count > 400) [sSeenI removeAllObjects];
        [sSeenI addObject:key];
    }
    LKTShareIconTraceAdd([NSString stringWithFormat:@"%@ ISICON %@ bid=%@ ext=%d desc=%@ proc=%@",
                          LKTShareTraceTS(), hook, bid ?: @"-",
                          LKTIsExtensionBundleID(bid) ? 1 : 0, ds, gProcName ?: @"-"]);
}
static void LKTShareIconCallTrace(NSString *hook, NSInteger format, NSString *bid) {
    if (!gShareTraceEnabled || hook.length == 0) return;
    BOOL ext = LKTIsExtensionBundleID(bid);
    NSString *key = [NSString stringWithFormat:@"C|%@|%ld|%@|%d|%d", hook, (long)format,
                     bid ?: @"-", ext ? 1 : 0, tLKTInHook ? 1 : 0];
    static NSMutableSet<NSString *> *sSeen = nil;
    @synchronized(gStats) {
        if (!sSeen) sSeen = [NSMutableSet set];
        if ([sSeen containsObject:key]) return;
        if (sSeen.count > 400) [sSeen removeAllObjects];
        [sSeen addObject:key];
    }
    LKTShareIconTraceAdd([NSString stringWithFormat:@"%@ CALL %@ fmt=%ld bid=%@ ext=%d inHook=%d proc=%@",
                          LKTShareTraceTS(), hook, (long)format, bid ?: @"-", ext ? 1 : 0,
                          tLKTInHook ? 1 : 0, gProcName ?: @"-"]);
}
static void LKTShareThemeTrace(NSString *bid) {
    if (!gShareTraceEnabled || bid.length == 0) return;
    // v1.7.136：只记录经由取图 hook 命中的主题图标；桌面/设置批量加载的 via=? 噪音会挤爆 120 条预算
    if (!tLKTCurrentHook) return;
    NSString *hookName = [NSString stringWithUTF8String:tLKTCurrentHook];
    NSString *key = [NSString stringWithFormat:@"T|%@|%@|%ld", bid, hookName, (long)tLKTCurrentFmt];
    static NSMutableSet<NSString *> *sSeenT = nil;
    @synchronized(gStats) {
        if (!sSeenT) sSeenT = [NSMutableSet set];
        if ([sSeenT containsObject:key]) return;
        if (sSeenT.count > 400) [sSeenT removeAllObjects];
        [sSeenT addObject:key];
    }
    LKTShareIconTraceAdd([NSString stringWithFormat:@"%@ THEME bid=%@ via=%@ fmt=%ld proc=%@",
                          LKTShareTraceTS(), bid, hookName, (long)tLKTCurrentFmt, gProcName ?: @"-"]);
}
static void LKTShareExtSkipTrace(NSString *bid) {
    if (!gShareTraceEnabled || bid.length == 0) return;
    NSString *key = [NSString stringWithFormat:@"E|%@", bid];
    static NSMutableSet<NSString *> *sSeenE = nil;
    @synchronized(gStats) {
        if (!sSeenE) sSeenE = [NSMutableSet set];
        if ([sSeenE containsObject:key]) return;
        if (sSeenE.count > 200) [sSeenE removeAllObjects];
        [sSeenE addObject:key];
    }
    LKTShareIconTraceAdd([NSString stringWithFormat:@"%@ EXTSKIP ident=%@ via=%@ fmt=%ld proc=%@",
                          LKTShareTraceTS(), bid, (tLKTCurrentHook ? [NSString stringWithUTF8String:tLKTCurrentHook] : @"?"), (long)tLKTCurrentFmt, gProcName ?: @"-"]);
}
static void LKTShareGuardTrace(NSString *hook, NSInteger format, NSString *bid, BOOL actionPath) {
    if (format < 8 || !gShareTraceEnabled) return;
    NSString *line = [NSString stringWithFormat:@"%@ fmt=%ld bid=%@ by=1 why=guard(%@)",
                      hook ?: @"?", (long)format, bid ?: @"-", actionPath ? @"action" : @"inHook"];
    LKTShareIconTraceAdd(line);
}
static BOOL LKTShareBigFormatShouldBypass(UIImage *orig, NSInteger format, NSString *hook, NSString *bid) {
    NSArray<NSString *> *syms = nil;
    @try { syms = [NSThread callStackSymbols]; } @catch (NSException *e) { syms = nil; }
    BOOL topHint = NO, actionHint = NO;
    NSMutableArray<NSString *> *frames = [NSMutableArray array];
    static NSArray<NSString *> *topKeys = nil;
    static NSArray<NSString *> *actionKeys = nil;
    static dispatch_once_t sOnce;
    dispatch_once(&sOnce, ^{
        topKeys = @[@"_activityImageForApplication", @"APWUtil", @"ApplicationExtensionDiscovery",
                    @"SuggestedApp", @"AppSuggestion", @"AppPrediction",
                    @"Proactive", @"ATX", @"ShareSheetApp", @"AppIconRow", @"appRow"];
        actionKeys = @[@"_UIActivityBundleHelper", @"UIActivityBundleImageConfiguration",
                       @"ApplicationExtensionActivity", @"ExtensionActivity", @"BundleHelper",
                       @"imageForApplicationIconFormat", @"fetchedImage", @"_activityImage",
                       @"_activitySettingsImage", @"activityImageForAction", @"ActionRepresentation"];
    });
    NSUInteger n = syms.count;
    NSUInteger added = 0;
    for (NSUInteger i = 0; i < n; i++) {
        NSString *s = syms[i];
        if ([s rangeOfString:@"LowKeyTheme"].location != NSNotFound) continue;
        if ([s rangeOfString:@"LKTShareBigFormatShouldBypass"].location != NSNotFound) continue;
        if ([s rangeOfString:@"LKTShareIconTraceAdd"].location != NSNotFound) continue;
        if ([s rangeOfString:@"callStackSymbols"].location != NSNotFound) continue;
        BOOL isTop = LKTFrameHasAny(s, topKeys);
        if (isTop) topHint = YES;
        else if (LKTFrameHasAny(s, actionKeys)) actionHint = YES;
        if (added < 10) { [frames addObject:LKTShortStackFrame(s)]; added++; }
    }
    BOOL tmpl = NO, small = NO;
    @try {
        if (orig) {
            tmpl = (orig.renderingMode == UIImageRenderingModeAlwaysTemplate);
            CGFloat w = orig.size.width, h = orig.size.height;
            small = (w > 0.5 && h > 0.5 && w < 44.0 && h < 44.0);
        }
    } @catch (NSException *e) { (void)e; }
    BOOL bypass = YES;
    NSString *why = @"defaultNative";
    // v1.7.134：扩展/插件 bundleID 已在外层直接放行原生，不再走这里；
    // 走到这里的都是宿主 App 自身（顶部应用行等）。原生图为小尺寸/模板字形或调用栈明确命中
    // 动作行时仍放行原生；其余大尺寸常规 App 图标（format>=8）改回主题图标，恢复顶部应用行。
    if (actionHint && !topHint) { bypass = YES; why = @"actionHintNative"; }
    else if (tmpl) { bypass = YES; why = @"origTemplate"; }
    else if (small) { bypass = YES; why = @"origSmall"; }
    else { bypass = NO; why = topHint ? @"topHintTheme" : @"mainAppTheme"; }
    NSString *line = [NSString stringWithFormat:@"%@ fmt=%ld bid=%@ by=%d why=%@ sz=%.0fx%.0f tm=%d th=%d ah=%d F=%@",
                      hook ?: @"?", (long)format, bid ?: @"-", bypass ? 1 : 0, why,
                      orig ? orig.size.width : 0.0, orig ? orig.size.height : 0.0,
                      tmpl ? 1 : 0, topHint ? 1 : 0, actionHint ? 1 : 0,
                      [frames componentsJoinedByString:@">"]];
    LKTShareIconTraceAdd(line);
    return bypass;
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
        Class cui = NSClassFromString(@"CUINamedImage");
        SEL cuiSel = NSSelectorFromString(@"UIImageWithAsset:configuration:flippedHorizontally:optionalVectorImage:");
        gDiagCuiInfo = [NSString stringWithFormat:@"class=%d method=%d imageNameSel=%d",
                        cui != NULL ? 1 : 0,
                        (cui && class_getInstanceMethod(cui, cuiSel) != NULL) ? 1 : 0,
                        (cui && class_getInstanceMethod(cui, NSSelectorFromString(@"imageName")) != NULL) ? 1 : 0];
    }
}

static NSString *LKTClockDiag(void) {
    @autoreleasepool {
        NSMutableArray<NSString *> *parts = [NSMutableArray array];
        NSArray<NSString *> *classNames = @[@"SBClockApplicationIcon", @"SBClockApplicationIconImageView",
                                            @"SBHClockApplicationIcon", @"SBHClockApplicationIconImageView",
                                            @"SBLiveIconImageView", @"SBClockIconView",
                                            @"SBClockIconImageView", @"SBCalendarApplicationIcon"];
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
        Class sih = NSClassFromString(@"SBIcon");
        BOOL ios26API = (sih && class_getInstanceMethod(sih, NSSelectorFromString(@"iconImageWithInfo:traitCollection:context:options:")) != NULL);
        Class leafCls = NSClassFromString(@"SBLeafIcon");
        BOOL leafAPI = (leafCls && class_getInstanceMethod(leafCls, NSSelectorFromString(@"makeIconImageWithInfo:traitCollection:context:options:")) != NULL);
        Class cacheCls = NSClassFromString(@"SBHIconImageCache");
        BOOL cacheOpts = (cacheCls && class_getInstanceMethod(cacheCls, NSSelectorFromString(@"imageForIcon:options:")) != NULL);
        UIImage *clockImg = nil;
        @try { clockImg = LKTThemedIconForBid(@"com.apple.mobiletimer"); } @catch (NSException *e) { clockImg = nil; }
        UIImage *clkBg = LKTClockComponentImage(@"ClockIconBackgroundSquare");
        UIImage *clkHour = LKTClockComponentImage(@"ClockIconHourHand");
        UIImage *clkMin = LKTClockComponentImage(@"ClockIconMinuteHand");
        UIImage *clkSec = LKTClockComponentImage(@"ClockIconSecondHand");
        int szbg = (int)llround(clkBg.size.width), szbgh = (int)llround(clkBg.size.height);
        int szhh = (int)llround(clkHour.size.width), szh2 = (int)llround(clkHour.size.height);
        int szmm = (int)llround(clkMin.size.width), szm2 = (int)llround(clkMin.size.height);
        int szss = (int)llround(clkSec.size.width), szs2 = (int)llround(clkSec.size.height);
        [parts addObject:[NSString stringWithFormat:@"ios26ClockAPI=%d leafAPI=%d cacheOpts=%d clockHooks=%d clockViewHooks=%d clockImg=%lu clkComp=%d%d%d%d clkSz=%dx%d,%dx%d,%dx%d,%dx%d",
                          ios26API ? 1 : 0, leafAPI ? 1 : 0, cacheOpts ? 1 : 0,
                          gClockIconHooksInited ? 1 : 0, gClockViewHooksInited ? 1 : 0,
                          (unsigned long)(clockImg ? 1 : 0),
                          clkBg ? 1 : 0, clkHour ? 1 : 0, clkMin ? 1 : 0, clkSec ? 1 : 0,
                          szbg, szbgh, szhh, szh2, szmm, szm2, szss, szs2]];
        return [parts componentsJoinedByString:@" | "];
    }
}

static NSString *LKTDiagIndexDump(void) {
    if (gDiagIndexDumpCache) return gDiagIndexDumpCache;
    NSMutableString *text = [NSMutableString string];
        // 主题 UI 资源名样本（方便和 uireq 对照，确认命名差异）
        if (gUIGlobalIndex.count > 0) {
            NSMutableArray<NSString *> *ks = [NSMutableArray array];
            for (NSString *k in gUIGlobalIndex) {
                if (![k hasPrefix:@"~"]) [ks addObject:k];
            }
            [ks sortUsingSelector:@selector(compare:)];
            NSUInteger n = MIN(ks.count, (NSUInteger)120);
            NSArray<NSString *> *sample = n ? [ks subarrayWithRange:NSMakeRange(0, n)] : @[];
            [text appendFormat:@"uikeys(%lu)=%@\n", (unsigned long)ks.count,
             [sample componentsJoinedByString:@", "]];
        }
        if (gUIBundleIndex.count > 0) {
            NSArray<NSString *> *bids = gSortedBundleIDs ?: [[gUIBundleIndex allKeys] sortedArrayUsingSelector:@selector(compare:)];
            NSMutableArray<NSString *> *summ = [NSMutableArray array];
            for (NSString *b in bids) {
                [summ addObject:[NSString stringWithFormat:@"%@:%lu", b, (unsigned long)[gUIBundleIndex[b] count]]];
            }
            [text appendFormat:@"uibundles(%lu)=%@\n", (unsigned long)bids.count,
             [summ componentsJoinedByString:@", "]];
            NSArray<NSString *> *focus = @[@"com.apple.preferences", @"com.apple.preferences-ui-framework",
                                           @"com.apple.preferences-framework", @"preferences", @"preferencesui",
                                           @"com.apple.coreglyphs", @"com.apple.springboard"];
            NSUInteger bn = MIN(bids.count, (NSUInteger)8);
            NSMutableArray<NSString *> *emit = [NSMutableArray array];
            for (NSUInteger bi = 0; bi < bn; bi++) [emit addObject:bids[bi]];
            for (NSString *f in focus) {
                if (gUIBundleIndex[f] && ![emit containsObject:f]) [emit addObject:f];
            }
            for (NSString *b in emit) {
                NSMutableArray<NSString *> *bks = [NSMutableArray array];
                for (NSString *k in gUIBundleIndex[b]) {
                    if (![k hasPrefix:@"~"]) [bks addObject:k];
                }
                [bks sortUsingSelector:@selector(compare:)];
                BOOL isFocus = [focus containsObject:b];
                NSUInteger kn = MIN(bks.count, isFocus ? (NSUInteger)60 : (NSUInteger)20);
                NSArray<NSString *> *sample = kn ? [bks subarrayWithRange:NSMakeRange(0, kn)] : @[];
                [text appendFormat:@"uibkeys[%@](%lu)=%@\n", b, (unsigned long)bks.count,
                 [sample componentsJoinedByString:@", "]];
            }
        }
    gDiagIndexDumpCache = [text copy] ?: @"";
    return gDiagIndexDumpCache;
}

static void LKTWriteDiag(void) {
    if (!gDiagEnabled) return;
    @autoreleasepool {
      @try {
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
        [text appendFormat:@"ver=%s\n", LKT_VERSION];
        [text appendFormat:@"nosep=%d sepHooks=%d\n", gRemoveSeparators ? 1 : 0, gSeparatorHooksInited ? 1 : 0];
        [text appendFormat:@"cfgMs=%.0f\nctorMs=%.0f\ncacheHit=%d\n", gLKTCfgMs, gLKTCtorMs, gLKTLaunchCacheHit ? 1 : 0];
        [text appendFormat:@"hooks=pk=%d tc=%d cui=%d vc=%d | clsPk=%d clsPST=%d clsCUI=%d clsPSUI=%d | enterPk=%d enterTC=%d nilTC=%d noTextTC=%d\n",
         gSettingsIconHooksInited ? 1 : 0, gTableCellHooksInited ? 1 : 0, gCoreUIHooksInited ? 1 : 0,
         gPrefsVCHooksInited ? 1 : 0,
         objc_getClass("PKIconImageCache") != NULL, objc_getClass("PSTableCell") != NULL,
         objc_getClass("CUINamedImage") != NULL, objc_getClass("PSUIPrefsListController") != NULL,
         gPKEnterCount, gTCEnterCount, gTCNilCount, gTCNoTextCount];
        [text appendFormat:@"uk=%d shareui=%d | shareAct=%d shareCfg=%d appProxy=%d apwUtil=%d bHelper=%d | clsSwitch=%d clsSlider=%d clsActivity=%d\n",
         gExtraUIKitHooksInited ? 1 : 0, gShareUIHooksInited ? 1 : 0,
         gShareActivityHooksInited ? 1 : 0, gShareCfgHooksInited ? 1 : 0, gAppProxyHooksInited ? 1 : 0,
         gAPWUtilHooksInited ? 1 : 0, gShareHelperHooksInited ? 1 : 0,
         objc_getClass("UISwitchModernVisualElement") != NULL,
         objc_getClass("UISlider") != NULL, objc_getClass("UIActivity") != NULL];
        [text appendFormat:@"bbSec=%d ncHook=%d isIc=%d | clsBBSec=%d clsISBI=%d clsISB=%d\n",
         gBBSectionIconHooksInited ? 1 : 0, gNCIconHookInited ? 1 : 0, gISIconHookInited ? 1 : 0,
         objc_getClass("BBSectionIcon") != NULL,
         objc_getClass("ISBundleIdentifierIcon") != NULL,
         objc_getClass("ISBundleIcon") != NULL];
        // v1.7.98：锁屏图标资源出口命中统计（App bundle pathForResource / imageWithContentsOfFile）
        {
            NSUInteger lockIconHit = 0, lockPathHit = 0;
            @synchronized(gStats ?: (id)[NSNull class]) {
                for (NSString *k in gStats) {
                    if ([k isEqualToString:@"ui.lockAppIcon:"]) lockIconHit += [gStats[k] count];
                    if ([k isEqualToString:@"ui.lockIconPath:"]) lockPathHit += [gStats[k] count];
                }
            }
            [text appendFormat:@"lockIconImg=%lu lockIconPath=%lu (v1.7.98 底层资源出口)\n",
             (unsigned long)lockIconHit, (unsigned long)lockPathHit];
        }
        if (gDiagMaskFiles.length) [text appendFormat:@"maskFiles=%@\n", gDiagMaskFiles];
        if (gDiagSbhDump.length) [text appendFormat:@"sbhDump=%@\n", gDiagSbhDump];
        if (gDiagIVDump.length) [text appendFormat:@"ivDump=%@\n", gDiagIVDump];
        if (!gDiagClock) gDiagClock = LKTClockDiag();
        if (gDiagClock.length) [text appendFormat:@"clock=%@\n", gDiagClock];
        if (gDiagCuiInfo.length) [text appendFormat:@"cui=%@\n", gDiagCuiInfo];
        NSUInteger statsCount = 0;
        @synchronized(gStats) { statsCount = gStats.count; }
        [text appendFormat:@"statsTotal=%lu\n", (unsigned long)statsCount];
        if (statsCount > 0) {
            NSMutableArray<NSString *> *lines = [NSMutableArray array];
            @synchronized(gStats) {
                NSArray<NSString *> *keys = [[gStats allKeys] sortedArrayUsingSelector:@selector(compare:)];
                for (NSString *k in keys) {
                    NSArray<NSNumber *> *a = gStats[k];
                    if (![a isKindOfClass:[NSArray class]] || a.count < 2) continue;
                    [lines addObject:[NSString stringWithFormat:@"%@ 总调用=%lu 命中=%lu", k,
                                      (unsigned long)a[0].unsignedIntegerValue,
                                      (unsigned long)a[1].unsignedIntegerValue]];
                }
            }
            [text appendFormat:@"stats=%@\n", [lines componentsJoinedByString:@"; "]];
        }
        NSArray<NSString *> *missSnapshot = nil;
        NSArray<NSString *> *reqSnapshot = nil;
        @synchronized(gStats) {
            missSnapshot = [gUIMissNames copy];
            reqSnapshot = [gUIReqNames copy];
        }
        if (missSnapshot.count > 0) {
            [text appendFormat:@"uimiss(%lu)=%@\n", (unsigned long)missSnapshot.count,
             [missSnapshot componentsJoinedByString:@", "]];
        }
        if (reqSnapshot.count > 0) {
            [text appendFormat:@"uireq(%lu)=%@\n", (unsigned long)reqSnapshot.count,
             [reqSnapshot componentsJoinedByString:@", "]];
        }
        NSArray<NSString *> *iconReqSnapshot = nil;
        NSArray<NSString *> *pathSnapshot = nil;
        @synchronized(gStats) {
            iconReqSnapshot = [gIconReqNames copy];
            pathSnapshot = [gUIPathNames copy];
        }
        if (iconReqSnapshot.count > 0) {
            [text appendFormat:@"iconreq(%lu)=%@\n", (unsigned long)iconReqSnapshot.count,
             [iconReqSnapshot componentsJoinedByString:@", "]];
        }
        if (pathSnapshot.count > 0) {
            [text appendFormat:@"uipaths(%lu)=%@\n", (unsigned long)pathSnapshot.count,
             [pathSnapshot componentsJoinedByString:@" || "]];
        }
        NSArray<NSString *> *resSnapshot = nil;
        NSArray<NSString *> *pkSnapshot = nil;
        NSArray<NSString *> *titleSnapshot = nil;
        @synchronized(gStats) {
            resSnapshot = [gResReqNames copy];
            pkSnapshot = [gPKKeyNames copy];
            titleSnapshot = [gSetTitleNames copy];
        }
        if (resSnapshot.count > 0) {
            [text appendFormat:@"resreq(%lu)=%@\n", (unsigned long)resSnapshot.count,
             [resSnapshot componentsJoinedByString:@", "]];
        }
        if (pkSnapshot.count > 0) {
            [text appendFormat:@"pkkeys(%lu)=%@\n", (unsigned long)pkSnapshot.count,
             [pkSnapshot componentsJoinedByString:@", "]];
        }
        if (titleSnapshot.count > 0) {
            [text appendFormat:@"settitles(%lu)=%@\n", (unsigned long)titleSnapshot.count,
             [titleSnapshot componentsJoinedByString:@", "]];
        }
        // v1.7.80：主题索引摘要改为按配置版本缓存，避免主线程每 6 秒重新遍历/排序 1500+ 索引键
        [text appendString:LKTDiagIndexDump()];
        NSArray<NSString *> *traceSnapshot = nil;
        NSArray<NSString *> *shareIconTraceSnapshot = nil;
        @synchronized(gStats) {
            traceSnapshot = [gTrace copy];
            shareIconTraceSnapshot = [gShareIconTrace copy];
        }
        if (traceSnapshot.count > 0) {
            [text appendFormat:@"trace(%lu):\n", (unsigned long)traceSnapshot.count];
            for (NSString *l in traceSnapshot) [text appendFormat:@"  %@\n", l];
        } else {
            [text appendString:@"trace=(空)\n"];
        }
        if (shareIconTraceSnapshot.count > 0) {
            [text appendFormat:@"icontrace(%lu):\n", (unsigned long)shareIconTraceSnapshot.count];
            for (NSString *l in shareIconTraceSnapshot) [text appendFormat:@"  %@\n", l];
        }
        NSString *path = [LKT_DIAG_DIR stringByAppendingPathComponent:[safe stringByAppendingString:@".txt"]];
        // 报告读取前强制同步写盘，确保读到的是当前最新统计而不是启动时的空快照。
        if (gDiagForceSync) {
            [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            return;
        }
        // 异步写盘，避免在设置/SpringBoard 主线程同步写大文件造成卡顿；
        // 多次写入合并为一次（只保留最新快照）。
        @synchronized(gStats) {
            gPendingDiagText = [text copy];
            gPendingDiagPath = [path copy];
            if (gDiagScheduled) return;
            gDiagScheduled = YES;
        }
        if (!gDiagQueue) {
            gDiagQueue = dispatch_queue_create("com.yg.lowkeytheme.diagwrite", DISPATCH_QUEUE_SERIAL);
        }
        dispatch_async(gDiagQueue, ^{
            @autoreleasepool {
                for (;;) {
                    NSString *t = nil;
                    NSString *p = nil;
                    @synchronized(gStats) {
                        t = gPendingDiagText;
                        p = gPendingDiagPath;
                        gPendingDiagText = nil;
                        gPendingDiagPath = nil;
                        if (!t) { gDiagScheduled = NO; return; }
                    }
                    static NSString *sLastDiagWritten = nil;
                    if (t.length && ![t isEqualToString:sLastDiagWritten]) {
                        [t writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:NULL];
                        sLastDiagWritten = [t copy];
                    }
                }
            }
        });
      } @catch (NSException *e) {
        (void)e;
      }
    }
}

// 供设置页生成诊断报告前调用：把本进程当前统计同步刷到 diag 文件
#ifdef __cplusplus
extern "C"
#endif
void LKTFlushDiagnosticSnapshot(void) {
    if (!gDiagEnabled) return;
    @try {
        gDiagForceSync = YES;
        LKTWriteDiag();
        gDiagForceSync = NO;
    } @catch (NSException *e) {
        gDiagForceSync = NO;
    }
}

// ---------- 图标索引 ----------
static NSString *LKTNormalizeIconName(NSString *filename) {
    if (![filename isKindOfClass:[NSString class]] || filename.length == 0) return nil;
    NSString *stem = filename;
    NSString *ext = stem.pathExtension.lowercaseString;
    if ([ext isEqualToString:@"png"] || [ext isEqualToString:@"jpg"] || [ext isEqualToString:@"jpeg"] ||
        [ext isEqualToString:@"pdf"] || [ext isEqualToString:@"svg"]) {
        stem = stem.stringByDeletingPathExtension;
    }
    if (stem.length == 0 || [stem hasPrefix:@"._"]) return nil;
    // 统一的资源文件名归一规则：
    // 文件名里只要出现 "@" 就从 "@" 起全部截断（兼容 "日历@3x-1.png"、"App Store@3x (1).png"），
    // 再对 "-large" 做同样截断；最后去掉 ~iphone/~ipad 等设备后缀。
    NSRange rAt = [stem rangeOfString:@"@"];
    if (rAt.location != NSNotFound) stem = [stem substringToIndex:rAt.location];
    NSRange rLarge = [stem rangeOfString:@"-large"];
    if (rLarge.location != NSNotFound) stem = [stem substringToIndex:rLarge.location];
    if (stem.length == 0) return nil;
    NSArray<NSString *> *suffixes = @[@"@3x", @"@2x", @"@1x", @"@3", @"@2", @"@1",
                                      @"-large", @"-small", @"~iphone", @"~ipad"];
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
static void LKTUIStore(NSMutableDictionary<NSString *, NSString *> *d, NSString *key, NSString *full);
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
            LKTUIStore(global, key, full);
        } else {
            NSMutableDictionary *d = bundles[bundleID];
            if (!d) { d = [NSMutableDictionary dictionary]; bundles[bundleID] = d; }
            LKTUIStore(d, key, full);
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

// 强持有所有交给系统的主题图：NSCache 会在内存压力下自动驱逐对象，
// 而系统有些调用方拿到返回图后并不立即 retain（偏好设置 _copyIconForPathFromSpecifier 等），
// 一旦缓存被驱逐就会 UAF/闪退。这里用普通字典永久保留到配置重载（主题图总量有限）。
static void LKTKeepImage(NSString *key, UIImage *img) {
    if (!img || key.length == 0) return;
    @synchronized([NSValue class]) {
        if (!gImageKeep) gImageKeep = [NSMutableDictionary dictionary];
        gImageKeep[key] = img;
        if (gLightProcess) {
            // 扩展进程只保留最近 120 张强引用，防止面板加载大量图片后内存无限增长
            if (!gKeepOrder) gKeepOrder = [NSMutableArray array];
            if (![gKeepOrder containsObject:key]) [gKeepOrder addObject:key];
            while (gKeepOrder.count > 120) {
                NSString *oldKey = gKeepOrder.firstObject;
                [gKeepOrder removeObjectAtIndex:0];
                if (![oldKey isEqualToString:key]) [gImageKeep removeObjectForKey:oldKey];
            }
        }
    }
}

static UIImage *LKTLoadImageAtPath(NSString *path, BOOL isIcon) {
    if (path.length == 0) return nil;
    // 自身读主题图时用线程局部标记屏蔽图片 hook，避免递归
    BOOL prev = tLKTLoading;
    tLKTLoading = YES;
    NSString *lower = path.lowercaseString;
    CGFloat scale = 1.0;
    if ([lower rangeOfString:@"@3x"].location != NSNotFound ||
        [lower rangeOfString:@"@3."].location != NSNotFound) scale = 3.0;
    else if ([lower rangeOfString:@"@2x"].location != NSNotFound ||
             [lower rangeOfString:@"@2."].location != NSNotFound) scale = 2.0;
    else if (isIcon) scale = 3.0;
    // v1.7.120：同路径已解码过的图直接返回，避免设置列表滚动时每行反复读盘解码造成卡顿。
    NSString *loadKeepKey = [NSString stringWithFormat:@"load|%@|%.0f", path, scale];
    UIImage *kept = nil;
    @synchronized([NSValue class]) {
        id v = gImageKeep[loadKeepKey];
        if ([v isKindOfClass:[UIImage class]]) kept = (UIImage *)v;
    }
    if (kept) {
        tLKTLoading = prev;
        return kept;
    }
    UIImage *raw = nil;
    @try {
        raw = [UIImage imageWithContentsOfFile:path];
    } @catch (NSException *e) { raw = nil; }
    UIImage *out = raw;
    if (raw) {
        // 只有能拿到 CGImage 时才重建缩放版本；PDF/矢量/异常图片 CGImage 可能为 NULL，
        // 直接 imageWithCGImage:NULL 会崩溃（1.7.24 给 @3 图片启用 3x 缩放后放大了这个风险）。
        if (raw.scale != scale && raw.CGImage != NULL) {
            @try {
                UIImage *scaled = [UIImage imageWithCGImage:raw.CGImage
                                                      scale:scale
                                                orientation:raw.imageOrientation];
                if (scaled) out = scaled;
            } @catch (NSException *e) { out = raw; }
        }
        LKTKeepImage([NSString stringWithFormat:@"load|%@|%.0f", path, scale], out);
    }
    tLKTLoading = prev;
    return out;
}

// ---------- v1.7.74：主题索引磁盘缓存（修复打开电话/设置/其它 App 白屏闪一下） ----------
// 旧版每个进程启动时（%ctor 内、main 之前，主线程同步）都会把 4 个主题目录完整的
// 递归扫描一遍（1500+ UI 图、1000+ 图标、200+ bundle、mask 等，逐文件 stat），
// 冷启动耗时约 1 秒，App 只能停在白色 LaunchScreen —— 表现为打开任何 App 都闪白屏。
// 现在：SpringBoard 构建索引后把结果写成二进制 plist 缓存，并把路径重映射后预热到
// 已镜像过的各个 App 容器；App 启动时直接读缓存（1 次文件读取），签名一致就完全跳过扫描。
#define LKT_INDEX_CACHE_NAME @"uiindex.cache.plist"
static NSString *LKTIndexCacheFilePath(void) {
    if (!gCoreProc) {
        NSString *mb = LKTMirrorBaseDir();
        if (mb.length) return [mb stringByAppendingPathComponent:LKT_INDEX_CACHE_NAME];
    }
    return [@"/var/jb/Library/LowKeyTheme" stringByAppendingPathComponent:LKT_INDEX_CACHE_NAME];
}

// v1.7.147：判断全局索引缓存是否已存在。SpringBoard 冷启动无缓存时不在 %ctor 主线程同步扫描
// 主题目录（4 主题上万文件 I/O 会阻塞启动 ~5 秒，表现为重新越狱后锁屏黑屏），改为延后后台构建。
static BOOL LKTGlobalIndexCacheReady(void) {
    @try {
        NSString *p = [@"/var/jb/Library/LowKeyTheme" stringByAppendingPathComponent:LKT_INDEX_CACHE_NAME];
        NSDictionary *a = [[NSFileManager defaultManager] attributesOfItemAtPath:p error:NULL];
        return a && [a[NSFileSize] unsignedLongLongValue] > 64;
    } @catch (NSException *e) { return NO; }
}

static NSString *LKTIndexCacheSignature(NSArray<NSString *> *roots) {
    NSMutableArray<NSString *> *parts = [NSMutableArray arrayWithObject:@"lkt-uiindex-v1"];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *subs = @[@"theme.plist", @"UI", @"UIImages", @"Bundles", @"Folders",
                                  @"IconBundles", @"Icons", @"Mask", @"Masks", @"IconMask", @"MaskImages"];
    for (NSString *root in roots) {
        NSDictionary *ra = [fm attributesOfItemAtPath:root error:NULL];
        NSDate *rm = [ra isKindOfClass:[NSDictionary class]] ? ra[NSFileModificationDate] : nil;
        [parts addObject:[NSString stringWithFormat:@"%@@%.0f", root ?: @"",
                          (double)(rm ? [rm timeIntervalSince1970] : 0.0)]];
        for (NSString *sub in subs) {
            NSDictionary *a = [fm attributesOfItemAtPath:[root stringByAppendingPathComponent:sub] error:NULL];
            if ([a isKindOfClass:[NSDictionary class]]) {
                NSDate *m = a[NSFileModificationDate];
                unsigned long long sz = [a[NSFileSize] unsignedLongLongValue];
                [parts addObject:[NSString stringWithFormat:@"%@=%.0f:%llu", sub,
                                  (double)(m ? [m timeIntervalSince1970] : 0.0), sz]];
            } else {
                [parts addObject:[sub stringByAppendingString:@"=-"]];
            }
        }
    }
    return [parts componentsJoinedByString:@"|"];
}

// v1.7.75：直接读取一份索引缓存（含 roots/fmt/enabled/colors/diag），并校验签名。
static NSDictionary *LKTLoadIndexCacheDirect(NSString *path, NSArray<NSString *> **outRoots) {
    @try {
        if (![path isKindOfClass:[NSString class]] || path.length == 0) return nil;
        NSData *data = [NSData dataWithContentsOfFile:path
                                              options:NSDataReadingMappedIfSafe error:NULL];
        if (!data || data.length < 64) return nil;
        id pl = [NSPropertyListSerialization propertyListWithData:data
                                                         options:NSPropertyListImmutable
                                                           format:NULL error:NULL];
        if (![pl isKindOfClass:[NSDictionary class]]) return nil;
        NSDictionary *d = (NSDictionary *)pl;
        if (![d[@"roots"] isKindOfClass:[NSArray class]]) return nil;
        NSArray *roots = (NSArray *)d[@"roots"];
        if (roots.count == 0) return nil;
        for (id r in roots) {
            if (![r isKindOfClass:[NSString class]] || [(NSString *)r length] == 0) return nil;
        }
        for (NSString *k in @[@"icon", @"uiGlobal", @"uiBundles", @"uiFolders", @"masks"]) {
            if (![d[k] isKindOfClass:[NSDictionary class]]) return nil;
        }
        if (![d[@"sig"] isKindOfClass:[NSString class]]) return nil;
        if (![LKTIndexCacheSignature(roots) isEqualToString:d[@"sig"]]) return nil;
        if (outRoots) *outRoots = roots;
        return d;
    } @catch (NSException *e) { return nil; }
}

static NSDictionary *LKTIndexCacheLoad(NSArray<NSString *> *roots, NSString **outSig) {
    @try {
        NSString *sig = LKTIndexCacheSignature(roots);
        if (outSig) *outSig = sig;
        NSData *data = [NSData dataWithContentsOfFile:LKTIndexCacheFilePath()
                                             options:NSDataReadingMappedIfSafe error:NULL];
        if (!data || data.length < 64) return nil;
        id pl = [NSPropertyListSerialization propertyListWithData:data
                                                         options:NSPropertyListImmutable
                                                           format:NULL error:NULL];
        if (![pl isKindOfClass:[NSDictionary class]]) return nil;
        NSDictionary *d = (NSDictionary *)pl;
        if (![d[@"sig"] isKindOfClass:[NSString class]] ||
            ![(NSString *)d[@"sig"] isEqualToString:sig]) return nil;
        if (![d[@"roots"] isKindOfClass:[NSArray class]] ||
            ![(NSArray *)d[@"roots"] isEqualToArray:roots]) return nil;
        for (NSString *k in @[@"icon", @"uiGlobal", @"uiBundles", @"uiFolders", @"masks"]) {
            if (![d[k] isKindOfClass:[NSDictionary class]]) return nil;
        }
        return d;
    } @catch (NSException *e) { return nil; }
}

static void LKTIndexCacheSave(NSDictionary *cache) {
    @try {
        if (![cache isKindOfClass:[NSDictionary class]]) return;
        NSString *path = LKTIndexCacheFilePath();
        if (path.length == 0) return;
        [[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent]
                                  withIntermediateDirectories:YES attributes:nil error:NULL];
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:cache
                                                                  format:NSPropertyListBinaryFormat_v1_0
                                                                 options:0 error:NULL];
        if (data.length > 0) [data writeToFile:path options:NSDataWritingAtomic error:NULL];
    } @catch (NSException *e) { (void)e; }
}

static NSString *LKTCurrentPlistStamp(void) {
    @try {
        NSDictionary *a = [[NSFileManager defaultManager]
            attributesOfItemAtPath:@"/var/jb/Library/LowKeyTheme/current.plist" error:NULL];
        if ([a isKindOfClass:[NSDictionary class]]) {
            NSDate *m = a[NSFileModificationDate];
            return [NSString stringWithFormat:@"%.3f:%llu",
                    (double)(m ? [m timeIntervalSince1970] : 0.0),
                    [a[NSFileSize] unsignedLongLongValue]];
        }
    } @catch (NSException *e) { (void)e; }
    return @"-";
}

static NSDictionary *LKTCurrentIndexCacheDict(NSString *sig, NSArray<NSString *> *roots) {
    return @{ @"fmt": @2,
              @"sig": sig ?: @"",
              @"roots": roots ?: @[],
              @"enabled": @(gEnabled && roots.count > 0),
              @"colors": gColors ?: @{},
              @"prefsStamp": LKTCurrentPlistStamp() ?: @"-",
              @"diag": @(LKTReadBool(CFSTR("Diagnostics"))),
              @"icon": gIconIndex ?: @{},
              @"uiGlobal": gUIGlobalIndex ?: @{},
              @"uiBundles": gUIBundleIndex ?: @{},
              @"uiFolders": gUIFoldersIndex ?: @{},
              @"masks": gMaskIndex ?: @{} };
}

static void LKTApplyCachedIndex(NSDictionary *d) {
    gIconIndex = [d[@"icon"] copy];
    gUIGlobalIndex = [d[@"uiGlobal"] copy];
    gUIBundleIndex = [d[@"uiBundles"] copy];
    gUIFoldersIndex = [d[@"uiFolders"] copy];
    gMaskIndex = [d[@"masks"] copy];
    NSMutableDictionary<NSString *, NSString *> *bn = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *fn = [NSMutableDictionary dictionary];
    for (NSString *k in gUIBundleIndex) {
        NSString *n1 = LKTAppNorm(k);
        if (n1.length && !bn[n1]) bn[n1] = k;
        NSString *base = k;
        for (NSString *suf in @[@".app", @".bundle", @".framework"]) {
            if ([base hasSuffix:suf]) { base = [base substringToIndex:base.length - suf.length]; break; }
        }
        NSString *n2 = LKTAppNorm(base);
        if (n2.length && !bn[n2]) bn[n2] = k;
    }
    for (NSString *k in gUIFoldersIndex) {
        NSString *n1 = LKTAppNorm(k);
        if (n1.length && !fn[n1]) fn[n1] = k;
        NSString *base = k;
        for (NSString *suf in @[@".app", @".bundle", @".framework"]) {
            if ([base hasSuffix:suf]) { base = [base substringToIndex:base.length - suf.length]; break; }
        }
        NSString *n2 = LKTAppNorm(base);
        if (n2.length && !fn[n2]) fn[n2] = k;
    }
    gBundleNormMap = [bn copy];
    gFolderNormMap = [fn copy];
    if (gAppKeyCache) { @synchronized(gAppKeyCache) { [gAppKeyCache removeAllObjects]; } }
    gSortedBundleIDs = [[[gUIBundleIndex allKeys] sortedArrayUsingSelector:@selector(compare:)] copy];
    @synchronized([NSValue class]) { [gPathCache removeAllObjects]; }
    LKTClearThemeImageCaches();
    gDiagMaskFiles = gMaskIndex.count
        ? [[[gMaskIndex allValues] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" | "]
        : nil;
}

// v1.7.75：内置冷启动快照快路径。
//  - 非核心 App：只读自己容器里的单个 uiindex.cache.plist（配置/颜色/诊断开关/索引全在一份里），
//    不再调 CFPreferences、不再读 current.plist/theme.plist、不再多次读盘，直接恢复索引开始出界面；
//  - Preferences/Spotlight：读全局合并缓存，用 current.plist 的 mtime+size 校验，配置一致才采用；
//  - 运行时重载（gReloadCount > 0）绝不走快照，保证切换主题/开关立即生效。
static BOOL LKTFastBootCacheLoad(void) {
    @try {
        if (gReloadCount > 0) return NO;
        if (!gCoreProc) {
            // v1.7.76：不再要求容器里必须先有 SpringBoard 镜像的 config.plist。
            // 1.7.75 诊断显示绝大多数 App（电话/设置外所有 App）从未请求过镜像
            // （因为沙盒放行后它们能直接读 /var/jb，gThemeRoots 非空就不发镜像请求），
            // 结果自己全量扫描后写下的快照因缺 config.plist 永远不被采用，每次冷启动仍要 250ms 扫描。
            // 现在直接用 App 自己容器里的快照 + current.plist 的修改戳校验配置是否变化：
            //   - 配置/主题被面板改动 → current.plist 变化 → 戳不匹配 → 走一次全量并重写快照；
            //   - 有镜像 config.plist 且 Enabled=0 → 不启用；
            //   - 其余情况一次读盘直接恢复索引，零扫描。
            NSString *base = LKTMirrorBaseDir();
            if (base.length == 0) return NO;
            NSArray<NSString *> *roots = nil;
            NSDictionary *d = LKTLoadIndexCacheDirect([base stringByAppendingPathComponent:LKT_INDEX_CACHE_NAME], &roots);
            if (!d) return NO;
            if ([d[@"fmt"] integerValue] < 2 || ![d[@"enabled"] boolValue]) return NO;
            id colors = d[@"colors"];
            if (colors && ![colors isKindOfClass:[NSDictionary class]]) return NO;
            NSDictionary *mcfg = [NSDictionary dictionaryWithContentsOfFile:
                                  [base stringByAppendingPathComponent:@"config.plist"]];
            if ([mcfg isKindOfClass:[NSDictionary class]] && ![mcfg[@"Enabled"] boolValue]) return NO;
            NSString *curStamp = LKTCurrentPlistStamp();
            id stamp = d[@"prefsStamp"];
            if ([stamp isKindOfClass:[NSString class]] && ![curStamp isEqualToString:@"-"] &&
                ![stamp isEqualToString:curStamp]) return NO;
            if (roots.count == 0) return NO;
            gThemeRoots = [roots copy];
            gThemeRoot = gThemeRoots.firstObject;
            gColors = [colors isKindOfClass:[NSDictionary class]] ? [colors copy] : nil;
            gEnabled = YES;
            gDiagEnabled = NO;
            gAppDiagEnabled = [d[@"diag"] boolValue];
            LKTApplyCachedIndex(d);
            gLKTLaunchCacheHit = YES;
            return YES;
        }
        if (![gProcName isEqualToString:@"Preferences"] &&
            ![gProcName isEqualToString:@"Spotlight"]) return NO;
        NSArray<NSString *> *roots = nil;
        NSDictionary *d = LKTLoadIndexCacheDirect(
            [@"/var/jb/Library/LowKeyTheme" stringByAppendingPathComponent:LKT_INDEX_CACHE_NAME], &roots);
        if (!d) return NO;
        if ([d[@"fmt"] integerValue] < 2 || ![d[@"enabled"] boolValue]) return NO;
        id colors = d[@"colors"];
        if (colors && ![colors isKindOfClass:[NSDictionary class]]) return NO;
        NSString *stamp = d[@"prefsStamp"];
        if (![stamp isKindOfClass:[NSString class]] ||
            ![stamp isEqualToString:LKTCurrentPlistStamp()]) return NO;
        if (roots.count == 0) return NO;
        gThemeRoots = [roots copy];
        gThemeRoot = gThemeRoots.firstObject;
        gColors = [colors isKindOfClass:[NSDictionary class]] ? [colors copy] : nil;
        gEnabled = YES;
        gDiagEnabled = [d[@"diag"] boolValue];
        LKTApplyCachedIndex(d);
        gLKTLaunchCacheHit = YES;
        return YES;
    } @catch (NSException *e) { return NO; }
}

// SpringBoard 专用：把当前已构建好的索引路径重映射到某个 App 容器镜像目录并写缓存，
// 让该 App 下次冷启动直接命中缓存，不必自己扫描主题目录。
static void LKTWriteMirrorIndexCacheForContainer(NSString *container) {
    if (![gProcName isEqualToString:@"SpringBoard"]) return;
    if (gThemeRoots.count == 0 || !gIconIndex) return;
    @try {
        NSString *mb = [container stringByAppendingPathComponent:@"Library/Caches/LowKeyTheme"];
        NSString *themesDir = [mb stringByAppendingPathComponent:@"Themes"];
        NSFileManager *fm = [NSFileManager defaultManager];
        NSMutableArray<NSString *> *mRoots = [NSMutableArray array];
        NSMutableArray<NSArray<NSString *> *> *pairs = [NSMutableArray array];
        for (NSString *root in gThemeRoots) {
            NSString *mr = [themesDir stringByAppendingPathComponent:root.lastPathComponent];
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:mr isDirectory:&isDir] || !isDir) return;
            [mRoots addObject:mr];
            [pairs addObject:@[root, mr]];
        }
        // v1.7.147：缓存签名包含主题目录修改戳 + 当前配置戳；未变化直接跳过，
        // 不再每次 App 启动/请求镜像都重新序列化 + 写盘（降低 SpringBoard CPU 与掉帧）。
        NSString *sig = [NSString stringWithFormat:@"%@|%@|%d", LKTIndexCacheSignature(mRoots),
                         LKTCurrentPlistStamp() ?: @"-", gEnabled ? 1 : 0];
        NSString *idxPath = [mb stringByAppendingPathComponent:LKT_INDEX_CACHE_NAME];
        NSString *idxSigPath = [mb stringByAppendingPathComponent:@"uiindex.sig"];
        NSString *oldIdxSig = [NSString stringWithContentsOfFile:idxSigPath
                                                       encoding:NSUTF8StringEncoding error:NULL];
        if ([fm fileExistsAtPath:idxPath] && oldIdxSig.length && [oldIdxSig isEqualToString:sig]) return;
        NSDictionary *(^remap)(NSDictionary *) = ^NSDictionary *(NSDictionary *src) {
            if (![src isKindOfClass:[NSDictionary class]]) return @{};
            NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:src.count];
            for (id k in src) {
                id v = src[k];
                if ([v isKindOfClass:[NSString class]]) {
                    NSString *str = v;
                    for (NSArray<NSString *> *p in pairs) {
                        NSString *from = p[0], *to = p[1];
                        if ([str hasPrefix:from]) {
                            str = [to stringByAppendingString:[str substringFromIndex:from.length]];
                            break;
                        }
                    }
                    out[k] = str;
                } else if ([v isKindOfClass:[NSDictionary class]]) {
                    NSMutableDictionary *sub = [NSMutableDictionary dictionary];
                    for (id k2 in (NSDictionary *)v) {
                        id v2 = ((NSDictionary *)v)[k2];
                        if ([v2 isKindOfClass:[NSString class]]) {
                            NSString *str = v2;
                            for (NSArray<NSString *> *p in pairs) {
                                if ([str hasPrefix:p[0]]) {
                                    str = [p[1] stringByAppendingString:[str substringFromIndex:p[0].length]];
                                    break;
                                }
                            }
                            sub[k2] = str;
                        } else if (v2) sub[k2] = v2;
                    }
                    out[k] = sub;
                } else if (v) out[k] = v;
            }
            return out;
        };
        // v1.7.75：为每个 App 容器裁剪索引——只保留该 App 自己的 bundle + 小 bundle + 共享系统 bundle，
        // 把 221 个 bundle 的缓存缩到很小，App 冷启动 plist 解析与归一化构建时间大幅下降。
        NSDictionary *bundles = remap(gUIBundleIndex ?: @{});
        NSString *appBid = nil;
        @try {
            NSString *metaPath = [container stringByAppendingPathComponent:
                                  @".com.apple.mobile_container_manager.metadata.plist"];
            NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:metaPath];
            if ([meta isKindOfClass:[NSDictionary class]]) appBid = meta[@"MCMMetadataIdentifier"];
        } @catch (NSException *e) { (void)e; }
        if ([appBid isKindOfClass:[NSString class]] && appBid.length > 0 && bundles.count > 0) {
            NSString *nb = LKTAppNorm(appBid) ?: @"";
            NSString *last = [appBid.lowercaseString componentsSeparatedByString:@"."].lastObject ?: @"";
            NSMutableDictionary *trim = [NSMutableDictionary dictionary];
            for (NSString *bk in bundles) {
                NSDictionary *bd = bundles[bk];
                NSString *nk = LKTAppNorm(bk) ?: @"";
                NSString *lk = bk.lowercaseString;
                BOOL keep = NO;
                // 自身 bundle / 名称匹配（MobilePhone、InCallService、微信目录等）
                if (nb.length >= 3 && ([nk isEqualToString:nb] ||
                    (nk.length >= 3 && [nb rangeOfString:nk].location != NSNotFound) ||
                    [nk rangeOfString:nb].location != NSNotFound)) keep = YES;
                if (!keep && last.length >= 4 && [nk rangeOfString:last].location != NSNotFound) keep = YES;
                // 小 bundle 全保留（avkit 等几个图标的系统框架）
                if (!keep && [bd isKindOfClass:[NSDictionary class]] && bd.count <= 12) keep = YES;
                // 共享符号/桌面/系统图标库
                if (!keep) {
                    for (NSString *shared in @[@"coreglyphs", @"springboard", @"mobileicons",
                                               @"uikit", @"appsupport", @"preferences"]) {
                        if ([nk rangeOfString:shared].location != NSNotFound ||
                            [lk rangeOfString:shared].location != NSNotFound) { keep = YES; break; }
                    }
                }
                if (keep) trim[bk] = bd;
            }
            bundles = [trim copy];
        }
        static int sMirrorDiag = -1;
        if (sMirrorDiag < 0) sMirrorDiag = LKTReadBool(CFSTR("Diagnostics")) ? 1 : 0;
        NSDictionary *cache = @{ @"fmt": @2,
                                 @"sig": sig,
                                 @"roots": mRoots,
                                 @"enabled": @(gEnabled && gThemeRoots.count > 0),
                                 @"colors": gColors ?: @{},
                                 @"diag": @(sMirrorDiag == 1),
                                 @"icon": remap(gIconIndex ?: @{}),
                                 @"uiGlobal": remap(gUIGlobalIndex ?: @{}),
                                 @"uiBundles": bundles ?: @{},
                                 @"uiFolders": remap(gUIFoldersIndex ?: @{}),
                                 @"masks": remap(gMaskIndex ?: @{}) };
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:cache
                                                                  format:NSPropertyListBinaryFormat_v1_0
                                                                 options:0 error:NULL];
        if (data.length > 0) {
            [fm createDirectoryAtPath:mb withIntermediateDirectories:YES attributes:nil error:NULL];
            [data writeToFile:idxPath options:NSDataWritingAtomic error:NULL];
            [sig writeToFile:idxSigPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        }
    } @catch (NSException *e) { (void)e; }
}

// ---------- 配置加载 ----------
static void LKTLoadConfig(void) {
    LKTSecurityCheckPassive();
    CFAbsoluteTime tCfg0 = CFAbsoluteTimeGetCurrent();
    BOOL lktFastDone = LKTFastBootCacheLoad();
    if (!lktFastDone) {
    gDiagEnabled = LKTReadBool(CFSTR("Diagnostics")) && gCoreProc;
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
    BOOL stateExplicitOff = NO;
    BOOL stateExplicitOn = NO;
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
                stateExplicitOn = YES;
            } else if (flag == 2) {
                enabled = NO;
                stateExplicitOff = YES;
            }
        }
    }
    // 最后兜底（仅非核心 App 进程）：偏好域被沙盒挡住、notify 状态没写过时，
    // 只要主题目录存在就默认启用第一个主题，保证微信/电话/照片/文件等 App 也能加载主题 UI。
    if (!gCoreProc && !stateExplicitOff) {
        id rawEnabled = LKTRawPrefValue(CFSTR("Enabled"));
        if (rawEnabled == nil && selectedNames.count == 0) {
            NSArray<NSString *> *names = LKTThemeNamesSorted();
            if (names.count > 0) {
                [selectedNames addObject:names.firstObject];
                enabled = YES;
            }
        }
    }
    (void)stateExplicitOn;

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

    // v1.7.74：命中去重索引缓存则直接恢复索引，跳过下面整套目录递归扫描（修复冷启动白屏）。
    NSString *idxSig = nil;
    NSDictionary *idxCache = roots.count ? LKTIndexCacheLoad(roots, &idxSig) : nil;
    if (idxCache) {
        LKTApplyCachedIndex(idxCache);
        // v1.7.75：SpringBoard 命中索引缓存时顺手刷新配置快照（prefsStamp/colors/diag），
        // 让 Preferences/Spotlight 的冷启动快照在只改诊断开关等场景也能立即命中。
        if (gCoreProc && [gProcName isEqualToString:@"SpringBoard"] && roots.count)
            LKTIndexCacheSave(LKTCurrentIndexCacheDict(idxSig, roots));
    } else {
    // 合并所有已启动主题/资源包：后启动的同名资源覆盖先启动的。
    NSMutableDictionary<NSString *, NSString *> *paths = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *uiGlobal = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSString *> *> *uiBundles = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSString *> *> *uiFolders = [NSMutableDictionary dictionary];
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
        NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, NSString *> *> *rootUIFolders = [NSMutableDictionary dictionary];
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
            } else if ([low isEqualToString:@"folders"]) {
                // 第三方 App UI 素材：Folders/<AppName 或 bundleid>/<相对路径图片>
                for (NSString *fd in [fm contentsOfDirectoryAtPath:full error:NULL]) {
                    if (fd.length == 0 || [fd hasPrefix:@"."]) continue;
                    NSString *fdir = [full stringByAppendingPathComponent:fd];
                    BOOL fdDir = NO;
                    if (![fm fileExistsAtPath:fdir isDirectory:&fdDir] || !fdDir) continue;
                    LKTScanAssetDir(fdir, fd.lowercaseString, 3, rootUIGlobal, rootUIFolders);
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
        for (NSString *fd in rootUIFolders) {
            NSMutableDictionary *dest = uiFolders[fd];
            if (!dest) { dest = [NSMutableDictionary dictionary]; uiFolders[fd] = dest; }
            [dest addEntriesFromDictionary:rootUIFolders[fd]];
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
    gUIFoldersIndex = [uiFolders copy];
    // 目录名归一映射：支持 mobilephone / MobilePhone.app / com.apple.mobilephone 等不同写法互查
    NSMutableDictionary<NSString *, NSString *> *bn = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSString *> *fn = [NSMutableDictionary dictionary];
    for (NSString *k in uiBundles) {
        NSString *n1 = LKTAppNorm(k);
        if (n1.length && !bn[n1]) bn[n1] = k;
        NSString *base = k;
        for (NSString *suf in @[@".app", @".bundle", @".framework"]) {
            if ([base hasSuffix:suf]) { base = [base substringToIndex:base.length - suf.length]; break; }
        }
        NSString *n2 = LKTAppNorm(base);
        if (n2.length && !bn[n2]) bn[n2] = k;
    }
    for (NSString *k in uiFolders) {
        NSString *n1 = LKTAppNorm(k);
        if (n1.length && !fn[n1]) fn[n1] = k;
        NSString *base = k;
        for (NSString *suf in @[@".app", @".bundle", @".framework"]) {
            if ([base hasSuffix:suf]) { base = [base substringToIndex:base.length - suf.length]; break; }
        }
        NSString *n2 = LKTAppNorm(base);
        if (n2.length && !fn[n2]) fn[n2] = k;
    }
    gBundleNormMap = [bn copy];
    gFolderNormMap = [fn copy];
    if (gAppKeyCache) { @synchronized(gAppKeyCache) { [gAppKeyCache removeAllObjects]; } }
    gMaskIndex = [masks copy];
    gSortedBundleIDs = [[[uiBundles allKeys] sortedArrayUsingSelector:@selector(compare:)] copy];
    @synchronized([NSValue class]) { [gPathCache removeAllObjects]; }
    LKTClearThemeImageCaches();
    gDiagMaskFiles = gMaskIndex.count
        ? [[[gMaskIndex allValues] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" | "]
        : nil;
    // 扫描完成后写入二进制索引缓存（下次启动直接命中）
    if (roots.count) LKTIndexCacheSave(LKTCurrentIndexCacheDict(idxSig, roots));
    }
    }

    gDiagClock = nil;
    gReloadCount++;
    gIconHits = 0;
    gDiagHitWritten = NO;
    if (!gTrace) gTrace = [NSMutableArray array];
    [gTrace removeAllObjects];
    gTraceFull = NO;
    if (!gStats) gStats = [NSMutableDictionary dictionary];
    // 说明：v1.7.21 起配置重载不再清空诊断统计/请求记录，
    // 保证诊断报告随时能看到该进程启动以来的完整命中情况（否则刚切换主题/重载后报告为空）。
    [gColorCache removeAllObjects];
    [gImageCache removeAllObjects];
    // v1.7.121：预解析当前主题配色成 UIColor 表，LKTColor 热路径不再走 NSCache + hex 解析
    {
        NSMutableDictionary<NSString *, UIColor *> *rc = [NSMutableDictionary dictionary];
        if (gColors.count) {
            for (NSString *k in gColors) {
                @try {
                    UIColor *c = LKTHexColor(gColors[k]);
                    if (c) rc[k] = c;
                } @catch (NSException *e) { (void)e; }
            }
        }
        gResolvedColors = rc.count ? [rc copy] : nil;
    }
    if (gSetIconTitleCache) { @synchronized(gSetIconTitleCache) { [gSetIconTitleCache removeAllObjects]; } }
    LKTClearThemeImageCaches();
    LKTInstallSettingsHooks();
    LKTInstallSeparatorHooks();
    BOOL sepNow = LKTReadBool(CFSTR("RemoveSeparators"));
    if (sepNow != gRemoveSeparators) {
        gRemoveSeparators = sepNow;
        LKTRefreshSeparatorsAfterToggle(sepNow);
    }
    gDiagIndexDumpCache = nil;
    gShareTraceEnabled = LKTReadBool(CFSTR("Diagnostics")) ? YES : NO;
    gLKTCfgMs = (CFAbsoluteTimeGetCurrent() - tCfg0) * 1000.0;
    LKTWriteDiag();
}

// ---------- 沙盒扩展（App 进程尝试直接读取 /var/jb 主题目录） ----------
typedef char *(*LKTSandboxIssueFileFn)(const char *, const char *, uint32_t);
typedef int64_t (*LKTSandboxConsumeFn)(const char *);
static void LKTAllowSandboxPaths(void) {
    static BOOL tried = NO;
    if (tried) return;
    tried = YES;
    LKTSandboxIssueFileFn issue = NULL;
    LKTSandboxConsumeFn consume = NULL;
    void *h = dlopen("/usr/lib/system/libsystem_sandbox.dylib", RTLD_LAZY);
    if (!h) h = dlopen("/var/jb/usr/lib/libsystem_sandbox.dylib", RTLD_LAZY);
    if (h) {
        issue = (LKTSandboxIssueFileFn)dlsym(h, "sandbox_extension_issue_file");
        consume = (LKTSandboxConsumeFn)dlsym(h, "sandbox_extension_consume");
    }
    if (!issue) issue = (LKTSandboxIssueFileFn)dlsym(RTLD_DEFAULT, "sandbox_extension_issue_file");
    if (!consume) consume = (LKTSandboxConsumeFn)dlsym(RTLD_DEFAULT, "sandbox_extension_consume");
    if (!issue || !consume) return;
    NSArray<NSString *> *paths = @[
        @"/var/jb",
        @"/var/jb/Library",
        @"/var/jb/Library/LowKeyTheme",
        @"/var/jb/Library/LowKeyTheme/Themes",
        @"/var/jb/Library/LowKeyTheme/current.plist",
        @"/var/jb/var/mobile/Library/Preferences",
        @"/var/mobile/Library/Application Support/LowKeyTheme",
        @"/var/mobile/Library/Preferences"
    ];
    for (NSString *p in paths) {
        for (NSString *cls in @[@"com.apple.app-sandbox.read", @"com.apple.app-sandbox.read-write"]) {
            char *tok = issue(cls.UTF8String, p.UTF8String, 0);
            if (tok) {
                consume(tok);
                break;
            }
        }
    }
}

// ---------- 非核心进程诊断（App 内加载状态写入 diag/app_*.txt） ----------
// v1.7.75：冷启动快路径已把 Diagnostics 开关放进快照，不再为此读盘；
// 写文件改为后台串行队列异步执行，不占 App 冷启动/主线程时间。
static void LKTWriteAppDiag(NSString *tag) {
    if (gCoreProc) return;
    @try {
        BOOL diagOn = NO;
        if (gLKTLaunchCacheHit && gReloadCount <= 1) diagOn = gAppDiagEnabled;
        else diagOn = LKTReadBool(CFSTR("Diagnostics"));
        // v1.7.144：相册（Photos/MobileSlideShow）系统 App 沙盒更严，即使读不到诊断配置也强制写入，
        // 便于确认相册分享面板到底跑在哪个进程、配置/主题是否加载成功。
        if (!diagOn) {
            NSString *pn0 = gProcName ?: @"";
            if ([pn0 isEqualToString:@"Photos"] || [pn0 isEqualToString:@"MobileSlideShow"]) diagOn = YES;
        }
        if (!diagOn) return;
        NSString *mirror = LKTMirrorBaseDir();
        NSString *mirrorCfg = @"0";
        if (mirror.length && [[NSFileManager defaultManager] fileExistsAtPath:
            [mirror stringByAppendingPathComponent:@"config.plist"]]) mirrorCfg = @"1";
        NSArray *req = gUIReqNames ? [gUIReqNames copy] : @[];
        NSArray *miss = gUIMissNames ? [gUIMissNames copy] : @[];
        NSArray *itr = nil;
        @synchronized(gStats) { itr = [gShareIconTrace copy]; }
        if (req.count > 60) req = [req subarrayWithRange:NSMakeRange(req.count - 60, 60)];
        if (miss.count > 60) miss = [miss subarrayWithRange:NSMakeRange(miss.count - 60, 60)];
        NSMutableString *text = [NSMutableString stringWithFormat:
            @"ver=%s\ntag=%@\nproc=%@\nbid=%@\ncontainer=%@\nenabled=%d\nroots=%lu\nthemes=%@\nuiGlobal=%lu\nuiBundles=%lu\nmirrorCfg=%@\ncfgMs=%.0f\nctorMs=%.0f\ncacheHit=%d\nuireq=%@\nuimiss=%@\n",
            LKT_VERSION, tag ?: @"", gProcName ?: @"", gMainBid ?: @"",
            LKTAppContainerRoot() ?: @"-", gEnabled ? 1 : 0,
            (unsigned long)gThemeRoots.count,
            [gThemeRoots componentsJoinedByString:@"|"] ?: @"",
            (unsigned long)gUIGlobalIndex.count,
            (unsigned long)gUIBundleIndex.count, mirrorCfg,
            gLKTCfgMs, gLKTCtorMs, gLKTLaunchCacheHit ? 1 : 0,
            [req componentsJoinedByString:@","] ?: @"",
            [miss componentsJoinedByString:@","] ?: @""];
        [text appendFormat:@"shareHooks=uk%d shareui%d act%d cfg%d proxy%d apw%d helper%d trace%d sfui%d\n",
         gExtraUIKitHooksInited ? 1 : 0, gShareUIHooksInited ? 1 : 0,
         gShareActivityHooksInited ? 1 : 0, gShareCfgHooksInited ? 1 : 0,
         gAppProxyHooksInited ? 1 : 0, gAPWUtilHooksInited ? 1 : 0,
         gShareHelperHooksInited ? 1 : 0, gShareTraceEnabled ? 1 : 0,
         gSFUIActivityProviderHooksInited ? 1 : 0];
        if (itr.count > 0) {
            [text appendFormat:@"icontrace(%lu):\n", (unsigned long)itr.count];
            for (NSString *l in itr) [text appendFormat:@"  %@\n", l];
        }
        if (gShareClsDump.length > 0) {
            [text appendFormat:@"--- sharecls ---\n%@\n", gShareClsDump];
        }
        NSString *diagDir = LKT_DIAG_DIR;
        NSString *safeName = [(gProcName ?: @"app") stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
        NSString *path = [diagDir stringByAppendingPathComponent:
            [NSString stringWithFormat:@"app_%@.txt", safeName]];
        NSString *mirrorCopy = mirror ?: @"";
        static dispatch_queue_t sAppDiagQ = NULL;
        if (!sAppDiagQ) sAppDiagQ = dispatch_queue_create("com.yg.lowkeytheme.appdiag", DISPATCH_QUEUE_SERIAL);
        dispatch_async(sAppDiagQ, ^{
            @autoreleasepool {
                @try {
                    NSFileManager *fm = [NSFileManager defaultManager];
                    [fm createDirectoryAtPath:diagDir withIntermediateDirectories:YES attributes:nil error:NULL];
                    BOOL ok = [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
                    if (!ok && mirrorCopy.length) {
                        [fm createDirectoryAtPath:mirrorCopy withIntermediateDirectories:YES attributes:nil error:NULL];
                        [text writeToFile:[mirrorCopy stringByAppendingPathComponent:@"diag.txt"]
                               atomically:YES encoding:NSUTF8StringEncoding error:NULL];
                    }
                } @catch (NSException *e) { (void)e; }
            }
        });
    } @catch (NSException *e) { (void)e; }
}

// ---------- 容器镜像：SpringBoard 把 UI 主题复制到 App 沙盒容器，保证沙盒内可读 ----------
static NSString *LKTThemeDirectorySignature(void) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *root in gThemeRoots) {
        NSDictionary *attrs = [fm attributesOfItemAtPath:[root stringByAppendingPathComponent:@"theme.plist"] error:NULL];
        NSDate *mod = attrs[NSFileModificationDate];
        [parts addObject:[NSString stringWithFormat:@"%@|%@|%lu", root.lastPathComponent,
            mod ? @((long long)mod.timeIntervalSince1970) : @"0", (unsigned long)LKTUICount()]];
    }
    NSString *sepFlag = LKTReadBool(CFSTR("RemoveSeparators")) ? @"sep1" : @"sep0";
    if (parts.count) [parts addObject:sepFlag];
    return parts.count ? [parts componentsJoinedByString:@";"] : sepFlag;
}

static void LKTMirrorContainer(NSString *container, NSArray<NSString *> *roots, NSString *sig) {
    if (container.length == 0) return;
    @try {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *base = [container stringByAppendingPathComponent:@"Library/Caches/LowKeyTheme"];
        NSString *verPath = [base stringByAppendingPathComponent:@"mirror.version"];
        NSString *themesDir = [base stringByAppendingPathComponent:@"Themes"];
        NSString *oldSig = [NSString stringWithContentsOfFile:verPath encoding:NSUTF8StringEncoding error:NULL];
        BOOL themesOk = YES;
        for (NSString *root in roots) {
            if (![fm fileExistsAtPath:[themesDir stringByAppendingPathComponent:root.lastPathComponent]]) {
                themesOk = NO;
                break;
            }
        }
        if (oldSig && [oldSig isEqualToString:sig] && themesOk) return;
        [fm createDirectoryAtPath:base withIntermediateDirectories:YES attributes:nil error:NULL];
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (NSString *root in roots) [names addObject:root.lastPathComponent];
        NSDictionary *cfg = @{ @"Enabled": @(gEnabled && roots.count > 0),
                               @"LKTThemes": names,
                               @"LKTTheme": names.firstObject ?: @"",
                               @"Diagnostics": @(LKTReadBool(CFSTR("Diagnostics"))),
                               @"RemoveSeparators": @(LKTReadBool(CFSTR("RemoveSeparators"))) };
        [cfg writeToFile:[base stringByAppendingPathComponent:@"config.plist"] atomically:YES];
        if (roots.count) {
            NSString *stage = [base stringByAppendingPathComponent:@"Themes.new"];
            [fm removeItemAtPath:stage error:NULL];
            [fm createDirectoryAtPath:stage withIntermediateDirectories:YES attributes:nil error:NULL];
            NSArray<NSString *> *subs = @[@"UIImages", @"UI", @"Bundles", @"Folders",
                                          @"IconBundles", @"Icons",
                                          @"Mask", @"Masks", @"IconMask", @"MaskImages", @"theme.plist"];
            for (NSString *root in roots) {
                NSString *dstRoot = [stage stringByAppendingPathComponent:root.lastPathComponent];
                [fm createDirectoryAtPath:dstRoot withIntermediateDirectories:YES attributes:nil error:NULL];
                for (NSString *sub in subs) {
                    NSString *src = [root stringByAppendingPathComponent:sub];
                    BOOL isDir = NO;
                    if (![fm fileExistsAtPath:src isDirectory:&isDir]) continue;
                    NSString *dst = [dstRoot stringByAppendingPathComponent:sub];
                    [fm copyItemAtPath:src toPath:dst error:NULL];
                }
            }
            [fm removeItemAtPath:themesDir error:NULL];
            [fm moveItemAtPath:stage toPath:themesDir error:NULL];
        } else {
            [fm removeItemAtPath:themesDir error:NULL];
        }
        [sig writeToFile:verPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    } @catch (NSException *e) { (void)e; }
}

static NSArray<NSString *> *LKTMirrorContainers(BOOL onlyRequested) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *baseDir in @[@"/var/mobile/Containers/Data/Application",
                                @"/var/mobile/Containers/Data/PluginKitPlugin"]) {
        for (NSString *uuid in [fm contentsOfDirectoryAtPath:baseDir error:NULL]) {
            if (uuid.length == 0 || [uuid hasPrefix:@"."]) continue;
            NSString *c = [baseDir stringByAppendingPathComponent:uuid];
            NSString *base = [c stringByAppendingPathComponent:@"Library/Caches/LowKeyTheme"];
            if (onlyRequested) {
                if ([fm fileExistsAtPath:[base stringByAppendingPathComponent:@".need_mirror"]]) [out addObject:c];
            } else {
                if ([fm fileExistsAtPath:[base stringByAppendingPathComponent:@".mirror_inuse"]]) [out addObject:c];
            }
        }
    }
    return out;
}

static void LKTRefreshMirrors(BOOL onlyRequested) {
    @try {
        NSArray<NSString *> *containers = LKTMirrorContainers(onlyRequested);
        if (containers.count == 0) return;
        NSString *sig = LKTThemeDirectorySignature();
        NSArray<NSString *> *roots = gThemeRoots ?: @[];
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *c in containers) {
            LKTMirrorContainer(c, roots, sig);
            LKTWriteMirrorIndexCacheForContainer(c);
            if (onlyRequested) {
                NSString *base = [c stringByAppendingPathComponent:@"Library/Caches/LowKeyTheme"];
                [fm removeItemAtPath:[base stringByAppendingPathComponent:@".need_mirror"] error:NULL];
                [@"1" writeToFile:[base stringByAppendingPathComponent:@".mirror_inuse"]
                       atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            }
        }
        notify_post(LKT_MIRROR_READY_NAME);
    } @catch (NSException *e) { (void)e; }
}

static BOOL gMirrorServerInstalled = NO;
static void LKTMirrorReqNotification(CFNotificationCenterRef center, void *observer, CFStringRef name,
                                     const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool { LKTRefreshMirrors(YES); }
    });
}

static void LKTInstallMirrorServer(void) {
    if (gMirrorServerInstalled) return;
    gMirrorServerInstalled = YES;
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
        LKTMirrorReqNotification, CFSTR(LKT_MIRROR_REQ_NAME), NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately);
    // v1.7.74：SpringBoard 刚构建完索引就立刻把缓存预热到所有已镜像过的 App 容器，
    // 这样升级后第一次打开 App 也能直接命中缓存（不用等 3 秒后的完整镜像刷新）。
    // v1.7.107：推迟到 SpringBoard 启动稳定后再做镜像/预写缓存，
    // 避免启动阶段大量磁盘 I/O 与其它插件（如 AppTools）的启动校验抢窗口。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10.0 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        @autoreleasepool {
            NSArray<NSString *> *cs = LKTMirrorContainers(NO);
            for (NSString *c in cs) LKTWriteMirrorIndexCacheForContainer(c);
        }
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15.0 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        @autoreleasepool {
            LKTRefreshMirrors(YES);
            LKTRefreshMirrors(NO);
        }
    });
}

static void LKTRequestAppMirror(void) {
    NSString *base = LKTMirrorBaseDir();
    if (base.length == 0) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:base withIntermediateDirectories:YES attributes:nil error:NULL];
    [@"1" writeToFile:[base stringByAppendingPathComponent:@".need_mirror"]
           atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    notify_post(LKT_MIRROR_REQ_NAME);
}

static void LKTMirrorReadyNotification(CFNotificationCenterRef center, void *observer, CFStringRef name,
                                       const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool {
            LKTLoadConfig();
            LKTWriteAppDiag(@"mirror_ready");
        }
    });
}

static UIColor *LKTColor(NSString *key, UIColor *fallback) {
    if (gThemeRoots.count == 0 || !gColors) return fallback;
    // v1.7.121：配色在配置加载时已预解析成 UIColor 表，这里只做一次不可变字典查找（UIColor 热路径高频调用）
    UIColor *c = gResolvedColors[key];
    if (c) return c;
    return LKTHexColor(gColors[key]) ?: fallback;
}

// ---------- 主题 UI 图片路径（UI / UIImages / Bundles 索引查找） ----------
// 分隔符不敏感键：BackgroundTask_hotspot / BackgroundTask-hotspot / BackgroundTask/hotspot 视为同一个
static NSString *LKTStripSep(NSString *key) {
    if (key.length == 0) return nil;
    NSMutableString *s = [NSMutableString stringWithString:key];
    for (NSString *sep in @[@"/", @"_", @"-", @" ", @"."]) {
        [s replaceOccurrencesOfString:sep withString:@"" options:0 range:NSMakeRange(0, s.length)];
    }
    return [s copy];
}

static void LKTUIStore(NSMutableDictionary<NSString *, NSString *> *d, NSString *key, NSString *full) {
    if (!d || key.length == 0 || full.length == 0) return;
    NSString *old = d[key];
    if (!old || LKTIconFileScore(old.lastPathComponent) <= LKTIconFileScore(full.lastPathComponent)) {
        d[key] = full;
    }
    NSString *alt = LKTStripSep(key);
    if (alt.length > 0 && ![alt isEqualToString:key]) {
        NSString *ak = [@"~" stringByAppendingString:alt];
        NSString *aold = d[ak];
        if (!aold || LKTIconFileScore(aold.lastPathComponent) <= LKTIconFileScore(full.lastPathComponent)) {
            d[ak] = full;
        }
    }
}

// 任意 bundle 兜底（主题图片资源可能归属主 App 或 springboard）：
// 系统请求的 bundleIdentifier 有时是私有/扩展 bundle，而主题把图放在主 App 或 springboard 目录下。
static NSString *LKTUILookupAnyBundle(NSString *key) {
    if (key.length < 2) return nil;
    static NSArray<NSString *> *prefer = nil;
    if (!prefer) prefer = @[@"com.apple.springboard", @"com.apple.preferences",
                            @"com.apple.preferences-ui-framework", @"com.apple.preferences-framework",
                            @"com.apple.uikit", @"com.apple.uikitcore", @"com.apple.mobileicons",
                            @"com.apple.controlcenter"];
    for (NSString *b in prefer) {
        NSString *p = gUIBundleIndex[b][key];
        if (p) return p;
    }
    NSArray<NSString *> *sorted = gSortedBundleIDs
        ?: [[gUIBundleIndex allKeys] sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *b in sorted) {
        NSString *p = gUIBundleIndex[b][key];
        if (p) return p;
    }
    return nil;
}

// App/Bundle 名归一：去 .app/.bundle/.framework 扩展名、去 com.apple. 前缀、只保留字母数字和中文。
static NSString *LKTAppNorm(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || s.length == 0) return nil;
    NSString *lo = s.lowercaseString;
    for (NSString *suf in @[@".app", @".bundle", @".framework", @".appex"]) {
        if ([lo hasSuffix:suf] && lo.length > suf.length) {
            lo = [lo substringToIndex:lo.length - suf.length];
            break;
        }
    }
    if ([lo hasPrefix:@"com.apple."]) lo = [lo substringFromIndex:10];
    NSMutableString *out = [NSMutableString string];
    for (NSUInteger i = 0; i < lo.length; i++) {
        unichar c = [lo characterAtIndex:i];
        if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c > 127) [out appendFormat:@"%C", c];
    }
    return out.length ? [out copy] : nil;
}

static NSArray<NSString *> *LKTCandidateKeysForApp(NSString *bid) {
    if (![bid isKindOfClass:[NSString class]] || bid.length == 0) return @[];
    NSString *low = bid.lowercaseString;
    if (!gAppKeyCache) gAppKeyCache = [NSMutableDictionary dictionary];
    NSArray<NSString *> *cached = nil;
    @synchronized(gAppKeyCache) { cached = gAppKeyCache[low]; }
    if (cached) return cached;
    NSMutableArray<NSString *> *arr = [NSMutableArray array];
    void (^add)(NSString *) = ^(NSString *k) {
        if ([k isKindOfClass:[NSString class]] && k.length > 0 && ![arr containsObject:k]) [arr addObject:k];
    };
    add(low);
    if ([low hasPrefix:@"com.apple."]) add([low substringFromIndex:10]);
    NSString *last = [low componentsSeparatedByString:@"."].lastObject;
    if (last.length) add(last);
    add(LKTAppNorm(low));
    for (NSString *suf in @[@".app", @".bundle"]) add([low stringByAppendingString:suf]);
    if (gMainBid.length && [low isEqualToString:gMainBid.lowercaseString]) {
        add(gMainExeNorm);
        add(gMainDisplayNorm);
    }
    cached = [arr copy];
    @synchronized(gAppKeyCache) { gAppKeyCache[low] = cached; }
    return cached;
}

static NSDictionary<NSString *, NSString *> *LKTFindBundleUIMap(NSString *bid) {
    if (![bid isKindOfClass:[NSString class]] || bid.length == 0) return nil;
    for (NSString *k in LKTCandidateKeysForApp(bid)) {
        NSDictionary *d = gUIBundleIndex[k];
        if (d.count) return d;
        d = gUIFoldersIndex[k];
        if (d.count) return d;
        NSString *nk = LKTAppNorm(k);
        if (nk.length) {
            NSString *raw = gBundleNormMap[nk];
            if (raw) { d = gUIBundleIndex[raw]; if (d.count) return d; }
            raw = gFolderNormMap[nk];
            if (raw) { d = gUIFoldersIndex[raw]; if (d.count) return d; }
        }
    }
    return nil;
}

// v1.7.42：适配 AppTools（aReo）——它的桌面长按功能菜单、菜单图标与设置页资源都通过
// 自身 bundle（com.flex2areo.apptools / AppTools.bundle）的 imageNamed:inBundle: / pathForResource 加载。
// 之前核心进程（SpringBoard/Preferences）默认拦截非 Apple bundle，导致 AppTools 菜单图标与设置页
// 完全吃不到主题素材；这里把 AppTools 系列 bundle 加入白名单，让它和系统 bundle 一样按主题
// 全局 UIImages / Bundles 索引匹配（主题没有对应素材时自然保持原图，不会误替换）。
static BOOL LKTIsAppToolsBundle(NSString *bid) {
    if (![bid isKindOfClass:[NSString class]] || bid.length == 0) return NO;
    NSString *lb = bid.lowercaseString;
    return [lb rangeOfString:@"apptools"].location != NSNotFound ||
           [lb rangeOfString:@"flex2areo.apptools"].location != NSNotFound;
}
// v1.7.48：AppTools 自身的按钮/设置图标（ClearCache/CustomizeIcon/gear/xmark/doc/folder 等）全部
// 从 AppTools.bundle 加载。之前把 AppTools 整体放进“全局 UIImages 兜底”白名单，会让这些名字被
// 主题里同名系统图标意外替换（尺寸/墨色不同、UIButton 上可能变空白或错图），进而看起来像
// AppTools 菜单功能失效。这里 AppTools 只匹配主题里明确提供的 AppTools 专属 Bundle 目录
// （Bundles/AppTools.bundle、Bundles/com.flex2areo.apptools、Bundles/apptools 等）；
// 主题没有 AppTools 专属素材时一律保持 AppTools 原图，不抢全局同名图。
static NSString *LKTAppToolsThemedUIPath(NSString *key, NSString *altFull) {
    if (key.length == 0) return nil;
    for (NSString *b in @[@"com.flex2areo.apptools", @"apptools", @"apptools.bundle", @"com.flex2areo.apptools.bundle", @"com.apptools"]) {
        NSDictionary<NSString *, NSString *> *d = gUIBundleIndex[b];
        if (!d) continue;
        NSString *p = d[key];
        if (!p && altFull) p = d[altFull];
        if (p) return p;
    }
    return nil;
}

static BOOL LKTAllowsNonAppleBundle(NSString *bid) {
    if (![bid isKindOfClass:[NSString class]] || bid.length == 0) return YES;
    NSString *lb = bid.lowercaseString;
    if ([lb hasPrefix:@"com.apple."]) return YES;
    if (LKTIsAppToolsBundle(lb)) return YES;
    // 当前进程主 App / 键盘扩展自身 bundle：允许按资源名去主题全局 UIImages 匹配。
    // （SquidExtender 等键盘工具栏插件用 imageNamed:inBundle: 从自身/宿主 bundle 取 SF Symbol）
    NSString *mb = gMainBid.length ? gMainBid.lowercaseString : @"";
    if (mb.length == 0) {
        @try { mb = [NSBundle mainBundle].bundleIdentifier.lowercaseString ?: @""; } @catch (NSException *e) { (void)e; }
    }
    if (mb.length > 0 && [lb isEqualToString:mb]) return YES;
    // 第三方 App/扩展进程：资源名全局匹配主题 UIImages，
    // 让微信/电话/照片/文件以及第三方键盘扩展里的插件 UI 也能显示主题素材。
    // 设置/桌面进程仍走白名单，保护设置里各插件 PreferenceBundle 的通用 icon.png 不被误替换。
    if (!gCoreProc) return YES;
    return LKTFindBundleUIMap(bid) != nil;
}

static NSString *LKTUILookupKey(NSString *key, NSString *bid, NSString *mainBid) {
    if (key.length == 0) return nil;
    NSMutableArray<NSString *> *keys = [NSMutableArray arrayWithObject:key];
    NSString *alt = LKTStripSep(key);
    if (alt.length > 0 && ![alt isEqualToString:key]) {
        [keys addObject:[@"~" stringByAppendingString:alt]];
    }
    BOOL mainIsNonAppleApp = (mainBid.length > 0 && ![mainBid.lowercaseString hasPrefix:@"com.apple."]);
    for (NSString *k in keys) {
        if (bid.length > 0) {
            NSString *p = LKTFindBundleUIMap(bid)[k];
            if (p) return p;
        }
        // 第三方 App 进程：优先用当前 App 的 Folders/Bundles
        if (mainIsNonAppleApp) {
            NSString *p = LKTFindBundleUIMap(mainBid)[k];
            if (p) return p;
        }
        NSString *p = gUIGlobalIndex[k];
        if (p) return p;
        if (mainBid.length > 0 && ![mainBid isEqualToString:bid]) {
            NSString *q = LKTFindBundleUIMap(mainBid)[k];
            if (q) return q;
        }
        // 第三方 App/第三方 bundle 不要落到任意系统 bundle（避免同名误替换）
        if (mainIsNonAppleApp) continue;
        if (bid.length > 0 && ![bid.lowercaseString hasPrefix:@"com.apple."]) continue;
        NSString *a = LKTUILookupAnyBundle(k);
        if (a) return a;
    }
    return nil;
}

// 通用占位名（每个插件 Prefs bundle 的图标都叫 icon.png；主题里的通用 icon.png 也常被存成 icon），
// 这类名字绝不能走全局/任意 bundle 兜底，否则设置里所有行都会被同一张图顶掉。
static BOOL LKTIsGenericImageKey(NSString *key) {
    if (![key isKindOfClass:[NSString class]] || key.length == 0) return NO;
    static NSSet<NSString *> *generic = nil;
    if (!generic) {
        generic = [NSSet setWithArray:@[@"icon", @"appicon", @"icon-large", @"icon-small",
                                        @"icon60", @"icon76", @"settings", @"settingsicon",
                                        @"placeholder", @"default", @"appicon60x60", @"iconimage"]];
    }
    return [generic containsObject:key.lowercaseString];
}

// v1.7.153：部分上架 App 的 bundleID 不是反向域名形态（典型：中国电信 iOS 版 bundleID 为 CtClient，不含点号）。
// 旧逻辑用“bundleID 必须含点号”来防通用占位名 icon.png 误命中，结果把 CtClient 整个挡在主题图标之外。
// 现在只拦通用占位名；无点号 ID 仅在能确认是真实 App / 命中已知别名 / 主题里确有同名图标时放行。
static NSArray<NSString *> *LKTIconBundleAliasGroup(NSString *key) {
    if (![key isKindOfClass:[NSString class]] || key.length == 0) return nil;
    static NSArray<NSArray<NSString *> *> *groups = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // 中国电信：App Store 实际 bundleID 为 CtClient；很多主题（含安卓移植）按 com.ct.client 命名图标，双向兼容。
        groups = @[
            @[@"ctclient", @"com.ct.client", @"com.chinatelecom.client", @"com.ctclient",
              @"ct_client", @"ct-client", @"中国电信", @"中国电信营业厅", @"电信营业厅", @"电信"],
        ];
    });
    NSString *low = key.lowercaseString;
    for (NSArray<NSString *> *g in groups) {
        if ([g containsObject:low]) return g;
    }
    return nil;
}

static BOOL LKTIsNonGenericIconBundleKey(NSString *bundleID) {
    if (![bundleID isKindOfClass:[NSString class]] || bundleID.length < 3) return NO;
    NSString *key = bundleID.lowercaseString;
    if (LKTIsGenericImageKey(key)) return NO;
    if ([key rangeOfString:@"/"].location != NSNotFound || [key rangeOfString:@" "].location != NSNotFound) return NO;
    if ([key rangeOfString:@"."].location != NSNotFound) return YES;
    // 无点号 ID：已知别名直接放行
    if (LKTIconBundleAliasGroup(key)) return YES;
    // 主题索引里存在精确同名图标（如 CtClient.png）也放行
    if (gIconIndex && gIconIndex[key]) return YES;
    // 兜底：LSApplicationProxy 能解析到已安装 App（供本地化名/直接探测路径使用）
    static NSMutableDictionary<NSString *, NSNumber *> *realCache = nil;
    NSNumber *cached = nil;
    @synchronized([NSValue class]) { cached = realCache[key]; }
    if (cached) return cached.boolValue;
    BOOL real = NO;
    @try {
        Class LSCls = NSClassFromString(@"LSApplicationProxy");
        SEL sp = NSSelectorFromString(@"applicationProxyForIdentifier:");
        if (LSCls && [LSCls respondsToSelector:sp]) {
            id proxy = ((id (*)(id, SEL, id))objc_msgSend)((id)LSCls, sp, bundleID);
            if (proxy) real = YES;
        }
    } @catch (NSException *e) { (void)e; }
    @synchronized([NSValue class]) {
        if (!realCache) realCache = [NSMutableDictionary dictionary];
        if (realCache.count > 500) [realCache removeAllObjects];
        realCache[key] = @(real);
    }
    return real;
}

static NSString *LKTScreenRecordUIHit(NSString *name, NSString *bid);

static NSString *LKTUIPathForNameInBundleOptUnsafe(NSString *name, NSString *bundleID, BOOL allowMask) {
    if (gWeTypeExtProcess) return nil; // v1.7.101：微信输入法键盘扩展保持原生图标
    if (gPanelBypass || gThemeRoots.count == 0 || ![name isKindOfClass:[NSString class]] || name.length == 0) return nil;
    // 图标遮罩资源（AppIconMask / IconMask）：直接重定向到主题遮罩，
    // 让系统用主题的遮罩形状去裁切图标（缺角 / 自定义形状）。
    NSString *last = [name lastPathComponent];
    if (allowMask && LKTIsGenericMaskName(last) && gMaskIndex[@"*"]) {
        return gMaskIndex[@"*"];
    }
    if (gUIGlobalIndex.count == 0 && gUIBundleIndex.count == 0) return nil;

    NSString *bid = [bundleID isKindOfClass:[NSString class]] ? bundleID.lowercaseString : @"";
    NSString *mainBid = gMainBid.length ? gMainBid.lowercaseString : ([NSBundle mainBundle].bundleIdentifier.lowercaseString ?: @"");
    if (!LKTAllowsNonAppleBundle(bid)) return nil;

    // v1.7.107：AppTools 自身 UI/资源完全不替换（含设置页和上滑面板的激活状态图标），
    // 避免任何资源层 hook 干扰 AppTools 的授权校验与面板逻辑。
    if (LKTIsAppToolsBundle(bid)) return nil;

    // 通用占位名（icon / appicon 等）：只允许「明确请求的系统 bundle + 该 bundle 目录里确有同名图」，
    // 不做全局或任意 bundle 兜底，避免把设置里各插件行的 icon 全换成主题里的同一张图。
    NSString *genericKey = LKTNormalizeIconName(last);
    if (genericKey.length > 0 && LKTIsGenericImageKey(genericKey)) {
        if (bid.length == 0 || ![bid hasPrefix:@"com.apple."]) return nil;
        NSString *p = gUIBundleIndex[bid][genericKey];
        if (p) return p;
        NSString *altKey = LKTStripSep(genericKey);
        return gUIBundleIndex[bid][[@"~" stringByAppendingString:altKey]];
    }

    // 候选名（资源目录里的层级名 "Group/Name" 在
    // 主题中被存成 "Group_Name@3x.png"，所以先把 "/" 换成 "_" 再查；同时保留原名和
    // 末段名兜底，兼容旧式扁平命名与真实文件路径）。
    NSMutableArray<NSString *> *cands = [NSMutableArray array];
    void (^addCand)(NSString *) = ^(NSString *c) {
        if (c.length == 0) return;
        if (![cands containsObject:c]) [cands addObject:c];
    };
    addCand(name);
    NSString *fmt = [name stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
    addCand(fmt);
    addCand(last);
    // 反斜杠/冒号等异常分隔符也做同样归一（极少见）
    if ([name rangeOfString:@":"].location != NSNotFound) {
        addCand([name stringByReplacingOccurrencesOfString:@":" withString:@"_"]);
    }
    // iOS 16 控制中心/系统模块资源用反向域名式资源名（如 com.apple.control-center.ConnectivityModule），
    // 旧主题里常只存短名（Connectivity / ConnectivityModule），这里追加末段与去 Module 后缀候选。
    if ([name hasPrefix:@"com.apple."]) {
        NSString *tail = [name componentsSeparatedByString:@"."].lastObject;
        if (tail.length > 0 && ![tail isEqualToString:name]) {
            addCand(tail);
            if ([tail hasSuffix:@"Module"] && tail.length > 6) {
                addCand([tail substringToIndex:tail.length - 6]);
            }
        }
    }
    // 资源目录 rendition 名常带尺寸/后缀（phone-60.png / CalendarMonth-120.png / camera-87-settings.png），
    // 主题文件可能只存基础名，这里追加去掉纯数字分段的候选。
    NSString *extLow = name.pathExtension.lowercaseString;
    if ([extLow isEqualToString:@"png"] || [extLow isEqualToString:@"pdf"] ||
        [extLow isEqualToString:@"svg"] || [extLow isEqualToString:@"jpg"] ||
        [extLow isEqualToString:@"jpeg"]) {
        NSString *stem = name.stringByDeletingPathExtension;
        addCand(stem);
        NSArray<NSString *> *parts = [stem componentsSeparatedByString:@"-"];
        if (parts.count > 1) {
            NSMutableArray<NSString *> *keep = [NSMutableArray array];
            for (NSString *pt in parts) {
                BOOL allDigits = pt.length > 0;
                for (NSUInteger i = 0; i < pt.length; i++) {
                    unichar ch = [pt characterAtIndex:i];
                    if (ch < '0' || ch > '9') { allDigits = NO; break; }
                }
                if (!allDigits) [keep addObject:pt];
            }
            if (keep.count > 0 && keep.count < parts.count) {
                addCand([keep componentsJoinedByString:@"-"]);
            }
        }
    }
    for (NSString *c in cands) {
        NSString *key = LKTNormalizeIconName(c);
        NSString *p = LKTUILookupKey(key, bid, mainBid);
        if (p) return p;
    }
    // v1.7.151：录屏通知/灵动岛的 UI 素材按资源名或 bundle 目录名兜底（仅录屏相关）
    NSString *recPath = nil;
    @try { recPath = LKTScreenRecordUIHit(name, bid); } @catch (NSException *e) { recPath = nil; }
    if (recPath.length) return recPath;
    return nil;
}

static NSString *LKTUIPathForNameInBundleOpt(NSString *name, NSString *bundleID, BOOL allowMask) {
    if (gPanelBypass) return nil;
    if (gWeTypeExtProcess || gThemeRoots.count == 0) return nil;
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return nil;
    if (gUIGlobalIndex.count == 0 && gUIBundleIndex.count == 0 && gMaskIndex.count == 0) return nil;
    // v1.7.121：缓存每次图片名查找的最终结果（含未命中 NSNull）。之前每个 SF Symbol/图片名
    // 都要把 "/" 换 "_"、拆 pathExtension、生成候选数组并层层查索引，滚动/启动时 CPU 占用高。
    NSString *bidKey = [bundleID isKindOfClass:[NSString class]] ? (NSString *)bundleID : @"";
    NSString *lookupKey = [NSString stringWithFormat:@"%@|%@|%d", name, bidKey, allowMask ? 1 : 0];
    id cv = nil;
    @synchronized([NSValue class]) {
        cv = gUIPathLookupCache[lookupKey];
    }
    if (cv) return [cv isKindOfClass:[NSString class]] ? (NSString *)cv : nil;
    NSString *p = nil;
    @try {
        p = LKTUIPathForNameInBundleOptUnsafe(name, bundleID, allowMask);
    } @catch (NSException *e) { p = nil; }
    @synchronized([NSValue class]) {
        if (!gUIPathLookupCache) gUIPathLookupCache = [NSMutableDictionary dictionary];
        if (gUIPathLookupCache.count > 6000) [gUIPathLookupCache removeAllObjects];
        gUIPathLookupCache[lookupKey] = p ?: (id)[NSNull null];
    }
    return p;
}

static NSString *LKTUIPathForNameInBundle(NSString *name, NSString *bundleID) {
    return LKTUIPathForNameInBundleOpt(name, bundleID, YES);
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
    if (!LKTIsNonGenericIconBundleKey(bundleID)) return NO;
    NSString *key = bundleID.lowercaseString;
    if (gIconIndex[key]) return YES;
    NSArray<NSString *> *aliases = LKTIconBundleAliasGroup(key);
    for (NSString *a in aliases) {
        if (gIconIndex[a]) return YES;
    }
    NSMutableArray<NSString *> *probeIDs = [NSMutableArray arrayWithObject:bundleID];
    for (NSString *a in aliases) {
        if (![probeIDs containsObject:a]) [probeIDs addObject:a];
        if (![probeIDs containsObject:a.lowercaseString]) [probeIDs addObject:a.lowercaseString];
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *suffixes = @[@"@3x.png", @"-large.png", @"@2x.png", @".png"];
    for (NSString *root in gThemeRoots) {
        for (NSString *sub in @[@"Icons", @"IconBundles"]) {
            NSString *dir = [root stringByAppendingPathComponent:sub];
            for (NSString *pid in probeIDs) {
                for (NSString *suf in suffixes) {
                    NSString *p = [dir stringByAppendingPathComponent:[pid stringByAppendingString:suf]];
                    if ([fm fileExistsAtPath:p]) return YES;
                }
            }
        }
    }
    return NO;
}

// ---------- 自定义图标：长按进入编辑后双击图标替换 ----------
// ================= v1.7.152：图标覆盖（手动指定图标持久化） =================
// 按 bundleID 记录手动选择的图标：
//   - 普通路径：替换为该图标文件（主题内的某个变体图标）
//   - "Original-<bid>"：恢复系统原图标（跳过主题/自定义替换）
// 这里使用独立的 IconOverrides.plist 持久化，避免和主题索引缓存互相影响。
static NSMutableDictionary<NSString *, NSString *> *gIconOverrides = nil; // bid.lowercase -> path/Original-bid
static NSInteger gIconOverrideGen = 0;

static void LKTLoadIconOverridesLocked(void) {
    if (gIconOverrides) return;
    gIconOverrides = [NSMutableDictionary dictionary];
    @try {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:LKT_ICON_OVERRIDES_PATH];
        if ([d isKindOfClass:[NSDictionary class]]) {
            for (id k in d) {
                id v = d[k];
                if ([k isKindOfClass:[NSString class]] && [v isKindOfClass:[NSString class]] && ((NSString *)v).length) {
                    gIconOverrides[((NSString *)k).lowercaseString] = v;
                }
            }
        }
    } @catch (NSException *e) { (void)e; }
}

static void LKTLoadIconOverrides(void) {
    @synchronized([NSValue class]) { LKTLoadIconOverridesLocked(); }
}

static NSString *LKTIconOverridePathForBundle(NSString *bid) {
    if (![bid isKindOfClass:[NSString class]] || bid.length == 0) return nil;
    NSString *key = bid.lowercaseString;
    @synchronized([NSValue class]) {
        LKTLoadIconOverridesLocked();
        NSString *v = gIconOverrides[key];
        if (v) return v;
        for (NSString *a in LKTIconBundleAliasGroup(key)) {
            v = gIconOverrides[a];
            if (v) return v;
        }
        return nil;
    }
}

static BOOL LKTIsOriginalIconOverride(NSString *p) {
    return [p isKindOfClass:[NSString class]] && [p hasPrefix:@"Original-"];
}

static BOOL LKTSaveIconOverridesLocked(void) {
    BOOL ok = NO;
    @try {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *dir = [LKT_ICON_OVERRIDES_PATH stringByDeletingLastPathComponent];
        if (![fm fileExistsAtPath:dir]) {
            [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
            chmod(dir.fileSystemRepresentation, 0755);
        }
        NSDictionary *dict = gIconOverrides ? [gIconOverrides copy] : @{};
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:dict
                                                                  format:NSPropertyListBinaryFormat_v1_0
                                                                 options:0 error:NULL];
        if (!data) {
            data = [NSPropertyListSerialization dataWithPropertyList:dict
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0 error:NULL];
        }
        if (data) {
            ok = [data writeToFile:LKT_ICON_OVERRIDES_PATH atomically:YES];
            if (ok) chmod(LKT_ICON_OVERRIDES_PATH.fileSystemRepresentation, 0644);
        }
    } @catch (NSException *e) { ok = NO; }
    return ok;
}

// 覆盖变化后清掉所有按 bundle 缓存的结果图/路径，并让 masked: 缓存键换代号（旧图继续被 gImageKeep 持有，避免 UAF）
static void LKTIconOverrideDidChange(NSString *bid) {
    (void)bid;
    gIconOverrideGen++;
    @synchronized([NSValue class]) {
        if (gIconResultCache) [gIconResultCache removeAllObjects];
        if (gPathCache) [gPathCache removeAllObjects];
        if (gAppIconPathCache) [gAppIconPathCache removeAllObjects];
        if (gAltIconCache) [gAltIconCache removeAllObjects];
    }
    if (gImageCache) [gImageCache removeAllObjects];
}

static void LKTSetIconOverridePath(NSString *path, NSString *bid) {
    if (![bid isKindOfClass:[NSString class]] || bid.length == 0) return;
    NSString *key = bid.lowercaseString;
    @synchronized([NSValue class]) {
        LKTLoadIconOverridesLocked();
        if (!gIconOverrides) gIconOverrides = [NSMutableDictionary dictionary];
        if (path.length == 0) [gIconOverrides removeObjectForKey:key];
        else gIconOverrides[key] = path;
        LKTSaveIconOverridesLocked();
    }
    LKTIconOverrideDidChange(bid);
}

// 按 bundleID 取最终生效的图标路径（覆盖优先；Original- 返回 nil 表示绕过主题）。
static NSString *LKTIconfFileOverridePath(NSString *bid) {
    NSString *ov = LKTIconOverridePathForBundle(bid);
    if (!ov) return nil;
    if (LKTIsOriginalIconOverride(ov)) return nil;
    if ([[NSFileManager defaultManager] fileExistsAtPath:ov]) return ov;
    return nil;
}

// 只读取本插件自己维护的 CustomIcons 目录。
static NSString *LKTCustomIconPathForBundle(NSString *bundleID) {
    if (![bundleID isKindOfClass:[NSString class]] || bundleID.length == 0) return nil;
    if ([bundleID rangeOfString:@"/"].location != NSNotFound ||
        [bundleID rangeOfString:@".."].location != NSNotFound) return nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *names = @[bundleID, bundleID.lowercaseString];
    NSArray<NSString *> *suffixes = @[@"@3x.png", @"@2x.png", @".png", @".jpg", @".jpeg"];
    for (NSString *name in names) {
        for (NSString *suf in suffixes) {
            NSString *p = [LKT_CUSTOM_ICONS_DIR stringByAppendingPathComponent:[name stringByAppendingString:suf]];
            if ([fm fileExistsAtPath:p]) return p;
        }
    }
    return nil;
}

static UIImage *LKTIconForBundle(NSString *bundleID) {
    if (![bundleID isKindOfClass:[NSString class]] || bundleID.length == 0) return nil;
    NSString *key = bundleID.lowercaseString;
    // v1.7.153：不再要求 bundleID 必须含点号——中国电信 bundleID 为 CtClient（无点号）。
    // 仍拦截 icon/appicon 等通用占位名；无点号 ID 需确认是真实 App / 已知别名 / 主题确有同名图标。
    if (!LKTIsNonGenericIconBundleKey(bundleID)) {
        LKTNoteIconReq(key, NO);
        return nil;
    }
    // v1.7.121：图标查找结果用持久字典缓存（命中与未命中都缓存），不再用会被内存压力驱逐的 NSCache，
    // 避免每次图标请求（尤其未命中主题的 App）都重读 custom icon plist / LSApplicationProxy / 磁盘探测。
    id cached = nil;
    @synchronized([NSValue class]) { cached = gIconResultCache[key]; }
    if (cached) return [cached isKindOfClass:[UIImage class]] ? (UIImage *)cached : nil;

    // v1.7.152：手动选过的图标优先于主题默认图标。
    // "Original-<bid>" 表示用户选择恢复系统原图（直接返回 nil，连自定义图标也跳过）。
    NSString *ovPath = LKTIconOverridePathForBundle(bundleID);
    if (ovPath) {
        if (LKTIsOriginalIconOverride(ovPath)) {
            @synchronized([NSValue class]) {
                if (!gIconResultCache) gIconResultCache = [NSMutableDictionary dictionary];
                gIconResultCache[key] = [NSNull null];
            }
            LKTNoteIconReq(key, NO);
            return nil;
        }
        if ([[NSFileManager defaultManager] fileExistsAtPath:ovPath]) {
            UIImage *ovImg = LKTLoadImageAtPath(ovPath, YES);
            if (ovImg) {
                @synchronized([NSValue class]) {
                    if (!gIconResultCache) gIconResultCache = [NSMutableDictionary dictionary];
                    if (gIconResultCache.count > 3000) [gIconResultCache removeAllObjects];
                    gIconResultCache[key] = ovImg;
                }
                LKTNoteIconReq(key, YES);
                gIconHits++;
                return ovImg;
            }
        }
    }

    // v1.7.38：自定义图标优先于主题图标（即使当前没启用任何主题也生效）。
    NSString *customPath = LKTCustomIconPathForBundle(bundleID);
    if (customPath) {
        UIImage *cimg = LKTLoadImageAtPath(customPath, YES);
        if (cimg) {
            @synchronized([NSValue class]) {
                if (!gIconResultCache) gIconResultCache = [NSMutableDictionary dictionary];
                if (gIconResultCache.count > 3000) [gIconResultCache removeAllObjects];
                gIconResultCache[key] = cimg;
            }
            LKTNoteIconReq(key, YES);
            gIconHits++;
            return cimg;
        }
    }
    if (gThemeRoots.count == 0) {
        @synchronized([NSValue class]) {
            if (!gIconResultCache) gIconResultCache = [NSMutableDictionary dictionary];
            gIconResultCache[key] = [NSNull null];
        }
        LKTNoteIconReq(key, NO);
        return nil;
    }

    NSString *path = gIconIndex[key];
    NSArray<NSString *> *aliasGroup = LKTIconBundleAliasGroup(key);
    // v1.7.153：中国电信等 ID 别名互查（CtClient ↔ com.ct.client）
    if (!path) {
        for (NSString *alias in aliasGroup) {
            NSString *ap = gIconIndex[alias];
            if (ap) { path = ap; break; }
        }
    }
    if (!path) {
        // 兜底：按启动顺序从后向前直接探测 Icons / IconBundles。
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray<NSString *> *suffixes = @[@"@3x.png", @"-large.png", @"@2x.png", @".png"];
        NSMutableArray<NSString *> *probeIDs = [NSMutableArray arrayWithObject:bundleID];
        for (NSString *a in aliasGroup) {
            if (![probeIDs containsObject:a]) [probeIDs addObject:a];
            if (![probeIDs containsObject:a.lowercaseString]) [probeIDs addObject:a.lowercaseString];
        }
        for (NSString *root in [[gThemeRoots reverseObjectEnumerator] allObjects]) {
            for (NSString *sub in @[@"Icons", @"IconBundles"]) {
                NSString *dir = [root stringByAppendingPathComponent:sub];
                for (NSString *pid in probeIDs) {
                    for (NSString *suf in suffixes) {
                        NSString *p = [dir stringByAppendingPathComponent:[pid stringByAppendingString:suf]];
                        if ([fm fileExistsAtPath:p]) { path = p; break; }
                    }
                    if (path) break;
                }
                if (path) break;
            }
            if (path) break;
        }
    }
    if (!path) {
        // 部分中文主题用 App 的显示名（如「中国电信.png」「微信.png」）而不是 bundleID 命名图标。
        // v1.7.49：不再只在核心进程做——分享面板等第三方 App 进程也走同一套图标替换，
        // 需要按 LSApplicationProxy 的本地化名称兜底查找（结果由图片缓存整体缓存）。
        @try {
            Class LSCls = NSClassFromString(@"LSApplicationProxy");
            if (LSCls) {
                id proxy = nil;
                SEL selProxy = NSSelectorFromString(@"applicationProxyForIdentifier:");
                if ([LSCls respondsToSelector:selProxy]) {
                    proxy = ((id (*)(id, SEL, id))objc_msgSend)((id)LSCls, selProxy, bundleID);
                }
                if (proxy) {
                    for (NSString *selName in @[@"localizedShortName", @"localizedName"]) {
                        SEL sl = NSSelectorFromString(selName);
                        if (![proxy respondsToSelector:sl]) continue;
                        id v = ((id (*)(id, SEL))objc_msgSend)(proxy, sl);
                        if (![v isKindOfClass:[NSString class]] || ((NSString *)v).length == 0) continue;
                        NSString *nk = LKTNormalizeIconName((NSString *)v);
                        if (nk.length == 0) continue;
                        NSString *np = gIconIndex[nk.lowercaseString];
                        if (np) { path = np; break; }
                    }
                }
            }
        } @catch (NSException *e) { (void)e; }
    }
    UIImage *img = path ? LKTLoadImageAtPath(path, YES) : nil;
    @synchronized([NSValue class]) {
        if (!gIconResultCache) gIconResultCache = [NSMutableDictionary dictionary];
        if (gIconResultCache.count > 3000) [gIconResultCache removeAllObjects];
        gIconResultCache[key] = img ?: (id)[NSNull null];
    }
    LKTNoteIconReq(key, img != nil);
    if (img) {
        gIconHits++;
        if (!gDiagHitWritten) {
            gDiagHitWritten = YES;
            LKTWriteDiag();
        }
    }
    return img;
}

// ================= v1.7.98：双击编辑图标——扫描某 App 在主题里的所有可用图标变体 =================
// 把主题 Icons/ + IconBundles/ 里所有匹配该 App 的图标
// （bundleID 命名、本地化显示名命名、以及 -alt/-2/-3 等变体）列成一个网格供用户选择。
// 返回去重后的图标文件路径数组（首个为主图标）。
static NSArray<NSString *> *LKTAltIconPathsForBundle(NSString *bundleID) {
    if (![bundleID isKindOfClass:[NSString class]] || bundleID.length == 0) return @[];
    @synchronized([NSValue class]) {
        NSArray *c = gAltIconCache[bundleID.lowercaseString];
        if (c) return c;
    }
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    @try {
        // 收集候选文件名键：bundleID、App 显示名（本地化名/短名）
        NSMutableSet<NSString *> *keys = [NSMutableSet set];
        [keys addObject:bundleID.lowercaseString];
        [keys addObject:[bundleID stringByDeletingPathExtension].lowercaseString];
        // v1.7.153：别名键（CtClient ↔ com.ct.client）加入变体扫描
        for (NSString *a in LKTIconBundleAliasGroup(bundleID.lowercaseString)) [keys addObject:a];
        Class LSCls = NSClassFromString(@"LSApplicationProxy");
        if (LSCls) {
            id proxy = nil;
            SEL sp = NSSelectorFromString(@"applicationProxyForIdentifier:");
            if ([LSCls respondsToSelector:sp]) {
                proxy = ((id (*)(id, SEL, id))objc_msgSend)((id)LSCls, sp, bundleID);
            }
            for (NSString *sn in @[@"localizedShortName", @"localizedName", @"bundleIdentifier"]) {
                if (!proxy || ![proxy respondsToSelector:NSSelectorFromString(sn)]) continue;
                id v = ((id (*)(id, SEL))objc_msgSend)(proxy, NSSelectorFromString(sn));
                if ([v isKindOfClass:[NSString class]] && ((NSString *)v).length > 0) {
                    NSString *nk = LKTNormalizeIconName((NSString *)v);
                    if (nk.length) [keys addObject:nk.lowercaseString];
                }
            }
        }
        NSFileManager *fm = [NSFileManager defaultManager];
        // gIconIndex 里精确匹配的放第一个（当前正在用的主图标）
        NSString *primary = gIconIndex[bundleID.lowercaseString];
        if (!primary) {
            for (NSString *a in LKTIconBundleAliasGroup(bundleID.lowercaseString)) {
                primary = gIconIndex[a];
                if (primary) break;
            }
        }
        if (primary && ![seen containsObject:primary]) { [result addObject:primary]; [seen addObject:primary]; }
        // 遍历主题 Icons / IconBundles 目录，收集所有变体
        for (NSString *root in gThemeRoots) {
            for (NSString *sub in @[@"IconBundles", @"Icons"]) {
                NSString *dir = [root stringByAppendingPathComponent:sub];
                NSArray<NSString *> *files = [fm contentsOfDirectoryAtPath:dir error:NULL];
                for (NSString *f in files) {
                    NSString *full = [dir stringByAppendingPathComponent:f];
                    BOOL isDir = NO;
                    if (![fm fileExistsAtPath:full isDirectory:&isDir] || isDir) continue;
                    NSString *ext = f.pathExtension.lowercaseString;
                    if (![ext isEqualToString:@"png"] && ![ext isEqualToString:@"jpg"] && ![ext isEqualToString:@"jpeg"]) continue;
                    if (LKTIsGenericMaskName(f)) continue;
                    NSString *base = LKTNormalizeIconName(f).lowercaseString;
                    if (base.length == 0) continue;
                    BOOL match = NO;
                    for (NSString *k in keys) {
                        if (k.length && ([base isEqualToString:k] || [base hasPrefix:[k stringByAppendingString:@"-"]] ||
                                         [base hasPrefix:[k stringByAppendingString:@"_"]] ||
                                         [base hasPrefix:[k stringByAppendingString:@" "]])) { match = YES; break; }
                    }
                    if (match && ![seen containsObject:full]) { [result addObject:full]; [seen addObject:full]; }
                }
            }
        }
    } @catch (NSException *e) { /* 失败返回已收集到的 */ }
    NSArray *out = [result copy];
    @synchronized([NSValue class]) {
        if (!gAltIconCache) gAltIconCache = [NSMutableDictionary dictionary];
        gAltIconCache[bundleID.lowercaseString] = out;
    }
    return out ?: @[];
}

// v1.7.152：扫描所有已启用主题里的全部图标文件（供“全部图标”页）
static NSArray<NSString *> *LKTAllThemeIconPaths(void) {
    @synchronized([NSValue class]) {
        NSArray *c = gAltIconCache[@"__lkt_all_theme_icons__"];
        if ([c isKindOfClass:[NSArray class]]) return c;
    }
    NSMutableArray<NSString *> *result = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    @try {
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *root in gThemeRoots) {
            for (NSString *sub in @[@"IconBundles", @"Icons"]) {
                NSString *dir = [root stringByAppendingPathComponent:sub];
                NSArray<NSString *> *files = [fm contentsOfDirectoryAtPath:dir error:NULL];
                for (NSString *f in files) {
                    @autoreleasepool {
                        if (f.length == 0 || [f hasPrefix:@"."]) continue;
                        NSString *ext = f.pathExtension.lowercaseString;
                        if (![ext isEqualToString:@"png"] && ![ext isEqualToString:@"jpg"] && ![ext isEqualToString:@"jpeg"]) continue;
                        if (LKTIsGenericMaskName(f)) continue;
                        NSString *full = [dir stringByAppendingPathComponent:f];
                        BOOL isDir = NO;
                        if (![fm fileExistsAtPath:full isDirectory:&isDir] || isDir) continue;
                        if (![seen containsObject:full]) { [seen addObject:full]; [result addObject:full]; }
                    }
                }
            }
        }
        [result sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
            return [a.lastPathComponent caseInsensitiveCompare:b.lastPathComponent];
        }];
    } @catch (NSException *e) { (void)e; }
    NSArray *out = [result copy] ?: @[];
    @synchronized([NSValue class]) {
        if (!gAltIconCache) gAltIconCache = [NSMutableDictionary dictionary];
        gAltIconCache[@"__lkt_all_theme_icons__"] = out;
    }
    return out;
}

// 取 App 显示名（用于图标替换面板标题）
static NSString *LKTAppDisplayNameForBundle(NSString *bid) {
    if (![bid isKindOfClass:[NSString class]] || bid.length == 0) return @"";
    NSString *name = nil;
    @try {
        Class LSCls = NSClassFromString(@"LSApplicationProxy");
        if (LSCls) {
            SEL sp = NSSelectorFromString(@"applicationProxyForIdentifier:");
            if ([LSCls respondsToSelector:sp]) {
                id proxy = ((id (*)(id, SEL, id))objc_msgSend)((id)LSCls, sp, bid);
                for (NSString *sn in @[@"localizedShortName", @"localizedName"]) {
                    if (!proxy || ![proxy respondsToSelector:NSSelectorFromString(sn)]) continue;
                    id v = ((id (*)(id, SEL))objc_msgSend)(proxy, NSSelectorFromString(sn));
                    if ([v isKindOfClass:[NSString class]] && ((NSString *)v).length) { name = (NSString *)v; break; }
                }
            }
        }
    } @catch (NSException *e) { (void)e; }
    return name.length ? name : bid;
}

// ---------- 主题 UI 图片按名称查找 ----------
// ================= 设置主列表图标 =================
// Preferences 进程里单独处理：
//   1) PKIconImageCache -imageForKey:  —— 设置主列表图标缓存
//   2) PSTableCell -setIcon:          —— 用 cell.text 匹配主题图片
// 主题图片来源固定为 Bundles/ 下的三个设置 bundle：
//   com.apple.preferences-ui-framework / com.apple.preferences-framework / com.apple.Preferences
// 文件名归一规则：@ 前截断（@3x/@2x）、-large 前截断、去扩展名。
static NSString *LKTSettingsIconKey(NSString *name) {
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return nil;
    // 设置行标题可能带首尾空白/换行，先裁掉（不影响 "@"/-large 截断规则）
    name = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (name.length == 0) return nil;
    NSString *stem = name.lastPathComponent;
    if (stem.length == 0) return nil;
    NSString *ext = stem.pathExtension.lowercaseString;
    if (ext.length > 0 && ([ext isEqualToString:@"png"] || [ext isEqualToString:@"jpg"] ||
        [ext isEqualToString:@"jpeg"] || [ext isEqualToString:@"pdf"] || [ext isEqualToString:@"svg"])) {
        stem = stem.stringByDeletingPathExtension;
    }
    NSRange r = [stem rangeOfString:@"@"];
    if (r.location != NSNotFound) stem = [stem substringToIndex:r.location];
    NSRange r2 = [stem rangeOfString:@"-large"];
    if (r2.location != NSNotFound) stem = [stem substringToIndex:r2.location];
    if (stem.length == 0) return nil;
    return stem.lowercaseString;
}

static CGFloat LKTCachedScreenScale(void);

static UIImage *LKTScaledImageToSize(UIImage *img, CGSize size) {
    if (!img || size.width <= 0.5 || size.height <= 0.5) return img;
    @try {
        if (fabs(img.size.width - size.width) < 0.6 && fabs(img.size.height - size.height) < 0.6) return img;
        // v1.7.120：结果缓存（源图 + 目标尺寸 + 缩放），设置列表/电池列表滚动时同一图标只重绘一次。
        CGFloat scale = LKTCachedScreenScale();
        NSString *ck = [NSString stringWithFormat:@"sc|%p|%.1fx%.1f|%.1fx%.1f@%.0f",
                        img, img.size.width, img.size.height, size.width, size.height, scale];
        UIImage *cached = nil;
        @synchronized([NSValue class]) { cached = gFitCache[ck]; }
        if ([cached isKindOfClass:[UIImage class]]) return cached;
        UIGraphicsBeginImageContextWithOptions(size, NO, scale);
        [img drawInRect:CGRectMake(0, 0, size.width, size.height)];
        UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        if (out) {
            @synchronized([NSValue class]) {
                if (!gFitCache) gFitCache = [NSMutableDictionary dictionary];
                if (gFitCache.count > (gLightProcess ? 240 : 3000)) [gFitCache removeAllObjects];
                gFitCache[ck] = out;
            }
            LKTKeepImage([NSString stringWithFormat:@"setscale|%p|%.1f", img, size.width], out);
            return out;
        }
    } @catch (NSException *e) { (void)e; }
    return img;
}

// 把主题图缩放到系统原图尺寸。
// 主题素材常是 500x500 的大图（如 UIActivityAirDrop、lock.rotation 的 SF Symbol 替换图），
// 直接返回会被系统按像素尺寸画出来，表现为「图标特别大」。这里按原图 point 尺寸等比缩放并居中。
// v1.7.32：结果按「源图指针 + 目标尺寸 + scale」缓存，避免 SpringBoard 启动时同一张图
// 被反复同步重绘导致启动超时（watchdog 杀进程 -> 黑屏循环）。
static CGFloat LKTCachedScreenScale(void) {
    static CGFloat s = 0;
    if (s <= 0.5) {
        if ([NSThread isMainThread]) {
            s = [UIScreen mainScreen].scale;
        }
        if (s <= 0.5) s = 3.0; // A16 等 @3x 机型兜底，避免非主线程访问 UIScreen
    }
    return s;
}

static UIImage *LKTScaleToFitSize(UIImage *img, CGSize size) {
    if (!img || size.width < 0.5 || size.height < 0.5) return img;
    if (img.size.width < 0.5 || img.size.height < 0.5) return img;
    if (fabs(img.size.width - size.width) < 0.75 && fabs(img.size.height - size.height) < 0.75) return img;
    // v1.7.39：防内存炸弹——主题图被要求放大到系统原图尺寸（剪贴板大图/照片可达 4000x3000）时
    // 一次位图就要上百 MB，直接触发 Jetsam。超过上限一律不缩放，直接用主题原图。
    CGFloat scale0 = LKTCachedScreenScale();
    double px = (double)size.width * (double)size.height * (double)scale0 * (double)scale0;
    // v1.7.51：扩展进程（键盘/分享 appex）之前完全不缩放，键盘工具栏主题图标直接按素材原始
    // 尺寸（如 60pt）绘制，明显偏大。改为只允许缩放小目标（<=128pt 且位图 <=40 万像素，
    // 单张约 1.5MB 以内），大图仍不缩放，避免扩展进程 Jetsam。
    if (gLightProcess) {
        if (size.width > 128.0 || size.height > 128.0 || px > 400000.0) return img;
    }
    if (px > 8000000.0) return img;                     // 普通进程上限约 8M 像素
    if (size.width > 4096.0 || size.height > 4096.0) return img;
    @try {
        CGFloat scale = scale0;
        NSString *ck = [NSString stringWithFormat:@"fit|%p|%.0fx%.0f|%.1fx%.1f@%.0f",
                        img, img.size.width, img.size.height, size.width, size.height, scale];
        UIImage *cached = nil;
        @synchronized([NSValue class]) {
            cached = gFitCache[ck];
        }
        if (cached) return cached;
        CGFloat sw = size.width / img.size.width;
        CGFloat sh = size.height / img.size.height;
        CGFloat k = MIN(sw, sh);
        CGFloat w = img.size.width * k, h = img.size.height * k;
        UIGraphicsBeginImageContextWithOptions(size, NO, scale);
        [img drawInRect:CGRectMake((size.width - w) / 2.0, (size.height - h) / 2.0, w, h)];
        UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        if (out) {
            @synchronized([NSValue class]) {
                if (!gFitCache) gFitCache = [NSMutableDictionary dictionary];
                NSUInteger fitMax = gLightProcess ? 80 : 2000;
                if (gFitCache.count > fitMax) {
                    // 极端情况防内存膨胀，直接清空重建
                    [gFitCache removeAllObjects];
                }
                gFitCache[ck] = out;
            }
            LKTKeepImage([NSString stringWithFormat:@"uifit|%p|%.1fx%.1f", img, size.width, size.height], out);
            return out;
        }
    } @catch (NSException *e) { (void)e; }
    return img;
}

// v1.7.41：状态栏 / 控制中心顶部等系统图标在系统里本身是 template 图（闹钟、方向锁定、SF Symbol 等），
// 系统按 tintColor（深色模式为白色）给它们着色。主题素材是带 alpha 的深色/白色字形 PNG，
// 之前直接返回原图（renderingMode=Automatic/Original）导致系统不再着色，图标被按素材像素画成黑色
// （应显示为白色）。这里在缩放后继承系统原图的 renderingMode=AlwaysTemplate。
static UIImage *LKTMakeTemplateImage(UIImage *img) {
    if (!img) return nil;
    @try {
        UIImage *tpl = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        if (tpl) return tpl;
    } @catch (NSException *e) { (void)e; }
    return img;
}

// v1.7.44：chevron 系列（chevron.left / chevron.right / chevron.compact.* 等）是系统原生 SF Symbol 导航箭头，
// SquidExtender 键盘工具栏等第三方插件的翻页按钮用 systemImageNamed: 加载它，按钮状态/点击行为依赖真正的
// SF Symbol 图。之前被主题里的普通 PNG 替换后，箭头既失去 symbol 属性（被画成浅灰小图），按钮也随之失效
// 无法点击。这里让 chevron 系列一律返回系统原生符号，与原生符号表现一致；其他符号仍按主题替换。
// v1.7.120：主屏底部「搜索」胶囊里的放大镜是系统 SF Symbol（magnifyingglass）。
// 主题的 line-系统全局UI 同名的 UIImages 素材是一枚白色圆形徽标，替换后搜索胶囊变成
// 「圆形主题图标 + 搜索」且把文字挤偏（用户截图对比图一/图二）。SpringBoard 内搜索相关
// 图标一律保留系统原生符号/图片。
static BOOL LKTIsSpringBoardSearchGlyphKey(NSString *name) {
    if (!gIsSpringBoardProc || ![name isKindOfClass:[NSString class]] || name.length == 0) return NO;
    // v1.7.121：热路径快速过滤——绝大多数名字首字母不在 m/s/a/3 范围，直接返回无需 lowercaseString 分配
    unichar c0 = [name characterAtIndex:0];
    if (c0 != '/' && c0 != 'm' && c0 != 'M' && c0 != 's' && c0 != 'S' &&
        c0 != 'a' && c0 != 'A' && c0 != '3') return NO;
    NSString *lo = name.lowercaseString;
    NSString *stem = lo.lastPathComponent;
    NSRange at = [stem rangeOfString:@"@"];
    if (at.location != NSNotFound) stem = [stem substringToIndex:at.location];
    NSRange lg = [stem rangeOfString:@"-large"];
    if (lg.location != NSNotFound) stem = [stem substringToIndex:lg.location];
    if ([stem.pathExtension isEqualToString:@"png"] || [stem.pathExtension isEqualToString:@"jpg"] ||
        [stem.pathExtension isEqualToString:@"jpeg"]) stem = stem.stringByDeletingPathExtension;
    if (stem.length == 0) return NO;
    if ([stem isEqualToString:@"magnifyingglass"] || [stem hasPrefix:@"magnifyingglass."]) return YES;
    if ([stem isEqualToString:@"search"] || [stem hasPrefix:@"search."]) return YES;
    if ([stem isEqualToString:@"spotlight"] || [stem hasPrefix:@"spotlight."]) return YES;
    if ([stem isEqualToString:@"a.magnify"]) return YES;
    if ([stem isEqualToString:@"3dtouch_menu_search"]) return YES;
    return NO;
}

static BOOL LKTSkipThemeForSymbolName(NSString *name) {
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return NO;
    // v1.7.121：先按首字符过滤：只有 SpringBoard 搜索图标与 chevron.* 需要跳过，
    // 其余绝大多数符号名（house/gearshape/heart 等）零字符串分配直接放行。
    unichar c0 = [name characterAtIndex:0];
    if (gIsSpringBoardProc && LKTIsSpringBoardSearchGlyphKey(name)) return YES;
    if (c0 != 'c' && c0 != 'C') return NO;
    NSString *lo = name.lowercaseString;
    if ([lo isEqualToString:@"chevron"]) return YES;
    if ([lo hasPrefix:@"chevron."] || [lo hasPrefix:@"chevron.compact"]) return YES;
    return NO;
}

static BOOL LKTInCallProcess(void) {
    return gInCallContextProc;
}

// v1.7.56：通话界面按钮图标使用的符号名。这些图标需要按主题素材自然尺寸显示；
// 通用规则会把偏大的主题图缩回系统原图尺寸，
// 导致静音/拨号键盘/免提等图标偏小，这里单独放行。
static BOOL LKTIsCallUISymbolName(NSString *name) {
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return NO;
    if (!LKTInCallProcess()) return NO;
    NSString *lo = name.lowercaseString;
    if ([lo isEqualToString:@"mic"] || [lo hasPrefix:@"mic."]) return YES;
    if ([lo isEqualToString:@"speaker"] || [lo hasPrefix:@"speaker."]) return YES;
    if ([lo hasPrefix:@"circle.grid.3x3"]) return YES;
    if ([lo hasPrefix:@"person.crop.circle"]) return YES;
    if ([lo hasPrefix:@"phone"]) return YES;
    if ([lo hasPrefix:@"plus.circle"]) return YES;
    if ([lo isEqualToString:@"plus"] || [lo hasPrefix:@"plus."]) return YES;
    if ([lo isEqualToString:@"video"] || [lo hasPrefix:@"video."]) return YES;
    if ([lo hasPrefix:@"waveform"]) return YES;
    if ([lo hasPrefix:@"person.badge.plus"]) return YES;
    if ([lo hasPrefix:@"record"]) return YES;
    if ([lo hasPrefix:@"smallcircle.fill.circle"]) return YES;
    return NO;
}

// v1.7.57：电话/通话相关主题素材不一定叫 SF Symbol 名，也可能是主题 Bundles/com.apple.InCallService
// 或 com.apple.mobilephone 里的自定义文件名（如 in-call-button-mute）。把命中这些主题目录的名字
// 也识别为通话素材，在 SpringBoard/InCallService 中保持自然尺寸。
static BOOL LKTIsCallRelatedThemeName(NSString *name) {
    if (!LKTInCallProcess()) return NO;
    // 通话界面进程本身（InCallService）全部按主题自然尺寸显示
    if (gCallProcess && ([gProcName rangeOfString:@"InCall"].location != NSNotFound ||
                         [gMainBid rangeOfString:@"InCall"].location != NSNotFound)) return YES;
    if (LKTIsCallUISymbolName(name)) return YES;
    NSString *k = LKTNormalizeIconName(name);
    if (k.length == 0) return NO;
    if ([k hasPrefix:@"in-call"] || [k hasPrefix:@"incall"] ||
        [k hasPrefix:@"call-button"] || [k hasPrefix:@"callbutton"]) return YES;
    NSString *a = LKTStripSep(k);
    NSString *alt = a.length ? [@"~" stringByAppendingString:a] : nil;
    for (NSString *b in gUIBundleIndex) {
        NSString *lb = b.lowercaseString;
        if ([lb rangeOfString:@"incall"].location == NSNotFound &&
            [lb rangeOfString:@"mobilephone"].location == NSNotFound) continue;
        NSDictionary<NSString *, NSString *> *d = gUIBundleIndex[b];
        if (d[k] || (alt && d[alt])) return YES;
    }
    return NO;
}

static UIImage *LKTTemplateAwareResultOpt(UIImage *themed, UIImage *orig, BOOL keepNatural) {
    if (!themed) return nil;
    if (orig && ![orig isKindOfClass:[UIImage class]]) orig = nil;
    // v1.7.43：只在「主题素材比系统原图小」时放大到系统尺寸（修复电话/通话界面素材偏小）；
    // 主题素材本身比系统原图大时保持主题自然尺寸，绝不再被系统原图尺寸反向缩小
    // （主题素材直接按自身尺寸显示，通话界面按钮图标更清晰）。
    UIImage *out = themed;
    if (orig) {
        CGFloat tw = themed.size.width, th = themed.size.height;
        CGFloat ow = orig.size.width, oh = orig.size.height;
        if (tw > 0.5 && th > 0.5 && ow > 0.5 && oh > 0.5) {
            CGFloat rmax = MAX(tw / ow, th / oh);
            CGFloat rmin = MIN(tw / ow, th / oh);
            // v1.7.47：主题素材比系统原图小 → 放大到系统尺寸（电话界面图标偏小修复）；
            // 主题素材比系统原图大很多（>1.6 倍且两轴都 >1.3 倍，如分享按钮 33x40pt vs 系统 20pt）
            // → 缩回系统尺寸，避免图标被画得巨大；只略大一点（≤1.6 倍）的保持主题自然尺寸，
            // 保持通话界面图标偏大的观感。
            // v1.7.61：keepNatural（通话/InCallService）时任何方向都不缩放，完全按主题素材自然尺寸，
            // 直接显示主题素材。
            // v1.7.63：即使 keepNatural（通话），主题素材比系统原图小时仍放大到原图尺寸
            // （如 circle.fill 主题 22.7pt vs 系统 28.7pt），比系统原图大的保持主题自然尺寸不缩小。
            BOOL tooSmall = (tw < ow - 0.5 && th < oh - 0.5);
            // v1.7.55：通话界面保持主题素材自然尺寸，不因比系统原图大而缩小
            BOOL tooBig = (!keepNatural && !gCallProcess && rmax > 1.6 && rmin > 1.3);
            if (tooSmall || tooBig) out = LKTScaleToFitSize(themed, orig.size);
        }
    }
    if (!out) out = themed;
    BOOL origTemplate = NO;
    if (orig) {
        if (orig.renderingMode == UIImageRenderingModeAlwaysTemplate) origTemplate = YES;
        else {
            @try {
                if ([orig respondsToSelector:@selector(isSymbolImage)] && orig.isSymbolImage) origTemplate = YES;
            } @catch (NSException *e) { (void)e; }
        }
    }
    if (origTemplate) out = LKTMakeTemplateImage(out);
    return out;
}

static UIImage *LKTTemplateAwareResult(UIImage *themed, UIImage *orig) {
    return LKTTemplateAwareResultOpt(themed, orig, NO);
}

// v1.7.62：通话界面图标尺寸排查日志。记录 InCallService / SpringBoard 中每个通话相关
// 图标素材的名称、主题素材尺寸(T)、系统原图尺寸(O)、最终返回尺寸(R)，写入容器
// Library/Caches/LowKeyTheme/calllog.txt（SpringBoard 写 diag/zz_calllog.txt），
// 便于诊断面板一并读取。
static BOOL LKTIsPureInCallProcess(void);
static NSMutableArray<NSString *> *gCallLogEntries = nil;
static NSString *gCallLogPath = nil;
static BOOL gCallLogFlushScheduled = NO;
static void LKTLogCallIconSizes(NSString *src, NSString *name, CGSize ts, CGSize os, CGSize rs) {
    // v1.7.72：只记录真正的通话进程（InCallService），且内存缓冲 + 异步延迟写盘，
    // 不再在 Phone App/SpringBoard 每次加载图标时同步原子写整个日志文件（那是打开电话、翻通话记录卡顿的根源）。
    if (!gEnabled || !LKTIsPureInCallProcess()) return;
    @try {
        NSString *entry = [NSString stringWithFormat:@"%@|%@|T=%.1fx%.1f|O=%.1fx%.1f|R=%.1fx%.1f|proc=%@",
            src ?: @"?", name ?: @"(nil)",
            (double)ts.width, (double)ts.height,
            (double)os.width, (double)os.height,
            (double)rs.width, (double)rs.height,
            gProcName ?: @"?"];
        @synchronized([NSNumber class]) {
            if (!gCallLogEntries) gCallLogEntries = [NSMutableArray array];
            NSString *last = gCallLogEntries.lastObject;
            if (!last || ![last isEqualToString:entry]) {
                if (gCallLogEntries.count > 300) [gCallLogEntries removeObjectAtIndex:0];
                [gCallLogEntries addObject:entry];
            }
            if (!gCallLogPath) {
                NSString *base = LKTMirrorBaseDir();
                if (base.length) gCallLogPath = [base stringByAppendingPathComponent:@"calllog.txt"];
            }
            if (gCallLogFlushScheduled || gCallLogPath.length == 0) return;
            gCallLogFlushScheduled = YES;
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)),
                       dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            @try {
                NSString *path = nil;
                NSString *text = nil;
                @synchronized([NSNumber class]) {
                    path = [gCallLogPath copy];
                    text = [gCallLogEntries componentsJoinedByString:@"\n"];
                    gCallLogFlushScheduled = NO;
                }
                if (path.length > 0 && text.length > 0) {
                    NSString *dir = [path stringByDeletingLastPathComponent];
                    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                        withIntermediateDirectories:YES attributes:nil error:NULL];
                    [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:NULL];
                }
            } @catch (NSException *e) { (void)e; }
        });
    } @catch (NSException *e) { (void)e; }
}
static void LKTLogCallIcon(NSString *src, NSString *name, UIImage *themed, UIImage *orig, UIImage *out) {
    if (!LKTInCallProcess() || !gEnabled) return;
    CGSize ts = themed ? themed.size : CGSizeZero;
    CGSize os = orig ? orig.size : CGSizeZero;
    CGSize rs = out ? out.size : CGSizeZero;
    LKTLogCallIconSizes(src, name, ts, os, rs);
}

// v1.7.45：CoreGlyphs（SF Symbol 单色字形库）里的图标在系统里一律按模板图（tintColor）着色。
// 控制中心顶部的闹钟、方向锁等模块图标走 CoreUI/CUINamedImage 或系统符号路径加载，拿到的原图
// orig 可能不是 AlwaysTemplate 或为 nil，1.7.41 只按 orig.renderingMode 判断会漏掉，主题 PNG 被按
// 黑色像素直接绘制（深色圆底上几乎看不见）。这里按资源名识别 CoreGlyphs 符号并强制 AlwaysTemplate。
// v1.7.46：上一版只查主题 Bundles/com.apple.coreglyphs 的索引，但主题把 alarm/lock.rotation 放在
// 全局 UIImages 目录（不在 coreglyphs 子目录），导致 1.7.45 的符号判定漏掉这两个图标，仍然被当成
// 普通 PNG 画成深色。这里补充：① 系统级状态栏占位符号名白名单；② 运行时用 systemImageNamed:
// 探测该名字是否是 SF Symbol（SF Symbol 在系统里一律是模板图），结果缓存避免重复开销。
// 调用点都在 hook 内（tLKTInHook 已置位），嵌套调用 systemImageNamed: 会直接走 %orig 不会递归。
static BOOL LKTNameIsSystemSymbol(NSString *name) {
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return NO;
    NSString *lo = name.lowercaseString;
    static NSMutableDictionary<NSString *, NSNumber *> *cache = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ cache = [NSMutableDictionary dictionary]; });
    @synchronized(cache) {
        NSNumber *v = cache[lo];
        if (v) return v.boolValue;
    }
    BOOL isSym = NO;
    if ([lo isEqualToString:@"alarm"] || [lo isEqualToString:@"alarm.fill"] ||
        [lo hasPrefix:@"alarm."] || [lo hasPrefix:@"lock.rotation"] ||
        [lo hasPrefix:@"baralarm"] || [lo hasPrefix:@"barrotat"] ||
        [lo hasPrefix:@"rotationlock"]) {
        isSym = YES;
    } else {
        // v1.7.97：彻底移除运行时 [UIImage systemImageNamed:] 探测。
        // 该探测会重入 _UIAssetManager imageNamed:configuration: 并抢占 UIKit 内部资源锁，
        // 触发 _os_unfair_lock_recursive_abort（signal=5 注销，诊断已在 Filza 复现）。
        // SF Symbol 判定改用：白名单 + 主题 UIImages/coreglyphs 索引（LKTIsCoreGlyphsSymbolName
        // 已在调用本函数前查过索引）+ 上层 orig.isSymbolImage，三者已足够，不再回调系统。
        return NO;
    }
    @synchronized(cache) {
        if (cache.count > 4000) [cache removeAllObjects];
        cache[lo] = @(isSym);
    }
    return isSym;
}

static BOOL LKTIsCoreGlyphsSymbolName(NSString *name) {
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return NO;
    NSString *key = LKTNormalizeIconName(name);
    if (key.length == 0) return NO;
    for (NSString *b in @[@"com.apple.coreglyphs", @"com.apple.coreglyphsprivate"]) {
        NSDictionary *m = gUIBundleIndex[b];
        if (!m) continue;
        if (m[key]) return YES;
        NSString *alt = [@"~" stringByAppendingString:LKTStripSep(key)];
        if (m[alt]) return YES;
    }
    // 主题全局 UIImages 里的系统符号：索引里能命中 + 运行时确认是 SF Symbol（或状态栏白名单）
    if (gUIGlobalIndex[key] || gUIGlobalIndex[[@"~" stringByAppendingString:LKTStripSep(key)]]) {
        if (LKTNameIsSystemSymbol(name)) return YES;
    }
    if (LKTNameIsSystemSymbol(name)) return YES;
    return NO;
}

#include <objc/runtime.h>
static const char kLKTSymOrigKey = 0;
static const char kLKTSymNameKey = 0;
static const char kLKTSymBaseKey = 0;
static const char kLKTSymRefScaledKey = 0;
static BOOL LKTIsPureInCallProcess(void) {
    return gPureInCallProcCache;
}
static NSMutableDictionary<NSNumber *, NSDictionary *> *gSymById = nil;
static CGSize LKTBaseSizeOfImage(UIImage *img) {
    if (!img) return CGSizeZero;
    id v = objc_getAssociatedObject(img, &kLKTSymBaseKey);
    if ([v isKindOfClass:[NSValue class]]) {
        CGSize sz = [v CGSizeValue];
        if (sz.width > 0.5 && sz.height > 0.5) return sz;
    }
    if (img.CGImage) {
        NSDictionary *d = nil;
        @synchronized([NSNumber class]) { d = gSymById[@((uintptr_t)img.CGImage)]; }
        id bv = d[@"base"];
        if ([bv isKindOfClass:[NSValue class]]) {
            CGSize sz = [bv CGSizeValue];
            if (sz.width > 0.5 && sz.height > 0.5) return sz;
        }
    }
    return img.size;
}

static CGFloat LKTInCallIconReferenceScale(NSString *name);
static UIImage *LKTTagSymbolResult(UIImage *img, UIImage *origSym, NSString *name);
static BOOL LKTIsRefScaledImage(UIImage *img) {
    if (!img) return NO;
    id v = objc_getAssociatedObject(img, &kLKTSymRefScaledKey);
    if ([v respondsToSelector:@selector(boolValue)]) return [v boolValue];
    if (img.CGImage) {
        NSDictionary *d = nil;
        @synchronized([NSNumber class]) { d = gSymById[@((uintptr_t)img.CGImage)]; }
        if (d[@"refScaled"]) return [d[@"refScaled"] boolValue];
    }
    return NO;
}

// v1.7.71：在主题位图“生成时”就直接按比例放大（不是等到视图 setImage 时才放大），
// 让 UIButton / SwiftUI / 布局测量拿到的 intrinsic 尺寸一开始就是放大的，避免布局按小图先算好尺寸。
static UIImage *LKTFinalizeInCallThemedImage(UIImage *out, UIImage *orig, NSString *name) {
    if (!out) return out;
    if (!LKTIsPureInCallProcess()) {
        if (orig) return LKTTagSymbolResult(out, orig, name);
        return out;
    }
    UIImage *baseOut = out;
    // v1.7.72：缩放经位图上下文重绘会丢掉 renderingMode=AlwaysTemplate，导致被放大的通话图标
    // 不再跟随按钮 tintColor 着色（颜色不对）。这里先记下模板状态，缩放后补回去。
    BOOL wasTemplate = (baseOut.renderingMode == UIImageRenderingModeAlwaysTemplate);
    CGFloat factor = LKTInCallIconReferenceScale(name);
    UIImage *scaled = baseOut;
    if (factor > 1.01 && baseOut.size.width > 0.5 && baseOut.size.height > 0.5) {
        CGSize target = CGSizeMake(baseOut.size.width * factor, baseOut.size.height * factor);
        if (target.width <= 200.0 && target.height <= 200.0) {
            UIImage *s2 = LKTScaleToFitSize(baseOut, target);
            if (s2) {
                if (wasTemplate && s2.renderingMode != UIImageRenderingModeAlwaysTemplate) {
                    UIImage *tpl = [s2 imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
                    if (tpl) s2 = tpl;
                }
                scaled = s2;
            }
        }
    }
    UIImage *tagged = (orig || name.length > 0) ? LKTTagSymbolResult(scaled, orig, name) : scaled;
    UIImage *res = tagged ?: scaled;
    if (res) {
        objc_setAssociatedObject(res, &kLKTSymRefScaledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (res.CGImage) {
            @synchronized([NSNumber class]) {
                NSDictionary *old = gSymById[@((uintptr_t)res.CGImage)];
                NSMutableDictionary *d = old ? [old mutableCopy] : [NSMutableDictionary dictionary];
                d[@"refScaled"] = @YES;
                if (name.length > 0) d[@"name"] = name;
                gSymById[@((uintptr_t)res.CGImage)] = d;
            }
        }
    }
    return res;
}

static UIImage *LKTTagSymbolResult(UIImage *img, UIImage *origSym, NSString *name) {
    if (!img) return img;
    if (!LKTIsPureInCallProcess()) return img;
    if (!origSym && name.length == 0) return img;
    @try {
        // v1.7.70：只打标（按名字），不做缩放。记录主题素材的“原始自然尺寸”(base)，
        // 后续视图/按钮配置缩放一律以 base 为基准，重复调用保持幂等，绝不反复放大或反向缩小。
        CGSize base = LKTBaseSizeOfImage(img);
        if (base.width < 0.5 || base.height < 0.5) base = img.size;
        UIImage *uniq = img;
        if (img.CGImage) {
            UIImage *copy = [UIImage imageWithCGImage:img.CGImage scale:img.scale orientation:img.imageOrientation];
            if (copy) {
                if (img.renderingMode == UIImageRenderingModeAlwaysTemplate) {
                    UIImage *tpl = [copy imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
                    if (tpl) copy = tpl;
                }
                uniq = copy;
            }
        }
        if (origSym) objc_setAssociatedObject(uniq, &kLKTSymOrigKey, origSym, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (name.length > 0) objc_setAssociatedObject(uniq, &kLKTSymNameKey, name, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (base.width > 0.5 && base.height > 0.5) {
            objc_setAssociatedObject(uniq, &kLKTSymBaseKey, [NSValue valueWithCGSize:base], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (uniq.CGImage) {
            @synchronized([NSNumber class]) {
                if (!gSymById) gSymById = [NSMutableDictionary dictionary];
                if (gSymById.count > 400) [gSymById removeAllObjects];
                NSMutableDictionary *d = [NSMutableDictionary dictionary];
                if (origSym) d[@"orig"] = origSym;
                if (name.length > 0) d[@"name"] = name;
                if (base.width > 0.5 && base.height > 0.5) d[@"base"] = [NSValue valueWithCGSize:base];
                gSymById[@((uintptr_t)uniq.CGImage)] = d;
            }
        }
        return uniq;
    } @catch (NSException *e) { (void)e; }
    return img;
}

static UIImage *LKTOrigSymbolOfImage(UIImage *img) {
    if (!img) return nil;
    UIImage *o = objc_getAssociatedObject(img, &kLKTSymOrigKey);
    if (o) return o;
    if (!img.CGImage) return nil;
    NSDictionary *d = nil;
    @synchronized([NSNumber class]) { d = gSymById[@((uintptr_t)img.CGImage)]; }
    return d ? d[@"orig"] : nil;
}

static NSString *LKTOrigSymbolNameOfImage(UIImage *img) {
    if (!img) return nil;
    NSString *n = objc_getAssociatedObject(img, &kLKTSymNameKey);
    if (n) return n;
    if (!img.CGImage) return nil;
    NSDictionary *d = nil;
    @synchronized([NSNumber class]) { d = gSymById[@((uintptr_t)img.CGImage)]; }
    return d ? d[@"name"] : nil;
}

// v1.7.99：控制中心 / 状态栏右上角的「闹钟」「方向锁定」图标主题素材比相邻状态图标略大，
// 用户反馈偏大。只在 SpringBoard 进程里把这两个符号的上屏结果按 0.85 等比缩小（略微缩小），
// 不改主题缓存原图，每次从原图重新计算，重复调用保持幂等。
static BOOL LKTIsStatusTinyIconName(NSString *name) {
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return NO;
    if (![gProcName isEqualToString:@"SpringBoard"]) return NO;
    NSString *k = LKTNormalizeIconName(name);
    if (k.length == 0) k = name.lowercaseString;
    if ([k isEqualToString:@"alarm"] || [k hasPrefix:@"alarm."] ||
        [k isEqualToString:@"baralarm"] || [k hasPrefix:@"baralarm"] ||
        [k isEqualToString:@"lock.rotation"] || [k hasPrefix:@"lock.rotation"] ||
        [k hasPrefix:@"rotationlock"]) {
        return YES;
    }
    return NO;
}

static BOOL LKTIsRotationLockTinyIconName(NSString *name) {
    NSString *k = LKTNormalizeIconName(name);
    if (k.length == 0) k = name.lowercaseString;
    return ([k isEqualToString:@"lock.rotation"] || [k hasPrefix:@"lock.rotation."] ||
            [k hasPrefix:@"rotationlock"]);
}

static UIImage *LKTShrinkStatusTinyIcon(UIImage *img, NSString *name) {
    if (!img || !LKTIsStatusTinyIconName(name)) return img;
    CGSize sz = img.size;
    if (sz.width < 1.0 || sz.height < 1.0 || sz.width > 200.0 || sz.height > 200.0) return img;
    // v1.7.102：状态栏里方向锁素材本身比闹钟大一圈（同样 0.85 后仍大 25%），
    // 仅对状态栏的小尺寸方向锁再收一档到 0.675，使其视觉尺寸与闹钟一致；
    // 控制中心磁贴用的是更大的那份素材（>24pt），保持 0.85 不变。
    CGFloat factor = 0.85;
    if (LKTIsRotationLockTinyIconName(name) && MAX(sz.width, sz.height) <= 24.0) {
        factor = 0.675;
    }
    BOOL wasTpl = (img.renderingMode == UIImageRenderingModeAlwaysTemplate);
    UIImage *sc = LKTScaleToFitSize(img, CGSizeMake(sz.width * factor, sz.height * factor));
    if (!sc || sc == img) return img;
    if (wasTpl && sc.renderingMode != UIImageRenderingModeAlwaysTemplate) {
        UIImage *tpl = [sc imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        if (tpl) sc = tpl;
    }
    LKTStat(@"ui.shrinkTiny:", YES);
    return sc;
}

static UIImage *LKTThemedUIImage(NSString *name, UIImage *themed, UIImage *orig) {
    if (!themed) return nil;
    if (orig && ![orig isKindOfClass:[UIImage class]]) orig = nil;
    BOOL keepNatural = LKTIsCallRelatedThemeName(name);
    UIImage *out = LKTTemplateAwareResultOpt(themed, orig, keepNatural);
    BOOL origSymbol = NO;
    if (orig) {
        @try {
            if ([orig respondsToSelector:@selector(isSymbolImage)]) origSymbol = orig.isSymbolImage;
        } @catch (NSException *e) { (void)e; }
    }
    if (origSymbol || LKTIsCoreGlyphsSymbolName(name)) out = LKTMakeTemplateImage(out);
    out = LKTShrinkStatusTinyIcon(out, name);
    out = LKTFinalizeInCallThemedImage(out, orig, name);
    LKTLogCallIcon(@"themedUI", name, themed, orig, out);
    return out;
}

// v1.7.52：SF Symbol 入口专用：主题素材按系统符号原图的 point 尺寸显示，
// 不管是偏大还是偏小都以原图尺寸为准（键盘工具栏等插件用 systemImageNamed:withConfiguration:
// 加载的图标之前只缩「超 1.6 倍」的大图，略大的主题素材保持自然尺寸会显得偏大）。
static UIImage *LKTThemedSymbolImage(NSString *name, UIImage *themed, UIImage *orig) {
    if (!themed) return nil;
    if (orig && ![orig isKindOfClass:[UIImage class]]) orig = nil;
    if (gCallProcess || LKTIsCallRelatedThemeName(name)) {
        // v1.7.55/1.7.56：通话界面按主题素材自然尺寸显示（比系统原图小才放大，偏大保持原样）
        UIImage *fit = LKTTemplateAwareResultOpt(themed, orig, YES);
        UIImage *r = LKTMakeTemplateImage(fit);
        r = LKTFinalizeInCallThemedImage(r, orig, name);
        LKTLogCallIcon(@"themedSym", name, themed, orig, r);
        return r;
    }
    UIImage *out = themed;
    if (orig) {
        CGSize os = orig.size;
        if (os.width > 0.5 && os.height > 0.5 &&
            (fabs(themed.size.width - os.width) > 0.5 || fabs(themed.size.height - os.height) > 0.5)) {
            out = LKTScaleToFitSize(themed, os);
        }
    }
    if (!out) out = themed;
    UIImage *r = LKTMakeTemplateImage(out);
    r = LKTShrinkStatusTinyIcon(r, name);
    r = LKTFinalizeInCallThemedImage(r, orig, name);
    LKTLogCallIcon(@"themedSym2", name, themed, orig, r);
    return r;
}

// v1.7.63：InCallService 里的按钮图标是 SF Symbol（systemImageNamed:/imageNamed: 得到的是
// 带 symbol 元数据的图，天然尺寸仅 17x20 之类）。UIKit 之后会按按钮的 symbol configuration
// （pointSize/weight）再渲染放大；我们把主题素材换成普通位图后不再响应 symbol configuration，
// 于是画出来只有 17x20，显得偏小。这里给主题结果打上「原始 SF Symbol」标记，
// 并在 UIImage -imageByApplyingSymbolConfiguration: 被调用时，按系统符号配置后的尺寸等比缩放
// 主题位图，使其显示大小与系统符号一致。仅对 InCallService 进程启用，避免影响键盘工具栏等。
// v1.7.64：UIKit 只有在 image.isSymbolImage 为真时才会把 preferredSymbolConfiguration
// 应用到图片上；我们的主题位图不是符号，所以 imageByApplyingSymbolConfiguration: 根本不会被调用
// （1.7.63 的 symApply 日志因此为空）。改成在 UIImageView/UIButton 设置图片与 symbol 配置时主动
// 按原始 SF Symbol 配置后的尺寸缩放主题位图。
static CGFloat LKTConfigPointSize(id cfg) {
    if (!cfg) return 0;
    CGFloat ps = 0;
    @try {
        if ([cfg respondsToSelector:@selector(pointSize)]) {
            ps = ((CGFloat (*)(id, SEL))[cfg methodForSelector:@selector(pointSize)])(cfg, @selector(pointSize));
        }
        if (ps <= 0.1) {
            id v = nil;
            @try { v = [cfg valueForKey:@"pointSize"]; } @catch (NSException *e) { (void)e; }
            if ([v respondsToSelector:@selector(doubleValue)]) ps = [v doubleValue];
        }
        // v1.7.69：InCallService 按钮的 preferredSymbolConfiguration 多是文字样式（textStyle）
        // 而非 pointSize，直接套到系统符号上只按默认 body(17pt) 计算，故按文字样式取实际字号。
        if (ps <= 0.1) {
            id ts = nil;
            @try {
                if ([cfg respondsToSelector:@selector(textStyle)]) {
                    ts = ((id (*)(id, SEL))[cfg methodForSelector:@selector(textStyle)])(cfg, @selector(textStyle));
                }
            } @catch (NSException *e) { (void)e; }
            if (!ts) { @try { ts = [cfg valueForKey:@"textStyle"]; } @catch (NSException *e) { (void)e; } }
            if ([ts isKindOfClass:[NSString class]]) {
                @try {
                    UIFont *f = [UIFont preferredFontForTextStyle:(UIFontTextStyle)ts];
                    if (f) ps = f.pointSize;
                } @catch (NSException *e) { (void)e; }
            }
        }
    } @catch (NSException *e) { (void)e; }
    return ps;
}

// v1.7.70：通话图标是系统 SF Symbol，按各自字体/符号配置渲染，
// 不同图标放大比例不同（静音/键盘/通讯录约 2.0×、免提约 1.66×、添加通话约 3.0×，
// 通话录音与结束通话等大素材 1.0×）。主题位图没有 symbol 属性，尺寸停在素材自然大小。
// 这里：
//   1) 永远不再把主题素材往小缩（修复 1.7.68/69 把 phone.down.fill 44.7→22.3 等反向缩小）；
//   2) 目标尺寸 = max(素材自然尺寸 × 图标比例, 系统同名 SF Symbol 在该配置下的尺寸)；
//   3) 全部以首次登记的 base 自然尺寸为基准计算，重复触发幂等，不会叠加放大。
static CGFloat LKTInCallIconReferenceScale(NSString *name) {
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return 1.0;
    NSString *lo = name.lowercaseString;
    if ([lo isEqualToString:@"mic"] || [lo hasPrefix:@"mic."]) return 2.0;
    if ([lo isEqualToString:@"speaker"] || [lo hasPrefix:@"speaker."]) return 1.66;
    if ([lo hasPrefix:@"circle.grid.3x3"]) return 2.0;
    if ([lo hasPrefix:@"person.crop.circle"]) return 2.0;
    if ([lo isEqualToString:@"plus"]) return 3.0;
    if ([lo hasPrefix:@"plus."] || [lo hasPrefix:@"person.badge.plus"]) return 2.0;
    if ([lo hasPrefix:@"waveform"]) return 1.2;
    // phone.* / questionmark.video.* 主题素材本身已是系统尺寸的 2 倍，保持自然尺寸；
    // circle.fill / record / smallcircle 等保持自然尺寸。
    return 1.0;
}

static UIImage *LKTScaledForSymbolConfig(UIImage *img, id cfg) {
    if (!img) return img;
    NSString *nm = LKTOrigSymbolNameOfImage(img);
    if (nm.length == 0) return img;
    CGSize base = LKTBaseSizeOfImage(img);
    if (base.width < 0.5 || base.height < 0.5) base = img.size;
    UIImage *out = img;
    @try {
        // 目标 1：按图标比例（基于素材自然尺寸）
        BOOL alreadyScaled = LKTIsRefScaledImage(img);
        CGFloat factor = alreadyScaled ? 1.0 : LKTInCallIconReferenceScale(nm);
        CGSize target = CGSizeMake(base.width * factor, base.height * factor);

        // 目标 2：系统同名符号在该配置下的尺寸（取两者较大值；不会再缩小主题素材）
        UIImage *baseSys = nil;
        if ([UIImage respondsToSelector:@selector(systemImageNamed:)]) baseSys = [UIImage systemImageNamed:nm];
        CGSize natural = CGSizeZero;
        if (baseSys && [baseSys isKindOfClass:[UIImage class]]) natural = baseSys.size;
        CGSize cfgTarget = CGSizeZero;
        if (cfg && [UIImage respondsToSelector:@selector(systemImageNamed:withConfiguration:)]) {
            UIImage *sys = [UIImage systemImageNamed:nm withConfiguration:cfg];
            if (sys && [sys isKindOfClass:[UIImage class]]) cfgTarget = sys.size;
        }
        CGFloat ps = LKTConfigPointSize(cfg);
        if (ps > 17.5 && cfgTarget.width < 1.0) {
            if (natural.width > 1.0) {
                cfgTarget = CGSizeMake(natural.width * ps / 17.0, natural.height * ps / 17.0);
            } else if (base.width > 1.0) {
                cfgTarget = CGSizeMake(base.width * ps / 17.0, base.height * ps / 17.0);
            }
        }
        // 系统配置算出的尺寸必须明显大于自然尺寸才采信（避免配置无字号时返回默认小尺寸把图标缩小）
        if (cfgTarget.width > 1.0 && cfgTarget.height > 1.0 &&
            cfgTarget.width * cfgTarget.height > target.width * target.height * 1.04) {
            target = cfgTarget;
        }
        if (target.width > 200.0 || target.height > 200.0) return img; // 安全上限
        CGSize cur = img.size;
        if (fabs(cur.width - target.width) > 0.75 || fabs(cur.height - target.height) > 0.75) {
            BOOL wasTpl = (img.renderingMode == UIImageRenderingModeAlwaysTemplate);
            UIImage *scaled = LKTScaleToFitSize(img, target);
            if (scaled && scaled != img) {
                if (wasTpl && scaled.renderingMode != UIImageRenderingModeAlwaysTemplate) {
                    UIImage *tpl = [scaled imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
                    if (tpl) scaled = tpl;
                }
                // 重新登记并保留 orig 与 base（LKTTagSymbolResult 会从 scaled/gSymById 继承 base）
                UIImage *retag = LKTTagSymbolResult(scaled, LKTOrigSymbolOfImage(img), nm);
                UIImage *res = retag ?: scaled;
                objc_setAssociatedObject(res, &kLKTSymBaseKey, [NSValue valueWithCGSize:base], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (res.CGImage) {
                    @synchronized([NSNumber class]) {
                        NSDictionary *old = gSymById[@((uintptr_t)res.CGImage)];
                        NSMutableDictionary *d = old ? [old mutableCopy] : [NSMutableDictionary dictionary];
                        d[@"base"] = [NSValue valueWithCGSize:base];
                        if (nm.length > 0) d[@"name"] = nm;
                        gSymById[@((uintptr_t)res.CGImage)] = d;
                    }
                }
                out = res;
            }
        }
        NSString *src = [NSString stringWithFormat:@"cfgApply(ps=%.0f)", ps];
        LKTLogCallIconSizes(src, nm, img.size, target, out.size);
    } @catch (NSException *e) { (void)e; }
    return out;
}

// v1.7.51：扩展进程（light process）专用收尾：只在主题图比系统原图大时缩回原图尺寸（小图标），
// 保持原有内存保护；符号仍强制模板渲染。
static BOOL LKTAllowLightOrigLookup(CGSize sz) {
    return (sz.width >= 0.5 && sz.height >= 0.5 && sz.width <= 256.0 && sz.height <= 256.0);
}

static UIImage *LKTFinishLight(NSString *name, UIImage *themed, UIImage *orig) {
    if (!themed) return nil;
    if (orig && ![orig isKindOfClass:[UIImage class]]) orig = nil;
    UIImage *out = themed;
    if (orig && !LKTIsCallRelatedThemeName(name)) {
        CGSize os = orig.size;
        if (os.width > 0.5 && os.height > 0.5 && LKTAllowLightOrigLookup(themed.size)) {
            if (themed.size.width > os.width + 0.5 || themed.size.height > os.height + 0.5) {
                out = LKTScaleToFitSize(themed, os);
            }
        }
    }
    if (name.length > 0 && LKTIsCoreGlyphsSymbolName(name)) out = LKTMakeTemplateImage(out);
    LKTLogCallIcon(@"finishLight", name, themed, orig, out);
    return out;
}

// 直接按像素把 CGImage 缩放到目标尺寸（供 CUIThemeRendition 返回 CGImageRef 用）
static CGImageRef LKTCreateScaledCGImage(CGImageRef src, size_t tw, size_t th) {
    if (!src || tw == 0 || th == 0) return NULL;
    @try {
        size_t sw = CGImageGetWidth(src), sh = CGImageGetHeight(src);
        if (sw == 0 || sh == 0) return NULL;
        if (sw == tw && sh == th) return CGImageRetain(src);
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef ctx = CGBitmapContextCreate(NULL, tw, th, 8, 0, cs, kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(cs);
        if (!ctx) return NULL;
        CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
        double k = MIN((double)tw / (double)sw, (double)th / (double)sh);
        size_t dw = (size_t)(sw * k), dh = (size_t)(sh * k);
        if (dw == 0) dw = 1;
        if (dh == 0) dh = 1;
        CGContextDrawImage(ctx, CGRectMake(((double)tw - dw) / 2.0, ((double)th - dh) / 2.0, dw, dh), src);
        CGImageRef out = CGBitmapContextCreateImage(ctx);
        CGContextRelease(ctx);
        return out; // +1
    } @catch (NSException *e) { return NULL; }
}

// 主题里的设置图标文件名可能是英文资源名（General@3x.png、Bluetooth@3x.png…），
// 而设置界面行标题在中文系统里是中文（通用、蓝牙…）。这里补一份常见行标题别名，
// 让 [PSTableCell text] 的中文标题也能命中英文文件名。
static NSArray<NSString *> *LKTSettingsKeyAliases(NSString *key) {
    if (key.length == 0) return @[];
    static NSDictionary<NSString *, NSArray<NSString *> *> *map = nil;
    static NSDictionary<NSString *, NSArray<NSString *> *> *mapLower = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{
            @"通用": @[@"general"],
            @"蓝牙": @[@"bluetooth"],
            @"无线局域网": @[@"wifi", @"wi-fi"],
            @"蜂窝网络": @[@"cellulardata", @"cellular"],
            @"个人热点": @[@"personalhotspot", @"bluetoothsharing"],
            @"飞行模式": @[@"airplanemode", @"airplane"],
            @"通知": @[@"notificationcenter", @"notifications"],
            @"声音与触感": @[@"sounds", @"sound"],
            @"声音": @[@"sounds", @"sound"],
            @"专注模式": @[@"dnd", @"focus"],
            @"屏幕使用时间": @[@"screentime"],
            @"电池": @[@"batteryusage", @"battery"],
            @"电池健康": @[@"batteryhealth", @"batteryusage"],
            @"隐私与安全性": @[@"privacy"],
            @"隐私": @[@"privacy"],
            @"控制中心": @[@"controlcenter"],
            @"显示与文字大小": @[@"display & text size", @"display"],
            @"显示与亮度": @[@"display"],
            @"主屏幕与锁定屏幕": @[@"homescreen", @"wallpaper"],
            @"主屏幕与 App 资源库": @[@"homescreen"],
            @"主屏幕": @[@"homescreen"],
            @"墙纸": @[@"wallpaper"],
            @"辅助功能": @[@"accessibility"],
            @"面容 ID 与密码": @[@"faceid"],
            @"面容ID与密码": @[@"faceid"],
            @"面容ID与注视": @[@"faceid"],
            @"触控 ID 与密码": @[@"touchid", @"faceid"],
            @"紧急 SOS": @[@"sos"],
            @"紧急SOS": @[@"sos"],
            @"暴露通知": @[@"exposure notifications", @"exposurenotification"],
            @"Siri": @[@"siri"],
            @"Siri与搜索": @[@"siri"],
            @"Siri 与搜索": @[@"siri"],
            @"隔空投送": @[@"airdrop"],
            @"隔空播放": @[@"airplay"],
            @"画中画": @[@"pip", @"pictureinpicture"],
            @"VPN": @[@"vpn"],
            @"蜂窝数据选项": @[@"cellulardataoptions", @"cellulardata"],
            @"后台 App 刷新": @[@"backgroundapprefresh", @"backgroundrefresh"],
            @"后台App刷新": @[@"backgroundapprefresh", @"backgroundrefresh"],
            @"信息": @[@"messages"],
            @"电话": @[@"phone"],
            @"邮件": @[@"mail"],
            @"日历": @[@"calendar"],
            @"备忘录": @[@"notes"],
            @"提醒事项": @[@"reminders"],
            @"通讯录": @[@"contacts"],
            @"相机": @[@"camera"],
            @"照片": @[@"photos"],
            @"音乐": @[@"music"],
            @"App Store": @[@"appstore", @"app store"],
            @"钱包与 Apple Pay": @[@"wallet", @"passbook"],
            @"钱包": @[@"wallet", @"passbook"],
            @"密码": @[@"passwords", @"passcodedot-full"],
            @"Apple ID": @[@"appleaccount", @"apple id", @"appleaccountsettings"],
            @"iCloud": @[@"icloud", @"appleaccount"],
            @"家人共享": @[@"family"],
            @"家庭": @[@"family"],
            @"查找": @[@"findmy", @"appleaccountui"],
            @"关于本机": @[@"general"],
            @"软件更新": @[@"softwareupdate", @"general"],
            @"储存空间": @[@"storage", @"general"],
            @"iPhone 储存空间": @[@"storage", @"general"],
            @"应用": @[@"apps"],
            @"搜索": @[@"search"],
            @"键盘": @[@"keyboard"],
            @"字体": @[@"fonts", @"font"],
            @"语言与地区": @[@"language", @"language & region"],
            @"语言": @[@"language", @"language & region"],
            @"日期与时间": @[@"date & time", @"dateandtime"],
            @"词典": @[@"dictionary"],
            @"传输或还原 iPhone": @[@"reset"],
            @"还原": @[@"reset"],
            @"触控": @[@"touch"],
            @"定位服务": @[@"locationservices", @"location"],
            @"本地网络": @[@"localnetwork"],
            @"跟踪": @[@"tracking"],
            @"分析": @[@"analytics"],
            @"广告": @[@"advertising"],
            @"安全检查": @[@"safetycheck"],
            @"旁白": @[@"voiceover"],
            @"缩放": @[@"zoom"],
            @"切换控制": @[@"switchcontrol"],
            @"引导式访问": @[@"guidedaccess"],
            @"动态效果": @[@"motion"],
            @"语音控制": @[@"voicecontrol"],
            @"语音识别": @[@"speechrecognition"],
            @"音频／视觉": @[@"audiovisual", @"audio"],
            @"音频视觉": @[@"audiovisual", @"audio"],
            @"字幕与隐藏式字幕": @[@"subtitles & captioning", @"subtitles"],
            @"朗读内容": @[@"spokencontent"],
            @"助听设备": @[@"hearingdevices", @"hearing"],
            @"辅助功能快捷键": @[@"accessibilityshortcut"],
            @"自动锁定": @[@"autolock", @"display"],
            @"原彩显示": @[@"truetone", @"display"],
            @"夜览": @[@"nightshift", @"display"],
            @"内容和隐私访问限制": @[@"contentprivacy", @"screentime"],
            @"内容与隐私限制": @[@"contentprivacy", @"screentime"],
            @"应用限额": @[@"applimit", @"screentime"],
            @"停用时间": @[@"downtime", @"screentime"],
            @"始终允许": @[@"alwaysallowed", @"screentime"],
            @"CarPlay": @[@"carplay"],
            @"描述文件": @[@"profiles", @"profile"],
            @"媒体与购买项目": @[@"media & purchases"],
            @"订阅": @[@"subscriptions"],
            // 英文资源名本身的别名（PKIconImageCache key 为英文末段时用）
            @"personalhotspot": @[@"bluetoothsharing", @"hotspot"],
            @"bluetoothsharing": @[@"personalhotspot"],
            @"video": @[@"videos", @"tv"],
            @"videos": @[@"video", @"tv"],
            @"podcasts": @[@"podcast"],
            @"podcast": @[@"podcasts"],
            @"appstore": @[@"app store"],
            @"app store": @[@"appstore"],
            @"china telecom": @[@"中国电信", @"chinatelecom"],
            @"chinatelecom": @[@"中国电信", @"china telecom"],
            @"中国电信": @[@"china telecom", @"chinatelecom"],
            @"中国移动": @[@"china mobile", @"chinamobile"],
            @"中国联通": @[@"china unicom", @"chinaunicom"],
        };
        NSMutableDictionary<NSString *, NSArray<NSString *> *> *lower = [NSMutableDictionary dictionary];
        for (NSString *k in map) lower[k.lowercaseString] = map[k];
        mapLower = [lower copy];
    });
    // key 传入前已被 LKTSettingsIconKey 转成小写（如「面容ID与密码」→「面容id与密码」），
    // 原表里有大写字母的键（面容ID/App Store/Siri 与搜索…）必须用转小写后的表来查。
    NSArray<NSString *> *a = map[key] ?: mapLower[key] ?: map[key.lowercaseString];
    if (!a) {
        // 标题里可能带半角/全角空格或不同写法（例如 "Siri 与搜索"），去掉空格再查一次。
        NSString *compact = [key stringByReplacingOccurrencesOfString:@" " withString:@""];
        compact = [compact stringByReplacingOccurrencesOfString:@"\u00a0" withString:@""];
        compact = [compact stringByReplacingOccurrencesOfString:@"\u3000" withString:@""];
        if (compact.length > 0 && ![compact isEqualToString:key]) {
            NSString *cl = compact.lowercaseString;
            a = map[compact] ?: mapLower[cl] ?: map[compact.lowercaseString];
        }
    }
    return a ?: @[];
}

static NSString *LKTSettingsLookupOneKey(NSString *k) {
    if (k.length == 0) return nil;
    static NSArray<NSString *> *prefBundles = nil;
    if (!prefBundles) prefBundles = @[@"com.apple.preferences-ui-framework",
                                      @"com.apple.preferences-framework",
                                      @"com.apple.preferences",
                                      @"preferencesui", @"preferences"];
    NSArray<NSString *> *tryKeys = @[k];
    if (k.length > 0) {
        NSString *alt = LKTStripSep(k);
        if (alt.length > 0 && ![alt isEqualToString:k]) tryKeys = [tryKeys arrayByAddingObject:alt];
    }
    for (NSString *b in prefBundles) {
        NSDictionary<NSString *, NSString *> *d = gUIBundleIndex[b];
        if (!d) continue;
        for (NSString *tk in tryKeys) {
            NSString *hitPath = d[tk];
            if (!hitPath && tk.length) hitPath = d[[@"~" stringByAppendingString:tk]];
            if (hitPath) return hitPath;
        }
    }
    for (NSString *tk in tryKeys) {
        NSString *hitPath = gUIGlobalIndex[tk];
        if (!hitPath) {
            NSString *alt = [gUIGlobalIndex objectForKey:[@"~" stringByAppendingString:tk]];
            if (alt) hitPath = alt;
        }
        if (hitPath) return hitPath;
    }
    return nil;
}

static NSString *LKTSettingsLookupPath(NSString *key) {
    if (key.length == 0) return nil;
    NSString *p = LKTSettingsLookupOneKey(key);
    if (p) return p;
    for (NSString *alias in LKTSettingsKeyAliases(key)) {
        p = LKTSettingsLookupOneKey(alias);
        if (p) return p;
    }
    // 部分 iOS 版本 PKIconImageCache 的 key 形如 "com.apple.preferences.general"，
    // 取最后一段再按设置图标名查一次。
    NSRange dot = [key rangeOfString:@"." options:NSBackwardsSearch];
    if (dot.location != NSNotFound && dot.location + 1 < key.length) {
        NSString *tail = [key substringFromIndex:dot.location + 1];
        p = LKTSettingsLookupOneKey(tail);
        if (p) return p;
        for (NSString *alias in LKTSettingsKeyAliases(tail)) {
            p = LKTSettingsLookupOneKey(alias);
            if (p) return p;
        }
    }
    return nil;
}

// 设置里「App 设置项」的图标（邮件/通讯录/备忘录/提醒事项…）不在 preferences-ui-framework 里，
// 它们在主题的 IconBundles/<bundleID>.png 中。PKIconImageCache 的 key 却是 "Mail"、"Contacts" 这种短名。
// 这里把设置 key 映射到 app bundle id，查不到设置图标时兜底用主题里的 App 图标。
static NSString *LKTAppBundleForKey(NSString *key) {
    if (key.length == 0) return nil;
    static NSDictionary<NSString *, NSString *> *m = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        m = @{
            @"mail": @"com.apple.mobilemail",
            @"contacts": @"com.apple.MobileAddressBook",
            @"notes": @"com.apple.mobilenotes",
            @"reminders": @"com.apple.reminders",
            @"freeform": @"com.apple.freeform",
            @"phone": @"com.apple.mobilephone",
            @"messages": @"com.apple.MobileSMS",
            @"stocks": @"com.apple.stocks",
            @"weather": @"com.apple.weather",
            @"translate": @"com.apple.Translate",
            @"maps": @"com.apple.Maps",
            @"compass": @"com.apple.compass",
            @"measure": @"com.apple.measure",
            @"shortcuts": @"com.apple.shortcuts",
            @"health": @"com.apple.Health",
            @"classkit": @"com.apple.ClassKit",
            @"video": @"com.apple.videos",
            @"videos": @"com.apple.videos",
            @"photos": @"com.apple.mobileslideshow",
            @"podcasts": @"com.apple.podcasts",
            @"camera": @"com.apple.camera",
            @"facetime": @"com.apple.facetime",
            @"calendar": @"com.apple.mobilecal",
            @"tv": @"com.apple.tv",
            @"tvapp": @"com.apple.tv",
            @"books": @"com.apple.iBooks",
            @"ibooks": @"com.apple.iBooks",
            @"safari": @"com.apple.mobilesafari",
            @"news": @"com.apple.news",
            @"music": @"com.apple.Music",
            @"voicememos": @"com.apple.VoiceMemos",
            @"wallet": @"com.apple.Passbook",
            @"home": @"com.apple.Home",
            @"homedata": @"com.apple.Home",
            @"gamecenter": @"com.apple.gamecenter",
            @"appstore": @"com.apple.AppStore",
            @"中国电信": @"com.apple.ChinaTelecom",
            @"china telecom": @"com.apple.ChinaTelecom",
            @"chinatelecom": @"com.apple.ChinaTelecom",
            @"中国移动": @"com.apple.ChinaMobile",
            @"china mobile": @"com.apple.ChinaMobile",
            @"中国联通": @"com.apple.ChinaUnicom",
            @"china unicom": @"com.apple.ChinaUnicom",
        };
    });
    NSString *bid = m[key];
    if (!bid) bid = m[key.lowercaseString];
    return bid;
}

static NSString *LKTAppBundleForSettingsKey(NSString *key) {
    NSString *bid = LKTAppBundleForKey(key);
    if (bid) return bid;
    for (NSString *alias in LKTSettingsKeyAliases(key)) {
        bid = LKTAppBundleForKey(alias);
        if (bid) return bid;
    }
    return nil;
}

static void LKTClearThemeImageCaches(void) {
    @synchronized([NSValue class]) {
        if (gSettingsIconCache) [gSettingsIconCache removeAllObjects];
        if (gPKIconResultCache) [gPKIconResultCache removeAllObjects];
        if (gUIPathLookupCache) [gUIPathLookupCache removeAllObjects];
        if (gIconResultCache) [gIconResultCache removeAllObjects];
    }
}

static UIImage *LKTThemedSettingsIconForName(NSString *name) {
    if (!gEnabled || gPanelBypass || ![name isKindOfClass:[NSString class]] || name.length == 0) return nil;
    NSString *key = LKTSettingsIconKey(name);
    if (key.length == 0) return nil;
    // v1.7.120：按归一化 key 缓存命中/未命中结果，避免每次 cell 复用都走别名表 + 图片解码。
    BOOL memoized = NO;
    UIImage *memo = nil;
    @synchronized([NSValue class]) {
        id v = gSettingsIconCache[key];
        if (v) { memoized = YES; memo = [v isKindOfClass:[UIImage class]] ? (UIImage *)v : nil; }
    }
    if (memoized) return memo;
    UIImage *result = nil;
    NSString *hitPath = LKTSettingsLookupPath(key);
    if (hitPath) {
        result = LKTLoadImageAtPath(hitPath, NO);
    } else {
        // 设置图标库里没有 → 试 App 图标（IconBundles），失败则返回 nil 保持原图。
        NSString *bid = LKTAppBundleForSettingsKey(key);
        if (bid.length) result = LKTIconForBundle(bid);
    }
    @synchronized([NSValue class]) {
        if (!gSettingsIconCache) gSettingsIconCache = [NSMutableDictionary dictionary];
        if (gSettingsIconCache.count > 2000) [gSettingsIconCache removeAllObjects];
        gSettingsIconCache[key] = result ?: (id)[NSNull null];
    }
    return result;
}

// v1.7.151：录屏相关系统 UI（录屏结束通知的图标、灵动岛/状态栏的录屏指示）
// 在主题里放的是 UI 素材（如 Bundles/com.apple.replaykitnotifications、
// Bundles/recordscreen_flipconvert、Bundles/com.apple.replaykit.controlcenter.screencapture），
// 不在 IconBundles 里。这里只针对录屏相关标识/名称从 UI 素材取图，
// 其它通知和系统图标保持原行为，避免误伤。
static BOOL LKTIsScreenRecordRelatedIdentifier(NSString *ident) {
    if (![ident isKindOfClass:[NSString class]] || ident.length == 0) return NO;
    NSString *low = ident.lowercaseString;
    if ([low rangeOfString:@"replay"].location != NSNotFound) return YES;
    if ([low rangeOfString:@"screenrecord"].location != NSNotFound) return YES;
    if ([low rangeOfString:@"screenrecording"].location != NSNotFound) return YES;
    if ([low rangeOfString:@"screencapture"].location != NSNotFound) return YES;
    if ([low rangeOfString:@"recordscreen"].location != NSNotFound) return YES;
    if ([low rangeOfString:@"screenrecorder"].location != NSNotFound) return YES;
    if ([low rangeOfString:@"recording"].location != NSNotFound) return YES;
    if ([low rangeOfString:@"record"].location != NSNotFound &&
        [low rangeOfString:@"screen"].location != NSNotFound) return YES;
    return NO;
}

static NSString *LKTNotifyUIPreferredPath(NSDictionary<NSString *, NSString *> *m) {
    if (!m.count) return nil;
    NSArray<NSString *> *prefer = @[@"icon", @"appicon", @"app icon", @"notification", @"notificationicon",
                                    @"replaykitnotifications", @"screenrecording", @"screenrecord",
                                    @"recordscreen", @"recording"];
    for (NSString *pk in prefer) {
        NSString *v = m[pk];
        if (v.length) return v;
    }
    for (NSString *pk in prefer) {
        NSString *np = LKTNormalizeIconName(pk).lowercaseString;
        for (NSString *k in m) {
            if ([k hasPrefix:@"~"]) continue;
            if ([LKTNormalizeIconName(k).lowercaseString isEqualToString:np]) {
                NSString *v = m[k];
                if (v.length) return v;
            }
        }
    }
    // 专为该通知准备的 bundle 素材目录通常只有 1 张图（如 com.apple.replaykitnotifications:1）
    NSString *only = nil;
    NSUInteger n = 0;
    for (NSString *k in m) {
        if ([k hasPrefix:@"~"]) continue;
        n++;
        only = m[k];
        if (n > 1) break;
    }
    if (n == 1 && only.length) return only;
    for (NSString *k in m) {
        if ([k hasPrefix:@"~"]) continue;
        NSString *lk = k.lowercaseString;
        if ([lk rangeOfString:@"record"].location != NSNotFound ||
            [lk rangeOfString:@"replay"].location != NSNotFound ||
            [lk rangeOfString:@"screen"].location != NSNotFound) {
            NSString *v = m[k];
            if (v.length) return v;
        }
    }
    return nil;
}

// 按“资源名或 bundle 标识”命中录屏 UI 素材（供 imageNamed/CUICatalog/资源加载兜底）
static NSString *LKTScreenRecordUIHit(NSString *name, NSString *bid) {
    if (gPanelBypass || !gEnabled) return nil;
    BOOL nameRel = LKTIsScreenRecordRelatedIdentifier(name);
    BOOL bidRel = LKTIsScreenRecordRelatedIdentifier(bid);
    if (!nameRel && !bidRel) return nil;
    if (gUIGlobalIndex.count == 0 && gUIBundleIndex.count == 0) return nil;
    NSMutableArray<NSString *> *keys = [NSMutableArray array];
    if (name.length) {
        [keys addObject:name];
        NSString *last = [name.lastPathComponent stringByDeletingPathExtension];
        if (last.length && ![keys containsObject:last]) [keys addObject:last];
        NSString *nk = LKTNormalizeIconName(name);
        if (nk.length && ![keys containsObject:nk]) [keys addObject:nk];
    }
    for (NSString *k in keys) {
        @try {
            NSDictionary<NSString *, NSString *> *m = LKTFindBundleUIMap(k);
            NSString *p = LKTNotifyUIPreferredPath(m);
            if (p.length) return p;
            NSString *norm = LKTNormalizeIconName(k).lowercaseString;
            p = LKTNotifyUIPreferredPath(gUIBundleIndex[norm]);
            if (p.length) return p;
        } @catch (NSException *e) { (void)e; }
    }
    if (bid.length) {
        @try {
            NSDictionary<NSString *, NSString *> *m = LKTFindBundleUIMap(bid);
            NSString *p = LKTNotifyUIPreferredPath(m);
            if (p.length) return p;
        } @catch (NSException *e) { (void)e; }
    }
    for (NSString *k in @[@"com.apple.replaykitnotifications", @"recordscreen_flipconvert",
                          @"com.apple.replaykit.controlcenter.screencapture"]) {
        @try {
            NSDictionary<NSString *, NSString *> *m = LKTFindBundleUIMap(k);
            NSString *p = LKTNotifyUIPreferredPath(m);
            if (p.length) return p;
        } @catch (NSException *e) { (void)e; }
    }
    return nil;
}

static UIImage *LKTThemedNotificationUIIconForIdentifier(NSString *ident) {
    if (gPanelBypass || !gEnabled || gWeTypeExtProcess) return nil;
    if (![ident isKindOfClass:[NSString class]] || ident.length == 0) return nil;
    if (!LKTIsScreenRecordRelatedIdentifier(ident)) return nil; // v1.7.151：仅录屏相关，其它通知不改
    if (gThemeRoots.count == 0) return nil;
    if (gUIGlobalIndex.count == 0 && gUIBundleIndex.count == 0) return nil;
    NSString *path = LKTScreenRecordUIHit(ident, ident);
    if (!path.length) return nil;
    UIImage *img = nil;
    @try { img = LKTLoadImageAtPath(path, NO); } @catch (NSException *e) { img = nil; }
    if (img) LKTStat(@"ui.notifyUIIcon:", YES);
    return img;
}

static UIImage *LKTImageNamedWithBundleUnsafe(NSString *name, NSString *bundleID) {
    if (gThemeRoots.count == 0 || ![name isKindOfClass:[NSString class]] || name.length == 0) return nil;
    if (LKTIsSpringBoardSearchGlyphKey(name)) return nil;
    if (gUIGlobalIndex.count == 0 && gUIBundleIndex.count == 0) return nil;
    // v1.7.107：AppTools 自身资源（含激活状态图标）彻底不碰，原样交给 AppTools/系统
    if (LKTIsAppToolsBundle(bundleID)) return nil;
    // 第三方 App：仅当主题里明确有该 App 的 Bundles/Folders 目录时才处理（Sileo/Filza 等），
    // 设置里的插件 PreferenceBundle 依旧不替换，避免误伤。
    if ([bundleID isKindOfClass:[NSString class]] && bundleID.length > 0 &&
        !LKTAllowsNonAppleBundle(bundleID)) return nil;
    NSString *bid = [bundleID isKindOfClass:[NSString class]] ? bundleID.lowercaseString : @"";
    NSCache *cache = gImageCache;
    NSString *cacheKey = [NSString stringWithFormat:@"ui:%@|%@", bid ?: @"", name];
    id cached = [cache objectForKey:cacheKey];
    if (cached) return [cached isKindOfClass:[UIImage class]] ? cached : nil;
    NSString *path = LKTUIPathForNameInBundle(name, bundleID);
    UIImage *img = path ? LKTLoadImageAtPath(path, NO) : nil;
    if (img) LKTKeepImage(cacheKey, img);
    [cache setObject:(img ?: (id)[NSNull null]) forKey:cacheKey];
    return img;
}

static UIImage *LKTImageNamedWithBundle(NSString *name, NSString *bundleID) {
    if (gPanelBypass) return nil;
    UIImage *img = nil;
    @try {
        img = LKTImageNamedWithBundleUnsafe(name, bundleID);
    } @catch (NSException *e) { img = nil; }
    return img;
}

static UIImage *LKTImageNamed(NSString *name) {
    return LKTImageNamedWithBundle(name, nil);
}

// CUINamedImage / CUIThemeRendition 找不到图时会返回 "<image asset 'NAME' in resources for bundle ...>" 描述串，
// 从中把真正的资源名解析出来。
static NSString *LKTParseAssetDesc(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || s.length == 0) return nil;
    NSRange r = [s rangeOfString:@"image asset '"];
    if (r.location == NSNotFound) return s;
    NSUInteger start = r.location + r.length;
    if (start >= s.length) return s;
    NSRange e = [s rangeOfString:@"'" options:0 range:NSMakeRange(start, s.length - start)];
    if (e.location == NSNotFound || e.location <= start) return s;
    return [s substringWithRange:NSMakeRange(start, e.location - start)];
}

// 从 CUINamedImage 取资源名（iOS 16 系统 UI 图片大多从 .car 资源目录取，走这里）
static NSString *LKTNameOfNamedImageRaw(id obj) {
    if (!obj) return nil;
    @try {
        if ([obj respondsToSelector:@selector(imageName)]) {
            id v = [(NSObject *)obj imageName];
            if ([v isKindOfClass:[NSString class]] && ((NSString *)v).length > 0) return (NSString *)v;
        }
        if ([obj respondsToSelector:@selector(name)]) {
            id v = [(NSObject *)obj name];
            if ([v isKindOfClass:[NSString class]] && ((NSString *)v).length > 0) return (NSString *)v;
        }
        for (NSString *key in @[@"name", @"imageName", @"_name"]) {
            @try {
                id v = [obj valueForKey:key];
                if ([v isKindOfClass:[NSString class]] && ((NSString *)v).length > 0) return (NSString *)v;
            } @catch (NSException *e) { (void)e; }
        }
    } @catch (NSException *e) { (void)e; }
    return nil;
}

static NSString *LKTNameOfNamedImage(id obj) {
    return LKTParseAssetDesc(LKTNameOfNamedImageRaw(obj));
}

// 从 CUIThemeRendition 取资源名（.car 里每张图的最终位图都走 -uncroppedImage，
// 能覆盖 CUINamedImage 没覆盖到的系统 UI 图片）
static NSString *LKTRenditionNameRaw(id obj) {
    if (!obj) return nil;
    @try {
        for (NSString *selName in @[@"name", @"renditionName", @"imageName"]) {
            SEL sel = NSSelectorFromString(selName);
            if (![obj respondsToSelector:sel]) continue;
            id v = ((id (*)(id, SEL))[obj methodForSelector:sel])(obj, sel);
            if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) return (NSString *)v;
        }
        id k = nil;
        if ([obj respondsToSelector:@selector(renditionKey)]) k = [(NSObject *)obj renditionKey];
        if (!k && [obj respondsToSelector:@selector(key)]) k = [(NSObject *)obj key];
        if (k) {
            if ([k respondsToSelector:@selector(name)]) {
                id v = [(NSObject *)k name];
                if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) return (NSString *)v;
            }
            @try {
                id v = [k valueForKey:@"name"];
                if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) return (NSString *)v;
            } @catch (NSException *e) { (void)e; }
        }
        for (NSString *ivName in @[@"_key", @"_name"]) {
            Ivar iv = class_getInstanceVariable(object_getClass(obj), ivName.UTF8String);
            if (!iv) continue;
            id v = object_getIvar(obj, iv);
            if (!v) continue;
            if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) return (NSString *)v;
            if ([v respondsToSelector:@selector(name)]) {
                id v2 = [(NSObject *)v name];
                if ([v2 isKindOfClass:[NSString class]] && [(NSString *)v2 length] > 0) return (NSString *)v2;
            }
        }
    } @catch (NSException *e) { (void)e; }
    return nil;
}

static NSString *LKTRenditionName(id obj) {
    return LKTParseAssetDesc(LKTRenditionNameRaw(obj));
}

// 长期持有替换给系统的 CGImage，避免返回后提前释放
static CGImageRef LKTHoldCGImage(NSString *key, CGImageRef cg) {
    if (!cg || key.length == 0) return NULL;
    @synchronized([NSValue class]) {
        if (!gCGKeep) gCGKeep = [NSMutableDictionary dictionary];
        NSValue *v = gCGKeep[key];
        if (v) return (CGImageRef)v.pointerValue;
        CGImageRetain(cg);
        gCGKeep[key] = [NSValue valueWithPointer:cg];
    }
    return cg;
}

// 从系统文件路径里提取可能对应的 bundle 目录名（AccessibilitySettings.bundle -> accessibilitysettings /
// com.apple.accessibilitysettings；PreferencesUI.framework -> preferencesui / com.apple.preferencesui）
static NSArray<NSString *> *LKTCandidateBundleIDsForPath(NSString *path) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    void (^add)(NSString *) = ^(NSString *s) {
        if (![s isKindOfClass:[NSString class]] || s.length == 0) return;
        NSString *low = s.lowercaseString;
        if (![out containsObject:low]) [out addObject:low];
    };
    for (NSString *part in [path componentsSeparatedByString:@"/"]) {
        NSString *low = part.lowercaseString;
        if ([low hasSuffix:@".bundle"] || [low hasSuffix:@".framework"] ||
            [low hasSuffix:@".app"] || [low hasSuffix:@".appex"]) {
            NSString *base = part.stringByDeletingPathExtension;
            add(part);
            add(base);
            if (![base.lowercaseString hasPrefix:@"com.apple."]) {
                add([@"com.apple." stringByAppendingString:base]);
            }
            // 系统框架名与主题 Bundles 目录常见命名不一致：补别名
            NSString *bl = base.lowercaseString;
            if ([bl containsString:@"preferencesui"] || [bl containsString:@"preferences-ui"]) {
                add(@"com.apple.preferences-ui-framework");
                add(@"preferencesui");
            }
            if ([bl isEqualToString:@"preferences"] || [bl containsString:@"preferences-framework"]) {
                add(@"com.apple.preferences");
                add(@"com.apple.preferences-framework");
                add(@"com.apple.preferences-ui-framework");
                add(@"preferences");
            }
            if ([bl isEqualToString:@"uikitcore"] || [bl isEqualToString:@"uikit"]) {
                add(@"com.apple.uikit");
                add(@"uikit");
            }
        }
    }
    NSString *lowerPath = path.lowercaseString;
    if ([lowerPath containsString:@"/preferences.app/"] ||
        [lowerPath containsString:@"/preferencebundles/"] ||
        [lowerPath containsString:@"/preferencesui"]) {
        add(@"com.apple.preferences");
        add(@"com.apple.preferences-ui-framework");
        add(@"com.apple.preferences-framework");
        add(@"preferences");
        add(@"preferencesui");
    }
    if ([path rangeOfString:@"/SpringBoard.app/"].location != NSNotFound) {
        add(@"com.apple.springboard");
        add(@"springboard");
    }
    return out;
}

// 按系统文件路径查找主题 UI 图片（覆盖 imageWithContentsOfFile: / imageAtPath: 加载方式）
// 只处理系统路径，绝不碰 App 沙盒、越狱插件目录与主题自身目录。
static UIImage *LKTSystemImageForPathUncachedRaw(NSString *path) {
    if (gWeTypeExtProcess) return nil; // v1.7.101：微信输入法键盘扩展保持原生图标
    if (!gEnabled || ![path isKindOfClass:[NSString class]] || path.length == 0) return nil;
    if ([path rangeOfString:@"/LowKeyTheme/"].location != NSNotFound) return nil;
    // 真实 App 沙盒（微信等）一律不碰
    if ([path rangeOfString:@"/var/containers/Bundle/Application/"].location != NSNotFound) return nil;
    if ([path rangeOfString:@"/var/mobile/Containers/"].location != NSNotFound) return nil;
    // 允许系统卷 + 越狱插件目录（按图片名回退匹配主题）。
    // 越狱插件 PreferenceBundles 提供的系统 UI 图（如 oneUIPreferences.bundle/Connectivity@3.png）
    // 在 iOS 16 设置里会被系统实际加载，排除 /var/jb 会导致设置内 UI 永远替换不上。
    // 通用名（icon/appicon 等）仍由后面的 LKTIsGenericImageKey 保护，只做精确 bundle 匹配，避免串图。
    if (![path hasPrefix:@"/System/Library/"] && ![path hasPrefix:@"/System/Applications/"] &&
        ![path hasPrefix:@"/Applications/"] && ![path hasPrefix:@"/private/preboot/"] &&
        ![path hasPrefix:@"/var/jb/"]) {
        return nil;
    }
    NSString *ext = path.pathExtension.lowercaseString;
    if (![ext isEqualToString:@"png"] && ![ext isEqualToString:@"jpg"] &&
        ![ext isEqualToString:@"jpeg"] && ![ext isEqualToString:@"pdf"] &&
        ![ext isEqualToString:@"svg"]) return nil;
    NSString *file = path.lastPathComponent;
    if (file.length == 0) return nil;
    // 图标遮罩（AppIconMask 等）重定向到主题遮罩
    if (LKTIsGenericMaskName(file) && gMaskIndex[@"*"]) {
        LKTNoteUIPath(path, YES, @"mask");
        return LKTLoadImageAtPath(gMaskIndex[@"*"], NO);
    }
    if (gUIGlobalIndex.count == 0 && gUIBundleIndex.count == 0) return nil;
    NSString *key = LKTNormalizeIconName(file);
    if (key.length == 0) return nil;
    NSString *altKey = LKTStripSep(key);
    NSString *altFull = altKey.length ? [@"~" stringByAppendingString:altKey] : nil;
    // v1.7.107：AppTools 自带图标/图片一律不替换，原样使用 AppTools.bundle 资源
    if ([path.lowercaseString rangeOfString:@"apptools.bundle"].location != NSNotFound) return nil;
    NSArray<NSString *> *cands = LKTCandidateBundleIDsForPath(path);
    // 1) 先按路径所属系统 bundle 的精确索引查找（通用名 icon 也能在这一步按所在 bundle 正确匹配）
    for (NSString *b in cands) {
        NSDictionary<NSString *, NSString *> *d = gUIBundleIndex[b];
        if (!d) continue;
        NSString *hitPath = d[key];
        if (!hitPath && altFull) hitPath = d[altFull];
        if (hitPath) {
            UIImage *img = LKTLoadImageAtPath(hitPath, NO);
            if (img) {
                LKTNoteUIPath(path, YES, b);
                LKTStat(@"ui.systemPath:", YES);
                return img;
            }
        }
    }
    // 2) 通用占位名（icon / appicon / settingsicon 等）只允许路径所属系统 bundle 的精确匹配（已在上一步），
    //    不再做全局兜底，否则设置里所有行图标会被同一张图顶掉。
    if (LKTIsGenericImageKey(key)) {
        LKTNoteUIPath(path, NO, @"generic");
        LKTStat(@"ui.systemPath:", NO);
        return nil;
    }
    // 3) 常规查找：全局索引 / 当前主 bundle / 任意系统 bundle 兜底
    NSString *mainBid = [NSBundle mainBundle].bundleIdentifier.lowercaseString ?: @"";
    NSString *bid0 = cands.count ? cands.firstObject : mainBid;
    NSString *hitPath = LKTUILookupKey(key, bid0, mainBid);
    UIImage *img = hitPath ? LKTLoadImageAtPath(hitPath, NO) : nil;
    LKTNoteUIPath(path, img != nil, bid0);
    LKTStat(@"ui.systemPath:", img != nil);
    return img;
}

// 带缓存的路径入口：同一条系统文件路径只解析/读盘一次（命中与未命中都缓存），
// 避免设置启动时上百次重复匹配带来的主线程卡顿。
static UIImage *LKTSystemImageForPathUncached(NSString *path) {
    UIImage *img = nil;
    @try {
        img = LKTSystemImageForPathUncachedRaw(path);
    } @catch (NSException *e) { img = nil; }
    return img;
}

static UIImage *LKTSystemImageForPath(NSString *path) {
    if (gPanelBypass) return nil;
    if (!gEnabled || ![path isKindOfClass:[NSString class]] || path.length == 0) return nil;
    if (LKTIsSpringBoardSearchGlyphKey(path)) return nil;
    id cached = nil;
    @synchronized([NSValue class]) {
        cached = gPathCache[path];
    }
    if (cached) return [cached isKindOfClass:[UIImage class]] ? cached : nil;
    UIImage *img = LKTSystemImageForPathUncached(path);
    @synchronized([NSValue class]) {
        if (!gPathCache) gPathCache = [NSMutableDictionary dictionary];
        NSUInteger pathMax = gLightProcess ? 400 : 5000;
        if (gLightProcess && gPathCache.count >= pathMax) [gPathCache removeAllObjects];
        if (gPathCache.count < pathMax) gPathCache[path] = img ?: (id)[NSNull null];
    }
    return img;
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

// ============================================================================
// v1.7.9 安全版：从这里到 "#endif 安全版结束" 之间的图标/遮罩/UI hook 全部关闭。
// 这些全局 hook 在打开文件夹、进入设置等场景高频触发，抛异常即导致 SpringBoard 崩溃。
// 只保留 %hook UIColor 系统配色（稳定、生效）。用 -Wno-unused-function 允许保留的函数不被调用。
// ============================================================================
// ============================================================================
// 主题引擎 —— 稳定实现
//
// 关键改动（针对 A12+/arm64e 点文件夹、进设置即崩）：
//  1) 改用标准 Logos 生成器（CydiaSubstrate/ElleKit 管理 %orig，正确处理 arm64e PAC），
//     不再用 internal 生成器自己保存原始函数指针。
//  2) hook 点集中在 UIKit 图片层 + 图标模型层的精确方法，
//     不使用“遍历所有类 + method_setImplementation 强行替换”（无限递归根源）。
//  3) 移除危险的全局视图 hook：UIImageView setImage: / SBIconImageView drawRect:layoutSubviews，
//     它们在打开文件夹时对所有图标视图高频触发，是崩溃直接来源。
//  4) 遮罩改为 CoreGraphics 图片合成（返回带遮罩的新图），不再操作 CALayer.mask。
// ============================================================================

// ---- 私有类/方法接口声明（标准 Logos 需要编译期可见）----
@interface UIImage (LKTPrivateAdditions)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)identifier format:(int)format scale:(CGFloat)scale;
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)identifier format:(int)format;
@end

// v1.7.105：系统原生图标不是普通圆角矩形，而是连续曲率超椭圆（squircle）。
// 主题没带遮罩时若用 UIBezierPath 的普通圆角，四角被多切掉一块，看起来比旁边带遮罩的图标
// 小一圈/形状不一致。这里用超椭圆 |x/a|^5 + |y/b|^5 = 1 渲染标准 squircle 遮罩图（缓存复用），
// 再走和主题遮罩相同的 DestinationIn 合成，让无遮罩主题图标和系统/带遮罩图标视觉大小一致。
static UIImage *LKTContinuousIconMask(CGSize size, CGFloat scale) {
    if (size.width <= 0.5 || size.height <= 0.5) return nil;
    if (scale <= 0) scale = 1.0;
    NSString *key = [NSString stringWithFormat:@"stdmask:%.2fx%.2f@%.2f", size.width, size.height, scale];
    @synchronized(gImageCache ?: (id)[NSNull class]) {
        id c = [gImageCache objectForKey:key];
        if (c) return [c isKindOfClass:[UIImage class]] ? c : nil;
    }
    UIImage *out = nil;
    @try {
        UIGraphicsBeginImageContextWithOptions(size, NO, scale);
        CGContextRef ctx = UIGraphicsGetCurrentContext();
        if (ctx) {
            CGFloat cx = size.width * 0.5, cy = size.height * 0.5;
            CGFloat hw = cx, hh = cy;
            const NSInteger N = 180;
            CGMutablePathRef path = CGPathCreateMutable();
            for (NSInteger i = 0; i <= N; i++) {
                CGFloat t = (CGFloat)(2.0 * M_PI * (double)i / (double)N);
                CGFloat cs = cos(t), sn = sin(t);
                // 超椭圆 x = a*sign(cos)*|cos|^(2/n), y = b*sign(sin)*|sin|^(2/n)，n=5 贴近 iOS squircle
                CGFloat x = cs < 0 ? -pow(-cs, 0.4) : pow(cs, 0.4);
                CGFloat y = sn < 0 ? -pow(-sn, 0.4) : pow(sn, 0.4);
                CGPoint p = CGPointMake(cx + hw * x, cy + hh * y);
                if (i == 0) CGPathMoveToPoint(path, NULL, p.x, p.y);
                else CGPathAddLineToPoint(path, NULL, p.x, p.y);
            }
            CGPathCloseSubpath(path);
            CGContextAddPath(ctx, path);
            CGContextSetRGBFillColor(ctx, 0.0, 0.0, 0.0, 1.0);
            CGContextFillPath(ctx);
            CGPathRelease(path);
            out = UIGraphicsGetImageFromCurrentImageContext();
        }
        UIGraphicsEndImageContext();
        if (out) LKTKeepImage(key, out);
    } @catch (NSException *e) { out = nil; }
    @synchronized(gImageCache ?: (id)[NSNull class]) {
        if (gImageCache) [gImageCache setObject:(out ?: (id)[NSNull null]) forKey:key];
    }
    return out;
}

// ---- 遮罩合成：把主题遮罩应用到图标图，返回新图（纯图片处理，不碰视图/layer）----
static UIImage *LKTMaskedIcon(UIImage *img, NSString *bid) {
    if (!img) return img;
    UIImage *mask = LKTIconMaskForBundle(bid);
    if (!mask) mask = LKTIconMaskForBundle(@"*");
    @try {
        CGSize size = img.size;
        if (size.width <= 0 || size.height <= 0) return img;
        CGFloat scale = img.scale > 0 ? img.scale : 1.0;
        UIGraphicsBeginImageContextWithOptions(size, NO, scale);
        CGRect r = CGRectMake(0, 0, size.width, size.height);
        if (mask) {
            [img drawInRect:r];
            // DestinationIn：保留图标像素、仅按遮罩 alpha 裁切（普通叠加会把遮罩白色画在图标上）
            [mask drawInRect:r blendMode:kCGBlendModeDestinationIn alpha:1.0];
        } else {
            // v1.7.103：主题没带遮罩时内置圆角裁切，避免主题图标直接显示成方块。
            // v1.7.105：改用系统 continuous 曲率的标准 squircle 遮罩，避免普通圆角切角过多
            // 导致无遮罩图标看起来比带遮罩图标小一圈。
            UIImage *stdMask = LKTContinuousIconMask(size, scale);
            if (stdMask) {
                [img drawInRect:r];
                [stdMask drawInRect:r blendMode:kCGBlendModeDestinationIn alpha:1.0];
            } else {
                CGFloat side = MIN(size.width, size.height);
                CGFloat radius = side * 0.2237;
                UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:radius];
                [path addClip];
                [img drawInRect:r];
            }
        }
        UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
        return out ?: img;
    } @catch (NSException *e) {
        (void)e;
        return img;
    }
}

// v1.7.104：兼容 AppTools（com.flex2areo.apptools）自定义图标。
// AppTools 的“更改图标”把 App 自定义图标保存在自身 PreferenceBundle 的 Editor/<bundleID>.png；
// 主题图标在 SBHIconImageCache / LSApplicationProxy 出口无条件返回，会把它盖回主题图标，
// 表现为 AppTools 改完图标不生效、又变回主题图。这里扫描 Editor 目录，凡 AppTools 已为其
// 设置自定义图标的 App，主题图标一律让位（返回 nil），交给 AppTools/系统显示自定义图标。
static NSSet<NSString *> *gAppToolsCustomBids = nil;
static NSTimeInterval gAppToolsCustomBidStamp = 0;
static int gAppToolsInstalledCheck = 0;
static BOOL gAppToolsInstalled = NO;

static BOOL LKTAppToolsIsInstalled(void) {
    if (!gAppToolsInstalledCheck) {
        gAppToolsInstalledCheck = 1;
        NSFileManager *fm = [NSFileManager defaultManager];
        gAppToolsInstalled = [fm fileExistsAtPath:@"/var/jb/Library/PreferenceBundles/AppTools.bundle"] ||
                             [fm fileExistsAtPath:@"/var/jb/Library/PreferenceBundles/AppTools.bundle/Editor"] ||
                             [fm fileExistsAtPath:@"/var/jb/Library/MobileSubstrate/DynamicLibraries/AppTool.dylib"];
    }
    return gAppToolsInstalled;
}

static void LKTRefreshAppToolsCustomIconSet(void) {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    // v1.7.121：目录扫描由每秒一次放宽到 10 秒一次，降低常驻 CPU/磁盘开销（自定义图标变更不频繁）
    if (gAppToolsCustomBids && (now - gAppToolsCustomBidStamp) < 10.0) return;
    NSMutableSet<NSString *> *set = [NSMutableSet set];
    NSArray<NSString *> *dirs = @[
        @"/var/jb/Library/PreferenceBundles/AppTools.bundle/Editor",
        @"/Library/PreferenceBundles/AppTools.bundle/Editor",
    ];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *dir in dirs) {
        @try {
            for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
                NSString *n = f.lowercaseString;
                if (![n hasSuffix:@".png"] && ![n hasSuffix:@".jpg"] && ![n hasSuffix:@".jpeg"]) continue;
                NSString *base = [n stringByDeletingPathExtension];
                while ([base hasSuffix:@"@3x"] || [base hasSuffix:@"@2x"] || [base hasSuffix:@"@1x"])
                    base = [base stringByDeletingPathExtension];
                if (base.length > 0) [set addObject:base];
            }
        } @catch (NSException *e) { (void)e; }
    }
    gAppToolsCustomBids = [set copy] ?: [NSSet set];
    gAppToolsCustomBidStamp = now;
}

static BOOL LKTAppToolsHasCustomIconForBid(NSString *bid) {
    if (![bid isKindOfClass:[NSString class]] || bid.length == 0) return NO;
    if (!LKTAppToolsIsInstalled()) return NO;
    LKTRefreshAppToolsCustomIconSet();
    return [gAppToolsCustomBids containsObject:bid.lowercaseString];
}

// v1.7.113：从文件路径解析 bundleID（分享面板 _UIActivityBundleImageConfiguration 的
// _bundlePath / NSBundle 路径 / 扩展插件路径都可能是路径而非 bundleID）。
// 对 .appex / PlugIns 路径优先返回宿主 .app 的 bundleID（主题 App 图标通常按宿主 App 命名）。
static NSString *LKTBundleIDForFilesystemPath(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || s.length == 0) return nil;
    BOOL looksPath = ([s rangeOfString:@"/"].location != NSNotFound ||
                      [s hasSuffix:@".app"] || [s hasSuffix:@".appex"] || [s hasSuffix:@".bundle"]);
    if (!looksPath) return nil;
    @try {
        NSBundle *b = [NSBundle bundleWithPath:s];
        if (b.bundleIdentifier.length > 0) return b.bundleIdentifier;
    } @catch (NSException *e) { (void)e; }
    // 路径可能指向包内某个文件：取最外层 .app 目录读 Info.plist
    NSString *appPath = nil;
    NSMutableString *cur = [NSMutableString string];
    for (NSString *comp in s.pathComponents) {
        if (comp.length == 0 || [comp isEqualToString:@"/"]) continue;
        [cur appendString:@"/"];
        [cur appendString:comp];
        if ([comp hasSuffix:@".app"]) appPath = [cur copy];
    }
    if (appPath.length) {
        @try {
            NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
                                  [appPath stringByAppendingPathComponent:@"Info.plist"]];
            id bid = info[@"CFBundleIdentifier"];
            if ([bid isKindOfClass:[NSString class]] && [(NSString *)bid length] > 0) return (NSString *)bid;
        } @catch (NSException *e) { (void)e; }
    }
    return nil;
}

// v1.7.113：从任意标识（bundleID / 扩展 bundleID / 路径 / 系统 activityType）生成主题图标候选。
// 分享面板里的分享扩展常是 com.xxx.App.ShareExtension / com.tencent.workbuddy.app.share，
// 逐级去掉末段即可回退到宿主 App 的 IconBundles 图标。
static NSArray<NSString *> *LKTAppIdentifierCandidates(NSString *ident) {
    if (![ident isKindOfClass:[NSString class]] || ident.length == 0) return @[];
    NSMutableArray<NSString *> *cands = [NSMutableArray array];
    void (^add)(NSString *) = ^(NSString *v) {
        if ([v isKindOfClass:[NSString class]] && v.length > 0 && ![cands containsObject:v]) [cands addObject:v];
    };
    if ([ident rangeOfString:@"/"].location != NSNotFound || [ident hasSuffix:@".app"] || [ident hasSuffix:@".appex"]) {
        NSString *pbid = LKTBundleIDForFilesystemPath(ident);
        if (pbid.length) ident = pbid;
    }
    NSString *low = ident.lowercaseString ?: @"";
    if ([low hasPrefix:@"com.apple.uiactivity"] || [low rangeOfString:@".activity."].location != NSNotFound) {
        if ([low rangeOfString:@"activity.message"].location != NSNotFound) ident = @"com.apple.MobileSMS";
        else if ([low rangeOfString:@"activity.mail"].location != NSNotFound) ident = @"com.apple.mobilemail";
        else return @[];
        low = ident.lowercaseString ?: @"";
    }
    NSString *cur = ident;
    for (int i = 0; i < 5 && cur.length > 0; i++) {
        add(cur);
        NSRange r = [cur rangeOfString:@"." options:NSBackwardsSearch];
        if (r.location == NSNotFound) break;
        cur = [cur substringToIndex:r.location];
        if ([cur rangeOfString:@"."].location == NSNotFound) break;
    }
    // v1.7.153：无点号 bundleID / 中国电信别名（CtClient ↔ com.ct.client）互相补全候选
    NSArray<NSString *> *baseCands = [cands copy];
    for (NSString *c in baseCands) {
        for (NSString *a in LKTIconBundleAliasGroup(c)) add(a);
    }
    (void)low;
    return [cands copy];
}

// v1.7.134：判断 bundleID 是否属于 App 扩展/插件（.appex）。
// 分享面板第三方动作行的单色字形来自扩展自身（每个扩展一份），若把我们按宿主 App 图标表
// 命中的整块主题 App 图标返回给它，系统会把整块方块当模板染成纯黑/纯白。此类 bundleID
// 一律不参与主题 App 图标替换，保留系统原生扩展字形；顶部应用行是宿主 App 自身 bundleID。
static BOOL LKTIsExtensionBundleID(NSString *bid) {
    if (![bid isKindOfClass:[NSString class]] || bid.length == 0) return NO;
    if ([bid rangeOfString:@".appex"].location != NSNotFound) return YES;
    NSNumber *cached = nil;
    @synchronized([NSValue class]) { cached = gExtBidCache[bid]; }
    if (cached) return cached.boolValue;
    BOOL ext = NO;
    @try {
        Class LSCls = NSClassFromString(@"LSApplicationProxy");
        if (LSCls) {
            SEL sp = NSSelectorFromString(@"applicationProxyForIdentifier:");
            if ([LSCls respondsToSelector:sp]) {
                id proxy = ((id (*)(id, SEL, id))objc_msgSend)((id)LSCls, sp, bid);
                if (proxy) {
                    SEL st = NSSelectorFromString(@"applicationType");
                    if ([proxy respondsToSelector:st]) {
                        id t = ((id (*)(id, SEL))objc_msgSend)(proxy, st);
                        if ([t isKindOfClass:[NSString class]]) {
                            NSString *tl = ((NSString *)t).lowercaseString;
                            if ([tl rangeOfString:@"plugin"].location != NSNotFound ||
                                [tl rangeOfString:@"extension"].location != NSNotFound) ext = YES;
                        }
                    }
                    if (!ext) {
                        for (NSString *k in @[@"bundlePath", @"bundleURL", @"containerURL"]) {
                            @try {
                                id v = [proxy valueForKey:k];
                                NSString *bp = nil;
                                if ([v isKindOfClass:[NSURL class]]) bp = ((NSURL *)v).path;
                                else if ([v isKindOfClass:[NSString class]]) bp = (NSString *)v;
                                if (bp.length &&
                                    ([bp rangeOfString:@".appex"].location != NSNotFound ||
                                     [bp rangeOfString:@"/PlugIns/"].location != NSNotFound)) {
                                    ext = YES;
                                    break;
                                }
                            } @catch (NSException *e) { (void)e; }
                        }
                    }
                }
            }
        }
    } @catch (NSException *e) { (void)e; }
    if (!ext) {
        NSString *low = bid.lowercaseString;
        static NSArray<NSString *> *keys = nil;
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            keys = @[@"shareextension", @"share-extension", @"sharesheet", @"widgetextension",
                     @"notification-service", @"keyboardextension", @"pluginextension",
                     @"uiactivityextension", @"activityextension"];
        });
        for (NSString *k in keys) {
            if ([low rangeOfString:k].location != NSNotFound) { ext = YES; break; }
        }
        if (!ext && ([low rangeOfString:@"extension"].location != NSNotFound ||
                     [low rangeOfString:@"plugin"].location != NSNotFound)) ext = YES;
        if (!ext && ([low hasSuffix:@".extension"] || [low hasSuffix:@".share"] ||
                     [low rangeOfString:@".share."].location != NSNotFound)) ext = YES;
        if (!ext && [low hasPrefix:@"com.apple.uiactivity"]) ext = YES;
    }
    @synchronized([NSValue class]) {
        if (!gExtBidCache) gExtBidCache = [NSMutableDictionary dictionary];
        if (gExtBidCache.count > 2000) [gExtBidCache removeAllObjects];
        gExtBidCache[bid] = @(ext);
    }
    return ext;
}

// ---- 按 bundleID 取主题图标（带遮罩），未命中返回 nil ----
static UIImage *LKTThemedIconForBid(NSString *bid) {
    if (gWeTypeExtProcess) return nil; // v1.7.101：微信输入法键盘扩展禁用
    if (LKTIsExtensionBundleID(bid)) return nil; // v1.7.134：扩展/分享插件字形保留原生
    if (gPanelBypass || !gEnabled) return nil;
    // v1.7.104：AppTools 已给该 App 设置自定义图标时，主题让位，避免把自定义图标覆盖回主题图标
    if (LKTAppToolsHasCustomIconForBid(bid)) {
        LKTStat(@"icon.apptoolsCustomSkip:", YES);
        return nil;
    }
    UIImage *themed = LKTIconForBundle(bid);
    if (!themed) return nil;
    LKTStat(@"icon.themed", YES);
    LKTShareThemeTrace(bid);
    NSString *mk = [NSString stringWithFormat:@"masked:%ld:%@", (long)gIconOverrideGen, bid.lowercaseString ?: @""];
    // v1.7.82：通知图标在后台队列取图，和主线程缓存读写并发，这里加锁避免字典竞态
    @synchronized([NSValue class]) {
        id c = gImageKeep ? gImageKeep[mk] : nil;
        if (c) return [c isKindOfClass:[UIImage class]] ? (UIImage *)c : nil;
    }
    UIImage *out = LKTMaskedIcon(themed, bid);
    if (out) LKTKeepImage(mk, out);
    return out;
}

// v1.7.49：分享面板顶部的应用图标（微信/TrollStore/Filza 等）也按主题 App 图标素材替换。
// 按 bundleID（含扩展 bundleID 逐级回退到宿主 App）在 IconBundles/Icons 中取主题图标，
// 并应用主题遮罩。
static UIImage *LKTThemedAppIconForIdentifier(NSString *ident) {
    if (gPanelBypass || !gEnabled) return nil;
    if (![ident isKindOfClass:[NSString class]] || ident.length == 0) return nil;
    // v1.7.135：修复 1.7.134 的漏洞——旧版只逐个候选检查扩展标记，
    // 扩展 ID 的候选列表会回退到宿主 App ID，LKTThemedIconForBid(宿主) 命中并返回整块主题图标，
    // 系统再把它当模板染黑/染白。这里先按原始 ident 判定：扩展一律不套用主题 App 图标。
    if (LKTIsExtensionBundleID(ident)) {
        LKTShareExtSkipTrace(ident);
        return nil;
    }
    NSArray<NSString *> *cands = LKTAppIdentifierCandidates(ident);
    for (NSString *c in cands) {
        UIImage *img = LKTThemedIconForBid(c);
        if (img) return img;
    }
    return nil;
}

// ================= v1.7.140：分享面板动作行（activityCategory=0）主题图标直投 =================
// 1.7.139 诊断（WeChat 进程）证明：SFUI actionNative 命中并全程放行原生后，第三方动作行
// 依然是纯黑/纯白圆角方块——根因不是我们中途替换了图标，而是系统把「不透明 App 图标」
// 当模板字形（ISImageDescriptor.templateVariant / imageWithRenderingMode:2）整体染成单色。
// 修复：在 SFUIActivityImageProvider performImageRequest: 层对动作行请求直接投递主题 App 图标
// （原色、按系统动作按钮宽度等比缩放），绕过模板染色；未命中主题的扩展仍走原生回退。
static UIImage *LKTThemedIconForBidUnrestricted(NSString *bid) {
    if (gWeTypeExtProcess) return nil;
    if (gPanelBypass || !gEnabled) return nil;
    if (![bid isKindOfClass:[NSString class]] || bid.length == 0) return nil;
    if (LKTAppToolsHasCustomIconForBid(bid)) return nil;
    UIImage *themed = LKTIconForBundle(bid);
    if (!themed) return nil;
    NSString *mk = [NSString stringWithFormat:@"maskedA:%ld:%@", (long)gIconOverrideGen, bid.lowercaseString ?: @""];
    @synchronized([NSValue class]) {
        id c = gImageKeep ? gImageKeep[mk] : nil;
        if (c) return [c isKindOfClass:[UIImage class]] ? (UIImage *)c : nil;
    }
    UIImage *out = LKTMaskedIcon(themed, bid);
    if (!out) out = themed;
    if (out) LKTKeepImage(mk, out);
    return out;
}

static BOOL LKTIsUUIDString(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || s.length != 36) return NO;
    const char *c = s.UTF8String;
    if (!c) return NO;
    for (int i = 0; i < 36; i++) {
        if (i == 8 || i == 13 || i == 18 || i == 23) {
            if (c[i] != '-') return NO;
        } else if (!((c[i] >= '0' && c[i] <= '9') || (c[i] >= 'a' && c[i] <= 'f') || (c[i] >= 'A' && c[i] <= 'F'))) {
            return NO;
        }
    }
    return YES;
}

// 动作行标识 → 主题图标：支持扩展 bundleID / activityType 逐级回退到宿主 App bundleID
static NSArray<NSString *> *LKTActivityIdentifierCandidates(id obj);
static UIImage *LKTThemeIconForActionIdent(NSString *ident) {
    if (![ident isKindOfClass:[NSString class]] || ident.length < 3) return nil;
    if (!gIconIndex || gIconIndex.count == 0) return nil;
    NSString *low = ident.lowercaseString;
    if (LKTIsUUIDString(low)) return nil;
    if ([low hasPrefix:@"com.apple."]) return nil; // 系统动作（复制/存储到文件等）保留原生
    if ([low rangeOfString:@"."].location == NSNotFound) return nil;
    if ([low rangeOfString:@"/"].location != NSNotFound || [low rangeOfString:@" "].location != NSNotFound) return nil;
    // 1. 精确命中
    if (gIconIndex[low]) {
        UIImage *img = LKTThemedIconForBidUnrestricted(low);
        if (img) return img;
    }
    // 2. 逐级去尾：com.foo.bar.shareextension → com.foo.bar → com.foo
    NSArray<NSString *> *parts = [low componentsSeparatedByString:@"."];
    for (NSInteger n = (NSInteger)parts.count - 1; n >= 2; n--) {
        NSString *c = [[parts subarrayWithRange:NSMakeRange(0, (NSUInteger)n)] componentsJoinedByString:@"."];
        if (!gIconIndex[c]) continue;
        UIImage *img = LKTThemedIconForBidUnrestricted(c);
        if (img) return img;
    }
    // 3. 最长前缀键匹配（扩展 ID 中间带自定义段时兜底）
    NSString *bestKey = nil;
    for (NSString *k in gIconIndex) {
        if (k.length < 3 || k.length >= low.length) continue;
        if ([low hasPrefix:k] && [low characterAtIndex:k.length] == '.') {
            if (!bestKey || k.length > bestKey.length) bestKey = k;
        }
    }
    if (bestKey) return LKTThemedIconForBidUnrestricted(bestKey);
    return nil;
}

// ================= v1.7.143：分享面板顶部应用行（activityCategory=1）主题图标解析 =================
// 顶部应用行的标识经常是分享扩展的 bundleID（如 com.tencent.xin.xxxShareExt），
// 1.7.135 起 LKTThemedAppIconForIdentifier 为保护动作行模板字形会直接跳过扩展 ID，
// 导致顶部应用行也拿不到主题图标（1.7.123 没有该扩展过滤）。
// 这里专供“应用行”使用：允许扩展 ID 逐级回退到宿主 App，动作行（category=0）仍保持原生。
static NSInteger LKTActivityCategoryOf(id act) {
    if (!act || act == (id)[NSNull null]) return 0;
    @try {
        SEL s = NSSelectorFromString(@"activityCategory");
        if ([act respondsToSelector:s]) return (NSInteger)((long long (*)(id, SEL))objc_msgSend)(act, s);
        Class ac = object_getClass(act);
        if ([ac respondsToSelector:s]) return (NSInteger)((long long (*)(id, SEL))objc_msgSend)((id)ac, s);
    } @catch (NSException *e) { (void)e; }
    @try {
        id v = [act valueForKey:@"activityCategory"];
        if ([v respondsToSelector:@selector(integerValue)]) return [v integerValue];
    } @catch (NSException *e) { (void)e; }
    return 0;
}

static BOOL LKTIsBuiltinSystemActivity(id activity);
static NSString *LKTActivityTypeOf(id activity);
static UIImage *LKTThemedAppRowIconForIdentifier(NSString *ident) {
    if (gPanelBypass || !gEnabled) return nil;
    if (![ident isKindOfClass:[NSString class]] || ident.length == 0) return nil;
    if (gWeTypeExtProcess) return nil;
    NSString *low = ident.lowercaseString;
    if (LKTIsUUIDString(low)) return nil;
    // v1.7.145：系统内置活动类型（如 com.apple.UIKit.activity.AirDrop）不是 App 分享目标，
    // 禁止拿去做去尾/前缀回退，否则会把主题里无关图标套到隔空投送等系统动作上变成方块。
    // v1.7.148：旧系统（iOS 17/18）顶部应用行的信息/邮件活动类型为
    // com.apple.UIKit.activity.Message / .Mail，映射到系统 App bundleID 后继续查主题图标；
    // 其余 com.apple.UIKit.activity.* 仍保持原生，避免隔空投送等再次被误替换。
    if ([low hasPrefix:@"com.apple.uikit.activity."]) {
        NSString *suffix = [low substringFromIndex:[@"com.apple.uikit.activity." length]];
        if ([suffix isEqualToString:@"message"]) {
            ident = @"com.apple.MobileSMS";
            low = ident.lowercaseString;
        } else if ([suffix isEqualToString:@"mail"]) {
            ident = @"com.apple.mobilemail";
            low = ident.lowercaseString;
        } else {
            return nil;
        }
    } else if ([low hasPrefix:@"com.apple.uikit."]) {
        return nil;
    }
    if ([low rangeOfString:@"."].location == NSNotFound) return nil;
    if ([low rangeOfString:@"/"].location != NSNotFound || [low rangeOfString:@" "].location != NSNotFound) return nil;
    NSMutableArray<NSString *> *cands = [NSMutableArray array];
    void (^addCand)(NSString *) = ^(NSString *c) {
        if (![c isKindOfClass:[NSString class]] || c.length < 3) return;
        if ([c rangeOfString:@"."].location == NSNotFound) return;
        if (![cands containsObject:c]) [cands addObject:c];
    };
    addCand(low);
    for (NSString *c in LKTAppIdentifierCandidates(ident)) addCand(c.lowercaseString);
    // 逐级去尾（扩展 ID 中间带自定义段时兜底）
    NSArray<NSString *> *parts = [low componentsSeparatedByString:@"."];
    for (NSInteger n = (NSInteger)parts.count - 1; n >= 2; n--) {
        addCand([[parts subarrayWithRange:NSMakeRange(0, (NSUInteger)n)] componentsJoinedByString:@"."]);
    }
    for (NSString *c in cands) {
        if (!gIconIndex[c]) continue;
        UIImage *img = LKTThemedIconForBidUnrestricted(c);
        if (img) return img;
    }
    // 最长前缀键匹配（扩展 ID 中间带自定义段时兜底）
    NSString *bestKey = nil;
    if (gIconIndex) {
        for (NSString *k in gIconIndex) {
            if (k.length < 3 || k.length >= low.length) continue;
            if ([low hasPrefix:k] && [low characterAtIndex:k.length] == '.') {
                if (!bestKey || k.length > bestKey.length) bestKey = k;
            }
        }
    }
    if (bestKey) return LKTThemedIconForBidUnrestricted(bestKey);
    return nil;
}

static UIImage *LKTThemedAppRowIconForActivity(id activity) {
    if (!activity || activity == (id)[NSNull null]) return nil;
    if (LKTIsBuiltinSystemActivity(activity)) return nil;
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    void (^add)(NSString *) = ^(NSString *s) {
        if ([s isKindOfClass:[NSString class]] && s.length >= 3 && ![ids containsObject:s]) [ids addObject:s];
    };
    for (NSString *s in LKTActivityIdentifierCandidates(activity)) add(s);
    for (NSString *sel in @[@"applicationBundleIdentifier", @"_bundleIdentifierForActivityImageCreation"]) {
        @try {
            SEL ss = NSSelectorFromString(sel);
            if ([activity respondsToSelector:ss]) {
                id v = ((id (*)(id, SEL))objc_msgSend)(activity, ss);
                if ([v isKindOfClass:[NSString class]]) add((NSString *)v);
            }
        } @catch (NSException *e) { (void)e; }
    }
    // v1.7.148：旧系统（iOS 17/18）顶部应用行的信息/邮件活动补充宿主 App bundleID 候选，
    // 避免只有 com.apple.UIKit.activity.Message/.Mail 时 appRowActMiss 回退原生图标。
    @try {
        NSString *cn = NSStringFromClass([activity class]) ?: @"";
        NSString *ty = LKTActivityTypeOf(activity) ?: @"";
        NSString *tyLow = ty.lowercaseString ?: @"";
        if ([cn isEqualToString:@"UIMessageActivity"] || [tyLow hasSuffix:@".message"])
            add(@"com.apple.MobileSMS");
        if ([cn isEqualToString:@"UIMailActivity"] || [tyLow hasSuffix:@".mail"])
            add(@"com.apple.mobilemail");
    } @catch (NSException *e) { (void)e; }
    for (NSString *ident in ids) {
        UIImage *img = LKTThemedAppRowIconForIdentifier(ident);
        if (img) return img;
    }
    return nil;
}

static UIImage *LKTThemedAppRowIconForBundlePath(NSString *path) {
    if (![path isKindOfClass:[NSString class]] || path.length == 0) return nil;
    NSString *bid = nil;
    @try { bid = LKTBundleIDForFilesystemPath(path); } @catch (NSException *e) { bid = nil; }
    if (bid.length) {
        UIImage *img = LKTThemedAppRowIconForIdentifier(bid);
        if (img) return img;
    }
    return nil;
}

static UIImage *LKTThemedAppRowIconForBundleHelper(id helper) {
    if (!helper) return nil;
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    void (^add)(NSString *) = ^(NSString *s) {
        if ([s isKindOfClass:[NSString class]] && s.length >= 3 && ![ids containsObject:s]) [ids addObject:s];
    };
    @try {
        id bp = nil;
        @try { bp = [helper valueForKey:@"bundleProxy"]; } @catch (NSException *e) { bp = nil; }
        if (bp) {
            for (NSString *s in LKTActivityIdentifierCandidates(bp)) add(s);
            SEL cb = NSSelectorFromString(@"containingBundle");
            if ([bp respondsToSelector:cb]) {
                id c = ((id (*)(id, SEL))objc_msgSend)(bp, cb);
                if (c) {
                    for (NSString *s in LKTActivityIdentifierCandidates(c)) add(s);
                }
            }
        }
        for (NSString *s in LKTActivityIdentifierCandidates(helper)) add(s);
    } @catch (NSException *e) { (void)e; }
    for (NSString *ident in ids) {
        UIImage *img = LKTThemedAppRowIconForIdentifier(ident);
        if (img) return img;
    }
    return nil;
}

static void LKTShareTraceOnce(NSString *key, NSString *line);

// 从 SFUI 请求里收集可能的 bundleID / 扩展标识（活动对象 + 请求 identifier）
static NSArray<NSString *> *LKTSFUIActionIdentCandidates(id request) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    void (^add)(NSString *) = ^(NSString *s) {
        if (![s isKindOfClass:[NSString class]] || s.length < 3) return;
        if ([s rangeOfString:@"."].location == NSNotFound) return;
        if ([s rangeOfString:@"/"].location != NSNotFound) return;
        if ([s rangeOfString:@" "].location != NSNotFound) return;
        if (![out containsObject:s]) [out addObject:s];
    };
    @try {
        SEL aSel = NSSelectorFromString(@"activity");
        id act = [request respondsToSelector:aSel] ? ((id (*)(id, SEL))objc_msgSend)(request, aSel) : nil;
        if (act && act != (id)[NSNull null]) {
            for (NSString *s in LKTActivityIdentifierCandidates(act)) add(s);
            @try { add([act valueForKey:@"activityType"]); } @catch (NSException *e) { (void)e; }
        }
    } @catch (NSException *e) { (void)e; }
    @try {
        id ident = [request valueForKey:@"identifier"];
        if ([ident isKindOfClass:[NSString class]]) add((NSString *)ident);
    } @catch (NSException *e) { (void)e; }
    return out;
}

// 收集活动对象/配置对象上的 bundleID / activityType 候选标识
// v1.7.103：_UIActivityBundleImageConfiguration 等私有配置对象的字段名随系统版本不同
// （bundleIdentifier / activityClassName / activityConfiguration / 自定义 ivar），
// 这里同时走 KVC 与运行时 ivar 遍历，尽可能把 bundleID 挖出来。
static void LKTAddActivityIdentValue(id v, NSMutableArray<NSString *> *out, int depth);

static void LKTAddActivityIdentString(NSString *s, NSMutableArray<NSString *> *out) {
    if (![s isKindOfClass:[NSString class]] || s.length == 0) return;
    if (![out containsObject:s]) [out addObject:s];
    // v1.7.113：路径字段（_bundlePath / NSBundle 路径 / 扩展 .appex 路径）解析出 bundleID
    if ([s rangeOfString:@"/"].location != NSNotFound || [s hasSuffix:@".app"] ||
        [s hasSuffix:@".appex"] || [s hasSuffix:@".bundle"]) {
        NSString *pbid = LKTBundleIDForFilesystemPath(s);
        if (pbid.length && ![out containsObject:pbid]) [out addObject:pbid];
    }
}

static void LKTAddActivityIdentValue(id v, NSMutableArray<NSString *> *out, int depth) {
    if (!v || depth > 4) return;
    if ([v isKindOfClass:[NSString class]]) { LKTAddActivityIdentString((NSString *)v, out); return; }
    if ([v isKindOfClass:[NSURL class]]) {
        @try { LKTAddActivityIdentString(((NSURL *)v).path, out); } @catch (NSException *e) { (void)e; }
        return;
    }
    if ([v isKindOfClass:[NSBundle class]]) {
        NSBundle *b = (NSBundle *)v;
        LKTAddActivityIdentString(b.bundleIdentifier, out);
        @try { LKTAddActivityIdentString(b.bundlePath, out); } @catch (NSException *e) { (void)e; }
        return;
    }
    if ([v isKindOfClass:[NSNumber class]] || [v isKindOfClass:[UIImage class]] ||
        [v isKindOfClass:[UIColor class]]) return;
    if ([v isKindOfClass:[NSDictionary class]]) {
        for (id k in (NSDictionary *)v) {
            id val = ((NSDictionary *)v)[k];
            if ([val isKindOfClass:[NSString class]] || [val isKindOfClass:[NSBundle class]] ||
                [val isKindOfClass:[NSURL class]] || [val isKindOfClass:[NSDictionary class]] ||
                [val isKindOfClass:[NSArray class]]) {
                LKTAddActivityIdentValue(val, out, depth + 1);
            }
        }
        return;
    }
    if ([v isKindOfClass:[NSArray class]]) {
        for (id it in (NSArray *)v) {
            if ([it isKindOfClass:[NSString class]] || [it isKindOfClass:[NSBundle class]] ||
                [it isKindOfClass:[NSURL class]]) LKTAddActivityIdentValue(it, out, depth + 1);
        }
        return;
    }
    // 许多私有对象单独实现 _bundleIdentifierForActivityImageCreation
    SEL bs = NSSelectorFromString(@"_bundleIdentifierForActivityImageCreation");
    if ([v respondsToSelector:bs]) {
        @try {
            id bid = ((id (*)(id, SEL))objc_msgSend)(v, bs);
            if ([bid isKindOfClass:[NSString class]]) LKTAddActivityIdentString((NSString *)bid, out);
        } @catch (NSException *e) { (void)e; }
    }
    static NSArray<NSString *> *keys = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = @[@"bundleIdentifier", @"bundleID", @"bundle", @"applicationBundleIdentifier",
                 @"extensionBundleIdentifier", @"activityType", @"activityIdentifier",
                 @"identifier", @"type", @"bundleProxy", @"_bundleProxy", @"bundlePath",
                 @"_bundlePath", @"containingBundle", @"activityBundleHelper", @"_activityBundleHelper",
                 @"configuration", @"_configuration", @"activityConfiguration", @"_activityConfiguration",
                 @"activity", @"_activity", @"activityProxy", @"_activityProxy",
                 @"applicationExtensionRecord", @"extensionRecord",
                 @"applicationExtension", @"_applicationExtension", @"extension", @"_extension"];
    });
    for (NSString *k in keys) {
        @try {
            id b = [v valueForKey:k];
            if (!b || b == v) continue;
            if ([b isKindOfClass:[NSString class]]) LKTAddActivityIdentString((NSString *)b, out);
            else if ([b isKindOfClass:[NSBundle class]]) LKTAddActivityIdentValue(b, out, depth + 1);
            else if (![b isKindOfClass:[NSNumber class]] && ![b isKindOfClass:[UIImage class]])
                LKTAddActivityIdentValue(b, out, depth + 1);
        } @catch (NSException *e) { (void)e; }
    }
}

static NSArray<NSString *> *LKTActivityIdentifierCandidates(id obj) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    if (!obj) return out;
    for (NSString *k in @[@"bundleIdentifier", @"activityType", @"activityIdentifier",
                          @"activityClassName", @"activityConfiguration", @"_activityConfiguration",
                          @"identifier", @"type", @"bundleID", @"bundle",
                          @"bundleProxy", @"_bundleProxy", @"bundlePath", @"_bundlePath",
                          @"activityBundleHelper", @"_activityBundleHelper",
                          @"applicationExtension", @"_applicationExtension", @"extension", @"_extension",
                          @"configuration", @"_configuration"]) {
        @try { LKTAddActivityIdentValue([obj valueForKey:k], out, 0); } @catch (NSException *e) { (void)e; }
    }
    // 代理活动对象里的真实 activity
    for (NSString *k in @[@"activity", @"_activity", @"_activityProxy", @"configuration", @"_configuration",
                          @"activityBundleHelper", @"_activityBundleHelper", @"helper"]) {
        @try {
            id inner = [obj valueForKey:k];
            if (inner && inner != obj) {
                LKTAddActivityIdentValue(inner, out, 1);
                SEL bs = NSSelectorFromString(@"_bundleIdentifierForActivityImageCreation");
                if ([inner respondsToSelector:bs]) {
                    @try { LKTAddActivityIdentValue(((id (*)(id, SEL))objc_msgSend)(inner, bs), out, 1); } @catch (NSException *e) { (void)e; }
                }
            }
        } @catch (NSException *e) { (void)e; }
    }
    // iOS 16 相册/分享面板 activity 自身也用该方法提供 bundleID
    SEL selfBs = NSSelectorFromString(@"_bundleIdentifierForActivityImageCreation");
    if ([obj respondsToSelector:selfBs]) {
        @try { LKTAddActivityIdentValue(((id (*)(id, SEL))objc_msgSend)(obj, selfBs), out, 0); } @catch (NSException *e) { (void)e; }
    }
    // v1.7.113：兜底遍历「名字带 bundle/activity/type/ident/config/helper/proxy/path」的实例 ivar，
    // 通过 KVC 安全读取（避免直接 object_getIvar 碰到 weak 槽位）。
    @try {
        unsigned int ic = 0;
        Ivar *ivars = class_copyIvarList([obj class], &ic);
        for (unsigned int i = 0; i < ic; i++) {
            const char *iname = ivar_getName(ivars[i]);
            if (!iname) continue;
            NSString *ns = [NSString stringWithUTF8String:iname];
            NSString *low = ns.lowercaseString ?: @"";
            if ([low rangeOfString:@"bundle"].location == NSNotFound &&
                [low rangeOfString:@"activity"].location == NSNotFound &&
                [low rangeOfString:@"type"].location == NSNotFound &&
                [low rangeOfString:@"ident"].location == NSNotFound &&
                [low rangeOfString:@"config"].location == NSNotFound &&
                [low rangeOfString:@"helper"].location == NSNotFound &&
                [low rangeOfString:@"proxy"].location == NSNotFound &&
                [low rangeOfString:@"path"].location == NSNotFound) continue;
            id val = nil;
            @try { val = [obj valueForKey:ns]; } @catch (NSException *e) { val = nil; }
            if (!val || val == obj) continue;
            LKTAddActivityIdentValue(val, out, 1);
        }
        if (ivars) free(ivars);
    } @catch (NSException *e) { (void)e; }
    return out;
}

// ================= v1.7.136：_iconForResourceProxy: 代理对象识别 =================
// 1.7.135 诊断确认：iOS 26 分享面板在发起 App 进程内直接调用
//   +[UIImage _iconForResourceProxy:format:]（WorkBuddy 分享时 format=3 和 6 各一次）。
// 传入的代理对象对 bundleIdentifier 的 KVC 取值为空（bid=-），导致主题替换完全没发生。
// 这里用 显式 key / 对象图遍历 / ivar 反射 / description 文本正则 多路提取标识。
static NSString *LKTFirstBundleIDInText(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || s.length == 0) return nil;
    static NSRegularExpression *re = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        re = [NSRegularExpression regularExpressionWithPattern:@"[A-Za-z0-9_\\-]+(?:\\.[A-Za-z0-9_\\-]+)+"
                                                       options:0 error:NULL];
    });
    NSArray<NSTextCheckingResult *> *ms = [re matchesInString:s options:0 range:NSMakeRange(0, s.length)];
    NSCharacterSet *letters = [NSCharacterSet letterCharacterSet];
    for (NSTextCheckingResult *m in ms) {
        NSString *t = [s substringWithRange:m.range];
        if ([t rangeOfCharacterFromSet:letters].location == NSNotFound) continue;
        if ([t rangeOfString:@"0x"].location != NSNotFound) continue;
        if ([t rangeOfString:@"UIKit."].location != NSNotFound) continue;
        if ([t rangeOfString:@"Foundation."].location != NSNotFound) continue;
        return t;
    }
    return nil;
}
static NSArray<NSString *> *LKTProxyIdentCandidates(id proxy) {
    NSMutableArray<NSString *> *out = [NSMutableArray array];
    if (!proxy) return out;
    if ([proxy isKindOfClass:[NSString class]]) {
        LKTAddActivityIdentString((NSString *)proxy, out);
        return out;
    }
    static NSArray<NSString *> *keys = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = @[@"bundleIdentifier", @"_bundleIdentifier", @"bundleID", @"_bundleID",
                 @"applicationIdentifier", @"_applicationIdentifier", @"identifier",
                 @"iconIdentifier", @"containingBundleIdentifier", @"bundlePath",
                 @"_bundlePath", @"bundleURL", @"localizedName", @"applicationProxy",
                 @"_applicationProxy", @"extensionRecord", @"pluginKitProxy",
                 @"proxy", @"_proxy", @"bundleProxy"];
    });
    for (NSString *k in keys) {
        @try {
            id v = [proxy valueForKey:k];
            if (!v || v == proxy) continue;
            if ([v isKindOfClass:[NSString class]]) {
                LKTAddActivityIdentString((NSString *)v, out);
            } else if ([v isKindOfClass:[NSURL class]]) {
                LKTAddActivityIdentString(((NSURL *)v).path, out);
            } else if (![v isKindOfClass:[NSNumber class]] && ![v isKindOfClass:[UIImage class]]) {
                LKTAddActivityIdentValue(v, out, 1);
            }
        } @catch (NSException *e) { (void)e; }
    }
    @try {
        NSString *desc = [proxy description];
        if (desc.length) {
            NSString *tid = LKTFirstBundleIDInText(desc);
            if (tid.length && ![out containsObject:tid]) [out addObject:tid];
        }
    } @catch (NSException *e) { (void)e; }
    @try {
        for (NSString *s2 in LKTActivityIdentifierCandidates(proxy)) {
            if ([s2 isKindOfClass:[NSString class]] && s2.length && ![out containsObject:s2]) [out addObject:s2];
        }
    } @catch (NSException *e) { (void)e; }
    // 类链 ivar 反射：处理没有 KVC 属性、只有 _bundleIdentifier / _bundleProxy 之类槽位的私有代理
    @try {
        Class c = [proxy class];
        int lvl = 0;
        while (c && c != [NSObject class] && lvl < 4) {
            unsigned int ic = 0;
            Ivar *ivars = class_copyIvarList(c, &ic);
            for (unsigned int i = 0; i < ic; i++) {
                const char *iname = ivar_getName(ivars[i]);
                if (!iname) continue;
                NSString *ns = [NSString stringWithUTF8String:iname];
                NSString *low = ns.lowercaseString ?: @"";
                if ([low rangeOfString:@"bundle"].location == NSNotFound &&
                    [low rangeOfString:@"ident"].location == NSNotFound &&
                    [low rangeOfString:@"proxy"].location == NSNotFound &&
                    [low rangeOfString:@"app"].location == NSNotFound) continue;
                @try {
                    id v = [proxy valueForKey:ns];
                    if (!v || v == proxy) continue;
                    if ([v isKindOfClass:[NSString class]]) LKTAddActivityIdentString((NSString *)v, out);
                    else if ([v isKindOfClass:[NSURL class]]) LKTAddActivityIdentString(((NSURL *)v).path, out);
                    else if (![v isKindOfClass:[NSNumber class]] && ![v isKindOfClass:[UIImage class]])
                        LKTAddActivityIdentValue(v, out, 1);
                } @catch (NSException *e) { (void)e; }
            }
            if (ivars) free(ivars);
            c = class_getSuperclass(c);
            lvl++;
        }
    } @catch (NSException *e) { (void)e; }
    return out;
}
static BOOL LKTProxyLooksLikeExtension(id proxy, NSArray<NSString *> *ids) {
    NSString *cn = (NSStringFromClass([proxy class]) ?: @"").lowercaseString;
    if ([cn rangeOfString:@"plugin"].location != NSNotFound ||
        [cn rangeOfString:@"extension"].location != NSNotFound) return YES;
    if (ids.count && LKTIsExtensionBundleID(ids.firstObject)) return YES;
    return NO;
}
static void LKTShareProxyTrace(id proxy, NSInteger format, NSArray<NSString *> *ids) {
    if (!gShareTraceEnabled) return;
    NSString *cn = NSStringFromClass([proxy class]) ?: @"?";
    NSString *ds = @"";
    @try { ds = [proxy description] ?: @""; } @catch (NSException *e) { (void)e; }
    if (ds.length > 180) ds = [ds substringToIndex:180];
    NSString *joined = ids.count ? [ids componentsJoinedByString:@"|"] : @"(none)";
    if (joined.length > 180) joined = [joined substringToIndex:180];
    NSString *key = [NSString stringWithFormat:@"P|%ld|%@|%@", (long)format, cn, joined];
    static NSMutableSet<NSString *> *sSeenP = nil;
    @synchronized(gStats) {
        if (!sSeenP) sSeenP = [NSMutableSet set];
        if ([sSeenP containsObject:key]) return;
        if (sSeenP.count > 200) [sSeenP removeAllObjects];
        [sSeenP addObject:key];
    }
    NSMutableArray<NSString *> *fr = [NSMutableArray array];
    @try {
        NSArray<NSString *> *syms = [NSThread callStackSymbols];
        for (NSString *l in syms) {
            if ([l rangeOfString:@"LowKeyTheme"].location != NSNotFound ||
                [l rangeOfString:@"LKTShare"].location != NSNotFound ||
                [l rangeOfString:@"callStackSymbols"].location != NSNotFound) continue;
            [fr addObject:LKTShortStackFrame(l)];
            if (fr.count >= 5) break;
        }
    } @catch (NSException *e) { (void)e; }
    LKTShareIconTraceAdd([NSString stringWithFormat:@"%@ PROXY fmt=%ld cls=%@ ids=[%@] desc=%@ F=%@ proc=%@",
                          LKTShareTraceTS(), (long)format, cn, joined, ds,
                          [fr componentsJoinedByString:@">"], gProcName ?: @"-"]);
}

// ================= 自定义图标编辑（v1.7.38，SpringBoard） =================
// 抖动（编辑）模式下双击图标，弹出操作菜单，可从相册选图替换/恢复默认。
static void LKTRefreshDesktopIcons(void) {
    if (gImageCache) [gImageCache removeAllObjects];
    @synchronized([NSValue class]) {
        if (gPathCache) [gPathCache removeAllObjects];
    }
    void (^tryCall)(id, NSArray<NSString *> *) = ^(id obj, NSArray<NSString *> *sels) {
        if (!obj) return;
        for (NSString *name in sels) {
            SEL s = NSSelectorFromString(name);
            if (![obj respondsToSelector:s]) continue;
            @try {
                ((void (*)(id, SEL))objc_msgSend)(obj, s);
            } @catch (NSException *e) { (void)e; }
        }
    };
    @try {
        Class ctrlCls = objc_getClass("SBIconController");
        id ctrl = nil;
        if (ctrlCls && [ctrlCls respondsToSelector:@selector(sharedInstance)]) {
            ctrl = ((id (*)(id, SEL))objc_msgSend)((id)ctrlCls, @selector(sharedInstance));
        }
        if (ctrl) {
            tryCall(ctrl, @[@"refreshAllHomescreenIcons", @"reloadIconImage", @"reloadIcons", @"refreshAllIcons"]);
            id mgr = nil;
            @try { mgr = [ctrl valueForKey:@"iconManager"]; } @catch (NSException *e) { (void)e; }
            tryCall(mgr, @[@"refreshAllHomescreenIcons", @"reloadIconImage", @"reloadIcons", @"refreshAllIcons"]);
            id cache = nil;
            @try { cache = [ctrl valueForKey:@"iconImageCache"]; } @catch (NSException *e) { (void)e; }
            tryCall(cache, @[@"purgeCachedImages", @"clearCache", @"clearCachedImages", @"purgeAllCaches", @"removeAllObjects"]);
        }
        Class mgrCls = objc_getClass("SBHIconManager");
        if (mgrCls && [mgrCls respondsToSelector:@selector(sharedInstance)]) {
            id mgr = ((id (*)(id, SEL))objc_msgSend)((id)mgrCls, @selector(sharedInstance));
            tryCall(mgr, @[@"refreshAllHomescreenIcons", @"reloadIconImage", @"reloadIcons", @"refreshAllIcons"]);
        }
    } @catch (NSException *e) { (void)e; }
}

static UIViewController *LKTIconEditTopViewController(void) {
    @try {
        UIWindow *key = nil;
        NSMutableArray<UIWindow *> *wins = [NSMutableArray array];
        for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
            if ([sc isKindOfClass:[UIWindowScene class]]) {
                [wins addObjectsFromArray:((UIWindowScene *)sc).windows];
            }
        }
        if (wins.count == 0) {
            // 极早期场景尚未连接时兜底
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            [wins addObjectsFromArray:[UIApplication sharedApplication].windows];
#pragma clang diagnostic pop
        }
        for (UIWindow *w in wins) {
            if (w.isKeyWindow) { key = w; break; }
        }
        if (!key) key = wins.firstObject;
        UIViewController *vc = key.rootViewController;
        while (vc.presentedViewController) vc = vc.presentedViewController;
        return vc;
    } @catch (NSException *e) { return nil; }
}

static UIImage *LKTSquareIconImage(UIImage *src, CGFloat side) {
    if (!src || side <= 0) return nil;
    CGSize s = src.size;
    if (s.width <= 0 || s.height <= 0) return nil;
    CGFloat cropSide = MIN(s.width, s.height);
    CGRect crop = CGRectMake((s.width - cropSide) / 2.0, (s.height - cropSide) / 2.0, cropSide, cropSide);
    CGFloat scale = side / cropSide;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(side, side), NO, 1.0);
    [src drawInRect:CGRectMake(-crop.origin.x * scale, -crop.origin.y * scale,
                               s.width * scale, s.height * scale)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

@interface LKTIconEditHelper : NSObject <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UISearchBarDelegate>
@property (nonatomic, copy) NSString *pendingBundleID;
@property (nonatomic, copy) NSArray<NSString *> *altIconPaths;   // 当前 App 可用主题图标
@property (nonatomic, copy) NSArray<NSString *> *allThemePaths;  // 主题内全部图标（懒加载）
@property (nonatomic, copy) NSArray<NSString *> *displayPaths;   // 当前显示（全部图标搜索过滤后）
@property (nonatomic, assign) NSInteger pickerMode;              // 0 应用图标 1 全部图标
@property (nonatomic, assign) BOOL loadingAllIcons;
@property (nonatomic, assign) CGFloat cellSide;
@property (nonatomic, strong) UIViewController *altPickerVC;
@property (nonatomic, strong) UICollectionView *altCollectionView;
@property (nonatomic, strong) UISegmentedControl *altSegment;
@property (nonatomic, strong) UISearchBar *altSearchBar;
@property (nonatomic, strong) UILabel *altStatusLabel;
+ (instancetype)shared;
- (void)openIconPickerForBundle:(NSString *)bid;
- (void)presentAltIconPickerForBundle:(NSString *)bid;
- (void)presentPickerForBundle:(NSString *)bid;
- (void)applyIconPath:(NSString *)path forBundle:(NSString *)bid;
- (void)saveIconImage:(UIImage *)image forBundle:(NSString *)bid;
- (void)removeCustomIconForBundle:(NSString *)bid;
- (void)showAlertTitle:(NSString *)title message:(NSString *)message;
@end

@implementation LKTIconEditHelper
+ (instancetype)shared {
    static LKTIconEditHelper *inst = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[LKTIconEditHelper alloc] init]; });
    return inst;
}

- (void)showAlertTitle:(NSString *)title message:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIViewController *top = LKTIconEditTopViewController();
        if (!top) return;
        UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                                  message:message
                                                           preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
        @try { [top presentViewController:a animated:YES completion:nil]; } @catch (NSException *e) { (void)e; }
    });
}

// v1.7.152：编辑（抖动）模式下双击图标，打开图标选择面板。
// 原先挂在 setEditing:animated: 上的手势在 iOS 17+ 上不可靠（系统图标视图的手势识别会抢触摸），
// 改为直接 hook SBIconView -touchesBegan:withEvent:，读取 touch.tapCount==2。
- (void)openIconPickerForBundle:(NSString *)bid {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self openIconPickerForBundle:bid]; });
        return;
    }
    if (!bid.length) return;
    // 再次双击时收起已打开的面板
    if (self.altPickerVC) {
        [self dismissAltPicker];
        return;
    }
    [self presentAltIconPickerForBundle:bid];
}

- (void)presentAltIconPickerForBundle:(NSString *)bid {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self presentAltIconPickerForBundle:bid]; });
        return;
    }
    if (!bid.length) return;
    UIViewController *top = LKTIconEditTopViewController();
    if (!top) return;
    __weak typeof(self) weakSelf = self;
    NSArray<NSString *> *paths = LKTAltIconPathsForBundle(bid);
    // 当前覆盖若是自定义/别的路径也展示为候选，避免无法回到已选图标
    NSString *ov = LKTIconOverridePathForBundle(bid);
    if (ov.length && !LKTIsOriginalIconOverride(ov) && [[NSFileManager defaultManager] fileExistsAtPath:ov] &&
        ![paths containsObject:ov]) {
        NSMutableArray<NSString *> *m = [paths mutableCopy];
        [m insertObject:ov atIndex:0];
        paths = [m copy];
    }
    self.pendingBundleID = bid;
    self.altIconPaths = paths ?: @[];
    self.allThemePaths = nil;
    self.displayPaths = nil;
    self.pickerMode = 0;
    self.loadingAllIcons = NO;

    CGFloat w = [UIScreen mainScreen].bounds.size.width;
    CGFloat cellSide = floor((w - 32.0 - 3.0 * 10.0) / 4.0);
    if (cellSide < 44.0) cellSide = 44.0;
    self.cellSide = cellSide;

    UIViewController *vc = [[UIViewController alloc] init];
    vc.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    NSString *appName = LKTAppDisplayNameForBundle(bid);
    vc.title = @"替换图标";
    vc.navigationItem.title = appName.length ? appName : @"替换图标";
    UIBarButtonItem *cancel = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                                            target:self action:@selector(dismissAltPicker)];
    vc.navigationItem.leftBarButtonItem = cancel;

    UISearchBar *sb = [[UISearchBar alloc] init];
    sb.translatesAutoresizingMaskIntoConstraints = NO;
    sb.placeholder = @"搜索主题图标名称";
    sb.delegate = self;
    sb.hidden = YES;
    [vc.view addSubview:sb];

    UILabel *status = [[UILabel alloc] init];
    status.translatesAutoresizingMaskIntoConstraints = NO;
    status.font = [UIFont systemFontOfSize:12];
    status.textColor = [UIColor secondaryLabelColor];
    status.textAlignment = NSTextAlignmentCenter;
    status.numberOfLines = 0;
    status.text = [NSString stringWithFormat:@"共 %lu 个可用图标（第一项为系统默认图标）", (unsigned long)self.altIconPaths.count];
    [vc.view addSubview:status];

    UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"应用图标", @"全部图标", @"相册"]];
    seg.translatesAutoresizingMaskIntoConstraints = NO;
    seg.selectedSegmentIndex = 0;
    [seg addTarget:self action:@selector(segmentChanged:) forControlEvents:UIControlEventValueChanged];
    [vc.view addSubview:seg];

    UICollectionViewFlowLayout *layout = [[UICollectionViewFlowLayout alloc] init];
    layout.itemSize = CGSizeMake(cellSide, cellSide + 20.0);
    layout.minimumLineSpacing = 12.0;
    layout.minimumInteritemSpacing = 10.0;
    layout.sectionInset = UIEdgeInsetsMake(10.0, 16.0, 10.0, 16.0);
    UICollectionView *cv = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:layout];
    cv.translatesAutoresizingMaskIntoConstraints = NO;
    cv.backgroundColor = [UIColor clearColor];
    cv.alwaysBounceVertical = YES;
    cv.dataSource = self;
    cv.delegate = self;
    [cv registerClass:[UICollectionViewCell class] forCellWithReuseIdentifier:@"LKTAltIconCell"];
    [vc.view addSubview:cv];

    UILayoutGuide *safe = vc.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [sb.topAnchor constraintEqualToAnchor:safe.topAnchor],
        [sb.leadingAnchor constraintEqualToAnchor:vc.view.leadingAnchor],
        [sb.trailingAnchor constraintEqualToAnchor:vc.view.trailingAnchor],
        [status.topAnchor constraintEqualToAnchor:sb.bottomAnchor constant:2.0],
        [status.leadingAnchor constraintEqualToAnchor:vc.view.leadingAnchor constant:16.0],
        [status.trailingAnchor constraintEqualToAnchor:vc.view.trailingAnchor constant:-16.0],
        [cv.topAnchor constraintEqualToAnchor:status.bottomAnchor constant:2.0],
        [cv.leadingAnchor constraintEqualToAnchor:vc.view.leadingAnchor],
        [cv.trailingAnchor constraintEqualToAnchor:vc.view.trailingAnchor],
        [cv.bottomAnchor constraintEqualToAnchor:seg.topAnchor constant:-6.0],
        [seg.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16.0],
        [seg.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16.0],
        [seg.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8.0],
        [seg.heightAnchor constraintEqualToConstant:36.0],
    ]];

    self.altSearchBar = sb;
    self.altStatusLabel = status;
    self.altSegment = seg;
    self.altCollectionView = cv;

    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    self.altPickerVC = nav;
    @try { [top presentViewController:nav animated:YES completion:nil]; } @catch (NSException *e) {
        self.altPickerVC = nil;
        (void)weakSelf;
        [self showAlertTitle:@"打开图标面板失败" message:e.reason ?: @"未知错误"];
    }
}

- (void)dismissAltPicker {
    UIViewController *vc = self.altPickerVC;
    self.altPickerVC = nil;
    self.altCollectionView = nil;
    self.altSegment = nil;
    self.altSearchBar = nil;
    self.altStatusLabel = nil;
    self.pendingBundleID = nil;
    if (vc) {
        @try { [vc dismissViewControllerAnimated:YES completion:nil]; } @catch (NSException *e) { (void)e; }
    }
}

- (void)segmentChanged:(UISegmentedControl *)seg {
    NSInteger idx = seg.selectedSegmentIndex;
    if (idx == 2) {
        // 相册：保持原页签，弹出系统相册选择器
        seg.selectedSegmentIndex = self.pickerMode;
        if (self.pendingBundleID.length) [self presentPickerForBundle:self.pendingBundleID];
        return;
    }
    self.pickerMode = idx;
    self.altSearchBar.hidden = (idx == 0);
    if (idx == 0) {
        self.altSearchBar.text = @"";
        [self.altSearchBar resignFirstResponder];
        self.altStatusLabel.text = [NSString stringWithFormat:@"共 %lu 个可用图标（第一项为系统默认图标）", (unsigned long)self.altIconPaths.count];
        [self.altCollectionView reloadData];
        return;
    }
    // 全部图标：懒加载一次
    if (self.allThemePaths) {
        [self filterAllIcons];
        return;
    }
    if (self.loadingAllIcons) return;
    self.loadingAllIcons = YES;
    self.displayPaths = @[];
    self.altStatusLabel.text = @"正在加载全部图标…";
    [self.altCollectionView reloadData];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<NSString *> *all = LKTAllThemeIconPaths();
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || !strongSelf.altPickerVC) return;
            strongSelf.loadingAllIcons = NO;
            strongSelf.allThemePaths = all ?: @[];
            if (strongSelf.pickerMode == 1) [strongSelf filterAllIcons];
        });
    });
}

- (void)filterAllIcons {
    NSArray<NSString *> *all = self.allThemePaths ?: @[];
    NSString *q = [self.altSearchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    if (q.length == 0) {
        self.displayPaths = all;
    } else {
        NSMutableArray<NSString *> *filtered = [NSMutableArray array];
        for (NSString *p in all) {
            if ([p.lastPathComponent.lowercaseString rangeOfString:q].location != NSNotFound) [filtered addObject:p];
        }
        self.displayPaths = [filtered copy];
    }
    self.altStatusLabel.text = [NSString stringWithFormat:@"共 %lu 个主题图标（可搜索名称）", (unsigned long)self.displayPaths.count];
    [self.altCollectionView reloadData];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    if (self.pickerMode == 1) [self filterAllIcons];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    if (self.pickerMode == 1) return (NSInteger)self.displayPaths.count;
    return (NSInteger)self.altIconPaths.count + 1; // 第 0 项：系统默认图标
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)cv cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    UICollectionViewCell *cell = [cv dequeueReusableCellWithReuseIdentifier:@"LKTAltIconCell" forIndexPath:indexPath];
    @try {
        for (UIView *v in cell.contentView.subviews) [v removeFromSuperview];
        BOOL isOriginal = (self.pickerMode == 0 && indexPath.item == 0);
        NSString *path = nil;
        NSString *label = @"默认图标";
        if (!isOriginal) {
            if (self.pickerMode == 1) {
                if (indexPath.item < (NSInteger)self.displayPaths.count) path = self.displayPaths[indexPath.item];
            } else {
                NSInteger idx = indexPath.item - 1;
                if (idx >= 0 && idx < (NSInteger)self.altIconPaths.count) path = self.altIconPaths[idx];
            }
            label = path.length ? path.lastPathComponent.stringByDeletingPathExtension : @"";
        }
        CGFloat side = self.cellSide > 0 ? self.cellSide : 60.0;
        UIImageView *iv = [[UIImageView alloc] init];
        iv.translatesAutoresizingMaskIntoConstraints = NO;
        iv.contentMode = UIViewContentModeScaleAspectFit;
        iv.layer.cornerRadius = 12;
        iv.layer.masksToBounds = YES;
        if (isOriginal) {
            iv.backgroundColor = [UIColor tertiarySystemFillColor];
            iv.contentMode = UIViewContentModeCenter;
            iv.tintColor = [UIColor secondaryLabelColor];
            iv.image = [UIImage systemImageNamed:@"app.dashed"] ?: [UIImage systemImageNamed:@"app"];
            iv.layer.borderWidth = 1.0;
            iv.layer.borderColor = [UIColor separatorColor].CGColor;
        } else {
            iv.image = path.length ? LKTLoadImageAtPath(path, YES) : nil;
        }
        [cell.contentView addSubview:iv];
        UILabel *name = [[UILabel alloc] init];
        name.translatesAutoresizingMaskIntoConstraints = NO;
        name.text = label;
        name.font = [UIFont systemFontOfSize:10];
        name.textAlignment = NSTextAlignmentCenter;
        name.textColor = [UIColor labelColor];
        name.lineBreakMode = NSLineBreakByTruncatingMiddle;
        [cell.contentView addSubview:name];
        [NSLayoutConstraint activateConstraints:@[
            [iv.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:2.0],
            [iv.centerXAnchor constraintEqualToAnchor:cell.contentView.centerXAnchor],
            [iv.widthAnchor constraintEqualToConstant:side],
            [iv.heightAnchor constraintEqualToConstant:side],
            [name.topAnchor constraintEqualToAnchor:iv.bottomAnchor constant:2.0],
            [name.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor],
            [name.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor],
            [name.heightAnchor constraintEqualToConstant:14.0],
        ]];
        // 当前生效的图标加高亮边框
        NSString *ov = LKTIconOverridePathForBundle(self.pendingBundleID);
        BOOL selected = NO;
        if (isOriginal) selected = LKTIsOriginalIconOverride(ov);
        else if (path.length) {
            if (ov.length && [ov isEqualToString:path]) selected = YES;
            else if (!ov.length && [path isEqualToString:gIconIndex[self.pendingBundleID.lowercaseString] ?: @""]) selected = YES;
        }
        iv.layer.borderWidth = selected ? 2.5 : (isOriginal ? 1.0 : 0.0);
        iv.layer.borderColor = (selected ? [UIColor systemBlueColor] : [UIColor separatorColor]).CGColor;
    } @catch (NSException *e) { (void)e; }
    return cell;
}

- (void)collectionView:(UICollectionView *)cv didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    NSString *bid = self.pendingBundleID;
    if (!bid.length) return;
    if (self.pickerMode == 0 && indexPath.item == 0) {
        [self applyIconPath:[@"Original-" stringByAppendingString:bid] forBundle:bid];
        return;
    }
    NSString *path = nil;
    if (self.pickerMode == 1) {
        if (indexPath.item < (NSInteger)self.displayPaths.count) path = self.displayPaths[indexPath.item];
    } else {
        NSInteger idx = indexPath.item - 1;
        if (idx >= 0 && idx < (NSInteger)self.altIconPaths.count) path = self.altIconPaths[idx];
    }
    if (path.length) [self applyIconPath:path forBundle:bid];
}

// 删除旧版自定义图标文件（恢复默认/切主题图标时避免残留覆盖）
- (void)deleteLegacyCustomIconForBundle:(NSString *)bid {
    if (!bid.length) return;
    @try {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray<NSString *> *suffixes = @[@"@3x.png", @"@2x.png", @".png", @".jpg", @".jpeg"];
        for (NSString *name in @[bid, bid.lowercaseString]) {
            for (NSString *suf in suffixes) {
                NSString *p = [LKT_CUSTOM_ICONS_DIR stringByAppendingPathComponent:[name stringByAppendingString:suf]];
                if ([fm fileExistsAtPath:p]) [fm removeItemAtPath:p error:NULL];
            }
        }
    } @catch (NSException *e) { (void)e; }
}

// v1.7.152：应用选择（写入图标路径并刷新桌面）
- (void)applyIconPath:(NSString *)path forBundle:(NSString *)bid {
    if (!path.length || !bid.length) return;
    if (LKTIsOriginalIconOverride(path)) {
        [self deleteLegacyCustomIconForBundle:bid];
        LKTSetIconOverridePath(path, bid);
    } else {
        if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
            [self showAlertTitle:@"无法应用图标" message:@"图标文件不存在或无法读取"];
            return;
        }
        NSString *defPath = gIconIndex[bid.lowercaseString];
        if (defPath && [defPath isEqualToString:path]) {
            // 选回主题默认图标 → 移除 override，保持覆盖表干净
            LKTSetIconOverridePath(nil, bid);
        } else {
            LKTSetIconOverridePath(path, bid);
        }
        [self deleteLegacyCustomIconForBundle:bid];
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        LKTRefreshDesktopIcons();
        notify_post("com.apple.LaunchServices.applicationIconChanged");
        [self dismissAltPicker];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self showAlertTitle:@"图标已更换" message:[NSString stringWithFormat:@"%@ 的桌面图标已更新", LKTAppDisplayNameForBundle(bid)]];
        });
    });
}

- (void)presentPickerForBundle:(NSString *)bid {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!bid.length) return;
        UIViewController *top = LKTIconEditTopViewController();
        if (!top) return;
        @try {
            self.pendingBundleID = bid;
            // 动态加载 PhotosUI 只发生在 SpringBoard，避免所有注入 App 都额外链接 PhotosUI
            dlopen("/System/Library/Frameworks/PhotosUI.framework/PhotosUI", RTLD_LAZY);
            Class cfgCls = NSClassFromString(@"PHPickerConfiguration");
            Class filterCls = NSClassFromString(@"PHPickerFilter");
            Class pickerCls = NSClassFromString(@"PHPickerViewController");
            if (!cfgCls || !pickerCls) {
                [self showAlertTitle:@"无法打开相册" message:@"系统相册组件不可用"];
                return;
            }
            id cfg = ((id (*)(id, SEL))objc_msgSend)((id)cfgCls, sel_registerName("alloc"));
            cfg = ((id (*)(id, SEL))objc_msgSend)(cfg, sel_registerName("init"));
            if (filterCls && [filterCls respondsToSelector:@selector(imagesFilter)]) {
                id filter = ((id (*)(id, SEL))objc_msgSend)((id)filterCls, @selector(imagesFilter));
                ((void (*)(id, SEL, id))objc_msgSend)(cfg, sel_registerName("setFilter:"), filter);
            }
            ((void (*)(id, SEL, long long))objc_msgSend)(cfg, sel_registerName("setSelectionLimit:"), 1);
            id p = ((id (*)(id, SEL))objc_msgSend)((id)pickerCls, sel_registerName("alloc"));
            p = ((id (*)(id, SEL, id))objc_msgSend)(p, sel_registerName("initWithConfiguration:"), cfg);
            ((void (*)(id, SEL, id))objc_msgSend)(p, sel_registerName("setDelegate:"), self);
            [top presentViewController:(UIViewController *)p animated:YES completion:nil];
        } @catch (NSException *e) {
            [self showAlertTitle:@"无法打开相册" message:@"请稍后重试"];
        }
    });
}

- (void)picker:(id)picker didFinishPicking:(NSArray *)results {
    @try {
        ((void (*)(id, SEL, BOOL, id))objc_msgSend)(picker, sel_registerName("dismissViewControllerAnimated:completion:"), YES, nil);
    } @catch (NSException *e) { (void)e; }
    NSString *bid = self.pendingBundleID;
    if (!results.count || !bid.length) return;
    NSItemProvider *provider = nil;
    @try {
        provider = ((id (*)(id, SEL))objc_msgSend)(results.firstObject, sel_registerName("itemProvider"));
    } @catch (NSException *e) { provider = nil; }
    if (![provider isKindOfClass:[NSItemProvider class]]) return;
    __weak typeof(self) weakSelf = self;
    void (^handleImage)(NSData *) = ^(NSData *data) {
        UIImage *img = data ? [UIImage imageWithData:data] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf saveIconImage:img forBundle:bid];
        });
    };
    if ([provider canLoadObjectOfClass:[UIImage class]]) {
        [provider loadObjectOfClass:[UIImage class] completionHandler:^(__kindof id<NSItemProviderReading> object, NSError *error) {
            if ([object isKindOfClass:[UIImage class]]) {
                UIImage *img = (UIImage *)object;
                dispatch_async(dispatch_get_main_queue(), ^{
                    [weakSelf saveIconImage:img forBundle:bid];
                });
            } else {
                [provider loadDataRepresentationForTypeIdentifier:@"public.image" completionHandler:^(NSData *data, NSError *err) {
                    handleImage(data);
                }];
            }
        }];
    } else {
        [provider loadDataRepresentationForTypeIdentifier:@"public.image" completionHandler:^(NSData *data, NSError *err) {
            handleImage(data);
        }];
    }
}

- (void)saveIconImage:(UIImage *)image forBundle:(NSString *)bid {
    if (!image || !bid.length) {
        [self showAlertTitle:@"替换失败" message:@"没有读取到所选图片"];
        return;
    }
    BOOL ok = NO;
    NSString *path = nil;
    @try {
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm createDirectoryAtPath:LKT_CUSTOM_ICONS_DIR withIntermediateDirectories:YES attributes:nil error:NULL];
        chmod(LKT_CUSTOM_ICONS_DIR.fileSystemRepresentation, 0755);
        UIImage *square = LKTSquareIconImage(image, 180.0);
        NSData *png = square ? UIImagePNGRepresentation(square) : nil;
        path = [LKT_CUSTOM_ICONS_DIR stringByAppendingPathComponent:[bid stringByAppendingString:@".png"]];
        if (png) {
            ok = [png writeToFile:path atomically:YES];
            if (ok) chmod(path.fileSystemRepresentation, 0644);
        }
    } @catch (NSException *e) { ok = NO; }
    if (ok) {
        LKTSetIconOverridePath(path, bid);
        LKTRefreshDesktopIcons();
        notify_post("com.apple.LaunchServices.applicationIconChanged");
        [self dismissAltPicker];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self showAlertTitle:@"图标已更换" message:[NSString stringWithFormat:@"%@ 的桌面图标已更新", LKTAppDisplayNameForBundle(bid)]];
        });
    } else {
        [self showAlertTitle:@"替换失败" message:@"写入图标文件失败，请检查 /var/jb 空间与目录权限"];
    }
}

- (void)removeCustomIconForBundle:(NSString *)bid {
    if (!bid.length) return;
    LKTSetIconOverridePath(nil, bid);
    [self deleteLegacyCustomIconForBundle:bid];
    LKTRefreshDesktopIcons();
    notify_post("com.apple.LaunchServices.applicationIconChanged");
    [self showAlertTitle:@"已恢复默认图标" message:LKTAppDisplayNameForBundle(bid)];
}
@end

// v1.7.152：双击检测辅助
static char kLKTLastTapAppKey;
static char kLKTLastTapTimeKey;
static BOOL LKTIconViewIsEditing(id iconView) {
    if (!iconView) return NO;
    @try {
        SEL s = NSSelectorFromString(@"isEditing");
        if ([iconView respondsToSelector:s]) return ((BOOL (*)(id, SEL))objc_msgSend)(iconView, s);
    } @catch (NSException *e) { (void)e; }
    return NO;
}
static NSString *LKTBundleIDFromIconView(id iconView) {
    if (!iconView) return nil;
    @try {
        id icon = nil;
        SEL s = NSSelectorFromString(@"icon");
        if ([iconView respondsToSelector:s]) icon = ((id (*)(id, SEL))objc_msgSend)(iconView, s);
        return LKTBundleIDForIcon(icon);
    } @catch (NSException *e) { return nil; }
}

// ================= 图标：缓存层（iOS 15/16 真正显示路径） =================
// 诊断证实：iOS 16.2 主屏图标显示经过 SBHIconImageCache.unmaskedImageForIcon:，
// 文件夹小图标经过 SBFolderIconImageCache.gridCellImageForIcon:。
// 这里全部用标准 Logos %hook —— %orig 由 CydiaSubstrate/ElleKit 安全分派，
// 不遍历类、不强改 IMP，arm64e PAC 安全（不会重现旧版递归崩溃）。
// v1.7.106：兼容 AppTools「显首图标」等与主题共用图标出口的插件。
// 之前命中主题图时直接 return t，没有调用 %orig：
//  - AppTools 在 SpringBoard 里也 hook 了同一批图标出口（显首图标/透明/布局/激活状态校验等），
//    被短接后其 hook 副作用不执行：表现为「显首图标」要打开一次文件夹才生效，
//    且上滑面板的授权状态校验不更新，设置页显示已激活而上滑面板显示未激活；
//  - 同时跳过系统原图尺寸，文件夹小图标/首次生成图标尺寸可能不一致。
// 现在统一先执行 %orig（保留其他插件 hook 和系统计算），再按原图尺寸缩放主题图返回；
// 文件夹图标本身不套主题（交给 AppTools 绘制首图标）。
static BOOL LKTIsFolderIconObject(id icon) {
    if (!icon) return NO;
    @try {
        const char *cn = object_getClassName(icon);
        if (cn && strstr(cn, "Folder") != NULL) return YES;
        if ([icon respondsToSelector:NSSelectorFromString(@"firstIcon")]) return YES;
    } @catch (NSException *e) { (void)e; }
    return NO;
}

static UIImage *LKTFitThemedToOrig(UIImage *themed, UIImage *orig) {
    if (!themed) return orig;
    if (![orig isKindOfClass:[UIImage class]]) return themed;
    CGSize os = orig.size;
    if (os.width > 0.5 && os.height > 0.5 &&
        (fabs(themed.size.width - os.width) > 0.5 || fabs(themed.size.height - os.height) > 0.5)) {
        UIImage *sc = LKTScaleToFitSize(themed, os);
        if (sc) return sc;
    }
    return themed;
}

// ================= v1.7.154：iOS 26 时钟图标专用（仅 com.apple.mobiletimer） =================
// iOS 26 时钟图标由 SBHClockApplicationIcon / SBHClockApplicationIconImageView 实时绘制，
// 不走普通的静态图标出口。AppTools 上滑面板等通过 iOS 26 新图标 API
// （SBIcon -iconImageWithInfo:...、SBLeafIcon -makeIconImageWithInfo:...、
//   SBHIconImageCache -imageForIcon:options: 等）取图时，时钟会退回原生经典图标。
// 这里仅当时钟 App 时返回主题时钟图标，其它 App 一律走原实现，不影响其它逻辑。
typedef struct LKTSBIconImageInfo {
    CGSize size;
    double scale;
    double continuousCornerRadius;
} LKTSBIconImageInfo;

static BOOL LKTIsClockBundleIdentifier(NSString *bid) {
    if (![bid isKindOfClass:[NSString class]]) return NO;
    return [[bid lowercaseString] isEqualToString:@"com.apple.mobiletimer"];
}

static BOOL LKTIconObjectIsClock(id obj) {
    if (!obj) return NO;
    NSString *bid = nil;
    @try { bid = LKTBundleIDForIcon(obj); } @catch (NSException *e) { bid = nil; }
    if (LKTIsClockBundleIdentifier(bid)) return YES;
    NSString *cn = nil;
    @try { cn = NSStringFromClass([obj class]); } @catch (NSException *e) { cn = nil; }
    return [cn rangeOfString:@"Clock"].location != NSNotFound;
}

// v1.7.157：静态出口（contentsImage / snapshot / SBHIconImageCache 等）也要返回带指针的合成图，
// 否则 AppTools 面板等拿到的仍是只有表盘背景的主题静态图（无时针/分针/秒针）。
static UIImage *LKTClockCompositeImage(CGSize size) {
    if (!gEnabled || gPanelBypass || tLKTLoading) return nil;
    UIImage *bg = nil, *hour = nil, *min = nil, *sec = nil;
    @try {
        bg = LKTClockComponentImage(@"ClockIconBackgroundSquare");
        hour = LKTClockComponentImage(@"ClockIconHourHand");
        min = LKTClockComponentImage(@"ClockIconMinuteHand");
        sec = LKTClockComponentImage(@"ClockIconSecondHand");
    } @catch (NSException *e) { bg = nil; hour = nil; min = nil; sec = nil; }
    if (bg && (hour || min || sec)) {
        if (size.width < 1.0 || size.height < 1.0) size = bg.size;
        if (size.width < 1.0 || size.height < 1.0) size = CGSizeMake(60, 60);
        CGRect rect = CGRectMake(0, 0, size.width, size.height);
        NSDateComponents *cmp = nil;
        @try {
            NSCalendar *cal = [NSCalendar currentCalendar];
            cmp = [cal components:(NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond) fromDate:[NSDate date]];
        } @catch (NSException *e) { cmp = nil; }
        CGFloat hourDeg = 0, minDeg = 0, secDeg = 0;
        if (cmp) {
            CGFloat h = (CGFloat)(cmp.hour % 12);
            CGFloat m = (CGFloat)cmp.minute;
            CGFloat s2 = (CGFloat)cmp.second;
            hourDeg = h * 30.0 + m * 0.5;
            minDeg  = m * 6.0 + s2 * 0.1;
            secDeg  = s2 * 6.0;
        }
        UIImage *out = nil;
        @try {
            UIGraphicsBeginImageContextWithOptions(size, NO, 0.0);
            CGContextRef ctx = UIGraphicsGetCurrentContext();
            if (ctx) {
                // v1.7.158：时钟素材 ClockIconBackgroundSquare 是直角方图，
                // 静态出口返回的合成图没有系统图标遮罩，需自行裁成图标圆角。
                CGFloat cr = MIN(size.width, size.height) * 0.2237;
                UIBezierPath *clipPath = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:cr];
                [clipPath addClip];
                [bg drawInRect:rect];
                void (^drawHand)(UIImage *, CGFloat) = ^(UIImage *hand, CGFloat deg) {
                    if (!hand) return;
                    CGContextSaveGState(ctx);
                    CGContextTranslateCTM(ctx, CGRectGetMidX(rect), CGRectGetMidY(rect));
                    CGContextRotateCTM(ctx, (CGFloat)(deg * M_PI / 180.0));
                    CGContextTranslateCTM(ctx, -CGRectGetMidX(rect), -CGRectGetMidY(rect));
                    [hand drawInRect:rect];
                    CGContextRestoreGState(ctx);
                };
                drawHand(sec, secDeg);
                drawHand(min, minDeg);
                drawHand(hour, hourDeg);
                out = UIGraphicsGetImageFromCurrentImageContext();
            }
            UIGraphicsEndImageContext();
        } @catch (NSException *e) { out = nil; }
        if (out) return out;
    }
    UIImage *t = nil;
    @try { t = LKTThemedIconForBid(@"com.apple.mobiletimer"); } @catch (NSException *e) { t = nil; }
    if (!t) return nil;
    if (size.width > 0.5 && size.height > 0.5) {
        UIImage *sc = LKTScaleToFitSize(t, size);
        if (sc) return sc;
    }
    return t;
}

static UIImage *LKTClockThemedImageForSize(CGSize size) {
    if (!gEnabled || gPanelBypass || tLKTLoading) return nil;
    UIImage *r = nil;
    @try { r = LKTClockCompositeImage(size); } @catch (NSException *e) { r = nil; }
    return r;
}

// v1.7.155：时钟图标在 SpringBoard 里由 SBHClockApplicationIconImageView（SBLiveIconImageView 子类）
// 实时分层绘制，不走 SBLeafIcon/SBHIconImageCache 的静态图片出口，所以 AppTools 面板直接复用
// 这个图标视图时时钟仍显示系统原生表盘。这里在该视图最上层盖一个主题图标视图，
// 只影响时钟图标视图本身（其它 App 的 SBIconImageView 不受影响）。
//
// v1.7.156：分层时钟主题把时钟拆成分层素材（表盘背景 ClockIconBackgroundSquare +
// 时针/分针/秒针 ClockIconHourHand/ClockIconMinuteHand/ClockIconSecondHand），
// 只显示静态图标（背景）就没有指针。这里按分层方式合成：背景图 + 3 个指针
// 叠在同一画布上，按当前时间旋转指针角度并每秒刷新。
static const NSInteger kLKTClockOverlayTag = 0x4C4B5443; // 容器 'LKTC'
static const NSInteger kLKTClockBgTag      = 0x4C4B5442; // 背景表盘
static const NSInteger kLKTClockHourTag    = 0x4C4B5448; // 时针
static const NSInteger kLKTClockMinTag     = 0x4C4B544D; // 分针
static const NSInteger kLKTClockSecTag     = 0x4C4B5453; // 秒针

static NSHashTable *gLKTClockOverlays = nil;
static NSTimer *gLKTClockTimer = nil;

static UIImage *LKTClockComponentImage(NSString *name) {
    if (name.length == 0) return nil;
    UIImage *img = nil;
    @try { img = LKTImageNamedWithBundle(name, @"com.apple.springboard"); } @catch (NSException *e) { img = nil; }
    if (img) return img;
    @try { img = LKTImageNamedWithBundle(name, @"com.apple.mobiletimer"); } @catch (NSException *e) { img = nil; }
    return img;
}

static UIImageView *LKTClockOverlaySubview(UIView *ov, NSInteger tag) {
    if (!ov) return nil;
    for (UIView *sub in ov.subviews) {
        if (sub.tag == tag) return (UIImageView *)sub;
    }
    return nil;
}

static void LKTApplyClockHandAngles(UIView *ov) {
    if (!ov) return;
    UIImageView *hourIV = LKTClockOverlaySubview(ov, kLKTClockHourTag);
    UIImageView *minIV = LKTClockOverlaySubview(ov, kLKTClockMinTag);
    UIImageView *secIV = LKTClockOverlaySubview(ov, kLKTClockSecTag);
    if (!hourIV && !minIV && !secIV) return;
    NSDateComponents *cmp = nil;
    @try {
        NSCalendar *cal = [NSCalendar currentCalendar];
        cmp = [cal components:(NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond) fromDate:[NSDate date]];
    } @catch (NSException *e) { cmp = nil; }
    if (!cmp) return;
    CGFloat h = (CGFloat)(cmp.hour % 12);
    CGFloat m = (CGFloat)cmp.minute;
    CGFloat sec = (CGFloat)cmp.second;
    CGFloat hourDeg = h * 30.0 + m * 0.5;
    CGFloat minDeg  = m * 6.0 + sec * 0.1;
    CGFloat secDeg  = sec * 6.0;
    if (hourIV) hourIV.transform = CGAffineTransformMakeRotation(hourDeg * M_PI / 180.0);
    if (minIV)  minIV.transform  = CGAffineTransformMakeRotation(minDeg * M_PI / 180.0);
    if (secIV)  secIV.transform  = CGAffineTransformMakeRotation(secDeg * M_PI / 180.0);
}

static void LKTStartClockOverlayTimer(void) {
    if (gLKTClockTimer) return;
    void (^start)(void) = ^{
        if (gLKTClockTimer) return;
        NSTimer *t = [NSTimer timerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *timer) {
            NSArray *list = nil;
            @synchronized([NSValue class]) { list = [gLKTClockOverlays allObjects]; }
            for (UIView *ov in list) {
                if (!ov || !ov.window) continue;
                LKTApplyClockHandAngles(ov);
            }
        }];
        [[NSRunLoop mainRunLoop] addTimer:t forMode:NSRunLoopCommonModes];
        gLKTClockTimer = t;
    };
    if ([NSThread isMainThread]) start();
    else dispatch_async(dispatch_get_main_queue(), start);
}

static UIImageView *LKTEnsureClockOverlaySubview(UIView *ov, NSInteger tag, UIImage *img) {
    if (!ov || !img) return nil;
    UIImageView *iv = LKTClockOverlaySubview(ov, tag);
    if (!iv) {
        iv = [[UIImageView alloc] initWithFrame:ov.bounds];
        iv.tag = tag;
        iv.userInteractionEnabled = NO;
        iv.backgroundColor = [UIColor clearColor];
        iv.contentMode = UIViewContentModeScaleAspectFit;
        iv.layer.allowsEdgeAntialiasing = YES;
        [ov addSubview:iv];
    }
    if (iv.image != img) iv.image = img;
    return iv;
}

static void LKTSyncClockIconOverlay(id hostObj) {
    UIView *host = (UIView *)hostObj;
    if (!host || !gEnabled || gPanelBypass || tLKTLoading) return;
    if (tLKTInHook) return;
    // 防止图标视图复用：只处理真正的时钟 App 图标，其它图标隐藏覆盖层
    id hostIcon = nil;
    @try {
        SEL iconSel = NSSelectorFromString(@"icon");
        if ([host respondsToSelector:iconSel]) hostIcon = ((id (*)(id, SEL))objc_msgSend)(host, iconSel);
    } @catch (NSException *e) { hostIcon = nil; }
    if (hostIcon) {
        NSString *hbid = nil;
        @try { hbid = LKTBundleIDForIcon(hostIcon); } @catch (NSException *e) { hbid = nil; }
        if (hbid.length > 0 && !LKTIsClockBundleIdentifier(hbid)) {
            for (UIView *sub in host.subviews) {
                if (sub.tag == kLKTClockOverlayTag) { sub.hidden = YES; break; }
            }
            return;
        }
    }
    UIView *found = nil;
    for (UIView *sub in host.subviews) {
        if (sub.tag == kLKTClockOverlayTag) { found = sub; break; }
    }
    UIImageView *ov = (UIImageView *)found;

    // v1.7.156：分层时钟素材
    UIImage *bgComp   = LKTClockComponentImage(@"ClockIconBackgroundSquare");
    UIImage *hourComp = LKTClockComponentImage(@"ClockIconHourHand");
    UIImage *minComp  = LKTClockComponentImage(@"ClockIconMinuteHand");
    UIImage *secComp  = LKTClockComponentImage(@"ClockIconSecondHand");
    BOOL layered = (bgComp != nil && (hourComp != nil || minComp != nil || secComp != nil));
    UIImage *bgImg = bgComp;
    if (!layered) {
        @try { bgImg = LKTThemedIconForBid(@"com.apple.mobiletimer"); } @catch (NSException *e) { bgImg = nil; }
        hourComp = nil; minComp = nil; secComp = nil;
    }
    if (!bgImg) {
        if (ov) ov.hidden = YES;
        return;
    }
    if (!ov) {
        ov = [[UIImageView alloc] initWithFrame:host.bounds];
        ov.tag = kLKTClockOverlayTag;
        ov.userInteractionEnabled = NO;
        ov.backgroundColor = [UIColor clearColor];
        ov.contentMode = UIViewContentModeScaleAspectFit;
        ov.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [host addSubview:ov];
        @synchronized([NSValue class]) {
            if (!gLKTClockOverlays) gLKTClockOverlays = [NSHashTable weakObjectsHashTable];
            [gLKTClockOverlays addObject:ov];
        }
        LKTStartClockOverlayTimer();
    }
    ov.hidden = NO;
    if (!CGRectEqualToRect(ov.frame, host.bounds)) ov.frame = host.bounds;
    if (ov.image != nil) ov.image = nil;
    // 背景表盘
    LKTEnsureClockOverlaySubview(ov, kLKTClockBgTag, bgImg);
    // 指针图层（仅分层模式）
    if (layered) {
        LKTEnsureClockOverlaySubview(ov, kLKTClockSecTag, secComp);
        LKTEnsureClockOverlaySubview(ov, kLKTClockMinTag, minComp);
        LKTEnsureClockOverlaySubview(ov, kLKTClockHourTag, hourComp);
    } else {
        for (UIView *sub in [ov.subviews copy]) {
            if (sub.tag == kLKTClockHourTag || sub.tag == kLKTClockMinTag || sub.tag == kLKTClockSecTag) {
                [sub removeFromSuperview];
            }
        }
    }
    // 统一子图层尺寸与居中（用 bounds+center，避免破坏指针旋转 transform）
    CGRect ob = ov.bounds;
    CGPoint oc = CGPointMake(CGRectGetMidX(ob), CGRectGetMidY(ob));
    NSInteger order[4] = { kLKTClockBgTag, kLKTClockSecTag, kLKTClockMinTag, kLKTClockHourTag };
    for (int i = 0; i < 4; i++) {
        UIView *sub = LKTClockOverlaySubview(ov, order[i]);
        if (!sub) continue;
        sub.autoresizingMask = UIViewAutoresizingNone;
        sub.bounds = CGRectMake(0, 0, ob.size.width, ob.size.height);
        sub.center = oc;
        if (ov.subviews.lastObject != sub) [ov bringSubviewToFront:sub];
    }
    if (layered) LKTApplyClockHandAngles(ov);
    CGFloat cr = host.layer.cornerRadius;
    if (cr < 0.5 && host.bounds.size.width > 0.5) cr = host.bounds.size.width * 0.2237;
    ov.layer.cornerRadius = cr;
    ov.layer.cornerCurve = kCACornerCurveContinuous;
    ov.layer.masksToBounds = YES;
    if (host.subviews.lastObject != ov) [host bringSubviewToFront:ov];
}

// ================= v1.7.107：AppTools 兼容（显首图标 + 彻底不干扰授权校验） =================
// AppTools 的“显首图标”开关以 ShowFirstIcon 键保存在其偏好 plist 里（可能带 rootless 后缀）。
// 低版本/未激活时 AppTools 自己的文件夹图标刷新可能不触发（需要先点开一次文件夹），
// 这里在 LowKeyTheme 的文件夹图标出口直接读取该开关，开启时把文件夹图标渲染为第一个 App 的图标。
static BOOL LKTAPTDictHasFirstIconEnabled(id obj, int depth) {
    if (!obj || depth > 4) return NO;
    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *d = (NSDictionary *)obj;
        for (id k in d) {
            if ([k isKindOfClass:[NSString class]]) {
                NSString *lk = [(NSString *)k lowercaseString];
                if ([lk rangeOfString:@"firsticon"].location != NSNotFound ||
                    [lk rangeOfString:@"showfirst"].location != NSNotFound) {
                    id v = d[k];
                    if ([v respondsToSelector:@selector(boolValue)] && [v boolValue]) return YES;
                }
            }
            id v = d[k];
            if ([v isKindOfClass:[NSDictionary class]] || [v isKindOfClass:[NSArray class]]) {
                if (LKTAPTDictHasFirstIconEnabled(v, depth + 1)) return YES;
            }
        }
    } else if ([obj isKindOfClass:[NSArray class]]) {
        for (id v in (NSArray *)obj) {
            if ([v isKindOfClass:[NSDictionary class]] || [v isKindOfClass:[NSArray class]]) {
                if (LKTAPTDictHasFirstIconEnabled(v, depth + 1)) return YES;
            }
        }
    }
    return NO;
}

static BOOL LKTAppToolsShowFirstIconEnabled(void) {
    static BOOL cached = NO;
    static NSTimeInterval stamp = 0;
    static int checked = 0;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (checked && (now - stamp) < 5.0) return cached;
    stamp = now;
    checked = 1;
    cached = NO;
    @try {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray<NSString *> *dirs = @[@"/var/mobile/Library/Preferences",
                                      @"/var/jb/var/mobile/Library/Preferences"];
        for (NSString *dir in dirs) {
            for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
                NSString *lf = f.lowercaseString;
                if (![lf hasSuffix:@".plist"]) continue;
                if ([lf rangeOfString:@"apptools"].location == NSNotFound &&
                    [lf rangeOfString:@"flex2areo"].location == NSNotFound) continue;
                NSString *p = [dir stringByAppendingPathComponent:f];
                id pl = [NSDictionary dictionaryWithContentsOfFile:p];
                if (LKTAPTDictHasFirstIconEnabled(pl, 0)) { cached = YES; break; }
            }
            if (cached) break;
        }
    } @catch (NSException *e) { (void)e; }
    return cached;
}

static id LKTAPTCallReturningObject(id obj, NSString *selName) {
    if (!obj || selName.length == 0) return nil;
    SEL s = NSSelectorFromString(selName);
    if (![obj respondsToSelector:s]) return nil;
    id r = nil;
    @try { r = ((id (*)(id, SEL))objc_msgSend)(obj, s); } @catch (NSException *e) { r = nil; }
    return r;
}

static id LKTAppToolsFolderFirstIconObject(id icon) {
    if (!icon) return nil;
    for (NSString *sn in @[@"firstIcon", @"firstMiniIcon", @"displayedIcon"]) {
        id v = LKTAPTCallReturningObject(icon, sn);
        if (v) return v;
    }
    id folder = LKTAPTCallReturningObject(icon, @"folder");
    if (folder) {
        for (NSString *sn in @[@"firstIcon", @"firstMiniIcon"]) {
            id v = LKTAPTCallReturningObject(folder, sn);
            if (v) return v;
        }
        id icons = LKTAPTCallReturningObject(folder, @"icons");
        if ([icons isKindOfClass:[NSArray class]] && [(NSArray *)icons count] > 0) {
            return [(NSArray *)icons firstObject];
        }
    }
    return nil;
}

static UIImage *LKTAppToolsFolderFirstIcon(id icon, UIImage *orig) {
    if (!icon || !gEnabled || gPanelBypass) return nil;
    if (!LKTAppToolsShowFirstIconEnabled()) return nil;
    @try {
        // 1) 有些系统版本/AppTools 直接提供首图标图片
        for (NSString *sn in @[@"firstIconImage", @"firstMiniIconImage"]) {
            id v = LKTAPTCallReturningObject(icon, sn);
            if ([v isKindOfClass:[UIImage class]] && ((UIImage *)v).size.width > 0.5) {
                return (UIImage *)v;
            }
        }
        // 2) 取文件夹里第一个 App 的图标对象
        id first = LKTAppToolsFolderFirstIconObject(icon);
        if (!first) return nil;
        if ([first isKindOfClass:[UIImage class]]) {
            UIImage *img = (UIImage *)first;
            return img.size.width > 0.5 ? img : nil;
        }
        NSString *bid = LKTBundleIDForIcon(first);
        if (bid.length > 0) {
            UIImage *t = LKTThemedIconForBid(bid);
            if (t) return LKTFitThemedToOrig(t, orig);
        }
        // 无主题图标时退回该首图标自己的系统图
        if ([first respondsToSelector:@selector(generateIconImage:)]) {
            UIImage *img = ((UIImage *(*)(id, SEL, int))objc_msgSend)(first, @selector(generateIconImage:), 0);
            if ([img isKindOfClass:[UIImage class]] && img.size.width > 0.5) return img;
        }
    } @catch (NSException *e) { (void)e; }
    return nil;
}

%hook SBHIconImageCache
- (UIImage *)unmaskedImageForIcon:(id)icon {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    UIImage *orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { (void)e; }
    if (LKTIsFolderIconObject(icon)) {
        UIImage *fi = LKTAppToolsFolderFirstIcon(icon, orig);
        return fi ?: orig;
    }
    NSString *bid = LKTBundleIDForIcon(icon);
    UIImage *t = LKTThemedIconForBid(bid);
    LKTStat(@"SBHIconImageCache.unmaskedImageForIcon:", t != nil);
    if (t) return LKTFitThemedToOrig(t, orig);
    return orig;
}
- (UIImage *)cachedUnmaskedImageForIcon:(id)icon {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    UIImage *orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { (void)e; }
    if (LKTIsFolderIconObject(icon)) {
        UIImage *fi = LKTAppToolsFolderFirstIcon(icon, orig);
        return fi ?: orig;
    }
    NSString *bid = LKTBundleIDForIcon(icon);
    UIImage *t = LKTThemedIconForBid(bid);
    LKTStat(@"SBHIconImageCache.cachedUnmaskedImageForIcon:", t != nil);
    if (t) return LKTFitThemedToOrig(t, orig);
    return orig;
}
- (UIImage *)imageForIcon:(id)icon {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    UIImage *orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { (void)e; }
    if (LKTIsFolderIconObject(icon)) {
        UIImage *fi = LKTAppToolsFolderFirstIcon(icon, orig);
        return fi ?: orig;
    }
    NSString *bid = LKTBundleIDForIcon(icon);
    UIImage *t = LKTThemedIconForBid(bid);
    LKTStat(@"SBHIconImageCache.imageForIcon:", t != nil);
    if (t) return LKTFitThemedToOrig(t, orig);
    return orig;
}
- (UIImage *)cachedImageForIcon:(id)icon {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    UIImage *orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { (void)e; }
    if (LKTIsFolderIconObject(icon)) {
        UIImage *fi = LKTAppToolsFolderFirstIcon(icon, orig);
        return fi ?: orig;
    }
    NSString *bid = LKTBundleIDForIcon(icon);
    UIImage *t = LKTThemedIconForBid(bid);
    LKTStat(@"SBHIconImageCache.cachedImageForIcon:", t != nil);
    if (t) return LKTFitThemedToOrig(t, orig);
    return orig;
}
- (UIImage *)realImageForIcon:(id)icon {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    UIImage *orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { (void)e; }
    if (LKTIsFolderIconObject(icon)) {
        UIImage *fi = LKTAppToolsFolderFirstIcon(icon, orig);
        return fi ?: orig;
    }
    NSString *bid = LKTBundleIDForIcon(icon);
    UIImage *t = LKTThemedIconForBid(bid);
    LKTStat(@"SBHIconImageCache.realImageForIcon:", t != nil);
    if (t) return LKTFitThemedToOrig(t, orig);
    return orig;
}
%end

%hook SBFolderIconImageCache
- (UIImage *)gridCellImageForIcon:(id)icon {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    UIImage *orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { (void)e; }
    if (LKTIsFolderIconObject(icon)) {
        UIImage *fi = LKTAppToolsFolderFirstIcon(icon, orig);
        return fi ?: orig;
    }
    NSString *bid = LKTBundleIDForIcon(icon);
    UIImage *t = LKTThemedIconForBid(bid);
    LKTStat(@"SBFolderIconImageCache.gridCellImageForIcon:", t != nil);
    if (t) return LKTFitThemedToOrig(t, orig);
    return orig;
}
%end

// v1.7.112：主屏搜索胶囊里的放大镜图标在主题替换为普通位图后，不再具备 SF Symbol 的
// 基线度量，UIButton 会按文字基线把图片下沿贴到 baseline，导致图标整体偏上（不在胶囊中线）。
// 这里在 SpringBoard 里识别“含搜索文字的胶囊容器”内的小图标视图，把图标垂直中心校正到
// 容器中心（用 transform 做纯视觉平移，不改布局几何，避免引发父视图反复 layout）。
static BOOL LKTIsSearchPillLabelText(NSString *t) {
    if (![t isKindOfClass:[NSString class]]) return NO;
    NSString *s = [t stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (s.length == 0 || s.length > 12) return NO;
    static NSSet<NSString *> *set = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        set = [NSSet setWithArray:@[@"搜索", @"搜尋", @"Search", @"search", @"検索",
                                    @"검색", @"Поиск", @"Rechercher", @"Buscar", @"Suchen", @"Cerca"]];
    });
    return [set containsObject:s];
}

static BOOL LKTSearchPillSubtreeHasLabel(UIView *v, int depth) {
    if (!v || depth > 5) return NO;
    if ([v isKindOfClass:[UILabel class]]) {
        if (LKTIsSearchPillLabelText(((UILabel *)v).text)) return YES;
    }
    if ([v isKindOfClass:[UIButton class]]) {
        UIButton *b = (UIButton *)v;
        if (LKTIsSearchPillLabelText(b.currentTitle) || LKTIsSearchPillLabelText(b.titleLabel.text)) return YES;
    }
    NSArray<UIView *> *subs = v.subviews;
    NSUInteger n = subs.count;
    if (n == 0 || n > 24) return NO;
    for (NSUInteger i = 0; i < n; i++) {
        if (LKTSearchPillSubtreeHasLabel(subs[i], depth + 1)) return YES;
    }
    return NO;
}

static void LKTFixSearchPillIcon(UIImageView *iv) {
    if (!iv || !iv.image) return;
    CGSize bs = iv.bounds.size;
    // 搜索胶囊里的图标很小（约 16~22pt），过大/过小的视图直接跳过，控制开销
    if (bs.width < 6.0 || bs.width > 34.0 || bs.height < 6.0 || bs.height > 34.0) return;
    if (bs.width > 0.01 && bs.height > 0.01) {
        CGFloat ratio = bs.width / bs.height;
        if (ratio < 0.6 || ratio > 1.6) return;
    }
    UIView *anc = iv.superview;
    UIView *pill = nil;
    for (int d = 0; d < 4 && anc; d++) {
        CGSize hs = anc.bounds.size;
        if (hs.width >= 46.0 && hs.width <= 240.0 && hs.height >= 20.0 && hs.height <= 64.0) {
            if (LKTSearchPillSubtreeHasLabel(anc, 0)) pill = anc;
        }
        anc = anc.superview;
    }
    if (!pill || !iv.superview) return;
    CGPoint target = [pill convertPoint:CGPointMake(CGRectGetMidX(pill.bounds), CGRectGetMidY(pill.bounds))
                                 toView:iv.superview];
    CGFloat dy = target.y - iv.center.y;
    if (dy > 12.0 || dy < -12.0) return; // 偏移异常时不处理，避免动到无关视图
    CGAffineTransform t = iv.transform;
    if (fabs(dy) < 0.5) {
        if (fabs(t.tx) > 0.01 || fabs(t.ty) > 0.01)
            iv.transform = CGAffineTransformMake(t.a, t.b, t.c, t.d, 0, 0);
        return;
    }
    if (fabs(t.ty - dy) < 0.05) return;
    iv.transform = CGAffineTransformMake(t.a, t.b, t.c, t.d, t.tx, dy);
}

// ================= 图标：UIKit 图片层 =================
%hook UIImageView
// v1.7.64/1.7.65：图片视图设置图片或 symbol 配置时，把打了符号标记的主题位图缩放到配置后的尺寸；
// 同时记录 InCallService 里所有图片视图的类名/是否有配置/是否命中标记，便于定位真实渲染路径。
- (void)setImage:(UIImage *)image {
    if (!tLKTInHook && image && LKTIsPureInCallProcess()) {
        LKTReentryGuard _lktGuard;
        LKTNoProbeGuard _lktNoProbe;
        @try {
            NSString *nm = LKTOrigSymbolNameOfImage(image);
            BOOL tagged = nm.length > 0;
            id cfg = self.preferredSymbolConfiguration;
            if (tagged) {
                LKTLogCallIconSizes(@"imgViewSet", [NSString stringWithFormat:@"%@|tag=%d|cfg=%d|%@", NSStringFromClass([self class]), tagged ? 1 : 0, cfg ? 1 : 0, nm],
                    image.size, CGSizeZero, CGSizeZero);
            }
            if (tagged && cfg) image = LKTScaledForSymbolConfig(image, cfg);
        } @catch (NSException *e) { (void)e; }
        %orig(image);
        return;
    }
    %orig;
}
- (void)setPreferredSymbolConfiguration:(id)configuration {
    if (!tLKTInHook && LKTIsPureInCallProcess()) {
        LKTLogCallIconSizes(@"imgViewCfg", [NSString stringWithFormat:@"%@|cfg=%d", NSStringFromClass([self class]), configuration ? 1 : 0],
            CGSizeZero, CGSizeZero, CGSizeZero);
    }
    %orig;
    if (!tLKTInHook) {
        @try {
            UIImage *img = self.image;
            if (img && configuration && LKTOrigSymbolNameOfImage(img).length > 0) {
                LKTReentryGuard _lktGuard;
                LKTNoProbeGuard _lktNoProbe;
                UIImage *sc = LKTScaledForSymbolConfig(img, configuration);
                if (sc && sc != img) [self setImage:sc];
            }
        } @catch (NSException *e) { (void)e; }
    }
}
%end

static void LKTFixSearchPillIconsInView(UIView *v, int depth) {
    if (!v || depth > 2) return;
    if ([v isKindOfClass:[UIImageView class]]) LKTFixSearchPillIcon((UIImageView *)v);
    NSArray<UIView *> *subs = v.subviews;
    if (subs.count > 24) return;
    for (UIView *sub in subs) LKTFixSearchPillIconsInView(sub, depth + 1);
}

%hook UIButton
- (void)setImage:(UIImage *)image forState:(unsigned long long)state {
    if (!tLKTInHook && image && LKTIsPureInCallProcess()) {
        LKTReentryGuard _lktGuard;
        LKTNoProbeGuard _lktNoProbe;
        @try {
            NSString *nm = LKTOrigSymbolNameOfImage(image);
            BOOL tagged = nm.length > 0;
            id cfg = nil;
            SEL sel = NSSelectorFromString(@"preferredSymbolConfigurationForState:");
            if ([self respondsToSelector:sel]) {
                cfg = ((id (*)(id, SEL, unsigned long long))[self methodForSelector:sel])(self, sel, state);
            }
            if (tagged) {
                LKTLogCallIconSizes(@"btnSetImg", [NSString stringWithFormat:@"%@|tag=%d|stateCfg=%d|%@", NSStringFromClass([self class]), tagged ? 1 : 0, cfg ? 1 : 0, nm],
                    image.size, CGSizeZero, CGSizeZero);
            }
            if (tagged && cfg) image = LKTScaledForSymbolConfig(image, cfg);
        } @catch (NSException *e) { (void)e; }
        %orig(image, state);
        return;
    }
    %orig;
}
// v1.7.65：iOS 15+ 的 UIButtonConfiguration（image + preferredSymbolConfigurationForImage）
- (void)setConfiguration:(id)configuration {
    if (!tLKTInHook && configuration && LKTIsPureInCallProcess()) {
        @try {
            UIImage *img = nil;
            id cfg = nil;
            if ([configuration respondsToSelector:@selector(image)]) {
                img = ((UIImage *(*)(id, SEL))[configuration methodForSelector:@selector(image)])(configuration, @selector(image));
            }
            if ([configuration respondsToSelector:@selector(preferredSymbolConfigurationForImage)]) {
                cfg = ((id (*)(id, SEL))[configuration methodForSelector:@selector(preferredSymbolConfigurationForImage)])(configuration, @selector(preferredSymbolConfigurationForImage));
            }
            NSString *nm = img ? LKTOrigSymbolNameOfImage(img) : nil;
            BOOL tagged = nm.length > 0;
            LKTLogCallIconSizes(@"btn_SetCfg", [NSString stringWithFormat:@"%@|tag=%d|cfg=%d|%@", NSStringFromClass([self class]), tagged ? 1 : 0, cfg ? 1 : 0, nm],
                img ? img.size : CGSizeZero, CGSizeZero, CGSizeZero);
            if (tagged && cfg) {
                LKTReentryGuard _lktGuard;
                LKTNoProbeGuard _lktNoProbe;
                UIImage *sc = LKTScaledForSymbolConfig(img, cfg);
                if (sc && sc != img && [configuration respondsToSelector:@selector(setImage:)]) {
                    ((void (*)(id, SEL, UIImage *))[configuration methodForSelector:@selector(setImage:)])(configuration, @selector(setImage:), sc);
                    %orig(configuration);
                    return;
                }
            }
        } @catch (NSException *e) { (void)e; }
    }
    %orig;
}
%end

// v1.7.115：搜索胶囊居中只在 SpringBoard 需要；拆成独立组仅 SpringBoard 安装，
// 避免 Preferences 等进程也被 hook UIImageView/UIButton 的 layoutSubviews 高频方法。
%group SearchPillHooks
%hook UIImageView
- (void)layoutSubviews {
    %orig;
    if (!gEnabled || tLKTInHook || gPanelBypass || gLightProcess) return;
    // v1.7.121：仅小尺寸、有图、在窗口内的图片视图才可能是搜索胶囊图标，先做 O(1) 过滤
    if (!self.image || self.hidden || !self.window) return;
    CGSize bs = self.bounds.size;
    if (bs.width < 6.0 || bs.width > 34.0 || bs.height < 6.0 || bs.height > 34.0) return;
    @try { LKTFixSearchPillIcon(self); } @catch (NSException *e) { (void)e; }
}
%end
%hook UIButton
- (void)layoutSubviews {
    %orig;
    if (!gEnabled || tLKTInHook || gPanelBypass || gLightProcess) return;
    // v1.7.121：SpringBoard 中每个按钮布局都会进来，先按尺寸过滤（搜索胶囊按钮高度 20~64pt）
    CGSize bs = self.bounds.size;
    if (bs.height < 16.0 || bs.height > 80.0 || bs.width < 16.0 || bs.width > 420.0) return;
    @try {
        if (self.imageView) LKTFixSearchPillIcon(self.imageView);
        LKTFixSearchPillIconsInView(self, 0);
    } @catch (NSException *e) { (void)e; }
}
%end
%end

%hook UIImage
// v1.7.63：主题位图响应 SF Symbol configuration（仅 InCallService 内打了标记的图）。
- (UIImage *)imageByApplyingSymbolConfiguration:(id)configuration {
    if (tLKTInHook) return %orig;
    if (LKTOrigSymbolNameOfImage(self).length == 0) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    return LKTScaledForSymbolConfig(self, configuration);
}
// v1.7.40：UIKit 内部构造系统预置图标时会走 _initWithFilledSystemImageNamed:fillColor:symbolColor:withName:
// （例如 +[UIImage checkmarkImage]，Filza 多选全选、键盘剪贴板面板都会触发）。
// 它内部会再调用 systemImageNamed:/imageNamed: 取 SF Symbol 底层素材；如果这些调用被我们的
// hook 替换成主题里的普通 PNG（主题 coreglyphs 含 checkmark / checkmark.circle.fill），
// UIKit 拿不到符号元数据，最终用 nil 构造数组抛 NSInvalidArgumentException，
// 表现为 Filza 点「全选」闪退、SpringBoard 弹面板时崩溃注销。
// 这里给这些 UIKit 内部构造入口套上重入保护，执行期间所有图片 hook 一律走系统原实现。
- (id)_initWithFilledSystemImageNamed:(id)name fillColor:(id)fillColor symbolColor:(id)symbolColor withName:(id)imgName {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    return %orig;
}
+ (UIImage *)checkmarkImage {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    return %orig;
}
+ (UIImage *)strokedCheckmarkImage {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    return %orig;
}
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bid format:(int)format scale:(CGFloat)scale {
    // v1.7.133：format>=8 时先取原生 %orig 判定来源：顶部应用行调用栈/大尺寸原图继续主题替换；
    // 动作行单色字形（调用栈含 BundleHelper/ExtensionActivity/_activityImage 或原生小图/template）放行原生。
    if (tLKTInHook || tLKTActionIconPath) {
        LKTShareIconCallTrace(@"appIconScale:guarded", format, bid);
        LKTShareGuardTrace(@"appIconScale", format, bid, tLKTActionIconPath);
        return %orig;
    }
    LKTShareIconCallTrace(@"appIconScale", format, bid);
    LKTHookTagGuard _tagGuard("appIconScale", format);
    // v1.7.143：不再按扩展 ID 直接放行（会把分享面板顶部应用行也退回原生）；
    // 动作行模板字形由外层 SFUI/LKTActionIconPath 守卫放行原生。
    LKTStat([NSString stringWithFormat:@"ui.appIconFmtSeen%ld:", (long)format], YES);
    if (format >= 8) {
        UIImage *preOrig = nil;
        @try { preOrig = %orig; } @catch (NSException *e) { preOrig = nil; }
        if (LKTShareBigFormatShouldBypass(preOrig, format, @"appIconScale", bid)) {
            LKTStat([NSString stringWithFormat:@"ui.appIconFmtSkip%ld:", (long)format], YES);
            return preOrig;
        }
    }
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTStat([NSString stringWithFormat:@"ui.appIconFmt%ld:", (long)format], YES);
    UIImage *t = LKTThemedAppRowIconForIdentifier(bid);
    LKTStat(@"ui.appIconForBundle:", t != nil);
    if (t) {
        // v1.7.119：设置 > 电池「App 的电池用量」等系统行按 UIImage.size 排版。
        // 旧版直接返回主题素材原尺寸（不同主题图标 13~170pt 不等），整行高度被撑大、
        // 标题被挤到图标下方居中，表现为「图标在左上、名称在下面居中、行距巨大」。
        // 这里先取系统原图尺寸，把主题图等比缩放到与原图完全一致再返回。
        UIImage *orig = nil;
        @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
        if (orig && orig.size.width > 0.5 && orig.size.height > 0.5)
            return LKTScaleToFitSize(t, orig.size) ?: t;
        if (t.size.width > 64.5 || t.size.height > 64.5) {
            CGSize fb = (format > 0 && format <= 2) ? CGSizeMake(29.0, 29.0) : CGSizeMake(60.0, 60.0);
            return LKTScaleToFitSize(t, fb) ?: t;
        }
        return t;
    }
    return %orig;
}
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bid format:(int)format {
    // v1.7.133：同 scale 版本，按调用栈/原生图尺寸区分顶部应用行（主题）与动作字形（原生）。
    if (tLKTInHook || tLKTActionIconPath) {
        LKTShareIconCallTrace(@"appIcon:guarded", format, bid);
        LKTShareGuardTrace(@"appIcon", format, bid, tLKTActionIconPath);
        return %orig;
    }
    LKTShareIconCallTrace(@"appIcon", format, bid);
    LKTHookTagGuard _tagGuard("appIcon", format);
    // v1.7.143：同上，扩展 ID 回退宿主 App，顶部应用行恢复主题图标
    LKTStat([NSString stringWithFormat:@"ui.appIconFmtSeen%ld:", (long)format], YES);
    if (format >= 8) {
        UIImage *preOrig = nil;
        @try { preOrig = %orig; } @catch (NSException *e) { preOrig = nil; }
        if (LKTShareBigFormatShouldBypass(preOrig, format, @"appIcon", bid)) {
            LKTStat([NSString stringWithFormat:@"ui.appIconFmtSkip%ld:", (long)format], YES);
            return preOrig;
        }
    }
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTStat([NSString stringWithFormat:@"ui.appIconFmt%ld:", (long)format], YES);
    UIImage *t = LKTThemedAppRowIconForIdentifier(bid);
    LKTStat(@"ui.appIconForBundle:", t != nil);
    if (t) {
        UIImage *orig = nil;
        @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
        if (orig && orig.size.width > 0.5 && orig.size.height > 0.5)
            return LKTScaleToFitSize(t, orig.size) ?: t;
        if (t.size.width > 64.5 || t.size.height > 64.5) {
            CGSize fb = (format > 0 && format <= 2) ? CGSizeMake(29.0, 29.0) : CGSizeMake(60.0, 60.0);
            return LKTScaleToFitSize(t, fb) ?: t;
        }
        return t;
    }
    return %orig;
}
// v1.7.49：分享面板/扩展通过 LSApplicationProxy 取宿主 App 图标时也返回主题图标
+ (UIImage *)_iconForResourceProxy:(id)proxy format:(int)format {
    // v1.7.136：代理对象多路提取 bundleID（旧版 KVC bundleIdentifier 为空导致整条路径失效）
    NSArray<NSString *> *ids = nil;
    @try { ids = LKTProxyIdentCandidates(proxy); } @catch (NSException *e) { ids = nil; }
    NSString *rbid = ids.firstObject;
    if (tLKTInHook || tLKTActionIconPath) {
        LKTShareIconCallTrace(@"resProxy:guarded", format, rbid);
        LKTShareGuardTrace(@"resProxy", format, rbid, tLKTActionIconPath);
        return %orig;
    }
    LKTShareIconCallTrace(@"resProxy", format, rbid);
    LKTShareProxyTrace(proxy, format, ids);
    LKTHookTagGuard _tagGuard("resProxy", format);
    // v1.7.143：不再整段跳过扩展代理（分享面板顶部应用行常以扩展代理取宿主 App 图标）；
    // 动作行由 SFUI/LKTActionIconPath 守卫保持原生。
    LKTStat([NSString stringWithFormat:@"ui.resProxyFmtSeen%ld:", (long)format], YES);
    if (format >= 8) {
        UIImage *preOrig = nil;
        @try { preOrig = %orig; } @catch (NSException *e) { preOrig = nil; }
        if (LKTShareBigFormatShouldBypass(preOrig, format, @"resProxy", rbid)) {
            LKTStat([NSString stringWithFormat:@"ui.resProxyFmtSkip%ld:", (long)format], YES);
            return preOrig;
        }
    }
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (gEnabled && !tLKTLoading && !gPanelBypass && ids.count) {
        UIImage *t = nil;
        for (NSString *ident in ids) {
            if (![ident isKindOfClass:[NSString class]] || ident.length == 0) continue;
            t = LKTThemedAppRowIconForIdentifier(ident);
            if (t) break;
        }
        LKTStat(@"ui.iconForResourceProxy:", t != nil);
        if (t) {
            if (gLightProcess) {
                UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
                if (orig && orig.size.width > 0 && orig.size.height > 0 &&
                    (fabs(t.size.width - orig.size.width) > 0.5 || fabs(t.size.height - orig.size.height) > 0.5))
                    return LKTScaleToFitSize(t, orig.size);
                return t;
            }
            UIImage *orig = %orig;
            if (orig && orig.size.width > 0 && orig.size.height > 0 &&
                (fabs(t.size.width - orig.size.width) > 0.5 || fabs(t.size.height - orig.size.height) > 0.5))
                return LKTScaleToFitSize(t, orig.size);
            return t;
        }
    }
    return %orig;
}
+ (UIImage *)imageNamed:(NSString *)name {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    UIImage *t = LKTImageNamed(name);
    LKTStat(@"ui.imageNamed:", t != nil);
    LKTNoteUIReq(@"named", name, t != nil);
    if (t) {
        if (gLightProcess) {
            UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
            return LKTFinishLight(name, t, orig);
        }
        UIImage *orig = %orig;
        return LKTThemedUIImage(name, t, orig);
    }
    LKTNoteUIMiss(name, nil);
    return %orig;
}
+ (UIImage *)imageNamed:(NSString *)name inBundle:(NSBundle *)bundle {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    NSString *bid = nil;
    @try { bid = bundle.bundleIdentifier; } @catch (NSException *e) { (void)e; }
    if (LKTIsAppToolsBundle(bid)) return %orig;
    UIImage *t = LKTImageNamedWithBundle(name, bid);
    LKTStat(@"ui.imageNamedInBundle:", t != nil);
    LKTNoteUIReq(@"bundle", name, t != nil);
    if (t) {
        if (gLightProcess) {
            UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
            return LKTFinishLight(name, t, orig);
        }
        UIImage *orig = %orig;
        return LKTThemedUIImage(name, t, orig);
    }
    LKTNoteUIMiss(name, bid);
    return %orig;
}
+ (UIImage *)imageNamed:(NSString *)name inBundle:(NSBundle *)bundle compatibleWithTraitCollection:(id)trait {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    NSString *bid = nil;
    @try { bid = bundle.bundleIdentifier; } @catch (NSException *e) { (void)e; }
    if (LKTIsAppToolsBundle(bid)) return %orig;
    UIImage *t = LKTImageNamedWithBundle(name, bid);
    LKTStat(@"ui.imageNamedInBundle:", t != nil);
    LKTNoteUIReq(@"bundle", name, t != nil);
    if (t) {
        if (gLightProcess) {
            UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
            return LKTFinishLight(name, t, orig);
        }
        UIImage *orig = %orig;
        return LKTThemedUIImage(name, t, orig);
    }
    LKTNoteUIMiss(name, bid);
    return %orig;
}
+ (UIImage *)imageNamed:(NSString *)name inBundle:(NSBundle *)bundle withConfiguration:(id)configuration {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    NSString *bid = nil;
    @try { bid = bundle.bundleIdentifier; } @catch (NSException *e) { (void)e; }
    if (LKTIsAppToolsBundle(bid)) return %orig;
    UIImage *t = LKTImageNamedWithBundle(name, bid);
    LKTStat(@"ui.imageNamedInBundleCfg:", t != nil);
    LKTNoteUIReq(@"bundleCfg", name, t != nil);
    if (t) {
        if (gLightProcess) {
            UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
            return LKTFinishLight(name, t, orig);
        }
        UIImage *orig = %orig;
        return LKTThemedUIImage(name, t, orig);
    }
    LKTNoteUIMiss(name, bid);
    return %orig;
}
+ (UIImage *)imageNamed:(NSString *)name inBundle:(NSBundle *)bundle variableValue:(double)value withConfiguration:(id)configuration {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    NSString *bid = nil;
    @try { bid = bundle.bundleIdentifier; } @catch (NSException *e) { (void)e; }
    if (LKTIsAppToolsBundle(bid)) return %orig;
    UIImage *t = LKTImageNamedWithBundle(name, bid);
    LKTStat(@"ui.imageNamedInBundleVar:", t != nil);
    LKTNoteUIReq(@"bundleVar", name, t != nil);
    if (t) {
        if (gLightProcess) {
            UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
            return LKTFinishLight(name, t, orig);
        }
        UIImage *orig = %orig;
        return LKTThemedUIImage(name, t, orig);
    }
    LKTNoteUIMiss(name, bid);
    return %orig;
}
+ (UIImage *)imageNamed:(NSString *)name inBundleIdentifier:(NSString *)inBid {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    UIImage *t = LKTImageNamedWithBundle(name, inBid);
    LKTStat(@"ui.imageNamedInBundleId:", t != nil);
    LKTNoteUIReq(@"bundleId", name, t != nil);
    if (t) {
        if (gLightProcess) {
            UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
            return LKTFinishLight(name, t, orig);
        }
        UIImage *orig = %orig;
        return LKTThemedUIImage(name, t, orig);
    }
    LKTNoteUIMiss(name, inBid);
    return %orig;
}
+ (UIImage *)_imageNamed:(NSString *)name withTrait:(id)trait {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (LKTSkipThemeForSymbolName(name)) return %orig;
    UIImage *t = LKTImageNamed(name);
    LKTStat(@"ui._imageNamedWithTrait:", t != nil);
    LKTNoteUIReq(@"privateNamed", name, t != nil);
    if (t) {
        if (gLightProcess) {
            UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
            return LKTFinishLight(name, t, orig);
        }
        UIImage *orig = %orig;
        return LKTThemedSymbolImage(name, t, orig);
    }
    return %orig;
}
+ (UIImage *)systemImageNamed:(NSString *)name {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (LKTSkipThemeForSymbolName(name)) return %orig;
    UIImage *t = LKTImageNamed(name);
    LKTStat(@"ui.systemImageNamed:", t != nil);
    LKTNoteUIReq(@"sym", name, t != nil);
    if (t) {
        if (gLightProcess) {
            UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
            return LKTThemedSymbolImage(name, t, orig);
        }
        UIImage *orig = %orig;
        return LKTThemedSymbolImage(name, t, orig);
    }
    return %orig;
}
+ (UIImage *)systemImageNamed:(NSString *)name withConfiguration:(id)configuration {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (LKTSkipThemeForSymbolName(name)) return %orig;
    UIImage *t = LKTImageNamed(name);
    LKTStat(@"ui.systemImageNamedCfg:", t != nil);
    LKTNoteUIReq(@"symCfg", name, t != nil);
    if (t) {
        if (gLightProcess) {
            UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
            return LKTThemedSymbolImage(name, t, orig);
        }
        UIImage *orig = %orig;
        return LKTThemedSymbolImage(name, t, orig);
    }
    return %orig;
}
+ (UIImage *)systemImageNamed:(NSString *)name compatibleWithTraitCollection:(id)trait {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (LKTSkipThemeForSymbolName(name)) return %orig;
    UIImage *t = LKTImageNamed(name);
    LKTStat(@"ui.systemImageNamedTrait:", t != nil);
    LKTNoteUIReq(@"symTrait", name, t != nil);
    if (t) {
        if (gLightProcess) {
            UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
            return LKTThemedSymbolImage(name, t, orig);
        }
        UIImage *orig = %orig;
        return LKTThemedSymbolImage(name, t, orig);
    }
    return %orig;
}
+ (UIImage *)systemImageNamed:(NSString *)name variableValue:(double)value withConfiguration:(id)configuration {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (LKTSkipThemeForSymbolName(name)) return %orig;
    UIImage *t = LKTImageNamed(name);
    LKTStat(@"ui.systemImageNamedVar:", t != nil);
    LKTNoteUIReq(@"symVar", name, t != nil);
    if (t) {
        if (gLightProcess) {
            UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
            return LKTThemedSymbolImage(name, t, orig);
        }
        UIImage *orig = %orig;
        return LKTThemedSymbolImage(name, t, orig);
    }
    return %orig;
}

// ================= v1.7.98：锁屏 / 实时活动 / 灵动岛 App 图标（底层资源出口方案） =================
// 只 hook「底层图片 / 资源出口」
// （NSBundle pathForResource:、UIImage imageWithContentsOfFile:/initWithContentsOfFile:、
//  _UIAssetManager、CUINamedImage、LSApplicationProxy _applicationIconImageForFormat:），
// 按 bundleID 把图标资源替换成主题图片，IFImage / IconServices 图标对象始终由系统自己构造。
//   之前的 ISIconHooks 直接 class_createInstance(IFImage)+initWithCGImage: 构造私有对象，
//   在后台队列取图标（微信点拍摄 -> CCUIIconImageForApplicationIdentifier）时 SIGSEGV 注销。
// 本方案严格不构造 IFImage、不碰 IconServices 私有对象，只返回「图片路径 / 普通 UIImage」，
// 让系统按原流程自己加载并构造图标，因此既能覆盖锁屏图标，又不会注销。

// 判断文件名是否为 App 图标资源名（AppIcon60x60@2x / Icon@2x / icon 等）
static BOOL LKTIsAppIconResourceName(NSString *file) {
    if (![file isKindOfClass:[NSString class]] || file.length == 0) return NO;
    NSString *stem = [[file lastPathComponent] stringByDeletingPathExtension];
    NSString *low = stem.lowercaseString;
    return [low hasPrefix:@"appicon"] || [low isEqualToString:@"icon"] ||
           [low hasPrefix:@"icon-"] || [low hasPrefix:@"icon@"] ||
           [low hasPrefix:@"icon_"];
}

// 从 App bundle 内图标文件路径解析 CFBundleIdentifier（读 .app/Info.plist，路径级缓存）
static NSString *LKTBundleIDFromAppIconPath(NSString *path) {
    if (![path isKindOfClass:[NSString class]] || path.length == 0) return nil;
    id cached = nil;
    @synchronized([NSValue class]) { cached = gAppIconPathCache[path]; }
    if (cached) return [cached isKindOfClass:[NSString class]] ? cached : nil;
    NSString *bid = nil;
    @try {
        NSArray *parts = [path pathComponents];
        NSString *appName = nil;
        for (NSString *p in parts) {
            if ([p hasSuffix:@".app"]) { appName = p; break; }
        }
        if (appName.length) {
            NSRange r = [path rangeOfString:appName options:NSBackwardsSearch];
            if (r.location != NSNotFound) {
                NSString *appDir = [path substringToIndex:r.location + r.length];
                NSString *infoPath = [appDir stringByAppendingPathComponent:@"Info.plist"];
                NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
                id b = info[@"CFBundleIdentifier"];
                if ([b isKindOfClass:[NSString class]] && [(NSString *)b length] > 0) bid = (NSString *)b;
            }
        }
    } @catch (NSException *e) { bid = nil; }
    @synchronized([NSValue class]) {
        if (!gAppIconPathCache) gAppIconPathCache = [NSMutableDictionary dictionary];
        if (gAppIconPathCache.count > 600) [gAppIconPathCache removeAllObjects];
        gAppIconPathCache[path] = bid ?: (id)[NSNull null];
    }
    return bid;
}

// v1.7.100：v1.7.98 的锁屏 App 图标路径兜底曾覆盖所有进程，结果第三方 App / 输入法扩展
// （如微信输入法）里名为 icon*.png 的键盘素材被误认成 App 图标并替换成主题图标。
// v1.7.113：分享面板 App 行在宿主 App 进程（照片/文件等）通过 NSBundle pathForResource 或
// UIImage imageWithContentsOfFile 读取 App 图标（AppIcon60x60@3x.png / _UIActivityBundleHelper），
// 仅限 SpringBoard 会让分享面板始终原生图标。这里恢复所有 UI 进程，但：
//  - 输入法扩展 gWeTypeExtProcess 整体禁用；
//  - 扩展/插件内部路径（/PlugIns/、.appex、/Frameworks/）在 LKTThemedIconForAppIconPath 中跳过；
//  - NSBundle 出口只接受 AppIcon* 资源名（SpringBoard 额外允许旧式 icon*.png）。
static BOOL LKTAllowsLockAppIconPathFallback(void) {
    if (gWeTypeExtProcess) return NO; // v1.7.101：微信输入法键盘扩展禁用
    if (!gEnabled) return NO;
    // v1.7.133：动作行取图标期间放行原生图标路径，
    // 避免整块主题图标被 IconServices 当模板提取成纯黑圆角方块。
    if (tLKTActionIconPath) return NO;
    if (gPanelBypass || tLKTLoading) return NO;
    // v1.7.114：设置 App 进程不需要分享面板 App 图标兜底；1.7.113 在此进程放开
    // AppIcon 路径替换后，点击设置里的“低调系统主题”闪退（Preferences 创建
    // LKTRootController 时 PSListController controllerForSpecifier: 转发异常）。
    // 这里让 Preferences 恢复 1.7.112 的保守行为（该进程内不做 App 图标路径替换）。
    if ([gProcName isEqualToString:@"Preferences"]) return NO;
    return YES;
}

// 按 App bundle 内图标文件路径取主题图标（锁屏/通知/灵动岛底层出口）
static UIImage *LKTThemedIconForAppIconPath(NSString *path) {
    if (!LKTAllowsLockAppIconPathFallback() || gPanelBypass || tLKTLoading) return nil;
    // v1.7.101：扩展(PlugIns/.appex)/框架内资源不是 App 图标，直接跳过
    if ([path rangeOfString:@"/PlugIns/"].location != NSNotFound ||
        [path rangeOfString:@".appex"].location != NSNotFound ||
        [path rangeOfString:@"/Frameworks/"].location != NSNotFound ||
        [path rangeOfString:@"/Extensions/"].location != NSNotFound) return nil;
    if (!LKTIsAppIconResourceName(path)) return nil;
    NSString *bid = LKTBundleIDFromAppIconPath(path);
    if (bid.length == 0) return nil;
    UIImage *t = nil;
    @try { t = LKTThemedIconForBid(bid); } @catch (NSException *e) { t = nil; }
    LKTStat(@"ui.lockAppIcon:", t != nil);
    return t;
}

// 按资源名 + bundleID 取主题 App 图标「路径」（NSBundle pathForResource 出口）
static NSString *LKTThemeIconPathForAppIconName(NSString *name, NSString *bid) {
    if (!LKTAllowsLockAppIconPathFallback() || gPanelBypass) return nil;
    if (![bid isKindOfClass:[NSString class]] || bid.length == 0) return nil;
    BOOL isAppIconPrefix = [[name lowercaseString] hasPrefix:@"appicon"];
    if (!isAppIconPrefix) {
        // 非 SpringBoard 进程只处理 AppIcon* 资源，避免把 App/键盘里通用 icon*.png UI 素材当图标
        if (![gProcName isEqualToString:@"SpringBoard"] || !LKTIsAppIconResourceName(name)) return nil;
    }
    NSString *p = nil;
    for (NSString *c in LKTAppIdentifierCandidates(bid)) {
        // v1.7.152：手动覆盖（含 Original- 恢复原图）优先于主题索引
        NSString *ov = LKTIconOverridePathForBundle(c);
        if (ov) {
            if (LKTIsOriginalIconOverride(ov)) { p = nil; break; }
            if ([[NSFileManager defaultManager] fileExistsAtPath:ov]) { p = ov; break; }
        }
        NSString *hit = gIconIndex[c.lowercaseString];
        if (hit) { p = hit; break; }
    }
    if (!p) return nil;
    LKTStat(@"ui.lockIconPath:", YES);
    return p;
}

// v1.7.113：系统通过我们返回的主题图标路径再调用 UIImage imageWithContentsOfFile: 时，
// 路径已不在 App 包内，补一条主题根目录图标路径的识别与遮罩处理。
static UIImage *LKTThemeAppIconForThemePath(NSString *path) {
    if (!LKTAllowsLockAppIconPathFallback()) return nil;
    if (![path isKindOfClass:[NSString class]] || path.length == 0) return nil;
    NSString *lower = path.lowercaseString;
    if ([lower rangeOfString:@"/themes/"].location == NSNotFound) return nil;
    if ([lower rangeOfString:@"/iconbundles/"].location == NSNotFound &&
        [lower rangeOfString:@"/icons/"].location == NSNotFound) return nil;
    NSString *stem = path.lastPathComponent.stringByDeletingPathExtension;
    for (NSString *suf in @[@"-large", @"@3x", @"@2x", @"@1x"]) {
        if ([stem hasSuffix:suf] && stem.length > suf.length) {
            stem = [stem substringToIndex:stem.length - suf.length];
        }
    }
    UIImage *raw = LKTLoadImageAtPath(path, YES);
    if (!raw) return nil;
    UIImage *out = LKTMaskedIcon(raw, stem.length ? stem : @"*");
    LKTStat(@"ui.themeIconPath:", out != nil);
    return out ?: raw;
}

+ (UIImage *)imageWithContentsOfFile:(NSString *)path {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (!tLKTLoading) {
        UIImage *t = LKTSystemImageForPath(path);
        // v1.7.98：锁屏/通知/灵动岛 App 图标走 App bundle 内文件路径，系统路径索引查不到，
        // 这里按 bundleID 从主题图标索引兜底（返回普通 UIImage，系统自己构造图标，不注销）
        if (!t) t = LKTThemedIconForAppIconPath(path);
        if (!t) t = LKTThemeAppIconForThemePath(path);
        LKTStat(@"ui.imageWithContentsOfFile:", t != nil);
        LKTNoteUIReq(@"file", path.lastPathComponent, t != nil);
        LKTNoteUIPath(path, t != nil, @"file");
        if (t) {
            // v1.7.39：扩展进程直接返回主题图，不额外加载系统原图（大图会瞬间占几十 MB 触发 Jetsam）
            if (gLightProcess) {
                UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
                return LKTFinishLight(path.lastPathComponent, t, orig);
            }
            // v1.7.38：按系统原图大小缩放（电话/通话界面等直接读文件路径的 UI 素材之前没缩放，
            // 主题图自带的 point 尺寸偏小时显示就会比原界面小一圈）。
            UIImage *orig = %orig;
            return LKTThemedUIImage(path.lastPathComponent, t, orig);
        }
    }
    return %orig;
}
+ (UIImage *)imageAtPath:(NSString *)path {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (!tLKTLoading) {
        UIImage *t = LKTSystemImageForPath(path);
        if (!t) t = LKTThemedIconForAppIconPath(path);
        if (!t) t = LKTThemeAppIconForThemePath(path);
        LKTStat(@"ui.imageAtPath:", t != nil);
        LKTNoteUIReq(@"atPath", path.lastPathComponent, t != nil);
        LKTNoteUIPath(path, t != nil, @"atPath");
        if (t) {
            if (gLightProcess) {
                UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
                return LKTFinishLight(path.lastPathComponent, t, orig);
            }
            UIImage *orig = %orig;
            return LKTThemedUIImage(path.lastPathComponent, t, orig);
        }
    }
    return %orig;
}
// v1.7.37 重要：Logos 生成的 hook 是普通 C 函数，ARC 不知道它是 init 家族方法。
// 若返回类型写成 UIImage*，ARC 会把 +1 对象按 +0 处理并额外 autorelease 一次；
// 调用方又按 init 约定 release 一次，导致对象被多释放（refcount 归零），
// gImageKeep 里留下悬挂指针，下次替换同名 key 时在 setObject 内部 objc_release 崩溃
// （Preferences 设置图标加载、Filza 选中等界面的 EXC_BAD_ACCESS/SIGABRT）。
// 这里把返回类型声明成 void*，用 __bridge_retained 精确转移 +1 所有权，绕过 ARC 的返回约定。
- (void *)initWithContentsOfFile:(NSString *)path {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (!tLKTLoading) {
        UIImage *t = LKTSystemImageForPath(path);
        if (!t) t = LKTThemedIconForAppIconPath(path);
        if (!t) t = LKTThemeAppIconForThemePath(path);
        LKTStat(@"ui.initWithContentsOfFile:", t != nil);
        LKTNoteUIPath(path, t != nil, @"init");
        if (t) {
            // v1.7.38：先拿系统原图尺寸，主题图按原尺寸等比缩放，避免电话等界面图标偏小。
            // v1.7.61：通话相关素材（InCallService 全部素材）保持主题自然尺寸，不缩放。
            CGSize targetSize = t.size;
            BOOL keepNatural = LKTIsCallRelatedThemeName(path.lastPathComponent);
            if (!keepNatural && !gLightProcess) @try {
                void *origRaw = %orig;
                if (origRaw) {
                    id origObj = CFBridgingRelease((CFTypeRef)origRaw);
                    if ([origObj isKindOfClass:[UIImage class]]) {
                        CGSize os = [(UIImage *)origObj size];
                        if (os.width >= 0.5 && os.height >= 0.5) targetSize = os;
                    }
                }
            } @catch (NSException *e) { (void)e; }
            UIImage *use = LKTScaleToFitSize(t, targetSize);
            LKTLogCallIcon(@"initPath", path.lastPathComponent, t, nil, use);
            UIImage *owned = use.CGImage
                ? [[UIImage alloc] initWithCGImage:use.CGImage scale:use.scale orientation:use.imageOrientation]
                : nil;
            if (owned) {
                LKTKeepImage([NSString stringWithFormat:@"init|%@", path ?: @""], owned);
                return (__bridge_retained void *)owned;
            }
        }
    }
    return %orig;
}
%end

// ================= UI 图片资源路径重定向 =================
// 仅处理「明确的图片资源」查询：
//  - ext 为 png/jpg/jpeg：处理；
//  - ext 为空（pathForResource:ofType:nil）：仅当 name 自身带图片扩展名才处理。
// 否则系统查 nib / plist / strings / bundle 时若恰好与主题图片同名，会被换成图片路径导致资源加载失败。
static BOOL LKTIsImageExt(NSString *ext) {
    if (![ext isKindOfClass:[NSString class]] || ext.length == 0) return NO;
    NSString *lo = ext.lowercaseString;
    return [lo isEqualToString:@"png"] || [lo isEqualToString:@"jpg"] || [lo isEqualToString:@"jpeg"] ||
           [lo isEqualToString:@"pdf"] || [lo isEqualToString:@"svg"];
}

static BOOL LKTShouldLookupThemedResource(NSString *name, NSString *ext) {
    if (![name isKindOfClass:[NSString class]] || name.length == 0) return NO;
    if (ext.length == 0) return LKTIsImageExt(name.pathExtension);
    return LKTIsImageExt(ext);
}

static NSString *LKTThemedBundleResourcePath(NSString *name, NSString *ext, NSString *bid) {
    if (gPanelBypass) return nil;
    // v1.7.120：SpringBoard 搜索胶囊的原生放大镜资源不替换成主题素材
    if (LKTIsSpringBoardSearchGlyphKey(name)) return nil;
    if (!LKTShouldLookupThemedResource(name, ext)) return nil;
    // 第三方 App：仅当主题有该 App 的目录时才替换资源路径
    if (!LKTAllowsNonAppleBundle(bid)) return nil;
    NSString *p = nil;
    @try {
        p = LKTUIPathForNameInBundle(name, bid);
    } @catch (NSException *e) { p = nil; }
    return p;
}

static NSString *LKTResourceReqLabel(NSString *bid, NSString *name, NSString *ext) {
    NSString *b = [bid isKindOfClass:[NSString class]] && bid.length ? bid.lowercaseString : @"-";
    NSString *n = [name isKindOfClass:[NSString class]] ? name : @"(nil)";
    NSString *e = [ext isKindOfClass:[NSString class]] ? ext : @"";
    if (n.length > 60) n = [n substringToIndex:60];
    return [NSString stringWithFormat:@"%@|%@|%@", b, n, e];
}

%hook NSBundle
- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)ext {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (gEnabled) {
        NSString *bid = nil;
        @try { bid = self.bundleIdentifier; } @catch (NSException *e) { (void)e; }
        if (LKTIsAppToolsBundle(bid)) return %orig;
        // v1.7.98：锁屏/通知/灵动岛 App 图标——App bundle 用 pathForResource 找 AppIcon*.png，
        // 直接返回主题图标路径，由系统按该路径加载并构造图标，不注销。
        NSString *appIconPath = LKTThemeIconPathForAppIconName(name, bid);
        if (appIconPath) return appIconPath;
        if (LKTShouldLookupThemedResource(name, ext)) {
            NSString *p = LKTThemedBundleResourcePath(name, ext, bid);
            LKTStat(@"ui.pathForResource:", p != nil);
            LKTNoteUIReq(@"res", LKTResourceReqLabel(bid, name, ext), p != nil);
            LKTNoteResReq(@"res", bid, name, ext, p != nil);
            if (p) return p;
        } else if (bid.length == 0 || [bid.lowercaseString hasPrefix:@"com.apple."]) {
            LKTNoteResReq(@"res", bid, name, ext, NO);
        }
    }
    return %orig;
}
- (NSString *)pathForResource:(NSString *)name ofType:(NSString *)ext inDirectory:(NSString *)subpath {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (gEnabled) {
        NSString *bid = nil;
        @try { bid = self.bundleIdentifier; } @catch (NSException *e) { (void)e; }
        if (LKTIsAppToolsBundle(bid)) return %orig;
        NSString *appIconPath = LKTThemeIconPathForAppIconName(name, bid);
        if (appIconPath) return appIconPath;
        if (LKTShouldLookupThemedResource(name, ext)) {
            NSString *p = LKTThemedBundleResourcePath(name, ext, bid);
            LKTStat(@"ui.pathForResourceInDir:", p != nil);
            LKTNoteUIReq(@"resDir", LKTResourceReqLabel(bid, name, ext), p != nil);
            if (p) return p;
        }
    }
    return %orig;
}
- (NSURL *)URLForResource:(NSString *)name withExtension:(NSString *)ext {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (gEnabled) {
        NSString *bid = nil;
        @try { bid = self.bundleIdentifier; } @catch (NSException *e) { (void)e; }
        if (LKTIsAppToolsBundle(bid)) return %orig;
        NSString *appIconPath = LKTThemeIconPathForAppIconName(name, bid);
        if (appIconPath) return [NSURL fileURLWithPath:appIconPath];
        if (LKTShouldLookupThemedResource(name, ext)) {
            NSString *p = LKTThemedBundleResourcePath(name, ext, bid);
            LKTStat(@"ui.URLForResource:", p != nil);
            LKTNoteUIReq(@"url", LKTResourceReqLabel(bid, name, ext), p != nil);
            LKTNoteResReq(@"url", bid, name, ext, p != nil);
            if (p) return [NSURL fileURLWithPath:p];
        } else if (bid.length == 0 || [bid.lowercaseString hasPrefix:@"com.apple."]) {
            LKTNoteResReq(@"url", bid, name, ext, NO);
        }
    }
    return %orig;
}
%end

%hook _UIAssetManager
- (UIImage *)imageNamed:(NSString *)name configuration:(id)configuration cachingOptions:(unsigned long long)options attachCatalogImage:(BOOL)attach {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    UIImage *t = LKTImageNamed(name);
    LKTStat(@"ui.assetManager:", t != nil);
    LKTNoteUIReq(@"asset", name.length ? name : @"(nil)", t != nil);
    if (t) {
        if (gLightProcess) {
            UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
            return LKTFinishLight(name, t, orig);
        }
        UIImage *orig = %orig;
        return LKTThemedUIImage(name, t, orig);
    }
    LKTNoteUIMiss(name, @"<asset>");
    return %orig;
}
- (UIImage *)imageNamed:(NSString *)name configuration:(id)configuration {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    UIImage *t = LKTImageNamed(name);
    LKTStat(@"ui.assetManagerCfg:", t != nil);
    LKTNoteUIReq(@"assetCfg", name, t != nil);
    if (t) {
        if (gLightProcess) {
            UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
            return LKTFinishLight(name, t, orig);
        }
        UIImage *orig = %orig;
        return LKTThemedUIImage(name, t, orig);
    }
    return %orig;
}
- (UIImage *)imageNamed:(NSString *)name {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    UIImage *t = LKTImageNamed(name);
    LKTStat(@"ui.assetManagerSimple:", t != nil);
    LKTNoteUIReq(@"assetSimple", name, t != nil);
    if (t) {
        if (gLightProcess) {
            UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
            return LKTFinishLight(name, t, orig);
        }
        UIImage *orig = %orig;
        return LKTThemedUIImage(name, t, orig);
    }
    return %orig;
}
%end

// ================= iOS 16 系统 UI 图片真实入口：CUINamedImage =================
// 系统 .car 资源目录里的图片（状态栏、设置面板图标、系统控件底图等）最终都由
// CUINamedImage 生成 UIImage，仅 hook imageNamed:/_UIAssetManager 抓不全，必须补这一层。
@interface CUINamedImage : NSObject
- (NSString *)imageName;
- (UIImage *)UIImageWithAsset:(id)asset configuration:(id)configuration
           flippedHorizontally:(BOOL)flipped optionalVectorImage:(id)optionalVector;
// v1.7.117：iOS 16 这两个方法实际返回 CGImageRef（^{CGImage=}），不是 UIImage；
// 声明为 void* 避免 ARC 误把 CF 指针当对象管理（运行时再按方法类型编码自适应）。
- (void *)image;
- (void *)croppedImage;
@end

// v1.7.117：CUINamedImage 的 -image/-croppedImage 在 iOS 16 返回 CGImageRef。
// 旧版声明成 UIImage* 并把主题 UIImage 返回给系统，SwiftUI 取到后按 CGImageRef 使用，
// 调 CGImageGetProperty(cgImage, kCGImagePropertyOrientation) 读取 CGImage+0xE0 时
// 读到 UIImage 对象内存（0x1ba1e3184 等 CoreUI 函数地址）→ os_unfair_lock_lock SIGBUS。
// 这里按运行时类型编码自适应：CGImageRef 分支返回真正持有/缩放好的 CGImageRef。
static BOOL LKTMethodReturnsCGImageType(Class cls, SEL sel) {
    if (!cls || !sel) return NO;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return NO;
    const char *t = method_getTypeEncoding(m);
    if (!t || !t[0]) return NO;
    if ((t[0] == '^' || t[0] == '{') && strstr(t, "CGImage") != NULL) return YES;
    return NO;
}

static void *LKTAutoreleasedRawPointer(id obj) {
    if (!obj) return NULL;
    CFRetain((__bridge CFTypeRef)obj);
    CFAutorelease((__bridge CFTypeRef)obj);
    return (__bridge void *)obj;
}

static CGImageRef LKTCUINamedImageResultCG(NSString *nm, UIImage *t, CGImageRef orig) {
    if (!t || !t.CGImage) return orig;
    if (nm.length == 0 || LKTIsCoreGlyphsSymbolName(nm)) return orig;
    CGImageRef use = t.CGImage;
    CGImageRef scaled = NULL;
    BOOL keepNatural = LKTIsCallRelatedThemeName(nm);
    size_t ow = orig ? CGImageGetWidth(orig) : 0;
    size_t oh = orig ? CGImageGetHeight(orig) : 0;
    if (orig && !keepNatural && ow > 0 && oh > 0) {
        scaled = LKTCreateScaledCGImage(t.CGImage, ow, oh);
        if (scaled) use = scaled;
    }
    NSString *key = [NSString stringWithFormat:@"cuiimg|%@|%zux%zu",
                     nm.lowercaseString ?: @"", ow, oh];
    CGImageRef held = LKTHoldCGImage(key, use);
    if (scaled) CGImageRelease(scaled);
    return held ?: orig;
}

@interface CUIThemeRendition : NSObject
- (CGImageRef)uncroppedImage;
@end

%group CoreUIHooks
%hook CUIThemeRendition
- (CGImageRef)uncroppedImage {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (gEnabled && !tLKTLoading) {
        NSString *nm = LKTRenditionName(self);
        if (nm.length > 0) {
            // v1.7.45：CoreGlyphs 是 SF Symbol 单色字形，rendition 直接返回 CGImage 无法携带模板渲染模式，
            // 会被按素材黑色像素绘制（控制中心闹钟/方向锁发黑）。这一层跳过替换，交给系统原图（按
            // tintColor 自动着色）；上层 CUINamedImage/_UIAssetManager 命中主题图时再强制 AlwaysTemplate。
            if (LKTIsCoreGlyphsSymbolName(nm)) {
                LKTStat(@"ui.renditionSymbolSkip:", YES);
                return %orig;
            }
            NSString *path = LKTUIPathForNameInBundleOpt(nm, nil, NO);
            BOOL hit = (path != nil);
            LKTStat(@"ui.rendition:", hit);
            LKTNoteUIReq(@"rend", nm, hit);
            if (hit) {
                NSString *ck = [@"rend:" stringByAppendingString:nm];
                UIImage *t = [gImageCache objectForKey:ck];
                if (!t) {
                    t = LKTLoadImageAtPath(path, NO);
                    if (t) [gImageCache setObject:t forKey:ck];
                }
                if (t && t.CGImage) {
                    // 按系统原 rendition 的像素尺寸缩放主题图：主题素材常是 500x500 大图，
                    // 直接返回 CGImage 会被当成 1x 原尺寸绘制（控制中心方向锁等图标巨大）。
                    // v1.7.61：通话相关素材（InCallService 全部素材）保持主题像素尺寸，不缩放。
                    BOOL keepNatural = LKTIsCallRelatedThemeName(nm);
                    CGImageRef orig = %orig;
                    CGImageRef use = t.CGImage;
                    CGImageRef scaled = NULL;
                    if (orig && !keepNatural) {
                        size_t ow = CGImageGetWidth(orig), oh = CGImageGetHeight(orig);
                        if (ow > 0 && oh > 0) {
                            scaled = LKTCreateScaledCGImage(t.CGImage, ow, oh);
                            if (scaled) use = scaled;
                        }
                    }
                    CGRect d = CGRectZero;
                    if (orig && !keepNatural) d = CGRectMake(0, 0, CGImageGetWidth(orig), CGImageGetHeight(orig));
                    if (keepNatural) {
                        d = CGRectMake(0, 0, CGImageGetWidth(use), CGImageGetHeight(use));
                    }
                    CGImageRef held = LKTHoldCGImage((d.size.width > 0)
                        ? [NSString stringWithFormat:@"%@|%dx%d", nm.lowercaseString, (int)d.size.width, (int)d.size.height]
                        : nm.lowercaseString, use);
                    if (scaled) CGImageRelease(scaled);
                    if (held) {
                        if (LKTInCallProcess()) {
                            CGSize ts = CGSizeMake(CGImageGetWidth(t.CGImage), CGImageGetHeight(t.CGImage));
                            CGSize os = orig ? CGSizeMake(CGImageGetWidth(orig), CGImageGetHeight(orig)) : CGSizeZero;
                            CGSize rs = CGSizeMake(CGImageGetWidth(use), CGImageGetHeight(use));
                            LKTLogCallIconSizes(@"rendition", nm, ts, os, rs);
                        }
                        return held;
                    }
                }
            }
        }
    }
    return %orig;
}
%end
%hook CUINamedImage
- (UIImage *)UIImageWithAsset:(id)asset configuration:(id)configuration flippedHorizontally:(BOOL)flipped optionalVectorImage:(id)optionalVector {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (gEnabled) {
        NSString *nm = LKTNameOfNamedImage(self);
        UIImage *t = LKTImageNamed(nm);
        LKTStat(@"ui.CUINamedImage:", t != nil);
        LKTNoteUIReq(@"cui", nm, t != nil);
        if (t) {
            UIImage *orig = %orig;
            return LKTThemedUIImage(nm, t, orig);
        }
        if (nm.length > 0) LKTNoteUIMiss(nm, nil);
    }
    return %orig;
}
- (void *)image {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (gEnabled) {
        @try {
            NSString *nm = LKTNameOfNamedImage(self);
            if (LKTMethodReturnsCGImageType([self class], _cmd)) {
                UIImage *t = LKTImageNamed(nm);
                LKTStat(@"ui.CUINamedImage.imageCG:", t != nil);
                LKTNoteUIReq(@"cuiImgCG", nm, t != nil);
                if (t) {
                    CGImageRef orig = (CGImageRef)%orig;
                    if (orig) {
                        CGImageRef out = LKTCUINamedImageResultCG(nm, t, orig);
                        return (void *)(out ?: orig);
                    }
                }
                if (nm.length > 0) LKTNoteUIMiss(nm, nil);
            } else {
                UIImage *t = LKTImageNamed(nm);
                LKTStat(@"ui.CUINamedImage.image:", t != nil);
                LKTNoteUIReq(@"cuiImg", nm, t != nil);
                if (t) {
                    UIImage *orig = (__bridge UIImage *)%orig;
                    if (![orig isKindOfClass:[UIImage class]]) orig = nil;
                    UIImage *out = LKTThemedUIImage(nm, t, orig);
                    if (out) return LKTAutoreleasedRawPointer(out);
                }
                if (nm.length > 0) LKTNoteUIMiss(nm, nil);
            }
        } @catch (NSException *e) { (void)e; }
    }
    @try { return %orig; } @catch (NSException *e) { return NULL; }
}
- (void *)croppedImage {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    // v1.7.97：小组件(Widget)进程里 CoreUI 的 image/croppedImage 会对某些 rendition
    // 抛 -[__NSCFType size]（signal=6）。整段纳入 @try，且 %orig 单独保护，异常一律回退原图。
    @try {
        if (gEnabled) {
            NSString *nm = LKTNameOfNamedImage(self);
            if (LKTMethodReturnsCGImageType([self class], _cmd)) {
                UIImage *t = LKTImageNamed(nm);
                LKTStat(@"ui.CUINamedImage.croppedImageCG:", t != nil);
                if (t) {
                    CGImageRef orig = NULL;
                    @try { orig = (CGImageRef)%orig; } @catch (NSException *e2) { orig = NULL; }
                    if (orig) {
                        CGImageRef out = LKTCUINamedImageResultCG(nm, t, orig);
                        return (void *)(out ?: orig);
                    }
                }
            } else {
                UIImage *t = LKTImageNamed(nm);
                LKTStat(@"ui.CUINamedImage.croppedImage:", t != nil);
                if (t) {
                    UIImage *orig = nil;
                    @try { orig = (__bridge UIImage *)%orig; } @catch (NSException *e2) { orig = nil; }
                    if (![orig isKindOfClass:[UIImage class]]) orig = nil;
                    UIImage *out = LKTThemedUIImage(nm, t, orig);
                    if (out) return LKTAutoreleasedRawPointer(out);
                }
            }
        }
    } @catch (NSException *e) { (void)e; }
    @try { return %orig; } @catch (NSException *e) { return NULL; }
}
%end
%end

// ================= 图标模型层：SBLeafIcon / SBApplicationIcon =================
// generateIconImage: 签名简单（1 个 int 参数），arm64e 安全。
// %orig 由 Substrate 沿继承链分派，不会自我递归。
%hook SBLeafIcon
- (UIImage *)generateIconImage:(int)format {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    UIImage *orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { (void)e; }
    // 文件夹图标（含 AppTools 显首图标）保持原出口结果，不套主题
    if (LKTIsFolderIconObject(self)) {
        UIImage *fi = LKTAppToolsFolderFirstIcon(self, orig);
        return fi ?: orig;
    }
    NSString *bid = LKTBundleIDForIcon(self);
    UIImage *t = LKTThemedIconForBid(bid);
    LKTStat(@"SBLeafIcon.generateIconImage:", t != nil);
    if (t) return LKTFitThemedToOrig(t, orig);
    return orig;
}
%end

%hook SBApplicationIcon
- (UIImage *)generateIconImage:(int)format {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    UIImage *orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { (void)e; }
    NSString *bid = LKTBundleIDForIcon(self);
    UIImage *t = LKTThemedIconForBid(bid);
    LKTStat(@"SBApplicationIcon.generateIconImage:", t != nil);
    if (t) return LKTFitThemedToOrig(t, orig);
    return orig;
}
%end

// ================= v1.7.154/1.7.155：iOS 26 时钟图标专用 hook 组（仅 com.apple.mobiletimer） =================
// 统一先在 %orig 之后检查时钟图标，命中时返回主题图标，其它图标原样返回。
// 各组分开 %init，仅在对应方法确实存在时才安装，避免向系统类添加不存在的方法。

// 1) 时钟图标视图（最可靠）：直接给 SBHClockApplicationIconImageView 盖主题图，
//    同时 SBLiveIconImageView -snapshot 也返回主题图（AppTools 若是截图也能拿到主题图）。
%group ClockViewHooks
%hook SBHClockApplicationIconImageView
- (void)layoutSubviews {
    %orig;
    LKTSyncClockIconOverlay(self);
}
- (void)setIcon:(id)icon location:(id)location animated:(BOOL)animated {
    %orig;
    LKTSyncClockIconOverlay(self);
}
- (void)updateUnanimated {
    %orig;
    LKTSyncClockIconOverlay(self);
}
- (void)updateImageAnimated:(BOOL)animated {
    %orig;
    LKTSyncClockIconOverlay(self);
}
- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (subview.tag != kLKTClockOverlayTag) LKTSyncClockIconOverlay(self);
}
- (id)contentsImage {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    id orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
    if (LKTIconObjectIsClock(self)) {
        CGSize sz = [orig isKindOfClass:[UIImage class]] ? ((UIImage *)orig).size : CGSizeZero;
        UIImage *t = LKTClockThemedImageForSize(sz);
        if (t) { LKTStat(@"SBHClockApplicationIconImageView.contentsImage:", YES); return t; }
    }
    return orig;
}
%end

%hook SBLiveIconImageView
- (UIImage *)snapshot {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    UIImage *orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
    if (LKTIconObjectIsClock(self)) {
        UIImage *t = LKTClockThemedImageForSize(orig ? orig.size : CGSizeZero);
        if (t) { LKTStat(@"SBLiveIconImageView.snapshot:", YES); return t; }
    }
    return orig;
}
%end
%end

// 2) SBHIconImageCache 的 iOS 26 新签名（带 options）
%group ClockCacheOptHooks
%hook SBHIconImageCache
- (id)imageForIcon:(id)icon options:(unsigned long long)options {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    id orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
    if (LKTIconObjectIsClock(icon)) {
        CGSize sz = [orig isKindOfClass:[UIImage class]] ? ((UIImage *)orig).size : CGSizeZero;
        UIImage *t = LKTClockThemedImageForSize(sz);
        if (t) { LKTStat(@"SBHIconImageCache.imageForIcon:options:", YES); return t; }
    }
    return orig;
}
- (id)imageForIcon:(id)icon imageAppearance:(id)appearance options:(unsigned long long)options {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    id orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
    if (LKTIconObjectIsClock(icon)) {
        CGSize sz = [orig isKindOfClass:[UIImage class]] ? ((UIImage *)orig).size : CGSizeZero;
        UIImage *t = LKTClockThemedImageForSize(sz);
        if (t) { LKTStat(@"SBHIconImageCache.imageForIcon:appearance:options:", YES); return t; }
    }
    return orig;
}
- (id)imageForIcon:(id)icon compatibleWithTraitCollection:(id)traitCollection options:(unsigned long long)options {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    id orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
    if (LKTIconObjectIsClock(icon)) {
        CGSize sz = [orig isKindOfClass:[UIImage class]] ? ((UIImage *)orig).size : CGSizeZero;
        UIImage *t = LKTClockThemedImageForSize(sz);
        if (t) { LKTStat(@"SBHIconImageCache.imageForIcon:traitOptions:", YES); return t; }
    }
    return orig;
}
- (id)unmaskedImageForIcon:(id)icon options:(unsigned long long)options {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    id orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
    if (LKTIconObjectIsClock(icon)) {
        CGSize sz = [orig isKindOfClass:[UIImage class]] ? ((UIImage *)orig).size : CGSizeZero;
        UIImage *t = LKTClockThemedImageForSize(sz);
        if (t) { LKTStat(@"SBHIconImageCache.unmaskedImageForIcon:options:", YES); return t; }
    }
    return orig;
}
- (id)cachedImageForIcon:(id)icon imageAppearance:(id)appearance options:(unsigned long long)options {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    id orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
    if (LKTIconObjectIsClock(icon)) {
        CGSize sz = [orig isKindOfClass:[UIImage class]] ? ((UIImage *)orig).size : CGSizeZero;
        UIImage *t = LKTClockThemedImageForSize(sz);
        if (t) { LKTStat(@"SBHIconImageCache.cachedImageForIcon:appearance:options:", YES); return t; }
    }
    return orig;
}
- (id)cachedImageForIcon:(id)icon compatibleWithTraitCollection:(id)traitCollection options:(unsigned long long)options {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    id orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
    if (LKTIconObjectIsClock(icon)) {
        CGSize sz = [orig isKindOfClass:[UIImage class]] ? ((UIImage *)orig).size : CGSizeZero;
        UIImage *t = LKTClockThemedImageForSize(sz);
        if (t) { LKTStat(@"SBHIconImageCache.cachedImageForIcon:traitOptions:", YES); return t; }
    }
    return orig;
}
- (id)realImageForIcon:(id)icon imageAppearance:(id)appearance options:(unsigned long long)options {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    id orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
    if (LKTIconObjectIsClock(icon)) {
        CGSize sz = [orig isKindOfClass:[UIImage class]] ? ((UIImage *)orig).size : CGSizeZero;
        UIImage *t = LKTClockThemedImageForSize(sz);
        if (t) { LKTStat(@"SBHIconImageCache.realImageForIcon:appearance:options:", YES); return t; }
    }
    return orig;
}
%end
%end

// 3) SBLeafIcon 的 iOS 26 新图标生成出口
%group ClockLeafIconHooks
%hook SBLeafIcon
- (id)makeIconImageWithInfo:(LKTSBIconImageInfo)info traitCollection:(id)traitCollection context:(id)context options:(unsigned long long)options {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    id orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
    if (LKTIconObjectIsClock(self)) {
        CGSize sz = info.size;
        if ((sz.width < 0.5 || sz.height < 0.5) && [orig isKindOfClass:[UIImage class]])
            sz = ((UIImage *)orig).size;
        UIImage *t = LKTClockThemedImageForSize(sz);
        if (t) { LKTStat(@"SBLeafIcon.makeIconImageWithInfo:", YES); return t; }
    }
    return orig;
}
%end
%end

// 4) SBIcon 的 iconImageWithInfo: 出口（仅当该版本确实存在该方法时安装）
%group ClockSBIconHooks
%hook SBIcon
- (id)iconImageWithInfo:(LKTSBIconImageInfo)info {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    id orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
    if (LKTIconObjectIsClock(self)) {
        CGSize sz = info.size;
        if ((sz.width < 0.5 || sz.height < 0.5) && [orig isKindOfClass:[UIImage class]])
            sz = ((UIImage *)orig).size;
        UIImage *t = LKTClockThemedImageForSize(sz);
        if (t) { LKTStat(@"SBIcon.iconImageWithInfo:", YES); return t; }
    }
    return orig;
}
- (id)iconImageWithInfo:(LKTSBIconImageInfo)info traitCollection:(id)traitCollection options:(unsigned long long)options {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    id orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
    if (LKTIconObjectIsClock(self)) {
        CGSize sz = info.size;
        if ((sz.width < 0.5 || sz.height < 0.5) && [orig isKindOfClass:[UIImage class]])
            sz = ((UIImage *)orig).size;
        UIImage *t = LKTClockThemedImageForSize(sz);
        if (t) { LKTStat(@"SBIcon.iconImageWithInfo:trait:", YES); return t; }
    }
    return orig;
}
- (id)iconImageWithInfo:(LKTSBIconImageInfo)info traitCollection:(id)traitCollection context:(id)context options:(unsigned long long)options {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    id orig = nil;
    @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
    if (LKTIconObjectIsClock(self)) {
        CGSize sz = info.size;
        if ((sz.width < 0.5 || sz.height < 0.5) && [orig isKindOfClass:[UIImage class]])
            sz = ((UIImage *)orig).size;
        UIImage *t = LKTClockThemedImageForSize(sz);
        if (t) { LKTStat(@"SBIcon.iconImageWithInfo:ctx:", YES); return t; }
    }
    return orig;
}
%end
%end

// ================= 通知 / 锁屏通知图标（v1.7.82） =================
// iOS 16 通知横幅、锁屏、通知中心里的 App 图标走 BulletinBoard 的
// BBSectionIcon -nc_imageForFormat:scale:（内部找不到自定义图片时回退到
// NCIconImageForApplicationIdentifierWithFormat -> IconServices）。
// 1.7.81 直接改 IconServices 的 IFImage 构造在后台线程上触发 SpringBoard 崩溃，
// 这里只 hook BBSectionIcon 返回系统 UIImage 的出口，并用运行时 ivar 扫描取
// applicationIdentifier（兼容不同系统版本的私有属性名），不再碰 IFImage。

static id LKTMsgObjNoRetain(id obj, SEL sel) {
    if (!obj || !sel) return nil;
    if (![obj respondsToSelector:sel]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
}

static NSString *LKTVariantString(id v, NSArray<NSString *> *names) {
    if (!v) return nil;
    for (NSString *n in names) {
        @try {
            id r = LKTMsgObjNoRetain(v, NSSelectorFromString(n));
            if ([r isKindOfClass:[NSString class]] && [(NSString *)r length] > 0) return (NSString *)r;
        } @catch (NSException *e) { (void)e; }
    }
    return nil;
}

static BOOL LKTSectionIconVariantUsesAppIcon(id variant) {
    if (!variant) return NO;
    @try {
        if (LKTVariantString(variant, @[@"applicationIdentifier"]).length == 0) return NO;
        id data = LKTMsgObjNoRetain(variant, NSSelectorFromString(@"imageData"));
        if ([data isKindOfClass:[NSData class]] && [(NSData *)data length] > 0) return NO;
        NSString *name = LKTVariantString(variant, @[@"imageName"]);
        NSString *bpath = LKTVariantString(variant, @[@"bundlePath"]);
        NSString *ipath = LKTVariantString(variant, @[@"imagePath"]);
        if (name.length > 0 && bpath.length > 0) return NO;
        if (ipath.length > 0) return NO;
        return YES;
    } @catch (NSException *e) { (void)e; }
    return NO;
}

static id LKTAppVariantInCollection(id coll, long long format) {
    if (!coll) return nil;
    if (![coll isKindOfClass:[NSSet class]] && ![coll isKindOfClass:[NSArray class]]) return nil;
    id fallback = nil;
    @try {
        for (id v in (id)coll) {
            if (!LKTSectionIconVariantUsesAppIcon(v)) continue;
            SEL fs = NSSelectorFromString(@"format");
            if ([v respondsToSelector:fs]) {
                long long f = ((long long (*)(id, SEL))objc_msgSend)(v, fs);
                if (f == format) return v;
            }
            if (!fallback) fallback = v;
        }
    } @catch (NSException *e) { (void)e; }
    return fallback;
}

static id LKTBestVariantForSectionIcon(id selfObj, long long format) {
    if (!selfObj) return nil;
    // 1) 优先走系统自己的选版本方法（不同版本名字可能不同）
    NSArray<NSString *> *sels = @[@"_bestVariantForFormat:", @"bestVariantForFormat:",
                                  @"variantForFormat:", @"_variantForFormat:"];
    for (NSString *n in sels) {
        SEL s = NSSelectorFromString(n);
        if (![selfObj respondsToSelector:s]) continue;
        @try {
            id v = ((id (*)(id, SEL, long long))objc_msgSend)(selfObj, s, format);
            if (LKTSectionIconVariantUsesAppIcon(v)) return v;
        } @catch (NSException *e) { (void)e; }
    }
    // 2) 运行时扫描实例 ivar，找到存放 variant 集合的对象（NSSet / NSArray）
    @try {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(object_getClass(selfObj), &count);
        if (ivars) {
            for (unsigned int i = 0; i < count; i++) {
                const char *enc = ivar_getTypeEncoding(ivars[i]);
                if (!enc || enc[0] != '@') continue;
                id val = object_getIvar(selfObj, ivars[i]);
                id v = LKTAppVariantInCollection(val, format);
                if (v) { free(ivars); return v; }
            }
            free(ivars);
        }
    } @catch (NSException *e) { (void)e; }
    // 3) KVC 兜底
    @try {
        id vs = [selfObj valueForKey:@"variants"];
        id v = LKTAppVariantInCollection(vs, format);
        if (v) return v;
    } @catch (NSException *e) { (void)e; }
    return nil;
}

// v1.7.151：通知 section 图标不一定是 App 图标变体——录屏结束等系统通知使用自定义图片变体
// （imageName + bundlePath / imagePath），之前 LKTBestVariantForSectionIcon 只认带
// applicationIdentifier 的变体，这类通知完全绕过了主题素材替换。这里补充任意变体查找。
static id LKTAnyVariantInCollection(id coll, long long format) {
    if (!coll) return nil;
    if (![coll isKindOfClass:[NSSet class]] && ![coll isKindOfClass:[NSArray class]]) return nil;
    id fallback = nil;
    @try {
        for (id v in (id)coll) {
            SEL fs = NSSelectorFromString(@"format");
            if ([v respondsToSelector:fs]) {
                long long f = ((long long (*)(id, SEL))objc_msgSend)(v, fs);
                if (f == format) return v;
            }
            if (!fallback) fallback = v;
        }
    } @catch (NSException *e) { (void)e; }
    return fallback;
}

static id LKTAnyVariantForSectionIcon(id selfObj, long long format) {
    if (!selfObj) return nil;
    @try {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(object_getClass(selfObj), &count);
        if (ivars) {
            for (unsigned int i = 0; i < count; i++) {
                const char *enc = ivar_getTypeEncoding(ivars[i]);
                if (!enc || enc[0] != '@') continue;
                id val = object_getIvar(selfObj, ivars[i]);
                id v = LKTAnyVariantInCollection(val, format);
                if (v) { free(ivars); return v; }
            }
            free(ivars);
        }
    } @catch (NSException *e) { (void)e; }
    @try {
        id v = LKTAnyVariantInCollection([selfObj valueForKey:@"variants"], format);
        if (v) return v;
    } @catch (NSException *e) { (void)e; }
    return nil;
}

// v1.7.83：通知/锁屏通知图标最终由 UserNotificationsUIKit 的导出 C 函数
// NCIconImageForApplicationIdentifierWithFormat(identifier, format, style) 生成
// （1.7.81 崩溃堆栈已证实此路径）。直接 hook 它按 bundleID 返回主题图标，
// 不再依赖 BBSectionIcon.variants 私有结构，也不构造 IFImage，后台线程安全。
static UIImage *LKTNCIconImageHook(NSString *bid, long long format, long long style) {
    if (tLKTInHook) return gOrigNCIconFn ? gOrigNCIconFn(bid, format, style) : nil;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    UIImage *themed = nil;
    if (gEnabled && !tLKTLoading && !gPanelBypass && [bid isKindOfClass:[NSString class]] && bid.length > 0) {
        @try {
            themed = LKTThemedIconForBid(bid);
            if (!themed) themed = LKTThemedNotificationUIIconForIdentifier(bid);
        } @catch (NSException *e) { (void)e; }
    }
    LKTStat(@"ui.ncIcon:", themed != nil);
    if (themed) {
        UIImage *orig = nil;
        if (gOrigNCIconFn) {
            @try { orig = gOrigNCIconFn(bid, format, style); } @catch (NSException *e) { (void)e; }
        }
        if (orig && orig.size.width > 0.5 && orig.size.height > 0.5) {
            UIImage *sc = LKTScaleToFitSize(themed, orig.size);
            if (sc) return sc;
        }
        return themed;
    }
    return gOrigNCIconFn ? gOrigNCIconFn(bid, format, style) : nil;
}

static void LKTInstallNCIconHook(void) {
    if (gNCIconHookInited) return;
    if (![gProcName isEqualToString:@"SpringBoard"]) return;
    static void *sNCIconSym = NULL;
    if (!sNCIconSym) {
        void *h = dlopen("/System/Library/PrivateFrameworks/UserNotificationsUIKit.framework/UserNotificationsUIKit",
                         RTLD_NOW | RTLD_LOCAL);
        if (h) sNCIconSym = dlsym(h, "NCIconImageForApplicationIdentifierWithFormat");
        if (!sNCIconSym) sNCIconSym = dlsym(RTLD_DEFAULT, "NCIconImageForApplicationIdentifierWithFormat");
    }
    if (sNCIconSym) {
        MSHookFunction(sNCIconSym, (void *)LKTNCIconImageHook, (void **)&gOrigNCIconFn);
        gNCIconHookInited = (gOrigNCIconFn != NULL);
    }
}

%group BBSectionIconHooks
%hook BBSectionIcon
// iOS 16 通知横幅 / 锁屏 / 通知中心图标统一从这里取：format 为图标格式，返回系统 UIImage
- (id)nc_imageForFormat:(long long)format scale:(double)scale {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    UIImage *themed = nil;
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        @try {
            id variant = LKTBestVariantForSectionIcon(self, format);
            if (!variant) variant = LKTAnyVariantForSectionIcon(self, format);
            LKTStat(@"ui.bbSectionVar:", variant != nil);
            if (variant) {
                NSString *bid = LKTVariantString(variant, @[@"applicationIdentifier", @"bundleIdentifier"]);
                NSString *imageName = LKTVariantString(variant, @[@"imageName", @"name"]);
                NSString *bundlePath = LKTVariantString(variant, @[@"bundlePath"]);
                NSString *imagePath = LKTVariantString(variant, @[@"imagePath"]);
                LKTStat(@"ui.bbSectionBid:", bid.length > 0);
                if (bid.length > 0) {
                    themed = LKTThemedIconForBid(bid);
                    if (!themed) themed = LKTThemedNotificationUIIconForIdentifier(bid);
                }
                BOOL recRelated = LKTIsScreenRecordRelatedIdentifier(bid) ||
                                  LKTIsScreenRecordRelatedIdentifier(imageName) ||
                                  LKTIsScreenRecordRelatedIdentifier(bundlePath) ||
                                  LKTIsScreenRecordRelatedIdentifier(imagePath);
                // v1.7.151：其它通知保持原行为，只有录屏相关自定义图片变体才走 UI 素材替换
                if (recRelated) {
                if (!themed && bundlePath.length > 0) {
                    NSString *bbid = nil;
                    @try { bbid = [NSBundle bundleWithPath:bundlePath].bundleIdentifier; } @catch (NSException *e) { bbid = nil; }
                    if (!bbid.length) bbid = LKTBundleIDForFilesystemPath(bundlePath);
                    if (bbid.length) {
                        themed = LKTThemedIconForBid(bbid);
                        if (!themed) themed = LKTThemedNotificationUIIconForIdentifier(bbid);
                    }
                    if (!themed && bbid.length) themed = LKTImageNamedWithBundle(imageName, bbid);
                }
                if (!themed && imageName.length > 0) {
                    themed = LKTImageNamedWithBundle(imageName, bid.length ? bid : nil);
                    if (!themed) themed = LKTImageNamed(imageName);
                }
                if (!themed && imagePath.length > 0) {
                    NSString *nm = imagePath.lastPathComponent.stringByDeletingPathExtension;
                    if (nm.length) themed = LKTImageNamed(nm);
                }
                }
            }
        } @catch (NSException *e) { (void)e; }
    }
    LKTStat(@"ui.bbSectionIcon:", themed != nil);
    if (themed) {
        UIImage *orig = nil;
        @try {
            id o = %orig;
            if ([o isKindOfClass:[UIImage class]]) orig = (UIImage *)o;
        } @catch (NSException *e) { (void)e; }
        if (orig && orig.size.width > 0.5 && orig.size.height > 0.5) {
            UIImage *sc = LKTScaleToFitSize(themed, orig.size);
            if (sc) return sc;
        }
        return themed;
    }
    return %orig;
}
%end
%end

// ================= IconServices 图标路径（v1.7.84） =================
// 锁屏通知/灵动岛/实时活动的 App 图标最终由 ISBundleIdentifierIcon 经 IconServices 生成，
// 返回 IFImage。1.7.81 直接 [IFImage alloc] 时 _objc_alloc 崩溃导致 SpringBoard 注销；
// 这里改为 class_createInstance 绕开异常的 +alloc 实现，并只在可取到主题图时替换，
// 任何异常/失败都回退 %orig，不再阻塞系统图标管线。

static CGSize LKTISDescriptorSize(id desc) {
    CGSize sz = CGSizeZero;
    @try {
        SEL s = NSSelectorFromString(@"size");
        if (desc && [desc respondsToSelector:s]) {
            sz = ((CGSize (*)(id, SEL))objc_msgSend)(desc, s);
        }
    } @catch (NSException *e) { (void)e; }
    return sz;
}

static double LKTISDescriptorScale(id desc) {
    double sc = 0;
    @try {
        SEL s = NSSelectorFromString(@"scale");
        if (desc && [desc respondsToSelector:s]) {
            sc = ((double (*)(id, SEL))objc_msgSend)(desc, s);
        }
    } @catch (NSException *e) { (void)e; }
    return sc;
}

static NSString *LKTISIconBundleIdentifier(id icon) {
    if (!icon) return nil;
    @try {
        if ([icon respondsToSelector:@selector(bundleIdentifier)]) {
            id v = ((id (*)(id, SEL))objc_msgSend)(icon, @selector(bundleIdentifier));
            if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) return (NSString *)v;
        }
    } @catch (NSException *e) { (void)e; }
    // 运行时扫描实例变量，找 _bundleIdentifier 之类的 NSString
    @try {
        unsigned int count = 0;
        Ivar *ivars = class_copyIvarList(object_getClass(icon), &count);
        if (ivars) {
            for (unsigned int i = 0; i < count; i++) {
                const char *enc = ivar_getTypeEncoding(ivars[i]);
                if (!enc || enc[0] != '@') continue;
                id v = object_getIvar(icon, ivars[i]);
                if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) {
                    free(ivars);
                    return (NSString *)v;
                }
            }
            free(ivars);
        }
    } @catch (NSException *e) { (void)e; }
    return nil;
}

// 用 class_createInstance 构造 IFImage（避免调用会导致 _objc_alloc 崩溃的 +alloc/+allocWithZone:）
static id LKTISImageFromThemedSafe(UIImage *themed, CGSize size, double scale) {
    if (!themed || !themed.CGImage) return nil;
    UIImage *img = themed;
    if (size.width > 0.5 && size.height > 0.5) {
        UIImage *sc = LKTScaleToFitSize(themed, size);
        if (sc) img = sc;
    }
    @try {
        Class ifCls = NSClassFromString(@"IFImage");
        if (!ifCls) return nil;
        SEL initSel = NSSelectorFromString(@"initWithCGImage:scale:");
        if (![ifCls instancesRespondToSelector:initSel]) return nil;
        double sc = scale > 0.5 ? scale : (img.scale > 0.5 ? img.scale : 3.0);
        id raw = class_createInstance(ifCls, 0);
        if (!raw) return nil;
        id obj = ((id (*)(id, SEL, CGImageRef, double))objc_msgSend)(raw, initSel, img.CGImage, sc);
        return obj;
    } @catch (NSException *e) { (void)e; }
    return nil;
}

static id LKTISThemedIconImage(id iconObj, CGSize size, double scale, id descriptor) {
    UIImage *t = nil;
    @try {
        NSString *bid = LKTISIconBundleIdentifier(iconObj);
        if (bid.length > 0) {
            t = LKTThemedIconForBid(bid);
            if (!t) t = LKTThemedNotificationUIIconForIdentifier(bid);
        }
    } @catch (NSException *e) { (void)e; }
    LKTStat(@"ui.isBundleIcon:", t != nil);
    if (!t) return nil;
    if (size.width < 0.5 && descriptor) {
        size = LKTISDescriptorSize(descriptor);
        scale = LKTISDescriptorScale(descriptor);
    }
    if (size.width < 0.5) size = CGSizeMake(60, 60);
    return LKTISImageFromThemedSafe(t, size, scale);
}

%group ISIconHooks
%hook ISBundleIdentifierIcon
- (id)imageForDescriptor:(id)descriptor {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTISIconTrace(@"imageForDescriptor", self, descriptor);
    NSString *ib = LKTISIconBundleIdentifier(self);
    if (LKTIsExtensionBundleID(ib)) return %orig; // v1.7.137：扩展/分享插件字形保留原生
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        id out = LKTISThemedIconImage(self, CGSizeZero, 0, descriptor);
        if (out) return out;
    }
    return %orig;
}
- (id)prepareImageForDescriptor:(id)descriptor {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTISIconTrace(@"prepareImageForDescriptor", self, descriptor);
    NSString *ib = LKTISIconBundleIdentifier(self);
    if (LKTIsExtensionBundleID(ib)) return %orig;
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        id out = LKTISThemedIconImage(self, CGSizeZero, 0, descriptor);
        if (out) return out;
    }
    return %orig;
}
- (id)imageForSize:(CGSize)size scale:(double)scale {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTISIconTrace(@"imageForSize", self, nil);
    NSString *ib = LKTISIconBundleIdentifier(self);
    if (LKTIsExtensionBundleID(ib)) return %orig;
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        id out = LKTISThemedIconImage(self, size, scale, nil);
        if (out) return out;
    }
    return %orig;
}
%end
%end

// 热重载通知回调（不依赖图标 hook，安全版仍需保留，供设置面板即时生效配色）
static void LKTReloadNotification(CFNotificationCenterRef center, void *observer, CFStringRef name, const void *object, CFDictionaryRef userInfo) {
    @autoreleasepool {
        LKTLoadConfig();
        LKTWriteAppDiag(@"reload");
        if (gProcName && [gProcName isEqualToString:@"SpringBoard"]) {
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                @autoreleasepool { LKTRefreshMirrors(NO); }
            });
        }
    }
}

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
+ (UIColor *)separatorColor                   { return gRemoveSeparators ? [UIColor clearColor] : LKTColor(@"Separator", %orig); }
+ (UIColor *)opaqueSeparatorColor              { return gRemoveSeparators ? [UIColor clearColor] : %orig; }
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

// ================= 设置进程专属 hook =================
%group SettingsIconHooks
%hook PKIconImageCache
- (UIImage *)imageForKey:(id)key {
    // 诊断：记录 hook 确实被调用（哪怕后面因为开关/旁路直接返回），用于区分“hook 没装上”与“方法没被调用”
    gPKEnterCount++;
    LKTStat(@"ui.pkIcon.enter", YES);
    // 先走系统原实现拿到原图，再尝试替换。
    UIImage *orig = %orig;
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        @try {
            NSString *ks = nil;
            ks = [key isKindOfClass:[NSString class]] ? key : [key description];
            // v1.7.120：缓存最终返回图（key + 原图尺寸），滚动/重绘时同一设置行不再重复查索引/解码/缩放。
            NSString *pkCacheKey = [NSString stringWithFormat:@"pk|%@|%.1fx%.1f",
                                    ks ?: @"", orig.size.width, orig.size.height];
            UIImage *pkCached = nil;
            @synchronized([NSValue class]) {
                id v = gPKIconResultCache[pkCacheKey];
                if (v) pkCached = [v isKindOfClass:[UIImage class]] ? (UIImage *)v : nil;
            }
            if (pkCached) return pkCached;
            UIImage *t = nil;
            // 第一步：当 key 是 bundle id 形态时，先按主题 IconBundles 查找（设置子页面/特殊行会用到）。
            if (ks.length > 0 && [ks rangeOfString:@"."].location != NSNotFound) {
                t = LKTIconForBundle(ks);
            }
            // 第二步（核心）：按归一规则（去扩展名 / @ 前截断 / -large 前截断）
            // 在 Bundles/com.apple.preferences-ui-framework 等三个目录里查主题图。
            if (!t) t = LKTThemedSettingsIconForName(ks);
            LKTStat(@"ui.pkIcon:", t != nil);
            LKTNotePKKey(ks, t != nil);
            if (t) {
                // 按系统原图尺寸缩放
                if (orig && orig.size.width > 0.5 && orig.size.height > 0.5) {
                    UIImage *scaled = LKTScaledImageToSize(t, orig.size);
                    if (scaled) t = scaled;
                } else if (t.size.width > 40.5 || t.size.height > 40.5) {
                    // v1.7.119：原图缺失（缓存未命中）时不能把主题素材原尺寸直接返回，
                    // 否则设置/电池列表按 image.size 排版会被撑成巨大行高。按设置行图标 29pt 归一。
                    UIImage *scaled = LKTScaledImageToSize(t, CGSizeMake(29.0, 29.0));
                    if (scaled) t = scaled;
                }
                @synchronized([NSValue class]) {
                    if (!gPKIconResultCache) gPKIconResultCache = [NSMutableDictionary dictionary];
                    if (gPKIconResultCache.count > 1500) [gPKIconResultCache removeAllObjects];
                    gPKIconResultCache[pkCacheKey] = t ?: (id)[NSNull null];
                }
                return t;
            }
            @synchronized([NSValue class]) {
                if (!gPKIconResultCache) gPKIconResultCache = [NSMutableDictionary dictionary];
                if (gPKIconResultCache.count > 1500) [gPKIconResultCache removeAllObjects];
                gPKIconResultCache[pkCacheKey] = [NSNull null];
            }
        } @catch (NSException *e) { (void)e; }
    }
    return orig;
}
%end
%end

%group TableCellHooks
%hook PSTableCell
- (void)setIcon:(UIImage *)icon {
    gTCEnterCount++;
    LKTStat(@"ui.tableCell.enter", YES);
    if (!icon) { gTCNilCount++; LKTStat(@"ui.tableCell.nil", YES); }
    if (!icon || !gEnabled || tLKTLoading || gPanelBypass) { %orig(icon); return; }
    @try {
        NSString *txt = nil;
        txt = [(id)self text];
        // 个别系统版本 setIcon: 早于 label 文本赋值，兜底从 specifier.name 取行标题
        if (![txt isKindOfClass:[NSString class]] || txt.length == 0) {
            @try {
                id spec = [(NSObject *)self valueForKey:@"specifier"];
                if (spec) {
                    id nm = nil;
                    if ([spec respondsToSelector:NSSelectorFromString(@"name")]) {
                        nm = [spec valueForKey:@"name"];
                    }
                    if ([nm isKindOfClass:[NSString class]] && ((NSString *)nm).length > 0) txt = nm;
                }
            } @catch (NSException *e) { (void)e; }
        }
        if ([txt isKindOfClass:[NSString class]] && txt.length > 0) {
            if (!gSetIconTitleCache) gSetIconTitleCache = [NSMutableDictionary dictionary];
            // v1.7.119：原图尺寸异常巨大（>64pt，正常设置行图标 29pt/40pt）时按 29pt 归一，
            // 防止上游某个出口把主题素材原尺寸传给 cell 后整行被撑高、标题被挤到图标下方。
            CGSize wantSize = icon.size;
            if (wantSize.width > 64.5 || wantSize.height > 64.5) wantSize = CGSizeMake(29.0, 29.0);
            NSString *ck = [NSString stringWithFormat:@"%@|%.1fx%.1f", txt, wantSize.width, wantSize.height];
            UIImage *cached = nil;
            @synchronized(gSetIconTitleCache) { cached = gSetIconTitleCache[ck]; }
            if (cached) {
                LKTStat(@"ui.tableCellIcon:", YES);
                LKTNoteSetTitle(txt, YES);
                %orig(cached);
                return;
            }
            UIImage *t = LKTThemedSettingsIconForName(txt);
            LKTStat(@"ui.tableCellIcon:", t != nil);
            LKTNoteSetTitle(txt, t != nil);
            if (t) {
                UIImage *scaled = LKTScaledImageToSize(t, wantSize);
                if (scaled) {
                    @synchronized(gSetIconTitleCache) { gSetIconTitleCache[ck] = scaled; }
                    LKTKeepImage([NSString stringWithFormat:@"seticon|%@", txt], scaled);
                    %orig(scaled);
                    return;
                }
            }
        } else {
            gTCNoTextCount++;
            LKTStat(@"ui.tableCell.noText", YES);
        }
    } @catch (NSException *e) { (void)e; }
    %orig(icon);
}
%end
%end

// ================= 额外系统 UI 控件皮肤 =================
// 除了 UIImage/NSBundle/CoreUI 外还单独处理开关、滑块、分享面板图标：
//   UISwitchModernVisualElement -_effectiveThumbImage        -> UISwitchKnob
//   UISlider +_modernThumbImageWithTraitCollection:tintColor: -> UISliderKnob
//   UIActivity / SUIHostActivityProxy -_activityImage        -> UIActivity<Type>
@interface UISwitchModernVisualElement : NSObject
- (UIImage *)_effectiveThumbImage;
@end
@interface UISlider (LKTPrivate)
+ (UIImage *)_modernThumbImageWithTraitCollection:(id)trait tintColor:(id)color;
@end
@interface UIActivity (LKTPrivate)
- (UIImage *)_activityImage;
- (UIImage *)_activitySettingsImage;
@end
@interface _UIActivityBundleImageConfiguration : NSObject
- (UIImage *)fetchedImage;
@end

// v1.7.113：iOS 16 分享面板 App 行（照片/文件分享面板顶部微信、WorkBuddy 等图标）
// 由 ShareSheet 的 _UIActivityBundleHelper 生成。
@interface _UIActivityBundleHelper : NSObject
- (UIImage *)imageForApplicationIconFormat:(NSInteger)format activityCategory:(NSInteger)category;
@end

@interface SUIHostActivityProxy : NSObject
- (UIImage *)_activityImage;
- (UIImage *)_activitySettingsImage;
@end

static NSString *LKTActivityTypeOf(id activity) {
    if (!activity) return nil;
    for (NSString *k in @[@"activityType", @"activityIdentifier", @"bundleIdentifier", @"type", @"identifier"]) {
        @try {
            id v = [activity valueForKey:k];
            if ([v isKindOfClass:[NSString class]] && ((NSString *)v).length > 0) return (NSString *)v;
        } @catch (NSException *e) { (void)e; }
    }
    return nil;
}

// v1.7.145：识别无宿主 App 图标的内置动作（隔空投送/拷贝/打印/存储等）。
// 1.7.145 初版把 Message/Mail 也当内置动作拦掉，导致顶部应用行的“信息/邮件”不再显示主题图标；
// v1.7.146 收窄：Message/Mail 属于系统 App 分享目标，允许按 App 图标解析；
// 只拦 AirDrop 等纯系统动作，且 / 禁止 com.apple.UIKit.activity.* 标识参与前缀回退。
static BOOL LKTIsBuiltinActivityType(NSString *ty) {
    if (![ty isKindOfClass:[NSString class]] || ty.length == 0) return NO;
    NSString *low = ty.lowercaseString;
    NSRange r = [low rangeOfString:@"uikit.activity."];
    if (r.location != NSNotFound) {
        NSString *suffix = [low substringFromIndex:NSMaxRange(r)];
        // 系统 App 分享目标：信息 / 邮件（继续走 App 图标解析）
        if ([suffix isEqualToString:@"message"] || [suffix isEqualToString:@"mail"]) return NO;
        return YES;
    }
    if ([low hasPrefix:@"com.apple."] && [low rangeOfString:@"activity"].location != NSNotFound) return YES;
    return NO;
}

static BOOL LKTIsBuiltinSystemActivity(id activity) {
    if (!activity || activity == (id)[NSNull null]) return NO;
    @try {
        NSString *ty = LKTActivityTypeOf(activity);
        if (LKTIsBuiltinActivityType(ty)) return YES;
    } @catch (NSException *e) { (void)e; }
    NSString *cn = NSStringFromClass([activity class]);
    if (![cn isKindOfClass:[NSString class]] || cn.length == 0) return NO;
    // 第三方分享扩展 / 宿主代理属于应用行，允许替换主题 App 图标
    if ([cn rangeOfString:@"Extension"].location != NSNotFound ||
        [cn rangeOfString:@"Proxy"].location != NSNotFound ||
        [cn rangeOfString:@"HostApplication"].location != NSNotFound ||
        [cn rangeOfString:@"BundleHelper"].location != NSNotFound) return NO;
    if ([cn rangeOfString:@"AirDrop" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    // 纯系统动作（没有宿主 App 图标）：保持原生单色符号
    static NSSet<NSString *> *sysActions = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sysActions = [NSSet setWithArray:@[
            @"UICopyToPasteboardActivity", @"UIPrintActivity", @"UISaveToCameraRollActivity",
            @"SFSaveToFilesActivity", @"DCMarkupActivity", @"UIOpenInIBooksActivity",
            @"UIAddToReadingListActivity", @"UIShortcutActivity", @"UIAssignToContactActivity",
            @"UIBoxInviteActivity", @"_UICloudSharingActivity", @"UISharePlayActivity",
            @"_UIPlaceholderActivity", @"_UIUserDefaultsActivity", @"_UIDICActionActivity",
            @"SFSaveToFilesActivity", @"SFOpenWithAppUIActivity", @"SFAddBookmarkActivity",
            @"SFDownloadCurrentPageActivity", @"SFFindOnPageUIActivity", @"SHQuickNoteActivity"
        ]];
    });
    if ([sysActions containsObject:cn]) return YES;
    // v1.7.150：不再按 PU/PX 类名前缀整体拦截（相册/照片分享面板顶部应用行会误伤）
    return NO;
}

// 资源名模糊兜底：在全局 UIImages 索引里找包含 token 的键（如 airdrop → UIActivityAirDrop）
static NSString *LKTUIFindGlobalKeyContaining(NSString *token) {
    if (token.length < 4 || gUIGlobalIndex.count == 0) return nil;
    NSString *needle = token.lowercaseString;
    NSString *bestKey = nil;
    NSString *bestPath = nil;
    for (NSString *k in gUIGlobalIndex) {
        if ([k rangeOfString:needle].location == NSNotFound) continue;
        if (!bestKey || k.length < bestKey.length) { bestKey = k; bestPath = gUIGlobalIndex[k]; }
    }
    return bestPath;
}

static UIImage *LKTThemedActivityImage(id activity) {
    if (!activity) return nil;
    // v1.7.145：隔空投送等系统内置动作保持原生符号，禁止从主题 UIImages 模糊兜底
    if (LKTIsBuiltinSystemActivity(activity)) return nil;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSMutableArray<NSString *> *tokens = [NSMutableArray array];
    void (^addName)(NSString *) = ^(NSString *n) {
        if ([n isKindOfClass:[NSString class]] && n.length > 0 && ![names containsObject:n]) [names addObject:n];
    };
    void (^handleType)(NSString *) = ^(NSString *type) {
        if (![type isKindOfClass:[NSString class]] || type.length == 0) return;
        NSString *last = [type componentsSeparatedByString:@"."].lastObject;
        if (last.length) {
            addName([@"UIActivity" stringByAppendingString:last]);
            addName(last);
            [tokens addObject:last];
        }
        addName(type);
    };
    @try {
        handleType(LKTActivityTypeOf(activity));
        NSString *cn = NSStringFromClass([activity class]);
        if (cn.length) {
            addName(cn);
            if ([cn hasPrefix:@"UI"] && [cn hasSuffix:@"Activity"] && cn.length > 12) {
                NSString *mid = [cn substringWithRange:NSMakeRange(2, cn.length - 10)];
                addName([@"UIActivity" stringByAppendingString:mid]);
                addName(mid);
                [tokens addObject:mid];
            }
            if ([cn hasSuffix:@"Activity"] && cn.length > 8) {
                NSString *mid = [cn substringToIndex:cn.length - 8];
                addName([@"UIActivity" stringByAppendingString:mid]);
                [tokens addObject:mid];
            }
            // SUIHostActivityProxy / 其他代理类：类型名以类名体现
            if ([cn rangeOfString:@"Proxy"].location != NSNotFound) {
                for (NSString *k in @[@"activity", @"_activity", @"activityProxy", @"_activityProxy"]) {
                    @try {
                        id inner = [activity valueForKey:k];
                        if (inner && inner != activity) handleType(LKTActivityTypeOf(inner));
                        if (inner && ![inner isKindOfClass:[NSString class]]) {
                            NSString *icn = NSStringFromClass([inner class]);
                            if (icn.length) {
                                addName(icn);
                                addName([@"UIActivity" stringByAppendingString:icn]);
                            }
                        }
                    } @catch (NSException *e) { (void)e; }
                }
            }
        }
    } @catch (NSException *e) { (void)e; }
    for (NSString *n in names) {
        if (n.length == 0) continue;
        UIImage *img = LKTImageNamed(n);
        if (img) return img;
    }
    // 模糊兜底：AirDrop → 全局索引里包含 airdrop 的图
    for (NSString *tk in tokens) {
        if (tk.length < 4) continue;
        NSString *low = tk.lowercaseString;
        if ([low isEqualToString:@"airdrop"] || [low isEqualToString:@"message"] || [low isEqualToString:@"mail"] ||
            [low isEqualToString:@"copy"] || [low isEqualToString:@"print"] || [low isEqualToString:@"save"]) {
            NSString *path = LKTUIFindGlobalKeyContaining(low);
            if (path) {
                UIImage *img = LKTLoadImageAtPath(path, NO);
                if (img) return img;
            }
        }
    }
    // 分享面板动作行（拷贝/存储到文件/第三方扩展动作）只匹配主题里的 UIActivity* 动作图标素材。
    // 没命中就返回 nil 交给系统原生图标；绝不能回退到 App 图标——主题 App 图标是整块浅底+图形，
    // 按系统模板方式着色会变成整块纯黑圆角方块（所有第三方分享动作都糊成黑块）。
    return nil;
}

%group EditControlHooks
// v1.7.54：UITableViewCellEditControl（Filza/文件等列表编辑模式的多选圆圈勾）内部会通过
// UIImageAsset 合成多层 SF Symbol（如 checkmark.circle.fill）。该合成管线会重新进入我们 hook
// 的 _UIAssetManager / CUINamedImage / CUIThemeRendition，若其中某一层被替换成主题普通位图，
// 系统后续把普通 UIImage 当符号图层使用，触发未识别选择器 NSInvalidArgumentException（SIGABRT）。
// 这里在编辑控件刷新图片期间整体放行系统原图，不参与主题替换。
%hook UITableViewCellEditControl
- (void)_updateImageView {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    %orig;
}
- (void)setSelected:(BOOL)selected {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    %orig;
}
%end
%end

%group ExtraUIKitHooks
%hook UISwitchModernVisualElement
- (UIImage *)_effectiveThumbImage {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        UIImage *t = LKTImageNamed(@"UISwitchKnob");
        LKTStat(@"ui.switchKnob:", t != nil);
        if (t) {
            if (gLightProcess) {
                UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
                return LKTFinishLight(nil, t, orig);
            }
            UIImage *orig = %orig; return LKTTemplateAwareResult(t, orig);
        }
    }
    return %orig;
}
%end
%hook UISlider
+ (UIImage *)_modernThumbImageWithTraitCollection:(id)trait tintColor:(id)color {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        UIImage *t = LKTImageNamed(@"UISliderKnob");
        LKTStat(@"ui.sliderKnob:", t != nil);
        if (t) {
            if (gLightProcess) {
                UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
                return LKTFinishLight(nil, t, orig);
            }
            UIImage *orig = %orig; return LKTTemplateAwareResult(t, orig);
        }
    }
    return %orig;
}
%end
%end // ExtraUIKitHooks

// v1.7.97：把 UIActivity hook 从 ExtraUIKitHooks 独立出来。
// 之前它和 UISwitchModernVisualElement/UISlider 同组，安装条件是 UISwitchModernVisualElement
// 类存在；iOS 16 分享场景里该类不存在，导致整组（含 UIActivity 分享图标 hook）从未安装，
// 分享面板顶部应用行全部显示原生图标。拆组后只依赖 UIActivity（UIKit 常驻类），ctor 即可安装。
static void LKTInstallShareHooksAllProcess(void);

%group ShareActivityHooks
%hook UIActivity
// v1.7.49：iOS 分享面板顶部“应用行”通过 +[UIActivity _activityImageForApplication:bundleID]
// 取目标 App 图标（微信/TrollStore/Filza 等）。之前没 hook 这个方法，分享面板里全是原生图标。
+ (UIImage *)_activityImageForApplication:(NSString *)bundleIdentifier {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTShareIconCallTrace(@"activityAppRow", 0, bundleIdentifier);
    LKTHookTagGuard _tagGuard("activityAppRow", 0);
    if (!gShareHelperHooksInited || !gShareBundleHelperHooksInited || !gShareCfgHooksInited || !gShareUIHooksInited) LKTInstallShareHooksAllProcess();
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        UIImage *t = LKTThemedAppRowIconForIdentifier(bundleIdentifier);
        LKTStat(@"ui.activityAppIcon:", t != nil);
        if (t) {
            if (gLightProcess) {
                UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
                if (orig && orig.size.width > 0 && orig.size.height > 0 &&
                    (fabs(t.size.width - orig.size.width) > 0.5 || fabs(t.size.height - orig.size.height) > 0.5))
                    return LKTScaleToFitSize(t, orig.size);
                return t;
            }
            UIImage *orig = %orig;
            if (orig && orig.size.width > 0 && orig.size.height > 0 &&
                (fabs(t.size.width - orig.size.width) > 0.5 || fabs(t.size.height - orig.size.height) > 0.5))
                return LKTScaleToFitSize(t, orig.size);
            return t;
        }
    }
    return %orig;
}
// v1.7.148：旧系统（iOS 17/18）顶部应用行实际走
// +[UIActivity _activityImageForApplicationBundleIdentifier:]（单参、无 userInterfaceStyle）。
// 1.7.49 只 hook 了更老的 +_activityImageForApplication:bundleID，1.7.144 只补了带 style 的新签名，
// 导致 iOS 17/18 上微信/QQ等分享目标仍显示原生图标。这里补齐单参旧签名。
+ (UIImage *)_activityImageForApplicationBundleIdentifier:(NSString *)bundleIdentifier {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTShareIconCallTrace(@"activityAppRow17", 0, bundleIdentifier);
    LKTHookTagGuard _tagGuard("activityAppRow17", 0);
    if (gEnabled && !tLKTLoading && !gPanelBypass &&
        [bundleIdentifier isKindOfClass:[NSString class]] && [(NSString *)bundleIdentifier length]) {
        UIImage *t = nil;
        @try { t = LKTThemedAppRowIconForIdentifier((NSString *)bundleIdentifier); } @catch (NSException *e) { t = nil; }
        if (t) {
            UIImage *orig = nil;
            @try { orig = %orig(bundleIdentifier); } @catch (NSException *e) { orig = nil; }
            if (orig && orig.size.width > 0.5 && orig.size.height > 0.5)
                t = LKTScaleToFitSize(t, orig.size) ?: t;
            LKTShareTraceOnce([NSString stringWithFormat:@"ARCls17|%@", bundleIdentifier],
                [NSString stringWithFormat:@"%@ SFUI appRowCls17 id=%@ ext=%d sz=%.0fx%.0f orig=%@ proc=%@",
                 LKTShareTraceTS(), bundleIdentifier, LKTIsExtensionBundleID(bundleIdentifier) ? 1 : 0,
                 t.size.width, t.size.height,
                 orig ? [NSString stringWithFormat:@"%.0fx%.0f", orig.size.width, orig.size.height] : @"nil",
                 gProcName ?: @"-"]);
            return t;
        } else if (gShareTraceEnabled) {
            LKTShareTraceOnce([NSString stringWithFormat:@"ARCls17M|%@", bundleIdentifier],
                [NSString stringWithFormat:@"%@ SFUI appRowCls17Miss id=%@ ext=%d proc=%@",
                 LKTShareTraceTS(), bundleIdentifier, LKTIsExtensionBundleID(bundleIdentifier) ? 1 : 0, gProcName ?: @"-"]);
        }
    }
    return %orig;
}
+ (UIImage *)_activitySettingsImageForApplicationBundleIdentifier:(NSString *)bundleIdentifier {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (gEnabled && !tLKTLoading && !gPanelBypass &&
        [bundleIdentifier isKindOfClass:[NSString class]] && [(NSString *)bundleIdentifier length]) {
        UIImage *t = nil;
        @try { t = LKTThemedAppRowIconForIdentifier((NSString *)bundleIdentifier); } @catch (NSException *e) { t = nil; }
        if (t) {
            UIImage *orig = nil;
            @try { orig = %orig(bundleIdentifier); } @catch (NSException *e) { orig = nil; }
            if (orig && orig.size.width > 0.5 && orig.size.height > 0.5)
                t = LKTScaleToFitSize(t, orig.size) ?: t;
            return t;
        }
    }
    return %orig;
}
// v1.7.144：iOS 26 顶部应用行（分享扩展）实际走
// +[UIActivity _activityImageForApplicationBundleIdentifier:userInterfaceStyle:]（_activityImage 内部调用）。
// 之前只 hook 了旧版 +_activityImageForApplication:bundleID 和 _UIActivityBundleHelper，
// 相册分享面板那排 Gmail/千问/QQ邮箱/抖音/支付宝 仍然拿到原生 App 图标。这里直接返回主题图标并记录埋点。
+ (UIImage *)_activityImageForApplicationBundleIdentifier:(NSString *)bundleIdentifier userInterfaceStyle:(long long)style {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTShareIconCallTrace(@"activityAppRow2", (int)style, bundleIdentifier);
    LKTHookTagGuard _tagGuard("activityAppRow2", (int)style);
    if (gEnabled && !tLKTLoading && !gPanelBypass &&
        [bundleIdentifier isKindOfClass:[NSString class]] && [(NSString *)bundleIdentifier length]) {
        UIImage *t = nil;
        @try { t = LKTThemedAppRowIconForIdentifier((NSString *)bundleIdentifier); } @catch (NSException *e) { t = nil; }
        if (t) {
            UIImage *orig = nil;
            @try { orig = %orig(bundleIdentifier, style); } @catch (NSException *e) { orig = nil; }
            if (orig && orig.size.width > 0.5 && orig.size.height > 0.5)
                t = LKTScaleToFitSize(t, orig.size) ?: t;
            LKTShareTraceOnce([NSString stringWithFormat:@"ARCls|%@", bundleIdentifier],
                [NSString stringWithFormat:@"%@ SFUI appRowCls id=%@ ext=%d sz=%.0fx%.0f orig=%@ proc=%@",
                 LKTShareTraceTS(), bundleIdentifier, LKTIsExtensionBundleID(bundleIdentifier) ? 1 : 0,
                 t.size.width, t.size.height,
                 orig ? [NSString stringWithFormat:@"%.0fx%.0f", orig.size.width, orig.size.height] : @"nil",
                 gProcName ?: @"-"]);
            return t;
        } else if (gShareTraceEnabled) {
            LKTShareTraceOnce([NSString stringWithFormat:@"ARClsM|%@", bundleIdentifier],
                [NSString stringWithFormat:@"%@ SFUI appRowClsMiss id=%@ ext=%d proc=%@",
                 LKTShareTraceTS(), bundleIdentifier, LKTIsExtensionBundleID(bundleIdentifier) ? 1 : 0, gProcName ?: @"-"]);
        }
    }
    return %orig;
}
+ (UIImage *)_activitySettingsImageForApplicationBundleIdentifier:(NSString *)bundleIdentifier userInterfaceStyle:(long long)style {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (gEnabled && !tLKTLoading && !gPanelBypass &&
        [bundleIdentifier isKindOfClass:[NSString class]] && [(NSString *)bundleIdentifier length]) {
        UIImage *t = nil;
        @try { t = LKTThemedAppRowIconForIdentifier((NSString *)bundleIdentifier); } @catch (NSException *e) { t = nil; }
        if (t) {
            UIImage *orig = nil;
            @try { orig = %orig(bundleIdentifier, style); } @catch (NSException *e) { orig = nil; }
            if (orig && orig.size.width > 0.5 && orig.size.height > 0.5)
                t = LKTScaleToFitSize(t, orig.size) ?: t;
            return t;
        }
    }
    return %orig;
}
// v1.7.149：旧系统（iOS 17/18）分享面板应用行可能直接调用公开 -[UIActivity activityImage]，
// 之前只 hook 了私有 _activityImage，导致应用行取图绕过主题替换仍显示原生图标。
// category!=0（顶部应用行）返回主题 App 图标，category==0（底部动作行）保持原生单色字形。
- (UIImage *)activityImage {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTShareIconCallTrace(@"activityImagePub", -1, nil);
    LKTHookTagGuard _tagGuard("activityImagePub", -1);
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        NSInteger _cat = LKTActivityCategoryOf(self);
        if (LKTIsBuiltinSystemActivity(self)) return %orig;
        UIImage *t = nil;
        @try { t = LKTThemedActivityImage(self); } @catch (NSException *e) { t = nil; }
        if (!t && _cat != 0) {
            @try { t = LKTThemedAppRowIconForActivity(self); } @catch (NSException *e) { t = nil; }
        }
        if (t) {
            UIImage *orig = nil;
            @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
            if (orig && orig.size.width > 0.5 && orig.size.height > 0.5)
                t = LKTScaleToFitSize(t, orig.size) ?: t;
            LKTShareTraceOnce([NSString stringWithFormat:@"ARPub|%@", NSStringFromClass([self class])],
                [NSString stringWithFormat:@"%@ SFUI appRowPub cls=%@ sz=%.0fx%.0f proc=%@",
                 LKTShareTraceTS(), NSStringFromClass([self class]), t.size.width, t.size.height, gProcName ?: @"-"]);
            return t;
        }
    }
    return %orig;
}
- (UIImage *)_activityImage {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTShareIconCallTrace(@"activityImage", -1, nil);
    LKTHookTagGuard _tagGuard("activityImage", -1);
    if (!gShareHelperHooksInited || !gShareBundleHelperHooksInited || !gShareCfgHooksInited || !gShareUIHooksInited) LKTInstallShareHooksAllProcess();
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        if (LKTIsBuiltinSystemActivity(self)) {
            // v1.7.145：隔空投送等系统内置动作保持原生符号
            return %orig;
        }
        NSInteger _cat = LKTActivityCategoryOf(self);
        // v1.7.150：恢复 1.7.123 的 UIImages 主题素材匹配为主（顶部应用行在这些素材里），
        // 未命中且是顶部应用行时再按 App 图标解析；动作行绝不回退 App 图标，避免模板染色方块。
        UIImage *t = nil;
        @try { t = LKTThemedActivityImage(self); } @catch (NSException *e) { t = nil; }
        if (!t && _cat != 0) {
            @try { t = LKTThemedAppRowIconForActivity(self); } @catch (NSException *e) { t = nil; }
        }
        LKTStat(@"ui.activityIcon:", t != nil);
        if (t) {
            if (gLightProcess) {
                UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
                return LKTFinishLight(nil, t, orig);
            }
            UIImage *orig = %orig; return LKTTemplateAwareResult(t, orig);
        }
    }
    if (LKTActivityCategoryOf(self) != 0) return %orig;
    LKTActionIconPathGuard _actGuard; // 动作行：%orig 内部取 App 图标时放行原生，供系统提取单色字形
    return %orig;
}
- (UIImage *)_actionImage {
    // v1.7.139：动作行单色字形入口（SFUIActivityImageProvider 会调用）。
    // 全程放行原生，禁止内部 App 图标查找命中主题整块图标（否则被模板染成纯黑/纯白方块）。
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTShareIconCallTrace(@"actionImage", -1, nil);
    LKTHookTagGuard _tagGuard("actionImage", -1);
    LKTActionIconPathGuard _actGuard;
    return %orig;
}
- (UIImage *)_activitySettingsImage {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTShareIconCallTrace(@"activitySettingsImage", -1, nil);
    LKTHookTagGuard _tagGuard("activitySettingsImage", -1);
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        if (LKTIsBuiltinSystemActivity(self)) return %orig;
        NSInteger _cat = LKTActivityCategoryOf(self);
        UIImage *t = nil;
        @try { t = LKTThemedActivityImage(self); } @catch (NSException *e) { t = nil; }
        if (!t && _cat != 0) {
            @try { t = LKTThemedAppRowIconForActivity(self); } @catch (NSException *e) { t = nil; }
        }
        LKTStat(@"ui.activitySettingsIcon:", t != nil);
        if (t) {
            if (gLightProcess) {
                UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
                return LKTFinishLight(nil, t, orig);
            }
            UIImage *orig = %orig; return LKTTemplateAwareResult(t, orig);
        }
    }
    if (LKTActivityCategoryOf(self) != 0) return %orig;
    LKTActionIconPathGuard _actGuard;
    return %orig;
}
%end
%end

%group ShareUIActivityConfigHooks
%hook _UIActivityBundleImageConfiguration
- (UIImage *)fetchedImage {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTShareIconCallTrace(@"fetchedImage", -1, nil);
    LKTHookTagGuard _tagGuard("fetchedImage", -1);
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        // v1.7.150：隔空投送等系统内置活动保持原生符号
        if (LKTIsBuiltinSystemActivity(self)) return %orig;
        // v1.7.149：_UIActivityBundleImageConfiguration -fetchedImage 取图逻辑。
        // 不按 activityCategory 判定（旧系统扩展配置可能报 0，顶部应用行会被误当动作行放掉），
        // 而是：1) 用 imageName + bundleIdentifier 查主题 UIImages 素材；
        //        2) 用 bundlePath / bundleIdentifier 回退宿主 App 主题图标（分享扩展→宿主 App）；
        //        3) 再尝试主题活动字形；都不命中返回原生。
        NSString *bp = nil, *imageName = nil, *bid = nil;
        @try {
            id v = [self valueForKey:@"bundlePath"];
            if ([v isKindOfClass:[NSString class]]) bp = (NSString *)v;
            id n = [self valueForKey:@"imageName"];
            if ([n isKindOfClass:[NSString class]]) imageName = (NSString *)n;
        } @catch (NSException *e) { (void)e; }
        if (bp.length) {
            @try { bid = [NSBundle bundleWithPath:bp].bundleIdentifier; } @catch (NSException *e) { bid = nil; }
            if (!bid.length) bid = LKTBundleIDForFilesystemPath(bp);
        }
        UIImage *t = nil;
        // v1.7.150：恢复 1.7.123 的全局主题 UI 素材名匹配（主题 UIImages 常与具体 bundle 无关，
        // 1.7.149 只按 bundle UI 索引查导致顶部应用行全部落空）
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        void (^addName)(NSString *) = ^(NSString *n) {
            if ([n isKindOfClass:[NSString class]] && n.length > 0 && ![names containsObject:n]) [names addObject:n];
        };
        for (NSString *k in @[@"activityType", @"activityIdentifier", @"bundleIdentifier", @"type", @"identifier", @"imageName", @"name"]) {
            id v = nil;
            @try { v = [self valueForKey:k]; } @catch (NSException *e) { (void)e; }
            if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] > 0) {
                NSString *sv = (NSString *)v;
                addName(sv);
                NSString *last = [sv componentsSeparatedByString:@"."].lastObject;
                if (last.length > 0) {
                    addName(last);
                    addName([@"UIActivity" stringByAppendingString:last]);
                }
            }
        }
        if (imageName.length) {
            addName(imageName);
            NSString *last = [imageName componentsSeparatedByString:@"."].lastObject;
            if (last.length) {
                addName(last);
                addName([@"UIActivity" stringByAppendingString:last]);
            }
        }
        for (NSString *n in names) {
            UIImage *img = nil;
            @try { img = LKTImageNamed(n); } @catch (NSException *e) { img = nil; }
            if (img) { t = img; break; }
        }
        if (!t && imageName.length) {
            NSString *up = nil;
            @try {
                if (bid.length) up = LKTUIPathForNameInBundle(imageName, bid);
                if (!up.length) up = LKTUIPathForNameInBundle(imageName, nil);
            } @catch (NSException *e) { up = nil; }
            if (up.length) {
                @try { t = LKTLoadImageAtPath(up, NO); } @catch (NSException *e) { t = nil; }
            }
        }
        if (!t && bp.length) {
            @try { t = LKTThemedAppRowIconForBundlePath(bp); } @catch (NSException *e) { t = nil; }
        }
        if (!t && bid.length) {
            @try { t = LKTThemedAppRowIconForIdentifier(bid); } @catch (NSException *e) { t = nil; }
        }
        if (!t) {
            @try { t = LKTThemedActivityImage(self); } @catch (NSException *e) { t = nil; }
        }
        if (t) {
            LKTStat(@"ui.activityFetched:", YES);
            LKTShareTraceOnce([NSString stringWithFormat:@"ARCfg|%@|%@", NSStringFromClass([self class]), imageName ?: @"-"],
                [NSString stringWithFormat:@"%@ SFUI appRowCfg cls=%@ name=%@ bid=%@ sz=%.0fx%.0f proc=%@",
                 LKTShareTraceTS(), NSStringFromClass([self class]), imageName ?: @"-", bid ?: @"-",
                 t.size.width, t.size.height, gProcName ?: @"-"]);
            UIImage *orig = nil;
            @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
            if (orig && orig.size.width > 0.5 && orig.size.height > 0.5)
                return LKTScaleToFitSize(t, orig.size) ?: t;
            return t;
        }
    }
    return %orig;
}
%end
%end

%group ShareUIHooks
%hook SUIHostActivityProxy
- (UIImage *)_activityImage {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTShareIconCallTrace(@"shareActivityImage", -1, nil);
    LKTHookTagGuard _tagGuard("shareActivityImage", -1);
    NSInteger _cat = LKTActivityCategoryOf(self);
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        if (LKTIsBuiltinSystemActivity(self)) return %orig;
        // v1.7.150：恢复 1.7.123 以主题 UIImages 素材为主，未命中且为应用行再查 App 图标
        UIImage *t = nil;
        @try { t = LKTThemedActivityImage(self); } @catch (NSException *e) { t = nil; }
        if (!t && _cat != 0) {
            @try { t = LKTThemedAppRowIconForActivity(self); } @catch (NSException *e) { t = nil; }
        }
        LKTStat(@"ui.shareActivityIcon:", t != nil);
        if (t) {
            if (_cat != 0) {
                LKTShareTraceOnce([NSString stringWithFormat:@"ARProxy|%@", NSStringFromClass([self class])],
                    [NSString stringWithFormat:@"%@ SFUI appRowProxy cls=%@ sz=%.0fx%.0f proc=%@",
                     LKTShareTraceTS(), NSStringFromClass([self class]), t.size.width, t.size.height, gProcName ?: @"-"]);
                UIImage *orig = nil;
                @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
                if (orig && orig.size.width > 0.5 && orig.size.height > 0.5)
                    return LKTScaleToFitSize(t, orig.size) ?: t;
                return t;
            }
            if (gLightProcess) {
                UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
                return LKTFinishLight(nil, t, orig);
            }
            UIImage *orig = %orig; return LKTTemplateAwareResult(t, orig);
        }
    }
    if (_cat != 0) return %orig;
    LKTActionIconPathGuard _actGuard;
    return %orig;
}
- (UIImage *)_activitySettingsImage {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTShareIconCallTrace(@"shareActivitySettingsImage", -1, nil);
    LKTHookTagGuard _tagGuard("shareActivitySettingsImage", -1);
    NSInteger _cat = LKTActivityCategoryOf(self);
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        if (LKTIsBuiltinSystemActivity(self)) return %orig;
        // v1.7.150：恢复 1.7.123 以主题 UIImages 素材为主，未命中且为应用行再查 App 图标
        UIImage *t = nil;
        @try { t = LKTThemedActivityImage(self); } @catch (NSException *e) { t = nil; }
        if (!t && _cat != 0) {
            @try { t = LKTThemedAppRowIconForActivity(self); } @catch (NSException *e) { t = nil; }
        }
        LKTStat(@"ui.shareActivitySettingsIcon:", t != nil);
        if (t) {
            if (_cat != 0) {
                UIImage *orig = nil;
                @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
                if (orig && orig.size.width > 0.5 && orig.size.height > 0.5)
                    return LKTScaleToFitSize(t, orig.size) ?: t;
                return t;
            }
            if (gLightProcess) {
                UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
                return LKTFinishLight(nil, t, orig);
            }
            UIImage *orig = %orig; return LKTTemplateAwareResult(t, orig);
        }
    }
    if (_cat != 0) return %orig;
    LKTActionIconPathGuard _actGuard;
    return %orig;
}
%end
%end

%group ShareBundleHelperHooks
// v1.7.133：真正取动作图标（第三方扩展行）的入口是
// `_UIActivityBundleHelper -imageForApplicationIconFormat:activityCategory:`，format=10 表示
// 该图会被系统当作模板单色字形（浅色染黑、深色染白）。1.7.123 只是「不 hook 它」，
// 但它的原生实现内部会取 App 图标，仍会经过我们其它 App 图标 hook，被换成整块主题方块 →
// 系统把整块当字形染色，形成浅色黑块/深色白块。这里不改返回值，只在 %orig 期间用
// LKTReentryGuard 让所有嵌套 hook 放行原生，系统就能从原生 App 图标提取出正确的单色字形。
%hook _UIActivityBundleHelper
- (UIImage *)imageForApplicationIconFormat:(NSInteger)format activityCategory:(NSInteger)category {
    if (tLKTInHook) return %orig(format, category);
    LKTShareIconCallTrace(@"bundleHelper", format, nil);
    LKTHookTagGuard _tagGuard("bundleHelper", format);
    LKTStat(@"ui.bundleHelperCall:", YES);
    LKTStat([NSString stringWithFormat:@"ui.bhFmt%ld:", (long)format], YES);
    // v1.7.143：category=1 是顶部应用行（原色 App 图标），返回主题 App 图标；
    // category=0 是动作行（format=10 会被系统当模板字形染色），整段放行原生。
    if (gEnabled && !tLKTLoading && !gPanelBypass && category == 1) {
        UIImage *t = nil;
        @try { t = LKTThemedAppRowIconForBundleHelper(self); } @catch (NSException *e) { t = nil; }
        if (t) {
            LKTReentryGuard _lktGuard;
            LKTNoProbeGuard _lktNoProbe;
            UIImage *orig = nil;
            @try { orig = %orig(format, category); } @catch (NSException *e) { orig = nil; }
            if (orig && orig.size.width > 0.5 && orig.size.height > 0.5)
                t = LKTScaleToFitSize(t, orig.size) ?: t;
            LKTShareTraceOnce([NSString stringWithFormat:@"ARBH|%@|%ld", NSStringFromClass([self class]), (long)format],
                [NSString stringWithFormat:@"%@ SFUI appRowHelper cls=%@ fmt=%ld sz=%.0fx%.0f proc=%@",
                 LKTShareTraceTS(), NSStringFromClass([self class]), (long)format, t.size.width, t.size.height, gProcName ?: @"-"]);
            return t;
        }
    }
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    return %orig(format, category);
}
// v1.7.139：iOS 26.1 起方法签名增加 contentSizeCategory/userInterfaceStyle 两个参数
- (UIImage *)imageForApplicationIconFormat:(NSInteger)format activityCategory:(NSInteger)category contentSizeCategory:(id)sizeCategory userInterfaceStyle:(NSInteger)style {
    if (tLKTInHook) return %orig(format, category, sizeCategory, style);
    LKTShareIconCallTrace(@"bundleHelper4", format, nil);
    LKTHookTagGuard _tagGuard("bundleHelper4", format);
    LKTStat(@"ui.bundleHelperCall:", YES);
    LKTStat([NSString stringWithFormat:@"ui.bhFmt%ld:", (long)format], YES);
    if (gEnabled && !tLKTLoading && !gPanelBypass && category == 1) {
        UIImage *t = nil;
        @try { t = LKTThemedAppRowIconForBundleHelper(self); } @catch (NSException *e) { t = nil; }
        if (t) {
            LKTReentryGuard _lktGuard;
            LKTNoProbeGuard _lktNoProbe;
            UIImage *orig = nil;
            @try { orig = %orig(format, category, sizeCategory, style); } @catch (NSException *e) { orig = nil; }
            if (orig && orig.size.width > 0.5 && orig.size.height > 0.5)
                t = LKTScaleToFitSize(t, orig.size) ?: t;
            LKTShareTraceOnce([NSString stringWithFormat:@"ARBH4|%@|%ld", NSStringFromClass([self class]), (long)format],
                [NSString stringWithFormat:@"%@ SFUI appRowHelper4 cls=%@ fmt=%ld sz=%.0fx%.0f proc=%@",
                 LKTShareTraceTS(), NSStringFromClass([self class]), (long)format, t.size.width, t.size.height, gProcName ?: @"-"]);
            return t;
        }
    }
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    return %orig(format, category, sizeCategory, style);
}
%end
%end

// v1.7.123：不要替换 `_UIActivityBundleHelper -imageForApplicationIconFormat:activityCategory:`。
// ShareSheet 的 `UIApplicationExtensionActivity -_activityImage/_actionImage` 用该方法拿到的图
// （format=10）会被系统当成「动作模板图标」：系统先通过 IconServices 生成透明底的单色字形，
// 再用 _activityImageForActionRepresentationImage: 着色。我们之前在这里直接返回了主题 App 图标
// （整块不透明圆角方块），系统按模板把它整体染黑，导致分享面板所有第三方动作行变成纯黑圆角方块。
// 顶部应用行由 UIActivity/APWUtil/LSApplicationProxy 等路径负责，与这个方法无关；这里放行原生即可。

// ================= v1.7.139：iOS 26 SFUIActivityImageProvider 动作行取图守卫 =================
// 1.7.138 报告 + iOS 26 SharingUI 实现还原确认：动作行（QQ邮箱/腾讯文档/百度网盘等）在
// SFUIActivityImageProvider 中以 activityCategory=0 请求 App 图标（iconFormat=10），
// 内部用 ISImageDescriptor(templateVariant=YES) 让 IconServices 从原生 App 图标生成透明底单色字形。
// 但 IconServices 在进程内取 App 图标时会走 NSBundle pathForResource:AppIcon* / UIImage
// imageWithContentsOfFile: 等路径，我们的主题 App 图标兜底把整块不透明主题 PNG 交给 IconServices，
// 模板变体只能得到整块圆角方块 → 浅色染黑、深色染白。
// 因此在 actionCategory==0 的取图请求期间（performImageRequest:）全程走原生，其余（category=1 顶部应用行）保持主题替换。
static BOOL LKTSFUIRequestIsAction(id request) {
    if (!request) return NO;
    @try {
        SEL aSel = NSSelectorFromString(@"activity");
        id act = [request respondsToSelector:aSel] ? ((id (*)(id, SEL))objc_msgSend)(request, aSel) : nil;
        if (act && act != (id)[NSNull null]) {
            SEL cSel = NSSelectorFromString(@"activityCategory");
            NSInteger cat = 0;
            if ([act respondsToSelector:cSel]) cat = ((NSInteger (*)(id, SEL))objc_msgSend)(act, cSel);
            else {
                Class ac = object_getClass(act);
                if ([ac respondsToSelector:cSel]) cat = ((NSInteger (*)(id, SEL))objc_msgSend)((id)ac, cSel);
            }
            return cat == 0; // UIActivityCategoryAction = 0
        }
        SEL cSel = NSSelectorFromString(@"activityCategory");
        if ([request respondsToSelector:cSel]) {
            NSInteger cat = ((NSInteger (*)(id, SEL))objc_msgSend)(request, cSel);
            return cat == 0;
        }
        id v = [request valueForKey:@"activityCategory"];
        if ([v respondsToSelector:@selector(integerValue)]) return [v integerValue] == 0;
    } @catch (NSException *e) { (void)e; }
    return NO;
}

static void LKTShareTraceOnce(NSString *key, NSString *line) {
    if (!gShareTraceEnabled || line.length == 0) return;
    static NSMutableSet<NSString *> *sSeen = nil;
    @synchronized(gStats) {
        if (!sSeen) sSeen = [NSMutableSet set];
        if ([sSeen containsObject:key]) return;
        if (sSeen.count > 300) [sSeen removeAllObjects];
        [sSeen addObject:key];
    }
    LKTShareIconTraceAdd(line);
}

// ================= v1.7.141：SFUI 请求入口拦截（解决缓存命中导致动作行未替换） =================
// 1.7.140 报告：performImageRequest: 只看到 Copy/QuickNote 两个系统动作请求，第三方扩展动作行
// （QQ邮箱等）完全没有记录。原因：SFUIActivityImageProvider 在 requestImageForBundleIdentifier
// 入口会先查 imageCache，命中缓存就直接回调 handler，不再进 performImageRequest:；
// 另外部分动作行走 requestImageForUTI。这里把拦截前移到请求入口，缓存命中也能替换，
// 并完整记录每一条请求（标识、category、是否缓存命中）便于下一轮定位。
static UIImage *LKTSFUISafeCachedImage(id provider, NSString *ident) {
    if (!provider || ![ident isKindOfClass:[NSString class]] || ident.length == 0) return nil;
    @try {
        SEL cs = NSSelectorFromString(@"imageCache");
        if ([provider respondsToSelector:cs]) {
            id cache = ((id (*)(id, SEL))objc_msgSend)(provider, cs);
            if (cache && [cache respondsToSelector:@selector(objectForKey:)]) {
                id v = ((id (*)(id, SEL, id))objc_msgSend)(cache, @selector(objectForKey:), ident);
                if ([v isKindOfClass:[UIImage class]]) return (UIImage *)v;
            }
        }
    } @catch (NSException *e) { (void)e; }
    return nil;
}

// 动作行主题图标：按系统当前实际投递尺寸（缓存图尺寸优先，其次系统动作宽度）等比缩放
static UIImage *LKTThemeActionIconSized(NSString *ident, id sizeCategory, id provider) {
    UIImage *t = LKTThemeIconForActionIdent(ident);
    if (!t) return nil;
    CGFloat w = 0;
    UIImage *cached = LKTSFUISafeCachedImage(provider, ident);
    if (cached.size.width >= 12.0 && cached.size.width <= 80.0) w = cached.size.width;
    else {
        @try {
            Class ua = NSClassFromString(@"UIActivity");
            SEL ws = NSSelectorFromString(@"imageWidthForContentSizeCategory:");
            if (ua && sizeCategory && [ua respondsToSelector:ws]) {
                double v = ((double (*)(id, SEL, id))objc_msgSend)((id)ua, ws, sizeCategory);
                if (v >= 16.0 && v <= 64.0) w = (CGFloat)v;
            }
        } @catch (NSException *e) { (void)e; }
    }
    if (w <= 0) w = 29.0;
    if (fabs(t.size.width - w) > 1.0 || fabs(t.size.height - w) > 1.0) {
        UIImage *sc = LKTScaleToFitSize(t, CGSizeMake(w, w));
        if (sc) t = sc;
    }
    return t;
}

static void LKTSFUIDeliverResult(id handler, UIImage *img, BOOL synchronous) {
    if (!handler || !img) return;
    void (^invoke)(void) = ^{
        @try {
            void (^blk)(id) = (void (^)(id))handler;
            blk(img);
        } @catch (NSException *e) { (void)e; }
    };
    if (synchronous) invoke();
    else dispatch_async(dispatch_get_main_queue(), invoke);
}

static void LKTSFUIReqTrace(NSString *line) {
    if (!gShareTraceEnabled || line.length == 0) return;
    LKTShareIconTraceAdd(line);
}

// v1.7.143：记录“应用行请求标识 -> 主题 App 图标”，供最终投递阶段兜底替换
static NSMutableDictionary<NSString *, UIImage *> *gSFUIAppRowIconMap = nil;
static void LKTSFUIRegisterAppRowIcon(NSString *key, UIImage *img) {
    if (![key isKindOfClass:[NSString class]] || key.length == 0 || !img) return;
    @synchronized([NSValue class]) {
        if (!gSFUIAppRowIconMap) gSFUIAppRowIconMap = [NSMutableDictionary dictionary];
        if (gSFUIAppRowIconMap.count > 200) [gSFUIAppRowIconMap removeAllObjects];
        gSFUIAppRowIconMap[key] = img;
    }
}
static UIImage *LKTSFUIAppRowIconForKey(id key) {
    if (![key isKindOfClass:[NSString class]]) return nil;
    NSString *ks = (NSString *)key;
    if (ks.length == 0) return nil;
    @synchronized([NSValue class]) {
        id v = gSFUIAppRowIconMap[ks];
        return [v isKindOfClass:[UIImage class]] ? (UIImage *)v : nil;
    }
}
static UIImage *LKTSFUIScaledTo(UIImage *t, CGSize sz) {
    if (!t || sz.width < 0.5 || sz.height < 0.5) return t;
    if (fabs(t.size.width - sz.width) < 0.5 && fabs(t.size.height - sz.height) < 0.5) return t;
    return LKTScaleToFitSize(t, sz) ?: t;
}
static CGSize LKTSFUIImageSizeOf(id image) {
    CGSize sz = CGSizeZero;
    if (!image || image == (id)[NSNull null]) return sz;
    @try {
        if ([image respondsToSelector:@selector(size)]) sz = ((CGSize (*)(id, SEL))objc_msgSend)(image, @selector(size));
    } @catch (NSException *e) { (void)e; }
    // v1.7.144：COSImage/ISImage 的 size 可能为 0，回退读取 CGImage 宽高/scale
    if (sz.width < 0.5 || sz.height < 0.5) {
        @try {
            SEL cgSel = NSSelectorFromString(@"CGImage");
            if ([image respondsToSelector:cgSel]) {
                CGImageRef cg = ((CGImageRef (*)(id, SEL))objc_msgSend)(image, cgSel);
                if (cg) {
                    CGFloat scale = 1.0;
                    SEL scSel = NSSelectorFromString(@"scale");
                    if ([image respondsToSelector:scSel]) {
                        double v = ((double (*)(id, SEL))objc_msgSend)(image, scSel);
                        if (v > 0.1) scale = (CGFloat)v;
                    }
                    sz = CGSizeMake(CGImageGetWidth(cg) / scale, CGImageGetHeight(cg) / scale);
                }
            }
        } @catch (NSException *e) { (void)e; }
        if (sz.width < 0.5 || sz.height < 0.5) {
            @try {
                if ([image respondsToSelector:@selector(size)]) {
                    CGSize s2 = ((CGSize (*)(id, SEL))objc_msgSend)(image, @selector(size));
                    if (s2.width > 0.5) sz = s2;
                }
            } @catch (NSException *e) { (void)e; }
        }
    }
    return sz;
}
static NSString *LKTSFUIActivityUUIDKey(id activity) {
    if (!activity) return nil;
    NSString *k = nil;
    @try {
        id u = [activity valueForKey:@"activityUUID"];
        if (u && [u respondsToSelector:@selector(UUIDString)]) {
            k = ((NSString * (*)(id, SEL))objc_msgSend)(u, @selector(UUIDString));
        }
    } @catch (NSException *e) { (void)e; }
    return [k isKindOfClass:[NSString class]] && k.length ? k : nil;
}

static NSString *LKTCfgBundleCandidate(id cfg, NSString **typeOut) {
    NSMutableArray<NSString *> *cands = [NSMutableArray array];
    NSString *ty = nil;
    @try {
        id v = [cfg valueForKey:@"activityType"];
        if ([v isKindOfClass:[NSString class]]) {
            ty = (NSString *)v;
            if ([(NSString *)v length] && ![cands containsObject:(NSString *)v]) [cands addObject:(NSString *)v];
        }
    } @catch (NSException *e) { (void)e; }
    for (NSString *k in @[@"bundleIdentifier", @"extensionBundleIdentifier", @"applicationBundleIdentifier",
                          @"activityIdentifier", @"identifier"]) {
        @try {
            id v = [cfg valueForKey:k];
            if ([v isKindOfClass:[NSString class]] && [(NSString *)v length] && ![cands containsObject:(NSString *)v])
                [cands addObject:(NSString *)v];
        } @catch (NSException *e) { (void)e; }
    }
    NSString *desc = nil;
    @try { desc = [cfg description]; } @catch (NSException *e) { desc = nil; }
    if ([desc isKindOfClass:[NSString class]] && desc.length) {
        NSString *bid = LKTFirstBundleIDInText(desc);
        if (bid.length && ![cands containsObject:bid]) [cands addObject:bid];
    }
    for (NSString *c in cands) {
        UIImage *img = LKTThemedAppRowIconForIdentifier(c);
        if (img) {
            if (typeOut) *typeOut = ty ?: c;
            return c;
        }
    }
    if (typeOut) *typeOut = ty ?: @"-";
    return nil;
}

%group SFUIActivityProviderHooks
%hook SFUIActivityImageProvider
// v1.7.143：分享面板顶部应用行（category=1）主题图标修复。
// 1.7.140 报告 + sharecls 转储：本进程 SFUI 以 activityCategory 区分
//   0 = 底部动作行（模板单色字形，必须保持系统原生）
//   1 = 顶部应用行（微信/WorkBuddy/小红书/淘宝，彩色 App 图标，需替换为主题图标）
// 关键：顶部应用行的 identifier 常常是分享扩展的 bundleID，1.7.142 调用的
// LKTThemedAppIconForIdentifier 会因扩展过滤直接返回 nil → 仍然原生图标。
// 这里改用 LKTThemedAppRowIconForIdentifier（允许扩展 ID 回退宿主 App），
// 并注册到 map，在 deliverImage 兜底按原生渲染尺寸替换，覆盖各类内部取图分支。
- (int)requestImageForBundleIdentifier:(id)identifier activityCategory:(long long)category contentSizeCategory:(id)sizeCategory userInterfaceStyle:(long long)style iconFormat:(int)format synchronous:(BOOL)synchronous resultHandler:(id)handler {
    if (tLKTInHook) return %orig;
    UIImage *cacheHit = [identifier isKindOfClass:[NSString class]] ? LKTSFUISafeCachedImage(self, identifier) : nil;
    if (gShareTraceEnabled && [identifier isKindOfClass:[NSString class]] && [(NSString *)identifier length]) {
        LKTSFUIReqTrace([NSString stringWithFormat:@"%@ SFUI reqB id=%@ cat=%lld fmt=%d cache=%@ proc=%@",
                         LKTShareTraceTS(), identifier, category, format,
                         cacheHit ? [NSString stringWithFormat:@"%.0fx%.0f", cacheHit.size.width, cacheHit.size.height] : @"NO",
                         gProcName ?: @"-"]);
    }
    if (gEnabled && !tLKTLoading && !gPanelBypass && category == 1 &&
        [identifier isKindOfClass:[NSString class]] && [(NSString *)identifier length]) {
        UIImage *t = nil;
        @try { t = LKTThemedAppRowIconForIdentifier((NSString *)identifier); } @catch (NSException *e) { t = nil; }
        if (t) {
            LKTSFUIRegisterAppRowIcon((NSString *)identifier, t);
            CGSize tsz = (cacheHit && cacheHit.size.width > 4.0 && cacheHit.size.height > 4.0)
                         ? cacheHit.size : CGSizeMake(64.0, 64.0);
            UIImage *use = LKTSFUIScaledTo(t, tsz);
            LKTShareTraceOnce([NSString stringWithFormat:@"ARB|%@", identifier],
                [NSString stringWithFormat:@"%@ SFUI appRowB id=%@ cache=%@ sz=%.0fx%.0f proc=%@",
                 LKTShareTraceTS(), identifier,
                 cacheHit ? [NSString stringWithFormat:@"%.0fx%.0f", cacheHit.size.width, cacheHit.size.height] : @"NO",
                 use.size.width, use.size.height, gProcName ?: @"-"]);
            LKTReentryGuard _lktGuard;
            LKTNoProbeGuard _lktNoProbe;
            LKTSFUIDeliverResult(handler, use, synchronous);
            return 0;
        } else if (gShareTraceEnabled) {
            LKTShareTraceOnce([NSString stringWithFormat:@"ARM|%@", identifier],
                [NSString stringWithFormat:@"%@ SFUI appRowMissB id=%@ ext=%d proc=%@",
                 LKTShareTraceTS(), identifier, LKTIsExtensionBundleID(identifier) ? 1 : 0, gProcName ?: @"-"]);
        }
    } else if (category == 0) {
        LKTReentryGuard _lktGuard;
        LKTNoProbeGuard _lktNoProbe;
        LKTActionIconPathGuard _actGuard;
        return %orig;
    }
    return %orig;
}
// iOS 26.1 设备实际二进制签名（sharecls 转储确认）：
// -requestImageForBundleIdentifier:activityCategory:contentSizeCategory:synchronous:resultHandler:
- (int)requestImageForBundleIdentifier:(id)identifier activityCategory:(long long)category contentSizeCategory:(id)sizeCategory synchronous:(BOOL)synchronous resultHandler:(id)handler {
    if (tLKTInHook) return %orig;
    UIImage *cacheHit = [identifier isKindOfClass:[NSString class]] ? LKTSFUISafeCachedImage(self, identifier) : nil;
    if (gShareTraceEnabled && [identifier isKindOfClass:[NSString class]] && [(NSString *)identifier length]) {
        LKTSFUIReqTrace([NSString stringWithFormat:@"%@ SFUI reqB5 id=%@ cat=%lld sync=%d cache=%@ proc=%@",
                         LKTShareTraceTS(), identifier, category, synchronous ? 1 : 0,
                         cacheHit ? [NSString stringWithFormat:@"%.0fx%.0f", cacheHit.size.width, cacheHit.size.height] : @"NO",
                         gProcName ?: @"-"]);
    }
    if (gEnabled && !tLKTLoading && !gPanelBypass && category == 1 &&
        [identifier isKindOfClass:[NSString class]] && [(NSString *)identifier length]) {
        UIImage *t = nil;
        @try { t = LKTThemedAppRowIconForIdentifier((NSString *)identifier); } @catch (NSException *e) { t = nil; }
        if (t) {
            LKTSFUIRegisterAppRowIcon((NSString *)identifier, t);
            CGSize tsz = (cacheHit && cacheHit.size.width > 4.0 && cacheHit.size.height > 4.0)
                         ? cacheHit.size : CGSizeMake(64.0, 64.0);
            UIImage *use = LKTSFUIScaledTo(t, tsz);
            LKTShareTraceOnce([NSString stringWithFormat:@"ARB5|%@", identifier],
                [NSString stringWithFormat:@"%@ SFUI appRowB5 id=%@ cache=%@ sz=%.0fx%.0f proc=%@",
                 LKTShareTraceTS(), identifier,
                 cacheHit ? [NSString stringWithFormat:@"%.0fx%.0f", cacheHit.size.width, cacheHit.size.height] : @"NO",
                 use.size.width, use.size.height, gProcName ?: @"-"]);
            LKTReentryGuard _lktGuard;
            LKTNoProbeGuard _lktNoProbe;
            LKTSFUIDeliverResult(handler, use, synchronous);
            return 0;
        } else if (gShareTraceEnabled) {
            LKTShareTraceOnce([NSString stringWithFormat:@"ARM|%@", identifier],
                [NSString stringWithFormat:@"%@ SFUI appRowMissB id=%@ ext=%d proc=%@",
                 LKTShareTraceTS(), identifier, LKTIsExtensionBundleID(identifier) ? 1 : 0, gProcName ?: @"-"]);
        }
    } else if (category == 0) {
        LKTReentryGuard _lktGuard;
        LKTNoProbeGuard _lktNoProbe;
        LKTActionIconPathGuard _actGuard;
        return %orig;
    }
    return %orig;
}
- (int)requestImageForBundleIdentifier:(id)identifier activityCategory:(long long)category contentSizeCategory:(id)sizeCategory resultHandler:(id)handler {
    if (tLKTInHook) return %orig;
    UIImage *cacheHit = [identifier isKindOfClass:[NSString class]] ? LKTSFUISafeCachedImage(self, identifier) : nil;
    if (gShareTraceEnabled && [identifier isKindOfClass:[NSString class]] && [(NSString *)identifier length]) {
        LKTSFUIReqTrace([NSString stringWithFormat:@"%@ SFUI reqB4 id=%@ cat=%lld cache=%@ proc=%@",
                         LKTShareTraceTS(), identifier, category,
                         cacheHit ? [NSString stringWithFormat:@"%.0fx%.0f", cacheHit.size.width, cacheHit.size.height] : @"NO",
                         gProcName ?: @"-"]);
    }
    if (gEnabled && !tLKTLoading && !gPanelBypass && category == 1 &&
        [identifier isKindOfClass:[NSString class]] && [(NSString *)identifier length]) {
        UIImage *t = nil;
        @try { t = LKTThemedAppRowIconForIdentifier((NSString *)identifier); } @catch (NSException *e) { t = nil; }
        if (t) {
            LKTSFUIRegisterAppRowIcon((NSString *)identifier, t);
            CGSize tsz = (cacheHit && cacheHit.size.width > 4.0 && cacheHit.size.height > 4.0)
                         ? cacheHit.size : CGSizeMake(64.0, 64.0);
            UIImage *use = LKTSFUIScaledTo(t, tsz);
            LKTShareTraceOnce([NSString stringWithFormat:@"ARB4|%@", identifier],
                [NSString stringWithFormat:@"%@ SFUI appRowB4 id=%@ cache=%@ sz=%.0fx%.0f proc=%@",
                 LKTShareTraceTS(), identifier,
                 cacheHit ? [NSString stringWithFormat:@"%.0fx%.0f", cacheHit.size.width, cacheHit.size.height] : @"NO",
                 use.size.width, use.size.height, gProcName ?: @"-"]);
            LKTReentryGuard _lktGuard;
            LKTNoProbeGuard _lktNoProbe;
            LKTSFUIDeliverResult(handler, use, NO);
            return 0;
        } else if (gShareTraceEnabled) {
            LKTShareTraceOnce([NSString stringWithFormat:@"ARM|%@", identifier],
                [NSString stringWithFormat:@"%@ SFUI appRowMissB id=%@ ext=%d proc=%@",
                 LKTShareTraceTS(), identifier, LKTIsExtensionBundleID(identifier) ? 1 : 0, gProcName ?: @"-"]);
        }
    } else if (category == 0) {
        LKTReentryGuard _lktGuard;
        LKTNoProbeGuard _lktNoProbe;
        LKTActionIconPathGuard _actGuard;
        return %orig;
    }
    return %orig;
}
// 以 activity 请求图标时，顶部应用行（category!=0）把主题图标按 activityUUID 登记，
// 后续 deliverImage 会按原生尺寸替换。
- (int)requestImageForActivity:(id)activity contentSizeCategory:(id)category imageSymbolConfiguration:(id)configuration synchronous:(BOOL)synchronous resultHandler:(id)handler {
    if (tLKTInHook) return %orig;
    if (gEnabled && !tLKTLoading && !gPanelBypass && activity) {
        NSInteger _cat = LKTActivityCategoryOf(activity);
        if (_cat != 0) {
            LKTReentryGuard _lktGuard;
            LKTNoProbeGuard _lktNoProbe;
            UIImage *t = nil;
            // v1.7.146：顶部应用行只按 App 图标解析（扩展回退宿主），不用主题 UIImages 活动素材
            @try { t = LKTThemedAppRowIconForActivity(activity); } @catch (NSException *e) { t = nil; }
            if (t) {
                NSString *uk = LKTSFUIActivityUUIDKey(activity);
                if (uk) LKTSFUIRegisterAppRowIcon(uk, t);
                LKTShareTraceOnce([NSString stringWithFormat:@"ARAR|%@|%@", uk ?: @"-", NSStringFromClass([activity class])],
                    [NSString stringWithFormat:@"%@ SFUI appRowActReq key=%@ cls=%@ sz=%.0fx%.0f proc=%@",
                     LKTShareTraceTS(), uk ?: @"-", NSStringFromClass([activity class]),
                     t.size.width, t.size.height, gProcName ?: @"-"]);
                // v1.7.149：旧系统活动对象取不到 UUID 时无法靠 deliverImage 兜底，直接投递主题图标
                if (!uk.length && handler) {
                    UIImage *use = LKTSFUIScaledTo(t, CGSizeMake(64.0, 64.0));
                    LKTReentryGuard _lktGuard2;
                    LKTNoProbeGuard _lktNoProbe2;
                    LKTSFUIDeliverResult(handler, use, synchronous);
                    return 0;
                }
            } else if (gShareTraceEnabled) {
                LKTShareTraceOnce([NSString stringWithFormat:@"ARAM|%@", NSStringFromClass([activity class])],
                    [NSString stringWithFormat:@"%@ SFUI appRowActMiss cls=%@ proc=%@",
                     LKTShareTraceTS(), NSStringFromClass([activity class]), gProcName ?: @"-"]);
            }
        }
    }
    return %orig;
}
- (int)requestImageForActivity:(id)activity contentSizeCategory:(id)category imageSymbolConfiguration:(id)configuration resultHandler:(id)handler {
    if (tLKTInHook) return %orig;
    if (gEnabled && !tLKTLoading && !gPanelBypass && activity) {
        NSInteger _cat = LKTActivityCategoryOf(activity);
        if (_cat != 0) {
            LKTReentryGuard _lktGuard;
            LKTNoProbeGuard _lktNoProbe;
            UIImage *t = nil;
            // v1.7.146：顶部应用行只按 App 图标解析（扩展回退宿主），不用主题 UIImages 活动素材
            @try { t = LKTThemedAppRowIconForActivity(activity); } @catch (NSException *e) { t = nil; }
            if (t) {
                NSString *uk = LKTSFUIActivityUUIDKey(activity);
                if (uk) LKTSFUIRegisterAppRowIcon(uk, t);
                // v1.7.149：同旧系统 4 参入口，无 UUID 时直接投递主题图标
                if (!uk.length && handler) {
                    UIImage *use = LKTSFUIScaledTo(t, CGSizeMake(64.0, 64.0));
                    LKTReentryGuard _lktGuard2;
                    LKTNoProbeGuard _lktNoProbe2;
                    LKTSFUIDeliverResult(handler, use, NO);
                    return 0;
                }
            }
        }
    }
    return %orig;
}
// 原生取图完成后（模板染色前）：顶部应用行（category=1）替换为主题 App 图标，
// 尺寸对齐原生结果；动作行（category=0）保持原生单色字形。
// v1.7.144：修正 selector！iOS 26.1 实际为 8 参 `_handleIconImage:identifier:activityCategory:contentSizeCategory:iconFormat:placeholder:uti:`，
// 1.7.143 误写成旧版 5 参 `bundleIdentifier:`，导致缓存未命中路径完全没被替换（顶部行仍原生）。
- (void)_handleIconImage:(id)image identifier:(id)identifier activityCategory:(long long)category contentSizeCategory:(id)sizeCategory iconFormat:(int)format placeholder:(BOOL)placeholder uti:(id)uti {
    if (tLKTInHook) { %orig(image, identifier, category, sizeCategory, format, placeholder, uti); return; }
    if (gEnabled && !tLKTLoading && !gPanelBypass && category == 1) {
        NSString *ident = [identifier isKindOfClass:[NSString class]] ? (NSString *)identifier : nil;
        UIImage *t = nil;
        if (ident.length) @try { t = LKTThemedAppRowIconForIdentifier(ident); } @catch (NSException *e) { t = nil; }
        if (!t && uti && [uti isKindOfClass:[NSString class]] && [(NSString *)uti length])
            @try { t = LKTThemedAppRowIconForIdentifier((NSString *)uti); } @catch (NSException *e) { t = nil; }
        if (t) {
            if (ident.length) LKTSFUIRegisterAppRowIcon(ident, t);
            CGSize sz = LKTSFUIImageSizeOf(image);
            if (sz.width > 4.0 && sz.height > 4.0) t = LKTSFUIScaledTo(t, sz) ?: t;
            LKTShareTraceOnce([NSString stringWithFormat:@"ARH|%@|%lld", ident ?: @"-", (long long)format],
                [NSString stringWithFormat:@"%@ SFUI appRowH id=%@ ext=%d fmt=%d uti=%@ sz=%.0fx%.0f proc=%@",
                 LKTShareTraceTS(), ident ?: @"-", LKTIsExtensionBundleID(ident) ? 1 : 0, format,
                 [uti isKindOfClass:[NSString class]] ? (NSString *)uti : @"-",
                 t.size.width, t.size.height, gProcName ?: @"-"]);
            LKTReentryGuard _lktGuard;
            LKTNoProbeGuard _lktNoProbe;
            %orig(t, identifier, category, sizeCategory, format, placeholder, uti);
            return;
        } else if (gShareTraceEnabled) {
            NSString *joined = @"-";
            if (ident.length) @try {
                NSArray<NSString *> *cands = LKTAppIdentifierCandidates(ident);
                if (cands.count) joined = [cands componentsJoinedByString:@"|"];
            } @catch (NSException *e) { (void)e; }
            if (joined.length > 120) joined = [joined substringToIndex:120];
            LKTShareTraceOnce([NSString stringWithFormat:@"ARMH|%@|%lld", ident ?: @"-", (long long)format],
                [NSString stringWithFormat:@"%@ SFUI appRowHMiss id=%@ ext=%d fmt=%d imgCls=%@ sz=%.0fx%.0f cands=[%@] proc=%@",
                 LKTShareTraceTS(), ident ?: @"-", LKTIsExtensionBundleID(ident) ? 1 : 0, format,
                 NSStringFromClass([image class]), LKTSFUIImageSizeOf(image).width, LKTSFUIImageSizeOf(image).height,
                 joined, gProcName ?: @"-"]);
        }
    }
    %orig(image, identifier, category, sizeCategory, format, placeholder, uti);
}
// 兼容旧版系统 5 参签名（iOS 26 上不会命中，保留不碍事）
- (void)_handleIconImage:(id)image bundleIdentifier:(id)bundleIdentifier activityCategory:(long long)category contentSizeCategory:(id)sizeCategory placeholder:(BOOL)placeholder {
    if (tLKTInHook) { %orig(image, bundleIdentifier, category, sizeCategory, placeholder); return; }
    if (gEnabled && !tLKTLoading && !gPanelBypass && category == 1 &&
        [bundleIdentifier isKindOfClass:[NSString class]] && [(NSString *)bundleIdentifier length]) {
        UIImage *t = nil;
        @try { t = LKTThemedAppRowIconForIdentifier((NSString *)bundleIdentifier); } @catch (NSException *e) { t = nil; }
        if (t) {
            CGSize sz = LKTSFUIImageSizeOf(image);
            if (sz.width > 4.0 && sz.height > 4.0) t = LKTSFUIScaledTo(t, sz) ?: t;
            LKTShareTraceOnce([NSString stringWithFormat:@"ARH5|%@", bundleIdentifier],
                [NSString stringWithFormat:@"%@ SFUI appRowH5 id=%@ sz=%.0fx%.0f proc=%@",
                 LKTShareTraceTS(), bundleIdentifier, t.size.width, t.size.height, gProcName ?: @"-"]);
            LKTReentryGuard _lktGuard;
            LKTNoProbeGuard _lktNoProbe;
            %orig(t, bundleIdentifier, category, sizeCategory, placeholder);
            return;
        }
    }
    %orig(image, bundleIdentifier, category, sizeCategory, placeholder);
}
// 以 UTI 请求图标（动作行或资源）：保持原生；动作行加守卫避免被主题方块污染
- (int)requestImageForUTI:(id)uti activityCategory:(long long)category contentSizeCategory:(id)sizeCategory userInterfaceStyle:(long long)style iconFormat:(int)format synchronous:(BOOL)synchronous resultHandler:(id)handler {
    if (tLKTInHook) return %orig;
    if (gShareTraceEnabled && [uti isKindOfClass:[NSString class]] && [(NSString *)uti length]) {
        LKTSFUIReqTrace([NSString stringWithFormat:@"%@ SFUI reqU uti=%@ cat=%lld fmt=%d proc=%@",
                         LKTShareTraceTS(), uti, category, format, gProcName ?: @"-"]);
    }
    if (category == 0) {
        LKTReentryGuard _lktGuard;
        LKTNoProbeGuard _lktNoProbe;
        LKTActionIconPathGuard _actGuard;
        return %orig;
    }
    // v1.7.144：顶部应用行若以 UTI 请求，UTI 恰好是 bundle/扩展 ID 时也直接投递主题图标
    if (gEnabled && !tLKTLoading && !gPanelBypass && category == 1 &&
        [uti isKindOfClass:[NSString class]] && [(NSString *)uti length]) {
        NSString *u = (NSString *)uti;
        if ([u rangeOfString:@"."].location != NSNotFound &&
            ![u hasPrefix:@"public."] && ![u hasPrefix:@"dyn."] && ![u hasPrefix:@"com.apple."]) {
            UIImage *t = nil;
            @try { t = LKTThemedAppRowIconForIdentifier(u); } @catch (NSException *e) { t = nil; }
            if (t) {
                LKTSFUIRegisterAppRowIcon(u, t);
                UIImage *use = LKTSFUIScaledTo(t, CGSizeMake(64.0, 64.0));
                LKTShareTraceOnce([NSString stringWithFormat:@"ARUB|%@", u],
                    [NSString stringWithFormat:@"%@ SFUI appRowUB uti=%@ sz=%.0fx%.0f proc=%@",
                     LKTShareTraceTS(), u, use.size.width, use.size.height, gProcName ?: @"-"]);
                LKTReentryGuard _lktGuard;
                LKTNoProbeGuard _lktNoProbe;
                LKTSFUIDeliverResult(handler, use, synchronous);
                return 0;
            }
        }
    }
    return %orig;
}
- (void)performImageRequest:(id)request {
    if (tLKTInHook) { %orig; return; }
    BOOL action = LKTSFUIRequestIsAction(request);
    if (action) {
        if (gShareTraceEnabled) {
            NSString *ident = nil;
            @try { ident = [request valueForKey:@"identifier"]; } @catch (NSException *e) { (void)e; }
            if (![ident isKindOfClass:[NSString class]] || ident.length == 0) ident = @"-";
            LKTShareTraceOnce([NSString stringWithFormat:@"AN|%@", ident],
                [NSString stringWithFormat:@"%@ SFUI actionNative ident=%@ proc=%@",
                 LKTShareTraceTS(), ident, gProcName ?: @"-"]);
        }
        LKTReentryGuard _lktGuard;
        LKTNoProbeGuard _lktNoProbe;
        LKTActionIconPathGuard _actGuard;
        %orig;
        return;
    }
    %orig;
}
%end

// v1.7.143：最终投递兜底。顶部应用行无论经 _handleIconImage 还是内部其它分支，
// 最终会在 deliverImage:identifier:placeholder:error: 汇合；这里按记录的主题图标 +
// 原生渲染尺寸替换，确保不会显示原生图标。
%hook SFUIImageProvider
- (void)deliverImage:(id)image identifier:(id)identifier placeholder:(BOOL)placeholder error:(id)error {
    if (tLKTInHook) { %orig; return; }
    if (gEnabled && !tLKTLoading && !gPanelBypass && [identifier isKindOfClass:[NSString class]] && [(NSString *)identifier length]) {
        UIImage *t = LKTSFUIAppRowIconForKey(identifier);
        if (t) {
            CGSize sz = LKTSFUIImageSizeOf(image);
            if (sz.width > 4.0 && sz.height > 4.0) {
                UIImage *use = LKTSFUIScaledTo(t, sz);
                LKTShareTraceOnce([NSString stringWithFormat:@"ARD|%@", identifier],
                    [NSString stringWithFormat:@"%@ SFUI appRowDeliver id=%@ sz=%.0fx%.0f proc=%@",
                     LKTShareTraceTS(), identifier, use.size.width, use.size.height, gProcName ?: @"-"]);
                LKTReentryGuard _lktGuard;
                LKTNoProbeGuard _lktNoProbe;
                %orig(use, identifier, placeholder, error);
                return;
            }
        }
    }
    %orig;
}
%end
// v1.7.141 诊断：若第三方动作行图标是从 UISUIActivityConfiguration（可能由 sharingd/扩展发现
// 进程预生成并通过 XPC 传入）的 actionImage/activityImage 直接取，则 SFUI 请求不会出现；
// 这里记录 getter 命中，确认是否属于该路径。
%hook UISUIActivityConfiguration
// v1.7.144：category=1（顶部应用行）时替换成主题 App 图标；category=0 动作行保持原生。

- (UIImage *)actionImage {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    NSInteger cat = LKTActivityCategoryOf(self);
    NSString *ty = @"-";
    UIImage *t = nil;
    if (gEnabled && !tLKTLoading && !gPanelBypass && cat != 0) {
        @try {
            NSString *cand = LKTCfgBundleCandidate(self, &ty);
            if (cand && !LKTIsBuiltinActivityType(ty)) t = LKTThemedAppRowIconForIdentifier(cand);
        } @catch (NSException *e) { t = nil; }
    }
    if (gEnabled && LKTIsBuiltinActivityType(ty)) t = nil;
    UIImage *img = %orig;
    if (t) {
        if (img && img.size.width > 0.5 && img.size.height > 0.5)
            t = LKTScaleToFitSize(t, img.size) ?: t;
        if (gShareTraceEnabled) {
            LKTShareTraceOnce([NSString stringWithFormat:@"CFGA|%@|%.0f", ty, img.size.width],
                [NSString stringWithFormat:@"%@ SFUI cfgAction type=%@ cat=%ld repl=1 sz=%.0fx%.0f orig=%@ proc=%@",
                 LKTShareTraceTS(), ty, (long)cat, t.size.width, t.size.height,
                 img ? [NSString stringWithFormat:@"%.0fx%.0f", img.size.width, img.size.height] : @"nil", gProcName ?: @"-"]);
        }
        return t;
    }
    if (gShareTraceEnabled && [img isKindOfClass:[UIImage class]]) {
        LKTShareTraceOnce([NSString stringWithFormat:@"CFGA|%@|%.0f", ty, img.size.width],
            [NSString stringWithFormat:@"%@ SFUI cfgAction type=%@ cat=%ld repl=0 sz=%.0fx%.0f rm=%ld proc=%@",
             LKTShareTraceTS(), ty, (long)cat, img.size.width, img.size.height, (long)img.renderingMode, gProcName ?: @"-"]);
    }
    return img;
}
- (UIImage *)activityImage {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    NSInteger cat = LKTActivityCategoryOf(self);
    NSString *ty = @"-";
    UIImage *t = nil;
    if (gEnabled && !tLKTLoading && !gPanelBypass && cat != 0) {
        @try {
            NSString *cand = LKTCfgBundleCandidate(self, &ty);
            if (cand && !LKTIsBuiltinActivityType(ty)) t = LKTThemedAppRowIconForIdentifier(cand);
        } @catch (NSException *e) { t = nil; }
    }
    if (gEnabled && LKTIsBuiltinActivityType(ty)) t = nil;
    UIImage *img = %orig;
    if (t) {
        if (img && img.size.width > 0.5 && img.size.height > 0.5)
            t = LKTScaleToFitSize(t, img.size) ?: t;
        if (gShareTraceEnabled) {
            LKTShareTraceOnce([NSString stringWithFormat:@"CFGI|%@|%.0f", ty, img.size.width],
                [NSString stringWithFormat:@"%@ SFUI cfgActivity type=%@ cat=%ld repl=1 sz=%.0fx%.0f orig=%@ proc=%@",
                 LKTShareTraceTS(), ty, (long)cat, t.size.width, t.size.height,
                 img ? [NSString stringWithFormat:@"%.0fx%.0f", img.size.width, img.size.height] : @"nil", gProcName ?: @"-"]);
        }
        return t;
    }
    if (gShareTraceEnabled && [img isKindOfClass:[UIImage class]]) {
        LKTShareTraceOnce([NSString stringWithFormat:@"CFGI|%@|%.0f", ty, img.size.width],
            [NSString stringWithFormat:@"%@ SFUI cfgActivity type=%@ cat=%ld repl=0 sz=%.0fx%.0f rm=%ld proc=%@",
             LKTShareTraceTS(), ty, (long)cat, img.size.width, img.size.height, (long)img.renderingMode, gProcName ?: @"-"]);
    }
    return img;
}
%end
%end

@interface APWUtil : NSObject
+ (UIImage *)iconForBundleIdentifier:(NSString *)bid;
+ (UIImage *)iconForBundleIdentifier:(NSString *)bid withFormat:(int)format;
@end

%group APWUtilHooks
// v1.7.97：iOS 16 相册/文件/分享面板顶部的 App 图标行，由 AppPredictionWidget 的 APWUtil
// 提供。
// 之前只 hook UIActivity/LSApplicationProxy，相册分享面板那排图标全部走 APWUtil，
// 因此统计为 0、图标全是原生彩色。这里按 bundleID 返回主题图标（含遮罩）。
%hook APWUtil
+ (UIImage *)iconForBundleIdentifier:(NSString *)bid {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTShareIconCallTrace(@"apwIcon", 0, bid);
    LKTHookTagGuard _tagGuard("apwIcon", 0);
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        UIImage *t = LKTThemedAppRowIconForIdentifier(bid);
        LKTStat(@"ui.apwIcon:", t != nil);
        if (t) {
            UIImage *orig = nil;
            @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
            if (orig && orig.size.width > 0.5 && orig.size.height > 0.5 &&
                (fabs(t.size.width - orig.size.width) > 0.5 || fabs(t.size.height - orig.size.height) > 0.5))
                return LKTScaleToFitSize(t, orig.size) ?: t;
            return t;
        }
    }
    return %orig;
}
+ (UIImage *)iconForBundleIdentifier:(NSString *)bid withFormat:(int)format {
    if (tLKTInHook) return %orig;
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    LKTShareIconCallTrace(@"apwIconFmt", format, bid);
    LKTHookTagGuard _tagGuard("apwIconFmt", format);
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        UIImage *t = LKTThemedAppRowIconForIdentifier(bid);
        LKTStat(@"ui.apwIconFmt:", t != nil);
        if (t) {
            UIImage *orig = nil;
            @try { orig = %orig; } @catch (NSException *e) { orig = nil; }
            if (orig && orig.size.width > 0.5 && orig.size.height > 0.5 &&
                (fabs(t.size.width - orig.size.width) > 0.5 || fabs(t.size.height - orig.size.height) > 0.5))
                return LKTScaleToFitSize(t, orig.size) ?: t;
            return t;
        }
    }
    return %orig;
}
%end
%end

static void LKTInstallShareHooksAllProcess(void);
static void LKTStartShareBurstTimer(void);
static void LKTStopShareBurstTimer(void);

// v1.7.138：上一版转储把 197 个类名全打出来就超长截断，完全没有方法名。
// 这里改成按白名单逐个类打印方法表（含父类两层、类方法/实例方法），并列出
// UIActivity 子类、ISImageDescriptor 类和当前界面呈现链，定位 iOS 26 分享面板真实取图类。
static NSString *LKTShareMethodSummary(Class c, BOOL all, NSUInteger maxSel) {
    if (!c) return @"(nil)";
    NSMutableArray<NSString *> *ms = [NSMutableArray array];
    Class cur = c;
    int lvl = 0;
    while (cur && cur != [NSObject class] && lvl < 3) {
        for (int isMeta = 0; isMeta < 2; isMeta++) {
            Class cc = isMeta ? object_getClass(cur) : cur;
            unsigned int mc = 0;
            Method *ml = class_copyMethodList(cc, &mc);
            for (unsigned int i = 0; i < mc; i++) {
                NSString *sel = NSStringFromSelector(method_getName(ml[i]));
                if (!all) {
                    NSString *low = sel.lowercaseString ?: @"";
                    BOOL keep = NO;
                    for (NSString *kw in @[@"image", @"icon", @"activity", @"share", @"config", @"bundle",
                                           @"fetch", @"load", @"identifier", @"descriptor", @"prepare",
                                           @"tint", @"render", @"display", @"provider"]) {
                        if ([low rangeOfString:kw].location != NSNotFound) { keep = YES; break; }
                    }
                    if (!keep) continue;
                }
                NSString *mark = isMeta ? @"+" : @"-";
                if (lvl > 0) mark = [mark stringByAppendingString:@"^"];
                NSString *sig = [mark stringByAppendingString:sel];
                if (![ms containsObject:sig]) [ms addObject:sig];
                if (ms.count >= maxSel) break;
            }
            if (ml) free(ml);
            if (ms.count >= maxSel) break;
        }
        if (ms.count >= maxSel) break;
        cur = class_getSuperclass(cur);
        lvl++;
    }
    return ms.count ? [ms componentsJoinedByString:@"; "] : @"(无匹配)";
}

static NSString *LKTShareClassDumpText(void) {
    NSMutableString *out = [NSMutableString string];
    // 1) 关键类完整方法表（不按关键字过滤）
    NSArray<NSString *> *fullCls = @[
        @"SFUIActivityImageProvider", @"SFUIActivityImageRequest", @"SFUIImageProvider",
        @"SHSheetActivityItemsManager", @"UISUIActivityConfiguration",
        @"_UIActivityBundleHelper", @"_UIActivityBundleImageConfiguration",
        @"_UIActivityApplicationExtensionDiscovery", @"_UIActivityResourceLoader",
        @"ISIcon", @"ISBundleIdentifierIcon", @"ISIconCache", @"ISIconFactory",
        @"ISImageDescriptor", @"ISConcreteIcon"
    ];
    NSUInteger total = 0;
    for (NSString *ns in fullCls) {
        Class c = NSClassFromString(ns);
        if (!c) continue;
        NSString *line = [NSString stringWithFormat:@"%@<%s>: %@\n", ns, class_getName(class_getSuperclass(c) ?: c),
                          LKTShareMethodSummary(c, YES, 80)];
        if (line.length > 1400) line = [[line substringToIndex:1400] stringByAppendingString:@"...\n"];
        if (total + line.length > 7800) { [out appendString:@"...(fullCls truncated)\n"]; break; }
        [out appendString:line]; total += line.length;
    }
    // 2) UIActivity 家族/分享界面类：只列 image/icon/activity/share 等关键方法
    NSArray<NSString *> *keyCls = @[
        @"UIActivity", @"UIActivityViewController", @"UIActivityContentViewController",
        @"SHSheetContentViewController", @"SHSheetSceneViewController", @"SHSheetContentDataSource",
        @"SHSheetViewModel", @"SUIHostActivityProxy", @"SUIHostActivityProxy_ActionCategory",
        @"SUIHostActivityProxy_ShareCategory", @"UIActivityActionCell", @"UIActivityGroupViewController",
        @"UIActivityContentTitleView", @"LSDocumentProxy"
    ];
    for (NSString *ns in keyCls) {
        Class c = NSClassFromString(ns);
        if (!c) continue;
        NSString *line = [NSString stringWithFormat:@"%@: %@\n", ns, LKTShareMethodSummary(c, NO, 70)];
        if (total + line.length > 10500) { [out appendString:@"...(keyCls truncated)\n"]; break; }
        [out appendString:line]; total += line.length;
    }
    // 3) UIActivity 的全部已加载子类（找出真正实现 activityImage 的类）
    @try {
        NSMutableArray<NSString *> *subs = [NSMutableArray array];
        Class base = NSClassFromString(@"UIActivity");
        unsigned int num = 0;
        Class *classes = objc_copyClassList(&num);
        if (classes) {
            for (unsigned int i = 0; i < num; i++) {
                Class c = classes[i];
                Class sc = class_getSuperclass(c);
                int guard = 0;
                BOOL isSub = NO;
                while (sc && guard < 8) {
                    if (sc == base) { isSub = (c != base); break; }
                    sc = class_getSuperclass(sc); guard++;
                }
                if (isSub) [subs addObject:NSStringFromClass(c)];
            }
            free(classes);
        }
        [subs sortUsingSelector:@selector(compare:)];
        [out appendFormat:@"UIActivitySubs(%lu)=%@\n", (unsigned long)subs.count,
                          [subs componentsJoinedByString:@","]];
        for (NSString *cn in subs) {
            if (total > 12500) break;
            Class c = NSClassFromString(cn);
            if (!c) continue;
            NSString *imgSel = LKTShareMethodSummary(c, NO, 16);
            if ([imgSel isEqualToString:@"(无匹配)"]) continue;
            NSString *line = [NSString stringWithFormat:@"sub:%@: %@\n", cn, imgSel];
            [out appendString:line]; total += line.length;
        }
    } @catch (NSException *e) { (void)e; }
    // 4) ISImageDescriptor 相关类（区分顶部/动作请求的参数）
    @try {
        NSMutableArray<NSString *> *dsCls = [NSMutableArray array];
        unsigned int num = 0;
        Class *classes = objc_copyClassList(&num);
        if (classes) {
            for (unsigned int i = 0; i < num; i++) {
                const char *n = class_getName(classes[i]);
                if (n && strstr(n, "ISImageDescriptor")) [dsCls addObject:[NSString stringWithUTF8String:n]];
            }
            free(classes);
        }
        [dsCls sortUsingSelector:@selector(compare:)];
        [out appendFormat:@"dsCls=%@\n", [dsCls componentsJoinedByString:@","]];
    } @catch (NSException *e) { (void)e; }
    if (gShareVCChain.length > 0) [out appendFormat:@"vcChain=%@\n", gShareVCChain];
    return out.length > 14000 ? [out substringToIndex:14000] : out;
}
static void LKTScheduleShareClassDump(void) {
    static BOOL sDone = NO;
    if (sDone || gCoreProc || !gShareTraceEnabled) return;
    sDone = YES;
    @try {
        NSMutableArray<NSString *> *chain = [NSMutableArray array];
        UIWindow *keyWin = nil;
        for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
            if (![sc isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)sc).windows) {
                if (w.isKeyWindow) { keyWin = w; break; }
                if (!keyWin) keyWin = w;
            }
            if (keyWin.isKeyWindow) break;
        }
        if (keyWin) [chain addObject:NSStringFromClass([keyWin class])];
        UIViewController *vc = keyWin.rootViewController;
        int d = 0;
        while (vc && d < 8) {
            [chain addObject:NSStringFromClass([vc class])];
            UIViewController *next = vc.presentedViewController;
            if (!next && vc.childViewControllers.count > 0) next = vc.childViewControllers.firstObject;
            vc = next; d++;
        }
        gShareVCChain = [chain componentsJoinedByString:@" > "];
    } @catch (NSException *e) { gShareVCChain = @"(chain exception)"; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
        @autoreleasepool {
            NSString *d = nil;
            @try { d = LKTShareClassDumpText(); } @catch (NSException *e) { d = @"(dump exception)"; }
            gShareClsDump = d;
            LKTWriteAppDiag(@"sharecls");
        }
    });
}

%group ShareVCHooks
// v1.7.103：分享面板是懒加载的（ShareSheet/ShareUI 类在首次弹出时才注册），
// 旧版安装定时器只在进程启动后 60 秒内重试，App 常驻后打开分享面板时
// _UIActivityBundleImageConfiguration / SUIHostActivityProxy 已加载但 hook 从未安装，
// 导致相册等 App 分享面板应用行全是原生图标。
// 这里在 UIActivityViewController 创建/显示时立刻补装 hook，并在面板显示期间
// 用 50ms 短时定时器持续补装（最多 10 秒），确定所有懒加载类都被挂上。
%hook UIActivityViewController
- (instancetype)initWithActivityItems:(NSArray *)activityItems applicationActivities:(NSArray *)applicationActivities {
    if (gEnabled) LKTInstallShareHooksAllProcess();
    id r = %orig;
    if (gEnabled) {
        LKTInstallShareHooksAllProcess();
        LKTStartShareBurstTimer();
    }
    return r;
}
- (void)viewDidLoad {
    if (gEnabled) LKTInstallShareHooksAllProcess();
    %orig;
}
- (void)viewWillAppear:(BOOL)animated {
    if (gEnabled) {
        LKTInstallShareHooksAllProcess();
        LKTStartShareBurstTimer();
    }
    LKTScheduleShareClassDump();
    %orig;
}
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    LKTStopShareBurstTimer();
}
%end

%end

%group AppProxyHooks
// v1.7.49：分享面板等系统界面通过 LSApplicationProxy 取 App 图标（含主题图标与遮罩）
%hook LSApplicationProxy
- (UIImage *)_applicationIconImageForFormat:(NSInteger)format precomposed:(BOOL)precomposed idiom:(NSInteger)idiom scale:(CGFloat)scale {
    // v1.7.133：format>=8 按调用栈/原生图尺寸区分顶部应用行主题图标与动作行原生字形。
    NSString *pbid0 = nil;
    @try {
        id bv = [(id)self valueForKey:@"bundleIdentifier"];
        if ([bv isKindOfClass:[NSString class]]) pbid0 = (NSString *)bv;
    } @catch (NSException *e) { (void)e; }
    if (tLKTInHook || tLKTActionIconPath) {
        LKTShareIconCallTrace(@"appProxy:guarded", format, pbid0);
        LKTShareGuardTrace(@"appProxy", format, pbid0, tLKTActionIconPath);
        return %orig;
    }
    LKTShareIconCallTrace(@"appProxy", format, pbid0);
    LKTHookTagGuard _tagGuard("appProxy", format);
    // v1.7.143：分享面板顶部应用行可能用扩展代理取宿主 App 图标，扩展 ID 不允许直接放行
    LKTStat([NSString stringWithFormat:@"ui.proxyFmtSeen%ld:", (long)format], YES);
    if (format >= 8) {
        UIImage *preOrig = nil;
        NSString *tbid = nil;
        @try {
            id bv = [(id)self valueForKey:@"bundleIdentifier"];
            if ([bv isKindOfClass:[NSString class]]) tbid = (NSString *)bv;
            preOrig = %orig;
        } @catch (NSException *e) { preOrig = nil; }
        if (LKTShareBigFormatShouldBypass(preOrig, format, @"appProxy", tbid)) {
            LKTStat([NSString stringWithFormat:@"ui.proxyFmtSkip%ld:", (long)format], YES);
            return preOrig;
        }
    }
    LKTReentryGuard _lktGuard;
    LKTNoProbeGuard _lktNoProbe;
    if (gEnabled && !tLKTLoading && !gPanelBypass) {
        NSString *bid = nil;
        @try { bid = [(id)self valueForKey:@"bundleIdentifier"]; } @catch (NSException *e) { (void)e; }
        if (![bid isKindOfClass:[NSString class]]) bid = nil;
        UIImage *t = LKTThemedAppRowIconForIdentifier(bid);
        LKTStat(@"ui.proxyAppIcon:", t != nil);
        if (t) {
            if (gLightProcess) {
                UIImage *orig = LKTAllowLightOrigLookup(t.size) ? %orig : nil;
                if (orig && orig.size.width > 0 && orig.size.height > 0 &&
                    (fabs(t.size.width - orig.size.width) > 0.5 || fabs(t.size.height - orig.size.height) > 0.5))
                    return LKTScaleToFitSize(t, orig.size);
                return t;
            }
            UIImage *orig = %orig;
            if (orig && orig.size.width > 0 && orig.size.height > 0 &&
                (fabs(t.size.width - orig.size.width) > 0.5 || fabs(t.size.height - orig.size.height) > 0.5))
                return LKTScaleToFitSize(t, orig.size);
            if (orig && orig.size.width > 0.5 && orig.size.height > 0.5) return t;
            // v1.7.119：原图为空时也不让超大主题图直接透出，避免设置/电池行高被撑大
            if (t.size.width > 64.5 || t.size.height > 64.5)
                return LKTScaleToFitSize(t, CGSizeMake(60.0, 60.0)) ?: t;
            return t;
        }
    }
    return %orig;
}
%end
%end

%group IconEditHooks
%hook SBIconView
// v1.7.152：编辑（抖动）模式下双击图标 → 打开图标替换面板。
// 不再依赖 setEditing:animated: + 自定义手势，直接读 UITouch.tapCount。
- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event {
    %orig;
    if (!gEnabled || gPanelBypass) return;
    @try {
        if (!LKTIconViewIsEditing(self)) return;
        UITouch *touch = [touches anyObject];
        if (!touch || touch.tapCount != 2) return;
        // 忽略 Dock 建议栏图标
        UIView *sup = [(UIView *)self superview];
        if (sup && [NSStringFromClass([sup class]) isEqualToString:@"SBDockSuggestionsIconListView"]) return;
        NSString *bid = LKTBundleIDFromIconView(self);
        if (bid.length == 0) return;
        [[LKTIconEditHelper shared] openIconPickerForBundle:bid];
    } @catch (NSException *e) { (void)e; }
}
%end
%end

%group IconEditLibraryHooks
%hook SBHLibraryPodFolderController
// v1.7.152：App 资源库 / 文件夹控制器 iconViewDidHandleTap: 的双击判定
// （iOS 15/16 上部分图标点击不走 SBIconView touchesBegan，走该 delegate 回调）。
- (void)viewWillAppear:(BOOL)animated {
    %orig;
    objc_setAssociatedObject(self, &kLKTLastTapAppKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &kLKTLastTapTimeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (void)iconViewDidHandleTap:(id)iconView {
    %orig;
    if (!gEnabled || gPanelBypass) return;
    @try {
        if (!LKTIconViewIsEditing(self)) return;
        NSString *bid = LKTBundleIDFromIconView(iconView);
        if (bid.length == 0) return;
        NSDate *last = objc_getAssociatedObject(self, &kLKTLastTapTimeKey);
        NSString *lastBid = objc_getAssociatedObject(self, &kLKTLastTapAppKey);
        NSDate *now = [NSDate date];
        if ([last isKindOfClass:[NSDate class]] && [lastBid isKindOfClass:[NSString class]] &&
            [lastBid isEqualToString:bid] && [now timeIntervalSinceDate:last] <= 0.35) {
            objc_setAssociatedObject(self, &kLKTLastTapAppKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(self, &kLKTLastTapTimeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [[LKTIconEditHelper shared] openIconPickerForBundle:bid];
        } else {
            objc_setAssociatedObject(self, &kLKTLastTapAppKey, bid, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(self, &kLKTLastTapTimeKey, now, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    } @catch (NSException *e) { (void)e; }
}
%end
%end

%group PrefsVCHooks
%hook PSUIPrefsListController
// 同 initWithContentsOfFile:，init 家族 hook 必须绕过 ARC 的 +0 返回约定，避免多释放
- (void *)init {
    void *r = %orig;
    LKTInstallSettingsHooks();
    return r;
}
- (void)viewDidLoad {
    %orig;
    LKTInstallSettingsHooks();
}
%end
%end

// v1.7.115：Preferences 点击“低调系统主题”闪退兜底。
// 崩溃栈：-[PSListController controllerForSpecifier:] 内抛出 NSInvalidArgumentException
// （对象不识别 selector，栈中还夹着 AppProtect.dylib），导致 Preferences 以 SIGABRT 退出。
// 仅在设置进程安装：捕获构造异常并记录原因；若正是本插件设置入口则直接创建 LKTRootController
// 返回，绕开异常让设置页正常打开；其它 specifier 的异常仍原样抛出。
static NSString *LKTSpecifierStringValue(id spec, NSString *key) {
    if (!spec || key.length == 0) return nil;
    @try {
        SEL pk = NSSelectorFromString(@"propertyForKey:");
        if ([spec respondsToSelector:pk]) {
            id v = ((id (*)(id, SEL, id))objc_msgSend)(spec, pk, key);
            if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
        }
    } @catch (NSException *e) { (void)e; }
    @try {
        id v = [spec valueForKey:key];
        if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
    } @catch (NSException *e) { (void)e; }
    @try {
        id props = [spec valueForKey:@"properties"];
        if ([props isKindOfClass:[NSDictionary class]]) {
            id v = ((NSDictionary *)props)[key];
            if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
        }
    } @catch (NSException *e) { (void)e; }
    return nil;
}

static void LKTPrefsGuardLog(NSString *msg) {
    if (msg.length == 0) return;
    @try {
        NSString *dir = @"/var/jb/Library/LowKeyTheme/diag";
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        NSString *p = [dir stringByAppendingPathComponent:@"crash_exception.txt"];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:p];
        if (!fh) {
            [[NSFileManager defaultManager] createFileAtPath:p contents:nil attributes:nil];
            fh = [NSFileHandle fileHandleForWritingAtPath:p];
        }
        if (fh) {
            [fh seekToEndOfFile];
            [fh writeData:[msg dataUsingEncoding:NSUTF8StringEncoding]];
            [fh closeFile];
        }
    } @catch (NSException *e) { (void)e; }
}

// v1.7.116：判断 specifier 是否指向本插件的设置根控制器 LKTRootController。
static BOOL LKTIsLowKeyThemeSpecifier(id specifier) {
    if (!specifier) return NO;
    @try {
        Class cls = NSClassFromString(@"LKTRootController");
        id dc = [specifier valueForKey:@"detailControllerClass"];
        if (cls && dc == cls) return YES;
    } @catch (NSException *e) { (void)e; }
    NSString *detail = LKTSpecifierStringValue(specifier, @"detail") ?: @"";
    NSString *bundle = LKTSpecifierStringValue(specifier, @"bundle") ?: @"";
    if ([detail rangeOfString:@"LKTRootController"].location != NSNotFound) return YES;
    if ([bundle rangeOfString:@"LowKeyThemePrefs" options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    return NO;
}

// v1.7.116：自己创建并配置 LKTRootController（绕开 PSListController controllerForSpecifier:
// 内对新控制器发送 setExtendedLayoutIncludesOpaqueBars: 时对象类型异常的环境问题）。
static id LKTCreateLowKeyRootController(id specifier, id host) {
    @try {
        Class cls = NSClassFromString(@"LKTRootController");
        if (!cls) {
            // 入口 bundle 还没被 PreferenceLoader 加载时兜底尝试加载
            NSBundle *b = [NSBundle bundleWithPath:@"/var/jb/Library/PreferenceBundles/LowKeyThemePrefs.bundle"];
            if (b) [b load];
            cls = NSClassFromString(@"LKTRootController");
        }
        if (!cls) return nil;
        id c = [[cls alloc] init];
        if (!c) return nil;
        // 按 PSListController 正常流程补齐 rootController / parentController / specifier
        @try {
            id rc = nil;
            @try { rc = [host valueForKey:@"rootController"]; } @catch (NSException *e1) { (void)e1; }
            if (!rc) rc = host;
            [c setValue:rc forKey:@"rootController"];
        } @catch (NSException *e) { (void)e; }
        @try { [c setValue:host forKey:@"parentController"]; } @catch (NSException *e) { (void)e; }
        @try { [c setValue:specifier forKey:@"specifier"]; } @catch (NSException *e) { (void)e; }
        return c;
    } @catch (NSException *e) { return nil; }
}

%group PrefsCrashGuardHooks
%hook PSListController
- (id)controllerForSpecifier:(id)specifier {
    // v1.7.116：本插件入口直接自建控制器，不进入 PSListController 原流程，
    // 避免其向错误对象发送 setExtendedLayoutIncludesOpaqueBars: 导致闪退。
    if ([gProcName isEqualToString:@"Preferences"] && LKTIsLowKeyThemeSpecifier(specifier)) {
        @try {
            id c = LKTCreateLowKeyRootController(specifier, self);
            if (c) return c;
        } @catch (NSException *e) { (void)e; }
    }
    @try {
        return %orig;
    } @catch (NSException *e) {
        NSString *detail = LKTSpecifierStringValue(specifier, @"detail") ?: @"";
        NSString *bundle = LKTSpecifierStringValue(specifier, @"bundle") ?: @"";
        if ([gProcName isEqualToString:@"Preferences"]) {
            LKTPrefsGuardLog([NSString stringWithFormat:
                @"\n=== controllerForSpecifier caught detail=%@ bundle=%@ ===\nreason=%@\nstack=%@\n",
                detail, bundle, e.reason, e.callStackSymbols]);
            if (LKTIsLowKeyThemeSpecifier(specifier)) {
                @try {
                    id c = LKTCreateLowKeyRootController(specifier, self);
                    if (c) return c;
                } @catch (NSException *e2) { (void)e2; }
            }
        }
        @throw e;
    }
}
%end
// v1.7.116：兜底保护 PSViewController 的 viewDidLoad（其内部会调用 [[self rootController]
// logSettingsPath]；AppProtect/OSTweaks 把 rootController 换成 OSTweaksListController 后
// 该 selector 不存在会直接闪退）。任何控制器调用 super 时都不再因这一步崩溃。
%hook PSViewController
- (void)viewDidLoad {
    @try {
        %orig;
    } @catch (NSException *e) {
        if ([gProcName isEqualToString:@"Preferences"]) {
            LKTPrefsGuardLog([NSString stringWithFormat:
                @"\n=== PSViewController viewDidLoad caught ===\nreason=%@\nstack=%@\n",
                e.reason, e.callStackSymbols]);
        }
    }
}
%end
%end

// ================= v1.7.118：设置/电池列表"歪歪扭扭、图标大小不一"兼容修复 =================
// 视频诊断：设置首页 App 列表、电池用量列表滚动时，新进入视野的整行内容（图标+文字）
// 被施加旋转/缩放 CGAffineTransform 飞入（旋转约 60~110°、放大/缩小），黑屏外弹；
// 滚动停止后又恢复正常。这是列表滚动动效类插件（hook
// UITableView _createPreparedCellForGlobalRow: 后对 cell 设置
// CGAffineTransform(rotationAngle: 360) / scale 等动画）造成的，
// 并非主题图标素材尺寸问题：本插件在设置进程里不设置任何 UIView/CALayer transform。
// 为避免设置 App 内列表继续歪斜，这里仅在 Preferences 进程对表格 cell 及其直接子视图
// （contentView / accessory）屏蔽非单位变换，保留系统原生的整齐列表排版；
// 其它 App 与 SpringBoard 的动效不受影响。
static BOOL LKTIsPrefsTableCellChrome(UIView *v) {
    if (!v) return NO;
    Class cellCls = NSClassFromString(@"UITableViewCell");
    if (!cellCls) return NO;
    @try {
        if ([v isKindOfClass:cellCls]) return YES;
        UIView *sup = v.superview;
        if (sup && [sup isKindOfClass:cellCls]) return YES;
    } @catch (NSException *e) { (void)e; }
    return NO;
}

%group PrefsListAnimGuardHooks
%hook UIView
- (void)setTransform:(CGAffineTransform)transform {
    // v1.7.120：绝大多数 setTransform: 都是单位矩阵，直接放行，避免列表滚动时每次调用都做类判断。
    if (CGAffineTransformIsIdentity(transform)) {
        %orig(transform);
        return;
    }
    @try {
        // 仅在 cell 及其直接子视图（contentView 等）上拦截第三方列表动效的旋转/缩放。
        static Class sPrefsCellCls = Nil;
        if (!sPrefsCellCls) sPrefsCellCls = NSClassFromString(@"UITableViewCell");
        Class cellCls = sPrefsCellCls;
        if (cellCls) {
            UIView *sv = self.superview;
            if ([self isKindOfClass:cellCls] || (sv && [sv isKindOfClass:cellCls])) {
                %orig(CGAffineTransformIdentity);
                return;
            }
        }
    } @catch (NSException *e) { (void)e; }
    %orig(transform);
}
%end
%end

// ================= 全局分割线去除（神秘功能） =================
// 目标：隐藏/去除系统弹窗（UIAlertController/操作表）、长按菜单（ContextMenu/EditMenu）、
// 分享面板、列表与导航/标签栏等 UI 中的分割线（hairline/separator）。
// 实现：
//  1) hook UIView -didAddSubview:，按类名识别各类 Separator/Hairline/Divider 视图并隐藏；
//  2) hook UIAlertController/UIActivityViewController/UINavigationBar/UITabBar 布局后递归排查；
//  3) hook UITableView -setSeparatorStyle: 强制 None，关闭时恢复原值；
//  4) 支持开关实时切换：已显示的视图记录原 hidden/alpha 以便关闭时恢复。
// 仅在开关开启时工作，关闭时 hook 直接放行，对系统无额外影响。
static char kLKTSepHiddenKey;
static char kLKTSepAlphaKey;
static char kLKTSepScheduledKey;
static char kLKTSepTableStyleKey;
static char kLKTSepLayerHiddenKey;

static BOOL LKTStrHasTokenCI(const char *hay, const char *tok) {
    if (!hay || !tok || !*tok) return NO;
    size_t tl = strlen(tok);
    for (const char *p = hay; *p; p++) {
        size_t i = 0;
        while (i < tl && p[i] && tolower((unsigned char)p[i]) == (unsigned char)tok[i]) i++;
        if (i == tl) return YES;
    }
    return NO;
}

static BOOL LKTIsSeparatorClassName(const char *cn) {
    if (!cn) return NO;
    return LKTStrHasTokenCI(cn, "separator") || LKTStrHasTokenCI(cn, "hairline") ||
           LKTStrHasTokenCI(cn, "divider") || LKTStrHasTokenCI(cn, "barbackgroundshadow") ||
           LKTStrHasTokenCI(cn, "navigationbarshadow") || LKTStrHasTokenCI(cn, "tabbarshadow") ||
           LKTStrHasTokenCI(cn, "shadowimage") || LKTStrHasTokenCI(cn, "shadowview");
}

static BOOL LKTIsPopupContainerClassName(const char *cn) {
    if (!cn) return NO;
    return LKTStrHasTokenCI(cn, "alertcontroller") || LKTStrHasTokenCI(cn, "contextmenu") ||
           LKTStrHasTokenCI(cn, "editmenu") || LKTStrHasTokenCI(cn, "activitylist") ||
           LKTStrHasTokenCI(cn, "sharesheet") || LKTStrHasTokenCI(cn, "sharepanel") ||
           LKTStrHasTokenCI(cn, "actionsheet") || LKTStrHasTokenCI(cn, "popover");
}

// 自定义弹窗/面板常用普通 UIView 或私有子类画 1px 细线，且可能使用竖向分割线。
// 因此不再要求类名，也不要求一定是 UIView；只要长宽比呈细线且不是交互控件就隐藏。
static CGFloat LKTSeparatorHairlineThreshold(void) {
    CGFloat scale = 0.0;
    @try { scale = [UIScreen mainScreen].scale; } @catch (NSException *e) { (void)e; }
    if (scale <= 0.0) scale = 2.0;
    return MAX(1.25, (1.0 / scale) + 0.25);
}

static BOOL LKTViewIsThinSeparatorLine(UIView *v) {
    if (!v) return NO;
    CGRect b = v.bounds;
    CGFloat w = b.size.width;
    CGFloat h = b.size.height;
    if (w <= 0.0 || h <= 0.0) return NO;
    CGFloat limit = LKTSeparatorHairlineThreshold();
    BOOL horizontal = (h <= limit && w >= 24.0);
    BOOL vertical = (w <= limit && h >= 24.0);
    if (!horizontal && !vertical) return NO;

    // 避免误伤滑杆、开关、进度条、按钮等本身很窄的交互控件。
    const char *cn = class_getName(object_getClass(v));
    if (LKTStrHasTokenCI(cn, "button") || LKTStrHasTokenCI(cn, "switch") ||
        LKTStrHasTokenCI(cn, "slider") || LKTStrHasTokenCI(cn, "stepper") ||
        LKTStrHasTokenCI(cn, "progress") || LKTStrHasTokenCI(cn, "activityindicator") ||
        LKTStrHasTokenCI(cn, "textfield") || LKTStrHasTokenCI(cn, "textview")) {
        return NO;
    }
    // 真正的分割线通常没有子视图；有子视图的窄容器保留，避免破坏复杂控件。
    if (v.subviews.count > 0 && !LKTIsSeparatorClassName(cn)) return NO;
    return YES;
}

static void LKTSeparatorMarkHidden(UIView *v) {
    if (!v) return;
    @try {
        if (!objc_getAssociatedObject(v, &kLKTSepHiddenKey)) {
            objc_setAssociatedObject(v, &kLKTSepHiddenKey, @(v.hidden ? 1 : 0),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(v, &kLKTSepAlphaKey, @(v.alpha),
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (!v.hidden) v.hidden = YES;
        if (v.alpha != 0.0) v.alpha = 0.0;
    } @catch (NSException *e) { (void)e; }
}

static void LKTSeparatorRestoreView(UIView *v) {
    if (!v) return;
    @try {
        NSNumber *h = objc_getAssociatedObject(v, &kLKTSepHiddenKey);
        if (!h) return;
        NSNumber *a = objc_getAssociatedObject(v, &kLKTSepAlphaKey);
        v.hidden = h.boolValue;
        v.alpha = a ? (CGFloat)a.doubleValue : 1.0;
        objc_setAssociatedObject(v, &kLKTSepHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(v, &kLKTSepAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } @catch (NSException *e) { (void)e; }
}

static void LKTSeparatorHideLayers(CALayer *layer, NSInteger depth) {
    if (!layer || depth > 12) return;
    CGFloat limit = LKTSeparatorHairlineThreshold();
    for (CALayer *sub in layer.sublayers) {
        if (!sub) continue;
        CGRect b = sub.bounds;
        BOOL horizontal = (b.size.height > 0.0 && b.size.height <= limit && b.size.width >= 24.0);
        BOOL vertical = (b.size.width > 0.0 && b.size.width <= limit && b.size.height >= 24.0);
        if ((horizontal || vertical) && !sub.hidden) {
            if (!objc_getAssociatedObject(sub, &kLKTSepLayerHiddenKey)) {
                objc_setAssociatedObject(sub, &kLKTSepLayerHiddenKey, @(sub.hidden),
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            sub.hidden = YES;
        }
        LKTSeparatorHideLayers(sub, depth + 1);
    }
}

static void LKTSeparatorRestoreLayers(CALayer *layer, NSInteger depth) {
    if (!layer || depth > 12) return;
    for (CALayer *sub in layer.sublayers) {
        if (!sub) continue;
        NSNumber *wasHidden = objc_getAssociatedObject(sub, &kLKTSepLayerHiddenKey);
        if (wasHidden) {
            sub.hidden = wasHidden.boolValue;
            objc_setAssociatedObject(sub, &kLKTSepLayerHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        LKTSeparatorRestoreLayers(sub, depth + 1);
    }
}

static void LKTSeparatorHideInTree(UIView *root, BOOL popup, NSInteger depth) {
    if (!root || depth > 12) return;
    NSArray<UIView *> *subs = root.subviews;
    if (subs.count == 0) return;
    for (UIView *sub in subs) {
        if (!sub) continue;
        const char *cn = class_getName(object_getClass(sub));
        if (LKTIsSeparatorClassName(cn) || LKTViewIsThinSeparatorLine(sub)) {
            LKTSeparatorMarkHidden(sub);
        }
        LKTSeparatorHideLayers(sub.layer, 0);
        LKTSeparatorHideInTree(sub, popup, depth + 1);
    }
}

static void LKTSeparatorRestoreInTree(UIView *root, NSInteger depth) {
    if (!root || depth > 12) return;
    NSArray<UIView *> *subs = root.subviews;
    if (subs.count == 0) return;
    for (UIView *sub in subs) {
        if (!sub) continue;
        LKTSeparatorRestoreView(sub);
        LKTSeparatorRestoreLayers(sub.layer, 0);
        LKTSeparatorRestoreInTree(sub, depth + 1);
    }
}

static void LKTSeparatorApplyTables(UIView *root, BOOL enable, NSInteger depth) {
    if (!root || depth > 15) return;
    @try {
        if ([root isKindOfClass:[UITableView class]]) {
            UITableView *tv = (UITableView *)root;
            if (enable) {
                if (tv.separatorStyle != UITableViewCellSeparatorStyleNone) {
                    UITableViewCellSeparatorStyle cur = tv.separatorStyle;
                    objc_setAssociatedObject(tv, &kLKTSepTableStyleKey, @(cur),
                                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    tv.separatorStyle = UITableViewCellSeparatorStyleNone;
                }
            } else {
                NSNumber *orig = objc_getAssociatedObject(tv, &kLKTSepTableStyleKey);
                if (orig) {
                    objc_setAssociatedObject(tv, &kLKTSepTableStyleKey, nil,
                                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    tv.separatorStyle = (UITableViewCellSeparatorStyle)[orig integerValue];
                }
            }
        }
    } @catch (NSException *e) { (void)e; }
    for (UIView *sub in root.subviews) LKTSeparatorApplyTables(sub, enable, depth + 1);
}

static void LKTSeparatorHandleAddedSubview(UIView *sub) {
    if (!sub || !gRemoveSeparators) return;
    const char *cn = class_getName(object_getClass(sub));
    if (LKTIsSeparatorClassName(cn) || LKTViewIsThinSeparatorLine(sub)) {
        LKTSeparatorMarkHidden(sub);
    }

    // 自定义面板不一定有 Alert/ActionSheet/Popover 之类类名。
    // 对较大的新容器延迟扫描一次，覆盖“先加入容器、随后才创建子视图”的第三方面板。
    CGRect b = sub.bounds;
    BOOL largeContainer = (b.size.width >= 160.0 && b.size.height >= 80.0 && sub.subviews.count > 0);
    if (LKTIsPopupContainerClassName(cn) || largeContainer) {
        if (objc_getAssociatedObject(sub, &kLKTSepScheduledKey)) return;
        objc_setAssociatedObject(sub, &kLKTSepScheduledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        __weak UIView *weakSub = sub;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (gRemoveSeparators && weakSub) LKTSeparatorHideInTree(weakSub, YES, 0);
        });
    }
}

static void LKTSeparatorApplyToWindowsMain(BOOL enable) {
    @try {
        NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
        for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
            if ([sc isKindOfClass:[UIWindowScene class]]) {
                [windows addObjectsFromArray:((UIWindowScene *)sc).windows];
            }
        }
        for (UIWindow *w in windows) {
            if (enable) LKTSeparatorHideInTree(w, NO, 0);
            else LKTSeparatorRestoreInTree(w, 0);
            LKTSeparatorApplyTables(w, enable, 0);
        }
    } @catch (NSException *e) { (void)e; }
}

static void LKTRefreshSeparatorsAfterToggle(BOOL enabled) {
    dispatch_async(dispatch_get_main_queue(), ^{
        @autoreleasepool { LKTSeparatorApplyToWindowsMain(enabled); }
    });
}

%group SeparatorHooks
%hook UIView
- (void)didAddSubview:(UIView *)subview {
    %orig;
    if (gRemoveSeparators && subview) LKTSeparatorHandleAddedSubview(subview);
}
%end
%hook UITableView
- (void)setSeparatorStyle:(UITableViewCellSeparatorStyle)style {
    if (gRemoveSeparators && style != UITableViewCellSeparatorStyleNone) {
        objc_setAssociatedObject(self, &kLKTSepTableStyleKey, @(style),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        style = UITableViewCellSeparatorStyleNone;
    } else if (!gRemoveSeparators) {
        objc_setAssociatedObject(self, &kLKTSepTableStyleKey, nil,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    %orig(style);
}
- (void)layoutSubviews {
    %orig;
    if (gRemoveSeparators) {
        LKTSeparatorApplyTables(self, YES, 0);
        LKTSeparatorHideInTree(self, NO, 0);
    }
}
%end
%hook UICollectionView
- (void)layoutSubviews {
    %orig;
    if (gRemoveSeparators) LKTSeparatorHideInTree(self, YES, 0);
}
%end
%hook UIAlertController
- (void)viewDidLayoutSubviews {
    %orig;
    if (gRemoveSeparators) LKTSeparatorHideInTree(self.view, YES, 0);
}
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (gRemoveSeparators) LKTSeparatorHideInTree(self.view, YES, 0);
}
%end
%hook UIActivityViewController
- (void)viewDidLayoutSubviews {
    %orig;
    if (gRemoveSeparators) LKTSeparatorHideInTree(self.view, YES, 0);
}
%end
%hook UINavigationBar
- (void)layoutSubviews {
    %orig;
    if (gRemoveSeparators) LKTSeparatorHideInTree(self, NO, 0);
}
%end
%hook UITabBar
- (void)layoutSubviews {
    %orig;
    if (gRemoveSeparators) LKTSeparatorHideInTree(self, NO, 0);
}
%end
%end // SeparatorHooks

static void LKTInstallSeparatorHooks(void) {
    if (gSeparatorHooksInited) return;
    if (!objc_getClass("UIView") || !objc_getClass("UITableView") ||
        !objc_getClass("UIAlertController") || !objc_getClass("UIActivityViewController") ||
        !objc_getClass("UINavigationBar") || !objc_getClass("UITabBar")) return;
    %init(SeparatorHooks);
    gSeparatorHooksInited = YES;
}

// 延迟安装设置/系统 UI hook：iOS 16 的 Preferences 进程里 PSTableCell/PKIconImageCache
// 可能在 dylib 构造时尚未注册；改用主队列定时器反复尝试（类出现即挂钩），
// 不再强行动 dlopen 私有框架（避免和其它注入设置的插件抢初始化）。
static void LKTInstallSettingsHooks(void) {
    // v1.7.115：设置进程 controllerForSpecifier 闪退兜底（仅 Preferences 安装）
    if (!gPrefsCrashGuardHooksInited && [gProcName isEqualToString:@"Preferences"] &&
        objc_getClass("PSListController") != NULL) {
        %init(PrefsCrashGuardHooks);
        gPrefsCrashGuardHooksInited = YES;
    }
    // v1.7.118：设置/电池列表滚动动效旋转缩放屏蔽，仅 Preferences 安装
    if (!gPrefsListAnimGuardInited && [gProcName isEqualToString:@"Preferences"] &&
        objc_getClass("UITableViewCell") != NULL) {
        %init(PrefsListAnimGuardHooks);
        gPrefsListAnimGuardInited = YES;
    }
    if (!gCoreUIHooksInited && (objc_getClass("CUINamedImage") != NULL || objc_getClass("CUIThemeRendition") != NULL)) {
        %init(CoreUIHooks);
        gCoreUIHooksInited = YES;
    }
    if (!gSettingsIconHooksInited && objc_getClass("PKIconImageCache") != NULL) {
        %init(SettingsIconHooks);
        gSettingsIconHooksInited = YES;
    }
    if (!gTableCellHooksInited && objc_getClass("PSTableCell") != NULL) {
        %init(TableCellHooks);
        gTableCellHooksInited = YES;
    }
    if (!gPrefsVCHooksInited && objc_getClass("PSUIPrefsListController") != NULL) {
        %init(PrefsVCHooks);
        gPrefsVCHooksInited = YES;
    }
    if (!gExtraUIKitHooksInited && objc_getClass("UISwitchModernVisualElement") != NULL) {
        if (objc_getClass("UISlider") != NULL && objc_getClass("UIActivity") != NULL) {
            %init(ExtraUIKitHooks);
            gExtraUIKitHooksInited = YES;
        }
    }
    // v1.7.97：ShareUIHooks 移到 LKTInstallShareHooksAllProcess() 统一管理（所有进程安装）
    if (!gEditControlHooksInited && objc_getClass("UITableViewCellEditControl") != NULL) {
        %init(EditControlHooks);
        gEditControlHooksInited = YES;
    }
}

// v1.7.97：分享面板顶部应用行图标 hook 的通用安装（所有进程，含宿主 App 进程）。
// 分享面板在宿主 App（备忘录/文件/Filza 等）进程内渲染；这些进程不是 isCore，
// 之前的延迟安装定时器只在 isCore 跑，导致 UIActivity/SUIHostActivityProxy/_UIActivityBundleImageConfiguration
// 这些懒加载类的 hook 从未安装 → 分享面板全是原生图标。这里对所有进程延迟重试安装，
// 类一出现立即 hook；全部装齐或超时后停止定时器，避免常驻轮询开销。
static void LKTInstallShareHooksAllProcess(void) {
    // v1.7.114：设置 App 进程完全不安装分享面板相关 hook（1.7.113 在此进程 hook
    // UIViewController 后点击“低调系统主题”闪退）；恢复 Preferences 原有的保守状态。
    if ([gProcName isEqualToString:@"Preferences"]) return;
    // UIActivity 是 UIKit 常驻类，ctor 即可安装（不再依赖 UISwitchModernVisualElement）
    if (!gShareActivityHooksInited && objc_getClass("UIActivity") != NULL) {
        %init(ShareActivityHooks);
        gShareActivityHooksInited = YES;
    }
    // 以下为 ShareUI 懒加载类，分享面板首次弹出时才注册，需延迟重试
    if (!gShareCfgHooksInited && objc_getClass("_UIActivityBundleImageConfiguration") != NULL) {
        %init(ShareUIActivityConfigHooks);
        gShareCfgHooksInited = YES;
    }
    if (!gShareUIHooksInited && objc_getClass("SUIHostActivityProxy") != NULL) {
        %init(ShareUIHooks);
        gShareUIHooksInited = YES;
    }
    if (!gAppProxyHooksInited && objc_getClass("LSApplicationProxy") != NULL) {
        %init(AppProxyHooks);
        gAppProxyHooksInited = YES;
    }
    // v1.7.97：APWUtil（相册/分享面板顶部 App 图标行）懒加载类，出现即挂钩
    if (!gAPWUtilHooksInited && objc_getClass("APWUtil") != NULL) {
        %init(APWUtilHooks);
        gAPWUtilHooksInited = YES;
    }
    // v1.7.123：_UIActivityBundleHelper 不再用它替换图标。
    // v1.7.133：改为只装一个"原生字形守卫"——不修改返回图，只在它的 %orig 期间让所有嵌套
    // hook 走原生，避免内部取 App 图标时被换成整块主题方块（浅色黑/深色白方块根因）。
    if (!gShareBundleHelperHooksInited && objc_getClass("_UIActivityBundleHelper") != NULL) {
        %init(ShareBundleHelperHooks);
        gShareBundleHelperHooksInited = YES;
    }
    // v1.7.139：iOS 26 分享面板动作行取图入口（SharingUI.framework）
    if (!gSFUIActivityProviderHooksInited && objc_getClass("SFUIActivityImageProvider") != NULL) {
        %init(SFUIActivityProviderHooks);
        gSFUIActivityProviderHooksInited = YES;
    }
    gShareHelperHooksInited = YES;
    // v1.7.103：UIActivityViewController hook（分享面板出现时触发补装懒加载 hook）
    if (!gShareVCHooksInited && objc_getClass("UIActivityViewController") != NULL) {
        %init(ShareVCHooks);
        gShareVCHooksInited = YES;
    }
}

// v1.7.103：分享面板显示期间的短时补装定时器
static void LKTStopShareBurstTimer(void) {
    if (gShareBurstTimer) {
        dispatch_source_cancel(gShareBurstTimer);
        gShareBurstTimer = NULL;
    }
}

static void LKTStartShareBurstTimer(void) {
    if (gShareBurstTimer) return;
    dispatch_source_t st = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                                  dispatch_get_main_queue());
    if (!st) return;
    __block int burstTries = 0;
    dispatch_source_set_timer(st,
        dispatch_time(DISPATCH_TIME_NOW, 0),
        (uint64_t)(0.10 * NSEC_PER_SEC), (uint64_t)(0.02 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(st, ^{
        LKTInstallShareHooksAllProcess();
        burstTries++;
        if ((gShareActivityHooksInited && gShareCfgHooksInited &&
             gShareUIHooksInited && gAppProxyHooksInited &&
             gAPWUtilHooksInited && gShareVCHooksInited &&
             gShareHelperHooksInited) || burstTries > 70) {
            LKTStopShareBurstTimer();
        }
    });
    dispatch_resume(st);
    gShareBurstTimer = st;
}

// v1.7.40：升级到新版本时清空旧版本遗留的崩溃/安全启动记录，
// 避免面板诊断报告里一直混着历史版本的崩溃栈干扰判断。
static void LKTResetStaleDiagIfNeeded(void) {
    @try {
        NSString *dir = LKT_DIAG_DIR;
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *verFile = [dir stringByAppendingPathComponent:@"version.txt"];
        NSString *old = [NSString stringWithContentsOfFile:verFile encoding:NSUTF8StringEncoding error:NULL];
        old = [old stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (old.length > 0 && [old isEqualToString:@(LKT_VERSION)]) return;
        if (old.length > 0) {
            for (NSString *n in @[@"crash_signals.txt", @"crash_exception.txt", @"safe_boot.txt"]) {
                [fm removeItemAtPath:[dir stringByAppendingPathComponent:n] error:NULL];
            }
        }
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        [@(LKT_VERSION) writeToFile:verFile atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    } @catch (NSException *e) { (void)e; }
}

static void LKTInstallIconEditHooks(void) {
    if (gIconEditHooksInited) return;
    if (![gProcName isEqualToString:@"SpringBoard"]) return;
    Class sv = objc_getClass("SBIconView");
    if (!sv) return;
    if (!class_getInstanceMethod(sv, sel_registerName("touchesBegan:withEvent:"))) return;
    %init(IconEditHooks);
    gIconEditHooksInited = YES;
    // App 资源库/文件夹控制器的 delegate 双击通道（类/方法不存在时跳过，避免空 %orig）
    Class libCls = objc_getClass("SBHLibraryPodFolderController");
    if (libCls && class_getInstanceMethod(libCls, sel_registerName("iconViewDidHandleTap:"))) {
        %init(IconEditLibraryHooks);
    }
}

// v1.7.82：SpringBoard 通知/锁屏图标链路按类延迟安装（相关框架可能晚于本插件加载）
// 只安装 BBSectionIcon（返回 UIImage）；1.7.81 的 IconServices/IFImage hook 会导致
// 后台线程取通知图标时 SpringBoard SIGSEGV 注销，已彻底移除。
static void LKTInstallSpringBoardIconHooks(void) {
    if (![gProcName isEqualToString:@"SpringBoard"]) return;
    LKTInstallNCIconHook();
    // v1.7.97：永久禁用 IconServices/IFImage hook（ISIconHooks）。
    // class_createInstance(IFImage) + initWithCGImage:scale: 在后台队列取图标
    // （控制中心 CCUIIconImageForApplicationIdentifier、微信聊天点“拍摄”等）触发 SIGSEGV 注销，
    // 1.7.81 与 1.7.94 两次注销均源于此。标记已跳过，实时活动图标退回系统原生以保稳定。
    if (!gISIconHookInited) gISIconHookInited = YES;
    // Logos 约束：声明过的 %group 必须至少有一处 %init，否则编译报 non-initialized hook group。
    // 恒假分支仅为满足编译器，ISIconHooks 永不安装（IFImage 构造会注销，见上方说明）。
    if (0 && objc_getClass("ISBundleIdentifierIcon") != NULL) { %init(ISIconHooks); }
    if (!gBBSectionIconHooksInited) {
        Class c = objc_getClass("BBSectionIcon");
        if (c && class_getInstanceMethod(c, sel_registerName("nc_imageForFormat:scale:")) != NULL) {
            %init(BBSectionIconHooks);
            gBBSectionIconHooksInited = YES;
        }
    }
    // v1.7.154/1.7.155：iOS 26 时钟专用兜底。按类/方法存在性分别安装，避免向系统类添加不存在的方法。
    if (!gClockIconHooksInited) {
        BOOL any = NO;
        Class cacheCls = objc_getClass("SBHIconImageCache");
        if (cacheCls && class_getInstanceMethod(cacheCls, sel_registerName("imageForIcon:options:")) != NULL) {
            %init(ClockCacheOptHooks);
            any = YES;
        }
        Class leafCls = objc_getClass("SBLeafIcon");
        if (leafCls && class_getInstanceMethod(leafCls, sel_registerName("makeIconImageWithInfo:traitCollection:context:options:")) != NULL) {
            %init(ClockLeafIconHooks);
            any = YES;
        }
        Class sih = objc_getClass("SBIcon");
        if (sih && class_getInstanceMethod(sih, sel_registerName("iconImageWithInfo:")) != NULL) {
            %init(ClockSBIconHooks);
            any = YES;
        }
        if (cacheCls || leafCls || sih) gClockIconHooksInited = YES;
        (void)any;
    }
    if (!gClockViewHooksInited) {
        Class cview = objc_getClass("SBHClockApplicationIconImageView");
        if (cview) {
            %init(ClockViewHooks);
            gClockViewHooksInited = YES;
        }
    }
}

static void LKTScheduleSpringBoardIconHookRetry(int tries) {
    if (tries <= 0 || ![gProcName isEqualToString:@"SpringBoard"]) return;
    if (gBBSectionIconHooksInited && gNCIconHookInited && gISIconHookInited && gClockIconHooksInited && gClockViewHooksInited) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        LKTInstallSpringBoardIconHooks();
        if (!(gBBSectionIconHooksInited && gNCIconHookInited && gISIconHookInited && gClockIconHooksInited && gClockViewHooksInited)) {
            LKTScheduleSpringBoardIconHookRetry(tries - 1);
        }
    });
}

static void LKTScheduleIconEditHookRetry(int tries) {
    if (gIconEditHooksInited || tries <= 0) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        LKTInstallIconEditHooks();
        if (!gIconEditHooksInited) LKTScheduleIconEditHookRetry(tries - 1);
    });
}

// v1.7.58/1.7.59/1.7.60：InCallService（通话界面）是常驻进程，安装新版后“重启桌面”不会让它
// 重新加载插件，导致通话界面一直停留在旧版本（如 1.7.51）。
// v1.7.60：1.7.59 诊断显示 spawn(killall)=0 但进程仍在：posix_spawn 返回 0 只代表子进程已创建，
// 真正执行结果只能看 waitpid 退出状态；sysctl 用 p_comm 匹配也 found=0。
// 本次补上：waitpid 记录 killall 退出状态、libproc(proc_listallpids/proc_pidpath) 按路径枚举、
// 对所有匹配进程统一 kill(SIGKILL)，并把含 call 的进程名写进日志便于定位。
static BOOL LKTCaselessContains(const char *hay, const char *needle) {
    if (!hay || !needle || !*needle) return NO;
    size_t nl = strlen(needle);
    for (const char *p = hay; *p; p++) {
        if (strncasecmp(p, needle, nl) == 0) return YES;
    }
    return NO;
}

static NSString *LKTKillProcessNamed(const char *name) {
    NSMutableString *log = [NSMutableString string];
    if (!name) return log;
    // 方式一：posix_spawn killall -9 并等待退出状态
    const char *paths[] = {"/var/jb/usr/bin/killall", "/usr/bin/killall", NULL};
    for (int i = 0; paths[i]; i++) {
        if (access(paths[i], X_OK) != 0) {
            [log appendFormat:@"@%s 不可执行(%d); ", paths[i], errno];
            continue;
        }
        pid_t cpid = 0;
        char *argv[] = {(char *)"killall", (char *)"-9", (char *)name, NULL};
        errno = 0;
        int rc = posix_spawn(&cpid, paths[i], NULL, NULL, argv, environ);
        [log appendFormat:@"spawn(%s)=%d cpid=%d errno=%d", paths[i], rc, (int)cpid, errno];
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
            [log appendString:@"; "];
            break;
        }
        [log appendString:@"; "];
    }
    NSMutableSet *targets = [NSMutableSet set];
    // 方式二：sysctl 枚举 + 记录含 call 的进程名 + p_comm 匹配
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t sz = 0;
    errno = 0;
    int rc1 = sysctl(mib, 4, NULL, &sz, NULL, 0);
    [log appendFormat:@"sysctl0=%d errno=%d sz=%zu; ", rc1, errno, sz];
    if (rc1 == 0 && sz > 0) {
        struct kinfo_proc *procs = (struct kinfo_proc *)malloc(sz);
        if (procs) {
            if (sysctl(mib, 4, procs, &sz, NULL, 0) == 0) {
                int n = (int)(sz / sizeof(struct kinfo_proc));
                int found = 0;
                for (int i = 0; i < n; i++) {
                    const char *pn = procs[i].kp_proc.p_comm;
                    pid_t pid = procs[i].kp_proc.p_pid;
                    if (!pn || pid <= 0) continue;
                    if (strncasecmp(pn, name, 16) == 0) {
                        found++;
                        [targets addObject:@(pid)];
                    }
                    if (LKTCaselessContains(pn, "call")) {
                        [log appendFormat:@"callproc[%d]=%s; ", (int)pid, pn];
                    }
                }
                [log appendFormat:@"found=%d total=%d; ", found, n];
            } else {
                [log appendFormat:@"sysctl2 errno=%d; ", errno];
            }
            free(procs);
        }
    }
    // 方式三：libproc 按可执行文件路径/进程名枚举（不依赖 kinfo_proc 结构布局）
    typedef int (*fn_listall)(void *, int);
    typedef int (*fn_pidpath)(int, void *, uint32_t);
    typedef int (*fn_pname)(int, void *, int);
    void *lp = dlopen("/usr/lib/libproc.dylib", RTLD_LAZY);
    if (!lp) lp = dlopen("/var/jb/usr/lib/libproc.dylib", RTLD_LAZY);
    fn_listall pListAll = lp ? (fn_listall)dlsym(lp, "proc_listallpids") : NULL;
    fn_pidpath pPidPath = lp ? (fn_pidpath)dlsym(lp, "proc_pidpath") : NULL;
    fn_pname pProcName = lp ? (fn_pname)dlsym(lp, "proc_name") : NULL;
    [log appendFormat:@"libproc=%d; ", lp ? 1 : 0];
    if (pListAll) {
        int cap = 4096;
        pid_t *pids = (pid_t *)malloc(sizeof(pid_t) * cap);
        int cnt = pids ? pListAll(pids, (int)(sizeof(pid_t) * cap)) : 0;
        [log appendFormat:@"lpCount=%d; ", cnt];
        for (int i = 0; pids && i < cnt; i++) {
            pid_t pid = pids[i];
            if (pid <= 0) continue;
            char path[1024] = {0}, nm[64] = {0};
            if (pPidPath) pPidPath(pid, path, (uint32_t)sizeof(path));
            if (pProcName) pProcName(pid, nm, sizeof(nm));
            if (LKTCaselessContains(path, name) || LKTCaselessContains(nm, name)) {
                [targets addObject:@(pid)];
                [log appendFormat:@"lpMatch[%d]=%s(%s); ", (int)pid, nm, path];
            }
        }
        if (pids) free(pids);
    }
    // 统一对全部目标进程 direct kill(SIGKILL)
    int killed = 0;
    for (NSNumber *num in targets) {
        pid_t pid = (pid_t)num.intValue;
        errno = 0;
        int kr = kill(pid, SIGKILL);
        [log appendFormat:@"kill(%d)=%d errno=%d; ", (int)pid, kr, errno];
        if (kr == 0) killed++;
    }
    [log appendFormat:@"killed=%d targets=%lu; ", killed, (unsigned long)targets.count];
    if (lp) dlclose(lp);
    return log;
}

static void LKTWriteKillLog(NSString *log) {
    @try {
        NSString *dir = @"/var/jb/Library/LowKeyTheme/diag";
        [[NSFileManager defaultManager] createDirectoryAtPath:dir
            withIntermediateDirectories:YES attributes:nil error:NULL];
        [log writeToFile:[dir stringByAppendingPathComponent:@"zz_kill.txt"]
              atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    } @catch (NSException *e) { (void)e; }
}

static void LKTRestartInCallService(const char *tag) {
    NSString *log = LKTKillProcessNamed("InCallService");
    NSString *full = [NSString stringWithFormat:@"tag=%s\nver=%s\n%@\n",
                      tag ?: "", LKT_VERSION, log ?: @""];
    LKTWriteKillLog(full);
}

%ctor {
    @autoreleasepool {
        LKTSecurityCheckPassive();
        gLKTCtorStart = CFAbsoluteTimeGetCurrent();
        gProcName = [[NSProcessInfo processInfo] processName] ?: @"unknown";
        BOOL isCore = [gProcName isEqualToString:@"SpringBoard"] ||
                      [gProcName isEqualToString:@"Preferences"] ||
                      [gProcName isEqualToString:@"Spotlight"];
        // v1.7.32 崩溃/超时熔断：SpringBoard 上次启动若在 12 秒内崩溃或被看门狗杀掉
        // （boot.marker 未及清除），或崩溃处理器写了 panic.flag，则本次跳过全部 hook
        // 安全启动；8 秒稳定后自动移除标记，用户再点一次“重启桌面”即可重试。
        if ([gProcName isEqualToString:@"SpringBoard"]) {
            LKTResetStaleDiagIfNeeded();
            NSString *rootDir = @"/var/jb/Library/LowKeyTheme";
            NSString *panicPath = [rootDir stringByAppendingPathComponent:@"panic.flag"];
            NSString *markerPath = [rootDir stringByAppendingPathComponent:@"boot.marker"];
            NSFileManager *fm = [NSFileManager defaultManager];
            BOOL prevPanic = [fm fileExistsAtPath:panicPath];
            BOOL prevMarker = [fm fileExistsAtPath:markerPath];
            // v1.7.97：不再因上次崩溃(panic.flag/boot.marker)全局跳过 hook。
            // 旧逻辑 gEnabled=NO+return 会导致注销重启后主题全部失效，必须手动“重启桌面”才恢复。
            // 注销根因（IconServices/IFImage、systemImageNamed 探测、CUINamedImage）已在 1.7.95/1.7.97
            // 逐一修复，熔断已无必要；这里只清理遗留标记并照常加载主题，注销后自动恢复，不再掉主题。
            if (prevPanic || prevMarker) {
                [fm removeItemAtPath:panicPath error:NULL];
                [fm removeItemAtPath:markerPath error:NULL];
            }
            // 正常启动：先写启动标记，12 秒后（已稳定进入桌面）再清除
            NSString *mark = [NSString stringWithFormat:@"pid=%d\n", (int)getpid()];
            [mark writeToFile:markerPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [[NSFileManager defaultManager] removeItemAtPath:markerPath error:NULL];
            });
        }
        NSString *mainBid = nil;
        @try { mainBid = [NSBundle mainBundle].bundleIdentifier; } @catch (NSException *e) { (void)e; }
        // 所有 UIKit 进程都启用（包括 Sileo/Filza 等第三方 App：只有主题 Folders/Bundles
        // 里明确包含该 App 目录时才会替换它的 UI 素材，见 LKTAllowsNonAppleBundle）。
        gCoreProc = isCore;
        BOOL isExt = NO;
        @try {
            NSString *bp = [NSBundle mainBundle].bundlePath ?: @"";
            NSString *ct = LKTAppContainerRoot() ?: @"";
            if ([bp rangeOfString:@".appex"].location != NSNotFound ||
                [ct rangeOfString:@"/PluginKitPlugin/"].location != NSNotFound) isExt = YES;
        } @catch (NSException *e) { (void)e; }
        gLightProcess = (isExt && !isCore);
        gMainBid = [mainBid copy] ?: @"";
        // v1.7.101：识别微信输入法键盘扩展，后续该进程彻底不参与主题 UI 资源替换
        {
            NSString *lp = gProcName.lowercaseString ?: @"";
            NSString *lb = gMainBid.lowercaseString ?: @"";
            if (gLightProcess && ([lp rangeOfString:@"wxkb"].location != NSNotFound ||
                                  [lb rangeOfString:@"wetype"].location != NSNotFound ||
                                  ([lb rangeOfString:@"wechat"].location != NSNotFound &&
                                   [lb rangeOfString:@"keyboard"].location != NSNotFound))) {
                gWeTypeExtProcess = YES;
            }
        }
        @try {
            gCallProcess = ([gProcName rangeOfString:@"InCall"].location != NSNotFound ||
                            [gProcName isEqualToString:@"MobilePhone"] ||
                            [mainBid rangeOfString:@"InCall"].location != NSNotFound);
        } @catch (NSException *e) { (void)e; }
        if (!isCore) LKTAllowSandboxPaths();
        @try {
            NSBundle *mb = [NSBundle mainBundle];
            NSString *exe = [mb objectForInfoDictionaryKey:@"CFBundleExecutable"];
            NSString *dn = [mb objectForInfoDictionaryKey:@"CFBundleDisplayName"];
            if (dn.length == 0) dn = [mb objectForInfoDictionaryKey:@"CFBundleName"];
            NSString *ln = [[mb localizedInfoDictionary] objectForKey:@"CFBundleDisplayName"];
            if (ln.length) dn = ln;
            gMainExeNorm = LKTAppNorm(exe);
            gMainDisplayNorm = LKTAppNorm(dn);
        } @catch (NSException *e) { (void)e; }
        strncpy(gProcCName, gProcName.UTF8String ?: "unknown", sizeof(gProcCName) - 1);
        gProcCName[sizeof(gProcCName) - 1] = '\0';
        if (!isCore && LKTAppContainerRoot().length > 0) {
            NSString *cf = [LKTAppContainerRoot() stringByAppendingPathComponent:@"Library/Caches/LowKeyTheme/diag.txt"];
            [[NSFileManager defaultManager] createDirectoryAtPath:[cf stringByDeletingLastPathComponent]
                                      withIntermediateDirectories:YES attributes:nil error:NULL];
            strncpy(gCrashSigPath, cf.fileSystemRepresentation, sizeof(gCrashSigPath) - 1);
            strncpy(gCrashExcPath, cf.fileSystemRepresentation, sizeof(gCrashExcPath) - 1);
        }
        signal(SIGSEGV, LKTCrashSignalHandler);
        signal(SIGBUS,  LKTCrashSignalHandler);
        signal(SIGABRT, LKTCrashSignalHandler);
        signal(SIGILL,  LKTCrashSignalHandler);
        signal(SIGTRAP, LKTCrashSignalHandler);
        NSSetUncaughtExceptionHandler(LKTCrashExceptionHandler);
        gTraceEnabled = [gProcName isEqualToString:@"SpringBoard"];
        gColorCache = [[NSCache alloc] init];
        gImageCache = [[NSCache alloc] init];
        if (gLightProcess) gImageCache.countLimit = 300;
        gTrace = [NSMutableArray array];
        gHookedNames = [NSMutableArray array];
        gStats = [NSMutableDictionary dictionary];
        gImageKeep = [NSMutableDictionary dictionary];
        gSetIconTitleCache = [NSMutableDictionary dictionary];
        gPathCache = [NSMutableDictionary dictionary];
        // v1.7.121：热路径进程类型预计算
        gIsSpringBoardProc = [gProcName isEqualToString:@"SpringBoard"];
        gInCallContextProc = (gCallProcess || gIsSpringBoardProc ||
                              [gProcName isEqualToString:@"MobilePhone"] ||
                              [gProcName rangeOfString:@"InCall"].location != NSNotFound);
        gPureInCallProcCache = ([gProcName rangeOfString:@"InCall"].location != NSNotFound ||
                                [gMainBid rangeOfString:@"InCall"].location != NSNotFound);
        %init(_ungrouped);
        // v1.7.97：分享面板图标 hook 在所有进程安装（UIActivity 立即装，ShareUI 懒加载类延迟重试）。
        // 之前仅在此处无条件 %init ShareUIActivityConfigHooks/AppProxyHooks（类未加载时静默失败），
        // 且 UIActivity hook 被绑在 ExtraUIKitHooks 里从不安装 → 分享面板全是原生图标。
        LKTInstallShareHooksAllProcess();
        if (!gShareHookTimer) {
            dispatch_source_t st = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                                          dispatch_get_main_queue());
            if (st) {
                __block int shareTries = 0;
                dispatch_source_set_timer(st,
                    dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                    (uint64_t)(0.50 * NSEC_PER_SEC), (uint64_t)(0.05 * NSEC_PER_SEC));
                dispatch_source_set_event_handler(st, ^{
                    LKTInstallShareHooksAllProcess();
                    shareTries++;
                    // 四个组全部装齐或超过 60 秒即停止，避免常驻轮询（v1.7.121：0.5s 一次，减少每进程唤醒开销）
                    if ((gShareActivityHooksInited && gShareCfgHooksInited &&
                         gShareUIHooksInited && gAppProxyHooksInited &&
                         gAPWUtilHooksInited && gShareVCHooksInited &&
                         gShareHelperHooksInited) || shareTries > 120) {
                        dispatch_source_cancel(st);
                        gShareHookTimer = NULL;
                    }
                });
                dispatch_resume(st);
                gShareHookTimer = st;
            }
        }
        LKTInstallSettingsHooks();
        // iOS 16 Preferences 进程启动早期 Preferences/PSTableCell/PKIconImageCache/CoreUI
        // 可能尚未注册：主队列定时重试（20ms 起步、100ms 一次、最多 60 秒），类一出现立即挂钩。
        if (isCore && !(gSettingsIconHooksInited && gTableCellHooksInited && gCoreUIHooksInited && gPrefsVCHooksInited) && !gHookInstallTimer) {
            dispatch_source_t ht = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                                          dispatch_get_main_queue());
            if (ht) {
                __block int tries = 0;
                dispatch_source_set_timer(ht,
                    dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.02 * NSEC_PER_SEC)),
                    (uint64_t)(0.25 * NSEC_PER_SEC), (uint64_t)(0.05 * NSEC_PER_SEC));
                dispatch_source_set_event_handler(ht, ^{
                    LKTInstallSettingsHooks();
                    tries++;
                    if ((gSettingsIconHooksInited && gTableCellHooksInited && gCoreUIHooksInited && gPrefsVCHooksInited) || tries > 240) {
                        dispatch_source_cancel(ht);
                    }
                });
                dispatch_resume(ht);
                gHookInstallTimer = ht;
            }
        }
        BOOL lktIsSBProc = [gProcName isEqualToString:@"SpringBoard"];
        if (lktIsSBProc && !LKTGlobalIndexCacheReady()) {
            // v1.7.147：重新越狱/首次安装尚无索引缓存时，跳过 %ctor 同步全量扫描，
            // 先让锁屏/桌面快速显示，2 秒后后台线程构建索引再刷新图标。
            gLKTDeferredBootLoad = YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                           dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                @autoreleasepool {
                    LKTLoadConfig();
                    gLKTDeferredBootLoad = NO;
                    BOOL en = gEnabled;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        @autoreleasepool {
                            if (en) {
                                LKTRefreshDesktopIcons();
                                LKTWriteDiag();
                                notify_post(LKT_RELOAD_NOTE_NAME);
                                LKTRestartInCallService("deferred");
                            }
                        }
                    });
                }
            });
        } else {
            LKTLoadConfig();
        }
        gShareTraceEnabled = LKTReadBool(CFSTR("Diagnostics")) ? YES : NO;
        if ([gProcName isEqualToString:@"SpringBoard"]) {
            // v1.7.121：重启/注销后自愈。
            // 1) 若此刻还没读到启用状态（cfprefsd / /var/jb 尚未就绪），1.5 秒后再读一次；
            // 2) 已启用则广播一次重载通知：所有常驻进程（含 splashboardd / InCallService / SpringBoard 自身）
            //    重新读取配置、清空图片缓存并刷新 App 容器镜像，不再需要手动点“重启桌面（刷新图标缓存）”。
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                @autoreleasepool {
                    if (!gEnabled && !gLKTDeferredBootLoad) LKTLoadConfig();
                    if (gEnabled) notify_post(LKT_RELOAD_NOTE_NAME);
                }
            });
            @try {
                if (gEnabled) {
                    // 每次 SpringBoard 启动（respring）都结束可能残留的旧 InCallService，
                    // 让它按需重启并加载当前版本插件；1.5 秒后再补一次，确保沙盒就绪。
                    LKTRestartInCallService("ctor");
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                                   dispatch_get_main_queue(), ^{
                        LKTRestartInCallService("retry");
                    });
                }
            } @catch (NSException *e) { (void)e; }
            LKTInstallMirrorServer();
            if (!gSearchPillHooksInited && objc_getClass("UIImageView") != NULL && objc_getClass("UIButton") != NULL) {
                %init(SearchPillHooks);
                gSearchPillHooksInited = YES;
            }
            LKTInstallIconEditHooks();
            if (!gIconEditHooksInited) LKTScheduleIconEditHookRetry(40);
            LKTInstallSpringBoardIconHooks();
            if (!(gBBSectionIconHooksInited && gNCIconHookInited && gISIconHookInited && gClockIconHooksInited && gClockViewHooksInited)) LKTScheduleSpringBoardIconHookRetry(80);
        }
        if (!gCoreProc && LKTAppContainerRoot().length > 0) {
            CFNotificationCenterRef m_nc = CFNotificationCenterGetDarwinNotifyCenter();
            CFNotificationCenterAddObserver(m_nc, NULL, LKTMirrorReadyNotification,
                                            CFSTR(LKT_MIRROR_READY_NAME), NULL,
                                            CFNotificationSuspensionBehaviorDeliverImmediately);
        }
        if (!gCoreProc && LKTAppContainerRoot().length > 0 && gThemeRoots.count == 0) {
            LKTRequestAppMirror();
        }
        if (gDiagEnabled && !gDiagTimer) {
            // v1.7.77：诊断刷新间隔由 2 秒放宽到 6 秒，降低 SpringBoard/设置进程常驻 CPU 占用
            dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                                             dispatch_get_main_queue());
            if (timer) {
                dispatch_source_set_timer(timer,
                    dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)),
                    (uint64_t)(8.0 * NSEC_PER_SEC), (uint64_t)(0.5 * NSEC_PER_SEC));
                dispatch_source_set_event_handler(timer, ^{
                    LKTWriteDiag();
                });
                dispatch_resume(timer);
                gDiagTimer = timer;
            }
        }
        // ===== v1.7.9 安全模式根治 =====
        // 已用 #if 0 关闭全部图标/遮罩/UI 图片 hook（详见文件上方说明），
        // 只保留 %hook UIColor 系统配色。彻底避免打开文件夹/设置时图标 hook 崩溃。
        if (gDiagEnabled) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                LKTPrepareDiagDumps();
                LKTWriteDiag();
            });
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
        gLKTCtorMs = (CFAbsoluteTimeGetCurrent() - gLKTCtorStart) * 1000.0;
        LKTWriteAppDiag(@"ctor");
    }
}
