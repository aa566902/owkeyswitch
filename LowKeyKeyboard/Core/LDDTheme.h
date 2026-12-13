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

/// 逐键贴图：键名（内部名 / 显示字符 / 文件名）-> 图片。
/// 对应 skin.json 里的 "keys" 字典，用于「逐键抓取系统键盘」得到的皮肤包：
/// 每颗键一张图，图片本身已经包含键帽底色和字符。
@property (nonatomic, strong, nullable) NSDictionary<NSString *, UIImage *> *keyImages;

/// 按候选名依次查找逐键贴图（忽略大小写、@2x/@3x 后缀与扩展名）
- (nullable UIImage *)keyImageForNames:(NSArray<NSString *> *)names;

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
