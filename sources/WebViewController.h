//
//  WebViewController.h
//	kotonoko
//
//	Copyright 2001 - 2014 Atsushi Tagami. All rights reserved.
//

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

@class ContentsHistory;

// ネット辞書の表示 (WKWebView)
@interface WebViewController : NSViewController <WKNavigationDelegate, WKUIDelegate>

@property (strong, nonatomic, readonly) WKWebView* webview;
@property (strong, nonatomic) ContentsHistory* history;
@property (weak, nonatomic, setter=setIndicator:) NSProgressIndicator* indicator;
@property (assign, nonatomic, readonly) BOOL canMakeTextLarger;
@property (assign, nonatomic, readonly) BOOL canMakeTextSmaller;

-(instancetype) init;

-(void) stopLoading;
-(void) loadURL:(NSURL*) url;
-(void) searchInContent:(NSString*) word;

-(IBAction) makeTextLarger:(id)sender;
-(IBAction) makeTextSmaller:(id)sender;
-(IBAction) makeTextStandardSize:(id)sender;

@end
