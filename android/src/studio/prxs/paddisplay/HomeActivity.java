package studio.prxs.paddisplay;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.os.Bundle;
import android.view.Gravity;
import android.view.View;
import android.widget.*;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import static studio.prxs.paddisplay.PadStyle.*;

public final class HomeActivity extends Activity {
    private TabletUpdates updates;
    private PadStyle ui;
    private String tr(String ko,String en){return PadStyle.local(this,ko,en);}
    @Override protected void onResume(){super.onResume();updates.resume();}
    @Override protected void onPause(){updates.pause();super.onPause();}
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        ui=new PadStyle(this);
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_FULLSCREEN
            | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
        int width=getResources().getConfiguration().screenWidthDp;
        boolean wide=width>=710 && getResources().getConfiguration().fontScale<=1.45f;
        int inset=width<600?20:42;
        int maxWidth=Math.max(1,Math.min(1120,width-2*inset));
        FrameLayout background=new FrameLayout(this);ui.canvas(background);
        ScrollView scroll=new ScrollView(this);
        scroll.setFillViewport(true);scroll.setVerticalScrollBarEnabled(false);
        background.addView(scroll,new FrameLayout.LayoutParams(-1,-1));
        LinearLayout box=ui.column();box.setGravity(Gravity.CENTER_VERTICAL);
        box.setPadding(ui.dp(inset),ui.dp(30),ui.dp(inset),ui.dp(30));
        scroll.addView(box,new FrameLayout.LayoutParams(ui.dp(maxWidth+inset*2),-2,Gravity.CENTER_HORIZONTAL));
        String version=TabletUpdater.installed(this);
        LinearLayout header=ui.brand(version);ui.spring(header);
        Button licenses=ui.action(tr("라이선스","Licenses"),false);
        licenses.setOnClickListener(v->showLicenses());header.addView(licenses);
        box.addView(header);ui.space(box,wide?36:22);
        box.addView(ui.label(tr("어떻게 연결할까요?","How would you like to connect?"),wide?33:27,INK,true));
        ui.space(box,8);
        box.addView(ui.label(tr("패드를 보조 모니터로 쓰거나 다른 기기의 화면을 띄우세요.","Use your tablet as a second display or mirror another screen."),16,MUTED,false));
        ui.space(box,24);
        LinearLayout choices=wide?ui.row():ui.column();
        choices.setBaselineAligned(false);
        for(int i=0;i<2;i++){
            if(i==1)ui.space(choices,18);
            choices.addView(mode(i==1,wide),wide?new LinearLayout.LayoutParams(0,-2,1):
                    new LinearLayout.LayoutParams(-1,-2));
        }
        box.addView(choices,-1,-2);ui.space(box,22);
        LinearLayout bar=wide?ui.row():ui.column();
        bar.setBackground(ui.fill(0xff15243a,0xff181e35,20,0x28c5defd));
        bar.setPadding(ui.dp(22),ui.dp(15),ui.dp(20),ui.dp(15));
        LinearLayout copy=ui.column();
        copy.addView(ui.label(tr("자동 업데이트","Automatic updates"),16,INK,true));ui.space(copy,5);
        TextView status=ui.label("",13,MUTED,false);
        copy.addView(status);bar.addView(copy,wide?new LinearLayout.LayoutParams(0,-2,1):
            new LinearLayout.LayoutParams(-1,-2));
        ui.space(bar,12);
        LinearLayout controls=ui.row();
        Switch automatic=new Switch(this);automatic.setShowText(false);
        automatic.setContentDescription(tr("자동 업데이트","Automatic updates"));automatic.setMinHeight(ui.dp(48));
        automatic.setThumbTintList(new android.content.res.ColorStateList(
            new int[][]{new int[]{android.R.attr.state_checked},new int[]{}},new int[]{BLUE,MUTED}));
        automatic.setTrackTintList(new android.content.res.ColorStateList(
            new int[][]{new int[]{android.R.attr.state_checked},new int[]{}},new int[]{0xff30628a,0xff435371}));
        controls.addView(automatic);if(wide)ui.space(controls,18);else ui.spring(controls);
        Button check=ui.action(tr("업데이트 확인","Check for updates"),false);
        controls.addView(check);bar.addView(controls,wide?-2:-1,-2);box.addView(bar);
        updates=new TabletUpdates(this,check,status,automatic,version);
        setContentView(background);
    }
    private View mode(boolean air, boolean wide){
        LinearLayout card=ui.column();
        card.setPadding(ui.dp(26),ui.dp(20),ui.dp(26),ui.dp(26));
        int accent=air?LILAC:BLUE;
        ui.touch(card,air?ui.fill(0xff2e2656,0xff1b1937,25,0x657c66c1):
            ui.fill(0xff123759,0xff101f39,25,0x655cabf0));
        LinearLayout tag=ui.row();
        TextView kind=ui.label(air?"Wi-Fi  ·  AirPlay":"USB-C",13,accent,true);
        kind.setBackground(ui.fill(0x11ffffff,0x0cffffff,10,0x22ffffff));
        kind.setPadding(ui.dp(11),ui.dp(6),ui.dp(11),ui.dp(6));
        tag.addView(kind);ui.spring(tag);
        TextView arrow=ui.label("↗",24,accent,false);
        arrow.setGravity(Gravity.CENTER);tag.addView(arrow,ui.dp(34),ui.dp(34));card.addView(tag);
        card.addView(new Artwork(this,air),-1,ui.dp(wide?177:114));ui.space(card,12);
        String title=air?tr("무선 미러링","Wireless mirroring"):tr("Mac USB 모니터","Mac display");
        String description=air?tr("Mac · 아이폰의 화면과 소리를 무선으로","Stream video and audio from your Mac or iPhone."):tr("Mac 화면 확장과 복제, 펜과 터치까지","Extend or mirror your Mac with touch and pen input.");
        card.addView(ui.label(title,24,INK,true));ui.space(card,7);
        TextView detail=ui.label(description,15,MUTED,false);
        if(wide && getResources().getConfiguration().screenWidthDp<1040)detail.setMinLines(2);
        card.addView(detail);
        card.setContentDescription(title+". "+description+". "+kind.getText());
        card.setOnClickListener(v->startActivity(new Intent(this,air?AirPlayActivity.class:MainActivity.class)));
        return card;
    }
    private void showLicenses() {
        try(InputStream input=getAssets().open("airplay-notices.txt")) {
            ByteArrayOutputStream bytes=new ByteArrayOutputStream();byte[] b=new byte[4096];int n;
            while((n=input.read(b))!=-1)bytes.write(b,0,n);
            TextView v=ui.label(bytes.toString(StandardCharsets.UTF_8.name()),13,INK,false);
            v.setPadding(ui.dp(24),ui.dp(12),ui.dp(24),ui.dp(12));v.setBackgroundColor(0xff101a2d);
            ScrollView scroll=new ScrollView(this);scroll.addView(v);
            new AlertDialog.Builder(this).setTitle(tr("오픈소스 라이선스","Open source licenses")).setView(scroll).setPositiveButton(tr("닫기","Close"),null).show();
        } catch(Exception e) {new AlertDialog.Builder(this).setMessage(tr("라이선스를 읽지 못했습니다.","Unable to load licenses.")).setPositiveButton(tr("닫기","Close"),null).show();}
    }
}
