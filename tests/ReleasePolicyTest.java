package studio.prxs.paddisplay;

public final class ReleasePolicyTest {
    static void check(boolean ok) { if (!ok) throw new AssertionError(); }
    public static void main(String[] args) {
        String url = "https://github.com/studioprxs-cmd/sidepad/releases/download/v1.14/SidePad.apk";
        String digest = "sha256:" + "9".repeat(64);
        check(ReleasePolicy.valid("v1.14",false,false,"SidePad.apk","uploaded",123,digest,url));
        check(!ReleasePolicy.valid("v1.14",true,false,"SidePad.apk","uploaded",123,digest,url));
        check(!ReleasePolicy.valid("v1.14",false,true,"SidePad.apk","uploaded",123,digest,url));
        check(!ReleasePolicy.valid("v1.14",false,false,"SidePad.apk","uploaded",123,digest,url+"?override"));
        check(!ReleasePolicy.valid("v1.14",false,false,"SidePad.apk","uploaded",123,"",url));
        check(!ReleasePolicy.valid("v1.14",false,false,"SidePad.apk","new",0,digest,url));
        check(ReleasePolicy.newer("1.14","1.9") && ReleasePolicy.newer("1.14.1","1.14"));
        check(!ReleasePolicy.newer("1.14.0","1.14") && !ReleasePolicy.newer("1.14-beta","1.13"));
        check(!ReleasePolicy.newer("1.13","1.14") && !ReleasePolicy.newer("1.15","bad"));
        check(ReleasePolicy.due(900001,1,true) && !ReleasePolicy.due(900001,1,false));
        check(ReleasePolicy.due(21600001,1,false) && ReleasePolicy.due(1,2,false));
        if (args.length==4) check(ReleasePolicy.valid(args[0],false,false,"SidePad.apk","uploaded",Long.parseLong(args[1]),args[2],args[3]));
        System.out.println("Android stable APK link, version comparison, invalid assets, cooldown and retry passed");
    }
}
