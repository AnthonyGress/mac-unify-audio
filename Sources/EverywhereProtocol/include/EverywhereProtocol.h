// What the Everywhere sound driver and the app agree on. Compiled into both.
//
// The driver is a sound output. It sends what the Mac plays to the app over UDP on
// 127.0.0.1, but only to a receiver that knows the key made when it was installed:
//
//   app    -> HELLO                         every second until answered
//   driver -> CHALLENGE  32 random bytes
//   app    -> RESPONSE   HMAC-SHA256(key, challenge | app's port)   every second
//   driver -> ACCEPTED or REFUSED
//   driver -> AUDIO      while the last good RESPONSE is under UAE_TIMEOUT seconds old

#ifndef EVERYWHERE_PROTOCOL_H
#define EVERYWHERE_PROTOCOL_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Raise this when the packets change. The app then offers to update the driver.
#define UAE_PROTOCOL_VERSION 1

#define UAE_DEVICE_NAME "AirPlay Everywhere"
#define UAE_DEVICE_UID "org.zen-labs.UnifyAudio.Everywhere"
#ifndef UAE_KEY_PATH
#define UAE_KEY_PATH "/Library/Application Support/UnifyAudio/everywhere.key"
#endif

/// Below the range that macOS hands out to other programs.
#define UAE_CONTROL_PORT 45117
#define UAE_TIMEOUT 3

#define UAE_SAMPLE_RATE 48000
#define UAE_CHANNELS 2
#define UAE_MAX_FRAMES 512

/// The time from the Mac playing a sound to the speakers playing it. AirPlay speakers
/// take up to 1.3 s to start, and the first sounds must reach them after that. Always
/// using the same delay lets the driver report it to macOS, so that apps can delay their
/// video to match.
#define UAE_DELAY_FRAMES 96000

#define UAE_CONTROL_MAGIC 0x43454155u  // "UAEC"
#define UAE_AUDIO_MAGIC 0x41454155u    // "UAEA"
#define UAE_KEY_SIZE 32

enum {
    UAE_HELLO = 1,
    UAE_CHALLENGE = 2,
    UAE_RESPONSE = 3,
    UAE_ACCEPTED = 4,
    UAE_REFUSED = 5,
};

typedef struct UAEControlPacket {
    uint32_t magic;
    uint16_t version;
    uint16_t type;
    uint8_t data[32];
} UAEControlPacket;

/// Followed by `frameCount` frames of interleaved 32-bit float samples.
typedef struct UAEAudioHeader {
    uint32_t magic;
    uint16_t version;
    uint16_t frameCount;
    /// The device's sample time of the first frame. Starts again at 0 when playback does.
    int64_t sampleTime;
    /// The same moment as a mach_absolute_time value.
    uint64_t hostTime;
} UAEAudioHeader;

/// Writes the answer to a challenge into `result` (32 bytes). `port` is the app's port.
void UAEAnswerChallenge(const uint8_t *key, const uint8_t *challenge, uint16_t port, uint8_t *result);

/// Compares 32 bytes in constant time.
int UAEIsEqual(const uint8_t *first, const uint8_t *second);

#ifdef __cplusplus
}
static_assert(sizeof(UAEControlPacket) == 40 && sizeof(UAEAudioHeader) == 24, "unexpected packet layout");
#else
_Static_assert(sizeof(UAEControlPacket) == 40 && sizeof(UAEAudioHeader) == 24, "unexpected packet layout");
#endif

#endif
