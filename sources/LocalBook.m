//	LocalBook.m
//	kotonoko
//

#import "LocalBook.h"
#import "DictionaryIndex.h"
#import "DictionaryElement.h"
#import "EBook.h"
#import "LineTextAttachmentCell.h"
#import "PreferenceUtilities.h"
#import "PreferenceModal.h"

static const NSInteger kNumberOfSerialEntries = 5;

@interface LocalBook () {
	NSInteger _lastEntryID;
	BOOL _hasSerialContents;
}
@end


@implementation LocalBook

-(instancetype) initWithIndex:(DictionaryIndex*)index sourcePath:(NSString*)path formatName:(NSString*)formatName
{
	self = [super init];
	if (self) {
		_index = index;
		_sourcePath = [path copy];
		_formatName = [formatName copy] ?: @"";
		_ebookNumber = [EBook allocateEBookNumber];
		_tagName = [index title] ?: [[path lastPathComponent] stringByDeletingPathExtension];
		_lastEntryID = -1;
	}
	return self;
}


#pragma mark Search
-(NSArray*) searchMethods
{
	return @[@{@"tag": @(kSearchMethodWord), @"title": @"Prefix Search"},
			 @{@"tag": @(kSearchMethodEndWord), @"title": @"Suffix Search"},
			 @{@"tag": @(kSearchMethodFullText), @"title": @"Full Text Search"}];
}


-(BOOL) haveSearchMethod:(ESearchMethod)method
{
	for (NSDictionary* m in [self searchMethods]) {
		if ([m[@"tag"] integerValue] == method) return YES;
	}
	return NO;
}


-(NSArray*) search:(NSString*)word method:(ESearchMethod)method max:(NSInteger)maxHits paramator:(NSDictionary*)paramator
{
	NSMutableArray* array = [NSMutableArray array];
	if ([word length] == 0 || maxHits <= 0) return array;

	NSArray* ids = [self entriesForWord:word method:method max:maxHits];
	if (!ids) return array;

	NSDictionary* tagAttributes = [paramator objectForKey:EBTagAttributes];
	[array addObject:[DictionaryElement elementWithHeading:[[NSAttributedString alloc] initWithString:[self tagName] ?: @"" attributes:tagAttributes]
													anchor:EBMakeLocation(_ebookNumber, -1, 0)]];
	NSDictionary* textAttributes = [paramator objectForKey:EBTextAttributes];
	for (NSNumber* n in ids) {
		NSString* headword = [self headwordForEntry:[n integerValue]];
		if (!headword) continue;
		NSString* heading = [LocalBook displayHeadword:headword reading:[self readingForEntry:[n integerValue]]];
		[array addObject:[DictionaryElement elementWithHeading:[[NSAttributedString alloc] initWithString:heading attributes:textAttributes]
														anchor:EBMakeLocation(_ebookNumber, [n integerValue], 0)]];
	}
	return array;
}


#pragma mark Primitives (サブクラスで置き換えられる)
-(NSArray<NSNumber*>*) entriesForWord:(NSString*)word method:(ESearchMethod)method max:(NSInteger)maxHits
{
	switch ((NSInteger)method) {
		case kSearchMethodWord:		return [_index entryIDsWithPrefix:word limit:maxHits];
		case kSearchMethodEndWord:	return [_index entryIDsWithSuffix:word limit:maxHits];
		case kSearchMethodFullText:	return [_index entryIDsWithFullText:word limit:maxHits];
		default: return nil;
	}
}

-(NSString*) headwordForEntry:(NSInteger)entryID { return [_index headwordForID:entryID]; }
-(NSString*) readingForEntry:(NSInteger)entryID { return [_index readingForID:entryID]; }
-(NSString*) bodyForEntry:(NSInteger)entryID type:(DictionaryBodyType*)type { return [_index bodyForID:entryID type:type]; }
-(NSInteger) nextEntry:(NSInteger)entryID { return [_index nextEntryID:entryID]; }
-(NSInteger) previousEntry:(NSInteger)entryID { return [_index previousEntryID:entryID]; }
-(NSArray<NSNumber*>*) exactEntriesForWord:(NSString*)word { return [_index entryIDsExactlyMatching:word limit:1]; }


