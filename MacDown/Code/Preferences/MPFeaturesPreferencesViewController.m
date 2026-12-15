//
//  MPFeaturesPreferencesViewController.m
//  MacDown
//

#import "MPFeaturesPreferencesViewController.h"
#import "MacDown-Swift.h"


@interface MPFeaturesPreferencesViewController ()
@property (strong) NSButton *syncThemes;
@property (strong) NSTextField *themeLabel;
@property (strong) NSPopUpButton *themePopUp;
@property (strong) NSStackView *previewRow;
@property (strong) NSPopUpButton *previewPopUp;
@property (strong) NSButton *openInTabs;
@property (strong) NSButton *ligatures;
@property (strong) NSButton *lint;
@property (strong) NSButton *vim;
@property (strong) NSButton *git;
@property (strong) NSButton *vegaRemote;
@end


@implementation MPFeaturesPreferencesViewController

#pragma mark - MASPreferencesViewController

- (NSString *)viewIdentifier
{
    return @"FeaturesPreferences";
}

- (NSImage *)toolbarItemImage
{
    return [NSImage imageNamed:NSImageNameAdvanced];
}

- (NSString *)toolbarItemLabel
{
    return NSLocalizedString(@"Features", @"Preference pane title.");
}

#pragma mark - Layout

- (NSButton *)checkboxWithTitle:(NSString *)title
                          note:(NSString *)note
                        action:(SEL)action
                         stack:(NSStackView *)stack
{
    NSButton *button = [NSButton checkboxWithTitle:title target:self
                                            action:action];
    [stack addArrangedSubview:button];
    if (note)
    {
        NSTextField *label = [NSTextField wrappingLabelWithString:note];
        label.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
        label.textColor = NSColor.secondaryLabelColor;
        label.preferredMaxLayoutWidth = 380.0;
        NSStackView *row = [NSStackView stackViewWithViews:@[
            [[NSView alloc] init], label]];
        [row.arrangedSubviews[0].widthAnchor constraintEqualToConstant:20.0]
            .active = YES;
        row.alignment = NSLayoutAttributeTop;
        row.spacing = 0.0;
        [stack addArrangedSubview:row];
        [stack setCustomSpacing:14.0 afterView:row];
    }
    return button;
}

- (NSPopUpButton *)themePopUpWithAction:(SEL)action
{
    NSPopUpButton *popUp = [[NSPopUpButton alloc] initWithFrame:NSZeroRect
                                                      pullsDown:NO];
    popUp.target = self;
    popUp.action = action;
    [popUp.widthAnchor constraintEqualToConstant:220.0].active = YES;
    return popUp;
}

- (NSStackView *)rowWithLabel:(NSTextField *)label popUp:(NSPopUpButton *)popUp
{
    label.alignment = NSTextAlignmentRight;
    [label.widthAnchor constraintEqualToConstant:60.0].active = YES;
    NSStackView *row = [NSStackView stackViewWithViews:@[label, popUp]];
    row.spacing = 8.0;
    row.alignment = NSLayoutAttributeCenterY;
    return row;
}

- (void)loadView
{
    NSStackView *stack = [[NSStackView alloc] init];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 4.0;
    stack.edgeInsets = NSEdgeInsetsMake(22.0, 28.0, 22.0, 28.0);

    // Theme: one for both panes, or one each.
    self.syncThemes = [NSButton checkboxWithTitle:
        NSLocalizedString(@"Same theme for editor and preview", @"")
        target:self action:@selector(toggleSyncThemes:)];
    [stack addArrangedSubview:self.syncThemes];
    [stack setCustomSpacing:8.0 afterView:self.syncThemes];

    self.themeLabel = [NSTextField labelWithString:@""];
    self.themePopUp = [self themePopUpWithAction:@selector(changeTheme:)];
    NSStackView *themeRow = [self rowWithLabel:self.themeLabel
                                         popUp:self.themePopUp];
    [stack addArrangedSubview:themeRow];
    [stack setCustomSpacing:8.0 afterView:themeRow];

    self.previewPopUp = [self themePopUpWithAction:@selector(changePreviewTheme:)];
    self.previewRow = [self rowWithLabel:[NSTextField labelWithString:
        NSLocalizedString(@"Preview:", @"")] popUp:self.previewPopUp];
    [stack addArrangedSubview:self.previewRow];
    // The hidden second row keeps its space, so the window does not resize.
    stack.detachesHiddenViews = NO;

    NSTextField *themeNote = [NSTextField wrappingLabelWithString:
        NSLocalizedString(@"Default follows light and dark mode. Add your own "
                          @"YAML themes to ~/.config/macdown/themes.", @"")];
    themeNote.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    themeNote.textColor = NSColor.secondaryLabelColor;
    themeNote.preferredMaxLayoutWidth = 400.0;
    [stack addArrangedSubview:themeNote];
    [stack setCustomSpacing:18.0 afterView:themeNote];

    self.openInTabs = [self checkboxWithTitle:
        NSLocalizedString(@"Open documents in tabs", @"")
        note:NSLocalizedString(@"New documents and files opened from the "
                               @"sidebar join the current window as tabs.",
                               @"")
        action:@selector(toggleOpenInTabs:) stack:stack];

    self.ligatures = [self checkboxWithTitle:
        NSLocalizedString(@"Ligatures in code", @"")
        note:NSLocalizedString(@"Combine characters such as => and != in "
                               @"fonts that support it. Applies to the editor "
                               @"and to code in the preview.", @"")
        action:@selector(toggleLigatures:) stack:stack];

    self.vim = [self checkboxWithTitle:
        NSLocalizedString(@"Vim mode", @"")
        note:NSLocalizedString(@"Normal, insert and visual modes in the "
                               @"editor. :w saves, :q closes, / searches.", @"")
        action:@selector(toggleVim:) stack:stack];

    self.lint = [self checkboxWithTitle:
        NSLocalizedString(@"Check Markdown while typing (lint)", @"")
        note:NSLocalizedString(@"Underlines heading jumps, duplicate headings, "
                               @"broken local links, missing image text and "
                               @"more. The warning count shows under the "
                               @"window title.", @"")
        action:@selector(toggleLint:) stack:stack];

    self.git = [self checkboxWithTitle:
        NSLocalizedString(@"Show the git branch", @"")
        note:NSLocalizedString(@"Shows the branch of the folder a document is "
                               @"in, under the window title. Uses the git "
                               @"installed on this Mac.", @"")
        action:@selector(toggleGit:) stack:stack];

    self.vegaRemote = [self checkboxWithTitle:
        NSLocalizedString(@"Let Vega-Lite charts load data from the web", @"")
        note:NSLocalizedString(@"Off: charts can only use data written in "
                               @"the document or in local files.", @"")
        action:@selector(toggleVegaRemote:) stack:stack];

    [stack layoutSubtreeIfNeeded];
    NSSize size = stack.fittingSize;
    NSView *view = [[NSView alloc] initWithFrame:
        NSMakeRect(0.0, 0.0, size.width, size.height)];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:view.leadingAnchor],
        [stack.trailingAnchor constraintEqualToAnchor:view.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:view.topAnchor],
        [stack.bottomAnchor constraintEqualToAnchor:view.bottomAnchor],
    ]];
    self.view = view;
    [self centerViewInMinimumWidth];
}

