//	LineTextAttachmentCell.h
//	kotonoko
//
//	Copyright 2001 - 2014 Atsushi Tagami. All rights reserved.
//



#import <Cocoa/Cocoa.h>


@interface LineTextAttachmentCell : NSObject <NSTextAttachmentCell> {
	__weak NSTextAttachment* _attachment;
	CGFloat	_width;
}

@property (weak) NSTextAttachment* attachment;


@end


// 外字のような単色の画像を, 描画時の外観 (ライト/ダーク) に合わせた色で描く添付セル
@interface TintedImageAttachmentCell : NSTextAttachmentCell {
	NSImage* _tintedImage;
	NSColor* _tintedColor;
}

@property (strong, nonatomic) NSColor* tintColor;

-(id) initImageCell:(NSImage*) image tintColor:(NSColor*) color;

@end
