//	WordListController.m
//	kotonoko
//

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "WordListController.h"
#import "DictionaryIndex.h"
#import "ToolsController.h"

static NSString* const kWordKey = @"word";
static NSString* const kDefinitionKey = @"definition";
static NSString* const kDictionaryKey = @"dictionary";
static NSString* const kAddedKey = @"added";


@interface WordListController () {
	NSMutableArray<NSMutableDictionary*>* _words;
	NSTableView* _table;
	NSTextField* _countLabel;
	NSPopUpButton* _formatPopup;
}
@end


@implementation WordListController

+(WordListController*) sharedController
{
	static WordListController* shared = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ shared = [[WordListController alloc] init]; });
	return shared;
}


+(NSString*) storagePath
{
	return [[[DictionaryIndex indexDirectory] stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"WordList.json"];
}


-(instancetype) init
{
	self = [super initWithWindow:nil];
	if (self) {
		_words = [NSMutableArray array];
		NSData* data = [NSData dataWithContentsOfFile:[[self class] storagePath]];
		NSArray* stored = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil] : nil;
		if ([stored isKindOfClass:[NSArray class]]) {
			for (id item in stored) {
				if ([item isKindOfClass:[NSDictionary class]] && [item[kWordKey] isKindOfClass:[NSString class]]) [_words addObject:[item mutableCopy]];
			}
		}
	}
	return self;
}


-(void) save
{
	NSString* path = [[self class] storagePath];
	[[NSFileManager defaultManager] createDirectoryAtPath:[path stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
	NSData* data = [NSJSONSerialization dataWithJSONObject:_words options:NSJSONWritingPrettyPrinted error:nil];
	[data writeToFile:path atomically:YES];
}


-(NSUInteger) count
{
	return [_words count];
}


-(void) addWord:(NSString*)word definition:(NSString*)definition dictionary:(NSString*)dictionary
{
	word = [word stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if ([word length] == 0) return;
	definition = [definition stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
	if ([definition length] > 4000) definition = [[definition substringToIndex:4000] stringByAppendingString:@"…"];
	// 同じ辞書の同じ語は新しい内容で置き換えて先頭に
	for (NSUInteger i = 0; i < [_words count]; i++) {
		if ([_words[i][kWordKey] isEqualToString:word] && [_words[i][kDictionaryKey] isEqualToString:dictionary ?: @""]) {
			[_words removeObjectAtIndex:i];
			break;
		}
	}
	NSISO8601DateFormatter* formatter = [[NSISO8601DateFormatter alloc] init];
	[_words insertObject:[@{kWordKey: word, kDefinitionKey: definition, kDictionaryKey: dictionary ?: @"",
							kAddedKey: [formatter stringFromDate:[NSDate date]]} mutableCopy] atIndex:0];
	[self save];
	[_table reloadData];
	[self updateCountLabel];
}


#pragma mark Window
-(void) buildWindow
{
	NSWindow* window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 640, 420)
												   styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskMiniaturizable)
													 backing:NSBackingStoreBuffered defer:YES];
	window.title = NSLocalizedString(@"Word List", @"word list window title");
	window.minSize = NSMakeSize(420, 240);
	window.releasedWhenClosed = NO;
	[window setFrameAutosaveName:@"WordListWindow"];
	NSView* content = window.contentView;

	NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 44, 640, 376)];
	scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	scroll.hasVerticalScroller = YES;
	scroll.borderType = NSNoBorder;
	_table = [[NSTableView alloc] initWithFrame:scroll.bounds];
	_table.usesAlternatingRowBackgroundColors = YES;
	_table.allowsMultipleSelection = YES;
	_table.columnAutoresizingStyle = NSTableViewLastColumnOnlyAutoresizingStyle;
	NSArray* columns = @[@[kWordKey, NSLocalizedString(@"Word", @"word list column"), @160],
						 @[kDefinitionKey, NSLocalizedString(@"Definition", @"word list column"), @330],
						 @[kDictionaryKey, NSLocalizedString(@"Dictionary", @"word list column"), @130]];
	for (NSArray* c in columns) {
		NSTableColumn* column = [[NSTableColumn alloc] initWithIdentifier:c[0]];
		column.title = c[1];
		column.width = [c[2] doubleValue];
		column.resizingMask = NSTableColumnUserResizingMask | NSTableColumnAutoresizingMask;
		[_table addTableColumn:column];
	}
	_table.dataSource = self;
	_table.delegate = self;
	_table.target = self;
	_table.doubleAction = @selector(lookUpSelectedWord:);
	scroll.documentView = _table;
	[content addSubview:scroll];

	NSButton* remove = [NSButton buttonWithTitle:NSLocalizedString(@"Remove", @"word list remove") target:self action:@selector(removeSelectedWords:)];
	remove.frame = NSMakeRect(12, 8, 96, 28);
	[content addSubview:remove];

	_countLabel = [NSTextField labelWithString:@""];
	_countLabel.frame = NSMakeRect(116, 14, 200, 18);
	_countLabel.textColor = [NSColor secondaryLabelColor];
	[content addSubview:_countLabel];

	NSButton* export = [NSButton buttonWithTitle:NSLocalizedString(@"Export…", @"word list export") target:self action:@selector(exportWordList:)];
	export.frame = NSMakeRect(640 - 12 - 110, 8, 110, 28);
	export.autoresizingMask = NSViewMinXMargin;
	[content addSubview:export];

	self.window = window;
	[window center];
	[self updateCountLabel];
}


