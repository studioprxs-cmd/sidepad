#import <Cocoa/Cocoa.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <VideoToolbox/VideoToolbox.h>
#import <Security/Security.h>
#import <ApplicationServices/ApplicationServices.h>
#import "VirtualDisplay.h"
#import "PenInput.h"
#import "TouchInput.h"
#import "AudioPCM.h"
#import "MacAudioOutput.h"
#import "DisplayLayout.h"
#import "ForegroundSession.h"
#import "Updater.h"
#import "Dashboard.h"
#import "ReceiverInfo.h"
#import "StreamTuning.h"
#import "VideoTransport.h"
#import "ControlPacket.h"
#import "CursorImage.h"
#import <os/log.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <unistd.h>
#include <stdatomic.h>
#include <time.h>

static const uint16_t PDPort = 28765;
static uint64_t PDClockNS(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return (uint64_t)t.tv_sec*1000000000ull+t.tv_nsec; }
static void PDLog(NSString *message) { NSLog(@"PadDisplay: %@", message); }

@interface PDPeer : NSObject
@property int fd;
@property BOOL configured;
@property(strong) NSDictionary *receiverInfo,*feedback;
@property uint64_t feedbackAt;
@property NSUInteger feedbackCount;
@property(strong) NSData *cursorImagePayload;
@property BOOL hasCursorPosition, cursorVisible;
@property float cursorX, cursorY;
@property uint64_t cursorSentAt;
@property(strong) NSLock *lock;
- (BOOL)packet:(uint8_t)type data:(NSData *)data;
- (void)close;
- (BOOL)isConnected;
@end
@implementation PDPeer
- (instancetype)init { if ((self = [super init])) { _fd = -1; _lock = [NSLock new]; } return self; }
- (BOOL)packet:(uint8_t)type data:(NSData *)data {
    [_lock lock];
    BOOL ok = PDWritePacket(_fd, type, data);
    if (!ok && _fd >= 0) { shutdown(_fd, SHUT_RDWR); close(_fd); _fd = -1; }
    [_lock unlock]; return ok;
}
- (void)close { [_lock lock]; if (_fd >= 0) { shutdown(_fd, SHUT_RDWR); close(_fd); _fd = -1; } [_lock unlock]; }
- (BOOL)isConnected {
    [_lock lock]; BOOL connected = _fd >= 0;
    if (connected) {
        uint8_t byte; ssize_t result = recv(_fd, &byte, 1, MSG_PEEK | MSG_DONTWAIT);
        if (result == 0 || (result < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR)) connected = NO;
    }
    [_lock unlock]; return connected;
}
- (void)dealloc { if (_fd >= 0) close(_fd); }
@end

@class PDApp;
@interface PDCapture : NSObject <SCStreamOutput, SCStreamDelegate> {
@public VTCompressionSessionRef encoder;
    PDFrameWindow *frames;
    atomic_bool running;
    uint64_t frameNumber;
}
@property(strong) SCStream *stream;
@property(strong) SCStreamConfiguration *configuration;
@property(strong) dispatch_queue_t queue;
@property(strong) dispatch_queue_t audioQueue;
@property(weak) PDApp *app;
@property int width, height, fps;
@property(atomic) int bitrate;
@property(atomic) double sendMs;
@property uint64_t encodedFrames, encodedBytes;
@property uint64_t audioFrames;
- (BOOL)prepareEncoder;
- (void)submitScreen:(id)buffer;
- (void)stop;
- (void)encoded:(CMSampleBufferRef)sample status:(OSStatus)status;
- (void)sendAudio:(CMSampleBufferRef)sample;
- (void)adjustBitrate:(int)bitrate;
@end

@interface PDApp : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property(strong) NSWindow *window;
@property(strong) NSTextField *status, *detail;
@property(strong) NSTextField *connectionTitle, *connectionBadge, *settingsHint;
@property(strong) PDConnectionArtwork *connectionArtwork;
@property(strong) NSButton *permissionRepairButton;
@property(strong) NSTextField *penStatus;
@property BOOL penDown,penRight,penProximity;
@property CGPoint penPoint;
@property uint64_t penEvents,penEventNumber,lastPenDown;
@property NSInteger penClickCount;
@property BOOL touchDown;
@property CGPoint touchPoint,touchLastDownPoint;
@property uint64_t touchEvents,touchEventNumber,lastTouchDown;
@property NSInteger touchClickCount;
@property double touchScrollX,touchScrollY;
@property(strong) NSPopUpButton *mode, *resolution, *rate;
@property(strong) NSTextField *resolutionHint;
@property(copy) NSString *resolutionKey;
@property(strong) NSDictionary *knownReceiver;
@property BOOL knownReceiverMirrored;
@property(strong) NSButton *startButton, *stopButton;
@property(strong) NSButton *updateButton;
@property(strong) PDUpdater *updater;
@property(strong) NSMutableArray<NSMenuItem *> *updateMenuItems;
@property(strong) NSTimer *updateTimer;
@property(strong) NSPopUpButton *audioDestination;
@property(strong) NSArray<NSMenuItem *> *audioMenuItems;
@property(strong) PDMacAudioOutput *macAudioOutput;
@property(strong) PDDisplayLayout *displayLayout;
@property(strong) PDForegroundSession *foregroundSession;
@property(copy) NSString *layoutDevice;
@property BOOL layoutReady;
@property(atomic) BOOL audioEnabled;
@property(strong) NSStatusItem *statusItem;
@property(strong) PDCapture *capture;
@property(strong) PDStreamTuning *streamTuning;
@property int cursorHz;
@property(strong) CGVirtualDisplay *virtualDisplay;
@property(atomic, strong) PDPeer *peer;
@property(atomic, strong) PDPeer *cursorPeer;
@property(atomic, strong) PDPeer *audioPeer;
@property(strong) dispatch_source_t cursorTimer;
@property(strong) NSTimer *cursorImageTimer;
@property(atomic, strong) NSData *cursorImagePayload;
@property(strong) PDCursorImageEncoder *cursorImageEncoder;
@property(atomic) double cursorRTT;
@property(atomic) BOOL inputTrusted;
@property(copy) NSString *token, *serial, *adbPath;
@property int listener, cursorListener, audioListener;
@property BOOL starting, active, quitting, reconnecting, preparingCapture, screenCaptureDenied;
@property int reconnectTicks;
@property NSUInteger generation;
@property CGDirectDisplayID targetDisplay;
@property CGDirectDisplayID anchorDisplay;
@property(strong) NSTimer *timer;
- (void)updateStatus:(NSString *)text;
- (void)start:(id)sender;
- (void)stop:(id)sender;
- (void)stopCapture;
- (void)pauseForPeer:(PDPeer *)peer;
@end

