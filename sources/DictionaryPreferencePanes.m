//	DictionaryPreferencePanes.m
//	kotonoko
//

#import "DictionaryPreferencePanes.h"
#import "DictionaryCatalog.h"
#import "DictionaryManager.h"
#import "DictionaryBinder.h"
#import "DictionaryBinderManager.h"
#import "DictionaryListItem.h"
#import "NetDictionary.h"
#import "PreferenceModal.h"
#import "PreferenceDefines.h"

static const CGFloat kPaneWidth = 680;
static const CGFloat kPaneHeight = 470;

#pragma mark Helpers

static NSTextField* MakeLabel(NSString* text, NSRect frame, CGFloat size, BOOL bold, BOOL secondary)
{
	NSTextField* label = [NSTextField wrappingLabelWithString:text ?: @""];
	[label setFrame:frame];
	[label setFont:bold ? [NSFont boldSystemFontOfSize:size] : [NSFont systemFontOfSize:size]];
	if (secondary) [label setTextColor:[NSColor secondaryLabelColor]];
	[label setSelectable:NO];
	return label;
}


static NSButton* MakeButton(NSString* title, id target, SEL action, NSRect frame)
{
	NSButton* button = [NSButton buttonWithTitle:title target:target action:action];
	[button setFrame:frame];
	[button setBezelStyle:NSBezelStyleRounded];
	[button setControlSize:NSControlSizeRegular];
	return button;
}


static NSButton* MakeSmallButton(NSString* title, id target, SEL action, NSRect frame)
{
	NSButton* button = [NSButton buttonWithTitle:title target:target action:action];
	[button setFrame:frame];
	[button setBezelStyle:NSBezelStyleSmallSquare];
	return button;
}


static BOOL TitleMatches(NSString* title, NSString* query)
{
	if ([query length] == 0) return YES;
	return [title rangeOfString:query options:NSCaseInsensitiveSearch | NSWidthInsensitiveSearch | NSDiacriticInsensitiveSearch].location != NSNotFound;
}


// 検索語に合う葉と, その祖先だけを残した複製 (見出しが合えば下を全部残す)
static NSArray<CatalogNode*>* FilterTree(NSArray<CatalogNode*>* nodes, NSString* query)
{
	NSMutableArray* result = [NSMutableArray array];
	for (CatalogNode* node in nodes) {
		CatalogNode* copy = [CatalogNode nodeWithTitle:node.title kind:node.kind identifier:node.identifier];
		copy.detail = node.detail;
		if ([node isLeaf]) {
			if (TitleMatches(node.title, query)) [result addObject:copy];
			continue;
		}
		NSArray* children = TitleMatches(node.title, query) ? FilterTree(node.children, @"") : FilterTree(node.children, query);
		for (CatalogNode* child in children) [copy addChild:child];
		if ([copy.children count]) [result addObject:copy];
	}
	return result;
}


#pragma mark - CheckTreeView

@implementation CheckTreeView {
	NSArray<CatalogNode*>* _tree;
	NSArray<CatalogNode*>* _shown;
	NSOutlineView* _outline;
	NSSearchField* _search;
}

-(instancetype) initWithFrame:(NSRect)frame showsSearchField:(BOOL)showsSearchField
{
	self = [super initWithFrame:frame];
	if (self) {
		_showsCheckboxes = YES;
		CGFloat top = frame.size.height;
		if (showsSearchField) {
			_search = [[NSSearchField alloc] initWithFrame:NSMakeRect(0, top - 22, frame.size.width, 22)];
			[_search setPlaceholderString:NSLocalizedString(@"Filter by name", @"search field placeholder")];
			[_search setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
			[_search setDelegate:self];
			[_search setTarget:self];
			[_search setAction:@selector(searchChanged:)];
			[[_search cell] setSendsSearchStringImmediately:YES];
			[self addSubview:_search];
			top -= 30;
		}
		NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, frame.size.width, top)];
		[scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
		[scroll setHasVerticalScroller:YES];
		[scroll setBorderType:NSBezelBorder];
		_outline = [[NSOutlineView alloc] initWithFrame:[[scroll contentView] bounds]];
		NSTableColumn* column = [[NSTableColumn alloc] initWithIdentifier:@"title"];
		[column setResizingMask:NSTableColumnAutoresizingMask];
		[column setWidth:frame.size.width - 20];
		[_outline addTableColumn:column];
		[_outline setOutlineTableColumn:column];
		[_outline setHeaderView:nil];
		[_outline setColumnAutoresizingStyle:NSTableViewUniformColumnAutoresizingStyle];
		[_outline setStyle:NSTableViewStyleFullWidth];
		[_outline setRowHeight:20];
		[_outline setIndentationPerLevel:14];
		[_outline setUsesAlternatingRowBackgroundColors:YES];
		[_outline setDataSource:self];
		[_outline setDelegate:self];
		[scroll setDocumentView:_outline];
		[self addSubview:scroll];
	}
	return self;
}


-(NSOutlineView*) outlineView { return _outline; }
-(NSSearchField*) searchField { return _search; }


-(void) reload
{
	_tree = _treeProvider ? _treeProvider() : @[];
	[self applyFilter];
}


-(void) applyFilter
{
	NSString* query = [_search stringValue] ?: @"";
	_shown = [query length] ? FilterTree(_tree, query) : _tree;
	[_outline reloadData];
	if ([query length]) {
		[_outline expandItem:nil expandChildren:YES];
	} else {
		// 見出しと登録したフォルダは開いておく (本は閉じておく)
		for (CatalogNode* node in _shown) {
			[_outline expandItem:node];
			for (CatalogNode* child in node.children) {
				if (child.kind == CatalogNodeGroup || (child.kind == CatalogNodeFolder && [child.children count] <= 30)) [_outline expandItem:child];
			}
		}
	}
}


-(void) searchChanged:(id)sender { [self applyFilter]; }
-(void) controlTextDidChange:(NSNotification*)note { [self applyFilter]; }


-(NSControlStateValue) stateForNode:(CatalogNode*)node
{
	if (!_isChecked) return NSControlStateValueOff;
	if ([node isLeaf]) return _isChecked(node) ? NSControlStateValueOn : NSControlStateValueOff;
	NSUInteger total = 0, checked = 0;
	for (CatalogNode* leaf in [node leaves]) { total++; if (_isChecked(leaf)) checked++; }
	if (checked == 0) return NSControlStateValueOff;
	return checked == total ? NSControlStateValueOn : NSControlStateValueMixed;
}


