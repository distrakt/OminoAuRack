#import "MIDIHub.h"

#include <array>
#include <atomic>
#include <cstring>
#include <mach/mach_time.h>
#include <memory>
#include <os/lock.h>
#include <time.h>

static NSErrorDomain const OminoAuRackMIDIErrorDomain = @"com.omino.OminoAuRack.MIDIHub";

namespace {

constexpr size_t kMaxSysExBytes = 8192;
constexpr size_t kOutEventBufferBytes = 8192;

constexpr SInt32 makeFourCC(uint8_t a, uint8_t b, uint8_t c, uint8_t d) {
    return static_cast<SInt32>(
        (static_cast<uint32_t>(a) << 24) |
        (static_cast<uint32_t>(b) << 16) |
        (static_cast<uint32_t>(c) << 8)  |
        static_cast<uint32_t>(d)
    );
}

// Persistent CoreMIDI unique ID bases:
//   Destinations (MIDI In -> AU, DAW MIDI Output): 'OAR0' + slotIndex (OAR1, OAR2, ...)
//   Sources      (AU -> MIDI Out, DAW MIDI Input): 'oar0' + slotIndex (oar1, oar2, ...)
constexpr SInt32 kDestinationUniqueIDBase = makeFourCC('O', 'A', 'R', '0');
constexpr SInt32 kSourceUniqueIDBase      = makeFourCC('o', 'a', 'r', '0');

MIDIUniqueID applyPreferredUniqueID(MIDIEndpointRef endpointRef, SInt32 preferredID, NSString *label) {
    if (endpointRef == 0) {
        return 0;
    }
    if (preferredID != 0) {
        OSStatus status = MIDIObjectSetIntegerProperty(endpointRef, kMIDIPropertyUniqueID, preferredID);
        if (status != noErr) {
            NSLog(@"[MIDIHub] Could not assign uniqueID 0x%08X to %@ (OSStatus %d); keeping CoreMIDI default.",
                  (unsigned int)preferredID, label, (int)status);
        }
    }
    SInt32 actualID = 0;
    MIDIObjectGetIntegerProperty(endpointRef, kMIDIPropertyUniqueID, &actualID);
    return actualID;
}

struct MIDISlotContext {
    os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    bool active = true;
    bool useLegacyEventBlock = false;
    std::shared_ptr<MIDIActivityCore> inActivity = std::make_shared<MIDIActivityCore>();
    std::shared_ptr<MIDIActivityCore> outActivity = std::make_shared<MIDIActivityCore>();

    AUMIDIEventListBlock eventListBlock = nil;
    AUScheduleMIDIEventBlock eventBlock = nil;
    MIDIEndpointRef sourceRef = 0;

    std::array<uint8_t, kMaxSysExBytes> sysexBuffer{};
    size_t sysexLength = 0;
    bool sysexInProgress = false;
    bool sysexOverflow = false;

