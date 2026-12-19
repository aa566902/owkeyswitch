//
//  LDDThemeManager.h
//  低调键盘 (LowKeyKeyboard)
//

#import <UIKit/UIKit.h>
#import "LDDTheme.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString *const LDDThemeDidChangeNotification;
extern NSString *const LDDSwitchStateDidChangeNotification;
/// 设置面板点「抓取系统按键」时发出（Darwin），kbd 进程收到后等键盘出现再抓
extern NSString *const LDDSystemKeyCaptureRequestNotification;
/// 逐键抓取完成时发出（Darwin），设置面板收到后刷新状态
extern NSString *const LDDSystemKeyCaptureFinishedNotification;
/// 自动抓取开关被打开时发出（Darwin），键盘进程收到后立刻抓当前这块键盘，
/// 不用等用户再点一下输入框触发 layoutSubviews。
extern NSString *const LDDCaptureEnabledDidChangeNotification;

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

#pragma mark - 诊断

/// 运行诊断开关（默认关闭）。关闭时不写任何诊断日志，已有日志在设置面板关闭时删除。
@property (nonatomic, assign) BOOL diagnosticsEnabled;

#pragma mark - 逐键抓取系统键盘

/// 自动抓取开关（默认关闭）。打开后，任意 App 里系统键盘一出现就自动逐键抓取，
/// 并按「全键盘 / 九宫格 / 数字 / 符号 · 浅色 / 深色」命名，记进下方记录列表。
/// 关闭后不再自动抓取；「抓取当前键盘」按钮仍然可以手动抓一次。
@property (nonatomic, assign) BOOL captureEnabled;

/// 导出目录（/var/mobile/Library/LowKeyKeyboard/Exports）
@property (nonatomic, copy, readonly) NSString *exportsDirectory;

/// 已抓取的记录，按时间倒序。每项：zip / time / count / planes(数组) / kind / plane / title
- (NSArray<NSDictionary *> *)systemKeyCaptures;

/// 删除一条抓取记录（同时删掉 zip 文件）
- (BOOL)deleteSystemKeyCaptureAtZip:(NSString *)zipPath;

/// 记下抓取请求：下次任意输入框弹出键盘时，自动逐键抓取
- (void)requestSystemKeyCapture;
- (BOOL)hasPendingSystemKeyCapture;
- (void)clearSystemKeyCaptureRequest;

/// 自动抓取去重：同一块键盘（同平面 + 同深浅）弹出期间只抓一次。
/// 键盘收起后由键盘进程调 resetAutoCaptureDedupe，下次弹出重新抓。
- (BOOL)shouldAutoCapturePlane:(nullable NSString *)plane appearance:(nullable NSString *)appearance;
- (void)noteAutoCapturePlane:(nullable NSString *)plane appearance:(nullable NSString *)appearance;

/// 清空自动抓取去重表。打开开关、键盘收起、手动抓取后调用，
/// 保证「再弹一次键盘就再抓一次」，而不是被 30 分钟前的旧记录挡住。
- (void)resetAutoCaptureDedupe;

/// 请求时间戳（走偏好通道，跨进程可靠）
- (NSTimeInterval)systemKeyCaptureRequestStamp;
- (NSTimeInterval)systemKeyCaptureHandledStamp;
/// 标记该次请求已处理，避免多个进程重复抓
- (void)markSystemKeyCaptureHandled:(NSTimeInterval)stamp;

/// 把 kbd 进程抓到的逐键图写成标准皮肤包（keys/ 图 + keys.json + skin.json + 说明），
/// 返回 zip 绝对路径，并把「最近一次抓取」记录写到 capture_last.json。
/// keys 每项：image(UIImage) / name(内部名) / label(键面字符) / file(文件名，不含扩展名) / rect(NSValue) / row
- (nullable NSString *)exportSystemKeyCapture:(NSArray<NSDictionary *> *)keys
                                 keyboardSize:(CGSize)keyboardSize
                                     appearance:(NSString *)appearance
                                          scale:(CGFloat)scale
                                      planeName:(nullable NSString *)planeName
                                   keyboardKind:(nullable NSString *)kind
                                          error:(NSError **)error;

/// 系统表情包开关（默认关闭）。打开后键盘一出现会问一次「抓取整套系统表情？ 」，
/// 与当前用的是不是原生键盘无关：表情直接从系统 emoji 字体渲染，微信 / 搜狗键盘上也能抓。
@property (nonatomic, assign) BOOL emojiPackEnabled;

/// 生成整套系统表情：遍历 Unicode 表情区段，把系统 emoji 字体里真实存在的字符
/// 逐颗渲染成透明背景 PNG（42x42pt @3x，命名 emoji-1F600@3x.png），打包成 zip
/// 并记进抓取记录。全程在后台队列，progress / completion 都在主线程回调。
/// progress 的 progress 为 0~1，done/total 为已渲染 / 总数。
- (void)generateEmojiPackWithProgress:(void (^_Nullable)(CGFloat progress, NSInteger done, NSInteger total))progress
                           completion:(void (^)(NSString * _Nullable zipPath, NSInteger count, NSString * _Nullable errorText))completion;

