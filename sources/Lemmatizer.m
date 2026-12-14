//	Lemmatizer.m
//	kotonoko
//

#import <NaturalLanguage/NaturalLanguage.h>
#import "Lemmatizer.h"

static BOOL IsLatinWord(NSString* word)
{
	static NSCharacterSet* latin = nil;
	if (!latin) {
		NSMutableCharacterSet* set = [NSMutableCharacterSet letterCharacterSet];
		[set removeCharactersInRange:NSMakeRange(0x3000, 0xD000)];	// かな・漢字などを除く
		[set addCharactersInString:@"-'’"];
		latin = [set invertedSet];
	}
	return [word length] > 1 && [word rangeOfCharacterFromSet:latin].location == NSNotFound;
}


static void AddCandidate(NSMutableArray* list, NSString* candidate, NSString* original)
{
	if ([candidate length] == 0 || [candidate isEqualToString:original] || [list containsObject:candidate]) return;
	[list addObject:candidate];
}


#pragma mark English
static NSArray<NSString*>* EnglishBaseForms(NSString* original)
{
	NSString* word = [original lowercaseString];
	NSMutableArray* list = [NSMutableArray array];

	// NaturalLanguage の見出し語化 (went → go, mice → mouse など不規則な語も扱える)
	NLTagger* tagger = [[NLTagger alloc] initWithTagSchemes:@[NLTagSchemeLemma]];
	tagger.string = word;
	[tagger setLanguage:NLLanguageEnglish range:NSMakeRange(0, [word length])];
	[tagger enumerateTagsInRange:NSMakeRange(0, [word length]) unit:NLTokenUnitWord scheme:NLTagSchemeLemma
						 options:NLTaggerOmitWhitespace | NLTaggerOmitPunctuation
					  usingBlock:^(NLTag tag, NSRange range, BOOL* stop) {
		if (tag) AddCandidate(list, [tag lowercaseString], word);
	}];

	// 規則による語尾の処理
	NSUInteger n = [word length];
	BOOL (^ends)(NSString*) = ^BOOL(NSString* s) { return n > [s length] + 1 && [word hasSuffix:s]; };
	NSString* (^cut)(NSUInteger) = ^NSString*(NSUInteger k) { return [word substringToIndex:n - k]; };
	BOOL (^doubled)(NSString*) = ^BOOL(NSString* stem) {
		NSUInteger m = [stem length];
		return m >= 2 && [stem characterAtIndex:m - 1] == [stem characterAtIndex:m - 2]
			&& [@"bdgklmnprtvz" rangeOfString:[stem substringFromIndex:m - 1]].location != NSNotFound;
	};

	if (ends(@"ies")) AddCandidate(list, [cut(3) stringByAppendingString:@"y"], word);
	if (ends(@"ves")) { AddCandidate(list, [cut(3) stringByAppendingString:@"f"], word); AddCandidate(list, [cut(3) stringByAppendingString:@"fe"], word); }
	if (ends(@"es")) AddCandidate(list, cut(2), word);
	if (ends(@"s") && !ends(@"ss")) AddCandidate(list, cut(1), word);
	if (ends(@"ied")) AddCandidate(list, [cut(3) stringByAppendingString:@"y"], word);
	if (ends(@"ed")) {
		NSString* stem = cut(2);
		if (doubled(stem)) AddCandidate(list, [stem substringToIndex:[stem length] - 1], word);
		AddCandidate(list, stem, word);
		AddCandidate(list, cut(1), word);	// liked → like
	}
	if (ends(@"ing")) {
		NSString* stem = cut(3);
		if (doubled(stem)) AddCandidate(list, [stem substringToIndex:[stem length] - 1], word);
		AddCandidate(list, stem, word);
		AddCandidate(list, [stem stringByAppendingString:@"e"], word);
		if ([stem hasSuffix:@"y"]) AddCandidate(list, [[stem substringToIndex:[stem length] - 1] stringByAppendingString:@"ie"], word);
	}
	if (ends(@"iest")) AddCandidate(list, [cut(4) stringByAppendingString:@"y"], word);
	if (ends(@"ier")) AddCandidate(list, [cut(3) stringByAppendingString:@"y"], word);
	if (ends(@"est")) {
		NSString* stem = cut(3);
		if (doubled(stem)) AddCandidate(list, [stem substringToIndex:[stem length] - 1], word);
		AddCandidate(list, stem, word);
		AddCandidate(list, cut(2), word);
	}
	if (ends(@"er")) {
		NSString* stem = cut(2);
		if (doubled(stem)) AddCandidate(list, [stem substringToIndex:[stem length] - 1], word);
		AddCandidate(list, stem, word);
		AddCandidate(list, cut(1), word);
	}
	if (ends(@"ily")) AddCandidate(list, [cut(3) stringByAppendingString:@"y"], word);
	if (ends(@"ly")) AddCandidate(list, cut(2), word);
	if (![word isEqualToString:original]) AddCandidate(list, word, original);
	return list;
}


