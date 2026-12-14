//	ContentsView.m
//	kotonoko
//
//	Copyright 2001 - 2014 Atsushi Tagami. All rights reserved.
//


#import "EBookContainer.h"
#import "ContentsController.h"
#import "ContentsView.h"
#import "PreferenceModal.h"

void* kLinkAttributesBindingIdentifier = (void*) @"linkAttribute";

@implementation ContentsView

//-- awakeFromNib
// 初期化ルーチン
- (void) awakeFromNib
{
    [self setAllowsUndo:NO];
    [self setEditable:NO];
    [self setSelectable:YES];
    [self setRichText:YES];
    [self setImportsGraphics:YES];
    [self setTextContainerInset:NSMakeSize(0.0f, 4.0f)];
	[self setDisplaysLinkToolTips:NO];
	// 背景は外観 (ライト/ダーク) に追従するシステム色にする
	[self setDrawsBackground:YES];
	[self setBackgroundColor:[NSColor textBackgroundColor]];
	[[self enclosingScrollView] setBackgroundColor:[NSColor textBackgroundColor]];
    
	[[PreferenceModal sharedPreference] addObserver:self
										 forKeyPath:kLinkColor
											options:NSKeyValueObservingOptionNew
											context:kLinkAttributesBindingIdentifier];
    [[PreferenceModal sharedPreference] addObserver:self
										 forKeyPath:kLinkUnderLine
											options:NSKeyValueObservingOptionNew
											context:kLinkAttributesBindingIdentifier];
	
	[self observeLinkAttributes];
}


//-- dealloc
// デストラクタ
- (void) dealloc
{
	[[PreferenceModal sharedPreference] removeObserver:self forKeyPath:kLinkColor];
	[[PreferenceModal sharedPreference] removeObserver:self forKeyPath:kLinkUnderLine];
	
}


//-- finalize
// 後片付け


#pragma mark Observer
//-- observeValueForKeyPath:ofObject:change:context:
//
- (void) observeValueForKeyPath : (NSString *) keyPath
					   ofObject : (id) object
						 change : (NSDictionary *) change
						context : (void *) context
{
	if(context == kLinkAttributesBindingIdentifier){
		[self observeLinkAttributes];
	}else{
		[super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
	}
}


//-- observeLinkAttributes
// linkの色を設定する
-(void) observeLinkAttributes
{
	BOOL hasUnderLine = [[PreferenceModal prefForKey:kLinkUnderLine] boolValue]
        && self.layoutOrientation != NSTextLayoutOrientationVertical;
	
	[self setLinkTextAttributes:[NSDictionary dictionaryWithObjectsAndKeys:
		[NSNumber numberWithInt:(hasUnderLine ? NSUnderlineStyleSingle : NSUnderlineStyleNone)], NSUnderlineStyleAttributeName,
		[PreferenceModal colorForKey:kLinkColor], NSForegroundColorAttributeName,
		[NSCursor pointingHandCursor], NSCursorAttributeName,
		nil]];
	[self setNeedsDisplay:YES];
}



#pragma mark Copy
//-- plainStringForRange:
// 外字の画像は代替文字 (無ければ〓) に, 罫線などの画像は取り除いた文字列
+(NSString*) plainStringFromAttributedString:(NSAttributedString*) text range:(NSRange) range
{
	NSMutableString* plain = [NSMutableString string];
	[text enumerateAttributesInRange:range options:0 usingBlock:^(NSDictionary* attrs, NSRange r, BOOL* stop) {
		NSString* alternative = attrs[KotonokoAlternativeTextAttributeName];
		if (alternative) {
			[plain appendString:alternative];
			return;
		}
		NSString* part = [[text string] substringWithRange:r];
		if (attrs[NSAttachmentAttributeName]) {
			part = [part stringByReplacingOccurrencesOfString:@"\uFFFC" withString:@""];
		}
		[plain appendString:part];
	}];
	[plain replaceOccurrencesOfString:@"\r" withString:@"\n" options:0 range:NSMakeRange(0, [plain length])];
	return plain;
}


-(NSString*) plainSelectedString
{
	NSMutableArray* parts = [NSMutableArray array];
	for (NSValue* value in [self selectedRanges]) {
		NSRange range = [value rangeValue];
		if (range.length > 0) [parts addObject:[[self class] plainStringFromAttributedString:[self textStorage] range:range]];
	}
	return [parts componentsJoinedByString:@"\n"];
}


static BOOL IsStringType(NSString* type)
{
	return [type isEqualToString:NSPasteboardTypeString] || [type isEqualToString:@"NSStringPboardType"];
}


// 文字列としてコピーするときは外字を代替文字にする (リッチテキストには画像のまま入る)
-(BOOL) writeSelectionToPasteboard:(NSPasteboard*) pboard types:(NSArray<NSPasteboardType>*) types
{
	BOOL written = [super writeSelectionToPasteboard:pboard types:types];
	BOOL wantsString = NO;
	for (NSString* type in types) if (IsStringType(type)) wantsString = YES;
	if (wantsString) {
		NSString* plain = [self plainSelectedString];
		if ([plain length] > 0) {
			if (![[pboard types] containsObject:NSPasteboardTypeString]) [pboard addTypes:@[NSPasteboardTypeString] owner:nil];
			written = [pboard setString:plain forType:NSPasteboardTypeString] || written;
		}
	}
	return written;
}


-(BOOL) writeSelectionToPasteboard:(NSPasteboard*) pboard type:(NSPasteboardType) type
{
	if (IsStringType(type)) {
		NSString* plain = [self plainSelectedString];
		if ([plain length] > 0) return [pboard setString:plain forType:NSPasteboardTypeString];
	}
	return [super writeSelectionToPasteboard:pboard type:type];
}

@end
