#import "LKTCells.h"
#import <QuartzCore/QuartzCore.h>

#pragma mark - 开关行

@implementation LKTSwitchCell {
    UILabel *_titleLabel;
    UILabel *_subtitleLabel;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleNone;

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.font = [UIFont systemFontOfSize:17.0];
    _titleLabel.textColor = [UIColor labelColor];
    [self.contentView addSubview:_titleLabel];

    _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _subtitleLabel.font = [UIFont systemFontOfSize:12.5];
    _subtitleLabel.textColor = [UIColor secondaryLabelColor];
    _subtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.contentView addSubview:_subtitleLabel];

    _toggle = [[UISwitch alloc] initWithFrame:CGRectMake(0, 0, 51, 31)];
    [_toggle addTarget:self action:@selector(handleToggle) forControlEvents:UIControlEventValueChanged];
    self.accessoryView = _toggle;
    return self;
}

- (void)configureTitle:(NSString *)title subtitle:(NSString *)subtitle {
    _titleLabel.text = title;
    _subtitleLabel.text = subtitle;
    [self setNeedsLayout];
}

- (void)setOn:(BOOL)on animated:(BOOL)animated {
    if (_toggle.isOn != on) [_toggle setOn:on animated:animated];
    _toggle.enabled = YES;
}

- (void)handleToggle {
    if (self.onToggle) self.onToggle(_toggle.isOn);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat h = CGRectGetHeight(b);
    CGFloat right = CGRectGetWidth(b) - 16.0 - 51.0 - 10.0;
    if (_subtitleLabel.text.length == 0) {
        _titleLabel.frame = CGRectMake(16.0, (h - 22.0) / 2.0, right - 16.0, 22.0);
        _subtitleLabel.frame = CGRectZero;
    } else {
        CGFloat total = 22.0 + 2.0 + 16.0;
        CGFloat y = (h - total) / 2.0;
        _titleLabel.frame = CGRectMake(16.0, y, right - 16.0, 22.0);
        _subtitleLabel.frame = CGRectMake(16.0, y + 24.0, right - 16.0, 16.0);
    }
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.onToggle = nil;
}
@end

#pragma mark - 主题预览行

@implementation LKTThemeCell {
    UILabel     *_titleLabel;
    UILabel     *_subtitleLabel;
    UIImageView *_previewView;
    UIButton    *_startButton;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    self.selectionStyle = UITableViewCellSelectionStyleDefault;

    _previewView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _previewView.contentMode = UIViewContentModeScaleAspectFill;
    _previewView.clipsToBounds = YES;
    _previewView.layer.cornerRadius = 13.0;
    _previewView.layer.borderWidth = 0.5;
    _previewView.layer.borderColor = [UIColor separatorColor].CGColor;
    _previewView.backgroundColor = [UIColor tertiarySystemFillColor];
    [self.contentView addSubview:_previewView];

    _titleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _titleLabel.font = [UIFont systemFontOfSize:17.0];
    _titleLabel.textColor = [UIColor labelColor];
    [self.contentView addSubview:_titleLabel];

    _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _subtitleLabel.font = [UIFont systemFontOfSize:12.5];
    _subtitleLabel.textColor = [UIColor secondaryLabelColor];
    _subtitleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [self.contentView addSubview:_subtitleLabel];

    _startButton = [UIButton buttonWithType:UIButtonTypeCustom];
    _startButton.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
    [_startButton setTitle:@"启动主题" forState:UIControlStateNormal];
    [_startButton setTitleColor:[UIColor systemBlueColor] forState:UIControlStateNormal];
    _startButton.backgroundColor = [[UIColor systemBlueColor] colorWithAlphaComponent:0.12];
    _startButton.layer.cornerRadius = 16.0;
    _startButton.clipsToBounds = YES;
    [_startButton addTarget:self action:@selector(handleStart) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:_startButton];
    return self;
}

- (void)handleStart {
    if (self.onStart) self.onStart();
}

- (void)configureTitle:(NSString *)title
              subtitle:(NSString *)subtitle
               preview:(UIImage *)preview
              selected:(BOOL)selected {
    _titleLabel.text = title;
    _subtitleLabel.text = subtitle;
    _previewView.image = preview;
    _previewView.hidden = (preview == nil);
    // 不打勾；已启动的资源包通过“停用”按钮和字重区分。
    _titleLabel.font = selected ? [UIFont systemFontOfSize:17.0 weight:UIFontWeightSemibold]
                                : [UIFont systemFontOfSize:17.0];
    [_startButton setTitle:selected ? @"停用" : @"启动主题" forState:UIControlStateNormal];
    [_startButton setTitleColor:selected ? [UIColor systemRedColor] : [UIColor systemBlueColor]
                     forState:UIControlStateNormal];
    _startButton.backgroundColor = selected
        ? [[UIColor systemRedColor] colorWithAlphaComponent:0.12]
        : [[UIColor systemBlueColor] colorWithAlphaComponent:0.12];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect b = self.contentView.bounds;
    CGFloat h = CGRectGetHeight(b);
    CGFloat pad = 16.0;
    CGFloat right = CGRectGetWidth(b) - pad;

    CGFloat previewW = 64.0, previewH = 64.0;
    _previewView.frame = CGRectMake(pad, (h - previewH) / 2.0, previewW, previewH);

    CGFloat btnW = 86.0, btnH = 32.0;
    _startButton.frame = CGRectMake(right - btnW, (h - btnH) / 2.0, btnW, btnH);

    CGFloat textX = _previewView.hidden ? pad : CGRectGetMaxX(_previewView.frame) + 12.0;
    CGFloat textRight = CGRectGetMinX(_startButton.frame) - 8.0;
    CGFloat textW = MAX(40.0, textRight - textX);

    CGFloat titleH = 21.0, subH = 15.0;
    if (_subtitleLabel.text.length == 0) {
        _titleLabel.frame = CGRectMake(textX, (h - titleH) / 2.0, textW, titleH);
        _subtitleLabel.frame = CGRectZero;
    } else {
        CGFloat total = titleH + 3.0 + subH;
        CGFloat y = (h - total) / 2.0;
        _titleLabel.frame = CGRectMake(textX, y, textW, titleH);
        _subtitleLabel.frame = CGRectMake(textX, y + titleH + 3.0, textW, subH);
    }
}

- (void)prepareForReuse {
    [super prepareForReuse];
    self.onStart = nil;
}
@end

#pragma mark - 操作按钮行

@implementation LKTActionCell {
    UILabel *_label;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (!self) return nil;
    _label = [[UILabel alloc] initWithFrame:CGRectZero];
    _label.font = [UIFont systemFontOfSize:17.0];
    _label.textAlignment = NSTextAlignmentCenter;
    [self.contentView addSubview:_label];
    return self;
}

- (void)configureTitle:(NSString *)title accent:(UIColor *)accent {
    _label.text = title;
    _label.textColor = accent ?: [UIColor systemBlueColor];
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _label.frame = CGRectInset(self.contentView.bounds, 16.0, 0);
}

- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    [super setHighlighted:highlighted animated:animated];
    self.contentView.backgroundColor = highlighted ? [UIColor tertiarySystemFillColor] : [UIColor clearColor];
}
@end
