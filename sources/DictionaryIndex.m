//	DictionaryIndex.m
//	kotonoko
//

#import <sqlite3.h>
#import <CommonCrypto/CommonDigest.h>
#import "DictionaryIndex.h"
#import "EBookUtilities.h"

static const int kIndexSchemaVersion = 1;

@interface DictionaryIndex () {
	sqlite3* _db;
	sqlite3_stmt* _insertEntry;
	sqlite3_stmt* _insertKey;
	sqlite3_stmt* _insertFTS;
	NSInteger _nextID;
	NSString* _path;
	NSString* _pendingDescription;
}
@end


@implementation DictionaryIndex

#pragma mark Paths
+(NSString*) indexDirectory
{
	NSString* base = MakeApplicationSupportFolder();
	if (!base) base = NSTemporaryDirectory();
	NSString* dir = [base stringByAppendingPathComponent:@"Index"];
	[[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
	return dir;
}


+(NSString*) indexPathForSource:(NSString*)sourceKey
{
	NSData* data = [sourceKey dataUsingEncoding:NSUTF8StringEncoding];
	unsigned char digest[CC_SHA256_DIGEST_LENGTH];
	CC_SHA256([data bytes], (CC_LONG)[data length], digest);
	NSMutableString* name = [NSMutableString string];
	for (int i = 0; i < 12; i++) [name appendFormat:@"%02x", digest[i]];
	[name appendString:@".sqlite"];
	return [[self indexDirectory] stringByAppendingPathComponent:name];
}


#pragma mark Normalisation
+(NSString*) normalizedKey:(NSString*)string
{
	if ([string length] == 0) return @"";
	NSMutableString* s = [[string precomposedStringWithCompatibilityMapping] mutableCopy];	// NFKC
	CFStringLowercase((__bridge CFMutableStringRef)s, NULL);
	// カタカナ → ひらがな
	CFStringTransform((__bridge CFMutableStringRef)s, NULL, kCFStringTransformHiraganaKatakana, true);
	// ラテン文字の発音区別符号だけを除く (日本語の濁点・半濁点は残す)
	NSString* decomposed = [s decomposedStringWithCanonicalMapping];
	NSMutableString* result = [NSMutableString stringWithCapacity:[decomposed length]];
	NSUInteger length = [decomposed length];
	unichar buffer[256];
	for (NSUInteger start = 0; start < length; start += 256) {
		NSUInteger n = MIN((NSUInteger)256, length - start);
		[decomposed getCharacters:buffer range:NSMakeRange(start, n)];
		for (NSUInteger i = 0; i < n; i++) {
			unichar c = buffer[i];
			if (c >= 0x0300 && c <= 0x036F) continue;
			[result appendFormat:@"%C", c];
		}
	}
	return [[result precomposedStringWithCanonicalMapping] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}


static NSString* ReversedString(NSString* string)
{
	NSMutableString* reversed = [NSMutableString stringWithCapacity:[string length]];
	[string enumerateSubstringsInRange:NSMakeRange(0, [string length])
							   options:(NSStringEnumerationReverse | NSStringEnumerationByComposedCharacterSequences)
							usingBlock:^(NSString* substring, NSRange r, NSRange er, BOOL* stop) {
		[reversed appendString:substring];
	}];
	return reversed;
}


+(NSString*) plainTextFromHTML:(NSString*)html
{
	if ([html rangeOfString:@"<"].location == NSNotFound && [html rangeOfString:@"&"].location == NSNotFound) return html;
	NSMutableString* out = [NSMutableString stringWithCapacity:[html length]];
	NSScanner* scanner = [NSScanner scannerWithString:html];
	[scanner setCharactersToBeSkipped:nil];
	while (![scanner isAtEnd]) {
		NSString* text = nil;
		if ([scanner scanUpToString:@"<" intoString:&text]) [out appendString:text];
		if ([scanner scanString:@"<" intoString:NULL]) {
			NSString* tag = nil;
			[scanner scanUpToString:@">" intoString:&tag];
			[scanner scanString:@">" intoString:NULL];
			NSString* lower = [[tag lowercaseString] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
			if ([lower hasPrefix:@"br"] || [lower hasPrefix:@"/p"] || [lower hasPrefix:@"/div"] || [lower hasPrefix:@"/li"] || [lower hasPrefix:@"/tr"] || [lower hasPrefix:@"/h"]) {
				[out appendString:@"\n"];
			}
		}
	}
	// 主な文字参照
	NSDictionary* entities = @{@"&nbsp;": @" ", @"&lt;": @"<", @"&gt;": @">", @"&quot;": @"\"", @"&#39;": @"'", @"&apos;": @"'"};
	for (NSString* k in entities) [out replaceOccurrencesOfString:k withString:entities[k] options:0 range:NSMakeRange(0, [out length])];
	// 数値文字参照
	NSRegularExpression* numeric = [NSRegularExpression regularExpressionWithPattern:@"&#(x?)([0-9a-fA-F]+);" options:0 error:nil];
	NSArray* matches = [numeric matchesInString:out options:0 range:NSMakeRange(0, [out length])];
	for (NSTextCheckingResult* m in [matches reverseObjectEnumerator]) {
		BOOL hex = [m rangeAtIndex:1].length > 0;
		NSString* digits = [out substringWithRange:[m rangeAtIndex:2]];
		unsigned long code = strtoul([digits UTF8String], NULL, hex ? 16 : 10);
		if (code == 0 || code > 0x10FFFF) continue;
		UTF32Char c = (UTF32Char)code;
		NSString* ch = [[NSString alloc] initWithBytes:&c length:4 encoding:NSUTF32LittleEndianStringEncoding];
		if (ch) [out replaceCharactersInRange:[m range] withString:ch];
	}
	[out replaceOccurrencesOfString:@"&amp;" withString:@"&" options:0 range:NSMakeRange(0, [out length])];
	return out;
}


#pragma mark Open / Build
-(instancetype) initWithDatabase:(sqlite3*)db path:(NSString*)path
{
	self = [super init];
	if (self) {
		_db = db;
		_path = [path copy];
	}
	return self;
}


-(void) dealloc
{
	[self close];
}


-(void) close
{
	if (_insertEntry) { sqlite3_finalize(_insertEntry); _insertEntry = NULL; }
	if (_insertKey) { sqlite3_finalize(_insertKey); _insertKey = NULL; }
	if (_insertFTS) { sqlite3_finalize(_insertFTS); _insertFTS = NULL; }
	if (_db) { sqlite3_close_v2(_db); _db = NULL; }
}


-(NSString*) path { return _path; }


+(nullable instancetype) openIndexAtPath:(NSString*)path
{
	if (![[NSFileManager defaultManager] fileExistsAtPath:path]) return nil;
	sqlite3* db = NULL;
	if (sqlite3_open_v2([path fileSystemRepresentation], &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, NULL) != SQLITE_OK) {
		if (db) sqlite3_close_v2(db);
		return nil;
	}
	DictionaryIndex* index = [[self alloc] initWithDatabase:db path:path];
	if ([[index metaValueForKey:@"schema"] intValue] != kIndexSchemaVersion || ![[index metaValueForKey:@"complete"] isEqualToString:@"1"]) {
		[index close];
		return nil;
	}
	return index;
}


static BOOL Exec(sqlite3* db, const char* sql, NSError** error)
{
	char* message = NULL;
	if (sqlite3_exec(db, sql, NULL, NULL, &message) != SQLITE_OK) {
		if (error) *error = [DictionaryImporter errorWithDescription:[NSString stringWithFormat:@"SQLite: %s", message ? message : "error"]];
		if (message) sqlite3_free(message);
		return NO;
	}
	return YES;
}


static NSDictionary* SourceSignature(NSString* sourcePath)
{
	if (!sourcePath) return @{};
	NSDictionary* attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:sourcePath error:nil];
	if (!attrs) return @{};
	return @{@"source": sourcePath,
			 @"size": [NSString stringWithFormat:@"%llu", [attrs fileSize]],
			 @"mtime": [NSString stringWithFormat:@"%.0f", [[attrs fileModificationDate] timeIntervalSince1970]]};
}


-(BOOL) isUpToDateForSource:(NSString*)sourcePath importerName:(NSString*)importerName
{
	NSDictionary* signature = SourceSignature(sourcePath);
	if ([signature count] == 0) return NO;
	for (NSString* key in signature) {
		if (![[self metaValueForKey:key] isEqualToString:signature[key]]) return NO;
	}
	return [[self metaValueForKey:@"importer"] isEqualToString:importerName];
}


+(nullable instancetype) buildIndexAtPath:(NSString*)path
								   source:(nullable NSString*)sourcePath
							 importerName:(NSString*)importerName
									title:(nullable NSString*)title
									build:(BOOL (^)(DictionaryIndex*, NSError**))build
									error:(NSError**)error
{
	NSString* temp = [path stringByAppendingFormat:@".%@.tmp", [[NSUUID UUID] UUIDString]];
	sqlite3* db = NULL;
	if (sqlite3_open_v2([temp fileSystemRepresentation], &db, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, NULL) != SQLITE_OK) {
		if (error) *error = [DictionaryImporter errorWithDescription:@"Could not create the index file."];
		if (db) sqlite3_close_v2(db);
		return nil;
	}
	DictionaryIndex* index = [[self alloc] initWithDatabase:db path:temp];
	BOOL ok = Exec(db,
		"PRAGMA journal_mode=OFF; PRAGMA synchronous=OFF; PRAGMA temp_store=MEMORY; PRAGMA cache_size=-65536;"
		"CREATE TABLE meta(k TEXT PRIMARY KEY, v TEXT);"
		"CREATE TABLE entries(id INTEGER PRIMARY KEY, headword TEXT NOT NULL, reading TEXT, body TEXT, type INTEGER NOT NULL DEFAULT 0, page INTEGER, offset INTEGER);"
		"CREATE TABLE keys(key TEXT NOT NULL, rkey TEXT NOT NULL, id INTEGER NOT NULL);"
		"CREATE VIRTUAL TABLE fts USING fts5(headword, text, tokenize='trigram');"
		"BEGIN;", error);
	ok = ok && sqlite3_prepare_v2(db, "INSERT INTO entries(id, headword, reading, body, type, page, offset) VALUES(?,?,?,?,?,?,?)", -1, &index->_insertEntry, NULL) == SQLITE_OK;
	ok = ok && sqlite3_prepare_v2(db, "INSERT INTO keys(key, rkey, id) VALUES(?,?,?)", -1, &index->_insertKey, NULL) == SQLITE_OK;
	ok = ok && sqlite3_prepare_v2(db, "INSERT INTO fts(rowid, headword, text) VALUES(?,?,?)", -1, &index->_insertFTS, NULL) == SQLITE_OK;
	index->_nextID = 1;

	NSError* buildError = nil;
	if (ok) {
		@try {
			ok = build(index, &buildError);
		} @catch (NSException* exception) {
			buildError = [DictionaryImporter errorWithDescription:[exception reason] ?: @"import failed"];
			ok = NO;
		}
	}

	if (ok) {
		NSMutableDictionary* meta = [SourceSignature(sourcePath) mutableCopy];
		meta[@"schema"] = [NSString stringWithFormat:@"%d", kIndexSchemaVersion];
		meta[@"importer"] = importerName;
		if (title) meta[@"title"] = title;
		if (index->_pendingDescription) meta[@"description"] = index->_pendingDescription;
		meta[@"count"] = [NSString stringWithFormat:@"%ld", (long)(index->_nextID - 1)];
		meta[@"complete"] = @"1";
		sqlite3_stmt* st = NULL;
		sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO meta(k, v) VALUES(?,?)", -1, &st, NULL);
		for (NSString* key in meta) {
			sqlite3_bind_text(st, 1, [key UTF8String], -1, SQLITE_TRANSIENT);
			sqlite3_bind_text(st, 2, [meta[key] UTF8String], -1, SQLITE_TRANSIENT);
			sqlite3_step(st);
			sqlite3_reset(st);
		}
		sqlite3_finalize(st);
		ok = Exec(db, "COMMIT; CREATE INDEX keys_key ON keys(key); CREATE INDEX keys_rkey ON keys(rkey);"
				  "INSERT INTO fts(fts) VALUES('optimize');", &buildError);
	}
	[index close];

	NSFileManager* fm = [NSFileManager defaultManager];
	if (!ok) {
		[fm removeItemAtPath:temp error:nil];
		if (error) *error = buildError;
		return nil;
	}
	[fm removeItemAtPath:path error:nil];
	if (![fm moveItemAtPath:temp toPath:path error:error]) {
		[fm removeItemAtPath:temp error:nil];
		return nil;
	}
	return [self openIndexAtPath:path];
}


#pragma mark Sink
-(BOOL) insertHeadword:(NSString*)headword reading:(NSString*)reading body:(NSString*)body type:(DictionaryBodyType)type
				  text:(NSString*)text page:(NSInteger)page offset:(NSInteger)offset
{
	if (!_insertEntry || [headword length] == 0) return YES;
	NSInteger entryID = _nextID++;

	sqlite3_bind_int64(_insertEntry, 1, entryID);
	sqlite3_bind_text(_insertEntry, 2, [headword UTF8String], -1, SQLITE_TRANSIENT);
	if ([reading length] > 0) sqlite3_bind_text(_insertEntry, 3, [reading UTF8String], -1, SQLITE_TRANSIENT);
	else sqlite3_bind_null(_insertEntry, 3);
	if (body) sqlite3_bind_text(_insertEntry, 4, [body UTF8String], -1, SQLITE_TRANSIENT);
	else sqlite3_bind_null(_insertEntry, 4);
	sqlite3_bind_int(_insertEntry, 5, (int)type);
	if (page >= 0) { sqlite3_bind_int64(_insertEntry, 6, page); sqlite3_bind_int64(_insertEntry, 7, offset); }
	else { sqlite3_bind_null(_insertEntry, 6); sqlite3_bind_null(_insertEntry, 7); }
	BOOL ok = (sqlite3_step(_insertEntry) == SQLITE_DONE);
	sqlite3_reset(_insertEntry);
	sqlite3_clear_bindings(_insertEntry);
	if (!ok) return YES;	// 1 項目の失敗では止めない

	NSMutableSet* keys = [NSMutableSet set];
	NSString* k1 = [DictionaryIndex normalizedKey:headword];
	if ([k1 length]) [keys addObject:k1];
	if ([reading length]) {
		NSString* k2 = [DictionaryIndex normalizedKey:reading];
		if ([k2 length]) [keys addObject:k2];
	}
	for (NSString* key in keys) {
		sqlite3_bind_text(_insertKey, 1, [key UTF8String], -1, SQLITE_TRANSIENT);
		sqlite3_bind_text(_insertKey, 2, [ReversedString(key) UTF8String], -1, SQLITE_TRANSIENT);
		sqlite3_bind_int64(_insertKey, 3, entryID);
		sqlite3_step(_insertKey);
		sqlite3_reset(_insertKey);
	}

	sqlite3_bind_int64(_insertFTS, 1, entryID);
	sqlite3_bind_text(_insertFTS, 2, [[DictionaryIndex normalizedKey:headword] UTF8String], -1, SQLITE_TRANSIENT);
	sqlite3_bind_text(_insertFTS, 3, [[DictionaryIndex normalizedKey:text ?: @""] UTF8String], -1, SQLITE_TRANSIENT);
	sqlite3_step(_insertFTS);
	sqlite3_reset(_insertFTS);
	return YES;
}


-(BOOL) addEntryWithHeadword:(NSString*)headword reading:(NSString*)reading body:(NSString*)body bodyType:(DictionaryBodyType)bodyType
{
	@autoreleasepool {
		NSString* plain = (bodyType == kDictionaryBodyHTML) ? [DictionaryIndex plainTextFromHTML:body] : body;
		return [self insertHeadword:headword reading:reading body:body type:bodyType text:plain page:-1 offset:0];
	}
}


-(BOOL) addEntryWithHeadword:(NSString*)headword text:(NSString*)text page:(NSInteger)page offset:(NSInteger)offset
{
	@autoreleasepool {
		return [self insertHeadword:headword reading:nil body:nil type:kDictionaryBodyPlainText text:text page:page offset:offset];
	}
}


-(void) setDictionaryDescription:(NSString*)description
{
	_pendingDescription = [description copy];
}


#pragma mark Meta
-(nullable NSString*) metaValueForKey:(NSString*)key
{
	if (!_db) return nil;
	sqlite3_stmt* st = NULL;
	NSString* value = nil;
	if (sqlite3_prepare_v2(_db, "SELECT v FROM meta WHERE k = ?", -1, &st, NULL) == SQLITE_OK) {
		sqlite3_bind_text(st, 1, [key UTF8String], -1, SQLITE_TRANSIENT);
		if (sqlite3_step(st) == SQLITE_ROW) {
			const unsigned char* t = sqlite3_column_text(st, 0);
			if (t) value = [NSString stringWithUTF8String:(const char*)t];
		}
	}
	sqlite3_finalize(st);
	return value;
}


-(nullable NSString*) title { return [self metaValueForKey:@"title"]; }
-(NSInteger) entryCount { return [[self metaValueForKey:@"count"] integerValue]; }


#pragma mark Search
-(NSArray<NSNumber*>*) idsWithSQL:(const char*)sql bind:(void (^)(sqlite3_stmt* st))bind limit:(NSInteger)limit
{
	NSMutableArray* result = [NSMutableArray array];
	if (!_db || limit <= 0) return result;
	sqlite3_stmt* st = NULL;
	if (sqlite3_prepare_v2(_db, sql, -1, &st, NULL) != SQLITE_OK) {
		NSLog(@"[DictionaryIndex] %s", sqlite3_errmsg(_db));
		return result;
	}
	bind(st);
	NSMutableSet* seen = [NSMutableSet set];
	while (sqlite3_step(st) == SQLITE_ROW && (NSInteger)[result count] < limit) {
		NSNumber* n = @(sqlite3_column_int64(st, 0));
		if (![seen containsObject:n]) { [seen addObject:n]; [result addObject:n]; }
	}
	sqlite3_finalize(st);
	return result;
}


-(NSArray<NSNumber*>*) prefixSearch:(NSString*)word column:(NSString*)column limit:(NSInteger)limit
{
	NSString* key = [DictionaryIndex normalizedKey:word];
	if ([column isEqualToString:@"rkey"]) key = ReversedString(key);
	if ([key length] == 0) return @[];
	NSString* upper = [key stringByAppendingString:@"\U0010FFFF"];
	NSString* sql = [NSString stringWithFormat:@"SELECT id FROM keys WHERE %@ >= ?1 AND %@ < ?2 ORDER BY %@, id LIMIT ?3", column, column, column];
	return [self idsWithSQL:[sql UTF8String] bind:^(sqlite3_stmt* st) {
		sqlite3_bind_text(st, 1, [key UTF8String], -1, SQLITE_TRANSIENT);
		sqlite3_bind_text(st, 2, [upper UTF8String], -1, SQLITE_TRANSIENT);
		sqlite3_bind_int64(st, 3, limit * 4);
	} limit:limit];
}


-(NSArray<NSNumber*>*) entryIDsWithPrefix:(NSString*)word limit:(NSInteger)limit
{
	return [self prefixSearch:word column:@"key" limit:limit];
}


-(NSArray<NSNumber*>*) entryIDsWithSuffix:(NSString*)word limit:(NSInteger)limit
{
	return [self prefixSearch:word column:@"rkey" limit:limit];
}


-(NSArray<NSNumber*>*) entryIDsExactlyMatching:(NSString*)word limit:(NSInteger)limit
{
	NSString* key = [DictionaryIndex normalizedKey:word];
	if ([key length] == 0) return @[];
	return [self idsWithSQL:"SELECT id FROM keys WHERE key = ?1 ORDER BY id LIMIT ?2" bind:^(sqlite3_stmt* st) {
		sqlite3_bind_text(st, 1, [key UTF8String], -1, SQLITE_TRANSIENT);
		sqlite3_bind_int64(st, 2, limit);
	} limit:limit];
}


-(NSArray<NSNumber*>*) entryIDsWithFullText:(NSString*)query limit:(NSInteger)limit
{
	// 空白で区切った語をすべて含む項目. 3 文字以上の語は trigram 索引で, 短い語は LIKE で調べる.
	NSArray* words = [[DictionaryIndex normalizedKey:query] componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	NSMutableArray* longWords = [NSMutableArray array];
	NSMutableArray* shortWords = [NSMutableArray array];
	for (NSString* w in words) {
		if ([w length] == 0) continue;
		if ([w length] >= 3) [longWords addObject:w]; else [shortWords addObject:w];
	}
	if ([longWords count] + [shortWords count] == 0) return @[];

	NSMutableString* sql = [NSMutableString stringWithString:@"SELECT rowid FROM fts WHERE "];
	NSMutableArray* params = [NSMutableArray array];
	if ([longWords count] > 0) {
		NSMutableArray* phrases = [NSMutableArray array];
		for (NSString* w in longWords) {
			[phrases addObject:[NSString stringWithFormat:@"\"%@\"", [w stringByReplacingOccurrencesOfString:@"\"" withString:@"\"\""]]];
		}
		[sql appendString:@"fts MATCH ?"];
		[params addObject:[phrases componentsJoinedByString:@" AND "]];
	}
	for (NSString* w in shortWords) {
		if ([params count] > 0) [sql appendString:@" AND "];
		[sql appendString:@"(headword LIKE ? ESCAPE '\\' OR text LIKE ? ESCAPE '\\')"];
		NSString* escaped = [[[w stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"]
							  stringByReplacingOccurrencesOfString:@"%" withString:@"\\%"]
							 stringByReplacingOccurrencesOfString:@"_" withString:@"\\_"];
		NSString* pattern = [NSString stringWithFormat:@"%%%@%%", escaped];
		[params addObject:pattern];
		[params addObject:pattern];
	}
	[sql appendString:@" LIMIT ?"];
	return [self idsWithSQL:[sql UTF8String] bind:^(sqlite3_stmt* st) {
		int i = 1;
		for (NSString* p in params) sqlite3_bind_text(st, i++, [p UTF8String], -1, SQLITE_TRANSIENT);
		sqlite3_bind_int64(st, i, limit);
	} limit:limit];
}


#pragma mark Entries
-(nullable NSString*) textColumn:(const char*)column forID:(NSInteger)entryID
{
	if (!_db) return nil;
	NSString* sql = [NSString stringWithFormat:@"SELECT %s FROM entries WHERE id = ?", column];
	sqlite3_stmt* st = NULL;
	NSString* value = nil;
	if (sqlite3_prepare_v2(_db, [sql UTF8String], -1, &st, NULL) == SQLITE_OK) {
		sqlite3_bind_int64(st, 1, entryID);
		if (sqlite3_step(st) == SQLITE_ROW) {
			const unsigned char* t = sqlite3_column_text(st, 0);
			if (t) value = [NSString stringWithUTF8String:(const char*)t];
		}
	}
	sqlite3_finalize(st);
	return value;
}


-(nullable NSString*) headwordForID:(NSInteger)entryID { return [self textColumn:"headword" forID:entryID]; }
-(nullable NSString*) readingForID:(NSInteger)entryID { return [self textColumn:"reading" forID:entryID]; }


-(nullable NSString*) bodyForID:(NSInteger)entryID type:(DictionaryBodyType*)type
{
	if (!_db) return nil;
	sqlite3_stmt* st = NULL;
	NSString* value = nil;
	if (sqlite3_prepare_v2(_db, "SELECT body, type FROM entries WHERE id = ?", -1, &st, NULL) == SQLITE_OK) {
		sqlite3_bind_int64(st, 1, entryID);
		if (sqlite3_step(st) == SQLITE_ROW) {
			const unsigned char* t = sqlite3_column_text(st, 0);
			if (t) value = [NSString stringWithUTF8String:(const char*)t];
			if (type) *type = (DictionaryBodyType)sqlite3_column_int(st, 1);
		}
	}
	sqlite3_finalize(st);
	return value;
}


-(BOOL) locationForID:(NSInteger)entryID page:(NSInteger*)page offset:(NSInteger*)offset
{
	if (!_db) return NO;
	sqlite3_stmt* st = NULL;
	BOOL found = NO;
	if (sqlite3_prepare_v2(_db, "SELECT page, offset FROM entries WHERE id = ? AND page IS NOT NULL", -1, &st, NULL) == SQLITE_OK) {
		sqlite3_bind_int64(st, 1, entryID);
		if (sqlite3_step(st) == SQLITE_ROW) {
			if (page) *page = sqlite3_column_int64(st, 0);
			if (offset) *offset = sqlite3_column_int64(st, 1);
			found = YES;
		}
	}
	sqlite3_finalize(st);
	return found;
}


-(NSInteger) neighbourOf:(NSInteger)entryID sql:(const char*)sql
{
	NSArray* ids = [self idsWithSQL:sql bind:^(sqlite3_stmt* st) { sqlite3_bind_int64(st, 1, entryID); } limit:1];
	return [ids count] ? [[ids firstObject] integerValue] : -1;
}


-(NSInteger) nextEntryID:(NSInteger)entryID
{
	return [self neighbourOf:entryID sql:"SELECT id FROM entries WHERE id > ? ORDER BY id LIMIT 1"];
}


-(NSInteger) previousEntryID:(NSInteger)entryID
{
	return [self neighbourOf:entryID sql:"SELECT id FROM entries WHERE id < ? ORDER BY id DESC LIMIT 1"];
}

@end
