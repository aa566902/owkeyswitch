#import "LKTPrefs.h"
#import <zlib.h>

// ============================================================
// MiniUnzip —— 纯 C/ObjC 实现的 ZIP 解压
// 支持 stored(0) 与 deflate(8)，用于偏好面板导入自定义主题 zip
// ============================================================

#define ZSIG_LOCAL   0x04034b50u
#define ZSIG_CENTRAL 0x02014b50u
#define ZSIG_EOCD    0x06054b50u

static inline uint16_t zu16(const uint8_t *p) {
    return (uint16_t)(p[0] | (p[1] << 8));
}
static inline uint32_t zu32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static NSString *ZName(const uint8_t *p, uint16_t len, BOOL utf8) {
    NSData *d = [NSData dataWithBytes:p length:len];
    NSString *s = utf8
        ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding]
        : [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding];
    if (!s) s = [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding];
    if (!s) s = @"";
    return s;
}

static BOOL ZPathSafe(NSString *destRoot, NSString *rel) {
    if ([rel hasPrefix:@"/"]) return NO;
    for (NSString *c in [rel pathComponents]) {
        if ([c isEqualToString:@".."]) return NO;
    }
    NSString *full = [destRoot stringByAppendingPathComponent:rel];
    NSString *std = [full stringByStandardizingPath];
    NSString *rootStd = [destRoot stringByStandardizingPath];
    if (![std hasPrefix:rootStd]) return NO;
    return YES;
}

static NSError *ZError(void) {
    return [NSError errorWithDomain:@"com.yg.lowkeytheme"
                               code:1
                           userInfo:@{NSLocalizedDescriptionKey:
                                      @"ZIP 解析失败（压缩方式不支持、文件损坏或缺少 theme.plist）"}];
}

BOOL LKTUnzipData(NSData *data, NSString *destDir, NSError **error) {
#define ZFAIL() do { if (error) *error = ZError(); return NO; } while (0)
    if (error) *error = nil;
    const uint8_t *p = (const uint8_t *)data.bytes;
    NSUInteger len = data.length;
    if (!p || len < 22) ZFAIL();

    // 1. 从尾部扫描 EOCD
    const uint8_t *eocd = NULL;
    for (NSUInteger i = (len >= 22 ? len - 22 : 0) + 1; i-- > 0;) {
        if (zu32(p + i) == ZSIG_EOCD) { eocd = p + i; break; }
    }
    if (!eocd || eocd + 22 > p + len) ZFAIL();
    uint16_t count = zu16(eocd + 10);
    uint32_t cdOff = zu32(eocd + 16);
    if (cdOff + 4 > len) ZFAIL();

    // 2. 目标目录：清空重建
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm removeItemAtPath:destDir error:NULL];
    [fm createDirectoryAtPath:destDir withIntermediateDirectories:YES attributes:nil error:NULL];

    // 3. 遍历 central directory
    const uint8_t *c = p + cdOff;
    for (uint16_t i = 0; i < count; i++) {
        if (c + 46 > p + len || zu32(c) != ZSIG_CENTRAL) ZFAIL();
        uint16_t flag    = zu16(c + 8);
        uint16_t method  = zu16(c + 10);
        uint32_t csize   = zu32(c + 20);
        uint32_t usize   = zu32(c + 24);
        uint16_t nameLen = zu16(c + 28);
        uint16_t extraLen = zu16(c + 30);
        uint16_t commentLen = zu16(c + 32);
        uint32_t localOff = zu32(c + 42);
        if (c + 46 + nameLen + extraLen + commentLen > p + len) ZFAIL();
        NSString *name = ZName(c + 46, nameLen, (flag & 0x800) != 0);
        c += 46 + nameLen + extraLen + commentLen;

        // 不支持带 data descriptor（流式压缩）且未存大小的条目
        if ((flag & 0x8) && csize == 0) ZFAIL();

        // local header
        const uint8_t *l = p + localOff;
        if (l + 30 > p + len || zu32(l) != ZSIG_LOCAL) ZFAIL();
        uint16_t lnameLen = zu16(l + 26);
        uint16_t lextraLen = zu16(l + 28);
        const uint8_t *raw = l + 30 + lnameLen + lextraLen;
        if (raw + csize > p + len) ZFAIL();

        if (!ZPathSafe(destDir, name)) ZFAIL();
        NSString *full = [destDir stringByAppendingPathComponent:name];

        if ([name hasSuffix:@"/"]) {
            [fm createDirectoryAtPath:full withIntermediateDirectories:YES attributes:nil error:NULL];
            continue;
        }
        [fm createDirectoryAtPath:[full stringByDeletingLastPathComponent]
           withIntermediateDirectories:YES attributes:nil error:NULL];

        NSMutableData *out = [NSMutableData dataWithCapacity:usize];
        if (method == 0) {
            [out appendBytes:raw length:csize];
        } else if (method == 8) {
            z_stream zs;
            memset(&zs, 0, sizeof(zs));
            if (inflateInit2(&zs, -MAX_WBITS) != Z_OK) ZFAIL();
            zs.next_in = (Bytef *)raw;
            zs.avail_in = (uInt)csize;
            uint8_t buf[32768];
            int rc = Z_OK;
            while (1) {
                zs.next_out = buf;
                zs.avail_out = sizeof(buf);
                rc = inflate(&zs, Z_NO_FLUSH);
                NSUInteger got = sizeof(buf) - zs.avail_out;
                if (got) [out appendBytes:buf length:got];
                if (rc == Z_STREAM_END) break;
                if (rc != Z_OK) { inflateEnd(&zs); ZFAIL(); }
                if (zs.avail_in == 0 && zs.avail_out > 0) break;
            }
            inflateEnd(&zs);
        } else {
            ZFAIL();
        }
        [out writeToFile:full atomically:YES];
    }

    // 4. 若 zip 内容整体包在单一子目录里，上移一层
    NSArray *items = [fm contentsOfDirectoryAtPath:destDir error:NULL];
    if (items.count == 1) {
        NSString *sub = [destDir stringByAppendingPathComponent:items.firstObject];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:sub isDirectory:&isDir] && isDir &&
            [fm fileExistsAtPath:[sub stringByAppendingPathComponent:@"theme.plist"]]) {
            for (NSString *f in [fm contentsOfDirectoryAtPath:sub error:NULL]) {
                [fm moveItemAtPath:[sub stringByAppendingPathComponent:f]
                             toPath:[destDir stringByAppendingPathComponent:f]
                             error:NULL];
            }
            [fm removeItemAtPath:sub error:NULL];
        }
    }

    // 5. 校验主题描述文件
    if (![fm fileExistsAtPath:[destDir stringByAppendingPathComponent:@"theme.plist"]]) ZFAIL();
    return YES;
#undef ZFAIL
}