-(NSString*) displayTitleForNode:(CatalogNode*)node
{
	if ([node isLeaf] && [[_search stringValue] length] > 0) {
		NSString* path = [node path];
		if ([path length]) return [NSString stringWithFormat:@"%@ — %@", node.title, path];
	}
	if (![node isLeaf]) return [NSString stringWithFormat:@"%@ (%lu)", node.title, (unsigned long)[[node leaves] count]];
	return node.title;
}


-(void) refreshStates
{
	for (NSInteger row = 0; row < [_outline numberOfRows]; row++) {
		NSTableCellView* cell = [_outline viewAtColumn:0 row:row makeIfNecessary:NO];
		NSButton* box = [cell viewWithTag:1];
		CatalogNode* node = [_outline itemAtRow:row];
		if (box && node) [box setState:[self stateForNode:node]];
	}
}


-(void) toggle:(NSButton*)sender
{
	NSInteger row = [_outline rowForView:sender];
	CatalogNode* node = (row >= 0) ? [_outline itemAtRow:row] : nil;
	if (!node || !_setChecked) return;
	BOOL check = ([self stateForNode:node] != NSControlStateValueOn);
	_setChecked([node leaves], check);
	[self refreshStates];
}


#pragma mark NSOutlineViewDataSource
-(NSInteger) outlineView:(NSOutlineView*)outlineView numberOfChildrenOfItem:(id)item
{
	return item ? [[(CatalogNode*)item children] count] : [_shown count];
}

-(id) outlineView:(NSOutlineView*)outlineView child:(NSInteger)index ofItem:(id)item
{
	return item ? [[(CatalogNode*)item children] objectAtIndex:index] : [_shown objectAtIndex:index];
}

-(BOOL) outlineView:(NSOutlineView*)outlineView isItemExpandable:(id)item
{
	return ![(CatalogNode*)item isLeaf] && [[(CatalogNode*)item children] count] > 0;
}


#pragma mark NSOutlineViewDelegate
-(NSView*) outlineView:(NSOutlineView*)outlineView viewForTableColumn:(NSTableColumn*)tableColumn item:(id)item
{
	CatalogNode* node = item;
	NSTableCellView* cell = [outlineView makeViewWithIdentifier:@"CheckCell" owner:self];
	if (!cell) {
		cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 300, 20)];
		[cell setIdentifier:@"CheckCell"];
		NSButton* box = [NSButton checkboxWithTitle:@"" target:self action:@selector(toggle:)];
		[box setTag:1];
		[box setAllowsMixedState:YES];
		[box setFrame:NSMakeRect(2, 1, 296, 18)];
		[box setAutoresizingMask:NSViewWidthSizable];
		[[box cell] setLineBreakMode:NSLineBreakByTruncatingMiddle];
		[cell addSubview:box];
		NSTextField* text = [NSTextField labelWithString:@""];
		[text setTag:2];
		[text setFrame:NSMakeRect(2, 2, 296, 16)];
		[text setAutoresizingMask:NSViewWidthSizable];
		[[text cell] setLineBreakMode:NSLineBreakByTruncatingMiddle];
		[cell addSubview:text];
		[cell setTextField:text];
	}
	NSButton* box = [cell viewWithTag:1];
	NSTextField* text = [cell viewWithTag:2];
	NSString* title = [self displayTitleForNode:node];
	BOOL heading = (node.kind == CatalogNodeGroup);
	NSFont* font = heading ? [NSFont boldSystemFontOfSize:[NSFont systemFontSize]] : [NSFont systemFontOfSize:[NSFont systemFontSize]];
	[box setHidden:!_showsCheckboxes];
	[text setHidden:_showsCheckboxes];
	[box setTitle:title];
	[box setFont:font];
	[box setState:[self stateForNode:node]];
	[box setToolTip:node.detail ?: ([node isLeaf] ? [node path] : nil)];
	[text setStringValue:title];
	[text setFont:font];
	return cell;
}


-(void) outlineViewSelectionDidChange:(NSNotification*)notification
{
	if (_selectionChanged) {
		NSInteger row = [_outline selectedRow];
		_selectionChanged(row >= 0 ? [_outline itemAtRow:row] : nil);
	}
}

@end


#pragma mark - ExtraDictionaryPane (macOS・オンライン辞書)

@implementation ExtraDictionaryPane {
	CheckTreeView* _tree;
	NSMutableDictionary* _items;
}

-(instancetype) init
{
	self = [super init];
	if (self) {
		_items = [NSMutableDictionary dictionary];
		_view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kPaneWidth, kPaneHeight)];
		[_view setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
		[_view addSubview:MakeLabel(NSLocalizedString(@"Choose the macOS dictionaries and online dictionaries to use. They appear with your other dictionaries in the tabs, the dictionary list and dictionary sets.", @"Mac & Web pane description"),
									NSMakeRect(20, kPaneHeight - 52, kPaneWidth - 40, 36), 13, NO, NO)];
		_tree = [[CheckTreeView alloc] initWithFrame:NSMakeRect(20, 64, kPaneWidth - 40, kPaneHeight - 128) showsSearchField:YES];
		[_tree setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
		__weak ExtraDictionaryPane* weakSelf = self;
		_tree.treeProvider = ^NSArray*{ return [weakSelf candidateTree]; };
		_tree.isChecked = ^BOOL(CatalogNode* leaf) {
			id item = [weakSelf itemForLeaf:leaf];
			return item && [[DictionaryManager sharedDictionaryManager] isOptionalDictionarySelected:item];
		};
		_tree.setChecked = ^(NSArray* leaves, BOOL checked) {
			for (CatalogNode* leaf in leaves) {
				id item = [weakSelf itemForLeaf:leaf];
				if (item) [[DictionaryManager sharedDictionaryManager] setOptionalDictionary:item selected:checked];
			}
		};
		[_view addSubview:_tree];

		NSButton* open = MakeButton(NSLocalizedString(@"Open Dictionary App…", @"open Dictionary.app"), self, @selector(openDictionaryApp:), NSMakeRect(14, 18, 190, 32));
		[_view addSubview:open];
		NSTextField* note = MakeLabel(NSLocalizedString(@"To add macOS dictionaries, download them in the Dictionary app’s settings. Online dictionaries open the web page in Kotonoko.", @"Mac & Web pane note"),
									  NSMakeRect(214, 14, kPaneWidth - 234, 40), 11, NO, YES);
		[note setAutoresizingMask:NSViewWidthSizable];
		[_view addSubview:note];
		[_tree reload];
	}
	return self;
}


