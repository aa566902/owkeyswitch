//
//  LDDZipArchive.m
//  低调键盘 (LowKeyKeyboard)
//

#import "LDDZipArchive.h"
#import <zlib.h>

static NSString *const LDDZipErrorDomain = @"com.lowkey.keyboard.zip";

static uint16_t LDDReadLE16(const uint8_t *p) {
    return (uint16_t)(p[0] | (p[1] << 8));
}

static uint32_t LDDReadLE32(const uint8_t *p) {
    return (uint32_t)(p[0] | (p[1] << 8) | (p[2] << 16) | ((uint32_t)p[3] << 24));
}

@implementation LDDZipArchive

+ (NSError *)errorWithCode:(NSInteger)code message:(NSString *)message {
    return [NSError errorWithDomain:LDDZipErrorDomain code:code
                           userInfo:@{NSLocalizedDescriptionKey: message ?: @"解压失败"}];
}

/// 在内存中解压一段 raw deflate 数据
+ (nullable NSData *)inflateRaw:(NSData *)compressed expectedSize:(NSUInteger)expected {
    if (compressed.length == 0) return [NSData data];
    NSUInteger capacity = MAX(expected, (NSUInteger)4096);
    NSMutableData *output = [NSMutableData dataWithLength:capacity];

    z_stream stream;
    memset(&stream, 0, sizeof(stream));
    if (inflateInit2(&stream, -MAX_WBITS) != Z_OK) return nil;

    stream.next_in = (Bytef *)compressed.bytes;
    stream.avail_in = (uInt)compressed.length;

    int status = Z_OK;
    while (status == Z_OK) {
        if (stream.total_out >= output.length) {
            [output increaseLengthBy:MAX(capacity / 2, (NSUInteger)8192)];
        }
        stream.next_out = (Bytef *)output.mutableBytes + stream.total_out;
        stream.avail_out = (uInt)(output.length - stream.total_out);
        status = inflate(&stream, Z_NO_FLUSH);
        if (status == Z_STREAM_END) break;
        if (status != Z_OK && status != Z_BUF_ERROR) break;
        if (status == Z_BUF_ERROR && stream.avail_in == 0) break;
        if (stream.avail_in == 0 && stream.avail_out > 0) break;
    }
    NSUInteger produced = stream.total_out;
    inflateEnd(&stream);

    if (status != Z_STREAM_END && produced == 0) return nil;
    [output setLength:produced];
    return output;
}

+ (BOOL)isSafeRelativePath:(NSString *)path {
    if (path.length == 0) return NO;
    if ([path hasPrefix:@"/"]) return NO;
    if ([path containsString:@".."]) return NO;
    if ([path containsString:@"\\"]) return NO;
    return YES;
}

+ (nullable NSData *)dataForEntry:(const uint8_t *)bytes
                           length:(NSUInteger)length
                     localOffset:(uint32_t)localOffset
                       method:(uint16_t)method
                 compressedSize:(uint32_t)compressedSize
               uncompressedSize:(uint32_t)uncompressedSize {
    if (localOffset + 30 > length) return nil;
    const uint8_t *local = bytes + localOffset;
    if (LDDReadLE32(local) != 0x04034b50) return nil;

    uint16_t nameLength = LDDReadLE16(local + 26);
    uint16_t extraLength = LDDReadLE16(local + 28);
    NSUInteger dataOffset = (NSUInteger)localOffset + 30 + nameLength + extraLength;
    if (dataOffset + compressedSize > length) return nil;

    NSData *payload = [NSData dataWithBytes:bytes + dataOffset length:compressedSize];
    if (method == 0) return payload;
    if (method == 8) return [self inflateRaw:payload expectedSize:uncompressedSize];
    return nil;
}

