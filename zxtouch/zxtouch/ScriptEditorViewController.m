//
//  ScriptEditorViewController.m
//  zxtouch
//
//  Created by Jason on 2020/12/17.
//

#import "ScriptEditorViewController.h"
#import "Config.h"
#import "Util.h"

@interface ScriptEditorViewController ()

@end

@implementation ScriptEditorViewController
{
    NSString *currentFilePath;
    BOOL isSaveButtonShown;
    BOOL isApplyingHighlight;

    NSString *bundlePath;      // set when this file is the one the script runs
    UIBarButtonItem *runButton;
    UIView *outputPanel;
    UILabel *outputTitle;
    UITextView *outputText;
    NSTimer *outputTimer;
    unsigned long long logStart;
    BOOL running, startedHere, stoppedHere;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    // Do any additional setup after loading the view.
    
    NSString* content = [NSString stringWithContentsOfFile:currentFilePath
                                                  encoding:NSUTF8StringEncoding
                                                     error:NULL];
    _textInput.text = content;
    _textInput.font = [UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightRegular];
    _textInput.autocorrectionType = UITextAutocorrectionTypeNo;
    _textInput.autocapitalizationType = UITextAutocapitalizationTypeNone;
    [self applySyntaxHighlightingPreservingSelection:NO];
    isSaveButtonShown = NO;
    [self findBundle];
    [self updateButtons];
}

- (void) setFile:(NSString*)file {
    currentFilePath = [file stringByStandardizingPath];
}

- (void) showSaveButton {
    if (isSaveButtonShown) return;
    isSaveButtonShown = YES;
    [self updateButtons];
}

- (void) hideSaveButton {
    if (!isSaveButtonShown) return;
    isSaveButtonShown = NO;
    [self updateButtons];
}

- (void)updateButtons {
    NSMutableArray *items = [NSMutableArray array];
    if (bundlePath) {
        runButton = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:running ? @"stop.fill" : @"play.fill"]
            style:UIBarButtonItemStylePlain target:self action:@selector(runOrStop)];
        runButton.accessibilityLabel = running ? @"Stop" : @"Run";
        runButton.tintColor = running ? [UIColor colorNamed:@"AccentColor"] : [UIColor systemGreenColor];
        [items addObject:runButton];
    }
    if ([currentFilePath.pathExtension.lowercaseString isEqualToString:@"py"]) {
        UIBarButtonItem *insert = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"plus"] menu:[self insertMenu]];
        insert.accessibilityLabel = @"Insert a command";
        [items addObject:insert];
    }
    if (isSaveButtonShown) [items addObject:[[UIBarButtonItem alloc] initWithTitle:@"Save" style:UIBarButtonItemStylePlain target:self action:@selector(saveFile)]];
    [self.navigationItem setRightBarButtonItems:items animated:YES];
}

#pragma mark - Inserting commands

