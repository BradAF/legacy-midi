// YamahaLegacyMIDIDriver.cpp
//
// How data flows:
//
//   keyboard --(USB bulk IN, 64-byte transfers of 4-byte USB-MIDI packets)--> ReadComplete()
//            --> USBMIDIToUMP --> IOUserMIDISource::Send() --> MIDIServer --> apps
//
//   apps --> MIDIServer --> destination IOBlock (real-time thread) --> UMPToUSBMIDI
//        --> lock-free ring buffer --> QueueWriteIfNeeded() --(USB bulk OUT)--> keyboard
//
// SPDX-License-Identifier: MIT

#include <os/log.h>
#include <stdio.h>
#include <string.h>

#include <DriverKit/DriverKit.h>
#include <DriverKit/IOBufferMemoryDescriptor.h>
#include <DriverKit/IODispatchQueue.h>
#include <DriverKit/OSCollections.h>
#include <USBDriverKit/USBDriverKit.h>
#include <USBDriverKit/IOUSBHostInterface.h>
#include <USBDriverKit/IOUSBHostDevice.h>
#include <USBDriverKit/IOUSBHostPipe.h>
#include <MIDIDriverKit/MIDIDriverKit.h>

#include "YamahaLegacyMIDIDriver.h"
#include "../Shared/LegacyMIDIProtocol.h"

#define LOG_PREFIX "YamahaLegacyMIDI: "
#define Log(fmt, ...) os_log(OS_LOG_DEFAULT, LOG_PREFIX fmt, ##__VA_ARGS__)

using namespace legacymidi;

namespace {

constexpr uint16_t kYamahaVendorID = 0x0499;

// Friendly names for models that have been tested. Any other Yamaha device whose interface
// contains the USB-MIDI pattern still works; its name comes from its own USB product string.
// Keep in sync with USBDeviceWatcher.testedModels in the app.
struct KnownModel { uint16_t productID; const char* name; };
constexpr KnownModel kKnownModels[] = {
    { 0x1031, "DGX-205" },
};

// Safeguard: Yamaha product IDs this driver must never claim, even if their descriptors look
// like USB-MIDI (for example a device that has its own, better driver). Checked before the
// interface is opened. 0x0000 is a placeholder so the list is never empty.
constexpr uint16_t kNeverClaim[] = {
    0x0000,
};

// Outgoing packet ring: single producer (MIDIServer's real-time thread),
// single consumer (the driver's default dispatch queue).
constexpr uint32_t kRingPackets = 1024;  // must be a power of two

}  // namespace

struct YamahaLegacyMIDIDriver_IVars
{
    // USB
    IOUSBHostInterface*       interface;
    IOUSBHostPipe*            inPipe;
    IOUSBHostPipe*            outPipe;
    IOBufferMemoryDescriptor* inBuffer;
    IOBufferMemoryDescriptor* outBuffer;
    OSAction*                 readAction;
    OSAction*                 writeAction;
    IODispatchQueue*          defaultQueue;
    MIDIInterfaceInfo         usbInfo;
    uint16_t                  productID;
    char                      modelName[64];

    // MIDI
    IOUserMIDIDevice*         midiDevice;
    IOUserMIDISource*         sources[kMaxCables];
    uint8_t                   sourceCount;
    USBMIDIToUMP              inbound;
    UMPToUSBMIDI              outbound;

    // State
    bool                      ioRunning;
    bool                      readPending;
    bool                      writeInFlight;
    bool                      writeScheduled;   // accessed with __atomic builtins
    bool                      stopping;

    // Outgoing ring buffer (each entry is one 4-byte USB-MIDI packet)
    uint32_t                  ring[kRingPackets];
    uint32_t                  ringHead;         // written by producer
    uint32_t                  ringTail;         // written by consumer
};

// The MIDI device and its endpoints hold a reference to the driver, and the driver holds
// references to them. Dropping ours whenever the driver stops (or fails to start) breaks that
// cycle so the driver can be freed and its process can exit (BUILD-JOURNAL section 20).
static void ReleaseMIDIObjects(YamahaLegacyMIDIDriver_IVars* ivars)
{
    ivars->sourceCount = 0;
    for (uint8_t i = 0; i < kMaxCables; ++i) OSSafeReleaseNULL(ivars->sources[i]);
    OSSafeReleaseNULL(ivars->midiDevice);
}

