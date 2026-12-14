//
//  LDDRootListController.m
//  低调键盘 (LowKeyKeyboard) 设置面板
//
//  作者：低调
//

#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "../Core/LDDThemeManager.h"
#import "../Core/LDDTheme.h"
#import "../Core/LDDLexiconManager.h"

static UIColor *LDDHexColor(NSString *hex) {
    if (![hex isKindOfClass:[NSString class]] || hex.length == 0) return nil;
    NSString *s = [hex stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([s hasPrefix:@"#"]) s = [s substringFromIndex:1];
    if (s.length == 3) {
        s = [NSString stringWithFormat:@"%c%c%c%c%c%c",
             [s characterAtIndex:0], [s characterAtIndex:0],
             [s characterAtIndex:1], [s characterAtIndex:1],
             [s characterAtIndex:2], [s characterAtIndex:2]];
    }
    if (s.length != 6 && s.length != 8) return nil;
    unsigned int v = 0;
    NSScanner *sc = [NSScanner scannerWithString:s];
    if (![sc scanHexInt:&v]) return nil;
    if (s.length == 6) {
        return [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0 green:((v >> 8) & 0xFF) / 255.0
                                blue:(v & 0xFF) / 255.0 alpha:1.0];
    }
    return [UIColor colorWithRed:((v >> 24) & 0xFF) / 255.0 green:((v >> 16) & 0xFF) / 255.0
                            blue:((v >> 8) & 0xFF) / 255.0 alpha:(v & 0xFF) / 255.0];
}

static NSString *LDDHexStringFromColor(UIColor *color) {
    if (!color) return @"#000000";
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 0;
        if ([color getWhite:&w alpha:&a]) { r = g = b = w; }
    }
    if (a < 0.999) {
        return [NSString stringWithFormat:@"#%02X%02X%02X%02X",
                (int)round(r * 255), (int)round(g * 255), (int)round(b * 255), (int)round(a * 255)];
    }
    return [NSString stringWithFormat:@"#%02X%02X%02X",
            (int)round(r * 255), (int)round(g * 255), (int)round(b * 255)];
}

#pragma mark - PreferenceLoader 基类声明（运行时由 Preferences 框架提供）

@interface PSListController : UIViewController
- (id)specifiers;
- (void)setSpecifiers:(id)specifiers;
- (void)reloadSpecifiers;
- (void)setRootController:(id)controller;
- (void)setParentController:(id)controller;
- (void)setSpecifier:(id)specifier;
// PSDetailController 非正式协议：点击设置项时系统会调用这些方法实例化面板
- (instancetype)initForContentSize:(CGSize)size;
- (void)viewWillBecomeVisible:(id)specifier;
- (void)handleURL:(id)url;
@end

#pragma mark - 皮肤行

@interface LDDThemeCell : UIControl
@property (nonatomic, strong) UIImageView *preview;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *authorLabel;
@property (nonatomic, strong) UIImageView *checkView;
@property (nonatomic, strong) LDDTheme *theme;
@property (nonatomic, assign) BOOL selectedTheme;
- (void)configureWithTheme:(LDDTheme *)theme selected:(BOOL)selected;
@end

@implementation LDDThemeCell

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor secondarySystemBackgroundColor];
        self.layer.cornerRadius = 14;
        if (@available(iOS 13.0, *)) self.layer.cornerCurve = kCACornerCurveContinuous;

        _preview = [[UIImageView alloc] init];
        _preview.translatesAutoresizingMaskIntoConstraints = NO;
        _preview.contentMode = UIViewContentModeScaleAspectFill;
        _preview.clipsToBounds = YES;
        _preview.layer.cornerRadius = 9;
        _preview.layer.borderWidth = 0.5;
        _preview.layer.borderColor = [UIColor separatorColor].CGColor;
        [self addSubview:_preview];

        _nameLabel = [[UILabel alloc] init];
        _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _nameLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        _nameLabel.textColor = [UIColor labelColor];
        [self addSubview:_nameLabel];

        _authorLabel = [[UILabel alloc] init];
        _authorLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _authorLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
        _authorLabel.textColor = [UIColor secondaryLabelColor];
        [self addSubview:_authorLabel];

        _checkView = [[UIImageView alloc] init];
        _checkView.translatesAutoresizingMaskIntoConstraints = NO;
        _checkView.contentMode = UIViewContentModeScaleAspectFit;
        [self addSubview:_checkView];

        [NSLayoutConstraint activateConstraints:@[
            [_preview.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10],
            [_preview.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_preview.widthAnchor constraintEqualToConstant:104],
            [_preview.heightAnchor constraintEqualToConstant:64],

            [_nameLabel.leadingAnchor constraintEqualToAnchor:_preview.trailingAnchor constant:12],
            [_nameLabel.topAnchor constraintEqualToAnchor:self.topAnchor constant:18],
            [_nameLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_checkView.leadingAnchor constant:-8],

            [_authorLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
            [_authorLabel.topAnchor constraintEqualToAnchor:_nameLabel.bottomAnchor constant:5],

            [_checkView.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14],
            [_checkView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [_checkView.widthAnchor constraintEqualToConstant:22],
            [_checkView.heightAnchor constraintEqualToConstant:22],
        ]];
    }
    return self;
}

- (void)configureWithTheme:(LDDTheme *)theme selected:(BOOL)selected {
    self.theme = theme;
    self.selectedTheme = selected;
    self.nameLabel.text = theme.name;
    if (theme.systemDefault) {
        self.authorLabel.text = @"系统原生 · 跟随浅色 / 深色 · 内置";
    } else {
        self.authorLabel.text = [NSString stringWithFormat:@"%@ · v%@%@", theme.author, theme.version, theme.builtin ? @" · 内置" : @""];
    }

    CGSize size = CGSizeMake(208, 128);
    UIImage *image = [theme previewImageWithSize:size];
    self.preview.image = image;

    self.checkView.image = [UIImage systemImageNamed:selected ? @"checkmark.circle.fill" : @"circle"];
    self.checkView.tintColor = selected ? [UIColor systemBlueColor] : [UIColor tertiaryLabelColor];
    self.layer.borderWidth = selected ? 1.5 : 0;
    self.layer.borderColor = [UIColor systemBlueColor].CGColor;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.12 animations:^{
        self.alpha = highlighted ? 0.65 : 1.0;
    }];
}

@end

#pragma mark - 抓取记录行（点击分享 / 左滑删除）

@interface LDDCaptureRow : UIView <UIGestureRecognizerDelegate>
@property (nonatomic, strong) NSDictionary *info;
@property (nonatomic, copy) void (^onShare)(NSDictionary *info);
@property (nonatomic, copy) void (^onDelete)(NSDictionary *info);
- (void)configureWithInfo:(NSDictionary *)info;
- (void)closeSwipe;
@end

@implementation LDDCaptureRow {
    UIView *_content;
    UIButton *_deleteButton;
    UILabel *_titleLabel;
    UILabel *_subLabel;
    UIImageView *_icon;
    BOOL _open;
    CGFloat _startX;
}

static const CGFloat kLDDDeleteWidth = 74.0;

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.clipsToBounds = YES;

    _deleteButton = [UIButton buttonWithType:UIButtonTypeSystem];
    _deleteButton.translatesAutoresizingMaskIntoConstraints = NO;
    _deleteButton.backgroundColor = [UIColor systemRedColor];
    _deleteButton.layer.cornerRadius = 12;
    if (@available(iOS 13.0, *)) _deleteButton.layer.cornerCurve = kCACornerCurveContinuous;
    [_deleteButton setTitle:@"删除" forState:UIControlStateNormal];
    [_deleteButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    _deleteButton.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [_deleteButton addTarget:self action:@selector(deleteTapped) forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:_deleteButton];

    _content = [[UIView alloc] init];
    _content.translatesAutoresizingMaskIntoConstraints = NO;
    _content.backgroundColor = [UIColor tertiarySystemBackgroundColor];
    _content.layer.cornerRadius = 12;
    if (@available(iOS 13.0, *)) _content.layer.cornerCurve = kCACornerCurveContinuous;
    [self addSubview:_content];

    _icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"doc.zipper"]];
    _icon.translatesAutoresizingMaskIntoConstraints = NO;
    _icon.tintColor = [UIColor systemGreenColor];
    _icon.contentMode = UIViewContentModeScaleAspectFit;
    [_content addSubview:_icon];

    _titleLabel = [UILabel new];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
    _titleLabel.textColor = [UIColor labelColor];
    _titleLabel.numberOfLines = 1;
    [_content addSubview:_titleLabel];

    _subLabel = [UILabel new];
    _subLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _subLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightRegular];
    _subLabel.textColor = [UIColor secondaryLabelColor];
    _subLabel.numberOfLines = 1;
    _subLabel.adjustsFontSizeToFitWidth = YES;
    _subLabel.minimumScaleFactor = 0.8;
    [_content addSubview:_subLabel];

    [NSLayoutConstraint activateConstraints:@[
        [_deleteButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_deleteButton.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_deleteButton.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_deleteButton.widthAnchor constraintEqualToConstant:kLDDDeleteWidth],

        [_content.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [_content.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_content.topAnchor constraintEqualToAnchor:self.topAnchor],
        [_content.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],

        [_icon.leadingAnchor constraintEqualToAnchor:_content.leadingAnchor constant:12],
        [_icon.centerYAnchor constraintEqualToAnchor:_content.centerYAnchor],
        [_icon.widthAnchor constraintEqualToConstant:20],
        [_icon.heightAnchor constraintEqualToConstant:20],

        [_titleLabel.leadingAnchor constraintEqualToAnchor:_icon.trailingAnchor constant:10],
        [_titleLabel.topAnchor constraintEqualToAnchor:_content.topAnchor constant:10],
        [_titleLabel.trailingAnchor constraintEqualToAnchor:_content.trailingAnchor constant:-12],

        [_subLabel.leadingAnchor constraintEqualToAnchor:_titleLabel.leadingAnchor],
        [_subLabel.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:2],
        [_subLabel.trailingAnchor constraintEqualToAnchor:_titleLabel.trailingAnchor],
    ]];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    pan.delegate = self;
    [_content addGestureRecognizer:pan];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
    [_content addGestureRecognizer:tap];

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    [_content addGestureRecognizer:longPress];
    return self;
}

- (void)configureWithInfo:(NSDictionary *)info {
    self.info = info;
    NSTimeInterval t = [info[@"time"] doubleValue];
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yy-MM-dd HH:mm:ss";
    NSString *when = t > 0 ? [fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:t]] : (info[@"name"] ?: @"抓取记录");

    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    // 时间是这条记录最要紧的信息，放在副标题最前面；日期也带上，
    // 免得隔天回来看记录分不清是哪天抓的。
    if (when.length) [parts addObject:when];
    id count = info[@"count"];
    if ([count respondsToSelector:@selector(integerValue)] && [count integerValue] > 0) {
        // 表情包按「个」算，键盘按「键」算
        BOOL isEmoji = [info[@"kind"] isEqualToString:@"emoji"];
        [parts addObject:[NSString stringWithFormat:@"%@ %@", count, isEmoji ? @"个表情" : @"键"]];
    }
    [parts addObject:@"点按分享"];

    // 标题直接用抓取时生成的「全键盘 · 浅色」这类名字；老记录没有 title 就按 kind 兜底
    NSString *title = info[@"title"];
    if (![title isKindOfClass:[NSString class]] || title.length == 0) {
        NSString *kind = info[@"kind"];
        if ([kind isEqualToString:@"nine"]) title = @"九宫格";
        else if ([kind isEqualToString:@"numbers"]) title = @"数字键盘";
        else if ([kind isEqualToString:@"symbols"]) title = @"符号键盘";
        else if ([kind isEqualToString:@"emoji"]) title = @"表情键盘";
        else if ([kind isKindOfClass:[NSString class]] && kind.length) title = @"全键盘";
        else title = @"系统键盘";
    }

    _titleLabel.text = title;
    _subLabel.text = [parts componentsJoinedByString:@" · "];
    [self closeSwipe];
}

- (void)closeSwipe {
    _open = NO;
    [UIView animateWithDuration:0.2 animations:^{
        self->_content.transform = CGAffineTransformIdentity;
    }];
}

- (void)handlePan:(UIPanGestureRecognizer *)gesture {
    CGPoint translation = [gesture translationInView:self];
    if (gesture.state == UIGestureRecognizerStateBegan) {
        _startX = _content.transform.tx;
    }
    CGFloat dx = _startX + translation.x;
    dx = MAX(-kLDDDeleteWidth, MIN(0, dx));
    _content.transform = CGAffineTransformMakeTranslation(dx, 0);

    if (gesture.state == UIGestureRecognizerStateEnded ||
        gesture.state == UIGestureRecognizerStateCancelled) {
        CGFloat velocity = [gesture velocityInView:self].x;
        BOOL shouldOpen = (dx < -kLDDDeleteWidth * 0.45) || velocity < -350;
        _open = shouldOpen;
        [UIView animateWithDuration:0.22 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            self->_content.transform = CGAffineTransformMakeTranslation(shouldOpen ? -kLDDDeleteWidth : 0, 0);
        } completion:nil];
    }
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if ([gestureRecognizer isKindOfClass:[UIPanGestureRecognizer class]]) {
        CGPoint v = [(UIPanGestureRecognizer *)gestureRecognizer velocityInView:self];
        // 只在明显是横向滑动时接管，纵向留给外层滚动
        return fabs(v.x) > fabs(v.y);
    }
    return YES;
}

- (void)handleTap:(UITapGestureRecognizer *)gesture {
    if (_open) {
        [self closeSwipe];
        return;
    }
    if (self.onShare) self.onShare(self.info);
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    if (self.onDelete) self.onDelete(self.info);
}

- (void)deleteTapped {
    [self closeSwipe];
    if (self.onDelete) self.onDelete(self.info);
}

@end

#pragma mark - 设置控制器