    alignas(MIDIEventList) std::array<uint8_t, kOutEventBufferBytes> outEventBuffer{};
};

inline double currentUptimeSeconds() {
    return static_cast<double>(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) * 1e-9;
}

inline void sendLegacyBytes(AUScheduleMIDIEventBlock eventBlock, const uint8_t *bytes, NSInteger length) {
    if (eventBlock && length > 0) {
        eventBlock(AUEventSampleTimeImmediate, 0, length, bytes);
    }
}

void forwardUMPAsLegacyMIDI1(MIDISlotContext &ctx, const MIDIEventList *evtlist) {
    if (!ctx.eventBlock || !evtlist) {
        return;
    }

    const MIDIEventPacket *packet = &evtlist->packet[0];
    for (UInt32 p = 0; p < evtlist->numPackets; ++p) {
        const UInt32 wordCount = packet->wordCount;
        for (UInt32 w = 0; w < wordCount; ++w) {
            const uint32_t word0 = packet->words[w];
            const uint8_t mt = (word0 >> 28) & 0x0Fu;

            switch (mt) {
                case 0x1: { // System Common & System Real Time (32-bit)
                    const uint8_t status = (word0 >> 16) & 0xFFu;
                    const uint8_t d1 = (word0 >> 8) & 0xFFu;
                    const uint8_t d2 = word0 & 0xFFu;
                    uint8_t msg[3] = {status, d1, d2};
                    NSInteger len = 0;
                    if (status == 0xF2) {
                        len = 3;
                    } else if (status == 0xF1 || status == 0xF3) {
                        len = 2;
                    } else if (status == 0xF6 || status >= 0xF8) {
                        len = 1;
                    }
                    sendLegacyBytes(ctx.eventBlock, msg, len);
                    break;
                }
                case 0x2: { // MIDI 1.0 Channel Voice (32-bit)
                    const uint8_t status = (word0 >> 16) & 0xFFu;
                    const uint8_t d1 = (word0 >> 8) & 0xFFu;
                    const uint8_t d2 = word0 & 0xFFu;
                    const uint8_t hi = status & 0xF0u;
                    if (hi < 0x80u || hi == 0xF0u) {
                        break;
                    }
                    uint8_t msg[3] = {status, d1, d2};
                    const NSInteger len = (hi == 0xC0u || hi == 0xD0u) ? 2 : 3;
                    sendLegacyBytes(ctx.eventBlock, msg, len);
                    break;
                }
                case 0x3: { // Data Messages 64-bit / SysEx7 (64-bit = 2 words)
                    if (w + 1 >= wordCount) {
                        break;
                    }
                    const uint32_t word1 = packet->words[w + 1];
                    w += 1;

                    const uint8_t status = (word0 >> 20) & 0x0Fu; // 0=Complete, 1=Start, 2=Continue, 3=End
                    const uint8_t numBytes = std::min<uint8_t>((word0 >> 16) & 0x0Fu, 6);
                    const uint8_t payload[6] = {
                        static_cast<uint8_t>((word0 >> 8) & 0xFFu),
                        static_cast<uint8_t>(word0 & 0xFFu),
                        static_cast<uint8_t>((word1 >> 24) & 0xFFu),
                        static_cast<uint8_t>((word1 >> 16) & 0xFFu),
                        static_cast<uint8_t>((word1 >> 8) & 0xFFu),
                        static_cast<uint8_t>(word1 & 0xFFu)
                    };

                    if (status == 0 || status == 1) {
                        ctx.sysexLength = 0;
                        ctx.sysexInProgress = true;
                        ctx.sysexOverflow = false;
                        ctx.sysexBuffer[ctx.sysexLength++] = 0xF0u;
                    }

                    if (ctx.sysexInProgress && !ctx.sysexOverflow) {
                        if (ctx.sysexLength + numBytes + 1 <= kMaxSysExBytes) {
                            for (uint8_t b = 0; b < numBytes; ++b) {
                                ctx.sysexBuffer[ctx.sysexLength++] = payload[b];
                            }
                        } else {
                            ctx.sysexOverflow = true;
                        }
                    }

                    if (status == 0 || status == 3) {
                        if (ctx.sysexInProgress && !ctx.sysexOverflow && ctx.sysexLength < kMaxSysExBytes) {
                            ctx.sysexBuffer[ctx.sysexLength++] = 0xF7u;
                            sendLegacyBytes(ctx.eventBlock, ctx.sysexBuffer.data(), static_cast<NSInteger>(ctx.sysexLength));
                        }
                        ctx.sysexLength = 0;
                        ctx.sysexInProgress = false;
                        ctx.sysexOverflow = false;
                    }
                    break;
                }
                case 0x4: // MIDI 2.0 Channel Voice (64-bit)
                case 0x8:
                case 0x9:
                case 0xA:
                    if (w + 1 < wordCount) {
                        w += 1;
                    }
                    break;
                case 0x5: // Data Messages 128-bit
                case 0xD:
                case 0xE:
                case 0xF:
                    if (w + 3 < wordCount) {
                        w += 3;
                    }
                    break;
                default: // 0x0 Utility, 0x6, 0x7 (32-bit)
                    break;
            }
        }
        packet = MIDIEventPacketNext(packet);
    }
}

OSStatus dispatchOutputEventList(MIDISlotContext &ctx, const MIDIEventList *evtlist) {
    if (!evtlist || evtlist->numPackets == 0 || ctx.sourceRef == 0) {
        return noErr;
    }

    // MIDIReceivedEventList requires non-zero host timestamps (unlike MIDISendEventList).
    bool needsTimestampFix = false;
    const MIDIEventPacket *scan = &evtlist->packet[0];
    for (UInt32 i = 0; i < evtlist->numPackets; ++i) {
        if (scan->timeStamp == 0) {
            needsTimestampFix = true;
            break;
        }
        scan = MIDIEventPacketNext(scan);
    }

    if (!needsTimestampFix) {
        return MIDIReceivedEventList(ctx.sourceRef, evtlist);
    }

    auto *outList = reinterpret_cast<MIDIEventList *>(ctx.outEventBuffer.data());
    MIDIEventPacket *outPkt = MIDIEventListInit(outList, evtlist->protocol);
    const MIDITimeStamp now = mach_absolute_time();

    const MIDIEventPacket *inPkt = &evtlist->packet[0];
    for (UInt32 i = 0; i < evtlist->numPackets; ++i) {
        MIDITimeStamp ts = (inPkt->timeStamp != 0) ? inPkt->timeStamp : now;
        outPkt = MIDIEventListAdd(outList, kOutEventBufferBytes, outPkt, ts, inPkt->wordCount, inPkt->words);
        if (!outPkt) {
            // Buffer overflow on unusually huge burst: send what we have and start a fresh list.
            MIDIReceivedEventList(ctx.sourceRef, outList);
            outPkt = MIDIEventListInit(outList, evtlist->protocol);
            outPkt = MIDIEventListAdd(outList, kOutEventBufferBytes, outPkt, ts, inPkt->wordCount, inPkt->words);
        }
        inPkt = MIDIEventPacketNext(inPkt);
    }

    return (outList->numPackets > 0) ? MIDIReceivedEventList(ctx.sourceRef, outList) : noErr;
}

} // namespace