static void PDEncoded(void *refcon, void *source, OSStatus status, VTEncodeInfoFlags flags, CMSampleBufferRef sample) {
    PDCapture *capture = (__bridge PDCapture *)refcon;
    @autoreleasepool { [capture encoded:sample status:status]; }
    // VideoToolbox may invoke this on another thread or synchronously.
    dispatch_async(capture.queue, ^{
        if (atomic_load(&capture->running)) [capture submitScreen:[capture->frames complete]];
    });
}
@implementation PDCapture
- (instancetype)init { if ((self = [super init])) { frames = [PDFrameWindow new]; atomic_init(&running, false); _queue = dispatch_queue_create("studio.prxs.paddisplay.capture", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_USER_INITIATED,0)); _audioQueue=dispatch_queue_create("studio.prxs.paddisplay.audio",dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_USER_INTERACTIVE,0)); } return self; }
- (BOOL)prepareEncoder {
    NSDictionary *spec = @{(__bridge NSString *)kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder:@YES,
        (__bridge NSString *)kVTVideoEncoderSpecification_EnableLowLatencyRateControl:@YES};
    OSStatus result = VTCompressionSessionCreate(NULL, _width, _height, kCMVideoCodecType_H264,
        (__bridge CFDictionaryRef)spec, NULL, NULL, PDEncoded, (__bridge void *)self, &encoder);
    if (result != noErr || !encoder) { PDLog([NSString stringWithFormat:@"Encoder creation failed: %d", (int)result]); return NO; }
    VTSessionSetProperty(encoder, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue);
    VTSessionSetProperty(encoder, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse);
    VTSessionSetProperty(encoder, kVTCompressionPropertyKey_MaxFrameDelayCount, (__bridge CFNumberRef)@1);
    VTSessionSetProperty(encoder, kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, kCFBooleanTrue);
    VTSessionSetProperty(encoder, kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel);
    int bitrate = PDInitialBitrate(_width,_height,_fps);self.bitrate=bitrate;
    VTSessionSetProperty(encoder, kVTCompressionPropertyKey_AverageBitRate, (__bridge CFNumberRef)@(bitrate));
    VTSessionSetProperty(encoder, kVTCompressionPropertyKey_ExpectedFrameRate, (__bridge CFNumberRef)@(_fps));
    VTSessionSetProperty(encoder, kVTCompressionPropertyKey_MaxKeyFrameInterval, (__bridge CFNumberRef)@(_fps));
    VTSessionSetProperty(encoder, kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, (__bridge CFNumberRef)@1);
    result = VTCompressionSessionPrepareToEncodeFrames(encoder);
    atomic_store(&running, result == noErr);
    return result == noErr;
}
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
    if(type==SCStreamOutputTypeAudio){[self sendAudio:sample];return;}
    if (type != SCStreamOutputTypeScreen || !atomic_load(&running) || !_app.peer || !CMSampleBufferIsValid(sample)) return;
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, false);
    if (attachments && CFArrayGetCount(attachments)) {
        NSDictionary *info = (__bridge NSDictionary *)CFArrayGetValueAtIndex(attachments, 0);
        NSNumber *status = info[SCStreamFrameInfoStatus];
        if (status && status.integerValue != SCFrameStatusComplete) return;
    }
    if (!CMSampleBufferGetImageBuffer(sample)) return;
    [self submitScreen:[frames offer:(__bridge id)sample]];
}
- (void)submitScreen:(id)buffer {
    while (buffer && atomic_load(&running) && encoder) {
        CMSampleBufferRef sample = (__bridge CMSampleBufferRef)buffer;
        BOOL keyframe = !_app.peer.configured || frameNumber % _fps == 0;
        NSDictionary *options = keyframe ? @{(__bridge NSString *)kVTEncodeFrameOptionKey_ForceKeyFrame:@YES} : nil;
        ++frameNumber;
        OSStatus result = VTCompressionSessionEncodeFrame(encoder, CMSampleBufferGetImageBuffer(sample),
            CMSampleBufferGetPresentationTimeStamp(sample), CMTimeMake(1, _fps),
            (__bridge CFDictionaryRef)options, NULL, NULL);
        if (result == noErr) return;
        PDLog([NSString stringWithFormat:@"Encode failed: %d", (int)result]);
        buffer = [frames complete];
    }
}
- (void)encoded:(CMSampleBufferRef)sample status:(OSStatus)status {
    if (status || !sample || !atomic_load(&running)) return;
    PDPeer *peer = _app.peer; if (!peer) return;
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, false);
    BOOL key = YES;
    if (attachments && CFArrayGetCount(attachments)) {
        NSDictionary *a = (__bridge NSDictionary *)CFArrayGetValueAtIndex(attachments, 0);
        key = ![a[(__bridge NSString *)kCMSampleAttachmentKey_NotSync] boolValue];
    }
    CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sample);
    if (!block) return;
    size_t size = CMBlockBufferGetDataLength(block);
    if (!size || size > 8*1024*1024) return;
    NSMutableData *output = [NSMutableData dataWithCapacity:size + (key ? 256 : 0)];
    const uint8_t prefix[] = {0, 0, 0, 1};
    CMFormatDescriptionRef format = CMSampleBufferGetFormatDescription(sample);
    int headerLength = 4;
    if (key) {
        const uint8_t *sps, *pps; size_t sl = 0, pl = 0, count = 0;
        if (CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, 0, &sps, &sl, &count, &headerLength) != noErr ||
            CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, 1, &pps, &pl, NULL, NULL) != noErr) return;
        NSMutableData *spsData = [NSMutableData dataWithBytes:prefix length:4]; [spsData appendBytes:sps length:sl];
        NSMutableData *ppsData = [NSMutableData dataWithBytes:prefix length:4]; [ppsData appendBytes:pps length:pl];
        if (!peer.configured) {
            NSDictionary *config = @{@"width":@(_width), @"height":@(_height), @"fps":@(_fps),
                @"sps":[spsData base64EncodedStringWithOptions:0], @"pps":[ppsData base64EncodedStringWithOptions:0]};
            NSData *json = [NSJSONSerialization dataWithJSONObject:config options:0 error:nil];
            if (![peer packet:1 data:json]) { dispatch_async(dispatch_get_main_queue(), ^{ [self.app pauseForPeer:peer]; }); return; }
            peer.configured = YES;
        }
        [output appendData:spsData]; [output appendData:ppsData];
    }
    if (!peer.configured) return;
    char *bytes = NULL;
    size_t contiguous = 0;
    if (CMBlockBufferGetDataPointer(block, 0, &contiguous, NULL, &bytes) == noErr && contiguous == size) {
        if (!PDAppendNALs(output, (const uint8_t *)bytes, size, headerLength)) return;
    } else {
        NSMutableData *copy = [NSMutableData dataWithLength:size];
        if (CMBlockBufferCopyDataBytes(block, 0, size, copy.mutableBytes) != noErr ||
            !PDAppendNALs(output, copy.bytes, size, headerLength)) return;
    }
    uint64_t sendStart=PDClockNS();
    if ([peer packet:2 data:output]) { _encodedFrames++; _encodedBytes += output.length;
        double elapsed=(PDClockNS()-sendStart)/1000000.0;self.sendMs=self.sendMs*.8+elapsed*.2;
    }
    else { dispatch_async(dispatch_get_main_queue(), ^{ [self.app pauseForPeer:peer]; }); }
}
- (void)adjustBitrate:(int)bitrate {
    dispatch_async(_queue,^{
        if(!atomic_load(&self->running) || !self->encoder || self.bitrate==bitrate)return;
        if(VTSessionSetProperty(self->encoder,kVTCompressionPropertyKey_AverageBitRate,(__bridge CFNumberRef)@(bitrate))==noErr)
            self.bitrate=bitrate;
    });
}
- (void)sendAudio:(CMSampleBufferRef)sample {
    PDPeer *peer=_app.audioPeer;
    if(!atomic_load(&running) || !_app.audioEnabled || !peer || !CMSampleBufferIsValid(sample))return;
    CMTime stamp=CMSampleBufferGetPresentationTimeStamp(sample);
    double age=CMTimeGetSeconds(CMTimeSubtract(CMClockGetTime(CMClockGetHostTimeClock()),stamp));
    if(isfinite(age) && age>.1)return;
    const AudioStreamBasicDescription *format=CMAudioFormatDescriptionGetStreamBasicDescription(CMSampleBufferGetFormatDescription(sample));
    struct {UInt32 count;AudioBuffer buffers[2];} storage={0};
    CMBlockBufferRef block=NULL;
    OSStatus status=CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sample,NULL,(AudioBufferList *)&storage,sizeof(storage),NULL,NULL,kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment,&block);
    if(status!=noErr){if(block)CFRelease(block);return;}
    NSData *pcm=PDAudioPCM16(format,(AudioBufferList *)&storage,CMSampleBufferGetNumSamples(sample));
    if(block)CFRelease(block);
    if(!pcm)return;
    if([peer packet:9 data:pcm]){
        if(!_audioFrames)PDLog(@"Audio streaming: 48000 Hz stereo PCM16 over dedicated USB channel");
        _audioFrames+=pcm.length/4;
    }else if(_app.audioPeer==peer)_app.audioPeer=nil;
}
- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.app.capture != self) return;
        self.app.screenCaptureDenied=[error.domain isEqualToString:SCStreamErrorDomain] && error.code==SCStreamErrorUserDeclined;
        [self.app stop:nil]; [self.app updateStatus:[@"화면 전송 중단: " stringByAppendingString:error.localizedDescription]];
    });
}
- (void)stop {
    atomic_store(&running, false);
    SCStream *oldStream = _stream; _stream = nil;
    [oldStream stopCaptureWithCompletionHandler:^(NSError *error) { }];
    dispatch_sync(_queue, ^{
        [self->frames clear];
        if (self->encoder) { VTCompressionSessionCompleteFrames(self->encoder, kCMTimeInvalid); VTCompressionSessionInvalidate(self->encoder); CFRelease(self->encoder); self->encoder = NULL; }
    });
    dispatch_sync(_audioQueue,^{});
}
- (void)dealloc { if (encoder) { VTCompressionSessionInvalidate(encoder); CFRelease(encoder); } }
@end