@interface LDDRootListController : PSListController <UIDocumentPickerDelegate, UINavigationControllerDelegate, UITextFieldDelegate> {
    NSArray *_l_specifiers;
}
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UISwitch *masterSwitch;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIView *skinContainer;
@property (nonatomic, strong) NSMutableArray<LDDThemeCell *> *themeCells;
@property (nonatomic, strong) UILabel *captureStatusLabel;
@property (nonatomic, strong) UISwitch *captureSwitch;
@property (nonatomic, strong) UIButton *captureActionButton;
@property (nonatomic, strong) UIStackView *captureListStack;
@property (nonatomic, strong) UILabel *captureEmptyLabel;
@property (nonatomic, strong) UISwitch *emojiSwitch;
@property (nonatomic, strong) UILabel *emojiStatusLabel;
@property (nonatomic, strong) UIButton *emojiButton;
/// 正在生成表情包：开关和按钮都会走同一条链路，用来防重入
@property (nonatomic, assign) BOOL emojiGenerating;
// 词库（1.0.52）
@property (nonatomic, strong) UISwitch *lexiconSwitch;
@property (nonatomic, strong) UILabel *lexiconStatusLabel;
@property (nonatomic, strong) UIButton *lexiconInjectButton;
@property (nonatomic, strong) UIButton *lexiconImportButton;
/// 注入/移除结果提示，直接写进状态标签，不再弹窗（避免后台/非窗口态 present 崩溃）
@property (nonatomic, copy) NSString *lexiconResultNote;
/// 当前文件选择器用途：0=皮肤 ZIP，1=词库 txt
@property (nonatomic, assign) NSInteger pickerMode;
@property (nonatomic, strong) UISwitch *diagSwitch;
@property (nonatomic, strong) UILabel *diagStatusLabel;
@property (nonatomic, strong) UIButton *diagCopyButton;
/// 收进「更多功能」二级页面的卡片（导入素材 / 抓取 / 表情包 / 词库 / 诊断）
@property (nonatomic, strong) NSMutableArray<UIView *> *toolViews;
- (UIView *)buildToolsEntryCard;
- (UIView *)buildMysteryEntryCard;
- (UIView *)entryCardWithTitle:(NSString *)titleText desc:(NSString *)descText icon:(NSString *)iconName action:(SEL)action;
- (void)openToolsTapped;
- (void)openMysteryTapped;
- (void)pushToolsPageWithTitle:(NSString *)title views:(NSArray<UIView *> *)views;
// 按键调节（1.0.65：色值 / 大小直接填数字，全部可自定义）
@property (nonatomic, strong) NSArray<UITextField *> *tweakFields;
/// 「神秘功能」二级页面的卡片（5 组按键调节）
@property (nonatomic, strong) NSArray<UIView *> *mysteryViews;
- (UIView *)buildKeyTweakCard;
- (void)tweakSwitchChanged:(UISwitch *)sender;
- (void)tweakFieldFinished:(UITextField *)field;
- (NSString *)captureStatusText;
- (void)reloadCaptureRows;
- (void)startSystemKeyCapture;
- (void)shareCaptureZip:(NSString *)zipPath;
- (void)handleCaptureFinishedNotification;
- (void)emojiSwitchChanged:(UISwitch *)sender;
- (void)generateEmojiPackTapped;
- (void)startEmojiPackGeneration;
// 词库（1.0.52）
- (void)lexiconSwitchChanged:(UISwitch *)sender;
- (void)lexiconInjectTapped;
- (void)lexiconImportTapped;
- (void)lexiconClearTapped;
- (void)refreshLexiconStatus;
@end

/// 自动抓取发生在别的进程（App / kbd）里，抓完会发这条 Darwin 通知。
/// 面板正开着时立刻刷新，用户不用退出去再进来才能看到新记录。
static void LDDCaptureFinishedCallback(CFNotificationCenterRef center, void *observer,
                                       CFStringRef name, const void *object,
                                       CFDictionaryRef userInfo) {
    id target = (__bridge id)observer;
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([target respondsToSelector:@selector(handleCaptureFinishedNotification)]) {
            [target handleCaptureFinishedNotification];
        }
    });
}

/// 「更多功能」二级页面：导入素材 / 抓取皮肤格式 / 抓取系统键盘皮肤 /
/// 抓取系统表情包 / 词库 / 运行诊断 都在这里，首页只留皮肤选择。
@interface LDDToolsController : UIViewController
@property (nonatomic, strong) NSArray<UIView *> *views;
@property (nonatomic, copy) NSString *pageTitle;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, assign) CGFloat keyboardOverlap;
- (void)lddKeyboardWillChangeFrame:(NSNotification *)note;
- (void)lddTextFieldBeganEditing:(NSNotification *)note;
@end

@implementation LDDToolsController

- (UIView *)lddFirstResponderIn:(UIView *)view {
    if (!view) return nil;
    if (view.isFirstResponder) return view;
    for (UIView *sub in view.subviews) {
        UIView *r = [self lddFirstResponderIn:sub];
        if (r) return r;
    }
    return nil;
}

- (void)lddScrollResponderVisible:(UIView *)responder overlap:(CGFloat)overlap {
    if (!responder || !self.scrollView) return;
    CGRect r = [responder convertRect:responder.bounds toView:self.scrollView];
    CGFloat visibleH = self.scrollView.bounds.size.height - overlap;
    if (visibleH < 80) visibleH = 80;
    CGFloat top = self.scrollView.contentOffset.y;
    CGFloat bottom = top + visibleH;
    if (r.origin.y < top + 12 || CGRectGetMaxY(r) + 24 > bottom) {
        CGFloat y = MAX(-self.scrollView.contentInset.top, CGRectGetMaxY(r) + 28 - visibleH);
        [self.scrollView setContentOffset:CGPointMake(0, y) animated:YES];
    }
}

- (void)lddKeyboardWillChangeFrame:(NSNotification *)note {
    if (!self.scrollView || !self.isViewLoaded) return;
    CGFloat overlap = 0.0;
    if (![note.name isEqualToString:UIKeyboardWillHideNotification]) {
        CGRect end = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
        CGRect kb = [self.view convertRect:end fromView:nil];
        overlap = MAX(0.0, self.view.bounds.size.height - kb.origin.y);
    }
    self.keyboardOverlap = overlap;
    UIEdgeInsets inset = self.scrollView.contentInset;
    inset.bottom = overlap > 0 ? overlap + 16 : 0;
    self.scrollView.contentInset = inset;
    self.scrollView.scrollIndicatorInsets = inset;
    if (overlap > 0) {
        UIView *fr = [self lddFirstResponderIn:self.scrollView];
        if (fr) {
            // 等键盘动画开始后再滚，避免和 UIKit 自身的滚动打架
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                [self lddScrollResponderVisible:fr overlap:overlap];
            });
        }
    }
}

- (void)lddTextFieldBeganEditing:(NSNotification *)note {
    UIView *tf = note.object;
    if (![tf isKindOfClass:[UIView class]] || !self.scrollView) return;
    if (![tf isDescendantOfView:self.scrollView]) return;
    CGFloat overlap = self.keyboardOverlap > 40.0 ? self.keyboardOverlap : 280.0;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self lddScrollResponderVisible:tf overlap:overlap];
    });
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.pageTitle.length ? self.pageTitle : @"更多功能";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];

    UIScrollView *scrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.alwaysBounceVertical = YES;
    scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    scrollView.contentInset = UIEdgeInsetsMake(8, 0, 36, 0);
    self.scrollView = scrollView;
    [self.view addSubview:scrollView];

    [NSLayoutConstraint activateConstraints:@[
        [scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];

    // 和首页同一套布局：stack 挂在 contentLayoutGuide 上，否则滚不动
    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 18;
    [scrollView addSubview:stack];

    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.topAnchor constant:18],
        [stack.leadingAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.trailingAnchor constant:-20],
        [stack.bottomAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.bottomAnchor constant:-24],
        [stack.widthAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.widthAnchor constant:-40],
    ]];

    for (UIView *v in self.views) {
        [stack addArrangedSubview:v];
    }

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(lddKeyboardWillChangeFrame:)
                                                 name:UIKeyboardWillChangeFrameNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(lddKeyboardWillChangeFrame:)
                                                 name:UIKeyboardWillHideNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(lddTextFieldBeganEditing:)
                                                 name:UITextFieldTextDidBeginEditingNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

@end

@implementation LDDRootListController

// 纯代码面板不使用 specifier 驱动，但 PSListController 内部依赖 specifiers 返回值
// 必须是稳定持有的数组（不能是每次新建的字面量），否则系统构建 metadata 时异常。
- (id)specifiers {
    if (!_l_specifiers) {
        _l_specifiers = @[];
    }
    return _l_specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"低调键盘";
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];

    // PSListController 的 view 在不同系统版本上可能是 UITableView 本身，也可能包含一个 table
    if ([self.view isKindOfClass:[UITableView class]]) {
        UITableView *tv = (UITableView *)self.view;
        tv.scrollEnabled = NO;
        tv.separatorStyle = UITableViewCellSeparatorStyleNone;
        tv.backgroundColor = [UIColor systemGroupedBackgroundColor];
        if (@available(iOS 11.0, *)) {
            tv.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
        }
    } else {
        for (UIView *sub in self.view.subviews) {
            if ([sub isKindOfClass:[UITableView class]]) sub.hidden = YES;
        }
    }

    [self buildInterface];
    [self reloadUI];

    // 词库注入/导入完成后刷新状态（进程内通知）
    [[NSNotificationCenter defaultCenter] removeObserver:self name:LDDLexiconDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(refreshLexiconStatus)
        name:LDDLexiconDidChangeNotification object:nil];

    // 先摘再挂，避免 view 被重新加载时重复注册同一个回调
    CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                       (__bridge const void *)(self),
                                       (__bridge CFStringRef)LDDSystemKeyCaptureFinishedNotification,
                                       NULL);
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                    (__bridge const void *)(self),
                                    LDDCaptureFinishedCallback,
                                    (__bridge CFStringRef)LDDSystemKeyCaptureFinishedNotification,
                                    NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
}

- (void)dealloc {
    CFNotificationCenterRemoveObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                       (__bridge const void *)(self),
                                       (__bridge CFStringRef)LDDSystemKeyCaptureFinishedNotification,
                                       NULL);
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)handleCaptureFinishedNotification {
    if (!self.isViewLoaded || !self.view.window) return;
    if (self.captureStatusLabel) self.captureStatusLabel.text = [self captureStatusText];
    [self reloadCaptureRows];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadUI];
}

#pragma mark - 界面

- (UILabel *)labelWithText:(NSString *)text font:(UIFont *)font color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = font;
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}

#pragma mark - 按键调节（1.0.65）