// ----------------------------------------------------------------------------
// Lifecycle
// ----------------------------------------------------------------------------

bool YamahaLegacyMIDIDriver::init()
{
    if (!super::init()) return false;
    ivars = IONewZero(YamahaLegacyMIDIDriver_IVars, 1);
    if (ivars == nullptr) return false;
    ivars->inbound.Reset();
    ivars->outbound.Reset();
    return true;
}

void YamahaLegacyMIDIDriver::free()
{
    Log("freed");  // if this never appears after "stopping", something is still holding the driver
    if (ivars != nullptr) {
        CloseUSB();
        for (uint8_t i = 0; i < kMaxCables; ++i) OSSafeReleaseNULL(ivars->sources[i]);
        OSSafeReleaseNULL(ivars->midiDevice);
        OSSafeReleaseNULL(ivars->defaultQueue);
    }
    IOSafeDeleteNULL(ivars, YamahaLegacyMIDIDriver_IVars, 1);
    super::free();
}

kern_return_t IMPL(YamahaLegacyMIDIDriver, Start)
{
    kern_return_t ret = Start(provider, SUPERDISPATCH);
    if (ret != kIOReturnSuccess) {
        Log("super Start failed: 0x%x", ret);
        return ret;
    }

    ret = CopyDispatchQueue(kIOServiceDefaultQueueName, &ivars->defaultQueue);
    if (ret != kIOReturnSuccess) { Log("no default queue: 0x%x", ret); goto fail; }

    ret = OpenUSB(provider);
    if (ret != kIOReturnSuccess) goto fail;

    ret = CreateMIDIObjects();
    if (ret != kIOReturnSuccess) goto fail;

    // Publish the service so MIDIServer can find it and connect.
    ret = RegisterService();
    if (ret != kIOReturnSuccess) { Log("RegisterService failed: 0x%x", ret); goto fail; }

    Log("started for %{public}s (0x%04x:0x%04x), IN ep 0x%02x x%u cable(s), OUT ep 0x%02x x%u cable(s)",
        ivars->modelName, kYamahaVendorID, ivars->productID,
        ivars->usbInfo.inEndpoint, ivars->usbInfo.inCables,
        ivars->usbInfo.outEndpoint, ivars->usbInfo.outCables);
    return kIOReturnSuccess;

fail:
    CloseUSB();
    if (ivars->midiDevice != nullptr) RemoveObject(ivars->midiDevice);
    ReleaseMIDIObjects(ivars);
    Stop(provider, SUPERDISPATCH);
    return ret != kIOReturnSuccess ? ret : kIOReturnError;
}

kern_return_t IMPL(YamahaLegacyMIDIDriver, Stop)
{
    Log("stopping");
    ivars->stopping = true;
    ivars->ioRunning = false;
    CloseUSB();
    if (ivars->midiDevice != nullptr) {
        RemoveObject(ivars->midiDevice);
    }
    ReleaseMIDIObjects(ivars);
    return Stop(provider, SUPERDISPATCH);
}

// ----------------------------------------------------------------------------
// USB setup
// ----------------------------------------------------------------------------

static void CopyASCIIFromStringDescriptor(const IOUSBStringDescriptor* desc, char* out, size_t outSize)
{
    // USB string descriptors are UTF-16LE. Product names are plain ASCII in practice,
    // so keep printable ASCII characters only.
    size_t o = 0;
    if (desc != nullptr && desc->bLength > 2) {
        const size_t units = (desc->bLength - 2) / 2;
        for (size_t i = 0; i < units && o + 1 < outSize; ++i) {
            const uint8_t lo = desc->bString[i * 2], hi = desc->bString[i * 2 + 1];
            if (hi == 0 && lo >= 0x20 && lo < 0x7F) out[o++] = (char)lo;
        }
    }
    out[o] = '\0';
}

