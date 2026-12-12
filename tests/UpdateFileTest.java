package studio.prxs.paddisplay;

import java.io.*;
import java.util.Arrays;

public final class UpdateFileTest {
    private static final String digest="sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
    static void check(boolean state){if(!state)throw new AssertionError();}
    static void expectFailure(byte[] data,long size,String hash,boolean cancel) throws Exception {
        try{
            UpdateFile.copyVerified(new ByteArrayInputStream(data),new ByteArrayOutputStream(),size,hash,()->cancel);
            throw new AssertionError();
        }catch(IOException expected){}
    }
    public static void main(String[] args)throws Exception{
        byte[] data={97,98,99},other={98,98,98};
        ByteArrayOutputStream out=new ByteArrayOutputStream();
        UpdateFile.copyVerified(new ByteArrayInputStream(data),out,3,digest,()->false);
        check(Arrays.equals(data,out.toByteArray()));
        expectFailure(data,3,digest,true);expectFailure(data,2,digest,false);expectFailure(data,4,digest,false);
        expectFailure(other,3,digest,false);expectFailure(data,3,"sha256:not-a-digest",false);
        check(UpdateFile.matches("app","app","1.15","1.15",19,20,data,data));
        check(!UpdateFile.matches("app","other","1.15","1.15",19,20,data,data));
        check(!UpdateFile.matches("app","app","1.15","1.16",19,20,data,data));
        check(!UpdateFile.matches("app","app","1.15","1.15",20,20,data,data));
        check(!UpdateFile.matches("app","app","1.15","1.15",20,19,data,data));
        check(!UpdateFile.matches("app","app","1.15","1.15",19,20,data,other));
        check(!UpdateFile.matches("app","app","1.15","1.15",19,20,null,null));
        System.out.println("Verified APK size, digest, signer, identity, upgrade only, cancellation and corruption handling");
    }
}