- (UISwitch *)tweakSwitchOn:(BOOL)on tag:(NSInteger)tag {
    UISwitch *sw = [[UISwitch alloc] init];
    sw.translatesAutoresizingMaskIntoConstraints = NO;
    sw.on = on;
    sw.tag = tag;
    // 参考样式：暖橙色打开态
    sw.onTintColor = [UIColor colorWithRed:0.86 green:0.42 blue:0.12 alpha:1.0];
    sw.transform = CGAffineTransformMakeScale(0.86, 0.86);
    [sw addTarget:self action:@selector(tweakSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    return sw;
}

- (UIView *)tweakSectionHeader:(NSString *)title {
    UILabel *lab = [self labelWithText:title
                                  font:[UIFont systemFontOfSize:12 weight:UIFontWeightMedium]
                                 color:[UIColor secondaryLabelColor]];
    lab.translatesAutoresizingMaskIntoConstraints = NO;
    lab.textAlignment = NSTextAlignmentCenter;

    UIView *wrap = [[UIView alloc] init];
    wrap.translatesAutoresizingMaskIntoConstraints = NO;
    [wrap addSubview:lab];
    [NSLayoutConstraint activateConstraints:@[
        [wrap.heightAnchor constraintEqualToConstant:32],
        [lab.centerXAnchor constraintEqualToAnchor:wrap.centerXAnchor],
        [lab.bottomAnchor constraintEqualToAnchor:wrap.bottomAnchor constant:-4],
    ]];
    return wrap;
}

- (UIView *)tweakRowTitle:(NSString *)title control:(UIView *)control {
    UILabel *lab = [self labelWithText:title
                                  font:[UIFont systemFontOfSize:15 weight:UIFontWeightRegular]
                                 color:[UIColor labelColor]];
    lab.translatesAutoresizingMaskIntoConstraints = NO;

    UIView *row = [[UIView alloc] init];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:lab];
    [row addSubview:control];

    NSLayoutConstraint *ctlWidth = nil;
    if ([control isKindOfClass:[UITextField class]]) {
        ctlWidth = [control.widthAnchor constraintEqualToConstant:196];
    }
    NSMutableArray<NSLayoutConstraint *> *cs = [NSMutableArray arrayWithArray:@[
        [row.heightAnchor constraintEqualToConstant:46],
        [lab.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
        [lab.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [lab.trailingAnchor constraintLessThanOrEqualToAnchor:control.leadingAnchor constant:-8],
        [control.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
        [control.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
    ]];
    if (ctlWidth) [cs addObject:ctlWidth];
    [NSLayoutConstraint activateConstraints:cs];
    return row;
}

- (UITextField *)tweakFieldWithText:(NSString *)text
                                tag:(NSInteger)tag
                        placeholder:(NSString *)placeholder
                            decimal:(BOOL)decimal {
    UITextField *tf = [[UITextField alloc] init];
    tf.translatesAutoresizingMaskIntoConstraints = NO;
    tf.text = text ?: @"";
    tf.tag = tag;
    tf.textAlignment = NSTextAlignmentRight;
    tf.font = [UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightMedium];
    tf.textColor = [UIColor labelColor];
    tf.backgroundColor = [UIColor clearColor];
    tf.borderStyle = UITextBorderStyleNone;
    tf.autocorrectionType = UITextAutocorrectionTypeNo;
    tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    tf.spellCheckingType = UITextSpellCheckingTypeNo;
    tf.clearButtonMode = UITextFieldViewModeNever;
    tf.placeholder = placeholder;
    tf.attributedPlaceholder = [[NSAttributedString alloc] initWithString:placeholder ?: @""
        attributes:@{ NSForegroundColorAttributeName: [UIColor tertiaryLabelColor],
                      NSFontAttributeName: [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular] }];
    tf.keyboardType = decimal ? UIKeyboardTypeDecimalPad : UIKeyboardTypeASCIICapable;
    tf.returnKeyType = UIReturnKeyDone;
    tf.delegate = self;

    // 数字键盘没有回车键，挂一条「完成」工具条。
    // 1.0.68：按钮直接指向这个输入框本身执行 resignFirstResponder。
    // 以前 target 是本控制器，而输入框被移到了「神秘功能」二级页面里，
    // 本控制器的 view 已经不在输入框的视图树上，endEditing: 找不到第一响应者，
    // 于是「输入数字点完成，键盘收不回去」。
    UIToolbar *bar = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
    bar.items = @[
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil],
        [[UIBarButtonItem alloc] initWithTitle:@"完成" style:UIBarButtonItemStyleDone
                                        target:tf action:@selector(resignFirstResponder)]
    ];
    [bar sizeToFit];
    tf.inputAccessoryView = bar;

    [tf addTarget:self action:@selector(tweakFieldFinished:) forControlEvents:UIControlEventEditingDidEnd];
    [tf addTarget:self action:@selector(tweakFieldFinished:) forControlEvents:UIControlEventEditingDidEndOnExit];
    return tf;
}

- (void)tweakDismissKeyboard {
    // 1.0.68：逐个让登记过的输入框退出第一响应者，再兜底对当前窗口 endEditing。
    BOOL resigned = NO;
    for (UITextField *f in self.tweakFields) {
        if (f.isFirstResponder) {
            [f resignFirstResponder];
            resigned = YES;
        }
    }
    if (!resigned) {
        [[UIApplication sharedApplication] sendAction:@selector(resignFirstResponder)
                                                   to:nil from:nil forEvent:nil];
    }
    [self.view.window endEditing:YES];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (UIStackView *)tweakGroupWithViews:(NSArray<UIView *> *)views {
    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:views];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 0;
    st.alignment = UIStackViewAlignmentFill;
    return st;
}

- (UIView *)buildKeyTweakCard {
    LDDThemeManager *m = [LDDThemeManager shared];
    NSMutableArray<UITextField *> *fields = [NSMutableArray array];

    UISwitch *sw1 = [self tweakSwitchOn:m.candidateColorEnabled tag:1];
    UITextField *f1 = [self tweakFieldWithText:m.candidateColorHex tag:31
                                   placeholder:@"#C9B6E4,#A288E3,#E6D49F" decimal:NO];
    [fields addObject:f1];

    UISwitch *sw2 = [self tweakSwitchOn:m.keyBorderEnabled tag:2];
    UITextField *f2 = [self tweakFieldWithText:m.keyBorderColorHex tag:32
                                   placeholder:@"#111111" decimal:NO];
    UITextField *f3 = [self tweakFieldWithText:[NSString stringWithFormat:@"%.1f", m.keyBorderWidth]
                                           tag:33 placeholder:@"2.0" decimal:YES];
    [fields addObjectsFromArray:@[f2, f3]];

    UISwitch *sw3 = [self tweakSwitchOn:m.keyRadiusEnabled tag:3];
    UITextField *f4 = [self tweakFieldWithText:[NSString stringWithFormat:@"%.0f", m.keyRadius]
                                           tag:34 placeholder:@"14" decimal:YES];
    [fields addObject:f4];

    UISwitch *sw4 = [self tweakSwitchOn:m.keyGlowEnabled tag:4];
    UITextField *f5 = [self tweakFieldWithText:[NSString stringWithFormat:@"%.1f", m.keyGlowRange]
                                           tag:35 placeholder:@"1.0" decimal:YES];
    [fields addObject:f5];

    UISwitch *sw5 = [self tweakSwitchOn:m.keyAnimEnabled tag:5];
    UITextField *f6 = [self tweakFieldWithText:[NSString stringWithFormat:@"%.1f", m.keyAnimStrength]
                                           tag:36 placeholder:@"1.0" decimal:YES];
    [fields addObject:f6];

    UISwitch *swKeyPrimeX = [self tweakSwitchOn:m.adaptKeyPrimeX tag:8];
    self.tweakFields = fields;

    UIStackView *root = [[UIStackView alloc] init];
    root.translatesAutoresizingMaskIntoConstraints = NO;
    root.axis = UILayoutConstraintAxisVertical;
    root.spacing = 0;
    root.alignment = UIStackViewAlignmentFill;

    NSArray<UIView *> *sections = @[
        [self tweakSectionHeader:@"候选字颜色"],
        [self tweakRowTitle:@"修改候选字颜色" control:sw1],
        [self tweakRowTitle:@"候选字色值" control:f1],

        [self tweakSectionHeader:@"按键边框"],
        [self tweakRowTitle:@"开启按键边框" control:sw2],
        [self tweakRowTitle:@"按键边框色值" control:f2],
        [self tweakRowTitle:@"按键边框粗细" control:f3],

        [self tweakSectionHeader:@"按键圆角"],
        [self tweakRowTitle:@"按键圆角" control:sw3],
        [self tweakRowTitle:@"按键圆角度" control:f4],

        [self tweakSectionHeader:@"按键光效"],
        [self tweakRowTitle:@"按键光效" control:sw4],
        [self tweakRowTitle:@"按键光效范围" control:f5],

        [self tweakSectionHeader:@"按键动效"],
        [self tweakRowTitle:@"按键动效" control:sw5],
        [self tweakRowTitle:@"按键动效范围" control:f6],

        [self tweakSectionHeader:@"特别功能"],
        [self tweakRowTitle:@"适配KeyPrimeX" control:swKeyPrimeX],
    ];
    for (UIView *v in sections) [root addArrangedSubview:v];

    UILabel *tip = [self labelWithText:@"色值支持 #RRGGBB / #RRGGBBAA（8 位透明度太低会自动按不透明色处理）；候选字可填多个颜色用逗号分隔；光效/动效范围按 1.0 为原始效果倍率缩放。改完点「完成」，回到键盘立即生效。"
                                  font:[UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular]
                                 color:[UIColor tertiaryLabelColor]];
    tip.textAlignment = NSTextAlignmentCenter;
    tip.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *tipWrap = [[UIView alloc] init];
    tipWrap.translatesAutoresizingMaskIntoConstraints = NO;
    [tipWrap addSubview:tip];
    [NSLayoutConstraint activateConstraints:@[
        [tipWrap.heightAnchor constraintEqualToConstant:52],
        [tip.topAnchor constraintEqualToAnchor:tipWrap.topAnchor constant:14],
        [tip.leadingAnchor constraintEqualToAnchor:tipWrap.leadingAnchor constant:8],
        [tip.trailingAnchor constraintEqualToAnchor:tipWrap.trailingAnchor constant:-8],
    ]];
    [root addArrangedSubview:tipWrap];

    return root;
}

- (void)tweakSwitchChanged:(UISwitch *)sender {
    LDDThemeManager *m = [LDDThemeManager shared];
    switch (sender.tag) {
        case 1: m.candidateColorEnabled = sender.isOn; break;
        case 2: m.keyBorderEnabled = sender.isOn; break;
        case 3: m.keyRadiusEnabled = sender.isOn; break;
        case 4: m.keyGlowEnabled = sender.isOn; break;
        case 5: m.keyAnimEnabled = sender.isOn; break;
        case 8: m.adaptKeyPrimeX = sender.isOn; break;
        default: break;
    }
}

- (void)tweakFieldFinished:(UITextField *)field {
    if (![field isKindOfClass:[UITextField class]]) return;
    LDDThemeManager *m = [LDDThemeManager shared];
    NSString *raw = [field.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
    switch (field.tag) {
        case 31:
            if (raw.length) m.candidateColorHex = raw;
            else field.text = m.candidateColorHex;
            break;
        case 32:
            if (raw.length) m.keyBorderColorHex = raw;
            else field.text = m.keyBorderColorHex;
            break;
        case 33: {
            if (raw.length == 0) { field.text = [NSString stringWithFormat:@"%.1f", m.keyBorderWidth]; break; }
            m.keyBorderWidth = [raw doubleValue];
            field.text = [NSString stringWithFormat:@"%.1f", m.keyBorderWidth];
            break;
        }
        case 34: {
            if (raw.length == 0) { field.text = [NSString stringWithFormat:@"%.0f", m.keyRadius]; break; }
            m.keyRadius = [raw doubleValue];
            field.text = [NSString stringWithFormat:@"%.0f", m.keyRadius];
            break;
        }
        case 35: {
            if (raw.length == 0) { field.text = [NSString stringWithFormat:@"%.1f", m.keyGlowRange]; break; }
            m.keyGlowRange = [raw doubleValue];
            field.text = [NSString stringWithFormat:@"%.1f", m.keyGlowRange];
            break;
        }
        case 36: {
            if (raw.length == 0) { field.text = [NSString stringWithFormat:@"%.1f", m.keyAnimStrength]; break; }
            m.keyAnimStrength = [raw doubleValue];
            field.text = [NSString stringWithFormat:@"%.1f", m.keyAnimStrength];
            break;
        }
        default: break;
    }
}

#pragma mark - 二级页面入口

- (UIView *)entryCardWithTitle:(NSString *)titleText
                           desc:(NSString *)descText
                           icon:(NSString *)iconName
                         action:(SEL)action {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    btn.backgroundColor = [UIColor secondarySystemBackgroundColor];
    btn.layer.cornerRadius = 16;
    if (@available(iOS 13.0, *)) btn.layer.cornerCurve = kCACornerCurveContinuous;

    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:iconName]];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.tintColor = [UIColor systemBlueColor];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    [btn addSubview:icon];

    UILabel *title = [self labelWithText:titleText
                                    font:[UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold]
                                   color:[UIColor labelColor]];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [btn addSubview:title];

    UILabel *desc = [self labelWithText:descText
                                   font:[UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular]
                                  color:[UIColor secondaryLabelColor]];
    desc.translatesAutoresizingMaskIntoConstraints = NO;
    desc.adjustsFontSizeToFitWidth = YES;
    desc.minimumScaleFactor = 0.8;
    [btn addSubview:desc];

    UIImageView *chevron = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
    chevron.translatesAutoresizingMaskIntoConstraints = NO;
    chevron.tintColor = [UIColor tertiaryLabelColor];
    chevron.contentMode = UIViewContentModeScaleAspectFit;
    [btn addSubview:chevron];

    [NSLayoutConstraint activateConstraints:@[
        [btn.heightAnchor constraintEqualToConstant:66],
        [icon.leadingAnchor constraintEqualToAnchor:btn.leadingAnchor constant:18],
        [icon.centerYAnchor constraintEqualToAnchor:btn.centerYAnchor],
        [icon.widthAnchor constraintEqualToConstant:22],
        [icon.heightAnchor constraintEqualToConstant:22],

        [title.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:12],
        [title.topAnchor constraintEqualToAnchor:btn.topAnchor constant:15],
        [title.trailingAnchor constraintLessThanOrEqualToAnchor:chevron.leadingAnchor constant:-8],

        [desc.leadingAnchor constraintEqualToAnchor:title.leadingAnchor],
        [desc.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:3],
        [desc.trailingAnchor constraintLessThanOrEqualToAnchor:chevron.leadingAnchor constant:-8],

        [chevron.trailingAnchor constraintEqualToAnchor:btn.trailingAnchor constant:-16],
        [chevron.centerYAnchor constraintEqualToAnchor:btn.centerYAnchor],
        [chevron.widthAnchor constraintEqualToConstant:12],
        [chevron.heightAnchor constraintEqualToConstant:16],
    ]];

    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (UIView *)buildToolsEntryCard {
    return [self entryCardWithTitle:@"更多功能"
                               desc:@"导入素材 · 抓取皮肤 · 表情包 · 词库 · 运行诊断"
                               icon:@"square.grid.2x2"
                             action:@selector(openToolsTapped)];
}

- (UIView *)buildMysteryEntryCard {
    return [self entryCardWithTitle:@"神秘功能"
                               desc:@"候选字颜色 · 边框 · 圆角 · 光效 · 动效"
                               icon:@"sparkles"
                             action:@selector(openMysteryTapped)];
}

- (void)openToolsTapped {
    [self pushToolsPageWithTitle:@"更多功能" views:[self.toolViews copy]];
}

- (void)openMysteryTapped {
    [self pushToolsPageWithTitle:@"神秘功能" views:[self.mysteryViews copy]];
}

- (void)pushToolsPageWithTitle:(NSString *)title views:(NSArray<UIView *> *)views {
    LDDToolsController *vc = [[LDDToolsController alloc] init];
    vc.views = views;
    vc.pageTitle = title;
    if (self.navigationController) {
        [self.navigationController pushViewController:vc animated:YES];
    } else {
        // 兜底：个别宿主没给导航控制器，就自己包一层
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        [self presentViewController:nav animated:YES completion:nil];
    }
}

- (void)buildInterface {
    // 导入 / 抓取 / 表情包 / 词库 / 诊断 全部收进二级页面，这里先收集
    NSMutableArray<UIView *> *toolViews = [NSMutableArray array];
    self.toolViews = toolViews;
    // 5 组按键调节单独放进「神秘功能」二级页面
    self.mysteryViews = @[[self buildKeyTweakCard]];
    self.scrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.scrollView.alwaysBounceVertical = YES;
    // 让横向手势优先给「抓取记录」行做左滑删除，纵向留给滚动
    self.scrollView.directionalLockEnabled = YES;
    self.scrollView.contentInset = UIEdgeInsetsMake(8, 0, 36, 0);
    [self.view addSubview:self.scrollView];

    [NSLayoutConstraint activateConstraints:@[
        [self.scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [self.scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [self.scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 18;
    [self.scrollView addSubview:stack];
    // 内容必须挂在 contentLayoutGuide 上，否则 stack 会被拉到和 scrollView 一样高，
    // contentSize 恒等于 bounds —— 面板永远滚不动，底部的「导入 / 抓取 / 皮肤格式」
    // 几张卡就停在屏幕外，用户根本看不到（1.0.19/1.0.20 的面板就栽在这）。
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.topAnchor constant:18],
        [stack.leadingAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.trailingAnchor constant:-20],
        [stack.bottomAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.bottomAnchor constant:-24],
        [stack.widthAnchor constraintEqualToAnchor:self.scrollView.frameLayoutGuide.widthAnchor constant:-40],
    ]];

    // ── 头部
    UIView *header = [[UIView alloc] init];
    UIStackView *headerStack = [[UIStackView alloc] init];
    headerStack.translatesAutoresizingMaskIntoConstraints = NO;
    headerStack.axis = UILayoutConstraintAxisVertical;
    headerStack.spacing = 6;
    [header addSubview:headerStack];
    [NSLayoutConstraint activateConstraints:@[
        [headerStack.topAnchor constraintEqualToAnchor:header.topAnchor constant:6],
        [headerStack.leadingAnchor constraintEqualToAnchor:header.leadingAnchor],
        [headerStack.trailingAnchor constraintEqualToAnchor:header.trailingAnchor],
        [headerStack.bottomAnchor constraintEqualToAnchor:header.bottomAnchor],
    ]];

    UILabel *title = [self labelWithText:@"低调键盘" font:[UIFont systemFontOfSize:30 weight:UIFontWeightBold] color:[UIColor labelColor]];
    UILabel *subtitle = [self labelWithText:@"LOW KEY KEYBOARD" font:[UIFont systemFontOfSize:11 weight:UIFontWeightMedium] color:[UIColor tertiaryLabelColor]];
    subtitle.attributedText = [[NSAttributedString alloc] initWithString:@"LOW KEY KEYBOARD"
        attributes:@{NSFontAttributeName:[UIFont systemFontOfSize:11 weight:UIFontWeightSemibold],
                     NSForegroundColorAttributeName:[UIColor tertiaryLabelColor],
                     NSKernAttributeName:@2.4}];
    UILabel *author = [self labelWithText:@"作者 · 低调    适配 iOS 16.0 – 17.x" font:[UIFont systemFontOfSize:12.5 weight:UIFontWeightRegular] color:[UIColor secondaryLabelColor]];
    [headerStack addArrangedSubview:title];
    [headerStack addArrangedSubview:subtitle];
    [headerStack addArrangedSubview:author];
    [headerStack setCustomSpacing:2 afterView:title];
    [headerStack setCustomSpacing:10 afterView:subtitle];
    [stack addArrangedSubview:header];

    // ── 总开关卡片
    UIView *switchCard = [[UIView alloc] init];
    switchCard.backgroundColor = [UIColor secondarySystemBackgroundColor];
    switchCard.layer.cornerRadius = 16;
    if (@available(iOS 13.0, *)) switchCard.layer.cornerCurve = kCACornerCurveContinuous;

    UILabel *switchTitle = [self labelWithText:@"启用键盘皮肤" font:[UIFont systemFontOfSize:16 weight:UIFontWeightSemibold] color:[UIColor labelColor]];
    switchTitle.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *switchDesc = [self labelWithText:@"关闭后立即恢复系统原生键盘外观" font:[UIFont systemFontOfSize:12 weight:UIFontWeightRegular] color:[UIColor secondaryLabelColor]];
    switchDesc.translatesAutoresizingMaskIntoConstraints = NO;
    switchDesc.numberOfLines = 1;
    switchDesc.adjustsFontSizeToFitWidth = YES;
    switchDesc.minimumScaleFactor = 0.85;

    self.masterSwitch = [[UISwitch alloc] init];
    self.masterSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    self.masterSwitch.onTintColor = [UIColor systemBlueColor];
    [self.masterSwitch addTarget:self action:@selector(masterSwitchChanged:) forControlEvents:UIControlEventValueChanged];

    [switchCard addSubview:switchTitle];
    [switchCard addSubview:switchDesc];
    [switchCard addSubview:self.masterSwitch];
    [NSLayoutConstraint activateConstraints:@[
        [switchTitle.leadingAnchor constraintEqualToAnchor:switchCard.leadingAnchor constant:16],
        [switchTitle.topAnchor constraintEqualToAnchor:switchCard.topAnchor constant:15],
        [switchTitle.trailingAnchor constraintLessThanOrEqualToAnchor:self.masterSwitch.leadingAnchor constant:-10],

        [switchDesc.leadingAnchor constraintEqualToAnchor:switchTitle.leadingAnchor],
        [switchDesc.topAnchor constraintEqualToAnchor:switchTitle.bottomAnchor constant:4],
        [switchDesc.trailingAnchor constraintLessThanOrEqualToAnchor:self.masterSwitch.leadingAnchor constant:-10],
        [switchDesc.bottomAnchor constraintEqualToAnchor:switchCard.bottomAnchor constant:-15],

        [self.masterSwitch.trailingAnchor constraintEqualToAnchor:switchCard.trailingAnchor constant:-16],
        [self.masterSwitch.centerYAnchor constraintEqualToAnchor:switchCard.centerYAnchor],
    ]];
    [stack addArrangedSubview:switchCard];

    // ── 皮肤标题行
    UIView *sectionHeader = [[UIView alloc] init];
    UILabel *sectionTitle = [self labelWithText:@"皮肤" font:[UIFont systemFontOfSize:19 weight:UIFontWeightBold] color:[UIColor labelColor]];
    sectionTitle.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusLabel = [self labelWithText:@"" font:[UIFont systemFontOfSize:12 weight:UIFontWeightRegular] color:[UIColor secondaryLabelColor]];
    self.statusLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.statusLabel.textAlignment = NSTextAlignmentRight;
    [sectionHeader addSubview:sectionTitle];
    [sectionHeader addSubview:self.statusLabel];
    [NSLayoutConstraint activateConstraints:@[
        [sectionTitle.leadingAnchor constraintEqualToAnchor:sectionHeader.leadingAnchor constant:2],
        [sectionTitle.topAnchor constraintEqualToAnchor:sectionHeader.topAnchor],
        [sectionTitle.bottomAnchor constraintEqualToAnchor:sectionHeader.bottomAnchor],
        [self.statusLabel.trailingAnchor constraintEqualToAnchor:sectionHeader.trailingAnchor constant:-2],
        [self.statusLabel.centerYAnchor constraintEqualToAnchor:sectionTitle.centerYAnchor],
        [self.statusLabel.leadingAnchor constraintGreaterThanOrEqualToAnchor:sectionTitle.trailingAnchor constant:8],
    ]];
    [stack addArrangedSubview:sectionHeader];

    // ── 皮肤列表容器
    self.skinContainer = [[UIView alloc] init];
    UIStackView *skinStack = [[UIStackView alloc] init];
    skinStack.translatesAutoresizingMaskIntoConstraints = NO;
    skinStack.axis = UILayoutConstraintAxisVertical;
    skinStack.spacing = 10;
    skinStack.tag = 9001;
    [self.skinContainer addSubview:skinStack];
    [NSLayoutConstraint activateConstraints:@[
        [skinStack.topAnchor constraintEqualToAnchor:self.skinContainer.topAnchor],
        [skinStack.leadingAnchor constraintEqualToAnchor:self.skinContainer.leadingAnchor],
        [skinStack.trailingAnchor constraintEqualToAnchor:self.skinContainer.trailingAnchor],
        [skinStack.bottomAnchor constraintEqualToAnchor:self.skinContainer.bottomAnchor],
    ]];
    [stack addArrangedSubview:self.skinContainer];

    // ── 导入按钮
    UIButton *importButton = [UIButton buttonWithType:UIButtonTypeSystem];
    importButton.translatesAutoresizingMaskIntoConstraints = NO;
    importButton.backgroundColor = [UIColor secondarySystemBackgroundColor];
    importButton.layer.cornerRadius = 16;
    if (@available(iOS 13.0, *)) importButton.layer.cornerCurve = kCACornerCurveContinuous;
    importButton.layer.borderWidth = 1;
    importButton.layer.borderColor = [[UIColor systemBlueColor] colorWithAlphaComponent:0.25].CGColor;

    UIImageView *plus = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"square.and.arrow.down"]];
    plus.translatesAutoresizingMaskIntoConstraints = NO;
    plus.tintColor = [UIColor systemBlueColor];
    plus.contentMode = UIViewContentModeScaleAspectFit;
    [importButton addSubview:plus];

    UILabel *importTitle = [self labelWithText:@"导入素材" font:[UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold] color:[UIColor labelColor]];
    importTitle.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *importDesc = [self labelWithText:@"支持系统原生键盘皮肤包（ZIP）" font:[UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular] color:[UIColor secondaryLabelColor]];
    importDesc.translatesAutoresizingMaskIntoConstraints = NO;
    importDesc.adjustsFontSizeToFitWidth = YES;
    importDesc.minimumScaleFactor = 0.8;
    [importButton addSubview:importTitle];
    [importButton addSubview:importDesc];

    [NSLayoutConstraint activateConstraints:@[
        [importButton.heightAnchor constraintEqualToConstant:66],
        [plus.leadingAnchor constraintEqualToAnchor:importButton.leadingAnchor constant:18],
        [plus.centerYAnchor constraintEqualToAnchor:importButton.centerYAnchor],
        [plus.widthAnchor constraintEqualToConstant:22],
        [plus.heightAnchor constraintEqualToConstant:22],

        [importTitle.leadingAnchor constraintEqualToAnchor:plus.trailingAnchor constant:12],
        [importTitle.topAnchor constraintEqualToAnchor:importButton.topAnchor constant:15],
        [importTitle.trailingAnchor constraintEqualToAnchor:importButton.trailingAnchor constant:-16],

        [importDesc.leadingAnchor constraintEqualToAnchor:importTitle.leadingAnchor],
        [importDesc.topAnchor constraintEqualToAnchor:importTitle.bottomAnchor constant:3],
        [importDesc.trailingAnchor constraintEqualToAnchor:importButton.trailingAnchor constant:-16],
    ]];
    [importButton addTarget:self action:@selector(importTapped) forControlEvents:UIControlEventTouchUpInside];
    [toolViews addObject:importButton];

    // ── 二级页面入口：首页只留皮肤选择
    [stack addArrangedSubview:[self buildToolsEntryCard]];
    [stack addArrangedSubview:[self buildMysteryEntryCard]];

    // ── 抓取皮肤格式：把当前皮肤导出成一份可直接改的标准皮肤包
    UIButton *exportButton = [UIButton buttonWithType:UIButtonTypeSystem];
    exportButton.translatesAutoresizingMaskIntoConstraints = NO;
    exportButton.backgroundColor = [UIColor secondarySystemBackgroundColor];
    exportButton.layer.cornerRadius = 16;
    if (@available(iOS 13.0, *)) exportButton.layer.cornerCurve = kCACornerCurveContinuous;
    exportButton.layer.borderWidth = 1;
    exportButton.layer.borderColor = [[UIColor systemBlueColor] colorWithAlphaComponent:0.25].CGColor;

    UIImageView *exportIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"doc.badge.arrow.up"]];
    exportIcon.translatesAutoresizingMaskIntoConstraints = NO;
    exportIcon.tintColor = [UIColor systemBlueColor];
    exportIcon.contentMode = UIViewContentModeScaleAspectFit;
    [exportButton addSubview:exportIcon];

    UILabel *exportTitle = [self labelWithText:@"抓取皮肤格式"
                                          font:[UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold]
                                         color:[UIColor labelColor]];
    exportTitle.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *exportDesc = [self labelWithText:@"导出 skin.json + 图片，照着换图就能做皮肤"
                                         font:[UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular]
                                        color:[UIColor secondaryLabelColor]];
    exportDesc.translatesAutoresizingMaskIntoConstraints = NO;
    exportDesc.adjustsFontSizeToFitWidth = YES;
    exportDesc.minimumScaleFactor = 0.8;
    [exportButton addSubview:exportTitle];
    [exportButton addSubview:exportDesc];

    [NSLayoutConstraint activateConstraints:@[
        [exportButton.heightAnchor constraintEqualToConstant:66],
        [exportIcon.leadingAnchor constraintEqualToAnchor:exportButton.leadingAnchor constant:18],
        [exportIcon.centerYAnchor constraintEqualToAnchor:exportButton.centerYAnchor],
        [exportIcon.widthAnchor constraintEqualToConstant:22],
        [exportIcon.heightAnchor constraintEqualToConstant:22],

        [exportTitle.leadingAnchor constraintEqualToAnchor:exportIcon.trailingAnchor constant:12],
        [exportTitle.topAnchor constraintEqualToAnchor:exportButton.topAnchor constant:15],
        [exportTitle.trailingAnchor constraintEqualToAnchor:exportButton.trailingAnchor constant:-16],

        [exportDesc.leadingAnchor constraintEqualToAnchor:exportTitle.leadingAnchor],
        [exportDesc.topAnchor constraintEqualToAnchor:exportTitle.bottomAnchor constant:3],
        [exportDesc.trailingAnchor constraintEqualToAnchor:exportButton.trailingAnchor constant:-16],
    ]];
    [exportButton addTarget:self action:@selector(exportFormatTapped) forControlEvents:UIControlEventTouchUpInside];
    [toolViews addObject:exportButton];

    // ── 抓取系统键盘皮肤：一个总开关 + 一个「抓当前键盘」按钮 + 历史记录
    UIView *captureCard = [[UIView alloc] init];
    captureCard.translatesAutoresizingMaskIntoConstraints = NO;
    captureCard.backgroundColor = [UIColor secondarySystemBackgroundColor];
    captureCard.layer.cornerRadius = 16;
    if (@available(iOS 13.0, *)) captureCard.layer.cornerCurve = kCACornerCurveContinuous;

    UIView *capTitleRow = [[UIView alloc] init];
    capTitleRow.translatesAutoresizingMaskIntoConstraints = NO;

    UIImageView *capIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"square.grid.3x3.square"]];
    capIcon.translatesAutoresizingMaskIntoConstraints = NO;
    capIcon.tintColor = [UIColor systemGreenColor];
    capIcon.contentMode = UIViewContentModeScaleAspectFit;
    [capTitleRow addSubview:capIcon];

    UILabel *capTitle = [self labelWithText:@"抓取系统键盘皮肤"
                                       font:[UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold]
                                      color:[UIColor labelColor]];
    capTitle.translatesAutoresizingMaskIntoConstraints = NO;
    [capTitleRow addSubview:capTitle];

    self.captureSwitch = [[UISwitch alloc] init];
    self.captureSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    self.captureSwitch.onTintColor = [UIColor systemGreenColor];
    self.captureSwitch.transform = CGAffineTransformMakeScale(0.88, 0.88);
    [self.captureSwitch addTarget:self action:@selector(captureSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    [capTitleRow addSubview:self.captureSwitch];

    [NSLayoutConstraint activateConstraints:@[
        [capIcon.leadingAnchor constraintEqualToAnchor:capTitleRow.leadingAnchor],
        [capIcon.centerYAnchor constraintEqualToAnchor:capTitleRow.centerYAnchor],
        [capIcon.widthAnchor constraintEqualToConstant:20],
        [capIcon.heightAnchor constraintEqualToConstant:20],
        [capTitle.leadingAnchor constraintEqualToAnchor:capIcon.trailingAnchor constant:10],
        [capTitle.topAnchor constraintEqualToAnchor:capTitleRow.topAnchor],
        [capTitle.bottomAnchor constraintEqualToAnchor:capTitleRow.bottomAnchor],
        [capTitle.trailingAnchor constraintLessThanOrEqualToAnchor:self.captureSwitch.leadingAnchor constant:-8],
        [self.captureSwitch.trailingAnchor constraintEqualToAnchor:capTitleRow.trailingAnchor],
        [self.captureSwitch.centerYAnchor constraintEqualToAnchor:capTitleRow.centerYAnchor],
        [capTitleRow.heightAnchor constraintGreaterThanOrEqualToConstant:32],
    ]];

    UILabel *capDesc = [self labelWithText:@""
                                      font:[UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular]
                                     color:[UIColor secondaryLabelColor]];
    capDesc.numberOfLines = 3;
    self.captureStatusLabel = capDesc;

    self.captureActionButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.captureActionButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.captureActionButton.backgroundColor = [UIColor tertiarySystemBackgroundColor];
    self.captureActionButton.layer.cornerRadius = 10;
    [self.captureActionButton setTitle:@"  抓取当前键盘" forState:UIControlStateNormal];
    [self.captureActionButton setImage:[UIImage systemImageNamed:@"camera.viewfinder"] forState:UIControlStateNormal];
    self.captureActionButton.tintColor = [UIColor systemGreenColor];
    self.captureActionButton.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [self.captureActionButton addTarget:self action:@selector(captureSystemKeysTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.captureActionButton.heightAnchor constraintEqualToConstant:42].active = YES;

    UILabel *listTitle = [self labelWithText:@"抓取记录"
                                        font:[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold]
                                       color:[UIColor secondaryLabelColor]];

    self.captureListStack = [[UIStackView alloc] init];
    self.captureListStack.axis = UILayoutConstraintAxisVertical;
    self.captureListStack.spacing = 6;

    self.captureEmptyLabel = [self labelWithText:@"还没有记录。打开开关后，系统键盘一出现就自动抓取，生成一条带时间的 ZIP；微信 / 搜狗这类第三方输入法没有系统键位，抓不到（表情包不受影响，见下方）。记录点一下分享，左滑删除。"
                                            font:[UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular]
                                           color:[UIColor tertiaryLabelColor]];
    self.captureEmptyLabel.numberOfLines = 3;

    UIStackView *capStack = [[UIStackView alloc] initWithArrangedSubviews:
        @[capTitleRow, capDesc, self.captureActionButton, listTitle, self.captureListStack, self.captureEmptyLabel]];
    capStack.translatesAutoresizingMaskIntoConstraints = NO;
    capStack.axis = UILayoutConstraintAxisVertical;
    capStack.spacing = 10;
    [capStack setCustomSpacing:4 afterView:capTitleRow];
    [capStack setCustomSpacing:6 afterView:capDesc];
    [capStack setCustomSpacing:14 afterView:self.captureActionButton];
    [captureCard addSubview:capStack];

    [NSLayoutConstraint activateConstraints:@[
        [capStack.topAnchor constraintEqualToAnchor:captureCard.topAnchor constant:14],
        [capStack.leadingAnchor constraintEqualToAnchor:captureCard.leadingAnchor constant:16],
        [capStack.trailingAnchor constraintEqualToAnchor:captureCard.trailingAnchor constant:-16],
        [capStack.bottomAnchor constraintEqualToAnchor:captureCard.bottomAnchor constant:-14],
    ]];
    [toolViews addObject:captureCard];

    // ── 抓取系统表情包：独立开关 + 一个「生成整套」按钮（1.0.44）
    //    表情直接从系统 emoji 字体渲染，不看键盘视图，所以微信 / 搜狗这类
    //    第三方输入法上也能抓 —— 和上面「抓取系统键盘皮肤」是两件事。
    UIView *emojiCard = [[UIView alloc] init];
    emojiCard.translatesAutoresizingMaskIntoConstraints = NO;
    emojiCard.backgroundColor = [UIColor secondarySystemBackgroundColor];
    emojiCard.layer.cornerRadius = 16;
    if (@available(iOS 13.0, *)) emojiCard.layer.cornerCurve = kCACornerCurveContinuous;

    UIView *emojiTitleRow = [[UIView alloc] init];
    emojiTitleRow.translatesAutoresizingMaskIntoConstraints = NO;

    UIImageView *emojiIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"face.smiling"]];
    emojiIcon.translatesAutoresizingMaskIntoConstraints = NO;
    emojiIcon.tintColor = [UIColor systemOrangeColor];
    emojiIcon.contentMode = UIViewContentModeScaleAspectFit;
    [emojiTitleRow addSubview:emojiIcon];

    UILabel *emojiTitle = [self labelWithText:@"抓取系统表情包"
                                        font:[UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold]
                                       color:[UIColor labelColor]];
    emojiTitle.translatesAutoresizingMaskIntoConstraints = NO;
    [emojiTitleRow addSubview:emojiTitle];

    self.emojiSwitch = [[UISwitch alloc] init];
    self.emojiSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    self.emojiSwitch.onTintColor = [UIColor systemOrangeColor];
    self.emojiSwitch.transform = CGAffineTransformMakeScale(0.88, 0.88);
    [self.emojiSwitch addTarget:self action:@selector(emojiSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    [emojiTitleRow addSubview:self.emojiSwitch];

    [NSLayoutConstraint activateConstraints:@[
        [emojiIcon.leadingAnchor constraintEqualToAnchor:emojiTitleRow.leadingAnchor],
        [emojiIcon.centerYAnchor constraintEqualToAnchor:emojiTitleRow.centerYAnchor],
        [emojiIcon.widthAnchor constraintEqualToConstant:20],
        [emojiIcon.heightAnchor constraintEqualToConstant:20],
        [emojiTitle.leadingAnchor constraintEqualToAnchor:emojiIcon.trailingAnchor constant:10],
        [emojiTitle.topAnchor constraintEqualToAnchor:emojiTitleRow.topAnchor],
        [emojiTitle.bottomAnchor constraintEqualToAnchor:emojiTitleRow.bottomAnchor],
        [emojiTitle.trailingAnchor constraintLessThanOrEqualToAnchor:self.emojiSwitch.leadingAnchor constant:-8],
        [self.emojiSwitch.trailingAnchor constraintEqualToAnchor:emojiTitleRow.trailingAnchor],
        [self.emojiSwitch.centerYAnchor constraintEqualToAnchor:emojiTitleRow.centerYAnchor],
        [emojiTitleRow.heightAnchor constraintGreaterThanOrEqualToConstant:32],
    ]];

    self.emojiStatusLabel = [self labelWithText:@"打开开关就直接开始生成整套表情（iPhone 约 1400 个，十秒到一分钟，取决于机型）：透明背景、按码点命名，和当前输入法无关，微信 / 搜狗键盘上也能用。生成过之后可以点下面按钮重做。"
                                          font:[UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular]
                                         color:[UIColor secondaryLabelColor]];
    self.emojiStatusLabel.numberOfLines = 4;

    self.emojiButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.emojiButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.emojiButton.backgroundColor = [UIColor tertiarySystemBackgroundColor];
    self.emojiButton.layer.cornerRadius = 10;
    [self.emojiButton setTitle:@"  生成整套表情" forState:UIControlStateNormal];
    [self.emojiButton setImage:[UIImage systemImageNamed:@"square.and.arrow.down"] forState:UIControlStateNormal];
    self.emojiButton.tintColor = [UIColor systemOrangeColor];
    self.emojiButton.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [self.emojiButton addTarget:self action:@selector(generateEmojiPackTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.emojiButton.heightAnchor constraintEqualToConstant:42].active = YES;

    UIStackView *emojiStack = [[UIStackView alloc] initWithArrangedSubviews:
        @[emojiTitleRow, self.emojiStatusLabel, self.emojiButton]];
    emojiStack.translatesAutoresizingMaskIntoConstraints = NO;
    emojiStack.axis = UILayoutConstraintAxisVertical;
    emojiStack.spacing = 10;
    [emojiStack setCustomSpacing:4 afterView:emojiTitleRow];
    [emojiStack setCustomSpacing:8 afterView:self.emojiStatusLabel];
    [emojiCard addSubview:emojiStack];

    [NSLayoutConstraint activateConstraints:@[
        [emojiStack.topAnchor constraintEqualToAnchor:emojiCard.topAnchor constant:14],
        [emojiStack.leadingAnchor constraintEqualToAnchor:emojiCard.leadingAnchor constant:16],
        [emojiStack.trailingAnchor constraintEqualToAnchor:emojiCard.trailingAnchor constant:-16],
        [emojiStack.bottomAnchor constraintEqualToAnchor:emojiCard.bottomAnchor constant:-14],
    ]];
    [toolViews addObject:emojiCard];

    // ── 词库（1.0.52）：开关 + 状态 + 注入/导入/清除
    //    往 iOS 系统用户词典写「拼音 → 词」，让这些词出现在系统候选栏。
    //    不改输入法、不碰输入链路；关掉即把本插件注入的词条移除。
    UIView *lexCard = [[UIView alloc] init];
    lexCard.translatesAutoresizingMaskIntoConstraints = NO;
    lexCard.backgroundColor = [UIColor secondarySystemBackgroundColor];
    lexCard.layer.cornerRadius = 16;
    if (@available(iOS 13.0, *)) lexCard.layer.cornerCurve = kCACornerCurveContinuous;

    UIView *lexTitleRow = [[UIView alloc] init];
    lexTitleRow.translatesAutoresizingMaskIntoConstraints = NO;
    UIImageView *lexIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"book"]];
    lexIcon.translatesAutoresizingMaskIntoConstraints = NO;
    lexIcon.tintColor = [UIColor systemBlueColor];
    lexIcon.contentMode = UIViewContentModeScaleAspectFit;
    [lexTitleRow addSubview:lexIcon];
    UILabel *lexTitle = [self labelWithText:@"词库"
                                       font:[UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold]
                                      color:[UIColor labelColor]];
    lexTitle.translatesAutoresizingMaskIntoConstraints = NO;
    [lexTitleRow addSubview:lexTitle];
    self.lexiconSwitch = [[UISwitch alloc] init];
    self.lexiconSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    self.lexiconSwitch.onTintColor = [UIColor systemBlueColor];
    self.lexiconSwitch.transform = CGAffineTransformMakeScale(0.88, 0.88);
    [self.lexiconSwitch addTarget:self action:@selector(lexiconSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    [lexTitleRow addSubview:self.lexiconSwitch];
    [NSLayoutConstraint activateConstraints:@[
        [lexIcon.leadingAnchor constraintEqualToAnchor:lexTitleRow.leadingAnchor],
        [lexIcon.centerYAnchor constraintEqualToAnchor:lexTitleRow.centerYAnchor],
        [lexIcon.widthAnchor constraintEqualToConstant:20],
        [lexIcon.heightAnchor constraintEqualToConstant:20],
        [lexTitle.leadingAnchor constraintEqualToAnchor:lexIcon.trailingAnchor constant:10],
        [lexTitle.topAnchor constraintEqualToAnchor:lexTitleRow.topAnchor],
        [lexTitle.bottomAnchor constraintEqualToAnchor:lexTitleRow.bottomAnchor],
        [lexTitle.trailingAnchor constraintLessThanOrEqualToAnchor:self.lexiconSwitch.leadingAnchor constant:-8],
        [self.lexiconSwitch.trailingAnchor constraintEqualToAnchor:lexTitleRow.trailingAnchor],
        [self.lexiconSwitch.centerYAnchor constraintEqualToAnchor:lexTitleRow.centerYAnchor],
        [lexTitleRow.heightAnchor constraintGreaterThanOrEqualToConstant:32],
    ]];

    self.lexiconStatusLabel = [self labelWithText:@""
                                             font:[UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular]
                                            color:[UIColor secondaryLabelColor]];
    self.lexiconStatusLabel.numberOfLines = 5;

    self.lexiconInjectButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.lexiconInjectButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.lexiconInjectButton.backgroundColor = [UIColor tertiarySystemBackgroundColor];
    self.lexiconInjectButton.layer.cornerRadius = 10;
    [self.lexiconInjectButton setTitle:@"  注入词库到候选栏" forState:UIControlStateNormal];
    [self.lexiconInjectButton setImage:[UIImage systemImageNamed:@"square.and.arrow.down"] forState:UIControlStateNormal];
    self.lexiconInjectButton.tintColor = [UIColor systemBlueColor];
    self.lexiconInjectButton.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [self.lexiconInjectButton addTarget:self action:@selector(lexiconInjectTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.lexiconInjectButton.heightAnchor constraintEqualToConstant:42].active = YES;

    self.lexiconImportButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.lexiconImportButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.lexiconImportButton.backgroundColor = [UIColor tertiarySystemBackgroundColor];
    self.lexiconImportButton.layer.cornerRadius = 10;
    [self.lexiconImportButton setTitle:@"  导入我的词库 (txt)" forState:UIControlStateNormal];
    [self.lexiconImportButton setImage:[UIImage systemImageNamed:@"folder.badge.plus"] forState:UIControlStateNormal];
    self.lexiconImportButton.tintColor = [UIColor systemBlueColor];
    self.lexiconImportButton.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [self.lexiconImportButton addTarget:self action:@selector(lexiconImportTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.lexiconImportButton.heightAnchor constraintEqualToConstant:42].active = YES;

    UIButton *lexClearButton = [UIButton buttonWithType:UIButtonTypeSystem];
    lexClearButton.translatesAutoresizingMaskIntoConstraints = NO;
    [lexClearButton setTitle:@"清除我导入的词条" forState:UIControlStateNormal];
    lexClearButton.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
    [lexClearButton setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
    [lexClearButton addTarget:self action:@selector(lexiconClearTapped) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *lexStack = [[UIStackView alloc] initWithArrangedSubviews:
        @[lexTitleRow, self.lexiconStatusLabel, self.lexiconInjectButton, self.lexiconImportButton, lexClearButton]];
    lexStack.translatesAutoresizingMaskIntoConstraints = NO;
    lexStack.axis = UILayoutConstraintAxisVertical;
    lexStack.spacing = 10;
    [lexStack setCustomSpacing:4 afterView:lexTitleRow];
    [lexStack setCustomSpacing:6 afterView:self.lexiconStatusLabel];
    [lexCard addSubview:lexStack];
    [NSLayoutConstraint activateConstraints:@[
        [lexStack.topAnchor constraintEqualToAnchor:lexCard.topAnchor constant:14],
        [lexStack.leadingAnchor constraintEqualToAnchor:lexCard.leadingAnchor constant:16],
        [lexStack.trailingAnchor constraintEqualToAnchor:lexCard.trailingAnchor constant:-16],
        [lexStack.bottomAnchor constraintEqualToAnchor:lexCard.bottomAnchor constant:-14],
    ]];
    [toolViews addObject:lexCard];

    // ── 皮肤格式说明（内置，自制皮肤时对照用）
    UIView *formatCard = [[UIView alloc] init];
    formatCard.backgroundColor = [UIColor secondarySystemBackgroundColor];
    formatCard.layer.cornerRadius = 16;
    if (@available(iOS 13.0, *)) formatCard.layer.cornerCurve = kCACornerCurveContinuous;

    UILabel *formatTitle = [self labelWithText:@"皮肤格式"
                                         font:[UIFont systemFontOfSize:14 weight:UIFontWeightSemibold]
                                        color:[UIColor labelColor]];
    formatTitle.translatesAutoresizingMaskIntoConstraints = NO;

    NSString *formatText =
        @"目录：/var/mobile/Library/LowKeyKeyboard/Skins/<皮肤名>/\n"
        @"清单文件必须叫 skin.json（兼容 theme.json / manifest.json / config.json）。\n"
        @"图片名任意，但必须与 backgroundImage 的值完全一致，区分大小写；支持 png / jpg，建议 3x 图。\n\n"
        @"字段：id · name · author · version\n"
        @"appearance：light / dark\n"
        @"keyboard：background · backgroundImage · blur\n"
        @"key / specialKey / returnKey：background · pressed · text · secondaryText · border · shadow · cornerRadius · borderWidth · backgroundImage\n"
        @"keys：逐键贴图，键名 -> 图片。命名与微信输入法一致：q@3x.png / 1@3x.png / 空格@3x.png / 删@3x.png / 换行@3x.png / 大小写@3x.png\n"
        @"font：name · size（0 表示跟随系统）\n"
        @"metrics：keyGap · rowGap · inset\n\n"
        @"颜色写 #RRGGBB 或 #RRGGBBAA，省略的字段自动继承默认值。想照着改，点上方「抓取皮肤格式」导出模板。";

    NSMutableParagraphStyle *fmtStyle = [[NSMutableParagraphStyle alloc] init];
    fmtStyle.lineSpacing = 3.5;
    fmtStyle.paragraphSpacing = 4;
    UILabel *formatBody = [[UILabel alloc] init];
    formatBody.translatesAutoresizingMaskIntoConstraints = NO;
    formatBody.numberOfLines = 0;
    formatBody.attributedText = [[NSAttributedString alloc] initWithString:formatText attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular],
        NSForegroundColorAttributeName: [UIColor secondaryLabelColor],
        NSParagraphStyleAttributeName: fmtStyle,
    }];

    [formatCard addSubview:formatTitle];
    [formatCard addSubview:formatBody];
    [NSLayoutConstraint activateConstraints:@[
        [formatTitle.topAnchor constraintEqualToAnchor:formatCard.topAnchor constant:14],
        [formatTitle.leadingAnchor constraintEqualToAnchor:formatCard.leadingAnchor constant:16],
        [formatTitle.trailingAnchor constraintEqualToAnchor:formatCard.trailingAnchor constant:-16],

        [formatBody.topAnchor constraintEqualToAnchor:formatTitle.bottomAnchor constant:8],
        [formatBody.leadingAnchor constraintEqualToAnchor:formatTitle.leadingAnchor],
        [formatBody.trailingAnchor constraintEqualToAnchor:formatTitle.trailingAnchor],
        [formatBody.bottomAnchor constraintEqualToAnchor:formatCard.bottomAnchor constant:-15],
    ]];
    [toolViews addObject:formatCard];

    // ── 诊断卡片：默认关闭，需要排查时再打开；关闭会清掉上一次的记录
    UIView *diagCard = [[UIView alloc] init];
    diagCard.translatesAutoresizingMaskIntoConstraints = NO;
    diagCard.backgroundColor = [UIColor secondarySystemBackgroundColor];
    diagCard.layer.cornerRadius = 16;
    if (@available(iOS 13.0, *)) diagCard.layer.cornerCurve = kCACornerCurveContinuous;

    UIView *diagTitleRow = [[UIView alloc] init];
    diagTitleRow.translatesAutoresizingMaskIntoConstraints = NO;

    UILabel *diagTitle = [self labelWithText:@"运行诊断"
                                        font:[UIFont systemFontOfSize:14 weight:UIFontWeightSemibold]
                                       color:[UIColor labelColor]];
    diagTitle.translatesAutoresizingMaskIntoConstraints = NO;
    [diagTitleRow addSubview:diagTitle];

    self.diagSwitch = [[UISwitch alloc] init];
    self.diagSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    self.diagSwitch.transform = CGAffineTransformMakeScale(0.82, 0.82);
    [self.diagSwitch addTarget:self action:@selector(diagSwitchChanged:) forControlEvents:UIControlEventValueChanged];
    [diagTitleRow addSubview:self.diagSwitch];

    [NSLayoutConstraint activateConstraints:@[
        [diagTitle.leadingAnchor constraintEqualToAnchor:diagTitleRow.leadingAnchor],
        [diagTitle.topAnchor constraintEqualToAnchor:diagTitleRow.topAnchor],
        [diagTitle.bottomAnchor constraintEqualToAnchor:diagTitleRow.bottomAnchor],
        [diagTitle.trailingAnchor constraintLessThanOrEqualToAnchor:self.diagSwitch.leadingAnchor constant:-8],
        [self.diagSwitch.trailingAnchor constraintEqualToAnchor:diagTitleRow.trailingAnchor],
        [self.diagSwitch.centerYAnchor constraintEqualToAnchor:diagTitleRow.centerYAnchor],
        [diagTitleRow.heightAnchor constraintGreaterThanOrEqualToConstant:30],
    ]];

    UILabel *diagHint = [self labelWithText:@"平时保持关闭。遇到皮肤不生效时再打开，复现一次后回来看这里；关闭会删掉上一次记录。"
                                        font:[UIFont systemFontOfSize:11 weight:UIFontWeightRegular]
                                       color:[UIColor tertiaryLabelColor]];
    diagHint.numberOfLines = 0;

    self.diagStatusLabel = [self labelWithText:@""
                                         font:[UIFont systemFontOfSize:12 weight:UIFontWeightRegular]
                                        color:[UIColor secondaryLabelColor]];
    self.diagStatusLabel.numberOfLines = 0;

    self.diagCopyButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.diagCopyButton setTitle:@"复制完整诊断日志" forState:UIControlStateNormal];
    self.diagCopyButton.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    self.diagCopyButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [self.diagCopyButton addTarget:self action:@selector(copyDiagTapped) forControlEvents:UIControlEventTouchUpInside];
    [self.diagCopyButton.heightAnchor constraintEqualToConstant:28].active = YES;

    UIStackView *diagStack = [[UIStackView alloc] initWithArrangedSubviews:
        @[diagTitleRow, diagHint, self.diagStatusLabel, self.diagCopyButton]];
    diagStack.axis = UILayoutConstraintAxisVertical;
    diagStack.spacing = 8;
    diagStack.translatesAutoresizingMaskIntoConstraints = NO;
    [diagStack setCustomSpacing:2 afterView:diagTitleRow];
    [diagStack setCustomSpacing:10 afterView:diagHint];
    [diagCard addSubview:diagStack];
    [NSLayoutConstraint activateConstraints:@[
        [diagStack.topAnchor constraintEqualToAnchor:diagCard.topAnchor constant:14],
        [diagStack.leadingAnchor constraintEqualToAnchor:diagCard.leadingAnchor constant:16],
        [diagStack.trailingAnchor constraintEqualToAnchor:diagCard.trailingAnchor constant:-16],
        [diagStack.bottomAnchor constraintEqualToAnchor:diagCard.bottomAnchor constant:-14],
    ]];
    [toolViews addObject:diagCard];

    // ── 底部说明
    UILabel *footer = [self labelWithText:@"皮肤仅重绘键盘外观，不读取任何输入内容。\n导入的素材保存在 /var/mobile/Library/LowKeyKeyboard"
                                    font:[UIFont systemFontOfSize:11 weight:UIFontWeightRegular]
                                   color:[UIColor tertiaryLabelColor]];
    footer.textAlignment = NSTextAlignmentCenter;
    [stack addArrangedSubview:footer];
}

#pragma mark - 数据刷新

- (void)reloadUI {
    LDDThemeManager *manager = [LDDThemeManager shared];
    [manager reloadThemes];

    self.masterSwitch.on = manager.enabled;

    UIStackView *skinStack = [self.skinContainer viewWithTag:9001];
    for (UIView *v in [skinStack.arrangedSubviews copy]) {
        [skinStack removeArrangedSubview:v];
        [v removeFromSuperview];
    }
    self.themeCells = [NSMutableArray array];

    LDDTheme *current = manager.currentTheme;
    for (LDDTheme *theme in manager.themes) {
        LDDThemeCell *cell = [[LDDThemeCell alloc] initWithFrame:CGRectZero];
        cell.translatesAutoresizingMaskIntoConstraints = NO;
        [cell configureWithTheme:theme selected:[theme.identifier isEqualToString:current.identifier]];
        [cell.heightAnchor constraintEqualToConstant:84].active = YES;
        [cell addTarget:self action:@selector(themeCellTapped:) forControlEvents:UIControlEventTouchUpInside];

        UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(themeCellLongPressed:)];
        [cell addGestureRecognizer:longPress];

        [skinStack addArrangedSubview:cell];
        [self.themeCells addObject:cell];
    }

    self.statusLabel.text = [NSString stringWithFormat:@"%lu 套 · 当前 %@", (unsigned long)manager.themes.count, current.name ?: @"—"];
    self.statusLabel.alpha = manager.enabled ? 1.0 : 0.45;
    self.skinContainer.alpha = manager.enabled ? 1.0 : 0.45;
    self.skinContainer.userInteractionEnabled = manager.enabled ? YES : NO;

    if (self.captureStatusLabel) self.captureStatusLabel.text = [self captureStatusText];

    // 自动抓取开关（默认关）：打开后键盘一出现就自动抓
    if (self.captureSwitch) self.captureSwitch.on = manager.captureEnabled;
    // 手动按钮始终可用：不打开自动抓取也能「就抓这一次」
    if (self.captureActionButton) {
        self.captureActionButton.enabled = YES;
        self.captureActionButton.alpha = 1.0;
    }
    [self reloadCaptureRows];

    // 表情包开关（默认关）：与抓键盘完全独立
    if (self.emojiSwitch) self.emojiSwitch.on = manager.emojiPackEnabled;

    // 词库（1.0.52）
    if (self.lexiconSwitch) self.lexiconSwitch.on = [LDDLexiconManager shared].enabled;
    [self refreshLexiconStatus];

    // 诊断开关（默认关）
    if (self.diagSwitch) self.diagSwitch.on = manager.diagnosticsEnabled;
    if (self.diagStatusLabel) self.diagStatusLabel.text = [self lddDiagnosticSummary];
    if (self.diagCopyButton) {
        self.diagCopyButton.enabled = manager.diagnosticsEnabled;
        self.diagCopyButton.alpha = manager.diagnosticsEnabled ? 1.0 : 0.4;
    }
}

/// 重建「抓取记录」列表：点一条分享，左滑（或长按）删除
- (void)reloadCaptureRows {
    if (!self.captureListStack) return;
    for (UIView *v in [self.captureListStack.arrangedSubviews copy]) {
        [self.captureListStack removeArrangedSubview:v];
        [v removeFromSuperview];
    }
    NSArray<NSDictionary *> *items = [[LDDThemeManager shared] systemKeyCaptures];
    for (NSDictionary *info in items) {
        LDDCaptureRow *row = [[LDDCaptureRow alloc] initWithFrame:CGRectZero];
        row.translatesAutoresizingMaskIntoConstraints = NO;
        [row configureWithInfo:info];
        [row.heightAnchor constraintEqualToConstant:58].active = YES;

        __weak typeof(self) weakSelf = self;
        row.onShare = ^(NSDictionary *item) {
            NSString *zip = item[@"zip"];
            if ([zip isKindOfClass:[NSString class]] && zip.length) {
                [weakSelf shareCaptureZip:zip];
            }
        };
        row.onDelete = ^(NSDictionary *item) {
            [weakSelf confirmDeleteCapture:item];
        };
        [self.captureListStack addArrangedSubview:row];
    }
    self.captureEmptyLabel.hidden = items.count > 0;
}

- (void)confirmDeleteCapture:(NSDictionary *)info {
    NSString *zip = info[@"zip"];
    if (![zip isKindOfClass:[NSString class]] || zip.length == 0) return;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"删除这条抓取记录？"
                                                               message:@"对应的 zip 文件也会一起删掉。"
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [[LDDThemeManager shared] deleteSystemKeyCaptureAtZip:zip];
        [self reloadCaptureRows];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - 诊断

- (NSArray<NSString *> *)lddDiagPaths {
    return @[@"/var/jb/tmp/lowkey_diag.log",
             @"/var/jb/var/mobile/Library/Logs/lowkey_diag.log",
             @"/var/mobile/Library/Logs/lowkey_diag.log",
             @"/tmp/lowkey_diag.log"];
}

/// 合并所有候选路径的日志（App 与设置面板可能分别写在不同路径）
- (NSString *)lddDiagContent {
    NSMutableOrderedSet<NSString *> *lines = [NSMutableOrderedSet orderedSet];
    for (NSString *p in [self lddDiagPaths]) {
        NSString *s = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:NULL];
        if (!s.length) continue;
        for (NSString *line in [s componentsSeparatedByString:@"\n"]) {
            if (line.length) [lines addObject:line];
        }
    }
    return lines.count ? [[lines array] componentsJoinedByString:@"\n"] : nil;
}

- (NSString *)lddDiagnosticSummary {
    if (![LDDThemeManager shared].diagnosticsEnabled) {
        return @"诊断已关闭，不会写入任何日志。\n需要排查时打开右上角开关，复现一次问题后回来看这里。";
    }
    NSString *content = [self lddDiagContent];
    if (!content.length) {
        return @"还没有诊断记录。\n请先打开备忘录或微信弹出一次键盘，再回到本页查看。";
    }
    NSMutableOrderedSet<NSString *> *procs = [NSMutableOrderedSet orderedSet];
    NSMutableOrderedSet<NSString *> *kbHosts = [NSMutableOrderedSet orderedSet];
    BOOL kbdInjected = NO;
    BOOL keyHookFired = NO;
    NSString *inputMode = nil;
    NSString *lastRefresh = nil;
    NSString *lastRender = nil;
    NSString *lastGlobalNotify = nil;
    NSString *lastGlobalEvaluate = nil;
    NSString *lastGlobalApplied = nil;
    NSString *lastGlobalSkip = nil;
    NSString *lastGlobalCand = nil;
    NSString *lastGlobalDraw = nil;
    NSString *lastGlobalDirect = nil;
    NSInteger bestCandScore = -1;
    for (NSString *line in [content componentsSeparatedByString:@"\n"]) {
        if (![line hasPrefix:@"["]) continue;
        NSRange rb = [line rangeOfString:@"]"];
        if (rb.location == NSNotFound) continue;
        NSString *proc = [line substringWithRange:NSMakeRange(1, rb.location - 1)];
        if ([proc isEqualToString:@"Preferences"]) continue; // 设置面板自身的日志不算
        if ([line containsString:@"[ctor] pid="]) {
            [procs addObject:proc];
            // 1.0.67：真正渲染键盘的是带 UIKBKeyView 的宿主 App 进程，不是 kbd 守护进程
            if ([line containsString:@"keyview=1"]) [kbHosts addObject:proc];
        }
        if ([line containsString:@"/usr/libexec/kbd"] || [proc isEqualToString:@"kbd"]) {
            kbdInjected = YES;
        }
        if ([line containsString:@"[diag] proc="] || [line containsString:@"[diag] current inputMode="]) {
            [kbHosts addObject:proc];
        }
        if ([line containsString:@"UIKBKeyView layoutSubviews first fired"]) {
            keyHookFired = YES;
            [kbHosts addObject:proc];
        }
        if ([line containsString:@"[diag] current inputMode="]) {
            NSRange r = [line rangeOfString:@"[diag] current inputMode="];
            inputMode = [line substringFromIndex:NSMaxRange(r)];
        }
        if ([line containsString:@"[render] first key"]) lastRender = line;
        if ([line containsString:@"[refresh]"]) lastRefresh = line;
        if ([line containsString:@"[global] prefs notify"]) lastGlobalNotify = line;
        if ([line containsString:@"[global] evaluate"]) lastGlobalEvaluate = line;
        if ([line containsString:@"[global] applied"]) lastGlobalApplied = line;
        if ([line containsString:@"[global] SKIP"]) lastGlobalSkip = line;
        if ([line containsString:@"[global] draw pass"]) lastGlobalDraw = line;
        if ([line containsString:@"[global] direct key-subview style"]) lastGlobalDirect = line;
        if ([line containsString:@"[global] candidate pass"]) {
            // 候选栏扫描日志：kbd 守护进程没有窗口，它的 windows=0 日志会盖掉
            // App 进程里的有效结果，所以按「labels > hitViews > windows」打分取最优。
            NSInteger labels = 0, hits = 0, wins = 0;
            NSRange rl = [line rangeOfString:@"labels="];
            if (rl.location != NSNotFound) labels = [[line substringFromIndex:NSMaxRange(rl)] integerValue];
            NSRange rh = [line rangeOfString:@"hitViews="];
            if (rh.location != NSNotFound) hits = [[line substringFromIndex:NSMaxRange(rh)] integerValue];
            NSRange rw = [line rangeOfString:@"windows="];
            if (rw.location != NSNotFound) wins = [[line substringFromIndex:NSMaxRange(rw)] integerValue];
            NSInteger score = labels > 0 ? 4 : (hits > 0 ? 3 : (wins > 0 ? 2 : 1));
            if (score >= bestCandScore) {
                bestCandScore = score;
                lastGlobalCand = line;
            }
        }
    }

    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"已注入进程 %lu 个", (unsigned long)procs.count];
    if (procs.count) {
        NSArray *arr = [procs array];
        NSArray *tail = arr.count > 6 ? [arr subarrayWithRange:NSMakeRange(arr.count - 6, 6)] : arr;
        [s appendFormat:@"（最近：%@）", [tail componentsJoinedByString:@", "]];
    }
    if (kbHosts.count > 0) {
        [s appendFormat:@"\n✅ 键盘宿主进程已注入：%@", [[kbHosts array] componentsJoinedByString:@", "]];
    } else if (kbdInjected) {
        [s appendString:@"\n⚠️ 只看到 kbd 守护进程日志：kbd 没有窗口，系统键盘实际在打开输入框的 App 进程里渲染，请弹出一次键盘再看"];
    } else {
        [s appendString:@"\n⚠️ 未捕获到带键盘类的宿主进程日志"];
    }
    if (keyHookFired) [s appendString:@"\n✅ 已接管键帽 UIKBKeyView"];
    if (lastRender.length) [s appendFormat:@"\n%@", lastRender];
    if (inputMode.length) [s appendFormat:@"\n当前输入法：%@", inputMode];
    if (lastRefresh.length) [s appendFormat:@"\n%@", lastRefresh];

    // ── 神秘功能专项诊断：把「为什么不生效」直接写成人话 ──
    LDDThemeManager *mgr = [LDDThemeManager shared];
    BOOL anyOn = mgr.keyBorderEnabled || mgr.keyRadiusEnabled || mgr.keyGlowEnabled ||
                 mgr.keyAnimEnabled || mgr.candidateColorEnabled ||
                 mgr.adaptKeyPrimeX;
    [s appendString:@"\n— 神秘功能 —"];
    [s appendFormat:@"\n总开关：%@；候选字：%@(%@)；边框：%@(%@ %.1f)；圆角：%@(%.0f)；光效：%@(%.1f×)；动效：%@(%.1f×)；KeyPrimeX：%@",
        mgr.enabled ? @"开" : @"关",
        mgr.candidateColorEnabled ? @"开" : @"关", mgr.candidateColorHex ?: @"",
        mgr.keyBorderEnabled ? @"开" : @"关", mgr.keyBorderColorHex ?: @"", mgr.keyBorderWidth,
        mgr.keyRadiusEnabled ? @"开" : @"关", mgr.keyRadius,
        mgr.keyGlowEnabled ? @"开" : @"关", mgr.keyGlowRange,
        mgr.keyAnimEnabled ? @"开" : @"关", mgr.keyAnimStrength,
        mgr.adaptKeyPrimeX ? @"开" : @"关"];
    if (!anyOn) {
        [s appendString:@"\n· 全部神秘功能开关都是关闭状态，打开后才会生效"];
    } else if (!mgr.enabled) {
        [s appendString:@"\n⚠️ 首页「启用低调键盘」总开关是关的，神秘功能不会生效"];
    } else if (!lastGlobalNotify && !lastGlobalEvaluate && !lastGlobalApplied && !lastGlobalSkip) {
        [s appendString:@"\n⚠️ 键盘侧完全没有微调日志：要么装完还没注销/重启，要么键盘布局回调没触发。"];
        [s appendString:@"\n   请打开任意输入框弹出一次键盘，再回来看这里"];
    } else {
        if (!lastGlobalNotify) {
            [s appendString:@"\n⚠️ 注入进程没收到「设置已改」广播：改完开关后需要注销一次，或重新打开键盘"];
        } else {
            [s appendFormat:@"\n✅ 设置广播已送达：%@", lastGlobalNotify];
        }
        // 键盘侧最后一次「评估」和「跳过」哪个更新
        NSRange rEval = [content rangeOfString:lastGlobalEvaluate ?: @"__none__" options:NSBackwardsSearch];
        NSRange rSkip = [content rangeOfString:lastGlobalSkip ?: @"__none__" options:NSBackwardsSearch];
        BOOL skipLater = lastGlobalSkip.length && (!lastGlobalEvaluate.length || rSkip.location > rEval.location);
        if (skipLater) {
            [s appendFormat:@"\n⚠️ 键盘侧跳过了微调：%@", lastGlobalSkip];
        } else if (lastGlobalEvaluate.length) {
            [s appendFormat:@"\n· 最近一次评估：%@", lastGlobalEvaluate];
        }
        if (lastGlobalDraw.length) {
            [s appendFormat:@"\n· 绘制入口：%@", lastGlobalDraw];
        }
        if (lastGlobalDirect.length) {
            [s appendFormat:@"\n· 直接描边兜底：%@", lastGlobalDirect];
        }
        if (lastGlobalApplied.length) {
            // 读出 drawn 数，判断是真的画上了还是画了 0 颗
            NSInteger drawn = -1;
            NSRange rd = [lastGlobalApplied rangeOfString:@"drawn="];
            if (rd.location != NSNotFound) drawn = [[lastGlobalApplied substringFromIndex:NSMaxRange(rd)] integerValue];
            BOOL enabledZero = [lastGlobalApplied rangeOfString:@"enabled=0"].location != NSNotFound;
            if (enabledZero) {
                [s appendString:@"\n⚠️ 键盘侧读到总开关=0，微调不会生效（设置面板和键盘读到的偏好不一致）"];
            } else if (drawn == 0) {
                [s appendString:@"\n⚠️ 键格画了 0 颗：键盘几何没取到，微调无处可画"];
            } else if (drawn > 0) {
                [s appendFormat:@"\n✅ 已画到键盘：%@", lastGlobalApplied];
            } else {
                [s appendFormat:@"\n· %@", lastGlobalApplied];
            }
            // 偏好不一致检查：面板开着的项，键盘侧是否为 0
            NSMutableArray<NSString *> *mismatch = [NSMutableArray array];
            if (mgr.keyBorderEnabled && [lastGlobalApplied rangeOfString:@"border=0"].location != NSNotFound) [mismatch addObject:@"按键边框"];
            if (mgr.keyRadiusEnabled && [lastGlobalApplied rangeOfString:@"radius=0"].location != NSNotFound) [mismatch addObject:@"按键圆角"];
            if (mgr.keyGlowEnabled && [lastGlobalApplied rangeOfString:@"glow=0"].location != NSNotFound) [mismatch addObject:@"按键光效"];
            if (mgr.keyAnimEnabled && [lastGlobalApplied rangeOfString:@"anim=0"].location != NSNotFound) [mismatch addObject:@"按键动效"];
            if (mgr.candidateColorEnabled && [lastGlobalApplied rangeOfString:@"cand=0"].location != NSNotFound) [mismatch addObject:@"候选字颜色"];
            if (mismatch.count) {
                [s appendFormat:@"\n⚠️ 偏好没同步到键盘进程（面板开着但键盘读到关）：%@，试着注销一次", [mismatch componentsJoinedByString:@"、"]];
            }
        } else if (!lastGlobalSkip.length) {
            [s appendString:@"\n⚠️ 键盘侧收到广播但还没执行微调：请弹出一次键盘"];
        }
        if (mgr.candidateColorEnabled) {
            if (!lastGlobalCand.length) {
                [s appendString:@"\n⚠️ 候选字改色：没执行过候选栏扫描（候选栏还没出现？）"];
            } else {
                BOOL noHit = [lastGlobalCand rangeOfString:@"hitViews=0"].location != NSNotFound;
                BOOL noLabel = [lastGlobalCand rangeOfString:@"labels=0"].location != NSNotFound;
                if (noHit) {
                    [s appendString:@"\n⚠️ 候选字改色没找到候选栏容器（hitViews=0）：候选栏类名未命中，或本进程没有窗口"];
                    [s appendFormat:@"\n   %@", lastGlobalCand];
                } else if (noLabel) {
                    [s appendString:@"\n⚠️ 候选字改色找到了候选栏但里面没有可改色的文字：可能是系统改用了非文本视图绘制"];
                    [s appendFormat:@"\n   %@", lastGlobalCand];
                } else {
                    [s appendFormat:@"\n✅ 候选字改色命中：%@", lastGlobalCand];
                }
            }
        }
        // 边框色透明度提醒（1.0.67：低透明度色值已自动按 #111111 兜底）
        NSString *rawBorder = nil;
        for (NSString *p in @[@"/var/mobile/Library/Preferences/com.lowkey.keyboard.plist",
                              @"/var/jb/var/mobile/Library/Preferences/com.lowkey.keyboard.plist"]) {
            id raw = [NSDictionary dictionaryWithContentsOfFile:p][@"keyBorderColor"];
            if ([raw isKindOfClass:[NSString class]] && [(NSString *)raw length]) { rawBorder = raw; break; }
        }
        if (rawBorder.length && [self lddHexColorHasLowAlpha:rawBorder]) {
            [s appendFormat:@"\n⚠️ 边框色值 %@ 的末两位是透明度且接近全透明（旧版本存进去的），已自动按 #111111 不透明处理", rawBorder];
        }
        if (mgr.keyRadiusEnabled && !mgr.keyBorderEnabled && !mgr.keyGlowEnabled) {
            [s appendString:@"\n· 圆角只改变边框/光效的轮廓：只开圆角时透明覆盖层看不出变化，请同时打开边框或光效"];
        }
        if (lastGlobalApplied.length && [lastGlobalApplied rangeOfString:@"drawn="].location == NSNotFound) {
            // 无补充
        } else if (lastGlobalApplied.length) {
            NSInteger drawn = 0;
            NSRange rd = [lastGlobalApplied rangeOfString:@"drawn="];
            if (rd.location != NSNotFound) drawn = [[lastGlobalApplied substringFromIndex:NSMaxRange(rd)] integerValue];
            if (drawn > 0 && !mgr.keyBorderEnabled && !mgr.keyGlowEnabled && !mgr.keyRadiusEnabled && !mgr.keyAnimEnabled) {
                // 没有开启任何可见视觉项
            } else if (drawn > 0) {
                [s appendString:@"\n· 键格已画上；若仍看不见，检查边框色是否太浅/接近键盘底色，以及是否选择了过小的边框粗细"];
            }
        }
    }

    // 冲突排查：同目录里还有哪些 dylib 也引用键盘类。
    // 两个 tweak 同时改键帽背景时，谁最后写谁生效，表现出来就是
    // 「这个开关明明关了/开了却没变化」。直接点名，用户才知道该关哪个。
    NSArray<NSString *> *others = [self lddOtherKeyboardTweaks];
    if (others.count) {
        [s appendFormat:@"\n⚠️ 检测到同时改键盘的插件：%@", [others componentsJoinedByString:@", "]];
        [s appendString:@"\n   两个都改键帽会互相覆盖，建议只留一个"];
    } else {
        [s appendString:@"\n✅ 没有检测到其它改键盘的插件"];
    }
    // 空间检查：空间不足时系统会出现「壁纸不显示、图标半天冒不出来、App 卡
    // 启动图」，和换肤无关，但看上去非常像插件把桌面弄坏了，所以直接报出来。
    NSString *space = [self lddFreeSpaceText];
    if (space.length) [s appendFormat:@"\n%@", space];
    return s;
}

- (BOOL)lddHexColorHasLowAlpha:(NSString *)hex {
    if (![hex isKindOfClass:[NSString class]]) return NO;
    NSString *s = [[hex stringByTrimmingCharactersInSet:
                    [NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    if ([s hasPrefix:@"#"]) s = [s substringFromIndex:1];
    else if ([s hasPrefix:@"0x"]) s = [s substringFromIndex:2];
    unsigned int a = 255;
    if (s.length == 4) {
        NSScanner *sc = [NSScanner scannerWithString:[s substringWithRange:NSMakeRange(3, 1)]];
        if (![sc scanHexInt:&a]) return NO;
        a = a * 17;
    } else if (s.length == 8) {
        NSScanner *sc = [NSScanner scannerWithString:[s substringWithRange:NSMakeRange(6, 2)]];
        if (![sc scanHexInt:&a]) return NO;
    } else {
        return NO;
    }
    return a < 38; // < 15%
}

- (NSString *)lddFreeSpaceText {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDictionary *attrs = [fm attributesOfFileSystemForPath:@"/var/mobile" error:NULL]
                       ?: [fm attributesOfFileSystemForPath:NSHomeDirectory() error:NULL];
    NSNumber *freeB = attrs[NSFileSystemFreeSize];
    if (!freeB) return nil;
    double gb = freeB.doubleValue / (1024.0 * 1024.0 * 1024.0);
    if (gb < 1.5) {
        return [NSString stringWithFormat:
                @"⚠️ 可用空间只剩 %.2f GB：会让壁纸不显示、图标加载很慢、App 卡启动图，建议先清理空间", gb];
    }
    return [NSString stringWithFormat:@"可用空间 %.1f GB", gb];
}

/// 扫 TweakInject 目录，找出除自己以外仍然引用键盘类的 dylib。
/// 用 mmap 读取，只在前 24MB 里找字符串，几乎不耗时间。
- (NSArray<NSString *> *)lddOtherKeyboardTweaks {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *dirs = @[ @"/var/jb/usr/lib/TweakInject", @"/usr/lib/TweakInject" ];
    NSData *needle = [@"UIKBKeyView" dataUsingEncoding:NSUTF8StringEncoding];
    for (NSString *dir in dirs) {
        for (NSString *file in ([fm contentsOfDirectoryAtPath:dir error:NULL] ?: @[])) {
            if (![file.pathExtension isEqualToString:@"dylib"]) continue;
            if ([file rangeOfString:@"LowKeyKeyboard"].location != NSNotFound) continue;
            NSData *data = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:file]
                                                  options:NSDataReadingMappedIfSafe error:NULL];
            if (data.length < needle.length) continue;
            NSRange limit = NSMakeRange(0, MIN(data.length, (NSUInteger)24 * 1024 * 1024));
            if ([data rangeOfData:needle options:0 range:limit].location == NSNotFound) continue;
            NSString *name = [file stringByDeletingPathExtension];
            if (![names containsObject:name]) [names addObject:name];
        }
    }
    return names;
}

- (void)copyDiagTapped {
    if (![LDDThemeManager shared].diagnosticsEnabled) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"诊断没有打开"
            message:@"打开「运行诊断」开关，复现一次问题后再复制。"
            preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    NSString *content = [self lddDiagContent] ?: @"(暂无日志)";
    [UIPasteboard generalPasteboard].string = content;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"已复制诊断日志"
                                                               message:@"可直接粘贴发送给作者"
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - 动作

- (void)captureSwitchChanged:(UISwitch *)sender {
    [LDDThemeManager shared].captureEnabled = sender.isOn;
    if (self.captureStatusLabel) self.captureStatusLabel.text = [self captureStatusText];
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [feedback impactOccurred];
}

- (void)emojiSwitchChanged:(UISwitch *)sender {
    [LDDThemeManager shared].emojiPackEnabled = sender.isOn;
    LDDDiagLog(@"[emoji] ui switch %@", sender.isOn ? @"on" : @"off");
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [feedback impactOccurred];
    // 开关本身就是「开始」：表情包不依赖键盘，没必要让人再点一次按钮。
    // 之前只在旁边放了个按钮，打开开关什么也不发生，看着像坏了。
    if (sender.isOn) {
        [self startEmojiPackGeneration];
    } else if (!self.emojiGenerating && self.emojiStatusLabel) {
        self.emojiStatusLabel.text = @"已关闭。重新打开开关会再生成一次，也可以点下面按钮重做。";
    }
}

- (void)generateEmojiPackTapped {
    [self startEmojiPackGeneration];
}

/// 生成整套表情。不用等键盘：渲染在后台队列，进度直接写到按钮和说明上，
/// 生成完自动刷新下面的「抓取记录」。开关打开和点按钮都走这里。
- (void)startEmojiPackGeneration {
    if (self.emojiGenerating) return;
    self.emojiGenerating = YES;
    self.emojiButton.enabled = NO;
    [self.emojiButton setTitle:@"  正在生成…" forState:UIControlStateNormal];
    self.emojiStatusLabel.text = @"正在读取系统表情字体…";
    LDDDiagLog(@"[emoji] ui start");

    __weak typeof(self) weakSelf = self;
    [[LDDThemeManager shared] generateEmojiPackWithProgress:^(CGFloat progress, NSInteger done, NSInteger total) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self2 = weakSelf;
            if (!self2) return;
            self2.emojiStatusLabel.text = [NSString stringWithFormat:@"正在生成… %ld / %ld", (long)done, (long)total];
            [self2.emojiButton setTitle:[NSString stringWithFormat:@"  %ld%%", (long)(progress * 100)]
                               forState:UIControlStateNormal];
        });
    } completion:^(NSString *zip, NSInteger count, NSString *errorText) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) self2 = weakSelf;
            if (!self2) return;
            self2.emojiGenerating = NO;
            self2.emojiButton.enabled = YES;
            [self2.emojiButton setTitle:@"  生成整套表情" forState:UIControlStateNormal];
            if (zip.length) {
                self2.emojiStatusLabel.text = [NSString stringWithFormat:
                    @"已生成 %ld 个表情，保存在「抓取记录」最上面一条（%@）。",
                    (long)count, zip.lastPathComponent];
                [self2 reloadCaptureRows];
            } else {
                self2.emojiStatusLabel.text = errorText.length ? errorText : @"生成失败，请再试一次";
            }
            LDDDiagLog(@"[emoji] ui finish %@", zip.length ? @"ok" : @"fail");
        });
    }];
}

