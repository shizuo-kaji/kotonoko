//	FullTextIndexer.m
//	kotonoko
//

#import "FullTextIndexer.h"
#import "DictionaryIndex.h"
#import "DictionaryListItem.h"
#import "DictionaryElement.h"
#import "ImportProgressPanel.h"
#import "EBook.h"

NSString* const FullTextIndexDidChangeNotification = @"FullTextIndexDidChangeNotification";
static NSString* const kEPWINGIndexerName = @"EPWINGFullText-1";

static NSMutableDictionary<NSString*, DictionaryIndex*>* sOpenIndexes;	// 索引のパス → 開いた索引 (NSNull: 無い)
static NSMutableSet<NSString*>* sBuilding;


@implementation FullTextIndexer

+(void) initialize
{
	if (self == [FullTextIndexer class]) {
		sOpenIndexes = [NSMutableDictionary dictionary];
		sBuilding = [NSMutableSet set];
	}
}


+(NSString*) sourceKeyForDictionary:(EBDictionary*)dictionary
{
	NSString* path = [dictionary valueForKey:@"path"];	// 本のフォルダ + 副本のフォルダ
	return path ? [@"epwing:" stringByAppendingString:path] : nil;
}


+(NSString*) indexPathForDictionary:(EBDictionary*)dictionary
{
	NSString* key = [self sourceKeyForDictionary:dictionary];
	return key ? [DictionaryIndex indexPathForSource:key] : nil;
}


+(DictionaryIndex*) indexForDictionary:(EBDictionary*)dictionary
{
	NSString* indexPath = [self indexPathForDictionary:dictionary];
	if (!indexPath) return nil;
	@synchronized (sOpenIndexes) {
		id cached = sOpenIndexes[indexPath];
		if (cached) return (cached == [NSNull null]) ? nil : cached;
		DictionaryIndex* index = nil;
		if ([[NSFileManager defaultManager] fileExistsAtPath:indexPath]) {
			index = [DictionaryIndex openIndexAtPath:indexPath];
			EBook* book = [dictionary valueForKey:@"ebook"];
			NSString* source = [book subbookDirectoryPath];
			// 辞書の置き場所が変わらない限り使う (CD-ROM などで更新日時が取れない場合も使う)
			if (index && source && [[NSFileManager defaultManager] fileExistsAtPath:source]
				&& ![index isUpToDateForSource:source importerName:kEPWINGIndexerName]) {
				[index close];
				index = nil;
			}
		}
		sOpenIndexes[indexPath] = index ?: (id)[NSNull null];
		return index;
	}
}


+(BOOL) hasIndexForDictionary:(EBDictionary*)dictionary
{
	return [self indexForDictionary:dictionary] != nil;
}


+(BOOL) isBuildingIndexForDictionary:(EBDictionary*)dictionary
{
	NSString* indexPath = [self indexPathForDictionary:dictionary];
	@synchronized (sBuilding) { return indexPath && [sBuilding containsObject:indexPath]; }
}


+(void) forgetIndexAtPath:(NSString*)indexPath
{
	@synchronized (sOpenIndexes) {
		id cached = sOpenIndexes[indexPath];
		if ([cached isKindOfClass:[DictionaryIndex class]]) [(DictionaryIndex*)cached close];
		[sOpenIndexes removeObjectForKey:indexPath];
	}
}


+(void) removeIndexForDictionary:(EBDictionary*)dictionary
{
	NSString* indexPath = [self indexPathForDictionary:dictionary];
	if (!indexPath) return;
	[self forgetIndexAtPath:indexPath];
	[[NSFileManager defaultManager] removeItemAtPath:indexPath error:nil];
	[[NSNotificationCenter defaultCenter] postNotificationName:FullTextIndexDidChangeNotification object:dictionary];
}


