//
//  LDDWeChatSkinAdapter.m
//  低调键盘 (LowKeyKeyboard)
//

#import "LDDWeChatSkinAdapter.h"
#import <UIKit/UIKit.h>
#import <CoreGraphics/CoreGraphics.h>

#pragma mark - 颜色 / 文本工具

/// 解析 ini 里的颜色 token。支持：
///   #RRGGBB / #RRGGBBAA / 0xRRGGBB / R,G,B
/// 也容忍微信的数组写法，例如 "['#FCFCFE','#BBBBBB66']" —— 取第一个能解析的色。
static UIColor *LDDColorFromToken(NSString *token) {
    if (![token isKindOfClass:[NSString class]] || token.length == 0) return nil;
    NSString *s = [token stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    NSRange hash = [s rangeOfString:@"#"];
    if (hash.location != NSNotFound) {
        s = [s substringFromIndex:hash.location + 1];
        NSMutableString *hex = [NSMutableString string];
        for (NSUInteger i = 0; i < s.length && hex.length < 8; i++) {
            unichar c = [s characterAtIndex:i];
            if ((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')) {
                [hex appendFormat:@"%C", c];
            } else {
                break;
            }
        }
        unsigned long long v = 0;
        if (![[NSScanner scannerWithString:hex] scanHexLongLong:&v]) return nil;
        if (hex.length >= 8) {
            return [UIColor colorWithRed:((v >> 24) & 0xFF) / 255.0
                                   green:((v >> 16) & 0xFF) / 255.0
                                    blue:((v >> 8) & 0xFF) / 255.0
                                   alpha:(v & 0xFF) / 255.0];
        }
        if (hex.length >= 6) {
            return [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0
                                   green:((v >> 8) & 0xFF) / 255.0
                                    blue:(v & 0xFF) / 255.0
                                   alpha:1.0];
        }
        if (hex.length == 3) {
            return [UIColor colorWithRed:((v >> 8) & 0xF) / 15.0
                                   green:((v >> 4) & 0xF) / 15.0
                                    blue:(v & 0xF) / 15.0
                                   alpha:1.0];
        }
        return nil;
    }

    // R,G,B
    NSArray *parts = [s componentsSeparatedByString:@","];
    if (parts.count >= 3) {
        CGFloat r = [parts[0] doubleValue] / 255.0;
        CGFloat g = [parts[1] doubleValue] / 255.0;
        CGFloat b = [parts[2] doubleValue] / 255.0;
        if (r <= 1 && g <= 1 && b <= 1) return [UIColor colorWithRed:r green:g blue:b alpha:1];
    }
    return nil;
}

static BOOL LDDColorIsDark(UIColor *color) {
    if (!color) return NO;
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) return NO;
    CGFloat l = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    return l < 0.52;
}

/// 自动给文字选黑/白（贴图底色亮度决定），保证看得清
static UIColor *LDDContrastingText(UIColor *bg) {
    return LDDColorIsDark(bg) ? [UIColor whiteColor] : [UIColor colorWithWhite:0.06 alpha:1.0];
}

/// UIColor -> "#RRGGBB"（skin.json 只认字符串色值）
static NSString *LDDHexFromColor(UIColor *color) {
    if (!color) return nil;
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) return nil;
    return [NSString stringWithFormat:@"#%02X%02X%02X",
            (int)lround(r * 255.0), (int)lround(g * 255.0), (int)lround(b * 255.0)];
}

/// 提亮/压暗：amt > 0 向白靠，amt < 0 向黑靠
static UIColor *LDDShiftColor(UIColor *color, CGFloat amt) {
    if (!color) return nil;
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) return color;
    CGFloat target = amt >= 0 ? 1.0 : 0.0;
    CGFloat k = fabs(amt);
    return [UIColor colorWithRed:r + (target - r) * k
                           green:g + (target - g) * k
                            blue:b + (target - b) * k
                           alpha:a];
}

#pragma mark - INI 解析

