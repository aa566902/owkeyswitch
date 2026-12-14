//
//  LDDLexiconManager.h
//  低调键盘 (LowKeyKeyboard)
//
//  词库：把「拼音 → 词」写入 iOS 系统用户词典（文字替换），
//  让这些词出现在系统拼音键盘的候选栏里。不替换输入法、不接管输入逻辑。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 词库状态变化（注入完成 / 导入完成 / 清除完成）后发出，面板刷新用
extern NSString *const LDDLexiconDidChangeNotification;

/// 词库开关/注入是否启用（偏好键）
extern NSString *const kLDDLexiconEnabledKey;

@interface LDDLexiconManager : NSObject

@property (nonatomic, class, readonly) LDDLexiconManager *shared;

/// 词库总开关。打开时把已启用的词条注入系统词典；关闭时从系统词典移除本插件注入的词条。
@property (nonatomic, assign) BOOL enabled;

/// 当前词条总数（内置 + 用户导入，去重后）
@property (nonatomic, readonly) NSInteger entryCount;

/// 已经注入到系统词典的词条数（0 表示尚未注入或已清除）
@property (nonatomic, readonly) NSInteger injectedCount;

/// 词库数据目录（可写），内置词库副本与用户导入文件都放这里
@property (nonatomic, copy, readonly) NSString *lexiconDirectory;

/// 加载全部词条（内置 + 用户导入）。返回「全拼 → 词」字典。
- (NSDictionary<NSString *, NSString *> *)loadAllEntries;

/// 从文本文件导入词条。格式：每行「全拼 空格 词」或「全拼<TAB>词」，# 开头为注释。
/// 返回成功导入的条数，错误通过 error 返回。导入后需调用 reinject 才会写进系统词典。
- (NSInteger)importFromFile:(NSString *)path error:(NSError **)error;

/// 清空用户导入的词条（内置词条保留）
- (void)clearImportedEntries;

/// 把当前全部词条注入系统用户词典。在后台队列执行，完成后发 LDDLexiconDidChangeNotification。
/// 双层写入：sqlite(ZUSERDICTIONARYENTRY) + NSUserDefaults(NSUserDictionaryReplacementItems)。
- (void)injectIntoSystemDictionaryWithCompletion:(void (^_Nullable)(BOOL success, NSInteger count, NSString *message))completion;

/// 从系统用户词典移除本插件注入的全部词条（按前缀标记识别，不碰用户自己的词条）。
- (void)removeFromSystemDictionaryWithCompletion:(void (^_Nullable)(BOOL success, NSString *message))completion;

@end

NS_ASSUME_NONNULL_END
