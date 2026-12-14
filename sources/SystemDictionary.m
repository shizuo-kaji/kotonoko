//	SystemDictionary.m
//	kotonoko
//

#import <CoreServices/CoreServices.h>
#import <dlfcn.h>
#import "SystemDictionary.h"
#import "DictionaryIndex.h"
#import "DictionaryElement.h"
#import "EBook.h"

typedef CFArrayRef (*DCSGetActiveDictionariesFunc)(void);
typedef CFStringRef (*DCSDictionaryGetStringFunc)(CFTypeRef dictionary);
typedef CFArrayRef (*DCSCopyRecordsForSearchStringFunc)(CFTypeRef dictionary, CFStringRef string, long method, long maxResults);
typedef CFStringRef (*DCSRecordCopyDataFunc)(CFTypeRef record, long version);
typedef CFStringRef (*DCSRecordGetStringFunc)(CFTypeRef record);
typedef CFURLRef (*DCSDictionaryGetURLFunc)(CFTypeRef dictionary);
typedef CFTypeRef (*DCSCopyRecordForReferenceFunc)(CFTypeRef dictionary, CFStringRef reference);

static DCSGetActiveDictionariesFunc pGetActive, pCopyAvailable;
static DCSDictionaryGetURLFunc pGetURL;
static DCSDictionaryGetStringFunc pGetName, pGetShortName, pGetIdentifier;
static DCSCopyRecordsForSearchStringFunc pCopyRecords;
static DCSRecordCopyDataFunc pRecordCopyData;
static DCSRecordGetStringFunc pRecordHeadword, pRecordTitle;
static DCSCopyRecordForReferenceFunc pCopyRecordForReference;

enum { kDCSSearchExact = 0, kDCSSearchPrefix = 1 };
// 0: HTML, 1: 辞書アプリ用の CSS 付きの HTML, 3: テキスト
enum { kDCSRecordHTML = 0, kDCSRecordHTMLWithStyle = 1, kDCSRecordText = 3 };

static BOOL LoadPrivateFunctions(void)
{
	static BOOL loaded = NO, available = NO;
	if (loaded) return available;
	loaded = YES;
	void* h = dlopen("/System/Library/Frameworks/CoreServices.framework/Frameworks/DictionaryServices.framework/DictionaryServices", RTLD_LAZY);
	if (!h) return NO;
	pGetActive = (DCSGetActiveDictionariesFunc)dlsym(h, "DCSGetActiveDictionaries");
	pCopyAvailable = (DCSGetActiveDictionariesFunc)dlsym(h, "DCSCopyAvailableDictionaries");
	pGetURL = (DCSDictionaryGetURLFunc)dlsym(h, "DCSDictionaryGetURL");
	pGetName = (DCSDictionaryGetStringFunc)dlsym(h, "DCSDictionaryGetName");
	pGetShortName = (DCSDictionaryGetStringFunc)dlsym(h, "DCSDictionaryGetShortName");
	pGetIdentifier = (DCSDictionaryGetStringFunc)dlsym(h, "DCSDictionaryGetIdentifier");
	pCopyRecords = (DCSCopyRecordsForSearchStringFunc)dlsym(h, "DCSCopyRecordsForSearchString");
	pRecordCopyData = (DCSRecordCopyDataFunc)dlsym(h, "DCSRecordCopyData");
	pRecordHeadword = (DCSRecordGetStringFunc)dlsym(h, "DCSRecordGetHeadword");
	pRecordTitle = (DCSRecordGetStringFunc)dlsym(h, "DCSRecordGetTitle");
	pCopyRecordForReference = (DCSCopyRecordForReferenceFunc)dlsym(h, "DCSCopyRecordForReference");
	available = pGetActive && pGetName && pGetIdentifier && pCopyRecords && pRecordCopyData && pRecordHeadword;
	return available;
}