#pragma mark Contents
//-- displayHeadword:reading:
// 読みが仮名を含み, 見出しと違うときだけ「読み【見出し】」にする
// (PDIC の検索用の小文字の見出しなどは読みとして出さない)
+(NSString*) displayHeadword:(NSString*)headword reading:(NSString*)reading
{
	if ([reading length] == 0 || [reading isEqualToString:headword]) return headword;
	static NSCharacterSet* kana = nil;
	if (!kana) kana = [NSCharacterSet characterSetWithRange:NSMakeRange(0x3041, 0x30FF - 0x3041 + 1)];
	if ([reading rangeOfCharacterFromSet:kana].location == NSNotFound) return headword;
	if ([[DictionaryIndex normalizedKey:reading] isEqualToString:[DictionaryIndex normalizedKey:headword]]) return headword;
	return [NSString stringWithFormat:@"%@【%@】", reading, headword];
}


+(NSURL*) lookupURLForWord:(NSString*)word
{
	NSURLComponents* components = [[NSURLComponents alloc] init];
	components.scheme = kLookupURLScheme;
	components.host = @"search";
	components.queryItems = @[[NSURLQueryItem queryItemWithName:@"q" value:word ?: @""]];
	return [components URL];
}


//-- 辞書内リンク (entry://, bword://, 相対リンク) を本文の位置に変換する
-(NSURL*) resolveLink:(NSURL*)url
{
	NSString* scheme = [[url scheme] lowercaseString];
	if ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"] || [scheme isEqualToString:@"mailto"]) return url;
	if ([scheme isEqualToString:@"sound"] || [scheme isEqualToString:@"file"]) return nil;

	NSString* target = nil;
	if ([scheme isEqualToString:@"entry"] || [scheme isEqualToString:@"bword"] || [scheme isEqualToString:@"d"]) {
		NSString* s = [url absoluteString];
		NSRange r = [s rangeOfString:@"://"];
		target = (r.location != NSNotFound) ? [s substringFromIndex:NSMaxRange(r)] : [url resourceSpecifier];
	} else if (scheme == nil || [scheme length] == 0) {
		target = [url relativeString];
	} else {
		return url;
	}
	target = [[target stringByRemovingPercentEncoding] ?: target stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/ "]];
	NSRange hash = [target rangeOfString:@"#"];
	if (hash.location != NSNotFound) target = [target substringToIndex:hash.location];
	if ([target length] == 0) return nil;

	NSArray* ids = [self exactEntriesForWord:target];
	if ([ids count] > 0) {
		return [NSURL URLWithString:[DictionaryElement locationToURLString:EBMakeLocation(_ebookNumber, [[ids firstObject] integerValue], 0)]];
	}
	return [LocalBook lookupURLForWord:target];
}


static NSFont* ConvertFont(NSFont* font, NSFont* base, CGFloat baseSize)
{
	NSFontManager* fm = [NSFontManager sharedFontManager];
	NSFontTraitMask traits = [fm traitsOfFont:font];
	CGFloat size = [base pointSize] * ([font pointSize] / baseSize);
	NSFont* result = [NSFont fontWithDescriptor:[base fontDescriptor] size:size] ?: base;
	if (traits & NSBoldFontMask) result = [fm convertFont:result toHaveTrait:NSBoldFontMask];
	if (traits & NSItalicFontMask) result = [fm convertFont:result toHaveTrait:NSItalicFontMask];
	return result;
}


static BOOL IsNearlyBlack(NSColor* color)
{
	NSColor* c = [color colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
	if (!c) return YES;
	return [c redComponent] < 0.15 && [c greenComponent] < 0.15 && [c blueComponent] < 0.15;
}


//-- FadedColor
// 本文の色を薄くした色 (辞書の CSS の「補助の文字色」用). 外観が変わっても本文の色に追従する.
static NSColor* FadedColor(NSColor* color, CGFloat alpha)
{
	return [NSColor colorWithName:nil dynamicProvider:^NSColor*(NSAppearance* appearance) {
		NSColor* resolved = [PreferenceUtilities sRGBColor:color appearance:appearance] ?: color;
		return [resolved colorWithAlphaComponent:[resolved alphaComponent] * alpha];
	}];
}


+(NSAttributedString*) attributedStringFromHTML:(NSString*)html paramator:(NSDictionary*)paramator linkResolver:(NSURL* (^)(NSURL*))resolver
{
	return [self attributedStringFromHTML:html paramator:paramator styleSheet:nil linkResolver:resolver];
}


+(NSAttributedString*) attributedStringFromHTML:(NSString*)html paramator:(NSDictionary*)paramator styleSheet:(NSString*)styleSheet
								  linkResolver:(NSURL* (^)(NSURL*))resolver
{
	NSDictionary* textAttributes = [paramator objectForKey:EBTextAttributes] ?: @{};
	NSFont* baseFont = [textAttributes objectForKey:NSFontAttributeName] ?: [NSFont userFontOfSize:0];
	NSColor* textColor = [textAttributes objectForKey:NSForegroundColorAttributeName] ?: [NSColor textColor];
	NSColor* linkColor = [paramator objectForKey:EBReferenceTextColor] ?: [NSColor linkColor];

	// 画像などの外部資源は読まない. 文字コードは UTF-8 固定.
	// 辞書の CSS の後に本文の書体の指定を置き, 余白はこちらで付ける.
	NSString* family = [[baseFont familyName] ?: @"Helvetica" stringByReplacingOccurrencesOfString:@"'" withString:@""];
	NSString* dictionaryStyle = [styleSheet length] ? [styleSheet stringByReplacingOccurrencesOfString:@"</style" withString:@"<\\/style" options:NSCaseInsensitiveSearch range:NSMakeRange(0, [styleSheet length])] : @"";
	NSString* document = [NSString stringWithFormat:@"<html><head><meta charset=\"utf-8\"><style>%@</style><style>body{font-family:'%@';font-size:12pt%@}</style></head><body>%@</body></html>",
						  dictionaryStyle, family, [dictionaryStyle length] ? @";margin:0;padding:0" : @"", html ?: @""];
	NSData* data = [document dataUsingEncoding:NSUTF8StringEncoding];
	__block NSMutableAttributedString* string = nil;
	// CSS の色 (CanvasText など) は白地向けの色で受け取り, 後でダークモード用に直す
	[[NSAppearance appearanceNamed:NSAppearanceNameAqua] performAsCurrentDrawingAppearance:^{
		@try {
			string = [[NSMutableAttributedString alloc] initWithHTML:data
															 options:@{NSDocumentTypeDocumentOption: NSHTMLTextDocumentType,
																	   NSCharacterEncodingDocumentOption: @(NSUTF8StringEncoding)}
												  documentAttributes:nil];
		} @catch (NSException* e) {
			string = nil;
		}
	}];
	if (!string) {
		return [[NSAttributedString alloc] initWithString:[DictionaryIndex plainTextFromHTML:html ?: @""] attributes:textAttributes];
	}

	NSRange all = NSMakeRange(0, [string length]);
	[string beginEditing];
	[string enumerateAttributesInRange:all options:0 usingBlock:^(NSDictionary* attrs, NSRange range, BOOL* stop) {
		NSFont* font = attrs[NSFontAttributeName];
		[string addAttribute:NSFontAttributeName value:(font ? ConvertFont(font, baseFont, 12.0) : baseFont) range:range];
		NSColor* color = attrs[NSForegroundColorAttributeName];
		id link = attrs[NSLinkAttributeName];
		if (link) {
			NSURL* url = [link isKindOfClass:[NSURL class]] ? link : [NSURL URLWithString:[link description]];
			NSURL* resolved = (url && resolver) ? resolver(url) : url;
			if (resolved) {
				[string addAttribute:NSLinkAttributeName value:resolved range:range];
				[string addAttribute:NSForegroundColorAttributeName value:linkColor range:range];
			} else {
				[string removeAttribute:NSLinkAttributeName range:range];
				[string addAttribute:NSForegroundColorAttributeName value:textColor range:range];
			}
		} else if (!color || IsNearlyBlack(color)) {
			// 黒を薄くした色 (辞書の補助の文字) は本文の色を同じだけ薄くする
			CGFloat alpha = color ? [[color colorUsingColorSpace:[NSColorSpace sRGBColorSpace]] alphaComponent] : 1.0;
			[string addAttribute:NSForegroundColorAttributeName value:(alpha > 0.05 && alpha < 0.8) ? FadedColor(textColor, alpha) : textColor range:range];
		} else {
			// 辞書が指定した色はダークモードでも読めるよう補正する
			[string addAttribute:NSForegroundColorAttributeName
						   value:[PreferenceUtilities adaptiveColorFromColor:color role:kColorRoleForeground] range:range];
		}
		NSColor* background = attrs[NSBackgroundColorAttributeName];
		if (background) {
			[string addAttribute:NSBackgroundColorAttributeName
						   value:[PreferenceUtilities adaptiveColorFromColor:background role:kColorRoleBackground] range:range];
		}
	}];
	[string endEditing];
	// 末尾の改行を落とす
	while ([string length] > 0 && [[NSCharacterSet newlineCharacterSet] characterIsMember:[[string string] characterAtIndex:[string length] - 1]]) {
		[string deleteCharactersInRange:NSMakeRange([string length] - 1, 1)];
	}
	return string;
}


-(NSAttributedString*) attributedEntry:(NSInteger)entryID paramator:(NSDictionary*)paramator
{
	NSMutableAttributedString* result = [[NSMutableAttributedString alloc] init];
	NSString* headword = [self headwordForEntry:entryID];
	if (!headword) return result;
	NSString* reading = [self readingForEntry:entryID];
	NSDictionary* textAttributes = [paramator objectForKey:EBTextAttributes] ?: @{};
	NSDictionary* keywordAttributes = [paramator objectForKey:EBKeywordAttributes] ?: textAttributes;

	NSString* title = [LocalBook displayHeadword:headword reading:reading];

	DictionaryBodyType type = kDictionaryBodyPlainText;
	NSString* body = [self bodyForEntry:entryID type:&type] ?: @"";
	// 本文が見出しで始まる辞書 (MDict に多い) では, 見出しを重ねて出さない
	NSString* plainBody = (type == kDictionaryBodyHTML) ? [DictionaryIndex plainTextFromHTML:[body length] > 4000 ? [body substringToIndex:4000] : body] : body;
	plainBody = [plainBody stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if (![plainBody hasPrefix:headword]) {
		[result appendAttributedString:[[NSAttributedString alloc] initWithString:[title stringByAppendingString:@"\n"] attributes:keywordAttributes]];
	}
	if (type == kDictionaryBodyHTML) {
		__weak LocalBook* weakSelf = self;
		[result appendAttributedString:[LocalBook attributedStringFromHTML:body paramator:paramator linkResolver:^NSURL*(NSURL* url) {
			return [weakSelf resolveLink:url];
		}]];
	} else {
		[result appendAttributedString:[[NSAttributedString alloc] initWithString:body attributes:textAttributes]];
	}
	[result appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:textAttributes]];
	return result;
}


-(NSAttributedString*) contentAt:(EBLocation)location paramator:(NSDictionary*)paramator
{
	NSInteger entryID = location.page;
	NSMutableAttributedString* result = [[NSMutableAttributedString alloc] init];
	BOOL continuity = [[paramator objectForKey:EBContentsConinuity] boolValue];
	NSDictionary* textAttributes = [paramator objectForKey:EBTextAttributes] ?: @{};

	NSInteger i = 0;
	NSInteger current = entryID;
	_hasSerialContents = NO;
	while (current > 0) {
		[result appendAttributedString:[self attributedEntry:current paramator:paramator]];
		_lastEntryID = current;
		NSInteger next = [self nextEntry:current];
		if (!continuity || next < 0) break;
		if (++i >= kNumberOfSerialEntries) { _hasSerialContents = YES; break; }
		NSTextAttachment* attachment = [[NSTextAttachment alloc] init];
		[attachment setAttachmentCell:[[LineTextAttachmentCell alloc] init]];
		[result appendAttributedString:[NSAttributedString attributedStringWithAttachment:attachment]];
		[result appendAttributedString:[[NSAttributedString alloc] initWithString:@"\r" attributes:textAttributes]];
		current = next;
	}
	if (continuity && _lastEntryID > 0 && [self nextEntry:_lastEntryID] > 0) _hasSerialContents = YES;
	return result;
}


-(NSString*) htmlContentAt:(EBLocation)location
{
	DictionaryBodyType type = kDictionaryBodyPlainText;
	NSString* body = [self bodyForEntry:location.page type:&type] ?: @"";
	NSString* text = (type == kDictionaryBodyHTML) ? [DictionaryIndex plainTextFromHTML:body] : body;
	return [NSString stringWithFormat:@"%@\n%@", [self headwordForEntry:location.page] ?: @"", text];
}


-(NSString*) headwordAt:(EBLocation)location
{
	return [self headwordForEntry:location.page];
}


-(BOOL) hasSerialContents:(EBLocation*)location
{
	if (!_hasSerialContents || _lastEntryID <= 0) return NO;
	NSInteger next = [self nextEntry:_lastEntryID];
	if (next <= 0) return NO;
	if (location) { location->ebook = _ebookNumber; location->page = next; location->offset = 0; }
	return YES;
}


-(BOOL) hasBackwordContents:(EBLocation*)location
{
	if (!location || location->page <= 0) return NO;
	NSInteger current = location->page;
	NSInteger i = 0;
	while (i < kNumberOfSerialEntries) {
		NSInteger previous = [self previousEntry:current];
		if (previous <= 0) break;
		current = previous;
		i++;
	}
	if (i == 0) return NO;
	location->page = current;
	location->offset = 0;
	return YES;
}


-(NSAttributedString*) copyrightWithParamator:(NSDictionary*)paramator
{
	NSDictionary* textAttributes = [paramator objectForKey:EBTextAttributes] ?: @{};
	NSDictionary* keywordAttributes = [paramator objectForKey:EBKeywordAttributes] ?: textAttributes;
	NSMutableAttributedString* s = [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@\n", [self tagName]] attributes:keywordAttributes];
	NSString* info = [NSString stringWithFormat:NSLocalizedString(@"Format: %@\nEntries: %ld\nFile: %@", @"local dictionary info"),
					  _formatName, (long)[_index entryCount], _sourcePath ?: @""];
	[s appendAttributedString:[[NSAttributedString alloc] initWithString:info attributes:textAttributes]];
	NSString* description = [_index metaValueForKey:@"description"];
	if ([description length]) {
		[s appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n\n" attributes:textAttributes]];
		[s appendAttributedString:[LocalBook attributedStringFromHTML:description paramator:paramator linkResolver:nil]];
	}
	return s;
}


-(NSAttributedString*) menuWithParamator:(NSDictionary*)paramator { return nil; }
-(BOOL) haveMenu { return NO; }
-(NSArray*) fontTable:(NSInteger)kind { return @[]; }
-(FontTableElement*) fontTableElementWithCode:(NSInteger)code kind:(NSInteger)kind { return nil; }
-(NSData*) soundWithPath:(NSString*)path { return nil; }
-(NSData*) movieByName:(NSString*)path { return nil; }
-(NSArray*) arrayMultiSearchTitle { return @[]; }
-(void) savePrefToFile:(NSString*)path format:(NSInteger)format {}
-(void) loadPrefFromFile:(NSString*)path {}

@end


#pragma mark -
@implementation LocalDictionary

-(instancetype) initWithBook:(LocalBook*)book identify:(NSString*)identify title:(NSString*)title
{
	self = [super initWithPath:[book sourcePath]];
	if (self) {
		[self setValue:title forKey:@"title"];
		[self setValue:identify forKey:@"id"];
		NSMutableDictionary* param = [PreferenceModal dictioanryPreferenceForId:identify];
		NSString* tagName = [param valueForKey:@"tagName"];
		if ([tagName length] > 0) [_paramators setValue:[tagName copy] forKey:@"tagName"];
		[self setValue:book forKey:@"ebook"];
		[self setValue:@"dictionary" forKey:@"type"];
		[book setTagName:[self tagName]];
	}
	return self;
}


-(NSUInteger) ebookNumber
{
	return [(LocalBook*)[self valueForKey:@"ebook"] ebookNumber];
}


-(NSArray*) search:(NSString*)word method:(ESearchMethod)method max:(NSInteger)maxHits paramator:(NSDictionary*)paramator
{
	LocalBook* book = [self valueForKey:@"ebook"];
	[book setTagName:[self tagName]];
	return [book search:word method:method max:maxHits paramator:paramator];
}


-(BOOL) hasSearchMethod:(ESearchMethod)method
{
	return [(LocalBook*)[self valueForKey:@"ebook"] haveSearchMethod:method];
}


-(NSArray*) searchMethods
{
	return [(LocalBook*)[self valueForKey:@"ebook"] searchMethods];
}

@end
