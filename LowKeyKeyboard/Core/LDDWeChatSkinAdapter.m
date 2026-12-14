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

#pragma mark - INI 解析

/// 解析为 { sectionName: { key: value } }，忽略 ; 注释与行尾注释
static NSDictionary<NSString *, NSMutableDictionary<NSString *, NSString *> *> *LDDParseINI(NSString *path) {
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL];
    if (!text) text = [NSString stringWithContentsOfFile:path encoding:NSISOLatin1StringEncoding error:NULL];
    if (!text) return nil;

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

+ (BOOL)isWeChatSkinAtDirectory:(NSString *)directory {
    if (directory.length == 0) return NO;
    NSFileManager *fm = [NSFileManager defaultManager];
    return [fm fileExistsAtPath:[directory stringByAppendingPathComponent:@"t26_pinyin.ini"]]
        || [fm fileExistsAtPath:[directory stringByAppendingPathComponent:@"t9_pinyin.ini"]];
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

+ (nullable NSDictionary *)skinDictionaryForDirectory:(NSString *)directory
                                        suggestedName:(nullable NSString *)name {
    @try {
        NSFileManager *fm = [NSFileManager defaultManager];
        if (![self isWeChatSkinAtDirectory:directory]) return nil;

        // style.ini 的样式定义（用于兜底底色/字色）
        NSDictionary *styles = LDDParseINI([directory stringByAppendingPathComponent:@"style.ini"]);

        NSString *keysDir = [directory stringByAppendingPathComponent:@"assets/keys"];
        [fm createDirectoryAtPath:keysDir withIntermediateDirectories:YES attributes:nil error:NULL];

        NSMutableDictionary<NSString *, NSString *> *keysMap = [NSMutableDictionary dictionary];
        NSInteger idx = 0;

        // 先 26 键全键盘（主），再九宫格（补）。九宫格同名键不覆盖 26 键。
        for (NSString *iniName in @[ @"t26_pinyin.ini", @"t9_pinyin.ini" ]) {
            NSString *iniPath = [directory stringByAppendingPathComponent:iniName];
            if (![fm fileExistsAtPath:iniPath]) continue;
            NSDictionary *secs = LDDParseINI(iniPath);
            if (!secs) continue;

            for (NSString *secName in secs) {
                if (![secName hasPrefix:@"KEY_"]) continue;      // 跳过 PANEL / VIEW_LIST
                NSDictionary *d = secs[secName];
                CGRect rect;
                if (!LDDParseRect(d[@"RECT"], &rect)) continue;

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

                // —— 合成并保存
                NSString *fileName = [NSString stringWithFormat:@"k%ld@3x.png", (long)idx];
                NSString *full = [keysDir stringByAppendingPathComponent:fileName];
                BOOL ok = LDDComposeKeyImage(full, rect.size, bg, fg,
                                             glyph ?: @"", fontSize, corner);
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

        // 底板：优先「背景.png」，其次 ui@3x.png
        NSString *bgRel = nil;
        for (NSString *cand in @[ @"背景.png", @"ui@3x.png", @"background.png" ]) {
            NSString *src = [directory stringByAppendingPathComponent:cand];
            if ([fm fileExistsAtPath:src]) {
                NSString *dstName = @"bg@3x.png";
                NSString *dst = [keysDir stringByAppendingPathComponent:dstName];
                if ([fm copyItemAtPath:src toPath:dst error:NULL]) {
                    bgRel = [@"assets/keys/" stringByAppendingString:dstName];
                }
                break;
            }
        }

        NSMutableDictionary *skin = [NSMutableDictionary dictionary];
        skin[@"id"] = [NSString stringWithFormat:@"wechat-%@", [[NSUUID UUID] UUIDString]];
        skin[@"name"] = (name.length ? name : @"微信皮肤");
        skin[@"author"] = @"微信输入法";
        skin[@"version"] = @"1.0";
        skin[@"appearance"] = @"light";
        skin[@"key"] = @{ @"cornerRadius": @6, @"borderWidth": @0 };
        skin[@"keys"] = keysMap;
        if (bgRel) {
            skin[@"keyboard"] = @{ @"backgroundImage": bgRel };
        }

        NSLog(@"[wechat] adapted skin: %ld keys, bg=%@", (long)keysMap.count, bgRel ?: @"none");
        return skin;
    } @catch (NSException *e) {
        NSLog(@"[wechat] adapt failed: %@", e.reason);
        return nil;
    }
}

@end
