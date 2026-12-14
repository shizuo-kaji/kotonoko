//	DictionaryManager.h
//	kotonoko
//
//	Copyright 2001 - 2014 Atsushi Tagami. All rights reserved.
//


#import <Cocoa/Cocoa.h>
#import "ELDefines.h"
#define kDidInitializeDictionaryManager @"DidInitializeDictionaryManager"
#define kAllDictionariesIsLoaded @"AllLoaded"

@class DictionaryListItem;
@class EBook;

@protocol DictionaryProtocol 
-(NSArray*) search:(NSString*)word method:(ESearchMethod)method max:(NSInteger)maxHits paramator:(NSDictionary*)paramator;
-(BOOL)		hasSearchMethod:(ESearchMethod) method;
-(NSArray*) searchMethods;
@end

@interface DictionaryManager : NSObject {
	NSMutableArray* _root;
	NSMutableArray* _dictionaries;
	NSMutableArray* _netDictionaries;
	NSMutableArray* _systemDictionaries;
	
	NSTimer* _progressTimer;
    BOOL    _readableAll;
}

@property BOOL readableAll;

+(DictionaryManager*) sharedDictionaryManager;
+(BOOL) isEPWINGDirectory:(NSString*)path;
-(id) init;
-(void) initialize;

-(void) createDictionaryArray;
-(void) scanDictionary:(NSTimer*) timer;
-(void) expandDirectory : (DictionaryListItem*) parent
			  recursion : (BOOL) recursion
               bookmark : (NSURL*) bookmark;
-(void) appendDirectory :(NSString*) path;

-(id <DictionaryProtocol>) dictionaryForIdentity:(NSString*) identity;
-(EBook*) ebookForEBookNumber:(NSUInteger) number;

-(void) addDictionary : (id <DictionaryProtocol>) item;
-(void) deleteDictionary:(id <DictionaryProtocol>) item;
-(void) deleteDictionaryAtIndex:(NSIndexSet*) indices;

-(NSUInteger) removeDirectory:(DictionaryListItem*) item;
-(void) removeDictionaryListItem:(DictionaryListItem*) item;


-(NSString*) uniqueDictionaryIdFromPath:(NSString*) path
							  directory:(NSString*) directoryName;

-(void) createNetDictionaryArray;
-(void) updateOptionalDictionaries;

// 辞書の階層 (登録したフォルダ) と, 引く対象の辞書の一覧
-(NSArray*) root;
-(NSArray*) dictionaries;
// macOS の辞書 (ダウンロード済みのもの全部) とネット辞書. 選んだものだけが dictionaries に入る
-(NSArray*) systemDictionaries;
-(NSArray*) netDictionaries;
-(BOOL) isOptionalDictionarySelected:(id)item;
-(void) setOptionalDictionary:(id)item selected:(BOOL)selected;
-(void) appendLocalDictionaryAtPath:(NSString*)path importer:(Class)importer parent:(DictionaryListItem*)parent bookmark:(NSURL*)bookmark;
@end
