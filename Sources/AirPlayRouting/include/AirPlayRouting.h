// A group of AirPlay speakers, through AVFoundation's private AVOutputContext. That is
// what Music uses to play on several speakers. There is no public API for it on the Mac.
//
// Everything is looked up at runtime. If a macOS update removes something, creating a
// group fails and the app turns the feature off; it doesn't crash.
//
// Adapted from Airlift and Cacophony; see Resources/Cacophony-LICENSE.txt.

#import <AVFoundation/AVFoundation.h>
#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

NS_SWIFT_SENDABLE
@interface AirPlayGroup : NSObject

/// Posted by this object after its speakers change, on any thread.
@property (class, readonly) NSNotificationName speakersDidChangeNotification;

/// Posted by this object, on the main thread, when macOS still hasn't finished adding or
/// removing a speaker after a few seconds. Changes that work take under a second.
@property (class, readonly) NSNotificationName requestDidStallNotification;

/// Whether macOS is adding or removing a speaker. Asking for another change meanwhile can
/// make it drop the first.
@property (readonly) BOOL isChanging NS_SWIFT_UI_ACTOR;

/// Returns nil if this version of macOS doesn't support it. The group starts empty:
/// macOS only lets people add speakers, in an AirPlaySpeakerList, and forgets them when
/// the app quits.
+ (nullable AirPlayGroup *)make;
- (instancetype)init NS_UNAVAILABLE;

/// The names of the chosen speakers, in macOS's order.
@property (readonly) NSArray<NSString *> *speakerNames;

/// Posted by this object after the volume of a speaker changes, on any thread.
@property (class, readonly) NSNotificationName speakerVolumesDidChangeNotification;

/// The volume of each chosen speaker, from 0 to 1, by the ID that macOS gives the
/// speaker. Leaves out speakers whose volume can't be set.
@property (readonly) NSDictionary<NSString *, NSNumber *> *speakerVolumes;

- (void)setVolume:(float)volume ofSpeaker:(NSString *)speakerID;

/// Makes a renderer play on these speakers.
- (void)attachRenderer:(AVSampleBufferAudioRenderer *)renderer;

@end

/// The list of AirPlay speakers that AVRoutePickerView shows in a popover, as a view that
/// also works in a menu. It belongs to macOS and runs in another process, so the app can't
/// see or change what is in it. Looks for speakers while it is in a window, sets its own
/// height, and starts over when a change of speakers stalls.
NS_SWIFT_UI_ACTOR
@interface AirPlaySpeakerList : NSView

/// Clicking a speaker adds it to this group or removes it. Clicks do nothing while the
/// group is changing.
- (instancetype)initWithGroup:(AirPlayGroup *)group;
- (instancetype)initWithFrame:(NSRect)frame NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

/// Whether someone could have chosen a speaker just now: the list is in a window, or was
/// in the last few seconds. Connecting to a speaker takes a moment.
@property (readonly) BOOL isInUse;

@end

NS_ASSUME_NONNULL_END
