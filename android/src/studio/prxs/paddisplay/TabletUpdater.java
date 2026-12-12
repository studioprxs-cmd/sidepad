package studio.prxs.paddisplay;

import android.content.*;
import android.content.pm.*;
import android.net.*;
import android.os.Build;
import android.provider.MediaStore;
import android.util.Log;
import java.io.*;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.*;
import java.util.function.BooleanSupplier;
import javax.net.ssl.HttpsURLConnection;
import org.json.*;

final class TabletUpdater {
    static final ExecutorService worker=Executors.newSingleThreadExecutor(r->new Thread(r,"SidePad-Updates"));
    static final String TAG="SidePad-Update";
    static final String MIME="application/vnd.android.package-archive";
    static volatile boolean displaying;
    static SharedPreferences prefs(Context c){return c.getSharedPreferences("sidepad-updates",0);}
    static boolean enabled(Context c){return prefs(c).getBoolean("automatic",true);}
    static boolean unmetered(Context c){
        ConnectivityManager m=c.getSystemService(ConnectivityManager.class);
        return m!=null && m.getActiveNetwork()!=null && !m.isActiveNetworkMetered();
    }
    static String installed(Context c){
        try{return c.getPackageManager().getPackageInfo(c.getPackageName(),0).versionName;}
        catch(PackageManager.NameNotFoundException e){return "";}
    }
    static String filename(String version){return "SidePad-"+version+".apk";}
    static boolean ready(Context c,String version){
        SharedPreferences p=prefs(c);
        return version.equals(p.getString("saved",null)) && !p.getString("uri","").isEmpty();
    }
    private static boolean exists(Context c,String version){
        if(!ready(c,version))return false;
        Uri uri=Uri.parse(prefs(c).getString("uri",""));
        try(android.os.ParcelFileDescriptor file=c.getContentResolver().openFileDescriptor(uri,"r")){
            return file!=null && file.getStatSize()==prefs(c).getLong("size",0);
        }catch(Exception missing){return false;}
    }

    static final class Release {
        final String version,digest;
        final long size;
        Release(String version,long size,String digest){this.version=version;this.size=size;this.digest=digest;}
    }
    private static HttpsURLConnection open(String url,boolean redirects) throws Exception {
        HttpsURLConnection r=(HttpsURLConnection)new URL(url).openConnection();
        r.setConnectTimeout(7000);r.setReadTimeout(12000);r.setUseCaches(false);
        r.setInstanceFollowRedirects(redirects);r.setRequestProperty("User-Agent","SidePad-Android");
        r.setRequestProperty("Accept",redirects?"application/octet-stream":"application/vnd.github+json");
        return r;
    }
    static Release latest() throws Exception {
        HttpsURLConnection r=open(ReleasePolicy.LATEST,false);
        try {
            if(r.getResponseCode()!=200)throw new IOException("Release unavailable");
            ByteArrayOutputStream bytes=new ByteArrayOutputStream();
            try(InputStream stream=r.getInputStream()){
                byte[] chunk=new byte[8192];
                for(int n;(n=stream.read(chunk))!=-1;){
                    if(bytes.size()+n>1024*1024)throw new IOException();
                    bytes.write(chunk,0,n);
                }
            }
            JSONObject release=new JSONObject(bytes.toString(StandardCharsets.UTF_8.name()));
            String tag=release.getString("tag_name");
            JSONArray assets=release.getJSONArray("assets");
            for(int i=0;i<assets.length();i++){
                JSONObject asset=assets.getJSONObject(i);
                if(ReleasePolicy.valid(tag,release.getBoolean("draft"),release.getBoolean("prerelease"),
                    asset.optString("name"),asset.optString("state"),asset.optLong("size"),
                    asset.optString("digest"),asset.optString("browser_download_url")))
                    return new Release(tag.substring(1),asset.getLong("size"),asset.getString("digest"));
            }
            throw new IOException("No stable APK");
        }finally{r.disconnect();}
    }

