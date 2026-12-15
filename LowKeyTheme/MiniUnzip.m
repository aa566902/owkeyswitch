#import "LKTPrefs.h"
#import <zlib.h>
#include <string.h>

// ============================================================
// MiniUnzip —— 纯 C/ObjC 实现的 ZIP 解压
// 支持 stored(0) 与 deflate(8)，支持 ZIP64、data descriptor；
// 自动忽略 __MACOSX / .DS_Store / AppleDouble 垃圾文件；
// 自动寻找主题根目录（含 theme.plist 或 Icons/IconBundles/UI），
// 缺少 theme.plist 但存在图标目录时自动生成最小 theme.plist。
// ============================================================

#define ZSIG_LOCAL   0x04034b50u
#define ZSIG_CENTRAL 0x02014b50u
#define ZSIG_EOCD    0x06054b50u
#define ZSIG_EOCD64  0x06064b50u
#define ZSIG_LOC64   0x07064b50u

#define ZMAX_TOTAL_BYTES (256ull * 1024ull * 1024ull)

static inline uint16_t zu16(const uint8_t *p) {
    return (uint16_t)(p[0] | (p[1] << 8));
}
static inline uint32_t zu32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}
static inline uint64_t zu64(const uint8_t *p) {
    return (uint64_t)zu32(p) | ((uint64_t)zu32(p + 4) << 32);
}

static NSError *ZErrorMsg(NSString *msg) {
    return [NSError errorWithDomain:@"com.yg.lowkeytheme"
                               code:1
                           userInfo:@{NSLocalizedDescriptionKey: msg}];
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
    if (rel.length == 0) return NO;
    if ([rel hasPrefix:@"/"] || [rel hasPrefix:@"\\"]) return NO;
    for (NSString *c in [rel pathComponents]) {
        if ([c isEqualToString:@".."]) return NO;
    }
    NSString *full = [destRoot stringByAppendingPathComponent:rel];
    NSString *std = [full stringByStandardizingPath];
    NSString *rootStd = [destRoot stringByStandardizingPath];
    if (![std hasPrefix:rootStd]) return NO;
    if (std.length > rootStd.length && [std characterAtIndex:rootStd.length] != '/') return NO;
    return YES;
}

static BOOL ZIsJunkPath(NSString *name) {
    if ([name hasPrefix:@"__MACOSX/"]) return YES;
    for (NSString *c in [name pathComponents]) {
        if ([c isEqualToString:@"__MACOSX"]) return YES;
        if ([c isEqualToString:@".DS_Store"]) return YES;
        if ([c hasPrefix:@"._"]) return YES;
    }
    return NO;
}

static NSString *ZStripLeadingDotSlash(NSString *name) {
    while ([name hasPrefix:@"./"]) name = [name substringFromIndex:2];
    while ([name hasPrefix:@"/"]) name = [name substringFromIndex:1];
    return name;
}

static void ZCleanTmp(NSString *tmp) {
    if (tmp.length) [[NSFileManager defaultManager] removeItemAtPath:tmp error:NULL];
}

static BOOL ZFindThemeRootInDir(NSString *dir, NSInteger depth, NSString **outRoot, BOOL *outHasPlist) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *items = [[fm contentsOfDirectoryAtPath:dir error:NULL]
                      sortedArrayUsingSelector:@selector(compare:)];
    if (!items) return NO;

    // 1) 本目录直接有 theme.plist（大小写不敏感）
    for (NSString *f in items) {
        if ([f.lowercaseString isEqualToString:@"theme.plist"]) {
            *outRoot = dir;
            *outHasPlist = YES;
            return YES;
        }
    }
    // 2) 本目录就是 SnowBoard 风格主题目录（含 Icons/IconBundles/UI/Bundles/Mask 等）
    for (NSString *subName in @[@"IconBundles", @"Icons", @"UI", @"UIImages", @"Bundles", @"Mask", @"Masks", @"IconMask", @"MaskImages"]) {
        BOOL isDir = NO;
        NSString *cand = [dir stringByAppendingPathComponent:subName];
        if ([fm fileExistsAtPath:cand isDirectory:&isDir] && isDir) {
            NSArray *files = [fm contentsOfDirectoryAtPath:cand error:NULL];
            for (NSString *ifile in files) {
                NSString *ext = ifile.pathExtension.lowercaseString;
                if ([ext isEqualToString:@"png"] || [ext isEqualToString:@"jpg"]) {
                    *outRoot = dir;
                    *outHasPlist = NO;
                    return YES;
                }
                // Bundles/<bundleid>/... 这类嵌套目录也要认
                if ([subName isEqualToString:@"Bundles"] || [subName isEqualToString:@"UIImages"]) {
                    BOOL subDir = NO;
                    if ([fm fileExistsAtPath:[cand stringByAppendingPathComponent:ifile] isDirectory:&subDir] && subDir) {
                        *outRoot = dir;
                        *outHasPlist = NO;
                        return YES;
                    }
                }
            }
        }
    }
    if (depth <= 0) return NO;

    // 3) 递归找含 theme.plist 的子目录
    for (NSString *f in items) {
        if (ZIsJunkPath(f)) continue;
        NSString *sub = [dir stringByAppendingPathComponent:f];
        BOOL isDir = NO;
        if ([fm fileExistsAtPath:sub isDirectory:&isDir] && isDir) {
            if (ZFindThemeRootInDir(sub, depth - 1, outRoot, outHasPlist)) return YES;
        }
    }
    return NO;
}

