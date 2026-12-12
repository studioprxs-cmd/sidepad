package studio.prxs.paddisplay;

import java.io.*;
import java.security.MessageDigest;
import java.util.Arrays;
import java.util.function.BooleanSupplier;

final class UpdateFile {
    static void copyVerified(InputStream in, OutputStream out, long size, String digest,
                             BooleanSupplier cancel) throws Exception {
        if (size < 1 || size > 100L*1024*1024 || digest == null || !digest.matches("sha256:[0-9a-f]{64}"))
            throw new IOException("Invalid asset");
        MessageDigest hash = MessageDigest.getInstance("SHA-256");
        byte[] chunk = new byte[65536];
        long total = 0;
        for (int n; (n=in.read(chunk)) != -1;) {
            if (cancel.getAsBoolean()) throw new InterruptedIOException();
            if ((total+=n) > size) throw new IOException("Excess data");
            hash.update(chunk,0,n);
            out.write(chunk,0,n);
        }
        if (total != size) throw new IOException("Truncated APK");
        byte[] expected = new byte[32];
        for (int i=0; i<32; i++) expected[i]=(byte)Integer.parseInt(digest.substring(7+i*2,9+i*2),16);
        if (!MessageDigest.isEqual(hash.digest(),expected)) throw new IOException("Digest mismatch");
    }
    static boolean matches(String app, String actualApp, String release, String actualVersion,
            long installed, long next, byte[] signer, byte[] actualSigner) {
        return app.equals(actualApp) && release.equals(actualVersion) && next > installed
            && signer != null && signer.length > 0 && Arrays.equals(signer,actualSigner);
    }
}
