//
//  ScriptListViewController.m
//  zxtouch
//
//  Created by Jason on 2020/12/14.
//

#import "ScriptListViewController.h"
#import "ScriptListTableCell.h"
#import "ScriptEditorViewController.h"
#import "RecordingEditorViewController.h"
#import "LogViewController.h"
#import "ScriptManagement/AdderPopOverViewController.h"
#import "ImageViewerViewController.h"
#include "Config.h"
#import "ScriptPlaySettings/PlaySettingsNavigationController.h"
#import "ScriptPlaySettings/ScheduleViewController.h"
#import "ScriptSchedule.h"
#import "Util.h"

@interface ScriptListViewController ()

@end

@implementation ScriptListViewController
{
    NSMutableArray *scriptList;
    NSString *currentFolder;
    UIRefreshControl *refreshControl;
    AdderPopOverViewController *adder;
    NSTimer *statusTimer;
    ZXScriptStatus *status;
    NSDictionary<NSString *, NSDictionary *> *schedule;
}


- (void) setFolder:(NSString*)folder {
    currentFolder = [folder stringByStandardizingPath];
}

- (UIModalPresentationStyle) adaptivePresentationStyleForPresentationController: (UIPresentationController * ) controller {
    return UIModalPresentationNone;
}

- (IBAction)logButtonClick:(id)sender {
    

    LogViewController *logEditorViewController = [[LogViewController alloc] initWithNibName: @"LogViewController" bundle: nil];
    
    logEditorViewController.title = @"Log";
    //[logEditorViewController setFile:RUNTIME_OUTPUT_PATH];

    [self presentViewController:logEditorViewController animated:YES completion:nil];
     

}

- (UIMenu *)addMenu {
    if (!adder) {
        adder = [[AdderPopOverViewController alloc] init];
        [adder setUpperLevelViewController:self];
    }
    __weak typeof(self) weakSelf = self;
    UIAction *(^item)(NSString *, NSString *, SEL) = ^(NSString *key, NSString *symbol, SEL action) {
        return [UIAction actionWithTitle:NSLocalizedString(key, nil) image:[UIImage systemImageNamed:symbol] identifier:nil handler:^(UIAction *sender) {
            ScriptListViewController *list = weakSelf;
            if (!list) return;
            [list->adder setFolder:list->currentFolder];
            [UIApplication.sharedApplication sendAction:action to:list->adder from:sender forEvent:nil];
        }];
    };
    UIMenu *import = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[
        item(@"importImage", @"photo", @selector(importImageButtonClick:)),
        item(@"importFile", @"square.and.arrow.down", @selector(importFileButtonClick:)),
    ]];
    return [UIMenu menuWithTitle:@"" children:@[
        item(@"newScript", @"chevron.left.forwardslash.chevron.right", @selector(createScriptButtonClick:)),
        item(@"newFolder", @"folder.badge.plus", @selector(createFolderButtonClick:)),
        import,
    ]];
}


- (NSMutableArray*) updateScriptList {
    NSMutableArray *scriptList = [[NSMutableArray alloc] init];

    if (!currentFolder)
        currentFolder = SCRIPTS_PATH;

    [self insertFileListIntoArray:scriptList fromPath:currentFolder];

    // add scripts from documents list
    return scriptList;
}

