//	ToolsController.m
//	kotonoko
//

#import <Carbon/Carbon.h>
#import <ApplicationServices/ApplicationServices.h>
#import <AVFoundation/AVFoundation.h>
#import <NaturalLanguage/NaturalLanguage.h>
#import "ToolsController.h"
#import "EBookController.h"
#import "WindowController.h"
#import "ContentsController.h"
#import "ContentsView.h"
#import "DictionaryManager.h"
#import "DictionaryBinder.h"
#import "DictionaryBinderManager.h"
#import "DictionaryListItem.h"
#import "DictionaryElement.h"
#import "FullTextIndexer.h"
#import "WordListController.h"
#import "PreferenceModal.h"
#import "PreferenceDefines.h"
#import "LocalBook.h"
#import "EBook.h"

static NSString* const kURLScheme = @"kotonoko";
static const NSInteger kPopupMaxEntries = 4;


// Esc で閉じるパネル
@interface LookupPanel : NSPanel
@end

@implementation LookupPanel
-(BOOL) canBecomeKeyWindow { return YES; }
-(void) cancelOperation:(id)sender { [self orderOut:sender]; }
@end


@interface ToolsController () {
	BOOL _ready;
	NSMutableArray<NSURL*>* _pendingURLs;
	AVSpeechSynthesizer* _synthesizer;
	EventHotKeyRef _hotKey;
	BOOL _hotKeyHandlerInstalled;
	LookupPanel* _popup;
	NSTextView* _popupText;
	NSTextField* _popupTitle;
	NSString* _popupWord;
}
-(void) hotKeyPressed;
@end


static OSStatus HotKeyHandler(EventHandlerCallRef next, EventRef event, void* userData)
{
	dispatch_async(dispatch_get_main_queue(), ^{
		[[ToolsController sharedController] hotKeyPressed];
	});
	return noErr;
}


@implementation ToolsController

+(ToolsController*) sharedController
{
	static ToolsController* shared = nil;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ shared = [[ToolsController alloc] init]; });
	return shared;
}


-(instancetype) init
{
	self = [super init];
	if (self) {
		_pendingURLs = [NSMutableArray array];
	}
	return self;
}


-(WindowController*) windowController
{
	return [(EBookController*)[NSApp delegate] windowController];
}


#pragma mark Launch
-(void) registerURLHandler
{
	[[NSAppleEventManager sharedAppleEventManager] setEventHandler:self
													   andSelector:@selector(handleGetURLEvent:withReplyEvent:)
													 forEventClass:kInternetEventClass
														andEventID:kAEGetURL];
}


-(void) applicationDidLoadDictionaries
{
	if (_ready) return;
	_ready = YES;
	[self installMenus];
	[self updateHotKey];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(fullTextIndexDidChange:)
												 name:FullTextIndexDidChangeNotification object:nil];
	NSArray* pending = [_pendingURLs copy];
	[_pendingURLs removeAllObjects];
	for (NSURL* url in pending) [self handleKotonokoURL:url];
}


-(void) fullTextIndexDidChange:(NSNotification*)notification
{
	WindowController* wc = [self windowController];
	[wc changeSearchMethod:[wc searchMethod]];	// 検索方法の一覧を作り直す
}


#pragma mark Menus
-(NSMenuItem*) itemWithTitle:(NSString*)title action:(SEL)action key:(NSString*)key modifiers:(NSEventModifierFlags)modifiers target:(id)target
{
	NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key ?: @""];
	item.keyEquivalentModifierMask = modifiers;
	item.target = target;
	return item;
}


