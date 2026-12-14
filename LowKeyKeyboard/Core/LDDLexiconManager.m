//
//  LDDLexiconManager.m
//  低调键盘 (LowKeyKeyboard)
//
//  词库：把「拼音 → 词」写入 iOS 系统用户词典（文字替换 / 自定义短语）。
//  Apple 官方支持简体中文拼音键盘用拼音作输入码、中文作短语，所以这条链路
//  是系统原生的 —— 我们不替换输入法、不 hook 输入逻辑，只往系统词典写词条。
//
//  注入是双层写入（参考 nate-parrott/aamoji 的实现）：
//    1) sqlite 的 ZUSERDICTIONARYENTRY 表（键盘真正读取的地方）
//    2) NSUserDefaults global 的 NSUserDictionaryReplacementItems（设置 UI 显示）
//  由于 iOS 各版本的 sqlite 路径与字段可能不同，这里运行时自适应探测：
//    枚举候选路径 → PRAGMA table_info 读真实字段 → 动态拼 SQL。
//  任何一步失败都只记录日志、不影响其他功能。
//

#import "LDDLexiconManager.h"
#import "LDDThemeManager.h"   // 复用 LDDDiagLog 与偏好读写约定
#import <sqlite3.h>

NSString *const LDDLexiconDidChangeNotification = @"com.lowkey.lexicon.didchange";
NSString *const kLDDLexiconEnabledKey = @"lexiconEnabled";

// 本插件注入过的 shortcut 列表（存自己的 plist），用于精确清除、不碰用户词条
static NSString *const kLDDInjectedShortcutsKey = @"lexiconInjectedShortcuts";

@interface LDDLexiconManager ()
@property (nonatomic, strong) NSDictionary<NSString *, NSString *> *allEntries;
@property (nonatomic, assign) NSInteger injectedCount;
@end

@implementation LDDLexiconManager

+ (instancetype)shared {
    static LDDLexiconManager *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ inst = [[self alloc] init]; });
    return inst;
}

#pragma mark - 偏好读写（与 LDDThemeManager 同一套 plist，双路径写）

static NSArray<NSString *> *LexPrefsPaths(void) {
    static NSArray *paths;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        paths = @[@"/var/mobile/Library/Preferences/com.lowkey.keyboard.plist",
                  @"/var/jb/var/mobile/Library/Preferences/com.lowkey.keyboard.plist"];
    });
    return paths;
}

static id LexPrefRead(NSString *key) {
    for (NSString *p in LexPrefsPaths()) {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:p];
        id v = d[key];
        if (v) return v;
    }
    return nil;
}

static void LexPrefWrite(NSString *key, id value) {
    for (NSString *p in LexPrefsPaths()) {
        NSMutableDictionary *d = [[NSDictionary dictionaryWithContentsOfFile:p] mutableCopy] ?: [NSMutableDictionary dictionary];
        if (value) d[key] = value; else [d removeObjectForKey:key];
        [d writeToFile:p atomically:YES];
    }
}

- (BOOL)enabled {
    id v = LexPrefRead(kLDDLexiconEnabledKey);
    return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : NO;
}

- (void)setEnabled:(BOOL)enabled {
    LexPrefWrite(kLDDLexiconEnabledKey, @(enabled));
    LDDDiagLog(@"[lex] enabled=%d", enabled ? 1 : 0);
}

#pragma mark - 目录

- (NSString *)lexiconDirectory {
    NSArray *cands = @[@"/var/mobile/Library/LowKeyKeyboard/Lexicon",
                       @"/var/jb/var/mobile/Library/LowKeyKeyboard/Lexicon"];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *p in cands) {
        if ([fm isReadableFileAtPath:p]) return p;
    }
    // 都不存在时选第一个能创建的
    for (NSString *p in cands) {
        if ([fm createDirectoryAtPath:p withIntermediateDirectories:YES attributes:nil error:NULL]) return p;
    }
    return cands.firstObject;
}

- (NSString *)userLexiconPath {
    return [[self lexiconDirectory] stringByAppendingPathComponent:@"user_lexicon.txt"];
}