-(id) itemForLeaf:(CatalogNode*)leaf { return leaf.identifier ? _items[leaf.identifier] : nil; }


-(NSArray*) candidateTree
{
	DictionaryManager* dm = [DictionaryManager sharedDictionaryManager];
	[_items removeAllObjects];
	CatalogNode* system = [CatalogNode nodeWithTitle:NSLocalizedString(@"macOS Dictionaries", @"group of macOS dictionaries") kind:CatalogNodeGroup identifier:@"group:macos"];
	for (id item in [dm systemDictionaries]) {
		NSString* identifier = [item valueForKey:@"id"];
		if (!identifier) continue;
		_items[identifier] = item;
		[system addChild:[CatalogNode nodeWithTitle:[item valueForKey:@"title"] kind:CatalogNodeDictionary identifier:identifier]];
	}
	CatalogNode* web = [CatalogNode nodeWithTitle:NSLocalizedString(@"Online Dictionaries", @"group of online dictionaries") kind:CatalogNodeGroup identifier:@"group:web"];
	for (NetDictionary* item in [dm netDictionaries]) {
		NSString* identifier = [item valueForKey:@"id"];
		if (!identifier) continue;
		_items[identifier] = item;
		[web addChild:[CatalogNode nodeWithTitle:[item valueForKey:@"title"] kind:CatalogNodeDictionary identifier:identifier]];
	}
	NSMutableArray* tree = [NSMutableArray array];
	if ([system.children count]) [tree addObject:system];
	if ([web.children count]) [tree addObject:web];
	return tree;
}


-(void) openDictionaryApp:(id)sender
{
	NSURL* url = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:@"com.apple.Dictionary"];
	if (url) [[NSWorkspace sharedWorkspace] openApplicationAtURL:url configuration:[NSWorkspaceOpenConfiguration configuration] completionHandler:nil];
}

@end


#pragma mark - DictionarySetPane (辞書セット)

static NSString* const kManualHeader = @"manual";
static NSString* const kAutoHeader = @"auto";

@implementation DictionarySetPane {
	NSOutlineView* _setList;
	NSArray* _manualSets;		// 設定の ebookSet (NSMutableDictionary)
	NSArray* _autoSets;			// 自動のセットの定義 (隠したものも含む)
	id _selected;

	NSView* _manualEditor;
	NSTextField* _nameField;
	CheckTreeView* _memberTree;
	NSTextField* _countLabel;

	NSView* _autoViewer;
	NSTextField* _autoTitle;
	NSTextField* _autoRule;
	NSButton* _autoEnabled;
	NSTextView* _autoMembers;

	NSTextField* _emptyLabel;
	NSButton* _removeButton;
	NSButton* _sourceOption;
	NSButton* _folderOption;
	NSButton* _kindOption;
	BOOL _editing;
}

-(instancetype) init
{
	self = [super init];
	if (self) {
		_view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kPaneWidth, kPaneHeight)];
		[_view setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
		CGFloat listWidth = 250, bottom = 56;

		// 左: セットの一覧
		NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20, bottom + 26, listWidth, kPaneHeight - bottom - 26 - 20)];
		[scroll setAutoresizingMask:NSViewHeightSizable];
		[scroll setHasVerticalScroller:YES];
		[scroll setBorderType:NSBezelBorder];
		_setList = [[NSOutlineView alloc] initWithFrame:[[scroll contentView] bounds]];
		NSTableColumn* column = [[NSTableColumn alloc] initWithIdentifier:@"set"];
		[column setWidth:listWidth - 20];
		[column setResizingMask:NSTableColumnAutoresizingMask];
		[_setList addTableColumn:column];
		[_setList setOutlineTableColumn:column];
		[_setList setHeaderView:nil];
		[_setList setStyle:NSTableViewStyleFullWidth];
		[_setList setSelectionHighlightStyle:NSTableViewSelectionHighlightStyleRegular];
		[_setList setIndentationPerLevel:4];
		[_setList setRowHeight:22];
		[_setList setFloatsGroupRows:NO];
		[_setList setDataSource:self];
		[_setList setDelegate:self];
		[scroll setDocumentView:_setList];
		[_view addSubview:scroll];

		NSButton* add = MakeSmallButton(@"", self, @selector(addSet:), NSMakeRect(20, bottom, 28, 24));
		[add setImage:[NSImage imageNamed:NSImageNameAddTemplate]];
		[add setToolTip:NSLocalizedString(@"New Set", @"new dictionary set")];
		_removeButton = MakeSmallButton(@"", self, @selector(removeSet:), NSMakeRect(47, bottom, 28, 24));
		[_removeButton setImage:[NSImage imageNamed:NSImageNameRemoveTemplate]];
		[_removeButton setToolTip:NSLocalizedString(@"Delete Set", @"delete dictionary set")];
		NSButton* duplicate = MakeSmallButton(NSLocalizedString(@"Duplicate", @"duplicate dictionary set"), self, @selector(duplicateSet:), NSMakeRect(74, bottom, listWidth - 54, 24));
		for (NSButton* b in @[add, _removeButton, duplicate]) { [b setAutoresizingMask:NSViewMaxYMargin]; [_view addSubview:b]; }

		// 右: 選んだセットの中身
		NSRect detail = NSMakeRect(20 + listWidth + 20, bottom, kPaneWidth - listWidth - 60, kPaneHeight - bottom - 20);
		[self buildManualEditor:detail];
		[self buildAutoViewer:detail];
		_emptyLabel = MakeLabel(NSLocalizedString(@"Select a set on the left, or press + to make one.", @"no set selected"),
								NSMakeRect(detail.origin.x, NSMidY(detail), detail.size.width, 20), 13, NO, YES);
		[_emptyLabel setAlignment:NSTextAlignmentCenter];
		[_emptyLabel setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin | NSViewMaxYMargin];
		[_view addSubview:_emptyLabel];

		// 下: 自動で作るセットの種類
		NSTextField* autoLabel = MakeLabel(NSLocalizedString(@"Make sets automatically:", @"automatic set options"), NSMakeRect(20, 18, 170, 18), 13, NO, NO);
		[_view addSubview:autoLabel];
		_sourceOption = [NSButton checkboxWithTitle:NSLocalizedString(@"All, macOS, Online", @"automatic sets of sources") target:self action:@selector(changeAutoOption:)];
		_folderOption = [NSButton checkboxWithTitle:NSLocalizedString(@"By Folder", @"automatic sets by folder") target:self action:@selector(changeAutoOption:)];
		_kindOption = [NSButton checkboxWithTitle:NSLocalizedString(@"By Kind (from titles)", @"automatic sets by kind option") target:self action:@selector(changeAutoOption:)];
		CGFloat x = 190;
		for (NSButton* b in @[_sourceOption, _folderOption, _kindOption]) {
			[b sizeToFit];
			[b setFrameOrigin:NSMakePoint(x, 17)];
			x += [b frame].size.width + 16;
			[_view addSubview:b];
		}

		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(bindersDidChange:) name:DictionaryBindersDidChangeNotification object:nil];
		[self reload];
	}
	return self;
}


