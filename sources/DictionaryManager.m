//	DictionaryManager.m
//	kotonoko
//
//	Copyright 2001 - 2014 Atsushi Tagami. All rights reserved.
//

#import "DictionaryListItem.h"
#import "DictionaryManager.h"
#import "PreferenceModal.h"
#import "PreferenceDefines.h"
#import "EBook.h"

#import "NetDictionary.h"
#import "LocalBook.h"
#import "SystemDictionary.h"
#import "DictionaryIndex.h"
#import "DictionaryImporter.h"
#import "ImportProgressPanel.h"



// 取り込み中の項目を数え, 中止の指示を伝える sink
@interface CancellableSink : NSObject <DictionaryEntrySink>
@property (strong) DictionaryIndex* target;
@property (strong) NSUUID* task;
@property (assign) NSUInteger count;
@end

@implementation CancellableSink
-(BOOL) addEntryWithHeadword:(NSString*)headword reading:(NSString*)reading body:(NSString*)body bodyType:(DictionaryBodyType)bodyType
{
	if ((++_count & 1023) == 0 && [[ImportProgressPanel sharedPanel] isTaskCancelled:_task]) return NO;
	return [_target addEntryWithHeadword:headword reading:reading body:body bodyType:bodyType];
}
-(void) setDictionaryDescription:(NSString*)description
{
	[_target setDictionaryDescription:description];
}
@end


DictionaryManager* sSharedDictionaryManager = NULL;

@implementation DictionaryManager
@synthesize readableAll = _readableAll;


#pragma mark Shared Instance
//-- sharedDictionaryManager
// return shared preference 
+(DictionaryManager*) sharedDictionaryManager
{
	if(!sSharedDictionaryManager){
		sSharedDictionaryManager = [[DictionaryManager alloc] init];
	}
	return sSharedDictionaryManager;
}


#pragma mark Initializing
//-- init
// 初期化
- (id) init
{
	self = [super init];
    if(self){
        if(sSharedDictionaryManager){
            return sSharedDictionaryManager;
        }
        sSharedDictionaryManager = self;
	
        _root = [[NSMutableArray alloc] init];
        _dictionaries = [[NSMutableArray alloc] init];
	}
	return self;
}


//-- dealloc
// メモリの解放


//-- initialize
// 初期化
-(void) initialize
{
	[self createDictionaryArray];
	[self createNetDictionaryArray];
}


//-- migrateOptionalDictionaryPreferences
// 以前の版の「ネット辞書を使う」「macOS の辞書を使う」(全部まとめての切り替え) を辞書ごとの選択に移す
-(void) migrateOptionalDictionaryPreferences
{
	PreferenceModal* pref = [PreferenceModal sharedPreference];
	if ([[PreferenceModal prefForKey:kUseNetDictionaries] boolValue]) {
		for (NetDictionary* dict in _netDictionaries) [dict setSelected:YES];
		[pref setValue:@NO forKey:kUseNetDictionaries];
	}
	if ([[PreferenceModal prefForKey:kUseSystemDictionaries] boolValue]) {
		for (SystemBook* book in [SystemBook activeSystemBooks]) {
			NSString* identify = [@"macos:" stringByAppendingString:[book identifier]];
			[[PreferenceModal dictioanryPreferenceForId:identify] setObject:@YES forKey:@"selected"];
		}
		[pref setValue:@NO forKey:kUseSystemDictionaries];
	}
}


//-- systemDictionaries
// ダウンロード済みの macOS の辞書 (選んでいないものも含む)
-(NSArray*) systemDictionaries
{
	if (!_systemDictionaries) {
		_systemDictionaries = [NSMutableArray array];
		for (SystemBook* book in [SystemBook availableSystemBooks]) {
			NSString* identify = [@"macos:" stringByAppendingString:[book identifier]];
			LocalDictionary* item = [[LocalDictionary alloc] initWithBook:book identify:identify title:[book displayName]];
			[_systemDictionaries addObject:item];
		}
	}
	return _systemDictionaries;
}


-(NSArray*) netDictionaries { return _netDictionaries; }
-(NSArray*) root { return _root; }
-(NSArray*) dictionaries { return _dictionaries; }


//-- isOptionalDictionarySelected / setOptionalDictionary:selected:
// macOS の辞書・ネット辞書を引く対象にするかどうか
-(BOOL) isOptionalDictionarySelected:(id)item
{
	if ([item isKindOfClass:[NetDictionary class]]) return [(NetDictionary*)item selected];
	NSString* identify = [item valueForKey:@"id"];
	return identify && [[[PreferenceModal dictioanryPreferenceForId:identify] objectForKey:@"selected"] boolValue];
}


