//	DictionaryPreferencePanes.h
//	kotonoko
//
//	環境設定の「Mac・Web」「辞書セット」「タブ」の画面.
//	辞書が多くても選びやすいよう, フォルダの階層にチェックを付けて選び, 名前で絞り込めるようにする.
//

#import <Cocoa/Cocoa.h>

@class CatalogNode;

// 階層にチェックを付けて選ぶ一覧 (検索欄付き)
@interface CheckTreeView : NSView <NSOutlineViewDataSource, NSOutlineViewDelegate, NSSearchFieldDelegate>
@property (copy) NSArray<CatalogNode*>* (^treeProvider)(void);
@property (copy) BOOL (^isChecked)(CatalogNode* leaf);
@property (copy) void (^setChecked)(NSArray<CatalogNode*>* leaves, BOOL checked);
@property (copy) void (^selectionChanged)(CatalogNode* node);
@property (assign) BOOL showsCheckboxes;
@property (readonly) NSOutlineView* outlineView;
@property (readonly) NSSearchField* searchField;

-(instancetype) initWithFrame:(NSRect)frame showsSearchField:(BOOL)showsSearchField;
-(void) reload;			// 階層を作り直す
-(void) refreshStates;	// チェックの状態だけ更新する
@end


// 各画面. view を環境設定の窓に差し込む
@interface ExtraDictionaryPane : NSObject
@property (readonly) NSView* view;
@end

@interface DictionarySetPane : NSObject <NSOutlineViewDataSource, NSOutlineViewDelegate, NSTextFieldDelegate>
@property (readonly) NSView* view;
@end

@interface QuickTabPane : NSObject <NSTableViewDataSource, NSTableViewDelegate>
@property (readonly) NSView* view;
@end
