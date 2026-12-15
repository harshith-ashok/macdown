//
//  MPMainController.m
//  MacDown
//
//  Created by Tzu-ping Chung  on 7/06/2014.
//  Copyright (c) 2014 Tzu-ping Chung . All rights reserved.
//

#import "MPMainController.h"
#import <MASPreferences/MASPreferencesWindowController.h>
#import <Sparkle/SUUpdater.h>
#import "MPGlobals.h"
#import "MPUtilities.h"
#import "NSDocumentController+Document.h"
#import "NSUserDefaults+Suite.h"
#import "MPPreferences.h"
#import "MPGeneralPreferencesViewController.h"
#import "MPMarkdownPreferencesViewController.h"
#import "MPEditorPreferencesViewController.h"
#import "MPHtmlPreferencesViewController.h"
#import "MPFeaturesPreferencesViewController.h"
#import "MacDown-Swift.h"
#import "MPTerminalPreferencesViewController.h"
#import "MPDocument.h"


static NSString * const kMPTreatLastSeenStampKey = @"treatLastSeenStamp";


NS_INLINE void MPOpenBundledFile(NSString *resource, NSString *extension)
{
    NSURL *source = [[NSBundle mainBundle] URLForResource:resource
                                            withExtension:extension];
    NSString *filename = source.absoluteString.lastPathComponent;
    NSURL *target = [NSURL fileURLWithPathComponents:@[NSTemporaryDirectory(),
                                                       filename]];
    BOOL ok = NO;
    NSFileManager *manager = [NSFileManager defaultManager];
    [manager removeItemAtURL:target error:NULL];
    ok = [manager copyItemAtURL:source toURL:target error:NULL];

    if (!ok)
        return;
    NSDocumentController *c = [NSDocumentController sharedDocumentController];
    [c openDocumentWithContentsOfURL:target display:YES completionHandler:
     ^(NSDocument *document, BOOL wasOpen, NSError *error) {
         if (!document || wasOpen || error)
             return;
         NSRect frame = [NSScreen mainScreen].visibleFrame;
         for (NSWindowController *wc in document.windowControllers)
             [wc.window setFrame:frame display:YES];
     }];
}

NS_INLINE void treat()
{
    NSDictionary *info = MPGetDataMap(@"treats");
    NSString *name = info[@"name"];
    if (![NSUserName().lowercaseString hasPrefix:name]
            && ![NSFullUserName().lowercaseString hasPrefix:name])
        return;

    NSDictionary *data = info[@"data"];
    NSCalendar *calendar = [NSCalendar currentCalendar];
    NSCalendarUnit unit =
        NSCalendarUnitDay | NSCalendarUnitMonth | NSCalendarUnitYear;
    NSDateComponents *comps = [calendar components:unit fromDate:[NSDate date]];

    NSString *key =
        [NSString stringWithFormat:@"%02ld%02ld", comps.month, comps.day];
    if (!data[key])     // No matching treat.
        return;

    NSString *stamp = [NSString stringWithFormat:@"%ld%02ld%02ld",
                       comps.year, comps.month, comps.day];

    // User has seen this treat today.
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([[defaults objectForKey:kMPTreatLastSeenStampKey] isEqual:stamp])
        return;

    [defaults setObject:stamp forKey:kMPTreatLastSeenStampKey];
    NSArray *components = @[NSTemporaryDirectory(), key];
    NSURL *url = [NSURL fileURLWithPathComponents:components];
    [data[key] writeToURL:url atomically:NO];

    // Make sure this is opened last and immediately visible.
    NSDocumentController *c = [NSDocumentController sharedDocumentController];
    [[NSOperationQueue mainQueue] addOperationWithBlock:^{
        [c openDocumentWithContentsOfURL:url display:YES
                       completionHandler:MPDocumentOpenCompletionEmpty];
    }];
}


@interface MPMainController ()
@property (readonly) NSWindowController *preferencesWindowController;
@end


@implementation MPMainController

@synthesize preferencesWindowController = _preferencesWindowController;