/// 解析为 { sectionName: { key: value } }，忽略 ; 注释与行尾注释
static NSDictionary<NSString *, NSMutableDictionary<NSString *, NSString *> *> *LDDParseINIText(NSString *text) {
    if (text.length == 0) return nil;
    NSMutableDictionary *sections = [NSMutableDictionary dictionary];
    __block NSString *cur = nil;
    [text enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
        NSString *s = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (s.length == 0 || [s hasPrefix:@";"]) return;

        if ([s hasPrefix:@"["]) {
            NSRange close = [s rangeOfString:@"]"];
            if (close.location == NSNotFound) return;
            NSString *nm = [s substringWithRange:NSMakeRange(1, close.location - 1)];
            NSRange semi = [nm rangeOfString:@";"];
            if (semi.location != NSNotFound) nm = [nm substringToIndex:semi.location];
            nm = [nm stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            cur = nm;
            sections[nm] = [NSMutableDictionary dictionary];
            return;
        }
        if (!cur) return;
        NSRange eq = [s rangeOfString:@"="];
        if (eq.location == NSNotFound) return;
        NSString *k = [[s substringToIndex:eq.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSString *v = [[s substringFromIndex:eq.location + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSRange semi = [v rangeOfString:@";"];
        if (semi.location != NSNotFound) {
            v = [[v substringToIndex:semi.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        }
        if (k.length) [(NSMutableDictionary *)sections[cur] setObject:v forKey:k];
    }];
    return sections;
}

static NSDictionary<NSString *, NSMutableDictionary<NSString *, NSString *> *> *LDDParseINI(NSString *path) {
    if (path.length == 0) return nil;
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    if (!text) text = [NSString stringWithContentsOfFile:path encoding:NSISOLatin1StringEncoding error:NULL];
    if (!text) return nil;
    return LDDParseINIText(text);
}

static NSArray<NSString *> *LDDSplitCSV(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || s.length == 0) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *p in [s componentsSeparatedByString:@","]) {
        NSString *t = [p stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        [out addObject:t.length ? t : @""];
    }
    return out;
}

static BOOL LDDParseRect(NSString *s, CGRect *out) {
    NSArray *p = LDDSplitCSV(s);
    if (p.count < 4) return NO;
    CGFloat x = [p[0] doubleValue], y = [p[1] doubleValue];
    CGFloat w = [p[2] doubleValue], h = [p[3] doubleValue];
    if (w < 2 || h < 2) return NO;
    if (out) *out = CGRectMake(x, y, w, h);
    return YES;
}

/// 字号：FONT=Medium,18 / FONT=18 / FONT=['24','22'] / FONT=0.01（=不画字，纯图标）
static CGFloat LDDParseFontSize(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || s.length == 0) return 0;
    NSString *t = s;
    if ([t hasPrefix:@"["]) {
        NSRange close = [t rangeOfString:@"]"];
        if (close.location != NSNotFound) t = [t substringWithRange:NSMakeRange(1, close.location - 1)];
    }
    // 取最后一个数字（"Medium,18" 取 18）
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"([0-9]+(?:\\.[0-9]+)?)" options:0 error:NULL];
    NSArray *ms = [re matchesInString:t options:0 range:NSMakeRange(0, t.length)];
    if (ms.count == 0) return 0;
    NSTextCheckingResult *m = ms.lastObject;
    return [[t substringWithRange:m.range] doubleValue];
}

#pragma mark - 图片主色

static UIColor *LDDDominantColorAtPath(NSString *path) {
    UIImage *img = [UIImage imageWithContentsOfFile:path];
    if (!img || !img.CGImage) return nil;

    const size_t w = 24, h = 24;
    unsigned char *buf = calloc(w * h * 4, 1);
    if (!buf) return nil;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, w, h, 8, w * 4, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (!ctx) { free(buf); return nil; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img.CGImage);
    CGContextRelease(ctx);

    static NSUInteger hist[32][32][32];
    memset(hist, 0, sizeof(hist));
    for (size_t i = 0; i < w * h; i++) {
        unsigned char r = buf[i * 4], g = buf[i * 4 + 1], b = buf[i * 4 + 2], a = buf[i * 4 + 3];
        if (a < 160) continue;                 // 跳过透明/半透明（圆角外、阴影）
        hist[r >> 3][g >> 3][b >> 3]++;
    }
    free(buf);

    NSUInteger best = 0;
    int br = 0, bg = 0, bb = 0;
    for (int i = 0; i < 32; i++)
        for (int j = 0; j < 32; j++)
            for (int k = 0; k < 32; k++)
                if (hist[i][j][k] > best) { best = hist[i][j][k]; br = i; bg = j; bb = k; }
    if (best == 0) return nil;
    return [UIColor colorWithRed:(br * 8 + 4) / 255.0
                           green:(bg * 8 + 4) / 255.0
                            blue:(bb * 8 + 4) / 255.0
                           alpha:1.0];
}

#pragma mark - 合成键帽图

/// 生成一张「主色圆角矩形 + 自绘字符」的键帽图，自带 @3x 后缀供 LDDTheme 正确缩放
static BOOL LDDComposeKeyImage(NSString *filePath, CGSize sizePt,
                               UIColor *bg, UIColor *fg, NSString *glyph,
                               CGFloat fontSize, CGFloat cornerRadius) {
    if (sizePt.width < 2 || sizePt.height < 2) return NO;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = 3.0;
    fmt.opaque = NO;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:sizePt format:fmt];

    UIImage *image = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, sizePt.width, sizePt.height)
                                                      cornerRadius:cornerRadius];
        [bg setFill];
        [path fill];
        if (glyph.length && fontSize > 1.0) {
            UIFont *font = [UIFont systemFontOfSize:fontSize weight:UIFontWeightMedium];
            NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
            ps.alignment = NSTextAlignmentCenter;
            NSDictionary *attrs = @{ NSFontAttributeName: font,
                                     NSForegroundColorAttributeName: fg,
                                     NSParagraphStyleAttributeName: ps };
            CGSize ts = [glyph sizeWithAttributes:attrs];
            CGFloat y = (sizePt.height - ts.height) / 2.0;
            [glyph drawInRect:CGRectMake(0, y, sizePt.width, ts.height) withAttributes:attrs];
        }
    }];

    NSData *png = UIImagePNGRepresentation(image);
    return png ? [png writeToFile:filePath atomically:YES] : NO;
}

#pragma mark - 键位语义映射

