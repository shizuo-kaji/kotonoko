//	ImportProgressPanel.h
//	kotonoko
//
//	辞書の取り込み・索引作成の進み具合を示す小さなパネル (作業中もほかの操作はできる)
//

#import <Cocoa/Cocoa.h>

@interface ImportProgressPanel : NSObject

+(ImportProgressPanel*) sharedPanel;

// 作業を始める. 戻り値は作業の識別子.
-(NSUUID*) beginTaskWithTitle:(NSString*)title;
-(void) updateTask:(NSUUID*)task fraction:(double)fraction;
-(void) endTask:(NSUUID*)task;
// 中止ボタンが押されたか (作業スレッドから呼んでよい)
-(BOOL) isTaskCancelled:(NSUUID*)task;

@end
