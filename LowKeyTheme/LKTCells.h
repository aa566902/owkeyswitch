#import <UIKit/UIKit.h>

typedef void (^LKTToggleHandler)(BOOL on);

@interface LKTSwitchCell : UITableViewCell
@property (nonatomic, strong, readonly) UISwitch *toggle;
@property (nonatomic, copy) LKTToggleHandler onToggle;
- (void)configureTitle:(NSString *)title subtitle:(NSString *)subtitle;
- (void)setOn:(BOOL)on animated:(BOOL)animated;
@end

@interface LKTThemeCell : UITableViewCell
- (void)configureTitle:(NSString *)title
              subtitle:(NSString *)subtitle
               preview:(UIImage *)preview
              selected:(BOOL)selected;
@end

@interface LKTGroupCell : UITableViewCell
- (void)configureTitle:(NSString *)title subtitle:(NSString *)subtitle expanded:(BOOL)expanded;
@end

@interface LKTActionCell : UITableViewCell
- (void)configureTitle:(NSString *)title accent:(UIColor *)accent;
@end
