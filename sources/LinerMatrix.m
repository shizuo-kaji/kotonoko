//	LinerMatrix.m
//	kotonoko
//
//	Copyright 2001 - 2014 Atsushi Tagami. All rights reserved.
//

#import <objc/objc-runtime.h>
#import "LinerMatrix.h"
#import "ACBindingItem.h"
#import "PreferenceModal.h"
#import "BGButtonCell.h"
#import "DictionaryCatalog.h"
#import "DictionaryBinder.h"

const NSString* kMatrixValueBindingIdentifier = @"value";
const NSString* kMatrixSelectionBindingIdentifier = @"selectedIndex";

@implementation LinerMatrix
+(Class) cellClass
{
	return [NSButtonCell class];
}

#pragma mark Initialize
//-- initWithFrame
// 初期化
- (id)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
		_matrixCells = [[NSMutableArray alloc] init];
		_pressedIndex = -1;
	}
    return self;
}


//-- dealloc
// 後片付け
-(void) dealloc
{
	[self unbindAll];
}


//-- finalize
// 後片付け


#pragma mark Layout
// タブの並べ方: 先頭に辞書の一覧ボタン, 続いてタブ. 入りきらなければ最後に「»」ボタンを置き,
// 残りのタブはそのメニューに出す. 選んでいるタブは必ず見えるようにする
enum { kChooserSlot = -1, kMoreSlot = -2 };
static const CGFloat kChooserWidth = 34.0;
static const CGFloat kMoreWidth = 52.0;
static const CGFloat kMinimumTabWidth = 96.0;

-(NSArray*) slots
{
	NSRect frame = [self bounds];
	NSMutableArray* slots = [NSMutableArray array];
	CGFloat height = frame.size.height + 2;
	[slots addObject:@{@"index": @(kChooserSlot), @"rect": [NSValue valueWithRect:NSMakeRect(0, 0, kChooserWidth, height)]}];

	NSInteger num = (NSInteger)[_matrixCells count];
	if (num == 0) return slots;
	CGFloat available = frame.size.width - kChooserWidth;
	NSMutableArray* visible = [NSMutableArray array];
	BOOL overflow = (available / num) < kMinimumTabWidth;
	if (!overflow) {
		for (NSInteger i = 0; i < num; i++) [visible addObject:@(i)];
	} else {
		available -= kMoreWidth;
		NSInteger fit = MAX(1, (NSInteger)floor(available / kMinimumTabWidth));
		for (NSInteger i = 0; i < fit && i < num; i++) [visible addObject:@(i)];
		if (_selectedIndex >= fit && _selectedIndex < num) [visible replaceObjectAtIndex:fit - 1 withObject:@(_selectedIndex)];
	}
	NSInteger count = (NSInteger)[visible count];
	CGFloat width = floor(available / count);
	CGFloat x = kChooserWidth;
	for (NSInteger i = 0; i < count; i++) {
		CGFloat w = (i == count - 1) ? (kChooserWidth + available - x) : width;
		[slots addObject:@{@"index": visible[i], @"rect": [NSValue valueWithRect:NSMakeRect(x, 0, w, height)]}];
		x += w;
	}
	if (overflow) {
		[slots addObject:@{@"index": @(kMoreSlot), @"hidden": @(num - count),
						   @"rect": [NSValue valueWithRect:NSMakeRect(frame.size.width - kMoreWidth, 0, kMoreWidth, height)]}];
	}
	return slots;
}


-(NSArray<NSNumber*>*) hiddenIndexes
{
	NSMutableIndexSet* shown = [NSMutableIndexSet indexSet];
	for (NSDictionary* slot in [self slots]) if ([slot[@"index"] integerValue] >= 0) [shown addIndex:[slot[@"index"] integerValue]];
	NSMutableArray* hidden = [NSMutableArray array];
	for (NSUInteger i = 0; i < [_matrixCells count]; i++) if (![shown containsIndex:i]) [hidden addObject:@(i)];
	return hidden;
}


