#import <Preferences/PSListController.h>

/// 极简设置面板控制器：不画任何自定义 UI，只把 bundle 里的 Root.plist 作为列表。
/// 之所以做这么薄：
/// 1. PreferenceLoader 的 isController=1 要求一个真实可加载的控制器类；
/// 2. 代码越少，在 Preferences 进程里崩溃的概率越低；
/// 3. 开关与皮肤全部由 Root.plist 声明，写入 defaults 后自动发 Darwin 通知。
///
/// 注意：这里刻意用 KVC 读写 _specifiers，而不是直接访问父类 ivar，
/// 避免不同 iOS 版本 PSListController 的 ivar 布局差异导致越界。
@interface LDDSimplePrefsController : PSListController
@end

@implementation LDDSimplePrefsController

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
        return list;
    }
    return @[];
}

@end