// Adds the workspace items to the File and View menus. Done in code so the
// localized main menu nib stays untouched.
- (void)addZoomItemsToMenu:(NSMenu *)menu
{
    NSMenuItem *(^item)(NSString *, SEL, NSString *) =
        ^(NSString *title, SEL action, NSString *key) {
            NSMenuItem *item = [menu addItemWithTitle:title action:action
                                        keyEquivalent:key];
            item.target = self;
            return item;
        };
    [menu addItem:[NSMenuItem separatorItem]];
    item(NSLocalizedString(@"Zoom In", @"View menu"), @selector(zoomIn:), @"+");
    // Command-= zooms in too, so Shift is not needed.
    NSMenuItem *plain = item(@"Zoom In", @selector(zoomIn:), @"=");
    plain.hidden = YES;
    plain.allowsKeyEquivalentWhenHidden = YES;
    item(NSLocalizedString(@"Zoom Out", @"View menu"),
         @selector(zoomOut:), @"-");
    item(NSLocalizedString(@"Actual Size", @"View menu"),
         @selector(zoomToActualSize:), @"0").keyEquivalentModifierMask =
        NSEventModifierFlagControl | NSEventModifierFlagCommand;
}

- (IBAction)zoomIn:(id)sender
{
    MPPreferences *preferences = self.preferences;
    preferences.editorViewScale =
        [MPViewScale largerThan:preferences.editorViewScale];
}

- (IBAction)zoomOut:(id)sender
{
    MPPreferences *preferences = self.preferences;
    preferences.editorViewScale =
        [MPViewScale smallerThan:preferences.editorViewScale];
}

- (IBAction)zoomToActualSize:(id)sender
{
    self.preferences.editorViewScale = 1.0;
}

