//
//  LDDTheme.m
//  低调键盘 (LowKeyKeyboard)
//

#import "LDDTheme.h"

@interface LDDTheme ()
- (nullable UIImage *)imageForNames:(NSArray<NSString *> *)names
                                map:(NSDictionary<NSString *, NSString *> *)map;
@end

#pragma mark - 颜色工具

static UIColor *LDDColorFromString(NSString *string) {
    if (![string isKindOfClass:[NSString class]] || string.length == 0) return nil;
    NSString *s = [string stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([s hasPrefix:@"#"]) s = [s substringFromIndex:1];
    if ([s hasPrefix:@"0x"] || [s hasPrefix:@"0X"]) s = [s substringFromIndex:2];

    unsigned long long value = 0;
    if (![[NSScanner scannerWithString:s] scanHexLongLong:&value]) return nil;

    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (s.length == 3) {
        r = ((value >> 8) & 0xF) / 15.0;
        g = ((value >> 4) & 0xF) / 15.0;
        b = (value & 0xF) / 15.0;
    } else if (s.length == 6) {
        r = ((value >> 16) & 0xFF) / 255.0;
        g = ((value >> 8) & 0xFF) / 255.0;
        b = (value & 0xFF) / 255.0;
    } else if (s.length == 8) {
        r = ((value >> 24) & 0xFF) / 255.0;
        g = ((value >> 16) & 0xFF) / 255.0;
        b = ((value >> 8) & 0xFF) / 255.0;
        a = (value & 0xFF) / 255.0;
    } else {
        return nil;
    }
    return [UIColor colorWithRed:r green:g blue:b alpha:a];
}

static NSString *LDDResolveImagePath(NSString *name, NSString *basePath) {
    if (![name isKindOfClass:[NSString class]] || name.length == 0 || basePath.length == 0) return nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    if ([name isAbsolutePath] && [fm fileExistsAtPath:name]) return name;
    NSString *path = [basePath stringByAppendingPathComponent:name];
    if ([fm fileExistsAtPath:path]) return path;
    // 尝试在 assets 子目录中查找
    path = [[basePath stringByAppendingPathComponent:@"assets"] stringByAppendingPathComponent:name];
    if ([fm fileExistsAtPath:path]) return path;
    return nil;
}

static UIImage *LDDImageInDirectory(NSString *name, NSString *basePath) {
    NSString *path = LDDResolveImagePath(name, basePath);
    if (!path) return nil;
    return [UIImage imageWithContentsOfFile:path];
}

/// 读 JSON 清单。skin.json / keys.json 是 JSON，不是 plist：
/// dictionaryWithContentsOfFile: 在设备上读它们会返回 nil（iOS 的 plist
/// 解析器只认 <dict>/= 那种格式），所以必须走 NSJSONSerialization。
static NSDictionary *LDDJSONDictionaryAtPath(NSString *path) {
    if (path.length == 0) return nil;
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (data.length == 0) return nil;
    id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    return [obj isKindOfClass:[NSDictionary class]] ? obj : nil;
}

/// 逐键贴图：按文件名里的 @2x / @3x 还原正确的 point 尺寸。
/// 抓取下来的是 3x PNG，直接 imageWithContentsOfFile 会按 1x 解释，
/// 贴到 40x50 的键帽上就会放大 3 倍、只看到左上角一小块。
static UIImage *LDDKeyImageAtPath(NSString *path) {
    if (path.length == 0) return nil;
    UIImage *image = [UIImage imageWithContentsOfFile:path];
    if (!image) return nil;
    CGFloat scale = 1.0;
    NSString *base = path.lastPathComponent.lowercaseString;
    if ([base rangeOfString:@"@3x"].location != NSNotFound) scale = 3.0;
    else if ([base rangeOfString:@"@2x"].location != NSNotFound) scale = 2.0;
    if (scale > 1.0 && image.scale != scale) {
        image = [UIImage imageWithCGImage:image.CGImage scale:scale orientation:image.imageOrientation];
    }
    return image;
}

static UIImage *LDDKeyImageInDirectory(NSString *name, NSString *basePath) {
    return LDDKeyImageAtPath(LDDResolveImagePath(name, basePath));
}

static CGFloat LDDNumber(NSDictionary *dict, NSString *key, CGFloat fallback) {
    id v = dict[key];
    return [v isKindOfClass:[NSNumber class]] ? [v doubleValue] : fallback;
}

static NSString *LDDString(NSDictionary *dict, NSString *key, NSString *fallback) {
    id v = dict[key];
    return [v isKindOfClass:[NSString class]] ? v : fallback;
}

#pragma mark - LDDKeyStyle

@implementation LDDKeyStyle

+ (instancetype)styleWithDictionary:(NSDictionary *)dict basePath:(NSString *)basePath {
    LDDKeyStyle *style = [LDDKeyStyle new];
    if (![dict isKindOfClass:[NSDictionary class]]) return style;

    style.background      = LDDColorFromString(LDDString(dict, @"background", nil));
    style.pressed         = LDDColorFromString(LDDString(dict, @"pressed", nil));
    style.text            = LDDColorFromString(LDDString(dict, @"text", nil));
    style.secondaryText   = LDDColorFromString(LDDString(dict, @"secondaryText", nil));
    style.border          = LDDColorFromString(LDDString(dict, @"border", nil));
    style.shadow          = LDDColorFromString(LDDString(dict, @"shadow", nil));
    style.cornerRadius    = LDDNumber(dict, @"cornerRadius", 6.0);
    style.borderWidth     = LDDNumber(dict, @"borderWidth", 0.5);
    style.backgroundImage = LDDImageInDirectory(LDDString(dict, @"backgroundImage", nil), basePath);
    return style;
}

@end

#pragma mark - LDDTheme

@implementation LDDTheme

- (instancetype)init {
    if ((self = [super init])) {
        _keyStyle        = [LDDKeyStyle new];
        _specialKeyStyle = [LDDKeyStyle new];
        _returnKeyStyle  = [LDDKeyStyle new];
        _appearance      = @"light";
        _keyGap          = 6.0;
        _rowGap          = 11.0;
        _edgeInset       = 3.0;
    }
    return self;
}

+ (nullable instancetype)themeAtPath:(NSString *)path {
    NSString *jsonPath = [path stringByAppendingPathComponent:@"skin.json"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:jsonPath]) {
        // 兼容部分皮肤包把清单命名为 theme.json / manifest.json
        for (NSString *alt in @[@"theme.json", @"manifest.json", @"config.json"]) {
            NSString *p = [path stringByAppendingPathComponent:alt];
            if ([[NSFileManager defaultManager] fileExistsAtPath:p]) { jsonPath = p; break; }
        }
    }
    NSData *data = [NSData dataWithContentsOfFile:jsonPath];
    if (!data) return nil;

    id root = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
    if (![root isKindOfClass:[NSDictionary class]]) return nil;
    NSDictionary *dict = root;

    LDDTheme *theme = [LDDTheme new];
    theme.path       = path;
    theme.identifier = LDDString(dict, @"id", path.lastPathComponent);
    theme.name       = LDDString(dict, @"name", theme.identifier);
    theme.author     = LDDString(dict, @"author", @"未知");
    theme.version    = LDDString(dict, @"version", @"1.0");
    theme.appearance = LDDString(dict, @"appearance", @"light");
    theme.builtin    = NO;

    NSDictionary *keyboard = dict[@"keyboard"];
    if ([keyboard isKindOfClass:[NSDictionary class]]) {
        theme.keyboardBackground      = LDDColorFromString(LDDString(keyboard, @"background", nil));
        theme.keyboardBackgroundImage = LDDImageInDirectory(LDDString(keyboard, @"backgroundImage", nil), path);
        theme.keyboardBlur            = LDDNumber(keyboard, @"blur", 0);
    }

    theme.keyStyle        = [LDDKeyStyle styleWithDictionary:dict[@"key"] basePath:path];
    theme.specialKeyStyle = [LDDKeyStyle styleWithDictionary:dict[@"specialKey"] basePath:path];
    theme.returnKeyStyle  = [LDDKeyStyle styleWithDictionary:dict[@"returnKey"] basePath:path];
    theme.fillMissingKeys = [dict[@"fillMissingKeys"] boolValue];
    NSDictionary *inset = [dict[@"keyInset"] isKindOfClass:[NSDictionary class]] ? dict[@"keyInset"] : nil;
    if (inset) {
        theme.keyInsetX = MAX(0.0, MIN(0.15, [inset[@"x"] doubleValue]));
        theme.keyInsetY = MAX(0.0, MIN(0.15, [inset[@"y"] doubleValue]));
    }

    // 未单独定义时继承普通按键
    if (!theme.specialKeyStyle.background) theme.specialKeyStyle.background = theme.keyStyle.background;
    if (!theme.specialKeyStyle.text) theme.specialKeyStyle.text = theme.keyStyle.text;
    if (theme.specialKeyStyle.cornerRadius <= 0) theme.specialKeyStyle.cornerRadius = theme.keyStyle.cornerRadius;
    if (!theme.returnKeyStyle.background) theme.returnKeyStyle.background = theme.keyStyle.background;
    if (!theme.returnKeyStyle.text) theme.returnKeyStyle.text = theme.keyStyle.text;
    if (theme.returnKeyStyle.cornerRadius <= 0) theme.returnKeyStyle.cornerRadius = theme.keyStyle.cornerRadius;

    NSDictionary *font = dict[@"font"];
    if ([font isKindOfClass:[NSDictionary class]]) {
        theme.fontName = LDDString(font, @"name", nil);
        theme.fontSize = LDDNumber(font, @"size", 0);
    }

    NSDictionary *metrics = dict[@"metrics"];
    if ([metrics isKindOfClass:[NSDictionary class]]) {
        theme.keyGap    = LDDNumber(metrics, @"keyGap", 6.0);
        theme.rowGap    = LDDNumber(metrics, @"rowGap", 11.0);
        theme.edgeInset = LDDNumber(metrics, @"inset", 3.0);
    }

    // 逐键贴图：keys 的两种写法都支持
    //   "keys": { "q": "keys/q@3x.png" }
    //   "keys": { "q": { "image": "keys/q@3x.png" } }
    NSDictionary *keys = dict[@"keys"];
    if ([keys isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary<NSString *, NSString *> *map = [NSMutableDictionary dictionary];
        for (id key in keys) {
            if (![key isKindOfClass:[NSString class]]) continue;
            id value = keys[key];
            NSString *imageName = nil;
            if ([value isKindOfClass:[NSString class]]) {
                imageName = value;
            } else if ([value isKindOfClass:[NSDictionary class]]) {
                imageName = LDDString(value, @"image", nil) ?: LDDString(value, @"file", nil);
            }
            // 只解析路径，不解码图片
            NSString *imagePath = LDDResolveImagePath(imageName, path);
            if (imagePath) map[(NSString *)key] = imagePath;
        }
        theme.keyImagePaths = map.count ? map : nil;
    }

    // keys.json：抓取皮肤会同时收录多个平面（全键盘 / 九宫格 / 数字），
    // 每个平面各有一份「键名 -> 图片」清单。按平面建表，贴图时先查当前平面，
    // 避免同名键（1~9、空格）拿错尺寸的图。
    NSDictionary *keysJSON = LDDJSONDictionaryAtPath([path stringByAppendingPathComponent:@"keys.json"]);
    NSArray *planeList = keysJSON[@"planes"];
    if ([planeList isKindOfClass:[NSArray class]]) {
        NSMutableDictionary<NSString *, NSDictionary<NSString *, NSString *> *> *planeMaps = [NSMutableDictionary dictionary];
        for (id item in planeList) {
            if (![item isKindOfClass:[NSDictionary class]]) continue;
            NSString *dir = LDDString(item, @"dir", nil);
            NSArray *planeKeys = item[@"keys"];
            if (dir.length == 0 || ![planeKeys isKindOfClass:[NSArray class]]) continue;
            NSMutableDictionary<NSString *, NSString *> *map = [NSMutableDictionary dictionary];
            for (id k in planeKeys) {
                if (![k isKindOfClass:[NSDictionary class]]) continue;
                NSString *imagePath = LDDResolveImagePath(LDDString(k, @"file", nil), path);
                if (!imagePath) continue;
                for (NSString *field in @[@"name", @"label"]) {
                    NSString *value = LDDString(k, field, nil);
                    if (value.length) map[value] = imagePath;
                }
                NSString *base = imagePath.lastPathComponent;
                if (base.length) map[base] = imagePath;
            }
            if (map.count) planeMaps[dir] = map;
        }
        theme.planeKeyImagePaths = planeMaps.count ? planeMaps : nil;
    }
    return theme;
}

#pragma mark - 逐键贴图查找

static NSString *LDDNormalizedKeyName(NSString *name) {
    if (![name isKindOfClass:[NSString class]]) return nil;
    NSString *n = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (n.length == 0) return nil;
    n = n.lowercaseString;
    for (NSString *suffix in @[@"@3x.png", @"@2x.png", @".png", @"@3x", @"@2x", @"-key"]) {
        if ([n hasSuffix:suffix]) {
            n = [n substringToIndex:n.length - suffix.length];
        }
    }
    return n;
}

- (nullable UIImage *)imageForNames:(NSArray<NSString *> *)names
                                map:(NSDictionary<NSString *, NSString *> *)map {
    if (map.count == 0 || names.count == 0) return nil;
    if (!self.keyImages) self.keyImages = [NSMutableDictionary dictionary];
    for (NSString *raw in names) {
        NSString *n = LDDNormalizedKeyName(raw);
        if (n.length == 0) continue;
        NSString *path = nil;
        for (NSString *key in map) {
            if ([LDDNormalizedKeyName(key) isEqualToString:n]) { path = map[key]; break; }
        }
        if (!path) continue;
        UIImage *hit = self.keyImages[path];
        if (hit) return hit;
        hit = LDDKeyImageAtPath(path);
        if (hit) { self.keyImages[path] = hit; return hit; }
    }
    return nil;
}

- (nullable UIImage *)keyImageForNames:(NSArray<NSString *> *)names {
    return [self imageForNames:names map:self.keyImagePaths];
}

- (nullable UIImage *)keyImageForNames:(NSArray<NSString *> *)names plane:(nullable NSString *)plane {
    NSDictionary<NSString *, NSString *> *planeMap = plane.length ? self.planeKeyImagePaths[plane] : nil;
    if (planeMap.count) {
        UIImage *hit = [self imageForNames:names map:planeMap];
        if (hit) return hit;
    }
    return [self keyImageForNames:names];
}

+ (NSArray<LDDTheme *> *)builtinThemes {
    NSMutableArray *list = [NSMutableArray array];

    // 0. 原生（永远排第一，默认选中）：完全不重绘，保持系统键盘原样。
    // 缩略图用系统键盘的浅/深两套色，跟随当前模式解析。
    {
        LDDTheme *t = [LDDTheme new];
        t.identifier = @"lowkey.native";
        t.name = @"原生";
        t.author = @"系统";
        t.version = @"iOS";
        t.appearance = @"light";
        t.builtin = YES;
        t.systemDefault = YES;
        t.keyboardBackground = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            return tc.userInterfaceStyle == UIUserInterfaceStyleDark
                ? [UIColor colorWithRed:0.11 green:0.11 blue:0.12 alpha:1.0]
                : [UIColor colorWithRed:0.82 green:0.83 blue:0.85 alpha:1.0];
        }];
        t.keyStyle.background = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            return tc.userInterfaceStyle == UIUserInterfaceStyleDark
                ? [UIColor colorWithRed:0.29 green:0.29 blue:0.30 alpha:1.0]
                : [UIColor whiteColor];
        }];
        t.keyStyle.pressed = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            return tc.userInterfaceStyle == UIUserInterfaceStyleDark
                ? [UIColor colorWithRed:0.38 green:0.38 blue:0.40 alpha:1.0]
                : [UIColor colorWithRed:0.82 green:0.83 blue:0.85 alpha:1.0];
        }];
        t.keyStyle.text = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            return tc.userInterfaceStyle == UIUserInterfaceStyleDark
                ? [UIColor whiteColor]
                : [UIColor blackColor];
        }];
        t.keyStyle.secondaryText = [UIColor secondaryLabelColor];
        t.keyStyle.cornerRadius = 5.0;
        t.keyStyle.borderWidth = 0;
        t.specialKeyStyle.background = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *tc) {
            return tc.userInterfaceStyle == UIUserInterfaceStyleDark
                ? [UIColor colorWithRed:0.24 green:0.24 blue:0.25 alpha:1.0]
                : [UIColor colorWithRed:0.67 green:0.68 blue:0.71 alpha:1.0];
        }];
        t.specialKeyStyle.text = t.keyStyle.text;
        t.specialKeyStyle.cornerRadius = 5.0;
        t.returnKeyStyle.background = LDDColorFromString(@"#0A84FF");
        t.returnKeyStyle.text = [UIColor whiteColor];
        t.returnKeyStyle.cornerRadius = 5.0;
        [list addObject:t];
    }

    return list;
}