- (BOOL) insertFileListIntoArray:(NSMutableArray*)arr fromPath:(NSString*) path {
    NSError *err = nil;
    
    NSArray* files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:path error:&err];
    
    if (err)
    {
        NSLog(@"Error happens while getting files list. Error info: %@", err);
        return NO;
    }
    
    
    // Folders first, then everything else, both in the order Files would use.
    NSMutableArray *folders = [NSMutableArray array], *others = [NSMutableArray array];
    // Compared without the extension, so "Taps" comes before "Taps 2".
    files = [files sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) {
        NSComparisonResult order = [a.stringByDeletingPathExtension localizedStandardCompare:b.stringByDeletingPathExtension];
        return order ?: [a localizedStandardCompare:b];
    }];
    for (NSString *fileName in files)
    {
        if ([fileName hasPrefix:@"."]) continue;
        // Not joined with "/" by hand: a doubled slash would stop Play Settings,
        // which are stored by path, from being found.
        NSString *filePath = [path stringByAppendingPathComponent:fileName];
        BOOL isDir = NO;
        [[NSFileManager defaultManager] fileExistsAtPath:filePath isDirectory:&isDir];
        [(isDir && ![fileName.pathExtension isEqualToString:@"bdl"] ? folders : others) addObject:filePath];
    }
    [arr addObjectsFromArray:folders];
    [arr addObjectsFromArray:others];

    return YES;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.title.length ? self.title : @"Scripts";
    if (@available(iOS 11.0, *)) {
        self.navigationController.navigationBar.prefersLargeTitles = YES;
        self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAutomatic;
    }
    self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self._scriptListTableView.backgroundColor = [UIColor systemGroupedBackgroundColor];
    self._scriptListTableView.rowHeight = 56;
    self._scriptListTableView.separatorInset = UIEdgeInsetsMake(0, 70, 0, 16);
    self._scriptListTableView.tableFooterView = [[UIView alloc] init];
    
    if (![[NSUserDefaults standardUserDefaults] boolForKey:@"notifyDoubleClickVolumnBtn"])
    {
        
        UIAlertController* alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"prompt", nil)
                                                                       message:NSLocalizedString(@"showPopUpWindow", nil)
                                       preferredStyle:UIAlertControllerStyleAlert];
         
        UIAlertAction* defaultAction = [UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault
           handler:^(UIAlertAction * action) {}];
         
        [alert addAction:defaultAction];
        [self presentViewController:alert animated:YES completion:nil];
        
        [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"notifyDoubleClickVolumnBtn"];
        [[NSUserDefaults standardUserDefaults] synchronize];
    }
    
    scriptList = [self updateScriptList];
    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"plus"] menu:[self addMenu]];
    add.accessibilityLabel = @"Add";
    self.navigationItem.rightBarButtonItem = add;

    refreshControl = [[UIRefreshControl alloc]init];
    [refreshControl addTarget:self action:@selector(refreshTable) forControlEvents:UIControlEventValueChanged];
    self._scriptListTableView.refreshControl = refreshControl;
    [self updateReadmeHeader];
    
    if (![currentFolder isEqualToString:SCRIPTS_PATH])
    {
        self.navigationItem.leftBarButtonItems = nil;
    }
}

- (void)updateReadmeHeader {
    NSString *readmePath = [currentFolder stringByAppendingPathComponent:@"README.md"];
    if (!currentFolder || ![[NSFileManager defaultManager] fileExistsAtPath:readmePath]) {
        self._scriptListTableView.tableHeaderView = nil;
        return;
    }

    NSString *readme = [NSString stringWithContentsOfFile:readmePath encoding:NSUTF8StringEncoding error:nil];
    if (readme.length == 0) {
        self._scriptListTableView.tableHeaderView = nil;
        return;
    }

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self._scriptListTableView.bounds.size.width, 1)];
    header.backgroundColor = UIColor.systemGroupedBackgroundColor;

    UILabel *title = [[UILabel alloc] init];
    title.translatesAutoresizingMaskIntoConstraints = NO;
    title.text = @"README";
    title.font = [UIFont boldSystemFontOfSize:15];
    title.textColor = UIColor.secondaryLabelColor;

    UITextView *preview = [[UITextView alloc] init];
    preview.translatesAutoresizingMaskIntoConstraints = NO;
    preview.text = readme;
    preview.editable = NO;
    preview.scrollEnabled = NO;
    preview.font = [UIFont systemFontOfSize:14];
    preview.textColor = UIColor.labelColor;
    preview.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    preview.layer.cornerRadius = 8;
    preview.textContainerInset = UIEdgeInsetsMake(10, 10, 10, 10);

    [header addSubview:title];
    [header addSubview:preview];

    CGFloat width = self._scriptListTableView.bounds.size.width;
    CGFloat previewWidth = MAX(width - 32, 100);
    CGSize previewSize = [preview sizeThatFits:CGSizeMake(previewWidth, CGFLOAT_MAX)];
    CGFloat previewHeight = MIN(MAX(previewSize.height, 72), 240);
    header.frame = CGRectMake(0, 0, width, previewHeight + 50);

    [NSLayoutConstraint activateConstraints:@[
        [title.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:16],
        [title.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-16],
        [title.topAnchor constraintEqualToAnchor:header.topAnchor constant:12],
        [preview.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:16],
        [preview.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-16],
        [preview.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:6],
        [preview.heightAnchor constraintEqualToConstant:previewHeight]
    ]];

    self._scriptListTableView.tableHeaderView = header;
}