-(void) setOptionalDictionary:(id)item selected:(BOOL)selected
{
	if ([item isKindOfClass:[NetDictionary class]]) {
		[(NetDictionary*)item setSelected:selected];	// 辞書の一覧への出し入れもする
	} else {
		NSString* identify = [item valueForKey:@"id"];
		if (!identify) return;
		[[PreferenceModal dictioanryPreferenceForId:identify] setObject:@(selected) forKey:@"selected"];
		if (selected) [self addDictionary:item]; else [self deleteDictionary:item];
	}
	[[PreferenceModal sharedPreference] savePreferencesToDefaults];
}


//-- updateOptionalDictionaries
// 選んである macOS の辞書を一覧に加える (辞書の走査が終わったところで呼ぶ)
-(void) updateOptionalDictionaries
{
	[self migrateOptionalDictionaryPreferences];
	BOOL anySelected = NO;
	for (NSString* key in [[PreferenceModal prefForKey:kDictionaryTable] allKeys]) {
		if ([key hasPrefix:@"macos:"] && [[[[PreferenceModal prefForKey:kDictionaryTable] objectForKey:key] objectForKey:@"selected"] boolValue]) { anySelected = YES; break; }
	}
	if (!anySelected) return;	// 選んでいなければ DictionaryServices に触れない
	for (LocalDictionary* item in [self systemDictionaries]) {
		if ([self isOptionalDictionarySelected:item]) [self addDictionary:item];
	}
}


#pragma mark Dictionaries
//-- addDictionary
// 辞書を追加
-(void) addDictionary:(id <DictionaryProtocol>) item
{
    if (!item) return;
    if (![_dictionaries containsObject:item]) {
        NSIndexSet *indexset = [NSIndexSet indexSetWithIndex:[_dictionaries count]];
        [self willChange:NSKeyValueChangeInsertion valuesAtIndexes:indexset forKey:@"dictionaries"];
        [_dictionaries addObject:item];
        [self didChange:NSKeyValueChangeInsertion valuesAtIndexes:indexset forKey:@"dictionaries"];
        id obj = item;
        NSLog(@"[addDictionary] ADDED item id=%@, title=%@, path=%@. Total count=%lu", [obj valueForKey:@"id"], [obj valueForKey:@"title"], [obj valueForKey:@"path"], (unsigned long)[_dictionaries count]);
    } else {
        id obj = item;
        NSLog(@"[addDictionary] SKIPPED (already in _dictionaries) item id=%@", [obj valueForKey:@"id"]);
    }
}


//-- removeDictionary
// 辞書を削除
-(void) deleteDictionary:(id <DictionaryProtocol>) item
{
	NSUInteger index = [_dictionaries indexOfObject:item];
	if (index != NSNotFound) {
		NSIndexSet *indexset = [NSIndexSet indexSetWithIndex:index];
		[self willChange:NSKeyValueChangeRemoval valuesAtIndexes:indexset forKey:@"dictionaries"];
		[_dictionaries removeObjectAtIndex:index];
		[self didChange:NSKeyValueChangeRemoval valuesAtIndexes:indexset forKey:@"dictionaries"];	
	}
}


//-- deleteDictionary
// 辞書を削除
-(void) deleteDictionaryAtIndex:(NSIndexSet*) indices
{
	if(indices){
		[self willChange:NSKeyValueChangeRemoval valuesAtIndexes:indices forKey:@"dictionaries"];
		[_dictionaries removeObjectsAtIndexes:indices];
		[self didChange:NSKeyValueChangeRemoval valuesAtIndexes:indices forKey:@"dictionaries"];	
	}
}


//-- dictionaryForIdentity
// IDで辞書を返す
-(id <DictionaryProtocol>) dictionaryForIdentity:(NSString*) identity
{
	for(id item in _dictionaries){
		if([item respondsToSelector:@selector(valueForKey:)]){
			if([identity isEqualToString:[item valueForKey:@"id"]]){
				return item;
			}
		}
	}
	return nil;
}


//-- dictionaryForEBookNumber
// ebook numberから DictionaryListItemを返す
-(EBook*) ebookForEBookNumber:(NSUInteger) number
{
	for(id item in _dictionaries){
		EBook* eb = [item valueForKey:@"ebook"];
		if (eb && [eb respondsToSelector:@selector(ebookNumber)] && [eb ebookNumber] == number) {
			return eb;
		}
		if([item respondsToSelector:@selector(ebookNumber)]){
			if([item ebookNumber] == number){
				return [item valueForKey:@"ebook"];
			}
		}
	}
	return nil;
}



