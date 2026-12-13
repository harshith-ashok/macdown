//
//  MPHtmlPreferencesViewController.m
//  MacDown
//
//  Created by Tzu-ping Chung  on 8/06/2014.
//  Copyright (c) 2014 Tzu-ping Chung . All rights reserved.
//

#import "MPHtmlPreferencesViewController.h"
#import "MPPreferences.h"
#import "MacDown-Swift.h"


@interface MPHtmlPreferencesViewController ()
@property (strong) NSPopUpButton *bodyFontSelect;
@property (strong) NSPopUpButton *codeFontSelect;
@property (strong) NSPopUpButton *fontSizeSelect;
@end


@implementation MPHtmlPreferencesViewController

#pragma mark - MASPreferencesViewController

- (NSString *)viewIdentifier
{
    return @"HtmlPreferences";
}

- (NSImage *)toolbarItemImage
{
    return [NSImage imageNamed:@"PreferencesRendering"];
}

- (NSString *)toolbarItemLabel
{
    return NSLocalizedString(@"Rendering", @"Preference pane title.");
}


#pragma mark - Override

// The layout is built in code (the old nib used hard-coded 2015 control sizes,
// so rows overlapped with current system controls).
static const CGFloat kLabelWidth = 100.0;
static const CGFloat kIndent = 22.0;

- (NSStackView *)rowWithViews:(NSArray *)views indent:(CGFloat)indent
{
    NSMutableArray *all = [NSMutableArray array];
    if (indent > 0.0)
    {
        NSView *spacer = [[NSView alloc] init];
        [spacer.widthAnchor constraintEqualToConstant:indent].active = YES;
        [all addObject:spacer];
    }
    [all addObjectsFromArray:views];
    NSStackView *row = [NSStackView stackViewWithViews:all];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 8.0;
    return row;
}

- (NSTextField *)labelWithTitle:(NSString *)title
{
    NSTextField *label = [NSTextField labelWithString:title];
    label.alignment = NSTextAlignmentRight;
    [label.widthAnchor constraintEqualToConstant:kLabelWidth].active = YES;
    return label;
}

- (NSButton *)checkboxWithTitle:(NSString *)title
                        valuePath:(NSString *)valuePath
                      enabledPath:(NSString *)enabledPath
{
    NSButton *button = [NSButton checkboxWithTitle:title target:nil action:nil];
    [button bind:NSValueBinding toObject:self
     withKeyPath:valuePath options:nil];
    if (enabledPath)
    {
        [button bind:NSEnabledBinding toObject:self
         withKeyPath:enabledPath options:nil];
    }
    return button;
}

