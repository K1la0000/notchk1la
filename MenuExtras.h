// AX discovery runs off the UI thread. Only the current tab owns the results.
@interface MenuExtra : NSObject
@property NSRunningApplication *app;
@property NSString *name;
@property id element;
@property CGFloat x;
- (void)press;
@end

@implementation MenuExtra
- (void)press {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    AXUIElementRef item = (__bridge AXUIElementRef)self.element;
    AXUIElementSetMessagingTimeout(item, 1);
    if (AXUIElementPerformAction(item, kAXPressAction) != kAXErrorSuccess)
      dispatch_async(dispatch_get_main_queue(), ^{ NSBeep(); });
  });
}
@end

@interface MenuExtraScan : NSOperation
@property NSArray<NSRunningApplication *> *apps;
@property CGRect region;
@property(copy) void (^deliver)(NSArray<MenuExtra *> *);
@end

@implementation MenuExtraScan
- (void)main {
  NSMutableArray *results = [NSMutableArray array];
  for (NSRunningApplication *app in self.apps) {
    if (self.cancelled) return;
    if (app.terminated || app.processIdentifier <= 0 ||
        app.processIdentifier == NSProcessInfo.processInfo.processIdentifier) continue;
    AXUIElementRef process = AXUIElementCreateApplication(app.processIdentifier);
    AXUIElementSetMessagingTimeout(process, .2);
    id bar = attribute(process, @"AXExtrasMenuBar");
    CFRelease(process);
    if (!bar) continue;
    AXUIElementRef menu = (__bridge AXUIElementRef)bar;
    AXUIElementSetMessagingTimeout(menu, .2);
    for (id child in attribute(menu, @"AXChildren")) {
      if (self.cancelled) return;
      AXUIElementRef item = (__bridge AXUIElementRef)child;
      AXUIElementSetMessagingTimeout(item, .2);
      id position = attribute(item, @"AXPosition");
      CGPoint point;
      if (!position || CFGetTypeID((__bridge CFTypeRef)position) != AXValueGetTypeID() ||
          !AXValueGetValue((__bridge AXValueRef)position, kAXValueCGPointType, &point) ||
          !CGRectContainsPoint(self.region, point)) continue;
      MenuExtra *extra = [MenuExtra new];
      extra.app = app;
      extra.element = child;
      extra.x = point.x;
      for (NSString *key in @[@"AXDescription", @"AXTitle", @"AXHelp"]) {
        id value = attribute(item, key);
        if ([value isKindOfClass:NSString.class] && [value length]) {
          extra.name = value;
          break;
        }
      }
      if (!extra.name) extra.name = app.localizedName ?: app.bundleIdentifier ?: @"…";
      [results addObject:extra];
    }
  }
  [results sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"x" ascending:YES]]];
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!self.cancelled) self.deliver(results);
  });
}
@end

@interface MenuExtraButton : HoverButton
@property MenuExtra *extra;
@end
@implementation MenuExtraButton
@end
