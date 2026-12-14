//	DictionaryCatalog.m
//	kotonoko
//

#import "DictionaryCatalog.h"
#import "DictionaryManager.h"
#import "DictionaryListItem.h"
#import "DictionaryBinder.h"
#import "DictionaryBinderManager.h"
#import "NetDictionary.h"
#import "PreferenceModal.h"
#import "PreferenceDefines.h"

@implementation CatalogNode

+(instancetype) nodeWithTitle:(NSString*)title kind:(CatalogNodeKind)kind identifier:(NSString*)identifier
{
	CatalogNode* node = [[CatalogNode alloc] init];
	node.title = title ?: @"";
	node.kind = kind;
	node.identifier = identifier;
	node.children = [NSMutableArray array];
	return node;
}

-(BOOL) isLeaf { return _kind == CatalogNodeDictionary || _kind == CatalogNodeSet; }

-(void) addChild:(CatalogNode*)child
{
	child.parent = self;
	[_children addObject:child];
}

-(NSArray<CatalogNode*>*) leaves
{
	if ([self isLeaf]) return @[self];
	NSMutableArray* result = [NSMutableArray array];
	for (CatalogNode* child in _children) [result addObjectsFromArray:[child leaves]];
	return result;
}

-(NSArray<NSString*>*) leafIdentifiers
{
	NSMutableArray* result = [NSMutableArray array];
	for (CatalogNode* leaf in [self leaves]) if (leaf.identifier) [result addObject:leaf.identifier];
	return result;
}

-(NSString*) path
{
	NSMutableArray* names = [NSMutableArray array];
	for (CatalogNode* node = _parent; node; node = node.parent) [names insertObject:node.title atIndex:0];
	return [names componentsJoinedByString:@" › "];
}

-(NSString*) description { return [NSString stringWithFormat:@"<%@ %@ (%lu)>", _title, _identifier, (unsigned long)[_children count]]; }
@end


#pragma mark -

@implementation DictionaryCatalog

+(instancetype) sharedCatalog
{
	static DictionaryCatalog* shared = nil;
	if (!shared) shared = [[DictionaryCatalog alloc] init];
	return shared;
}


#pragma mark Names
-(NSString*) displayNameForIdentifier:(NSString*)identifier
{
	DictionaryBinder* binder = [[DictionaryBinderManager sharedDictionaryBinderManager] binderForPrefId:identifier];
	NSString* name = [binder tagName];
	if ([name length]) return name;
	id item = [[DictionaryManager sharedDictionaryManager] dictionaryForIdentity:identifier];
	name = [item valueForKey:@"tagName"] ?: [item valueForKey:@"title"];
	return [name length] ? name : identifier;
}


static NSString* ItemTitle(id item)
{
	NSString* title = [item valueForKey:@"title"];
	return [title isKindOfClass:[NSString class]] ? title : @"";
}


#pragma mark Dictionary Tree
//-- dictionaryTree
// 登録したフォルダの階層を辞書の一覧と合わせてたどる. 一覧に無い辞書 (読み込めなかったもの) は出さない
-(NSArray<CatalogNode*>*) dictionaryTree
{
	DictionaryManager* dm = [DictionaryManager sharedDictionaryManager];
	NSArray* dictionaries = [[dm dictionaries] copy];
	NSMutableSet* loaded = [NSMutableSet set];
	for (id item in dictionaries) { NSString* identifier = [item valueForKey:@"id"]; if (identifier) [loaded addObject:identifier]; }
	NSMutableSet* placed = [NSMutableSet set];

	NSMutableArray* tree = [NSMutableArray array];
	for (DictionaryListItem* folder in [[dm root] copy]) {
		CatalogNode* node = [self nodeForListItem:folder loaded:loaded placed:placed];
		if (node) [tree addObject:node];
	}

	CatalogNode* system = [CatalogNode nodeWithTitle:NSLocalizedString(@"macOS Dictionaries", @"group of macOS dictionaries") kind:CatalogNodeGroup identifier:@"group:macos"];
	CatalogNode* web = [CatalogNode nodeWithTitle:NSLocalizedString(@"Online Dictionaries", @"group of online dictionaries") kind:CatalogNodeGroup identifier:@"group:web"];
	CatalogNode* others = [CatalogNode nodeWithTitle:NSLocalizedString(@"Other Dictionaries", @"group of other dictionaries") kind:CatalogNodeGroup identifier:@"group:others"];
	for (id item in dictionaries) {
		NSString* identifier = [item valueForKey:@"id"];
		if (!identifier || [placed containsObject:identifier]) continue;
		CatalogNode* leaf = [CatalogNode nodeWithTitle:[self displayNameForIdentifier:identifier] kind:CatalogNodeDictionary identifier:identifier];
		if ([item isKindOfClass:[NetDictionary class]]) [web addChild:leaf];
		else if ([identifier hasPrefix:@"macos:"]) [system addChild:leaf];
		else [others addChild:leaf];
	}
	for (CatalogNode* group in @[others, system, web]) if ([group.children count]) [tree addObject:group];
	return tree;
}


