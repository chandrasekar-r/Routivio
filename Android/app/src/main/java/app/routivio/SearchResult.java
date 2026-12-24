package app.routivio;

/** One displayable search suggestion: local city match or Android Geocoder address. */
final class SearchResult {
    final String name, detail;
    final double lat, lon;

    SearchResult(String name, String detail, double lat, double lon) {
        this.name = name;
        this.detail = detail;
        this.lat = lat;
        this.lon = lon;
    }
}
