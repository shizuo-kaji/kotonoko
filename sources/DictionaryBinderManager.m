//	DictionaryBinderManager.m
//	kotonoko
//
//	Copyright 2001 - 2014 Atsushi Tagami. All rights reserved.
//

#import <objc/objc-runtime.h>

#import "PreferenceModal.h"
#import "DictionaryManager.h"
#import "DictionaryBinder.h"
#import "DictionaryBinderManager.h"

#import "ACBindingItem.h"
#import "DictionaryCatalog.h"
#import "KeyEquivalentManager.h"
#import "PreferenceDefines.h"

const NSString* kSingleDictionariesBindingIdentifier = @"single";
const NSString* kMultipleDictionariesBindingIdentifier = @"multiple";
const NSString* kQuickTabBindingIdentifier = @"quicktag";

DictionaryBinderManager* sSharedDictionaryBinderManager = NULL;


@implementation DictionaryBinderManager

#pragma mark Shared Instance
//-- sharedDictionaryBinderManager
// return shared preference 
+(DictionaryBinderManager*) sharedDictionaryBinderManager
{
	if(!sSharedDictionaryBinderManager){
		sSharedDictionaryBinderManager = [[DictionaryBinderManager alloc] init];
	}
	return sSharedDictionaryBinderManager;
}


//-- findDictionaryBinderForId
// binder idで binderを検索し, 返す 
+(DictionaryBinder*) findDictionaryBinderForId:(NSUInteger) identify
{
	return [[DictionaryBinderManager sharedDictionaryBinderManager] binderForId:identify];
}


#pragma mark Initialize
//-- init
// 初期化
-(id) init
{
	self = [super init];
	if(sSharedDictionaryBinderManager){
		return sSharedDictionaryBinderManager;
	}
    if(self){
        sSharedDictionaryBinderManager = self;
        [self initialize];
    }
	return self;
}


//-- dealloc
// 後片付け
-(void) dealloc
{
	[self unbindAll];
	if(sSharedDictionaryBinderManager == self){
		sSharedDictionaryBinderManager = nil;
	}
}


//-- initialize
// 初期化
-(void) initialize
{
	_quickTagFilterPredicate = [NSPredicate predicateWithFormat:@"SELF.quickTag == YES"];
		
	[self		bind:@"single" 
			toObject:[DictionaryManager sharedDictionaryManager]
		 withKeyPath:@"dictionaries"
			 options:nil];
	[self		bind:@"multiple"
			toObject:[PreferenceModal sharedPreference]
		 withKeyPath:@"ebookSet"
			 options:nil];
}


#pragma mark Interface
//-- binderForId
// binder id でbinderを検索する
-(DictionaryBinder*) binderForId:(NSUInteger) binderId
{
	NSEnumerator* e = [_binders objectEnumerator];
	DictionaryBinder* it;
	while(it = [e nextObject]){
		if([it binderId] == binderId){
			return it;
		}
	}
	return nil;
}


//-- binderForPrefId
// 設定の id (辞書の id, binder:N, auto:…) で binder を検索する
-(DictionaryBinder*) binderForPrefId:(NSString*) prefId
{
	if (!prefId) return nil;
	for (DictionaryBinder* it in _binders) {
		if ([[it prefId] isEqualToString:prefId]) return it;
	}
	return nil;
}


//-- binderForTitle
// title でbinderを検索する
-(DictionaryBinder*) binderForTitle:(NSString*) title
{
	NSEnumerator* e = [_binders objectEnumerator];
	DictionaryBinder* it;
	while(it = [e nextObject]){
		if([title isEqualToString:[it title]]){
			return it;
		}
	}
	return nil;
}


//-- nextBinder
// 次のbinderを検索する
-(DictionaryBinder*) nextBinder:(DictionaryBinder*) binder
{
	NSUInteger currentIndex = [_binders indexOfObject:binder];
	if (currentIndex == NSNotFound) return nil;
	
	NSUInteger nextIndex = ((currentIndex + 1) < [_binders count]) ? currentIndex + 1 : 0;
	return (nextIndex < [_binders count]) ? [_binders objectAtIndex:nextIndex] : nil;
}



//-- privBinder
// 前のbinderを検索する
-(DictionaryBinder*) privBinder:(DictionaryBinder*) binder
{
	NSUInteger currentIndex = [_binders indexOfObject:binder];
	if (currentIndex == NSNotFound) return nil;
	
	NSUInteger nextIndex = (currentIndex > 0) ? currentIndex-1 : [_binders count] - 1;
	return (nextIndex < [_binders count]) ? [_binders objectAtIndex:nextIndex] : nil;
}


//-- firstBinder
//  先頭のbinderを返す
-(DictionaryBinder*) firstBinder
{
	return [_binders count] > 0 ? [_binders objectAtIndex:0] : nil;
}


