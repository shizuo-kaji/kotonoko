//
//  WebViewController.m
//	kotonoko
//
//	Copyright 2001 - 2014 Atsushi Tagami. All rights reserved.
//


#import "WebViewController.h"
#import "EBookUtilities.h"
#import "ContentsHistory.h"
#import "NetDictionary.h"

static const CGFloat kMinPageZoom = 0.5;
static const CGFloat kMaxPageZoom = 3.0;
static const CGFloat kPageZoomStep = 1.2;
static void* const kEstimatedProgressContext = (void*)&kEstimatedProgressContext;

@interface WebViewController ()
@property (assign, nonatomic, readwrite) BOOL canMakeTextLarger;
@property (assign, nonatomic, readwrite) BOOL canMakeTextSmaller;
@end


@implementation WebViewController

-(instancetype) init
{
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _canMakeTextLarger = YES;
        _canMakeTextSmaller = YES;
    }
    return self;
}


-(void) dealloc
{
    [_webview removeObserver:self forKeyPath:@"estimatedProgress" context:kEstimatedProgressContext];
    _webview.navigationDelegate = nil;
    _webview.UIDelegate = nil;
}


//-- loadView
// WKWebView はコードで生成する (旧 WebView.xib の置き換え)
-(void) loadView
{
    if (_webview) return;
    WKWebViewConfiguration* configuration = [[WKWebViewConfiguration alloc] init];
    configuration.websiteDataStore = [WKWebsiteDataStore nonPersistentDataStore];

    _webview = [[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 392, 362) configuration:configuration];
    _webview.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _webview.navigationDelegate = self;
    _webview.UIDelegate = self;
    _webview.allowsBackForwardNavigationGestures = NO;
    _webview.allowsMagnification = YES;
    [_webview addObserver:self forKeyPath:@"estimatedProgress" options:NSKeyValueObservingOptionNew context:kEstimatedProgressContext];

    self.view = _webview;
}


#pragma mark Setter
//-- setIndicator
//
-(void) setIndicator:(NSProgressIndicator *)indicator
{
    _indicator = indicator;
    [self updateIndicator];
}


-(void) updateIndicator
{
    if (!_indicator) return;
    double max = [_indicator maxValue] > 0 ? [_indicator maxValue] : 1.0;
    [_indicator setDoubleValue:_webview.estimatedProgress * max];
}


-(void) observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context
{
    if (context == kEstimatedProgressContext) {
        [self updateIndicator];
    } else {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    }
}


#pragma mark Mathods
//-- stopLoading
//
-(void) stopLoading
{
    if([self.webview isLoading]){
        [self.webview stopLoading];
        if(_indicator){ [_indicator setHidden:YES]; }
    }
}


//-- loadURL
//
-(void) loadURL:(NSURL*) url
{
    if (!url) return;
    [self loadView];
    if(_indicator){
        [_indicator setHidden:NO];
    }
    [self.webview loadRequest:[NSURLRequest requestWithURL:url]];
}


#pragma mark Zoom
-(void) setPageZoom:(CGFloat) zoom
{
    zoom = MAX(kMinPageZoom, MIN(kMaxPageZoom, zoom));
    self.webview.pageZoom = zoom;
    self.canMakeTextLarger = (zoom < kMaxPageZoom - 0.001);
    self.canMakeTextSmaller = (zoom > kMinPageZoom + 0.001);
}

-(IBAction) makeTextLarger:(id)sender  { [self setPageZoom:self.webview.pageZoom * kPageZoomStep]; }
-(IBAction) makeTextSmaller:(id)sender { [self setPageZoom:self.webview.pageZoom / kPageZoomStep]; }
-(IBAction) makeTextStandardSize:(id)sender { [self setPageZoom:1.0]; }


#pragma mark Search
//-- searchInContent
// ページ内を検索して最初の一致を選択する
-(void) searchInContent:(NSString*) word
{
    if ([word length] == 0) return;
    WKFindConfiguration* configuration = [[WKFindConfiguration alloc] init];
    configuration.caseSensitive = NO;
    configuration.wraps = YES;
    [self.webview findString:word withConfiguration:configuration completionHandler:^(WKFindResult* result) {
        if (!result.matchFound) NSBeep();
    }];
}