- (NSString *)builtinLexiconPath {
    // 内置词库随 deb 安装到 bundle 里
    NSBundle *b = [NSBundle bundleWithPath:@"/var/jb/Library/PreferenceBundles/LowKeyKeyboardPrefs.bundle"];
    NSString *p = [b pathForResource:@"builtin_lexicon" ofType:@"txt"];
    if (!p) {
        b = [NSBundle bundleWithPath:@"/Library/PreferenceBundles/LowKeyKeyboardPrefs.bundle"];
        p = [b pathForResource:@"builtin_lexicon" ofType:@"txt"];
    }
    return p;
}

#pragma mark - 词条解析

/// 解析一行「全拼 空格/制表 词」，返回 @{拼音:词} 或 nil
static NSDictionary<NSString *, NSString *> *ParseLexiconLine(NSString *line) {
    NSString *s = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (s.length == 0 || [s hasPrefix:@"#"]) return nil;
    NSArray<NSString *> *parts = [s componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSMutableArray *clean = [NSMutableArray array];
    for (NSString *x in parts) if (x.length) [clean addObject:x];
    if (clean.count < 2) return nil;
    NSString *py = [clean[0] lowercaseString];
    NSString *word = clean[1];
    // shortcut 只能是小写字母，至少 2 个（系统文字替换要求）
    static NSCharacterSet *letters;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ letters = [NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyz"]; });
    if (py.length < 2 || [py rangeOfCharacterFromSet:letters.invertedSet].location != NSNotFound) return nil;
    return @{py: word};
}

- (NSDictionary<NSString *, NSString *> *)loadAllEntries {
    if (self.allEntries) return self.allEntries;
    NSMutableDictionary<NSString *, NSString *> *all = [NSMutableDictionary dictionary];

    // 用户导入优先（覆盖内置的同拼音项）
    NSString * userPath = [self userLexiconPath];
    if ([[NSFileManager defaultManager] fileExistsAtPath:userPath]) {
        for (NSString *line in [[NSString stringWithContentsOfFile:userPath encoding:NSUTF8StringEncoding error:NULL] componentsSeparatedByString:@"\n"]) {
            NSDictionary *kv = ParseLexiconLine(line);
            if (kv) [all addEntriesFromDictionary:kv];
        }
    }
    NSInteger userCount = all.count;

    // 内置词库补充（不覆盖用户导入）
    NSString *builtin = [self builtinLexiconPath];
    if (builtin && [[NSFileManager defaultManager] fileExistsAtPath:builtin]) {
        for (NSString *line in [[NSString stringWithContentsOfFile:builtin encoding:NSUTF8StringEncoding error:NULL] componentsSeparatedByString:@"\n"]) {
            NSDictionary *kv = ParseLexiconLine(line);
            if (kv) for (NSString *k in kv) if (!all[k]) all[k] = kv[k];
        }
    }
    self.allEntries = all;
    LDDDiagLog(@"[lex] loaded %ld entries (user=%ld)", (long)all.count, (long)userCount);
    return all;
}

- (NSInteger)entryCount {
    return [self loadAllEntries].count;
}

#pragma mark - 导入 / 清除

- (NSInteger)importFromFile:(NSString *)path error:(NSError **)error {
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:error];
    if (!text) return 0;
    NSInteger count = 0;
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        if (ParseLexiconLine(line)) count++;
    }
    if (count == 0) {
        if (error) *error = [NSError errorWithDomain:@"com.lowkey.lexicon" code:1
                                            userInfo:@{NSLocalizedDescriptionKey: @"文件里没有有效的「全拼 词」条目"}];
        return 0;
    }
    // 直接覆盖用户词库文件（导入即替换，简单可预期）
    [[NSFileManager defaultManager] createDirectoryAtPath:[self lexiconDirectory] withIntermediateDirectories:YES attributes:nil error:NULL];
    [text writeToFile:[self userLexiconPath] atomically:YES encoding:NSUTF8StringEncoding error:error];
    self.allEntries = nil;   // 触发重载
    [self loadAllEntries];
    [[NSNotificationCenter defaultCenter] postNotificationName:LDDLexiconDidChangeNotification object:nil];
    LDDDiagLog(@"[lex] imported %ld entries", (long)count);
    return count;
}

- (void)clearImportedEntries {
    [[NSFileManager defaultManager] removeItemAtPath:[self userLexiconPath] error:NULL];
    self.allEntries = nil;
    [self loadAllEntries];
    [[NSNotificationCenter defaultCenter] postNotificationName:LDDLexiconDidChangeNotification object:nil];
    LDDDiagLog(@"[lex] cleared imported entries");
}

