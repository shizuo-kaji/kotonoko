//	PreferenceUtilities.m
//	kotonoko
//
//	Copyright 2001 - 2014 Atsushi Tagami. All rights reserved.
//

#import "PreferenceUtilities.h"

// ダークモードでの色補正に使う輝度 (WCAG の相対輝度)
static const CGFloat kDarkBackgroundLuminance = 0.013;		// textBackgroundColor (#1E1E1E) 相当
static const CGFloat kDarkForegroundMaxLuminance = 0.72;	// labelColor (#DDDDDD) 相当. これ以上は明るくしない
static const CGFloat kDarkHighlightMaxLuminance = 0.12;	// 明るい文字と 4.5:1 以上のコントラストを保つ背景の上限


//-- LinearComponent
// sRGB の成分を線形化する
static CGFloat LinearComponent(CGFloat c)
{
	return (c <= 0.04045) ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4);
}


//-- RelativeLuminance
// sRGB 色の相対輝度
static CGFloat RelativeLuminance(CGFloat r, CGFloat g, CGFloat b)
{
	return 0.2126 * LinearComponent(r) + 0.7152 * LinearComponent(g) + 0.0722 * LinearComponent(b);
}


//-- ColorMixedToLuminance
// 色を target (白または黒) に向かって混ぜ, 指定の輝度に合わせる
static NSColor* ColorMixedToLuminance(NSColor* color, CGFloat target, CGFloat luminance)
{
	CGFloat r, g, b, a;
	[color getRed:&r green:&g blue:&b alpha:&a];
	CGFloat low = 0.0, high = 1.0;
	for(int i = 0; i < 24; i++){
		CGFloat t = (low + high) / 2.0;
		CGFloat y = RelativeLuminance(r + (target - r) * t, g + (target - g) * t, b + (target - b) * t);
		if((target > 0.5) == (y < luminance)){
			low = t;
		}else{
			high = t;
		}
	}
	CGFloat t = high;
	return [NSColor colorWithSRGBRed:(r + (target - r) * t)
							   green:(g + (target - g) * t)
								blue:(b + (target - b) * t)
							   alpha:a];
}


@implementation PreferenceUtilities

//-- transforColorNameToColor
// 色名をNSColorに変換する
+(NSColor*) transforColorNameToColor:(NSString*) value
{
	if (value != nil && ![value isKindOfClass:[NSNull class]] && [value isKindOfClass:[NSString class]]) {
		NSArray* colorTable = [value componentsSeparatedByString:@" "];
		if([colorTable count] >= 3){
			return	[NSColor colorWithCalibratedRed:[[colorTable objectAtIndex:0] floatValue]
											  green:[[colorTable objectAtIndex:1] floatValue]
											   blue:[[colorTable objectAtIndex:2] floatValue]
											  alpha:1.0];
		}
	}
	return [NSColor labelColor];
}


