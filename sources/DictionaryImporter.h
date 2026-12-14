//	DictionaryImporter.h
//	kotonoko
//
//	EPWING 以外の辞書ファイルを読み込むための共通インターフェース.
//	各形式の読み込みクラスは DictionaryImporter を継承し, 見出しと本文を順に sink へ渡す.
//	渡された項目は DictionaryIndex (SQLite) に保存され, 検索・表示は形式によらず共通に行う.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, DictionaryBodyType) {
	kDictionaryBodyPlainText = 0,	// プレーンテキスト (改行は段落)
	kDictionaryBodyHTML      = 1	// HTML 断片 (<b>, <i>, <a href>, <br> など)
};

extern NSString* const DictionaryImporterErrorDomain;

// 読み込んだ項目の受け取り手
@protocol DictionaryEntrySink <NSObject>
// headword: 表示用の見出し語. reading: 読み (かな等, 無ければ nil). 検索はどちらでもできる.
// 戻り値が NO の場合は読み込みを中止する.
-(BOOL) addEntryWithHeadword:(NSString*)headword
                     reading:(nullable NSString*)reading
                        body:(NSString*)body
                    bodyType:(DictionaryBodyType)bodyType;
@optional
// 辞書の説明 (HTML 可). 辞書情報の表示に使う.
-(void) setDictionaryDescription:(NSString*)description;
@end


@interface DictionaryImporter : NSObject

// 登録されているすべての読み込みクラス
+(NSArray<Class>*) importerClasses;
// path を読み込めるクラス (無ければ Nil)
+(nullable Class) importerClassForPath:(NSString*)path;

// --- 以下をサブクラスで実装する ---
// 拡張子や先頭のバイト列による軽い判定 (ファイル全体を読まないこと)
+(BOOL) canImportPath:(NSString*)path;
// 辞書名 (ファイル内の情報が無ければファイル名)
+(NSString*) titleForPath:(NSString*)path;
// 形式名 (例: @"StarDict")
+(NSString*) formatName;
// 読み込み本体. progress は 0.0〜1.0 (nil 可).
-(BOOL) importPath:(NSString*)path
          intoSink:(id<DictionaryEntrySink>)sink
          progress:(nullable void (^)(double fraction))progress
             error:(NSError* _Nullable * _Nullable)error;

// サブクラス用: エラーを作る
+(NSError*) errorWithDescription:(NSString*)description;

@end

NS_ASSUME_NONNULL_END
