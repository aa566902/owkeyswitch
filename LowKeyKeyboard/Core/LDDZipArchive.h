//
//  LDDZipArchive.h
//  低调键盘 (LowKeyKeyboard)
//
//  轻量 zip 解包（stored / deflate），用于导入皮肤素材包。
//  不依赖第三方库，仅使用系统 zlib。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface LDDZipArchive : NSObject

/// 解压 zip 到目标目录（目录必须不存在或为空）。成功返回 YES。
+ (BOOL)extractArchiveAtPath:(NSString *)zipPath
                      toPath:(NSString *)destination
                       error:(NSError **)error;

/// 读取 zip 内的文件名列表（调试 / 皮肤包探测用）
+ (nullable NSArray<NSString *> *)listEntriesAtPath:(NSString *)zipPath;

@end

NS_ASSUME_NONNULL_END
