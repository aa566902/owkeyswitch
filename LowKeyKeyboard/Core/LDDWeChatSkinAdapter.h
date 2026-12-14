//
//  LDDWeChatSkinAdapter.h
//  低调键盘 (LowKeyKeyboard)
//
//  微信输入法皮肤格式适配器。
//
//  背景：微信输入法（com.tencent.wetype.keyboard）的皮肤包是私有格式——
//  style.ini 定义配色，t26_pinyin.ini / t9_pinyin.ini 用 [KEY_X] RECT=...
//  img=... 定义每个键位的位置与键帽图，图片用中文/数字命名且是「纯色键帽
//  底、不含字符」（字符由微信自己按 FONT/TINT 动态绘制）。
//
//  这套格式交给通用的「英文命名 + skin.json」解析器完全认不出来，导入后
//  只是按 style.ini 里过期的浅色默认值染了个底，外观几乎不变 —— 这就是
//  用户反馈的「微信输入法皮肤导入不生效」。
//
//  本适配器负责把微信皮肤翻译成低调键盘能用的皮肤：
//    1. 解析 ini 得到每个键的 RECT / 输入字符 / 功能 / 键帽图 / 字体 / 字符色；
//    2. 从键帽图取真实主色（微信作者常只换图不改 style.ini，必须按图取色）；
//    3. 用「主色圆角矩形 + 自绘字符」合成一张自带字符的标准键帽 PNG；
//    4. 输出 keys 映射（含系统键名别名）与底板，供 overlay 逐键贴图使用。
//
//  为什么必须走逐键贴图：系统键盘的字母键没有独立视图（整块键帽是一张
//  系统位图），颜色方案只能染底板、碰不到字母键帽；只有按 keyplane 几何
//  铺图的 overlay 才能让字母键真正换皮。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface LDDWeChatSkinAdapter : NSObject

/// 判断目录是否为微信输入法皮肤。
/// 判据：存在 t26_pinyin.ini 或 t9_pinyin.ini（微信皮肤的标志性文件）。
+ (BOOL)isWeChatSkinAtDirectory:(NSString *)directory;

/// 把微信皮肤目录转换成低调键盘的 skin 字典。
/// 会在 directory/assets/keys/ 下生成合成后的键帽 PNG，并在 dictionary 里
/// 返回 keys 映射；失败返回 nil（调用方回退到通用解析器）。
/// @param directory 已解压、已钻取到实际皮肤根目录
/// @param name      显示名（一般是 zip 文件名）
+ (nullable NSDictionary *)skinDictionaryForDirectory:(NSString *)directory
                                         suggestedName:(nullable NSString *)name;

@end

NS_ASSUME_NONNULL_END
