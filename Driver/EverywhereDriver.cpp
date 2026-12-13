// The "Everywhere" sound output. macOS plays into it, and it passes the sound on to
// UnifyAudio, which plays it on AirPlay and other speakers.
//
// It has no input stream and captures nothing, so macOS shows no recording dot.
// Built on libASPL. Sending over UDP follows Cacophony's driver; see
// Resources/Cacophony-LICENSE.txt.

#include "EverywhereProtocol.h"

#include <aspl/Context.hpp>
#include <aspl/Device.hpp>
#include <aspl/Driver.hpp>
#include <aspl/IORequestHandler.hpp>
#include <aspl/Plugin.hpp>
#include <aspl/Stream.hpp>

#include <CoreAudio/AudioServerPlugIn.h>
#include <arpa/inet.h>
#include <fcntl.h>
#include <mach/mach_time.h>
#include <netinet/in.h>
#include <os/log.h>
#include <poll.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <optional>
#include <thread>

namespace {

constexpr UInt32 kBytesPerFrame = UAE_CHANNELS * sizeof(Float32);

using Bytes32 = std::array<uint8_t, 32>;

os_log_t Log()
{
    static os_log_t log = os_log_create("org.zen-labs.UnifyAudio", "Driver");
    return log;
}

uint64_t Seconds() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / NSEC_PER_SEC; }

sockaddr_in Loopback(uint16_t port)
{
    sockaddr_in address{};
    address.sin_len = sizeof(address);
    address.sin_family = AF_INET;
    address.sin_port = htons(port);
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    return address;
}

/// The key that the installer wrote, as 64 hexadecimal digits.
std::optional<Bytes32> ReadKey()
{
    const int file = open(UAE_KEY_PATH, O_RDONLY | O_CLOEXEC);
    if (file < 0) {
        os_log_error(Log(), "Can't open the key: %{errno}d", errno);
        return std::nullopt;
    }
    char digits[2 * UAE_KEY_SIZE];
    const bool complete = read(file, digits, sizeof(digits)) == sizeof(digits);
    close(file);
    Bytes32 key;
    for (size_t index = 0; complete && index < key.size(); index++) {
        const char pair[3] = {digits[2 * index], digits[2 * index + 1], 0};
        char* end = nullptr;
        key[index] = static_cast<uint8_t>(strtoul(pair, &end, 16));
        if (end != pair + 2) {
            return std::nullopt;
        }
    }
    return complete ? std::optional(key) : std::nullopt;
}

/// Answers the app and knows where to send the sound.
class Link
{
public:
    void Start()
    {
        std::thread([this] { Run(); }).detach();
    }

    /// Called on the realtime thread.
    void Send(const void* samples, UInt32 byteCount, Float64 sampleTime, Float64 hostTime, Float64 ticksPerFrame)
    {
        const int socket = socket_.load(std::memory_order_acquire);
        const uint16_t port = port_.load(std::memory_order_acquire);
        if (socket < 0 || port == 0 || Seconds() - lastResponse_.load(std::memory_order_relaxed) >= UAE_TIMEOUT) {
            return;
        }
        sockaddr_in receiver = Loopback(port);
        auto* cursor = static_cast<UInt8*>(const_cast<void*>(samples));
        while (byteCount >= kBytesPerFrame) {
            const UInt32 frames = std::min<UInt32>(byteCount / kBytesPerFrame, UAE_MAX_FRAMES);
            const UInt32 bytes = frames * kBytesPerFrame;
            UAEAudioHeader header{};
            header.magic = UAE_AUDIO_MAGIC;
            header.version = UAE_PROTOCOL_VERSION;
            header.frameCount = static_cast<uint16_t>(frames);
            header.sampleTime = static_cast<int64_t>(sampleTime);
            header.hostTime = static_cast<uint64_t>(hostTime);
            iovec parts[2] = {{&header, sizeof(header)}, {cursor, bytes}};
            msghdr message{};
            message.msg_name = &receiver;
            message.msg_namelen = sizeof(receiver);
            message.msg_iov = parts;
            message.msg_iovlen = 2;
            (void)sendmsg(socket, &message, MSG_DONTWAIT);
            cursor += bytes;
            byteCount -= bytes;
            sampleTime += frames;
            hostTime += frames * ticksPerFrame;
        }
    }

private:
    void Run()
    {
        // Without a key, anyone could ask for the sound, so then nobody gets it.
        const auto key = ReadKey();
        if (!key) {
            os_log_error(Log(), "No usable key. Install Everywhere again in UnifyAudio.");
            return;
        }
        int socket = -1;
        while ((socket = Open()) < 0) {
            sleep(5);
        }
        Bytes32 challenge;
        arc4random_buf(challenge.data(), challenge.size());
        socket_.store(socket, std::memory_order_release);
        os_log(Log(), "Ready");
        while (true) {
            pollfd waiting{socket, POLLIN, 0};
            if (poll(&waiting, 1, -1) > 0) {
                Answer(socket, *key, challenge);
            }
        }
    }