-(CatalogNode*) nodeForListItem:(DictionaryListItem*)item loaded:(NSSet*)loaded placed:(NSMutableSet*)placed
{
	NSString* identifier = [item valueForKey:@"id"];
	NSArray* children = [item children];
	NSString* type = [item valueForKey:@"type"];
	BOOL isContainer = [type isEqualToString:@"folder"] || [type isEqualToString:@"book"] || ([children count] > 0 && ![loaded containsObject:identifier]);
	if (!isContainer) {
		if (!identifier || ![loaded containsObject:identifier] || [placed containsObject:identifier]) return nil;
		[placed addObject:identifier];
		return [CatalogNode nodeWithTitle:[self displayNameForIdentifier:identifier] kind:CatalogNodeDictionary identifier:identifier];
	}
	BOOL isBook = [type isEqualToString:@"book"];
	CatalogNode* node = [CatalogNode nodeWithTitle:ItemTitle(item)
											  kind:(isBook ? CatalogNodeBook : CatalogNodeFolder)
										identifier:[@"folder:" stringByAppendingString:([item valueForKey:@"path"] ?: ItemTitle(item))]];
	for (DictionaryListItem* child in [children copy]) {
		CatalogNode* sub = [self nodeForListItem:child loaded:loaded placed:placed];
		if (sub) [node addChild:sub];
	}
	if ([node.children count] == 0) return nil;
	// 副本が一つだけの本は辞書そのものとして出す
	if (isBook && [node.children count] == 1) {
		CatalogNode* only = node.children[0];
		only.parent = nil;
		return only;
	}
	// 本のフォルダ名が略号 (英大文字と数字だけ) なら, 先頭の辞書の名前で呼ぶ
	if (isBook && [self looksLikeCode:node.title]) {
		node.title = [NSString stringWithFormat:NSLocalizedString(@"%@ and others", @"book named after its first subbook"), [node.children[0] title]];
	}
	return node;
}


-(BOOL) looksLikeCode:(NSString*)name
{
	NSCharacterSet* code = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-."];
	return [name length] == 0 || [[name stringByTrimmingCharactersInSet:code] length] == 0;
}


#pragma mark Binder Tree
//-- binderTree
// 辞書セット (自分で作ったもの, 自動のもの) と辞書の階層
-(NSArray<CatalogNode*>*) binderTree
{
	DictionaryBinderManager* bm = [DictionaryBinderManager sharedDictionaryBinderManager];
	NSMutableArray* tree = [NSMutableArray array];

	CatalogNode* sets = [CatalogNode nodeWithTitle:NSLocalizedString(@"Dictionary Sets", @"group of dictionary sets") kind:CatalogNodeGroup identifier:@"group:sets"];
	NSMutableDictionary<NSString*, CatalogNode*>* autoGroups = [NSMutableDictionary dictionary];
	NSArray* groupOrder = @[@"location", @"kind"];
	NSDictionary* groupTitles = @{@"location": NSLocalizedString(@"By Folder", @"automatic sets by folder"),
								  @"kind": NSLocalizedString(@"By Kind", @"automatic sets by kind")};
	NSMutableArray* sourceSets = [NSMutableArray array];
	NSArray* automatic = [self automaticSetDefinitions];
	NSDictionary* definitions = [NSDictionary dictionaryWithObjects:automatic forKeys:[automatic valueForKey:@"key"]];
	for (DictionaryBinder* binder in [[bm valueForKey:@"binders"] copy]) {
		if (![binder isKindOfClass:[MultiBinder class]]) continue;
		NSString* prefId = [binder prefId];
		CatalogNode* leaf = [CatalogNode nodeWithTitle:[binder tagName] kind:CatalogNodeSet identifier:prefId];
		if ([prefId hasPrefix:kAutoSetPrefix]) {
			NSDictionary* definition = definitions[prefId];
			leaf.detail = definition[@"rule"];
			NSString* group = definition[@"group"];
			if (![groupOrder containsObject:group]) { [sourceSets addObject:leaf]; continue; }
			CatalogNode* groupNode = autoGroups[group];
			if (!groupNode) {
				groupNode = [CatalogNode nodeWithTitle:groupTitles[group] kind:CatalogNodeGroup identifier:[@"group:auto-" stringByAppendingString:group]];
				autoGroups[group] = groupNode;
			}
			[groupNode addChild:leaf];
		} else {
			[sets addChild:leaf];
		}
	}
	for (CatalogNode* leaf in sourceSets) [sets addChild:leaf];
	for (NSString* group in groupOrder) if (autoGroups[group]) [sets addChild:autoGroups[group]];
	if ([sets.children count]) [tree addObject:sets];

	[tree addObjectsFromArray:[self dictionaryTree]];
	return tree;
}


