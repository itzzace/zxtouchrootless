//
//  ScriptListTableCell.m
//  zxtouch
//
//  Created by Jason on 2020/12/14.
//

#import "ScriptListTableCell.h"
#import "Socket.h"
#import "Util.h"

@implementation ScriptListTableCell
{
    NSString* filePath;
    BOOL isRunning;
    UILabel *detailLabel;
}

- (UIImage *)symbolNamed:(NSString *)symbolName fallback:(NSString *)fallbackName {
    UIImage *image = nil;
    if (@available(iOS 13.0, *)) {
        image = [UIImage systemImageNamed:symbolName];
    }
    if (!image) {
        image = [UIImage imageNamed:fallbackName];
    }
    return image;
}

- (UIImageView *)activeIconView {
    return self.iconImage ?: self.imageView;
}

- (void)awakeFromNib {
    [super awakeFromNib];
    self.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    self.contentView.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    self.scriptTitle.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    self.scriptTitle.textColor = [UIColor labelColor];

    UIImageView *icon = [self activeIconView];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.tintColor = [UIColor colorNamed:@"AccentColor"];

    UIImage *playImage = [self symbolNamed:@"play.circle.fill" fallback:@"play-icon"];
    [_playButton setBackgroundImage:nil forState:UIControlStateNormal];
    [_playButton setImage:playImage forState:UIControlStateNormal];
    _playButton.tintColor = [UIColor systemGreenColor];
    _playButton.backgroundColor = [UIColor clearColor];
    // Long names end before the play button instead of running under it.
    [self.scriptTitle setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [self.scriptTitle.trailingAnchor constraintLessThanOrEqualToAnchor:_playButton.leadingAnchor constant:-10].active = YES;

    for (UIView *view in self.contentView.subviews) {
        if ([view isKindOfClass:[UIButton class]] && view != _playButton) {
            UIButton *button = (UIButton *)view;
            [button setTitle:@"" forState:UIControlStateNormal];
            [button setBackgroundImage:nil forState:UIControlStateNormal];
            [button setImage:[self symbolNamed:@"ellipsis.circle" fallback:@"gearshape"] forState:UIControlStateNormal];
            button.tintColor = [UIColor secondaryLabelColor];
            button.backgroundColor = [UIColor clearColor];
            button.showsMenuAsPrimaryAction = YES;
            _moreButton = button;
        }
    }
}

- (IBAction)playButtonClick:(id)sender {
    _playButton.enabled = NO;
    __weak typeof(self) weakSelf = self;
    void (^finished)(NSString *) = ^(NSString *error) {
        ScriptListTableCell *cell = weakSelf;
        if (!cell) return;
        cell.playButton.enabled = YES;
        if (error) [Util showAlertBoxWithOneOption:cell.parentViewController title:@"Error" message:error buttonString:@"OK"];
        if (cell.changed) cell.changed();
    };
    if (isRunning) [ZXScriptStatus stop:finished];
    else [ZXScriptStatus play:filePath completion:finished];
}

- (void)setRunning:(BOOL)running detail:(NSString *)detail active:(BOOL)active {
    isRunning = running;
    [_playButton setImage:[self symbolNamed:running ? @"stop.circle.fill" : @"play.circle.fill" fallback:@"play-icon"] forState:UIControlStateNormal];
    _playButton.tintColor = running ? [UIColor colorNamed:@"AccentColor"] : [UIColor systemGreenColor];
    _playButton.accessibilityLabel = running ? @"Stop" : @"Play";

    NSString *name = [filePath lastPathComponent];
    if ([name.pathExtension isEqualToString:@"bdl"]) name = name.stringByDeletingPathExtension;
    _scriptTitle.text = name;

    if (!detailLabel) {
        detailLabel = [[UILabel alloc] init];
        detailLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
        detailLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:detailLabel];
        [NSLayoutConstraint activateConstraints:@[
            [detailLabel.leadingAnchor constraintEqualToAnchor:_scriptTitle.leadingAnchor],
            [detailLabel.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor constant:11],
            [detailLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_playButton.leadingAnchor constant:-10],
        ]];
    }
    detailLabel.text = detail;
    detailLabel.textColor = active ? [UIColor systemGreenColor] : [UIColor secondaryLabelColor];
    // Makes room for the second line.
    _scriptTitle.transform = detail ? CGAffineTransformMakeTranslation(0, -9) : CGAffineTransformIdentity;
}

- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    [super setSelected:selected animated:animated];

    // Configure the view for the selected state
}

- (void) setTitle:(NSString*)title{
    _scriptTitle.text = title;
}

- (void) hideButton{
    [_playButton setHidden:YES];
}

- (void) showButton{
    [_playButton setHidden:NO];
}

- (void) setPropertyWithPath:(NSString*)path{
    filePath = path;
    isRunning = NO;
    
    BOOL isDir = NO;
    NSString *name = [path lastPathComponent];
    _scriptTitle.text = [name.pathExtension isEqualToString:@"bdl"] ? name.stringByDeletingPathExtension : name;
    [self showButton];

    if ([[path pathExtension] isEqualToString:@"bdl"]) // is script. can play
    {
        NSString *entry = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"info.plist"]][@"Entry"];
        NSString *entryExtension = [[entry pathExtension] lowercaseString];
        UIImage *icon = nil;
        UIColor *tint = [UIColor colorNamed:@"AccentColor"];
        if ([entryExtension isEqualToString:@"raw"]) {
            icon = [self symbolNamed:@"waveform.path.ecg" fallback:@"script-icon"];
            tint = [UIColor systemOrangeColor];
        } else if ([entryExtension isEqualToString:@"py"]) {
            icon = [self symbolNamed:@"chevron.left.forwardslash.chevron.right" fallback:@"script-icon"];
            tint = [UIColor colorNamed:@"AccentColor"];
        } else {
            icon = [self symbolNamed:@"play.square.stack" fallback:@"script-icon"];
        }
        [[self activeIconView] setImage:icon];
        [self activeIconView].tintColor = tint;
        
        return;
    }
    
    [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDir];
    [self hideButton];

    if (!isDir)
    {
        NSString *extension = [[path pathExtension] lowercaseString];
        if ([extension isEqualToString:@"py"]) {
            [[self activeIconView] setImage:[self symbolNamed:@"chevron.left.forwardslash.chevron.right" fallback:@"normal-file-icon"]];
            [self activeIconView].tintColor = [UIColor colorNamed:@"AccentColor"];
        } else if ([extension isEqualToString:@"raw"]) {
            [[self activeIconView] setImage:[self symbolNamed:@"waveform.path.ecg" fallback:@"normal-file-icon"]];
            [self activeIconView].tintColor = [UIColor systemOrangeColor];
        } else if ([extension isEqualToString:@"md"] || [extension isEqualToString:@"markdown"]) {
            [[self activeIconView] setImage:[self symbolNamed:@"doc.richtext" fallback:@"normal-file-icon"]];
            [self activeIconView].tintColor = [UIColor systemPurpleColor];
        } else if ([extension isEqualToString:@"png"] || [extension isEqualToString:@"jpg"] || [extension isEqualToString:@"jpeg"] || [extension isEqualToString:@"gif"]) {
            [[self activeIconView] setImage:[self symbolNamed:@"photo" fallback:@"normal-file-icon"]];
            [self activeIconView].tintColor = [UIColor systemTealColor];
        } else {
            [[self activeIconView] setImage:[self symbolNamed:@"doc" fallback:@"normal-file-icon"]];
            [self activeIconView].tintColor = [UIColor secondaryLabelColor];
        }
    }
    else
    {
        [[self activeIconView] setImage:[self symbolNamed:@"folder.fill" fallback:@"folder-icon"]];
        [self activeIconView].tintColor = [UIColor colorNamed:@"AccentColor"];
    }
}

@end