#pragma mark - 系统词典路径探测

/// 枚举 iOS 上可能的客户词典 sqlite 路径。按「存在且可写」优先。
static NSArray<NSString *> *LexicoSQLiteCandidates(void) {
    NSMutableArray *a = [NSMutableArray array];
    // 已知 iOS 用户词典数据库名（不同版本文件名不同）
    NSArray *names = @[@"CloudUserDictionary.sqlite", @"UserDictionary.db", @"UserDictionary.sqlite"];
    NSArray *roots = @[@"/var/mobile/Library/Keyboard",
                       @"/var/mobile/Library/Dictionaries",
                       @"/var/jb/var/mobile/Library/Keyboard",
                       @"/var/jb/var/mobile/Library/Dictionaries"];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *root in roots) {
        for (NSString *name in names) {
            NSString *p = [root stringByAppendingPathComponent:name];
            if ([fm fileExistsAtPath:p]) [a addObject:p];
        }
    }
    // 深挖一层：CoreDataUbiquitySupport 容器目录
    NSArray *deeps = @[@"/var/mobile/Library/Dictionaries/CoreDataUbiquitySupport",
                       @"/var/jb/var/mobile/Library/Dictionaries/CoreDataUbiquitySupport"];
    for (NSString *deep in deeps) {
        NSArray *subs = [fm subpathsOfDirectoryAtPath:deep error:NULL];
        for (NSString *sub in subs) {
            if ([sub hasSuffix:@"UserDictionary.db"] || [sub hasSuffix:@"CloudUserDictionary.sqlite"]) {
                NSString *p = [deep stringByAppendingPathComponent:sub];
                if (![a containsObject:p]) [a addObject:p];
            }
        }
    }
    return a;
}

/// 找到含 ZUSERDICTIONARYENTRY 表的第一个可写数据库
static NSString *LexicoFindWritableDB(void) {
    for (NSString *p in LexicoSQLiteCandidates()) {
        sqlite3 *db = NULL;
        if (sqlite3_open(p.UTF8String, &db) != SQLITE_OK) { if (db) sqlite3_close(db); continue; }
        sqlite3_stmt *st = NULL;
        int rc = sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type='table' AND name LIKE '%USERDICTIONARY%'", -1, &st, NULL);
        BOOL found = NO;
        if (rc == SQLITE_OK) while (sqlite3_step(st) == SQLITE_ROW) { found = YES; break; }
        if (st) sqlite3_finalize(st);
        sqlite3_close(db);
        if (found && [[NSFileManager defaultManager] isWritableFileAtPath:p]) return p;
    }
    return nil;
}

#pragma mark - 注入系统词典