#pragma mark - 词库（1.0.52）

- (void)refreshLexiconStatus {
    if (!self.lexiconStatusLabel) return;
    LDDLexiconManager *lex = [LDDLexiconManager shared];
    NSInteger total = lex.entryCount;
    NSInteger injected = lex.injectedCount;
    BOOL on = lex.enabled;
    NSString *state = on
        ? (injected > 0 ? [NSString stringWithFormat:@"已启用 · 已注入 %ld 条", (long)injected] : @"已启用 · 尚未注入，点下面按钮写入系统候选")
        : @"未启用";
    NSString *note = self.lexiconResultNote.length
        ? [NSString stringWithFormat:@"%@\n", self.lexiconResultNote] : @"";
    self.lexiconStatusLabel.text = [NSString stringWithFormat:
        @"%@%@。词库共 %ld 条（内置清华开放词库 5000 条，可导入自己的）。开启后用拼音打对应词会出现在系统候选栏；这是系统「自定义短语」机制，需打完整拼音才匹配，不会替换输入法。关闭即从系统词典移除本插件词条，不影响你自己的短语。",
        note, state, (long)total];
    self.lexiconInjectButton.enabled = on;
    self.lexiconInjectButton.alpha = on ? 1.0 : 0.4;
}

- (void)lexiconSwitchChanged:(UISwitch *)sender {
    LDDLexiconManager *lex = [LDDLexiconManager shared];
    lex.enabled = sender.isOn;
    if (sender.isOn) {
        // 打开即注入（和表情包开关一致的行为）
        [self lexiconInjectTapped];
    } else {
        // 1.0.53：移除结果也只写状态标签，不弹窗。
        self.lexiconResultNote = @"正在从系统词典移除…";
        [self refreshLexiconStatus];
        __weak typeof(self) weakSelf = self;
        [lex removeFromSystemDictionaryWithCompletion:^(BOOL success, NSString *message) {
            __strong typeof(weakSelf) self2 = weakSelf;
            if (!self2) return;
            self2.lexiconResultNote = message.length ? message : @"已移除";
            [self2 refreshLexiconStatus];
        }];
    }
}