#pragma mark - Override

- (void)viewWillAppear
{
    [self loadThemes];

    self.openInTabs.state = MPFeatureSettings.openInTabs
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.ligatures.state = MPFeatureSettings.ligatures
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.vim.state = MPFeatureSettings.vimMode
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.lint.state = MPFeatureSettings.lintEnabled
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.git.state = MPFeatureSettings.gitEnabled
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.vegaRemote.state = MPFeatureSettings.vegaLiteRemoteData
        ? NSControlStateValueOn : NSControlStateValueOff;
}

#pragma mark - Themes

- (void)fillPopUp:(NSPopUpButton *)popUp current:(NSString *)current
{
    [popUp removeAllItems];
    [popUp addItemWithTitle:NSLocalizedString(@"Default", @"Theme menu item")];
    [popUp.menu addItem:[NSMenuItem separatorItem]];
    [popUp addItemsWithTitles:MPFeatureSettings.availableThemeNames];
    if (current.length && [popUp itemWithTitle:current])
        [popUp selectItemWithTitle:current];
}

- (void)loadThemes
{
    BOOL synced = MPFeatureSettings.themesSynced;
    self.syncThemes.state = synced
        ? NSControlStateValueOn : NSControlStateValueOff;
    self.themeLabel.stringValue = synced
        ? NSLocalizedString(@"Theme:", @"") : NSLocalizedString(@"Editor:", @"");
    [self fillPopUp:self.themePopUp current:synced
        ? MPFeatureSettings.themeName : MPFeatureSettings.editorThemeName];
    [self fillPopUp:self.previewPopUp
            current:MPFeatureSettings.previewThemeName];
    self.previewRow.hidden = synced;
}

/** The first item is "Default", which is stored as no theme. */
- (NSString *)themeNameInPopUp:(NSPopUpButton *)popUp
{
    return popUp.indexOfSelectedItem ? popUp.selectedItem.title : nil;
}

#pragma mark - Actions

- (void)toggleSyncThemes:(NSButton *)sender
{
    MPFeatureSettings.themesSynced = sender.state == NSControlStateValueOn;
    [self loadThemes];
}

- (void)changeTheme:(NSPopUpButton *)sender
{
    NSString *name = [self themeNameInPopUp:sender];
    if (MPFeatureSettings.themesSynced)
        MPFeatureSettings.themeName = name;
    else
        MPFeatureSettings.editorThemeName = name;
}

- (void)changePreviewTheme:(NSPopUpButton *)sender
{
    MPFeatureSettings.previewThemeName = [self themeNameInPopUp:sender];
}

- (void)toggleOpenInTabs:(NSButton *)sender
{
    MPFeatureSettings.openInTabs = sender.state == NSControlStateValueOn;
}

- (void)toggleLigatures:(NSButton *)sender
{
    MPFeatureSettings.ligatures = sender.state == NSControlStateValueOn;
}

- (void)toggleVim:(NSButton *)sender
{
    MPFeatureSettings.vimMode = sender.state == NSControlStateValueOn;
}

- (void)toggleLint:(NSButton *)sender
{
    MPFeatureSettings.lintEnabled = sender.state == NSControlStateValueOn;
}

- (void)toggleGit:(NSButton *)sender
{
    MPFeatureSettings.gitEnabled = sender.state == NSControlStateValueOn;
}

- (void)toggleVegaRemote:(NSButton *)sender
{
    MPFeatureSettings.vegaLiteRemoteData = sender.state == NSControlStateValueOn;
}

@end