kern_return_t YamahaLegacyMIDIDriver::OpenUSB(IOService* provider)
{
    kern_return_t ret;

    ivars->interface = OSDynamicCast(IOUSBHostInterface, provider);
    if (ivars->interface == nullptr) { Log("provider is not a USB interface"); return kIOReturnNoDevice; }
    ivars->interface->retain();

    // Read the product ID first, so a device on the never-claim list is left untouched.
    {
        IOUSBHostDevice* device = nullptr;
        if (ivars->interface->CopyDevice(&device) == kIOReturnSuccess && device != nullptr) {
            const IOUSBDeviceDescriptor* dd = device->CopyDeviceDescriptor();
            if (dd != nullptr) {
                ivars->productID = USBToHost16(dd->idProduct);
                IOUSBHostFreeDescriptor(dd);
            }
            OSSafeReleaseNULL(device);
        }
        for (uint16_t pid : kNeverClaim) {
            if (pid != 0 && pid == ivars->productID) {
                Log("product 0x%04x is on the never-claim list; leaving it alone", ivars->productID);
                OSSafeReleaseNULL(ivars->interface);
                return kIOReturnUnsupported;
            }
        }
    }

    ret = ivars->interface->Open(this, 0, nullptr);
    if (ret != kIOReturnSuccess) {
        Log("could not open USB interface (another driver may own it): 0x%x", ret);
        OSSafeReleaseNULL(ivars->interface);
        return ret;
    }

    // Read and check the descriptors. We only accept the interface if it contains the
    // standard MIDIStreaming header and a bulk/interrupt IN endpoint, exactly the pattern
    // observed on the DGX-205. This protects against matching a different kind of device.
    {
        const IOUSBConfigurationDescriptor* config = ivars->interface->CopyConfigurationDescriptor();
        if (config == nullptr) { Log("no configuration descriptor"); return kIOReturnNoResources; }
        const IOUSBInterfaceDescriptor* iface = ivars->interface->GetInterfaceDescriptor(config);
        const uint8_t ifaceNumber = iface != nullptr ? iface->bInterfaceNumber : 0;
        const bool parsed = ParseMIDIInterface(reinterpret_cast<const uint8_t*>(config),
                                               USBToHost16(config->wTotalLength), ifaceNumber,
                                               &ivars->usbInfo);
        IOUSBHostFreeDescriptor(config);
        if (!parsed || !ivars->usbInfo.usable()) {
            Log("interface %u is not a USB-MIDI style interface; not claiming it", ifaceNumber);
            return kIOReturnUnsupported;
        }
    }

    // Identify the model.
    {
        IOUSBHostDevice* device = nullptr;
        strlcpy(ivars->modelName, "Yamaha USB-MIDI", sizeof ivars->modelName);
        if (ivars->interface->CopyDevice(&device) == kIOReturnSuccess && device != nullptr) {
            const IOUSBDeviceDescriptor* dd = device->CopyDeviceDescriptor();
            if (dd != nullptr) {
                ivars->productID = USBToHost16(dd->idProduct);
                const IOUSBStringDescriptor* product = dd->iProduct ? device->CopyStringDescriptor(dd->iProduct) : nullptr;
                if (product != nullptr) {
                    char name[64];
                    CopyASCIIFromStringDescriptor(product, name, sizeof name);
                    // "YAMAHA DGX205_3" -> "DGX205_3": the vendor is already shown separately.
                    const char* shown = name;
                    if (strncmp(shown, "YAMAHA ", 7) == 0) shown += 7;
                    if (shown[0] != '\0') strlcpy(ivars->modelName, shown, sizeof ivars->modelName);
                    IOUSBHostFreeDescriptor(product);
                }
                IOUSBHostFreeDescriptor(dd);
            }
            OSSafeReleaseNULL(device);
        }
        for (const KnownModel& m : kKnownModels) {
            if (m.productID == ivars->productID) strlcpy(ivars->modelName, m.name, sizeof ivars->modelName);
        }
    }

    // Pipes and buffers.
    ret = ivars->interface->CopyPipe(ivars->usbInfo.inEndpoint, &ivars->inPipe);
    if (ret != kIOReturnSuccess) { Log("CopyPipe(IN) failed: 0x%x", ret); return ret; }

    // Request exactly one max-size packet per read. The keyboard always sends full,
    // zero-padded 64-byte packets, so a larger request would wait for several packets
    // before completing and add latency to every note.
    ret = ivars->interface->CreateIOBuffer(kIOMemoryDirectionIn, ivars->usbInfo.inMaxPacket, &ivars->inBuffer);
    if (ret != kIOReturnSuccess) { Log("CreateIOBuffer(IN) failed: 0x%x", ret); return ret; }
    ret = CreateActionReadComplete(0, &ivars->readAction);
    if (ret != kIOReturnSuccess) return ret;

    if (ivars->usbInfo.outEndpoint != 0 && ivars->usbInfo.outMaxPacket >= 4) {
        ret = ivars->interface->CopyPipe(ivars->usbInfo.outEndpoint, &ivars->outPipe);
        if (ret != kIOReturnSuccess) { Log("CopyPipe(OUT) failed: 0x%x", ret); return ret; }
        ret = ivars->interface->CreateIOBuffer(kIOMemoryDirectionInOut, ivars->usbInfo.outMaxPacket, &ivars->outBuffer);
        if (ret != kIOReturnSuccess) { Log("CreateIOBuffer(OUT) failed: 0x%x", ret); return ret; }
        ret = CreateActionWriteComplete(0, &ivars->writeAction);
        if (ret != kIOReturnSuccess) return ret;
    }
    return kIOReturnSuccess;
}