- (void)lexiconInjectTapped {
    LDDLexiconManager *lex = [LDDLexiconManager shared];
    self.lexiconInjectButton.enabled = NO;
    [self.lexiconInjectButton setTitle:@"  正在注入…" forState:UIControlStateNormal];
    self.lexiconResultNote = @"正在写入系统词典…";
    [self refreshLexiconStatus];
    __weak typeof(self) weakSelf = self;
    [lex injectIntoSystemDictionaryWithCompletion:^(BOOL success, NSInteger count, NSString *message) {
        __strong typeof(weakSelf) self2 = weakSelf;
        if (!self2) return;
        self2.lexiconInjectButton.enabled = YES;
        [self2.lexiconInjectButton setTitle:@"  重新注入词库" forState:UIControlStateNormal];
        // 1.0.53 关键修复：不再 present UIAlertController。1.0.52 在后台线程
        // 直接弹窗是 Preferences 闪退的直接原因；结果改成内联状态文字展示。
        self2.lexiconResultNote = message.length ? message : (success ? @"注入完成" : @"注入失败");
        [self2 refreshLexiconStatus];
        UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
        [feedback impactOccurred];
    }];
}

- (void)lexiconImportTapped {
    if (@available(iOS 14.0, *)) {
        UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
            initForOpeningContentTypes:@[[UTType typeWithIdentifier:@"public.plain-text"]]
                                asCopy:YES];
        picker.delegate = self;
        picker.allowsMultipleSelection = NO;
        self.pickerMode = 1;   // 词库 txt
        [self presentViewController:picker animated:YES completion:nil];
    }
}

