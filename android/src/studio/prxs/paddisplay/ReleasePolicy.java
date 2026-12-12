package studio.prxs.paddisplay;

// Only the official, versioned APK link is opened. The OS handles installation.
final class ReleasePolicy {
    private static final String BASE = "https://github.com/studioprxs-cmd/sidepad/releases/download/";
    static final String LATEST = "https://api.github.com/repos/studioprxs-cmd/sidepad/releases/latest";
    private static boolean numeric(String version) {
        return version != null && version.matches("[0-9]{1,9}(\\.[0-9]{1,9}){1,2}");
    }
    static String url(String version) {
        if (!numeric(version)) throw new IllegalArgumentException();
        return BASE + "v" + version + "/SidePad.apk";
    }
    static boolean newer(String version, String installed) {
        if (!numeric(version) || !numeric(installed)) return false;
        String[] left = version.split("\\."), right = installed.split("\\.");
        for (int i = 0; i < 3; i++) {
            int a = i < left.length ? Integer.parseInt(left[i]) : 0;
            int b = i < right.length ? Integer.parseInt(right[i]) : 0;
            if (a != b) return a > b;
        }
        return false;
    }
    static boolean valid(String tag, boolean draft, boolean preview, String name, String state,
                         long size, String digest, String download) {
        return !draft && !preview && tag != null && tag.startsWith("v") && numeric(tag.substring(1))
            && "SidePad.apk".equals(name) && "uploaded".equals(state)
            && size > 0 && size <= 100L*1024*1024
            && digest != null && digest.matches("sha256:[0-9a-f]{64}")
            && url(tag.substring(1)).equals(download);
    }
    static boolean due(long now, long last, boolean failed) {
        return last <= 0 || last > now || now - last >= (failed ? 15 : 360) * 60_000L;
    }
}