//-- uniqueDictionaryIdFromPath:directory:
// パスからユニークな辞書IDを生成する
-(NSString*) uniqueDictionaryIdFromPath:(NSString*) path
							  directory:(NSString*) directoryName
{
    if (!path) path = @"";
    if (!directoryName) directoryName = @"";
	NSString* fullpath = [path stringByAppendingPathComponent:directoryName];
	NSString* identifier = [PreferenceModal dictionaryIdForFullPath:fullpath];
	
	identifier = (identifier == nil) ? directoryName : identifier;
	
	int counter = 1;
	id item;
	while((item = [self dictionaryForIdentity:identifier]) != nil){
		if([fullpath isEqualToString:[item valueForKey:@"path"]]){
			return [item valueForKey:@"id"] ? [item valueForKey:@"id"] : identifier;
		}
		identifier = [NSString stringWithFormat:@"%@.%d", directoryName, counter++];
	}
	if(counter > 1){
		[PreferenceModal setDictionaryId:identifier forFullPath:fullpath];
	}
	return identifier;
}


#pragma mark Scan Dictionaries
//-- createDictionaryArray
// 辞書リスト用配列の生成
-(void) createDictionaryArray
{
	NSEnumerator* dictionaies = [[PreferenceModal prefForKey:kDirectoryPath] objectEnumerator];
	
	if(_progressTimer){
		[_progressTimer invalidate];
	}
    
    self.readableAll = YES;
	_progressTimer = [NSTimer scheduledTimerWithTimeInterval:0.00
													  target:self
													selector:@selector(scanDictionary:)
													userInfo:dictionaies
													 repeats:NO];
}


//-- scanDictionary
// 辞書を読み込む
-(void) scanDictionary:(NSTimer*) timer
{
	id obj = [[timer userInfo] nextObject];
	if(obj){
        NSFileManager* fm = [NSFileManager defaultManager];
        if([fm fileExistsAtPath:obj] == YES && [fm isReadableFileAtPath:obj] == NO){
            if ([PreferenceModal securityBookmarkForPath:obj] == nil){
                self.readableAll = NO;
            }
        }
        [self appendDirectory:obj];
        _progressTimer = [NSTimer scheduledTimerWithTimeInterval:0.00
														  target:self
														selector:@selector(scanDictionary:)
														userInfo:[timer userInfo]
														 repeats:NO];		
	}else{
		_progressTimer = nil;
		[self updateOptionalDictionaries];
        [[NSNotificationCenter defaultCenter]
			postNotificationName:kDidInitializeDictionaryManager object:self userInfo:
                [NSDictionary dictionaryWithObject:[NSNumber numberWithBool:[self readableAll]] forKey:kAllDictionariesIsLoaded]];
	}
}


+(BOOL) isEPWINGDirectory:(NSString*)path
{
    if (!path || [path length] == 0) return NO;
    BOOL isDir = NO;
    if (![[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDir] || !isDir) return NO;
    
    NSArray* contents = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:path error:nil];
    for (NSString* file in contents) {
        NSString* lower = [file lowercaseString];
        if ([lower isEqualToString:@"catalog"] || [lower isEqualToString:@"catalogs"] ||
            [lower hasPrefix:@"catalog."] || [lower hasPrefix:@"catalogs."]) {
            return YES;
        }
    }
    return NO;
}


//-- appendDirectory
// 辞書パスの追加
-(void) appendDirectory:(NSString*) path
{
    if (!path || [path length] == 0) return;
    NSURL* bookmark = [PreferenceModal securityBookmarkForPath:path];
    
    if (bookmark) [bookmark startAccessingSecurityScopedResource];
	DictionaryListItem* item = [DictionaryListItem dictionaryListItemWithPath:path];
	[self expandDirectory:item recursion:YES bookmark:bookmark];
	// 登録したフォルダは, 辞書が (まだ) 無くても一覧に出す (取り込みが終わると中身が加わる. 一覧から外すこともできる)
	if ([[item children] count] > 0 || [[item valueForKey:@"type"] isEqualToString:@"book"] || [item valueForKey:@"path"]) {
		NSIndexSet *indexset = [NSIndexSet indexSetWithIndex:[_root count]];
		[self willChange:NSKeyValueChangeInsertion valuesAtIndexes:indexset forKey:@"root"];
		[_root addObject:item];
		[self didChange:NSKeyValueChangeInsertion valuesAtIndexes:indexset forKey:@"root"];
	}
    if (bookmark) [bookmark stopAccessingSecurityScopedResource];
}