@interface MIDISlotEndpoint ()
@property (nonatomic, assign) MIDIEndpointRef endpointRef;
@property (nonatomic, assign) MIDIEndpointRef sourceEndpointRef;
@property (nonatomic, assign) MIDIUniqueID destinationUniqueID;
@property (nonatomic, assign) MIDIUniqueID sourceUniqueID;
@property (nonatomic, copy) NSString *portName;
@property (nonatomic, weak) AUAudioUnit *audioUnit;
- (instancetype)initWithEndpointRef:(MIDIEndpointRef)endpointRef
                  sourceEndpointRef:(MIDIEndpointRef)sourceEndpointRef
                destinationUniqueID:(MIDIUniqueID)destinationUniqueID
                     sourceUniqueID:(MIDIUniqueID)sourceUniqueID
                           portName:(NSString *)portName
                          audioUnit:(AUAudioUnit *)audioUnit
                            context:(std::shared_ptr<MIDISlotContext>)context;
- (void)deactivateAndDispose;
@end

@implementation MIDISlotEndpoint {
    std::shared_ptr<MIDISlotContext> _ctx;
}

- (instancetype)initWithEndpointRef:(MIDIEndpointRef)endpointRef
                  sourceEndpointRef:(MIDIEndpointRef)sourceEndpointRef
                destinationUniqueID:(MIDIUniqueID)destinationUniqueID
                     sourceUniqueID:(MIDIUniqueID)sourceUniqueID
                           portName:(NSString *)portName
                          audioUnit:(AUAudioUnit *)audioUnit
                            context:(std::shared_ptr<MIDISlotContext>)context {
    self = [super init];
    if (self) {
        _endpointRef = endpointRef;
        _sourceEndpointRef = sourceEndpointRef;
        _destinationUniqueID = destinationUniqueID;
        _sourceUniqueID = sourceUniqueID;
        _portName = [portName copy];
        _audioUnit = audioUnit;
        _ctx = std::move(context);
    }
    return self;
}