void YamahaLegacyMIDIDriver::CloseUSB()
{
    if (ivars == nullptr) return;
    if (ivars->inPipe != nullptr)  ivars->inPipe->Abort(0, kIOReturnAborted, this);
    if (ivars->outPipe != nullptr) ivars->outPipe->Abort(0, kIOReturnAborted, this);
    if (ivars->readAction != nullptr)  ivars->readAction->Cancel(^{});
    if (ivars->writeAction != nullptr) ivars->writeAction->Cancel(^{});
    OSSafeReleaseNULL(ivars->readAction);
    OSSafeReleaseNULL(ivars->writeAction);
    OSSafeReleaseNULL(ivars->inPipe);
    OSSafeReleaseNULL(ivars->outPipe);
    OSSafeReleaseNULL(ivars->inBuffer);
    OSSafeReleaseNULL(ivars->outBuffer);
    if (ivars->interface != nullptr) {
        ivars->interface->Close(this, 0);
        OSSafeReleaseNULL(ivars->interface);
    }
}

// ----------------------------------------------------------------------------
// MIDI objects
// ----------------------------------------------------------------------------

kern_return_t YamahaLegacyMIDIDriver::CreateMIDIObjects()
{
    char uid[64];
    snprintf(uid, sizeof uid, "legacymidi-%04x-%04x", kYamahaVendorID, ivars->productID);

    OSSharedPtr<OSString> deviceUID    = OSSharedPtr(OSString::withCString(uid), OSNoRetain);
    OSSharedPtr<OSString> modelUID     = OSSharedPtr(OSString::withCString(ivars->modelName), OSNoRetain);
    OSSharedPtr<OSString> manufacturer = OSSharedPtr(OSString::withCString("Yamaha"), OSNoRetain);
    OSSharedPtr<OSString> name         = OSSharedPtr(OSString::withCString(ivars->modelName), OSNoRetain);

    OSSharedPtr<IOUserMIDIDevice> device =
        IOUserMIDIDevice::Create(this, deviceUID.get(), modelUID.get(), manufacturer.get());
    if (!device) { Log("IOUserMIDIDevice::Create failed"); return kIOReturnNoMemory; }
    device->SetName(name.get());
    device->SetProperty(IOUserMIDIProperty::Manufacturer, manufacturer.get());
    device->SetProperty(IOUserMIDIProperty::Model, modelUID.get());

    const uint8_t inCables  = ivars->usbInfo.inCables;
    const uint8_t outCables = ivars->outPipe != nullptr ? ivars->usbInfo.outCables : 0;
    const uint8_t ports     = inCables > outCables ? inCables : outCables;

    for (uint8_t port = 0; port < ports; ++port) {
        char portName[80];
        if (ports == 1) strlcpy(portName, ivars->modelName, sizeof portName);
        else snprintf(portName, sizeof portName, "%s Port %u", ivars->modelName, port + 1);
        OSSharedPtr<OSString> entityName = OSSharedPtr(OSString::withCString(portName), OSNoRetain);

        const uint32_t numSources = port < inCables ? 1 : 0;
        const uint32_t numDests   = port < outCables ? 1 : 0;
        OSSharedPtr<IOUserMIDIEntity> entity = IOUserMIDIEntity::Create(
            this, device.get(), entityName.get(), IOUserMIDIProtocolID::MIDIProtocol_1_0, numSources, numDests);
        if (!entity) { Log("IOUserMIDIEntity::Create failed for port %u", port); return kIOReturnNoMemory; }

        if (numSources) {
            OSSharedPtr<IOUserMIDISource> source = entity->GetSource(0);
            if (source) {
                // Without an explicit name the endpoint is called "Source 0", and CoreMIDI
                // shows "DGX-205 DGX-205 Source 0". Matching names collapse to "DGX-205".
                source->SetName(entityName.get());
                ivars->sources[port] = source.detach();
                ivars->sourceCount = port + 1;
            }
        }
        if (numDests) {
            OSSharedPtr<IOUserMIDIDestination> destination = entity->GetDestination(0);
            if (destination) {
                destination->SetName(entityName.get());
                const uint8_t cable = port;
                destination->SetIOBlock(^kern_return_t(IOUserMIDIUMPWord const* words, size_t count) {
                    // Real-time thread: no blocking, no logging.
                    EnqueueOutgoing(cable, words, count);
                    return kIOReturnSuccess;
                });
            }
        }

        kern_return_t ret = device->AddEntity(entity.get());
        if (ret != kIOReturnSuccess) { Log("AddEntity failed: 0x%x", ret); return ret; }
    }

    kern_return_t ret = AddObject(device.get());
    if (ret != kIOReturnSuccess) { Log("AddObject(device) failed: 0x%x", ret); return ret; }
    ivars->midiDevice = device.detach();
    return kIOReturnSuccess;
}