-(void) dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }


-(void) buildManualEditor:(NSRect)frame
{
	_manualEditor = [[NSView alloc] initWithFrame:frame];
	[_manualEditor setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
	CGFloat w = frame.size.width, h = frame.size.height;
	[_manualEditor addSubview:MakeLabel(NSLocalizedString(@"Name:", @"set name label"), NSMakeRect(0, h - 22, 60, 18), 13, NO, NO)];
	_nameField = [[NSTextField alloc] initWithFrame:NSMakeRect(60, h - 24, w - 60, 22)];
	[_nameField setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
	[_nameField setDelegate:self];
	[_manualEditor addSubview:_nameField];
	NSTextField* hint = MakeLabel(NSLocalizedString(@"Check the dictionaries to search together. Checking a folder checks everything in it.", @"set editor hint"),
								  NSMakeRect(0, h - 64, w, 32), 11, NO, YES);
	[hint setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin];
	[_manualEditor addSubview:hint];
	_memberTree = [[CheckTreeView alloc] initWithFrame:NSMakeRect(0, 22, w, h - 92) showsSearchField:YES];
	[_memberTree setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
	__weak DictionarySetPane* weakSelf = self;
	_memberTree.treeProvider = ^NSArray*{ return [[DictionaryCatalog sharedCatalog] dictionaryTree]; };
	_memberTree.isChecked = ^BOOL(CatalogNode* leaf) { return [[weakSelf selectedMembers] containsObject:leaf.identifier]; };
	_memberTree.setChecked = ^(NSArray* leaves, BOOL checked) { [weakSelf setLeaves:leaves checked:checked]; };
	[_manualEditor addSubview:_memberTree];
	_countLabel = MakeLabel(@"", NSMakeRect(0, 0, w, 16), 11, NO, YES);
	[_countLabel setAutoresizingMask:NSViewWidthSizable];
	[_manualEditor addSubview:_countLabel];
	[_view addSubview:_manualEditor];
}


-(void) buildAutoViewer:(NSRect)frame
{
	_autoViewer = [[NSView alloc] initWithFrame:frame];
	[_autoViewer setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
	CGFloat w = frame.size.width, h = frame.size.height;
	_autoTitle = MakeLabel(@"", NSMakeRect(0, h - 22, w, 20), 15, YES, NO);
	_autoRule = MakeLabel(@"", NSMakeRect(0, h - 62, w, 36), 12, NO, YES);
	_autoEnabled = [NSButton checkboxWithTitle:NSLocalizedString(@"Use this set (show it in the dictionary list)", @"use automatic set") target:self action:@selector(toggleAutoSet:)];
	[_autoEnabled setFrame:NSMakeRect(0, h - 90, w, 20)];
	for (NSView* v in @[_autoTitle, _autoRule, _autoEnabled]) { [v setAutoresizingMask:NSViewWidthSizable | NSViewMinYMargin]; [_autoViewer addSubview:v]; }
	NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 40, w, h - 140)];
	[scroll setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
	[scroll setHasVerticalScroller:YES];
	[scroll setBorderType:NSBezelBorder];
	_autoMembers = [[NSTextView alloc] initWithFrame:[[scroll contentView] bounds]];
	[_autoMembers setEditable:NO];
	[_autoMembers setAutoresizingMask:NSViewWidthSizable];
	[_autoMembers setTextContainerInset:NSMakeSize(4, 4)];
	[scroll setDocumentView:_autoMembers];
	[_autoViewer addSubview:scroll];
	NSButton* copy = MakeButton(NSLocalizedString(@"Duplicate to Edit", @"duplicate automatic set"), self, @selector(duplicateSet:), NSMakeRect(w - 186, 2, 190, 32));
	[copy setAutoresizingMask:NSViewMinXMargin | NSViewMaxYMargin];
	[_autoViewer addSubview:copy];
	[_view addSubview:_autoViewer];
}


#pragma mark Data
-(void) reload
{
	id previous = _selected;
	_manualSets = [[PreferenceModal prefForKey:kEBookSet] copy] ?: @[];
	_autoSets = [[DictionaryCatalog sharedCatalog] automaticSetDefinitions];
	[_sourceOption setState:[[PreferenceModal prefForKey:kAutoSetSources] boolValue]];
	[_folderOption setState:[[PreferenceModal prefForKey:kAutoSetFolders] boolValue]];
	[_kindOption setState:[[PreferenceModal prefForKey:kAutoSetKinds] boolValue]];
	[_setList reloadData];
	[_setList expandItem:nil expandChildren:YES];
	id match = nil;
	if ([previous isKindOfClass:[NSMutableDictionary class]] && [_manualSets indexOfObjectIdenticalTo:previous] != NSNotFound) match = previous;
	else if ([previous isKindOfClass:[NSDictionary class]]) {
		for (NSDictionary* d in _autoSets) if ([d[@"key"] isEqualToString:previous[@"key"]]) match = d;
	}
	// 何も選んでいなければ先頭のセットを見せる
	if (!match) match = [_manualSets firstObject] ?: [_autoSets firstObject];
	[self selectSet:match];
}


-(void) bindersDidChange:(NSNotification*)note
{
	if (_editing) return;
	// 自動のセットの中身 (辞書が増えた・消えた) を反映する
	NSArray* autoSets = [[DictionaryCatalog sharedCatalog] automaticSetDefinitions];
	if (![autoSets isEqualToArray:_autoSets]) [self reload];
}


-(void) selectSet:(id)set
{
	_selected = set;
	NSInteger row = set ? [_setList rowForItem:set] : -1;
	_editing = YES;
	if (row >= 0) [_setList selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
	else [_setList deselectAll:nil];
	_editing = NO;
	[self showSelected];
}


-(BOOL) isManual:(id)set { return set && [_manualSets indexOfObjectIdenticalTo:set] != NSNotFound; }


-(NSArray*) selectedMembers
{
	id members = [_selected objectForKey:([self isManual:_selected] ? kEBookSetList : @"dictionaries")];
	return [members isKindOfClass:[NSArray class]] ? members : @[];
}


-(void) showSelected
{
	BOOL manual = [self isManual:_selected];
	BOOL automatic = _selected && !manual;
	[_manualEditor setHidden:!manual];
	[_autoViewer setHidden:!automatic];
	[_emptyLabel setHidden:(manual || automatic)];
	[_removeButton setEnabled:manual];
	if (manual) {
		[_nameField setStringValue:[_selected objectForKey:@"title"] ?: @""];
		[_memberTree reload];
		[self updateCount];
	} else if (automatic) {
		NSDictionary* definition = _selected;
		NSMutableDictionary* params = [PreferenceModal dictioanryPreferenceForId:definition[@"key"]];
		[_autoTitle setStringValue:definition[@"title"]];
		[_autoRule setStringValue:definition[@"rule"] ?: @""];
		[_autoEnabled setState:![[params objectForKey:@"hidden"] boolValue]];
		NSMutableArray* names = [NSMutableArray array];
		DictionaryCatalog* catalog = [DictionaryCatalog sharedCatalog];
		for (NSString* identifier in definition[@"dictionaries"]) [names addObject:[catalog displayNameForIdentifier:identifier]];
		NSString* header = ([names count] == 1) ? NSLocalizedString(@"1 dictionary:", @"one dictionary in set")
			: [NSString stringWithFormat:NSLocalizedString(@"%lu dictionaries:", @"number of dictionaries in set"), (unsigned long)[names count]];
		NSDictionary* attributes = @{NSForegroundColorAttributeName: [NSColor labelColor], NSFontAttributeName: [NSFont systemFontOfSize:12]};
		[[_autoMembers textStorage] setAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@\n%@", header, [names componentsJoinedByString:@"\n"]] attributes:attributes]];
	}
}


-(void) updateCount
{
	NSUInteger count = [[self selectedMembers] count];
	[_countLabel setStringValue:(count == 1) ? NSLocalizedString(@"1 dictionary in this set", @"one dictionary in set")
		: [NSString stringWithFormat:NSLocalizedString(@"%lu dictionaries in this set", @"count of dictionaries in set"), (unsigned long)count]];
}


#pragma mark Editing
-(void) savePreferences { [[PreferenceModal sharedPreference] savePreferencesToDefaults]; }


-(void) setLeaves:(NSArray<CatalogNode*>*)leaves checked:(BOOL)checked
{
	if (![self isManual:_selected]) return;
	NSMutableDictionary* set = _selected;
	NSMutableArray* members = [NSMutableArray arrayWithArray:[self selectedMembers]];
	for (CatalogNode* leaf in leaves) {
		if (!leaf.identifier) continue;
		if (checked && ![members containsObject:leaf.identifier]) [members addObject:leaf.identifier];
		if (!checked) [members removeObject:leaf.identifier];
	}
	_editing = YES;
	[set willChangeValueForKey:kEBookSetList];
	[set setObject:members forKey:kEBookSetList];
	[set didChangeValueForKey:kEBookSetList];
	_editing = NO;
	[self savePreferences];
	[self updateCount];
}


-(void) controlTextDidEndEditing:(NSNotification*)note
{
	if ([note object] != _nameField || ![self isManual:_selected]) return;
	NSString* title = [[_nameField stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	if ([title length] == 0) { [_nameField setStringValue:[_selected objectForKey:@"title"] ?: @""]; return; }
	NSMutableDictionary* set = _selected;
	_editing = YES;
	[set willChangeValueForKey:@"title"];
	[set setObject:title forKey:@"title"];
	[set didChangeValueForKey:@"title"];
	_editing = NO;
	[self savePreferences];
	[_setList reloadItem:set];
	[[NSNotificationCenter defaultCenter] postNotificationName:DictionaryBindersDidChangeNotification object:nil];
}


-(void) storeManualSets:(NSArray*)sets select:(id)select
{
	_editing = YES;
	[[PreferenceModal sharedPreference] setValue:sets forKey:kEBookSet];
	_editing = NO;
	[self savePreferences];
	_selected = select;
	[self reload];
}


-(NSMutableDictionary*) newSetWithTitle:(NSString*)title members:(NSArray*)members
{
	return [NSMutableDictionary dictionaryWithDictionary:@{@"title": title, kEBookSetList: [NSMutableArray arrayWithArray:members ?: @[]],
														   @"quickTag": @YES, @"setId": [[NSUUID UUID] UUIDString]}];
}


-(void) addSet:(id)sender
{
	NSMutableDictionary* set = [self newSetWithTitle:NSLocalizedString(@"New Set", @"new dictionary set") members:@[]];
	[self storeManualSets:[_manualSets arrayByAddingObject:set] select:set];
	[[_view window] makeFirstResponder:_nameField];
	[_nameField selectText:nil];
}


-(void) removeSet:(id)sender
{
	if (![self isManual:_selected]) return;
	NSMutableArray* sets = [_manualSets mutableCopy];
	[sets removeObjectIdenticalTo:_selected];
	[self storeManualSets:sets select:nil];
}


-(void) duplicateSet:(id)sender
{
	if (!_selected) return;
	NSString* title = [NSString stringWithFormat:NSLocalizedString(@"%@ copy", @"copy of dictionary set"), [_selected objectForKey:@"title"] ?: @""];
	NSMutableDictionary* set = [self newSetWithTitle:title members:[self selectedMembers]];
	[self storeManualSets:[_manualSets arrayByAddingObject:set] select:set];
}


-(void) toggleAutoSet:(NSButton*)sender
{
	NSDictionary* definition = [self isManual:_selected] ? nil : _selected;
	if (!definition) {
		// 一覧の行のチェック
		NSInteger row = [_setList rowForView:sender];
		definition = (row >= 0) ? [_setList itemAtRow:row] : nil;
	}
	if (![definition isKindOfClass:[NSDictionary class]] || !definition[@"key"]) return;
	NSMutableDictionary* params = [PreferenceModal dictioanryPreferenceForId:definition[@"key"]];
	[params setObject:@([sender state] != NSControlStateValueOn) forKey:@"hidden"];
	[self savePreferences];
	_editing = YES;
	[[DictionaryBinderManager sharedDictionaryBinderManager] rebuildBinders];
	_editing = NO;
	[_setList reloadData];
	[_setList expandItem:nil expandChildren:YES];
	[self selectSet:_selected];
}


-(void) changeAutoOption:(NSButton*)sender
{
	NSString* key = (sender == _sourceOption) ? kAutoSetSources : (sender == _folderOption) ? kAutoSetFolders : kAutoSetKinds;
	[PreferenceModal setPref:@([sender state] == NSControlStateValueOn) forKey:key];
	_editing = YES;
	[[DictionaryBinderManager sharedDictionaryBinderManager] rebuildBinders];
	_editing = NO;
	[self reload];
}


#pragma mark NSOutlineView (セットの一覧)
-(NSInteger) outlineView:(NSOutlineView*)outlineView numberOfChildrenOfItem:(id)item
{
	if (!item) return ([_autoSets count] ? 2 : 1);
	if (item == kManualHeader) return [_manualSets count];
	if (item == kAutoHeader) return [_autoSets count];
	return 0;
}

-(id) outlineView:(NSOutlineView*)outlineView child:(NSInteger)index ofItem:(id)item
{
	if (!item) return index == 0 ? kManualHeader : kAutoHeader;
	if (item == kManualHeader) return _manualSets[index];
	return _autoSets[index];
}

-(BOOL) outlineView:(NSOutlineView*)outlineView isItemExpandable:(id)item { return item == kManualHeader || item == kAutoHeader; }
-(BOOL) outlineView:(NSOutlineView*)outlineView isGroupItem:(id)item { return item == kManualHeader || item == kAutoHeader; }
-(BOOL) outlineView:(NSOutlineView*)outlineView shouldSelectItem:(id)item { return item != kManualHeader && item != kAutoHeader; }

-(NSView*) outlineView:(NSOutlineView*)outlineView viewForTableColumn:(NSTableColumn*)tableColumn item:(id)item
{
	if (item == kManualHeader || item == kAutoHeader) {
		NSTableCellView* cell = [outlineView makeViewWithIdentifier:@"Header" owner:self];
		if (!cell) {
			cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 200, 20)];
			[cell setIdentifier:@"Header"];
			NSTextField* text = [NSTextField labelWithString:@""];
			[text setFrame:NSMakeRect(2, 2, 196, 16)];
			[text setAutoresizingMask:NSViewWidthSizable];
			[text setFont:[NSFont boldSystemFontOfSize:11]];
			[text setTextColor:[NSColor secondaryLabelColor]];
			[cell addSubview:text];
			[cell setTextField:text];
		}
		[[cell textField] setStringValue:(item == kManualHeader) ? NSLocalizedString(@"My Sets", @"manual dictionary sets")
																   : NSLocalizedString(@"Automatic Sets", @"automatic dictionary sets")];
		return cell;
	}
	NSTableCellView* cell = [outlineView makeViewWithIdentifier:@"Set" owner:self];
	if (!cell) {
		cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 200, 20)];
		[cell setIdentifier:@"Set"];
		NSButton* box = [NSButton checkboxWithTitle:@"" target:self action:@selector(toggleAutoSet:)];
		[box setTag:1];
		[box setFrame:NSMakeRect(2, 1, 18, 18)];
		[box setToolTip:NSLocalizedString(@"Use this set", @"use automatic set short")];
		[cell addSubview:box];
		NSTextField* text = [NSTextField labelWithString:@""];
		[text setFrame:NSMakeRect(22, 2, 176, 16)];
		[text setAutoresizingMask:NSViewWidthSizable];
		[[text cell] setLineBreakMode:NSLineBreakByTruncatingTail];
		[cell addSubview:text];
		[cell setTextField:text];
	}
	BOOL manual = [self isManual:item];
	NSButton* box = [cell viewWithTag:1];
	[box setHidden:manual];
	NSTextField* text = [cell textField];
	NSRect frame = [text frame];
	frame.origin.x = manual ? 4 : 22;
	frame.size.width = [cell bounds].size.width - frame.origin.x - 2;
	[text setFrame:frame];
	NSArray* members = [item objectForKey:(manual ? kEBookSetList : @"dictionaries")];
	[text setStringValue:[NSString stringWithFormat:@"%@ (%lu)", [item objectForKey:@"title"] ?: @"", (unsigned long)[members count]]];
	if (!manual) {
		BOOL hidden = [[[PreferenceModal dictioanryPreferenceForId:item[@"key"]] objectForKey:@"hidden"] boolValue];
		[box setState:hidden ? NSControlStateValueOff : NSControlStateValueOn];
		[text setTextColor:hidden ? [NSColor secondaryLabelColor] : [NSColor labelColor]];
		[text setToolTip:item[@"rule"]];
	} else {
		[text setTextColor:[NSColor labelColor]];
		[text setToolTip:nil];
	}
	return cell;
}


-(void) outlineViewSelectionDidChange:(NSNotification*)notification
{
	if (_editing) return;
	NSInteger row = [_setList selectedRow];
	_selected = (row >= 0) ? [_setList itemAtRow:row] : nil;
	[self showSelected];
}

@end


#pragma mark - QuickTabPane (タブ)

static NSPasteboardType const kQuickTabRowType = @"jp.afternooncafe.kotonoko.quicktab-row";

@implementation QuickTabPane {
	CheckTreeView* _tree;
	NSTableView* _table;
	NSArray<DictionaryBinder*>* _tabs;
	NSButton* _removeButton;
	NSTextField* _countLabel;
	BOOL _updating;
}

-(instancetype) init
{
	self = [super init];
	if (self) {
		_view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, kPaneWidth, kPaneHeight)];
		[_view setAutoresizingMask:NSViewWidthSizable | NSViewHeightSizable];
		CGFloat half = (kPaneWidth - 60) / 2, top = kPaneHeight - 20;

		// 左: 選べるもの全部 (辞書セット, フォルダの階層, macOS, オンライン)
		[_view addSubview:MakeLabel(NSLocalizedString(@"Dictionaries and sets", @"left column of tab pane"), NSMakeRect(20, top - 18, half, 18), 13, YES, NO)];
		_tree = [[CheckTreeView alloc] initWithFrame:NSMakeRect(20, 64, half, top - 26 - 64) showsSearchField:YES];
		[_tree setAutoresizingMask:NSViewHeightSizable | NSViewWidthSizable];
		_tree.treeProvider = ^NSArray*{ return [[DictionaryCatalog sharedCatalog] binderTree]; };
		_tree.isChecked = ^BOOL(CatalogNode* leaf) {
			return [[[DictionaryBinderManager sharedDictionaryBinderManager] binderForPrefId:leaf.identifier] quickTag];
		};
		__weak QuickTabPane* weakSelf = self;
		_tree.setChecked = ^(NSArray* leaves, BOOL checked) { [weakSelf setLeaves:leaves onTabs:checked]; };
		[_view addSubview:_tree];

		// 右: タブの並び
		CGFloat right = 40 + half;
		NSTextField* orderLabel = MakeLabel(NSLocalizedString(@"Tabs (drag to reorder)", @"right column of tab pane"), NSMakeRect(right, top - 18, half, 18), 13, YES, NO);
		[orderLabel setAutoresizingMask:NSViewMinXMargin];
		[_view addSubview:orderLabel];
		NSScrollView* scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(right, 64 + 28, half, top - 26 - 64 - 28)];
		[scroll setAutoresizingMask:NSViewHeightSizable | NSViewMinXMargin];
		[scroll setHasVerticalScroller:YES];
		[scroll setBorderType:NSBezelBorder];
		_table = [[NSTableView alloc] initWithFrame:[[scroll contentView] bounds]];
		NSTableColumn* name = [[NSTableColumn alloc] initWithIdentifier:@"name"];
		[[name headerCell] setStringValue:NSLocalizedString(@"Name on Tab", @"tab name column")];
		[name setWidth:half - 100];
		[name setResizingMask:NSTableColumnAutoresizingMask];
		NSTableColumn* key = [[NSTableColumn alloc] initWithIdentifier:@"key"];
		[[key headerCell] setStringValue:NSLocalizedString(@"Shortcut", @"shortcut column")];
		[key setWidth:76];
		[_table addTableColumn:name];
		[_table addTableColumn:key];
		[_table setStyle:NSTableViewStyleFullWidth];
		[_table setUsesAlternatingRowBackgroundColors:YES];
		[_table setAllowsMultipleSelection:YES];
		[_table setRowHeight:22];
		[_table setDataSource:self];
		[_table setDelegate:self];
		[_table registerForDraggedTypes:@[kQuickTabRowType]];
		[_table setDraggingSourceOperationMask:NSDragOperationMove forLocal:YES];
		[scroll setDocumentView:_table];
		[_view addSubview:scroll];

		_removeButton = MakeSmallButton(NSLocalizedString(@"Remove from Tabs", @"remove from tabs"), self, @selector(removeTabs:), NSMakeRect(right, 64, 150, 24));
		[_removeButton setAutoresizingMask:NSViewMinXMargin];
		[_view addSubview:_removeButton];
		_countLabel = MakeLabel(@"", NSMakeRect(right + 160, 68, half - 160, 16), 11, NO, YES);
		[_countLabel setAutoresizingMask:NSViewMinXMargin];
		[_view addSubview:_countLabel];

		NSTextField* note = MakeLabel(NSLocalizedString(@"Tabs that do not fit in the window go into the » menu at the right end of the tab bar. The book button at the left end lists every dictionary and set.", @"tab pane note"),
									  NSMakeRect(20, 14, kPaneWidth - 40, 36), 11, NO, YES);
		[note setAutoresizingMask:NSViewWidthSizable];
		[_view addSubview:note];

		[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(bindersDidChange:) name:DictionaryBindersDidChangeNotification object:nil];
		[self reload];
	}
	return self;
}


