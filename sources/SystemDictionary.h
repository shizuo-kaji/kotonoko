//	SystemDictionary.h
//	kotonoko
//
//	macOS 内蔵の辞書 (辞書アプリで有効にしている辞書) を引く.
//	辞書ごとの検索・HTML 本文には DictionaryServices の非公開関数を使い,
//	それが使えない場合は公開関数 DCSCopyTextDefinition で既定の辞書をまとめて引く.
//

#import "LocalBook.h"

@interface SystemBook : LocalBook
// 辞書アプリで有効になっている辞書の一覧 (表示名と本のペア)
+(NSArray<SystemBook*>*) activeSystemBooks;
// ダウンロード済みの辞書すべて (有効なものが先)
+(NSArray<SystemBook*>*) availableSystemBooks;
@property (readonly) NSString* identifier;
@property (readonly) NSString* displayName;
@end
