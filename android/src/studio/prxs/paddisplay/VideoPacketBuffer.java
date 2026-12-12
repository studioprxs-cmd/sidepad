package studio.prxs.paddisplay;

import java.io.DataInputStream;
import java.io.IOException;

// The USB reader owns the array. A decoder input buffer takes its own copy
// before the next read. Never interpret the unused tail of a smaller packet.
final class VideoPacketBuffer {
    private static final int LIMIT = 8 * 1024 * 1024;
    private byte[] storage = new byte[32 * 1024];

    byte[] read(DataInputStream input, int length) throws IOException {
        if (length < 1 || length > LIMIT) throw new IOException("잘못된 영상 패킷");
        if (length > storage.length) {
            storage = new byte[Integer.highestOneBit(length - 1) << 1];
        }
        input.readFully(storage, 0, length);
        return storage;
    }
}