// ----------------------------------------------------------------------------
// I/O start/stop (driven by MIDIServer)
// ----------------------------------------------------------------------------

kern_return_t YamahaLegacyMIDIDriver::StartIO(OSArray* deviceList)
{
    kern_return_t ret = super::StartIO(deviceList);
    if (ret != kIOReturnSuccess) return ret;

    // The driver must start each of its devices itself. IOUserMIDIDevice::StartIO() maps the
    // device's shared I/O buffers; MIDIServer asks for them immediately afterwards
    // (_RegisterIOThread). The base IOUserMIDIDriver::StartIO() does nothing, so skipping this
    // call left the buffers unmapped and crashed the driver (see BUILD-JOURNAL section 17).
    if (ivars->midiDevice != nullptr) {
        ret = ivars->midiDevice->StartIO();
        if (ret != kIOReturnSuccess) {
            Log("device StartIO failed: 0x%x", ret);
            return ret;
        }
    }

    ivars->inbound.Reset();
    ivars->ioRunning = true;
    Log("I/O started");
    return QueueRead();
}

kern_return_t YamahaLegacyMIDIDriver::StopIO()
{
    ivars->ioRunning = false;
    if (ivars->inPipe != nullptr) ivars->inPipe->Abort(0, kIOReturnAborted, this);
    if (ivars->midiDevice != nullptr) ivars->midiDevice->StopIO();
    Log("I/O stopped");
    return super::StopIO();
}

// ----------------------------------------------------------------------------
// Keyboard -> Mac
// ----------------------------------------------------------------------------

kern_return_t YamahaLegacyMIDIDriver::QueueRead()
{
    if (!ivars->ioRunning || ivars->stopping || ivars->readPending || ivars->inPipe == nullptr) return kIOReturnSuccess;
    kern_return_t ret = ivars->inPipe->AsyncIO(ivars->inBuffer, ivars->usbInfo.inMaxPacket, ivars->readAction, 0);
    if (ret == kIOReturnSuccess) ivars->readPending = true;
    else Log("AsyncIO(read) failed: 0x%x", ret);
    return ret;
}

