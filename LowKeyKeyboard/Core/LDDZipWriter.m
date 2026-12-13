//
//  LDDZipWriter.m
//  低调键盘 (LowKeyKeyboard)
//
//  ZIP 规范（APPNOTE 6.3）最小实现：只写 stored（method 0）条目。
//  皮肤模板里最大的文件是几十 KB 的示例图，不压缩完全够用，也避免了
//  deflate 编码器的额外代码与潜在崩溃点。
//

#import "LDDZipWriter.h"
#import <zlib.h>

static NSString *const LDDZipErrorDomain = @"com.lowkey.zipwriter";

#pragma mark - 小端写入

static void LDDAppendU16(NSMutableData *data, uint16_t v) {
    uint8_t b[2] = { (uint8_t)(v & 0xff), (uint8_t)((v >> 8) & 0xff) };
    [data appendBytes:b length:2];
}

static void LDDAppendU32(NSMutableData *data, uint32_t v) {
    uint8_t b[4] = { (uint8_t)(v & 0xff), (uint8_t)((v >> 8) & 0xff),
                     (uint8_t)((v >> 16) & 0xff), (uint8_t)((v >> 24) & 0xff) };
    [data appendBytes:b length:4];
}

/// DOS 时间/日期（zip 头用），取当前本地时间即可，不影响解压
static void LDDDosDateTime(uint16_t *outTime, uint16_t *outDate) {
    NSCalendar *cal = [NSCalendar currentCalendar];
    NSDateComponents *c = [cal components:(NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay |
                                          NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond)
                                 fromDate:[NSDate date]];
    NSInteger year = MAX(1980, c.year);
    *outTime = (uint16_t)((c.hour << 11) | (c.minute << 5) | (c.second / 2));
    *outDate = (uint16_t)(((year - 1980) << 9) | (c.month << 5) | c.day);
}

@implementation LDDZipWriter

+ (BOOL)writeZipAtPath:(NSString *)zipPath
         fromDirectory:(NSString *)directory
                 error:(NSError **)error {
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:directory isDirectory:&isDir] || !isDir) {
        if (error) *error = [NSError errorWithDomain:LDDZipErrorDomain code:1
                                            userInfo:@{NSLocalizedDescriptionKey: @"模板目录不存在"}];
        return NO;
    }

    // 收集文件（保留相对路径，排序保证输出稳定）
    NSMutableArray<NSString *> *relatives = [NSMutableArray array];
    NSDirectoryEnumerator *en = [fm enumeratorAtPath:directory];
    for (NSString *rel in en) {
        NSString *full = [directory stringByAppendingPathComponent:rel];
        BOOL sub = NO;
        if ([fm fileExistsAtPath:full isDirectory:&sub] && !sub) [relatives addObject:rel];
    }
    [relatives sortUsingSelector:@selector(compare:)];

    uint16_t dosTime = 0, dosDate = 0;
    LDDDosDateTime(&dosTime, &dosDate);

    NSMutableData *out = [NSMutableData data];
    NSMutableData *central = [NSMutableData data];
    NSUInteger count = 0;

    for (NSString *rel in relatives) {
        NSString *full = [directory stringByAppendingPathComponent:rel];
        NSData *content = [NSData dataWithContentsOfFile:full];
        if (!content) continue;

        NSData *nameData = [rel dataUsingEncoding:NSUTF8StringEncoding];
        if (nameData.length == 0 || nameData.length > 0xffff) continue;

        uLong crc = crc32(0L, Z_NULL, 0);
        crc = crc32(crc, content.bytes, (uInt)content.length);

        NSUInteger localOffset = out.length;

        // ---- 本地文件头
        LDDAppendU32(out, 0x04034b50);
        LDDAppendU16(out, 20);            // version needed
        LDDAppendU16(out, 0x0800);        // flags: UTF-8 文件名
        LDDAppendU16(out, 0);             // method: store
        LDDAppendU16(out, dosTime);
        LDDAppendU16(out, dosDate);
        LDDAppendU32(out, (uint32_t)crc);
        LDDAppendU32(out, (uint32_t)content.length);   // compressed
        LDDAppendU32(out, (uint32_t)content.length);   // uncompressed
        LDDAppendU16(out, (uint16_t)nameData.length);
        LDDAppendU16(out, 0);             // extra len
        [out appendData:nameData];
        [out appendData:content];

        // ---- 中央目录项
        LDDAppendU32(central, 0x02014b50);
        LDDAppendU16(central, 20);        // version made by
        LDDAppendU16(central, 20);        // version needed
        LDDAppendU16(central, 0x0800);
        LDDAppendU16(central, 0);
        LDDAppendU16(central, dosTime);
        LDDAppendU16(central, dosDate);
        LDDAppendU32(central, (uint32_t)crc);
        LDDAppendU32(central, (uint32_t)content.length);
        LDDAppendU32(central, (uint32_t)content.length);
        LDDAppendU16(central, (uint16_t)nameData.length);
        LDDAppendU16(central, 0);         // extra
        LDDAppendU16(central, 0);         // comment
        LDDAppendU16(central, 0);         // disk start
        LDDAppendU16(central, 0);         // internal attrs
        LDDAppendU32(central, 0);         // external attrs
        LDDAppendU32(central, (uint32_t)localOffset);
        [central appendData:nameData];

        count++;
    }

    if (count == 0) {
        if (error) *error = [NSError errorWithDomain:LDDZipErrorDomain code:2
                                            userInfo:@{NSLocalizedDescriptionKey: @"模板目录里没有文件"}];
        return NO;
    }

    NSUInteger centralOffset = out.length;
    [out appendData:central];

    // ---- 中央目录结束记录
    LDDAppendU32(out, 0x06054b50);
    LDDAppendU16(out, 0);
    LDDAppendU16(out, 0);
    LDDAppendU16(out, (uint16_t)count);
    LDDAppendU16(out, (uint16_t)count);
    LDDAppendU32(out, (uint32_t)central.length);
    LDDAppendU32(out, (uint32_t)centralOffset);
    LDDAppendU16(out, 0);

    [fm removeItemAtPath:zipPath error:NULL];
    if (![out writeToFile:zipPath atomically:YES]) {
        if (error) *error = [NSError errorWithDomain:LDDZipErrorDomain code:3
                                            userInfo:@{NSLocalizedDescriptionKey: @"写入 zip 失败，请检查目录权限"}];
        return NO;
    }
    return YES;
}

@end
