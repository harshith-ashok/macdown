//
//  MPEditorView.h
//  MacDown
//
//  Created by Tzu-ping Chung  on 30/8.
//  Copyright (c) 2014 Tzu-ping Chung . All rights reserved.
//

#import <Cocoa/Cocoa.h>

@class MPVimController;

@interface MPEditorView : NSTextView

/** Set while Vim mode is on. */
@property (strong) MPVimController *vim;
@property BOOL scrollsPastEnd;
- (NSRect)contentRect;

@end
