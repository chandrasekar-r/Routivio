package app.routivio;

import android.content.Context;
import android.content.SharedPreferences;
import org.json.JSONArray;
import org.json.JSONObject;
import java.util.ArrayList;
import java.util.List;
import java.util.LinkedHashSet;
import java.util.Set;

final class SavedTransit {
    private final SharedPreferences preferences;

    SavedTransit(Context context) {
        preferences = context.getSharedPreferences("saved_transit", Context.MODE_PRIVATE);
    }

    List<Boards.Stop> stops() {
        List<Boards.Stop> stops = new ArrayList<>();
        try {
            JSONArray data = new JSONArray(preferences.getString("stops", "[]"));
            for (int i = 0; i < data.length(); i++) {
                JSONObject row = data.getJSONObject(i);
                stops.add(new Boards.Stop(row.getString("name"), row.getString("id"),
                        Geo.at(row.getDouble("lat"), row.getDouble("lon")), 0,
                        row.getBoolean("vbb"), row.optString("mapped", null)));
            }
        } catch (org.json.JSONException ignored) { }
        return stops;
    }

    boolean hasStop(String id) { return stops().stream().anyMatch(stop -> stop.id.equals(id)); }

    void toggleStop(Boards.Stop stop) {
        List<Boards.Stop> stops = stops();
        if (!stops.removeIf(item -> item.id.equals(stop.id))) stops.add(stop);
        JSONArray array = new JSONArray();
        try {
            for (Boards.Stop item : stops) {
                array.put(new JSONObject().put("name", item.name).put("id", item.id)
                        .put("lat", item.place.lat()).put("lon", item.place.lon())
                        .put("vbb", item.berlin).put("mapped", item.mapped));
            }
            SharedPreferences.Editor edit = preferences.edit().putString("stops", array.toString());
            if (stop.id.equals(preferences.getString("widget", "")) && !hasStopIn(stops, stop.id)) edit.remove("widget");
            edit.apply();
        } catch (org.json.JSONException ignored) { }
    }

    private boolean hasStopIn(List<Boards.Stop> stops, String id) {
        return stops.stream().anyMatch(item -> item.id.equals(id));
    }

    Set<String> lines() { return new LinkedHashSet<>(preferences.getStringSet("lines", java.util.Collections.emptySet())); }

    void toggleLine(String line) {
        Set<String> names = lines();
        if (!names.remove(line)) names.add(line);
        preferences.edit().putStringSet("lines", names).apply();
    }

    void useForWidget(Boards.Stop stop) {
        if (hasStop(stop.id) && stop.mapped == null) preferences.edit().putString("widget", stop.id).apply();
    }

    Boards.Stop widgetStop() {
        String id = preferences.getString("widget", "");
        List<Boards.Stop> options = stops();
        for (Boards.Stop stop : options) if (stop.id.equals(id) && stop.mapped == null) return stop;
        for (Boards.Stop stop : options) if (stop.mapped == null) return stop;
        return null;
    }

    void cache(String id, JSONArray snapshot) {
        Set<String> ids = new LinkedHashSet<>(preferences.getStringSet("recent_boards", java.util.Collections.emptySet()));
        SharedPreferences.Editor editor = preferences.edit();
        if (!ids.contains(id) && ids.size() >= 16) {
            String oldest = ids.stream().min(java.util.Comparator.comparingLong(key ->
                    preferences.getLong("board_time:" + key, 0))).orElse(null);
            if (oldest != null) {
                ids.remove(oldest);
                editor.remove("board:" + oldest).remove("board_time:" + oldest);
            }
        }
        ids.add(id);
        editor.putStringSet("recent_boards", ids).putString("board:" + id, snapshot.toString())
                .putLong("board_time:" + id, System.currentTimeMillis()).apply();
    }

    JSONArray cached(String id) {
        long age = System.currentTimeMillis() - cachedAt(id);
        if (age < 0 || age > 3600000) return null;
        try { return new JSONArray(preferences.getString("board:" + id, "[]")); }
        catch (org.json.JSONException error) { return null; }
    }

    long cachedAt(String id) { return preferences.getLong("board_time:" + id, 0); }
}