@interface SystemBook () {
	id _dictionary;				// DCSDictionaryRef (nil なら公開関数で既定の辞書を引く)
	NSMutableArray* _records;	// 項目 ID - 1 → DCSRecordRef または見出し語 (NSString)
	NSMutableDictionary<NSString*, NSNumber*>* _referenceEntries;	// 辞書内リンクの参照先 → 項目 ID
	NSMutableIndexSet* _referenceEntryIDs;						// 参照から作った項目 (見出しは本文から取る)
}
@end


#pragma mark - 本文の HTML
// macOS の辞書の本文は, 辞書の CSS で段落や字下げを付けることを前提にした <span> の入れ子になっている.
// HTML から文字列への変換は CSS の display:block で段落を分けるが, 字下げ (margin-left) は付けないので,
// 辞書共通の段落の class (x_xd1, x_xo2 など) から字下げの深さを求めて, 私用領域の文字で印を付けて渡し,
// 変換した後に印のある段落へ字下げを付ける.

static const unichar kBlockMarkerBase = 0xE000;	// 印: 基点 + 深さ × 8 + (開始 4, ぶら下げ 2, 前の空き 1)
static const NSInteger kMaxBlockLevel = 31;


typedef struct {
	BOOL block;			// 字下げの単位になる段落
	BOOL other;			// 成句・派生語などのまとまり (x_xo…)
	NSInteger delta;	// 親の段落からの字下げ (字数)
	BOOL hang;			// 語義番号などを左にぶら下げる
	BOOL space;			// 前に少し空ける
} BlockInfo;


//-- BlockInfoForTag
// 開始タグの class から段落の種類を求める (辞書アプリの CSS の主な規則を簡略にしたもの).
// insideOther: 成句・派生語のまとまりの中か (その中の語義は字下げし, 間を空けない)
static BlockInfo BlockInfoForTag(NSString* tag, BOOL insideOther)
{
	BlockInfo info = {NO, NO, 0, NO, NO};
	NSRange r = [tag rangeOfString:@" class=\""];
	if (r.location == NSNotFound) return info;
	NSUInteger start = NSMaxRange(r);
	NSRange end = [tag rangeOfString:@"\"" options:0 range:NSMakeRange(start, [tag length] - start)];
	if (end.location == NSNotFound) return info;
	NSArray* classes = [[tag substringWithRange:NSMakeRange(start, end.location - start)] componentsSeparatedByString:@" "];
	BOOL hasSn = [classes containsObject:@"hasSn"];
	for (NSString* c in classes) {
		if (![c hasPrefix:@"x_x"] || [c length] < 5) continue;
		unichar kind = [c characterAtIndex:3];
		if ([c hasPrefix:@"x_xoLblBlk"]) {			// 「成句」などの見出しの段落
			info.block = YES; info.space = YES;
			return info;
		}
		NSScanner* scanner = [NSScanner scannerWithString:[c substringFromIndex:4]];
		NSInteger level = 0;
		if (![scanner scanInteger:&level]) continue;	// x_xdh, x_xoh などは段落の頭で, 字下げしない
		NSString* rest = [[scanner string] substringFromIndex:[scanner scanLocation]];
		if ([rest length] > 0 && ![rest isEqualToString:@"sub"]) continue;
		info.block = YES;
		if (kind == 'h') return info;					// 見出しの段落
		if (kind == 'd') {								// 語義 (x_xd0 は品詞などのまとまりで, 項目の先頭では字下げしない)
			if (level == 0) {
				info.delta = insideOther ? 1 : 0;
				info.space = !insideOther;
				return info;
			}
			info.delta = hasSn ? 1 : 0;
			info.hang = hasSn;
			info.space = (!insideOther && level == 1 && [rest length] == 0);
			return info;
		}
		if (kind == 'o') {								// 成句・派生語など
			info.other = YES;
			info.delta = (level == 2 ? 1 : 0) + (level >= 2 && hasSn ? 1 : 0);
			info.hang = (level >= 2 && hasSn);
			info.space = (level <= 1 && [rest length] == 0);
			return info;
		}
		info.block = NO;
	}
	return info;
}


