//	PDICImporter.m
//	kotonoko
//
//	Reader for PDIC binary dictionaries.
//
//	Format sources (written from these descriptions; no code was copied):
//	 - TaN, "PDIC/Unicode辞書形式仕様書" 0.90 (2007), the official specification
//	   (http://pdic.la.coocan.jp/unicode/dic-spec.html; text at https://pdic4j.readthedocs.io/ja/latest/spec/pdicu-dic.html).
//	 - The PDIC author's dictionary library in PDIC for Android, https://github.com/tnishi0216/pdicroid
//	   (jni/dicLib/dic.h, dicdef.h, Dic.cpp, japa.cpp; jni/tnlib2/bocu1-core.cpp).
//	 - na2co3, "PDIC/Unicodeの辞書型式", https://gist.github.com/na2co3-ftw/407ede910f520c52ddcf0f4ece9e1210,
//	   and pdic-conv.js, https://github.com/na2co3-ftw/pdic-conv.
//	 - naoya_t, https://github.com/naoyat/pdic-cui-search (pdic/PDICHeader.h, PDICDatablock.cc: Hyper Ver.4/5 layout)
//	   and https://github.com/naoyat/perl-pdic-converter.
//	 - T. Kuroda, PDIC-Toolkit, https://github.com/miurahr/pdic-toolkit (lib/PDIC/*.pm: Hyper Ver.4 layout).
//	 - https://github.com/eb4j/pdic4j (Java reader).
//	 - M. Scherer and M. Davis, "BOCU-1: MIME-Compatible Unicode Compression", Unicode Technical Note #6.
//
//	Layout (all integers little-endian):
//	 header       header_size bytes (1024 in Ver.6, 256 in Ver.4/5); the first 256 bytes hold the fields below.
//	              +0x8C version (major.minor), +0x92 block_size, +0x94 index_block, +0x96 header_size,
//	              +0xA4 dicorder, +0xA5 dictype (0x08 BOCU-1, 0x10 UTF-16, 0x40 encrypted, 0x80 tree view),
//	              +0xA6 attrlen (always 1).
//	              Ver.5/6: +0xA7 os (0x20 = BOCU-1), +0xB6 index_blkbit, +0xB8 extheader, +0xC0 nindex2.
//	              Ver.4:   +0xAB os, +0xB6 extheader, +0xBE nindex2, +0xC6 index_blkbit.
//	 ext. header  extheader bytes.
//	 index        index_block * block_size bytes: nindex2 x { block number (2 bytes, 4 if index_blkbit),
//	              first headword of the block, NUL }. The order of the index is the order of the words.
//	 data         block n starts at header_size + extheader + index size + n * block_size. A block starts with
//	              a 16-bit count of physical blocks it occupies (0 = free block); bit 15 means 4-byte field lengths.
//	              Then fields, ended by a zero field length:
//	                Ver.5/6: { length, complen, attribute, headword tail, NUL, body }  length counts from the tail
//	                Ver.4:   { length, complen, headword tail, NUL, attribute, body }   length counts from the tail
//	              complen is the number of leading bytes shared with the previous headword of the same block.
//	              A headword may be "search key\tdisplay headword".
//	              Attribute 0x10: extended body = translation, NUL, items { type, data }, 0x80. Item type bits:
//	              low nibble 1 = example (用例), 2 = pronunciation (発音記号), 4 = link/object; 0x10 = data preceded
//	              by a 2-byte (4-byte in a block with 4-byte fields) size; 0x40 = compressed. Otherwise text + NUL.
//	              Without 0x10 the rest of the field is the translation (no NUL).
//

#import "PDICImporter.h"
#import <sys/stat.h>
#import <fcntl.h>
#import <unistd.h>

#pragma mark - BOCU-1 decoder (Unicode Technical Note #6)