- (UIMenu *)insertMenu {
    NSArray *groups = @[
        @[@"Tap and swipe", @"hand.tap", @[
            @[@"Tap", @"device.tap(390, 844)"],
            @[@"Press and hold", @"device.tap(390, 844, duration=1)"],
            @[@"Swipe", @"device.swipe(600, 2000, 600, 800)"],
            @[@"Press a button", @"device.press_button(\"home\")"],
            @[@"Type text", @"device.insert_text(\"hello\")"]]],
        @[@"Find and tap", @"viewfinder", @[
            @[@"Tap text", @"device.tap_text(\"Claim\", timeout=10)"],
            @[@"Tap an image", @"device.tap_image(\"button.png\", timeout=10)"],
            @[@"Tap a color", @"device.tap_color(\"#ff3b30\", timeout=10)"],
            @[@"If text is there", @"if device.find_text(\"Claim\"):\n    print(\"found it\")"],
            @[@"If an image is there", @"if device.find_image(\"button.png\"):\n    print(\"found it\")"]]],
        @[@"Wait and repeat", @"clock.arrow.circlepath", @[
            @[@"Wait a second", @"time.sleep(1)", @"import time"],
            @[@"Wait for text", @"device.wait_for_text(\"Done\", timeout=30)"],
            @[@"Repeat 10 times", @"for i in range(10):\n    print(i)"],
            @[@"Repeat until stopped", @"while True:\n    time.sleep(1)", @"import time"],
            @[@"Keep the screen on", @"device.keep_awake()"]]],
        @[@"Apps and device", @"square.grid.2x2", @[
            @[@"Open an app", @"device.open_app(\"com.apple.Preferences\")"],
            @[@"Close an app", @"device.close_app(\"com.apple.Preferences\")"],
            @[@"Open a link", @"device.open_url(\"https://example.com\")"],
            @[@"Unlock", @"device.unlock()"],
            @[@"Lock", @"device.lock()"]]],
        @[@"Messages", @"text.bubble", @[
            @[@"Show an alert", @"device.show_alert_box(\"Title\", \"Message\", 3)"],
            @[@"Ask several things", @"answers = device.ask_form(\"Settings\", {\"Name\": \"\", \"Runs\": 10, \"Sound\": True})"],
            @[@"Play a sound", @"device.play_sound(\"ding.mp3\")"],
            @[@"Write to the log", @"print(\"hello\")"]]],
    ];
    __weak typeof(self) weakSelf = self;
    NSMutableArray *menus = [NSMutableArray array];
    for (NSArray *group in groups) {
        NSMutableArray *commands = [NSMutableArray array];
        for (NSArray *command in group[2]) {
            [commands addObject:[UIAction actionWithTitle:command[0] image:nil identifier:nil handler:^(UIAction *action) {
                [weakSelf insertCommand:command[1] needing:command.count > 2 ? command[2] : nil];
            }]];
        }
        [menus addObject:[UIMenu menuWithTitle:group[0] image:[UIImage systemImageNamed:group[1]] identifier:nil options:0 children:commands]];
    }
    return [UIMenu menuWithTitle:@"" children:menus];
}

- (void)putText:(NSString *)text at:(NSRange)range {
    UITextPosition *start = [_textInput positionFromPosition:_textInput.beginningOfDocument offset:range.location];
    UITextPosition *end = [_textInput positionFromPosition:start offset:range.length];
    // This way it can be undone.
    if (start && end) [_textInput replaceRange:[_textInput textRangeFromPosition:start toPosition:end] withText:text];
}

- (NSRange)find:(NSString *)pattern in:(NSString *)script {
    return [script rangeOfString:pattern options:NSRegularExpressionSearch];
}

// Goes on a line of its own, lined up with the line the cursor is on. Also adds
// what the command needs to work, if the script does not have it yet.
- (void)insertCommand:(NSString *)command needing:(NSString *)import {
    NSString *script = _textInput.text ?: @"";
    NSRange client = [self find:@"(?m)^(from zxtouch\\.client import .*|import zxtouch.*)$" in:script];
    BOOL needsDevice = [command containsString:@"device."] && [self find:@"(?m)^\\s*device\\s*=" in:script].location == NSNotFound;
    BOOL needsImport = import && [self find:[NSString stringWithFormat:@"(?m)^%@\\b", import] in:script].location == NSNotFound;

    NSUInteger cursor = MIN(NSMaxRange(_textInput.selectedRange), script.length);
    // Above the import there is no device yet.
    if (client.location != NSNotFound && cursor <= NSMaxRange(client)) cursor = script.length;
    NSRange line = [script lineRangeForRange:NSMakeRange(cursor, 0)];
    NSString *current = [script substringWithRange:line];
    NSUInteger end = NSMaxRange(line) - ([current hasSuffix:@"\n"] ? 1 : 0);
    NSString *bare = [current stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *indent = [current substringToIndex:[self find:@"^[ \\t]*" in:current].length];
    if (bare.length == 0 && line.location > 0) {
        // An empty line right below "while True:" belongs inside it.
        NSString *above = [script substringWithRange:[script lineRangeForRange:NSMakeRange(line.location - 1, 0)]];
        if ([[above stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] hasSuffix:@":"]) {
            NSString *inside = [[above substringToIndex:[self find:@"^[ \\t]*" in:above].length] stringByAppendingString:@"    "];
            if (inside.length > indent.length) indent = inside;
        }
    }
    if ([bare hasSuffix:@":"]) indent = [indent stringByAppendingString:@"    "];
    NSString *text = [indent stringByAppendingString:[command stringByReplacingOccurrencesOfString:@"\n" withString:[@"\n" stringByAppendingString:indent]]];
    NSRange place = bare.length ? NSMakeRange(end, 0) : NSMakeRange(line.location, end - line.location);
    if (bare.length) text = [@"\n" stringByAppendingString:text];

    // From the bottom up, so the places further up stay right.
    [self putText:text at:place];
    NSUInteger after = place.location + text.length;
    if (needsDevice) {
        NSString *create = @"device = zxtouch(\"127.0.0.1\")";
        BOOL hasClient = client.location != NSNotFound;
        NSString *setUp = hasClient ? [@"\n\n" stringByAppendingString:create] : [NSString stringWithFormat:@"from zxtouch.client import zxtouch\n\n%@\n\n", create];
        [self putText:setUp at:NSMakeRange(hasClient ? NSMaxRange(client) : 0, 0)];
        after += setUp.length;
    }
    if (needsImport) {
        NSString *first = [import stringByAppendingString:@"\n"];
        [self putText:first at:NSMakeRange(0, 0)];
        after += first.length;
    }
    _textInput.selectedRange = NSMakeRange(MIN(after, _textInput.text.length), 0);
    [_textInput becomeFirstResponder];
    [_textInput scrollRangeToVisible:_textInput.selectedRange];
}

#pragma mark - Running

// Only the file a script starts from can be run.
- (void)findBundle {
    NSString *folder = [currentFilePath stringByDeletingLastPathComponent];
    if (![folder.pathExtension isEqualToString:@"bdl"]) return;
    NSString *entry = [NSDictionary dictionaryWithContentsOfFile:[folder stringByAppendingPathComponent:@"info.plist"]][@"Entry"];
    if ([entry isKindOfClass:[NSString class]] && [entry isEqualToString:currentFilePath.lastPathComponent] && [entry.pathExtension.lowercaseString isEqualToString:@"py"]) bundlePath = folder;
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [outputTimer invalidate];
    outputTimer = nil;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (outputPanel) [self startWatching];
}

- (void)startWatching {
    [outputTimer invalidate];
    __weak typeof(self) weakSelf = self;
    outputTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer) { [weakSelf refreshOutput]; }];
}

