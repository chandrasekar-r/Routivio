package app.routivio;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.function.LongSupplier;

/**
 * Small in-memory LRU cache with a per-entry time to live, used for Geocoder results.
 * Pure Java so eviction, expiry and cache keys can be checked with a plain JDK test.
 */
final class SearchCache<K, V> {
    private final int maxEntries;
    private final long ttlMillis;
    private final LongSupplier clock;
    private final LinkedHashMap<K, Slot<V>> entries;

    SearchCache(int maxEntries, long ttlMillis) {
        this(maxEntries, ttlMillis, System::currentTimeMillis);
    }

    SearchCache(int maxEntries, long ttlMillis, LongSupplier clock) {
        if (maxEntries < 1) throw new IllegalArgumentException("maxEntries must be positive");
        if (ttlMillis < 1) throw new IllegalArgumentException("ttlMillis must be positive");
        this.maxEntries = maxEntries;
        this.ttlMillis = ttlMillis;
        this.clock = clock;
        entries = new LinkedHashMap<K, Slot<V>>(16, .75f, true) {
            @Override protected boolean removeEldestEntry(Map.Entry<K, Slot<V>> eldest) {
                return size() > SearchCache.this.maxEntries;
            }
        };
    }

    /** Returns the cached value, or null when it is missing or its TTL has elapsed. */
    synchronized V get(K key) {
        Slot<V> entry = entries.get(key);
        if (entry == null) return null;
        if (clock.getAsLong() >= entry.expiresAt) {
            entries.remove(key);
            return null;
        }
        return entry.value;
    }

    synchronized void put(K key, V value) {
        entries.put(key, new Slot<V>(value, clock.getAsLong() + ttlMillis));
    }

    synchronized void clear() { entries.clear(); }

    synchronized int size() { return entries.size(); }

    /**
     * Key for a Geocoder lookup: normalized query plus a coarse map-centre bucket
     * (0.5 degree squares) so nearby views share cached results.
     */
    static String key(String query, double latitude, double longitude) {
        return SearchIndex.normalize(query) + "@" + bucket(latitude) + "," + bucket(longitude);
    }

    static int bucket(double degrees) { return (int) Math.floor(degrees * 2); }

    private static final class Slot<V> {
        final V value;
        final long expiresAt;
        Slot(V value, long expiresAt) { this.value = value; this.expiresAt = expiresAt; }
    }
}
