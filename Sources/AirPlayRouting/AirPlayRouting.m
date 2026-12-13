#import "AirPlayRouting.h"

#import <objc/message.h>
#import <os/log.h>

static NSString *const ContextChanged = @"AVOutputContextOutputDevicesDidChangeNotification";
static NSString *const VolumeChanged = @"AVOutputDeviceVolumeDidChangeNotification";
static NSString *const ChangeInitiated = @"AVOutputContextDestinationChangeInitiatedNotification";
/// The status of an AVOutputContextDestinationChange: 0 unknown, 1 in progress, then 2
/// finished, 3 failed or 4 cancelled.
static const NSInteger InProgress = 1;
static const NSInteger Finished = 2;
/// Every change that worked took under a second. macOS has dropped one still going after this.
static const NSTimeInterval StallTime = 4;
/// A change's status changes without KVO or a notification, so it has to be read again.
static const NSTimeInterval PollInterval = 0.05;
/// How much further right the list has its icons than a menu does.
static const CGFloat IconOffset = 2;
/// The list always lays itself out for this width, no matter how wide its view is.
static const CGFloat ListWidth = 302;
/// The list draws a line above its first speaker, from edge to edge. This far from the top
/// when the Mac isn't in the list, and one row lower when it is.
static const CGFloat LineTop = 7;
static const CGFloat RowHeight = 32;
static NSString *const GetList = @"getRoutePickerRemoteViewControllerForOutputContext:completionHandler:";

static id Value(id object, NSString *key) {
    @try {
        return [object valueForKey:key];
    } @catch (NSException *exception) {
        return nil;
    }
}

static BOOL Responds(Class class, NSString *selector) {
    return [class instancesRespondToSelector:NSSelectorFromString(selector)];
}

static void Call(id target, NSString *selector, id argument) {
    ((void (*)(id, SEL, id))objc_msgSend)(target, NSSelectorFromString(selector), argument);
}

static void CallIfPossible(id target, NSString *selector) {
    SEL call = NSSelectorFromString(selector);
    if ([target respondsToSelector:call]) ((void (*)(id, SEL))objc_msgSend)(target, call);
}

/// Where the app's Swift code logs too.
static os_log_t Log(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create("org.zen-labs.UnifyAudio", "Everywhere");
    });
    return log;
}

static NSInteger StatusOf(id change) {
    return [Value(change, @"status") integerValue];
}

@interface AirPlayGroup ()
@property (readonly) NSObject *context;
/// The AVOutputDevice objects that were read last. They post the volume changes, so they
/// have to stay around.
@property (copy) NSArray *heldDevices;
@end

@implementation AirPlayGroup {
    id _observer;
    id _volumeObserver;
    id _changeObserver;
    /// When each change of speakers in progress began, by its AVOutputContextDestinationChange.
    /// Only on the main thread.
    NSMapTable<id, NSDate *> *_changes;
}

+ (NSNotificationName)speakersDidChangeNotification {
    return @"AirPlayGroupSpeakersDidChange";
}

+ (NSNotificationName)requestDidStallNotification {
    return @"AirPlayGroupRequestDidStall";
}

+ (NSNotificationName)speakerVolumesDidChangeNotification {
    return @"AirPlayGroupSpeakerVolumesDidChange";
}

+ (nullable AirPlayGroup *)make {
    // Other ways to create a context give one for video, which only takes one speaker.
    Class contextClass = NSClassFromString(@"AVOutputContext");
    SEL create = NSSelectorFromString(@"addSharedAudioOutputContext");
    if (![contextClass respondsToSelector:create]) return nil;
    if (!Responds(AVSampleBufferAudioRenderer.class, @"setOutputContext:")) return nil;
    if (!Responds(NSClassFromString(@"AVRoutePickerViewRemoteViewService"), GetList)) return nil;
    NSObject *context = ((id (*)(Class, SEL))objc_msgSend)(contextClass, create);
    if (![Value(context, @"supportsMultipleOutputDevices") boolValue]) return nil;
    return [[self alloc] initWithContext:context];
}