static BOOL IsVoidTagName(NSString* tag)
{
	static NSSet* names = nil;
	if (!names) names = [NSSet setWithObjects:@"br", @"img", @"hr", @"wbr", @"meta", @"link", @"input", @"col", @"area", @"source", @"base", nil];
	NSUInteger i = [tag hasPrefix:@"</"] ? 2 : 1;
	NSUInteger j = i;
	while (j < [tag length] && [[NSCharacterSet alphanumericCharacterSet] characterIsMember:[tag characterAtIndex:j]]) j++;
	return [names containsObject:[[tag substringWithRange:NSMakeRange(i, j - i)] lowercaseString]];
}


//-- MarkBlocks
// 段落の始まりと終わりに字下げの印を入れる. 本文に私用領域の文字がある辞書では印を付けない (nil を返す).
// また, XHTML の空要素 (<span/>) は HTML として読むと閉じないので <span></span> にする.
static NSString* MarkBlocks(NSString* html)
{
	if ([html rangeOfCharacterFromSet:[NSCharacterSet characterSetWithRange:NSMakeRange(kBlockMarkerBase, 256)]].location != NSNotFound) return nil;
	NSUInteger length = [html length];
	NSMutableString* out = [NSMutableString stringWithCapacity:length + length / 8];
	NSMutableArray<NSNumber*>* stack = [NSMutableArray array];	// 開いている要素ごとに, 閉じた後の深さ (段落でなければ -1)
	NSMutableArray<NSNumber*>* others = [NSMutableArray array];	// 開いている要素ごとに, 成句・派生語のまとまりか
	NSInteger otherDepth = 0;
	NSInteger level = 0;
	NSUInteger position = 0;
	while (position < length) {
		NSRange lt = [html rangeOfString:@"<" options:0 range:NSMakeRange(position, length - position)];
		if (lt.location == NSNotFound) { [out appendString:[html substringFromIndex:position]]; break; }
		[out appendString:[html substringWithRange:NSMakeRange(position, lt.location - position)]];
		NSRange gt = [html rangeOfString:@">" options:0 range:NSMakeRange(lt.location, length - lt.location)];
		if (gt.location == NSNotFound) { [out appendString:[html substringFromIndex:lt.location]]; break; }
		NSString* tag = [html substringWithRange:NSMakeRange(lt.location, NSMaxRange(gt) - lt.location)];
		position = NSMaxRange(gt);
		if ([tag hasPrefix:@"<!"] || [tag hasPrefix:@"<?"]) { [out appendString:tag]; continue; }
		if ([tag hasPrefix:@"</"]) {
			if (IsVoidTagName(tag)) continue;		// </br> は HTML では改行になる
			[out appendString:tag];
			if ([stack count] == 0) continue;
			NSInteger saved = [[stack lastObject] integerValue];
			[stack removeLastObject];
			if ([[others lastObject] boolValue]) otherDepth--;
			[others removeLastObject];
			if (saved >= 0) {
				level = saved;
				[out appendFormat:@"%C", (unichar)(kBlockMarkerBase + level * 8)];
			}
			continue;
		}
		if (IsVoidTagName(tag)) { [out appendString:tag]; continue; }
		if ([tag hasSuffix:@"/>"]) {
			// <span class="x"/> → <span class="x"></span>
			NSUInteger nameEnd = 1;
			while (nameEnd < [tag length] && ![[NSCharacterSet whitespaceCharacterSet] characterIsMember:[tag characterAtIndex:nameEnd]] && [tag characterAtIndex:nameEnd] != '/') nameEnd++;
			NSString* name = [tag substringWithRange:NSMakeRange(1, nameEnd - 1)];
			[out appendFormat:@"%@></%@>", [[tag substringToIndex:[tag length] - 2] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]], name];
			continue;
		}
		[out appendString:tag];
		BlockInfo info = BlockInfoForTag(tag, otherDepth > 0);
		[others addObject:@(info.other)];
		if (info.other) otherDepth++;
		if (info.block) {
			[stack addObject:@(level)];
			level = MIN(level + info.delta, kMaxBlockLevel);
			[out appendFormat:@"%C", (unichar)(kBlockMarkerBase + level * 8 + 4 + (info.hang ? 2 : 0) + (info.space ? 1 : 0))];
		} else {
			[stack addObject:@(-1)];
		}
	}
	return out;
}