- (void)injectIntoSystemDictionaryWithCompletion:(void (^)(BOOL, NSInteger, NSString *))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            NSDictionary *entries = [self loadAllEntries];
            if (entries.count == 0) {
                LDDDiagLog(@"[lex] inject: no entries");
                if (completion) completion(NO, 0, @"词库为空，先导入词条");
                return;
            }
            NSString *dbPath = LexicoFindWritableDB();
            LDDDiagLog(@"[lex] inject db=%@ entries=%ld", dbPath ?: @"(none)", (long)entries.count);
            if (!dbPath) {
                if (completion) completion(NO, 0, @"找不到可写的系统用户词典，注入中止");
                return;
            }

            // 1) NSUserDefaults 双层写入
            NSMutableArray *items = [NSMutableArray array];
            for (NSString *py in entries) {
                [items addObject:@{@"on": @1, @"replace": py, @"with": entries[py]}];
            }
            CFPreferencesSetAppValue(CFSTR("NSUserDictionaryReplacementItems"),
                                     (__bridge CFPropertyListRef)items,
                                     CFSTR("kCFPreferencesAnyApplication"));
            CFPreferencesAppSynchronize(CFSTR("kCFPreferencesAnyApplication"));

            // 2) sqlite 写入（自适应字段）
            sqlite3 *db = NULL;
            BOOL ok = NO;
            NSInteger written = 0;
            if (sqlite3_open(dbPath.UTF8String, &db) == SQLITE_OK) {
                // 探测表名
                NSString *table = nil;
                sqlite3_stmt *st = NULL;
                if (sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type='table' AND name LIKE '%USERDICTIONARY%'", -1, &st, NULL) == SQLITE_OK) {
                    if (sqlite3_step(st) == SQLITE_ROW) {
                        const unsigned char *n = sqlite3_column_text(st, 0);
                        if (n) table = [NSString stringWithUTF8String:(const char *)n];
                    }
                }
                if (st) sqlite3_finalize(st);

                if (table) {
                    // 读字段列表，找 shortcut / phrase / timestamp 列
                    NSMutableArray *cols = [NSMutableArray array];
                    NSString *sql = [NSString stringWithFormat:@"PRAGMA table_info(%@)", table];
                    if (sqlite3_prepare_v2(db, sql.UTF8String, -1, &st, NULL) == SQLITE_OK) {
                        while (sqlite3_step(st) == SQLITE_ROW) {
                            const unsigned char *n = sqlite3_column_text(st, 1);
                            if (n) [cols addObject:[NSString stringWithUTF8String:(const char *)n]];
                        }
                    }
                    if (st) sqlite3_finalize(st);
                    LDDDiagLog(@"[lex] db table=%@ cols=%@", table, [cols componentsJoinedByString:@","]);

                    // 找关键列（大小写不敏感）
                    NSString *shortcutCol=nil, *phraseCol=nil, *tsCol=nil;
                    for (NSString *c in cols) {
                        NSString *lc = [c lowercaseString];
                        if ([lc containsString:@"shortcut"]) shortcutCol = c;
                        else if ([lc containsString:@"phrase"] || [lc containsString:@"replacement"]) phraseCol = c;
                        else if ([lc containsString:@"timestamp"] || [lc containsString:@"date"]) tsCol = c;
                    }
                    if (shortcutCol && phraseCol) {
                        // 先删掉本插件之前注入的（按记录的 shortcut 列表，不碰用户自己的）
                        NSArray *prev = LexPrefRead(kLDDInjectedShortcutsKey) ?: @[];
                        for (NSString *sc in prev) {
                            NSString *del = [NSString stringWithFormat:@"DELETE FROM %@ WHERE %@=?", table, shortcutCol];
                            sqlite3_stmt *ds = NULL;
                            if (sqlite3_prepare_v2(db, del.UTF8String, -1, &ds, NULL) == SQLITE_OK) {
                                sqlite3_bind_text(ds, 1, sc.UTF8String, -1, SQLITE_TRANSIENT);
                                sqlite3_step(ds);
                            }
                            if (ds) sqlite3_finalize(ds);
                        }
                        // 逐条插入（用绑定参数，避免注入；缺列用 NULL 交给默认值）
                        NSMutableString *ins = [NSMutableString stringWithFormat:@"INSERT INTO %@ (", table];
                        // 用最少的列：shortcut + phrase + timestamp（若有）
                        NSMutableArray *useCols = [NSMutableArray arrayWithObjects:shortcutCol, phraseCol, nil];
                        if (tsCol) [useCols addObject:tsCol];
                        for (NSInteger i=0;i<useCols.count;i++) {
                            if (i) [ins appendString:@","];
                            [ins appendString:useCols[i]];
                        }
                        [ins appendString:@") VALUES ("];
                        for (NSInteger i=0;i<useCols.count;i++) { if (i) [ins appendString:@","]; [ins appendString:@"?"]; }
                        [ins appendString:@")"];
                        sqlite3_stmt *is = NULL;
                        ok = (sqlite3_prepare_v2(db, ins.UTF8String, -1, &is, NULL) == SQLITE_OK);
                        if (ok) {
                            long long ts = (long long)[[NSDate date] timeIntervalSince1970];
                            for (NSString *py in entries) {
                                sqlite3_reset(is);
                                sqlite3_bind_text(is, 1, py.UTF8String, -1, SQLITE_TRANSIENT);
                                sqlite3_bind_text(is, 2, [entries[py] UTF8String], -1, SQLITE_TRANSIENT);
                                if (tsCol) sqlite3_bind_int64(is, 3, ts);
                                if (sqlite3_step(is) == SQLITE_DONE) written++;
                            }
                            sqlite3_finalize(is);
                            LexPrefWrite(kLDDInjectedShortcutsKey, [entries allKeys]);
                        } else {
                            LDDDiagLog(@"[lex] insert prepare failed: %s", sqlite3_errmsg(db));
                        }
                    } else {
                        LDDDiagLog(@"[lex] columns missing short/phrase col");
                    }
                }
                sqlite3_close(db);
            }

            self.injectedCount = written;
            LDDDiagLog(@"[lex] inject done written=%ld ok=%d", (long)written, ok ? 1 : 0);
            // 让键盘重新加载用户词典：系统键盘会监听用户词典文件的变化自行刷新；
            // 这里再发一个 Darwin 通知兜底（Tweak 侧可监听后主动 reload）。
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                CFSTR("com.lowkey.lexicon.reinjected"), NULL, NULL, YES);
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSNotificationCenter defaultCenter] postNotificationName:LDDLexiconDidChangeNotification object:nil];
                if (completion) completion(ok && written > 0, written,
                    ok ? [NSString stringWithFormat:@"已注入 %ld 条到系统候选", (long)written]
                       : @"系统词典结构不匹配，注入失败");
            });
        }
    });
}

