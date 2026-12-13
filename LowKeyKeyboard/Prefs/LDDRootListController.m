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

#pragma mark - 设置控制器

@interface LDDRootListController : PSListController <UIDocumentPickerDelegate, UINavigationControllerDelegate> {
    NSArray *_l_specifiers;
}
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UISwitch *masterSwitch;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIView *skinContainer;
@property (nonatomic, strong) NSMutableArray<LDDThemeCell *> *themeCells;
@property (nonatomic, strong) UILabel *captureStatusLabel;
- (NSString *)captureStatusText;
- (void)startSystemKeyCapture;
- (void)shareCaptureZip:(NSString *)zipPath;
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

- (void)buildInterface {
    self.scrollView = [[UIScrollView alloc] initWithFrame:CGRectZero];
    self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.scrollView.alwaysBounceVertical = YES;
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

    UILabel *importTitle = [self labelWithText:@"导入 ZIP 素材" font:[UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold] color:[UIColor labelColor]];
    importTitle.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *importDesc = [self labelWithText:@"支持原生键盘 / 微信输入法 / 百度输入法皮肤包" font:[UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular] color:[UIColor secondaryLabelColor]];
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
    [stack addArrangedSubview:importButton];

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
    [stack addArrangedSubview:exportButton];

    // ── 逐键抓取系统键盘：每颗键一张图，命名与微信输入法皮肤一致
    UIButton *captureButton = [UIButton buttonWithType:UIButtonTypeSystem];
    captureButton.translatesAutoresizingMaskIntoConstraints = NO;
    captureButton.backgroundColor = [UIColor secondarySystemBackgroundColor];
    captureButton.layer.cornerRadius = 16;
    if (@available(iOS 13.0, *)) captureButton.layer.cornerCurve = kCACornerCurveContinuous;
    captureButton.layer.borderWidth = 1;
    captureButton.layer.borderColor = [[UIColor systemGreenColor] colorWithAlphaComponent:0.28].CGColor;

    UIImageView *captureIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"square.grid.3x3.square"]];
    captureIcon.translatesAutoresizingMaskIntoConstraints = NO;
    captureIcon.tintColor = [UIColor systemGreenColor];
    captureIcon.contentMode = UIViewContentModeScaleAspectFit;
    [captureButton addSubview:captureIcon];

    UILabel *captureTitle = [self labelWithText:@"抓取系统按键（全键盘 / 九宫格）"
                                          font:[UIFont systemFontOfSize:15.5 weight:UIFontWeightSemibold]
                                         color:[UIColor labelColor]];
    captureTitle.translatesAutoresizingMaskIntoConstraints = NO;
    UILabel *captureDesc = [self labelWithText:[self captureStatusText]
                                         font:[UIFont systemFontOfSize:11.5 weight:UIFontWeightRegular]
                                        color:[UIColor secondaryLabelColor]];
    captureDesc.translatesAutoresizingMaskIntoConstraints = NO;
    captureDesc.adjustsFontSizeToFitWidth = YES;
    captureDesc.minimumScaleFactor = 0.8;
    captureDesc.numberOfLines = 2;
    self.captureStatusLabel = captureDesc;
    [captureButton addSubview:captureTitle];
    [captureButton addSubview:captureDesc];

    [NSLayoutConstraint activateConstraints:@[
        [captureButton.heightAnchor constraintEqualToConstant:72],
        [captureIcon.leadingAnchor constraintEqualToAnchor:captureButton.leadingAnchor constant:18],
        [captureIcon.centerYAnchor constraintEqualToAnchor:captureButton.centerYAnchor],
        [captureIcon.widthAnchor constraintEqualToConstant:22],
        [captureIcon.heightAnchor constraintEqualToConstant:22],

        [captureTitle.leadingAnchor constraintEqualToAnchor:captureIcon.trailingAnchor constant:12],
        [captureTitle.topAnchor constraintEqualToAnchor:captureButton.topAnchor constant:14],
        [captureTitle.trailingAnchor constraintEqualToAnchor:captureButton.trailingAnchor constant:-16],

        [captureDesc.leadingAnchor constraintEqualToAnchor:captureTitle.leadingAnchor],
        [captureDesc.topAnchor constraintEqualToAnchor:captureTitle.bottomAnchor constant:3],
        [captureDesc.trailingAnchor constraintEqualToAnchor:captureButton.trailingAnchor constant:-16],
    ]];
    [captureButton addTarget:self action:@selector(captureSystemKeysTapped) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:captureButton];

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
    [stack addArrangedSubview:formatCard];

    // ── 诊断卡片：皮肤不生效时，用来确认 tweak 是否真的注入到了 App 进程
    UIView *diagCard = [[UIView alloc] init];
    diagCard.translatesAutoresizingMaskIntoConstraints = NO;
    diagCard.backgroundColor = [UIColor secondarySystemBackgroundColor];
    diagCard.layer.cornerRadius = 16;
    if (@available(iOS 13.0, *)) diagCard.layer.cornerCurve = kCACornerCurveContinuous;

    UILabel *diagTitle = [self labelWithText:@"运行诊断"
                                        font:[UIFont systemFontOfSize:14 weight:UIFontWeightSemibold]
                                       color:[UIColor labelColor]];
    UILabel *diagStatus = [self labelWithText:[self lddDiagnosticSummary]
                                         font:[UIFont systemFontOfSize:12 weight:UIFontWeightRegular]
                                        color:[UIColor secondaryLabelColor]];
    diagStatus.numberOfLines = 0;

    UIButton *copyBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [copyBtn setTitle:@"复制完整诊断日志" forState:UIControlStateNormal];
    copyBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    copyBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [copyBtn addTarget:self action:@selector(copyDiagTapped) forControlEvents:UIControlEventTouchUpInside];
    [copyBtn.heightAnchor constraintEqualToConstant:28].active = YES;

    UIStackView *diagStack = [[UIStackView alloc] initWithArrangedSubviews:@[diagTitle, diagStatus, copyBtn]];
    diagStack.axis = UILayoutConstraintAxisVertical;
    diagStack.spacing = 8;
    diagStack.translatesAutoresizingMaskIntoConstraints = NO;
    [diagCard addSubview:diagStack];
    [NSLayoutConstraint activateConstraints:@[
        [diagStack.topAnchor constraintEqualToAnchor:diagCard.topAnchor constant:14],
        [diagStack.leadingAnchor constraintEqualToAnchor:diagCard.leadingAnchor constant:16],
        [diagStack.trailingAnchor constraintEqualToAnchor:diagCard.trailingAnchor constant:-16],
        [diagStack.bottomAnchor constraintEqualToAnchor:diagCard.bottomAnchor constant:-14],
    ]];
    [stack addArrangedSubview:diagCard];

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
    NSString *content = [self lddDiagContent];
    if (!content.length) {
        return @"还没有诊断记录。\n请先打开备忘录或微信弹出一次键盘，再回到本页查看。";
    }
    NSMutableOrderedSet<NSString *> *procs = [NSMutableOrderedSet orderedSet];
    NSMutableOrderedSet<NSString *> *kbProcs = [NSMutableOrderedSet orderedSet];
    BOOL keyHookFired = NO;
    NSString *inputMode = nil;
    NSString *lastRefresh = nil;
    NSString *lastRender = nil;
    for (NSString *line in [content componentsSeparatedByString:@"\n"]) {
        if (![line hasPrefix:@"["]) continue;
        NSRange rb = [line rangeOfString:@"]"];
        if (rb.location == NSNotFound) continue;
        NSString *proc = [line substringWithRange:NSMakeRange(1, rb.location - 1)];
        if ([proc isEqualToString:@"Preferences"]) continue; // 设置面板自身的日志不算
        if ([line containsString:@"[ctor] pid="]) [procs addObject:proc];
        if ([line containsString:@"/usr/libexec/kbd"] || [proc isEqualToString:@"kbd"]) {
            [kbProcs addObject:proc];
        }
        if ([line containsString:@"UIKBKeyView layoutSubviews first fired"]) {
            keyHookFired = YES;
            [kbProcs addObject:proc];
        }
        if ([line containsString:@"[diag] current inputMode="]) {
            NSRange r = [line rangeOfString:@"[diag] current inputMode="];
            inputMode = [line substringFromIndex:NSMaxRange(r)];
        }
        if ([line containsString:@"[render] first key"]) lastRender = line;
        if ([line containsString:@"[refresh]"]) lastRefresh = line;
    }

    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"已注入进程 %lu 个", (unsigned long)procs.count];
    if (procs.count) {
        NSArray *arr = [procs array];
        NSArray *tail = arr.count > 6 ? [arr subarrayWithRange:NSMakeRange(arr.count - 6, 6)] : arr;
        [s appendFormat:@"（最近：%@）", [tail componentsJoinedByString:@", "]];
    }
    if (kbProcs.count > 0) {
        [s appendFormat:@"\n✅ 键盘进程已注入：%@", [[kbProcs array] componentsJoinedByString:@", "]];
    } else {
        [s appendString:@"\n⚠️ 未捕获到键盘进程(kbd)日志"];
    }
    if (keyHookFired) [s appendString:@"\n✅ 已接管键帽 UIKBKeyView"];
    if (lastRender.length) [s appendFormat:@"\n%@", lastRender];
    if (inputMode.length) [s appendFormat:@"\n当前输入法：%@", inputMode];
    if (lastRefresh.length) [s appendFormat:@"\n%@", lastRefresh];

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
    NSString *content = [self lddDiagContent] ?: @"(暂无日志)";
    [UIPasteboard generalPasteboard].string = content;
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"已复制诊断日志"
                                                               message:@"可直接粘贴发送给作者"
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - 动作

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
    NSDictionary *info = [[LDDThemeManager shared] lastSystemKeyCaptureInfo];
    if (!info) {
        return @"点一下，回任意输入框弹出键盘，自动把每颗键抓成独立 PNG";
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
    return [NSString stringWithFormat:@"已抓 %@（%ld 个平面）· 共 %@ 键 · %@，切到别的键盘再点一次可补齐",
            planeText, (long)MAX(total, 1), info[@"count"] ?: @"0", when];
}