#pragma mark Automatic Sets
//-- kindTable
// 種類と, 書名に含まれる手掛かり (NFKC で正規化し小文字にした書名と比べる)
+(NSArray*) kindTable
{
	static NSArray* table = nil;
	if (!table) {
		table = @[
			@[@"kokugo", @"Japanese Dictionaries", @[@"国語", @"大辞林", @"広辞苑", @"大辞泉", @"新明解", @"明鏡", @"日本語辞典", @"日本国語"]],
			@[@"eiwa", @"English-Japanese Dictionaries", @[@"英和", @"english-japanese", @"リーダーズ", @"英辞郎", @"ランダムハウス", @"ジーニアス"]],
			@[@"waei", @"Japanese-English Dictionaries", @[@"和英", @"japanese-english"]],
			@[@"eiei", @"English Dictionaries", @[@"dictionary of english", @"english dictionary", @"american dictionary", @"cobuild", @"longman", @"webster", @"idiom dictionary", @"learner's dictionary"]],
			@[@"ruigo", @"Thesauruses", @[@"類語", @"シソーラス", @"thesaurus"]],
			@[@"kanji", @"Kanji Dictionaries", @[@"漢和", @"漢字", @"字源", @"字通"]],
			@[@"kogo", @"Classical Japanese", @[@"古語"]],
			@[@"hyakka", @"Encyclopedias", @[@"百科", @"事典", @"encyclopedia", @"wikipedia", @"現代用語", @"用語の基礎知識"]],
			@[@"science", @"Science and Technology", @[@"科学", @"技術", @"理化学", @"化学", @"物理", @"生物学", @"数学", @"工学", @"science", @"sci.", @"tech."]],
			@[@"medical", @"Medicine", @[@"医学", @"医療", @"看護", @"薬学", @"medical", @"medicine"]],
			@[@"law", @"Law", @[@"法律", @"六法", @"法令", @"判例", @"法学"]],
			@[@"business", @"Economics and Business", @[@"経済", @"ビジネス", @"business", @"会計", @"金融"]],
			@[@"history", @"History", @[@"日本史", @"世界史", @"歴史"]],
			@[@"chinese", @"Chinese", @[@"中日", @"日中", @"中国語", @"漢語", @"chinese", @"汉"]],
			@[@"korean", @"Korean", @[@"韓日", @"日韓", @"朝鮮語", @"韓国語", @"korean"]],
			@[@"german", @"German", @[@"独和", @"和独", @"英独", @"独日", @"german", @"ger-", @"-ger", @"deutsch"]],
			@[@"french", @"French", @[@"仏和", @"和仏", @"french", @"fre-", @"-fre", @"français"]],
			@[@"spanish", @"Spanish", @[@"西和", @"和西", @"spanish", @"spa-", @"-spa", @"español"]],
			@[@"italian", @"Italian", @[@"伊和", @"和伊", @"italian", @"ita-", @"-ita"]],
			@[@"russian", @"Russian", @[@"露和", @"和露", @"russian"]],
			@[@"portuguese", @"Portuguese", @[@"葡和", @"portuguese", @"português"]],
			@[@"dutch", @"Dutch", @[@"dutch", @"nederlands"]],
			@[@"nordic", @"Nordic Languages", @[@"danish", @"norwegian", @"swedish", @"finnish"]],
		];
	}
	return table;
}