/// 记录里是否已经有整套系统表情（抓过就不再自动问）
- (BOOL)hasEmojiPackCapture;

/// 最近一次抓取的记录（time / count / zip / directory / error），没有则返回 nil
- (nullable NSDictionary *)lastSystemKeyCaptureInfo;

/// 记下抓取失败的原因（写给设置面板显示，避免"点了没反应"）
- (void)noteSystemKeyCaptureFailure:(nullable NSString *)reason;

#pragma mark - 按键外观微调（全局，全部默认关闭）
// 写在偏好里，和皮肤无关；键盘渲染时叠在皮肤之上。

/// 候选字颜色
@property (nonatomic, assign) BOOL candidateColorEnabled;
@property (nonatomic, copy) NSString *candidateColorHex;     // 一个或多个 #RRGGBB，逗号分隔

/// 按键边框
@property (nonatomic, assign) BOOL keyBorderEnabled;
@property (nonatomic, copy) NSString *keyBorderColorHex;     // 默认 #111111，支持 #RRGGBBAA
@property (nonatomic, assign) CGFloat keyBorderWidth;        // 0 ~ 6，默认 2

/// 按键圆角
@property (nonatomic, assign) BOOL keyRadiusEnabled;
@property (nonatomic, assign) CGFloat keyRadius;             // 0 ~ 30，默认 15

/// 按键光效（外发光）
@property (nonatomic, assign) BOOL keyGlowEnabled;
@property (nonatomic, assign) CGFloat keyGlowRadius;         // 0 ~ 30，默认 4

/// 按键动效（按下缩放）
@property (nonatomic, assign) BOOL keyAnimEnabled;
@property (nonatomic, assign) CGFloat keyAnimStrength;       // 0 ~ 2，默认 1（参考插件 bounceRange）

/// 参考插件对齐项：按键光效范围倍率（0 ~ 3，默认 1.0）
@property (nonatomic, assign) CGFloat keyGlowRange;

/// 特别功能：适配 KeyPrimeX
@property (nonatomic, assign) BOOL adaptKeyPrimeX;

#pragma mark - 神秘功能（移植自「白衣168键盘 / KeyboardHook」）

/// 键盘背景色自定义（原插件「启用颜色修改」）
@property (nonatomic, assign) BOOL mysteryColorEnabled;
@property (nonatomic, copy) NSString *mysteryLightColorHex;      // 默认 #EAEAEA
@property (nonatomic, copy) NSString *mysteryDarkColorHex;       // 默认 #202020

/// 微信输入法圆角
@property (nonatomic, assign) BOOL mysteryCornerEnabled;
@property (nonatomic, assign) CGFloat mysteryCornerRadius;       // 默认 11.5

/// 候选词颜色 / 渐变色
@property (nonatomic, assign) BOOL mysteryCandidateColorEnabled;
@property (nonatomic, copy) NSString *mysteryCandidateColorHex;  // 默认 #FFFFFF
@property (nonatomic, assign) BOOL mysteryCandidateGradientEnabled;

/// 隐藏微信输入法中英文 / 隐藏系统输入法分割线 / 隐藏系统按键灰色背景
@property (nonatomic, assign) BOOL mysteryHideChineseEnglish;
@property (nonatomic, assign) BOOL mysteryHideSeparatorLine;
@property (nonatomic, assign) BOOL mysteryHideSystemKeyBackground;

/// 按键阴影
@property (nonatomic, assign) BOOL mysteryShadowEnabled;
@property (nonatomic, assign) CGFloat mysteryShadowOpacity;      // 0.0-1.0，默认 0.5
@property (nonatomic, assign) CGFloat mysteryShadowOffsetX;      // -5.0-5.0，默认 1.0
@property (nonatomic, assign) CGFloat mysteryShadowOffsetY;      // -5.0-5.0，默认 1.0
@property (nonatomic, assign) CGFloat mysteryShadowRadius;       // 0.0-10.0，默认 3.0

/// 按键边框
@property (nonatomic, assign) BOOL mysteryBorderEnabled;
@property (nonatomic, assign) CGFloat mysteryBorderWidth;        // 0.0-5.0，默认 1.0
@property (nonatomic, assign) CGFloat mysteryBorderOpacity;      // 0.0-1.0，默认 1.0
@property (nonatomic, copy) NSString *mysteryBorderLightColorHex; // 默认 #000000
@property (nonatomic, copy) NSString *mysteryBorderDarkColorHex;  // 默认 #FFFFFF

@end

NS_ASSUME_NONNULL_END