//-- scanSingleDictionaries
// 単体辞書を走査する
-(void) scanSingleDictionaries:(NSArray*) array
{
	NSEnumerator* e = [array objectEnumerator];
	_numOfSingleDictionaties = 0;
	id it;
	NSUInteger quickTabs = 0;
	for (DictionaryBinder* binder in _binders) if ([binder quickTag]) quickTabs++;
	while(it = [e nextObject]){
		DictionaryBinder* binder = [SingleBinder binderWithDictionaryListItem:it];
		// 初めて見つかった辞書: タブが少ないうちだけタブに出す (辞書が多いとタブが並びきらないため)
		NSMutableDictionary* pref = [PreferenceModal dictioanryPreferenceForId:[binder prefId]];
		if (pref && ![pref objectForKey:@"quickTag"]) {
			BOOL quick = quickTabs < kDefaultQuickTabLimit && ![DictionaryCatalog isAppendixTitle:[it valueForKey:@"title"]];
			[pref setObject:@(quick) forKey:@"quickTag"];
			[binder setQuickTag:quick];
		}
		if ([binder quickTag]) quickTabs++;
		[binder addObserver:self forKeyPath:@"quickTag" options:NSKeyValueObservingOptionNew context:(__bridge void *)((id)kQuickTabBindingIdentifier)];
		[_binders addObject:binder];
		_numOfSingleDictionaties++;
	}
}


//-- scanAutoSets
// 自動の辞書セットを binder にする. 設定 (タブに出すか, 並び, 隠すか) は auto:… の id で辞書の設定表に置く
-(void) scanAutoSets
{
	NSInteger order = 0;
	for (NSDictionary* definition in [[DictionaryCatalog sharedCatalog] automaticSetDefinitions]) {
		NSString* prefId = definition[@"key"];
		NSMutableDictionary* params = [PreferenceModal dictioanryPreferenceForId:prefId];
		if ([[params objectForKey:@"hidden"] boolValue]) continue;
		if (![[params objectForKey:@"renamed"] boolValue]) [params setObject:definition[@"title"] forKey:@"title"];
		[params setObject:definition[@"dictionaries"] forKey:@"dictionaries"];
		if (![params objectForKey:@"quickTag"]) [params setObject:@NO forKey:@"quickTag"];
		if (![params objectForKey:@"index"]) [params setObject:@(100000 + order) forKey:@"index"];	// 初めは末尾に
		order++;
		MultiBinder* binder = [MultiBinder binderWithParamators:params prefId:prefId];
		[binder addObserver:self forKeyPath:@"quickTag" options:NSKeyValueObservingOptionNew context:(__bridge void *)((id)kQuickTabBindingIdentifier)];
		[_binders addObject:binder];
	}
}


//-- rebuildBinders
// 自動のセットの設定などが変わったときに作り直す
-(void) rebuildBinders
{
	ACBindingItem* item = [[self bindingItems] objectForKey:kSingleDictionariesBindingIdentifier];
	if (item && [item observedController]) [self observeSingleDictionaries:item];
}


//-- setQuickTabOrder
// タブの並びを変える: タブに出す binder を指定の順に先頭へ, 残りはそのままの順で後ろへ
-(void) setQuickTabOrder:(NSArray<DictionaryBinder*>*) order
{
	NSMutableArray* all = [NSMutableArray arrayWithArray:order];
	for (DictionaryBinder* binder in _binders) if (![all containsObject:binder]) [all addObject:binder];
	NSUInteger index = 0;
	for (DictionaryBinder* binder in all) {
		[binder setIndex:@(index)];
		NSString* prefId = [binder prefId];
		if (prefId) [[PreferenceModal dictioanryPreferenceForId:prefId] setObject:@(index) forKey:@"index"];
		index++;
	}
	[self sortBinderByIndex];
	[[PreferenceModal sharedPreference] savePreferencesToDefaults];
	[[NSNotificationCenter defaultCenter] postNotificationName:DictionaryBindersDidChangeNotification object:self];
}


//-- binders
// すべての binder (並び順)
-(NSArray*) binders
{
	return _binders;
}


//-- quickTabBinders
// タブに出す binder (並び順)
-(NSArray<DictionaryBinder*>*) quickTabBinders
{
	NSMutableArray* result = [NSMutableArray array];
	for (DictionaryBinder* binder in _binders) if ([binder quickTag]) [result addObject:binder];
	return result;
}


