//	FontCell.m
//	kotonoko
//
//	Copyright 2001 - 2014 Atsushi Tagami. All rights reserved.
//

#import "FontCell.h"
#import "PreferenceUtilities.h"
#import "FontTableElement.h"

@implementation FontCell

//-- drawBezelWithFrame
// 背景を描く
-(void) drawBezelWithFrame:(NSRect)frame inView:(NSView*)view
{
	if([self state] == NSControlStateValueOff){
		[[NSColor textBackgroundColor] set];
	}else{
		[[NSColor selectedTextBackgroundColor] set];
	}
	NSRectFill(frame);
}


//-- drawInteriorWithFrame
// 文字を表示する
-(void) drawInteriorWithFrame:(NSRect)frame inView:(NSView*)view
{
	[NSGraphicsContext saveGraphicsState];
	NSRect innerRect = NSInsetRect(frame, 1.5, 1.5);
	
	NSImage* image = [self fontImage];
	NSSize imageSize = [image size]; 
	NSPoint imageOrigin = NSMakePoint(ceil((innerRect.size.width - imageSize.width) / 2 + innerRect.origin.x),  
									  innerRect.origin.y + 4.0 + imageSize.height);
    NSRect imageRect = NSMakeRect(ceil((innerRect.size.width - imageSize.width) / 2 + innerRect.origin.x),
                                  innerRect.origin.y + 4.0 , //+ imageSize.height,
                                  imageSize.width,
                                  imageSize.height);
    // 外字画像は黒で作られるので, 外観に合わせた文字色で塗ってから描く
    image = [PreferenceUtilities image:image tintedWithColor:[NSColor textColor]];
    [image drawInRect:imageRect fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1.0 respectFlipped:YES hints:nil];
    //[image compositeToPoint:imageOrigin operation:NSCompositingOperationSourceOver];
	
	NSFont* font = [self font];
	CGFloat fontHeight = [font ascender] - [font descender] + 3.0;
	NSRect fontRect = NSMakeRect(innerRect.origin.x, imageOrigin.y + 4.0, innerRect.size.width, fontHeight);
	
	NSMutableParagraphStyle *parapraphStyle = [[NSMutableParagraphStyle alloc] init];
	[parapraphStyle setAlignment:[self alignment]];
	[parapraphStyle setLineBreakMode:[self lineBreakMode]];
	NSColor* fontColor = [[self representedObject] useAlternativeString] ? [NSColor labelColor] : [NSColor secondaryLabelColor];
	NSDictionary* stringAttributes = [NSDictionary dictionaryWithObjectsAndKeys:
									  [self font], NSFontAttributeName,
									  fontColor, NSForegroundColorAttributeName,
									  parapraphStyle, NSParagraphStyleAttributeName, nil];
	[[self title] drawInRect:fontRect withAttributes:stringAttributes];
	[NSGraphicsContext restoreGraphicsState];	
}



//-- title
// タイトル文字列を返す
-(NSString*) title
{
	return [[self representedObject] alternativeString];
}


//-- fontImage
// フォントの画像を返す
-(NSImage*) fontImage
{
	return [[self representedObject] imageRepresentation];
}



@end