- (void)lexiconClearTapped {
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"清除我导入的词条"
        message:@"只删除你导入的自定义词条，内置词库保留。系统词典里由本插件注入的词条会在下次注入时更新。"
        preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) weakSelf = self;
    [confirm addAction:[UIAlertAction actionWithTitle:@"清除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
        [[LDDLexiconManager shared] clearImportedEntries];
        [weakSelf refreshLexiconStatus];
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

// 词库 txt 导入由统一的 documentPicker:didPickDocumentsAtURLs: 按 self.pickerMode 分流
- (void)diagSwitchChanged:(UISwitch *)sender {
    [LDDThemeManager shared].diagnosticsEnabled = sender.isOn;
    if (!sender.isOn) {
        // 关闭诊断就把上一次的记录一起删掉，避免下次打开时看到过期内容
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *p in [self lddDiagPaths]) {
            [fm removeItemAtPath:p error:NULL];
        }
    } else {
        LDDDiagLog(@"[diag] enabled by user");
    }
    if (self.diagStatusLabel) self.diagStatusLabel.text = [self lddDiagnosticSummary];
    if (self.diagCopyButton) {
        self.diagCopyButton.enabled = sender.isOn;
        self.diagCopyButton.alpha = sender.isOn ? 1.0 : 0.4;
    }
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [feedback impactOccurred];
}

- (void)masterSwitchChanged:(UISwitch *)sender {
    [LDDThemeManager shared].enabled = sender.isOn;
    [UIView animateWithDuration:0.2 animations:^{
        self.skinContainer.alpha = sender.isOn ? 1.0 : 0.45;
        self.statusLabel.alpha = sender.isOn ? 1.0 : 0.45;
    }];
    self.skinContainer.userInteractionEnabled = sender.isOn;

    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [feedback impactOccurred];
}

- (void)themeCellTapped:(LDDThemeCell *)cell {
    if (!cell.theme) return;
    [[LDDThemeManager shared] selectThemeWithIdentifier:cell.theme.identifier];
    [self reloadUI];
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [feedback impactOccurred];
}

- (void)themeCellLongPressed:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    LDDThemeCell *cell = (LDDThemeCell *)gesture.view;
    if (!cell.theme || cell.theme.builtin) return;

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:cell.theme.name
                                                                   message:@"删除这套导入的皮肤？"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [alert addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [[LDDThemeManager shared] deleteTheme:cell.theme error:NULL];
        [self reloadUI];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    alert.popoverPresentationController.sourceView = cell;
    alert.popoverPresentationController.sourceRect = cell.bounds;
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - 抓取皮肤格式

- (NSString *)captureStatusText {
    LDDThemeManager *manager = [LDDThemeManager shared];
    if (!manager.captureEnabled) {
        return @"自动抓取已关闭。打开右侧开关后，键盘一出现就自动抓取并按键盘类型命名；也可以点下面手动抓一次。";
    }
    NSDictionary *info = [manager lastSystemKeyCaptureInfo];
    if (!info) {
        return @"已开启：去任意输入框弹出系统键盘，会自动逐键抓取并命名。全键盘 / 九宫格会分别记录，30 分钟内同一个键盘不重复抓。";
    }
    NSString *error = info[@"error"];
    if ([error isKindOfClass:[NSString class]] && error.length) {
        return [NSString stringWithFormat:@"上次没抓到：%@", error];
    }
    NSTimeInterval t = [info[@"time"] doubleValue];
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"MM-dd HH:mm";
    NSString *when = t > 0 ? [fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:t]] : @"";

    // 把 planes 里的 kind 翻成人话：全键盘 / 九宫格 / 数字 / 符号 / 表情
    NSArray *planes = [info[@"planes"] isKindOfClass:[NSArray class]] ? info[@"planes"] : nil;
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (id k in planes) {
        if (![k isKindOfClass:[NSString class]]) continue;
        NSString *label = k;
        if ([k isEqualToString:@"qwerty"]) label = @"全键盘";
        else if ([k isEqualToString:@"nine"]) label = @"九宫格";
        else if ([k isEqualToString:@"numbers"]) label = @"数字";
        else if ([k isEqualToString:@"symbols"]) label = @"符号";
        else if ([k isEqualToString:@"emoji"]) label = @"表情";
        if (![names containsObject:label]) [names addObject:label];
    }
    NSString *planeText = names.count ? [names componentsJoinedByString:@" + "] : @"全键盘";
    NSInteger total = [info[@"total"] respondsToSelector:@selector(integerValue)] ? [info[@"total"] integerValue] : 1;
    return [NSString stringWithFormat:@"已抓 %@（%ld 个平面）· 共 %@ 键 · %@。只生成 ZIP 记录，不会切换当前皮肤。",
            planeText, (long)MAX(total, 1), info[@"count"] ?: @"0", when];
}

- (void)captureSystemKeysTapped {
    // 手动抓取不需要先打开自动开关：这两件事互不影响。
    // 每次抓取都会在下方留一条记录，想分享直接点那条记录就行。
    [self startSystemKeyCapture];
}

- (void)startSystemKeyCapture {
    [[LDDThemeManager shared] requestSystemKeyCapture];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)LDDSystemKeyCaptureRequestNotification,
                                         NULL, NULL, true);
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [feedback impactOccurred];

    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"已排队，等键盘出现"
        message:@"回到任意 App 点一下输入框，系统键盘完全弹出后会自动逐键截图并命名。\n用系统「英文 / 拼音」键盘；微信输入法、搜狗这类第三方键盘不归系统管，抓不到。\n要表情请用下方「抓取系统表情包 → 生成整套表情」，那个和输入法无关。\n抓完回到本页，记录会出现在卡片下方，点一下即可分享。"
        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)shareCaptureZip:(NSString *)zipPath {
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:zipPath]]
                                                                       applicationActivities:nil];
    __weak typeof(self) weakSelf = self;
    share.completionWithItemsHandler = ^(UIActivityType type, BOOL completed, NSArray *items, NSError *err) {
        if (!completed) return;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf presentExportPathAlert:zipPath];
        });
    };
    if (share.popoverPresentationController) {
        share.popoverPresentationController.sourceView = self.view;
        share.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width * 0.5,
                                                                   self.view.bounds.size.height - 60, 1, 1);
    }
    [self presentViewController:share animated:YES completion:nil];
}

