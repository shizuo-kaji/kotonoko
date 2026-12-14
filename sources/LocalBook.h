//	LocalBook.h
//	kotonoko
//
//	EPWING 以外の辞書 (StarDict, MDict, PDIC, 英辞郎テキスト, Yomitan など) を表す.
//	取り込んだ内容は DictionaryIndex (SQLite) にあり, 本文の表示・検索は EBook と同じ呼び出し方で行える.
//	EBLocation は (辞書番号, 項目 ID, 0) として使う.
//

#import <Cocoa/Cocoa.h>
#import "ELDefines.h"
#import "DictionaryListItem.h"
#import "DictionaryImporter.h"

@class DictionaryIndex;
@class FontTableElement;

#define kLookupURLScheme @"x-kotonoko-lookup"

@interface LocalBook : NSObject

@property (strong) NSString* tagName;
@property (assign, readonly) NSUInteger ebookNumber;
@property (strong, readonly) DictionaryIndex* index;
@property (strong, readonly) NSString* sourcePath;
@property (strong, readonly) NSString* formatName;
@property (strong) NSURL* securityScopeBookmark;

-(instancetype) initWithIndex:(DictionaryIndex*)index sourcePath:(NSString*)path formatName:(NSString*)formatName;

-(NSArray*) search:(NSString*)word method:(ESearchMethod)method max:(NSInteger)maxHits paramator:(NSDictionary*)paramator;
-(BOOL) haveSearchMethod:(ESearchMethod)method;

// EBook と同じ表示用インターフェース
-(NSAttributedString*) contentAt:(EBLocation)location paramator:(NSDictionary*)paramator;
-(NSString*) htmlContentAt:(EBLocation)location;
-(BOOL) hasSerialContents:(EBLocation*)location;
-(BOOL) hasBackwordContents:(EBLocation*)location;
-(NSAttributedString*) copyrightWithParamator:(NSDictionary*)paramator;
-(NSAttributedString*) menuWithParamator:(NSDictionary*)paramator;
-(BOOL) haveMenu;
-(NSArray*) fontTable:(NSInteger)kind;
-(FontTableElement*) fontTableElementWithCode:(NSInteger)code kind:(NSInteger)kind;
-(NSData*) soundWithPath:(NSString*)path;
-(NSData*) movieByName:(NSString*)path;
-(NSArray*) arrayMultiSearchTitle;
-(void) savePrefToFile:(NSString*)path format:(NSInteger)format;
-(void) loadPrefFromFile:(NSString*)path;

// サブクラスで置き換える基本操作 (既定は DictionaryIndex を使う)
-(NSArray<NSNumber*>*) entriesForWord:(NSString*)word method:(ESearchMethod)method max:(NSInteger)maxHits;
-(NSString*) headwordForEntry:(NSInteger)entryID;
-(NSString*) readingForEntry:(NSInteger)entryID;
-(NSString*) bodyForEntry:(NSInteger)entryID type:(DictionaryBodyType*)type;
-(NSInteger) nextEntry:(NSInteger)entryID;
-(NSInteger) previousEntry:(NSInteger)entryID;
-(NSArray<NSNumber*>*) exactEntriesForWord:(NSString*)word;
-(NSArray*) searchMethods;

// 1 項目分の表示 (見出しと本文) と, 本文中のリンクの解決 (サブクラスで置き換えられる)
-(NSAttributedString*) attributedEntry:(NSInteger)entryID paramator:(NSDictionary*)paramator;
-(NSURL*) resolveLink:(NSURL*)url;

// 見出し語の文字列 (単語帳・読み上げ用)
-(NSString*) headwordAt:(EBLocation)location;

// HTML 断片を本文の書式に合わせた文字列にする (macOS 内蔵辞書でも使う)
+(NSAttributedString*) attributedStringFromHTML:(NSString*)html paramator:(NSDictionary*)paramator linkResolver:(NSURL* (^)(NSURL* url))resolver;
// styleSheet は辞書が持つ CSS. 段落・字の大きさ・色などに使い, 書体は本文の設定に合わせる
+(NSAttributedString*) attributedStringFromHTML:(NSString*)html paramator:(NSDictionary*)paramator styleSheet:(NSString*)styleSheet
								  linkResolver:(NSURL* (^)(NSURL* url))resolver;
+(NSURL*) lookupURLForWord:(NSString*)word;
@end


// 辞書リスト上の項目 (EBDictionary に相当)
@interface LocalDictionary : DictionaryListItem <DictionaryProtocol>

-(instancetype) initWithBook:(LocalBook*)book identify:(NSString*)identify title:(NSString*)title;
-(NSUInteger) ebookNumber;

@end