#define BOCU1_ASCII_PREV		0x40
#define BOCU1_MIDDLE			0x90
#define BOCU1_RESET				0xFF
#define BOCU1_TRAIL_COUNT		243			// 0x21..0xFF and 20 C0 control bytes
#define BOCU1_TRAIL_BYTE_OFFSET	0x0D		// 0x21 - 20
#define BOCU1_REACH_POS_1		63
#define BOCU1_REACH_NEG_1		(-64)
#define BOCU1_REACH_POS_2		(BOCU1_REACH_POS_1 + 43 * BOCU1_TRAIL_COUNT)
#define BOCU1_REACH_NEG_2		(BOCU1_REACH_NEG_1 - 43 * BOCU1_TRAIL_COUNT)
#define BOCU1_REACH_POS_3		(BOCU1_REACH_POS_2 + 3 * BOCU1_TRAIL_COUNT * BOCU1_TRAIL_COUNT)
#define BOCU1_REACH_NEG_3		(BOCU1_REACH_NEG_2 - 3 * BOCU1_TRAIL_COUNT * BOCU1_TRAIL_COUNT)
#define BOCU1_START_POS_2		0xD0		// BOCU1_MIDDLE + BOCU1_REACH_POS_1 + 1
#define BOCU1_START_POS_3		0xFB		// + 43 two-byte leads
#define BOCU1_START_POS_4		0xFE		// + 3 three-byte leads
#define BOCU1_START_NEG_2		0x50		// BOCU1_MIDDLE + BOCU1_REACH_NEG_1
#define BOCU1_START_NEG_3		0x25		// - 43 two-byte leads
#define BOCU1_MIN				0x21

enum {
	kBOCU1End = -1,			// end of input, or a NUL byte
	kBOCU1Invalid = -2,		// malformed sequence
	kBOCU1NoOutput = -3		// state reset byte
};

// Trail byte values of the C0 controls that may be used as trail bytes (-1: not a trail byte).
static const int8_t kBOCU1ControlTrail[0x21] = {
	-1,  0,  1,  2,  3,  4,  5, -1, -1, -1, -1, -1, -1, -1, -1, -1,
	 6,  7,  8,  9, 10, 11, 12, 13, 14, 15, -1, -1, 16, 17, 18, 19,
	-1
};


static int32_t BOCU1Prev(int32_t c)
{
	if (c >= 0x3040 && c <= 0x309F) return 0x3070;									// Hiragana
	if (c >= 0x4E00 && c <= 0x9FA5) return 0x4E00 - BOCU1_REACH_NEG_2;				// CJK unified ideographs
	if (c >= 0xAC00 && c <= 0xD7A3) return (0xAC00 + 0xD7A3) / 2;					// Hangul syllables
	return (c & ~0x7F) + BOCU1_ASCII_PREV;											// middle of the 128-block
}


// Decodes one code point from s[*pos..n). Returns the code point or one of the kBOCU1... values.
// A trail byte that is not valid is left unread, so that decoding resynchronises on it.
static int32_t BOCU1Next(const uint8_t* s, size_t n, size_t* pos, int32_t* prev)
{
	if (*pos >= n) return kBOCU1End;
	uint8_t b = s[(*pos)++];
	if (b <= 0x20) {
		if (b == 0) { *pos = n; return kBOCU1End; }
		if (b != 0x20) *prev = BOCU1_ASCII_PREV;
		return b;
	}
	if (b == BOCU1_RESET) {
		*prev = BOCU1_ASCII_PREV;
		return kBOCU1NoOutput;
	}
	int32_t diff;
	int count;
	if (b >= BOCU1_START_NEG_2 && b < BOCU1_START_POS_2) {
		diff = (int32_t)b - BOCU1_MIDDLE;
		count = 0;
	} else if (b >= BOCU1_START_POS_2) {
		if (b < BOCU1_START_POS_3) {
			diff = ((int32_t)b - BOCU1_START_POS_2) * BOCU1_TRAIL_COUNT + BOCU1_REACH_POS_1 + 1;
			count = 1;
		} else if (b < BOCU1_START_POS_4) {
			diff = ((int32_t)b - BOCU1_START_POS_3) * BOCU1_TRAIL_COUNT * BOCU1_TRAIL_COUNT + BOCU1_REACH_POS_2 + 1;
			count = 2;
		} else {
			diff = BOCU1_REACH_POS_3 + 1;
			count = 3;
		}
	} else {
		if (b >= BOCU1_START_NEG_3) {
			diff = ((int32_t)b - BOCU1_START_NEG_2) * BOCU1_TRAIL_COUNT + BOCU1_REACH_NEG_1;
			count = 1;
		} else if (b > BOCU1_MIN) {
			diff = ((int32_t)b - BOCU1_START_NEG_3) * BOCU1_TRAIL_COUNT * BOCU1_TRAIL_COUNT + BOCU1_REACH_NEG_2;
			count = 2;
		} else {
			diff = -BOCU1_TRAIL_COUNT * BOCU1_TRAIL_COUNT * BOCU1_TRAIL_COUNT + BOCU1_REACH_NEG_3;
			count = 3;
		}
	}
	for (; count > 0; count--) {
		if (*pos >= n) {
			*prev = BOCU1_ASCII_PREV;
			return kBOCU1Invalid;
		}
		uint8_t t = s[*pos];
		int32_t value;
		if (t <= 0x20) {
			value = kBOCU1ControlTrail[t];
			if (value < 0) {
				*prev = BOCU1_ASCII_PREV;
				return kBOCU1Invalid;
			}
		} else {
			value = (int32_t)t - BOCU1_TRAIL_BYTE_OFFSET;
		}
		(*pos)++;
		diff += value * (count == 3 ? BOCU1_TRAIL_COUNT * BOCU1_TRAIL_COUNT : count == 2 ? BOCU1_TRAIL_COUNT : 1);
	}
	int32_t c = *prev + diff;
	if (c < 0 || c > 0x10FFFF) {
		*prev = BOCU1_ASCII_PREV;
		return kBOCU1Invalid;
	}
	*prev = BOCU1Prev(c);
	return c;
}


