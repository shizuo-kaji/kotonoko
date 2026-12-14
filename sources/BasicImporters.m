//	BasicImporters.m
//	kotonoko
//

#import <zlib.h>
#import "BasicImporters.h"

#pragma mark - Helpers

static NSString* EscapeHTML(NSString* s)
{
	if (!s) return @"";
	NSMutableString* m = [s mutableCopy];
	[m replaceOccurrencesOfString:@"&" withString:@"&amp;" options:0 range:NSMakeRange(0, [m length])];
	[m replaceOccurrencesOfString:@"<" withString:@"&lt;" options:0 range:NSMakeRange(0, [m length])];
	[m replaceOccurrencesOfString:@">" withString:@"&gt;" options:0 range:NSMakeRange(0, [m length])];
	[m replaceOccurrencesOfString:@"\"" withString:@"&quot;" options:0 range:NSMakeRange(0, [m length])];
	return m;
}


static NSString* PlainToHTML(NSString* s)
{
	return [EscapeHTML(s) stringByReplacingOccurrencesOfString:@"\n" withString:@"<br>"];
}


static NSStringEncoding CP932Encoding(void)
{
	return CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingDOSJapanese);
}


NSStringEncoding DetectTextEncoding(NSData* sample)
{
	const unsigned char* b = [sample bytes];
	NSUInteger n = [sample length];
	if (n >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) return NSUTF8StringEncoding;
	if (n >= 2 && b[0] == 0xFF && b[1] == 0xFE) return NSUTF16LittleEndianStringEncoding;
	if (n >= 2 && b[0] == 0xFE && b[1] == 0xFF) return NSUTF16BigEndianStringEncoding;
	// UTF-8 として正しいか (末尾の切れた文字は許す)
	NSUInteger i = 0;
	BOOL ascii = YES;
	while (i < n) {
		unsigned char c = b[i];
		if (c < 0x80) { i++; continue; }
		ascii = NO;
		NSUInteger len = (c >= 0xF0 && c <= 0xF4) ? 4 : (c >= 0xE0) ? 3 : (c >= 0xC2 && c <= 0xDF) ? 2 : 0;
		if (len == 0) return CP932Encoding();
		if (i + len > n) break;
		for (NSUInteger k = 1; k < len; k++) {
			if ((b[i + k] & 0xC0) != 0x80) return CP932Encoding();
		}
		i += len;
	}
	return ascii ? NSUTF8StringEncoding : NSUTF8StringEncoding;
}


static NSData* ReadHead(NSString* path, NSUInteger length)
{
	NSFileHandle* fh = [NSFileHandle fileHandleForReadingAtPath:path];
	if (!fh) return nil;
	NSData* data = [fh readDataOfLength:length];
	[fh closeFile];
	return data;
}


