package studio.prxs.paddisplay;

import android.content.Context;
import android.graphics.*;
import android.graphics.drawable.*;
import android.util.TypedValue;
import android.view.*;
import android.widget.*;

/** Lightweight native drawing. No animation, downloaded imagery or rendering loop. */
final class PadStyle {
    static final int INK=0xfff5f8ff, MUTED=0xffb4c4dc, BLUE=0xff74deff, LILAC=0xffcfb4ff;
    static String local(Context context,String ko,String en){
        return "en".equals(context.getResources().getConfiguration().getLocales().get(0).getLanguage())?en:ko;
    }
    final Context context;
    PadStyle(Context context){this.context=context;}
    int dp(float value){return Math.round(value*context.getResources().getDisplayMetrics().density);}
    GradientDrawable fill(int a,int b,float radius,int line){
        GradientDrawable g=new GradientDrawable(GradientDrawable.Orientation.TL_BR,new int[]{a,b});
        g.setCornerRadius(dp(radius));
        if(line!=0)g.setStroke(Math.max(1,dp(.65f)),line);
        return g;
    }
    void canvas(View v){
        v.setBackground(new GradientDrawable(GradientDrawable.Orientation.TL_BR,
            new int[]{0xff0e1c33,0xff091120,0xff101126}));
        v.setOnApplyWindowInsetsListener((view,insets)->{
            view.setPadding(insets.getSystemWindowInsetLeft(),insets.getSystemWindowInsetTop(),
                insets.getSystemWindowInsetRight(),insets.getSystemWindowInsetBottom());
            return insets;
        });
    }
    LinearLayout row(){
        LinearLayout l=new LinearLayout(context);
        l.setOrientation(LinearLayout.HORIZONTAL);l.setGravity(Gravity.CENTER_VERTICAL);return l;
    }
    LinearLayout column(){
        LinearLayout l=new LinearLayout(context);l.setOrientation(LinearLayout.VERTICAL);return l;
    }
    TextView label(String value,float sp,int color,boolean bold){
        TextView v=new TextView(context);v.setText(value);v.setTextColor(color);
        v.setTextSize(TypedValue.COMPLEX_UNIT_SP,sp);v.setIncludeFontPadding(false);
        v.setTypeface(Typeface.create(bold?"sans-serif-medium":"sans-serif",bold?Typeface.BOLD:Typeface.NORMAL));
        v.setLetterSpacing(-.015f);v.setLineSpacing(dp(3),1);
        return v;
    }
    void space(LinearLayout l,int pixels){
        if(l.getOrientation()==LinearLayout.VERTICAL)l.addView(new Space(context),1,dp(pixels));
        else l.addView(new Space(context),dp(pixels),1);
    }
    void spring(LinearLayout l){l.addView(new Space(context),new LinearLayout.LayoutParams(0,1,1));}
    void touch(View v,GradientDrawable g){
        StateListDrawable states=new StateListDrawable();
        states.addState(new int[]{android.R.attr.state_focused},
            fill(0xff244464,0xff243357,24,BLUE));
        states.addState(new int[]{},g);
        v.setBackground(new RippleDrawable(android.content.res.ColorStateList.valueOf(0x3059caff),states,null));
        v.setFocusable(true);
    }
    Button action(String title,boolean primary){
        Button b=new Button(context);
        b.setText(title);b.setTextSize(14);b.setAllCaps(false);
        b.setTextColor(primary ? 0xff081729 : INK);
        b.setTypeface(Typeface.create("sans-serif-medium",Typeface.NORMAL));
        b.setStateListAnimator(null);
        b.setMinHeight(dp(46));b.setMinimumHeight(dp(46));
        b.setPadding(dp(19),dp(11),dp(19),dp(11));
        b.setBackgroundTintList(null);
        GradientDrawable shape=primary?fill(0xff92edff,0xff70c6ff,14,0):fill(0xff21304a,0xff1a2841,14,0x2bbedcff);
        b.setBackground(new RippleDrawable(android.content.res.ColorStateList.valueOf(0x4467b0ee),shape,null));
        return b;
    }
    LinearLayout brand(String version){
        LinearLayout l=row();
        ImageView icon=new ImageView(context);
        icon.setImageResource(context.getResources().getIdentifier("pad_icon","drawable",context.getPackageName()));
        l.addView(icon,dp(44),dp(44));space(l,10);
        l.addView(label("SidePad",25,INK,true));space(l,10);
        TextView badge=label(version,12,MUTED,true);
        badge.setPadding(dp(9),dp(4),dp(9),dp(4));badge.setBackground(fill(0x18bddcff,0x0fbddcff,8,0x21c6ddff));
        l.addView(badge);return l;
    }
    static final class Artwork extends View {
        private final boolean air;
        private final Paint p=new Paint(Paint.ANTI_ALIAS_FLAG);
        Artwork(Context c,boolean wireless){super(c);air=wireless;setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);}
        private void solid(int color){p.setShader(null);p.setColor(color);p.setStyle(Paint.Style.FILL);}
        private void stroke(int color,float w){solid(color);p.setStrokeWidth(w);p.setStrokeCap(Paint.Cap.ROUND);p.setStyle(Paint.Style.STROKE);}
        private void gradient(float x,float y,float w,float h,int... colors){
            solid(Color.WHITE);p.setShader(new LinearGradient(x,y,x+w,y+h,colors,null,Shader.TileMode.CLAMP));
        }
        private void screen(Canvas c,float x,float y,float w,float h,float r,boolean phone){
            solid(0x45020919);c.drawRoundRect(x-1,y+6,x+w+2,y+h+9,r+2,r+2,p);
            gradient(x,y,w,h,0xffe4f5ff,0xff627ba0,0xff162239,0xff91a7cc);
            c.drawRoundRect(x-1.2f,y-1.2f,x+w+1.2f,y+h+1.2f,r+1,r+1,p);
            solid(0xff060d1b);c.drawRoundRect(x,y,x+w,y+h,r,r,p);
            c.save();c.translate(x+5,y+5);
            w-=10;h-=10;Path clip=new Path();
            clip.addRoundRect(0,0,w,h,r-4,r-4,Path.Direction.CW);c.clipPath(clip);
            c.scale(w/160,h/100);
            if(air)gradient(0,100,150,-90,0xff6546e8,0xffb99aff,0xffffabd6,0xff7137cd);
            else gradient(0,100,140,-84,0xff2950d3,0xff62ecff,0xff6ac7ff,0xff2450c6);
            c.drawRect(0,0,160,100,p);
            for(int i=0;i<3;i++){
                Path ridge=new Path();
                ridge.moveTo(-10,35+22*i);
                ridge.cubicTo(48,-16+31*i,83,104+15*i,177,33+17*i);
                ridge.lineTo(175,120);ridge.lineTo(-10,120);ridge.close();
                if(air)gradient(0,20+20*i,120,65,0xffd9b3ff,0xff7845ee,0xff341e92+i*8);
                else gradient(0,20+20*i,130,70,0xff77f9ff,0xff1767ee,0xff122b94+i*6);
                c.drawPath(ridge,p);stroke(0x63ffffff,.9f);c.drawPath(ridge,p);
            }
            if(phone){solid(0xff090e1a);c.drawRoundRect(53,3,107,7.6f,5,5,p);}
            c.restore();
        }
        @Override protected void onDraw(Canvas c){
            float scale=Math.min(getWidth()/400f,getHeight()/178f);
            c.save();c.translate(getWidth()*.5f,getHeight()*.5f);c.scale(scale,scale);c.translate(-200,-89);
            solid(Color.WHITE);p.setShader(new RadialGradient(203,83,168,new int[]{
                air?0x704f3be2:0x650069ed,0},null,Shader.TileMode.CLAMP));
            c.drawCircle(203,83,168,p);
            for(int i=0;i<4;i++){
                stroke(air?0x1fae93fb:0x1b6ecaff,.9f);
                c.drawOval(74-35*i,47-20*i,326+35*i,155+20*i,p);
            }
            if(air){
                screen(c,157,35,174,114,12,false);
                screen(c,71,46,55,112,11,true);
                c.save();c.translate(143,59);c.rotate(-19);
                for(int i=1;i<=3;i++){float r=7*i;stroke(0xffeadbff,3.2f);c.drawArc(-r,-r,r,r,230,80,false,p);}
                solid(0xffeadbff);c.drawCircle(0,0,2.3f,p);c.restore();
            }else{
                gradient(136,125,0,31,0xff293a58,0xffa8bedc);
                c.drawRoundRect(135,120,156,154,2,2,p);c.drawRoundRect(109,151,182,155,2,2,p);
                screen(c,51,19,189,115,9,false);
                Path link=new Path();link.moveTo(185,134);link.cubicTo(185,174,214,178,214,137);
                link.cubicTo(214,121,220,121,229,121);
                stroke(0xffa0eaff,3);c.drawPath(link,p);
                solid(0xffa0eaff);c.drawRoundRect(219,118,230,124,2,2,p);
                screen(c,228,77,126,82,9,false);
            }
            c.restore();
        }
    }
}