//-- ApplyBlockLayout
// 印のある段落に字下げを付け, 印と空の段落を取り除く
static void ApplyBlockLayout(NSMutableAttributedString* string, CGFloat em)
{
	NSString* text = [string string];
	NSUInteger length = [text length];
	NSMutableIndexSet* removal = [NSMutableIndexSet indexSet];
	NSInteger level = 0;
	BOOL pendingHang = NO, pendingSpace = NO;
	BOOL assigned = NO;
	NSInteger paragraphLevel = 0;
	BOOL paragraphHang = NO, paragraphSpace = NO;
	NSUInteger paragraphStart = 0;
	BOOL first = YES;
	[string beginEditing];
	for (NSUInteger i = 0; i <= length; i++) {
		unichar c = (i < length) ? [text characterAtIndex:i] : '\n';
		if (c >= kBlockMarkerBase && c < kBlockMarkerBase + 256) {
			NSUInteger code = c - kBlockMarkerBase;
			level = (NSInteger)(code >> 3);
			if (code & 4) {
				pendingHang = (code & 2) != 0;
				pendingSpace = pendingSpace || (code & 1) != 0;
			} else {
				pendingHang = NO;
			}
			[removal addIndex:i];
			continue;
		}
		BOOL newline = (c == '\n' || c == '\r' || c == 0x2029);
		if (!newline) {
			if (!assigned && c != ' ' && c != '\t' && c != 0x00A0) {
				assigned = YES;
				paragraphLevel = level;
				paragraphHang = pendingHang;
				paragraphSpace = pendingSpace && !first;
				pendingHang = NO;
				pendingSpace = NO;
			}
			continue;
		}
		NSUInteger end = MIN(i + 1, length);
		NSRange paragraph = NSMakeRange(paragraphStart, end - paragraphStart);
		if (!assigned) {
			[removal addIndexesInRange:paragraph];	// 印や空白だけの段落
		} else {
			first = NO;
			if (paragraphLevel > 0 || paragraphHang || paragraphSpace) {
				NSParagraphStyle* existing = [string attribute:NSParagraphStyleAttributeName atIndex:paragraphStart effectiveRange:NULL];
				NSMutableParagraphStyle* style = [(existing ?: [NSParagraphStyle defaultParagraphStyle]) mutableCopy];
				CGFloat indent = paragraphLevel * em;
				[style setHeadIndent:indent];
				[style setFirstLineHeadIndent:paragraphHang ? MAX(indent - em, 0.0) : indent];
				if (paragraphSpace) [style setParagraphSpacingBefore:MAX([style paragraphSpacingBefore], em * 0.4)];
				[string addAttribute:NSParagraphStyleAttributeName value:style range:paragraph];
			}
		}
		assigned = NO;
		paragraphStart = i + 1;
	}
	[removal enumerateRangesWithOptions:NSEnumerationReverse usingBlock:^(NSRange range, BOOL* stop) {
		if (NSMaxRange(range) > [string length]) range.length = [string length] - range.location;
		if (range.length > 0) [string deleteCharactersInRange:range];
	}];
	[string endEditing];
}