//-- expandDirectory
// 辞書を展開する
-(void) expandDirectory : (DictionaryListItem*) parent
			  recursion : (BOOL) recursion
               bookmark :(NSURL*) bookmark
{
	NSString* path = [parent valueForKey:@"path"];
	if (!path || [path length] == 0) return;
	
	if ([DictionaryManager isEPWINGDirectory:path]) {
		EBook* book = [[EBook alloc] init];
		if([book bind:path]){
			[parent setValue:@"book" forKey:@"type"];
			int booknum = [book subbookNum];
			int i;
			for(i=0; i<booknum; i++){
				if([book selectSubbook:i]){
					NSString* dictionaryId = [self uniqueDictionaryIdFromPath:path directory:[book directoryName]];
					if(dictionaryId){
						[book loadPrefFromFile:nil];
						[book setSecurityScopeBookmark:bookmark];
						EBDictionary* item = [EBDictionary dictionaryListItemWithEBook:book path:path identify:dictionaryId];
						[parent addChild:item];
						[self addDictionary:item];
						
						book = [[EBook alloc] init];
						[book bind:path];
					}
				}
			}
			return;
		}
	}
	
	if(recursion){
		[parent setValue:@"folder" forKey:@"type"];
        
        NSError* error = nil;
		NSArray* fileList = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:path error:&error];
		for(int i=0; i<[fileList count]; i++){
			NSString* fileName = [fileList objectAtIndex:i];
			if ([fileName hasPrefix:@"."]) continue; // Skip hidden files (.DS_Store, .git, etc.)
			
			NSString* ext = [[fileName pathExtension] lowercaseString];
			if ([ext isEqualToString:@"app"] || [ext isEqualToString:@"framework"] || 
			    [ext isEqualToString:@"xcodeproj"] || [ext isEqualToString:@"photoslibrary"] ||
			    [ext isEqualToString:@"dmg"] || [ext isEqualToString:@"tar"] ||
			    [ext isEqualToString:@"gz"] || [ext isEqualToString:@"pkg"] || [ext isEqualToString:@"iso"]) {
				continue;
			}
			
			NSString* new_path = [path stringByAppendingPathComponent:fileName];
			
			NSDictionary* attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:new_path error:nil];
			if ([[attrs fileType] isEqualToString:NSFileTypeSymbolicLink]) continue;
			
			// EPWING 以外の辞書ファイル (StarDict, MDict, PDIC, 英辞郎, Yomitan)
			if ([[attrs fileType] isEqualToString:NSFileTypeRegular]) {
				static NSSet* candidates = nil;
				if (!candidates) candidates = [NSSet setWithArray:@[@"ifo", @"mdx", @"dic", @"txt", @"zip"]];
				if ([candidates containsObject:ext]) {
					Class importer = [DictionaryImporter importerClassForPath:new_path];
					if (importer) [self appendLocalDictionaryAtPath:new_path importer:importer parent:parent bookmark:bookmark];
				}
				continue;
			}
			
			BOOL isDirectory = NO;
			if([[NSFileManager defaultManager] fileExistsAtPath:new_path isDirectory:&isDirectory] && isDirectory){
				DictionaryListItem* item = [DictionaryListItem dictionaryListItemWithPath:new_path];
				[self expandDirectory:item recursion:YES bookmark:bookmark];
				if ([[item children] count] > 0 || [[item valueForKey:@"type"] isEqualToString:@"book"]) {
					[parent addChild:item];
				}
			}
		}
	}
}


//-- removeDirectory
// ディレクトリの消去 返り値は削除したディレクトリのindex
-(NSUInteger) removeDirectory:(DictionaryListItem*) item
{
	NSUInteger index = [_root indexOfObject:item];
	if(index == NSNotFound || index > [_root count]) return NSNotFound;
	
	[self removeDictionaryListItem:item];
	NSIndexSet* indices = [NSIndexSet indexSetWithIndex:index];
	[self willChange:NSKeyValueChangeRemoval valuesAtIndexes:indices forKey:@"root"];
	// 各ディレクトリの担当辞書の更新
 	[_root removeObjectAtIndex:index];
	[self didChange:NSKeyValueChangeRemoval valuesAtIndexes:indices forKey:@"root"];
	return index;
}


