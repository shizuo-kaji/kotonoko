//	SystemDictionary.m
//	kotonoko
//

#import <CoreServices/CoreServices.h>
#import <dlfcn.h>
#import "SystemDictionary.h"
#import "DictionaryIndex.h"
#import "EBook.h"

typedef CFArrayRef (*DCSGetActiveDictionariesFunc)(void);
typedef CFStringRef (*DCSDictionaryGetStringFunc)(CFTypeRef dictionary);
typedef CFArrayRef (*DCSCopyRecordsForSearchStringFunc)(CFTypeRef dictionary, CFStringRef string, long method, long maxResults);
typedef CFStringRef (*DCSRecordCopyDataFunc)(CFTypeRef record, long version);
typedef CFStringRef (*DCSRecordGetStringFunc)(CFTypeRef record);

static DCSGetActiveDictionariesFunc pGetActive;
static DCSDictionaryGetStringFunc pGetName, pGetShortName, pGetIdentifier;
static DCSCopyRecordsForSearchStringFunc pCopyRecords;
static DCSRecordCopyDataFunc pRecordCopyData;
static DCSRecordGetStringFunc pRecordHeadword, pRecordTitle;

enum { kDCSSearchExact = 0, kDCSSearchPrefix = 1 };
enum { kDCSRecordHTML = 0, kDCSRecordText = 3 };

static BOOL LoadPrivateFunctions(void)
{
	static BOOL loaded = NO, available = NO;
	if (loaded) return available;
	loaded = YES;
	void* h = dlopen("/System/Library/Frameworks/CoreServices.framework/Frameworks/DictionaryServices.framework/DictionaryServices", RTLD_LAZY);
	if (!h) return NO;
	pGetActive = (DCSGetActiveDictionariesFunc)dlsym(h, "DCSGetActiveDictionaries");
	pGetName = (DCSDictionaryGetStringFunc)dlsym(h, "DCSDictionaryGetName");
	pGetShortName = (DCSDictionaryGetStringFunc)dlsym(h, "DCSDictionaryGetShortName");
	pGetIdentifier = (DCSDictionaryGetStringFunc)dlsym(h, "DCSDictionaryGetIdentifier");
	pCopyRecords = (DCSCopyRecordsForSearchStringFunc)dlsym(h, "DCSCopyRecordsForSearchString");
	pRecordCopyData = (DCSRecordCopyDataFunc)dlsym(h, "DCSRecordCopyData");
	pRecordHeadword = (DCSRecordGetStringFunc)dlsym(h, "DCSRecordGetHeadword");
	pRecordTitle = (DCSRecordGetStringFunc)dlsym(h, "DCSRecordGetTitle");
	available = pGetActive && pGetName && pGetIdentifier && pCopyRecords && pRecordCopyData && pRecordHeadword;
	return available;
}


@interface SystemBook () {
	id _dictionary;				// DCSDictionaryRef (nil なら公開関数で既定の辞書を引く)
	NSMutableArray* _records;	// 項目 ID - 1 → DCSRecordRef または見出し語 (NSString)
}
@end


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
		// <d:entry> の中身だけを使い, 見出し部分 (class="hg") は本文側で表示しているので残す
		NSRange body = [html rangeOfString:@"<body"];
		if (body.location != NSNotFound) {
			NSRange close = [html rangeOfString:@">" options:0 range:NSMakeRange(body.location, [html length] - body.location)];
			NSRange end = [html rangeOfString:@"</body>" options:NSBackwardsSearch];
			if (close.location != NSNotFound && end.location != NSNotFound && end.location > close.location) {
				html = [html substringWithRange:NSMakeRange(NSMaxRange(close), end.location - NSMaxRange(close))];
			}
		}
		if (type) *type = kDictionaryBodyHTML;
		return html;
	}
	if (type) *type = kDictionaryBodyPlainText;
	return (__bridge_transfer NSString*)pRecordCopyData((__bridge CFTypeRef)record, kDCSRecordText);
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