//-- scanMultiDictionaries
// 辞書セットを走査する
-(void) scanMultiDictionaries:(NSArray*) array
{
	NSUInteger idx = 1;
	NSEnumerator* e = [array objectEnumerator];
	NSMutableDictionary* it;
	while(it = [e nextObject]){
		// 並び順などの設定は, セットの位置 (binder:N) ではなくセットごとの id で持つ (セットを消しても他がずれないように)
		NSString* setId = [it objectForKey:@"setId"];
		NSString* oldId = [NSString stringWithFormat:@"binder:%lu", (unsigned long)(idx++)];
		if (![setId isKindOfClass:[NSString class]] || [setId length] == 0) {
			setId = [[NSUUID UUID] UUIDString];
			if ([it isKindOfClass:[NSMutableDictionary class]]) [it setObject:setId forKey:@"setId"];
			NSDictionary* old = [[PreferenceModal prefForKey:kDictionaryTable] objectForKey:oldId];
			if ([old isKindOfClass:[NSDictionary class]]) {
				[[PreferenceModal dictioanryPreferenceForId:[@"set:" stringByAppendingString:setId]] addEntriesFromDictionary:old];
			}
		}
		NSString* prefId = [@"set:" stringByAppendingString:setId];
		NSMutableDictionary* pref = [PreferenceModal dictioanryPreferenceForId:prefId];
		if (pref && ![pref objectForKey:@"index"]) [pref setObject:@(50000 + idx) forKey:@"index"];	// 新しいセットはタブの末尾に
		MultiBinder* binder = [MultiBinder binderWithParamators:it prefId:prefId];
		[binder addObserver:self forKeyPath:@"quickTag" options:NSKeyValueObservingOptionNew context:(__bridge void *)((id)kQuickTabBindingIdentifier)];
		[_binders addObject:binder];
	}	
}


#pragma mark Binding
//-- bindingItems
// bindingItemを返す
-(NSDictionary*) bindingItems
{
	if(!_bindingItems){
		_bindingItems = [[NSDictionary alloc] initWithObjectsAndKeys:
			[ACBindingItem bindingItemFromSelector:@selector(observeSingleDictionaries:)
										valueClass:[NSArray class]
										identifier:(__bridge const void *)(kSingleDictionariesBindingIdentifier)]
			, kSingleDictionariesBindingIdentifier,
			[ACBindingItem bindingItemFromSelector:@selector(observeMultipleDictionaries:)
										valueClass:[NSArray class]
										identifier:(__bridge const void *)(kMultipleDictionariesBindingIdentifier)]
			, kMultipleDictionariesBindingIdentifier,
			nil];
	}
	
	return _bindingItems;
}



//-- valueClassForBinding:
//
-(Class) valueClassForBinding:(NSString *)binding {
	ACBindingItem* item = [[self bindingItems] objectForKey:binding];
	if(item){
		return [item valueClass];
	}else{
		return [super valueClassForBinding:binding];
	}
}



//-- bind:toObject:withKeyPath:options:
//
- (void)		bind : (NSString *) binding
			toObject : (id) observableObject
		 withKeyPath : (NSString *) keyPath
			 options : (NSDictionary *) options
{
	ACBindingItem* item = [[self bindingItems] objectForKey:binding];
	if(item){
		[item setObservedController:observableObject];
		[item setObservedKeyPath:keyPath];
		[item setTransformerName:[options objectForKey:@"NSValueTransformerName"]];
		[observableObject addObserver:self
						   forKeyPath:keyPath
							  options:0
							  context:[item identifier]];
        if([self respondsToSelector:[item selector]]){
            ((void (*)(id, SEL, id))objc_msgSend)(self, [item selector], item);
        }
	}else{
		[super bind:binding toObject:observableObject withKeyPath:keyPath options:options];
	}
}    



