//	FullTextIndexer.h
//	kotonoko
//
//	EPWING 辞書の本文から全文検索用の索引 (SQLite FTS5) を作り, 引く.
//	索引は ~/Library/Application Support/kotonoko/Index に置く.
//

#import <Foundation/Foundation.h>
#import "ELDefines.h"

@class EBDictionary;
@class DictionaryIndex;

extern NSString* const FullTextIndexDidChangeNotification;

@interface FullTextIndexer : NSObject

// 索引があれば開いて返す (古ければ nil)
+(DictionaryIndex*) indexForDictionary:(EBDictionary*)dictionary;
+(BOOL) hasIndexForDictionary:(EBDictionary*)dictionary;
+(BOOL) isBuildingIndexForDictionary:(EBDictionary*)dictionary;

// 裏で索引を作る. 終わると FullTextIndexDidChangeNotification を送る.
+(void) buildIndexForDictionary:(EBDictionary*)dictionary;
+(void) removeIndexForDictionary:(EBDictionary*)dictionary;

// 全文検索の結果 (見出しの先頭に辞書名の行が付く)
+(NSArray*) searchDictionary:(EBDictionary*)dictionary word:(NSString*)word max:(NSInteger)maxHits paramator:(NSDictionary*)paramator;

@end