//-- StyleSheetOfHTML / BodyOfHTML
static NSString* StyleSheetOfHTML(NSString* html)
{
	NSMutableString* css = [NSMutableString string];
	NSUInteger length = [html length];
	NSRange headEnd = [html rangeOfString:@"<body"];
	NSUInteger limit = (headEnd.location == NSNotFound) ? length : headEnd.location;
	NSUInteger position = 0;
	while (position < limit) {
		NSRange open = [html rangeOfString:@"<style" options:NSCaseInsensitiveSearch range:NSMakeRange(position, limit - position)];
		if (open.location == NSNotFound) break;
		NSRange gt = [html rangeOfString:@">" options:0 range:NSMakeRange(open.location, limit - open.location)];
		if (gt.location == NSNotFound) break;
		NSRange close = [html rangeOfString:@"</style>" options:NSCaseInsensitiveSearch range:NSMakeRange(NSMaxRange(gt), limit - NSMaxRange(gt))];
		if (close.location == NSNotFound) break;
		[css appendString:[html substringWithRange:NSMakeRange(NSMaxRange(gt), close.location - NSMaxRange(gt))]];
		[css appendString:@"\n"];
		position = NSMaxRange(close);
	}
	return css;
}


static NSString* BodyOfHTML(NSString* html)
{
	NSRange body = [html rangeOfString:@"<body"];
	if (body.location == NSNotFound) return html;
	NSRange close = [html rangeOfString:@">" options:0 range:NSMakeRange(body.location, [html length] - body.location)];
	NSRange end = [html rangeOfString:@"</body>" options:NSBackwardsSearch];
	if (close.location == NSNotFound || end.location == NSNotFound || end.location < NSMaxRange(close)) return html;
	return [html substringWithRange:NSMakeRange(NSMaxRange(close), end.location - NSMaxRange(close))];
}


//-- TitleOfHTML
// <d:entry d:title="…"> の項目名
static NSString* TitleOfHTML(NSString* html)
{
	NSRange r = [html rangeOfString:@"d:title=\""];
	if (r.location == NSNotFound) return nil;
	NSRange end = [html rangeOfString:@"\"" options:0 range:NSMakeRange(NSMaxRange(r), MIN((NSUInteger)500, [html length] - NSMaxRange(r)))];
	if (end.location == NSNotFound) return nil;
	NSString* title = [html substringWithRange:NSMakeRange(NSMaxRange(r), end.location - NSMaxRange(r))];
	return [DictionaryIndex plainTextFromHTML:title];
}


@implementation SystemBook

+(NSArray<SystemBook*>*) activeSystemBooks
{
	NSMutableArray* books = [NSMutableArray array];
	if (LoadPrivateFunctions()) {
		NSArray* active = (__bridge NSArray*)pGetActive();
		for (id dictionary in active) {
			NSString* identifier = (__bridge NSString*)pGetIdentifier((__bridge CFTypeRef)dictionary);
			NSString* name = (__bridge NSString*)pGetName((__bridge CFTypeRef)dictionary);
			if ([identifier length] == 0 || [name length] == 0) continue;
			[books addObject:[[SystemBook alloc] initWithDictionary:dictionary identifier:identifier name:name]];
		}
	}
	if ([books count] == 0) {
		[books addObject:[[SystemBook alloc] initWithDictionary:nil identifier:@"macos.default"
														   name:NSLocalizedString(@"macOS Dictionary", @"macOS default dictionary")]];
	}
	return books;
}


