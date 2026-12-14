#import "LKTPrefs.h"

// 选择主题：动态扫描主题目录生成单选列表（PSLinkListCell）
@implementation LKTThemeListController

- (NSArray *)specifiers {
    if (!self.lktSpecifiers) {
        NSMutableArray *arr = [NSMutableArray array];
        NSFileManager *fm = [NSFileManager defaultManager];

        NSMutableArray *titles = [NSMutableArray array];
        NSMutableArray *values = [NSMutableArray array];

        NSArray *dirs = [fm contentsOfDirectoryAtPath:LKT_THEMES_DIR error:NULL];
        for (NSString *d in [dirs sortedArrayUsingSelector:@selector(compare:)]) {
            NSString *full = [LKT_THEMES_DIR stringByAppendingPathComponent:d];
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:full isDirectory:&isDir] || !isDir) continue;
            NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:
                                   [full stringByAppendingPathComponent:@"theme.plist"]];
            NSString *title = [plist[@"DisplayName"] isKindOfClass:[NSString class]]
                              ? plist[@"DisplayName"] : d;
            [titles addObject:title];
            [values addObject:d];
        }

        PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:@"主题"
                                                        target:self
                                                           set:@selector(setPreferenceValue:specifier:)
                                                           get:@selector(readPreferenceValue:)
                                                        detail:Nil
                                                          cell:PSLinkListCell
                                                          edit:Nil];
        [s setProperty:@"LKTTheme" forKey:@"key"];
        [s setProperty:titles forKey:@"validTitles"];
        [s setProperty:values forKey:@"validValues"];
        [s setProperty:values.firstObject forKey:@"default"];
        [arr addObject:s];
        self.lktSpecifiers = arr;
    }
    return self.lktSpecifiers;
}

@end