BOOL LKTUnzipDataNamed(NSData *data, NSString *destDir, NSString *themeName, NSError **error) {
    if (error) *error = nil;
    NSString *tmp = nil;
    if (!data || data.length == 0) {
        if (error) *error = ZErrorMsg(@"ZIP 文件为空或无法读取");
        return NO;
    }
    const uint8_t *p = (const uint8_t *)data.bytes;
    NSUInteger len = data.length;
    if (!p || len < 22) {
        if (error) *error = ZErrorMsg(@"ZIP 文件损坏（长度不足）");
        return NO;
    }

    // 1. 从尾部扫描 EOCD（最多回扫 64KB + 22）
    const uint8_t *eocd = NULL;
    NSUInteger minStart = (len > 65557) ? (len - 65557) : 0;
    for (NSUInteger i = len - 22; i + 1 > minStart; i--) {
        if (zu32(p + i) == ZSIG_EOCD) {
            uint16_t commentLen = zu16(p + i + 20);
            if (i + 22 + commentLen <= len) { eocd = p + i; break; }
        }
        if (i == 0) break;
    }
    if (!eocd) {
        if (error) *error = ZErrorMsg(@"ZIP 结构损坏：未找到目录结束记录（EOCD）");
        return NO;
    }

    uint64_t count   = zu16(eocd + 10);
    uint64_t cdOff   = zu32(eocd + 16);
    uint64_t cdSize  = zu32(eocd + 12);

    // Zip64 EOCD
    if (eocd - p >= 20 && zu32(eocd - 20) == ZSIG_LOC64) {
        uint64_t z64off = zu64(eocd - 12);
        if (z64off + 56 <= len && zu32(p + z64off) == ZSIG_EOCD64) {
            const uint8_t *z64 = p + z64off;
            count  = zu64(z64 + 32);
            cdSize = zu64(z64 + 40);
            cdOff  = zu64(z64 + 48);
        }
    }
    if (cdOff >= len || cdSize > len) {
        if (error) *error = ZErrorMsg(@"ZIP 结构损坏：中央目录偏移越界");
        return NO;
    }
    if (count > 100000) {
        if (error) *error = ZErrorMsg(@"ZIP 条目数量异常");
        return NO;
    }

    // 2. 准备临时目录
    NSFileManager *fm = [NSFileManager defaultManager];
    tmp = [destDir stringByAppendingString:@".tmp"];
    [fm removeItemAtPath:tmp error:NULL];
    if (![fm createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:nil error:NULL]) {
        if (error) *error = ZErrorMsg([NSString stringWithFormat:@"无法创建解压目录：%@", tmp]);
        return NO;
    }

    uint64_t totalOut = 0;
    const uint8_t *c = p + cdOff;
    const uint8_t *end = p + len;

    for (uint64_t i = 0; i < count; i++) {
        if (c + 46 > end || zu32(c) != ZSIG_CENTRAL) {
            if (error) *error = ZErrorMsg([NSString stringWithFormat:@"ZIP 中央目录损坏（第 %llu 项）", (unsigned long long)i]);
            { ZCleanTmp(tmp); return NO; }
        }
        uint16_t flag    = zu16(c + 8);
        uint16_t method  = zu16(c + 10);
        uint64_t csize   = zu32(c + 20);
        uint64_t usize   = zu32(c + 24);
        uint16_t nameLen = zu16(c + 28);
        uint16_t extraLen = zu16(c + 30);
        uint16_t commentLen = zu16(c + 32);
        uint64_t localOff = zu32(c + 42);
        if (c + 46 + nameLen + extraLen + commentLen > end) {
            if (error) *error = ZErrorMsg(@"ZIP 中央目录条目越界");
            { ZCleanTmp(tmp); return NO; }
        }
        NSString *name = ZName(c + 46, nameLen, (flag & 0x800) != 0);

        // Zip64 extra field
        if (nameLen && (csize == 0xFFFFFFFFull || usize == 0xFFFFFFFFull || localOff == 0xFFFFFFFFull)) {
            const uint8_t *ex = c + 46 + nameLen;
            const uint8_t *exEnd = ex + extraLen;
            while (ex + 4 <= exEnd) {
                uint16_t eid = zu16(ex);
                uint16_t esz = zu16(ex + 2);
                if (ex + 4 + esz > exEnd) break;
                if (eid == 0x0001) {
                    const uint8_t *q = ex + 4;
                    const uint8_t *qEnd = ex + 4 + esz;
                    if (usize == 0xFFFFFFFFull && q + 8 <= qEnd) { usize = zu64(q); q += 8; }
                    if (csize == 0xFFFFFFFFull && q + 8 <= qEnd) { csize = zu64(q); q += 8; }
                    if (localOff == 0xFFFFFFFFull && q + 8 <= qEnd) { localOff = zu64(q); q += 8; }
                }
                ex += 4 + esz;
            }
        }
        c += 46 + nameLen + extraLen + commentLen;

        name = ZStripLeadingDotSlash(name);
        if (name.length == 0) continue;
        if (ZIsJunkPath(name)) continue;
        if (!ZPathSafe(tmp, name)) {
            if (error) *error = ZErrorMsg(@"ZIP 内含不安全路径，已中止导入");
            { ZCleanTmp(tmp); return NO; }
        }

        NSString *full = [tmp stringByAppendingPathComponent:name];
        if ([name hasSuffix:@"/"]) {
            [fm createDirectoryAtPath:full withIntermediateDirectories:YES attributes:nil error:NULL];
            continue;
        }

        if ((flag & 0x8) && csize == 0 && usize != 0) {
            if (error) *error = ZErrorMsg(@"ZIP 使用了不支持的流式压缩（缺少条目大小），请用文件 App 重新压缩");
            { ZCleanTmp(tmp); return NO; }
        }
        if (localOff + 30 > len) {
            if (error) *error = ZErrorMsg(@"ZIP 本地文件头越界");
            { ZCleanTmp(tmp); return NO; }
        }
        const uint8_t *l = p + localOff;
        if (zu32(l) != ZSIG_LOCAL) {
            if (error) *error = ZErrorMsg(@"ZIP 本地文件头损坏");
            { ZCleanTmp(tmp); return NO; }
        }
        uint16_t lnameLen = zu16(l + 26);
        uint16_t lextraLen = zu16(l + 28);
        const uint8_t *raw = l + 30 + lnameLen + lextraLen;
        if (raw + csize > end) {
            if (error) *error = ZErrorMsg(@"ZIP 数据区越界（文件可能被截断）");
            { ZCleanTmp(tmp); return NO; }
        }
        if (totalOut + usize > ZMAX_TOTAL_BYTES) {
            if (error) *error = ZErrorMsg(@"ZIP 解压后体积过大，已中止");
            { ZCleanTmp(tmp); return NO; }
        }

        [fm createDirectoryAtPath:[full stringByDeletingLastPathComponent]
           withIntermediateDirectories:YES attributes:nil error:NULL];

        NSData *outData = nil;
        if (method == 0) {
            if (csize != usize) {
                // 某些工具 stored 条目大小略有出入，以 csize 为准
            }
            outData = [NSData dataWithBytes:raw length:(NSUInteger)csize];
        } else if (method == 8) {
            z_stream zs;
            memset(&zs, 0, sizeof(zs));
            if (inflateInit2(&zs, -MAX_WBITS) != Z_OK) {
                if (error) *error = ZErrorMsg(@"zlib 初始化失败");
                { ZCleanTmp(tmp); return NO; }
            }
            zs.next_in = (Bytef *)raw;
            zs.avail_in = (uInt)csize;
            NSMutableData *out = [NSMutableData dataWithCapacity:(NSUInteger)MIN(usize, (uint64_t)1024 * 1024)];
            uint8_t buf[32768];
            int rc = Z_OK;
            BOOL streamErr = NO;
            while (1) {
                zs.next_out = buf;
                zs.avail_out = sizeof(buf);
                rc = inflate(&zs, Z_NO_FLUSH);
                NSUInteger got = sizeof(buf) - zs.avail_out;
                if (got) [out appendBytes:buf length:got];
                if (rc == Z_STREAM_END) break;
                if (rc == Z_OK) {
                    if (zs.avail_in == 0 && got == 0) { streamErr = YES; break; }
                    continue;
                }
                if (rc == Z_BUF_ERROR) {
                    if (zs.avail_in == 0 && zs.avail_out > 0) break;
                    if (zs.avail_out == 0) continue;
                    streamErr = YES; break;
                }
                streamErr = YES; break;
            }
            inflateEnd(&zs);
            if (streamErr && out.length == 0) {
                if (error) *error = ZErrorMsg([NSString stringWithFormat:@"ZIP 解压失败（%@）", name]);
                { ZCleanTmp(tmp); return NO; }
            }
            outData = out;
        } else {
            if (error) *error = ZErrorMsg([NSString stringWithFormat:@"不支持的 ZIP 压缩方式（method=%u，条目 %@）", method, name]);
            { ZCleanTmp(tmp); return NO; }
        }

        totalOut += outData.length;
        if (![outData writeToFile:full atomically:YES]) {
            if (error) *error = ZErrorMsg([NSString stringWithFormat:@"无法写入文件：%@", name]);
            { ZCleanTmp(tmp); return NO; }
        }
    }

    // 3. 定位主题根目录（忽略垃圾目录后递归查找）
    NSString *root = nil;
    BOOL hasPlist = NO;
    if (!ZFindThemeRootInDir(tmp, 4, &root, &hasPlist)) {
        NSArray *top = [[fm contentsOfDirectoryAtPath:tmp error:NULL]
                        sortedArrayUsingSelector:@selector(compare:)];
        NSMutableArray *shown = [NSMutableArray array];
        for (NSString *f in top) {
            if (ZIsJunkPath(f)) continue;
            [shown addObject:f];
            if (shown.count >= 8) break;
        }
        if (error) {
            *error = ZErrorMsg([NSString stringWithFormat:
                @"ZIP 中未找到 theme.plist，也没有 Icons/IconBundles/UI/UIImages/Bundles/Mask 等主题目录。包内顶层内容：%@",
                shown.count ? [shown componentsJoinedByString:@", "] : @"（空）"]);
        }
        { ZCleanTmp(tmp); return NO; }
    }

    // 4. 缺少 theme.plist 时自动生成（兼容 SnowBoard 风格纯图标主题）
    if (!hasPlist) {
        NSString *display = (themeName.length ? themeName : @"ImportedTheme");
        NSDictionary *minimal = @{ @"DisplayName": display, @"Colors": @{} };
        NSString *plistPath = [root stringByAppendingPathComponent:@"theme.plist"];
        if (![minimal writeToFile:plistPath atomically:YES]) {
            if (error) *error = ZErrorMsg(@"无法生成 theme.plist");
            { ZCleanTmp(tmp); return NO; }
        }
    }

    // 校验 theme.plist 可解析
    NSString *plistPath = [root stringByAppendingPathComponent:@"theme.plist"];
    NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:plistPath];
    if (![plist isKindOfClass:[NSDictionary class]]) {
        // 尝试大小写不同的文件名
        NSString *alt = nil;
        for (NSString *f in [fm contentsOfDirectoryAtPath:root error:NULL]) {
            if ([f.lowercaseString isEqualToString:@"theme.plist"]) {
                alt = [root stringByAppendingPathComponent:f];
                break;
            }
        }
        plist = alt ? [NSDictionary dictionaryWithContentsOfFile:alt] : nil;
        if ([plist isKindOfClass:[NSDictionary class]] && alt) {
            [fm removeItemAtPath:plistPath error:NULL];
            [fm moveItemAtPath:alt toPath:plistPath error:NULL];
        }
    }
    if (![plist isKindOfClass:[NSDictionary class]]) {
        if (error) *error = ZErrorMsg(@"theme.plist 格式无效（需要是字典类型的 plist）");
        { ZCleanTmp(tmp); return NO; }
    }

    // 5. 把主题根目录移动到最终目录
    [fm removeItemAtPath:destDir error:NULL];
    NSError *mvErr = nil;
    if (![fm moveItemAtPath:root toPath:destDir error:&mvErr]) {
        // 跨卷时退化为拷贝
        if (![fm copyItemAtPath:root toPath:destDir error:&mvErr]) {
            if (error) *error = ZErrorMsg([NSString stringWithFormat:@"无法保存主题：%@",
                                           mvErr.localizedDescription ?: @"未知错误"]);
            { ZCleanTmp(tmp); return NO; }
        }
    }
    [fm removeItemAtPath:tmp error:NULL];
    return YES;

}

BOOL LKTUnzipData(NSData *data, NSString *destDir, NSError **error) {
    return LKTUnzipDataNamed(data, destDir, nil, error);
}
