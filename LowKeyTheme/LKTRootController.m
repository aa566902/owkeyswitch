#import "LKTPrefs.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <spawn.h>

@implementation LKTRootController

- (NSArray *)specifiers {
    if (!self.lktSpecifiers) {
        self.lktSpecifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return self.lktSpecifiers;
}

// 统一读写偏好域 com.yg.lowkeytheme（跨进程与注入端共享，
// rootless 下落在 /var/jb/var/mobile/Library/Preferences/）
- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key) return nil;
    CFTypeRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                            (__bridge CFStringRef)LKT_PREFS_ID);
    if (v) return (__bridge_transfer id)v;
    return [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)value,
                             (__bridge CFStringRef)LKT_PREFS_ID);
    CFPreferencesAppSynchronize((__bridge CFStringRef)LKT_PREFS_ID);
    // 通知注入端（SpringBoard / Preferences 进程）立即重载主题
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)LKT_RELOAD_NOTE,
                                         NULL, NULL, true);
    self.lktSpecifiers = nil;
    [self reloadSpecifiers];
}

// ================= 应用更改：重启 SpringBoard（借鉴 SnowBoard applyChanges） =================
- (void)respring:(PSSpecifier *)specifier {
    pid_t pid = 0;
    const char *argv[] = {"/var/jb/usr/bin/killall", "-9", "SpringBoard", NULL};
    posix_spawn(&pid, argv[0], NULL, NULL, (char *const *)argv, NULL);
}

// ================= ZIP 导入自定义主题 =================
- (void)importThemeZip:(PSSpecifier *)specifier {
    UTType *zipType = [UTType typeWithFilenameExtension:@"zip"];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ zipType ]];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    BOOL scoped = [url startAccessingSecurityScopedResource];

    NSData *data = [NSData dataWithContentsOfURL:url];
    NSString *name = [[[url lastPathComponent] stringByDeletingPathExtension]
                      stringByReplacingOccurrencesOfString:@" " withString:@"_"];
    // 只保留安全字符
    NSCharacterSet *allowed = [NSCharacterSet alphanumericCharacterSet];
    NSMutableString *safe = [NSMutableString string];
    for (NSUInteger i = 0; i < name.length; i++) {
        unichar ch = [name characterAtIndex:i];
        if ([allowed characterIsMember:ch] || ch == '-' || ch == '_' || ch == '.') {
            [safe appendFormat:@"%C", ch];
        }
    }
    if (safe.length == 0) safe = [@"ImportedTheme" mutableCopy];

    NSError *err = nil;
    NSString *dest = [LKT_THEMES_DIR stringByAppendingPathComponent:safe];
    BOOL ok = LKTUnzipData(data, dest, &err);

    if (scoped) [url stopAccessingSecurityScopedResource];

    if (ok) {
        CFPreferencesSetAppValue(CFSTR("LKTTheme"), (__bridge CFPropertyListRef)safe,
                                 (__bridge CFStringRef)LKT_PREFS_ID);
        CFPreferencesAppSynchronize((__bridge CFStringRef)LKT_PREFS_ID);
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             (__bridge CFStringRef)LKT_RELOAD_NOTE,
                                             NULL, NULL, true);
    }

    NSString *title = ok ? @"导入成功" : @"导入失败";
    NSString *message = ok
        ? [NSString stringWithFormat:@"主题「%@」已导入并启用。", safe]
        : [NSString stringWithFormat:@"%@", err.localizedDescription ?: @"ZIP 无法解析"];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];

    self.lktSpecifiers = nil;
    [self reloadSpecifiers];
}

@end