#pragma mark - Running scripts

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self updateStatus];
    [statusTimer invalidate];
    __weak typeof(self) weakSelf = self;
    statusTimer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) { [weakSelf updateStatus]; }];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [statusTimer invalidate];
    statusTimer = nil;
}

- (void)updateStatus {
    __weak typeof(self) weakSelf = self;
    [ZXScriptStatus fetch:^(ZXScriptStatus *latest) {
        ScriptListViewController *list = weakSelf;
        if (!list) return;
        list->status = latest;
        list->schedule = ZXScheduleRead();
        for (NSIndexPath *indexPath in list._scriptListTableView.indexPathsForVisibleRows) {
            ScriptListTableCell *cell = [list._scriptListTableView cellForRowAtIndexPath:indexPath];
            if (indexPath.row < list->scriptList.count) [list showStatusInCell:cell path:list->scriptList[indexPath.row]];
        }
    }];
}

- (void)showStatusInCell:(ScriptListTableCell *)cell path:(NSString *)path {
    path = path.stringByStandardizingPath;
    BOOL running = status.running && [status.path isEqualToString:path];
    BOOL inside = status.running && [status.path hasPrefix:[path stringByAppendingString:@"/"]];
    NSString *detail = nil;
    if (running) detail = status.text;
    // A folder says which script inside it is running.
    else if (inside) detail = [NSString stringWithFormat:@"%@: %@", status.text, status.path.lastPathComponent.stringByDeletingPathExtension];
    // Otherwise, say when it will run by itself.
    else if (schedule[path]) detail = ZXScheduleText(schedule[path]);
    [cell setRunning:running detail:detail active:running || inside];
}

#pragma mark - The ••• menu

- (UIMenu *)menuForPath:(NSString *)path {
    __weak typeof(self) weakSelf = self;
    UIAction *(^item)(NSString *, NSString *, void (^)(ScriptListViewController *)) = ^(NSString *title, NSString *symbol, void (^run)(ScriptListViewController *)) {
        return [UIAction actionWithTitle:title image:[UIImage systemImageNamed:symbol] identifier:nil handler:^(UIAction *action) {
            if (weakSelf) run(weakSelf);
        }];
    };
    NSMutableArray *items = [NSMutableArray array];
    if ([path.pathExtension isEqualToString:@"bdl"]) {
        [items addObject:item(NSLocalizedString(@"playSettings", nil), @"slider.horizontal.3", ^(ScriptListViewController *list) { [list showPlaySettings:path]; })];
        [items addObject:item(@"Schedule", @"clock", ^(ScriptListViewController *list) { [list showSchedule:path]; })];
    }
    [items addObject:item(NSLocalizedString(@"rename", nil), @"pencil", ^(ScriptListViewController *list) { [list rename:path]; })];
    [items addObject:item(@"Duplicate", @"plus.square.on.square", ^(ScriptListViewController *list) { [list duplicate:path]; })];
    [items addObject:item(@"Share", @"square.and.arrow.up", ^(ScriptListViewController *list) { [list share:path]; })];
    UIAction *remove = item(@"Delete", @"trash", ^(ScriptListViewController *list) { [list askToDelete:path]; });
    remove.attributes = UIMenuElementAttributesDestructive;
    UIMenu *last = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[remove]];
    return [UIMenu menuWithTitle:@"" children:[items arrayByAddingObject:last]];
}

- (void)showError:(NSString *)message {
    [Util showAlertBoxWithOneOption:self title:NSLocalizedString(@"error", nil) message:message buttonString:@"OK"];
}

- (NSString *)displayName:(NSString *)path {
    NSString *name = path.lastPathComponent;
    return [name.pathExtension isEqualToString:@"bdl"] ? name.stringByDeletingPathExtension : name;
}

- (void)showPlaySettings:(NSString *)path {
    UIStoryboard *storyboard = [UIStoryboard storyboardWithName:@"SettingPages" bundle:nil];
    PlaySettingsNavigationController *settings = [storyboard instantiateViewControllerWithIdentifier:@"PlaySettingsNavigationController"];
    [settings setPath:path.stringByStandardizingPath];
    [self presentViewController:settings animated:YES completion:nil];
}

- (void)showSchedule:(NSString *)path {
    __weak typeof(self) weakSelf = self;
    ScheduleViewController *page = [[ScheduleViewController alloc] initWithScript:path saved:^{ [weakSelf updateStatus]; }];
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:page] animated:YES completion:nil];
}