static BOOL IsRegularFile(NSString* path)
{
	BOOL dir = NO;
	return [[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&dir] && !dir;
}


// 行ごとに呼び出す (UTF-16 と 8 ビット系の両方). block が NO を返すと中止.
static BOOL EnumerateLines(NSData* data, NSStringEncoding encoding, void (^progress)(double), BOOL (^block)(NSString* line))
{
	const unsigned char* bytes = [data bytes];
	NSUInteger length = [data length];
	BOOL utf16 = (encoding == NSUTF16LittleEndianStringEncoding || encoding == NSUTF16BigEndianStringEncoding || encoding == NSUTF16StringEncoding);
	BOOL little = (encoding != NSUTF16BigEndianStringEncoding);
	NSUInteger start = 0;
	// BOM を飛ばす
	if (!utf16 && length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF) start = 3;
	if (utf16 && length >= 2 && ((bytes[0] == 0xFF && bytes[1] == 0xFE) || (bytes[0] == 0xFE && bytes[1] == 0xFF))) start = 2;
	NSStringEncoding lineEncoding = utf16 ? (little ? NSUTF16LittleEndianStringEncoding : NSUTF16BigEndianStringEncoding) : encoding;
	NSUInteger lastReport = 0;
	NSUInteger i = start;
	while (i < length) {
		NSUInteger end = i;
		if (utf16) {
			while (end + 1 < length) {
				unichar c = little ? (bytes[end] | (bytes[end + 1] << 8)) : ((bytes[end] << 8) | bytes[end + 1]);
				if (c == '\n') break;
				end += 2;
			}
			if (end + 1 >= length) end = length;
		} else {
			const unsigned char* p = memchr(bytes + i, '\n', length - i);
			end = p ? (NSUInteger)(p - bytes) : length;
		}
		NSUInteger lineEnd = end;
		// 行末の \r を落とす
		if (utf16) {
			if (lineEnd >= i + 2) {
				unichar c = little ? (bytes[lineEnd - 2] | (bytes[lineEnd - 1] << 8)) : ((bytes[lineEnd - 2] << 8) | bytes[lineEnd - 1]);
				if (c == '\r') lineEnd -= 2;
			}
		} else if (lineEnd > i && bytes[lineEnd - 1] == '\r') {
			lineEnd--;
		}
		@autoreleasepool {
			NSString* line = [[NSString alloc] initWithBytes:bytes + i length:lineEnd - i encoding:lineEncoding];
			if (!line && !utf16) line = [[NSString alloc] initWithBytes:bytes + i length:lineEnd - i encoding:NSISOLatin1StringEncoding];
			if (line && !block(line)) return NO;
		}
		i = end + (utf16 ? 2 : 1);
		if (progress && i - lastReport > (1 << 20)) { lastReport = i; progress((double)i / (double)length); }
	}
	return YES;
}


#pragma mark - StarDict

@implementation StarDictImporter

static NSDictionary* ReadIfo(NSString* path)
{
	NSString* text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
	if (![text hasPrefix:@"StarDict's dict ifo file"]) return nil;
	NSMutableDictionary* info = [NSMutableDictionary dictionary];
	for (NSString* line in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
		NSRange eq = [line rangeOfString:@"="];
		if (eq.location == NSNotFound) continue;
		info[[[line substringToIndex:eq.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]]] = [line substringFromIndex:NSMaxRange(eq)];
	}
	return info;
}


static NSString* Sibling(NSString* ifoPath, NSArray* extensions)
{
	NSString* base = [ifoPath stringByDeletingPathExtension];
	for (NSString* ext in extensions) {
		NSString* p = [base stringByAppendingString:ext];
		if (IsRegularFile(p)) return p;
	}
	return nil;
}


static NSData* InflateGzip(NSData* data, NSError** error)
{
	if ([data length] < 18) return data;
	const unsigned char* b = [data bytes];
	if (b[0] != 0x1F || b[1] != 0x8B) return data;	// gzip ではない
	z_stream zs;
	memset(&zs, 0, sizeof(zs));
	if (inflateInit2(&zs, 16 + MAX_WBITS) != Z_OK) return nil;
	NSMutableData* out = [NSMutableData dataWithCapacity:[data length] * 3];
	zs.next_in = (Bytef*)b;
	zs.avail_in = (uInt)MIN([data length], (NSUInteger)UINT_MAX);
	unsigned char buffer[1 << 16];
	int ret = Z_OK;
	do {
		zs.next_out = buffer;
		zs.avail_out = sizeof(buffer);
		ret = inflate(&zs, Z_NO_FLUSH);
		if (ret != Z_OK && ret != Z_STREAM_END) {
			inflateEnd(&zs);
			if (error) *error = [DictionaryImporter errorWithDescription:@"Could not decompress a StarDict file."];
			return nil;
		}
		[out appendBytes:buffer length:sizeof(buffer) - zs.avail_out];
		// dictzip などで複数のメンバーが連結されている場合
		if (ret == Z_STREAM_END && zs.avail_in > 0) {
			inflateReset(&zs);
			ret = Z_OK;
		}
	} while (ret != Z_STREAM_END);
	inflateEnd(&zs);
	return out;
}


static NSString* XDXFToHTML(NSString* s)
{
	NSString* (^re)(NSString*, NSString*, NSString*) = ^NSString*(NSString* str, NSString* pattern, NSString* template) {
		NSRegularExpression* r = [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionDotMatchesLineSeparators error:nil];
		return [r stringByReplacingMatchesInString:str options:0 range:NSMakeRange(0, [str length]) withTemplate:template];
	};
	s = re(s, @"<kref>(.*?)</kref>", @"<a href=\"bword://$1\">$1</a>");
	s = re(s, @"<k>(.*?)</k>", @"<b>$1</b>");
	s = re(s, @"<(ex|abr|abbr|i|c)( [^>]*)?>", @"<i>");
	s = re(s, @"</(ex|abr|abbr|c)>", @"</i>");
	s = re(s, @"<tr>(.*?)</tr>", @"[$1]");
	s = re(s, @"</?(blockquote|def|dtrn|co|gr|pos|rref|iref|sr|deftext|categ)( [^>]*)?>", @"");
	return [s stringByReplacingOccurrencesOfString:@"\n" withString:@"<br>"];
}


// 1 つのフィールドを HTML にする
static NSString* FieldToHTML(char type, NSString* text)
{
	switch (type) {
		case 'h': case 'g': return text;
		case 'x': return XDXFToHTML(text);
		case 't': return [NSString stringWithFormat:@"[%@]", EscapeHTML(text)];
		default:  return PlainToHTML(text);
	}
}


static NSString* DecodeStarDictData(const unsigned char* p, NSUInteger size, NSString* sameTypeSequence)
{
	NSMutableArray* parts = [NSMutableArray array];
	NSUInteger pos = 0;
	if ([sameTypeSequence length] > 0) {
		NSUInteger count = [sameTypeSequence length];
		for (NSUInteger k = 0; k < count && pos <= size; k++) {
			char type = (char)[sameTypeSequence characterAtIndex:k];
			BOOL last = (k == count - 1);
			if (islower((unsigned char)type)) {
				NSUInteger end = pos;
				if (last) end = size;
				else { while (end < size && p[end] != 0) end++; }
				NSString* t = [[NSString alloc] initWithBytes:p + pos length:end - pos encoding:NSUTF8StringEncoding];
				if (t) [parts addObject:FieldToHTML(type, t)];
				pos = end + 1;
			} else {
				NSUInteger len = size - pos;
				if (!last) {
					if (pos + 4 > size) break;
					len = ((NSUInteger)p[pos] << 24) | (p[pos + 1] << 16) | (p[pos + 2] << 8) | p[pos + 3];
					pos += 4;
				}
				pos += len;	// 画像・音声などは表示しない
			}
		}
	} else {
		while (pos < size) {
			char type = (char)p[pos++];
			if (islower((unsigned char)type)) {
				NSUInteger end = pos;
				while (end < size && p[end] != 0) end++;
				NSString* t = [[NSString alloc] initWithBytes:p + pos length:end - pos encoding:NSUTF8StringEncoding];
				if (t) [parts addObject:FieldToHTML(type, t)];
				pos = end + 1;
			} else {
				if (pos + 4 > size) break;
				NSUInteger len = ((NSUInteger)p[pos] << 24) | (p[pos + 1] << 16) | (p[pos + 2] << 8) | p[pos + 3];
				pos += 4 + len;
			}
		}
	}
	return [parts componentsJoinedByString:@"<br>"];
}


+(BOOL) canImportPath:(NSString*)path
{
	if (![[[path pathExtension] lowercaseString] isEqualToString:@"ifo"] || !IsRegularFile(path)) return NO;
	NSData* head = ReadHead(path, 64);
	NSString* s = [[NSString alloc] initWithData:head encoding:NSUTF8StringEncoding];
	return [s hasPrefix:@"StarDict's dict ifo file"]
		&& Sibling(path, @[@".idx", @".idx.gz", @".IDX"]) && Sibling(path, @[@".dict", @".dict.dz", @".DICT", @".DICT.DZ"]);
}


+(NSString*) titleForPath:(NSString*)path
{
	NSString* name = ReadIfo(path)[@"bookname"];
	return [name length] ? name : [super titleForPath:path];
}


+(NSString*) formatName { return @"StarDict"; }


-(BOOL) importPath:(NSString*)path intoSink:(id<DictionaryEntrySink>)sink progress:(void (^)(double))progress error:(NSError**)error
{
	NSDictionary* info = ReadIfo(path);
	if (!info) { if (error) *error = [DictionaryImporter errorWithDescription:@"Invalid .ifo file."]; return NO; }
	if ([info[@"description"] length] && [sink respondsToSelector:@selector(setDictionaryDescription:)]) [sink setDictionaryDescription:info[@"description"]];

	NSData* idx = InflateGzip([NSData dataWithContentsOfFile:Sibling(path, @[@".idx", @".idx.gz", @".IDX"]) options:NSDataReadingMappedIfSafe error:error], error);
	if (!idx) return NO;
	NSString* dictPath = Sibling(path, @[@".dict", @".dict.dz", @".DICT", @".DICT.DZ"]);
	NSData* dict = InflateGzip([NSData dataWithContentsOfFile:dictPath options:NSDataReadingMappedIfSafe error:error], error);
	if (!dict) return NO;

	BOOL offset64 = [info[@"idxoffsetbits"] intValue] == 64;
	NSString* sameType = info[@"sametypesequence"];
	const unsigned char* ib = [idx bytes];
	const unsigned char* db = [dict bytes];
	NSUInteger ilen = [idx length], dlen = [dict length];
	NSUInteger pos = 0, lastReport = 0;
	NSMutableArray* headwords = [NSMutableArray array];	// .syn 用

	while (pos < ilen) {
		const unsigned char* z = memchr(ib + pos, 0, ilen - pos);
		if (!z) break;
		NSUInteger wlen = z - (ib + pos);
		NSString* word = [[NSString alloc] initWithBytes:ib + pos length:wlen encoding:NSUTF8StringEncoding];
		pos += wlen + 1;
		NSUInteger need = offset64 ? 12 : 8;
		if (pos + need > ilen) break;
		uint64_t offset = 0;
		for (int k = 0; k < (offset64 ? 8 : 4); k++) offset = (offset << 8) | ib[pos + k];
		pos += offset64 ? 8 : 4;
		uint32_t size = (ib[pos] << 24) | (ib[pos + 1] << 16) | (ib[pos + 2] << 8) | ib[pos + 3];
		pos += 4;
		[headwords addObject:word ?: @""];
		if (!word || offset + size > dlen) continue;
		@autoreleasepool {
			NSString* body = DecodeStarDictData(db + offset, size, sameType);
			if (![sink addEntryWithHeadword:word reading:nil body:body bodyType:kDictionaryBodyHTML]) return NO;
		}
		if (progress && pos - lastReport > 65536) { lastReport = pos; progress(0.9 * pos / ilen); }
	}

	// 同義語 (.syn): 見出しから元の項目へのリンクとして加える
	NSString* synPath = Sibling(path, @[@".syn", @".SYN"]);
	if (synPath) {
		NSData* syn = [NSData dataWithContentsOfFile:synPath options:NSDataReadingMappedIfSafe error:nil];
		const unsigned char* sb = [syn bytes];
		NSUInteger slen = [syn length];
		pos = 0;
		while (pos < slen) {
			const unsigned char* z = memchr(sb + pos, 0, slen - pos);
			if (!z || (NSUInteger)(z - sb) + 5 > slen) break;
			NSUInteger wlen = z - (sb + pos);
			NSString* word = [[NSString alloc] initWithBytes:sb + pos length:wlen encoding:NSUTF8StringEncoding];
			pos += wlen + 1;
			uint32_t index = (sb[pos] << 24) | (sb[pos + 1] << 16) | (sb[pos + 2] << 8) | sb[pos + 3];
			pos += 4;
			if (word && index < [headwords count]) {
				NSString* target = headwords[index];
				NSString* body = [NSString stringWithFormat:@"→ <a href=\"bword://%@\">%@</a>",
								  [target stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLPathAllowedCharacterSet]], EscapeHTML(target)];
				if (![sink addEntryWithHeadword:word reading:nil body:body bodyType:kDictionaryBodyHTML]) return NO;
			}
		}
	}
	if (progress) progress(1.0);
	return YES;
}

