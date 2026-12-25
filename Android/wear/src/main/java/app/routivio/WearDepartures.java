package app.routivio;

import android.Manifest;
import android.app.Activity;
import android.content.pm.PackageManager;
import android.location.LocationManager;
import android.os.Bundle;
import android.os.CancellationSignal;
import android.view.Gravity;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Callable;
import java.util.function.Consumer;

public final class WearDepartures extends Activity {
    private static final int GPS_PERMISSION = 1;
    private static final Boards.Stop ALEXANDERPLATZ =
            new Boards.Stop("Berlin Alexanderplatz", "900100003", Geo.at(52.521, 13.412), 0, true);
    private final ExecutorService requests = Executors.newSingleThreadExecutor();
    private LinearLayout board;
    private TextView status;
    private List<Boards.Stop> nearby = new ArrayList<>();
    private CancellationSignal gpsRequest;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        showStops();
    }

    private void base(String title) {
        ScrollView scroll = new ScrollView(this);
        board = new LinearLayout(this);
        board.setOrientation(LinearLayout.VERTICAL);
        int inset = dp(20);
        board.setPadding(inset, dp(36), inset, dp(30));
        scroll.addView(board);
        setContentView(scroll);
        TextView heading = new TextView(this);
        heading.setText(title);
        heading.setTextSize(17);
        heading.setGravity(Gravity.CENTER_HORIZONTAL);
        board.addView(heading);
        status = new TextView(this);
        board.addView(status);
    }

    private int dp(int value) { return Math.round(getResources().getDisplayMetrics().density * value); }

    private void action(String name, Runnable callback) {
        Button button = new Button(this);
        button.setText(name);
        button.setOnClickListener(v -> callback.run());
        board.addView(button);
    }

    private void showStops() {
        base("Departures");
        action("Find nearby stops", this::locate);
        if (nearby.isEmpty()) action(ALEXANDERPLATZ.name, () -> showBoard(ALEXANDERPLATZ));
        else for (Boards.Stop stop : nearby) action(stop.name, () -> showBoard(stop));
    }

    private void locate() {
        if (checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{ Manifest.permission.ACCESS_COARSE_LOCATION }, GPS_PERMISSION);
            return;
        }
        LocationManager manager = getSystemService(LocationManager.class);
        if (manager == null || !manager.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) {
            status.setText(app.routivio.R.string.location_unavailable);
            return;
        }
        if (gpsRequest != null) gpsRequest.cancel();
        gpsRequest = new CancellationSignal();
        status.setText(app.routivio.R.string.locating);
        manager.getCurrentLocation(LocationManager.NETWORK_PROVIDER, gpsRequest, getMainExecutor(), result -> {
            if (isDestroyed()) return;
            if (result == null) {
                status.setText(app.routivio.R.string.location_unavailable);
                return;
            }
            Geo center = Geo.at(result.getLatitude(), result.getLongitude());
            load(() -> Boards.scheduledStops(center), stops -> {
                nearby = stops.subList(0, Math.min(12, stops.size()));
                showStops();
                if (nearby.isEmpty()) status.setText(app.routivio.R.string.no_nearby_boards);
            });
        });
    }

    @Override public void onRequestPermissionsResult(int code, String[] permissions, int[] grants) {
        super.onRequestPermissionsResult(code, permissions, grants);
        if (code != GPS_PERMISSION) return;
        if (grants.length != 0 && grants[0] == PackageManager.PERMISSION_GRANTED) locate();
        else status.setText(app.routivio.R.string.location_unavailable);
    }

    private void showBoard(Boards.Stop stop) {
        base(stop.name);
        status.setText(app.routivio.R.string.loading);
        action("Refresh", () -> showBoard(stop));
        action("Choose stop", this::showStops);
        load(() -> Boards.departures(stop), rows -> {
            status.setText(rows.isEmpty() ? getString(app.routivio.R.string.no_departures) : "");
            for (String row : rows.subList(0, Math.min(20, rows.size()))) {
                TextView text = new TextView(this);
                text.setText(row);
                text.setPadding(0, dp(6), 0, dp(8));
                board.addView(text);
            }
        });
    }

    private <T> void load(Callable<T> work, Consumer<T> render) {
        TextView source = status;
        requests.submit(() -> {
            try {
                T result = work.call();
                runOnUiThread(() -> { if (!isDestroyed() && source == status) render.accept(result); });
            } catch (Exception offline) {
                runOnUiThread(() -> {
                    if (!isDestroyed() && source == status) status.setText(app.routivio.R.string.data_unavailable);
                });
            }
        });
    }

    @Override protected void onDestroy() {
        if (gpsRequest != null) gpsRequest.cancel();
        requests.shutdownNow();
        super.onDestroy();
    }
}
