//	ImportProgressPanel.m
//	kotonoko
//

#import "ImportProgressPanel.h"

@interface ImportProgressPanel () {
	NSPanel* _panel;
	NSTextField* _label;
	NSProgressIndicator* _bar;
	NSMutableArray<NSUUID*>* _order;
	NSMutableDictionary<NSUUID*, NSString*>* _titles;
	NSMutableDictionary<NSUUID*, NSNumber*>* _fractions;
	NSMutableSet<NSUUID*>* _cancelled;
}
@end


@implementation ImportProgressPanel

+(ImportProgressPanel*) sharedPanel
{
	static ImportProgressPanel* shared = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ shared = [[ImportProgressPanel alloc] init]; });
	return shared;
}


-(instancetype) init
{
	self = [super init];
	if (self) {
		_order = [NSMutableArray array];
		_titles = [NSMutableDictionary dictionary];
		_fractions = [NSMutableDictionary dictionary];
		_cancelled = [NSMutableSet set];
	}
	return self;
}


-(void) createPanel
{
	if (_panel) return;
	_panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(0, 0, 380, 96)
										styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskUtilityWindow)
										  backing:NSBackingStoreBuffered defer:NO];
	_panel.title = NSLocalizedString(@"Importing Dictionaries", @"import panel title");
	_panel.floatingPanel = YES;
	_panel.hidesOnDeactivate = YES;
	_panel.releasedWhenClosed = NO;
	_panel.becomesKeyOnlyIfNeeded = YES;

	NSView* content = _panel.contentView;
	_label = [NSTextField labelWithString:@""];
	_label.frame = NSMakeRect(16, 58, 348, 20);
	_label.lineBreakMode = NSLineBreakByTruncatingMiddle;
	_label.autoresizingMask = NSViewWidthSizable;
	[content addSubview:_label];

	_bar = [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(16, 34, 348, 20)];
	_bar.indeterminate = NO;
	_bar.minValue = 0;
	_bar.maxValue = 1;
	_bar.autoresizingMask = NSViewWidthSizable;
	[content addSubview:_bar];

	NSButton* cancel = [NSButton buttonWithTitle:NSLocalizedString(@"Stop", @"stop import") target:self action:@selector(cancel:)];
	cancel.frame = NSMakeRect(280, 4, 90, 28);
	cancel.autoresizingMask = NSViewMinXMargin;
	[content addSubview:cancel];

	NSWindow* main = [NSApp mainWindow];
	if (main) {
		NSRect f = main.frame;
		[_panel setFrameTopLeftPoint:NSMakePoint(NSMidX(f) - 190, NSMaxY(f) - 60)];
	} else {
		[_panel center];
	}
}


-(void) refresh
{
	if ([_order count] == 0) {
		[_panel orderOut:nil];
		return;
	}
	[self createPanel];
	NSUUID* task = [_order firstObject];
	NSString* title = _titles[task] ?: @"";
	if ([_order count] > 1) {
		title = [NSString stringWithFormat:NSLocalizedString(@"%@ (and %lu more)", @"import queue"), title, (unsigned long)([_order count] - 1)];
	}
	_label.stringValue = title;
	_bar.doubleValue = [_fractions[task] doubleValue];
	[_panel orderFront:nil];
}


-(NSUUID*) beginTaskWithTitle:(NSString*)title
{
	NSUUID* task = [NSUUID UUID];
	dispatch_async(dispatch_get_main_queue(), ^{
		[self->_order addObject:task];
		self->_titles[task] = title;
		self->_fractions[task] = @0;
		[self refresh];
	});
	return task;
}


-(void) updateTask:(NSUUID*)task fraction:(double)fraction
{
	dispatch_async(dispatch_get_main_queue(), ^{
		self->_fractions[task] = @(fraction);
		if ([self->_order firstObject] == task) self->_bar.doubleValue = fraction;
	});
}


-(void) endTask:(NSUUID*)task
{
	dispatch_async(dispatch_get_main_queue(), ^{
		[self->_order removeObject:task];
		[self->_titles removeObjectForKey:task];
		[self->_fractions removeObjectForKey:task];
		@synchronized (self->_cancelled) { [self->_cancelled removeObject:task]; }
		[self refresh];
	});
}


-(BOOL) isTaskCancelled:(NSUUID*)task
{
	@synchronized (_cancelled) { return [_cancelled containsObject:task]; }
}


-(void) cancel:(id)sender
{
	NSUUID* task = [_order firstObject];
	if (task) {
		@synchronized (_cancelled) { [_cancelled addObject:task]; }
	}
}

@end