- (void)addWorkspaceMenuItems
{
    NSMenu *main = NSApp.mainMenu;
    NSMenu *fileMenu = nil;
    NSMenu *viewMenu = nil;
    for (NSMenuItem *top in main.itemArray)
    {
        for (NSMenuItem *item in top.submenu.itemArray)
        {
            if (item.action == @selector(openDocument:))
                fileMenu = top.submenu;
            if (item.action == @selector(render:))
                viewMenu = top.submenu;
        }
    }

    NSEventModifierFlags cmdOpt =
        NSEventModifierFlagCommand | NSEventModifierFlagOption;
    if (fileMenu)
    {
        NSInteger index = 0;
        for (NSMenuItem *item in fileMenu.itemArray)
        {
            index++;
            if (item.action == @selector(openDocument:))
                break;
        }
        NSMenuItem *folder = [[NSMenuItem alloc]
            initWithTitle:NSLocalizedString(@"Open Folder…", @"File menu")
                   action:@selector(openWorkspaceFolder:) keyEquivalent:@"o"];
        folder.keyEquivalentModifierMask = cmdOpt;
        NSMenuItem *quick = [[NSMenuItem alloc]
            initWithTitle:NSLocalizedString(@"Quick Open…", @"File menu")
                   action:@selector(quickOpen:) keyEquivalent:@"j"];
        quick.keyEquivalentModifierMask = cmdOpt;
        NSMenuItem *close = [[NSMenuItem alloc]
            initWithTitle:NSLocalizedString(@"Close Folder", @"File menu")
                   action:@selector(closeWorkspaceFolder:) keyEquivalent:@""];
        [fileMenu insertItem:folder atIndex:index];
        [fileMenu insertItem:close atIndex:index + 1];
        [fileMenu insertItem:quick atIndex:index + 2];

        // New Tab (the "+" button of the tab bar sends the same action).
        NSMenuItem *tab = [[NSMenuItem alloc]
            initWithTitle:NSLocalizedString(@"New Tab", @"File menu")
                   action:@selector(newWindowForTab:) keyEquivalent:@"t"];
        for (NSUInteger i = 0; i < fileMenu.itemArray.count; i++)
        {
            if (fileMenu.itemArray[i].action == @selector(newDocument:))
            {
                [fileMenu insertItem:tab atIndex:i + 1];
                break;
            }
        }
    }
    if (viewMenu)
    {
        NSMenuItem *sidebar = [[NSMenuItem alloc]
            initWithTitle:NSLocalizedString(@"Show Sidebar", @"View menu")
                   action:@selector(toggleWorkspaceSidebar:) keyEquivalent:@"s"];
        sidebar.keyEquivalentModifierMask = cmdOpt;
        [viewMenu insertItem:sidebar atIndex:0];
        [viewMenu insertItem:[NSMenuItem separatorItem] atIndex:1];
        [self addZoomItemsToMenu:viewMenu];
    }
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification
{
    [self addWorkspaceMenuItems];
    [[NSAppleEventManager sharedAppleEventManager]
        setEventHandler:self
            andSelector:@selector(openUrlSchemeAppleEvent:withReplyEvent:)
          forEventClass:kInternetEventClass andEventID:kAEGetURL];
}

// Open a file from a browser with url of the form :
// "x-macdown://open?url=file:///path/to/a/file&line=123&column=45"
- (void)openUrlSchemeAppleEvent:(NSAppleEventDescriptor *)event
                 withReplyEvent:(NSAppleEventDescriptor *)reply
{
    NSString *urlString = [[event paramDescriptorForKeyword:keyDirectObject] stringValue];
    if (!urlString) {
        return;
    }
    NSURL *url = [[NSURL alloc] initWithString:urlString];
    if (!url) {
        return;
    }
    NSURLComponents *urlComponents = [NSURLComponents componentsWithURL:url
                                                resolvingAgainstBaseURL:NO];
    if (!urlComponents) {
        return;
    }
    NSString *host = urlComponents.host;
    if (!host || ![host isEqualToString:@"open"]) {
        return;
    }
    NSArray *queryItems = urlComponents.queryItems;
    if (!queryItems) {
        return;
    }
    NSString *fileParam = [self valueForKey:@"url" fromQueryItems:queryItems];
    if (!fileParam) {
        return;
    }
    // FIXME: Could not figure out how to place the insertion point at a given
    // line and column.
    /* Unused */ NSString *lineParam = [self valueForKey:@"line"
                                          fromQueryItems:queryItems];
    /* Unused */ NSString *columnParam = [self valueForKey:@"column"
                                            fromQueryItems:queryItems];
    NSLog(@"%@:%@:%@", fileParam, lineParam, columnParam);

    NSURL *target = [NSURL URLWithString:fileParam];
    if (!target) {
        return;
    }
    NSDocumentController *c = [NSDocumentController sharedDocumentController];
    [c openDocumentWithContentsOfURL:target display:YES completionHandler:
     ^(NSDocument *document, BOOL wasOpen, NSError *error) {
         if (!document || wasOpen || error)
             return;
         NSRect frame = [NSScreen mainScreen].visibleFrame;
         for (NSWindowController *wc in document.windowControllers)
             [wc.window setFrame:frame display:YES];
     }];

}

- (NSString *)valueForKey:(NSString *)key fromQueryItems:(NSArray *)queryItems
{
    NSPredicate *predicate = [NSPredicate predicateWithFormat:@"name=%@", key];
    NSURLQueryItem *queryItem = [[queryItems filteredArrayUsingPredicate:predicate] firstObject];
    return queryItem.value;
}

- (MPPreferences *)preferences
{
    return [MPPreferences sharedInstance];
}

- (NSWindowController *)preferencesWindowController
{
    if (!_preferencesWindowController)
    {
        NSArray *vcs = @[
            [[MPGeneralPreferencesViewController alloc] init],
            [[MPMarkdownPreferencesViewController alloc] init],
            [[MPEditorPreferencesViewController alloc] init],
            [[MPHtmlPreferencesViewController alloc] init],
            [[MPFeaturesPreferencesViewController alloc] init],
            [[MPTerminalPreferencesViewController alloc] init],
        ];
        NSString *title = NSLocalizedString(@"Preferences",
                                            @"Preferences window title.");

        typedef MASPreferencesWindowController WC;
        _preferencesWindowController =
            [[WC alloc] initWithViewControllers:vcs title:title];
    }
    return _preferencesWindowController;
}

// Sent by the tab bar's "+" button and by File > New Tab.
- (IBAction)newWindowForTab:(id)sender
{
    // A new tab only makes sense inside the opened folder's tab group.
    NSString *key = NSApp.keyWindow.tabbingIdentifier;
    MPFeatureSettings.joinNextDocumentToTabs =
        [key isEqualToString:MPFeatureSettings.workspaceTabIdentifier];
    [[NSDocumentController sharedDocumentController] newDocument:sender];
}

- (IBAction)openWorkspaceFolder:(id)sender
{
    [MPSidebarController presentOpenFolder];
}

- (IBAction)closeWorkspaceFolder:(id)sender
{
    MPSidebarController.workspaceRoot = nil;
}

- (BOOL)validateMenuItem:(NSMenuItem *)item
{
    if (item.action == @selector(closeWorkspaceFolder:))
        return MPSidebarController.workspaceRoot != nil;
    return YES;
}

- (IBAction)showPreferencesWindow:(id)sender
{
    [self.preferencesWindowController showWindow:nil];
}

- (IBAction)showHelp:(id)sender
{
    MPOpenBundledFile(@"help", @"md");
}

- (IBAction)showContributing:(id)sender
{
    MPOpenBundledFile(@"contribute", @"md");
}


#pragma mark - Override

- (instancetype)init
{
    self = [super init];
    if (!self)
        return self;

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(showFirstLaunchTips)
                   name:MPDidDetectFreshInstallationNotification
                 object:self.preferences];
    [self copyFiles];
    return self;
}