- (void)runOrStop {
    if (running) {
        stoppedHere = YES;
        [ZXScriptStatus stop:^(NSString *error) { [self refreshOutput]; }];
        return;
    }
    [self.view endEditing:YES];
    if (isSaveButtonShown) {
        [self saveFile];
        if (isSaveButtonShown) return; // the save failed and said why
    }
    [self showOutputPanel];
    logStart = [[[NSFileManager defaultManager] attributesOfItemAtPath:RUNTIME_OUTPUT_PATH error:nil] fileSize];
    outputText.attributedText = nil;
    outputTitle.text = @"Starting";
    outputTitle.textColor = [UIColor secondaryLabelColor];
    startedHere = NO;
    stoppedHere = NO;
    [ZXScriptStatus play:bundlePath completion:^(NSString *error) {
        if (error) {
            self->outputTitle.text = @"Could not run";
            self->outputTitle.textColor = [UIColor systemOrangeColor];
            self->outputText.attributedText = [self outputString:error];
            return;
        }
        self->startedHere = YES;
        [self startWatching];
        [self refreshOutput];
    }];
}

- (NSAttributedString *)outputString:(NSString *)text {
    return [[NSAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular], NSForegroundColorAttributeName: [UIColor labelColor] }];
}

// The part of the log written since Run was tapped, without the time stamps.
- (NSString *)newOutput {
    NSFileHandle *file = [NSFileHandle fileHandleForReadingAtPath:RUNTIME_OUTPUT_PATH];
    if (!file) return @"";
    unsigned long long end = [file seekToEndOfFile];
    if (end < logStart) logStart = 0; // the log was cleared
    unsigned long long limit = 128 * 1024;
    [file seekToFileOffset:end - logStart > limit ? end - limit : logStart];
    NSData *data = [file readDataToEndOfFile];
    [file closeFile];
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding];
    NSRegularExpression *stamp = [NSRegularExpression regularExpressionWithPattern:@"^\\d\\d-\\d\\d-\\d{4} \\d\\d:\\d\\d:\\d\\d: (Start running script\\. Script path: .*\\n?)?" options:NSRegularExpressionAnchorsMatchLines error:nil];
    return [stamp stringByReplacingMatchesInString:text options:0 range:NSMakeRange(0, text.length) withTemplate:@""];
}