// Decodes BOCU-1 into UTF-16 and returns the number of units. dst must have room for 2 * n units.
// Decoding stops at a NUL byte. Malformed sequences, U+0000 and surrogate code points become U+FFFD.
static size_t BOCU1DecodeUTF16(const uint8_t* s, size_t n, unichar* dst)
{
	size_t pos = 0, length = 0;
	int32_t prev = BOCU1_ASCII_PREV;
	for (;;) {
		int32_t c = BOCU1Next(s, n, &pos, &prev);
		if (c == kBOCU1End) break;
		if (c == kBOCU1NoOutput) continue;
		if (c == kBOCU1Invalid || c == 0 || (c >= 0xD800 && c <= 0xDFFF)) c = 0xFFFD;
		if (c >= 0x10000) {
			c -= 0x10000;
			dst[length++] = (unichar)(0xD800 + (c >> 10));
			dst[length++] = (unichar)(0xDC00 + (c & 0x3FF));
		} else {
			dst[length++] = (unichar)c;
		}
	}
	return length;
}


#pragma mark - Header

enum { kPDICHeaderFieldsSize = 256 };		// the header fields occupy the first 256 bytes

typedef NS_ENUM(NSInteger, PDICTextEncoding) {
	PDICTextEncodingBOCU1,
	PDICTextEncodingShiftJIS,
	PDICTextEncodingEUCJP
};

typedef struct {
	int major;
	uint16_t version;
	uint8_t dictype;
	uint32_t blockSize;
	uint32_t blockNumberSize;		// 2 or 4 bytes per block number in the index
	uint32_t indexCount;			// nindex2
	BOOL attributeFirst;			// Ver.5 and later: the attribute byte precedes the headword
	BOOL encrypted;
	PDICTextEncoding encoding;
	uint64_t indexOffset;
	uint64_t indexSize;
	uint64_t dataOffset;
} PDICHeader;


