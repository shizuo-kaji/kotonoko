//	PDICImporter.h
//	kotonoko
//
//	Importer for PDIC binary dictionaries (*.dic).
//	Supported: PDIC/Unicode (dictionary format Ver.6.xx, text in BOCU-1) and
//	Hyper PDIC (Ver.4.xx and Ver.5.xx, text in Shift_JIS or EUC-JP; Ver.5 with BOCU-1 too).
//	Encrypted dictionaries are recognised, but importing them fails with an explanatory error.
//

#import "DictionaryImporter.h"

NS_ASSUME_NONNULL_BEGIN

@interface PDICImporter : DictionaryImporter
@end

NS_ASSUME_NONNULL_END