+(void) buildIndexForDictionary:(EBDictionary*)dictionary
{
	NSString* indexPath = [self indexPathForDictionary:dictionary];
	EBook* mainBook = [dictionary valueForKey:@"ebook"];
	NSString* path = [mainBook bookPath];
	if (!indexPath || !mainBook || !path) return;
	@synchronized (sBuilding) {
		if ([sBuilding containsObject:indexPath]) return;
		[sBuilding addObject:indexPath];
	}

	// 表示に使っている本とは別に開く (eb の状態を共有しないため)
	EBook* book = [[EBook alloc] init];
	NSURL* bookmark = [mainBook securityScopeBookmark];
	[bookmark startAccessingSecurityScopedResource];
	BOOL opened = [book bind:path] && [book selectSubbook:[mainBook activeSubbook]];
	if (opened) {
		[book setSecurityScopeBookmark:bookmark];
		[book loadPrefFromFile:nil];	// 外字の代替文字
	}
	[bookmark stopAccessingSecurityScopedResource];
	if (!opened) {
		@synchronized (sBuilding) { [sBuilding removeObject:indexPath]; }
		return;
	}

	NSString* title = [dictionary valueForKey:@"title"];
	NSUUID* task = [[ImportProgressPanel sharedPanel] beginTaskWithTitle:
					[NSString stringWithFormat:NSLocalizedString(@"Building full-text index: %@", @"full text index progress"), title]];
	NSString* source = [book subbookDirectoryPath];
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
		NSError* error = nil;
		[bookmark startAccessingSecurityScopedResource];
		__block NSUInteger count = 0;
		DictionaryIndex* index = [DictionaryIndex buildIndexAtPath:indexPath source:source importerName:kEPWINGIndexerName title:title
			build:^BOOL(DictionaryIndex* sink, NSError** e) {
				return [book enumerateTextUsingBlock:^BOOL(NSString* text, EBLocation location, double fraction) {
					NSString* trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
					if ([trimmed length] > 0) {
						NSRange line = [trimmed lineRangeForRange:NSMakeRange(0, 0)];
						NSString* heading = [[trimmed substringWithRange:line] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
						if ([heading length] > 80) heading = [heading substringToIndex:80];
						if (![sink addEntryWithHeadword:heading text:trimmed page:location.page offset:location.offset]) return NO;
					}
					if ((++count & 255) == 0) {
						[[ImportProgressPanel sharedPanel] updateTask:task fraction:fraction];
						if ([[ImportProgressPanel sharedPanel] isTaskCancelled:task]) return NO;
					}
					return YES;
				}];
			} error:&error];
		[index close];
		[bookmark stopAccessingSecurityScopedResource];
		[book closeBook];
		dispatch_async(dispatch_get_main_queue(), ^{
			@synchronized (sBuilding) { [sBuilding removeObject:indexPath]; }
			[self forgetIndexAtPath:indexPath];
			[[ImportProgressPanel sharedPanel] endTask:task];
			if (!index && error) NSLog(@"[full text] %@: %@", title, [error localizedDescription]);
			[[NSNotificationCenter defaultCenter] postNotificationName:FullTextIndexDidChangeNotification object:dictionary];
		});
	});
}


+(NSArray*) searchDictionary:(EBDictionary*)dictionary word:(NSString*)word max:(NSInteger)maxHits paramator:(NSDictionary*)paramator
{
	DictionaryIndex* index = [self indexForDictionary:dictionary];
	EBook* book = [dictionary valueForKey:@"ebook"];
	NSMutableArray* array = [NSMutableArray array];
	if (!index || !book) return array;

	NSDictionary* tagAttributes = [paramator objectForKey:EBTagAttributes];
	NSDictionary* textAttributes = [paramator objectForKey:EBTextAttributes];
	[array addObject:[DictionaryElement elementWithHeading:[[NSAttributedString alloc] initWithString:[book tagName] ?: @"" attributes:tagAttributes]
													anchor:EBMakeLocation([book ebookNumber], -1, 0)]];
	for (NSNumber* n in [index entryIDsWithFullText:word limit:maxHits]) {
		NSInteger page = 0, offset = 0;
		if (![index locationForID:[n integerValue] page:&page offset:&offset]) continue;
		NSString* heading = [index headwordForID:[n integerValue]] ?: @"";
		[array addObject:[DictionaryElement elementWithHeading:[[NSAttributedString alloc] initWithString:heading attributes:textAttributes]
														anchor:EBMakeLocation([book ebookNumber], page, offset)]];
	}
	return array;
}

@end