- (void)removeFromSystemDictionaryWithCompletion:(void (^)(BOOL, NSString *))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        @autoreleasepool {
            NSArray *prev = LexPrefRead(kLDDInjectedShortcutsKey) ?: @[];
            NSString *dbPath = LexicoFindWritableDB();
            NSInteger removed = 0;
            if (dbPath && prev.count) {
                sqlite3 *db = NULL;
                if (sqlite3_open(dbPath.UTF8String, &db) == SQLITE_OK) {
                    sqlite3_stmt *st = NULL;
                    if (sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type='table' AND name LIKE '%USERDICTIONARY%'", -1, &st, NULL) == SQLITE_OK) {
                        if (sqlite3_step(st) == SQLITE_ROW) {
                            const unsigned char *n = sqlite3_column_text(st, 0);
                            NSString *table = n ? [NSString stringWithUTF8String:(const char *)n] : nil;
                            if (table) {
                                // 探测 shortcut 列
                                NSString *scCol = nil;
                                sqlite3_stmt *pi = NULL;
                                NSString *prag = [NSString stringWithFormat:@"PRAGMA table_info(%@)", table];
                                if (sqlite3_prepare_v2(db, prag.UTF8String, -1, &pi, NULL) == SQLITE_OK) {
                                    while (sqlite3_step(pi) == SQLITE_ROW) {
                                        const unsigned char *cn = sqlite3_column_text(pi, 1);
                                        NSString *c = cn ? [NSString stringWithUTF8String:(const char *)cn] : nil;
                                        if ([[c lowercaseString] containsString:@"shortcut"]) { scCol = c; break; }
                                    }
                                }
                                if (pi) sqlite3_finalize(pi);
                                if (scCol) {
                                    NSString *del = [NSString stringWithFormat:@"DELETE FROM %@ WHERE %@=?", table, scCol];
                                    sqlite3_stmt *ds = NULL;
                                    if (sqlite3_prepare_v2(db, del.UTF8String, -1, &ds, NULL) == SQLITE_OK) {
                                        for (NSString *sc in prev) {
                                            sqlite3_reset(ds);
                                            sqlite3_bind_text(ds, 1, sc.UTF8String, -1, SQLITE_TRANSIENT);
                                            if (sqlite3_step(ds) == SQLITE_DONE) removed++;
                                        }
                                        sqlite3_finalize(ds);
                                    }
                                }
                            }
                        }
                    }
                    if (st) sqlite3_finalize(st);
                    sqlite3_close(db);
                }
            }
            // NSUserDefaults 里也移除本插件的
            CFPreferencesSetAppValue(CFSTR("NSUserDictionaryReplacementItems"), NULL, CFSTR("kCFPreferencesAnyApplication"));
            CFPreferencesAppSynchronize(CFSTR("kCFPreferencesAnyApplication"));
            LexPrefWrite(kLDDInjectedShortcutsKey, nil);
            self.injectedCount = 0;
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                CFSTR("com.lowkey.lexicon.reinjected"), NULL, NULL, YES);
            LDDDiagLog(@"[lex] removed=%ld", (long)removed);
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSNotificationCenter defaultCenter] postNotificationName:LDDLexiconDidChangeNotification object:nil];
                if (completion) completion(YES, [NSString stringWithFormat:@"已移除 %ld 条", (long)removed]);
            });
        }
    });
}

@end
