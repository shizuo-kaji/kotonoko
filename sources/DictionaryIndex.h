//	DictionaryIndex.h
//	kotonoko
//
//	辞書の見出し・本文を SQLite に保存し, 前方一致・後方一致・完全一致・全文検索を行う.
//	EPWING 以外の辞書 (取り込んだもの) と, EPWING の全文検索用索引の両方で使う.
//

#import <Foundation/Foundation.h>
#import "DictionaryImporter.h"

NS_ASSUME_NONNULL_BEGIN

@interface DictionaryIndex : NSObject <DictionaryEntrySink>

// 索引ファイルを置くフォルダ (~/Library/Application Support/kotonoko/Index)
+(NSString*) indexDirectory;
// 元ファイル (または EPWING の副本) ごとの索引ファイルのパス
+(NSString*) indexPathForSource:(NSString*)sourceKey;
// 検索用の正規化 (NFKC, 小文字化, カタカナ→ひらがな, ラテン文字の発音区別符号の除去)
+(NSString*) normalizedKey:(NSString*)string;
// HTML を検索・コピー用の平文にする
+(NSString*) plainTextFromHTML:(NSString*)html;

// 既存の索引を開く (無ければ nil)
+(nullable instancetype) openIndexAtPath:(NSString*)path;

// 索引が source の現在の状態 (サイズ・更新日時・形式) から作られたものか
-(BOOL) isUpToDateForSource:(NSString*)sourcePath importerName:(NSString*)importerName;

// 新しく索引を作る. 一時ファイルに書いてから置き換えるので, 途中で失敗しても既存の索引は壊れない.
// build ブロックの中で sink (self) に項目を渡す.
+(nullable instancetype) buildIndexAtPath:(NSString*)path
								   source:(nullable NSString*)sourcePath
							 importerName:(NSString*)importerName
									title:(nullable NSString*)title
									build:(BOOL (^)(DictionaryIndex* sink, NSError* _Nullable * _Nullable error))build
									error:(NSError* _Nullable * _Nullable)error;

// EPWING の全文索引用: 項目に本文の位置を記録する (本文自体は保存しない)
-(BOOL) addEntryWithHeadword:(NSString*)headword text:(NSString*)text page:(NSInteger)page offset:(NSInteger)offset;

@property (readonly) NSString* path;
@property (readonly, nullable) NSString* title;
@property (readonly) NSInteger entryCount;

-(nullable NSString*) metaValueForKey:(NSString*)key;

// 検索 (項目 ID の配列を返す)
-(NSArray<NSNumber*>*) entryIDsWithPrefix:(NSString*)word limit:(NSInteger)limit;
-(NSArray<NSNumber*>*) entryIDsWithSuffix:(NSString*)word limit:(NSInteger)limit;
-(NSArray<NSNumber*>*) entryIDsExactlyMatching:(NSString*)word limit:(NSInteger)limit;
-(NSArray<NSNumber*>*) entryIDsWithFullText:(NSString*)query limit:(NSInteger)limit;

// 項目の内容
-(nullable NSString*) headwordForID:(NSInteger)entryID;
-(nullable NSString*) readingForID:(NSInteger)entryID;
-(nullable NSString*) bodyForID:(NSInteger)entryID type:(DictionaryBodyType* _Nullable)type;
-(BOOL) locationForID:(NSInteger)entryID page:(NSInteger*)page offset:(NSInteger*)offset;
-(NSInteger) nextEntryID:(NSInteger)entryID;	// 無ければ -1
-(NSInteger) previousEntryID:(NSInteger)entryID;	// 無ければ -1

-(void) close;

@end

NS_ASSUME_NONNULL_END