- (void)loadView
{
    NSString *highlight = @"preferences.htmlSyntaxHighlighting";

    // Font rows. Stored in config.yaml; used by the preview, print and export.
    NSPopUpButton * (^fontPopUp)(SEL, CGFloat) = ^(SEL action, CGFloat width) {
        NSPopUpButton *popUp = [[NSPopUpButton alloc] initWithFrame:NSZeroRect
                                                          pullsDown:NO];
        popUp.target = self;
        popUp.action = action;
        [popUp.widthAnchor constraintEqualToConstant:width].active = YES;
        return popUp;
    };
    self.bodyFontSelect = fontPopUp(@selector(changeBodyFont:), 240.0);
    self.codeFontSelect = fontPopUp(@selector(changeCodeFont:), 240.0);
    self.fontSizeSelect = fontPopUp(@selector(changeFontSize:), 110.0);

    // Code block rows.
    NSPopUpButton *accessory = [[NSPopUpButton alloc] initWithFrame:NSZeroRect
                                                          pullsDown:NO];
    [accessory addItemsWithTitles:@[
        NSLocalizedString(@"None", @"Code block accessory"),
        NSLocalizedString(@"Language name", @"Code block accessory"),
        NSLocalizedString(@"Custom", @"Code block accessory"),
    ]];
    [accessory.widthAnchor constraintGreaterThanOrEqualToConstant:200.0].active = YES;
    [accessory bind:NSSelectedIndexBinding toObject:self
        withKeyPath:@"preferences.htmlCodeBlockAccessory" options:nil];
    [accessory bind:NSEnabledBinding toObject:self
        withKeyPath:highlight options:nil];

    NSPathControl *path = [[NSPathControl alloc] init];
    path.pathStyle = NSPathStylePopUp;
    path.allowedTypes = @[@"public.folder"];
    path.editable = YES;
    [path.widthAnchor constraintGreaterThanOrEqualToConstant:260.0].active = YES;
    [path bind:NSValueBinding toObject:self
   withKeyPath:@"preferences.htmlDefaultDirectoryUrl" options:nil];

    NSArray *rows = @[
        [self rowWithViews:@[
            [self labelWithTitle:NSLocalizedString(@"Font:", @"")],
            self.bodyFontSelect, self.fontSizeSelect] indent:0.0],
        [self rowWithViews:@[
            [self labelWithTitle:NSLocalizedString(@"Code font:", @"")],
            self.codeFontSelect] indent:0.0],
        [self checkboxWithTitle:NSLocalizedString(
            @"Syntax highlighted code block", @"")
                      valuePath:highlight enabledPath:nil],
        [self rowWithViews:@[
            [self labelWithTitle:NSLocalizedString(@"Accessory:", @"")],
            accessory] indent:kIndent],
        [self rowWithViews:@[
            [self checkboxWithTitle:NSLocalizedString(@"Show line numbers", @"")
                          valuePath:@"preferences.htmlLineNumbers"
                        enabledPath:highlight]] indent:kIndent],
        [self rowWithViews:@[
            [self checkboxWithTitle:NSLocalizedString(@"Mermaid", @"")
                          valuePath:@"preferences.htmlMermaid"
                        enabledPath:highlight]] indent:kIndent],
        [self checkboxWithTitle:NSLocalizedString(@"TeX-like math syntax", @"")
                      valuePath:@"preferences.htmlMathJax" enabledPath:nil],
        [self rowWithViews:@[
            [self checkboxWithTitle:NSLocalizedString(
                @"Use dollar sign ($) as inline delimiter", @"")
                          valuePath:@"preferences.htmlMathJaxInlineDollar"
                        enabledPath:@"preferences.htmlMathJax"]]
                    indent:kIndent],
        [self checkboxWithTitle:NSLocalizedString(@"Task list syntax", @"")
                      valuePath:@"preferences.htmlTaskList" enabledPath:nil],
        [self checkboxWithTitle:NSLocalizedString(
            @"Detect Jekyll front-matter", @"")
                      valuePath:@"preferences.htmlDetectFrontMatter"
                    enabledPath:nil],
        [self checkboxWithTitle:NSLocalizedString(
            @"Detect table of contents token", @"")
                      valuePath:@"preferences.htmlRendersTOC" enabledPath:nil],
        [self checkboxWithTitle:NSLocalizedString(
            @"Render newline literally", @"")
                      valuePath:@"preferences.htmlHardWrap" enabledPath:nil],
        [self checkboxWithTitle:NSLocalizedString(
            @"Scale preview based on editor font size", @"")
                      valuePath:@"preferences.previewZoomRelativeToBaseFontSize"
                    enabledPath:nil],
        [self rowWithViews:@[
            [self labelWithTitle:NSLocalizedString(@"Default path:", @"")],
            path] indent:0.0],
    ];

    NSStackView *stack = [NSStackView stackViewWithViews:rows];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 10.0;
    stack.edgeInsets = NSEdgeInsetsMake(22.0, 24.0, 22.0, 24.0);
    // Space the path row away from the toggles above it.
    [stack setCustomSpacing:18.0 afterView:rows[rows.count - 2]];
    [stack layoutSubtreeIfNeeded];

    NSView *view = [[NSView alloc] initWithFrame:
        NSMakeRect(0.0, 0.0, stack.fittingSize.width, stack.fittingSize.height)];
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

- (void)viewWillAppear
{
    [self loadFonts];
}


#pragma mark - IBAction

- (IBAction)changeBodyFont:(NSPopUpButton *)sender
{
    // The first item is "Default".
    MPFeatureSettings.bodyFont =
        sender.indexOfSelectedItem ? sender.selectedItem.title : nil;
}

- (IBAction)changeCodeFont:(NSPopUpButton *)sender
{
    MPFeatureSettings.codeFont =
        sender.indexOfSelectedItem ? sender.selectedItem.title : nil;
}

- (IBAction)changeFontSize:(NSPopUpButton *)sender
{
    MPFeatureSettings.fontSize = sender.selectedTag;
}

#pragma mark - Private

/** "Default", the suggested fonts, then every installed family. */
- (void)fillFontPopUp:(NSPopUpButton *)popUp code:(BOOL)code
              current:(NSString *)current
{
    [popUp removeAllItems];
    [popUp addItemWithTitle:NSLocalizedString(@"Default", @"Font menu item")];
    [popUp.menu addItem:[NSMenuItem separatorItem]];
    NSArray *suggested = [MPFeatureSettings suggestedFontNamesWithCode:code];
    [popUp addItemsWithTitles:suggested];
    [popUp.menu addItem:[NSMenuItem separatorItem]];
    NSFontManager *fonts = NSFontManager.sharedFontManager;
    for (NSString *family in fonts.availableFontFamilies)
    {
        if ([family hasPrefix:@"."] || [suggested containsObject:family])
            continue;
        if (code && ![fonts fontNamed:
                [[fonts availableMembersOfFontFamily:family] firstObject][0]
                            hasTraits:NSFixedPitchFontMask])
            continue;
        [popUp addItemWithTitle:family];
    }
    if (!current.length)
        return;
    // A name typed by hand into config.yaml may not be in the list.
    if (![popUp itemWithTitle:current])
        [popUp addItemWithTitle:current];
    [popUp selectItemWithTitle:current];
}

- (void)loadFonts
{
    [self fillFontPopUp:self.bodyFontSelect code:NO
                current:MPFeatureSettings.bodyFont];
    [self fillFontPopUp:self.codeFontSelect code:YES
                current:MPFeatureSettings.codeFont];

    [self.fontSizeSelect removeAllItems];
    [self.fontSizeSelect addItemWithTitle:
        NSLocalizedString(@"Default", @"Font menu item")];
    NSMutableArray *sizes =
        [@[@12, @13, @14, @15, @16, @17, @18, @20, @22, @24] mutableCopy];
    NSInteger current = MPFeatureSettings.fontSize;
    if (current && ![sizes containsObject:@(current)])
    {
        [sizes addObject:@(current)];
        [sizes sortUsingSelector:@selector(compare:)];
    }
    for (NSNumber *size in sizes)
    {
        [self.fontSizeSelect addItemWithTitle:
            [NSString stringWithFormat:@"%@ pt", size]];
        self.fontSizeSelect.lastItem.tag = size.integerValue;
    }
    [self.fontSizeSelect selectItemWithTag:current];
}

@end
