#!/bin/bash
set -eu
export PATH="$HOME/.cargo/bin:$PATH"
tmp=$(mktemp -d)
cp -R src Cargo.* build.rs Preview.h MenuExtras.h panel.m "$tmp/"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
python3 - <<'PY'
p='panel.m'
s=open(p).read().replace('@interface KeyPanel','''@interface TestDrag:NSObject
@property NSPasteboard *draggingPasteboard;
@end
@implementation TestDrag
-(id)draggingSource{return nil;}
-(NSDragOperation)draggingSourceOperationMask{return NSDragOperationCopy;}
@end
@interface KeyPanel''').replace(' change = -1;', ''' [self place];
 for(int pass=0;pass<6;pass++){
 testPoint=NSMakePoint(NSMidX(panel.frame),NSMaxY(panel.frame));
 [self trackHover];NSTimer *first=hoverTimer;assert(first);
 testPoint.x+=40;[self trackHover];assert(first==hoverTimer);
 if(pass%2==0){
 testPoint=NSZeroPoint;[self mouseExited:nil];assert(!hoverTimer);
 [self hoverOpen:first];assert(!expanded);
 }else{
 [first fire];assert(expanded);testPoint=NSZeroPoint;[self closeIfOutside];assert(!expanded);
 }
 }
 TestDrag *drag=[TestDrag new];
 NSPasteboard *p=[NSPasteboard pasteboardWithUniqueName];drag.draggingPasteboard=p;
 assert(([p writeObjects:@[[NSURL fileURLWithPath:@"/tmp/a.txt"],[NSURL fileURLWithPath:@"/tmp/b.txt"]]]));
 assert([self draggingEntered:(id)drag]==NSDragOperationCopy);
 assert([self performDragOperation:(id)drag]);assert(count(0)==2);
 erase(0,SIZE_MAX);[self pasteFiles];assert(count(0)==2);
 [self check:nil];assert(count(1)==2);
 for(int j=0;j<11;j++)add(0,true,[NSString stringWithFormat:@"/tmp/File%d.pdf",j].UTF8String);
 [self refresh];assert(!panel.canBecomeKeyWindow);
 NSScrollView *grid=self.subviews.lastObject;
 assert(grid.hasVerticalScroller && grid.frame.size.height==151);
 NSView *doc=grid.documentView;
 assert(NSMaxX(doc.subviews[4].frame)+18<=grid.frame.size.width);
 assert(doc.subviews[10].frame.origin.y==158);
 Row *card=(Row*)doc.subviews[0];assert([card.fullText isEqual:@"File10.pdf"]);
 [card hover:YES];[card hover:NO];[card presentInfo];assert(card.bubble.visible && card.bubble.ignoresMouseEvents);
 [card hideInfo];card.copyAction(card.value);assert(self.alphaValue==.75 && [self viewWithTag:445]);
 assert(files(p).count==1);
 NSString *longText=[@"Строка 1" stringByAppendingFormat:@"%C%@",10,[@"а" stringByPaddingToLength:3000 withString:@"б" startingAtIndex:0]];
 add(1,false,longText.UTF8String);tab=1;[self refresh];
 doc=self.subviews.lastObject;card=(Row*)doc.subviews[0];
 assert([card.fullText isEqual:longText]);[card presentInfo];assert(card.reader.hasVerticalScroller);
 HintText *hint=card.reader.documentView;assert([[hint ending:@"длинный текст"] isEqual:@"длинный текст..."]);assert([[hint ending:@"Пример."] isEqual:@"Пример..."]);
 [card.reader.documentView scrollPoint:NSMakePoint(0,NSHeight(card.reader.documentView.bounds))];
 assert(NSMaxY(card.reader.documentVisibleRect)==NSHeight(hint.bounds));
 [card.reader.documentView scrollPoint:NSZeroPoint];assert(NSMinY(card.reader.documentVisibleRect)==0);
 [self refresh];assert(!card.bubble);
 tab=IconsTab;[self refresh];assert(![self viewWithTag:444]);
 for(tab=0;tab<2;tab++){
 erase(tab,SIZE_MAX);
 for(int j=0;j<=11;j++){
 if(j)add(tab,tab==0,[NSString stringWithFormat:@"/tmp/%d.pdf",j].UTF8String);
 [self refresh];NSView *v=self.subviews.lastObject;
 assert([v isKindOfClass:NSScrollView.class]==(j>10));
 if(j<=10)for(NSView *child in v.subviews)assert(NSContainsRect(v.bounds,child.frame));
 }
 erase(tab,0);[self refresh];assert([self.subviews.lastObject isKindOfClass:Canvas.class]);
 }
 for(int lang=0;lang<2;lang++){
 english=lang;[self buildMenu];
 for(int step=0;step<3;step++){
 [self showGuide:step];assert(guide.visible && !guide.canBecomeKeyWindow);
 for(NSView *view in guide.contentView.subviews)assert(NSContainsRect(guide.contentView.bounds,view.frame));
 }
 [self nextGuide];assert(!guide);
tab=0;[self refresh];
 assert([[[status.menu itemAtIndex:1] title] containsString:lang?@"Русский":@"English"]);
 assert([[(NSButton*)self.subviews[2] title] isEqual:lang?@"Files":@"Файлы"]);
 }
 erase(0,SIZE_MAX);tab=0;
 add(0,true,"/tmp/Plan.pdf");[self refresh];
 doc=self.subviews.lastObject;card=(Row*)doc.subviews[0];
 NSButton *pin=(NSButton*)card.subviews.lastObject;
 NSButton *remove=(NSButton*)card.subviews[card.subviews.count-2];
 assert(NSMidY(pin.frame)==NSMidY(remove.frame));
 assert(NSMinX(pin.frame)==4 && NSWidth(card.bounds)-NSMaxX(remove.frame)==4);
 assert(pin.action==@selector(pinFile:));[self pinFile:pin];
 assert(pins.count==1 && count(0)==0);
 pins=[[NSUserDefaults.standardUserDefaults stringArrayForKey:@"PinnedPaths"] mutableCopy];
 assert([pins.firstObject isEqual:@"/tmp/Plan.pdf"]);
 add(0,true,"/tmp/Other.pdf");[self refresh];
 doc=self.subviews.lastObject;card=(Row*)doc.subviews[0];assert([card.fullText isEqual:@"Plan.pdf"]);
 assert(doc.subviews[1].frame.origin.x==88);
 [self pinFile:(NSButton*)card.subviews.lastObject];assert(!pins.count && count(0)==2);
 erase(1,SIZE_MAX);tab=1;
 NSBitmapImageRep *sample=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:32 pixelsHigh:32 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
 [p clearContents];[p setData:[sample representationUsingType:NSBitmapImageFileTypePNG properties:@{}] forType:NSPasteboardTypePNG];
 [self check:nil];assert(captures.count==1 && count(1)==1);
 NSString *path=captures.anyObject;assert(mediaFrame([NSURL fileURLWithPath:path],NO,144));
 doc=self.subviews.lastObject;card=(Row*)doc.subviews[0];[self pinFile:(NSButton*)card.subviews.lastObject];
 doc=self.subviews.lastObject;card=(Row*)doc.subviews[0];
 card.thumb=mediaFrame([NSURL fileURLWithPath:path],NO,144);
 [self refresh];doc=self.subviews.lastObject;card=(Row*)doc.subviews[0];assert(card.thumb!=nil);
 [self clearHistory];[self pruneImages:YES];assert([NSFileManager.defaultManager fileExistsAtPath:path]);
 doc=self.subviews.lastObject;card=(Row*)doc.subviews[0];[self pinFile:(NSButton*)card.subviews.lastObject];
 [self pruneImages:YES];assert(![NSFileManager.defaultManager fileExistsAtPath:path]);
 erase(0,SIZE_MAX);erase(1,SIZE_MAX);tab=1;
 add(1,false,"Test link");add(1,true,"/tmp/example.pdf");[self refresh];
 doc=self.subviews.lastObject;card=(Row*)doc.subviews[1];[self pinFile:(NSButton*)card.subviews.lastObject];
 assert(textPins.count==1 && count(1)==1);
 [self pinAllFiles];assert(pins.count==1 && tab==0);
 tab=1;[self refresh];doc=self.subviews.lastObject;card=(Row*)doc.subviews[0];
 [self pinFile:(NSButton*)card.subviews.lastObject];assert(textPins.count==0);
 tab=0;for(int j=0;j<20;j++)add(0,true,[NSString stringWithFormat:@"/tmp/batch%d.png",j].UTF8String);
 [self pinAllFiles];assert(pins.count==21 && count(0)==0);
 [pins removeAllObjects];[self savePins];
 [p releaseGlobally];fprintf(stderr,"drop, paste, history OK");exit(0);
 change = -1;''').replace('if (!AXIsProcessTrusted()) {','if(YES){').replace('- (void)access {','- (void)access {self.alphaValue=.75;return;').replace('NSPasteboard.generalPasteboard','testBoard').replace('#import <ServiceManagement/ServiceManagement.h>','#import <ServiceManagement/ServiceManagement.h>\nstatic NSPasteboard *testBoard;').replace('drag.draggingPasteboard=p;', 'testBoard=p;drag.draggingPasteboard=p;change=-1;')
s=s.replace('"PinnedText"','"SmokePinnedText"').replace('"PinnedPaths"', '"SmokePinnedPaths"')
s=s.replace("NSPoint p = NSEvent.mouseLocation;", "NSPoint p = testPoint;").replace("static NSPasteboard *testBoard;", "static NSPoint testPoint; static NSPasteboard *testBoard;").replace('[NSUserDefaults.standardUserDefaults boolForKey:@"DisableHover"]','NO').replace("NSEvent.pressedMouseButtons","0")
open(p,'w').write(s)
PY
cargo run