static NSString* NormalizedTitle(NSString* title)
{
	NSMutableString* s = [[[title ?: @"" precomposedStringWithCompatibilityMapping] lowercaseString] mutableCopy];
	for (NSString* dash in @[@"−", @"‐", @"–", @"—", @"－", @"‑"]) {
		[s replaceOccurrencesOfString:dash withString:@"-" options:0 range:NSMakeRange(0, [s length])];
	}
	[s replaceOccurrencesOfString:@" - " withString:@"-" options:0 range:NSMakeRange(0, [s length])];
	return s;
}


+(NSArray<NSString*>*) kindsForTitle:(NSString*)title
{
	NSString* s = NormalizedTitle(title);
	NSMutableArray* kinds = [NSMutableArray array];
	for (NSArray* row in [self kindTable]) {
		for (NSString* clue in row[2]) {
			if ([s rangeOfString:clue].location != NSNotFound) { [kinds addObject:row[0]]; break; }
		}
	}
	return kinds;
}


+(NSString*) titleForKind:(NSString*)kind
{
	for (NSArray* row in [self kindTable]) {
		if ([row[0] isEqualToString:kind]) return [[NSBundle mainBundle] localizedStringForKey:row[1] value:row[1] table:nil];
	}
	return kind;
}


+(BOOL) isAppendixTitle:(NSString*)title
{
	NSString* s = NormalizedTitle(title);
	for (NSString* clue in @[@"について", @"使い方", @"付録", @"編集部から", @"このcd", @"この電子ブック", @"文献リスト", @"凡例", @"はじめに", @"分類表", @"readme"]) {
		if ([s rangeOfString:clue].location != NSNotFound) return YES;
	}
	return NO;
}