static inline uint16_t PDICRead16(const uint8_t* p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static inline uint32_t PDICRead32(const uint8_t* p)
{
	return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}


// Checks the first 256 bytes of a file of fileSize bytes. Returns nil if they are a supported PDIC header
// (filling *out), otherwise the reason. Encrypted dictionaries pass; out->encrypted tells.
static NSString* PDICParseHeader(const uint8_t* h, uint64_t fileSize, PDICHeader* out)
{
	if (fileSize < kPDICHeaderFieldsSize) return @"the file is too short";
	uint16_t version = PDICRead16(h + 0x8C);
	int major = version >> 8;
	if (major < 4 || major > 6) return [NSString stringWithFormat:@"unsupported dictionary version 0x%04X", version];

	uint32_t blockSize = PDICRead16(h + 0x92);
	uint32_t indexBlocks = PDICRead16(h + 0x94);
	uint32_t headerSize = PDICRead16(h + 0x96);
	uint8_t dicorder = h[0xA4];
	uint8_t dictype = h[0xA5];
	uint8_t attrlen = h[0xA6];
	uint8_t os, blkbit;
	uint32_t extHeader, indexCount;
	if (major == 4) {
		// Hyper PDIC Ver.4 (NEWDIC3): olenumber at 0xA7 shifts the following fields
		os = h[0xAB];
		extHeader = PDICRead32(h + 0xB6);
		indexCount = PDICRead32(h + 0xBE);
		blkbit = h[0xC6];
	} else {
		os = h[0xA7];
		blkbit = h[0xB6];
		extHeader = PDICRead32(h + 0xB8);
		indexCount = PDICRead32(h + 0xC0);
	}

	if (attrlen != 1) return @"invalid attribute length";
	if (blockSize < 256 || (blockSize & (blockSize - 1)) != 0) return @"invalid block size";
	if (headerSize < kPDICHeaderFieldsSize || headerSize % 256 != 0) return @"invalid header size";
	if (dicorder > 3) return @"invalid word order";
	uint32_t blockNumberSize;
	if (blkbit == 0) blockNumberSize = 2;
	else if (blkbit == 1 || (major == 4 && blkbit == 0xFF)) blockNumberSize = 4;
	else return @"invalid index block number size";
	if (dictype & 0x80) return @"tree-view dictionaries are not supported";

	PDICTextEncoding encoding;
	if (major >= 5 && os == 0x20) {
		if (dictype & 0x10) return @"UTF-16 dictionaries are not supported";
		encoding = PDICTextEncodingBOCU1;
	} else if (major == 6) {
		return @"unsupported character encoding";
	} else if (dictype & 0x18) {
		return @"Unicode (UTF-16) dictionaries are not supported";
	} else if (os <= 0x02) {
		encoding = PDICTextEncodingShiftJIS;			// DOS/Windows, Mac, UNIX Shift_JIS
	} else if (os == 0x03) {
		encoding = PDICTextEncodingEUCJP;
	} else {
		return @"unsupported character encoding";
	}

	uint64_t indexOffset = (uint64_t)headerSize + extHeader;
	uint64_t indexSize = (uint64_t)indexBlocks * blockSize;
	uint64_t dataOffset = indexOffset + indexSize;
	if (dataOffset > fileSize) return @"the index lies outside the file";
	// every index element takes at least a block number and a NUL
	if (indexCount > indexSize / (blockNumberSize + 1)) return @"invalid number of index elements";

	if (out) {
		out->major = major;
		out->version = version;
		out->dictype = dictype;
		out->blockSize = blockSize;
		out->blockNumberSize = blockNumberSize;
		out->indexCount = indexCount;
		out->attributeFirst = (major >= 5);
		out->encrypted = (dictype & 0x40) != 0;
		out->encoding = encoding;
		out->indexOffset = indexOffset;
		out->indexSize = indexSize;
		out->dataOffset = dataOffset;
	}
	return nil;
}


// Reads the first 256 bytes of a regular file without blocking on special files.
static BOOL PDICReadHeaderBytes(NSString* path, uint8_t* header, uint64_t* fileSize)
{
	const char* fsPath = [path fileSystemRepresentation];
	struct stat st;
	if (!fsPath || stat(fsPath, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size < (off_t)kPDICHeaderFieldsSize) return NO;
	int fd = open(fsPath, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
	if (fd < 0) return NO;
	BOOL ok = (fstat(fd, &st) == 0 && S_ISREG(st.st_mode) && st.st_size >= (off_t)kPDICHeaderFieldsSize
			   && pread(fd, header, kPDICHeaderFieldsSize, 0) == (ssize_t)kPDICHeaderFieldsSize);
	close(fd);
	if (ok) *fileSize = (uint64_t)st.st_size;
	return ok;
}


#pragma mark - Text

static NSString* PDICDecodeLegacy(const uint8_t* p, size_t n, CFStringEncoding encoding)
{
	if (n == 0) return @"";
	CFStringRef s = CFStringCreateWithBytes(kCFAllocatorDefault, p, (CFIndex)n, encoding, false);
	if (s) return (__bridge_transfer NSString*)s;
	// malformed text: decode character by character, replacing what cannot be decoded
	NSMutableString* m = [NSMutableString stringWithCapacity:n];
	static const size_t tries[] = {2, 1, 3};
	size_t i = 0;
	while (i < n) {
		if (p[i] < 0x80) {
			unichar c = p[i++];
			CFStringAppendCharacters((__bridge CFMutableStringRef)m, &c, 1);
			continue;
		}
		BOOL done = NO;
		for (size_t t = 0; t < sizeof(tries) / sizeof(tries[0]) && !done; t++) {
			if (tries[t] > n - i) continue;
			CFStringRef piece = CFStringCreateWithBytes(kCFAllocatorDefault, p + i, (CFIndex)tries[t], encoding, false);
			if (piece) {
				CFStringAppend((__bridge CFMutableStringRef)m, piece);
				CFRelease(piece);
				i += tries[t];
				done = YES;
			}
		}
		if (!done) {
			[m appendString:@"�"];
			i++;
		}
	}
	return m;
}


// "\r\n" and "\r" become "\n"; trailing line breaks are removed.
static NSString* PDICNormaliseLines(NSString* s)
{
	if ([s rangeOfString:@"\r"].location != NSNotFound) {
		NSMutableString* m = [s mutableCopy];
		[m replaceOccurrencesOfString:@"\r\n" withString:@"\n" options:NSLiteralSearch range:NSMakeRange(0, [m length])];
		[m replaceOccurrencesOfString:@"\r" withString:@"\n" options:NSLiteralSearch range:NSMakeRange(0, [m length])];
		s = m;
	}
	NSUInteger end = [s length];
	while (end > 0 && [s characterAtIndex:end - 1] == '\n') end--;
	return end < [s length] ? [s substringToIndex:end] : s;
}


#pragma mark - Reader

typedef NS_ENUM(NSInteger, PDICStatus) {
	PDICStatusOK,
	PDICStatusCancelled,
	PDICStatusFailed
};

typedef struct {
	const PDICHeader* header;
	uint8_t* word;				// headword bytes of the current field (the prefix source for the next one)
	size_t wordLength;
	size_t wordCapacity;
	unichar* chars;				// BOCU-1 decoding buffer
	size_t charCapacity;
	NSUInteger skippedCompressed;
} PDICReader;


// Returns a buffer of at least `needed` elements (buffer itself when it is large enough), or NULL when memory
// runs out; buffer then stays valid and is still owned by the caller.
static void* PDICGrow(void* buffer, size_t* capacity, size_t needed, size_t elementSize)
{
	if (buffer && needed <= *capacity) return buffer;
	size_t newCapacity = MAX(needed, MAX(*capacity * 2, (size_t)1024));
	if (newCapacity > SIZE_MAX / elementSize) return NULL;
	void* p = realloc(buffer, newCapacity * elementSize);
	if (p) *capacity = newCapacity;
	return p;
}


// Decodes text up to the first NUL. Returns nil only when memory runs out.
static NSString* PDICDecodeText(PDICReader* r, const uint8_t* p, size_t n)
{
	const uint8_t* nul = memchr(p, 0, n);
	if (nul) n = (size_t)(nul - p);
	if (n == 0) return @"";
	switch (r->header->encoding) {
		case PDICTextEncodingBOCU1: {
			unichar* chars = (n > SIZE_MAX / 2) ? NULL : PDICGrow(r->chars, &r->charCapacity, 2 * n, sizeof(unichar));
			if (!chars) return nil;
			r->chars = chars;
			size_t length = BOCU1DecodeUTF16(p, n, r->chars);
			return [[NSString alloc] initWithCharacters:r->chars length:length];
		}
		case PDICTextEncodingShiftJIS:
			return PDICDecodeLegacy(p, n, kCFStringEncodingDOSJapanese);
		case PDICTextEncodingEUCJP:
			return PDICDecodeLegacy(p, n, kCFStringEncodingEUC_JP);
	}
	return nil;
}


#define PDIC_FAIL(...) do { if (failure) *failure = [NSString stringWithFormat:__VA_ARGS__]; return PDICStatusFailed; } while (0)

// Parses the body that follows the headword: [q, end).
static PDICStatus PDICReadBody(PDICReader* r, const uint8_t* q, const uint8_t* end, uint8_t attribute, BOOL longFields,
							   NSString** translation, NSMutableArray* examples, NSMutableArray* pronunciations,
							   uint32_t blockNumber, NSString** failure)
{
	if (!(attribute & 0x10)) {
		*translation = PDICDecodeText(r, q, (size_t)(end - q));
		if (!*translation) PDIC_FAIL(@"out of memory");
		return PDICStatusOK;
	}
	// extended body: translation, NUL, items, 0x80
	const uint8_t* nul = memchr(q, 0, (size_t)(end - q));
	*translation = PDICDecodeText(r, q, (size_t)((nul ? nul : end) - q));
	if (!*translation) PDIC_FAIL(@"out of memory");
	q = nul ? nul + 1 : end;
	const size_t sizeBytes = longFields ? 4 : 2;
	while (q < end) {
		uint8_t type = *q++;
		if (type & 0x80) break;											// end of the extension
		uint8_t kind = type & 0x0F;
		NSMutableArray* target = (kind == 0x01) ? examples : (kind == 0x02) ? pronunciations : nil;
		if (type & 0x10) {
			// sized data: links, objects, sounds, images, compressed text
			if ((size_t)(end - q) < sizeBytes) PDIC_FAIL(@"truncated extension in data block %u", blockNumber);
			uint32_t size = longFields ? PDICRead32(q) : PDICRead16(q);
			q += sizeBytes;
			if (size > (size_t)(end - q)) PDIC_FAIL(@"extension overruns its field in data block %u", blockNumber);
			if (target && !(type & 0x40)) {
				NSString* text = PDICDecodeText(r, q, size);
				if (!text) PDIC_FAIL(@"out of memory");
				[target addObject:text];
			} else if (target) {
				r->skippedCompressed++;									// compressed text (RangeCoder) is not decoded
			}
			q += size;
		} else if (target) {
			const uint8_t* stop = memchr(q, 0, (size_t)(end - q));
			if (!stop) stop = end;
			NSString* text = PDICDecodeText(r, q, (size_t)(stop - q));
			if (!text) PDIC_FAIL(@"out of memory");
			[target addObject:text];
			q = (stop < end) ? stop + 1 : end;
		} else {
			break;	// unknown item without a size: its length is unknown, so stop here as PDIC itself does
		}
	}
	return PDICStatusOK;
}


static NSString* PDICJoinBody(NSString* translation, NSArray* examples, NSArray* pronunciations)
{
	NSMutableArray* parts = [NSMutableArray arrayWithCapacity:1 + [examples count] + [pronunciations count]];
	for (NSString* part in @[@[translation], examples, pronunciations]) {
		for (NSString* s in (NSArray*)part) {
			NSString* t = PDICNormaliseLines(s);
			if ([t length]) [parts addObject:t];
		}
	}
	return [parts componentsJoinedByString:@"\n"];
}


// Reads the fields of one data block. block points to the block count; length is the whole block length.
static PDICStatus PDICReadBlock(PDICReader* r, const uint8_t* block, size_t length, BOOL longFields, uint32_t blockNumber,
								id<DictionaryEntrySink> sink, NSString** failure)
{
	const PDICHeader* h = r->header;
	const size_t lengthBytes = longFields ? 4 : 2;
	const size_t fieldHeader = h->attributeFirst ? 2 : 1;		// complen (+ attribute)
	const uint8_t* p = block + 2;
	const uint8_t* end = block + length;
	r->wordLength = 0;

	while ((size_t)(end - p) >= lengthBytes) {
		uint32_t fieldLength = longFields ? PDICRead32(p) : PDICRead16(p);
		p += lengthBytes;
		if (fieldLength == 0) break;
		if ((size_t)(end - p) < fieldHeader) PDIC_FAIL(@"truncated field in data block %u", blockNumber);
		uint8_t complen = p[0];
		uint8_t attribute = h->attributeFirst ? p[1] : 0;
		const uint8_t* start = p + fieldHeader;
		if (fieldLength > (size_t)(end - start)) PDIC_FAIL(@"a field overruns data block %u", blockNumber);
		const uint8_t* next = start + fieldLength;

		// headword: shared prefix of the previous headword + stored tail
		const uint8_t* nul = memchr(start, 0, fieldLength);
		if (!nul) PDIC_FAIL(@"unterminated headword in data block %u", blockNumber);
		size_t tail = (size_t)(nul - start);
		if (complen > r->wordLength) PDIC_FAIL(@"invalid headword compression in data block %u", blockNumber);
		uint8_t* grown = PDICGrow(r->word, &r->wordCapacity, complen + tail, 1);
		if (!grown) PDIC_FAIL(@"out of memory");
		r->word = grown;
		memcpy(r->word + complen, start, tail);
		r->wordLength = complen + tail;
		const uint8_t* q = nul + 1;
		if (!h->attributeFirst) {
			if (q >= next) PDIC_FAIL(@"missing word attribute in data block %u", blockNumber);
			attribute = *q++;
		}
		p = next;
		if (h->major >= 6 && attribute == 0xFF) continue;				// reference entry (abolished in Ver.6.10)

		// The failure message must outlive the pool, so it is kept in a strong variable declared outside it.
		NSString* problem = nil;
		PDICStatus status = PDICStatusOK;
		@autoreleasepool {
			NSString* translation = nil;
			NSMutableArray* examples = [NSMutableArray array];
			NSMutableArray* pronunciations = [NSMutableArray array];
			status = PDICReadBody(r, q, next, attribute, longFields, &translation, examples, pronunciations, blockNumber, &problem);
			NSString* word = (status == PDICStatusOK) ? PDICDecodeText(r, r->word, r->wordLength) : nil;
			if (status == PDICStatusOK && !word) {
				status = PDICStatusFailed;
				problem = @"out of memory";
			}
			if (status == PDICStatusOK) {
				NSString* headword = word;
				NSString* reading = nil;
				NSRange tab = [word rangeOfString:@"\t"];
				if (tab.location != NSNotFound) {
					// "search key\tdisplay headword"
					NSString* key = [word substringToIndex:tab.location];
					headword = [word substringFromIndex:NSMaxRange(tab)];
					if ([headword length] == 0) headword = key;
					else if ([key length] && ![key isEqualToString:headword]) reading = key;
				}
				if ([headword length]
					&& ![sink addEntryWithHeadword:headword reading:reading
											   body:PDICJoinBody(translation, examples, pronunciations)
										   bodyType:kDictionaryBodyPlainText]) {
					status = PDICStatusCancelled;
				}
			}
		}
		if (status != PDICStatusOK) {
			if (failure) *failure = problem;
			return status;
		}
	}
	return PDICStatusOK;
}


#pragma mark - PDICImporter

@implementation PDICImporter

+(BOOL) canImportPath:(NSString*)path
{
	if (![[[path pathExtension] lowercaseString] isEqualToString:@"dic"]) return NO;
	uint8_t header[kPDICHeaderFieldsSize];
	uint64_t fileSize = 0;
	if (!PDICReadHeaderBytes(path, header, &fileSize)) return NO;
	return PDICParseHeader(header, fileSize, NULL) == nil;
}


+(NSString*) titleForPath:(NSString*)path
{
	uint8_t header[kPDICHeaderFieldsSize];
	uint64_t fileSize = 0;
	PDICHeader h;
	if (PDICReadHeaderBytes(path, header, &fileSize) && PDICParseHeader(header, fileSize, &h) == nil) {
		// dictitle: 40 bytes at +0x64, in the dictionary's encoding (unused and empty in current PDIC)
		const uint8_t* title = header + 0x64;
		const uint8_t* nul = memchr(title, 0, 40);
		size_t n = nul ? (size_t)(nul - title) : 40;
		NSString* s = nil;
		if (n > 0) {
			if (h.encoding == PDICTextEncodingBOCU1) {
				unichar chars[80];
				s = [NSString stringWithCharacters:chars length:BOCU1DecodeUTF16(title, n, chars)];
			} else {
				s = PDICDecodeLegacy(title, n, h.encoding == PDICTextEncodingEUCJP ? kCFStringEncodingEUC_JP : kCFStringEncodingDOSJapanese);
			}
		}
		s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		if ([s length]
			&& [s rangeOfString:@"�"].location == NSNotFound
			&& [s rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location == NSNotFound
			&& [s rangeOfCharacterFromSet:[NSCharacterSet alphanumericCharacterSet]].location != NSNotFound) {
			return s;
		}
	}
	return [super titleForPath:path];
}


+(NSString*) formatName { return @"PDIC"; }


-(BOOL) importPath:(NSString*)path
		  intoSink:(id<DictionaryEntrySink>)sink
		  progress:(void (^)(double))progress
			 error:(NSError**)error
{
	Class cls = [self class];
	const char* fsPath = [path fileSystemRepresentation];
	struct stat st;
	if (!fsPath || stat(fsPath, &st) != 0 || !S_ISREG(st.st_mode)) {
		if (error) *error = [cls errorWithDescription:@"The PDIC dictionary file could not be opened."];
		return NO;
	}
	NSError* readError = nil;
	NSData* data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:&readError];
	if (!data) {
		if (error) *error = readError ?: [cls errorWithDescription:@"The PDIC dictionary file could not be read."];
		return NO;
	}
	const uint8_t* bytes = [data bytes];
	const uint64_t size = [data length];

	PDICHeader h;
	NSString* reason = (size < kPDICHeaderFieldsSize) ? @"the file is too short" : PDICParseHeader(bytes, size, &h);
	if (reason) {
		if (error) *error = [cls errorWithDescription:[NSString stringWithFormat:@"This is not a supported PDIC dictionary (%@).", reason]];
		return NO;
	}
	if (h.encrypted) {
		if (error) *error = [cls errorWithDescription:@"This PDIC dictionary is encrypted. Encrypted PDIC dictionaries cannot be imported; "
												   @"export it from PDIC without encryption and try again."];
		return NO;
	}

	const uint64_t physicalBlocks = (size - h.dataOffset) / h.blockSize;
	uint8_t* used = calloc((size_t)(physicalBlocks / 8) + 1, 1);		// guards against blocks listed twice
	PDICReader reader = { .header = &h };
	PDICStatus status = PDICStatusOK;
	NSString* failure = nil;

	const uint8_t* ip = bytes + h.indexOffset;
	const uint8_t* indexEnd = ip + h.indexSize;
	if (!used) {
		status = PDICStatusFailed;
		failure = @"out of memory";
	}
	for (uint32_t i = 0; i < h.indexCount && status == PDICStatusOK; i++) {
		if ((size_t)(indexEnd - ip) < h.blockNumberSize) { status = PDICStatusFailed; failure = @"the index is truncated"; break; }
		uint32_t blockNumber = (h.blockNumberSize == 4) ? PDICRead32(ip) : PDICRead16(ip);
		ip += h.blockNumberSize;
		const uint8_t* nul = memchr(ip, 0, (size_t)(indexEnd - ip));
		if (!nul) { status = PDICStatusFailed; failure = @"the index is truncated"; break; }
		ip = nul + 1;

		if (blockNumber >= physicalBlocks) {
			status = PDICStatusFailed;
			failure = [NSString stringWithFormat:@"data block %u lies outside the file", blockNumber];
			break;
		}
		const uint8_t* block = bytes + h.dataOffset + (uint64_t)blockNumber * h.blockSize;
		uint16_t count = PDICRead16(block);
		uint32_t blocks = count & 0x7FFF;
		if (blocks == 0) continue;										// free block: nothing to read
		if (blocks > physicalBlocks - blockNumber) {
			status = PDICStatusFailed;
			failure = [NSString stringWithFormat:@"data block %u extends beyond the end of the file", blockNumber];
			break;
		}
		for (uint64_t b = blockNumber; b < (uint64_t)blockNumber + blocks; b++) {
			if (used[b >> 3] & (1u << (b & 7))) {
				status = PDICStatusFailed;
				failure = [NSString stringWithFormat:@"data block %u is used twice", blockNumber];
				break;
			}
			used[b >> 3] |= (uint8_t)(1u << (b & 7));
		}
		if (status != PDICStatusOK) break;

		status = PDICReadBlock(&reader, block, (size_t)blocks * h.blockSize, (count & 0x8000) != 0, blockNumber, sink, &failure);
		if (progress && (i & 63) == 63) progress((double)(i + 1) / (double)h.indexCount);
	}

	free(used);
	free(reader.word);
	free(reader.chars);
	if (reader.skippedCompressed) NSLog(@"[PDIC] %lu compressed example/pronunciation fields were skipped", (unsigned long)reader.skippedCompressed);

	if (status == PDICStatusCancelled) {
		if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
		return NO;
	}
	if (status == PDICStatusFailed) {
		if (error) *error = [cls errorWithDescription:[NSString stringWithFormat:@"The PDIC dictionary is damaged (%@).", failure ?: @"unknown error"]];
		return NO;
	}
	if (progress) progress(1.0);
	return YES;
}

@end
