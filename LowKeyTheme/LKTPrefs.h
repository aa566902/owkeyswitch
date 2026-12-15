#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// ============================================================
// 低调系统主题（LowKeyTheme）共享定义
// ============================================================

#define LKT_PREFS_ID   @"com.yg.lowkeytheme"
#define LKT_RELOAD_NOTE @"com.yg.lowkeytheme.reload"
#define LKT_STATE_NAME  "com.yg.lowkeytheme.state"

// rootless 实测：/var/jb 下的目录对注入到第三方 App 的进程可读；
// 旧版路径保留为兼容读取/回退写入。
#define LKT_THEMES_DIR_JB     @"/var/jb/Library/LowKeyTheme/Themes"
#define LKT_THEMES_DIR_LEGACY @"/var/mobile/Library/Application Support/LowKeyTheme/Themes"
#define LKT_THEMES_DIR_SB_JB     @"/var/jb/Library/SnowBoard/Themes"
#define LKT_THEMES_DIR_SB_LEGACY @"/var/jb/Library/Themes"
#define LKT_THEMES_DIR_SB_MOBILE @"/var/mobile/Library/SnowBoard/Themes"
#define LKT_THEMES_DIR_SB_ROOT   @"/var/mobile/Library/Themes"

// MiniUnzip：纯 C 实现的 zip 解压（stored + deflate，zlib inflate）
BOOL LKTUnzipData(NSData *data, NSString *destDir, NSError **error);
BOOL LKTUnzipDataNamed(NSData *data, NSString *destDir, NSString *themeName, NSError **error);
