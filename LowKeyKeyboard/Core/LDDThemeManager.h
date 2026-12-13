//
//  LDDThemeManager.h
//  低调键盘 (LowKeyKeyboard)
//

#import <UIKit/UIKit.h>
#import "LDDTheme.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString *const LDDThemeDidChangeNotification;
extern NSString *const LDDSwitchStateDidChangeNotification;

/// 写诊断日志到 /tmp/lowkey_diag.log（沙盒内外均可写），用于定位不生效问题
/// 用 extern "C" 保证 .xm(ObjC++) 里调用时按 C 符号链接到 .m(ObjC) 的实现
#ifdef __cplusplus
extern "C" {
#endif
void LDDDiagLog(NSString *fmt, ...);
/// 换肤/开关变化后调用，让本进程重新读取偏好（不做 I/O 缓存）
void LDDInvalidatePrefsCache(void);
#ifdef __cplusplus
}
#endif

@interface LDDThemeManager : NSObject

@property (nonatomic, class, readonly) LDDThemeManager *shared;

/// 总开关
@property (nonatomic, assign) BOOL enabled;

/// 当前皮肤（enabled 为 NO 时不会被使用）
@property (nonatomic, strong, readonly, nullable) LDDTheme *currentTheme;

/// 所有可用皮肤（内置 + 已导入），按名称排序
@property (nonatomic, strong, readonly) NSArray<LDDTheme *> *themes;

/// 皮肤目录（可写）
@property (nonatomic, copy, readonly) NSString *skinsDirectory;

- (void)reloadThemes;
- (BOOL)selectThemeWithIdentifier:(NSString *)identifier;

/// 导入 zip（微信 / 百度 / 通用皮肤包），返回新皮肤
- (nullable LDDTheme *)importThemeFromZip:(NSString *)zipPath error:(NSError **)error;

/// 删除导入的皮肤
- (BOOL)deleteTheme:(LDDTheme *)theme error:(NSError **)error;

/// 抓取一套皮肤的完整命名格式，导出成可直接改图的标准皮肤包（zip）。
/// theme 传 nil 时抓当前正在用的皮肤。返回 zip 的绝对路径。
- (nullable NSString *)exportFormatTemplateForTheme:(nullable LDDTheme *)theme error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