    // Manual requests can use a metered network. Automatic downloads stop
    // when the user disables them, changes network or starts displaying video.
    static boolean check(Context c,boolean manual,BooleanSupplier stopped){
        SharedPreferences p=prefs(c);
        BooleanSupplier cancel=()->stopped.getAsBoolean() || displaying || (!manual && !enabled(c));
        if(cancel.getAsBoolean())return false;
        String installed=installed(c);
        try{
            Release r=latest();
            if(cancel.getAsBoolean())return false;
            boolean newer=ReleasePolicy.newer(r.version,installed);
            boolean saved=newer && r.digest.equals(p.getString("digest","")) && exists(c,r.version);
            SharedPreferences.Editor e=p.edit().putString("version",r.version);
            if(!saved)e.remove("saved").remove("uri").remove("digest").remove("size");
            e.apply();
            if(newer && !saved && Build.VERSION.SDK_INT>=29 && (manual || unmetered(c))){
                final android.net.ConnectivityManager network=c.getSystemService(android.net.ConnectivityManager.class);
                final android.net.Network initial=network.getActiveNetwork();
                final long[] nextCheck={0};
                download(c,r,()->cancel.getAsBoolean() || (!manual && networkChanged(c,network,initial,nextCheck)));
                saved=true;
            }
            if(cancel.getAsBoolean())return false;
            p.edit().putLong("checked",System.currentTimeMillis()).putBoolean("failed",false)
                .putString("checkedBuild",installed).apply();
            Log.i(TAG,"installed="+installed+" latest="+r.version+" saved="+saved+" manual="+manual);
            return true;
        }catch(Exception e){
            if(!cancel.getAsBoolean()){
                p.edit().putLong("checked",System.currentTimeMillis()).putBoolean("failed",true).apply();
                Log.w(TAG,"update check failed: "+e.getClass().getSimpleName());
            }
            return false;
        }
    }
    private static boolean networkChanged(Context c,ConnectivityManager manager,Network initial,long[] nextCheck){
        long now=android.os.SystemClock.elapsedRealtime();
        if(now<nextCheck[0])return false;
        nextCheck[0]=now+250;
        return initial==null || !initial.equals(manager.getActiveNetwork()) || !unmetered(c);
    }
    private static byte[] signer(PackageInfo info){
        if(info==null || info.signingInfo==null)return null;
        Signature[] s=info.signingInfo.getApkContentsSigners();
        return s!=null && s.length==1?s[0].toByteArray():null;
    }
    static void verifyPackage(Context c,File apk,String version) throws Exception {
        PackageManager pm=c.getPackageManager();
        PackageInfo current=pm.getPackageInfo(c.getPackageName(),PackageManager.GET_SIGNING_CERTIFICATES);
        PackageInfo next=pm.getPackageArchiveInfo(apk.getAbsolutePath(),PackageManager.GET_SIGNING_CERTIFICATES);
        if(next==null || !UpdateFile.matches(current.packageName,next.packageName,version,next.versionName,
            current.getLongVersionCode(),next.getLongVersionCode(),signer(current),signer(next)))
            throw new IOException("Incompatible APK");
    }
    private static void download(Context c,Release r,BooleanSupplier stop) throws Exception {
        if(stop.getAsBoolean())throw new InterruptedIOException();
        File file=new File(c.getCacheDir(),"sidepad-candidate.apk");
        HttpsURLConnection request=open(ReleasePolicy.url(r.version),true);
        try{
            if(request.getResponseCode()!=200 || !"https".equals(request.getURL().getProtocol()))
                throw new IOException("APK unavailable");
            try(InputStream in=request.getInputStream();FileOutputStream out=new FileOutputStream(file)){
                UpdateFile.copyVerified(in,out,r.size,r.digest,stop);
            }
            verifyPackage(c,file,r.version);
            if(stop.getAsBoolean())throw new InterruptedIOException();
            publishDownload(c,r,file,stop);
        }finally{request.disconnect();if(file.exists() && !file.delete())Log.w(TAG,"Temporary file cleanup deferred");}
    }
    // Only publish the verified file to Downloads. No installation privileges.
    private static void publishDownload(Context c,Release r,File file,BooleanSupplier stop) throws Exception {
        ContentResolver resolver=c.getContentResolver();
        ContentValues values=new ContentValues();
        values.put(MediaStore.MediaColumns.DISPLAY_NAME,filename(r.version));
        values.put(MediaStore.MediaColumns.MIME_TYPE,MIME);
        values.put(MediaStore.MediaColumns.IS_PENDING,1);
        Uri uri=resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI,values);
        if(uri==null)throw new IOException();
        boolean success=false;
        try{
            try(InputStream input=new FileInputStream(file);OutputStream out=resolver.openOutputStream(uri,"w")){
                if(out==null)throw new IOException();
                UpdateFile.copyVerified(input,out,r.size,r.digest,stop);
            }
            if(stop.getAsBoolean())throw new InterruptedIOException();
            values.clear();values.put(MediaStore.MediaColumns.IS_PENDING,0);
            if(resolver.update(uri,values,null,null)!=1)throw new IOException();
            success=true;
            prefs(c).edit().putString("saved",r.version).putString("uri",uri.toString())
                .putString("digest",r.digest).putLong("size",r.size).apply();
        }finally{if(!success)resolver.delete(uri,null,null);}
    }
}
