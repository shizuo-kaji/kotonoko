//	MDictImporter.h
//	kotonoko
//
//	MDict (.mdx) 形式の辞書の読み込み．
//	GeneratedByEngineVersion 1.2 と 2.0 に対応する (圧縮は無し，LZO，zlib)．
//	見出し情報の暗号化 (Encrypted="2") は復号できるが，登録キーの必要な暗号化 (Encrypted="1") には対応しない．
//	本文は HTML として渡す．@@@LINK= による参照は entry:// へのリンクにする．
//

#import "DictionaryImporter.h"

NS_ASSUME_NONNULL_BEGIN

@interface MDictImporter : DictionaryImporter
@end

NS_ASSUME_NONNULL_END