//-- automaticSetDefinitions
// 自動の辞書セット:
//   すべての辞書 / macOS の辞書 / オンライン辞書 (2 冊以上あるとき)
//   フォルダ・本ごと (中に辞書が 2 冊以上あり, ほかのセットと中身が違うもの)
//   種類ごと (書名から判断. 2 冊以上あるもの)
-(NSArray<NSDictionary*>*) automaticSetDefinitions
{
	BOOL useSources = [[PreferenceModal prefForKey:kAutoSetSources] boolValue];
	BOOL useFolders = [[PreferenceModal prefForKey:kAutoSetFolders] boolValue];
	BOOL useKinds = [[PreferenceModal prefForKey:kAutoSetKinds] boolValue];
	if (!useSources && !useFolders && !useKinds) return @[];

	DictionaryManager* dm = [DictionaryManager sharedDictionaryManager];
	NSArray* tree = [self dictionaryTree];
	NSMutableArray* result = [NSMutableArray array];
	NSMutableSet* seenMembers = [NSMutableSet set];

	// 自動のセットに入れる辞書 (付録とオンライン辞書は除く)
	NSMutableArray* all = [NSMutableArray array];
	NSMutableArray* system = [NSMutableArray array];
	NSMutableArray* web = [NSMutableArray array];
	NSMutableDictionary* titles = [NSMutableDictionary dictionary];
	for (id item in [[dm dictionaries] copy]) {
		NSString* identifier = [item valueForKey:@"id"];
		if (!identifier) continue;
		NSString* title = ItemTitle(item);
		NSString* tagName = [item valueForKey:@"tagName"];
		titles[identifier] = ([tagName length] && ![tagName isEqualToString:title]) ? [NSString stringWithFormat:@"%@ %@", title, tagName] : title;
		if ([item isKindOfClass:[NetDictionary class]]) { [web addObject:identifier]; continue; }
		if ([DictionaryCatalog isAppendixTitle:title]) continue;
		[all addObject:identifier];
		if ([identifier hasPrefix:@"macos:"]) [system addObject:identifier];
	}
	NSSet* usable = [NSSet setWithArray:all];

	void (^add)(NSString*, NSString*, NSArray*, NSString*, NSString*) = ^(NSString* key, NSString* title, NSArray* members, NSString* rule, NSString* group) {
		if ([members count] < 2) return;
		NSString* signature = [[[members sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@"\n"] copy];
		if ([seenMembers containsObject:signature]) return;
		[seenMembers addObject:signature];
		[result addObject:@{@"key": [kAutoSetPrefix stringByAppendingString:key], @"title": title,
							@"dictionaries": members, @"rule": rule, @"group": group}];
	};

	if (useSources) {
		add(@"all", NSLocalizedString(@"All Dictionaries", @"automatic set: all"), all,
			NSLocalizedString(@"Every dictionary except online dictionaries and appendices.", @"rule of all"), @"source");
	}

	if (useFolders) {
		NSMutableArray* stack = [NSMutableArray arrayWithArray:tree];
		// 登録したフォルダが一つだけなら, それは「すべての辞書」とほぼ同じなので中から始める
		NSArray* topFolders = [tree filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(CatalogNode* node, NSDictionary* bindings) {
			return node.kind == CatalogNodeFolder;
		}]];
		if ([topFolders count] == 1) {
			[stack removeObjectIdenticalTo:topFolders[0]];
			[stack insertObjects:[topFolders[0] children] atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, [[topFolders[0] children] count])]];
		}
		while ([stack count]) {
			CatalogNode* node = stack[0];
			[stack removeObjectAtIndex:0];
			if (node.kind != CatalogNodeFolder && node.kind != CatalogNodeBook) continue;
			NSMutableArray* members = [NSMutableArray array];
			for (NSString* identifier in [node leafIdentifiers]) if ([usable containsObject:identifier]) [members addObject:identifier];
			NSString* rule = (node.kind == CatalogNodeBook)
				? [NSString stringWithFormat:NSLocalizedString(@"The dictionaries in the book “%@”.", @"rule of book set"), node.title]
				: [NSString stringWithFormat:NSLocalizedString(@"The dictionaries in the folder “%@”.", @"rule of folder set"), node.title];
			add(node.identifier, node.title, members, rule, @"location");
			[stack addObjectsFromArray:node.children];
		}
	}

	if (useKinds) {
		NSMutableDictionary<NSString*, NSMutableArray*>* byKind = [NSMutableDictionary dictionary];
		for (NSString* identifier in all) {
			for (NSString* kind in [DictionaryCatalog kindsForTitle:titles[identifier]]) {
				if (!byKind[kind]) byKind[kind] = [NSMutableArray array];
				[byKind[kind] addObject:identifier];
			}
		}
		for (NSArray* row in [DictionaryCatalog kindTable]) {
			NSString* kind = row[0];
			NSString* title = [DictionaryCatalog titleForKind:kind];
			add([@"kind:" stringByAppendingString:kind], title, byKind[kind] ?: @[],
				[NSString stringWithFormat:NSLocalizedString(@"Dictionaries whose titles suggest: %@.", @"rule of kind set"), title], @"kind");
		}
	}

	if (useSources) {
		add(@"macos", NSLocalizedString(@"macOS Dictionaries", @"group of macOS dictionaries"), system,
			NSLocalizedString(@"The macOS dictionaries chosen in the Mac & Web pane.", @"rule of macOS set"), @"source");
		add(@"web", NSLocalizedString(@"Online Dictionaries", @"group of online dictionaries"), web,
			NSLocalizedString(@"The online dictionaries chosen in the Mac & Web pane.", @"rule of web set"), @"source");
	}
	return result;
}


#pragma mark Menu
-(NSMenuItem*) menuItemForNode:(CatalogNode*)node action:(SEL)action
{
	if ([node isLeaf]) {
		DictionaryBinder* binder = [[DictionaryBinderManager sharedDictionaryBinderManager] binderForPrefId:node.identifier];
		if (!binder) return nil;
		NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:node.title action:action keyEquivalent:@""];
		[item setTag:[binder binderId]];
		[item setTarget:nil];
		if (node.detail) [item setToolTip:node.detail];
		return item;
	}
	NSMenu* submenu = [[NSMenu alloc] initWithTitle:node.title];
	[self addBinderTree:node.children toMenu:submenu action:action];
	if ([submenu numberOfItems] == 0) return nil;
	NSMenuItem* item = [[NSMenuItem alloc] initWithTitle:node.title action:nil keyEquivalent:@""];
	[item setSubmenu:submenu];
	return item;
}


-(void) addBinderTree:(NSArray<CatalogNode*>*)tree toMenu:(NSMenu*)menu action:(SEL)action
{
	for (CatalogNode* node in tree) {
		NSMenuItem* item = [self menuItemForNode:node action:action];
		if (item) [menu addItem:item];
	}
}

@end