- (instancetype)initWithContext:(NSObject *)context {
    if (!(self = [super init])) return nil;
    _context = context;
    [self devices];
    __weak typeof(self) weakSelf = self;
    _observer = [NSNotificationCenter.defaultCenter
        addObserverForName:ContextChanged
                    object:context
                     queue:nil
                usingBlock:^(NSNotification *notification) {
                    [weakSelf devices];
                    [NSNotificationCenter.defaultCenter
                        postNotificationName:AirPlayGroup.speakersDidChangeNotification
                                      object:weakSelf];
                }];
    // Every speaker this app knows about is one of this group.
    _volumeObserver = [NSNotificationCenter.defaultCenter
        addObserverForName:VolumeChanged
                    object:nil
                     queue:nil
                usingBlock:^(NSNotification *notification) {
                    [NSNotificationCenter.defaultCenter
                        postNotificationName:AirPlayGroup.speakerVolumesDidChangeNotification
                                      object:weakSelf];
                }];
    _changes = [NSMapTable strongToStrongObjectsMapTable];
    _changeObserver = [NSNotificationCenter.defaultCenter
        addObserverForName:ChangeInitiated
                    object:context
                     queue:nil
                usingBlock:^(NSNotification *notification) {
                    NSDate *start = NSDate.now;
                    Class changeClass = NSClassFromString(@"AVOutputContextDestinationChange");
                    for (id change in notification.userInfo.objectEnumerator) {
                        if (![change isKindOfClass:changeClass]) continue;
                        os_log(Log(), "Speaker change began with status %{public}ld", (long)StatusOf(change));
                        dispatch_async(dispatch_get_main_queue(), ^{
                            [weakSelf track:change since:start];
                        });
                    }
                }];
    return self;
}

- (void)dealloc {
    if (_observer) [NSNotificationCenter.defaultCenter removeObserver:_observer];
    if (_volumeObserver) [NSNotificationCenter.defaultCenter removeObserver:_volumeObserver];
    if (_changeObserver) [NSNotificationCenter.defaultCenter removeObserver:_changeObserver];
}

- (BOOL)isChanging {
    for (id change in _changes) {
        if (StatusOf(change) == InProgress && -[_changes objectForKey:change].timeIntervalSinceNow < StallTime) {
            return YES;
        }
    }
    return NO;
}

- (void)track:(id)change since:(NSDate *)start {
    const BOOL polling = _changes.count > 0;
    [_changes setObject:start forKey:change];
    if (!polling) [self poll];
}

/// Checks on each change until it ends or has taken too long, including one that macOS
/// hasn't started on yet.
- (void)poll {
    for (id change in _changes.keyEnumerator.allObjects) {
        const NSInteger status = StatusOf(change);
        const NSTimeInterval seconds = -[_changes objectForKey:change].timeIntervalSinceNow;
        if (status < Finished && seconds < StallTime) continue;
        [_changes removeObjectForKey:change];
        if (status >= Finished) {
            os_log(Log(), "Speaker change ended with status %{public}ld after %{public}.2f s", (long)status, seconds);
            continue;
        }
        os_log(Log(), "Speaker change still has status %{public}ld after %{public}.2f s", (long)status, seconds);
        if (status == InProgress) {
            [NSNotificationCenter.defaultCenter postNotificationName:AirPlayGroup.requestDidStallNotification
                                                              object:self];
        }
    }
    if (_changes.count == 0) return;
    __weak typeof(self) weakSelf = self;
    // Runs while a menu is open too, unlike a timer.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(PollInterval * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf poll];
    });
}

/// The chosen speakers, as AVOutputDevice objects.
- (NSArray *)devices {
    NSArray *devices = Value(_context, @"outputDevices");
    if (![devices isKindOfClass:NSArray.class]) devices = @[];
    self.heldDevices = devices;
    return devices;
}

- (NSArray<NSString *> *)speakerNames {
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (id device in self.devices) {
        NSString *name = Value(device, @"deviceName");
        [names addObject:[name isKindOfClass:NSString.class] ? name : @"AirPlay Speaker"];
    }
    return names;
}

- (NSDictionary<NSString *, NSNumber *> *)speakerVolumes {
    NSMutableDictionary<NSString *, NSNumber *> *volumes = [NSMutableDictionary dictionary];
    for (id device in self.devices) {
        NSString *speakerID = Value(device, @"deviceID");
        NSNumber *volume = Value(device, @"volume");
        if (![Value(device, @"canSetVolume") boolValue]) continue;
        if ([speakerID isKindOfClass:NSString.class] && [volume isKindOfClass:NSNumber.class]) {
            volumes[speakerID] = volume;
        }
    }
    return volumes;
}

- (void)setVolume:(float)volume ofSpeaker:(NSString *)speakerID {
    const SEL set = NSSelectorFromString(@"setVolume:");
    for (id device in self.devices) {
        if (![Value(device, @"deviceID") isEqual:speakerID] || ![device respondsToSelector:set]) continue;
        ((void (*)(id, SEL, float))objc_msgSend)(device, set, volume);
    }
}

- (void)attachRenderer:(AVSampleBufferAudioRenderer *)renderer {
    Call(renderer, @"setOutputContext:", _context);
}

@end

@implementation AirPlaySpeakerList {
    AirPlayGroup *_group;
    NSObject *_service;
    // Nil until macOS has started the process that shows it, and after that process ends.
    NSViewController *_list;
    NSDate *_lastShown;
    id _stallObserver;
}