-(void) dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }


-(void) reload
{
	[_tree reload];
	[self reloadTabs];
}


-(void) reloadTabs
{
	_tabs = [[DictionaryBinderManager sharedDictionaryBinderManager] quickTabBinders];
	[_table reloadData];
	[_countLabel setStringValue:([_tabs count] == 1) ? NSLocalizedString(@"1 tab", @"one tab")
		: [NSString stringWithFormat:NSLocalizedString(@"%lu tabs", @"number of tabs"), (unsigned long)[_tabs count]]];
}


-(void) bindersDidChange:(NSNotification*)note
{
	if (_updating) return;
	_updating = YES;
	dispatch_async(dispatch_get_main_queue(), ^{
		self->_updating = NO;
		[self reload];
	});
}


-(void) setLeaves:(NSArray<CatalogNode*>*)leaves onTabs:(BOOL)onTabs
{
	DictionaryBinderManager* bm = [DictionaryBinderManager sharedDictionaryBinderManager];
	NSMutableArray* order = [NSMutableArray arrayWithArray:[bm quickTabBinders]];
	_updating = YES;
	for (CatalogNode* leaf in leaves) {
		DictionaryBinder* binder = [bm binderForPrefId:leaf.identifier];
		if (!binder || [binder quickTag] == onTabs) continue;
		[binder setQuickTag:onTabs];
		if (onTabs) [order addObject:binder]; else [order removeObject:binder];
	}
	[bm setQuickTabOrder:order];	// 加えたものは末尾に
	_updating = NO;
	[self reloadTabs];
}