#pragma mark Japanese
// 活用した語尾 → 元の語尾. 何段か続けて当てはめる (食べさせられた → 食べさせられる → 食べさせる → 食べる).
static NSArray<NSArray<NSString*>*>* JapaneseRules(void)
{
	static NSArray* rules = nil;
	if (rules) return rules;
	NSMutableArray* r = [NSMutableArray array];
	void (^add)(NSString*, NSString*) = ^(NSString* from, NSString* to) { [r addObject:@[from, to]]; };

	// 丁寧・否定・過去の助動詞をはずす
	add(@"ませんでした", @"ます"); add(@"ました", @"ます"); add(@"ません", @"ます"); add(@"ましょう", @"ます");
	add(@"なかった", @"ない"); add(@"なくて", @"ない"); add(@"なければ", @"ない"); add(@"なく", @"ない");
	add(@"たかった", @"たい"); add(@"たくない", @"たい"); add(@"たくて", @"たい"); add(@"たく", @"たい");
	// 「〜ている」などの補助動詞
	for (NSString* aux in @[@"いる", @"いた", @"いて", @"います", @"いない", @"る", @"た", @"しまう", @"しまった", @"おく", @"おいた", @"ある", @"あった", @"くる", @"きた", @"いく", @"いった"]) {
		add([@"て" stringByAppendingString:aux], @"て");
		add([@"で" stringByAppendingString:aux], @"で");
	}
	add(@"ちゃう", @"て"); add(@"ちゃった", @"て"); add(@"じゃう", @"で"); add(@"じゃった", @"で");

	// 五段活用: 行ごとの語尾
	NSArray* rows = @[@[@"う", @"わ", @"い", @"え", @"お", @"っ"],
					  @[@"く", @"か", @"き", @"け", @"こ", @"い"],
					  @[@"ぐ", @"が", @"ぎ", @"げ", @"ご", @"い"],
					  @[@"す", @"さ", @"し", @"せ", @"そ", @"し"],
					  @[@"つ", @"た", @"ち", @"て", @"と", @"っ"],
					  @[@"ぬ", @"な", @"に", @"ね", @"の", @"ん"],
					  @[@"ぶ", @"ば", @"び", @"べ", @"ぼ", @"ん"],
					  @[@"む", @"ま", @"み", @"め", @"も", @"ん"],
					  @[@"る", @"ら", @"り", @"れ", @"ろ", @"っ"]];
	for (NSArray* row in rows) {
		NSString *u = row[0], *a = row[1], *i = row[2], *e = row[3], *o = row[4], *onbin = row[5];
		BOOL voiced = [u isEqualToString:@"ぐ"] || [u isEqualToString:@"ぬ"] || [u isEqualToString:@"ぶ"] || [u isEqualToString:@"む"];
		NSString* ta = voiced ? @"だ" : @"た";
		NSString* te = voiced ? @"で" : @"て";
		if ([u isEqualToString:@"す"]) { ta = @"た"; te = @"て"; }
		add([onbin stringByAppendingString:ta], u);			// 書いた, 泳いだ, 話した, 待った, 読んだ
		add([onbin stringByAppendingString:te], u);			// 書いて …
		add([onbin stringByAppendingString:@"たら"], u);
		add([a stringByAppendingString:@"ない"], u);		// 書かない
		add([a stringByAppendingString:@"ず"], u);
		add([a stringByAppendingString:@"れる"], u);		// 書かれる (受身)
		add([a stringByAppendingString:@"せる"], u);		// 書かせる (使役)
		add([i stringByAppendingString:@"ます"], u);		// 書きます
		add([i stringByAppendingString:@"たい"], u);		// 書きたい
		add([i stringByAppendingString:@"ながら"], u);
		add([e stringByAppendingString:@"る"], u);			// 書ける (可能)
		add([e stringByAppendingString:@"ば"], u);			// 書けば
		add([o stringByAppendingString:@"う"], u);			// 書こう
		add(e, u);											// 書け (命令)
	}
	add(@"った", @"く"); add(@"って", @"く");				// 行った, 行って

	// 一段活用
	for (NSString* suffix in @[@"た", @"て", @"たら", @"ない", @"ず", @"ます", @"たい", @"ながら", @"られる", @"させる", @"れば", @"よう", @"ろ", @"よ"]) {
		add(suffix, @"る");
	}
	// サ変・カ変
	for (NSString* suffix in @[@"した", @"して", @"したら", @"しない", @"します", @"したい", @"される", @"させる", @"しよう", @"すれば", @"しろ", @"せよ", @"できる", @"できた", @"できない"]) {
		add(suffix, @"する");
	}
	for (NSString* suffix in @[@"きた", @"きて", @"きたら", @"こない", @"きます", @"きたい", @"こられる", @"こさせる", @"こよう", @"くれば", @"こい"]) {
		add(suffix, @"くる");
	}
	add(@"する", @"");	// 勉強する → 勉強

	// 形容詞
	for (NSString* suffix in @[@"かった", @"くない", @"くなかった", @"くて", @"く", @"ければ", @"かろう", @"さ", @"そう", @"すぎる", @"み"]) {
		add(suffix, @"い");
	}
	// 形容動詞
	for (NSString* suffix in @[@"だった", @"で", @"な", @"に", @"では", @"じゃない", @"でした", @"です"]) {
		add(suffix, @"");
	}

	// 長い語尾から先に当てはめる
	[r sortUsingComparator:^NSComparisonResult(NSArray* x, NSArray* y) {
		NSUInteger lx = [x[0] length], ly = [y[0] length];
		return lx > ly ? NSOrderedAscending : (lx < ly ? NSOrderedDescending : NSOrderedSame);
	}];
	rules = r;
	return rules;
}