- (void)exportFormatTapped {
    NSError *error = nil;
    NSString *zipPath = [[LDDThemeManager shared] exportFormatTemplateForTheme:nil error:&error];
    if (zipPath.length == 0) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"抓取失败"
                                                                   message:error.localizedDescription ?: @"无法写入导出目录"
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }

    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [feedback impactOccurred];

    // 直接调系统分享面板：可以「存储到文件」、AirDrop、发微信，也能用 Filza 打开所在位置
    NSURL *url = [NSURL fileURLWithPath:zipPath];
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[url]
                                                                       applicationActivities:nil];
    __weak typeof(self) weakSelf = self;
    share.completionWithItemsHandler = ^(UIActivityType type, BOOL completed, NSArray *items, NSError *err) {
        if (!completed) return;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf presentExportPathAlert:zipPath];
        });
    };
    if (share.popoverPresentationController) {
        share.popoverPresentationController.sourceView = self.view;
        share.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width * 0.5,
                                                                   self.view.bounds.size.height - 60, 1, 1);
    }
    [self presentViewController:share animated:YES completion:nil];
}

- (void)presentExportPathAlert:(NSString *)zipPath {
    NSString *msg = [NSString stringWithFormat:@"已生成：\n%@\n\n解压后改 assets 里的图，再放回 Skins 目录即可。", zipPath];
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"皮肤格式包已导出"
                                                               message:msg
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"复制路径" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [UIPasteboard generalPasteboard].string = zipPath;
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)importTapped {
    UIDocumentPickerViewController *picker;
    self.pickerMode = 0;   // 皮肤 ZIP
    if (@available(iOS 14.0, *)) {
        UTType *zipType = [UTType typeWithIdentifier:@"public.zip-archive"];
        picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[zipType ?: UTTypeData]
                                                                           asCopy:YES];
    } else {
        picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.zip-archive"]
                                                                        inMode:UIDocumentPickerModeImport];
    }
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

