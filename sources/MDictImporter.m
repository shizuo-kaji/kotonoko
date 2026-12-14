//	MDictImporter.m
//	kotonoko
//
//	MDict (.mdx) 形式の読み込み．
//	形式は readmdict.py (Xiaoqiang Wang) と mdict-analysis による解析に従う．
//	LZO1X の展開と RIPEMD-128 は外部ライブラリを使わずにここで実装する．
//
//	ファイルの構成 (数値はビッグエンディアンで，v1.2 は 4 バイト，v2.0 は 8 バイト):
//	  ヘッダー  : 長さ (4) + UTF-16LE の属性文字列 + Adler-32 (4，リトルエンディアン)
//	  見出し部  : ブロック数，項目数，[v2: 索引の展開後の長さ]，索引の長さ，ブロックの合計の長さ，
//	              [v2: ここまでの Adler-32 (4)]，索引，見出しブロック
//	  本文部    : ブロック数，項目数，索引の長さ，ブロックの合計の長さ，
//	              (圧縮後の長さ，展開後の長さ) × ブロック数，本文ブロック
//	  各ブロック: 圧縮形式 (4，0 = 無し，1 = LZO，2 = zlib) + 展開後の Adler-32 (4) + データ
//

#import "MDictImporter.h"
#import <zlib.h>
#import <sys/stat.h>
#import <string.h>

#pragma mark - 上限

// 壊れたファイルで巨大な領域を確保しないための上限
static const uint64_t kMDMaxHeaderLength	= 16ull << 20;		// ヘッダー
static const uint64_t kMDMaxIndexLength		= 256ull << 20;		// 見出しと本文の索引
static const uint64_t kMDMaxBlockLength		= 256ull << 20;		// 展開後の 1 ブロック
static const uint64_t kMDMaxRecordLength	= 256ull << 20;		// 1 項目の本文
static const uint64_t kMDMaxKeywordBytes	= 2ull << 30;		// 見出しの合計
static const uint64_t kMDMaxExpansion		= 1100;				// 展開率 (zlib は最大で約 1032 倍，LZO は約 255 倍)
static const uint64_t kMDProbeLength		= 64 * 1024;		// canImportPath で読むヘッダーの長さ

#define MD_MAX_COMPRESSED_BLOCK (kMDMaxBlockLength + (kMDMaxBlockLength >> 3) + 4096)

#pragma mark - バイト列

static inline uint32_t MDBE32(const uint8_t* p)
{
	return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

static inline uint32_t MDLE32(const uint8_t* p)
{
	return ((uint32_t)p[3] << 24) | ((uint32_t)p[2] << 16) | ((uint32_t)p[1] << 8) | (uint32_t)p[0];
}

// メモリ上のバイト列を前から読む
typedef struct {
	const uint8_t* bytes;
	size_t length;
	size_t position;
} MDCursor;

static BOOL MDCursorSkip(MDCursor* c, uint64_t n)
{
	if (n > c->length - c->position) return NO;
	c->position += (size_t)n;
	return YES;
}

// width バイトのビッグエンディアンの数
static BOOL MDCursorNumber(MDCursor* c, unsigned width, uint64_t* value)
{
	if (width > c->length - c->position) return NO;
	const uint8_t* p = c->bytes + c->position;
	uint64_t v = 0;
	for (unsigned i = 0; i < width; i++) v = (v << 8) | p[i];
	c->position += width;
	*value = v;
	return YES;
}

static uint32_t MDAdler32(const uint8_t* p, size_t length)
{
	uLong a = adler32(0L, Z_NULL, 0);
	while (length > 0) {
		uInt n = length > 0x40000000 ? 0x40000000 : (uInt)length;
		a = adler32(a, p, n);
		p += n;
		length -= n;
	}
	return (uint32_t)a;
}

static void MDSetError(NSError** error, NSString* message)
{
	if (error) *error = [DictionaryImporter errorWithDescription:message];
}

static void MDSetCorrupt(NSError** error, NSString* detail)
{
	MDSetError(error, [NSString stringWithFormat:@"The MDict file is corrupt (%@).", detail]);
}


#pragma mark - LZO1X

// LZO1X の展開 (lzo1x_decompress_safe と同じ解釈)．入出力の範囲はすべて確かめる．
// 成功すると 0 を返し，*outLength に展開した長さを入れる．
enum {
	MDLZOOK					= 0,
	MDLZOInputOverrun		= -4,
	MDLZOOutputOverrun		= -5,
	MDLZOLookbehindOverrun	= -6
};

static int MDLZO1XDecompress(const uint8_t* in, size_t inLength, uint8_t* out, size_t outCapacity, size_t* outLength)
{
	size_t ip = 0, op = 0, t = 0, next = 0, state = 0, distance = 0;
	*outLength = 0;

#define MD_NEED_IP(x)	do { if (inLength - ip < (size_t)(x)) return MDLZOInputOverrun; } while (0)
#define MD_NEED_OP(x)	do { if (outCapacity - op < (size_t)(x)) return MDLZOOutputOverrun; } while (0)
	// 長さの延長: 0 のバイトはそれぞれ 255，最後のバイトと base を足す
#define MD_LONG_LENGTH(base) do { \
		size_t zeros_ = 0; \
		MD_NEED_IP(1); \
		while (in[ip] == 0) { ip++; zeros_++; MD_NEED_IP(1); } \
		t += zeros_ * 255 + (base) + in[ip++]; \
	} while (0)

	MD_NEED_IP(3);
	if (in[0] > 17) {
		t = (size_t)in[ip++] - 17;
		if (t < 4) {
			next = t;
			goto match_next;
		}
		goto copy_literal_run;
	}

	for (;;) {
		MD_NEED_IP(1);
		t = in[ip++];
		if (t < 16) {
			if (state == 0) {
				// リテラルの並び
				if (t == 0) MD_LONG_LENGTH(15);
				t += 3;
			copy_literal_run:
				MD_NEED_OP(t);
				MD_NEED_IP(t + 3);
				memcpy(out + op, in + ip, t);
				op += t;
				ip += t;
				state = 4;
				continue;
			} else if (state != 4) {
				// 直前のリテラルが 1〜3 個のときの 2 バイトの一致
				next = t & 3;
				MD_NEED_IP(1);
				distance = 1 + (t >> 2) + ((size_t)in[ip++] << 2);
				if (distance > op) return MDLZOLookbehindOverrun;
				MD_NEED_OP(2);
				out[op] = out[op - distance];
				out[op + 1] = out[op + 1 - distance];
				op += 2;
				goto match_next;
			} else {
				// リテラルの並びの直後の 3 バイトの一致
				next = t & 3;
				MD_NEED_IP(1);
				distance = 1 + 0x800 + (t >> 2) + ((size_t)in[ip++] << 2);
				t = 3;
			}
		} else if (t >= 64) {
			next = t & 3;
			MD_NEED_IP(1);
			distance = 1 + ((t >> 2) & 7) + ((size_t)in[ip++] << 3);
			t = (t >> 5) + 1;
		} else if (t >= 32) {
			t = (t & 31) + 2;
			if (t == 2) MD_LONG_LENGTH(31);
			MD_NEED_IP(2);
			next = (size_t)in[ip] | ((size_t)in[ip + 1] << 8);
			ip += 2;
			distance = 1 + (next >> 2);
			next &= 3;
		} else {
			distance = (t & 8) << 11;
			t = (t & 7) + 2;
			if (t == 2) MD_LONG_LENGTH(7);
			MD_NEED_IP(2);
			next = (size_t)in[ip] | ((size_t)in[ip + 1] << 8);
			ip += 2;
			distance += next >> 2;
			next &= 3;
			if (distance == 0) break;		// 終端
			distance += 0x4000;
		}
		if (distance > op) return MDLZOLookbehindOverrun;
		MD_NEED_OP(t);
		for (size_t i = 0; i < t; i++) out[op + i] = out[op + i - distance];
		op += t;
	match_next:
		// 一致の後に続くリテラル (0〜3 個)
		state = next;
		t = next;
		MD_NEED_IP(t + 3);
		MD_NEED_OP(t);
		for (size_t i = 0; i < t; i++) out[op + i] = in[ip + i];
		op += t;
		ip += t;
	}
#undef MD_NEED_IP
#undef MD_NEED_OP
#undef MD_LONG_LENGTH

	*outLength = op;
	return MDLZOOK;
}


