//	PreferenceUtilities.h
//	kotonoko
//
//	Copyright 2001 - 2014 Atsushi Tagami. All rights reserved.
//

#import <Cocoa/Cocoa.h>

// 色設定の使われ方 (ダークモードでの補正方法が異なる)
typedef enum {
	kColorRoleForeground = 0,	// 文字色: 暗い背景上で読めるよう明るくする
	kColorRoleBackground = 1	// 背景色 (検索語の強調など): 明るい文字が読めるよう暗くする
} ColorRole;


@interface PreferenceUtilities : NSObject {
}

+(NSColor*) transforColorNameToColor:(NSString*) value;
+(NSFont*) transforFontNameToFont:(NSString*) value;
+(NSString*) transforColorToWebColor:(NSColor*) color;

// 外観 (ライト/ダーク) への対応
+(BOOL) isDarkAppearance:(NSAppearance*) appearance;
+(NSColor*) colorWithLight:(NSColor*) light dark:(NSColor*) dark;
+(NSColor*) adaptiveColorFromColor:(NSColor*) color role:(ColorRole) role;
+(NSColor*) colorForDarkAppearance:(NSColor*) color role:(ColorRole) role;
+(NSColor*) sRGBColor:(NSColor*) color;
+(NSColor*) sRGBColor:(NSColor*) color appearance:(NSAppearance*) appearance;
+(NSImage*) image:(NSImage*) mask tintedWithColor:(NSColor*) color;
+(NSImage*) adaptiveImage:(NSImage*) image darkColor:(NSColor*) darkColor;
+(void) registerAdaptiveImagesNamed:(NSArray*) names darkColor:(NSColor*) darkColor;

@end