/// 根据 ini 的 section 名 + 字段，推断：字符 / 系统键名别名
static NSString *LDDGlyphForWeChatKey(NSString *section, NSDictionary *d) {
    NSString *fun = [d[@"FUNC"] lowercaseString] ?: @"";
    NSString *input = d[@"INPUT"];
    NSString *title = d[@"TITLE"];

    if ([fun containsString:@"shift"]) return @"⇧";
    if ([fun containsString:@"delete"]) return @"⌫";
    if ([fun containsString:@"return"] || [fun containsString:@"newline"] || [fun containsString:@"send"]) return @"↵";
    if ([fun containsString:@"space"]) return @"";                 // 空格不画字，留白更像原生
    if ([fun isEqualToString:@"123"]) return @"123";
    if ([fun containsString:@"emoji"] || [fun containsString:@"emotion"]) return @"☺";
    if ([fun containsString:@"globe"] || [fun containsString:@"🌐"] || [fun containsString:@"langswitch"]) return @"🌐";
    if ([fun containsString:@"at"]) return @"@";
    if ([fun containsString:@"symbol"]) return @"符";
    if ([fun containsString:@"enkb"]) return @"ABC";
    if ([section isEqualToString:@"KEY_CHANGE"]) return @"🌐";   // 中英切换键（无 FUNC 字段）

    // 普通字符键
    if ([input isKindOfClass:[NSString class]] && input.length > 0 && input.length <= 4) return input;
    if ([title isKindOfClass:[NSString class]] && title.length > 0 && title.length <= 4) {
        return [title stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"'\" "]];
    }
    // 九宫格数字键：UPINPUT 是 1~9
    NSString *up = d[@"UPINPUT"];
    if ([up isKindOfClass:[NSString class]] && up.length <= 2) return up;
    return nil;
}

/// 生成该系统键会去查的别名（overlay 用 @[display, name] 里的任一命中即可）
static NSArray<NSString *> *LDDAliasesForWeChatKey(NSString *section, NSDictionary *d, NSString *glyph) {
    NSMutableArray *aliases = [NSMutableArray array];
    NSString *fun = [d[@"FUNC"] lowercaseString] ?: @"";

    if (glyph.length) {
        [aliases addObject:glyph];
        [aliases addObject:glyph.lowercaseString];
        [aliases addObject:glyph.uppercaseString];
    }
    if ([fun containsString:@"shift"]) {
        [aliases addObjectsFromArray:@[@"⇧", @"Shift-Key", @"shift"]];
    } else if ([fun containsString:@"delete"]) {
        [aliases addObjectsFromArray:@[@"⌫", @"Delete-Key", @"delete", @"删"]];
    } else if ([fun containsString:@"return"] || [fun containsString:@"newline"]) {
        [aliases addObjectsFromArray:@[@"↵", @"Return-Key", @"return", @"换行"]];
    } else if ([fun containsString:@"space"]) {
        [aliases addObjectsFromArray:@[@"空格", @"Space-Key", @"space"]];
    } else if ([fun isEqualToString:@"123"]) {
        [aliases addObjectsFromArray:@[@"123", @"More", @"More-Key"]];
    } else if ([fun containsString:@"emoji"] || [fun containsString:@"emotion"]) {
        [aliases addObjectsFromArray:@[@"☺", @"😀", @"表情", @"Emoji-Key"]];
    } else if ([fun containsString:@"globe"] || [fun containsString:@"🌐"] || [fun containsString:@"langswitch"]) {
        [aliases addObjectsFromArray:@[@"🌐", @"International-Key", @"中英"]];
    } else if ([fun containsString:@"symbol"]) {
        [aliases addObjectsFromArray:@[@"符", @"符号", @"#@¥"]];
    }

    // 九宫格字母组：INPUT=ABC 时 system label 就是 "ABC"
    NSString *input = d[@"INPUT"];
    if ([input isKindOfClass:[NSString class]] && input.length >= 2 && input.length <= 4) {
        [aliases addObject:input];
    }
    return aliases;
}

#pragma mark - 适配器

@implementation LDDWeChatSkinAdapter

