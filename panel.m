#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <ImageIO/ImageIO.h>
#import <ServiceManagement/ServiceManagement.h>
extern void add(size_t, bool, const char *);
extern size_t count(size_t);
extern const char *read_item(size_t, size_t, bool *);
extern void erase(size_t, size_t);
static BOOL english;
static NSString *L(NSString *ru, NSString *en) { return english ? en : ru; }
@interface Canvas : NSView
@end
@implementation Canvas
- (BOOL)isFlipped {
  return YES;
}
@end
#import "Preview.h"
@interface HoverButton : NSButton
@property NSTrackingArea *area;
@property BOOL selectedTab;
@end
@implementation HoverButton
- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_area)
    [self removeTrackingArea:_area];
  _area = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                       options:NSTrackingActiveAlways | NSTrackingInVisibleRect |
                                               NSTrackingMouseEnteredAndExited
                                         owner:self
                                      userInfo:nil];
  [self addTrackingArea:_area];
}
- (void)highlightHover:(BOOL)inside {
  if (_selectedTab || !self.enabled)
    return;
  [NSAnimationContext
      runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = .14;
        ctx.allowsImplicitAnimation = YES;
        self.layer.backgroundColor = rgb(0xffffff, inside ? .19 : 0).CGColor;
      }
      completionHandler:nil];
}
- (void)mouseEntered:(NSEvent *)e {
  [self highlightHover:YES];
}
- (void)mouseExited:(NSEvent *)e {
  [self highlightHover:NO];
}
@end
@interface HintText : Canvas
@property NSArray<NSString *> *lines;
@property NSDictionary *attrs;
@property CGFloat step;
@end
@implementation HintText
- (NSString *)ending:(NSString *)line {
  NSString *tail = [line
      stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" .…\t"]];
  while (tail.length && [[tail stringByAppendingString:@"..."] sizeWithAttributes:_attrs].width >
                            self.bounds.size.width) {
    NSRange space = [tail rangeOfCharacterFromSet:NSCharacterSet.whitespaceCharacterSet
                                          options:NSBackwardsSearch];
    NSUInteger cut = space.location == NSNotFound
                         ? [tail rangeOfComposedCharacterSequenceAtIndex:tail.length - 1].location
                         : space.location;
    tail = [tail substringToIndex:cut];
  }
  return [tail stringByAppendingString:@"..."];
}
- (void)drawRect:(NSRect)dirty {
  NSRect r = self.visibleRect;
  NSInteger last = MIN((NSInteger)_lines.count, (NSInteger)floor((NSMaxY(r) + .01) / _step)) - 1;
  BOOL more = last + 1 < _lines.count;
  if (more)
    while (last > 0 && !_lines[last].length)
      last--;
  for (NSInteger i = MAX(0, floor(NSMinY(r) / _step)); i <= last; i++) {
    NSString *line = (more && i == last) ? [self ending:_lines[i]] : _lines[i];
    [line drawAtPoint:NSMakePoint(0, i * _step) withAttributes:_attrs];
  }
}
@end
static NSImage *mediaFrame(NSURL *url, BOOL movie, int pixels) {
  CGImageRef frame = NULL;
  if (movie) {
    AVAssetImageGenerator *generator =
        [[AVAssetImageGenerator alloc] initWithAsset:[AVURLAsset URLAssetWithURL:url options:nil]];
    generator.appliesPreferredTrackTransform = YES;
    generator.maximumSize = CGSizeMake(pixels, pixels);
    frame = [generator copyCGImageAtTime:kCMTimeZero actualTime:NULL error:NULL];
  } else {
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (src) {
      frame = CGImageSourceCreateThumbnailAtIndex(
          src, 0, (__bridge CFDictionaryRef) @{
            (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
            (id)kCGImageSourceCreateThumbnailWithTransform : @YES,
            (id)kCGImageSourceShouldCacheImmediately : @YES,
            (id)kCGImageSourceThumbnailMaxPixelSize : @(pixels)
          });
      CFRelease(src);
    }
  }
  if (!frame)
    return nil;
  NSImage *result = [[NSImage alloc] initWithCGImage:frame size:NSZeroSize];
  CGImageRelease(frame);
  return result;
}
static NSOperationQueue *mediaQueue(void) {
  static NSOperationQueue *q;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    q = [NSOperationQueue new];
    q.maxConcurrentOperationCount = 2;
    q.qualityOfService = NSQualityOfServiceUserInitiated;
  });
  return q;
}
@interface Row : Canvas <NSDraggingSource>
@property id<NSPasteboardWriting> value;
@property(copy) NSString *fullText;
@property NSTrackingArea *hoverArea;
@property NSImage *thumb;
@property AVPlayer *player;
@property AVPlayerLooper *looper;
@property BOOL movie;
@property NSPanel *bubble;
@property NSScrollView *reader;