#pragma mark - RIPEMD-128 と見出し索引の復号

static inline uint32_t MDRotateLeft(uint32_t x, unsigned n)
{
	return (x << n) | (x >> (32 - n));
}

static void MDRIPEMD128Block(uint32_t h[4], const uint8_t* block)
{
	static const uint8_t R[64] = {
		 0,  1,  2,  3,  4,  5,  6,  7,  8,  9, 10, 11, 12, 13, 14, 15,
		 7,  4, 13,  1, 10,  6, 15,  3, 12,  0,  9,  5,  2, 14, 11,  8,
		 3, 10, 14,  4,  9, 15,  8,  1,  2,  7,  0,  6, 13, 11,  5, 12,
		 1,  9, 11, 10,  0,  8, 12,  4, 13,  3,  7, 15, 14,  5,  6,  2 };
	static const uint8_t RP[64] = {
		 5, 14,  7,  0,  9,  2, 11,  4, 13,  6, 15,  8,  1, 10,  3, 12,
		 6, 11,  3,  7,  0, 13,  5, 10, 14, 15,  8, 12,  4,  9,  1,  2,
		15,  5,  1,  3,  7, 14,  6,  9, 11,  8, 12,  2, 10,  0,  4, 13,
		 8,  6,  4,  1,  3, 11, 15,  0,  5, 12,  2, 13,  9,  7, 10, 14 };
	static const uint8_t S[64] = {
		11, 14, 15, 12,  5,  8,  7,  9, 11, 13, 14, 15,  6,  7,  9,  8,
		 7,  6,  8, 13, 11,  9,  7, 15,  7, 12, 15,  9, 11,  7, 13, 12,
		11, 13,  6,  7, 14,  9, 13, 15, 14,  8, 13,  6,  5, 12,  7,  5,
		11, 12, 14, 15, 14, 15,  9,  8,  9, 14,  5,  6,  8,  6,  5, 12 };
	static const uint8_t SP[64] = {
		 8,  9,  9, 11, 13, 15, 15,  5,  7,  7,  8, 11, 14, 14, 12,  6,
		 9, 13, 15,  7, 12,  8,  9, 11,  7,  7, 12,  7,  6, 15, 13, 11,
		 9,  7, 15, 11,  8,  6,  6, 14, 12, 13,  5, 14, 13, 13,  7,  5,
		15,  5,  8, 11, 14, 14,  6, 14,  6,  9, 12,  9, 12,  5, 15,  8 };
	static const uint32_t K[4]  = { 0x00000000, 0x5A827999, 0x6ED9EBA1, 0x8F1BBCDC };
	static const uint32_t KP[4] = { 0x50A28BE6, 0x5C4DD124, 0x6D703EF3, 0x00000000 };

	uint32_t x[16];
	for (int i = 0; i < 16; i++) x[i] = MDLE32(block + 4 * i);

	uint32_t a = h[0], b = h[1], c = h[2], d = h[3];
	uint32_t ap = a, bp = b, cp = c, dp = d;
	for (unsigned j = 0; j < 64; j++) {
		unsigned round = j >> 4;
		uint32_t f, fp;
		switch (round) {
			case 0:  f = b ^ c ^ d;          fp = (bp & dp) | (cp & ~dp); break;
			case 1:  f = (b & c) | (~b & d); fp = (bp | ~cp) ^ dp;        break;
			case 2:  f = (b | ~c) ^ d;       fp = (bp & cp) | (~bp & dp); break;
			default: f = (b & d) | (c & ~d); fp = bp ^ cp ^ dp;           break;
		}
		uint32_t t = MDRotateLeft(a + f + x[R[j]] + K[round], S[j]);
		a = d; d = c; c = b; b = t;
		t = MDRotateLeft(ap + fp + x[RP[j]] + KP[round], SP[j]);
		ap = dp; dp = cp; cp = bp; bp = t;
	}
	uint32_t t = h[1] + c + dp;
	h[1] = h[2] + d + ap;
	h[2] = h[3] + a + bp;
	h[3] = h[0] + b + cp;
	h[0] = t;
}

static void MDRIPEMD128(const uint8_t* message, size_t length, uint8_t digest[16])
{
	uint32_t h[4] = { 0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476 };
	size_t full = length / 64;
	for (size_t i = 0; i < full; i++) MDRIPEMD128Block(h, message + 64 * i);

	uint8_t tail[128];
	memset(tail, 0, sizeof(tail));
	size_t rest = length - full * 64;
	if (rest > 0) memcpy(tail, message + full * 64, rest);
	tail[rest] = 0x80;
	size_t tailLength = rest < 56 ? 64 : 128;
	uint64_t bits = (uint64_t)length << 3;
	for (int i = 0; i < 8; i++) tail[tailLength - 8 + i] = (uint8_t)(bits >> (8 * i));
	MDRIPEMD128Block(h, tail);
	if (tailLength == 128) MDRIPEMD128Block(h, tail + 64);

	for (int i = 0; i < 4; i++) {
		digest[4 * i]     = (uint8_t)h[i];
		digest[4 * i + 1] = (uint8_t)(h[i] >> 8);
		digest[4 * i + 2] = (uint8_t)(h[i] >> 16);
		digest[4 * i + 3] = (uint8_t)(h[i] >> 24);
	}
}