/// 微信输入法「26 键」的默认布局（BASESIZE 414x224，键 35x46，间距 41/56）。
/// 有些皮肤包只放图片、不带 t26_pinyin.ini —— 微信会用它自己的默认布局来排，
/// 我们也得有一份同样的默认表，否则这类包会「认不出来」。
static NSString *const kLDDDefault26INI =
    @"[KEY_Q]\nRECT=5,5,35,46\nINPUT=q\nimg=1q,qq\nFONT=Medium,18\nTINT=#ffffff\n"
    @"[KEY_W]\nRECT=46,5,35,46\nINPUT=w\nimg=1q,q1\nFONT=Medium,18\nTINT=#ffffff\n"
    @"[KEY_E]\nRECT=87,5,35,46\nINPUT=e\nimg=2q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_R]\nRECT=128,5,35,46\nINPUT=r\nimg=2q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_T]\nRECT=169,5,35,46\nINPUT=t\nimg=2q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_Y]\nRECT=210,5,35,46\nINPUT=y\nimg=2q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_U]\nRECT=251,5,35,46\nINPUT=u\nimg=2q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_I]\nRECT=292,5,35,46\nINPUT=i\nimg=2q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_O]\nRECT=332,5,35,46\nINPUT=o\nimg=2q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_P]\nRECT=374,5,35,46\nINPUT=p\nimg=2q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_A]\nRECT=20,61,35,46\nINPUT=a\nimg=3q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_S]\nRECT=66,61,35,46\nINPUT=s\nimg=3q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_D]\nRECT=107,61,35,46\nINPUT=d\nimg=3q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_F]\nRECT=148,61,35,46\nINPUT=f\nimg=2q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_G]\nRECT=189,61,35,46\nINPUT=g\nimg=2q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_H]\nRECT=230,61,35,46\nINPUT=h\nimg=2q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_J]\nRECT=271,61,35,46\nINPUT=j\nimg=3q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_K]\nRECT=312,61,35,46\nINPUT=k\nimg=3q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_L]\nRECT=353,61,35,46\nINPUT=l\nimg=3q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_Z]\nRECT=66,117,35,46\nINPUT=z\nimg=3q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_X]\nRECT=107,117,35,46\nINPUT=x\nimg=3q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_C]\nRECT=148,117,35,46\nINPUT=c\nimg=3q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_V]\nRECT=189,117,35,46\nINPUT=v\nimg=3q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_B]\nRECT=230,117,35,46\nINPUT=b\nimg=3q,q1\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_N]\nRECT=271,117,35,46\nINPUT=n\nimg=3q,qq\nFONT=Medium,18\nTINT=#000000\n"
    @"[KEY_M]\nRECT=312,117,35,46\nINPUT=m\nimg=1q,qq\nFONT=Medium,18\nTINT=#ffffff\n"
    @"[KEY_SHIFT]\nRECT=5,117,46,46\nFUNC=shift\nimg=26大小,大小写\nFONT=Medium,18\n"
    @"[KEY_123]\nRECT=5,173,46,46\nFUNC=123\nimg=26数,1123\nFONT=0.01\n"
    @"[KEY_EMOTION]\nRECT=57,173,46,46\nFUNC=emoji\n"
    @"[KEY_SWITCH]\nRECT=109,173,46,46\nFUNC=🌐\n"
    @"[KEY_At]\nRECT=213,173,36,46\nINPUT=@\nFUNC=funcAt\nFONT=22\n"
    @"[KEY_SPACE]\nRECT=255,173,20,46\nFUNC=space\nimg=26空,2空格\n"
    @"[KEY_CHANGE]\nRECT=281,173,36,46\nFONT=0.01\n"
    @"[KEY_DEL]\nRECT=363,117,46,46\nFUNC=delete\nimg=26删,1删除\nFONT=Medium,18\n"
    @"[KEY_RETURN]\nRECT=323,173,86,46\nFUNC=return\nimg=26发,2发送\nFONT=0.01\n\n"
    @"";

/// 把字符叠在原始键帽图上：既保留原图的透明边距（那就是微信的「键缝」）、
/// 也保留功能键自带的图标（⇧ / ⌫ / 发送那种是画在图里的）。
/// glyph 为空时直接拷原图。
static BOOL LDDComposeGlyphOverImage(NSString *srcPath, NSString *dstPath, NSString *glyph, UIColor *fg) {
    UIImage *src = [UIImage imageWithContentsOfFile:srcPath];
    if (!src) return NO;
    if (glyph.length == 0) {
        NSData *raw = [NSData dataWithContentsOfFile:srcPath];
        return raw.length && [raw writeToFile:dstPath atomically:YES];
    }
    CGSize size = src.size;
    if (size.width < 8 || size.height < 8) return NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    UIImage *out = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [src drawInRect:CGRectMake(0, 0, size.width, size.height)];
        UIFont *font = [UIFont systemFontOfSize:size.height * 0.40 weight:UIFontWeightRegular];
        NSDictionary *attrs = @{ NSFontAttributeName: font,
                                 NSForegroundColorAttributeName: fg ?: [UIColor blackColor] };
        CGSize ts = [glyph sizeWithAttributes:attrs];
        [glyph drawAtPoint:CGPointMake((size.width - ts.width) / 2.0,
                                       (size.height - ts.height) / 2.0)
            withAttributes:attrs];
    }];
    NSData *png = UIImagePNGRepresentation(out);
    return png.length && [png writeToFile:dstPath atomically:YES];
}

+ (BOOL)isWeChatSkinAtDirectory:(NSString *)directory {
    if (directory.length == 0) return NO;
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([fm fileExistsAtPath:[directory stringByAppendingPathComponent:@"t26_pinyin.ini"]]) return YES;
    if ([fm fileExistsAtPath:[directory stringByAppendingPathComponent:@"t9_pinyin.ini"]]) return YES;
    // 图片包：只有键帽图 + 背景.png，没有 26 键的 ini（微信自己按默认布局排）
    NSArray *probe = @[ @"26空@3x.png", @"26空@2x.png", @"26空.png", @"26数@3x.png", @"26数.png" ];
    for (NSString *n in probe) {
        if ([fm fileExistsAtPath:[directory stringByAppendingPathComponent:n]]) return YES;
    }
    return NO;
}