#pragma mark - 缩略预览

- (UIImage *)previewImageWithSize:(CGSize)size {
    if (size.width < 1 || size.height < 1) size = CGSizeMake(320, 210);

    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat defaultFormat];
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];

    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGRect bounds = CGRectMake(0, 0, size.width, size.height);

        // 键盘背景
        UIColor *bg = self.keyboardBackground ?: [UIColor colorWithWhite:0.94 alpha:1.0];
        [bg setFill];
        UIBezierPath *bgPath = [UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:size.width * 0.06];
        [bgPath fill];

        // 4 行 × 10 列迷你键位
        CGFloat inset = size.width * 0.022;
        CGFloat rowGap = size.height * 0.030;
        CGFloat keyGap = size.width * 0.010;
        CGFloat rows = 4;
        CGFloat rowH = (size.height - inset * 2 - rowGap * (rows - 1)) / rows;
        CGFloat usableW = size.width - inset * 2;

        void (^drawKey)(CGRect, LDDKeyStyle *, NSString *) = ^(CGRect rect, LDDKeyStyle *style, NSString *glyph) {
            UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:rect
                                                            cornerRadius:MIN(style.cornerRadius * (size.width / 390.0) * 1.2, rect.size.height / 2)];
            if (style.backgroundImage) {
                [style.backgroundImage drawInRect:rect];
            } else {
                [(style.background ?: [UIColor whiteColor]) setFill];
                [p fill];
            }
            if (style.borderWidth > 0 && style.border) {
                [style.border setStroke];
                p.lineWidth = MAX(style.borderWidth * 0.6, 0.4);
                [p stroke];
            }
            if (glyph.length) {
                UIColor *tc = style.text ?: [UIColor blackColor];
                NSDictionary *attrs = @{
                    NSForegroundColorAttributeName: tc,
                    NSFontAttributeName: [UIFont systemFontOfSize:rowH * 0.44 weight:UIFontWeightRegular]
                };
                CGSize ts = [glyph sizeWithAttributes:attrs];
                [glyph drawAtPoint:CGPointMake(CGRectGetMidX(rect) - ts.width / 2,
                                               CGRectGetMidY(rect) - ts.height / 2) withAttributes:attrs];
            }
        };

        NSArray<NSString *> *rowTexts = @[@"Q W E R T Y U I O P", @"A S D F G H J K L", @"Z X C V B N M", @"123  空格  ↵"];
        for (NSInteger r = 0; r < 4; r++) {
            CGFloat y = inset + r * (rowH + rowGap);
            if (r == 0 || r == 1) {
                NSArray *keys = [rowTexts[r] componentsSeparatedByString:@" "];
                CGFloat n = keys.count;
                CGFloat kw = (usableW - keyGap * (n - 1)) / n;
                for (NSInteger i = 0; i < n; i++) {
                    CGRect rect = CGRectMake(inset + i * (kw + keyGap), y, kw, rowH);
                    drawKey(rect, self.keyStyle, keys[i]);
                }
            } else if (r == 2) {
                CGFloat side = usableW * 0.10;
                NSArray *keys = [rowTexts[2] componentsSeparatedByString:@" "];
                CGFloat n = keys.count;
                CGFloat kw = (usableW - side * 2 - keyGap * (n + 1)) / n;
                CGRect shift = CGRectMake(inset, y, side, rowH);
                drawKey(shift, self.specialKeyStyle, @"⇧");
                for (NSInteger i = 0; i < n; i++) {
                    CGRect rect = CGRectMake(inset + side + keyGap + i * (kw + keyGap), y, kw, rowH);
                    drawKey(rect, self.keyStyle, keys[i]);
                }
                CGRect del = CGRectMake(CGRectGetMaxX(bounds) - inset - side, y, side, rowH);
                drawKey(del, self.specialKeyStyle, @"⌫");
            } else {
                CGFloat w1 = usableW * 0.16, w2 = usableW * 0.14;
                CGFloat spaceW = usableW - w1 - w2 - keyGap * 3;
                drawKey(CGRectMake(inset, y, w1, rowH), self.specialKeyStyle, @"123");
                drawKey(CGRectMake(inset + w1 + keyGap, y, spaceW, rowH), self.keyStyle, @"空格");
                drawKey(CGRectMake(inset + w1 + spaceW + keyGap * 2, y, w2, rowH), self.returnKeyStyle, @"↵");
            }
        }
    }];
}

@end