-(NSButtonCell*) auxiliaryCell:(NSInteger)kind
{
	NSButtonCell* cell = (kind == kChooserSlot) ? _chooserCell : _moreCell;
	if (!cell) {
		cell = [[BGButtonCell alloc] initTextCell:@""];
		[cell setBezeled:NO];
		[cell setBezelStyle:NSBezelStyleSmallSquare];
		[cell setButtonType:NSButtonTypeMomentaryPushIn];
		[cell setLineBreakMode:NSLineBreakByClipping];
		if (kind == kChooserSlot) {
			NSImage* image = [NSImage imageWithSystemSymbolName:@"books.vertical" accessibilityDescription:NSLocalizedString(@"All Dictionaries", @"automatic set: all")];
			[cell setImage:image];
			[cell setImagePosition:NSImageOnly];
			_chooserCell = cell;
		} else {
			[cell setImagePosition:NSNoImage];
			_moreCell = cell;
		}
	}
	return cell;
}


#pragma mark User Interface
//-- drawRect
// cellの表示
-(void) drawRect:(NSRect)rect {
	NSArray* slots = [self slots];
	[[NSColor windowBackgroundColor] set];
	NSRectFill(rect);
	for (NSDictionary* slot in slots) {
		NSInteger index = [slot[@"index"] integerValue];
		NSRect frame = [slot[@"rect"] rectValue];
		NSButtonCell* cell;
		if (index >= 0) {
			cell = [_matrixCells objectAtIndex:index];
			[cell setState:(index == _selectedIndex ? NSControlStateValueOn : NSControlStateValueOff)];
		} else {
			cell = [self auxiliaryCell:index];
			if (index == kMoreSlot) {
				[cell setFont:[[_matrixCells firstObject] font] ?: [NSFont systemFontOfSize:12]];
				[cell setTitle:[NSString stringWithFormat:@"» %@", slot[@"hidden"]]];
			}
			[cell setState:NSControlStateValueOff];
		}
		[cell setHighlighted:(index == _pressedIndex)];
		[cell drawWithFrame:frame inView:self];
		if (index == kChooserSlot) [self drawChooserIconInRect:frame];
	}
}


//-- drawChooserIconInRect
// 辞書の一覧ボタンの絵 (本棚の記号を文字色で描く)
-(void) drawChooserIconInRect:(NSRect)frame
{
	NSImageSymbolConfiguration* config = [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightRegular];
	NSImage* symbol = [[NSImage imageWithSystemSymbolName:@"books.vertical" accessibilityDescription:nil] imageWithSymbolConfiguration:config];
	if (!symbol) return;
	NSSize size = [symbol size];
	NSImage* tinted = [NSImage imageWithSize:size flipped:NO drawingHandler:^BOOL(NSRect rect) {
		[symbol drawInRect:rect];
		[[NSColor secondaryLabelColor] set];
		NSRectFillUsingOperation(rect, NSCompositingOperationSourceAtop);
		return YES;
	}];
	NSRect target = NSMakeRect(NSMidX(frame) - size.width / 2, NSMidY(frame) - size.height / 2 - 1, size.width, size.height);
	[tinted drawInRect:NSIntegralRect(target) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:nil];
}


-(void) resetCursorRects
{
	[super resetCursorRects];
	[self removeAllToolTips];
	for (NSDictionary* slot in [self slots]) {
		NSInteger index = [slot[@"index"] integerValue];
		NSString* tip = nil;
		if (index == kChooserSlot) tip = NSLocalizedString(@"Choose from all dictionaries and dictionary sets", @"tooltip of the dictionary chooser");
		else if (index == kMoreSlot) tip = NSLocalizedString(@"Tabs that do not fit", @"tooltip of the overflow button");
		else tip = [[_matrixCells objectAtIndex:index] title];
		if ([tip length]) [self addToolTipRect:[slot[@"rect"] rectValue] owner:tip userData:NULL];
	}
}


