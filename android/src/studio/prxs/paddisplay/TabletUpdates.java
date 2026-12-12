package studio.prxs.paddisplay;

import android.app.Activity;
import android.app.DownloadManager;
import android.content.*;
import android.net.Uri;
import android.os.Build;
import android.widget.*;
import java.util.concurrent.atomic.AtomicBoolean;

final class TabletUpdates {
    private final Activity activity;
    private String tr(String ko,String en){return PadStyle.local(activity,ko,en);}
    private final Button button;
    private final TextView status;
    private final String installed;
    private final SharedPreferences prefs;
    private boolean visible, busy;
    private long lastTap;
    private AtomicBoolean stopped;
    private final SharedPreferences.OnSharedPreferenceChangeListener changed=(p,key)->refresh();
    private final Runnable repeat=()->{if(visible)check(false);};

    TabletUpdates(Activity activity,Button button,TextView status,Switch automatic,String installed){
        this.activity=activity;this.button=button;this.status=status;this.installed=installed;
        prefs=TabletUpdater.prefs(activity);
        automatic.setChecked(TabletUpdater.enabled(activity));
        automatic.setOnCheckedChangeListener((b,on)->{
            prefs.edit().putBoolean("automatic",on).apply();
            if(!on && stopped!=null)stopped.set(true);
            UpdateJob.schedule(activity);
            refresh();
            if(on)check(false);
        });
        button.setOnClickListener(v->{
            long now=android.os.SystemClock.elapsedRealtime();
            if(lastTap>0 && now-lastTap<1800)return;
            lastTap=now;
            String version=prefs.getString("version","");
            if(ReleasePolicy.newer(version,installed)){
                if(Build.VERSION.SDK_INT<29){open(new Intent(Intent.ACTION_VIEW,Uri.parse(ReleasePolicy.url(version))));return;}
                if(TabletUpdater.ready(activity,version)){
                    open(new Intent(DownloadManager.ACTION_VIEW_DOWNLOADS));
                    return;
                }
            }
            check(true);
        });
        button.setOnLongClickListener(v->{check(true);return true;});
        refresh();
    }
    void resume(){
        visible=true;
        prefs.registerOnSharedPreferenceChangeListener(changed);
        UpdateJob.schedule(activity);refresh();check(false);
    }
    void pause(){
        visible=false;
        prefs.unregisterOnSharedPreferenceChangeListener(changed);
        button.removeCallbacks(repeat);
        if(stopped!=null)stopped.set(true);
    }
    private void open(Intent intent){
        try{activity.startActivity(intent);}
        catch(ActivityNotFoundException e){Toast.makeText(activity,tr("파일 앱에서 다운로드 폴더를 열어 주세요.","Open Downloads in your Files app."),Toast.LENGTH_LONG).show();}
    }
    private void refresh(){
        String version=prefs.getString("version","");
        boolean newer=ReleasePolicy.newer(version,installed);
        boolean enabled=TabletUpdater.enabled(activity);
        boolean failed=prefs.getBoolean("failed",false);
        button.setEnabled(!busy);
        if(busy){
            button.setText(tr("확인 중…","Checking…"));status.setText(tr("GitHub 정식 버전을 확인하고 있습니다.","Checking for a stable release on GitHub."));return;
        }
        if(newer && TabletUpdater.ready(activity,version)){
            button.setText(tr("다운로드 열기","Open Downloads"));
            status.setText(TabletUpdater.filename(version)+tr(" 파일을 눌러 설치하세요. 길게 누르면 다시 확인합니다."," is ready. Tap the file in Downloads to install."));
        }else if(newer){
            button.setText(tr("업데이트 받기","Download update"));
            status.setText("SidePad "+version+(failed?tr(" 다운로드를 재시도하세요."," could not be downloaded. Try again."):tr(" 버전을 사용할 수 있습니다."," is available.")));
        }else{
            button.setText(tr("업데이트 확인","Check for updates"));
            if(!enabled)status.setText(tr("자동 확인이 꺼져 있습니다.","Automatic checks are off."));
            else if(failed)status.setText(tr("네트워크에 연결되면 다시 확인합니다.","Will retry when connected."));
            else if(Build.VERSION.SDK_INT<29)status.setText(tr("연결 화면에서 새 버전을 확인합니다.","Checking for updates on this screen."));
            else status.setText((installed.equals(prefs.getString("checkedBuild",""))?tr("최신 버전  ·  ","Up to date  ·  "):"")+tr("Wi-Fi 등 데이터 요금이 없는 연결에서 자동 다운로드","Downloads on unmetered networks"));
        }
    }
    private void check(boolean manual){
        button.removeCallbacks(repeat);
        if(!visible || busy || (!manual && !TabletUpdater.enabled(activity)))return;
        boolean same=installed.equals(prefs.getString("checkedBuild",""));
        long checked=prefs.getLong("checked",0);
        boolean failed=prefs.getBoolean("failed",false);
        long now=System.currentTimeMillis();
        if(!manual && (same || failed) && !ReleasePolicy.due(now,checked,failed)){
            button.postDelayed(repeat,Math.max(1000,(failed?15:360)*60_000L-(now-checked)));
            return;
        }
        AtomicBoolean cancel=new AtomicBoolean();stopped=cancel;
        busy=true;refresh();
        Context app=activity.getApplicationContext();
        TabletUpdater.worker.execute(()->{
            boolean ok=TabletUpdater.check(app,manual,cancel::get);
            activity.runOnUiThread(()->{
                busy=false;
                if(!visible || activity.isDestroyed() || activity.isFinishing())return;
                refresh();
                if(manual && !cancel.get() && activity.hasWindowFocus()){
                    String version=prefs.getString("version","");
                    if(!ok)Toast.makeText(activity,tr("업데이트를 확인하지 못했습니다.","Could not check for updates."),Toast.LENGTH_SHORT).show();
                    else if(!ReleasePolicy.newer(version,installed))
                        Toast.makeText(activity,tr("최신 버전입니다.","SidePad is up to date."),Toast.LENGTH_SHORT).show();
                }
                if(TabletUpdater.enabled(activity))button.postDelayed(repeat,cancel.get()?1500:(ok?360:15)*60_000L);
            });
        });
    }
}