//-- removeDictionaryListItem
// directory itemの削除
-(void) removeDictionaryListItem:(DictionaryListItem*) item
{
	NSMutableIndexSet* indeces = [[NSMutableIndexSet alloc] init];
	
	if([item children]){
		NSEnumerator* e =[[item children] objectEnumerator];
		DictionaryListItem* it;
		while(it = [e nextObject]){
			[self removeDictionaryListItem:it];
		}
	}
	if([[item valueForKey:@"type"] isEqualToString:@"dictionary"]){
		NSUInteger index = [_dictionaries indexOfObject:item];
		if(index != NSNotFound){
			[indeces addIndex:index];
		}
	}
	if([indeces count] > 0){
		[self deleteDictionaryAtIndex:indeces];
	}
}


#pragma mark Local Dictionaries
//-- appendLocalDictionaryAtPath:importer:parent:bookmark:
// EPWING 以外の辞書を加える. 索引が古ければ裏で作り直してから加える.
-(void) appendLocalDictionaryAtPath:(NSString*)path importer:(Class)importer parent:(DictionaryListItem*)parent bookmark:(NSURL*)bookmark
{
	NSString* importerName = NSStringFromClass(importer);
	NSString* indexPath = [DictionaryIndex indexPathForSource:path];
	DictionaryIndex* index = [DictionaryIndex openIndexAtPath:indexPath];
	if (index && [index isUpToDateForSource:path importerName:importerName]) {
		[self addLocalDictionaryWithIndex:index path:path importer:importer parent:parent];
		return;
	}
	[index close];
	
	static dispatch_queue_t queue = NULL;
	if (!queue) queue = dispatch_queue_create("jp.afternooncafe.kotonoko.import", DISPATCH_QUEUE_SERIAL);
	NSString* title = [importer titleForPath:path];
	NSUUID* task = [[ImportProgressPanel sharedPanel] beginTaskWithTitle:title];
	[bookmark startAccessingSecurityScopedResource];
	dispatch_async(queue, ^{
		NSError* error = nil;
		DictionaryIndex* built = [DictionaryIndex buildIndexAtPath:indexPath source:path importerName:importerName title:title
			build:^BOOL(DictionaryIndex* sink, NSError** e) {
				CancellableSink* proxy = [[CancellableSink alloc] init];
				proxy.target = sink;
				proxy.task = task;
				return [[[importer alloc] init] importPath:path intoSink:proxy progress:^(double fraction) {
					[[ImportProgressPanel sharedPanel] updateTask:task fraction:fraction];
				} error:e];
			} error:&error];
		[bookmark stopAccessingSecurityScopedResource];
		dispatch_async(dispatch_get_main_queue(), ^{
			[[ImportProgressPanel sharedPanel] endTask:task];
			if (built) {
				[self willChangeValueForKey:@"root"];
				[self addLocalDictionaryWithIndex:built path:path importer:importer parent:parent];
				[self didChangeValueForKey:@"root"];
			} else if (error) {
				NSLog(@"[import] %@: %@", path, [error localizedDescription]);
			}
		});
	});
}


-(void) addLocalDictionaryWithIndex:(DictionaryIndex*)index path:(NSString*)path importer:(Class)importer parent:(DictionaryListItem*)parent
{
	LocalBook* book = [[LocalBook alloc] initWithIndex:index sourcePath:path formatName:[importer formatName]];
	NSString* identify = [self uniqueDictionaryIdFromPath:[path stringByDeletingLastPathComponent] directory:[path lastPathComponent]];
	LocalDictionary* item = [[LocalDictionary alloc] initWithBook:book identify:identify title:[index title] ?: [importer titleForPath:path]];
	[parent addChild:item];
	[self addDictionary:item];
}


#pragma mark Net Dictionaries
//-- createNetDictionaryArray
// ネットワーク辞書の走査
-(void) createNetDictionaryArray
{
	NSArray* files = [[NSBundle mainBundle] pathsForResourcesOfType:@"plist" inDirectory:@"NetDict"];
	_netDictionaries = [[NSMutableArray alloc] initWithCapacity:[files count]];
	
	for(NSString* path in files){
		NSData *data = [NSData dataWithContentsOfFile:path];
		NetDictionary* dict = [NetDictionary netDictionaryWithData:data];
		if(dict){
			[_netDictionaries addObject:dict];
			NSString* directoryName = [[path lastPathComponent] stringByDeletingPathExtension];
			NSString* identify = [self uniqueDictionaryIdFromPath:@"" directory:directoryName];
			[dict setValue:identify forKey:@"id"];
			//[self addDictionary:dict];
		}
	}
}


@end