-(void) installMenus
{
	NSMenu* mainMenu = [NSApp mainMenu];
	if (!mainMenu || [mainMenu indexOfItemWithTitle:NSLocalizedString(@"Tools", @"tools menu")] >= 0) return;
	NSInteger insertAt = [mainMenu numberOfItems] - 1;	// ヘルプの前
	NSMenu* windowsMenu = [NSApp windowsMenu];
	for (NSInteger i = 0; i < [mainMenu numberOfItems]; i++) {
		if (windowsMenu && [[mainMenu itemAtIndex:i] submenu] == windowsMenu) { insertAt = i; break; }
	}

	// 表示メニュー: 拡大・縮小 (ウインドウの responder chain に送る) と読み上げ
	NSMenu* view = [[NSMenu alloc] initWithTitle:NSLocalizedString(@"View", @"view menu")];
	[view addItem:[self itemWithTitle:NSLocalizedString(@"Zoom In", @"zoom in") action:@selector(makeTextLarger:) key:@"+" modifiers:NSEventModifierFlagCommand target:nil]];
	NSMenuItem* zoomInAlt = [self itemWithTitle:NSLocalizedString(@"Zoom In", @"zoom in") action:@selector(makeTextLarger:) key:@"=" modifiers:NSEventModifierFlagCommand target:nil];
	zoomInAlt.hidden = YES;
	zoomInAlt.allowsKeyEquivalentWhenHidden = YES;
	[view addItem:zoomInAlt];
	[view addItem:[self itemWithTitle:NSLocalizedString(@"Zoom Out", @"zoom out") action:@selector(makeTextSmaller:) key:@"-" modifiers:NSEventModifierFlagCommand target:nil]];
	[view addItem:[self itemWithTitle:NSLocalizedString(@"Actual Size", @"actual size") action:@selector(makeTextStandardSize:) key:@"0" modifiers:NSEventModifierFlagCommand target:nil]];
	[view addItem:[NSMenuItem separatorItem]];
	[view addItem:[self itemWithTitle:NSLocalizedString(@"Speak", @"speak") action:@selector(speakContents:) key:@"s" modifiers:NSEventModifierFlagCommand | NSEventModifierFlagOption target:self]];
	[view addItem:[self itemWithTitle:NSLocalizedString(@"Stop Speaking", @"stop speaking") action:@selector(stopSpeaking:) key:@"" modifiers:0 target:self]];
	NSMenuItem* viewItem = [[NSMenuItem alloc] initWithTitle:view.title action:nil keyEquivalent:@""];
	viewItem.submenu = view;
	[mainMenu insertItem:viewItem atIndex:insertAt++];

	// ツールメニュー
	NSMenu* tools = [[NSMenu alloc] initWithTitle:NSLocalizedString(@"Tools", @"tools menu")];
	[tools addItem:[self itemWithTitle:NSLocalizedString(@"Add to Word List", @"add to word list") action:@selector(addToWordList:) key:@"d" modifiers:NSEventModifierFlagCommand target:self]];
	[tools addItem:[self itemWithTitle:NSLocalizedString(@"Show Word List", @"show word list") action:@selector(showWordList:) key:@"D" modifiers:NSEventModifierFlagCommand target:self]];
	[tools addItem:[NSMenuItem separatorItem]];
	[tools addItem:[self itemWithTitle:NSLocalizedString(@"Build Full-Text Index", @"build full text index") action:@selector(buildFullTextIndex:) key:@"" modifiers:0 target:self]];
	[tools addItem:[self itemWithTitle:NSLocalizedString(@"Delete Full-Text Index", @"delete full text index") action:@selector(removeFullTextIndex:) key:@"" modifiers:0 target:self]];
	[tools addItem:[NSMenuItem separatorItem]];
	[tools addItem:[self itemWithTitle:NSLocalizedString(@"Use Online Dictionaries", @"use net dictionaries") action:@selector(toggleNetDictionaries:) key:@"" modifiers:0 target:self]];
	[tools addItem:[self itemWithTitle:NSLocalizedString(@"Use macOS Dictionaries", @"use system dictionaries") action:@selector(toggleSystemDictionaries:) key:@"" modifiers:0 target:self]];
	[tools addItem:[self itemWithTitle:NSLocalizedString(@"Also Search Base Forms", @"lemma search") action:@selector(toggleLemmaSearch:) key:@"" modifiers:0 target:self]];
	[tools addItem:[self itemWithTitle:NSLocalizedString(@"Look Up from Any App with ⌃⌥K", @"global hot key") action:@selector(toggleGlobalHotKey:) key:@"" modifiers:0 target:self]];
	NSMenuItem* toolsItem = [[NSMenuItem alloc] initWithTitle:tools.title action:nil keyEquivalent:@""];
	toolsItem.submenu = tools;
	[mainMenu insertItem:toolsItem atIndex:insertAt];
}