/// 在一堆文件里按名字找键帽图（微信 img= 常省略 @3x 和扩展名）
static NSString *LDDResolveWeChatImage(NSString *token, NSString *dir) {
    if (token.length == 0) return nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *cands = @[ token,
                        [token stringByAppendingString:@"@3x.png"],
                        [token stringByAppendingString:@"@2x.png"],
                        [token stringByAppendingString:@".png"],
                        [token stringByAppendingString:@"@3x"] ];
    for (NSString *c in cands) {
        NSString *p = [dir stringByAppendingPathComponent:c];
        if ([fm fileExistsAtPath:p]) return p;
    }
    return nil;
}

/// 在皮肤目录里递归找「底板图」。
/// 微信皮肤的底图命名完全不统一：背景.png / bg.png / background@3x.png /
/// assets/背景.png / 主题图/xxx.jpg 都有。以前只认根目录三个固定名字，
/// 结果一半的皮肤「有键帽、没底图」，整块键盘只剩一个灰底，看起来像没生效。
/// 这里按「尺寸够大 + 名字像底图」打分，取最高分那张。
static NSString *LDDWeChatBackgroundPath(NSString *directory) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *best = nil;
    double bestScore = 0;
    NSMutableArray<NSString *> *queue = [NSMutableArray arrayWithObject:directory];
    NSInteger guard = 0;
    while (queue.count && guard++ < 300) {
        NSString *dir = queue.firstObject;
        [queue removeObjectAtIndex:0];
        NSArray<NSString *> *items = [fm contentsOfDirectoryAtPath:dir error:NULL];
        for (NSString *name in items) {
            NSString *full = [dir stringByAppendingPathComponent:name];
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:full isDirectory:&isDir]) continue;
            NSString *low = name.lowercaseString;
            if (isDir) {
                // 跳过我们自己的输出目录和键帽目录，别把合成键帽当底图
                if ([low isEqualToString:@"keys"] || [low isEqualToString:@"skins"]) continue;
                if (queue.count < 80) [queue addObject:full];
                continue;
            }
            if (!([low hasSuffix:@".png"] || [low hasSuffix:@".jpg"] || [low hasSuffix:@".jpeg"])) continue;
            if ([low containsString:@"key"] || [low containsString:@"键帽"] || [low containsString:@"icon"]) continue;
            UIImage *img = [UIImage imageWithContentsOfFile:full];
            if (!img) continue;
            CGSize size = img.size;
            // 键帽图通常 ~35x46（@3x 也就 105x138），底图至少 200 起步
            if (size.width < 150 || size.height < 150) continue;
            double score = (double)size.width * (double)size.height;
            if ([low containsString:@"背景"] || [low containsString:@"background"] ||
                [low containsString:@"bg"] || [low containsString:@"底图"] ||
                [low containsString:@"壁纸"] || [low containsString:@"wallpaper"] ||
                [low containsString:@"theme"] || [low containsString:@"ui"]) {
                score *= 4.0;
            }
            if (score > bestScore) { bestScore = score; best = full; }
        }
    }
    return best;
}

/// 亮度（0 黑 ~ 1 白）。判断键帽和底板会不会糊成一片。
static CGFloat LDDLumaOfColor(UIColor *color) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if ([color getRed:&r green:&g blue:&b alpha:&a]) {
        return 0.2126 * r + 0.7152 * g + 0.0722 * b;
    }
    CGFloat w = 0;
    if ([color getWhite:&w alpha:&a]) return w;
    return 0.5;
}

