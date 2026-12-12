#import "VideoTransport.h"
#import "ControlPacket.h"
#include <assert.h>
#include <unistd.h>
int main(void) {
    @autoreleasepool {
        PDFrameWindow *window = [PDFrameWindow new];
        assert([[window offer:@1] isEqual:@1]);
        assert([[window offer:@2] isEqual:@2]);
        for(int i=3; i<=1000; i++) assert(![window offer:@(i)]);
        assert(window.inFlight == 2 && window.replaced == 997);
        assert([[window complete] isEqual:@1000]); // No more capture callbacks on an idle desktop.
        assert(![window complete] && ![window complete] && !window.inFlight);
        [window offer:@1]; [window offer:@2]; [window offer:@3]; [window clear];
        assert(![window complete] && !window.inFlight);
        const uint8_t encoded[] = {0,0,0,2,0x65,1,0,0,0,1,0x41};
        const uint8_t annex[] = {0,0,0,1,0x65,1,0,0,0,1,0x41};
        NSMutableData *output = [NSMutableData data];
        assert(PDAppendNALs(output,encoded,sizeof(encoded),4));
        assert(output.length == sizeof(annex) && !memcmp(output.bytes,annex,sizeof(annex)));
        assert(!PDAppendNALs(output,encoded,5,4));
        assert(!PDAppendNALs(output,encoded,7,4));
        assert(!PDAppendNALs(output,encoded,1,0));
        int fd[2];
        assert(!socketpair(AF_UNIX,SOCK_STREAM,0,fd));
        int capacity = 4096;
        assert(!setsockopt(fd[0],SOL_SOCKET,SO_SNDBUF,&capacity,sizeof(capacity)));
        NSMutableData *payload = [NSMutableData dataWithLength:2*1024*1024];
        arc4random_buf(payload.mutableBytes,payload.length);
        int sender = fd[0];
        dispatch_group_t group = dispatch_group_create();
        dispatch_group_async(group,dispatch_get_global_queue(QOS_CLASS_DEFAULT,0),^{
            assert(PDWritePacket(sender,2,payload));
            assert(PDWritePacket(sender,10,[NSData data]));
            close(sender);
        });
        uint8_t header[5];
        assert(PDRead(fd[1],header,5) && header[0]==2 && header[1]==0 && header[2]==32 && !header[3] && !header[4]);
        NSMutableData *bytes = [NSMutableData dataWithLength:payload.length];
        assert(PDRead(fd[1],bytes.mutableBytes,bytes.length) && [payload isEqualToData:bytes]);
        assert(PDRead(fd[1],header,5) && header[0]==10 && !header[1] && !header[2] && !header[3] && !header[4]);
        close(fd[1]);
        dispatch_group_wait(group,DISPATCH_TIME_FOREVER);
        puts("Latest capture, bounded encodes, H.264 conversion and vectored writes passed");
    }
}
