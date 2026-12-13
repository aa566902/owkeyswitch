#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <Foundation/Foundation.h>
#import <notify.h>
#import <stdarg.h>

/// 极简设置面板控制器。只做三件事：
///   1. 把 bundle 里的 Root.plist 当列表（不画任何自定义 UI）；
///   2. 读写偏好时立刻 flush 到磁盘；
///   3. 向键盘进程发 Darwin 通知，让换肤即时生效。
///
/// 之所以这么薄：面板跑在 arm64e 的「设置」进程里，任何一处异常都会
/// 表现为设置闪退/空白，所以这里刻意不用自定义 cell、不碰私有 ivar。
@interface LDDSimplePrefsController : PSListController
@end

static NSString *const LDDDefaultsDomain = @"com.lowkey.keyboard";

@implementation LDDSimplePrefsController

- (void)ldd_log:(NSString *)fmt, ... {
    va_list args;
    va_start(args, fmt);
    NSString *msg = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    NSString *line = [NSString stringWithFormat:@"[prefs %.0f] %@\n", [[NSDate date] timeIntervalSince1970], msg];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *path in @[ @"/var/mobile/Library/Logs/lowkey_diag.log",
                              @"/var/jb/tmp/lowkey_diag.log",
                              @"/tmp/lowkey_diag.log" ]) {
        NSString *dir = [path stringByDeletingLastPathComponent];
        if (![fm fileExistsAtPath:dir]) continue;
        if (![fm fileExistsAtPath:path]) [fm createFileAtPath:path contents:data attributes:nil];
        NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:path];
        if (!fh) continue;
        @try {
            [fh seekToEndOfFile];
            [fh writeData:data];
        } @catch (__unused NSException *e) {}
        [fh closeFile];
    }
}

- (void)viewDidLoad {
    [super viewDidLoad];
    @try {
        [self ldd_log:@"bundle loaded, controller=%@", NSStringFromClass([self class])];
    } @catch (__unused NSException *e) {}
}

- (NSArray *)specifiers {
    @try {
        id cached = [self valueForKey:@"_specifiers"];
        if (cached) return cached;
    } @catch (__unused NSException *e) {}

    NSArray *list = nil;
    @try {
        list = [self loadSpecifiersFromPlistName:@"Root" target:self];
    } @catch (__unused NSException *e) {}

    if (list.count) {
        @try { [self setValue:list forKey:@"_specifiers"]; } @catch (__unused NSException *e) {}
        [self ldd_log:@"loaded %lu specifiers", (unsigned long)list.count];
        return list;
    }
    [self ldd_log:@"Root.plist load failed"];
    return @[];
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key) return nil;
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                    (__bridge CFStringRef)LDDDefaultsDomain);
    if (v) return (__bridge_transfer id)v;
    return [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (!key) {
        [super setPreferenceValue:value specifier:specifier];
        return;
    }
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)value,
                             (__bridge CFStringRef)LDDDefaultsDomain);
    // 先落盘，保证键盘进程收到通知后读到的一定是新值
    CFPreferencesAppSynchronize(CFSTR("com.lowkey.keyboard"));

    if ([key isEqualToString:@"enabled"] || [key isEqualToString:@"selectedSkin"]) {
        const char *note = [key isEqualToString:@"enabled"] ? "lk_switch_changed" : "lk_theme_changed";
        notify_post(note);
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                             (__bridge CFStringRef)[NSString stringWithUTF8String:note],
                                             NULL, NULL, true);
        [self ldd_log:@"%@ -> %@", key, value];
    }
}

@end