//-- observeValueForKeyPath:ofObject:change:context:
//
- (void) observeValueForKeyPath : (NSString *) keyPath
					   ofObject : (id) object
						 change : (NSDictionary *) change
						context : (void *) context
{
	ACBindingItem* item = [[self bindingItems] objectForKey:(__bridge id)(context)];
	if(item && [self respondsToSelector:[item selector]]){
        ((void (*)(id, SEL, id))objc_msgSend)(self, [item selector], item);
	}else if(context == (__bridge void *)(kQuickTabBindingIdentifier)){
		[self observeQuickTab];
	}else{
		[super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
	}
}    


//-- infoForBinding
//
- (NSDictionary*) infoForBinding : (NSString *) binding
{
	ACBindingItem* item = [[self bindingItems] objectForKey:binding];
	if(item){
		return [item infoForBinding];
	}else{
		return [super infoForBinding:binding];
	}
}


//-- unbind
// 
- (void) unbind : (NSString *) binding
{
	ACBindingItem* item = [[self bindingItems] objectForKey:binding];
	if(item){
		[[item observedController] removeObserver:self forKeyPath:[item observedKeyPath]];
		[item unbind];
	}else{
		[super unbind:binding];
	}
}


//-- unbindAll
// 全てのobserverからselfを除く
-(void) unbindAll
{
	NSEnumerator* e = [[self bindingItems] objectEnumerator];
	ACBindingItem* item;
	while(item = [e nextObject]){
		[[item observedController] removeObserver:self forKeyPath:[item observedKeyPath]];
		[item unbind];
	}
}


#pragma mark Observer

//-- retireBinder:
// 作り直す前の binder を片付ける. ショートカットの登録と設定への書き戻しを外しておかないと,
// 新しい binder が同じショートカットを登録したときに古い binder が「なし」を設定に書き戻してしまう
-(void) retireBinder:(DictionaryBinder*) binder
{
	[binder removeObserver:self forKeyPath:@"quickTag"];
	[[KeyEquivalentManager sharedKeyEquivalentManager] unsetKeyEquivalent:[binder keyEquivalent] toObject:binder];
	[binder unbindAll];
}


//-- observeSingleDictionaries
// 単体辞書をbinder形式にする
-(void) observeSingleDictionaries:(ACBindingItem*) item
{
	[self willChangeValueForKey:@"binders"];
	[self recalcBinderIndex];
	for (DictionaryBinder* binder in _binders) [self retireBinder:binder];
	_binders = [[NSMutableArray alloc] init];
	
	id value = [[item observedController] valueForKeyPath:[item observedKeyPath]];
	if(value && [value isKindOfClass:[item valueClass]]){
		[self scanSingleDictionaries:value];
	}
	ACBindingItem* mitem = [[self bindingItems] objectForKey:@"multiple"];
	if(mitem && [mitem observedController]){
		id mvalue = [[mitem observedController] valueForKeyPath:[mitem observedKeyPath]];
		if(mvalue && [mvalue isKindOfClass:[mitem valueClass]]){
			[self scanMultiDictionaries:mvalue];
		}
	}
	[self scanAutoSets];
	[self sortBinderByIndex];
	[self didChangeValueForKey:@"binders"];
	[[NSNotificationCenter defaultCenter] postNotificationName:DictionaryBindersDidChangeNotification object:self];
}


//-- observeMultipleDictionaries
// 辞書セットをbinder形式にする
-(void) observeMultipleDictionaries:(ACBindingItem*) item
{
	[self willChangeValueForKey:@"binders"];
	[self recalcBinderIndex];
	// 辞書セットの binder を外す (並べ替えで単体の辞書と混ざっているので, 位置ではなく種類で選ぶ)
	NSMutableIndexSet* sets = [NSMutableIndexSet indexSet];
	[_binders enumerateObjectsUsingBlock:^(DictionaryBinder* binder, NSUInteger idx, BOOL* stop) {
		if ([binder isKindOfClass:[MultiBinder class]]) {
			[self retireBinder:binder];
			[sets addIndex:idx];
		}
	}];
	[_binders removeObjectsAtIndexes:sets];
	
	id value = [[item observedController] valueForKeyPath:[item observedKeyPath]];
	if(value && [value isKindOfClass:[item valueClass]]){
		[self scanMultiDictionaries:value];
	}
	[self scanAutoSets];
	[self sortBinderByIndex];
	[self didChangeValueForKey:@"binders"];
	[[NSNotificationCenter defaultCenter] postNotificationName:DictionaryBindersDidChangeNotification object:self];
}



//-- observeQuickTab
// quick tagに含まれるエントリが変更された時に呼び出される
-(void) observeQuickTab
{
	[self willChangeValueForKey:@"quickTagFilterPredicate"];
	_quickTagFilterPredicate = nil;
	[self didChangeValueForKey:@"quickTagFilterPredicate"];	
	[self willChangeValueForKey:@"quickTagFilterPredicate"];
	_quickTagFilterPredicate = [NSPredicate predicateWithFormat:@"SELF.quickTag == YES"];
	[self didChangeValueForKey:@"quickTagFilterPredicate"];	
	[[NSNotificationCenter defaultCenter] postNotificationName:DictionaryBindersDidChangeNotification object:self];
}

#pragma mark Index
//-- recalcBinderIndex
// binderのindexを再計算する
-(void) recalcBinderIndex
{
	NSInteger index = 0;
	for(DictionaryBinder* binder in _binders){
		NSString* prefId = [binder prefId];
		if(prefId){
			id pref = [PreferenceModal dictioanryPreferenceForId:prefId];
			[pref setValue:[NSNumber numberWithUnsignedInteger:index++] forKey:@"index"];
		}
	}
}


//-- sortBinderByIndex
// index順にbinderをsortする
-(void) sortBinderByIndex
{
	[self willChangeValueForKey:@"binders"];
	NSSortDescriptor* descriptor = [[NSSortDescriptor alloc] initWithKey:@"index" ascending:YES];
	[_binders sortUsingDescriptors:[NSArray arrayWithObject:descriptor]];
	[self didChangeValueForKey:@"binders"];
}



@end
