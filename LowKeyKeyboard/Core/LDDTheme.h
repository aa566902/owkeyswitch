//
//  LDDTheme.h
//  低调键盘 (LowKeyKeyboard)
//
//  Author: 低调
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 单个按键的视觉样式
@interface LDDKeyStyle : NSObject

@property (nonatomic, strong, nullable) UIColor *background;
@property (nonatomic, strong, nullable) UIColor *pressed;
@property (nonatomic, strong, nullable) UIColor *text;
@property (nonatomic, strong, nullable) UIColor *secondaryText;
@property (nonatomic, strong, nullable) UIColor *border;
@property (nonatomic, strong, nullable) UIColor *shadow;
@property (nonatomic, assign) CGFloat cornerRadius;
@property (nonatomic, assign) CGFloat borderWidth;
@property (nonatomic, strong, nullable) UIImage *backgroundImage;

+ (instancetype)styleWithDictionary:(NSDictionary *)dict basePath:(NSString *)basePath;

@end

/// 一套完整皮肤
@interface LDDTheme : NSObject

@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *author;
@property (nonatomic, copy) NSString *version;
@property (nonatomic, copy) NSString *appearance;   // light / dark
@property (nonatomic, copy, nullable) NSString *path; // 皮肤目录
@property (nonatomic, assign) BOOL builtin;

/// 原生：不做任何重绘，直接保持系统键盘外观（浅色/深色都跟随系统）。
/// 选中它等同「不换皮」，但仍算在皮肤列表里，方便随时切回来。
@property (nonatomic, assign) BOOL systemDefault;

@property (nonatomic, strong) LDDKeyStyle *keyStyle;
@property (nonatomic, strong) LDDKeyStyle *specialKeyStyle;
@property (nonatomic, strong) LDDKeyStyle *returnKeyStyle;

/// 逐键贴图：键名（内部名 / 显示字符 / 文件名）-> 图片路径。
/// 对应 skin.json 里的 "keys" 字典，用于「逐键抓取系统键盘」得到的皮肤包：
/// 每颗键一张图，图片本身已经包含键帽底色和字符。
///
/// 1.0.28 起只记路径、不预解码：一套抓取皮肤有 40~60 张 3x PNG，之前
/// 每解析一次 skin.json 就把它们全部读进内存，而插件会注入到很多进程，
/// 启动时各自解一遍，既慢又占内存，表现为「装着插件时 App 启动慢、
/// 注销后图标半天不完」。现在只有真正要贴某颗键时才读那一张。
@property (nonatomic, strong, nullable) NSDictionary<NSString *, NSString *> *keyImagePaths;

/// 已按需解码过的贴图缓存
@property (nonatomic, strong, nullable) NSMutableDictionary<NSString *, UIImage *> *keyImages;

/// 按键盘平面分开的贴图表：keys.json 里 planes/<平面>/ 各自的键名 -> 图片。
/// 同一套皮肤会同时收录全键盘（33 键）和九宫格（18 键），两边都有 1~9、
/// 空格这类同名键，尺寸却差一倍。只查全局表会把九宫格的大键图贴到全键盘
/// 的数字行上，所以贴图时先按当前平面查，查不到才退回全局表。
@property (nonatomic, strong, nullable) NSDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *planeKeyImagePaths;

/// 这套皮肤要求「每颗键都必须有皮肤外观」：逐键贴图没命中时，
/// 用 keyStyle 的底色 + 字符补一块，绝不留系统原生键帽。
/// 微信输入法这类只换图、不换系统控件的皮肤由适配器置位。
@property (nonatomic, assign) BOOL fillMissingKeys;
/// 键帽相对键位的内缩比例（0~0.15）。微信皮肤里键帽小于键位格子，
/// 满铺会让相邻键帽粘在一起，按皮肤自己的网格留缝才像原样。
@property (nonatomic, assign) CGFloat keyInsetX;
@property (nonatomic, assign) CGFloat keyInsetY;

/// 按候选名依次查找逐键贴图（忽略大小写、@2x/@3x 后缀与扩展名）
- (nullable UIImage *)keyImageForNames:(NSArray<NSString *> *)names;

/// 先按平面查、再退回全局表。plane 传 keyplane 名（与 keys.json 的 dir 一致）。
- (nullable UIImage *)keyImageForNames:(NSArray<NSString *> *)names plane:(nullable NSString *)plane;

@property (nonatomic, strong, nullable) UIColor *keyboardBackground;
@property (nonatomic, strong, nullable) UIImage *keyboardBackgroundImage;
@property (nonatomic, assign) CGFloat keyboardBlur;

@property (nonatomic, copy, nullable) NSString *fontName;
@property (nonatomic, assign) CGFloat fontSize;

@property (nonatomic, assign) CGFloat keyGap;
@property (nonatomic, assign) CGFloat rowGap;
@property (nonatomic, assign) CGFloat edgeInset;

/// 从 skin.json 解析
+ (nullable instancetype)themeAtPath:(NSString *)path;

/// 内置皮肤（代码构建，便于首次启动即有内容）
+ (NSArray<LDDTheme *> *)builtinThemes;

/// 生成一张 320x210 的缩略预览（代码绘制，无需素材）
- (UIImage *)previewImageWithSize:(CGSize)size;

@end

NS_ASSUME_NONNULL_END
