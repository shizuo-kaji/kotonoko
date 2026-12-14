//	DictionaryCatalog.h
//	kotonoko
//
//	辞書と辞書セットを階層にまとめる (設定画面, タブの「»」と辞書の一覧メニュー, 辞書メニューで使う).
//	登録したフォルダの階層と書名から, 辞書セットを自動で作る.
//

#import <Cocoa/Cocoa.h>

@class DictionaryBinder;

typedef NS_ENUM(NSInteger, CatalogNodeKind) {
	CatalogNodeGroup,		// 見出し (辞書セット, macOS の辞書 など)
	CatalogNodeFolder,		// 登録したフォルダとその下のフォルダ
	CatalogNodeBook,		// 副本が複数ある EPWING の本
	CatalogNodeDictionary,	// 辞書. identifier は辞書の id (= binder の prefId)
	CatalogNodeSet,			// 辞書セット. identifier は binder の prefId (binder:N, auto:…)
};

#define kAutoSetPrefix @"auto:"
#define DictionaryBindersDidChangeNotification @"DictionaryBindersDidChange"

@interface CatalogNode : NSObject
@property (copy) NSString* title;
@property (assign) CatalogNodeKind kind;
@property (copy) NSString* identifier;
@property (copy) NSString* detail;					// 補足 (自動のセットの決め方など)
@property (strong) NSMutableArray<CatalogNode*>* children;
@property (weak) CatalogNode* parent;

+(instancetype) nodeWithTitle:(NSString*)title kind:(CatalogNodeKind)kind identifier:(NSString*)identifier;
-(BOOL) isLeaf;
-(void) addChild:(CatalogNode*)child;
-(NSArray<CatalogNode*>*) leaves;					// 下にあるすべての葉 (並び順)
-(NSArray<NSString*>*) leafIdentifiers;
-(NSString*) path;									// 「フォルダ › 本」の形 (検索結果の補足用)
@end


@interface DictionaryCatalog : NSObject

+(instancetype) sharedCatalog;

// 引く対象の辞書の階層: 登録したフォルダ (→ フォルダ → 本 → 辞書), macOS の辞書, オンライン辞書
-(NSArray<CatalogNode*>*) dictionaryTree;
// 辞書セットも含めた, 選べるもの全部の階層 (葉は binder の prefId)
-(NSArray<CatalogNode*>*) binderTree;

// 自動の辞書セット: {key, title, dictionaries, rule, group} の配列. 設定で切った種類は除く
-(NSArray<NSDictionary*>*) automaticSetDefinitions;

// 書名から辞書の種類 (kokugo, eiwa, …) を判断する
+(NSArray<NSString*>*) kindsForTitle:(NSString*)title;
+(NSString*) titleForKind:(NSString*)kind;
// 付録・使い方など, 自動のセットに入れない副本か
+(BOOL) isAppendixTitle:(NSString*)title;

// binderTree を階層メニューにして menu に加える. 項目の tag は binderId
-(void) addBinderTree:(NSArray<CatalogNode*>*)tree toMenu:(NSMenu*)menu action:(SEL)action;
// 項目一つ: 葉なら辞書を選ぶ項目, 枝なら下位メニュー付き
-(NSMenuItem*) menuItemForNode:(CatalogNode*)node action:(SEL)action;

// 辞書の表示名 (タブの名前を優先)
-(NSString*) displayNameForIdentifier:(NSString*)identifier;
@end