-(void) updateCountLabel
{
	_countLabel.stringValue = ([_words count] == 1) ? NSLocalizedString(@"1 word", @"word list count (one)")
		: [NSString stringWithFormat:NSLocalizedString(@"%lu words", @"word list count"), (unsigned long)[_words count]];
}


-(IBAction) showWordList:(id)sender
{
	if (!self.window) [self buildWindow];
	[_table reloadData];
	[self showWindow:sender];
}


-(IBAction) removeSelectedWords:(id)sender
{
	NSIndexSet* rows = [_table selectedRowIndexes];
	if ([rows count] == 0) return;
	[_words removeObjectsAtIndexes:rows];
	[self save];
	[_table reloadData];
	[self updateCountLabel];
}


-(void) keyDown:(NSEvent*)event
{
	unichar c = [[event charactersIgnoringModifiers] length] ? [[event charactersIgnoringModifiers] characterAtIndex:0] : 0;
	if (c == NSDeleteCharacter || c == NSBackspaceCharacter || c == NSDeleteFunctionKey) {
		[self removeSelectedWords:nil];
	} else {
		[super keyDown:event];
	}
}


-(void) lookUpSelectedWord:(id)sender
{
	NSInteger row = [_table clickedRow];
	if (row < 0 || row >= (NSInteger)[_words count]) return;
	NSURLComponents* components = [[NSURLComponents alloc] init];
	components.scheme = @"kotonoko";
	components.host = @"search";
	components.queryItems = @[[NSURLQueryItem queryItemWithName:@"q" value:_words[row][kWordKey]]];
	[[ToolsController sharedController] handleKotonokoURL:[components URL]];
}


#pragma mark Table
-(NSInteger) numberOfRowsInTableView:(NSTableView*)tableView
{
	return [_words count];
}