- (void)captureSystemKeysTapped {
    NSDictionary *info = [[LDDThemeManager shared] lastSystemKeyCaptureInfo];
    NSString *zip = info[@"zip"];
    BOOL hasZip = [zip isKindOfClass:[NSString class]] &&
                  [[NSFileManager defaultManager] fileExistsAtPath:zip];

    if (!hasZip) {
        [self startSystemKeyCapture];
        return;
    }
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"系统按键抓取"
                                                                  message:@"可以反复抓：全键盘、九宫格、数字页各抓一次，会自动合并到同一套「系统键盘（原生）」。"
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"抓取当前键盘" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self startSystemKeyCapture];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"分享最近一次抓取" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
        [self shareCaptureZip:zip];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = self.view;
        sheet.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width * 0.5,
                                                                   self.view.bounds.size.height * 0.5, 1, 1);
    }
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)startSystemKeyCapture {
    [[LDDThemeManager shared] requestSystemKeyCapture];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         (__bridge CFStringRef)LDDSystemKeyCaptureRequestNotification,
                                         NULL, NULL, true);
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [feedback impactOccurred];

    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"已排队，等键盘出现"
        message:@"现在回到任意 App，点一下输入框让键盘弹出来。\n用系统「英文 / 拼音」键盘抓；要九宫格就先切到九宫格再点一次，两次会自动合并到同一套皮肤。\n键盘完全弹出后约 1 秒自动逐键截图，完成后回这里选「系统键盘（原生）」就能用。"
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
