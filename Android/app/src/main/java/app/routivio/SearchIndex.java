package app.routivio;

import java.text.Normalizer;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;

/**
 * Pure-Java index over the bundled six-column city directory (group, code, region, city, latitude, longitude).
 * Rows come from places.tsv and Stops/links.tsv; matching ignores case, accents and punctuation.
 */
final class SearchIndex {
    /** One directory row, with its normalized lookup keys precomputed. */
    static final class Place {
        final String group, code, region, city;
        final double lat, lon;
        final String cityKey, regionKey, groupKey, codeKey;

        Place(String group, String code, String region, String city, double lat, double lon) {
            this.group = group;
            this.code = code;
            this.region = region;
            this.city = city;
            this.lat = lat;
            this.lon = lon;
            cityKey = normalize(city);
            regionKey = normalize(region);
            groupKey = normalize(group);
            codeKey = normalize(code);
        }

        /** Label used by the Explore cities browser (region, then city). */
        String label() { return region.equals(city) ? region : region + " · " + city; }
    }

    private final List<Place> places = new ArrayList<>();
    private final Map<String, List<Place>> groups = new LinkedHashMap<>();

    /** Adds one TSV row. Rows that are malformed or have non-numeric coordinates are ignored. */
    void add(String row) {
        if (row == null) return;
        String[] fields = row.split("\t", -1);
        if (fields.length != 6) return;
        double lat, lon;
        try {
            lat = Double.parseDouble(fields[4]);
            lon = Double.parseDouble(fields[5]);
        } catch (NumberFormatException e) {
            return;
        }
        if (!Double.isFinite(lat) || !Double.isFinite(lon)) return;
        Place place = new Place(fields[0], fields[1], fields[2], fields[3], lat, lon);
        places.add(place);
        groups.computeIfAbsent(place.group, key -> new ArrayList<>()).add(place);
    }

    int size() { return places.size(); }

    boolean isEmpty() { return places.isEmpty(); }

    List<String> groups() { return new ArrayList<>(groups.keySet()); }

    List<Place> group(String name) {
        List<Place> list = groups.get(name);
        return list == null ? Collections.emptyList() : list;
    }

    /**
     * Instant local matches for a query, best first. Ranking: exact city, city prefix, word-start,
     * substring, then the same tiers for region/group/code; nearness breaks ties when a map centre is given.
     */
    List<SearchResult> search(String query, int limit) { return search(query, limit, null); }

    List<SearchResult> search(String query, int limit, Geo near) {
        String q = normalize(query);
        if (q.isEmpty() || limit <= 0) return Collections.emptyList();
        List<Candidate> candidates = new ArrayList<>();
        for (int i = 0; i < places.size(); i++) {
            Place place = places.get(i);
            int tier = matchTier(place, q);
            if (tier < 0) continue;
            double nearness = near == null ? 0 : Geo.at(place.lat, place.lon).distance(near);
            candidates.add(new Candidate(place, i, tier, nearness));
        }
        candidates.sort((a, b) -> {
            int c = Integer.compare(a.tier, b.tier);
            if (c != 0) return c;
            if (near != null) {
                c = Double.compare(a.nearness, b.nearness);
                if (c != 0) return c;
            }
            c = a.place.cityKey.compareTo(b.place.cityKey);
            if (c != 0) return c;
            // For a duplicated city, prefer the row whose region adds information (Berlin -> Germany).
            c = Boolean.compare(a.place.cityKey.equals(a.place.regionKey), b.place.cityKey.equals(b.place.regionKey));
            if (c != 0) return c;
            return Integer.compare(a.order, b.order);
        });
        List<SearchResult> results = new ArrayList<>(Math.min(limit, candidates.size()));
        Set<String> seen = new HashSet<>();
        for (Candidate candidate : candidates) {
            if (!seen.add(candidate.place.cityKey)) continue;
            results.add(toResult(candidate.place));
            if (results.size() >= limit) break;
        }
        return results;
    }

    private static SearchResult toResult(Place place) {
        if ("Bus intervals".equals(place.city)) {
            // A links.tsv coverage row puts the city in the region column (e.g. Ecuador · Cuenca).
            return new SearchResult(place.region, place.group, place.lat, place.lon);
        }
        String detail = place.city.equals(place.region) ? place.group : place.region + " · " + place.group;
        return new SearchResult(place.city, detail, place.lat, place.lon);
    }

    private static int matchTier(Place place, String q) {
        int best = -1;
        best = pick(best, fieldTier(place.cityKey, q, 0));
        best = pick(best, fieldTier(place.regionKey, q, 10));
        best = pick(best, fieldTier(place.groupKey, q, 20));
        best = pick(best, fieldTier(place.codeKey, q, 30));
        return best;
    }

    private static int pick(int a, int b) {
        if (a < 0) return b;
        if (b < 0) return a;
        return Math.min(a, b);
    }

    private static int fieldTier(String field, String q, int base) {
        int tier = match(field, q);
        return tier < 0 ? -1 : base + tier;
    }

    private static int match(String field, String q) {
        if (field.isEmpty()) return -1;
        if (field.equals(q)) return 0;
        if (field.startsWith(q)) return 1;
        if (field.contains(" " + q)) return 2;
        if (field.contains(q)) return 3;
        String tightField = field.replace(" ", "");
        String tightQuery = q.replace(" ", "");
        // "newdelhi" / "sanjose" style queries: compare without spaces. Only exact and prefix
        // matches here, so a single word does not match across the middle of another name.
        if (tightField.equals(tightQuery)) return 4;
        if (tightField.startsWith(tightQuery)) return 5;
        return -1;
    }

    /** Lowercases, folds accents and punctuation and collapses whitespace. */
    static String normalize(String value) {
        if (value == null) return "";
        String decomposed = Normalizer.normalize(value, Normalizer.Form.NFD);
        StringBuilder foldedText = new StringBuilder(decomposed.length());
        for (int i = 0; i < decomposed.length(); i++) {
            char c = decomposed.charAt(i);
            if (Character.getType(c) == Character.NON_SPACING_MARK) continue;
            if (c == 'ß') { foldedText.append("ss"); continue; }
            if (c == 'ø' || c == 'Ø') { foldedText.append('o'); continue; }
            if (c == 'ł' || c == 'Ł') { foldedText.append('l'); continue; }
            if (c == 'æ' || c == 'Æ') { foldedText.append("ae"); continue; }
            if (c == 'œ' || c == 'Œ') { foldedText.append("oe"); continue; }
            foldedText.append(c);
        }
        String folded = foldedText.toString().toLowerCase(Locale.ROOT);
        StringBuilder out = new StringBuilder(folded.length());
        boolean pendingSpace = false;
        for (int i = 0; i < folded.length(); i++) {
            char c = folded.charAt(i);
            if (Character.isLetterOrDigit(c)) {
                if (pendingSpace && out.length() > 0) out.append(' ');
                out.append(c);
                pendingSpace = false;
            } else {
                pendingSpace = true;
            }
        }
        return out.toString();
    }

    private static final class Candidate {
        final Place place;
        final int order, tier;
        final double nearness;

        Candidate(Place place, int order, int tier, double nearness) {
            this.place = place;
            this.order = order;
            this.tier = tier;
            this.nearness = nearness;
        }
    }
}
