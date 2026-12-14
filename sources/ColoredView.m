//	ColoredView.m
//	kotonoko
//
//	Copyright 2001 - 2014 Atsushi Tagami. All rights reserved.
//

#import "ColoredView.h"
#import "PreferenceUtilities.h"


@implementation ColoredView

//-- dealloc
// 後片付け



//-- awakeFromNib
// グラデーションを取得する
-(void) awakeFromNib
{
	
	[self updateGradient];
}


//-- updateGradient
// 外観 (ライト/ダーク) に合わせたグラデーションを作る
-(void) updateGradient
{
	NSColor* startColor;
	NSColor* endColor;
	if([PreferenceUtilities isDarkAppearance:[self effectiveAppearance]]){
		startColor = [NSColor colorWithCalibratedRed:.16 green:.22 blue:.30 alpha:1.0];
		endColor = [NSColor colorWithCalibratedRed:.20 green:.21 blue:.23 alpha:1.0];
	}else{
		startColor = [NSColor colorWithCalibratedRed:.467 green:.588 blue:.71 alpha:1.0];
		endColor = [NSColor colorWithCalibratedRed:.85 green:.87 blue:.90 alpha:1.0];
	}
	_backgroundGradient = [[NSGradient alloc] initWithStartingColor:startColor endingColor:endColor];
}


//-- viewDidChangeEffectiveAppearance
// 外観が変わったら描き直す
-(void) viewDidChangeEffectiveAppearance
{
	[super viewDidChangeEffectiveAppearance];
	[self updateGradient];
	[self setNeedsDisplay:YES];
}


//-- drawRect
// 
-(void) drawRect:(NSRect)rect {
	NSRect bounds = [self bounds];
	
	[self updateGradient];
	//bounds.size.height -= 1;
	[_backgroundGradient drawInRect:bounds angle:90.0];
	//[[NSColor colorWithDeviceRed:0.85 green:0.87 blue:0.90 alpha:1.0 ] set];
	// NSRectFill(bounds);
	[[NSColor grayColor] set];
	
	[NSBezierPath strokeLineFromPoint:NSMakePoint(bounds.origin.x, bounds.origin.y + bounds.size.height)
							  toPoint:NSMakePoint(bounds.origin.x + bounds.size.width, bounds.origin.y + bounds.size.height)];
	
}

@end