+ (nullable NSDictionary *)skinDictionaryForDirectory:(NSString *)directory
                                        suggestedName:(nullable NSString *)name {
    @try {
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![self isWeChatSkinAtDirectory:directory]) return nil;

        // style.ini 的样式定义（用于兜底底色/字色）
        NSDictionary *styles = LDDParseINI([directory stringByAppendingPathComponent:@"style.ini"]);

        NSString *keysDir = [directory stringByAppendingPathComponent:@"assets/keys"];
        [fm createDirectoryAtPath:keysDir withIntermediateDirectories:YES attributes:nil error:NULL];
        // 先把上一轮生成的键帽/bg 清掉：换皮肤、改算法后旧图不会自己消失，
        // 残留的 k12@3x.png 一旦被重新引用，就会出现「一半新一半旧」的怪样子。
        for (NSString *old in [fm contentsOfDirectoryAtPath:keysDir error:NULL]) {
            [fm removeItemAtPath:[keysDir stringByAppendingPathComponent:old] error:NULL];
        }

        NSMutableDictionary<NSString *, NSString *> *keysMap = [NSMutableDictionary dictionary];
        // 颜色方案：微信皮肤靠图，但系统键盘的字母键没有独立视图，逐键贴图
        // 一旦有一环没对上（平面名/键名/几何），键盘就会「一点变化都没有」。
        // 所以同时把整套配色写进 skin.json，让底色路径独立生效。
        NSMutableDictionary<NSString *, NSNumber *> *letterVotes = [NSMutableDictionary dictionary];
        // 每个 RECT 按行收集：微信皮肤的键帽比键位格子小，差值就是「缝」。
        NSMutableDictionary<NSNumber *, NSMutableArray<NSValue *> *> *rowRects = [NSMutableDictionary dictionary];
        BOOL primaryPlane = NO;
        UIColor *specialBg = nil, *returnBg = nil;
        NSInteger idx = 0;

        // 先 26 键全键盘（主），再九宫格（补）。九宫格同名键不覆盖 26 键。
        NSMutableArray<NSDictionary *> *planes = [NSMutableArray array];
        for (NSString *iniName in @[ @"t26_pinyin.ini", @"t9_pinyin.ini" ]) {
            NSString *iniPath = [directory stringByAppendingPathComponent:iniName];
            if (![fm fileExistsAtPath:iniPath]) continue;
            NSDictionary *secs = LDDParseINI(iniPath);
            if (secs) [planes addObject:@{ @"name": iniName, @"secs": secs }];
        }
        // 图片包（只有键帽图 + 背景，没有 26 键 ini）：微信按内置默认布局排，
        // 我们也用同一张默认表；键帽图直接当底图用，透明边距就是键缝。
        BOOL imageOnly = NO;
        if (planes.count == 0) {
            NSDictionary *secs = LDDParseINIText(kLDDDefault26INI);
            if (secs) {
                [planes addObject:@{ @"name": @"t26_pinyin.ini", @"secs": secs }];
                imageOnly = YES;
            }
        }
        NSInteger planeIndex = 0;
        for (NSDictionary *plane in planes) {
            NSString *iniName = plane[@"name"];
            NSDictionary *secs = plane[@"secs"];
            primaryPlane = (planeIndex == 0) && [iniName isEqualToString:@"t26_pinyin.ini"];
            planeIndex++;

            for (NSString *secName in secs) {
                if (![secName hasPrefix:@"KEY_"]) continue;      // 跳过 PANEL / VIEW_LIST
                NSDictionary *d = secs[secName];
                CGRect rect;
                if (!LDDParseRect(d[@"RECT"], &rect)) continue;
                if (primaryPlane) {
                    NSNumber *rowKey = @(lround(rect.origin.y));
                    NSMutableArray<NSValue *> *row = rowRects[rowKey];
                    if (!row) { row = [NSMutableArray array]; rowRects[rowKey] = row; }
                    [row addObject:[NSValue valueWithCGRect:rect]];
                }

                NSString *glyph = LDDGlyphForWeChatKey(secName, d);
                NSArray *aliases = LDDAliasesForWeChatKey(secName, d, glyph);
                if (aliases.count == 0) continue;

                // —— 底色：优先从键帽图取真实主色（微信作者常只换图不改 style.ini）
                UIColor *bg = nil;
                NSString *imgToken = LDDSplitCSV(d[@"img"]).firstObject;
                NSString *imgPath = LDDResolveWeChatImage(imgToken, directory);
                if (imgPath) bg = LDDDominantColorAtPath(imgPath);

                // 其次看 STY 引用的样式 BG，再看 STYLE_NORMAL
                if (!bg) {
                    NSString *styName = d[@"STY"] ?: d[@"INHERIT"];
                    NSArray *styTokens = LDDSplitCSV(styName);
                    for (NSString *st in styTokens) {
                        NSDictionary *sd = styles[st];
                        if (sd && sd[@"BG"]) { bg = LDDColorFromToken(sd[@"BG"]); if (bg) break; }
                    }
                }
                if (!bg) {
                    NSDictionary *norm = styles[@"STYLE_NORMAL"];
                    if (norm && norm[@"BG"]) bg = LDDColorFromToken(norm[@"BG"]);
                }
                if (!bg) bg = [UIColor colorWithWhite:0.92 alpha:1.0];

                // —— 字符色：键自身的 TINT > 样式 TINT > 按底色自动
                UIColor *fg = LDDColorFromToken(d[@"TINT"]);
                if (!fg) {
                    NSString *styName = d[@"STY"] ?: d[@"INHERIT"];
                    for (NSString *st in LDDSplitCSV(styName)) {
                        NSDictionary *sd = styles[st];
                        if (sd && sd[@"TINT"]) { fg = LDDColorFromToken(sd[@"TINT"]); if (fg) break; }
                    }
                }
                if (!fg) fg = LDDContrastingText(bg);

                // —— 字号：FONT 字段；纯图标键（0.01）用键高的 0.42 画符号
                CGFloat fontSize = LDDParseFontSize(d[@"FONT"]);
                if (fontSize < 1.0) fontSize = rect.size.height * 0.42;

                CGFloat corner = MIN(rect.size.width, rect.size.height) * 0.16;

                // —— 顺手记下这套皮肤的配色（给「颜色方案」兜底用）
                NSString *funLow = [d[@"FUNC"] lowercaseString] ?: @"";
                BOOL isSpecial = [funLow containsString:@"shift"] || [funLow containsString:@"delete"] ||
                                 [funLow containsString:@"123"] || [funLow containsString:@"symbol"] ||
                                 [funLow containsString:@"emoji"] || [funLow containsString:@"globe"] ||
                                 [secName containsString:@"SHIFT"] || [secName containsString:@"DEL"];
                BOOL isReturn = [funLow containsString:@"return"] || [funLow containsString:@"send"] ||
                                [funLow containsString:@"newline"] || [secName containsString:@"RETURN"] ||
                                [secName containsString:@"SEND"];
                if (isReturn) {
                    if (!returnBg) returnBg = bg;
                } else if (isSpecial) {
                    if (!specialBg) specialBg = bg;
                } else if (funLow.length == 0) {
                    NSString *hex = LDDHexFromColor(bg);
                    if (hex) letterVotes[hex] = @([letterVotes[hex] integerValue] + 1);
                }

                // —— 合成并保存
                NSString *fileName = [NSString stringWithFormat:@"k%ld@3x.png", (long)idx];
                NSString *full = [keysDir stringByAppendingPathComponent:fileName];
                BOOL ok = NO;
                if (imageOnly && imgPath.length) {
                    // 保留原图的透明边距和内置图标，只把字母叠上去；
                    // 功能键（⇧ ⌫ 发送 空格 …）图里已经有图标，不能再画字。
                    BOOL hasIcon = (funLow.length > 0) || [secName isEqualToString:@"KEY_CHANGE"];
                    ok = LDDComposeGlyphOverImage(imgPath, full, hasIcon ? nil : glyph, fg);
                }
                if (!ok) {
                    ok = LDDComposeKeyImage(full, rect.size, bg, fg, glyph ?: @"", fontSize, corner);
                }
                if (!ok) continue;
                idx++;

                NSString *rel = [@"assets/keys/" stringByAppendingString:fileName];
                for (NSString *alias in aliases) {
                    if (alias.length == 0) continue;
                    if (!keysMap[alias]) keysMap[alias] = rel;   // 26 键优先，九宫格只补缺
                }
            }
        }

        if (keysMap.count == 0) return nil;

        // —— 底板：全目录搜索（名字/尺寸打分），不再只认根目录那三个名字
        NSString *bgRel = nil;
        NSString *bgSourcePath = LDDWeChatBackgroundPath(directory);
        if (bgSourcePath) {
            NSString *dstName = @"bg@3x.png";
            NSString *dst = [keysDir stringByAppendingPathComponent:dstName];
            [fm removeItemAtPath:dst error:NULL];
            if ([fm copyItemAtPath:bgSourcePath toPath:dst error:NULL]) {
                bgRel = [@"assets/keys/" stringByAppendingString:dstName];
            }
        }

        // —— 从 RECT 网格反推键帽留缝：横向 = (行内间距 - 键宽)/2 / 间距，
        //    纵向 = (行距 - 键高)/2 / 行距。微信键盘就是这个比例，照搬才不会粘成一片。
        CGFloat insetX = 0.0, insetY = 0.0;
        {
            NSMutableArray<NSNumber *> *xRatios = [NSMutableArray array];
            for (NSNumber *key in rowRects) {
                NSMutableArray<NSValue *> *row = rowRects[key];
                if (row.count < 4) continue;
                NSArray<NSValue *> *sorted = [row sortedArrayUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) {
                    CGFloat ax = [a CGRectValue].origin.x, bx = [b CGRectValue].origin.x;
                    return ax < bx ? NSOrderedAscending : (ax > bx ? NSOrderedDescending : NSOrderedSame);
                }];
                for (NSUInteger i = 1; i < sorted.count; i++) {
                    CGRect prev = [sorted[i - 1] CGRectValue];
                    CGRect cur = [sorted[i] CGRectValue];
                    CGFloat pitch = cur.origin.x - prev.origin.x;
                    if (pitch < 8) continue;
                    CGFloat gap = pitch - prev.size.width;
                    if (gap < 0) gap = 0;
                    [xRatios addObject:@(MIN(0.12, (gap / 2.0) / pitch))];
                }
            }
            if (xRatios.count) {
                CGFloat sum = 0;
                for (NSNumber *n in xRatios) sum += n.doubleValue;
                insetX = sum / xRatios.count;
            }
            NSArray<NSNumber *> *rows = [[rowRects allKeys] sortedArrayUsingSelector:@selector(compare:)];
            if (rows.count >= 2) {
                CGFloat h = 46, pitchSum = 0; NSInteger cnt = 0;
                NSMutableArray<NSNumber *> *hs = [NSMutableArray array];
                for (NSNumber *key in rowRects) {
                    for (NSValue *v in rowRects[key]) [hs addObject:@([v CGRectValue].size.height)];
                }
                if (hs.count) {
                    [hs sortUsingSelector:@selector(compare:)];
                    h = hs[hs.count / 2].doubleValue;
                }
                for (NSUInteger i = 1; i < rows.count; i++) {
                    pitchSum += rows[i].doubleValue - rows[i - 1].doubleValue;
                    cnt++;
                }
                if (cnt > 0 && pitchSum > 0) {
                    CGFloat pitch = pitchSum / cnt;
                    if (pitch > h) insetY = MIN(0.12, ((pitch - h) / 2.0) / pitch);
                }
            }
        }

        // —— 配色汇总：取出现最多的字母键底色作为主色
        NSString *mainHex = nil;
        NSInteger bestVotes = 0;
        for (NSString *hex in letterVotes) {
            NSInteger v = [letterVotes[hex] integerValue];
            if (v > bestVotes) { bestVotes = v; mainHex = hex; }
        }
        UIColor *mainBg = LDDColorFromToken(mainHex);
        if (!mainBg) {
            NSDictionary *norm = styles[@"STYLE_NORMAL"];
            if (norm[@"BG"]) mainBg = LDDColorFromToken(norm[@"BG"]);
        }
        if (!mainBg) mainBg = [UIColor colorWithWhite:0.93 alpha:1.0];

        UIColor *mainFg = LDDContrastingText(mainBg);
        UIColor *mainPressed = LDDColorIsDark(mainBg) ? LDDShiftColor(mainBg, 0.14)
                                                      : LDDShiftColor(mainBg, -0.10);
        UIColor *specialKeyBg = specialBg ?: LDDShiftColor(mainBg, LDDColorIsDark(mainBg) ? -0.08 : -0.16);
        UIColor *specialKeyFg = LDDContrastingText(specialKeyBg);
        UIColor *returnKeyBg = returnBg ?: mainBg;
        UIColor *returnKeyFg = LDDContrastingText(returnKeyBg);

        // 键盘底板色：有背景图就取图的主色（图铺上去后基本看不见，只用于
        // 图缺失/被裁掉的边缘），没有图就用 STYLE_NORMAL 的 BG。
        UIColor *kbColor = bgSourcePath ? LDDDominantColorAtPath(bgSourcePath) : nil;
        if (!kbColor) {
            NSDictionary *norm = styles[@"STYLE_NORMAL"];
            if (norm[@"BG"]) kbColor = LDDColorFromToken(norm[@"BG"]);
        }
        if (!kbColor) kbColor = LDDShiftColor(mainBg, -0.05);

        // 键帽和底板亮度太接近时（很多浅色皮肤「无键帽、只有字」的画法就是
        // 这个色），铺到系统键盘上会糊成一整块纯色，用户看到的就是「没变化」。
        // 有底图时不用管（图盖住底板），否则把底板往外推一点，让键帽立起来。
        if (imageOnly) {
            // 键缝已经画在图片的透明边距里，再内缩就变成双倍缝
            insetX = 0; insetY = 0;
        }
        if (!bgRel) {
            CGFloat capLuma = LDDLumaOfColor(mainBg);
            CGFloat baseLuma = LDDLumaOfColor(kbColor);
            if (fabs(capLuma - baseLuma) < 0.05) {
                kbColor = LDDShiftColor(kbColor, baseLuma > 0.5 ? -0.07 : 0.07);
            }
        }

        NSMutableDictionary *skin = [NSMutableDictionary dictionary];
        skin[@"id"] = [NSString stringWithFormat:@"wechat-%@", [[NSUUID UUID] UUIDString]];
        skin[@"name"] = (name.length ? name : @"微信皮肤");
        skin[@"author"] = @"微信输入法";
        skin[@"version"] = @"1.0";
        skin[@"adapter"] = @4;   // 算法版本：换了底板搜索/配色/留缝就 +1，触发老皮肤重建
        skin[@"keyInset"] = @{ @"x": @(insetX), @"y": @(insetY) };
        skin[@"appearance"] = LDDColorIsDark(kbColor) ? @"dark" : @"light";
        skin[@"key"] = @{ @"background": LDDHexFromColor(mainBg) ?: @"#F2F2F2",
                          @"pressed": LDDHexFromColor(mainPressed) ?: @"#DDDDDD",
                          @"text": LDDHexFromColor(mainFg) ?: @"#111111",
                          @"cornerRadius": @6,
                          @"borderWidth": @0 };
        skin[@"specialKey"] = @{ @"background": LDDHexFromColor(specialKeyBg) ?: @"#B0B0B0",
                                 @"text": LDDHexFromColor(specialKeyFg) ?: @"#111111",
                                 @"cornerRadius": @6,
                                 @"borderWidth": @0 };
        skin[@"returnKey"] = @{ @"background": LDDHexFromColor(returnKeyBg) ?: @"#0A84FF",
                                @"text": LDDHexFromColor(returnKeyFg) ?: @"#FFFFFF",
                                @"cornerRadius": @6,
                                @"borderWidth": @0 };
        // 告诉渲染层：这套皮肤的每颗键都该有底色，贴图没命中时用颜色补上，
        // 不能留着系统原生键帽（否则看起来就像「根本没生效」）。
        skin[@"fillMissingKeys"] = @YES;
        skin[@"keys"] = keysMap;
        NSMutableDictionary *kb = [NSMutableDictionary dictionary];
        kb[@"background"] = LDDHexFromColor(kbColor) ?: @"#EDEDED";
        if (bgRel) kb[@"backgroundImage"] = bgRel;
        skin[@"keyboard"] = kb;

        NSLog(@"[wechat] adapted skin: %ld keys, bg=%@(%@) main=%@ special=%@ return=%@ inset=%.3f/%.3f imageOnly=%d",
              (long)keysMap.count, bgRel ?: @"none", bgSourcePath.lastPathComponent ?: @"-",
              LDDHexFromColor(mainBg), LDDHexFromColor(specialKeyBg), LDDHexFromColor(returnKeyBg),
              insetX, insetY, imageOnly ? 1 : 0);
        return skin;
    } @catch (NSException *e) {
        NSLog(@"[wechat] adapt failed: %@", e.reason);
        return nil;
    }
}

@end