    static int Open()
    {
        const int socket = ::socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
        const sockaddr_in address = Loopback(UAE_CONTROL_PORT);
        if (socket < 0 || bind(socket, reinterpret_cast<const sockaddr*>(&address), sizeof(address)) < 0) {
            os_log_error(Log(), "Can't use port %d: %{errno}d", UAE_CONTROL_PORT, errno);
            if (socket >= 0) {
                close(socket);
            }
            return -1;
        }
        const int size = 1 << 20;
        setsockopt(socket, SOL_SOCKET, SO_SNDBUF, &size, sizeof(size));
        return socket;
    }

    void Answer(int socket, const Bytes32& key, const Bytes32& challenge)
    {
        UAEControlPacket packet{};
        sockaddr_in sender{};
        socklen_t length = sizeof(sender);
        const ssize_t count = recvfrom(
            socket, &packet, sizeof(packet), MSG_DONTWAIT, reinterpret_cast<sockaddr*>(&sender), &length);
        if (count != sizeof(packet) || packet.magic != UAE_CONTROL_MAGIC
            || sender.sin_addr.s_addr != htonl(INADDR_LOOPBACK)) {
            return;
        }
        const uint16_t port = ntohs(sender.sin_port);
        UAEControlPacket reply{};
        reply.magic = UAE_CONTROL_MAGIC;
        reply.version = UAE_PROTOCOL_VERSION;
        if (packet.version != UAE_PROTOCOL_VERSION) {
            // The app sees the version and asks for an update.
            reply.type = UAE_REFUSED;
        } else if (packet.type == UAE_HELLO) {
            reply.type = UAE_CHALLENGE;
            std::copy(challenge.begin(), challenge.end(), reply.data);
        } else if (packet.type == UAE_RESPONSE) {
            Bytes32 expected;
            UAEAnswerChallenge(key.data(), challenge.data(), port, expected.data());
            const bool valid = UAEIsEqual(expected.data(), packet.data) != 0;
            reply.type = valid ? UAE_ACCEPTED : UAE_REFUSED;
            if (valid) {
                lastResponse_.store(Seconds(), std::memory_order_relaxed);
                if (port_.exchange(port, std::memory_order_release) != port) {
                    os_log(Log(), "Sending sound to UnifyAudio");
                }
            } else {
                os_log_debug(Log(), "Refused a receiver with the wrong key");
            }
        } else {
            return;
        }
        (void)sendto(socket, &reply, sizeof(reply), MSG_DONTWAIT, reinterpret_cast<sockaddr*>(&sender), length);
    }

    std::atomic<int> socket_{-1};
    std::atomic<uint16_t> port_{0};
    std::atomic<uint64_t> lastResponse_{0};
};

/// Remembers the device's clock, so that packets can say when their sound is due.
class Device final : public aspl::Device
{
public:
    using aspl::Device::Device;

    /// Only valid during an IO operation. libASPL holds the same lock for those as for
    /// GetZeroTimeStampImpl().
    Float64 HostTime(Float64 sampleTime) const
    {
        return static_cast<Float64>(zeroHostTime_) + (sampleTime - zeroSampleTime_) * TicksPerFrame();
    }