#pragma mark - UIDocumentPickerDelegate

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;

    // 词库 txt 导入分支
    if (self.pickerMode == 1) {
        BOOL scoped = [url startAccessingSecurityScopedResource];
        NSError *err = nil;
        NSInteger n = [[LDDLexiconManager shared] importFromFile:url.path error:&err];
        if (scoped) [url stopAccessingSecurityScopedResource];
        [self refreshLexiconStatus];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:n > 0 ? @"导入成功" : @"导入失败"
            message:n > 0 ? [NSString stringWithFormat:@"导入 %ld 条。打开开关或点「重新注入」让它们进入候选栏。", (long)n]
                          : (err.localizedDescription ?: @"文件格式不对，应为每行「全拼 空格 词」")
            preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }

    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSError *error = nil;
    LDDTheme *theme = [[LDDThemeManager shared] importThemeFromZip:url.path error:&error];
    if (scoped) [url stopAccessingSecurityScopedResource];

    if (theme) {
        [self reloadUI];
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"导入成功"
                                                                       message:[NSString stringWithFormat:@"已应用「%@」，回到键盘即可看到效果。", theme.name]
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    } else {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"导入失败"
                                                                       message:error.localizedDescription ?: @"无法读取这个皮肤包"
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"知道了" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alert animated:YES completion:nil];
    }
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller {
    // 用户取消，无需处理
}

@end