@property(copy) void (^copyAction)(id);
@end
@implementation Row
- (void)applyImage:(NSImage *)img icon:(Preview *)icon {
  Row *row = self;
  BOOL movie = _movie;
  row.thumb = img;
  icon.hidden = YES;
  NSImageView *iv = [NSImageView imageViewWithImage:img];
  iv.frame = NSMakeRect(22, 6, 37, 41);
  iv.wantsLayer = YES;
  iv.layer.cornerRadius = 6;
  iv.layer.masksToBounds = YES;
  iv.imageScaling = NSImageScaleProportionallyUpOrDown;
  [row addSubview:iv positioned:NSWindowBelow relativeTo:icon];
  if (movie) {
    NSTextField *badge = [NSTextField labelWithString:@"▶"];
    badge.frame = NSMakeRect(32, 18, 17, 17);
    badge.font = [NSFont systemFontOfSize:11];
    badge.alignment = NSTextAlignmentCenter;
    badge.textColor = NSColor.whiteColor;
    badge.wantsLayer = YES;
    badge.layer.backgroundColor = rgb(0x000000, .62).CGColor;
    badge.layer.cornerRadius = 8;
    [row addSubview:badge];
  }
  if (row.bubble) {
    [row hideInfo];
    [row presentInfo];
  }
}
- (void)prepareMedia:(NSURL *)url fallback:(Preview *)icon cached:(NSImage *)cached {
  NSString *ext = url.pathExtension.lowercaseString;
  BOOL movie = [@[ @"mov", @"mp4", @"m4v", @"avi", @"webm", @"mkv" ] containsObject:ext];
  if (!movie && ![@[
        @"jpg", @"jpeg", @"heic", @"heif", @"png", @"gif", @"webp", @"avif", @"tiff", @"tif",
        @"bmp", @"dng"
      ] containsObject:ext])
    return;
  _movie = movie;
  if (cached) {
    [self applyImage:cached icon:icon];
    return;
  }
  __weak Row *weak = self;
  [mediaQueue() addOperationWithBlock:^{
    @autoreleasepool {
      if (!weak)
        return;
      NSImage *img = mediaFrame(url, movie, 144);
      if (!img)
        return;
      [[NSOperationQueue mainQueue] addOperationWithBlock:^{
        Row *row = weak;
        if (!row || !row.window)
          return;
        [row applyImage:img icon:icon];
      }];
    }
  }];
}
- (void)presentMedia {
  NSRect anchor = self.window.frame;
  NSSize size = _thumb.size;
  CGFloat scale = MIN(400 / size.width, 260 / size.height);
  CGFloat w = MAX(224, ceil(size.width * scale) + 20), h = ceil(size.height * scale) + 46;
  _bubble = [[NSPanel alloc]
      initWithContentRect:NSMakeRect(NSMidX(anchor) - w / 2, NSMinY(anchor) - h - 8, w, h)
                styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                  backing:NSBackingStoreBuffered
                    defer:NO];
  _bubble.opaque = NO;
  _bubble.backgroundColor = NSColor.clearColor;
  _bubble.ignoresMouseEvents = YES;
  _bubble.level = self.window.level + 1;
  _bubble.hidesOnDeactivate = NO;
  _bubble.collectionBehavior = self.window.collectionBehavior;
  NSView *base = _bubble.contentView;
  base.wantsLayer = YES;
  base.layer.cornerRadius = 16;
  base.layer.backgroundColor = rgb(0x101827, .98).CGColor;
  NSTextField *caption = [NSTextField labelWithString:_fullText];
  caption.frame = NSMakeRect(10, 9, w - 20, 18);
  caption.textColor = NSColor.whiteColor;
  caption.alignment = NSTextAlignmentCenter;
  caption.lineBreakMode = NSLineBreakByTruncatingMiddle;
  [base addSubview:caption];
  NSRect mediaRect = NSMakeRect(10, 36, w - 20, h - 46);
  NSURL *url = (NSURL *)_value;
  if (_movie) {
    AVQueuePlayer *queue = [AVQueuePlayer queuePlayerWithItems:@[]];
    queue.muted = YES;
    queue.volume = 0;
    _player = queue;
    _looper = [AVPlayerLooper playerLooperWithPlayer:queue
                                        templateItem:[AVPlayerItem playerItemWithURL:url]];
    AVPlayerLayer *video = [AVPlayerLayer playerLayerWithPlayer:queue];
    video.videoGravity = AVLayerVideoGravityResizeAspect;
    NSView *host = [[NSView alloc] initWithFrame:mediaRect];
    host.layer = video;
    host.wantsLayer = YES;
    [base addSubview:host];
  } else {
    NSImageView *iv = [NSImageView imageViewWithImage:_thumb];
    iv.frame = mediaRect;
    iv.imageScaling = NSImageScaleProportionallyUpOrDown;
    [base addSubview:iv];
    __weak NSImageView *weak = iv;
    [mediaQueue() addOperationWithBlock:^{
      @autoreleasepool {
        if (!weak)
          return;
        NSImage *large = mediaFrame(url, NO, 840);
        if (large)
          [[NSOperationQueue mainQueue] addOperationWithBlock:^{
            weak.image = large;
          }];
      }
    }];
  }
  [_bubble orderFrontRegardless];
  [_player play];
}

- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_hoverArea)
    [self removeTrackingArea:_hoverArea];
  _hoverArea =
      [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                   options:NSTrackingActiveAlways | NSTrackingInVisibleRect |
                                           NSTrackingMouseEnteredAndExited
                                     owner:self
                                  userInfo:nil];
  [self addTrackingArea:_hoverArea];
}
- (void)hideInfo {
  [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(showInfo) object:nil];
  if (_reader)
    [NSNotificationCenter.defaultCenter removeObserver:self
                                                  name:NSViewBoundsDidChangeNotification
                                                object:_reader.contentView];

  [_player pause];
  [_looper disableLooping];
  _looper = nil;
  _player = nil;
  [_bubble orderOut:nil];
  _bubble = nil;
  _reader = nil;
}
- (void)viewWillMoveToWindow:(NSWindow *)window {
  [self hideInfo];
  [super viewWillMoveToWindow:window];
}
- (void)hover:(BOOL)inside {
  BOOL reduce = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
  [NSAnimationContext
      runAnimationGroup:^(NSAnimationContext *ctx) {
        ctx.duration = inside ? .16 : .20;
        ctx.allowsImplicitAnimation = YES;
        self.layer.backgroundColor = rgb(0xffffff, inside ? .23 : .11).CGColor;
        self.layer.borderColor = rgb(0xffffff, inside ? .52 : .14).CGColor;
        for (NSView *v in self.subviews) {
          if ([v isKindOfClass:Preview.class] && !reduce)
            v.animator.frame = inside ? NSMakeRect(26, 6, 30, 36) : NSMakeRect(26, 9, 30, 36);
          if ([v isKindOfClass:NSButton.class])
            v.animator.alphaValue = inside ? 1 : .48;
        }
      }
      completionHandler:nil];
}
- (void)mouseExited:(NSEvent *)e {
  [self hover:NO];
  [self hideInfo];
}
- (void)mouseEntered:(NSEvent *)e {
  [self hideInfo];
  [self hover:YES];
  [self performSelector:@selector(showInfo) withObject:nil afterDelay:.32];
}
- (void)showInfo {
  if (!self.window || NSEvent.pressedMouseButtons ||
      !NSPointInRect([self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil],
                     self.visibleRect))
    return;
  [self presentInfo];
}
- (void)presentInfo {
  if (_thumb) {
    [self presentMedia];
    return;
  }
  NSRect anchor = self.window.frame;
  NSFont *font = [NSFont systemFontOfSize:13];
  NSDictionary *attrs =
      @{NSFontAttributeName : font, NSForegroundColorAttributeName : NSColor.whiteColor};
  CGFloat w = MIN(400, MAX(110, ceil([_fullText sizeWithAttributes:attrs].width) + 6));
  NSTextStorage *storage = [[NSTextStorage alloc] initWithString:_fullText attributes:attrs];
  NSLayoutManager *layout = [NSLayoutManager new];
  NSTextContainer *box = [[NSTextContainer alloc] initWithSize:NSMakeSize(w, CGFLOAT_MAX)];
  box.lineFragmentPadding = 0;
  [layout addTextContainer:box];
  [storage addLayoutManager:layout];
  [layout ensureLayoutForTextContainer:box];
  NSMutableArray *lines = [NSMutableArray array];
  for (NSUInteger i = 0; i < layout.numberOfGlyphs;) {
    NSRange range;
    [layout lineFragmentRectForGlyphAtIndex:i effectiveRange:&range];
    NSString *line = [_fullText substringWithRange:[layout characterRangeForGlyphRange:range
                                                                      actualGlyphRange:NULL]];
    [lines addObject:[line stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]];
    i = NSMaxRange(range);
  }
  CGFloat step = ceil([layout defaultLineHeightForFont:font]);
  CGFloat h = step * lines.count, visible = MIN(h, step * 14);
  NSRect frame =
      NSMakeRect(NSMidX(anchor) - w / 2 - 14, NSMinY(anchor) - visible - 28, w + 28, visible + 20);
  _bubble = [[NSPanel alloc]
      initWithContentRect:frame
                styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                  backing:NSBackingStoreBuffered
                    defer:NO];
  _bubble.opaque = NO;
  _bubble.backgroundColor = NSColor.clearColor;
  _bubble.ignoresMouseEvents = YES;
  _bubble.level = self.window.level + 1;
  _bubble.hidesOnDeactivate = NO;
  _bubble.collectionBehavior = self.window.collectionBehavior;
  NSView *base = _bubble.contentView;
  base.wantsLayer = YES;
  base.layer.cornerRadius = 13;
  base.layer.backgroundColor = rgb(0x17243b, .97).CGColor;
  base.layer.borderWidth = 1;
  base.layer.borderColor = rgb(0xffffff, .25).CGColor;
  _reader = [[NSScrollView alloc] initWithFrame:NSMakeRect(14, 10, w, visible)];
  _reader.drawsBackground = NO;
  _reader.scrollerStyle = NSScrollerStyleOverlay;
  _reader.hasVerticalScroller = h > visible;
  HintText *doc = [[HintText alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
  doc.lines = lines;
  doc.attrs = attrs;
  doc.step = step;
  _reader.documentView = doc;
  [base addSubview:_reader];
  if (h > visible) {
    _reader.contentView.postsBoundsChangedNotifications = YES;
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(updateEllipsis:)
                                               name:NSViewBoundsDidChangeNotification
                                             object:_reader.contentView];
    [self updateEllipsis:nil];
  }
  [_bubble orderFrontRegardless];
}
- (void)updateEllipsis:(NSNotification *)note {
  [_reader.documentView setNeedsDisplay:YES];
}
- (void)scrollWheel:(NSEvent *)e {
  if (_reader.hasVerticalScroller && !(e.modifierFlags & NSEventModifierFlagOption)) {
    [_reader scrollWheel:e];
    return;
  }
  [self hideInfo];
  [super scrollWheel:e];
}
- (NSView *)hitTest:(NSPoint)p {
  NSView *v = [super hitTest:p];
  return !v || [v isKindOfClass:NSButton.class] ? v : self;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)e {
  return YES;
}
- (void)mouseDown:(NSEvent *)e {
  [self hideInfo];
  for (;;) {
    NSEvent *n =
        [self.window nextEventMatchingMask:NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp];
    if (n.type == NSEventTypeLeftMouseUp) {
      self.copyAction(self.value);
      return;
    }
    if (hypot(n.locationInWindow.x - e.locationInWindow.x,
              n.locationInWindow.y - e.locationInWindow.y) < 4)
      continue;
    NSDraggingItem *i = [[NSDraggingItem alloc] initWithPasteboardWriter:self.value];
    NSBitmapImageRep *b = [self bitmapImageRepForCachingDisplayInRect:self.bounds];
    [self cacheDisplayInRect:self.bounds toBitmapImageRep:b];
    NSImage *img = [[NSImage alloc] initWithSize:self.bounds.size];
    [img addRepresentation:b];
    [i setDraggingFrame:self.bounds contents:img];
    [self beginDraggingSessionWithItems:@[ i ] event:n source:self];
    return;
  }
}
- (NSDragOperation)draggingSession:(NSDraggingSession *)s
    sourceOperationMaskForDraggingContext:(NSDraggingContext)c {
  return NSDragOperationCopy;
}
@end
static NSTextField *label(NSView *v, NSString *s, NSRect r, int size) {
  NSTextField *l = [NSTextField labelWithString:s];
  l.frame = r;
  l.font = [NSFont systemFontOfSize:size weight:NSFontWeightMedium];
  l.lineBreakMode = NSLineBreakByTruncatingTail;
  l.maximumNumberOfLines = 1;
  [v addSubview:l];
  return l;
}
static NSArray *files(NSPasteboard *p) {
  NSArray *urls = [p readObjectsForClasses:@[ NSURL.class ]
                                   options:@{
                                     NSPasteboardURLReadingFileURLsOnlyKey : @YES
                                   }];
  if (urls.count)
    return urls;
  NSMutableArray *result = [NSMutableArray array];
  if ([p.types containsObject:@"NSFilenamesPboardType"]) {
    for (NSString *path in [p propertyListForType:@"NSFilenamesPboardType"])
      if ([path isKindOfClass:NSString.class] && path.isAbsolutePath)
        [result addObject:[NSURL fileURLWithPath:path]];
  }
  return result;
}
@interface KeyPanel : NSPanel
@end
@implementation KeyPanel
- (BOOL)canBecomeKeyWindow {
  return NO;
}
@end
static id attribute(AXUIElementRef element, NSString *name) {
  CFTypeRef value = NULL;
  AXUIElementCopyAttributeValue(element, (__bridge CFStringRef)name, &value);
  return CFBridgingRelease(value);
}
#import "MenuExtras.h"

typedef NS_ENUM(NSUInteger, ShelfTab) { FilesTab, ClipsTab, IconsTab };

@interface Shelf : Canvas <NSApplicationDelegate> {
  NSPanel *panel;
  NSStatusItem *status;
  NSTrackingArea *tracking;
  BOOL expanded, holding;
  NSMutableArray<NSString *> *pins, *textPins;
  NSMutableDictionary<NSString *, NSImage *> *sessionImages;
  NSTimer *hoverTimer;
  NSMutableSet<NSString *> *captures;
  NSPanel *guide;
  NSInteger guideStep;
  NSInteger change;
  ShelfTab tab;
  MenuExtraScan *scan;
  CGFloat top;
}
@end
@implementation Shelf
- (void)applicationDidFinishLaunching:(NSNotification *)n {
  panel = [[KeyPanel alloc]
      initWithContentRect:NSMakeRect(0, 0, 180, 34)
                styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                  backing:NSBackingStoreBuffered
                    defer:NO];
  panel.acceptsMouseMovedEvents = YES;
  panel.hasShadow = NO;
  panel.opaque = NO;
  panel.backgroundColor = NSColor.clearColor;
  panel.hidesOnDeactivate = NO;
  panel.level = NSMainMenuWindowLevel + 2;
  panel.collectionBehavior =
      NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
  panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  panel.contentView = self;
  self.wantsLayer = YES;
  self.layer.masksToBounds = YES;
  self.layer.cornerRadius = 25;
  self.layer.maskedCorners = 12;
  [self registerForDraggedTypes:@[ NSPasteboardTypeFileURL, @"NSFilenamesPboardType" ]];
  status = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
  status.button.image = [NSImage imageWithSystemSymbolName:@"tray"
                                  accessibilityDescription:@"notchk1la"];
  NSString *language = [NSUserDefaults.standardUserDefaults stringForKey:@"UILanguage"]
                           ?: NSLocale.preferredLanguages.firstObject;
  english = ![language hasPrefix:@"ru"];
  [self buildMenu];
  textPins = [[NSUserDefaults.standardUserDefaults stringArrayForKey:@"PinnedText"] mutableCopy]
                 ?: [NSMutableArray array];
  pins = [[NSUserDefaults.standardUserDefaults stringArrayForKey:@"PinnedPaths"] mutableCopy]
             ?: [NSMutableArray array];
  captures = [NSMutableSet set];
  for (NSString *path in pins)
    if ([path.stringByDeletingLastPathComponent isEqual:[self captureDir]])
      [captures addObject:path];
  change = -1;
  [self check:nil];
  NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.5
                                                    target:self
                                                  selector:@selector(check:)
                                                  userInfo:nil
                                                   repeats:YES];
  timer.tolerance = .1;
  [self place];
  [panel orderFrontRegardless];
}
- (void)changeLanguage:(NSMenuItem *)item {
  english = !english;
  [NSUserDefaults.standardUserDefaults setObject:english ? @"en" : @"ru" forKey:@"UILanguage"];
  [self buildMenu];
  if (guide)
    [self showGuide:guideStep];
  [self refresh];
}
- (void)toggleHover:(NSMenuItem *)item {
  item.state = !item.state;
  [self cancelHover];
  [NSUserDefaults.standardUserDefaults setBool:!item.state forKey:@"DisableHover"];
}
- (void)buildMenu {
  NSMenu *m = [NSMenu new];
  status.menu = m;
  if (@available(macOS 26.0, *)) {
    NSMenuItem *style = [m addItemWithTitle:L(@"Более прозрачное стекло", @"More transparent glass")
                                     action:@selector(toggleGlass:)
                              keyEquivalent:@""];
    style.target = self;
    style.state = [NSUserDefaults.standardUserDefaults boolForKey:@"clearGlass"];
  }
  for (NSArray *pair in @[
         @[ L(@"Открыть notchk1la", @"Open notchk1la"), @"show" ],
         @[ L(@"Открывать при наведении", @"Open on hover"), @"toggleHover:" ],
         @[ L(@"Настроить вставку по клику…", @"Set up click to paste…"), @"access" ],
         @[ L(@"Запускать при входе", @"Launch at login"), @"login:" ],
         @[ L(@"Очистить историю", @"Clear history"), @"clearHistory" ],
         @[ L(@"Выйти", @"Quit"), @"quit" ]
       ]) {
    NSMenuItem *i = [m addItemWithTitle:pair[0]
                                 action:NSSelectorFromString(pair[1])
                          keyEquivalent:@""];
    i.target = self;
    if (i.action == @selector(toggleHover:))
      i.state = ![NSUserDefaults.standardUserDefaults boolForKey:@"DisableHover"];
    if (i.action == @selector(login:))
      i.state = SMAppService.mainAppService.status == SMAppServiceStatusEnabled;
  }
  NSMenuItem *lang = [m insertItemWithTitle:L(@"Language · English", @"Язык · Русский")
                                     action:@selector(changeLanguage:)
                              keyEquivalent:@""
                                    atIndex:1];
  lang.target = self;
}
- (void)toggleGlass:(NSMenuItem *)item {
  item.state = !item.state;
  [NSUserDefaults.standardUserDefaults setBool:item.state forKey:@"clearGlass"];
  [self show];
  [self refresh];
}
- (void)login:(NSMenuItem *)i {
  NSError *err = nil;
  SMAppService *s = SMAppService.mainAppService;
  if (i.state)
    [s unregisterAndReturnError:&err];
  else
    [s registerAndReturnError:&err];
  i.state = s.status == SMAppServiceStatusEnabled;
  if (err)
    [[NSAlert alertWithError:err] runModal];
  if (s.status == SMAppServiceStatusRequiresApproval)
    [SMAppService openSystemSettingsLoginItems];
}
- (void)quit {
  [NSApp terminate:nil];
}
- (void)clearHistory {
  erase(1, SIZE_MAX);
  [self refresh];
}
- (void)applicationDidChangeScreenParameters:(NSNotification *)n {
  if (panel)
    [self place];
}
- (void)place {
  NSScreen *screen = NSScreen.screens.firstObject;
  for (NSScreen *s in NSScreen.screens)
    if (s.safeAreaInsets.top > 0)
      screen = s;
  top = MAX(24, screen.safeAreaInsets.top);
  CGFloat w = expanded ? 482 : 180, h = expanded ? top + 216 : top + 4;
  [panel setFrame:NSMakeRect(NSMidX(screen.frame) - w / 2, NSMaxY(screen.frame) - h, w, h)
          display:YES];
  self.layer.backgroundColor =
      (expanded ? NSColor.clearColor : [NSColor colorWithWhite:0 alpha:.02]).CGColor;
  [self refresh];
}
- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (tracking) return;
  tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                          options:NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved |
                                                  NSTrackingActiveAlways | NSTrackingInVisibleRect
                                            owner:self
                                         userInfo:nil];
  [self addTrackingArea:tracking];
}
- (void)show {
  [self cancelHover];
  if (!expanded) {
    expanded = YES;
    [self place];
    panel.alphaValue = .3;
    [NSAnimationContext
        runAnimationGroup:^(NSAnimationContext *c) {
          c.duration = .14;
          panel.animator.alphaValue = 1;
        }
        completionHandler:nil];
  }
  [self performSelector:@selector(closeIfOutside) withObject:nil afterDelay:2];
}
- (void)closeIfOutside {
  if (expanded && !holding && ![self pointerInside]) {
    [panel resignKeyWindow];
    expanded = NO;
    [self place];
  }
}
- (BOOL)pointerInside {
  NSPoint p = NSEvent.mouseLocation;
  NSRect r = panel.frame;
  // Include the physical top edge, which NSPointInRect normally excludes.
  return p.x >= NSMinX(r) && p.x < NSMaxX(r) && p.y >= NSMinY(r) && p.y <= NSMaxY(r);
}
- (void)cancelHover {
  [hoverTimer invalidate];
  hoverTimer = nil;
}
- (BOOL)canHover {
  return !expanded && !NSEvent.pressedMouseButtons && [self pointerInside] &&
         ![NSUserDefaults.standardUserDefaults boolForKey:@"DisableHover"];
}
- (void)trackHover {
  if (expanded || hoverTimer || ![self canHover]) return;
  hoverTimer = [NSTimer timerWithTimeInterval:.20 target:self selector:@selector(hoverOpen:)
                                    userInfo:nil repeats:NO];
  [NSRunLoop.mainRunLoop addTimer:hoverTimer forMode:NSRunLoopCommonModes];
}
- (void)mouseEntered:(NSEvent *)e { [self trackHover]; }
- (void)mouseMoved:(NSEvent *)e { [self trackHover]; }
- (void)hoverOpen:(NSTimer *)timer {
  if (timer != hoverTimer) return;
  [self cancelHover];
  if ([self canHover]) [self show];
}
- (void)mouseExited:(NSEvent *)e {
  if (![self pointerInside]) [self cancelHover];
  if (expanded) [self performSelector:@selector(closeIfOutside) withObject:nil afterDelay:.4];
}
- (void)mouseDown:(NSEvent *)e {
  [self show];
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)d {
  if ([d.draggingSource isKindOfClass:Row.class] && tab == 0)
    return NSDragOperationNone;
  holding = YES;
  [self show];
  self.layer.borderWidth = 2;
  self.layer.borderColor = NSColor.systemCyanColor.CGColor;
  return [self draggingUpdated:d];
}
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)d {
  NSDragOperation mask = d.draggingSourceOperationMask;
  return mask & NSDragOperationCopy ? NSDragOperationCopy : mask & NSDragOperationGeneric;
}
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)d {
  return YES;
}
- (void)draggingExited:(id<NSDraggingInfo>)d {
  holding = NO;
  self.layer.borderWidth = 0;
  [self mouseExited:nil];
}
- (void)draggingEnded:(id<NSDraggingInfo>)d {
  [self draggingExited:d];
}
- (BOOL)importFiles:(NSPasteboard *)p {
  NSArray *a = files(p);
  if (!a.count)
    return NO;
  for (NSURL *u in a)
    if (![pins containsObject:u.path])
      add(0, true, u.path.UTF8String);
  tab = 0;
  [self refresh];
  return YES;
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)d {
  [self draggingExited:d];
  return [self importFiles:d.draggingPasteboard];
}
- (void)pasteFiles {
  if (![self importFiles:NSPasteboard.generalPasteboard]) {
    NSBeep();
    [self performSelector:@selector(refresh) withObject:nil afterDelay:1.3];
  }
}
- (NSString *)captureDir {
  NSString *root =
      NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES)
          .firstObject;
  return [root stringByAppendingPathComponent:@"io.github.k1la0000.notchk1la/Captures"];
}
- (void)pruneImages:(BOOL)closing {
  if (!captures.count)
    return;
  NSMutableSet *live = [NSMutableSet setWithArray:pins];
  if (!closing)
    for (int t = 0; t < 2; t++)
      for (NSUInteger i = 0; i < count(t); i++) {
        bool file;
        const char *v = read_item(t, i, &file);
        if (file)
          [live addObject:@(v)];
      }
  for (NSString *path in captures.allObjects)
    if (![live containsObject:path]) {
      if ([path.stringByDeletingLastPathComponent isEqual:[self captureDir]] &&
          [path.lastPathComponent hasPrefix:@"Clip-"])
        unlink(path.fileSystemRepresentation);
      [captures removeObject:path];
    }
}
- (void)applicationWillTerminate:(NSNotification *)n {
  [self pruneImages:YES];
}
- (void)captureImage:(NSPasteboard *)p {
  NSData *png = [p dataForType:NSPasteboardTypePNG];
  if (!png) {
    NSData *data = [p dataForType:NSPasteboardTypeTIFF];
    if (!data || data.length > 64000000)
      return;
    NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:data];
    png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
  }
  if (!png.length || png.length > 32000000)
    return;
  NSString *dir = [self captureDir];
  [NSFileManager.defaultManager createDirectoryAtPath:dir
                          withIntermediateDirectories:YES
                                           attributes:@{NSFilePosixPermissions : @0700}
                                                error:nil];
  NSString *path =
      [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"Clip-%@.png",
                                                                     NSUUID.UUID.UUIDString]];
  if ([png writeToFile:path options:NSDataWritingWithoutOverwriting error:nil]) {
    [captures addObject:path];
    add(1, true, path.UTF8String);
  }
}
- (void)check:(NSTimer *)timer {
  if (timer && !expanded) [self trackHover];
  if (guide && guideStep != 2 && AXIsProcessTrusted()) {
    [self showGuide:2];
    [self refresh];
  }
  NSPasteboard *p = NSPasteboard.generalPasteboard;
  if (p.changeCount == change)
    return;
  change = p.changeCount;
  for (NSString *t in p.types)
    if ([t containsString:@"ConcealedType"] || [t containsString:@"TransientType"] ||
        [t containsString:@"1password"])
      return;
  NSArray *a = files(p);
  if (a.count) {
    for (NSURL *u in a)
      add(1, true, u.path.UTF8String);
  } else if ([p.types containsObject:NSPasteboardTypePNG] ||
             [p.types containsObject:NSPasteboardTypeTIFF]) {
    [self captureImage:p];
  } else if ([p.types containsObject:NSPasteboardTypeString]) {
    NSString *s = [p stringForType:NSPasteboardTypeString];
    if (s.length <= 65536 && ![textPins containsObject:s])
      add(1, false, s.UTF8String);
  }
  [self pruneImages:NO];
  if (tab == ClipsTab)
    [self refresh];
}
- (NSButton *)button:(NSString *)title in:(NSView *)v rect:(NSRect)r action:(SEL)action {
  NSButton *b = [[HoverButton alloc] initWithFrame:r];
  b.title = title;
  b.target = self;
  b.action = action;
  b.wantsLayer = YES;
  b.layer.cornerRadius = MIN(12, r.size.height / 2);
  b.bordered = NO;
  b.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
  [v addSubview:b];
  return b;
}
- (void)selectTab:(NSButton *)b {
  tab = b.tag;
  [self refresh];
}
- (void)savePins {
  [NSUserDefaults.standardUserDefaults setObject:textPins forKey:@"PinnedText"];
  [NSUserDefaults.standardUserDefaults setObject:pins forKey:@"PinnedPaths"];
}
- (void)pinAllFiles {
  NSMutableOrderedSet *ordered = [NSMutableOrderedSet orderedSetWithArray:pins];
  for (NSUInteger i = 0; i < count(tab); i++) {
    bool file;
    const char *v = read_item(tab, i, &file);
    if (file)
      [ordered addObject:@(v)];
  }
  pins = [ordered.array mutableCopy];
  for (NSUInteger i = count(0); i > 0; i--) {
    bool file;
    const char *v = read_item(0, i - 1, &file);
    if (file && [pins containsObject:@(v)])
      erase(0, i - 1);
  }
  [self savePins];
  tab = 0;
  [self refresh];
}
- (void)pinFile:(NSButton *)b {
  Row *row = (Row *)b.superview;
  if ([row.value isKindOfClass:NSString.class]) {
    NSString *value = (NSString *)row.value;
    if ([textPins containsObject:value]) {
      [textPins removeObject:value];
      add(1, false, value.UTF8String);
    } else {
      erase(1, b.tag - textPins.count);
      [textPins insertObject:value atIndex:0];
    }
    [self savePins];
    [self refresh];
    return;
  }
  NSString *path = [(NSURL *)row.value path];
  if ([pins containsObject:path]) {
    [pins removeObject:path];
    add(0, true, path.UTF8String);
  } else {
    for (NSUInteger i = 0; i < count(0); i++) {
      bool file;
      const char *v = read_item(0, i, &file);
      if (file && [path isEqual:@(v)]) {
        erase(0, i);
        break;
      }
    }
    [pins insertObject:path atIndex:0];
  }
  [self savePins];
  tab = 0;
  [self refresh];
}
- (void)remove:(NSButton *)b {
  if (b.tag < 0)
    erase(tab, SIZE_MAX);
  else if (tab && b.tag < textPins.count) {
    [textPins removeObjectAtIndex:b.tag];
    [self savePins];
  } else if (!tab && b.tag < pins.count) {
    [pins removeObjectAtIndex:b.tag];
    [self savePins];
  } else
    erase(tab, b.tag - (tab ? textPins.count : pins.count));
  [self refresh];
}
- (void)access {
  [self openPrivacy];
  [self showGuide:AXIsProcessTrusted() ? 2 : 0];
}
- (void)openPrivacy {
  [NSWorkspace.sharedWorkspace
      openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?"
                                   @"Privacy_Accessibility"]];
}
- (void)closeGuide {
  [guide orderOut:nil];
  guide = nil;
}
- (void)nextGuide {
  if (guideStep == 2) {
    [self closeGuide];
    return;
  }
  if (AXIsProcessTrusted()) {
    [self showGuide:2];
    return;
  }
  if (!guideStep) {
    [self showGuide:1];
    return;
  }
  [self openPrivacy];
}
- (void)guideHelp {
  if (guideStep == 0) {
    [NSWorkspace.sharedWorkspace
        activateFileViewerSelectingURLs:@[ NSBundle.mainBundle.bundleURL ]];
    [self showGuide:1];
  } else
    [self showGuide:0];
}
- (void)showGuide:(NSInteger)step {
  guideStep = step;
  if (!guide) {
    NSScreen *screen = panel.screen ?: NSScreen.mainScreen;
    NSRect area = screen.visibleFrame;
    guide = [[KeyPanel alloc]
        initWithContentRect:NSMakeRect(NSMaxX(area) - 372, NSMaxY(area) - 336, 352, 310)
                  styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                    backing:NSBackingStoreBuffered
                      defer:NO];
    guide.level = NSFloatingWindowLevel;
    guide.collectionBehavior =
        NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    guide.hidesOnDeactivate = NO;
    guide.movableByWindowBackground = YES;
    guide.opaque = NO;
    guide.backgroundColor = NSColor.clearColor;
    guide.hasShadow = YES;
    guide.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  }
  Canvas *v = [[Canvas alloc] initWithFrame:NSMakeRect(0, 0, 352, 310)];
  guide.contentView = v;
  v.wantsLayer = YES;
  v.layer.cornerRadius = 22;
  v.layer.backgroundColor = rgb(0x162139, .98).CGColor;
  v.layer.borderColor = rgb(0xffffff, .2).CGColor;
  v.layer.borderWidth = 1;
  BOOL done = step == 2;
  NSColor *accent = rgb(done ? 0x83efc0 : 0x99dbff, 1);
  label(v, L(@"ВСТАВКА ПО КЛИКУ", @"CLICK TO PASTE"), NSMakeRect(20, 19, 230, 18), 11).textColor =
      accent;
  [self button:@"×" in:v rect:NSMakeRect(309, 10, 32, 31) action:@selector(closeGuide)];
  for (int i = 0; i < 3; i++) {
    NSView *bar = [[NSView alloc] initWithFrame:NSMakeRect(20 + i * 106, 46, 100, 3)];
    bar.wantsLayer = YES;
    bar.layer.cornerRadius = 1.5;
    bar.layer.backgroundColor = (i <= step ? accent : rgb(0xffffff, .15)).CGColor;
    [v addSubview:bar];
  }
  NSArray *titles = @[
    L(@"Найди notchk1la", @"Find notchk1la"), L(@"Включи доступ", @"Enable access"),
    L(@"Вставка настроена", @"Ready to paste")
  ];
  NSArray *tips = @[
    L(@"В разделе «Универсальный доступ» найди приложение. Если его нет, открой Finder кнопкой "
      @"ниже и перетащи приложение в список.",
      @"Find the app in Accessibility. If it’s missing, use the button below to reveal it in "
      @"Finder and drag it into the list."),
    L(@"Включи переключатель рядом с notchk1la. Если macOS попросит подтверждение, используй Touch "
      @"ID или пароль Mac. Здесь появится подтверждение.",
      @"Turn on the switch next to notchk1la. Confirm with Touch ID or your Mac password if "
      @"prompted. This window will update automatically."),
    L(@"Поставь курсор в поле ввода. Открой «Буфер» у чёлки и нажми на карточку. Если поле не "
      @"поддерживает вставку, нажми ⌘V.",
      @"Focus a text field, open Clips at the notch and click a card. If the field doesn’t support "
      @"automatic paste, press ⌘V.")
  ];
  label(v, titles[step], NSMakeRect(20, 63, 312, 28), 20).textColor = NSColor.whiteColor;
  NSTextField *body = [NSTextField wrappingLabelWithString:tips[step]];
  body.font = [NSFont systemFontOfSize:13];
  body.textColor = rgb(0xdce7fb, 1);
  body.frame = NSMakeRect(20, 99, 312, 78);
  [v addSubview:body];
  Canvas *sample = [[Canvas alloc] initWithFrame:NSMakeRect(20, 180, 312, 52)];
  sample.wantsLayer = YES;
  sample.layer.backgroundColor = rgb(0xffffff, .09).CGColor;
  sample.layer.cornerRadius = 13;
  [v addSubview:sample];
  NSImageView *icon = [NSImageView imageViewWithImage:NSApp.applicationIconImage];
  icon.frame = NSMakeRect(8, 5, 42, 42);
  [sample addSubview:icon];
  label(sample, @"notchk1la", NSMakeRect(57, 16, 148, 22), 15);
  if (done)
    label(sample, L(@"✓ Доступ есть", @"✓ Enabled"), NSMakeRect(201, 17, 109, 20), 13).textColor =
        accent;
  else {
    NSSwitch *toggle = [[NSSwitch alloc] initWithFrame:NSMakeRect(256, 10, 45, 32)];
    toggle.enabled = NO;
    toggle.state = step == 1;
    [sample addSubview:toggle];
    label(sample, step ? L(@"Включить →", @"Turn on →") : L(@"Найти →", @"Find →"),
          NSMakeRect(169, 17, 86, 20), 12)
        .textColor = accent;
  }
  if (!done)
    [self button:step ? L(@"← Назад", @"← Back") : L(@"Показать в Finder", @"Show in Finder")
              in:v
            rect:NSMakeRect(15, 252, 144, 36)
          action:@selector(guideHelp)];
  NSButton *next = [self button:done   ? L(@"Готово", @"Done")
                                : step ? L(@"К настройкам ↗", @"Open Settings ↗")
                                       : L(@"Нашёл →", @"Found it →")
                             in:v
                           rect:NSMakeRect(done ? 20 : 164, 252, done ? 312 : 168, 36)
                         action:@selector(nextGuide)];
  next.layer.backgroundColor = accent.CGColor;
  next.contentTintColor = rgb(0x13233a, 1);
  ((HoverButton *)next).selectedTab = YES;
  [guide orderFrontRegardless];
}
static BOOL editable(AXUIElementRef field) {
  NSString *role = attribute(field, @"AXRole");
  if ([attribute(field, @"AXSubrole") isEqual:@"AXSecureTextField"] ||
      [attribute(field, @"AXEnabled") isEqual:@NO])
    return NO;
  if ([attribute(field, @"AXEditable") boolValue])
    return YES;
  if (![@[ @"AXTextField", @"AXTextArea", @"AXComboBox", @"AXSearchField" ] containsObject:role])
    return NO;
  Boolean writable = false;
  return AXUIElementIsAttributeSettable(field, kAXValueAttribute, &writable) != kAXErrorSuccess ||
         writable;
}
- (void)deliver:(id)value {
  NSPasteboard *p = NSPasteboard.generalPasteboard;
  [p clearContents];
  NSData *image = [value isKindOfClass:NSURL.class] && [captures containsObject:[value path]]
                      ? [NSData dataWithContentsOfFile:[value path]]
                      : nil;
  if (!(image ? [p setData:image forType:NSPasteboardTypePNG] : [p writeObjects:@[ value ]])) {
    NSBeep();
    return;
  }
  change = p.changeCount;
  NSTextField *hint = [self viewWithTag:444];
  [[self viewWithTag:445] removeFromSuperview];
  hint.stringValue = L(@"Скопировано", @"Copied");
  if (!AXIsProcessTrusted()) {
    hint.stringValue = @"";
    NSButton *link = [self button:L(@"Доступ ↗", @"Accessibility ↗")
                               in:self
                             rect:NSMakeRect(272, top + 7, 120, 29)
                           action:@selector(access)];
    link.tag = 445;
    link.toolTip =
        L(@"Скопировано. Для вставки включите notchk1la в настройках универсального доступа.",
          @"Copied. Enable notchk1la in Accessibility settings to paste.");
    [self access];
    return;
  }
  pid_t pid = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
  if (pid <= 0 || pid == getpid())
    return;
  AXUIElementRef app = AXUIElementCreateApplication(pid);
  AXUIElementSetMessagingTimeout(app, .3);
  id target = attribute(app, @"AXFocusedUIElement");
  if (target && editable((__bridge AXUIElementRef)target) && change == p.changeCount &&
      pid == NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier &&
      [target isEqual:attribute(app, @"AXFocusedUIElement")]) {
    for (int down = 1; down >= 0; down--) {
      CGEventRef key = CGEventCreateKeyboardEvent(NULL, 9, down);
      CGEventSetFlags(key, kCGEventFlagMaskCommand);
      CGEventPostToPid(pid, key);
      CFRelease(key);
    }
    hint.stringValue = L(@"Отправлено ⌘V", @"Sent ⌘V");
  }
  CFRelease(app);
}
- (void)openExtra:(MenuExtraButton *)button {
  MenuExtra *extra = button.extra;
  expanded = NO;
  [self place];
  [extra press];
}
- (void)showIcons {
  NSRect viewport = NSMakeRect(14, top + 49, 454, 151);
  if (!AXIsProcessTrusted()) {
    [self button:L(@"Разрешить универсальный доступ ↗", @"Enable Accessibility ↗")
              in:self rect:NSMakeRect(76, top + 104, 330, 36) action:@selector(openPrivacy)];
    return;
  }
  NSButton *reload = [self button:@"" in:self rect:NSMakeRect(432, top + 6, 36, 32)
                            action:@selector(refresh)];
  reload.toolTip = L(@"Обновить значки", @"Refresh icons");
  reload.image = [NSImage imageWithSystemSymbolName:@"arrow.clockwise"
                          accessibilityDescription:reload.toolTip];
  NSTextField *message = label(self, L(@"Ищем значки…", @"Finding icons…"),
                               NSMakeRect(14, top + 114, 454, 22), 14);
  message.alignment = NSTextAlignmentCenter;
  // Accessibility uses global coordinates measured down from the primary display.
  NSScreen *screen = panel.screen ?: NSScreen.mainScreen;
  CGFloat left = NSIsEmptyRect(screen.auxiliaryTopRightArea) ? NSMidX(screen.frame)
                                                            : NSMinX(screen.auxiliaryTopRightArea);
  scan = [MenuExtraScan new];
  scan.region = CGRectMake(left, NSMaxY(NSScreen.screens.firstObject.frame) - NSMaxY(screen.frame),
                           NSMaxX(screen.frame) - left, top);
  scan.apps = NSWorkspace.sharedWorkspace.runningApplications;
  __weak Shelf *owner = self;
  scan.deliver = ^(NSArray<MenuExtra *> *items) {
    if (!items.count) {
      message.stringValue = L(@"Нет доступных значков", @"No accessible icons");
      return;
    }
    [message removeFromSuperview];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:viewport];
    scroll.drawsBackground = NO;
    scroll.scrollerStyle = NSScrollerStyleOverlay;
    scroll.hasVerticalScroller = YES;
    Canvas *doc = [[Canvas alloc] initWithFrame:NSMakeRect(0, 0, 440, ((items.count+4)/5)*79-7)];
    scroll.documentView = doc;
    [owner addSubview:scroll];
    NSUInteger i = 0;
    for (MenuExtra *item in items) {
      MenuExtraButton *button = [[MenuExtraButton alloc]
          initWithFrame:NSMakeRect(6 + i%5*88, i/5*79, 82, 72)];
      button.extra = item;
      button.target = owner;
      button.action = @selector(openExtra:);
      button.bordered = NO;
      button.wantsLayer = YES;
      button.layer.cornerRadius = 12;
      button.title = item.name;
      button.toolTip = item.name;
      button.font = [NSFont systemFontOfSize:11];
      button.lineBreakMode = NSLineBreakByTruncatingTail;
      NSImage *icon = [item.app.icon copy];
      icon.size = NSMakeSize(34, 34);
      button.image = icon;
      button.imagePosition = NSImageAbove;
      [doc addSubview:button];
      i++;
    }
  };
  NSOperationQueue *queue = [NSOperationQueue new];
  [queue addOperation:scan];
}
- (void)refresh {
  [scan cancel];
  scan = nil;
  [self pruneImages:NO];
  if (!expanded)
    sessionImages = nil;
  else {
    if (!sessionImages || sessionImages.count > 100)
      sessionImages = [NSMutableDictionary dictionary];
    NSView *grid = self.subviews.lastObject;
    if ([grid isKindOfClass:NSScrollView.class])
      grid = [(NSScrollView *)grid documentView];
    for (Row *card in grid.subviews)
      if ([card isKindOfClass:Row.class] && card.thumb)
        sessionImages[[(NSURL *)card.value path]] = card.thumb;
  }
  self.subviews = @[];
  if (!expanded)
    return;
  BOOL clear = NO;
  if (@available(macOS 26.0, *)) {
    clear = [NSUserDefaults.standardUserDefaults boolForKey:@"clearGlass"];
    NSRect frame = self.bounds;
    frame.origin.y -= 26;
    frame.size.height += 26;
    NSGlassEffectView *surface = [[NSGlassEffectView alloc] initWithFrame:frame];
    surface.cornerRadius = 25;
    surface.style = clear ? NSGlassEffectViewStyleClear : NSGlassEffectViewStyleRegular;
    [self addSubview:surface];
  } else {
    NSVisualEffectView *glass = [[NSVisualEffectView alloc] initWithFrame:self.bounds];
    glass.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    glass.material = NSVisualEffectMaterialPopover;
    glass.state = NSVisualEffectStateActive;
    [self addSubview:glass];
  }
  Glaze *tint = [[Glaze alloc] initWithFrame:self.bounds];
  tint.alphaValue = clear ? .73 : .32;
  [self addSubview:tint];
  NSArray *titles = @[L(@"Файлы", @"Files"), L(@"Буфер", @"Clips"), L(@"Значки", @"Icons")];
  for (NSUInteger k = 0; k < titles.count; k++) {
    NSButton *b = [self button:titles[k]
                            in:self
                          rect:NSMakeRect(14 + 86 * k, top + 7, 82, 29)
                        action:@selector(selectTab:)];
    ((HoverButton *)b).selectedTab = tab == k;
    b.tag = k;
    b.wantsLayer = YES;
    b.layer.cornerRadius = 14.5;
    b.layer.backgroundColor = (tab == k ? NSColor.whiteColor : NSColor.clearColor).CGColor;
    b.contentTintColor = tab == k ? NSColor.blackColor : NSColor.whiteColor;
  }
  if (tab == IconsTab) {
    [self showIcons];
    return;
  }
  NSArray *fixedItems = tab ? textPins : pins;
  NSUInteger offset = fixedItems.count;
  NSUInteger n = count(tab) + offset;
  NSTextField *hint =
      label(self, [NSString stringWithFormat:@"%lu%@", (unsigned long)n, n > 10 ? @"  ↓" : @""],
            NSMakeRect(272, top + 14, 120, 19), 12);
  hint.alignment = NSTextAlignmentRight;
  hint.tag = 444;
  NSButton *all = [self button:@""
                            in:self
                          rect:NSMakeRect(396, top + 6, 32, 32)
                        action:@selector(pinAllFiles)];
  all.toolTip = L(@"Закрепить все файлы вкладки", @"Pin all files in this tab");
  all.image = [NSImage imageWithSystemSymbolName:@"pin.fill" accessibilityDescription:all.toolTip];
  all.imagePosition = NSImageOnly;
  all.enabled = NO;
  for (NSUInteger j = 0; j < count(tab); j++) {
    bool f;
    const char *v = read_item(tab, j, &f);
    if (f && ![pins containsObject:@(v)]) {
      all.enabled = YES;
      break;
    }
  }
  NSButton *clearButton = [self button:@""
                                    in:self
                                  rect:NSMakeRect(432, top + 6, 36, 32)
                                action:@selector(remove:)];
  clearButton.tag = -1;
  clearButton.enabled = count(tab) > 0;
  clearButton.toolTip = offset ? L(@"Очистить незакреплённые", @"Clear unpinned")
                               : L(@"Очистить вкладку", @"Clear tab");
  clearButton.image = [NSImage imageWithSystemSymbolName:@"trash"
                                accessibilityDescription:clearButton.toolTip];
  clearButton.imagePosition = NSImageOnly;
  clearButton.symbolConfiguration =
      [NSImageSymbolConfiguration configurationWithPointSize:15 weight:NSFontWeightMedium];
  NSRect viewport = NSMakeRect(14, top + 49, 454, 151);
  Canvas *doc = [[Canvas alloc] initWithFrame:viewport];
  if (n <= 10) {
    [self addSubview:doc];
  } else {
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:viewport];
    scroll.drawsBackground = NO;
    scroll.scrollerStyle = NSScrollerStyleOverlay;
    scroll.hasVerticalScroller = YES;
    scroll.horizontalScrollElasticity = NSScrollElasticityNone;
    doc.frame = NSMakeRect(0, 0, 434, ((n + 4) / 5) * 79 - 7);
    scroll.documentView = doc;
    [self addSubview:scroll];
  }
  if (!n) {
    doc.wantsLayer = YES;
    doc.layer.cornerRadius = 13;
    doc.layer.backgroundColor = [NSColor colorWithWhite:1 alpha:.09].CGColor;
    label(doc,
          tab ? L(@"Скопируйте текст или файл", @"Copy text or a file")
              : L(@"＋   Перетащите файлы сюда", @"＋   Drop files here"),
          NSMakeRect(0, 65, 454, 22), 14)
        .alignment = NSTextAlignmentCenter;
  }
  __weak Shelf *weakSelf = self;
  for (NSUInteger i = 0; i < n; i++) {
    bool file = !tab;
    NSString *s = i < offset ? fixedItems[i] : @(read_item(tab, i - offset, &file));
    Row *row = [[Row alloc] initWithFrame:NSMakeRect((i % 5) * 88, (i / 5) * 79, 81, 72)];
    [doc addSubview:row];
    row.wantsLayer = YES;
    row.layer.cornerRadius = 13;
    row.layer.backgroundColor = [NSColor colorWithWhite:1 alpha:.11].CGColor;
    row.layer.borderWidth = .5;
    row.layer.borderColor = [NSColor colorWithWhite:1 alpha:.14].CGColor;
    row.value = file ? (id)[NSURL fileURLWithPath:s isDirectory:NO] : s;
    row.copyAction = ^(id value) {
      [weakSelf deliver:value];
    };
    NSString *name =
        file ? s.lastPathComponent
             : [[s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
                   stringByReplacingOccurrencesOfString:@"\n"
                                             withString:@" "];
    row.fullText = file ? s.lastPathComponent : s;
    Preview *preview = [[Preview alloc] initWithFrame:NSMakeRect(26, 9, 30, 36)];
    NSString *ext = s.pathExtension.uppercaseString;
    preview.bounds = NSMakeRect(0, 0, 30, 36);
    preview.kind = file ? (ext.length && ext.length <= 5 ? ext : @"FILE")
                        : ([s.lowercaseString hasPrefix:@"http"] ? @"↗" : @"Aa");
    [row addSubview:preview];
    if (file)
      [row prepareMedia:(NSURL *)row.value fallback:preview cached:sessionImages[s]];
    NSTextField *title = label(row, name, NSMakeRect(4, 50, 73, 17), 11);
    title.font = [NSFont systemFontOfSize:11];
    title.textColor = NSColor.whiteColor;
    title.alignment = NSTextAlignmentCenter;
    if (file)
      title.lineBreakMode = NSLineBreakByTruncatingMiddle;
    NSButton *x = [self button:@"" in:row rect:NSMakeRect(59, 4, 18, 18) action:@selector(remove:)];
    {
      BOOL fixed = [(file ? pins : textPins) containsObject:s];
      NSButton *pin = [self button:@""
                                in:row
                              rect:NSMakeRect(4, 4, 18, 18)
                            action:@selector(pinFile:)];
      pin.tag = i;
      pin.toolTip = fixed  ? L(@"Открепить", @"Unpin")
                    : file ? L(@"Закрепить в файлах", @"Pin to Files")
                           : L(@"Сохранить текст на этом Mac", @"Save text on this Mac");
      pin.image = [NSImage imageWithSystemSymbolName:fixed ? @"pin.fill" : @"pin"
                            accessibilityDescription:pin.toolTip];
      pin.symbolConfiguration =
          [NSImageSymbolConfiguration configurationWithPointSize:11 weight:NSFontWeightMedium];
      pin.imagePosition = NSImageOnly;
      pin.contentTintColor = fixed ? NSColor.systemYellowColor : NSColor.whiteColor;
      pin.alphaValue = fixed ? 1 : .6;
    }
    x.image = [NSImage imageWithSystemSymbolName:@"xmark"
                        accessibilityDescription:L(@"Убрать", @"Remove")];
    x.imagePosition = NSImageOnly;
    x.symbolConfiguration =
        [NSImageSymbolConfiguration configurationWithPointSize:10 weight:NSFontWeightSemibold];
    x.contentTintColor = NSColor.whiteColor;
    x.tag = i;
    x.alphaValue = .58;
  }
}
@end
void run_panel(void) {
  @autoreleasepool {
    NSApplication *app = NSApplication.sharedApplication;
    Shelf *s = [Shelf new];
    app.delegate = s;
    [app run];
    (void)s;
  }
}
