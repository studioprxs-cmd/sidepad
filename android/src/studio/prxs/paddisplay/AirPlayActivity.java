package studio.prxs.paddisplay;

import android.app.Activity;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Typeface;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.view.Gravity;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

/** Visible-only receiver: leaving the activity withdraws discovery and stops native sockets/audio. */
public final class AirPlayActivity extends Activity implements SurfaceHolder.Callback {
    private String tr(String ko,String en){return PadStyle.local(this,ko,en);}
    private final Handler ui=new Handler(Looper.getMainLooper());
    private SurfaceView surface;
    private FrameLayout root;
    private View panel;
    private TextView code,step;
    private TextView heading,details;
    private boolean resumed,hasSurface;
    private int width=16,height=9;
    private String receiverName="SidePad";
    private String pairingCode="";
    private boolean advertised, streaming;
    private AirPlaySession session;
    private ConnectivityManager connectivity;
    private volatile Network observedNetwork;
    private final ConnectivityManager.NetworkCallback networkChanges=new ConnectivityManager.NetworkCallback(){
        @Override public void onLost(Network n){if(n.equals(observedNetwork)){observedNetwork=null;networkChanged();}}
        @Override public void onAvailable(Network n){if(!n.equals(observedNetwork)){observedNetwork=n;networkChanged();}}
    };
    private final Runnable restart=()->{if(resumed){stopReceiver();startIfReady();}};
    private void networkChanged(){ui.post(()->{ui.removeCallbacks(restart);ui.postDelayed(restart,700);});}
    @Override public void onCreate(Bundle state){
        super.onCreate(state);
        setVolumeControlStream(android.media.AudioManager.STREAM_MUSIC);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_FULLSCREEN|View.SYSTEM_UI_FLAG_HIDE_NAVIGATION|View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY|View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN|View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION|View.SYSTEM_UI_FLAG_LAYOUT_STABLE);
        root=new FrameLayout(this);root.setBackgroundColor(Color.BLACK);
        surface=new SurfaceView(this);surface.getHolder().addCallback(this);root.addView(surface,new FrameLayout.LayoutParams(-1,-1,Gravity.CENTER));
        root.addOnLayoutChangeListener((v,l,t,r,b,ol,ot,or,ob)->fit());
        PadStyle style=new PadStyle(this);
        FrameLayout backdrop=new FrameLayout(this);style.canvas(backdrop);
        android.widget.ScrollView scroll=new android.widget.ScrollView(this);
        scroll.setFillViewport(true);scroll.setVerticalScrollBarEnabled(false);
        backdrop.addView(scroll,new FrameLayout.LayoutParams(-1,-1));
        LinearLayout box=style.column();box.setGravity(Gravity.CENTER);
        box.setPadding(dp(24),dp(24),dp(24),dp(24));
        scroll.addView(box,new FrameLayout.LayoutParams(-1,-2));
        boolean compact=getResources().getConfiguration().screenHeightDp<580;
        LinearLayout card=style.column();card.setGravity(Gravity.CENTER);
        card.setPadding(dp(24),dp(compact?18:32),dp(24),dp(compact?18:32));
        card.setBackground(style.fill(0xff242248,0xff131d34,30,0x557f82df));
        step=style.label("AirPlay",15,PadStyle.LILAC,true);card.addView(step);
        card.addView(new PadStyle.Artwork(this,true),-1,dp(compact?78:148));
        heading=style.label("",compact?24:32,PadStyle.INK,true);
        heading.setGravity(Gravity.CENTER);card.addView(heading);style.space(card,12);
        code=style.label("",compact?36:48,PadStyle.BLUE,true);
        code.setTypeface(Typeface.MONOSPACE,Typeface.BOLD);code.setLetterSpacing(.15f);
        code.setPadding(dp(28),dp(6),dp(18),dp(6));code.setBackground(style.fill(0xff122038,0xff10192e,16,0x5574deff));
        card.addView(code);
        details=style.label("",compact?14:17,PadStyle.MUTED,false);
        details.setGravity(Gravity.CENTER);details.setLineSpacing(dp(5),1);
        details.setPadding(0,dp(14),0,dp(20));card.addView(details);
        LinearLayout buttons=getResources().getConfiguration().screenWidthDp<530?style.column():style.row();
        buttons.setGravity(Gravity.CENTER);
        Button modes=style.action(tr("연결 방식","Back"),false);modes.setOnClickListener(v->onBackPressed());buttons.addView(modes);
        style.space(buttons,10);
        Button wifi=style.action(tr("Wi-Fi 설정","Wi-Fi settings"),false);wifi.setOnClickListener(v->startActivity(new Intent(Settings.ACTION_WIFI_SETTINGS)));buttons.addView(wifi);
        style.space(buttons,10);
        Button retry=style.action(tr("다시 시도","Retry"),true);retry.setOnClickListener(v->{stopReceiver();startIfReady();});buttons.addView(retry);
        card.addView(buttons);
        int maxWidth=Math.min(dp(810),getResources().getDisplayMetrics().widthPixels-dp(48));
        box.addView(card,new LinearLayout.LayoutParams(maxWidth,-2));
        panel=backdrop;root.addView(panel,new FrameLayout.LayoutParams(-1,-1));setContentView(root);
        connectivity=(ConnectivityManager)getSystemService(CONNECTIVITY_SERVICE);
        show(tr("Mac · 아이폰 화면 미러링","Wireless mirroring"),tr("AirPlay 수신기를 시작하고 있습니다.","Starting the AirPlay receiver."));
    }
    @Override protected void onResume(){super.onResume(); TabletUpdater.displaying=true; UpdateJob.schedule(this);resumed=true;observedNetwork=connectivity.getActiveNetwork();connectivity.registerDefaultNetworkCallback(networkChanges);startIfReady();}
    @Override protected void onPause(){resumed=false;ui.removeCallbacks(restart);try{connectivity.unregisterNetworkCallback(networkChanges);}catch(RuntimeException ignored){}stopReceiver();TabletUpdater.displaying=false; super.onPause();}
    @Override protected void onDestroy(){ui.removeCallbacksAndMessages(null);super.onDestroy();}
    @Override public void onBackPressed(){stopReceiver();startActivity(new Intent(this,HomeActivity.class).putExtra("choose",true));finish();}
    @Override public void surfaceCreated(SurfaceHolder holder){hasSurface=true;startIfReady();}
    @Override public void surfaceChanged(SurfaceHolder holder,int format,int w,int h){}
    @Override public void surfaceDestroyed(SurfaceHolder holder){hasSurface=false;stopReceiver();}
    private boolean networkReady(){
        NetworkCapabilities c=connectivity.getNetworkCapabilities(connectivity.getActiveNetwork());
        return c!=null && (c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)||c.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET));
    }
    private void startIfReady(){
        if(!resumed || !hasSurface || session!=null)return;
        if(!networkReady()){show(tr("Wi-Fi에 연결해 주세요","Connect to Wi-Fi"),tr("Mac 또는 아이폰과 패드를 같은 네트워크에 연결한 뒤 ‘다시 시도’를 누르세요.","Connect both devices to the same network and tap Retry."));return;}
        show(tr("AirPlay 준비 중","Preparing AirPlay"),tr("패드 이름과 연결 코드를 준비하고 있습니다.","Getting your device name and code."));
        advertised=false; streaming=false; pairingCode="";
        final AirPlaySession[] owner=new AirPlaySession[1];
        AirPlaySession.Listener listener=new AirPlaySession.Listener(){
            private void post(Runnable task){ui.post(()->{if(resumed && session==owner[0])task.run();});}
            public void ready(String name){post(()->{receiverName=name;advertised=true;waitingScreen();});}
            public void pin(String code){post(()->{pairingCode=code;waitingScreen();});}
            public void waiting(){post(()->{streaming=false;waitingScreen();});}
            public void size(int w,int h){post(()->{width=w;height=h;fit();});}
            public void rendered(){post(()->{streaming=true;panel.setVisibility(View.GONE);});}
            public void error(String message){post(()->show(tr("연결을 확인해 주세요","Check your connection"),message));}
        };
        session=owner[0]=new AirPlaySession(this,surface.getHolder().getSurface(),listener);session.start();
    }
    private void stopReceiver(){AirPlaySession old=session;session=null;if(old!=null)old.close();}
    private void waitingScreen(){
        if(!advertised || streaming)return;
        show(receiverName,tr("Mac 또는 아이폰 제어 센터에서 ‘화면 미러링’을 열고 위 기기를 선택하세요.\n","Open Screen Mirroring in Control Center on your Mac or iPhone and choose this device.\n")
            +tr("암호를 요청하면 위 4자리를 입력하세요. Mac의 ‘암호 기억’은 꺼 두세요.","Enter the code above if prompted. Leave Remember Password off on Mac."));
        step.setText(tr("AirPlay   ·   연결 대기 중","AirPlay   ·   Ready to connect"));
        code.setText(pairingCode);
        code.setContentDescription(tr("연결 코드  ","Pairing code  ")+pairingCode);
        code.setVisibility(pairingCode.isEmpty()?View.GONE:View.VISIBLE);
    }
    private void show(String title,String message){
        step.setText("AirPlay");
        code.setVisibility(View.GONE);code.setText("");code.setContentDescription(null);
        heading.setText(title);details.setText(message);panel.setVisibility(View.VISIBLE);
    }
    private void fit(){
        if(root.getWidth()==0 || root.getHeight()==0 || width<1 || height<1)return;
        int w=root.getWidth(),h=Math.round(w*(float)height/width);
        if(h>root.getHeight()){h=root.getHeight();w=Math.round(h*(float)width/height);}
        FrameLayout.LayoutParams p=(FrameLayout.LayoutParams)surface.getLayoutParams();
        if(p.width!=w || p.height!=h)surface.setLayoutParams(new FrameLayout.LayoutParams(w,h,Gravity.CENTER));
    }
    private int dp(int n){return Math.round(n*getResources().getDisplayMetrics().density);}
}