    static Float64 TicksPerFrame()
    {
        static const Float64 ticks = [] {
            mach_timebase_info_data_t timebase;
            mach_timebase_info(&timebase);
            return 1e9 * timebase.denom / timebase.numer / UAE_SAMPLE_RATE;
        }();
        return ticks;
    }

protected:
    OSStatus GetZeroTimeStampImpl(UInt32 client, Float64* sampleTime, UInt64* hostTime, UInt64* seed) override
    {
        const OSStatus status = aspl::Device::GetZeroTimeStampImpl(client, sampleTime, hostTime, seed);
        if (status == kAudioHardwareNoError) {
            zeroSampleTime_ = *sampleTime;
            zeroHostTime_ = *hostTime;
        }
        return status;
    }

private:
    Float64 zeroSampleTime_ = 0;
    UInt64 zeroHostTime_ = 0;
};

/// Owned by the device, and like it never released, so the link's thread can rely on it.
class Handler final : public aspl::IORequestHandler
{
public:
    explicit Handler(const Device& device)
        : device_(device)
    {
        link_.Start();
    }

    // The volume and mute controls only tell UnifyAudio the Mac's volume, which it sets on
    // each speaker. Applied here as well, a change would be heard twice, and 2 s late.
    void OnProcessMixedOutput(
        const std::shared_ptr<aspl::Stream>&, Float64, Float64, Float32*, UInt32, UInt32) override
    {
    }

    // The samples are as loud as apps played them.
    void OnWriteMixedOutput(const std::shared_ptr<aspl::Stream>&, Float64, Float64 sampleTime, const void* samples,
        UInt32 byteCount) override
    {
        if (samples != nullptr) {
            link_.Send(samples, byteCount, sampleTime, device_.HostTime(sampleTime), Device::TicksPerFrame());
        }
    }

private:
    const Device& device_;
    Link link_;
};

std::shared_ptr<aspl::Driver> CreateDriver()
{
    const auto context = std::make_shared<aspl::Context>();

    aspl::DeviceParameters parameters;
    parameters.Name = UAE_DEVICE_NAME;
    parameters.Manufacturer = "UnifyAudio";
    parameters.DeviceUID = UAE_DEVICE_UID;
    parameters.ModelUID = UAE_DEVICE_UID;
    parameters.CanBeDefault = true;
    parameters.CanBeDefaultForSystemSounds = true;
    parameters.SampleRate = UAE_SAMPLE_RATE;
    parameters.ChannelCount = UAE_CHANNELS;
    parameters.Latency = UAE_DELAY_FRAMES;
    parameters.EnableMixing = true;
    const auto device = std::make_shared<Device>(context, parameters);

    aspl::StreamParameters stream;
    stream.Direction = aspl::Direction::Output;
    stream.Format.mSampleRate = UAE_SAMPLE_RATE;
    stream.Format.mFormatID = kAudioFormatLinearPCM;
    stream.Format.mFormatFlags = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked;
    stream.Format.mBytesPerPacket = kBytesPerFrame;
    stream.Format.mFramesPerPacket = 1;
    stream.Format.mBytesPerFrame = kBytesPerFrame;
    stream.Format.mChannelsPerFrame = UAE_CHANNELS;
    stream.Format.mBitsPerChannel = 8 * sizeof(Float32);
    device->AddStreamWithControlsAsync(stream);

    device->SetIOHandler(std::make_shared<Handler>(*device));

    const auto plugin = std::make_shared<aspl::Plugin>(context);
    plugin->AddDevice(device);
    return std::make_shared<aspl::Driver>(context, plugin);
}

} // namespace

extern "C" __attribute__((visibility("default"))) void* UnifyAudioEverywhereFactory(CFAllocatorRef, CFUUIDRef type)
{
    if (!CFEqual(type, kAudioServerPlugInTypeUUID)) {
        return nullptr;
    }
    static const std::shared_ptr<aspl::Driver> driver = CreateDriver();
    return driver->GetReference();
}