-(void) removeTabs:(id)sender
{
	NSIndexSet* rows = [_table selectedRowIndexes];
	if ([rows count] == 0) return;
	NSMutableArray* leaves = [NSMutableArray array];
	[rows enumerateIndexesUsingBlock:^(NSUInteger row, BOOL* stop) {
		[leaves addObject:[CatalogNode nodeWithTitle:@"" kind:CatalogNodeDictionary identifier:[self->_tabs[row] prefId]]];
	}];
	[self setLeaves:leaves onTabs:NO];
	[_tree refreshStates];
}


#pragma mark Editing
-(void) renameTab:(NSTextField*)sender
{
	NSInteger row = [_table rowForView:sender];
	if (row < 0 || row >= (NSInteger)[_tabs count]) return;
	DictionaryBinder* binder = _tabs[row];
	NSString* name = [[sender stringValue] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	if ([binder isKindOfClass:[SingleBinder class]]) {
		// 空にしたら元の書名に戻す
		id item = [(SingleBinder*)binder dictionaryItem];
		if ([name length] == 0) name = [item valueForKey:@"title"] ?: [binder title];
	} else if ([name length] == 0) {
		[sender setStringValue:[binder tagName] ?: @""];
		return;
	}
	if ([[binder prefId] hasPrefix:kAutoSetPrefix]) {
		[[PreferenceModal dictioanryPreferenceForId:[binder prefId]] setObject:@YES forKey:@"renamed"];
	}
	[binder setTagName:name];
	[[PreferenceModal sharedPreference] savePreferencesToDefaults];
	[sender setStringValue:[binder tagName] ?: @""];
	[_tree reload];
	[[NSNotificationCenter defaultCenter] postNotificationName:DictionaryBindersDidChangeNotification object:nil];
}


-(void) changeShortcut:(NSPopUpButton*)sender
{
	NSInteger row = [_table rowForView:sender];
	if (row < 0 || row >= (NSInteger)[_tabs count]) return;
	NSInteger tag = [[sender selectedItem] tag];
	[_tabs[row] setKeyEquivalent:(tag < 0 ? @"" : [NSString stringWithFormat:@"%ld", (long)tag])];
	[[PreferenceModal sharedPreference] savePreferencesToDefaults];
	[_table reloadData];	// 同じショートカットは前の辞書から外れる
}


#pragma mark NSTableView
-(NSInteger) numberOfRowsInTableView:(NSTableView*)tableView { return [_tabs count]; }

-(NSView*) tableView:(NSTableView*)tableView viewForTableColumn:(NSTableColumn*)tableColumn row:(NSInteger)row
{
	DictionaryBinder* binder = _tabs[row];
	if ([[tableColumn identifier] isEqualToString:@"name"]) {
		NSTableCellView* cell = [tableView makeViewWithIdentifier:@"Name" owner:self];
		if (!cell) {
			cell = [[NSTableCellView alloc] initWithFrame:NSMakeRect(0, 0, 200, 22)];
			[cell setIdentifier:@"Name"];
			NSTextField* text = [NSTextField textFieldWithString:@""];
			[text setBordered:NO];
			[text setDrawsBackground:NO];
			[text setEditable:YES];
			[text setFrame:NSMakeRect(2, 2, 196, 18)];
			[text setAutoresizingMask:NSViewWidthSizable];
			[[text cell] setLineBreakMode:NSLineBreakByTruncatingMiddle];
			[text setTarget:self];
			[text setAction:@selector(renameTab:)];
			[cell addSubview:text];
			[cell setTextField:text];
		}
		[[cell textField] setStringValue:[binder tagName] ?: @""];
		NSString* kind = [binder isKindOfClass:[MultiBinder class]] ? NSLocalizedString(@"Dictionary set", @"tooltip: this tab is a set") : nil;
		[[cell textField] setToolTip:kind];
		return cell;
	}
	NSPopUpButton* popup = [tableView makeViewWithIdentifier:@"Key" owner:self];
	if (!popup) {
		popup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 76, 22) pullsDown:NO];
		[popup setIdentifier:@"Key"];
		[popup setControlSize:NSControlSizeSmall];
		[popup setFont:[NSFont systemFontOfSize:[NSFont smallSystemFontSize]]];
		[popup setBordered:NO];
		[popup addItemWithTitle:NSLocalizedString(@"None", @"no shortcut")];
		[[popup lastItem] setTag:-1];
		for (NSInteger i = 1; i <= 10; i++) {
			NSInteger digit = i % 10;
			[popup addItemWithTitle:[NSString stringWithFormat:@"⌘%ld", (long)digit]];
			[[popup lastItem] setTag:digit];
		}
		[popup setTarget:self];
		[popup setAction:@selector(changeShortcut:)];
	}
	NSString* key = [binder keyEquivalent];
	[popup selectItemWithTag:([key length] ? [key integerValue] : -1)];
	return popup;
}


