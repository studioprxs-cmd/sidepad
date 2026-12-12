package studio.prxs.paddisplay;

import android.app.Activity;
import android.content.Intent;
import android.content.SharedPreferences;
import android.net.Uri;
import android.widget.Button;
import android.widget.Toast;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import javax.net.ssl.HttpsURLConnection;
import org.json.JSONArray;
import org.json.JSONObject;

/** Foreground chooser only. A failed check stays silent and retains the last valid badge. */
final class TabletUpdates {
    private final Activity activity;
    private final Button button;
    private final String installed;
    private final SharedPreferences prefs;
    private boolean busy;
    private String available;

    TabletUpdates(Activity activity, Button button, String installed) {
        this.activity = activity;
        this.button = button;
        this.installed = installed;
        prefs = activity.getSharedPreferences("sidepad-updates", Activity.MODE_PRIVATE);
        available = prefs.getString("version", "");
        refresh();
        button.setOnClickListener(v -> {
            if (ReleasePolicy.newer(available, installed)) {
                try {
                    activity.startActivity(new Intent(Intent.ACTION_VIEW, Uri.parse(ReleasePolicy.url(available))));
                } catch (android.content.ActivityNotFoundException error) {
                    message("다운로드를 열 브라우저가 없습니다. Mac에서 USB로 연결해 업데이트하세요.");
                }
            } else check(true);
        });
    }

    private void refresh() {
        button.setText(ReleasePolicy.newer(available, installed)
            ? "업데이트 받기 · " + available : "업데이트 확인");
    }
    private void message(String text) { Toast.makeText(activity, text, Toast.LENGTH_LONG).show(); }

    void check(boolean manual) {
        if (busy) return;
        if (!manual && !ReleasePolicy.due(System.currentTimeMillis(),
                prefs.getLong("checked", 0), prefs.getBoolean("failed", false))) return;
        busy = true;
        button.setEnabled(false);
        if (manual) button.setText("확인 중…");
        new Thread(() -> {
            String result = null;
            try { result = latest(); } catch (Exception ignored) { }
            final String version = result;
            activity.runOnUiThread(() -> {
                busy = false;
                if (activity.isDestroyed() || activity.isFinishing()) return;
                SharedPreferences.Editor editor = prefs.edit()
                    .putLong("checked", System.currentTimeMillis()).putBoolean("failed", version == null);
                if (version != null) {
                    available = version;
                    editor.putString("version", version);
                }
                editor.apply();
                refresh();
                button.setEnabled(true);
                if (manual && activity.hasWindowFocus()) {
                    if (version == null) message("업데이트를 확인하지 못했습니다. 인터넷 연결을 확인하세요.");
                    else if (!ReleasePolicy.newer(version, installed)) message("최신 버전입니다.");
                }
            });
        }, "SidePad-UpdateCheck").start();
    }

    private static String latest() throws Exception {
        HttpsURLConnection request = (HttpsURLConnection)new URL(ReleasePolicy.LATEST).openConnection();
        request.setConnectTimeout(5000);
        request.setReadTimeout(5000);
        request.setUseCaches(false);
        request.setInstanceFollowRedirects(false);
        request.setRequestProperty("User-Agent", "SidePad-Android");
        request.setRequestProperty("Accept", "application/vnd.github+json");
        try {
            if (request.getResponseCode() != 200) throw new IOException();
            ByteArrayOutputStream bytes = new ByteArrayOutputStream();
            try (InputStream stream = request.getInputStream()) {
                byte[] chunk = new byte[8192];
                int n;
                while ((n = stream.read(chunk)) != -1) {
                    if (bytes.size() + n > 1024 * 1024) throw new IOException();
                    bytes.write(chunk, 0, n);
                }
            }
            JSONObject release = new JSONObject(bytes.toString(StandardCharsets.UTF_8.name()));
            String tag = release.getString("tag_name");
            JSONArray assets = release.getJSONArray("assets");
            for (int i = 0; i < assets.length(); i++) {
                JSONObject asset = assets.getJSONObject(i);
                if (ReleasePolicy.valid(tag, release.getBoolean("draft"), release.getBoolean("prerelease"),
                        asset.optString("name"), asset.optString("state"), asset.optLong("size"),
                        asset.optString("digest"), asset.optString("browser_download_url"))) return tag.substring(1);
            }
            throw new IOException();
        } finally { request.disconnect(); }
    }
}