- (void)rename:(NSString *)path {
    NSString *extension = path.pathExtension;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"rename", nil) message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = extension.length ? path.lastPathComponent.stringByDeletingPathExtension : path.lastPathComponent;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    UITextField *field = alert.textFields.firstObject;
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"rename", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = [field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        name = [name stringByReplacingOccurrencesOfString:@"/" withString:@"-"];
        if (extension.length && [name.pathExtension isEqualToString:extension]) name = name.stringByDeletingPathExtension;
        if (name.length == 0 || [name hasPrefix:@"."]) { [self showError:@"Please enter a name."]; return; }
        NSString *target = [path.stringByDeletingLastPathComponent stringByAppendingPathComponent:extension.length ? [name stringByAppendingPathExtension:extension] : name];
        if ([target isEqualToString:path.stringByStandardizingPath] || [target isEqualToString:path]) return;
        if ([[NSFileManager defaultManager] fileExistsAtPath:target]) { [self showError:@"Something with that name already exists."]; return; }
        NSError *error = nil;
        if (![[NSFileManager defaultManager] moveItemAtPath:path toPath:target error:&error]) { [self showError:error.localizedDescription]; return; }
        [self movePlaySettingsFrom:path to:target];
        ZXScheduleMove(path, target);
        [self refreshTable];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

// Repeat settings are stored by path, in the app and in the panel.
- (void)movePlaySettingsFrom:(NSString *)source to:(NSString *)target {
    NSMutableDictionary *config = [NSMutableDictionary dictionaryWithContentsOfFile:SCRIPT_PLAY_CONFIG_PATH];
    if (!config) return;
    NSString *from = source.stringByStandardizingPath, *to = target.stringByStandardizingPath;
    for (NSString *key in @[@"individual_configs", @"panel_options"]) {
        if (![config[key] isKindOfClass:[NSDictionary class]]) continue;
        NSMutableDictionary *moved = [NSMutableDictionary dictionary];
        [config[key] enumerateKeysAndObjectsUsingBlock:^(NSString *path, id value, BOOL *stop) {
            NSString *plain = path.stringByStandardizingPath;
            BOOL inside = [plain isEqualToString:from] || [plain hasPrefix:[from stringByAppendingString:@"/"]];
            moved[inside ? [to stringByAppendingString:[plain substringFromIndex:from.length]] : path] = value;
        }];
        config[key] = moved;
    }
    [config writeToFile:SCRIPT_PLAY_CONFIG_PATH atomically:YES];
}

- (void)duplicate:(NSString *)path {
    NSString *folder = path.stringByDeletingLastPathComponent, *extension = path.pathExtension;
    NSString *base = extension.length ? path.lastPathComponent.stringByDeletingPathExtension : path.lastPathComponent, *target;
    NSInteger number = 2;
    do {
        NSString *name = [NSString stringWithFormat:@"%@ %ld", base, (long)number++];
        target = [folder stringByAppendingPathComponent:extension.length ? [name stringByAppendingPathExtension:extension] : name];
    } while ([[NSFileManager defaultManager] fileExistsAtPath:target]);
    NSError *error = nil;
    if (![[NSFileManager defaultManager] copyItemAtPath:path toPath:target error:&error]) [self showError:error.localizedDescription];
    [self refreshTable];
}

- (void)share:(NSString *)path {
    NSURL *url = [NSURL fileURLWithPath:path];
    BOOL isFolder = NO;
    [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isFolder];
    if (isFolder) {
        // Scripts are folders, so they travel as a zip.
        __block NSURL *zip = nil;
        __block NSError *copyError = nil;
        NSError *error = nil;
        [[[NSFileCoordinator alloc] init] coordinateReadingItemAtURL:url options:NSFileCoordinatorReadingForUploading error:&error byAccessor:^(NSURL *temporary) {
            NSURL *target = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[[self displayName:path] stringByAppendingString:@".zip"]]];
            [[NSFileManager defaultManager] removeItemAtURL:target error:nil];
            if ([[NSFileManager defaultManager] copyItemAtURL:temporary toURL:target error:&copyError]) zip = target;
        }];
        if (!zip) { [self showError:(error ?: copyError).localizedDescription ?: @"Unable to prepare this for sharing."]; return; }
        url = zip;
    }
    UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    NSUInteger row = [scriptList indexOfObject:path];
    UITableViewCell *cell = row == NSNotFound ? nil : [self._scriptListTableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:row inSection:0]];
    sheet.popoverPresentationController.sourceView = cell ?: self.view;
    sheet.popoverPresentationController.sourceRect = (cell ?: self.view).bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)askToDelete:(NSString *)path {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Delete \u201c%@\u201d?", [self displayName:path]]
        message:@"This cannot be undone." preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSError *error = nil;
        if ([[NSFileManager defaultManager] removeItemAtPath:path error:&error]) ZXScheduleMove(path, nil);
        else [self showError:error.localizedDescription];
        [self refreshTable];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)refreshTable {
    scriptList = [self updateScriptList];
    [self updateReadmeHeader];
    [__scriptListTableView reloadData];
    
    [refreshControl endRefreshing];
}