- (void)refreshOutput {
    [ZXScriptStatus fetch:^(ZXScriptStatus *status) {
        BOOL now = status.running && [status.path isEqualToString:self->bundlePath];
        if (now != self->running) {
            self->running = now;
            [self updateButtons];
        }
        if (!self->startedHere) return;
        NSString *output = [self newOutput];
        BOOL failed = !self->stoppedHere && ([output containsString:@"Traceback (most recent call last)"] || [output containsString:@"SyntaxError:"]);
        NSString *title = now ? status.text : (self->stoppedHere ? @"Stopped" : (failed ? @"Stopped with an error" : @"Finished"));
        self->outputTitle.text = title;
        self->outputTitle.textColor = failed ? [UIColor systemOrangeColor] : (now ? [UIColor systemGreenColor] : [UIColor secondaryLabelColor]);
        if (output.length == 0) output = now ? @"" : @"No output. Use print() to show something here.";
        if (![self->outputText.text isEqualToString:output]) {
            self->outputText.attributedText = [self outputString:output];
            [self->outputText scrollRangeToVisible:NSMakeRange(output.length, 0)];
        }
    }];
}

- (void)showOutputPanel {
    if (outputPanel) return;
    outputPanel = [[UIView alloc] init];
    outputPanel.backgroundColor = [UIColor secondarySystemBackgroundColor];
    outputPanel.layer.cornerRadius = 20;
    outputPanel.layer.cornerCurve = kCACornerCurveContinuous;
    outputPanel.clipsToBounds = YES;
    outputTitle = [[UILabel alloc] init];
    outputTitle.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setImage:[UIImage systemImageNamed:@"xmark"] forState:UIControlStateNormal];
    close.tintColor = [UIColor secondaryLabelColor];
    close.accessibilityLabel = @"Close output";
    [close addTarget:self action:@selector(closeOutput) forControlEvents:UIControlEventTouchUpInside];
    outputText = [[UITextView alloc] init];
    outputText.editable = NO;
    outputText.backgroundColor = [UIColor clearColor];
    outputText.textContainerInset = UIEdgeInsetsMake(0, 11, 12, 11);
    for (UIView *view in @[outputTitle, close, outputText]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [outputPanel addSubview:view];
    }
    outputPanel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:outputPanel];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [outputPanel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:12],
        [outputPanel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-12],
        [outputPanel.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8],
        [outputPanel.heightAnchor constraintEqualToAnchor:safe.heightAnchor multiplier:0.36],
        [outputTitle.leadingAnchor constraintEqualToAnchor:outputPanel.leadingAnchor constant:16],
        [outputTitle.centerYAnchor constraintEqualToAnchor:close.centerYAnchor],
        [outputTitle.trailingAnchor constraintLessThanOrEqualToAnchor:close.leadingAnchor],
        [close.topAnchor constraintEqualToAnchor:outputPanel.topAnchor],
        [close.trailingAnchor constraintEqualToAnchor:outputPanel.trailingAnchor],
        [close.widthAnchor constraintEqualToConstant:48],
        [close.heightAnchor constraintEqualToConstant:44],
        [outputText.topAnchor constraintEqualToAnchor:close.bottomAnchor],
        [outputText.leadingAnchor constraintEqualToAnchor:outputPanel.leadingAnchor],
        [outputText.trailingAnchor constraintEqualToAnchor:outputPanel.trailingAnchor],
        [outputText.bottomAnchor constraintEqualToAnchor:outputPanel.bottomAnchor],
    ]];
    [self.view layoutIfNeeded];
    // Keep the last lines of code reachable above the panel.
    UIEdgeInsets inset = _textInput.contentInset;
    inset.bottom = outputPanel.bounds.size.height + 16;
    _textInput.contentInset = inset;
}

- (void)closeOutput {
    [outputPanel removeFromSuperview];
    outputPanel = nil;
    UIEdgeInsets inset = _textInput.contentInset;
    inset.bottom = 0;
    _textInput.contentInset = inset;
    if (!running) { [outputTimer invalidate]; outputTimer = nil; }
}

- (void)textViewDidChange:(UITextView *)textView {
    if (isApplyingHighlight) return;
    [self applySyntaxHighlightingPreservingSelection:YES];
    [self showSaveButton];
}