- (void)dealloc {
    [self deactivateAndDispose];
}

- (BOOL)hasMIDIOutput {
    return _sourceEndpointRef != 0;
}

- (void)refreshMIDIBlocksFromAudioUnit:(AUAudioUnit *)audioUnit {
    if (!_ctx || !audioUnit) {
        return;
    }
    AUMIDIEventListBlock listBlock = audioUnit.scheduleMIDIEventListBlock;
    AUScheduleMIDIEventBlock eventBlock = audioUnit.scheduleMIDIEventBlock;

    os_unfair_lock_lock(&_ctx->lock);
    if (_ctx->active) {
        _ctx->eventListBlock = listBlock;
        _ctx->eventBlock = eventBlock;
        _ctx->useLegacyEventBlock = (listBlock == nil);
    }
    os_unfair_lock_unlock(&_ctx->lock);
}

- (MIDIActivitySnapshot)inputActivitySnapshot {
    if (!_ctx || !_ctx->inActivity) {
        MIDIActivitySnapshot empty{};
        return empty;
    }
    return _ctx->inActivity->snapshotAtTime(currentUptimeSeconds());
}

- (MIDIActivitySnapshot)outputActivitySnapshot {
    if (!_ctx || _sourceEndpointRef == 0 || !_ctx->outActivity) {
        MIDIActivitySnapshot empty{};
        return empty;
    }
    return _ctx->outActivity->snapshotAtTime(currentUptimeSeconds());
}

- (double)activityIntensity {
    return [self inputActivitySnapshot].summary.intensity;
}

- (double)outputActivityIntensity {
    return [self outputActivitySnapshot].summary.intensity;
}

- (void)sendLocalMIDI1Status:(uint8_t)status data1:(uint8_t)data1 data2:(uint8_t)data2 {
    if (!_ctx) {
        return;
    }
    const uint8_t d1 = data1 & 0x7Fu;
    const uint8_t d2 = data2 & 0x7Fu;
    const uint8_t msg[3] = {status, d1, d2};
    const UInt32 umpWord = (0x2u << 28) |
                           (static_cast<UInt32>(status) << 16) |
                           (static_cast<UInt32>(d1) << 8) |
                           static_cast<UInt32>(d2);

    alignas(MIDIEventList) uint8_t listStorage[64] = {};
    MIDIEventList *evtList = reinterpret_cast<MIDIEventList *>(listStorage);
    MIDIEventPacket *pkt = MIDIEventListInit(evtList, kMIDIProtocol_1_0);
    MIDIEventListAdd(evtList, sizeof(listStorage), pkt, 0, 1, &umpWord);

    os_unfair_lock_lock(&_ctx->lock);
    if (_ctx->active) {
        _ctx->inActivity->recordMIDI1Message(status, d1, d2, currentUptimeSeconds(), false);

        if (!_ctx->useLegacyEventBlock && _ctx->eventListBlock != nil) {
            OSStatus sendStatus = _ctx->eventListBlock(AUEventSampleTimeImmediate, 0, evtList);
            if (sendStatus != noErr && _ctx->eventBlock != nil) {
                _ctx->useLegacyEventBlock = true;
                sendLegacyBytes(_ctx->eventBlock, msg, 3);
            }
        } else if (_ctx->eventBlock != nil) {
            sendLegacyBytes(_ctx->eventBlock, msg, 3);
        }
    }
    os_unfair_lock_unlock(&_ctx->lock);
}

- (void)sendNoteOn:(uint8_t)pitch velocity:(uint8_t)velocity channel:(uint8_t)channel {
    uint8_t status = static_cast<uint8_t>(0x90u | (channel & 0x0Fu));
    [self sendLocalMIDI1Status:status data1:pitch data2:velocity];
}