static BOOL IsDictionaryForm(NSString* word)
{
	if ([word length] < 1) return NO;
	unichar last = [word characterAtIndex:[word length] - 1];
	// 動詞・形容詞の終止形, または活用語尾の無い語 (漢字・カタカナで終わる)
	if ([@"うくぐすつぬぶむるい" rangeOfString:[NSString stringWithCharacters:&last length:1]].location != NSNotFound) return YES;
	return (last >= 0x4E00 && last <= 0x9FFF) || (last >= 0x30A0 && last <= 0x30FF);
}


static NSArray<NSString*>* JapaneseBaseForms(NSString* word)
{
	NSMutableArray* list = [NSMutableArray array];
	NSMutableArray* frontier = [NSMutableArray arrayWithObject:word];
	NSMutableSet* seen = [NSMutableSet setWithObject:word];
	NSArray* rules = JapaneseRules();
	for (int depth = 0; depth < 4 && [frontier count] > 0; depth++) {
		NSMutableArray* next = [NSMutableArray array];
		for (NSString* form in frontier) {
			for (NSArray* rule in rules) {
				NSString* from = rule[0];
				if ([form length] <= [from length] || ![form hasSuffix:from]) continue;
				NSString* base = [[form substringToIndex:[form length] - [from length]] stringByAppendingString:rule[1]];
				if ([seen containsObject:base]) continue;
				[seen addObject:base];
				[next addObject:base];
				if (IsDictionaryForm(base) || [rule[1] length] == 0) AddCandidate(list, base, word);
			}
		}
		frontier = next;
		if ([list count] >= 12) break;
	}
	return list;
}


@implementation Lemmatizer

+(NSArray<NSString*>*) baseFormsForWord:(NSString*)word
{
	NSString* trimmed = [word stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if ([trimmed length] < 2 || [trimmed rangeOfString:@" "].location != NSNotFound) return @[];
	if (IsLatinWord(trimmed)) return EnglishBaseForms(trimmed);
	return JapaneseBaseForms(trimmed);
}

@end