// Encrypted="2" の見出し索引の復号 (readmdict の _fast_decrypt)
static void MDFastDecrypt(uint8_t* data, size_t length, const uint8_t key[16])
{
	uint8_t previous = 0x36;
	for (size_t i = 0; i < length; i++) {
		uint8_t b = data[i];
		uint8_t t = (uint8_t)((b >> 4) | (b << 4));
		data[i] = t ^ previous ^ (uint8_t)(i & 0xff) ^ key[i % 16];
		previous = b;
	}
}


#pragma mark - ブロックの展開

// zlib (先頭に zlib ヘッダーの付いたもの) の展開．
// exact なら展開後の長さが expected と一致しなければならない．そうでなければ expected は目安．
static NSData* MDInflate(const uint8_t* source, size_t sourceLength, uint64_t expected, BOOL exact)
{
	uint64_t limit = (uint64_t)sourceLength * kMDMaxExpansion + 4096;
	if (limit > kMDMaxBlockLength) limit = kMDMaxBlockLength;
	if (expected > limit) {
		if (exact) return nil;
		expected = limit;
	}
	uint64_t capacity = exact ? expected + 1 : MAX(expected, (uint64_t)4096);
	if (capacity > limit + 1) capacity = limit + 1;
	NSMutableData* output = [NSMutableData dataWithLength:(NSUInteger)capacity];
	if (!output) return nil;

	z_stream zs;
	memset(&zs, 0, sizeof(zs));
	if (inflateInit(&zs) != Z_OK) return nil;
	zs.next_in = (Bytef*)source;
	zs.avail_in = (uInt)sourceLength;		// sourceLength < 4 GB は呼び出し側で保証する
	BOOL ok = NO;
	for (;;) {
		zs.next_out = (Bytef*)[output mutableBytes] + zs.total_out;
		zs.avail_out = (uInt)(capacity - zs.total_out);
		int ret = inflate(&zs, Z_FINISH);
		if (ret == Z_STREAM_END) { ok = YES; break; }
		if ((ret == Z_OK || ret == Z_BUF_ERROR) && zs.avail_out == 0 && !exact && capacity <= limit) {
			capacity = MIN(capacity * 2, limit + 1);
			[output setLength:(NSUInteger)capacity];
			continue;
		}
		break;
	}
	uint64_t produced = zs.total_out;
	inflateEnd(&zs);
	if (!ok || produced > limit || (exact && produced != expected)) return nil;
	[output setLength:(NSUInteger)produced];
	return output;
}

// MDict のブロックを展開する．decrypt なら Encrypted="2" の見出し索引として復号してから展開する．
// exact なら展開後の長さは expected でなければならない．
static NSData* MDDecodeBlock(NSData* block, uint64_t expected, BOOL exact, BOOL decrypt, NSString* what, NSError** error)
{
	const uint8_t* p = [block bytes];
	size_t length = [block length];
	if (length < 8 || length > MD_MAX_COMPRESSED_BLOCK) {
		MDSetCorrupt(error, [NSString stringWithFormat:@"bad %@ length", what]);
		return nil;
	}
	uint32_t type = MDLE32(p);
	uint32_t checksum = MDBE32(p + 4);
	const uint8_t* source = p + 8;
	size_t sourceLength = length - 8;

	NSMutableData* decrypted = nil;
	if (decrypt) {
		uint8_t seed[8] = { p[4], p[5], p[6], p[7], 0x95, 0x36, 0x00, 0x00 };
		uint8_t key[16];
		MDRIPEMD128(seed, sizeof(seed), key);
		decrypted = [NSMutableData dataWithBytes:source length:sourceLength];
		MDFastDecrypt([decrypted mutableBytes], sourceLength, key);
		source = [decrypted bytes];
	}

	NSData* output = nil;
	switch (type) {
		case 0:
			if (exact && sourceLength != expected) break;
			output = [NSData dataWithBytes:source length:sourceLength];
			break;
		case 1: {
			// LZO1X は展開後の長さが分からないと展開できない
			if (expected > kMDMaxBlockLength || expected > (uint64_t)sourceLength * kMDMaxExpansion + 4096) break;
			NSMutableData* buffer = [NSMutableData dataWithLength:(NSUInteger)MAX(expected, (uint64_t)1)];
			if (!buffer) break;
			size_t produced = 0;
			int ret = MDLZO1XDecompress(source, sourceLength, [buffer mutableBytes], (size_t)expected, &produced);
			if (ret != MDLZOOK || produced != expected) break;
			[buffer setLength:produced];
			output = buffer;
			break;
		}
		case 2:
			output = MDInflate(source, sourceLength, expected, exact);
			break;
		default:
			MDSetError(error, [NSString stringWithFormat:@"The MDict file uses an unknown compression method (%u).", type]);
			return nil;
	}
	if (!output) {
		MDSetCorrupt(error, [NSString stringWithFormat:@"cannot decompress %@", what]);
		return nil;
	}
	if (MDAdler32([output bytes], [output length]) != checksum) {
		MDSetCorrupt(error, [NSString stringWithFormat:@"checksum mismatch in %@", what]);
		return nil;
	}
	return output;
}


#pragma mark - ファイルの読み出し

// offset から length バイトを読む．ファイルの外を指していれば失敗する．
static NSData* MDRead(NSFileHandle* handle, uint64_t fileSize, uint64_t offset, uint64_t length, NSError** error)
{
	if (offset > fileSize || length > fileSize - offset) {
		MDSetCorrupt(error, @"unexpected end of file");
		return nil;
	}
	if (length == 0) return [NSData data];
	NSError* ioError = nil;
	if (![handle seekToOffset:offset error:&ioError]) {
		if (error) *error = ioError;
		return nil;
	}
	NSMutableData* accumulated = nil;
	uint64_t got = 0;
	while (got < length) {
		NSData* chunk = [handle readDataUpToLength:(NSUInteger)(length - got) error:&ioError];
		if (!chunk) {
			if (error) *error = ioError;
			return nil;
		}
		if ([chunk length] == 0) {
			MDSetCorrupt(error, @"unexpected end of file");
			return nil;
		}
		if (!accumulated && [chunk length] == length) return chunk;
		if (!accumulated) accumulated = [NSMutableData dataWithCapacity:(NSUInteger)length];
		[accumulated appendData:chunk];
		got += [chunk length];
	}
	return accumulated;
}


#pragma mark - 文字列

