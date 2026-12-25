// What a version 3 Audio Unit does on the audio thread, for the Swift class around it.
#ifndef AUTAU_AUDIO_UNIT_V3_H
#define AUTAU_AUDIO_UNIT_V3_H

#ifdef __APPLE__
#import <AudioToolbox/AudioToolbox.h>
#include "render_kernel.h"

NS_ASSUME_NONNULL_BEGIN

/// Plays a kernel where the host's transport is. Lives as long as the block it gives out.
@interface AAVRenderer : NSObject

/// `owner` keeps the kernel, and is kept as long as this. `waitUntilFinished` is only called in offline rendering.
- (instancetype)initWithKernel:(ark_kernel *)kernel owner:(id)owner waitUntilFinished:(void (^)(void))waitUntilFinished NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// What the host has set by the time it asks for resources. Only while nothing is rendered.
- (void)prepareForFrames:(AUAudioFrameCount)maximumFrames
          musicalContext:(nullable AUHostMusicalContextBlock)musicalContext
          transportState:(nullable AUHostTransportStateBlock)transportState NS_SWIFT_NAME(prepare(frames:musicalContext:transportState:));

/// The host does not wait for real time. Any thread.
@property(nonatomic) BOOL isOffline;

/// The host has rendered since `prepare` and never said where it is in the song. Any thread.
@property(nonatomic, readonly) BOOL isPositionMissing;

@property(nonatomic, readonly) AUInternalRenderBlock renderBlock;

@end

NS_ASSUME_NONNULL_END
#endif

#endif
