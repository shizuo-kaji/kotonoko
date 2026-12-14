//	Lemmatizer.h
//	kotonoko
//
//	活用した語から辞書の見出しの形 (原形) の候補を作る.
//	英語は NaturalLanguage の見出し語化と規則による語尾の処理, 日本語は活用語尾の規則による.
//

#import <Foundation/Foundation.h>

@interface Lemmatizer : NSObject

// 元の語を含まない候補を, もっともらしい順に返す
+(NSArray<NSString*>*) baseFormsForWord:(NSString*)word;

@end