//-- appendCell
// 新規にcellを作成する
-(NSButtonCell*) appendCell
{
	BGButtonCell* cell = [[BGButtonCell alloc] initTextCell:@""];
	[cell setBezeled:NO];
	//[cell setBezelStyle:NSShadowlessSquareBezelStyle];
	
	[cell setBezelStyle:NSBezelStyleSmallSquare];
	[cell setButtonType:NSButtonTypePushOnPushOff];
	[cell setBaseWritingDirection:NSWritingDirectionNatural];
	[cell setLineBreakMode:NSLineBreakByTruncatingMiddle];
	[cell setImagePosition:NSNoImage];
	[cell setEnabled:YES];
	[cell bind:@"font" toObject:[PreferenceModal sharedPreference] withKeyPath:kQuickTabFont
	   options:[NSDictionary dictionaryWithObject:@"FontNameToFontTransformer" forKey:@"NSValueTransformerName"]];
	//[cell setFont:[PreferenceModal fontForKey:kQuickTabFont]];
	[_matrixCells addObject:cell];
	
	return cell;
}



#pragma mark Mouse Event

//-- popUpMenuForSlot:
// 辞書の一覧, または入りきらないタブのメニューを出す
-(void) popUpMenuForSlot:(NSDictionary*)slot
{
	NSInteger index = [slot[@"index"] integerValue];
	NSRect frame = [slot[@"rect"] rectValue];
	NSMenu* menu = [self menuForSlot:index];
	_pressedIndex = (int)index;
	[self setNeedsDisplay:YES];
	[menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(frame), NSMinY(frame) - 2) inView:self];
	_pressedIndex = -1;
	[self setNeedsDisplay:YES];
}


//-- menuForSlot:
// 左端のボタン (kChooserSlot) か右端の「»」(kMoreSlot) のメニューを作る
-(NSMenu*) menuForSlot:(NSInteger)index
{
	NSMenu* menu = [[NSMenu alloc] initWithTitle:@""];
	id current = nil;
	id controller = [self target];	// WindowController (窓の windowController は設定されていない)
	if ([controller respondsToSelector:@selector(currentDictionaryBinder)]) current = [controller performSelector:@selector(currentDictionaryBinder)];
	if (index == kMoreSlot) {
		for (NSNumber* hidden in [self hiddenIndexes]) {
			id binder = [_contents objectAtIndex:[hidden integerValue]];
			NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:[binder tagName] ?: @"" action:@selector(handleMenuSelection:) keyEquivalent:@""];
			[item setTag:[binder binderId]];
			[menu addItem:item];
		}
	} else {
		DictionaryCatalog* catalog = [DictionaryCatalog sharedCatalog];
		[catalog addBinderTree:[catalog binderTree] toMenu:menu action:@selector(handleMenuSelection:)];
		[self markMenu:menu containing:[current binderId]];
		[menu addItem:[NSMenuItem separatorItem]];
		NSMenuItem* customize = [[NSMenuItem alloc] initWithTitle:NSLocalizedString(@"Customize Tabs and Sets…", @"open tab preferences")
														   action:@selector(showQuickTabPreferences:) keyEquivalent:@""];
		[customize setTarget:[NSClassFromString(@"ToolsController") performSelector:@selector(sharedController)]];
		[menu addItem:customize];
	}
	return menu;
}


//-- markMenu:containing:
// 選んでいる辞書を含む下位メニューに印を付ける
-(BOOL) markMenu:(NSMenu*)menu containing:(NSInteger)binderId
{
	BOOL found = NO;
	for (NSMenuItem* item in [menu itemArray]) {
		if ([item hasSubmenu]) {
			BOOL inside = [self markMenu:[item submenu] containing:binderId];
			[item setState:(inside ? NSControlStateValueMixed : NSControlStateValueOff)];
			found = found || inside;
		} else if ([item tag] == binderId && binderId != 0) {
			[item setState:NSControlStateValueOn];
			found = YES;
		}
	}
	return found;
}