static NSString* MDTrim(NSString* s)
{
	return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

// 不正なバイトを U+FFFD に置き換えて UTF-8 として読む
static NSString* MDLossyUTF8(const uint8_t* p, size_t n)
{
	NSMutableData* buffer = [NSMutableData dataWithLength:MAX(n, (size_t)1) * sizeof(unichar)];
	unichar* out = [buffer mutableBytes];
	size_t i = 0, o = 0;
	while (i < n) {
		uint8_t c = p[i];
		uint32_t code;
		size_t length;
		if (c < 0x80) { code = c; length = 1; }
		else if (c >= 0xC2 && c <= 0xDF) { code = c & 0x1F; length = 2; }
		else if (c >= 0xE0 && c <= 0xEF) { code = c & 0x0F; length = 3; }
		else if (c >= 0xF0 && c <= 0xF4) { code = c & 0x07; length = 4; }
		else { out[o++] = 0xFFFD; i++; continue; }
		BOOL valid = n - i >= length;
		for (size_t k = 1; valid && k < length; k++) {
			if ((p[i + k] & 0xC0) != 0x80) valid = NO;
			else code = (code << 6) | (p[i + k] & 0x3F);
		}
		if (valid && length == 3 && (code < 0x800 || (code >= 0xD800 && code <= 0xDFFF))) valid = NO;
		if (valid && length == 4 && (code < 0x10000 || code > 0x10FFFF)) valid = NO;
		if (!valid) { out[o++] = 0xFFFD; i++; continue; }
		if (code >= 0x10000) {
			code -= 0x10000;
			out[o++] = (unichar)(0xD800 + (code >> 10));
			out[o++] = (unichar)(0xDC00 + (code & 0x3FF));
		} else {
			out[o++] = (unichar)code;
		}
		i += length;
	}
	return [[NSString alloc] initWithCharacters:out length:o];
}

// 宣言された文字コードで読む．だめなら UTF-8，それもだめなら不正な部分を置き換えて読む．
static NSString* MDDecodeText(const uint8_t* bytes, size_t length, NSStringEncoding encoding)
{
	if (length == 0) return @"";
	NSString* s = [[NSString alloc] initWithBytes:bytes length:length encoding:encoding];
	if (s) return s;
	if (encoding == NSUTF16LittleEndianStringEncoding || encoding == NSUTF16BigEndianStringEncoding) {
		// UTF-16 は符号単位をそのまま並べる
		size_t n = length / 2;
		NSMutableData* buffer = [NSMutableData dataWithLength:MAX(n, (size_t)1) * sizeof(unichar)];
		unichar* units = [buffer mutableBytes];
		BOOL little = encoding == NSUTF16LittleEndianStringEncoding;
		for (size_t i = 0; i < n; i++) {
			units[i] = little ? (unichar)(bytes[2 * i] | (bytes[2 * i + 1] << 8))
							  : (unichar)((bytes[2 * i] << 8) | bytes[2 * i + 1]);
		}
		return [[NSString alloc] initWithCharacters:units length:n];
	}
	if (encoding == NSUTF8StringEncoding) return MDLossyUTF8(bytes, length);
	s = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
	if (s) return s;
	// 0x30 未満のバイトで区切って読む．GB18030，Big5，Shift_JIS などの 2 バイト目以降は
	// 0x30 以上なので，文字の途中では区切らない．読めない区切りは UTF-8 として置き換えて読む．
	NSMutableString* out = [NSMutableString stringWithCapacity:length];
	size_t start = 0;
	for (size_t i = 0; i <= length; i++) {
		if (i < length && bytes[i] >= 0x30) continue;
		if (i > start) {
			NSString* part = [[NSString alloc] initWithBytes:bytes + start length:i - start encoding:encoding];
			[out appendString:part ?: MDLossyUTF8(bytes + start, i - start)];
		}
		if (i < length) {
			unichar c = bytes[i];
			[out appendString:[NSString stringWithCharacters:&c length:1]];
		}
		start = i + 1;
	}
	return out;
}

// Encoding 属性から文字コードを決める．空なら UTF-8．
static NSStringEncoding MDEncodingForName(NSString* name, BOOL* isUTF16)
{
	NSString* n = [[MDTrim(name ?: @"") uppercaseString] stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
	*isUTF16 = NO;
	if ([n length] == 0 || [n isEqualToString:@"UTF-8"] || [n isEqualToString:@"UTF8"]) return NSUTF8StringEncoding;
	if ([@[@"UTF-16", @"UTF16", @"UTF-16LE", @"UTF16LE", @"UNICODE"] containsObject:n]) {
		*isUTF16 = YES;
		return NSUTF16LittleEndianStringEncoding;
	}
	if ([@[@"UTF-16BE", @"UTF16BE"] containsObject:n]) {
		*isUTF16 = YES;
		return NSUTF16BigEndianStringEncoding;
	}
	CFStringEncoding cf;
	if ([@[@"GBK", @"GB2312", @"GB-2312", @"GB18030", @"GB-18030", @"CP936"] containsObject:n]) {
		cf = kCFStringEncodingGB_18030_2000;
	} else if ([@[@"BIG5", @"BIG-5", @"CP950"] containsObject:n]) {
		cf = kCFStringEncodingDOSChineseTrad;
	} else {
		cf = CFStringConvertIANACharSetNameToEncoding((__bridge CFStringRef)n);
	}
	if (cf == kCFStringEncodingInvalidId) return NSUTF8StringEncoding;
	NSStringEncoding e = CFStringConvertEncodingToNSStringEncoding(cf);
	if (e == (NSStringEncoding)kCFStringEncodingInvalidId) return NSUTF8StringEncoding;
	return e;
}

static NSString* MDEscapeHTML(NSString* s)
{
	NSMutableString* m = [s mutableCopy];
	[m replaceOccurrencesOfString:@"&" withString:@"&amp;" options:0 range:NSMakeRange(0, [m length])];
	[m replaceOccurrencesOfString:@"<" withString:@"&lt;" options:0 range:NSMakeRange(0, [m length])];
	[m replaceOccurrencesOfString:@">" withString:@"&gt;" options:0 range:NSMakeRange(0, [m length])];
	[m replaceOccurrencesOfString:@"\"" withString:@"&quot;" options:0 range:NSMakeRange(0, [m length])];
	[m replaceOccurrencesOfString:@"'" withString:@"&#39;" options:0 range:NSMakeRange(0, [m length])];
	return m;
}

// 属性値の文字参照を戻す
static NSString* MDUnescapeEntities(NSString* s)
{
	if ([s rangeOfString:@"&"].location == NSNotFound) return s;
	NSMutableString* out = [NSMutableString stringWithCapacity:[s length]];
	NSUInteger n = [s length], i = 0;
	while (i < n) {
		unichar c = [s characterAtIndex:i];
		if (c == '&' && i + 1 < n) {
			NSRange semicolon = [s rangeOfString:@";" options:0 range:NSMakeRange(i + 1, MIN(n - i - 1, (NSUInteger)10))];
			if (semicolon.location != NSNotFound) {
				NSString* name = [s substringWithRange:NSMakeRange(i + 1, semicolon.location - i - 1)];
				NSString* replacement = @{@"lt": @"<", @"gt": @">", @"amp": @"&", @"quot": @"\"", @"apos": @"'"}[name];
				if (!replacement && [name hasPrefix:@"#"] && [name length] > 1) {
					unsigned long long code = 0;
					BOOL valid;
					if ([name hasPrefix:@"#x"] || [name hasPrefix:@"#X"]) {
						NSScanner* scanner = [NSScanner scannerWithString:[name substringFromIndex:2]];
						valid = [scanner scanHexLongLong:&code] && [scanner isAtEnd];
					} else {
						NSScanner* scanner = [NSScanner scannerWithString:[name substringFromIndex:1]];
						long long v = 0;
						valid = [scanner scanLongLong:&v] && [scanner isAtEnd] && v > 0;
						code = (unsigned long long)v;
					}
					if (valid && code > 0 && code <= 0x10FFFF && !(code >= 0xD800 && code <= 0xDFFF)) {
						UTF32Char u = (UTF32Char)code;
						replacement = [[NSString alloc] initWithBytes:&u length:sizeof(u) encoding:NSUTF32LittleEndianStringEncoding];
					}
				}
				if (replacement) {
					[out appendString:replacement];
					i = semicolon.location + 1;
					continue;
				}
			}
		}
		[out appendString:[NSString stringWithCharacters:&c length:1]];
		i++;
	}
	return out;
}


#pragma mark - ヘッダー

// ヘッダーの属性を読む．属性名は小文字にする．root に要素名 (通常 "Dictionary") を返す．
static NSDictionary<NSString*, NSString*>* MDParseHeaderText(const uint8_t* bytes, size_t length, NSString** root)
{
	NSString* text = [[NSString alloc] initWithBytes:bytes length:(length & ~(size_t)1) encoding:NSUTF16LittleEndianStringEncoding];
	if (!text) return nil;
	NSMutableCharacterSet* junk = [[NSCharacterSet whitespaceAndNewlineCharacterSet] mutableCopy];
	[junk addCharactersInString:@"\0\uFEFF"];
	text = [text stringByTrimmingCharactersInSet:junk];
	if (![text hasPrefix:@"<"]) return nil;

	NSUInteger i = 1, n = [text length];
	NSCharacterSet* nameCharacters = [NSCharacterSet characterSetWithCharactersInString:
									  @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_-.:"];
	while (i < n && [nameCharacters characterIsMember:[text characterAtIndex:i]]) i++;
	if (i == 1) return nil;
	if (root) *root = [text substringWithRange:NSMakeRange(1, i - 1)];

	static NSRegularExpression* attributePattern;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		attributePattern = [NSRegularExpression regularExpressionWithPattern:
							@"([A-Za-z_][A-Za-z0-9_.:-]*)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')" options:0 error:NULL];
	});
	NSMutableDictionary* attributes = [NSMutableDictionary dictionary];
	[attributePattern enumerateMatchesInString:text options:0 range:NSMakeRange(i, n - i)
									usingBlock:^(NSTextCheckingResult* match, NSMatchingFlags flags, BOOL* stop) {
		NSString* key = [[text substringWithRange:[match rangeAtIndex:1]] lowercaseString];
		NSRange valueRange = [match rangeAtIndex:2];
		if (valueRange.location == NSNotFound) valueRange = [match rangeAtIndex:3];
		NSString* value = valueRange.location == NSNotFound ? @"" : [text substringWithRange:valueRange];
		attributes[key] = MDUnescapeEntities(value);
	}];
	return attributes;
}

// headerBytes は長さ length のヘッダー文字列．storedChecksum はファイルに書かれた Adler-32．
static NSDictionary<NSString*, NSString*>* MDParseHeader(const uint8_t* headerBytes, size_t length, uint32_t storedChecksum, NSString** root)
{
	if (MDAdler32(headerBytes, length) != storedChecksum) return nil;
	return MDParseHeaderText(headerBytes, length, root);
}

// ファイルの先頭からヘッダーを読む．*end に見出し部の開始位置を返す．
static NSDictionary<NSString*, NSString*>* MDReadHeader(NSFileHandle* handle, uint64_t fileSize, uint64_t* end, NSString** root, NSError** error)
{
	NSData* lengthData = MDRead(handle, fileSize, 0, 4, error);
	if (!lengthData) return nil;
	uint32_t headerLength = MDBE32([lengthData bytes]);
	if (headerLength < 4 || headerLength > kMDMaxHeaderLength || (uint64_t)headerLength + 8 > fileSize) {
		MDSetError(error, @"This is not an MDict dictionary file.");
		return nil;
	}
	NSData* header = MDRead(handle, fileSize, 4, (uint64_t)headerLength + 4, error);
	if (!header) return nil;
	const uint8_t* p = [header bytes];
	NSDictionary* attributes = MDParseHeader(p, headerLength, MDLE32(p + headerLength), root);
	if (!attributes) {
		MDSetCorrupt(error, @"bad header");
		return nil;
	}
	if (end) *end = (uint64_t)headerLength + 8;
	return attributes;
}

static NSDictionary<NSString*, NSString*>* MDReadHeaderAtPath(NSString* path, NSString** root)
{
	NSFileHandle* handle = [NSFileHandle fileHandleForReadingAtPath:path];
	if (!handle) return nil;
	uint64_t fileSize = 0;
	NSDictionary* attributes = nil;
	if ([handle seekToEndReturningOffset:&fileSize error:NULL]) {
		attributes = MDReadHeader(handle, fileSize, NULL, root, NULL);
	}
	[handle closeAndReturnError:NULL];
	return attributes;
}

// Encrypted 属性: "No"/"0" = 無し，"Yes"/"1" = 本文 (登録キーが必要)，"2" = 見出し索引，"3" = 両方
static NSInteger MDEncryptionFlags(NSString* value)
{
	NSString* v = MDTrim(value ?: @"");
	if ([v length] == 0 || [v caseInsensitiveCompare:@"No"] == NSOrderedSame) return 0;
	if ([v caseInsensitiveCompare:@"Yes"] == NSOrderedSame) return 1;
	return [v integerValue];
}


#pragma mark - 見出し

// 見出し 1 つ: 本文の位置と見出し文字列 (keyText 中の位置)
typedef struct {
	uint64_t offset;
	uint64_t textStart;
	uint64_t textLength;
} MDKeyword;

static int MDCompareKeywords(const void* a, const void* b)
{
	const MDKeyword* x = a;
	const MDKeyword* y = b;
	if (x->offset != y->offset) return x->offset < y->offset ? -1 : 1;
	if (x->textStart != y->textStart) return x->textStart < y->textStart ? -1 : 1;
	return 0;
}

// 見出し索引を読み，見出しブロックごとの (圧縮後の長さ，展開後の長さ) を返す．
// 各項目: 項目数，先頭の見出しの長さ，先頭の見出し，末尾の見出しの長さ，末尾の見出し，圧縮後の長さ，展開後の長さ．
// 見出しの長さは v2 が 2 バイト，v1.2 が 1 バイト．v2 の見出しには終端 (UTF-16 なら 2 バイト) が付く．
static NSData* MDParseKeyBlockIndex(NSData* index, unsigned width, BOOL v2, BOOL utf16, NSError** error)
{
	MDCursor c = { [index bytes], [index length], 0 };
	unsigned lengthWidth = v2 ? 2 : 1;
	uint64_t terminator = v2 ? 1 : 0;
	uint64_t unit = utf16 ? 2 : 1;
	NSMutableData* sizes = [NSMutableData data];
	while (c.position < c.length) {
		uint64_t entries, headLength, tailLength, size[2];
		if (!MDCursorNumber(&c, width, &entries) ||
			!MDCursorNumber(&c, lengthWidth, &headLength) ||
			!MDCursorSkip(&c, (headLength + terminator) * unit) ||
			!MDCursorNumber(&c, lengthWidth, &tailLength) ||
			!MDCursorSkip(&c, (tailLength + terminator) * unit) ||
			!MDCursorNumber(&c, width, &size[0]) ||
			!MDCursorNumber(&c, width, &size[1])) {
			MDSetCorrupt(error, @"bad keyword index");
			return nil;
		}
		[sizes appendBytes:size length:sizeof(size)];
	}
	return sizes;
}

// 展開した見出しブロックを見出しに分ける．各見出し: 本文の位置 (width バイト) + 文字列 + 終端．
static BOOL MDSplitKeyBlock(NSData* block, unsigned width, BOOL utf16, NSMutableData* keywords, NSMutableData* keyText, NSError** error)
{
	const uint8_t* p = [block bytes];
	size_t length = [block length];
	size_t position = 0;
	while (position < length) {
		if (length - position < width) {
			MDSetCorrupt(error, @"bad keyword block");
			return NO;
		}
		uint64_t offset = 0;
		for (unsigned i = 0; i < width; i++) offset = (offset << 8) | p[position + i];
		size_t start = position + width;
		size_t end = start;
		BOOL terminated = NO;
		if (utf16) {
			while (length - end >= 2) {
				if (p[end] == 0 && p[end + 1] == 0) { terminated = YES; break; }
				end += 2;
			}
		} else {
			const uint8_t* zero = memchr(p + start, 0, length - start);
			if (zero) { end = (size_t)(zero - p); terminated = YES; }
			else end = length;
		}
		MDKeyword keyword = { offset, [keyText length], end - start };
		if (keyword.textStart + keyword.textLength > kMDMaxKeywordBytes) {
			MDSetCorrupt(error, @"too many keywords");
			return NO;
		}
		[keywords appendBytes:&keyword length:sizeof(keyword)];
		[keyText appendBytes:p + start length:end - start];
		position = terminated ? end + (utf16 ? 2 : 1) : length;
	}
	return YES;
}


#pragma mark - 本文

// 本文を作る．末尾の NUL を除き，@@@LINK= は参照先へのリンクにする．
static NSString* MDRecordBody(const uint8_t* p, size_t length, NSStringEncoding encoding, BOOL utf16)
{
	if (utf16) {
		length &= ~(size_t)1;
		while (length >= 2 && p[length - 1] == 0 && p[length - 2] == 0) length -= 2;
	} else {
		while (length > 0 && p[length - 1] == 0) length--;
	}
	NSString* text = MDDecodeText(p, length, encoding);
	if ([text hasPrefix:@"@@@LINK="]) {
		NSString* target = [text substringFromIndex:8];
		NSRange newline = [target rangeOfCharacterFromSet:[NSCharacterSet newlineCharacterSet]];
		if (newline.location != NSNotFound) target = [target substringToIndex:newline.location];
		NSString* escaped = MDEscapeHTML(MDTrim(target));
		return [NSString stringWithFormat:@"<a href=\"entry://%@\">\u2192 %@</a>", escaped, escaped];
	}
	return text;
}


#pragma mark -

@interface MDictImporter ()
-(BOOL) importFromHandle:(NSFileHandle*)handle
					sink:(id<DictionaryEntrySink>)sink
				progress:(void (^)(double))progress
			   cancelled:(BOOL*)cancelled
				   error:(NSError**)error;
@end


@implementation MDictImporter

+(NSString*) formatName
{
	return @"MDict";
}


+(BOOL) canImportPath:(NSString*)path
{
	if ([[path pathExtension] caseInsensitiveCompare:@"mdx"] != NSOrderedSame) return NO;
	struct stat st;
	if (stat([path fileSystemRepresentation], &st) != 0 || !S_ISREG(st.st_mode)) return NO;
	uint64_t fileSize = (uint64_t)st.st_size;
	if (fileSize < 16) return NO;

	NSFileHandle* handle = [NSFileHandle fileHandleForReadingAtPath:path];
	if (!handle) return NO;
	NSData* head = MDRead(handle, fileSize, 0, MIN(fileSize, kMDProbeLength + 8), NULL);
	[handle closeAndReturnError:NULL];
	if ([head length] < 8) return NO;

	const uint8_t* p = [head bytes];
	uint32_t headerLength = MDBE32(p);
	if (headerLength < 4 || (headerLength & 1) || headerLength > kMDMaxHeaderLength || (uint64_t)headerLength + 8 > fileSize) return NO;
	if ((uint64_t)headerLength + 8 <= [head length]) {
		// ヘッダー全体を読めたので検査和と属性まで確かめる
		NSString* root = nil;
		NSDictionary* attributes = MDParseHeader(p + 4, headerLength, MDLE32(p + 4 + headerLength), &root);
		return attributes && [root isEqualToString:@"Dictionary"];
	}
	// 長いヘッダーは先頭だけを見る
	NSString* prefix = [[NSString alloc] initWithBytes:p + 4 length:64 encoding:NSUTF16LittleEndianStringEncoding];
	NSMutableCharacterSet* junk = [[NSCharacterSet whitespaceAndNewlineCharacterSet] mutableCopy];
	[junk addCharactersInString:@"\uFEFF"];
	prefix = [prefix stringByTrimmingCharactersInSet:junk];
	return [prefix hasPrefix:@"<Dictionary "];
}


+(NSString*) titleForPath:(NSString*)path
{
	NSString* title = MDTrim(MDReadHeaderAtPath(path, NULL)[@"title"] ?: @"");
	NSString* lower = [title lowercaseString];
	BOOL placeholder = [title length] == 0 || [lower isEqualToString:@"title"]
		|| [lower rangeOfString:@"no html code allowed"].location != NSNotFound;
	return placeholder ? [super titleForPath:path] : title;
}


-(BOOL) importPath:(NSString*)path
		  intoSink:(id<DictionaryEntrySink>)sink
		  progress:(void (^)(double))progress
			 error:(NSError**)error
{
	NSError* failure = nil;
	BOOL cancelled = NO;
	BOOL ok = NO;
	NSFileHandle* handle = [NSFileHandle fileHandleForReadingFromURL:[NSURL fileURLWithPath:path] error:&failure];
	if (handle) {
		@try {
			ok = [self importFromHandle:handle sink:sink progress:progress cancelled:&cancelled error:&failure];
		} @catch (NSException* exception) {
			ok = NO;
			failure = [[self class] errorWithDescription:
					   [NSString stringWithFormat:@"Could not read the MDict file (%@).", [exception reason]]];
		}
		[handle closeAndReturnError:NULL];
	}
	if (!ok && !cancelled && error) {
		*error = failure ?: [[self class] errorWithDescription:@"Could not read the MDict file."];
	}
	return ok;
}


-(BOOL) importFromHandle:(NSFileHandle*)handle
					sink:(id<DictionaryEntrySink>)sink
				progress:(void (^)(double))progress
			   cancelled:(BOOL*)cancelled
				   error:(NSError**)error
{
	uint64_t fileSize = 0;
	if (![handle seekToEndReturningOffset:&fileSize error:error]) return NO;

	// --- ヘッダー
	uint64_t position = 0;
	NSString* root = nil;
	NSDictionary<NSString*, NSString*>* attributes = MDReadHeader(handle, fileSize, &position, &root, error);
	if (!attributes) return NO;
	if (![root isEqualToString:@"Dictionary"]) {
		MDSetError(error, @"This is not an MDict dictionary (.mdx) file.");
		return NO;
	}
	NSString* versionString = MDTrim(attributes[@"generatedbyengineversion"] ?: @"");
	double version = [versionString doubleValue];
	if (version < 1.0 || version >= 3.0) {
		MDSetError(error, [NSString stringWithFormat:@"MDict format version \"%@\" is not supported.", versionString]);
		return NO;
	}
	BOOL v2 = version >= 2.0;
	unsigned width = v2 ? 8 : 4;
	NSInteger encryption = MDEncryptionFlags(attributes[@"encrypted"]);
	if (encryption & 1) {
		MDSetError(error, @"This MDict dictionary is encrypted and needs a registration key; it cannot be imported.");
		return NO;
	}
	BOOL utf16 = NO;
	NSStringEncoding encoding = MDEncodingForName(attributes[@"encoding"], &utf16);

	// --- 見出し部
	NSData* sectionHeader = MDRead(handle, fileSize, position, (v2 ? 5 : 4) * width + (v2 ? 4 : 0), error);
	if (!sectionHeader) return NO;
	MDCursor c = { [sectionHeader bytes], [sectionHeader length], 0 };
	uint64_t keyBlockCount = 0, keywordCount = 0, indexExpanded = 0, indexLength = 0, keyBlocksLength = 0;
	MDCursorNumber(&c, width, &keyBlockCount);
	MDCursorNumber(&c, width, &keywordCount);
	if (v2) MDCursorNumber(&c, width, &indexExpanded);
	MDCursorNumber(&c, width, &indexLength);
	MDCursorNumber(&c, width, &keyBlocksLength);
	if (v2 && MDBE32((const uint8_t*)[sectionHeader bytes] + 40) != MDAdler32([sectionHeader bytes], 40)) {
		MDSetCorrupt(error, @"checksum mismatch in keyword section header");
		return NO;
	}
	position += [sectionHeader length];
	if (indexLength > kMDMaxIndexLength || indexLength > fileSize - position
		|| keyBlocksLength > fileSize - position - indexLength) {
		MDSetCorrupt(error, @"bad keyword section length");
		return NO;
	}
	NSData* index = MDRead(handle, fileSize, position, indexLength, error);
	if (!index) return NO;
	position += indexLength;
	if (v2) {
		index = MDDecodeBlock(index, indexExpanded, NO, (encryption & 2) != 0, @"keyword index", error);
		if (!index) return NO;
	}
	NSData* keyBlockSizes = MDParseKeyBlockIndex(index, width, v2, utf16, error);
	if (!keyBlockSizes) return NO;
	index = nil;
	size_t keyBlocks = [keyBlockSizes length] / (2 * sizeof(uint64_t));
	if (keyBlocks != keyBlockCount) {
		MDSetCorrupt(error, @"keyword block count mismatch");
		return NO;
	}
	const uint64_t* keyBlockSize = [keyBlockSizes bytes];
	uint64_t total = 0;
	for (size_t i = 0; i < keyBlocks; i++) {
		if (keyBlockSize[2 * i] > MD_MAX_COMPRESSED_BLOCK || keyBlockSize[2 * i + 1] > kMDMaxBlockLength) {
			MDSetCorrupt(error, @"bad keyword block length");
			return NO;
		}
		total += keyBlockSize[2 * i];
		if (total > keyBlocksLength) {
			MDSetCorrupt(error, @"bad keyword block length");
			return NO;
		}
	}

	NSMutableData* keywordData = [NSMutableData data];
	NSMutableData* keyText = [NSMutableData data];
	NSError* failure = nil;
	double reported = 0.0;
	uint64_t blockPosition = position;
	for (size_t i = 0; i < keyBlocks && !failure; i++) {
		@autoreleasepool {
			NSData* raw = MDRead(handle, fileSize, blockPosition, keyBlockSize[2 * i], &failure);
			NSData* block = raw ? MDDecodeBlock(raw, keyBlockSize[2 * i + 1], YES, NO, @"keyword block", &failure) : nil;
			if (block) MDSplitKeyBlock(block, width, utf16, keywordData, keyText, &failure);
		}
		blockPosition += keyBlockSize[2 * i];
		double fraction = 0.1 * ((double)(i + 1) / (double)keyBlocks);
		if (progress && fraction - reported >= 0.01) { reported = fraction; progress(fraction); }
	}
	if (failure) {
		if (error) *error = failure;
		return NO;
	}
	position += keyBlocksLength;

	// --- 本文部
	NSData* recordHeader = MDRead(handle, fileSize, position, 4 * width, error);
	if (!recordHeader) return NO;
	c = (MDCursor){ [recordHeader bytes], [recordHeader length], 0 };
	uint64_t recordBlockCount = 0, recordCount = 0, recordIndexLength = 0, recordBlocksLength = 0;
	MDCursorNumber(&c, width, &recordBlockCount);
	MDCursorNumber(&c, width, &recordCount);
	MDCursorNumber(&c, width, &recordIndexLength);
	MDCursorNumber(&c, width, &recordBlocksLength);
	position += [recordHeader length];
	if (recordBlockCount > kMDMaxIndexLength / (2 * width) || recordIndexLength != recordBlockCount * 2 * width) {
		MDSetCorrupt(error, @"bad record index length");
		return NO;
	}
	NSData* recordIndex = MDRead(handle, fileSize, position, recordIndexLength, error);
	if (!recordIndex) return NO;
	position += recordIndexLength;
	NSMutableData* recordBlockSizes = [NSMutableData dataWithLength:(NSUInteger)(recordBlockCount * 2 * sizeof(uint64_t))];
	uint64_t* recordBlockSize = [recordBlockSizes mutableBytes];
	c = (MDCursor){ [recordIndex bytes], [recordIndex length], 0 };
	uint64_t compressedTotal = 0, recordTotal = 0;
	for (uint64_t i = 0; i < recordBlockCount; i++) {
		MDCursorNumber(&c, width, &recordBlockSize[2 * i]);
		MDCursorNumber(&c, width, &recordBlockSize[2 * i + 1]);
		if (recordBlockSize[2 * i] > MD_MAX_COMPRESSED_BLOCK || recordBlockSize[2 * i + 1] > kMDMaxBlockLength) {
			MDSetCorrupt(error, @"bad record block length");
			return NO;
		}
		compressedTotal += recordBlockSize[2 * i];
		recordTotal += recordBlockSize[2 * i + 1];
		if (compressedTotal > fileSize - position) {
			MDSetCorrupt(error, @"unexpected end of file");
			return NO;
		}
	}
	recordIndex = nil;

	// 本文の位置の順に並べる (通常は既に並んでいる)
	MDKeyword* keywords = [keywordData mutableBytes];
	size_t keywordTotal = [keywordData length] / sizeof(MDKeyword);
	for (size_t i = 1; i < keywordTotal; i++) {
		if (keywords[i - 1].offset > keywords[i].offset) {
			qsort(keywords, keywordTotal, sizeof(MDKeyword), MDCompareKeywords);
			break;
		}
	}
	const uint8_t* keyBytes = [keyText bytes];

	// 本文ブロックを 1 つずつ展開し，その中にある項目を渡す．
	// 項目 k の本文は，その位置から次に大きい位置 (最後なら本文全体の末尾) まで．
	// 同じ位置を指す見出しは同じ本文を共有する．ブロックをまたぐ本文は pending に集める．
	size_t next = 0;					// 次に扱う見出し
	size_t groupEnd = 0;				// pending を共有する見出しの終わり
	NSMutableData* pending = nil;
	uint64_t pendingEnd = 0;
	uint64_t blockStart = 0;
	BOOL stop = NO;
	reported = 0.0;
	blockPosition = position;

	// 見出し [from, to) に本文を渡す．sink が NO を返せば NO．
	BOOL (^emit)(size_t, size_t, const uint8_t*, size_t) = ^BOOL(size_t from, size_t to, const uint8_t* record, size_t length) {
		NSString* body = MDRecordBody(record, length, encoding, utf16);
		for (size_t k = from; k < to; k++) {
			if (keywords[k].textLength == 0) continue;
			NSString* headword = MDTrim(MDDecodeText(keyBytes + keywords[k].textStart, (size_t)keywords[k].textLength, encoding));
			if ([headword length] == 0) continue;
			if (![sink addEntryWithHeadword:headword reading:nil body:body bodyType:kDictionaryBodyHTML]) return NO;
		}
		return YES;
	};

	for (uint64_t b = 0; b < recordBlockCount && !stop; b++) {
		@autoreleasepool {
			NSData* raw = MDRead(handle, fileSize, blockPosition, recordBlockSize[2 * b], &failure);
			NSData* block = raw ? MDDecodeBlock(raw, recordBlockSize[2 * b + 1], YES, NO, @"record block", &failure) : nil;
			if (!block) {
				stop = YES;
			} else {
				const uint8_t* bp = [block bytes];
				uint64_t blockEnd = blockStart + [block length];
				while (!stop) {
					if (pending) {
						// 前のブロックから続く本文
						uint64_t want = pendingEnd - blockStart;	// pending は blockStart までを持つ
						uint64_t take = MIN(want, blockEnd - blockStart);
						[pending appendBytes:bp length:(NSUInteger)take];
						if (take < want) break;
						if (!emit(next, groupEnd, [pending bytes], [pending length])) { stop = YES; *cancelled = YES; break; }
						pending = nil;
						next = groupEnd;
						continue;
					}
					if (next >= keywordTotal) break;
					uint64_t start = keywords[next].offset;
					if (start >= blockEnd) break;
					if (start < blockStart) {
						MDSetCorrupt(&failure, @"bad record offset");
						stop = YES;
						break;
					}
					size_t group = next + 1;
					while (group < keywordTotal && keywords[group].offset == start) group++;
					uint64_t end = group < keywordTotal ? keywords[group].offset : recordTotal;
					if (end - start > kMDMaxRecordLength) {
						MDSetCorrupt(&failure, @"entry too large");
						stop = YES;
						break;
					}
					if (end <= blockEnd) {
						if (!emit(next, group, bp + (start - blockStart), (size_t)(end - start))) { stop = YES; *cancelled = YES; break; }
						next = group;
					} else {
						pending = [NSMutableData dataWithBytes:bp + (start - blockStart) length:(NSUInteger)(blockEnd - start)];
						pendingEnd = end;
						groupEnd = group;
						break;
					}
				}
				blockStart = blockEnd;
			}
		}
		blockPosition += recordBlockSize[2 * b];
		double fraction = 0.1 + 0.9 * ((double)(b + 1) / (double)recordBlockCount);
		if (!stop && progress && fraction - reported >= 0.01 && fraction < 0.999) { reported = fraction; progress(fraction); }
	}
	if (*cancelled) return NO;
	if (failure) {
		if (error) *error = failure;
		return NO;
	}
	if (pending || next < keywordTotal) {
		MDSetCorrupt(error, @"record offset beyond the end of the records");
		return NO;
	}
	if (progress) progress(1.0);
	return YES;
}

@end