- (instancetype)initWithGroup:(AirPlayGroup *)group {
    if (!(self = [super initWithFrame:NSMakeRect(0, 0, ListWidth - IconOffset, 48)])) return nil;
    self.autoresizingMask = NSViewWidthSizable;
    self.wantsLayer = YES;
    self.layer.mask = [CAShapeLayer layer];
    [self cutOutLine];
    _group = group;
    [self load];
    __weak typeof(self) weakSelf = self;
    // macOS never tells the list that it dropped the change, so the list still waits for it
    // and takes the next click on that speaker as a removal. A new list starts from what the
    // group has. This view keeps its height until the new list reports one, so an open menu
    // doesn't jump.
    _stallObserver = [NSNotificationCenter.defaultCenter
        addObserverForName:AirPlayGroup.requestDidStallNotification
                    object:group
                     queue:nil
                usingBlock:^(NSNotification *notification) {
                    os_log(Log(), "Reloading the speaker list after a stalled change");
                    [weakSelf removeList];
                    [weakSelf load];
                }];
    return self;
}

- (void)dealloc {
    if (_stallObserver) [NSNotificationCenter.defaultCenter removeObserver:_stallObserver];
    [self removeList];
}

- (BOOL)isInUse {
    return self.window || (_lastShown && -_lastShown.timeIntervalSinceNow < 10);
}

- (void)load {
    _service = [NSClassFromString(@"AVRoutePickerViewRemoteViewService") new];
    __weak typeof(self) weakSelf = self;
    // Only the first argument is known.
    void (^show)(NSViewController *) = ^(NSViewController *list) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf show:list];
        });
    };
    ((void (*)(id, SEL, id, id))objc_msgSend)(_service, NSSelectorFromString(GetList), _group.context, show);
}

- (void)show:(nullable NSViewController *)list {
    if (![list isKindOfClass:NSViewController.class]) return;
    [self removeList];
    _list = list;
    if ([list respondsToSelector:@selector(setDelegate:)]) Call(list, @"setDelegate:", self);
    [self addSubview:list.view];
    [list addObserver:self forKeyPath:@"preferredContentSize" options:NSKeyValueObservingOptionInitial context:nil];
    if (self.window) CallIfPossible(list, @"startDiscoveringAudioRoutes");
}

- (void)removeList {
    [_list removeObserver:self forKeyPath:@"preferredContentSize"];
    [_list.view removeFromSuperview];
    _list = nil;
}

/// The list grows as it finds speakers.
- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    const CGFloat height = _list.preferredContentSize.height;
    if (height <= 0) return;
    // An open menu has already made this view as wide as its other items.
    [self setFrameSize:NSMakeSize(self.window ? self.frame.size.width : ListWidth - IconOffset, height)];
}

/// Its checkboxes stay in the same place, so the menu has to put its own in line with them.
- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    _list.view.frame = NSMakeRect(-IconOffset, 0, ListWidth, size.height);
    [self cutOutLine];
}

/// Hides the list's own line, as the menu has its dividers around the list. Cuts both places
/// where it can be: the other one is between two rows, where there is nothing to see.
- (void)cutOutLine {
    const NSRect bounds = NSInsetRect(self.bounds, -ListWidth, 0);
    NSBezierPath *visible = [NSBezierPath bezierPathWithRect:bounds];
    visible.windingRule = NSWindingRuleEvenOdd;
    for (int row = 0; row < 2; row++) {
        const CGFloat top = LineTop + row * RowHeight - 0.5;
        [visible appendBezierPathWithRect:NSMakeRect(NSMinX(bounds), NSMaxY(bounds) - top - 1.5, NSWidth(bounds), 1.5)];
    }
    CAShapeLayer *mask = (CAShapeLayer *)self.layer.mask;
    mask.fillRule = kCAFillRuleEvenOdd;
    mask.path = visible.CGPath;
}

/// A click on another speaker while one connects makes macOS drop the first, so this view
/// takes the click itself.
- (nullable NSView *)hitTest:(NSPoint)point {
    NSView *hit = [super hitTest:point];
    return hit && [self holdsClicks] ? self : hit;
}

/// Setting everywhereHoldClicks to NO lets clicks through, to see macOS drop a speaker.
- (BOOL)holdsClicks {
    id hold = [NSUserDefaults.standardUserDefaults objectForKey:@"everywhereHoldClicks"];
    return _group.isChanging && (!hold || [hold boolValue]);
}

/// Passing a click on could make a menu act on the item.
- (void)mouseDown:(NSEvent *)event {
    if ([self holdsClicks]) os_log(Log(), "Held a click while a speaker connects");
}

- (void)mouseUp:(NSEvent *)event {
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    _lastShown = NSDate.now;
    if (self.window && !_list) [self load];
    CallIfPossible(_list, self.window ? @"startDiscoveringAudioRoutes" : @"stopDiscoveringAudioRoutes");
}

/// The process ended. AVRoutePickerViewRemoteViewControllerDelegate is private.
- (void)routePickerRemoteViewController:(id)list viewBridgeConnectionDidFailWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        // Comes back the next time it is shown.
        if (list == self->_list) [self removeList];
    });
}

@end
