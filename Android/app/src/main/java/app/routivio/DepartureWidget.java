package app.routivio;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.widget.RemoteViews;
import java.time.Duration;
import java.time.Instant;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executors;
import java.util.concurrent.ExecutorService;
import org.json.JSONArray;
import org.json.JSONObject;

public final class DepartureWidget extends AppWidgetProvider {
    static final String STOP = "app.routivio.DEPARTURE_WIDGET_STOP";
    private static final ExecutorService queue = Executors.newSingleThreadExecutor();
    private static final String REFRESH = "app.routivio.REFRESH_DEPARTURE_WIDGET";

    static void refresh(Context context) {
        Intent update = new Intent(context, DepartureWidget.class).setAction(REFRESH);
        context.sendBroadcast(update);
    }

    @Override public void onReceive(Context context, Intent intent) {
        if (!REFRESH.equals(intent.getAction()) && !AppWidgetManager.ACTION_APPWIDGET_UPDATE.equals(intent.getAction())) {
            super.onReceive(context, intent);
            return;
        }
        AppWidgetManager manager = AppWidgetManager.getInstance(context);
        int[] widgets = manager.getAppWidgetIds(new ComponentName(context, DepartureWidget.class));
        if (widgets.length == 0) return;
        PendingResult pending = goAsync();
        queue.execute(() -> {
            try { update(context, manager, widgets); }
            finally { pending.finish(); }
        });
    }

    private static void update(Context context, AppWidgetManager manager, int[] widgets) {
        SavedTransit saved = new SavedTransit(context);
        Boards.Stop stop = saved.widgetStop();
        RemoteViews view = new RemoteViews(context.getPackageName(), R.layout.departure_widget);
        Intent open = new Intent(context, MainActivity.class)
                .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP);
        if (stop != null) open.putExtra(STOP, stop.id);
        view.setOnClickPendingIntent(R.id.departure_widget, PendingIntent.getActivity(context, 0, open,
                PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT));
        view.setTextViewText(R.id.widget_stop, stop == null ? "Routivio" : stop.name);
        String board = "Save a stop in Routivio";
        String status = "";
        if (stop != null) {
            JSONArray data = saved.cached(stop.id);
            long now = System.currentTimeMillis();
            long age = now - saved.cachedAt(stop.id);
            if (data == null || age < 0 || age > 60000) {
                try {
                    data = Boards.departureData(stop, 3000);
                    saved.cache(stop.id, data);
                } catch (Exception offline) { /* Keep the last available board. */ }
            }
            board = data == null ? "Departures unavailable" : renderRows(data, stop.berlin, Instant.now());
            if (data != null) {
                status = "As of " + java.text.DateFormat.getTimeInstance(java.text.DateFormat.SHORT)
                        .format(new java.util.Date(saved.cachedAt(stop.id)));
            }
        }
        view.setTextViewText(R.id.widget_board, board);
        view.setTextViewText(R.id.widget_updated, status);
        manager.updateAppWidget(widgets, view);
    }

    static String renderRows(JSONArray data, boolean vbb, Instant now) {
        List<String> rows = new ArrayList<>();
        for (int i = 0; i < data.length() && rows.size() < 3; i++) {
            JSONObject event = data.optJSONObject(i);
            if (event == null) continue;
            Instant time = Boards.departureTime(event, vbb);
            if (time == null || time.isBefore(now)) continue;
            JSONObject place = vbb ? event : event.optJSONObject("place");
            boolean cancelled = event.optBoolean("cancelled") || event.optBoolean("tripCancelled")
                    || place != null && place.optBoolean("cancelled");
            JSONObject route = event.optJSONObject("line");
            String line = vbb && route != null ? Transit.value(route, "name") : Transit.value(event, "displayName");
            long seconds = Duration.between(now, time).getSeconds();
            rows.add(line + "  " + (cancelled ? "Cancelled" : (seconds + 59) / 60 + " min") + "  ·  " +
                    Transit.value(event, vbb ? "direction" : "headsign"));
        }
        return rows.isEmpty() ? "No upcoming departures" : String.join("\n", rows);
    }
}