- (void)sendNoteOff:(uint8_t)pitch channel:(uint8_t)channel {
    uint8_t status = static_cast<uint8_t>(0x80u | (channel & 0x0Fu));
    [self sendLocalMIDI1Status:status data1:pitch data2:0];
}

- (void)deactivateAndDispose {
    AUAudioUnit *au = _audioUnit;
    if (au && _sourceEndpointRef != 0) {
        au.MIDIOutputEventListBlock = nil;
    }
    _audioUnit = nil;

    if (_ctx) {
        os_unfair_lock_lock(&_ctx->lock);
        _ctx->active = false;
        _ctx->eventListBlock = nil;
        _ctx->eventBlock = nil;
        _ctx->sourceRef = 0;
        os_unfair_lock_unlock(&_ctx->lock);
    }
    if (_endpointRef != 0) {
        MIDIEndpointDispose(_endpointRef);
        _endpointRef = 0;
    }
    if (_sourceEndpointRef != 0) {
        MIDIEndpointDispose(_sourceEndpointRef);
        _sourceEndpointRef = 0;
    }
}

@end

@implementation MIDIHub {
    MIDIClientRef _client;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        OSStatus status = MIDIClientCreateWithBlock(CFSTR("OminoAuRack"), &_client, ^(const MIDINotification *message) {
            (void)message;
        });
        if (status != noErr) {
            NSLog(@"[MIDIHub] MIDIClientCreateWithBlock failed with OSStatus %d", (int)status);
            _client = 0;
        }
    }
    return self;
}

- (void)dealloc {
    [self shutdown];
}

- (BOOL)isReady {
    return _client != 0;
}

