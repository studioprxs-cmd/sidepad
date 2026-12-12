package studio.prxs.paddisplay;

import java.io.*;

public final class VideoBufferTest {
    private static void check(boolean passed) { if (!passed) throw new AssertionError(); }
    public static void main(String[] args) throws IOException {
        AirPlayDrain drain = new AirPlayDrain();
        check(drain.delayMs(false,0) == -1 && drain.delayMs(true,0) == 2);
        drain.submitted(1000);
        drain.submitted(2000);
        drain.output();
        check(drain.delayMs(false,3000) == 2);
        check(drain.delayMs(false,60_000_000L) == 8);
        check(drain.delayMs(false,500_000_000L) == 50);
        drain.output();
        check(drain.delayMs(false,510_000_000L) == -1);
        drain.submitted(520_000_000L);
        drain.reset();
        check(drain.delayMs(false,530_000_000L) == -1);
        VideoPacketBuffer packets = new VideoPacketBuffer();
        byte[] stream = new byte[65540];
        stream[65535]=23; stream[65536]=52; stream[65539]=42;
        DataInputStream in = new DataInputStream(new ByteArrayInputStream(stream));
        byte[] first=packets.read(in,65536);
        check(first.length==65536 && first[65535]==23);
        byte[] next=packets.read(in,4);
        check(first==next && next[0]==52 && next[3]==42);
        for(int size : new int[]{0,-1,8388609,4}) {
            try { packets.read(in,size); throw new AssertionError(); }
            catch(IOException expected) {}
        }
        System.out.println("USB reuse, packet lengths, final-frame drain and idle suspension passed");
    }
}