//-- mouseDown
// マウスが押された時の処理
-(void) mouseDown:(NSEvent *) event
{
	NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
	NSDictionary* slot = [self slotAtPoint:point];
	if (slot && [slot[@"index"] integerValue] < 0) {
		[self popUpMenuForSlot:slot];
		return;
	}
	_pressedIndex = slot ? [slot[@"index"] intValue] : -1;
	[self setNeedsDisplay:YES];
}


//-- mouseUp
// マウスが離された時の処理
-(void) mouseUp:(NSEvent *) event
{
	NSPoint point = [self convertPoint:[event locationInWindow] fromView:nil];
	int index = [self cellIndexAtPoint:point];
	if(index >= 0 && index == _pressedIndex){
		[self setSelectedIndex:_pressedIndex];
	}
	_pressedIndex = -1;
	[self setNeedsDisplay:YES];
}


-(NSDictionary*) slotAtPoint:(NSPoint)point
{
	if (point.y < 0 || point.y > [self bounds].size.height) return nil;
	for (NSDictionary* slot in [self slots]) {
		NSRect frame = [slot[@"rect"] rectValue];
		if (point.x >= NSMinX(frame) && point.x < NSMaxX(frame)) return slot;
	}
	return nil;
}


//-- cellIndexAtPoint
// 座標とcell indexの対応づけを行う (一覧ボタンと「»」は -1)
-(int) cellIndexAtPoint:(NSPoint) point
{
	NSDictionary* slot = [self slotAtPoint:point];
	NSInteger index = slot ? [slot[@"index"] integerValue] : -1;
	return index >= 0 ? (int)index : -1;
}


//-- cellAtIndex
// indexからNSCellを返す
-(NSCell*) cellAtIndex:(int) index
{
	if(index >= 0 && index < [_matrixCells count]){
		return [_matrixCells objectAtIndex:index];
	}
	return nil;
}


//-- setSelectedIndex
// 選択しているindexを設定する
-(void) setSelectedIndex:(int) index
{
	if(index >=0 && index < [_matrixCells count]){
		_selectedIndex = index;
		ACBindingItem* item = [[self bindingItems] objectForKey:kMatrixSelectionBindingIdentifier];
		[[item observedController] setValue:[NSNumber numberWithInt:_selectedIndex]
								 forKeyPath:[item observedKeyPath]];
		[self performClick:nil];
	}
}


#pragma mark Bindings
//-- bindingItems
// bindingItemを返す
-(NSDictionary*) bindingItems
{
	if(!_bindingItems){
		_bindingItems = [[NSDictionary alloc] initWithObjectsAndKeys:
			[ACBindingItem bindingItemFromSelector:@selector(observeValue:)
										valueClass:[NSArray class]
										identifier:(__bridge const void *)(kMatrixValueBindingIdentifier)]
			, kMatrixValueBindingIdentifier,
			[ACBindingItem bindingItemFromSelector:@selector(observeSelectedIndex:)
										valueClass:[NSNumber class]
										identifier:(__bridge const void *)(kMatrixSelectionBindingIdentifier)]
			, kMatrixSelectionBindingIdentifier,
			nil];
	}

	return _bindingItems;
}


//-- valueClassForBinding:
//
-(Class) valueClassForBinding:(NSString *)binding {
	ACBindingItem* item = [[self bindingItems] objectForKey:binding];
	if(item){
		return [item valueClass];
	}else{
		return [super valueClassForBinding:binding];
	}
}



//-- bind:toObject:withKeyPath:options:
//
- (void)		bind : (NSString *) binding
			toObject : (id) observableObject
		 withKeyPath : (NSString *) keyPath
			 options : (NSDictionary *) options
{
	ACBindingItem* item = [[self bindingItems] objectForKey:binding];
	if(item){
		[item setObservedController:observableObject];
		[item setObservedKeyPath:keyPath];
		[item setTransformerName:[options objectForKey:@"NSValueTransformerName"]];
		[observableObject addObserver:self
						   forKeyPath:keyPath
							  options:0
							  context:[item identifier]];
        if([self respondsToSelector:[item selector]]){
            ((void (*)(id, SEL, id))objc_msgSend)(self, [item selector], item);
        }
	}else{
		[super bind:binding toObject:observableObject withKeyPath:keyPath options:options];
	}
}    