void IMPL(YamahaLegacyMIDIDriver, ReadComplete)
{
    ivars->readPending = false;

    if (status == kIOReturnSuccess && actualByteCount > 0 && ivars->inBuffer != nullptr) {
        IOAddressSegment range = {};
        if (ivars->inBuffer->GetAddressRange(&range) == kIOReturnSuccess && range.address != 0) {
            const uint8_t* data = reinterpret_cast<const uint8_t*>(range.address);
            const size_t length = actualByteCount < range.length ? actualByteCount : range.length;
            ivars->inbound.ProcessBuffer(data, length, [this](uint8_t cable, const uint32_t* words, size_t count) {
                if (cable < ivars->sourceCount && ivars->sources[cable] != nullptr) {
                    // MIDIServer expects the group to match the port; each source is its own port, so use group 0.
                    uint32_t local[2] = { words[0] & 0xF0FFFFFFu, count > 1 ? words[1] : 0 };
                    ivars->sources[cable]->Send(local, count);
                }
            });
        }
    } else if (status == kUSBHostReturnPipeStalled && ivars->inPipe != nullptr) {
        Log("IN pipe stalled; clearing");
        ivars->inPipe->ClearStall(true);
    } else if (status == kIOReturnNotResponding || status == kIOReturnNoDevice || status == kIOReturnOffline) {
        return;  // unplugged
    } else if (status == kIOReturnAborted) {
        // StopIO() aborted this read. If I/O was restarted before this completion arrived,
        // StartIO()'s QueueRead() was skipped (a read was still pending), so re-queue here.
        if (!ivars->ioRunning) return;
    } else if (status != kIOReturnSuccess) {
        Log("read completed with error 0x%x", status);
    }

    QueueRead();
}

// ----------------------------------------------------------------------------
// Mac -> keyboard
// ----------------------------------------------------------------------------

void YamahaLegacyMIDIDriver::EnqueueOutgoing(uint8_t cable, const uint32_t* words, size_t count)
{
    // Runs on MIDIServer's real-time thread (the single producer).
    uint32_t head = __atomic_load_n(&ivars->ringHead, __ATOMIC_RELAXED);
    const uint32_t tail = __atomic_load_n(&ivars->ringTail, __ATOMIC_ACQUIRE);
    bool pushed = false;

    ivars->outbound.ProcessWordsOnCable(words, count, cable, [&](const uint8_t p[4]) {
        if (head - tail >= kRingPackets) return;  // ring full: drop (sustained overload only)
        uint32_t packed;
        memcpy(&packed, p, 4);
        ivars->ring[head & (kRingPackets - 1)] = packed;
        ++head;
        pushed = true;
    });
    if (!pushed) return;
    __atomic_store_n(&ivars->ringHead, head, __ATOMIC_RELEASE);

    // Wake the consumer once; it keeps draining until the ring is empty.
    if (!__atomic_exchange_n(&ivars->writeScheduled, true, __ATOMIC_ACQ_REL) && ivars->defaultQueue != nullptr) {
        ivars->defaultQueue->DispatchAsync(^{ QueueWriteIfNeeded(); });
    }
}

void YamahaLegacyMIDIDriver::QueueWriteIfNeeded()
{
    // Runs on the default queue (the single consumer).
    __atomic_store_n(&ivars->writeScheduled, false, __ATOMIC_RELEASE);
    if (ivars->writeInFlight || ivars->stopping || ivars->outPipe == nullptr || ivars->outBuffer == nullptr) return;

    IOAddressSegment range = {};
    if (ivars->outBuffer->GetAddressRange(&range) != kIOReturnSuccess || range.address == 0) return;
    uint8_t* out = reinterpret_cast<uint8_t*>(range.address);

    const uint32_t capacity = ivars->usbInfo.outMaxPacket / 4;
    uint32_t tail = __atomic_load_n(&ivars->ringTail, __ATOMIC_RELAXED);
    const uint32_t head = __atomic_load_n(&ivars->ringHead, __ATOMIC_ACQUIRE);
    uint32_t n = 0;
    while (tail != head && n < capacity) {
        memcpy(out + n * 4, &ivars->ring[tail & (kRingPackets - 1)], 4);
        ++tail;
        ++n;
    }
    __atomic_store_n(&ivars->ringTail, tail, __ATOMIC_RELEASE);
    if (n == 0) return;

    ivars->outBuffer->SetLength(n * 4);
    kern_return_t ret = ivars->outPipe->AsyncIO(ivars->outBuffer, n * 4, ivars->writeAction, 0);
    if (ret == kIOReturnSuccess) ivars->writeInFlight = true;
    else Log("AsyncIO(write) failed: 0x%x", ret);
}

void IMPL(YamahaLegacyMIDIDriver, WriteComplete)
{
    ivars->writeInFlight = false;
    if (status == kUSBHostReturnPipeStalled && ivars->outPipe != nullptr) {
        Log("OUT pipe stalled; clearing");
        ivars->outPipe->ClearStall(true);
    } else if (status != kIOReturnSuccess && status != kIOReturnAborted) {
        Log("write completed with error 0x%x", status);
    }
    QueueWriteIfNeeded();
}