#pragma mark WKNavigationDelegate
-(void) webView:(WKWebView *)webView didFinishNavigation:(WKNavigation *)navigation
{
    if(_indicator){ [_indicator setHidden:YES]; }
}


-(void) webView:(WKWebView *)webView didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error
{
    [self showErrorPage:error];
}


-(void) webView:(WKWebView *)webView didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error
{
    [self showErrorPage:error];
}


//-- showErrorPage
// エラーページを作成し表示する
-(void) showErrorPage:(NSError*) error
{
    if(_indicator){ [_indicator setHidden:YES]; }

    if ([[error domain] isEqualToString:NSURLErrorDomain] && [error code] == NSURLErrorCancelled) {
        return;
    }
    if ([[error domain] isEqualToString:WKErrorDomain] && [error code] == 102) { // frame load interrupted by policy change
        return;
    }

    NSString* folder = MakeHtmlFolder();
    [self.webview loadHTMLString:[self createErrorHtml:error] baseURL:[NSURL fileURLWithPath:folder isDirectory:YES]];
}


static NSString* EscapeHTML(NSString* string)
{
    if (!string) return @"";
    NSMutableString* s = [string mutableCopy];
    [s replaceOccurrencesOfString:@"&" withString:@"&amp;" options:0 range:NSMakeRange(0, [s length])];
    [s replaceOccurrencesOfString:@"<" withString:@"&lt;" options:0 range:NSMakeRange(0, [s length])];
    [s replaceOccurrencesOfString:@">" withString:@"&gt;" options:0 range:NSMakeRange(0, [s length])];
    return s;
}


//-- createErrorHtml
// エラー処理
-(NSString*) createErrorHtml:(NSError*) error
{
    NSMutableString* html = [[NSMutableString alloc] init];
    [html appendString:@"<html><head>"
     @"<meta http-equiv='Content-Type' content='text/html; charset=utf-8'/>"
     @"<meta name='color-scheme' content='light dark'>"
     @"<link rel='stylesheet' href='styles.css' type='text/css'>"];
    [html appendFormat:@"<title>%@</title>", EscapeHTML([error localizedDescription])];
    [html appendString:@"</head><body><div class=\"error-container\">"];
    [html appendFormat:@"<p class=\"error-title\">%@</p>", EscapeHTML([error localizedDescription])];
    if([error localizedRecoverySuggestion]){
        [html appendFormat:@"<p class=\"error-message\">%@</p>", EscapeHTML([error localizedRecoverySuggestion])];
    }
    [html appendString:@"</div></body></html>"];

    return html;
}


//-- webView:decidePolicyForNavigationAction:decisionHandler:
// 辞書サイト内のリンクはそのまま表示し, 外部サイトへのリンクはブラウザで開く
-(void) webView:(WKWebView *)webView decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler
{
    NSURL* url = navigationAction.request.URL;
    if (navigationAction.navigationType == WKNavigationTypeLinkActivated && navigationAction.targetFrame.isMainFrame) {
        NSString* identify = [[_history currentURL] host];
        id dictionary = [[DictionaryManager sharedDictionaryManager] dictionaryForIdentity:identify];
        if(dictionary && [dictionary isKindOfClass:[NetDictionary class]]){
            if([dictionary isDictionaryHost:[url host]]){
                decisionHandler(WKNavigationActionPolicyAllow);
                NSURL* historyURL = [NSURL URLWithString:[NSString stringWithFormat:@"web://%@/%@", identify, [url absoluteString]]];
                if(historyURL && ![[_history currentURL] isEqual:historyURL]){
                    [_history setCurrentURL:historyURL];
                }
            }else{
                decisionHandler(WKNavigationActionPolicyCancel);
                if (url) [[NSWorkspace sharedWorkspace] openURL:url];
            }
            return;
        }
    }
    decisionHandler(WKNavigationActionPolicyAllow);
}


#pragma mark WKUIDelegate
//-- 新しいウィンドウを開くリンク (target="_blank") は同じビューで開く
-(WKWebView *) webView:(WKWebView *)webView createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration forNavigationAction:(WKNavigationAction *)navigationAction windowFeatures:(WKWindowFeatures *)windowFeatures
{
    if (navigationAction.request.URL) {
        [webView loadRequest:navigationAction.request];
    }
    return nil;
}

@end