- (nullable MIDISlotEndpoint *)createDestinationNamed:(NSString *)portName
                                            slotIndex:(int)slotIndex
                                         forAudioUnit:(AUAudioUnit *)audioUnit
                                                error:(NSError * _Nullable * _Nullable)error {
    if (_client == 0) {
        if (error) {
            *error = [NSError errorWithDomain:OminoAuRackMIDIErrorDomain
                                         code:-1
                                     userInfo:@{NSLocalizedDescriptionKey: @"CoreMIDI client is not initialized."}];
        }
        return nil;
    }

    auto ctx = std::make_shared<MIDISlotContext>();
    ctx->eventListBlock = audioUnit.scheduleMIDIEventListBlock;
    ctx->eventBlock = audioUnit.scheduleMIDIEventBlock;
    ctx->useLegacyEventBlock = (ctx->eventListBlock == nil);

    // 1. Virtual CoreMIDI destination (MIDI In -> AU).
    MIDIEndpointRef endpointRef = 0;
    OSStatus status = MIDIDestinationCreateWithProtocol(_client,
                                                        (__bridge CFStringRef)portName,
                                                        kMIDIProtocol_1_0,
                                                        &endpointRef,
                                                        ^(const MIDIEventList *evtlist, void *srcConnRefCon) {
        (void)srcConnRefCon;
        if (!evtlist || evtlist->numPackets == 0) {
            return;
        }

        os_unfair_lock_lock(&ctx->lock);
        if (!ctx->active) {
            os_unfair_lock_unlock(&ctx->lock);
            return;
        }

        ctx->inActivity->recordEventList(evtlist, currentUptimeSeconds(), false);

        if (!ctx->useLegacyEventBlock && ctx->eventListBlock != nil) {
            OSStatus sendStatus = ctx->eventListBlock(AUEventSampleTimeImmediate, 0, evtlist);
            if (sendStatus != noErr && ctx->eventBlock != nil) {
                ctx->useLegacyEventBlock = true;
                forwardUMPAsLegacyMIDI1(*ctx, evtlist);
            }
        } else if (ctx->eventBlock != nil) {
            forwardUMPAsLegacyMIDI1(*ctx, evtlist);
        }

        os_unfair_lock_unlock(&ctx->lock);
    });

    if (status != noErr) {
        if (error) {
            *error = [NSError errorWithDomain:OminoAuRackMIDIErrorDomain
                                         code:status
                                     userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"MIDIDestinationCreateWithProtocol failed (OSStatus %d).", (int)status]}];
        }
        return nil;
    }

    SInt32 preferredDestID = (slotIndex > 0) ? (kDestinationUniqueIDBase + slotIndex) : 0;
    MIDIUniqueID destUniqueID = applyPreferredUniqueID(endpointRef, preferredDestID, portName);

    // 2. Virtual CoreMIDI source (AU -> MIDI Out), only when the AU exposes MIDI output(s).
    MIDIEndpointRef sourceRef = 0;
    MIDIUniqueID srcUniqueID = 0;
    if (audioUnit.MIDIOutputNames.count > 0) {
        OSStatus srcStatus = MIDISourceCreateWithProtocol(_client,
                                                          (__bridge CFStringRef)portName,
                                                          kMIDIProtocol_1_0,
                                                          &sourceRef);
        if (srcStatus == noErr && sourceRef != 0) {
            SInt32 preferredSrcID = (slotIndex > 0) ? (kSourceUniqueIDBase + slotIndex) : 0;
            srcUniqueID = applyPreferredUniqueID(sourceRef, preferredSrcID, portName);

            ctx->sourceRef = sourceRef;
            // Per Apple AUAudioUnit.h: set hostMIDIProtocol before MIDIOutputEventListBlock,
            // and both before allocateRenderResourcesAndReturnError:.
            audioUnit.hostMIDIProtocol = kMIDIProtocol_1_0;
            audioUnit.MIDIOutputEventListBlock = ^OSStatus(AUEventSampleTime eventSampleTime,
                                                           uint8_t cable,
                                                           const MIDIEventList *eventList) {
                (void)eventSampleTime;
                (void)cable;
                if (!eventList || eventList->numPackets == 0) {
                    return noErr;
                }
                if (!os_unfair_lock_trylock(&ctx->lock)) {
                    return noErr;
                }
                OSStatus outStatus = noErr;
                if (ctx->active && ctx->sourceRef != 0) {
                    ctx->outActivity->recordEventList(eventList, currentUptimeSeconds(), true);
                    outStatus = dispatchOutputEventList(*ctx, eventList);
                }
                os_unfair_lock_unlock(&ctx->lock);
                return outStatus;
            };
        } else {
            NSLog(@"[MIDIHub] MIDISourceCreateWithProtocol failed for %@ (OSStatus %d)", portName, (int)srcStatus);
            sourceRef = 0;
        }
    }

    return [[MIDISlotEndpoint alloc] initWithEndpointRef:endpointRef
                                       sourceEndpointRef:sourceRef
                                     destinationUniqueID:destUniqueID
                                          sourceUniqueID:srcUniqueID
                                                portName:portName
                                               audioUnit:audioUnit
                                                 context:ctx];
}

- (BOOL)renameDestination:(MIDISlotEndpoint *)endpoint toName:(NSString *)newName {
    if (!endpoint || endpoint.endpointRef == 0 || newName.length == 0) {
        return NO;
    }
    OSStatus status = MIDIObjectSetStringProperty(endpoint.endpointRef,
                                                  kMIDIPropertyName,
                                                  (__bridge CFStringRef)newName);
    if (endpoint.sourceEndpointRef != 0) {
        MIDIObjectSetStringProperty(endpoint.sourceEndpointRef,
                                    kMIDIPropertyName,
                                    (__bridge CFStringRef)newName);
    }
    if (status == noErr) {
        endpoint.portName = newName;
        return YES;
    }
    return NO;
}

- (void)disposeDestination:(MIDISlotEndpoint *)endpoint {
    [endpoint deactivateAndDispose];
}

- (void)shutdown {
    if (_client != 0) {
        MIDIClientDispose(_client);
        _client = 0;
    }
}

@end