- (void)applyColor:(UIColor *)color pattern:(NSString *)pattern options:(NSRegularExpressionOptions)options inString:(NSString *)content attributedString:(NSMutableAttributedString *)attributed {
    NSError *error = nil;
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:options error:&error];
    if (error) return;

    NSRange fullRange = NSMakeRange(0, content.length);
    [regex enumerateMatchesInString:content options:0 range:fullRange usingBlock:^(NSTextCheckingResult *result, NSMatchingFlags flags, BOOL *stop) {
        if (result.range.location != NSNotFound && NSMaxRange(result.range) <= attributed.length) {
            [attributed addAttribute:NSForegroundColorAttributeName value:color range:result.range];
        }
    }];
}

- (void)applySyntaxHighlightingPreservingSelection:(BOOL)preserveSelection {
    NSString *content = _textInput.text ?: @"";
    NSString *extension = [[currentFilePath pathExtension] lowercaseString];
    NSRange selectedRange = _textInput.selectedRange;
    UIColor *baseColor = UIColor.labelColor ?: UIColor.blackColor;
    UIFont *font = _textInput.font ?: [UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightRegular];
    NSMutableAttributedString *highlighted = [[NSMutableAttributedString alloc] initWithString:content attributes:@{
        NSFontAttributeName: font,
        NSForegroundColorAttributeName: baseColor
    }];

    if ([extension isEqualToString:@"py"]) {
        [self applyColor:[UIColor systemGreenColor] pattern:@"#.*$" options:NSRegularExpressionAnchorsMatchLines inString:content attributedString:highlighted];
        [self applyColor:[UIColor systemRedColor] pattern:@"(@?\\\"\\\"\\\"[\\s\\S]*?\\\"\\\"\\\"|@?'''[\\s\\S]*?'''|\\\"([^\\\"\\\\]|\\\\.)*\\\"|'([^'\\\\]|\\\\.)*')" options:0 inString:content attributedString:highlighted];
        [self applyColor:[UIColor systemPurpleColor] pattern:@"\\b(False|None|True|and|as|assert|async|await|break|class|continue|def|del|elif|else|except|finally|for|from|global|if|import|in|is|lambda|nonlocal|not|or|pass|raise|return|try|while|with|yield)\\b" options:0 inString:content attributedString:highlighted];
        [self applyColor:[UIColor systemOrangeColor] pattern:@"\\b[0-9]+(\\.[0-9]+)?\\b" options:0 inString:content attributedString:highlighted];
    } else if ([extension isEqualToString:@"raw"]) {
        [self applyColor:[UIColor systemBlueColor] pattern:@"^\\d{2}" options:NSRegularExpressionAnchorsMatchLines inString:content attributedString:highlighted];
        [self applyColor:[UIColor systemOrangeColor] pattern:@"\\b\\d+(\\.\\d+)?\\b" options:0 inString:content attributedString:highlighted];
    } else if ([extension isEqualToString:@"md"] || [extension isEqualToString:@"markdown"]) {
        [self applyColor:[UIColor systemPurpleColor] pattern:@"^#{1,6} .*$" options:NSRegularExpressionAnchorsMatchLines inString:content attributedString:highlighted];
        [self applyColor:[UIColor systemBlueColor] pattern:@"`[^`]+`" options:0 inString:content attributedString:highlighted];
        [self applyColor:[UIColor systemGreenColor] pattern:@"\\[[^\\]]+\\]\\([^\\)]+\\)" options:0 inString:content attributedString:highlighted];
    }

    isApplyingHighlight = YES;
    _textInput.attributedText = highlighted;
    if (preserveSelection && NSMaxRange(selectedRange) <= _textInput.text.length) {
        _textInput.selectedRange = selectedRange;
    }
    isApplyingHighlight = NO;
}

- (void) saveFile {
    NSError *err = nil;
    [[_textInput text] writeToFile:currentFilePath atomically:YES encoding:NSUTF8StringEncoding error:&err];
    
    if (err)
    {
        NSLog(@"Error while saving file. Error: %@", err);
        UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Error"
                                       message:[NSString stringWithFormat:@"Error saving file. Error message: %@", err]
                                       preferredStyle:UIAlertControllerStyleAlert];
         
        UIAlertAction* defaultAction = [UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault
           handler:^(UIAlertAction * action) {}];
         
        [alert addAction:defaultAction];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    [self hideSaveButton];
}

@end