+(NSArray<SystemBook*>*) availableSystemBooks
{
	if (!LoadPrivateFunctions() || !pCopyAvailable || !pGetURL) return [self activeSystemBooks];
	// 辞書アプリで有効なものを先に, その後にダウンロード済みで無効なものを名前順に
	NSMutableArray* books = [NSMutableArray arrayWithArray:[self activeSystemBooks]];
	NSMutableSet* known = [NSMutableSet setWithArray:[books valueForKey:@"identifier"]];
	NSMutableArray* others = [NSMutableArray array];
	NSArray* available = (__bridge_transfer NSArray*)pCopyAvailable();
	for (id dictionary in available) {
		if (!pGetURL((__bridge CFTypeRef)dictionary)) continue;	// ダウンロードされていない
		NSString* identifier = (__bridge NSString*)pGetIdentifier((__bridge CFTypeRef)dictionary);
		NSString* name = (__bridge NSString*)pGetName((__bridge CFTypeRef)dictionary);
		if ([identifier length] == 0 || [name length] == 0 || [known containsObject:identifier]) continue;
		[known addObject:identifier];
		[others addObject:[[SystemBook alloc] initWithDictionary:dictionary identifier:identifier name:name]];
	}
	[others sortUsingComparator:^NSComparisonResult(SystemBook* a, SystemBook* b) { return [a.displayName localizedStandardCompare:b.displayName]; }];
	[books addObjectsFromArray:others];
	return books;
}


-(instancetype) initWithDictionary:(id)dictionary identifier:(NSString*)identifier name:(NSString*)name
{
	self = [super initWithIndex:nil sourcePath:identifier formatName:NSLocalizedString(@"macOS Dictionary", @"macOS default dictionary")];
	if (self) {
		_dictionary = dictionary;
		_identifier = [identifier copy];
		_displayName = [name copy];
		_records = [NSMutableArray array];
		[self setTagName:name];
	}
	return self;
}


-(NSArray*) searchMethods
{
	if (!_dictionary) return @[@{@"tag": @(kSearchMethodWord), @"title": @"Exact Search"}];
	return @[@{@"tag": @(kSearchMethodWord), @"title": @"Prefix Search"}];
}


-(NSInteger) storeRecord:(id)record
{
	[_records addObject:record];
	return (NSInteger)[_records count];
}


-(id) recordForEntry:(NSInteger)entryID
{
	if (entryID <= 0 || entryID > (NSInteger)[_records count]) return nil;
	return _records[entryID - 1];
}


-(NSArray<NSNumber*>*) entriesForWord:(NSString*)word method:(ESearchMethod)method max:(NSInteger)maxHits
{
	NSMutableArray* ids = [NSMutableArray array];
	if (!_dictionary) {
		CFStringRef text = (__bridge CFStringRef)word;
		CFStringRef definition = DCSCopyTextDefinition(NULL, text, CFRangeMake(0, CFStringGetLength(text)));
		if (definition) {
			CFRelease(definition);
			[ids addObject:@([self storeRecord:[word copy]])];
		}
		return ids;
	}
	// 同じ項目が索引語ごとに何度も返るので, 項目の id (無ければ本文) で重複を除く
	NSArray* records = (__bridge_transfer NSArray*)pCopyRecords((__bridge CFTypeRef)_dictionary, (__bridge CFStringRef)word,
																	method == kSearchMethodWord ? kDCSSearchPrefix : kDCSSearchExact, maxHits * 4);
	NSMutableSet* seen = [NSMutableSet set];
	for (id record in records) {
		NSString* key = [self entryKeyForRecord:record];
		if (key && [seen containsObject:key]) continue;
		if (key) [seen addObject:key];
		[ids addObject:@([self storeRecord:record])];
		if ((NSInteger)[ids count] >= maxHits) break;
	}
	return ids;
}


-(NSString*) entryKeyForRecord:(id)record
{
	NSString* html = (__bridge_transfer NSString*)pRecordCopyData((__bridge CFTypeRef)record, kDCSRecordHTML);
	if ([html length] == 0) return nil;
	NSRange entry = [html rangeOfString:@"<d:entry id=\""];
	if (entry.location != NSNotFound) {
		NSRange end = [html rangeOfString:@"\"" options:0 range:NSMakeRange(NSMaxRange(entry), MIN((NSUInteger)200, [html length] - NSMaxRange(entry)))];
		if (end.location != NSNotFound) return [html substringWithRange:NSMakeRange(NSMaxRange(entry), end.location - NSMaxRange(entry))];
	}
	return [NSString stringWithFormat:@"%lu:%lu", (unsigned long)[html length], (unsigned long)[html hash]];
}


