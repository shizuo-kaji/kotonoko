//	WordListController.h
//	kotonoko
//
//	単語帳. 引いた語を集めて, CSV または Anki 用のタブ区切りで書き出す.
//	~/Library/Application Support/kotonoko/WordList.json に保存する.
//

#import <Cocoa/Cocoa.h>

@interface WordListController : NSWindowController <NSTableViewDataSource, NSTableViewDelegate>

+(WordListController*) sharedController;

-(void) addWord:(NSString*)word definition:(NSString*)definition dictionary:(NSString*)dictionary;
-(NSUInteger) count;

-(IBAction) showWordList:(id)sender;
-(IBAction) exportWordList:(id)sender;
-(IBAction) removeSelectedWords:(id)sender;

// 書き出しの本体 (テストから呼ぶ)
-(NSString*) exportedStringForAnki:(BOOL)anki;

@end