#pragma mark - NSApplicationDelegate

- (BOOL)applicationShouldOpenUntitledFile:(NSApplication *)sender
{
    if (self.preferences.filesToOpen.count || self.preferences.pipedContentFileToOpen)
        return NO;
    return !self.preferences.supressesUntitledDocumentOnLaunch;
}

- (void)applicationDidBecomeActive:(NSNotification *)notification
{
    [self openPendingPipedContent];
    [self openPendingFiles];
    treat();
}


#pragma mark - SUUpdaterDelegate

- (NSString *)feedURLStringForUpdater:(SUUpdater *)updater
{
    if (self.preferences.updateIncludesPreReleases)
        return [NSBundle mainBundle].infoDictionary[@"SUBetaFeedURL"];
    return [NSBundle mainBundle].infoDictionary[@"SUFeedURL"];
}


#pragma mark - Private

- (void)copyFiles
{
    NSFileManager *manager = [NSFileManager defaultManager];
    NSString *root = MPDataDirectory(nil);
    if (![manager fileExistsAtPath:root])
    {
        [manager createDirectoryAtPath:root
           withIntermediateDirectories:YES attributes:nil error:NULL];
    }

    NSBundle *bundle = [NSBundle mainBundle];
    for (NSString *key in @[kMPStylesDirectoryName, kMPThemesDirectoryName])
    {
        NSURL *dirSource = [bundle URLForResource:key withExtension:@""];
        NSURL *dirTarget = [NSURL fileURLWithPath:MPDataDirectory(key)];

        // If the directory doesn't exist, just copy the whole thing.
        if (![manager fileExistsAtPath:dirTarget.path])
        {
            [manager copyItemAtURL:dirSource toURL:dirTarget error:NULL];
            continue;
        }

        // Check for existence of each file and copy if it's not there.
        NSArray *contents = [manager contentsOfDirectoryAtURL:dirSource
                                   includingPropertiesForKeys:nil options:0
                                                        error:NULL];
        for (NSURL *fileSource in contents)
        {
            NSString *name = fileSource.lastPathComponent;
            NSURL *fileTarget = [dirTarget URLByAppendingPathComponent:name];
            // The Studio style belongs to the app, so updates replace it.
            if ([name isEqualToString:@"Studio.css"])
                [manager removeItemAtURL:fileTarget error:NULL];
            if (![manager fileExistsAtPath:fileTarget.path])
                [manager copyItemAtURL:fileSource toURL:fileTarget error:NULL];
        }
    }
}

- (void)openPendingFiles
{
    NSDocumentController *c = [NSDocumentController sharedDocumentController];

    for (NSString *path in self.preferences.filesToOpen)
    {
        NSURL *url = [NSURL fileURLWithPath:path];
        if ([url checkResourceIsReachableAndReturnError:NULL])
        {
            [c openDocumentWithContentsOfURL:url display:YES
                           completionHandler:MPDocumentOpenCompletionEmpty];
        }
        else
        {
            [c createNewEmptyDocumentForURL:url display:YES error:NULL];
        }
    }

    self.preferences.filesToOpen = nil;
    [self.preferences synchronize];
}

- (void)openPendingPipedContent {
    NSDocumentController *c = [NSDocumentController sharedDocumentController];

    if (self.preferences.pipedContentFileToOpen) {
        NSURL *pipedContentFileToOpenURL = [NSURL fileURLWithPath:self.preferences.pipedContentFileToOpen];
        NSError *readPipedContentError;
        NSString *pipedContentString = [NSString stringWithContentsOfURL:pipedContentFileToOpenURL encoding:NSUTF8StringEncoding error:&readPipedContentError];

        NSError *openDocumentError;
        MPDocument *document = (MPDocument *)[c openUntitledDocumentAndDisplay:YES error:&openDocumentError];

        if (document && openDocumentError == nil && readPipedContentError == nil) {
            document.markdown = pipedContentString;
        }

        self.preferences.pipedContentFileToOpen = nil;
        [self.preferences synchronize];
    }
}


#pragma mark - Notification handler

- (void)showFirstLaunchTips
{
    [self showHelp:nil];
    [self showContributing:nil];
}


@end