-(EBDictionary*) currentEPWINGDictionary
{
	DictionaryBinder* binder = [[self windowController] currentDictionaryBinder];
	if (![binder isKindOfClass:[SingleBinder class]]) return nil;
	id item = [(SingleBinder*)binder dictionaryItem];
	return [item isKindOfClass:[EBDictionary class]] ? item : nil;
}


-(BOOL) validateMenuItem:(NSMenuItem*)item
{
	SEL action = [item action];
	if (action == @selector(toggleNetDictionaries:)) {
		item.state = [[PreferenceModal prefForKey:kUseNetDictionaries] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
	} else if (action == @selector(toggleSystemDictionaries:)) {
		item.state = [[PreferenceModal prefForKey:kUseSystemDictionaries] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
	} else if (action == @selector(toggleLemmaSearch:)) {
		item.state = [[PreferenceModal prefForKey:kLemmaSearch] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
	} else if (action == @selector(toggleGlobalHotKey:)) {
		item.state = [[PreferenceModal prefForKey:kGlobalHotKey] boolValue] ? NSControlStateValueOn : NSControlStateValueOff;
	} else if (action == @selector(buildFullTextIndex:)) {
		EBDictionary* dictionary = [self currentEPWINGDictionary];
		if (!dictionary) return NO;
		if ([FullTextIndexer isBuildingIndexForDictionary:dictionary]) return NO;
		item.title = [FullTextIndexer hasIndexForDictionary:dictionary]
			? NSLocalizedString(@"Rebuild Full-Text Index", @"rebuild full text index")
			: NSLocalizedString(@"Build Full-Text Index", @"build full text index");
	} else if (action == @selector(removeFullTextIndex:)) {
		EBDictionary* dictionary = [self currentEPWINGDictionary];
		return dictionary && [FullTextIndexer hasIndexForDictionary:dictionary];
	} else if (action == @selector(stopSpeaking:)) {
		return [_synthesizer isSpeaking];
	} else if (action == @selector(addToWordList:) || action == @selector(speakContents:)) {
		return [[self currentHeadword] length] > 0 || [[self selectedContentsText] length] > 0;
	}
	return YES;
}


#pragma mark Toggles
-(void) togglePref:(NSString*)key
{
	BOOL value = [[PreferenceModal prefForKey:key] boolValue];
	[PreferenceModal setPref:@(!value) forKey:key];
}

-(IBAction) toggleNetDictionaries:(id)sender { [self togglePref:kUseNetDictionaries]; }
-(IBAction) toggleSystemDictionaries:(id)sender { [self togglePref:kUseSystemDictionaries]; }
-(IBAction) toggleLemmaSearch:(id)sender { [self togglePref:kLemmaSearch]; }
-(IBAction) toggleGlobalHotKey:(id)sender
{
	[self togglePref:kGlobalHotKey];
	[self updateHotKey];
}


#pragma mark Current Entry
-(NSTextView*) contentsTextView
{
	return [[[self windowController] contentsController] textView];
}


-(NSString*) selectedContentsText
{
	NSTextView* textView = [self contentsTextView];
	if ([textView isKindOfClass:[ContentsView class]]) return [(ContentsView*)textView plainSelectedString];
	return [[[textView string] substringWithRange:[textView selectedRange]] copy];
}


-(NSString*) contentsPlainText
{
	NSTextView* textView = [self contentsTextView];
	NSTextStorage* storage = [textView textStorage];
	if ([storage length] == 0) return @"";
	return [ContentsView plainStringFromAttributedString:storage range:NSMakeRange(0, [storage length])];
}


// 選んでいる見出し (無ければ本文の1行目)
-(NSString*) currentHeadword
{
	WindowController* wc = [self windowController];
	NSInteger row = [[wc headingTable] selectedRow];
	NSArray* results = [wc resultsArray];
	if (row >= 0 && row < (NSInteger)[results count] && [results[row] canSelect]) {
		return [results[row] string];
	}
	NSString* text = [self contentsPlainText];
	if ([text length] == 0) return nil;
	return [[text substringWithRange:[text lineRangeForRange:NSMakeRange(0, 0)]]
			stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}


// 選んでいる見出しの辞書名
-(NSString*) currentDictionaryName
{
	WindowController* wc = [self windowController];
	NSInteger row = [[wc headingTable] selectedRow];
	NSArray* results = [wc resultsArray];
	for (NSInteger i = MIN(row, (NSInteger)[results count] - 1); i >= 0; i--) {
		if (![results[i] canSelect]) return [results[i] string];
	}
	return [[wc currentDictionaryBinder] title];
}


#pragma mark Word List
-(IBAction) addToWordList:(id)sender
{
	NSString* word = [self currentHeadword];
	if ([word length] == 0) return;
	NSString* definition = [self contentsPlainText];
	// 本文の先頭の見出しは除く (品詞などの続きは残す)
	NSString* trimmed = [definition stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if ([trimmed hasPrefix:word]) definition = [trimmed substringFromIndex:[word length]];
	[[WordListController sharedController] addWord:word definition:definition dictionary:[self currentDictionaryName]];

	// 加えたことを短く知らせる
	NSWindow* window = [[self windowController] window];
	NSTextField* note = [NSTextField labelWithString:[NSString stringWithFormat:NSLocalizedString(@"Added “%@” to the word list", @"added to word list"), word]];
	note.wantsLayer = YES;
	note.drawsBackground = YES;
	note.backgroundColor = [NSColor windowBackgroundColor];
	note.textColor = [NSColor labelColor];
	note.bordered = YES;
	[note sizeToFit];
	NSView* content = [window contentView];
	note.frame = NSMakeRect(NSMidX(content.bounds) - NSWidth(note.frame) / 2 - 8, 16, NSWidth(note.frame) + 16, NSHeight(note.frame) + 6);
	note.alignment = NSTextAlignmentCenter;
	note.autoresizingMask = NSViewMinXMargin | NSViewMaxXMargin;
	[content addSubview:note];
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		[note removeFromSuperview];
	});
}


-(IBAction) showWordList:(id)sender
{
	[[WordListController sharedController] showWordList:sender];
}


#pragma mark Speech
// 読み仮名と見出しを分ける括弧などを除く (たべる【食べる】 → たべる)
-(NSString*) speakableHeadword:(NSString*)headword
{
	NSString* s = headword;
	for (NSString* open in @[@"【", @"〔", @"［", @"[", @"(", @"（"]) {
		NSRange r = [s rangeOfString:open];
		if (r.location != NSNotFound && r.location > 0) s = [s substringToIndex:r.location];
	}
	return [s stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" 　・-‐"]];
}


-(void) speakText:(NSString*)text
{
	if ([text length] == 0) return;
	if (!_synthesizer) _synthesizer = [[AVSpeechSynthesizer alloc] init];
	[_synthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
	AVSpeechUtterance* utterance = [AVSpeechUtterance speechUtteranceWithString:text];
	NLLanguageRecognizer* recognizer = [[NLLanguageRecognizer alloc] init];
	[recognizer processString:text];
	NLLanguage language = [recognizer dominantLanguage];
	NSDictionary* regions = @{@"ja": @"ja-JP", @"en": @"en-US", @"zh-Hans": @"zh-CN", @"zh-Hant": @"zh-TW", @"ko": @"ko-KR",
							  @"fr": @"fr-FR", @"de": @"de-DE", @"es": @"es-ES", @"it": @"it-IT"};
	NSString* code = language ? (regions[language] ?: language) : nil;
	AVSpeechSynthesisVoice* voice = code ? [AVSpeechSynthesisVoice voiceWithLanguage:code] : nil;
	if (voice) utterance.voice = voice;
	[_synthesizer speakUtterance:utterance];
}


-(IBAction) speakContents:(id)sender
{
	NSString* text = [self selectedContentsText];
	if ([text length] == 0) text = [self speakableHeadword:[self currentHeadword] ?: @""];
	[self speakText:text];
}


-(IBAction) stopSpeaking:(id)sender
{
	[_synthesizer stopSpeakingAtBoundary:AVSpeechBoundaryImmediate];
}


#pragma mark Full-Text Index
-(IBAction) buildFullTextIndex:(id)sender
{
	EBDictionary* dictionary = [self currentEPWINGDictionary];
	if (!dictionary) return;
	NSAlert* alert = [[NSAlert alloc] init];
	alert.messageText = [NSString stringWithFormat:NSLocalizedString(@"Build a full-text index for “%@”?", @"full text index alert"), [dictionary valueForKey:@"title"]];
	alert.informativeText = NSLocalizedString(@"Kotonoko reads every entry of the dictionary. This may take several minutes for a large dictionary, and the index may take up to about ten times the size of the dictionary files. You can keep using Kotonoko meanwhile. When it is done, “Full Text Search” appears among the search methods.", @"full text index info");
	[alert addButtonWithTitle:NSLocalizedString(@"Build", @"build")];
	[alert addButtonWithTitle:NSLocalizedString(@"Cancel", @"cancel")];
	if ([alert runModal] != NSAlertFirstButtonReturn) return;
	[FullTextIndexer buildIndexForDictionary:dictionary];
}


-(IBAction) removeFullTextIndex:(id)sender
{
	EBDictionary* dictionary = [self currentEPWINGDictionary];
	if (dictionary) [FullTextIndexer removeIndexForDictionary:dictionary];
}


#pragma mark Lookup
// 現在の辞書で引き, 見つからなければ原形でも引く
-(NSArray*) resultsForWord:(NSString*)word
{
	WindowController* wc = [self windowController];
	DictionaryBinder* binder = [wc currentDictionaryBinder];
	if (!binder || [word length] == 0) return @[];
	NSDictionary* paramator = [wc headingParamator];
	NSArray* results = [binder search:word method:kSearchMethodWord max:20 paramator:paramator];
	if (![wc hasSelectableElement:results] && [[PreferenceModal prefForKey:kLemmaSearch] boolValue]) {
		NSArray* lemma = [wc searchBaseFormsOfWord:word method:kSearchMethodWord max:20];
		if (lemma) results = lemma;
	}
	return results ?: @[];
}


-(NSAttributedString*) contentForElement:(DictionaryElement*)element paramator:(NSDictionary*)paramator
{
	NSURL* url = [element anchor];
	if (![[url scheme] isEqualToString:@"eb"]) return nil;
	EBLocation location = [[[self windowController] contentsController] locationFromURL:url];
	id book = [[DictionaryManager sharedDictionaryManager] ebookForEBookNumber:location.ebook];
	if (![book respondsToSelector:@selector(contentAt:paramator:)]) return nil;
	return [book contentAt:location paramator:paramator];
}


-(NSDictionary*) popupParamator
{
	NSMutableDictionary* paramator = [[[[self windowController] contentsController] contentsParamator] mutableCopy];
	paramator[EBContentsConinuity] = @NO;
	return paramator;
}


// 結果をまとめた本文 (辞書名の行 + 本文)
-(NSAttributedString*) combinedContentForResults:(NSArray*)results paramator:(NSDictionary*)paramator
{
	NSMutableAttributedString* text = [[NSMutableAttributedString alloc] init];
	NSDictionary* tagAttributes = paramator[EBTagAttributes] ?: paramator[EBTextAttributes] ?: @{};
	NSString* dictionaryName = nil;
	NSInteger shown = 0;
	for (DictionaryElement* element in results) {
		if (![element canSelect]) {
			dictionaryName = [element string];
			continue;
		}
		NSAttributedString* content = [self contentForElement:element paramator:paramator];
		if ([content length] == 0) continue;
		if ([text length] > 0) [text appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n\n"]];
		if (dictionaryName) {
			[text appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@\n", dictionaryName] attributes:tagAttributes]];
			dictionaryName = nil;
		}
		[text appendAttributedString:content];
		if (++shown >= kPopupMaxEntries) break;
	}
	return text;
}


-(NSString*) plainDefinitionForWord:(NSString*)word
{
	if (!_ready) return @"";
	NSAttributedString* text = [self combinedContentForResults:[self resultsForWord:word] paramator:[self popupParamator]];
	return [ContentsView plainStringFromAttributedString:text range:NSMakeRange(0, [text length])];
}


#pragma mark Popup
-(void) buildPopup
{
	_popup = [[LookupPanel alloc] initWithContentRect:NSMakeRect(0, 0, 460, 340)
											styleMask:(NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable |
													   NSWindowStyleMaskUtilityWindow | NSWindowStyleMaskNonactivatingPanel)
											  backing:NSBackingStoreBuffered defer:NO];
	_popup.floatingPanel = YES;
	_popup.hidesOnDeactivate = NO;
	_popup.releasedWhenClosed = NO;
	_popup.level = NSFloatingWindowLevel;
	_popup.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
	_popup.delegate = self;
	_popup.minSize = NSMakeSize(280, 160);
	[_popup setFrameAutosaveName:@"LookupPopup"];
	NSView* content = _popup.contentView;

	NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 36, 460, 304)];
	scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	scroll.hasVerticalScroller = YES;
	scroll.drawsBackground = NO;
	_popupText = [[NSTextView alloc] initWithFrame:scroll.bounds];
	_popupText.editable = NO;
	_popupText.selectable = YES;
	_popupText.textContainerInset = NSMakeSize(10, 8);
	_popupText.autoresizingMask = NSViewWidthSizable;
	_popupText.backgroundColor = [NSColor textBackgroundColor];
	_popupText.delegate = self;
	scroll.documentView = _popupText;
	[content addSubview:scroll];

	_popupTitle = [NSTextField labelWithString:@""];
	_popupTitle.frame = NSMakeRect(12, 10, 300, 18);
	_popupTitle.textColor = [NSColor secondaryLabelColor];
	_popupTitle.lineBreakMode = NSLineBreakByTruncatingTail;
	_popupTitle.autoresizingMask = NSViewWidthSizable;
	[content addSubview:_popupTitle];

	NSButton* open = [NSButton buttonWithTitle:NSLocalizedString(@"Open in Kotonoko", @"open in kotonoko") target:self action:@selector(openPopupWordInMainWindow:)];
	open.controlSize = NSControlSizeSmall;
	open.font = [NSFont systemFontOfSize:[NSFont smallSystemFontSize]];
	[open sizeToFit];
	open.frame = NSMakeRect(460 - 12 - NSWidth(open.frame), 7, NSWidth(open.frame), 24);
	open.autoresizingMask = NSViewMinXMargin;
	[content addSubview:open];
}


-(void) showLookupPopupForWord:(NSString*)word
{
	word = [[word stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] copy];
	NSRange firstLine = [word lineRangeForRange:NSMakeRange(0, 0)];
	word = [[word substringWithRange:firstLine] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if ([word length] == 0 || !_ready) return;
	if ([word length] > 64) word = [word substringToIndex:64];
	if (!_popup) [self buildPopup];
	_popupWord = word;

	NSAttributedString* text = [self combinedContentForResults:[self resultsForWord:word] paramator:[self popupParamator]];
	if ([text length] == 0) {
		text = [[NSAttributedString alloc] initWithString:[NSString stringWithFormat:NSLocalizedString(@"“%@” was not found in %@.", @"popup not found"),
																	word, [[[self windowController] currentDictionaryBinder] title] ?: @""]
											   attributes:@{NSForegroundColorAttributeName: [NSColor secondaryLabelColor],
															NSFontAttributeName: [NSFont systemFontOfSize:13]}];
	}
	[[_popupText textStorage] setAttributedString:text];
	[_popupText scrollRangeToVisible:NSMakeRange(0, 0)];
	_popup.title = word;
	_popupTitle.stringValue = [[[self windowController] currentDictionaryBinder] title] ?: @"";

	// マウスの近くに出す (画面からはみ出さないように)
	NSPoint mouse = [NSEvent mouseLocation];
	NSScreen* screen = [NSScreen mainScreen];
	for (NSScreen* s in [NSScreen screens]) if (NSPointInRect(mouse, [s frame])) screen = s;
	NSRect visible = [screen visibleFrame];
	NSRect frame = [_popup frame];
	frame.origin = NSMakePoint(mouse.x + 12, mouse.y - NSHeight(frame) - 12);
	frame.origin.x = MAX(NSMinX(visible), MIN(frame.origin.x, NSMaxX(visible) - NSWidth(frame)));
	frame.origin.y = MAX(NSMinY(visible), MIN(frame.origin.y, NSMaxY(visible) - NSHeight(frame)));
	[_popup setFrame:frame display:NO];
	[_popup makeKeyAndOrderFront:nil];
}


-(void) windowDidResignKey:(NSNotification*)notification
{
	if ([notification object] == _popup) [_popup orderOut:nil];
}


-(void) openPopupWordInMainWindow:(id)sender
{
	[_popup orderOut:nil];
	if (_popupWord) [self searchInMainWindow:_popupWord dictionary:nil];
}


// ポップアップの本文のリンク
-(BOOL) textView:(NSTextView*)textView clickedOnLink:(id)link atIndex:(NSUInteger)charIndex
{
	if (textView != _popupText || ![link isKindOfClass:[NSURL class]]) return NO;
	NSURL* url = link;
	NSString* scheme = [url scheme];
	if ([scheme isEqualToString:@"eb"]) {
		DictionaryElement* element = [DictionaryElement elementWithHeading:[[NSAttributedString alloc] initWithString:@""] url:[url absoluteString]];
		NSAttributedString* content = [self contentForElement:element paramator:[self popupParamator]];
		if (content) {
			[[_popupText textStorage] setAttributedString:content];
			[_popupText scrollRangeToVisible:NSMakeRange(0, 0)];
		}
		return YES;
	}
	if ([scheme isEqualToString:kLookupURLScheme]) {
		for (NSURLQueryItem* item in [[NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO] queryItems]) {
			if ([[item name] isEqualToString:@"q"]) [self showLookupPopupForWord:[item value]];
		}
		return YES;
	}
	if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]) {
		[[NSWorkspace sharedWorkspace] openURL:url];
		return YES;
	}
	return NO;
}


#pragma mark Hot Key
-(void) updateHotKey
{
	BOOL enabled = [[PreferenceModal prefForKey:kGlobalHotKey] boolValue];
	if (enabled && !_hotKey) {
		if (!_hotKeyHandlerInstalled) {
			EventTypeSpec spec = { kEventClassKeyboard, kEventHotKeyPressed };
			InstallApplicationEventHandler(NewEventHandlerUPP(HotKeyHandler), 1, &spec, NULL, NULL);
			_hotKeyHandlerInstalled = YES;
		}
		EventHotKeyID hotKeyID = { 'KtNk', 1 };
		if (RegisterEventHotKey(kVK_ANSI_K, controlKey | optionKey, hotKeyID, GetApplicationEventTarget(), 0, &_hotKey) != noErr) {
			_hotKey = NULL;
		}
	} else if (!enabled && _hotKey) {
		UnregisterEventHotKey(_hotKey);
		_hotKey = NULL;
	}
}


// 前面のアプリで選んでいる文字列. アクセシビリティの許可が無ければ (許可を求めずに) クリップボードを使う.
-(NSString*) selectedTextInFrontApplication
{
	NSString* text = nil;
	if (AXIsProcessTrusted()) {
		AXUIElementRef systemWide = AXUIElementCreateSystemWide();
		CFTypeRef focused = NULL;
		if (AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute, &focused) == kAXErrorSuccess && focused) {
			CFTypeRef selected = NULL;
			if (AXUIElementCopyAttributeValue((AXUIElementRef)focused, kAXSelectedTextAttribute, &selected) == kAXErrorSuccess && selected) {
				id value = CFBridgingRelease(selected);
				if ([value isKindOfClass:[NSString class]]) text = value;
			}
			CFRelease(focused);
		}
		CFRelease(systemWide);
	}
	if ([text length] == 0) text = [[NSPasteboard generalPasteboard] stringForType:NSPasteboardTypeString];
	return text;
}


-(void) hotKeyPressed
{
	if ([_popup isVisible]) {
		[_popup orderOut:nil];
		return;
	}
	[self showLookupPopupForWord:[self selectedTextInFrontApplication]];
}


#pragma mark URL Scheme
-(void) handleGetURLEvent:(NSAppleEventDescriptor*)event withReplyEvent:(NSAppleEventDescriptor*)reply
{
	NSString* string = [[event paramDescriptorForKeyword:keyDirectObject] stringValue];
	NSURL* url = string ? [NSURL URLWithString:string] : nil;
	if (url) [self handleKotonokoURL:url];
}


-(void) handleKotonokoURL:(NSURL*)url
{
	if (![[[url scheme] lowercaseString] isEqualToString:kURLScheme]) return;
	if (!_ready) {
		[_pendingURLs addObject:url];
		return;
	}
	NSString* word = nil;
	NSString* dictionary = nil;
	for (NSURLQueryItem* item in [[NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO] queryItems]) {
		if ([[item name] isEqualToString:@"q"] || [[item name] isEqualToString:@"word"]) word = [item value];
		if ([[item name] isEqualToString:@"dictionary"] || [[item name] isEqualToString:@"dict"]) dictionary = [item value];
	}
	if ([word length] == 0) {
		NSString* path = [[url path] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/"]];
		if ([path length] > 0) word = path;	// kotonoko://search/word
	}
	if ([word length] == 0) {
		[[self windowController] showFront];
		[NSApp activateIgnoringOtherApps:YES];
		return;
	}
	if ([[[url host] lowercaseString] isEqualToString:@"lookup"]) {
		[self showLookupPopupForWord:word];
	} else {
		[self searchInMainWindow:word dictionary:dictionary];
	}
}


-(void) searchInMainWindow:(NSString*)word dictionary:(NSString*)dictionary
{
	WindowController* wc = [self windowController];
	if ([dictionary length] > 0) {
		DictionaryBinder* binder = [[DictionaryBinderManager sharedDictionaryBinderManager] binderForTitle:dictionary];
		if (binder) [wc selectBinder:binder];
	}
	[NSApp activateIgnoringOtherApps:YES];
	[wc showFront];
	[wc setInputText:word];
	[wc searchWord:word max:[[PreferenceModal prefForKey:kSearchAllMax] intValue]];
	[wc selectFirstHeading];
}

@end