@implementation PDApp
- (NSStackView *)field:(NSString *)title control:(NSPopUpButton *)control {
    NSTextField *label=PDText(title,12,NSFontWeightMedium); label.textColor=NSColor.secondaryLabelColor;
    control.translatesAutoresizingMaskIntoConstraints=NO; control.font=[NSFont systemFontOfSize:13];
    NSStackView *field=PDStack(@[label,control],NSUserInterfaceLayoutOrientationVertical,6);
    [control.leadingAnchor constraintEqualToAnchor:field.leadingAnchor].active=YES;
    [control.trailingAnchor constraintEqualToAnchor:field.trailingAnchor].active=YES;
    [control.heightAnchor constraintEqualToConstant:30].active=YES;
    return field;
}
- (void)buildDashboardWithAudioChoice:(NSInteger)audioChoice {
    _window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,800,730)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskMiniaturizable|NSWindowStyleMaskResizable
        backing:NSBackingStoreBuffered defer:NO];
    _window.title=@"SidePad"; _window.delegate=self;
    _window.titlebarAppearsTransparent=YES; _window.titleVisibility=NSWindowTitleHidden;
    _window.backgroundColor=NSColor.windowBackgroundColor;
    _window.minSize=NSMakeSize(760,730); _window.maxSize=NSMakeSize(1100,950);
    [_window center];

    NSImageView *icon=[NSImageView imageViewWithImage:NSApp.applicationIconImage];
    icon.translatesAutoresizingMaskIntoConstraints=NO; icon.imageScaling=NSImageScaleProportionallyUpOrDown;
    [icon.widthAnchor constraintEqualToConstant:48].active=YES; [icon.heightAnchor constraintEqualToConstant:48].active=YES;
    NSString *version=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    NSTextField *versionLabel=PDText(version,11,NSFontWeightMedium); versionLabel.textColor=NSColor.secondaryLabelColor;
    NSStackView *brand=PDStack(@[PDText(@"SidePad",25,NSFontWeightSemibold),versionLabel],NSUserInterfaceLayoutOrientationHorizontal,9);
    NSTextField *subtitle=PDText(@"USB-C 확장 모니터 · Wi-Fi 화면 미러링",12,NSFontWeightRegular); subtitle.textColor=NSColor.secondaryLabelColor;
    NSStackView *titles=PDStack(@[brand,subtitle],NSUserInterfaceLayoutOrientationVertical,3);
    _updateButton=PDAction(@"업데이트 확인",@"arrow.triangle.2.circlepath",self,@selector(checkUpdates:));
    NSButton *airplay=PDAction(@"Wi-Fi 미러링",@"airplayvideo",self,@selector(airPlayGuide:));
    airplay.toolTip=@"패드의 AirPlay 연결 방법과 Mac 디스플레이 설정을 엽니다.";
    NSStackView *header=PDStack(@[icon,titles,PDSpacer(),airplay,_updateButton],NSUserInterfaceLayoutOrientationHorizontal,12);

    PDCard *connection=[PDCard new]; connection.translatesAutoresizingMaskIntoConstraints=NO; connection.tinted=YES;
    _connectionArtwork=[PDConnectionArtwork new]; _connectionArtwork.translatesAutoresizingMaskIntoConstraints=NO;
    [_connectionArtwork.widthAnchor constraintEqualToConstant:218].active=YES;
    [_connectionArtwork.heightAnchor constraintEqualToConstant:164].active=YES;
    _connectionBadge=PDText(@"USB-C · 연결 준비",11,NSFontWeightSemibold); _connectionBadge.textColor=NSColor.controlAccentColor;
    _connectionTitle=PDText(@"패드를 연결하세요",24,NSFontWeightSemibold);
    _status=PDText(@"패드를 USB-C로 연결하고 연결 시작을 눌러 주세요.",12,NSFontWeightRegular);
    _status.textColor=NSColor.secondaryLabelColor;
    [_status.heightAnchor constraintEqualToConstant:46].active=YES;
    _detail=PDText(@"마지막 해상도와 모니터 배열을 기억합니다.",11,NSFontWeightRegular); _detail.textColor=NSColor.secondaryLabelColor;
    [_detail.heightAnchor constraintEqualToConstant:29].active=YES;
    _startButton=PDAction(@"연결 시작",@"play.fill",self,@selector(start:));
    _startButton.bezelColor=NSColor.controlAccentColor; _startButton.keyEquivalent=@"\r";
    [_startButton.widthAnchor constraintEqualToConstant:130].active=YES;
    _stopButton=PDAction(@"중지",@"stop.fill",self,@selector(stop:)); _stopButton.enabled=NO;
    NSButton *arrange=PDAction(@"배치 조정",@"rectangle.3.group",self,@selector(displays:));
    arrange.toolTip=@"시스템 설정에서 모니터 배열을 조정합니다. 배치는 다음 연결에 복원됩니다.";
    NSStackView *actions=PDStack(@[_startButton,_stopButton,PDSpacer(),arrange],NSUserInterfaceLayoutOrientationHorizontal,8);
    NSStackView *connectionText=PDStack(@[_connectionBadge,_connectionTitle,_status,_detail,actions],NSUserInterfaceLayoutOrientationVertical,6);
    for (NSView *view in @[_status,_detail,actions]) [view.widthAnchor constraintEqualToAnchor:connectionText.widthAnchor].active=YES;
    NSStackView *connectionRow=PDStack(@[_connectionArtwork,connectionText],NSUserInterfaceLayoutOrientationHorizontal,22);
    PDPin(connection,connectionRow,18);

    _mode=[[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [_mode addItemsWithTitles:@[@"확장 모니터 · 서로 다른 화면",@"화면 복제 · Mac의 주 화면"]];
    _resolution=[[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    id resolutionChoice=[NSUserDefaults.standardUserDefaults objectForKey:@"SidePadResolutionChoiceV2"];
    NSInteger selectedResolution=[resolutionChoice isKindOfClass:NSNumber.class] ? [resolutionChoice integerValue] : 0;
    if(!resolutionChoice) {
        id previous=[NSUserDefaults.standardUserDefaults objectForKey:@"PadDisplayResolution"];
        if([previous isKindOfClass:NSNumber.class])selectedResolution=[previous integerValue]==0 ? 2 : ([previous integerValue]==1 ? 3 : 0);
    }
    id savedKey=[NSUserDefaults.standardUserDefaults objectForKey:@"SidePadResolutionKey"];
    _resolutionKey=[savedKey isKindOfClass:NSString.class] ? savedKey : @[@"auto",@"native",@"balanced",@"light"][selectedResolution>=0 && selectedResolution<4 ? selectedResolution : 0];
    NSDictionary *cached=[NSUserDefaults.standardUserDefaults dictionaryForKey:@"SidePadLastReceiverProfile"];
    _knownReceiver=PDReceiverInfo(cached); _knownReceiverMirrored=[cached[@"mirrored"] boolValue];
    _resolution.target=self; _resolution.action=@selector(changeResolution:);
    _rate=[[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO]; [_rate addItemsWithTitles:@[@"60 fps · 부드럽게",@"30 fps · 가볍게"]];
    NSDictionary *options=@{@"PadDisplayMode":_mode,@"PadDisplayRate":_rate};
    for (NSString *key in options) {
        NSPopUpButton *button=options[key]; id saved=[NSUserDefaults.standardUserDefaults objectForKey:key];
        if ([saved isKindOfClass:NSNumber.class] && [saved integerValue]>=0 && [saved integerValue]<button.numberOfItems) [button selectItemAtIndex:[saved integerValue]];
        button.target=self; button.action=@selector(rememberOptions:);
    }
    _audioDestination=[[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    [_audioDestination addItemsWithTitles:@[@"Mac + 패드 · 둘 다",@"패드만",@"Mac만"]]; [_audioDestination selectItemAtIndex:audioChoice];
    _audioDestination.target=self; _audioDestination.action=@selector(toggleAudio:);
    NSStackView *firstRow=PDStack(@[[self field:@"화면 모드" control:_mode],[self field:@"해상도" control:_resolution]],NSUserInterfaceLayoutOrientationHorizontal,20);
    NSStackView *secondRow=PDStack(@[[self field:@"영상 프레임" control:_rate],[self field:@"소리 출력" control:_audioDestination]],NSUserInterfaceLayoutOrientationHorizontal,20);
    firstRow.distribution=NSStackViewDistributionFillEqually; secondRow.distribution=NSStackViewDistributionFillEqually;
    _resolutionHint=PDText(@"",11,NSFontWeightRegular); _resolutionHint.textColor=NSColor.secondaryLabelColor;
    [_resolutionHint.heightAnchor constraintEqualToConstant:34].active=YES;
    [self rebuildResolutionMenu];
    _settingsHint=PDText(@"원하는 화면 환경으로 설정하세요.",11,NSFontWeightRegular); _settingsHint.textColor=NSColor.secondaryLabelColor;
    NSStackView *settingsHeader=PDStack(@[PDText(@"화면과 소리",14,NSFontWeightSemibold),PDSpacer(),_settingsHint],NSUserInterfaceLayoutOrientationHorizontal,12);
    NSStackView *settings=PDStack(@[settingsHeader,firstRow,_resolutionHint,secondRow],NSUserInterfaceLayoutOrientationVertical,12);
    for (NSView *row in settings.arrangedSubviews) [row.widthAnchor constraintEqualToAnchor:settings.widthAnchor].active=YES;
    PDCard *settingsCard=[PDCard new]; settingsCard.translatesAutoresizingMaskIntoConstraints=NO; PDPin(settingsCard,settings,18);

    _penStatus=PDText(@"펜·터치 권한을 확인하세요.",11,NSFontWeightRegular); _penStatus.textColor=NSColor.secondaryLabelColor;
    NSStackView *permissionText=PDStack(@[PDText(@"권한",14,NSFontWeightSemibold),_penStatus],NSUserInterfaceLayoutOrientationVertical,5);
    NSButton *screen=PDAction(@"화면 권한",@"record.circle",self,@selector(permission:));
    NSButton *input=PDAction(@"펜·터치 권한",@"hand.point.up.left",self,@selector(inputPermission:));
    _permissionRepairButton=PDAction(@"승인 복구",@"arrow.clockwise",self,@selector(repairScreenPermission:)); _permissionRepairButton.hidden=YES;
    NSStackView *permissions=PDStack(@[permissionText,PDSpacer(),screen,input,_permissionRepairButton],NSUserInterfaceLayoutOrientationHorizontal,10);
    PDCard *permissionCard=[PDCard new]; permissionCard.translatesAutoresizingMaskIntoConstraints=NO; PDPin(permissionCard,permissions,16);
    NSButton *support=PDAction(@"버그 신고 · 문의",@"envelope",self,@selector(support:)); support.bordered=NO;
    support.toolTip=@"studio.prxs@gmail.com";
    NSButton *guide=PDAction(@"설치·사용 안내",@"questionmark.circle",self,@selector(setupGuide:)); guide.bordered=NO;
    NSStackView *footer=PDStack(@[support,PDSpacer(),guide],NSUserInterfaceLayoutOrientationHorizontal,12);
    NSStackView *root=PDStack(@[header,connection,settingsCard,permissionCard,footer],NSUserInterfaceLayoutOrientationVertical,14);
    for (NSView *view in root.arrangedSubviews) [view.widthAnchor constraintEqualToAnchor:root.widthAnchor].active=YES;
    PDPin(_window.contentView,root,20);
}
- (BOOL)receiverIsDisplaying {
    return _active && PDReceiverDisplaying(_peer.feedback,_peer.feedbackAt,PDClockNS());
}
- (void)updateDashboard {
    BOOL connected=[self receiverIsDisplaying],waiting=_starting || _active;
    NSInteger state=_screenCaptureDenied ? 3 : (connected ? 2 : (waiting ? 1 : 0));
    _connectionArtwork.connectionState=state;
    _connectionTitle.stringValue=state==3 ? @"화면 권한을 확인하세요" : (connected ? @"패드와 연결됨" : (waiting ? @"패드 화면을 확인하는 중" : (_foregroundSession.paired ? @"패드 연결 대기 중" : @"패드를 연결하세요")));
    _connectionBadge.stringValue=state==3 ? @"화면 기록 승인 필요" : (connected ? @"USB-C · 화면 표시 확인됨" : (waiting ? @"USB-C · 연결 중" : @"USB-C · 연결 대기"));
    _connectionBadge.textColor=state==3 ? NSColor.systemOrangeColor : (connected ? NSColor.systemGreenColor : NSColor.controlAccentColor);
    _permissionRepairButton.hidden=!_screenCaptureDenied;
    _resolution.enabled=!_starting;
    _settingsHint.stringValue=_active ? @"해상도 선택 시 잠시 재연결해 적용합니다." : (waiting ? @"패드에 맞는 화면 설정을 확인합니다." : @"원하는 화면 환경으로 설정하세요.");
}
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    _listener = -1; _cursorListener = -1; _audioListener=-1;
    _macAudioOutput=[PDMacAudioOutput new];
    _displayLayout=[[PDDisplayLayout alloc] initWithDefaults:NSUserDefaults.standardUserDefaults];
    _foregroundSession=[PDForegroundSession new];
    NSInteger audioChoice=[NSUserDefaults.standardUserDefaults integerForKey:@"PadAudioDestination"];
    if(audioChoice<0 || audioChoice>2)audioChoice=0;
    self.audioEnabled=audioChoice!=2;
    NSString *iconPath=[[NSBundle mainBundle] pathForResource:@"PadDisplayRounded" ofType:@"icns"];
    if(iconPath)NSApp.applicationIconImage=[[NSImage alloc] initWithContentsOfFile:iconPath];
    _token = [[NSUUID UUID].UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""];
    for (NSString *path in @[@"/opt/homebrew/bin/adb", @"/usr/local/bin/adb", [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Android/sdk/platform-tools/adb"]]) {
        if ([[NSFileManager defaultManager] isExecutableFileAtPath:path]) { _adbPath = path; break; }
    }
    [self buildDashboardWithAudioChoice:audioChoice];
    _updater=[PDUpdater new];
    _updateMenuItems=[NSMutableArray new];
    __weak PDApp *weakSelf=self;
    _updater.stateChanged=^(NSString *title) {
        PDApp *app=weakSelf;if(!app)return;
        app.updateButton.title=title; app.updateButton.enabled=!app.updater.busy;
        BOOL available=app.updater.availableVersion!=nil;
        app.updateButton.image=[NSImage imageWithSystemSymbolName:available ? @"arrow.down.circle.fill" : @"arrow.triangle.2.circlepath" accessibilityDescription:nil];
        app.updateButton.contentTintColor=available ? NSColor.controlAccentColor : nil;
        app.updateButton.toolTip=available ? @"새 버전이 준비되었습니다. 눌러 확인하고 설치하세요." : @"실행 시와 6시간마다 새 버전을 확인합니다. 확인 실패 시 15분 뒤 다시 시도합니다.";
        for(NSMenuItem *item in app.updateMenuItems)item.title=[title stringByAppendingString:@"…"];
    };
    NSMenu *main = [NSMenu new], *application = [NSMenu new]; NSMenuItem *root = [NSMenuItem new]; root.submenu = application; [main addItem:root];
    [self addSetupItemsToMenu:application];
    [application addItem:[NSMenuItem separatorItem]];
    [application addItemWithTitle:@"SidePad 종료" action:@selector(terminate:) keyEquivalent:@"q"]; NSApp.mainMenu = main;
    _statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength]; _statusItem.button.title = @"▣ SidePad";
    NSMenu *menu = [NSMenu new]; NSMenuItem *show = [menu addItemWithTitle:@"SidePad 열기" action:@selector(show:) keyEquivalent:@""]; show.target = self;
    NSMenuItem *stop = [menu addItemWithTitle:@"화면 전송 중지" action:@selector(stop:) keyEquivalent:@""]; stop.target = self;
    NSMenuItem *audioItem=[menu addItemWithTitle:@"소리 출력" action:nil keyEquivalent:@""];NSMenu *audioMenu=[NSMenu new];audioItem.submenu=audioMenu;
    NSMutableArray *audioItems=[NSMutableArray new];
    for(NSInteger i=0;i<3;i++){NSMenuItem *item=[audioMenu addItemWithTitle:@[@"Mac + 패드 · 둘 다",@"패드만",@"Mac만"][i] action:@selector(chooseAudio:) keyEquivalent:@""];item.target=self;item.tag=i;item.state=i==audioChoice?NSControlStateValueOn:NSControlStateValueOff;[audioItems addObject:item];}
    _audioMenuItems=audioItems;
    [menu addItem:[NSMenuItem separatorItem]];
    [self addSetupItemsToMenu:menu];
    [menu addItem:[NSMenuItem separatorItem]]; [menu addItemWithTitle:@"종료" action:@selector(terminate:) keyEquivalent:@"q"]; _statusItem.menu = menu;
    [_window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
    [self listen];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1 target:self selector:@selector(tick:) userInfo:nil repeats:YES];
    _updateTimer=[NSTimer scheduledTimerWithTimeInterval:15*60 repeats:YES block:^(NSTimer *timer){[weakSelf.updater checkInBackground];}];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC),dispatch_get_main_queue(),^{[weakSelf.updater checkInBackground];});
    if (![[NSProcessInfo processInfo].arguments containsObject:@"--no-auto"]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ if (!self.generation) [self startUSBQuietly:YES]; });
}
- (void)applicationDidBecomeActive:(NSNotification *)notification { [_updater checkInBackground]; }
- (void)show:(id)sender { [_window makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES]; }
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)visible { [self show:nil];return NO; }
- (BOOL)windowShouldClose:(NSWindow *)sender { [sender orderOut:nil]; return NO; }
- (void)updateStatus:(NSString *)text {
    if (![NSThread isMainThread]) { dispatch_async(dispatch_get_main_queue(), ^{ [self updateStatus:text]; }); return; }
    _status.stringValue = text; [self updateDashboard]; PDLog(text);
}
- (void)addSetupItemsToMenu:(NSMenu *)menu {
    NSMenuItem *update=[menu addItemWithTitle:@"업데이트 확인…" action:@selector(checkUpdates:) keyEquivalent:@""];
    update.target=self;
    [_updateMenuItems addObject:update];
    NSMenuItem *wireless=[menu addItemWithTitle:@"Wi-Fi 미러링 안내…" action:@selector(airPlayGuide:) keyEquivalent:@""];
    wireless.target=self;
    NSMenuItem *security = [menu addItemWithTitle:@"실행 승인 설정 열기…" action:@selector(securitySettings:) keyEquivalent:@""];
    security.target = self;
    NSMenuItem *guide = [menu addItemWithTitle:@"설치·권한 안내…" action:@selector(setupGuide:) keyEquivalent:@""];
    guide.target = self;
    NSMenuItem *support=[menu addItemWithTitle:@"버그 신고 및 문의…" action:@selector(support:) keyEquivalent:@""];
    support.target=self;
    NSMenuItem *repair=[menu addItemWithTitle:@"화면 기록 승인 복구…" action:@selector(repairScreenPermission:) keyEquivalent:@""];
    repair.target=self;
}
- (void)checkUpdates:(id)sender { [self show:nil]; [_updater check]; }
- (void)airPlayGuide:(id)sender {
    [self show:nil];
    NSAlert *guide=[NSAlert new];
    guide.messageText=@"Mac 화면을 패드에 무선으로 표시하기";
    guide.informativeText=@"1. Mac과 패드를 같은 네트워크에 연결하세요. Mac은 유선 LAN도 됩니다.\n2. 패드에서 SidePad를 열고 ‘Mac · 아이폰 화면 미러링’을 선택하세요.\n3. Mac 제어 센터의 ‘화면 미러링’에서 SidePad를 선택하세요. 디스플레이 설정의 추가 버튼으로도 연결할 수 있습니다.\n\n암호 요청 시 패드에 표시된 4자리를 입력하세요. 연결이 멈추면 취소하고 ‘암호 기억’을 끈 채 다시 시도하세요.\n\n무선 연결은 macOS에서 관리합니다. 이 창의 ‘연결 시작’은 USB용입니다.";
    [guide addButtonWithTitle:@"디스플레이 설정 열기"];
    [guide addButtonWithTitle:@"닫기"];
    if ([guide runModal]==NSAlertFirstButtonReturn) [self displays:nil];
}
- (void)support:(id)sender {
    NSAlert *alert=[NSAlert new]; alert.messageText=@"버그 신고 및 문의";
    alert.informativeText=@"studio.prxs@gmail.com\n\n오류, 연결 문제, 기능 제안을 보내 주세요. Mac·패드의 SidePad 버전, 기종과 운영체제 버전, 증상과 재현 순서를 함께 알려 주시면 확인에 도움이 됩니다.";
    [alert addButtonWithTitle:@"메일 쓰기"]; [alert addButtonWithTitle:@"주소 복사"]; [alert addButtonWithTitle:@"닫기"];
    NSModalResponse result=[alert runModal];
    if (result==NSAlertFirstButtonReturn) {
        NSString *subject=[@"[SidePad] 버그 신고 및 문의" stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet];
        NSURL *url=[NSURL URLWithString:[@"mailto:studio.prxs@gmail.com?subject=" stringByAppendingString:subject]];
        if (![NSWorkspace.sharedWorkspace openURL:url]) [self updateStatus:@"메일 앱을 열지 못했습니다. studio.prxs@gmail.com으로 문의해 주세요."];
    } else if (result==NSAlertSecondButtonReturn) {
        [NSPasteboard.generalPasteboard clearContents];
        [NSPasteboard.generalPasteboard setString:@"studio.prxs@gmail.com" forType:NSPasteboardTypeString];
    }
}
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action==@selector(checkUpdates:)) return !_updater.busy;
    return YES;
}
- (void)securitySettings:(id)sender {
    NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?General"];
    if (![[NSWorkspace sharedWorkspace] openURL:url]) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"시스템 설정에서 실행을 허용하세요";
        alert.informativeText = @"시스템 설정 → 개인정보 보호 및 보안 → 보안에서 SidePad의 ‘그래도 열기’를 선택하세요. 항목이 없으면 SidePad를 한 번 열어 경고를 확인한 뒤 다시 시도하세요.";
        [alert addButtonWithTitle:@"확인"];
        [alert beginSheetModalForWindow:_window completionHandler:nil];
    }
}
- (void)setupGuide:(id)sender {
    NSURL *guide = [[NSBundle mainBundle] URLForResource:@"StartHere-ko" withExtension:@"html"];
    if (!guide || ![[NSWorkspace sharedWorkspace] openURL:guide]) {
        [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"https://support.apple.com/ko-kr/102445"]];
    }
}
- (void)permission:(id)sender { [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"]]; }
- (void)repairScreenPermission:(id)sender {
    NSAlert *alert=[NSAlert new]; alert.messageText=@"SidePad 화면 기록 승인을 다시 등록할까요?";
    alert.informativeText=@"이전 버전의 서명으로 저장된 승인은 켜져 있어도 새 앱에 적용되지 않을 수 있습니다. SidePad의 화면 기록 승인만 초기화합니다. 새 요청을 허용하고 시스템 설정에서 SidePad를 켠 뒤 앱을 다시 실행해 주세요.";
    [alert addButtonWithTitle:@"승인 다시 등록"]; [alert addButtonWithTitle:@"취소"];
    if ([alert runModal]!=NSAlertFirstButtonReturn) return;
    [self stop:nil];
    NSTask *task=[NSTask new]; task.executableURL=[NSURL fileURLWithPath:@"/usr/bin/tccutil"];
    task.arguments=@[@"reset",@"ScreenCapture",@"studio.prxs.paddisplay.mac"];
    NSError *error=nil;
    if (![task launchAndReturnError:&error]) { [self updateStatus:@"승인을 초기화하지 못했습니다. 시스템 설정에서 SidePad 항목을 제거한 뒤 다시 추가해 주세요."]; return; }
    [task waitUntilExit];
    if (task.terminationStatus!=0) { [self updateStatus:@"승인을 초기화하지 못했습니다. 시스템 설정에서 SidePad 항목을 제거한 뒤 다시 추가해 주세요."]; return; }
    self.screenCaptureDenied=YES;
    CGRequestScreenCaptureAccess(); // Only this explicit repair action requests permission.
    [self permission:nil];
    [self updateStatus:@"새 SidePad의 화면 기록을 허용한 뒤 앱을 종료했다가 다시 열어 주세요."];
}
- (void)displays:(id)sender { [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.Displays-Settings.extension"]]; }
- (void)inputPermission:(id)sender {
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)@{(__bridge NSString *)kAXTrustedCheckOptionPrompt:@YES});
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"]];
}
- (void)sendAudioState {
    PDPeer *peer=self.audioPeer;if(!peer)return;uint8_t enabled=self.audioEnabled;
    if(![peer packet:10 data:[NSData dataWithBytes:&enabled length:1]] && self.audioPeer==peer)self.audioPeer=nil;
}
- (void)applyAudioOutput {
    if(self.audioPeer && ![self.audioPeer isConnected]){[self.audioPeer close];self.audioPeer=nil;}
    BOOL padOnly=_active && self.audioEnabled && _audioDestination.indexOfSelectedItem==1 && self.audioPeer && _capture.audioFrames>0;
    if(![_macAudioOutput setPadOnly:padOnly]){
        [_audioDestination selectItemAtIndex:0];[NSUserDefaults.standardUserDefaults setInteger:0 forKey:@"PadAudioDestination"];
        for(NSMenuItem *item in _audioMenuItems)item.state=item.tag==0?NSControlStateValueOn:NSControlStateValueOff;
        [self updateStatus:@"이 Mac 출력 장치는 음소거를 지원하지 않아 양쪽 소리를 유지합니다."];
    }
}
- (void)chooseAudio:(NSMenuItem *)item {[_audioDestination selectItemAtIndex:item.tag];[self toggleAudio:item];}
- (void)toggleAudio:(id)sender {
    NSInteger choice=_audioDestination.indexOfSelectedItem;
    self.audioEnabled=choice!=2;
    [NSUserDefaults.standardUserDefaults setInteger:choice forKey:@"PadAudioDestination"];
    for(NSMenuItem *item in _audioMenuItems)item.state=item.tag==choice?NSControlStateValueOn:NSControlStateValueOff;
    [self applyAudioOutput];
    PDCapture *capture=_capture;
    dispatch_async(capture?capture.audioQueue:dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0),^{[self sendAudioState];});
    if(!capture)return;
    capture.configuration.capturesAudio=self.audioEnabled;
    [capture.stream updateConfiguration:capture.configuration completionHandler:^(NSError *error){
        if(error)dispatch_async(dispatch_get_main_queue(),^{
            if(self.capture!=capture)return;self.audioEnabled=NO;[self.audioDestination selectItemAtIndex:2];
            [NSUserDefaults.standardUserDefaults setInteger:2 forKey:@"PadAudioDestination"];
            [self.macAudioOutput restore];for(NSMenuItem *item in self.audioMenuItems)item.state=item.tag==2?NSControlStateValueOn:NSControlStateValueOff;
            dispatch_async(capture.audioQueue,^{[self sendAudioState];});
            [self updateStatus:[@"소리 전송 설정 실패: " stringByAppendingString:error.localizedDescription]];
        });
    }];
}
- (void)rememberOptions:(id)sender {
    [NSUserDefaults.standardUserDefaults setInteger:_mode.indexOfSelectedItem forKey:@"PadDisplayMode"];
    [NSUserDefaults.standardUserDefaults setObject:_resolutionKey ?: @"auto" forKey:@"SidePadResolutionKey"];
    [NSUserDefaults.standardUserDefaults setInteger:_rate.indexOfSelectedItem forKey:@"PadDisplayRate"];
    if(sender==_mode)[self rebuildResolutionMenu];
    [self updateResolutionHint];
}
- (NSDictionary *)resolutionReceiver { return _knownReceiverMirrored==(_mode.indexOfSelectedItem==1) ? _knownReceiver : nil; }
- (void)updateResolutionHint {
    NSDictionary *profile=PDSelectedStreamMode([self resolutionReceiver],_resolutionKey,_rate.indexOfSelectedItem==0 ? 60 : 30);
    _resolutionHint.stringValue=PDResolutionDescription(profile,_mode.indexOfSelectedItem==1);
    _resolution.toolTip=_resolutionHint.stringValue;
}
- (void)rebuildResolutionMenu {
    NSDictionary *receiver=[self resolutionReceiver];
    [_resolution removeAllItems];
    NSInteger selected=-1;
    for(NSDictionary *option in PDResolutionOptions(receiver,_mode.indexOfSelectedItem==1)){
        [_resolution addItemWithTitle:option[@"title"]];_resolution.lastItem.representedObject=option[@"key"];
        if([option[@"key"] isEqual:_resolutionKey])selected=_resolution.numberOfItems-1;
    }
    if(selected<0 && receiver){
        // Migrate old quality presets; an unsupported explicit size falls back to automatic.
        if([@[@"native",@"balanced",@"light"] containsObject:_resolutionKey]){
            NSString *key=PDResolutionKey(PDSelectedStreamMode(receiver,_resolutionKey,_rate.indexOfSelectedItem==0 ? 60 : 30));
            for(NSMenuItem *item in _resolution.itemArray)if([item.representedObject isEqual:key])selected=[_resolution indexOfItem:item];
        }
        _resolutionKey=selected>=0 ? [_resolution itemAtIndex:selected].representedObject : @"auto";
    }
    if(selected<0 && !receiver && ![@[@"auto",@"native",@"balanced",@"light"] containsObject:_resolutionKey]){
        // Keep the saved choice until a fresh handshake reports the new display's capabilities.
        [_resolution addItemWithTitle:@"저장된 해상도 · 연결 후 확인"];
        _resolution.lastItem.representedObject=_resolutionKey;selected=_resolution.numberOfItems-1;
    }
    [_resolution selectItemAtIndex:MAX(0,selected)];[self updateResolutionHint];
}
- (void)changeResolution:(id)sender {
    NSString *key=_resolution.selectedItem.representedObject;
    if(!key || [key isEqual:_resolutionKey])return;
    _resolutionKey=key;[self rememberOptions:nil];
    if(_active){[self stop:nil];[self start:nil];}
}
- (void)tick:(id)sender {
    [self applyAudioOutput];
    BOOL trusted=AXIsProcessTrusted();
    if(self.inputTrusted && !trusted){[self releasePen];[self releaseTouch];}
    self.inputTrusted=trusted;
    _penStatus.stringValue=trusted ? @"펜과 터치를 사용할 수 있습니다." : @"펜·터치 허용이 필요합니다.";
    [self updateDashboard];
    if (_active) {
        if (_layoutReady && _virtualDisplay) [_displayLayout saveForDevice:_layoutDevice display:_targetDisplay];
        BOOL connected=[self receiverIsDisplaying];
        _status.stringValue=connected ? [NSString stringWithFormat:@"%@ · 패드에서 화면을 표시하고 있습니다.",_peer.receiverInfo[@"model"]] : @"영상 전송 중 · 패드의 화면 표시 응답을 기다립니다.";
        NSDictionary *feedback=_peer.feedback;
        NSString *fps=feedback ? [NSString stringWithFormat:@"표시 %.0f fps",[feedback[@"fps"] doubleValue]] : @"표시 확인 중";
        NSString *decode=[feedback[@"decodeMs"] doubleValue]>=0 && feedback ? [NSString stringWithFormat:@"패드 디코딩 %.1f ms",[feedback[@"decodeMs"] doubleValue]] : @"정지 화면";
        NSString *timing=self.cursorRTT>0 ? [NSString stringWithFormat:@"USB 왕복 %.1f ms",self.cursorRTT] : @"USB 측정 중";
        double panelHz=feedback ? [feedback[@"panelHz"] doubleValue] : [_peer.receiverInfo[@"panelHz"] doubleValue];
        _detail.stringValue=[NSString stringWithFormat:@"%d × %d · %@ · 패널 %.0f Hz\n%@ · %@",_capture.width,_capture.height,fps,panelHz,decode,timing];
        _detail.toolTip=[NSString stringWithFormat:@"영상 목표 %d fps · 전송 %.1f Mbps · 커서 최대 %d Hz. 패드 디코딩은 디코더 입력부터 출력 버퍼 준비까지의 시간이며 USB 왕복과 별도 측정입니다. 화면 합성·전체 입력 지연은 포함하지 않습니다. 정지 화면의 fps는 낮아질 수 있습니다.",_capture.fps,_capture.bitrate/1000000.0,_cursorHz];
        _statusItem.button.title=connected ? @"▣ SidePad ●" : @"▣ SidePad ○";
    }
    // Transport maintenance must never launch an app, wake the tablet, or install an APK.
    // The foreground Android activity retries its own connection after cable recovery.
    if (_foregroundSession.paired && _serial && !_peer && !_starting && !_reconnecting && ++_reconnectTicks >= 5) {
        _reconnectTicks = 0; _reconnecting = YES; NSString *serial = [_serial copy];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
            [self repairUSBForSerial:serial];
            dispatch_async(dispatch_get_main_queue(), ^{ self.reconnecting = NO; });
        });
    }
    if (_peer) _reconnectTicks = 0;
}
- (NSString *)adb:(NSArray<NSString *> *)arguments error:(BOOL *)failed {
    if (!_adbPath) { if (failed) *failed = YES; return @"ADB를 찾을 수 없습니다."; }
    NSTask *task = [NSTask new]; task.executableURL = [NSURL fileURLWithPath:_adbPath]; task.arguments = arguments;
    NSPipe *pipe = [NSPipe pipe]; task.standardOutput = pipe; task.standardError = pipe;
    NSError *error = nil;
    if (![task launchAndReturnError:&error]) { if (failed) *failed = YES; return error.localizedDescription; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15*NSEC_PER_SEC), dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{ if (task.running) [task terminate]; });
    NSData *data = [pipe.fileHandleForReading readDataToEndOfFile]; [task waitUntilExit];
    if (failed) *failed = task.terminationStatus != 0;
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
}
- (void)repairUSBForSerial:(NSString *)serial {
    if (self.quitting) return;
    BOOL failed = NO;
    [self adb:@[@"-s",serial,@"get-state"] error:&failed];
    if (failed) return;
    for (int port=PDPort; port<=PDPort+2 && !self.quitting; port++) {
        NSString *endpoint=[NSString stringWithFormat:@"tcp:%d",port];
        [self adb:@[@"-s",serial,@"reverse",@"--no-rebind",endpoint,endpoint] error:nil];
    }
}
- (BOOL)connectUSBWithForeground:(NSString *)foreground generation:(NSUInteger)generation automatic:(BOOL)automatic {
    if(!_adbPath){[self updateStatus:@"Mac에 ADB가 설치되어 있지 않습니다. ‘설치·사용 안내’에서 설치 방법을 확인해 주세요."];return NO;}
    BOOL failed = NO; NSString *devices = [self adb:@[@"devices",@"-l"] error:&failed];
    BOOL unauthorized=NO,offline=NO;
    NSMutableArray *serials = [NSMutableArray new];
    for (NSString *line in [devices componentsSeparatedByString:@"\n"]) {
        NSArray *parts=[[line componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet]
            filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
        if(parts.count<2)continue;
        NSString *serial=parts[0];
        if([serial containsString:@":"] || [serial containsString:@"_adb-tls"])continue;
        if([parts[1] isEqual:@"unauthorized"])unauthorized=YES;
        if([parts[1] isEqual:@"offline"])offline=YES;
        if([parts[1] isEqual:@"device"])[serials addObject:serial];
    }
    if(failed){[self updateStatus:@"Mac의 ADB 연결을 시작하지 못했습니다. USB 케이블을 다시 연결한 뒤 시도해 주세요."];return NO;}
    if(!serials.count){[self updateStatus:unauthorized ? @"패드의 잠금을 풀고 ‘USB 디버깅 허용’에서 이 Mac을 허용해 주세요." :
        (offline ? @"패드가 오프라인 상태입니다. 잠금을 풀고 USB 케이블을 다시 연결해 주세요." : @"USB 패드가 감지되지 않습니다. 데이터 전송용 케이블과 패드의 USB 디버깅 설정을 확인하세요.")];return NO;}
    if (serials.count > 1 && ![serials containsObject:_serial ?: @""]) { [self updateStatus:@"안드로이드 기기가 여러 대입니다. 사용할 패드만 연결해 주세요."]; return NO; }
    NSString *selectedSerial = [serials containsObject:_serial ?: @""] ? _serial : serials[0];
    _serial = selectedSerial;
    NSInteger required = [[[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"] integerValue];
    NSArray *versionCommand = @[@"-s",_serial,@"shell",@"cmd",@"package",@"list",@"packages",@"--show-versioncode",@"studio.prxs.paddisplay"];
    NSInteger installed = PDAndroidVersionCode([self adb:versionCommand error:&failed]);
    if (installed > required) {
        [self updateStatus:@"패드 앱이 더 최신입니다. Mac에서 업데이트 확인을 눌러 주세요."];
        return NO;
    }
    if (automatic) {
        NSString *activities = [self adb:@[@"-s",_serial,@"shell",@"dumpsys",@"activity",@"activities",@"studio.prxs.paddisplay"] error:nil];
        if (PDAirPlayInForeground(activities)) {
            [self updateStatus:installed == required ? @"패드에서 Wi-Fi 미러링을 사용 중입니다. USB로 전환하려면 연결 시작을 누르세요." :
                @"Wi-Fi 미러링을 유지했습니다. 종료 후 연결 시작을 누르면 패드 앱을 업데이트합니다."];
            return NO;
        }
    }
    if (self.quitting || generation != self.generation) return NO;
    [self adb:@[@"-s",_serial,@"reverse",@"tcp:28765",@"tcp:28765"] error:&failed];
    if (failed) { [self updateStatus:@"USB 화면 전송 경로를 연결하지 못했습니다."]; return NO; }
    [self adb:@[@"-s",_serial,@"reverse",@"tcp:28766",@"tcp:28766"] error:&failed];
    if (failed) { [self updateStatus:@"USB 커서 전송 경로를 연결하지 못했습니다."]; return NO; }
    [self adb:@[@"-s",_serial,@"reverse",@"tcp:28767",@"tcp:28767"] error:&failed];
    if(failed){[self updateStatus:@"USB 소리 전송 경로를 연결하지 못했습니다."];return NO;}
    if (installed != required) {
        if (self.quitting || generation != self.generation) return NO;
        NSString *apk = [[NSBundle mainBundle] pathForResource:@"SidePad" ofType:@"apk"];
        if (!apk) { [self updateStatus:@"패드 앱 설치 파일을 찾을 수 없습니다."]; return NO; }
        [self updateStatus:@"패드 앱을 설치하고 있습니다…"];
        [self adb:@[@"-s",_serial,@"install",@"--no-incremental",@"-r",apk] error:&failed];
        if (failed) { [self updateStatus:@"패드 앱 설치 실패. 패드의 설치 허용 화면을 확인하세요."]; return NO; }
        NSInteger actual = PDAndroidVersionCode([self adb:versionCommand error:&failed]);
        if (failed || actual != required) {
            [self updateStatus:@"패드 앱 업데이트를 확인하지 못했습니다. USB 연결을 확인하고 다시 시도하세요."];
            return NO;
        }
        os_log(OS_LOG_DEFAULT, "SidePad Android update verified build=%{public}ld", (long)actual);
    }
    if (self.quitting || generation != self.generation) return NO;
    [self adb:@[@"-s",_serial,@"shell",@"input",@"keyevent",@"KEYCODE_WAKEUP"] error:nil];
    if (self.quitting || generation != self.generation) return NO;
    [self adb:@[@"-s",_serial,@"shell",@"am",@"start",@"--activity-single-top",@"-n",@"studio.prxs.paddisplay/.MainActivity",@"--es",@"token",_token,@"--es",@"foreground",foreground] error:&failed];
    if (failed) { [self updateStatus:@"패드 앱을 실행하지 못했습니다."]; return NO; }
    return YES;
}
- (BOOL)createDisplayWidth:(int)width height:(int)height {
    if (!NSClassFromString(@"CGVirtualDisplay") || !NSClassFromString(@"CGVirtualDisplayDescriptor")) { [self updateStatus:@"이 macOS에서 확장 디스플레이를 만들 수 없습니다. 화면 복제를 선택하세요."]; return NO; }
    @try {
        _anchorDisplay = CGMainDisplayID();
        CGVirtualDisplayDescriptor *descriptor = [CGVirtualDisplayDescriptor new];
        descriptor.name = @"SidePad (USB-C)"; descriptor.vendorID = 0x505; descriptor.productID = 0x5044;
        descriptor.serialNum = 20261002; descriptor.serialNumber = 20261002;
        descriptor.maxPixelsWide = width; descriptor.maxPixelsHigh = height;
        descriptor.sizeInMillimeters = CGSizeMake(286,179);
        descriptor.redPrimary = CGPointMake(0.64,0.33); descriptor.greenPrimary = CGPointMake(0.30,0.60);
        descriptor.bluePrimary = CGPointMake(0.15,0.06); descriptor.whitePoint = CGPointMake(0.3127,0.3290);
        descriptor.queue = dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE,0);
        _virtualDisplay = [[CGVirtualDisplay alloc] initWithDescriptor:descriptor];
        BOOL retina=width>2000;
        CGVirtualDisplaySettings *settings = [CGVirtualDisplaySettings new]; settings.hiDPI = retina; settings.rotation = 0;
        settings.modes = @[[[CGVirtualDisplayMode alloc] initWithWidth:(retina ? width/2 : width) height:(retina ? height/2 : height) refreshRate:_cursorHz]];
        if (!_virtualDisplay || ![_virtualDisplay applySettings:settings]) { _virtualDisplay = nil; [self updateStatus:@"확장 디스플레이 생성 실패. 화면 복제를 선택하세요."]; return NO; }
        _targetDisplay = _virtualDisplay.displayID;
        CGRect mainBounds = CGDisplayBounds(_anchorDisplay);
        CGDisplayConfigRef config = NULL;
        if (CGBeginDisplayConfiguration(&config) == kCGErrorSuccess) {
            CGConfigureDisplayMirrorOfDisplay(config, _targetDisplay, kCGNullDirectDisplay);
            CGConfigureDisplayOrigin(config, _targetDisplay, (int)CGRectGetMaxX(mainBounds), (int)CGRectGetMinY(mainBounds));
            CGCompleteDisplayConfiguration(config, kCGConfigureForSession);
        }
        PDLog([NSString stringWithFormat:@"Virtual display ID=%u size=%dx%d", _targetDisplay,width,height]); return YES;
    } @catch (NSException *exception) { _virtualDisplay = nil; [self updateStatus:@"확장 디스플레이 API를 사용할 수 없습니다. 화면 복제를 선택하세요."]; return NO; }
}
- (BOOL)selectNativeWidth:(int)width height:(int)height {
    int logicalWidth=width>2000 ? width/2 : width, logicalHeight=width>2000 ? height/2 : height;
    CFArrayRef all = CGDisplayCopyAllDisplayModes(_targetDisplay, (__bridge CFDictionaryRef)@{(__bridge NSString *)kCGDisplayShowDuplicateLowResolutionModes:@YES});
    CGDisplayModeRef selected = NULL;
    if (all) for (CFIndex i=0;i<CFArrayGetCount(all);i++) {
        CGDisplayModeRef mode = (CGDisplayModeRef)CFArrayGetValueAtIndex(all,i);
        if (CGDisplayModeGetWidth(mode)==logicalWidth && CGDisplayModeGetHeight(mode)==logicalHeight && CGDisplayModeGetPixelWidth(mode)==width && CGDisplayModeGetPixelHeight(mode)==height) { selected=mode; break; }
    }
    CGError result = selected ? CGDisplaySetDisplayMode(_targetDisplay,selected,NULL) : kCGErrorFailure;
    if (all) CFRelease(all);
    CGDisplayModeRef current = CGDisplayCopyDisplayMode(_targetDisplay);
    BOOL verified = result==kCGErrorSuccess && current && CGDisplayModeGetPixelWidth(current)==width && CGDisplayModeGetPixelHeight(current)==height;
    if (current) CFRelease(current);
    if (!verified) return NO;
    if ([_displayLayout restoreForDevice:_layoutDevice display:_targetDisplay]) PDLog(@"Restored saved display arrangement");
    PDLog([NSString stringWithFormat:@"Verified display logical=%dx%d native pixels=%dx%d",logicalWidth,logicalHeight,width,height]); return YES;
}
- (void)start:(id)sender { [self startUSBQuietly:NO]; }
- (void)startUSBQuietly:(BOOL)automatic {
    if (_active || _starting) return;
    if (_screenCaptureDenied) {
        [self updateStatus:@"화면 기록 승인이 필요합니다. 켜져 있는데도 연결되지 않으면 SidePad 메뉴의 ‘화면 기록 승인 복구’를 누른 뒤 재실행해 주세요."];
        return;
    }
    if (_listener < 0 || _cursorListener < 0) { [self updateStatus:@"USB 수신 포트를 열 수 없습니다. 다른 SidePad 실행을 종료해 주세요."]; return; }
    _starting = YES; _startButton.enabled = NO; _mode.enabled=NO; _resolution.enabled=NO; _rate.enabled=NO;
    // ScreenCaptureKit is the authority for the capture we actually perform.
    // CGPreflightScreenCaptureAccess may retain a stale result after approval;
    // do not repeatedly request permission or force Settings open from it.
    [self updateStatus:@"USB-C 패드를 연결하고 있습니다…"];
    _stopButton.enabled = YES;
    NSString *foreground = [_foregroundSession prepareLaunch];
    NSUInteger connectionGeneration = ++_generation;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        BOOL connected = [self connectUSBWithForeground:foreground generation:connectionGeneration automatic:automatic];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (connectionGeneration != self.generation) return;
            if (!connected || self.quitting) { self.starting = NO; self.startButton.enabled = YES; self.stopButton.enabled = NO; self.mode.enabled=YES; self.resolution.enabled=YES; self.rate.enabled=YES; [self updateDashboard]; return; }
            // Capture starts only after the foreground receiver authenticates.
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 10*NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                if (connectionGeneration != self.generation || !self.starting) return;
                [self stop:nil]; [self updateStatus:@"패드의 잠금을 풀고 SidePad를 열어 주세요. 연결 시작으로 다시 시도할 수 있습니다."];
            });
        });
    });
}
- (void)beginCapture {
    _preparingCapture = YES;
    _resolution.enabled=NO;
    _knownReceiver=_peer.receiverInfo;_knownReceiverMirrored=_mode.indexOfSelectedItem==1;
    NSMutableDictionary *cached=[_knownReceiver mutableCopy];cached[@"mirrored"]=@(_knownReceiverMirrored);
    [NSUserDefaults.standardUserDefaults setObject:cached forKey:@"SidePadLastReceiverProfile"];
    [self rebuildResolutionMenu];
    [self rememberOptions:nil];
    _layoutReady = NO; _layoutDevice = [_serial copy];
    NSDictionary *profile=PDSelectedStreamMode(_peer.receiverInfo,_resolutionKey,_rate.indexOfSelectedItem==0 ? 60 : 30);
    if(!profile){[self stop:nil];[self updateStatus:@"패드에 맞는 영상 설정을 찾지 못했습니다. 두 앱을 함께 업데이트해 주세요."];return;}
    int width=[profile[@"width"] intValue],height=[profile[@"height"] intValue],fps=[profile[@"fps"] intValue];
    _cursorHz=MAX(30,MIN(120,(int)round([_peer.receiverInfo[@"panelHz"] doubleValue])));
    if (_mode.indexOfSelectedItem == 0) { if (![self createDisplayWidth:width height:height]) { NSString *message=_status.stringValue; [self stop:nil]; [self updateStatus:message]; return; } }
    else _targetDisplay=CGMainDisplayID();
    PDLog([NSString stringWithFormat:@"Negotiated video %dx%d @%d fps cursor=%d",width,height,fps,_cursorHz]);
    NSUInteger generation = ++_generation;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700*NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        if (generation != self.generation || !self.starting) return;
        if (self.virtualDisplay && ![self selectNativeWidth:width height:height]) { [self stop:nil]; [self updateStatus:@"원본 디스플레이 모드를 적용하지 못했습니다. 다시 연결해 주세요."]; return; }
        [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:NO completionHandler:^(SCShareableContent *content, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation != self.generation || !self.starting) return;
                SCDisplay *selected = nil;
                for (SCDisplay *display in content.displays) if (display.displayID == self.targetDisplay) selected = display;
                if (error || !selected) {
                    BOOL declined = [error.domain isEqualToString:SCStreamErrorDomain] && error.code == SCStreamErrorUserDeclined;
                    self.screenCaptureDenied=declined;
                    [self stop:nil];
                    [self updateStatus:declined ? @"화면 기록 승인이 필요합니다. 이미 켜져 있다면 SidePad 메뉴의 ‘화면 기록 승인 복구’를 실행한 뒤 앱을 다시 여세요." : (error ? [@"화면 캡처 실패: " stringByAppendingString:error.localizedDescription] : @"확장 화면을 찾을 수 없습니다. 다시 연결해 주세요.")];
                    return;
                }
                PDCapture *capture = [PDCapture new]; capture.app = self; capture.width = width; capture.height = height; capture.fps = fps;
                if (![capture prepareEncoder]) { [self stop:nil]; [self updateStatus:@"H.264 영상 인코더를 시작하지 못했습니다."]; return; }
                SCStreamConfiguration *config = [SCStreamConfiguration new]; config.width = width; config.height = height;
                // Two in flight, one replaceable latest frame and one writable surface.
                config.minimumFrameInterval = CMTimeMake(1,fps); config.queueDepth = 4; config.showsCursor = NO;
                config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
                config.colorSpaceName = kCGColorSpaceSRGB; config.capturesAudio = self.audioEnabled;
                config.sampleRate=48000;config.channelCount=2;config.excludesCurrentProcessAudio=YES;capture.configuration=config;
                SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:selected excludingWindows:@[]];
                capture.stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:capture];
                NSError *outputError = nil;
                if (![capture.stream addStreamOutput:capture type:SCStreamOutputTypeScreen sampleHandlerQueue:capture.queue error:&outputError]) {
                    [capture stop]; [self stop:nil]; [self updateStatus:@"화면 전송 스트림 생성 실패"]; return;
                }
                if(![capture.stream addStreamOutput:capture type:SCStreamOutputTypeAudio sampleHandlerQueue:capture.audioQueue error:&outputError]){
                    [capture stop];[self stop:nil];[self updateStatus:@"소리 전송 스트림 생성 실패"];return;
                }
                self.capture = capture; self.streamTuning=[[PDStreamTuning alloc] initWithBitrate:capture.bitrate];
                [capture.stream startCaptureWithCompletionHandler:^(NSError *startError) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (generation != self.generation) return;
                        if (startError) {
                            self.screenCaptureDenied=[startError.domain isEqualToString:SCStreamErrorDomain] && startError.code==SCStreamErrorUserDeclined;
                            [self stop:nil]; [self updateStatus:[@"화면 전송 시작 실패: " stringByAppendingString:startError.localizedDescription]]; return;
                        }
                        self.active = YES; self.starting = NO; self.stopButton.enabled = YES; self.layoutReady = YES;
                        self.preparingCapture = NO;
                        [self updateCursorImage:nil];
                        self.cursorImageTimer=[NSTimer scheduledTimerWithTimeInterval:1.0/15 target:self selector:@selector(updateCursorImage:) userInfo:nil repeats:YES];
                        [self startCursorSender];
                        PDPeer *receiver=self.peer;
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,15*NSEC_PER_SEC),dispatch_get_main_queue(),^{
                            if(self.peer!=receiver || !self.active || [receiver.feedback[@"rendered"] unsignedLongLongValue]>0)return;
                            [self stop:nil];[self updateStatus:@"패드의 첫 화면을 확인하지 못했습니다. 패드 앱을 확인하거나 화질을 낮춰 다시 연결해 주세요."];
                        });
                        self.mode.enabled = NO; self.resolution.enabled = YES; self.rate.enabled = NO;
                        [self updateStatus:@"USB 연결됨 · 첫 화면 전송 대기 중"];
                        PDLog(@"ScreenCaptureKit started");
                    });
                }];
            });
        }];
    });
}
- (void)stop:(id)sender {
    [_foregroundSession blockCurrent];
    [self stopCapture];
}
- (void)pauseForPeer:(PDPeer *)peer {
    if (!peer || _peer != peer || _quitting) return;
    [self stopCapture];
    PDLog(@"Tablet receiver closed; capture paused without relaunching Android");
    [self updateStatus:@"패드 연결 중지 · 패드에서 SidePad를 다시 열면 연결됩니다."];
}
- (void)stopCapture {
    if (_layoutReady && _virtualDisplay) [_displayLayout saveForDevice:_layoutDevice display:_targetDisplay];
    _layoutReady = NO;
    [_macAudioOutput restore];
    [self releasePen];
    [self releaseTouch];
    ++_generation; _starting = NO; _active = NO; _preparingCapture = NO;
    [_cursorImageTimer invalidate];_cursorImageTimer=nil;
    if(_cursorTimer){dispatch_source_cancel(_cursorTimer);_cursorTimer=nil;}
    self.cursorRTT=0;_streamTuning=nil;
    [_capture stop]; _capture = nil;
    [_peer close]; _peer = nil;
    [_cursorPeer close]; _cursorPeer = nil;
    [_audioPeer close];_audioPeer=nil;
    _virtualDisplay = nil; _targetDisplay = 0;
    _detail.stringValue=@"다시 연결하면 기존 설정과 모니터 배열을 복원합니다.";_detail.toolTip=nil;
    _startButton.enabled = YES; _stopButton.enabled = NO; _mode.enabled = YES; _resolution.enabled = YES; _rate.enabled = YES;
    _statusItem.button.title = @"▣ SidePad"; [self updateStatus:@"화면 전송을 중지했습니다."];
}
- (void)receiverFeedback:(NSDictionary *)feedback peer:(PDPeer *)peer {
    if(_peer!=peer || _quitting)return;
    NSDictionary *previous=peer.feedback;
    if(previous && [feedback[@"rendered"] unsignedLongLongValue]<[previous[@"rendered"] unsignedLongLongValue])return;
    BOOL first=[previous[@"rendered"] unsignedLongLongValue]==0 && [feedback[@"rendered"] unsignedLongLongValue]>0;
    peer.feedback=feedback;peer.feedbackAt=PDClockNS();
    if(_capture && _streamTuning) {
        int bits=[_streamTuning observeDecode:[feedback[@"decodeMs"] doubleValue] send:_capture.sendMs
            submitted:[feedback[@"submitted"] unsignedLongLongValue] dropped:[feedback[@"dropped"] unsignedLongLongValue]];
        [_capture adjustBitrate:bits];
    }
    if(first)PDLog(@"Receiver confirmed first rendered frame");
    if(first || ++peer.feedbackCount%5==0)os_log(OS_LOG_DEFAULT,"SidePad receiver rendered=%{public}llu fps=%{public}.1f decode=%{public}.1f ms send=%{public}.1f ms bitrate=%{public}.1f Mbps panel=%{public}.1f Hz",[feedback[@"rendered"] unsignedLongLongValue],[feedback[@"fps"] doubleValue],[feedback[@"decodeMs"] doubleValue],_capture.sendMs,_capture.bitrate/1000000.0,[feedback[@"panelHz"] doubleValue]);
    [self tick:nil];
}
- (void)listen { [self listenPort:PDPort channel:0]; [self listenPort:PDPort+1 channel:1];[self listenPort:PDPort+2 channel:2]; }
- (void)listenPort:(uint16_t)port channel:(int)channel {
    int fd = socket(AF_INET, SOCK_STREAM, 0); int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    struct sockaddr_in address = {0}; address.sin_family = AF_INET; address.sin_port = htons(port); address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (fd < 0 || bind(fd,(struct sockaddr *)&address,sizeof(address)) || listen(fd,4)) { if (fd >= 0) close(fd); return; }
    if(channel==1)_cursorListener=fd;else if(channel==2)_audioListener=fd;else _listener=fd;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
        while (!self.quitting) {
            int client = accept(fd,NULL,NULL); if (client < 0) { if (errno == EINTR) continue; break; }
            int yes = 1; setsockopt(client,SOL_SOCKET,SO_NOSIGPIPE,&yes,sizeof(yes));
            setsockopt(client,IPPROTO_TCP,TCP_NODELAY,&yes,sizeof(yes));
            struct timeval timeout = {5,0}; setsockopt(client,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));
            timeout.tv_sec=channel==2?0:2;timeout.tv_usec=channel==2?100000:0;setsockopt(client,SOL_SOCKET,SO_SNDTIMEO,&timeout,sizeof(timeout));
            NSMutableData *hello = [NSMutableData new]; uint8_t byte=0;
            while (hello.length < 128 && recv(client,&byte,1,0) == 1 && byte != '\n') [hello appendBytes:&byte length:1];
            NSString *line = [[NSString alloc] initWithData:hello encoding:NSUTF8StringEncoding];
            NSString *foreground=channel==0 ? PDForegroundID(line,self.token) : nil;
            NSString *prefix=channel==1 ? @"PADCURSOR/1 " : @"PADAUDIO/1 ";
            BOOL authenticated=channel==0 ? foreground!=nil : [line isEqualToString:[prefix stringByAppendingString:self.token]];
            if (byte!='\n' || !authenticated) { close(client); continue; }
            PDPeer *peer = [PDPeer new]; peer.fd = client;
            if(channel==0) {
                __block double aspect=0;__block BOOL eligible=NO;__block NSUInteger handshakeGeneration=0;
                dispatch_sync(dispatch_get_main_queue(),^{
                    eligible=!self.quitting && !self.screenCaptureDenied && [self.foregroundSession canAcceptID:foreground];
                    handshakeGeneration=self.generation;
                    if(self.mode.indexOfSelectedItem==1){CGRect bounds=CGDisplayBounds(CGMainDisplayID());aspect=bounds.size.width/bounds.size.height;}
                });
                if(!eligible){[peer close];continue;}
                NSData *request=[NSJSONSerialization dataWithJSONObject:@{@"aspect":@(aspect)} options:0 error:nil];
                if(![peer packet:14 data:request])continue;
                peer.receiverInfo=PDReceiverInfo(PDReadControl(client,11));
                if(!peer.receiverInfo){
                    [peer close];
                    dispatch_async(dispatch_get_main_queue(),^{if(self.generation==handshakeGeneration)[self updateStatus:@"패드의 지원 화면 정보를 확인하지 못했습니다. Mac과 패드 앱을 함께 업데이트해 주세요."];});
                    continue;
                }
            }
            // A duplicate descriptor keeps the EOF reader safe when a sender closes the peer.
            int readFD=channel==2 ? -1 : dup(client);
            if (channel!=2 && readFD<0) { [peer close]; continue; }
            if (channel==0) { timeout.tv_sec=8; timeout.tv_usec=0; setsockopt(client,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout)); }
            __block BOOL accepted=NO;
            dispatch_sync(dispatch_get_main_queue(), ^{
                if (self.quitting) return;
                if (channel==0) {
                    if (self.screenCaptureDenied) return;
                    if (![self.foregroundSession acceptID:foreground]) return;
                    [self.peer close]; self.peer=peer;
                    if (!self.active && !self.preparingCapture) {
                        self.starting=YES; self.startButton.enabled=NO; self.stopButton.enabled=YES;
                        [self beginCapture];
                    }
                } else {
                    if (!self.active && !self.starting) return;
                    if (channel==1) { [self.cursorPeer close]; self.cursorPeer=peer; }
                    else { [self.audioPeer close]; self.audioPeer=peer; }
                }
                accepted=YES;
            });
            if (!accepted) { [peer close]; if (readFD>=0) close(readFD); continue; }
            if(channel==2){
                uint8_t enabled=self.audioEnabled;
                if(![peer packet:10 data:[NSData dataWithBytes:&enabled length:1]])continue;
                PDLog(@"Authenticated dedicated USB audio connected");
            }
            else if (channel==0) {
                PDLog(@"Authenticated foreground USB video connected");
                // Heartbeats distinguish a still desktop from a missing receiver.
                while(!self.quitting) { @autoreleasepool {
                    uint8_t type=0;NSDictionary *report=PDReadControlPacket(readFD,&type);
                    if(!report)break;
                    if(type==13 && [report[@"error"] isEqual:@"decoder"]) {
                        dispatch_async(dispatch_get_main_queue(),^{
                            if(self.peer!=peer)return;
                            [self stop:nil];[self updateStatus:@"패드가 영상을 표시하지 못했습니다. 해상도를 낮추고 다시 연결해 주세요."];
                        });
                        break;
                    }
                    NSDictionary *feedback=type==12 ? PDReceiverFeedback(report) : nil;
                    if(!feedback)break;
                    dispatch_async(dispatch_get_main_queue(),^{[self receiverFeedback:feedback peer:peer];});
                } }
                close(readFD);
                dispatch_async(dispatch_get_main_queue(), ^{ [self pauseForPeer:peer]; });
            }
            else {
                PDLog(@"Authenticated dedicated USB cursor connected");
                uint8_t header[5]; double total=0; NSUInteger count=0;
                while (!self.quitting && PDRead(readFD,header,5)) {
                    uint32_t length; memcpy(&length,header+1,4); length=ntohl(length);
                    if(header[0]==7 && length==26) {
                        uint8_t data[26];if(!PDRead(readFD,data,26))break;
                        [self handlePen:[NSData dataWithBytes:data length:26]];continue;
                    }
                    if(header[0]==8 && length==17) {
                        uint8_t data[17];if(!PDRead(readFD,data,17))break;
                        [self handleTouch:[NSData dataWithBytes:data length:17]];continue;
                    }
                    if (header[0]!=5 || length!=17) break;
                    uint8_t data[17]; if (!PDRead(readFD,data,17)) break;
                    uint64_t sent; memcpy(&sent,data+9,8); sent=CFSwapInt64BigToHost(sent);
                    uint64_t now=PDClockNS(); if (sent>now) continue;
                    double rtt=(now-sent)/1000000.0; if (rtt>1000) continue;
                    total+=rtt; count++;
                    if (count==60) { self.cursorRTT=total/count; os_log(OS_LOG_DEFAULT,"SidePad cursor USB round-trip average %{public}.2f ms",self.cursorRTT); total=0;count=0; }
                }
                close(readFD); [peer close];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (self.cursorPeer==peer) { self.cursorPeer=nil;[self releasePen];[self releaseTouch]; }
                });
            }
        }
    });
}
- (void)penProximity:(BOOL)enter tool:(uint8_t)tool point:(CGPoint)point {
    CGEventRef event=CGEventCreate(NULL);if(!event)return;
    CGEventSetType(event,kCGEventTabletProximity);CGEventSetLocation(event,point);
    CGEventSetIntegerValueField(event,kCGTabletProximityEventVendorID,0x17ef);
    CGEventSetIntegerValueField(event,kCGTabletProximityEventTabletID,1);
    CGEventSetIntegerValueField(event,kCGTabletProximityEventPointerID,1);
    CGEventSetIntegerValueField(event,kCGTabletProximityEventDeviceID,1);
    CGEventSetIntegerValueField(event,kCGTabletProximityEventSystemTabletID,1);
    CGEventSetIntegerValueField(event,kCGTabletProximityEventVendorUniqueID,20261002);
    CGEventSetIntegerValueField(event,kCGTabletProximityEventCapabilityMask,0x05c7);
    CGEventSetIntegerValueField(event,kCGTabletProximityEventPointerType,tool==2?3:1);
    CGEventSetIntegerValueField(event,kCGTabletProximityEventEnterProximity,enter);
    CGEventPost(kCGHIDEventTap,event);CFRelease(event);_penProximity=enter;
}
- (void)releasePen {
    @synchronized(self) {
        if(_penDown) {
            PDPenInput input={0};CGMouseButton button=_penRight?kCGMouseButtonRight:kCGMouseButtonLeft;
            CGEventRef event=PDCreatePenEvent(input,_penRight?kCGEventRightMouseUp:kCGEventLeftMouseUp,_penPoint,button,NO);
            if(event){CGEventPost(kCGHIDEventTap,event);CFRelease(event);}_penDown=NO;
        }
        if(_penProximity)[self penProximity:NO tool:1 point:_penPoint];
    }
}
- (void)handlePen:(NSData *)data {
    PDPenInput input;if(!PDParsePen(data,&input) || !_active || !_targetDisplay || !self.inputTrusted)return;
    @synchronized(self) {
        [self releaseTouch];
        CGRect bounds=CGDisplayBounds(_targetDisplay);
        CGPoint point=CGPointMake(bounds.origin.x+input.x*(bounds.size.width-1),bounds.origin.y+input.y*(bounds.size.height-1));
        if(input.action==4 || input.action==5){[self releasePen];return;}
        if(!_penProximity)[self penProximity:YES tool:input.tool point:point];
        CGEventType type=kCGEventMouseMoved;
        if(input.action==2) {
            if(_penDown)[self releasePen];
            _penRight=(input.buttons&32)!=0;_penDown=YES;_penEventNumber++;
            uint64_t now=PDClockNS();
            BOOL near=hypot(point.x-_penPoint.x,point.y-_penPoint.y)<5;
            _penClickCount=near && now-_lastPenDown<NSEvent.doubleClickInterval*1e9 ? MIN(_penClickCount+1,3):1;_lastPenDown=now;
            type=_penRight?kCGEventRightMouseDown:kCGEventLeftMouseDown;
        } else if(input.action==3) {
            if(!_penDown)return;type=_penRight?kCGEventRightMouseUp:kCGEventLeftMouseUp;
        } else if(_penDown)type=_penRight?kCGEventRightMouseDragged:kCGEventLeftMouseDragged;
        CGMouseButton button=_penRight?kCGMouseButtonRight:kCGMouseButtonLeft;
        CGEventRef event=PDCreatePenEvent(input,type,point,button,_penDown && input.action!=3);
        if(event) {
            CGEventSetIntegerValueField(event,kCGMouseEventClickState,_penClickCount);
            CGEventSetIntegerValueField(event,kCGMouseEventNumber,_penEventNumber);
            CGEventPost(kCGHIDEventTap,event);CFRelease(event);_penEvents++;
            if(input.action==2 || input.action==3)PDLog([NSString stringWithFormat:@"Pen action=%d pressure=%.3f events=%llu",input.action,input.pressure,_penEvents]);
        }
        _penPoint=point;if(input.action==3)_penDown=NO;
    }
}
- (void)releaseTouch {
    @synchronized(self) {
        if(_touchDown){
            CGEventRef event=PDCreateTouchEvent(kCGEventLeftMouseUp,_touchPoint,_touchClickCount,_touchEventNumber);
            if(event){CGEventPost(kCGHIDEventTap,event);CFRelease(event);}_touchDown=NO;
        }
        _touchScrollX=0;_touchScrollY=0;
    }
}
- (void)handleTouch:(NSData *)data {
    PDTouchInput input;if(!PDParseTouch(data,&input) || !_active || !_targetDisplay || !self.inputTrusted)return;
    @synchronized(self) {
        if(_penDown)return;
        if(_penProximity)[self releasePen];
        if(input.action==4){[self releaseTouch];return;}
        CGRect bounds=CGDisplayBounds(_targetDisplay);
        CGPoint point=CGPointMake(bounds.origin.x+input.x*(bounds.size.width-1),bounds.origin.y+input.y*(bounds.size.height-1));
        if(input.action==6){
            if(_touchDown)[self releaseTouch];
            _touchScrollX+=input.dx*bounds.size.width;_touchScrollY+=input.dy*bounds.size.height;
            int dx=(int)lround(_touchScrollX),dy=(int)lround(_touchScrollY);
            _touchScrollX-=dx;_touchScrollY-=dy;
            if(dx || dy){
                CGEventRef event=CGEventCreateScrollWheelEvent(NULL,kCGScrollEventUnitPixel,2,dy,dx);
                if(event){CGEventSetLocation(event,point);CGEventPost(kCGHIDEventTap,event);CFRelease(event);_touchEvents++;}
            }
            return;
        }
        CGEventType type=kCGEventMouseMoved;
        if(input.action==2){
            if(_touchDown)[self releaseTouch];
            uint64_t now=PDClockNS();BOOL near=hypot(point.x-_touchLastDownPoint.x,point.y-_touchLastDownPoint.y)<5;
            _touchClickCount=near && now-_lastTouchDown<NSEvent.doubleClickInterval*1e9 ? MIN(_touchClickCount+1,3):1;
            _lastTouchDown=now;_touchLastDownPoint=point;_touchDown=YES;_touchEventNumber++;type=kCGEventLeftMouseDown;
        } else if(input.action==3){if(!_touchDown)return;type=kCGEventLeftMouseUp;}
        else if(input.action==1){if(!_touchDown)return;type=kCGEventLeftMouseDragged;}
        else {_touchScrollX=0;_touchScrollY=0;}
        CGEventRef event=PDCreateTouchEvent(type,point,_touchClickCount,_touchEventNumber);
        if(event){CGEventPost(kCGHIDEventTap,event);CFRelease(event);_touchEvents++;}
        _touchPoint=point;if(input.action==3)_touchDown=NO;
        if(input.action==2 || input.action==3)PDLog([NSString stringWithFormat:@"Touch action=%d events=%llu",input.action,_touchEvents]);
    }
}
- (void)updateCursorImage:(id)sender {
    if(!_active || !_cursorPeer)return;
    // This global API is deprecated; retain the native arrow as a fallback.
    NSCursor *cursor=NSCursor.currentSystemCursor ?: NSCursor.arrowCursor;
    if(!_cursorImageEncoder)_cursorImageEncoder=[PDCursorImageEncoder new];
    NSData *payload=[_cursorImageEncoder payloadForImage:cursor.image hotspot:cursor.hotSpot];
    if(payload)self.cursorImagePayload=payload;
}
- (void)startCursorSender {
    if(_cursorTimer)return;
    dispatch_queue_t queue=dispatch_queue_create("studio.prxs.paddisplay.cursor",dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_USER_INTERACTIVE,0));
    _cursorTimer=dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,queue);
    dispatch_source_set_timer(_cursorTimer,dispatch_time(DISPATCH_TIME_NOW,0),NSEC_PER_SEC/MAX(30,_cursorHz),NSEC_PER_MSEC/2);
    dispatch_source_set_event_handler(_cursorTimer,^{ @autoreleasepool {
        PDPeer *peer=self.cursorPeer; if (!self.active || !peer || !self.targetDisplay) return;
        CGEventRef event=CGEventCreate(NULL); if (!event) return;
        CGPoint point=CGEventGetLocation(event); CFRelease(event);
        CGRect bounds=CGDisplayBounds(self.targetDisplay);
        BOOL visible=CGRectContainsPoint(bounds,point);
        float x=(point.x-bounds.origin.x)/bounds.size.width, y=(point.y-bounds.origin.y)/bounds.size.height;
        uint64_t now=PDClockNS();
        BOOL changed=!peer.hasCursorPosition || visible!=peer.cursorVisible || (visible && (x!=peer.cursorX || y!=peer.cursorY));
        // Moving cursors retain 120 Hz. An idle/hidden cursor only needs a 10 Hz heartbeat.
        if(changed || now-peer.cursorSentAt>=100*NSEC_PER_MSEC){
        uint32_t xb,yb; memcpy(&xb,&x,4);memcpy(&yb,&y,4);xb=htonl(xb);yb=htonl(yb);
        uint8_t data[17];data[0]=visible;memcpy(data+1,&xb,4);memcpy(data+5,&yb,4);
        uint64_t stamp=CFSwapInt64HostToBig(now);memcpy(data+9,&stamp,8);
        if (![peer packet:4 data:[NSData dataWithBytes:data length:17]]) { if (self.cursorPeer==peer) self.cursorPeer=nil;return; }
        else {peer.hasCursorPosition=YES;peer.cursorVisible=visible;peer.cursorX=x;peer.cursorY=y;peer.cursorSentAt=now;}
        }
        // Coordinates take priority over the larger shape packet.
        NSData *image=self.cursorImagePayload;
        if(image && peer.cursorImagePayload!=image) {
            if(![peer packet:6 data:image]) { if(self.cursorPeer==peer)self.cursorPeer=nil;return; }
            peer.cursorImagePayload=image;
        }
    } });
    dispatch_resume(_cursorTimer);
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    _quitting = YES; [_timer invalidate]; [_cursorImageTimer invalidate]; [self stop:nil];
    if (_cursorTimer) { dispatch_source_cancel(_cursorTimer); _cursorTimer=nil; }
    if (_listener >= 0) { shutdown(_listener,SHUT_RDWR); close(_listener); _listener = -1; }
    if (_cursorListener >= 0) { shutdown(_cursorListener,SHUT_RDWR);close(_cursorListener);_cursorListener=-1; }
    if(_audioListener>=0){shutdown(_audioListener,SHUT_RDWR);close(_audioListener);_audioListener=-1;}
    if (_serial && _adbPath) [self adb:@[@"-s",_serial,@"reverse",@"--remove",@"tcp:28765"] error:nil];
    if (_serial && _adbPath) [self adb:@[@"-s",_serial,@"reverse",@"--remove",@"tcp:28766"] error:nil];
    if (_serial && _adbPath) [self adb:@[@"-s",_serial,@"reverse",@"--remove",@"tcp:28767"] error:nil];
    return NSTerminateNow;
}
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        // A second copy must not compete for USB ports or change the tablet's session token.
        NSString *identifier = NSBundle.mainBundle.bundleIdentifier;
        for (NSRunningApplication *other in [NSRunningApplication runningApplicationsWithBundleIdentifier:identifier]) {
            if (other.processIdentifier != NSProcessInfo.processInfo.processIdentifier && !other.terminated) {
                [other activateWithOptions:NSApplicationActivateAllWindows];
                return 0;
            }
        }
        NSApplication *application = NSApplication.sharedApplication; application.activationPolicy = NSApplicationActivationPolicyRegular;
        PDApp *delegate = [PDApp new]; application.delegate = delegate;
        [application run];
    }
    return 0;
}