//-- observeValueForKeyPath:ofObject:change:context:
//
- (void) observeValueForKeyPath : (NSString *) keyPath
					   ofObject : (id) object
						 change : (NSDictionary *) change
						context : (void *) context
{
	ACBindingItem* item = [[self bindingItems] objectForKey:(__bridge id)(context)];
	if(item && [self respondsToSelector:[item selector]]){
        ((void (*)(id, SEL, id))objc_msgSend)(self, [item selector], item);
    }else{
		[super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
	}
}    


//-- infoForBinding
//
- (NSDictionary*) infoForBinding : (NSString *) binding
{
	ACBindingItem* item = [[self bindingItems] objectForKey:binding];
	if(item){
		return [item infoForBinding];
	}else{
		return [super infoForBinding:binding];
	}
}


//-- unbind
// 
- (void) unbind : (NSString *) binding
{
	ACBindingItem* item = [[self bindingItems] objectForKey:binding];
	if(item){
		[[item observedController] removeObserver:self forKeyPath:[item observedKeyPath]];
		[item unbind];
	}else{
		[super unbind:binding];
	}
}


//-- unbindAll
// 全てのobserverからselfを除く
-(void) unbindAll
{
	NSEnumerator* e = [[self bindingItems] objectEnumerator];
	ACBindingItem* item;
	while(item = [e nextObject]){
		[[item observedController] removeObserver:self forKeyPath:[item observedKeyPath]];
		[item unbind];
	}
}


#pragma mark Observer
//-- observeValue 
// メニュータイトルの設定
-(void) observeValue:(ACBindingItem*) item
{
	id value = [[item observedController] valueForKeyPath:[item observedKeyPath]];
	if(value && [value isKindOfClass:[item valueClass]]){
		[self setContentsArray:value];
		// タブが増減・並べ替えされても辞書は替えず, 今の辞書のタブを選び直してもらう
		// (以前は同じ位置のタブを押したことにしていたので, 並べ替えると別の辞書に替わっていた)
		id target = [self target];
		if ([target respondsToSelector:@selector(syncQuickTabSelection)]) {
			dispatch_async(dispatch_get_main_queue(), ^{ [target performSelector:@selector(syncQuickTabSelection)]; });
		}
	}else{
		[_matrixCells removeAllObjects];
		[self setNeedsDisplay:YES];
	}
}


//-- observeSelectedIndex
// 選択されたindexの変更
-(void) observeSelectedIndex:(ACBindingItem*) item
{
	id value = [[item observedController] valueForKeyPath:[item observedKeyPath]];
	if(value && [value isKindOfClass:[item valueClass]]){
		int index = [value intValue];
		if(index >=0 && index < [_matrixCells count]){
			_selectedIndex = index;
		}else{
			_selectedIndex = -1;
		}
	}
	[[self window] invalidateCursorRectsForView:self];
	[self setNeedsDisplay:YES];
}


//-- setContentsArray
// ButtonCellの中身を変更する
-(void) setContentsArray:(NSArray*) array
{
	int i;
	for(i=0; i<[array count]; i++){
		NSButtonCell* cell = (i < [_matrixCells count]) ? [_matrixCells objectAtIndex:i] : [self appendCell];
		id it = [array objectAtIndex:i];
		[cell bind:@"title" toObject:it withKeyPath:@"tagName" options:nil];
		[cell setTag:i];
	}
	while([array count] < [_matrixCells count]){
		[_matrixCells removeLastObject];
	}
	_contents = [array copy];
	[[self window] invalidateCursorRectsForView:self];
	[self setNeedsDisplay:YES];
}

@end