-(void) tableViewSelectionDidChange:(NSNotification*)notification
{
	[_removeButton setEnabled:[[_table selectedRowIndexes] count] > 0];
}


-(id<NSPasteboardWriting>) tableView:(NSTableView*)tableView pasteboardWriterForRow:(NSInteger)row
{
	NSPasteboardItem* item = [[NSPasteboardItem alloc] init];
	[item setString:[NSString stringWithFormat:@"%ld", (long)row] forType:kQuickTabRowType];
	return item;
}


-(NSDragOperation) tableView:(NSTableView*)tableView validateDrop:(id<NSDraggingInfo>)info proposedRow:(NSInteger)row proposedDropOperation:(NSTableViewDropOperation)dropOperation
{
	if ([info draggingSource] != tableView) return NSDragOperationNone;
	[tableView setDropRow:row dropOperation:NSTableViewDropAbove];
	return NSDragOperationMove;
}


-(BOOL) tableView:(NSTableView*)tableView acceptDrop:(id<NSDraggingInfo>)info row:(NSInteger)row dropOperation:(NSTableViewDropOperation)dropOperation
{
	NSMutableIndexSet* rows = [NSMutableIndexSet indexSet];
	for (NSPasteboardItem* item in [[info draggingPasteboard] pasteboardItems]) {
		NSString* value = [item stringForType:kQuickTabRowType];
		if (value) [rows addIndex:(NSUInteger)[value integerValue]];
	}
	if ([rows count] == 0) return NO;
	NSMutableArray* order = [_tabs mutableCopy];
	NSArray* moving = [order objectsAtIndexes:rows];
	NSUInteger before = [rows countOfIndexesInRange:NSMakeRange(0, (NSUInteger)row)];
	[order removeObjectsAtIndexes:rows];
	NSUInteger insertAt = MIN((NSUInteger)row - before, [order count]);
	[order insertObjects:moving atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(insertAt, [moving count])]];
	_updating = YES;
	[[DictionaryBinderManager sharedDictionaryBinderManager] setQuickTabOrder:order];
	_updating = NO;
	[self reloadTabs];
	[_table selectRowIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(insertAt, [moving count])] byExtendingSelection:NO];
	return YES;
}

@end