-(NSArray<NSNumber*>*) exactEntriesForWord:(NSString*)word
{
	if (!_dictionary) return [self entriesForWord:word method:kSearchMethodWord max:1];
	NSArray* records = (__bridge_transfer NSArray*)pCopyRecords((__bridge CFTypeRef)_dictionary, (__bridge CFStringRef)word, kDCSSearchExact, 1);
	return [records count] ? @[@([self storeRecord:records[0]])] : @[];
}


-(NSString*) headwordForEntry:(NSInteger)entryID
{
	id record = [self recordForEntry:entryID];
	if ([record isKindOfClass:[NSString class]]) return record;
	if (!record) return nil;
	// 辞書内リンクから作った項目は, 見出しの代わりに項目の ID が入っているので本文の項目名を使う
	if ([_referenceEntryIDs containsIndex:(NSUInteger)entryID]) {
		NSString* html = (__bridge_transfer NSString*)pRecordCopyData((__bridge CFTypeRef)record, kDCSRecordHTML);
		NSString* title = TitleOfHTML(html);
		if ([title length]) return title;
		// 前付け (凡例など) には項目名が無いので, 本文の最初の行を使う
		NSString* text = (__bridge_transfer NSString*)pRecordCopyData((__bridge CFTypeRef)record, kDCSRecordText);
		NSString* line = [[[text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
						   componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] firstObject];
		if ([line length]) return [line length] > 30 ? [[line substringToIndex:30] stringByAppendingString:@"…"] : line;
	}
	// 辞書側の見出し (「あいま【合間】」の形) を使い, 無ければ項目名
	NSString* headword = (__bridge NSString*)pRecordHeadword((__bridge CFTypeRef)record);
	if ([headword length]) return headword;
	return pRecordTitle ? (__bridge NSString*)pRecordTitle((__bridge CFTypeRef)record) : nil;
}


-(NSString*) readingForEntry:(NSInteger)entryID { return nil; }	// 見出しに読みが含まれている


-(NSString*) bodyForEntry:(NSInteger)entryID type:(DictionaryBodyType*)type
{
	id record = [self recordForEntry:entryID];
	if (!record) return nil;
	if ([record isKindOfClass:[NSString class]]) {
		if (type) *type = kDictionaryBodyPlainText;
		CFStringRef text = (__bridge CFStringRef)record;
		return (__bridge_transfer NSString*)DCSCopyTextDefinition(NULL, text, CFRangeMake(0, CFStringGetLength(text)));
	}
	NSString* html = (__bridge_transfer NSString*)pRecordCopyData((__bridge CFTypeRef)record, kDCSRecordHTML);
	if ([html length]) {
		if (type) *type = kDictionaryBodyHTML;
		return BodyOfHTML(html);
	}
	if (type) *type = kDictionaryBodyPlainText;
	return (__bridge_transfer NSString*)pRecordCopyData((__bridge CFTypeRef)record, kDCSRecordText);
}


//-- attributedEntry:paramator:
// 辞書の CSS を使って段落・字の大きさ・色を付け, 字下げは段落の class から付ける.
// 見出しは本文の先頭にある (発音などと一緒に辞書の書式で出る) ので重ねて出さない.
-(NSAttributedString*) attributedEntry:(NSInteger)entryID paramator:(NSDictionary*)paramator
{
	id record = [self recordForEntry:entryID];
	if (!record || [record isKindOfClass:[NSString class]]) return [super attributedEntry:entryID paramator:paramator];
	NSString* html = (__bridge_transfer NSString*)pRecordCopyData((__bridge CFTypeRef)record, kDCSRecordHTMLWithStyle);
	if ([html length] == 0) return [super attributedEntry:entryID paramator:paramator];

	NSDictionary* textAttributes = [paramator objectForKey:EBTextAttributes] ?: @{};
	NSString* body = BodyOfHTML(html);
	NSString* marked = MarkBlocks(body);
	__weak SystemBook* weakSelf = self;
	NSMutableAttributedString* result = [[LocalBook attributedStringFromHTML:marked ?: body paramator:paramator styleSheet:StyleSheetOfHTML(html)
																linkResolver:^NSURL*(NSURL* url) { return [weakSelf resolveLink:url]; }] mutableCopy];
	NSFont* font = [textAttributes objectForKey:NSFontAttributeName] ?: [NSFont userFontOfSize:0];
	ApplyBlockLayout(result, [font pointSize]);
	while ([result length] > 0 && [[NSCharacterSet newlineCharacterSet] characterIsMember:[[result string] characterAtIndex:[result length] - 1]]) {
		[result deleteCharactersInRange:NSMakeRange([result length] - 1, 1)];
	}
	[result appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:textAttributes]];
	return result;
}


