#!/bin/bash
# Fails if anything could capture audio. That would turn on the purple dot or ask for
# a permission, and UnifyAudio must never do either.
set -euo pipefail
cd "$(dirname "$0")/.."

PATTERNS=(
    # Audio taps and screen recording.
    'AudioHardwareCreateProcessTap' 'CATapDescription' 'kAudioAggregateDeviceTap' 'ScreenCaptureKit' 'SCStream'
    # Microphones and other inputs.
    'AVCapture' 'AVAudioRecorder' 'AVAudioEngine' 'inputNode' 'AudioQueueNewInput' 'ScopeInput' 'Direction::Input'
    # Reading from or playing to a device directly.
    'AudioDeviceCreateIOProc' 'AudioDeviceStart' 'kAudioUnitSubType_HALOutput'
    # Permissions and entitlements.
    'NSMicrophoneUsageDescription' 'NSAudioCaptureUsageDescription' 'NSScreenCaptureUsageDescription'
    'com.apple.security.device.audio-input'
)
if grep -rnF "${PATTERNS[@]/#/-e}" Sources Driver Resources/Info.plist Scripts/bundle.sh Scripts/release.sh; then
    echo "UnifyAudio must never capture audio. See CONTRIBUTING.md." >&2
    exit 1
fi
echo "Nothing captures audio"
