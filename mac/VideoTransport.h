#import <Foundation/Foundation.h>
#include <sys/socket.h>
#include <sys/uio.h>
#include <arpa/inet.h>
#include <errno.h>

// Only the capture queue mutates the window. Keep one replacement before
// compression. Dropping an already encoded P-frame would break its dependents.
@interface PDFrameWindow : NSObject
@property(nonatomic,readonly) NSUInteger inFlight;
@property(nonatomic,readonly) NSUInteger replaced;
- (id)offer:(id)sample;
- (id)complete;
- (void)clear;
@end
@implementation PDFrameWindow {
    id _latest;
}
- (id)offer:(id)sample {
    if (_inFlight < 2) { ++_inFlight; return sample; }
    if (_latest) ++_replaced;
    _latest = sample;
    return nil;
}
- (id)complete {
    if (!_inFlight) return nil;
    id next = _latest;
    _latest = nil;
    if (!next) --_inFlight;
    return next;
}
- (void)clear { _latest = nil; _inFlight = 0; }
@end

// Send the existing five-byte wire header and payload without assembling a
// second full packet. A short write can split either the header or payload.
static BOOL PDWritePacket(int fd, uint8_t type, NSData *data) {
    if (fd < 0 || data.length > UINT32_MAX) return NO;
    uint32_t length = htonl((uint32_t)data.length);
    uint8_t header[5] = { type };
    memcpy(header + 1, &length, 4);
    struct iovec v[2] = {{header, sizeof(header)}, {(void *)data.bytes, data.length}};
    struct msghdr message = {0};
    message.msg_iov = v;
    message.msg_iovlen = data.length ? 2 : 1;
    while (message.msg_iovlen) {
        ssize_t sent = sendmsg(fd, &message, 0);
        if (sent < 0 && errno == EINTR) continue;
        if (sent <= 0) return NO;
        while (sent > 0) {
            struct iovec *part = message.msg_iov;
            size_t n = MIN((size_t)sent, part->iov_len);
            part->iov_base = (uint8_t *)part->iov_base + n;
            part->iov_len -= n;
            sent -= n;
            if (!part->iov_len) { ++message.msg_iov; --message.msg_iovlen; }
        }
    }
    return YES;
}

// VideoToolbox's H.264 output uses length-prefixed NAL units. Convert to
// Annex B in one pass without modifying or retaining VideoToolbox storage.
static BOOL PDAppendNALs(NSMutableData *out, const uint8_t *bytes, size_t size, int header) {
    if (!bytes || !size || header < 1 || header > 4) return NO;
    static const uint8_t start[] = {0,0,0,1};
    while (size) {
        if (size < (size_t)header) return NO;
        uint32_t length = 0;
        for (int i = 0; i < header; i++) length = (length << 8) | *bytes++;
        size -= header;
        if (!length || length > size) return NO;
        [out appendBytes:start length:sizeof(start)];
        [out appendBytes:bytes length:length];
        bytes += length;
        size -= length;
    }
    return YES;
}