-(id) tableView:(NSTableView*)tableView objectValueForTableColumn:(NSTableColumn*)column row:(NSInteger)row
{
	NSString* value = _words[row][[column identifier]] ?: @"";
	if ([[column identifier] isEqualToString:kDefinitionKey]) {
		value = [[value componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
	}
	return value;
}


-(BOOL) tableView:(NSTableView*)tableView shouldEditTableColumn:(NSTableColumn*)column row:(NSInteger)row
{
	return NO;
}


#pragma mark Export
static NSString* CSVField(NSString* s)
{
	s = s ?: @"";
	return [NSString stringWithFormat:@"\"%@\"", [s stringByReplacingOccurrencesOfString:@"\"" withString:@"\"\""]];
}


static NSString* AnkiField(NSString* s)
{
	NSMutableString* html = [(s ?: @"") mutableCopy];
	[html replaceOccurrencesOfString:@"&" withString:@"&amp;" options:0 range:NSMakeRange(0, [html length])];
	[html replaceOccurrencesOfString:@"<" withString:@"&lt;" options:0 range:NSMakeRange(0, [html length])];
	[html replaceOccurrencesOfString:@">" withString:@"&gt;" options:0 range:NSMakeRange(0, [html length])];
	[html replaceOccurrencesOfString:@"\t" withString:@" " options:0 range:NSMakeRange(0, [html length])];
	[html replaceOccurrencesOfString:@"\r\n" withString:@"<br>" options:0 range:NSMakeRange(0, [html length])];
	[html replaceOccurrencesOfString:@"\n" withString:@"<br>" options:0 range:NSMakeRange(0, [html length])];
	[html replaceOccurrencesOfString:@"\r" withString:@"<br>" options:0 range:NSMakeRange(0, [html length])];
	return html;
}


-(NSString*) exportedStringForAnki:(BOOL)anki
{
	NSMutableString* out = [NSMutableString string];
	if (anki) {
		// Anki 2.1.54 以降はこの見出しで区切り文字・HTML・タグの列を判断する
		[out appendString:@"#separator:tab\n#html:true\n#tags column:3\n"];
		for (NSDictionary* w in [_words reverseObjectEnumerator]) {
			NSString* tag = [[w[kDictionaryKey] ?: @"" componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] componentsJoinedByString:@"_"];
			[out appendFormat:@"%@\t%@\t%@\n", AnkiField(w[kWordKey]), AnkiField(w[kDefinitionKey]), AnkiField(tag)];
		}
	} else {
		[out appendString:@"word,definition,dictionary,added\n"];
		for (NSDictionary* w in [_words reverseObjectEnumerator]) {
			[out appendFormat:@"%@,%@,%@,%@\n", CSVField(w[kWordKey]), CSVField(w[kDefinitionKey]), CSVField(w[kDictionaryKey]), CSVField(w[kAddedKey])];
		}
	}
	return out;
}


-(IBAction) exportWordList:(id)sender
{
	NSSavePanel* panel = [NSSavePanel savePanel];
	_formatPopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 260, 26) pullsDown:NO];
	[_formatPopup addItemsWithTitles:@[NSLocalizedString(@"Anki (tab-separated)", @"export format"), NSLocalizedString(@"CSV (UTF-8)", @"export format")]];
	NSTextField* label = [NSTextField labelWithString:NSLocalizedString(@"Format:", @"export format label")];
	NSStackView* accessory = [NSStackView stackViewWithViews:@[label, _formatPopup]];
	accessory.edgeInsets = NSEdgeInsetsMake(8, 12, 8, 12);
	panel.accessoryView = accessory;
	panel.nameFieldStringValue = NSLocalizedString(@"Word List", @"word list window title");
	panel.allowedContentTypes = @[UTTypePlainText];
	panel.allowsOtherFileTypes = YES;
	__weak NSSavePanel* weakPanel = panel;
	__weak NSPopUpButton* popup = _formatPopup;
	[_formatPopup setTarget:self];
	[_formatPopup setAction:@selector(formatChanged:)];
	void (^save)(NSModalResponse) = ^(NSModalResponse result) {
		if (result != NSModalResponseOK) return;
		BOOL anki = [popup indexOfSelectedItem] == 0;
		NSString* text = [self exportedStringForAnki:anki];
		NSError* error = nil;
		if (![text writeToURL:[weakPanel URL] atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
			[[NSAlert alertWithError:error] runModal];
		}
	};
	if (self.window && [self.window isVisible]) {
		[panel beginSheetModalForWindow:self.window completionHandler:save];
	} else {
		save([panel runModal]);
	}
}


-(void) formatChanged:(NSPopUpButton*)sender
{
	NSSavePanel* panel = (NSSavePanel*)[sender window];
	if (![panel isKindOfClass:[NSSavePanel class]]) return;
	BOOL anki = [sender indexOfSelectedItem] == 0;
	panel.allowedContentTypes = @[anki ? UTTypePlainText : UTTypeCommaSeparatedText];
	NSString* name = [[panel nameFieldStringValue] stringByDeletingPathExtension];
	panel.nameFieldStringValue = [name stringByAppendingPathExtension:anki ? @"txt" : @"csv"];
}

@end