//配置每个section(段）有多少row（行） cell
//默认只有一个section
-(NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section{
    return [scriptList count];
}


//每行显示什么东西
-(UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath{
    //给每个cell设置ID号（重复利用时使用）
    static NSString *cellID = @"ScriptCell";

    //从tableView的一个队列里获取一个cell
    ScriptListTableCell *cell = [tableView dequeueReusableCellWithIdentifier:cellID];

    //判断队列里面是否有这个cell 没有自己创建，有直接使用
    if (cell == nil) {
        //没有,创建一个
        cell = [[ScriptListTableCell alloc]initWithStyle:UITableViewCellStyleDefault reuseIdentifier:cellID];
    }
    cell.parentViewController = self;
    [cell setPropertyWithPath:scriptList[indexPath.row]];
    [self showStatusInCell:cell path:scriptList[indexPath.row]];
    cell.moreButton.menu = [self menuForPath:scriptList[indexPath.row]];
    __weak typeof(self) weakSelf = self;
    cell.changed = ^{ [weakSelf updateStatus]; };
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath{
    BOOL isDir;
    
    NSString *path = scriptList[indexPath.row];
    [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDir];
    
    
    if (isDir)
    {
        if ([[path pathExtension].lowercaseString isEqualToString:@"bdl"]) {
            NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"info.plist"]];
            NSString *entry = [info[@"Entry"] isKindOfClass:[NSString class]] ? info[@"Entry"] : @"";
            if ([entry.pathExtension.lowercaseString isEqualToString:@"raw"]) {
                RecordingEditorViewController *recordingEditor = [[RecordingEditorViewController alloc] initWithScriptBundlePath:path];
                [self.navigationController pushViewController:recordingEditor animated:YES];
                return;
            }
        }
        ScriptListViewController *scriptBundleContentViewController = [self.storyboard instantiateViewControllerWithIdentifier:@"scriptBundleContent"];
        
        
        
        [scriptBundleContentViewController setFolder:path];
        NSString *folderName = [path lastPathComponent];
        scriptBundleContentViewController.title = [folderName.pathExtension isEqualToString:@"bdl"] ? folderName.stringByDeletingPathExtension : folderName;

        [self.navigationController pushViewController:scriptBundleContentViewController animated:YES];
        return;
    }
    
    NSArray *possibleImageExtension = @[@"jpg", @"png", @"JPG", @"PNG", @"jpeg", @"JPEG", @"GIF", @"gif"];

    BOOL isImage = false;
    for (NSString* i in possibleImageExtension)
    {
        if ([[path pathExtension] isEqualToString:i])
        {
            isImage = true;
        }
    }
    
    if (isImage)
    {
        ImageViewerViewController *imageViewerController = [self.storyboard instantiateViewControllerWithIdentifier:@"imageViewer"];
        
        imageViewerController.title = [path lastPathComponent];
        imageViewerController.path = path;
        [self.navigationController pushViewController:imageViewerController animated:YES];
    }
    else
    {
        ScriptEditorViewController *scriptEditorViewController = [self.storyboard instantiateViewControllerWithIdentifier:@"fileContentEditor"];
        
        scriptEditorViewController.title = [path lastPathComponent];
        [scriptEditorViewController setFile:path];
        [self.navigationController pushViewController:scriptEditorViewController animated:YES];
    }
}


// Override to support editing the table view.
- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete) [self askToDelete:scriptList[indexPath.row]];
}

/*
#pragma mark - Navigation

// In a storyboard-based application, you will often want to do a little preparation before navigation
- (void)prepareForSegue:(UIStoryboardSegue *)segue sender:(id)sender {
    // Get the new view controller using [segue destinationViewController].
    // Pass the selected object to the new view controller.
}
*/

@end