@end


#pragma mark - Eijiro text

@implementation EijiroTextImporter

static NSString* FirstLine(NSString* path, NSStringEncoding* encodingOut)
{
	NSData* head = ReadHead(path, 4096);
	if ([head length] == 0) return nil;
	NSStringEncoding encoding = DetectTextEncoding(head);
	if (encodingOut) *encodingOut = encoding;
	__block NSString* first = nil;
	EnumerateLines(head, encoding, nil, ^BOOL(NSString* line) {
		NSString* t = [line stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
		if ([t length] == 0) return YES;
		first = t;
		return NO;
	});
	return first;
}


+(BOOL) canImportPath:(NSString*)path
{
	if (![[[path pathExtension] lowercaseString] isEqualToString:@"txt"] || !IsRegularFile(path)) return NO;
	NSString* first = FirstLine(path, NULL);
	return [first hasPrefix:@"■"] && [first rangeOfString:@" : "].location != NSNotFound;
}


+(NSString*) formatName { return NSLocalizedString(@"Eijiro text", @"Eijiro text format"); }


// 本文中の記号を読みやすくする
static NSString* FormatEijiroBody(NSString* text, NSString** readingOut)
{
	NSMutableString* s = [text mutableCopy];
	// 和英の読み 【@】よみ
	NSRange at = [s rangeOfString:@"【@】"];
	if (at.location != NSNotFound) {
		NSUInteger end = NSMaxRange(at);
		while (end < [s length]) {
			unichar c = [s characterAtIndex:end];
			if (c == 0x3001 || c == 0x3010 || c == 0x25C6 || c == 0x25A0 || c == ' ') break;	// 、【◆■
			end++;
		}
		if (readingOut && end > NSMaxRange(at)) *readingOut = [s substringWithRange:NSMakeRange(NSMaxRange(at), end - NSMaxRange(at))];
		[s deleteCharactersInRange:NSMakeRange(at.location, end - at.location)];
	}
	[s replaceOccurrencesOfString:@"■・" withString:@"\n　・" options:0 range:NSMakeRange(0, [s length])];
	return s;
}


-(BOOL) importPath:(NSString*)path intoSink:(id<DictionaryEntrySink>)sink progress:(void (^)(double))progress error:(NSError**)error
{
	NSData* data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:error];
	if (!data) return NO;
	NSStringEncoding encoding = DetectTextEncoding([data subdataWithRange:NSMakeRange(0, MIN((NSUInteger)65536, [data length]))]);

	__block NSString* currentHeadword = nil;
	__block NSString* currentReading = nil;
	__block NSMutableArray* lines = [NSMutableArray array];
	__block BOOL cancelled = NO;

	BOOL (^flush)(void) = ^BOOL {
		if ([currentHeadword length] && [lines count]) {
			if (![sink addEntryWithHeadword:currentHeadword reading:currentReading body:[lines componentsJoinedByString:@"\n"] bodyType:kDictionaryBodyPlainText]) {
				cancelled = YES;
				return NO;
			}
		}
		lines = [NSMutableArray array];
		currentReading = nil;
		return YES;
	};

	EnumerateLines(data, encoding, progress, ^BOOL(NSString* line) {
		if (![line hasPrefix:@"■"]) return YES;
		NSRange sep = [line rangeOfString:@" : "];
		if (sep.location == NSNotFound) return YES;
		NSString* left = [line substringWithRange:NSMakeRange(1, sep.location - 1)];
		NSString* right = [line substringFromIndex:NSMaxRange(sep)];
		NSString* headword = left;
		NSString* label = nil;
		NSRange brace = [left rangeOfString:@"  {"];
		if (brace.location == NSNotFound) brace = [left rangeOfString:@" {"];
		if (brace.location != NSNotFound) {
			headword = [left substringToIndex:brace.location];
			label = [[left substringFromIndex:brace.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
		}
		headword = [headword stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
		if (![headword isEqualToString:currentHeadword]) {
			if (!flush()) return NO;
			currentHeadword = headword;
		}
		NSString* reading = nil;
		NSString* body = FormatEijiroBody(right, &reading);
		if (reading && !currentReading) currentReading = reading;
		[lines addObject:label ? [NSString stringWithFormat:@"%@ %@", label, body] : body];
		return YES;
	});
	if (!cancelled) flush();
	if (progress) progress(1.0);
	return !cancelled;
}

@end


#pragma mark - PDIC one-line text

@implementation PDICLineTextImporter

+(BOOL) canImportPath:(NSString*)path
{
	if (![[[path pathExtension] lowercaseString] isEqualToString:@"txt"] || !IsRegularFile(path)) return NO;
	NSString* first = FirstLine(path, NULL);
	return [first rangeOfString:@" /// "].location != NSNotFound;
}


+(NSString*) formatName { return NSLocalizedString(@"PDIC one-line text", @"PDIC one-line text format"); }


-(BOOL) importPath:(NSString*)path intoSink:(id<DictionaryEntrySink>)sink progress:(void (^)(double))progress error:(NSError**)error
{
	NSData* data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:error];
	if (!data) return NO;
	NSStringEncoding encoding = DetectTextEncoding([data subdataWithRange:NSMakeRange(0, MIN((NSUInteger)65536, [data length]))]);
	__block BOOL cancelled = NO;
	EnumerateLines(data, encoding, progress, ^BOOL(NSString* line) {
		NSRange sep = [line rangeOfString:@" /// "];
		if (sep.location == NSNotFound) return YES;
		NSString* headword = [[line substringToIndex:sep.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
		NSString* body = [[line substringFromIndex:NSMaxRange(sep)] stringByReplacingOccurrencesOfString:@" \\ " withString:@"\n"];
		NSString* reading = nil;
		// 見出しが「表示用\t検索用」になっている場合
		NSRange tab = [headword rangeOfString:@"\t"];
		if (tab.location != NSNotFound) {
			reading = [headword substringToIndex:tab.location];
			headword = [headword substringFromIndex:NSMaxRange(tab)];
		}
		if (![sink addEntryWithHeadword:headword reading:reading body:body bodyType:kDictionaryBodyPlainText]) {
			cancelled = YES;
			return NO;
		}
		return YES;
	});
	if (progress) progress(1.0);
	return !cancelled;
}

@end


#pragma mark - Zip

@interface MiniZipReader () {
	NSData* _data;
	NSMutableDictionary* _entries;	// name -> @[method, compressedSize, size, localOffset]
}
@end

@implementation MiniZipReader

static uint16_t LE16(const unsigned char* p) { return p[0] | (p[1] << 8); }
static uint32_t LE32(const unsigned char* p) { return p[0] | (p[1] << 8) | (p[2] << 16) | ((uint32_t)p[3] << 24); }

-(instancetype) initWithPath:(NSString*)path error:(NSError**)error
{
	self = [super init];
	if (!self) return nil;
	_data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:error];
	if (!_data) return nil;
	const unsigned char* b = [_data bytes];
	NSUInteger n = [_data length];
	if (n < 22) { if (error) *error = [DictionaryImporter errorWithDescription:@"Not a zip file."]; return nil; }
	// End of central directory を末尾から探す
	NSInteger eocd = -1;
	NSUInteger lower = (n > 65557) ? n - 65557 : 0;
	for (NSInteger i = (NSInteger)n - 22; i >= (NSInteger)lower; i--) {
		if (LE32(b + i) == 0x06054b50) { eocd = i; break; }
	}
	if (eocd < 0) { if (error) *error = [DictionaryImporter errorWithDescription:@"Not a zip file."]; return nil; }
	NSUInteger count = LE16(b + eocd + 10);
	NSUInteger cdOffset = LE32(b + eocd + 16);
	_entries = [NSMutableDictionary dictionary];
	NSUInteger p = cdOffset;
	for (NSUInteger k = 0; k < count; k++) {
		if (p + 46 > n || LE32(b + p) != 0x02014b50) break;
		uint16_t method = LE16(b + p + 10);
		uint32_t csize = LE32(b + p + 20), usize = LE32(b + p + 24);
		uint16_t nameLen = LE16(b + p + 28), extraLen = LE16(b + p + 30), commentLen = LE16(b + p + 32);
		uint32_t local = LE32(b + p + 42);
		if (p + 46 + nameLen > n) break;
		NSString* name = [[NSString alloc] initWithBytes:b + p + 46 length:nameLen encoding:NSUTF8StringEncoding]
			?: [[NSString alloc] initWithBytes:b + p + 46 length:nameLen encoding:CP932Encoding()];
		if (name) _entries[name] = @[@(method), @(csize), @(usize), @(local)];
		p += 46 + nameLen + extraLen + commentLen;
	}
	return self;
}


-(NSArray<NSString*>*) fileNames
{
	return [[_entries allKeys] sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}


-(NSData*) dataForFile:(NSString*)name error:(NSError**)error
{
	NSArray* e = _entries[name];
	if (!e) return nil;
	const unsigned char* b = [_data bytes];
	NSUInteger n = [_data length];
	uint16_t method = [e[0] unsignedShortValue];
	NSUInteger csize = [e[1] unsignedIntegerValue], usize = [e[2] unsignedIntegerValue], local = [e[3] unsignedIntegerValue];
	if (local + 30 > n || LE32(b + local) != 0x04034b50) { if (error) *error = [DictionaryImporter errorWithDescription:@"Broken zip file."]; return nil; }
	NSUInteger start = local + 30 + LE16(b + local + 26) + LE16(b + local + 28);
	if (start + csize > n) { if (error) *error = [DictionaryImporter errorWithDescription:@"Broken zip file."]; return nil; }
	if (method == 0) return [_data subdataWithRange:NSMakeRange(start, csize)];
	if (method != 8) { if (error) *error = [DictionaryImporter errorWithDescription:@"Unsupported zip compression."]; return nil; }
	NSMutableData* out = [NSMutableData dataWithLength:usize];
	z_stream zs;
	memset(&zs, 0, sizeof(zs));
	if (inflateInit2(&zs, -MAX_WBITS) != Z_OK) return nil;
	zs.next_in = (Bytef*)(b + start);
	zs.avail_in = (uInt)csize;
	zs.next_out = [out mutableBytes];
	zs.avail_out = (uInt)usize;
	int ret = inflate(&zs, Z_FINISH);
	inflateEnd(&zs);
	if (ret != Z_STREAM_END) { if (error) *error = [DictionaryImporter errorWithDescription:@"Could not decompress a zip entry."]; return nil; }
	[out setLength:zs.total_out];
	return out;
}

@end


#pragma mark - Yomitan

@implementation YomitanImporter

+(BOOL) canImportPath:(NSString*)path
{
	if (![[[path pathExtension] lowercaseString] isEqualToString:@"zip"] || !IsRegularFile(path)) return NO;
	MiniZipReader* zip = [[MiniZipReader alloc] initWithPath:path error:nil];
	if (![[zip fileNames] containsObject:@"index.json"]) return NO;
	for (NSString* name in [zip fileNames]) {
		if ([name hasPrefix:@"term_bank_"] || [name hasPrefix:@"kanji_bank_"]) return YES;
	}
	return NO;
}


static NSDictionary* YomitanIndex(NSString* path)
{
	MiniZipReader* zip = [[MiniZipReader alloc] initWithPath:path error:nil];
	NSData* data = [zip dataForFile:@"index.json" error:nil];
	id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
	return [json isKindOfClass:[NSDictionary class]] ? json : nil;
}


+(NSString*) titleForPath:(NSString*)path
{
	NSString* title = YomitanIndex(path)[@"title"];
	return [title isKindOfClass:[NSString class]] && [title length] ? title : [super titleForPath:path];
}


+(NSString*) formatName { return @"Yomitan"; }


// 構造化コンテンツ (structured-content) を HTML にする
static void AppendStructuredContent(NSMutableString* html, id node)
{
	if ([node isKindOfClass:[NSString class]]) {
		[html appendString:PlainToHTML(node)];
	} else if ([node isKindOfClass:[NSArray class]]) {
		for (id child in node) AppendStructuredContent(html, child);
	} else if ([node isKindOfClass:[NSDictionary class]]) {
		NSString* tag = node[@"tag"];
		if (![tag isKindOfClass:[NSString class]]) { AppendStructuredContent(html, node[@"content"]); return; }
		static NSSet* allowed = nil;
		if (!allowed) allowed = [NSSet setWithArray:@[@"div", @"span", @"ol", @"ul", @"li", @"table", @"thead", @"tbody", @"tfoot", @"tr", @"td", @"th",
													  @"ruby", @"rt", @"rp", @"i", @"b", @"em", @"strong", @"sup", @"sub", @"details", @"summary", @"p"]];
		if ([tag isEqualToString:@"br"]) { [html appendString:@"<br>"]; return; }
		if ([tag isEqualToString:@"img"]) return;
		if ([tag isEqualToString:@"a"]) {
			NSString* href = node[@"href"];
			NSString* target = @"";
			if ([href isKindOfClass:[NSString class]]) {
				// 辞書内リンク "?query=語" を検索語にする
				NSURLComponents* c = [NSURLComponents componentsWithString:href];
				for (NSURLQueryItem* q in [c queryItems]) if ([q.name isEqualToString:@"query"]) target = q.value ?: @"";
				if ([target length] == 0 && [href hasPrefix:@"http"]) target = href;
			}
			if ([target hasPrefix:@"http"]) [html appendFormat:@"<a href=\"%@\">", EscapeHTML(target)];
			else [html appendFormat:@"<a href=\"entry://%@\">", EscapeHTML([target stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLPathAllowedCharacterSet]] ?: @"")];
			AppendStructuredContent(html, node[@"content"]);
			[html appendString:@"</a>"];
			return;
		}
		NSString* t = [allowed containsObject:tag] ? tag : @"span";
		if ([t isEqualToString:@"details"]) t = @"div";
		if ([t isEqualToString:@"summary"]) t = @"b";
		[html appendFormat:@"<%@>", t];
		AppendStructuredContent(html, node[@"content"]);
		[html appendFormat:@"</%@>", t];
	}
}


static NSString* GlossaryToHTML(NSArray* glossary)
{
	NSMutableArray* items = [NSMutableArray array];
	for (id g in glossary) {
		NSMutableString* html = [NSMutableString string];
		if ([g isKindOfClass:[NSString class]]) {
			[html appendString:PlainToHTML(g)];
		} else if ([g isKindOfClass:[NSDictionary class]]) {
			NSString* type = g[@"type"];
			if ([type isEqual:@"text"] && [g[@"text"] isKindOfClass:[NSString class]]) [html appendString:PlainToHTML(g[@"text"])];
			else if ([type isEqual:@"structured-content"]) AppendStructuredContent(html, g[@"content"]);
		} else if ([g isKindOfClass:[NSArray class]]) {
			// 活用形 [原形, [活用の説明]]
			if ([g count] >= 1 && [g[0] isKindOfClass:[NSString class]]) [html appendFormat:@"→ <a href=\"entry://%@\">%@</a>",
				[g[0] stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLPathAllowedCharacterSet]], EscapeHTML(g[0])];
		}
		if ([html length]) [items addObject:html];
	}
	if ([items count] == 1) return items[0];
	NSMutableString* list = [NSMutableString stringWithString:@"<ol>"];
	for (NSString* item in items) [list appendFormat:@"<li>%@</li>", item];
	[list appendString:@"</ol>"];
	return list;
}


-(BOOL) importPath:(NSString*)path intoSink:(id<DictionaryEntrySink>)sink progress:(void (^)(double))progress error:(NSError**)error
{
	MiniZipReader* zip = [[MiniZipReader alloc] initWithPath:path error:error];
	if (!zip) return NO;
	NSDictionary* index = YomitanIndex(path);
	NSString* description = [index[@"description"] isKindOfClass:[NSString class]] ? index[@"description"] : nil;
	if ([index[@"attribution"] isKindOfClass:[NSString class]]) description = [NSString stringWithFormat:@"%@\n%@", description ?: @"", index[@"attribution"]];
	if ([description length] && [sink respondsToSelector:@selector(setDictionaryDescription:)]) [sink setDictionaryDescription:PlainToHTML(description)];
	NSInteger format = [index[@"format"] ?: index[@"version"] integerValue];
	NSArray* names = [zip fileNames];
	NSArray* banks = [names filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'term_bank_' OR SELF BEGINSWITH 'kanji_bank_'"]];
	NSUInteger done = 0;
	for (NSString* name in banks) {
		@autoreleasepool {
			NSData* data = [zip dataForFile:name error:error];
			if (!data) return NO;
			id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
			if (![json isKindOfClass:[NSArray class]]) return NO;
			BOOL kanji = [name hasPrefix:@"kanji_bank_"];
			for (id row in json) {
				if (![row isKindOfClass:[NSArray class]] || [row count] < 2) continue;
				NSString* body = nil;
				NSString* headword = row[0];
				NSString* reading = nil;
				if (![headword isKindOfClass:[NSString class]]) continue;
				if (kanji) {
					// [文字, 音読み, 訓読み, タグ, 意味[], 統計{}]
					NSString* on = [row[1] isKindOfClass:[NSString class]] ? row[1] : @"";
					NSString* kun = ([row count] > 2 && [row[2] isKindOfClass:[NSString class]]) ? row[2] : @"";
					NSArray* meanings = ([row count] > 4 && [row[4] isKindOfClass:[NSArray class]]) ? row[4] : @[];
					NSMutableString* html = [NSMutableString string];
					if ([on length]) [html appendFormat:@"音: %@<br>", EscapeHTML(on)];
					if ([kun length]) [html appendFormat:@"訓: %@<br>", EscapeHTML(kun)];
					[html appendString:GlossaryToHTML(meanings)];
					body = html;
				} else {
					reading = [row[1] isKindOfClass:[NSString class]] ? row[1] : nil;
					NSArray* glossary = nil;
					if (format >= 3 && [row count] > 5 && [row[5] isKindOfClass:[NSArray class]]) {
						glossary = row[5];
					} else if ([row count] > 5) {
						glossary = [row subarrayWithRange:NSMakeRange(5, [row count] - 5)];
					} else {
						glossary = @[];
					}
					NSString* tags = ([row count] > 2 && [row[2] isKindOfClass:[NSString class]]) ? row[2] : @"";
					body = [tags length] ? [NSString stringWithFormat:@"<i>%@</i><br>%@", EscapeHTML(tags), GlossaryToHTML(glossary)] : GlossaryToHTML(glossary);
				}
				if ([reading isEqualToString:headword]) reading = nil;
				if (![sink addEntryWithHeadword:headword reading:reading body:body bodyType:kDictionaryBodyHTML]) return NO;
			}
		}
		done++;
		if (progress) progress((double)done / MAX((NSUInteger)1, [banks count]));
	}
	return YES;
}

@end