+ (BOOL)extractArchiveAtPath:(NSString *)zipPath
                      toPath:(NSString *)destination
                       error:(NSError **)error {
    NSData *archive = [NSData dataWithContentsOfFile:zipPath options:NSDataReadingMappedIfSafe error:error];
    if (!archive) return NO;

    const uint8_t *bytes = archive.bytes;
    NSUInteger length = archive.length;
    if (length < 22) {
        if (error) *error = [self errorWithCode:1 message:@"不是有效的 ZIP 文件"];
        return NO;
    }

    // 从尾部向前找 EOCD
    NSInteger eocd = -1;
    NSUInteger scanStart = length > 65557 ? length - 65557 : 0;
    for (NSInteger i = (NSInteger)length - 22; i >= (NSInteger)scanStart; i--) {
        if (LDDReadLE32(bytes + i) == 0x06054b50) { eocd = i; break; }
    }
    if (eocd < 0) {
        if (error) *error = [self errorWithCode:2 message:@"ZIP 缺少中央目录"];
        return NO;
    }

    uint16_t entryCount = LDDReadLE16(bytes + eocd + 10);
    uint32_t cdOffset = LDDReadLE32(bytes + eocd + 16);
    if (cdOffset >= length) {
        if (error) *error = [self errorWithCode:3 message:@"ZIP 中央目录损坏"];
        return NO;
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:destination]) {
        if (![fm createDirectoryAtPath:destination withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    }

    NSUInteger cursor = cdOffset;
    for (uint16_t i = 0; i < entryCount; i++) {
        if (cursor + 46 > length) break;
        const uint8_t *entry = bytes + cursor;
        if (LDDReadLE32(entry) != 0x02014b50) break;

        uint16_t method = LDDReadLE16(entry + 10);
        uint32_t compressedSize = LDDReadLE32(entry + 20);
        uint32_t uncompressedSize = LDDReadLE32(entry + 24);
        uint16_t nameLength = LDDReadLE16(entry + 28);
        uint16_t extraLength = LDDReadLE16(entry + 30);
        uint16_t commentLength = LDDReadLE16(entry + 32);
        uint32_t localOffset = LDDReadLE32(entry + 42);

        if (cursor + 46 + nameLength > length) break;
        NSString *name = [[NSString alloc] initWithBytes:entry + 46 length:nameLength encoding:NSUTF8StringEncoding];
        if (!name) name = [[NSString alloc] initWithBytes:entry + 46 length:nameLength encoding:NSISOLatin1StringEncoding];

        cursor += 46 + nameLength + extraLength + commentLength;

        if (![self isSafeRelativePath:name]) continue;

        NSString *targetPath = [destination stringByAppendingPathComponent:name];
        BOOL isDirectory = [name hasSuffix:@"/"];

        if (isDirectory) {
            [fm createDirectoryAtPath:targetPath withIntermediateDirectories:YES attributes:nil error:NULL];
            continue;
        }

        // 跳过 macOS 资源分支
        if ([name hasPrefix:@"__MACOSX/"] || [name.lastPathComponent hasPrefix:@"._"]) continue;

        NSData *data = [self dataForEntry:bytes length:length localOffset:localOffset
                                   method:method compressedSize:compressedSize
                         uncompressedSize:uncompressedSize];
        if (!data) continue;

        NSString *parent = [targetPath stringByDeletingLastPathComponent];
        [fm createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:NULL];
        [data writeToFile:targetPath atomically:YES];
    }
    return YES;
}

+ (nullable NSArray<NSString *> *)listEntriesAtPath:(NSString *)zipPath {
    NSData *archive = [NSData dataWithContentsOfFile:zipPath];
    if (!archive) return nil;
    const uint8_t *bytes = archive.bytes;
    NSUInteger length = archive.length;
    if (length < 22) return nil;

    NSInteger eocd = -1;
    for (NSInteger i = (NSInteger)length - 22; i >= 0; i--) {
        if (LDDReadLE32(bytes + i) == 0x06054b50) { eocd = i; break; }
    }
    if (eocd < 0) return nil;

    uint16_t entryCount = LDDReadLE16(bytes + eocd + 10);
    uint32_t cdOffset = LDDReadLE32(bytes + eocd + 16);
    if (cdOffset >= length) return nil;

    NSMutableArray *names = [NSMutableArray array];
    NSUInteger cursor = cdOffset;
    for (uint16_t i = 0; i < entryCount; i++) {
        if (cursor + 46 > length) break;
        const uint8_t *entry = bytes + cursor;
        if (LDDReadLE32(entry) != 0x02014b50) break;
        uint16_t nameLength = LDDReadLE16(entry + 28);
        uint16_t extraLength = LDDReadLE16(entry + 30);
        uint16_t commentLength = LDDReadLE16(entry + 32);
        if (cursor + 46 + nameLength > length) break;
        NSString *name = [[NSString alloc] initWithBytes:entry + 46 length:nameLength encoding:NSUTF8StringEncoding];
        if (name) [names addObject:name];
        cursor += 46 + nameLength + extraLength + commentLength;
    }
    return names;
}

@end
