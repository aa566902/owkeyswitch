#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// ============================================================
// 低调系统主题（LowKeyTheme）偏好面板共享头
// 手写 PS（Preferences 私有框架）接口声明，不链接私有框架，
// 运行时由 Preferences 进程提供真实实现。
// ============================================================

@class PSSpecifier;

// Preferences 的 cell 类型常量（PSCellType）
enum {
    PSGroupCell       = 0,
    PSLinkCell        = 1,
    PSLinkListCell    = 2,
    PSTextCell        = 3,
    PSTitleValueCell  = 4,
    PSSliderCell      = 5,
    PSSwitchCell      = 6,
    PSStaticTextCell  = 7,
    PSEditTextCell    = 8,
    PSSegmentCell     = 9,
    PSGiantIconCell   = 10,
    PSGiantCell       = 11,
    PSSecureEditTextCell = 12,
    PSButtonCell      = 13,
    PSEditTextViewCell = 14,
};

@interface PSSpecifier : NSObject
+ (PSSpecifier *)preferenceSpecifierNamed:(NSString *)title
                                   target:(id)target
                                      set:(SEL)set
                                      get:(SEL)get
                                   detail:(Class)detail
                                     cell:(NSInteger)cell
                                     edit:(Class)edit;
+ (PSSpecifier *)groupSpecifierWithName:(NSString *)name;
+ (PSSpecifier *)emptyGroupSpecifier;
- (void)setProperty:(id)property forKey:(NSString *)key;
- (id)propertyForKey:(NSString *)key;
- (void)setValues:(id)values titles:(id)titles;
- (NSString *)identifier;
- (NSString *)name;
@end

@interface PSListController : UIViewController
- (NSArray *)specifiers;
- (NSArray *)loadSpecifiersFromPlistName:(NSString *)name target:(id)target;
- (id)readPreferenceValue:(PSSpecifier *)specifier;
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier;
- (void)reloadSpecifiers;
- (void)reload;
@end

// 偏好域与主题目录（与注入端保持一致）
#define LKT_PREFS_ID   @"com.yg.lowkeytheme"
#define LKT_RELOAD_NOTE @"com.yg.lowkeytheme.reload"
#define LKT_THEMES_DIR @"/var/mobile/Library/Application Support/LowKeyTheme/Themes"

@interface LKTRootController : PSListController <UIDocumentPickerDelegate>
@property (nonatomic, strong) NSArray *lktSpecifiers;
- (void)importThemeZip:(PSSpecifier *)specifier;
@end

@interface LKTThemeListController : LKTRootController
@end

// MiniUnzip：纯 C 实现的 zip 解压（stored + deflate，zlib inflate）
BOOL LKTUnzipData(NSData *data, NSString *destDir, NSError **error);