//-- transforFontNameToFont
// フォント名をNSFontに変換する
+(NSFont*) transforFontNameToFont:(NSString*) value
{
	if (value != nil && ![value isKindOfClass:[NSNull class]] && [value isKindOfClass:[NSString class]] && [value length] > 0) {
		NSArray* fontTable = [value componentsSeparatedByString:@" "];
		if([fontTable count] >= 2){
			NSString* sizeStr = [fontTable lastObject];
			CGFloat fontSize = [sizeStr floatValue];
			if (fontSize <= 0) fontSize = 12.0;
			NSRange sizeRange = [value rangeOfString:sizeStr options:NSBackwardsSearch];
			NSString* fontName = [[value substringToIndex:sizeRange.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
			NSFont* font = [NSFont fontWithName:fontName size:fontSize];
			if (font) return font;
		}
	}
	return [NSFont userFontOfSize:12.0];
}


//-- transforColorToWebColor
// NSColorをWebカラー表記に変換する
+(NSString*) transforColorToWebColor:(NSColor*) color
{
	if (color == nil || [color isKindOfClass:[NSNull class]]) return nil;
	if ([color isKindOfClass:[NSColor class]]){
		NSColor* rgb = [PreferenceUtilities sRGBColor:color];
		if (rgb == nil) return nil;
		return [NSString stringWithFormat:@"#%02x%02x%02x", (int)([rgb redComponent] * 0xFF)
				, (int)([rgb greenComponent] * 0xFF), (int)([rgb blueComponent] * 0xFF)];
	}
	return nil;
}


#pragma mark Appearance
//-- isDarkAppearance:
// ダークモードの外観かどうか. nil の場合はアプリケーションの外観で判断する
+(BOOL) isDarkAppearance:(NSAppearance*) appearance
{
	if (appearance == nil) appearance = [NSApp effectiveAppearance];
	if (appearance == nil) return NO;
	NSAppearanceName name = [appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
	return [name isEqualToString:NSAppearanceNameDarkAqua];
}


//-- colorWithLight:dark:
// 外観に応じて切り替わる色を作る
+(NSColor*) colorWithLight:(NSColor*) light dark:(NSColor*) dark
{
	return [NSColor colorWithName:nil dynamicProvider:^NSColor* (NSAppearance* appearance) {
		return [PreferenceUtilities isDarkAppearance:appearance] ? dark : light;
	}];
}


//-- adaptiveColorFromColor:role:
// ライトモードでは設定どおり, ダークモードでは読みやすく補正した色になる色を作る
+(NSColor*) adaptiveColorFromColor:(NSColor*) color role:(ColorRole) role
{
	if (color == nil) return nil;
	// ライトモードでは設定された色をそのまま使う
	return [PreferenceUtilities colorWithLight:color dark:[PreferenceUtilities colorForDarkAppearance:color role:role]];
}


//-- colorForDarkAppearance:role:
// 白地向けに選ばれた色を, 暗い背景で同程度のコントラストになるよう補正する.
// 色相はなるべく保ち, 文字色は白に, 背景色は黒に向かって混ぜる.
+(NSColor*) colorForDarkAppearance:(NSColor*) color role:(ColorRole) role
{
	NSColor* rgb = [PreferenceUtilities sRGBColor:color appearance:[NSAppearance appearanceNamed:NSAppearanceNameAqua]];
	if (rgb == nil) return color;
	CGFloat r, g, b, a;
	[rgb getRed:&r green:&g blue:&b alpha:&a];
	CGFloat luminance = RelativeLuminance(r, g, b);
	
	if (role == kColorRoleBackground){
		if (luminance <= kDarkHighlightMaxLuminance) return rgb;
		return ColorMixedToLuminance(rgb, 0.0, kDarkHighlightMaxLuminance);
	}
	// 白地 (輝度 1.0) に対するコントラスト比を暗い背景でも再現する
	CGFloat contrast = 1.05 / (luminance + 0.05);
	CGFloat target = MIN(contrast * (kDarkBackgroundLuminance + 0.05) - 0.05, kDarkForegroundMaxLuminance);
	if (target <= luminance) return rgb;
	return ColorMixedToLuminance(rgb, 1.0, target);
}


//-- sRGBColor:
// 現在の描画外観で sRGB 色に変換する (動的な色やカタログ色も扱える)
+(NSColor*) sRGBColor:(NSColor*) color
{
	if (color == nil || ![color isKindOfClass:[NSColor class]]) return nil;
	return [color colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
}


//-- sRGBColor:appearance:
// 指定した外観で sRGB 色に変換する
+(NSColor*) sRGBColor:(NSColor*) color appearance:(NSAppearance*) appearance
{
	if (color == nil || ![color isKindOfClass:[NSColor class]]) return nil;
	if (appearance == nil) appearance = [NSApp effectiveAppearance];
	if (appearance == nil) return [PreferenceUtilities sRGBColor:color];
	__block NSColor* result = nil;
	[appearance performAsCurrentDrawingAppearance:^{
		result = [color colorUsingColorSpace:[NSColorSpace sRGBColorSpace]];
	}];
	return result;
}


//-- adaptiveImage:darkColor:
// 灰色や黒の単色アイコンを, ライトモードでは元のまま, ダークモードでは指定色で塗って描く画像にする.
// 描画ハンドラは外観が変わると描き直されるので, 外観の切り替えにも追従する.
+(NSImage*) adaptiveImage:(NSImage*) image darkColor:(NSColor*) darkColor
{
	if (image == nil) return nil;
	NSImage* original = image;
	NSImage* adaptive = [NSImage imageWithSize:[original size] flipped:NO drawingHandler:^BOOL(NSRect rect) {
		if (![PreferenceUtilities isDarkAppearance:[NSAppearance currentDrawingAppearance]]){
			[original drawInRect:rect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
			return YES;
		}
		CGContextRef context = [[NSGraphicsContext currentContext] CGContext];
		CGContextBeginTransparencyLayer(context, NULL);
		[original drawInRect:rect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0];
		[darkColor set];
		NSRectFillUsingOperation(rect, NSCompositingOperationSourceAtop);
		CGContextEndTransparencyLayer(context);
		return YES;
	}];
	[adaptive setTemplate:NO];
	return adaptive;
}


//-- registerAdaptiveImagesNamed:darkColor:
// 名前付き画像 (xib から名前で参照される) を外観に追従する画像に置き換える
+(void) registerAdaptiveImagesNamed:(NSArray*) names darkColor:(NSColor*) darkColor
{
	for (NSString* name in names){
		NSImage* original = [NSImage imageNamed:name];
		if (original == nil) continue;
		NSImage* adaptive = [PreferenceUtilities adaptiveImage:original darkColor:darkColor];
		[original setName:nil];
		[adaptive setName:name];
	}
}


//-- image:tintedWithColor:
// 単色の画像 (外字など) を指定の色で塗り直す. 描画中に呼べば動的な色はその場の外観で解決される.
// 拡大縮小による劣化を避けるため, 元のビットマップと同じ画素数のまま塗り直す.
+(NSImage*) image:(NSImage*) mask tintedWithColor:(NSColor*) color
{
	if (mask == nil) return nil;
	NSColor* solid = [PreferenceUtilities sRGBColor:color];
	if (solid == nil) return mask;
	
	NSImageRep* source = [[mask representations] firstObject];
	NSInteger width = [source pixelsWide];
	NSInteger height = [source pixelsHigh];
	if (source == nil || width <= 0 || height <= 0) return mask;
	
	NSBitmapImageRep* bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
																	   pixelsWide:width
																	   pixelsHigh:height
																	bitsPerSample:8
																  samplesPerPixel:4
																		 hasAlpha:YES
																		 isPlanar:NO
																   colorSpaceName:NSCalibratedRGBColorSpace
																	  bytesPerRow:0
																	 bitsPerPixel:0];
	bitmap = [bitmap bitmapImageRepByRetaggingWithColorSpace:[NSColorSpace sRGBColorSpace]];
	if (bitmap == nil) return mask;
	
	NSRect rect = NSMakeRect(0, 0, width, height);
	[NSGraphicsContext saveGraphicsState];
	[NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap]];
	[[NSGraphicsContext currentContext] setImageInterpolation:NSImageInterpolationNone];
	[source drawInRect:rect];
	[solid set];
	NSRectFillUsingOperation(rect, NSCompositingOperationSourceAtop);
	[NSGraphicsContext restoreGraphicsState];
	
	NSImage* tinted = [[NSImage alloc] initWithSize:[mask size]];
	[tinted addRepresentation:bitmap];
	return tinted;
}


@end
