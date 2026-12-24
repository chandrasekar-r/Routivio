package app.routivio;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.List;

/** Plain-JDK regression checks for city matching, ranking and the Geocoder LRU/TTL cache. */
public final class SearchTest {
    public static void main(String[] args) throws Exception {
        Path directory = directory(args);
        SearchIndex index = new SearchIndex();
        for (String file : new String[]{"places.tsv", "Stops/links.tsv"}) {
            for (String row : Files.readAllLines(directory.resolve(file), StandardCharsets.UTF_8)) index.add(row);
        }
        assert index.size() == 224 : "indexed " + index.size() + " rows";

        normalization();
        matching(index);
        ranking(index);
        cache();
        System.out.println("PASS: city matching, accents, ranking, LRU/TTL cache and bucket keys");
    }

    private static void normalization() {
        eq("dusseldorf", SearchIndex.normalize("  Düsseldorf "));
        eq("sao paulo", SearchIndex.normalize("São Paulo"));
        eq("zurich", SearchIndex.normalize("Zürich"));
        eq("reykjavik", SearchIndex.normalize("Reykjavík"));
        eq("chisinau", SearchIndex.normalize("Chișinău"));
        eq("turkiye", SearchIndex.normalize("Türkiye"));
        eq("n djamena", SearchIndex.normalize("N'Djamena"));
        eq("nuku alofa", SearchIndex.normalize("Nuku'alofa"));
        eq("washington dc", SearchIndex.normalize("Washington, DC"));
        eq("", SearchIndex.normalize("   "));
        eq("", SearchIndex.normalize(null));
    }

    private static void matching(SearchIndex index) {
        first(index, "berlin", "Berlin");
        first(index, "dusseldorf", "Düsseldorf");
        first(index, "zurich", "Zürich");
        first(index, "saarbrucken", "Saarbrücken");
        first(index, "male", "Malé");
        first(index, "sao paulo", "São Paulo");
        first(index, "sao tome", "São Tomé");
        first(index, "reykjavik", "Reykjavík");
        first(index, "chisinau", "Chișinău");
        first(index, "ndjamena", "N'Djamena");
        first(index, "washington dc", "Washington, DC");
        first(index, "cuenca", "Ecuador · Cuenca");

        // word-start and multi-word matches
        first(index, "seri", "Bandar Seri Begawan");
        first(index, "seri begawan", "Bandar Seri Begawan");
        first(index, "vella", "Andorra la Vella");
        first(index, "delhi", "New Delhi");
        first(index, "peter", "St Peter Port");
        first(index, "newdelhi", "New Delhi");
        first(index, "sanjose", "San José");

        // region and group matches
        first(index, "bavaria", "Munich");
        first(index, "germany", "Berlin");
        first(index, "zealand", "Wellington");
        assert contains(index.search("united", 8, null), "London") : "United Kingdom";
        assert !index.search("oceania", 4, null).isEmpty() : "group match";

        // Berlin is printed twice in the source files (state capital and country row); show it once.
        assert index.search("berlin", 10, null).size() == 1 : "Berlin should be deduplicated";
        SearchResult berlin = index.search("berlin", 4, null).get(0);
        eq("Germany · Europe", berlin.detail);
        assert Math.abs(berlin.lat - 52.521) < 1e-9 && Math.abs(berlin.lon - 13.412) < 1e-9;

        assert index.search("a", 4, null).size() == 4 : "limit";
        assert index.search("a", 1, null).size() == 1 : "limit";
        assert index.search("zzzz", 4, null).isEmpty() : "no match";
        assert index.search("   ", 4, null).isEmpty() : "blank";
        assert index.search(null, 4, null).isEmpty() : "null";
        assert index.search("a", 0, null).isEmpty() : "zero limit";
    }

    private static void ranking(SearchIndex index) {
        // Exact city beats a prefix (Rome before a Romania region hit) and prefix beats substring.
        first(index, "rome", "Rome");
        first(index, "rom", "Rome");
        assert contains(index.search("rom", 8, null), "Bucharest") : "Romania region hit";

        // Nearness breaks ties between prefix matches: Berlin for a Berlin view, Bern for a Bern view.
        List<SearchResult> berlinView = index.search("ber", 4, Geo.at(52.521, 13.412));
        eq("Berlin", berlinView.get(0).name);
        assert contains(berlinView, "Bern") : "Bern should also match";
        eq("Bern", index.search("ber", 4, Geo.at(46.948, 7.447)).get(0).name);
        eq("Berlin", index.search("ber", 4, null).get(0).name);

        // Without a view, ties fall back to the city name, then data order.
        eq("Berlin", index.search("ber", 4).get(0).name);
    }

    private static void cache() {
        long[] now = {1000};
        SearchCache<String, String> cache = new SearchCache<>(2, 100, () -> now[0]);
        cache.put("a", "A");
        cache.put("b", "B");
        eq("A", cache.get("a"));        // a becomes most recently used
        cache.put("c", "C");           // b is least recently used and is evicted
        assert cache.get("b") == null : "LRU eviction";
        eq("A", cache.get("a"));
        eq("C", cache.get("c"));
        now[0] = 1099;
        eq("A", cache.get("a"));        // still inside the 100 ms TTL
        now[0] = 1100;
        assert cache.get("a") == null : "TTL expiry at the boundary";
        assert cache.get("c") == null : "expired entries disappear on read";
        assert cache.size() == 0 : "expired entries removed";
        cache.put("d", "D");
        eq("D", cache.get("d"));
        cache.clear();
        assert cache.size() == 0 : "clear";

        String key = SearchCache.key("  Berlin ", 52.60, 13.40);
        eq(key, SearchCache.key("berlin", 52.70, 13.30));
        eq(key, SearchCache.key("BERLIN", 52.61, 13.41));
        assert !key.equals(SearchCache.key("berlin", 53.20, 13.40)) : "different centre bucket";
        assert !key.equals(SearchCache.key("berl", 52.60, 13.40)) : "different query";
        eq(SearchCache.key("München", 52.60, 13.40), SearchCache.key("munchen", 52.60, 13.40));
        assert SearchCache.bucket(0.49) == 0 && SearchCache.bucket(0.5) == 1 : "bucket boundary";
        assert SearchCache.bucket(-0.1) == -1 : "negative bucket";
    }

    private static Path directory(String[] args) {
        String[] candidates = args.length > 0
                ? new String[]{args[0]}
                : new String[]{"../Routivio/Directory", "Routivio/Directory"};
        for (String candidate : candidates) {
            Path path = Paths.get(candidate);
            if (Files.isDirectory(path)) return path;
        }
        throw new IllegalArgumentException("Run from Android/ or pass Routivio/Directory as the first argument");
    }

    private static void first(SearchIndex index, String query, String expected) {
        List<SearchResult> results = index.search(query, 4, null);
        assert !results.isEmpty() : "no result for " + query;
        eq(expected, results.get(0).name);
    }

    private static boolean contains(List<SearchResult> results, String name) {
        for (SearchResult result : results) if (result.name.equals(name)) return true;
        return false;
    }

    private static void eq(String expected, String actual) {
        if (!expected.equals(actual)) throw new AssertionError("expected " + expected + " but got " + actual);
    }
}
