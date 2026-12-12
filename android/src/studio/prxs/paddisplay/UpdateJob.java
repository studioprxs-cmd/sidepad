package studio.prxs.paddisplay;

import android.app.job.*;
import android.content.*;
import android.os.*;
import android.util.Log;
import java.util.concurrent.atomic.AtomicBoolean;

/** Non-persistent. Android schedules network checks after SidePad has been opened. */
public final class UpdateJob extends JobService {
    static final int ID=1150;
    private AtomicBoolean cancelled;
    static void schedule(Context context){
        JobScheduler scheduler=context.getSystemService(JobScheduler.class);
        if(scheduler==null)return;
        if(!TabletUpdater.enabled(context) || Build.VERSION.SDK_INT<29){scheduler.cancel(ID);return;}
        if(scheduler.getPendingJob(ID)!=null)return;
        JobInfo job=new JobInfo.Builder(ID,new ComponentName(context,UpdateJob.class))
            .setRequiredNetworkType(JobInfo.NETWORK_TYPE_UNMETERED)
            .setRequiresBatteryNotLow(true).setPeriodic(6*60*60*1000L).build();
        try{if(scheduler.schedule(job)!=JobScheduler.RESULT_SUCCESS)Log.w(TabletUpdater.TAG,"Scheduler unavailable");}
        catch(RuntimeException unavailable){Log.w(TabletUpdater.TAG,"Background check deferred");}
    }
    @Override public boolean onStartJob(JobParameters params){
        if(!TabletUpdater.enabled(this) || TabletUpdater.displaying)return false;
        AtomicBoolean stop=new AtomicBoolean();cancelled=stop;
        Handler main=new Handler(Looper.getMainLooper());
        TabletUpdater.worker.execute(()->{
            if(!stop.get()){
                Log.i(TabletUpdater.TAG,"scheduled check");
                // Coalesce a launch and the first job if Android runs them together.
                long gap=System.currentTimeMillis()-TabletUpdater.prefs(this).getLong("checked",0);
                if(gap<0 || gap>=60_000L)TabletUpdater.check(getApplicationContext(),false,stop::get);
            }
            main.post(()->{if(!stop.get())jobFinished(params,false);});
        });
        return true;
    }
    @Override public boolean onStopJob(JobParameters params){
        if(cancelled!=null)cancelled.set(true);
        return TabletUpdater.enabled(this);
    }
}