-(NSString*) htmlContentAt:(EBLocation)location
{
	return [[self attributedEntry:location.page paramator:@{}] string];
}


//-- resolveLink:
// 辞書内のリンク (x-dictionary:r:項目の ID:辞書の ID) はこの辞書の項目として開く.
// この辞書で見つからないものは辞書アプリで開く.
-(NSURL*) resolveLink:(NSURL*)url
{
	if (![[[url scheme] lowercaseString] isEqualToString:@"x-dictionary"]) return [super resolveLink:url];
	NSString* rest = [[url absoluteString] substringFromIndex:[@"x-dictionary:" length]];
	NSRange hash = [rest rangeOfString:@"#"];
	if (hash.location != NSNotFound) rest = [rest substringToIndex:hash.location];
	rest = [rest stringByRemovingPercentEncoding] ?: rest;
	NSArray* parts = [rest componentsSeparatedByString:@":"];
	if ([parts count] >= 2 && [parts[0] isEqualToString:@"d"] && [parts[1] length]) {
		return [LocalBook lookupURLForWord:parts[1]];
	}
	if ([parts count] >= 2 && [parts[0] isEqualToString:@"r"] && [parts[1] length] && _dictionary && pCopyRecordForReference) {
		NSString* reference = parts[1];
		if (!_referenceEntries) {
			_referenceEntries = [NSMutableDictionary dictionary];
			_referenceEntryIDs = [NSMutableIndexSet indexSet];
		}
		NSNumber* entry = _referenceEntries[reference];
		if (!entry) {
			CFTypeRef record = pCopyRecordForReference((__bridge CFTypeRef)_dictionary, (__bridge CFStringRef)reference);
			if (record) {
				entry = @([self storeRecord:(__bridge_transfer id)record]);
				_referenceEntries[reference] = entry;
				[_referenceEntryIDs addIndex:[entry unsignedIntegerValue]];
			}
		}
		if (entry) {
			return [NSURL URLWithString:[DictionaryElement locationToURLString:EBMakeLocation([self ebookNumber], [entry integerValue], 0)]];
		}
	}
	return url;
}


-(NSInteger) nextEntry:(NSInteger)entryID { return -1; }
-(NSInteger) previousEntry:(NSInteger)entryID { return -1; }


-(NSAttributedString*) copyrightWithParamator:(NSDictionary*)paramator
{
	NSDictionary* textAttributes = [paramator objectForKey:EBTextAttributes] ?: @{};
	NSDictionary* keywordAttributes = [paramator objectForKey:EBKeywordAttributes] ?: textAttributes;
	NSMutableAttributedString* s = [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@\n", _displayName] attributes:keywordAttributes];
	[s appendAttributedString:[[NSAttributedString alloc] initWithString:NSLocalizedString(@"A dictionary built into macOS. Choose the dictionaries to use in the Dictionary app's settings.", @"system dictionary info")
															  attributes:textAttributes]];
	return s;
}

@end
