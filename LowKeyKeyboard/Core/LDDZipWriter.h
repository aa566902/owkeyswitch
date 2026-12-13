//
//  LDDZipWriter.h
//  低调键盘 (LowKeyKeyboard)
//
//  极简 zip 打包（仅 store，不压缩）。用于把「皮肤格式模板」导出成一个
//  可以直接分享/解压的 .zip，让用户照着改图片和字段。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface LDDZipWriter : NSObject

/// 把 directory 下的全部文件（递归，保留相对路径）打包成 zipPath。
/// 已存在同名文件会被覆盖。
+ (BOOL)writeZipAtPath:(NSString *)zipPath
             fromDirectory:(NSString *)directory
                     error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
