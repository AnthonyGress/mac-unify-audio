#import "AirPlayRouting.h"

#import <objc/message.h>

static NSString *const ContextChanged = @"AVOutputContextOutputDevicesDidChangeNotification";
static NSString *const VolumeChanged = @"AVOutputDeviceVolumeDidChangeNotification";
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

@interface AirPlayGroup ()
@property (readonly) NSObject *context;
/// The AVOutputDevice objects that were read last. They post the volume changes, so they
/// have to stay around.
@property (copy) NSArray *heldDevices;
@end

@implementation AirPlayGroup {
    id _observer;
    id _volumeObserver;
}

+ (NSNotificationName)speakersDidChangeNotification {
    return @"AirPlayGroupSpeakersDidChange";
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
    return self;
}

- (void)dealloc {
    if (_observer) [NSNotificationCenter.defaultCenter removeObserver:_observer];
    if (_volumeObserver) [NSNotificationCenter.defaultCenter removeObserver:_volumeObserver];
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
}

- (instancetype)initWithGroup:(AirPlayGroup *)group {
    if (!(self = [super initWithFrame:NSMakeRect(0, 0, ListWidth - IconOffset, 48)])) return nil;
    self.autoresizingMask = NSViewWidthSizable;
    self.wantsLayer = YES;
    self.layer.mask = [CAShapeLayer layer];
    [self cutOutLine];
    _group = group;
    [self load];
    return self;
}

- (void)dealloc {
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
