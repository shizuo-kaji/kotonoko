//	BasicImporters.h
//	kotonoko
//
//	StarDict, 英辞郎テキスト, PDIC 1 行テキスト, Yomitan (Yomichan) 形式の読み込み.
//

#import "DictionaryImporter.h"

NS_ASSUME_NONNULL_BEGIN

// StarDict (.ifo + .idx[.gz] + .dict[.dz], 任意で .syn)
@interface StarDictImporter : DictionaryImporter
@end

// 英辞郎 / 和英辞郎 / 略語郎 / 例辞郎 のテキスト版 (■見出し : 訳). Shift_JIS, UTF-8, UTF-16 に対応.
@interface EijiroTextImporter : DictionaryImporter
@end

// PDIC 1 行テキスト形式 (見出し /// 訳)
@interface PDICLineTextImporter : DictionaryImporter
@end

// Yomitan / Yomichan 辞書 (index.json と term_bank_*.json, kanji_bank_*.json を含む zip)
@interface YomitanImporter : DictionaryImporter
@end

// zip の中身を読む小さな読み取り器 (格納と deflate に対応)
@interface MiniZipReader : NSObject
-(nullable instancetype) initWithPath:(NSString*)path error:(NSError* _Nullable * _Nullable)error;
@property (readonly) NSArray<NSString*>* fileNames;
-(nullable NSData*) dataForFile:(NSString*)name error:(NSError* _Nullable * _Nullable)error;
@end

// 文字コードの自動判定 (BOM, UTF-8 として正しいか, Shift_JIS/CP932)
NSStringEncoding DetectTextEncoding(NSData* sample);

NS_ASSUME_NONNULL_END
