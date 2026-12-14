//	LineTextAttachmentCell.m
//	kotonoko
//
//	Copyright 2001 - 2014 Atsushi Tagami. All rights reserved.
//



#import "LineTextAttachmentCell.h"
#import "PreferenceUtilities.h"


@implementation LineTextAttachmentCell
@synthesize attachment = _attachment;

//-- init
// 初期化
-(id) init
{
	self = [super init];
	if(self){
		_width = 100.0f;
		_attachment = nil;
	}
	return self;
}



//-- drawWithFrame:inView:
//
-(void) drawWithFrame:(NSRect)cellFrame inView:(NSView *)aView
{
	[[PreferenceUtilities colorWithLight:[NSColor colorWithWhite:0.90f alpha:1.0]
									dark:[NSColor colorWithWhite:0.30f alpha:1.0]] set];
	NSBezierPath* line = [[NSBezierPath alloc] init];
	[line moveToPoint:NSMakePoint(cellFrame.origin.x + 4,
								  cellFrame.origin.y + cellFrame.size.height/2)];
	[line lineToPoint:NSMakePoint(cellFrame.origin.x + cellFrame.size.width,
								cellFrame.origin.y + cellFrame.size.height/2)];
	[line setLineWidth: 1.0f];
	[line stroke];
}


//-- drawWithFrame:inView:characterIndex:
-(void) drawWithFrame:(NSRect)cellFrame
			   inView:(NSView *)controlView
	   characterIndex:(NSUInteger)charIndex
{
	[self drawWithFrame:cellFrame inView:controlView];
}


//-- drawWithFrame:inView:characterIndex:
-(void) drawWithFrame:(NSRect)cellFrame
			   inView:(NSView *)controlView
	   characterIndex:(NSUInteger)charIndex
		layoutManager:(NSLayoutManager *)layoutManager
{
	[self drawWithFrame:cellFrame inView:controlView];
}


//-- highlight:withFrame:inView
-(void) highlight:(BOOL)flag
		withFrame:(NSRect)cellFrame
		   inView:(NSView *)aView
{
	
}


//-- cellBaselineOffset
//
-(NSPoint) cellBaselineOffset
{
	return NSMakePoint(0,0);
}

//-- cellSize
- (NSSize) cellSize
{
	return NSMakeSize(_width, 5);
}



//--- cellFrameForTextContainer:proposedLineFragment:glyphPosition:characterIndex:
- (NSRect) cellFrameForTextContainer:(NSTextContainer *)textContainer
				proposedLineFragment:(NSRect)lineFrag
					   glyphPosition:(NSPoint)position
					  characterIndex:(NSUInteger)charIndex
{
	_width = lineFrag.size.width - 16;
	return NSMakeRect(0,0, _width, 3);
}



//-- trackMouse:inRect:ofView:atCharacterIndex:untilMouseUp:
- (BOOL) trackMouse:(NSEvent *)theEvent
			inRect:(NSRect)cellFrame
			ofView:(NSView *)aTextView
  atCharacterIndex:(NSUInteger)charIndex
	  untilMouseUp:(BOOL)flag
{
	return NO;
}


//-- trackMouse:inRect:ofView:untilMouseUp:
- (BOOL) trackMouse:(NSEvent *)theEvent
			 inRect:(NSRect)cellFrame
			 ofView:(NSView *)aTextView
	   untilMouseUp:(BOOL)flag
{
	return NO;
}


//-- wantsToTrackMouse
-(BOOL) wantsToTrackMouse
{
	return NO;
}

//-- wantsToTrackMouseForEvent:inRect:ofView:atCharacterIndex:
-(BOOL) wantsToTrackMouseForEvent:(NSEvent *)theEvent
								   inRect:(NSRect)cellFrame
								   ofView:(NSView *)controlView
						 atCharacterIndex:(NSUInteger)charIndex
{
	return NO;
}



@end



#pragma mark -
@implementation TintedImageAttachmentCell

//-- initImageCell:tintColor:
// 初期化. image は単色 (黒) の画像を想定する
-(id) initImageCell:(NSImage*) image tintColor:(NSColor*) color
{
	self = [super initImageCell:image];
	if(self){
		_tintColor = color;
	}
	return self;
}


//-- drawWithFrame:inView:
// 描画時の外観で色を解決して画像を塗る
-(void) drawWithFrame:(NSRect)cellFrame inView:(NSView *)controlView
{
	NSImage* image = [self image];
	if(image == nil || _tintColor == nil){
		[super drawWithFrame:cellFrame inView:controlView];
		return;
	}
	// 外観ごとに解決した色が変わったときだけ塗り直す
	NSColor* resolved = [PreferenceUtilities sRGBColor:_tintColor];
	if(_tintedImage == nil || ![resolved isEqual:_tintedColor]){
		_tintedImage = [PreferenceUtilities image:image tintedWithColor:resolved];
		_tintedColor = resolved;
	}
	[_tintedImage drawInRect:cellFrame
			  fromRect:NSZeroRect
			 operation:NSCompositingOperationSourceOver
			  fraction:1.0
		respectFlipped:YES
				 hints:nil];
}

@end
