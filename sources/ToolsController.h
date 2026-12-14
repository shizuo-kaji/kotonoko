//	ToolsController.h
//	kotonoko
//
//	あとから加えた機能をまとめる:
//	表示・ツールメニュー, 単語帳への追加, 読み上げ, 全文索引, どこからでも引けるホットキーとポップアップ,
//	URL スキーム (kotonoko://search?q=…, kotonoko://lookup?q=…), ショートカット用の検索.
//

#import <Cocoa/Cocoa.h>

@interface ToolsController : NSObject <NSMenuItemValidation, NSWindowDelegate, NSTextViewDelegate>

+(ToolsController*) sharedController;

// applicationWillFinishLaunching で呼ぶ (起動時に渡された URL も受け取るため)
-(void) registerURLHandler;
// 辞書を読み終えたら呼ぶ
-(void) applicationDidLoadDictionaries;

-(void) handleKotonokoURL:(NSURL*)url;
// 引いた結果をプレーンテキストで返す (ショートカット用. 見つからなければ空文字列)
-(NSString*) plainDefinitionForWord:(NSString*)word;
-(void) showLookupPopupForWord:(NSString*)word;

-(IBAction) addToWordList:(id)sender;
-(IBAction) showWordList:(id)sender;
-(IBAction) speakContents:(id)sender;
-(IBAction) stopSpeaking:(id)sender;
-(IBAction) buildFullTextIndex:(id)sender;
-(IBAction) removeFullTextIndex:(id)sender;
-(IBAction) showExtraDictionaryPreferences:(id)sender;
-(IBAction) showQuickTabPreferences:(id)sender;
-(IBAction) toggleLemmaSearch:(id)sender;
-(IBAction) toggleGlobalHotKey:(id)sender;

@end
