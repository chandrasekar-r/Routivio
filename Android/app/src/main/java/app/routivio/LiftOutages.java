package app.routivio;

import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.*;
import javax.xml.parsers.SAXParserFactory;
import org.xml.sax.Attributes;
import org.xml.sax.helpers.DefaultHandler;

final class LiftOutages {
    static final String URL = "https://brokenlifts.org/rss";
    private static long loadedAt;
    private static Map<String, List<String>> latest = Collections.emptyMap();

    static boolean supports(String id) { return id.matches("900[0-9]{6}"); }

    static List<String> forStop(String id) throws Exception {
        return all().getOrDefault(id, Collections.emptyList());
    }

    static synchronized Map<String, List<String>> all() throws Exception {
        long now = android.os.SystemClock.elapsedRealtime();
        if (loadedAt == 0 || now - loadedAt >= 900000) {
            HttpURLConnection connection = (HttpURLConnection) new URL(URL).openConnection();
            connection.setConnectTimeout(5000);
            connection.setReadTimeout(5000);
            try (InputStream input = connection.getInputStream()) {
                latest = parse(input);
                loadedAt = now;
            } finally { connection.disconnect(); }
        }
        return latest;
    }

    static Map<String, List<String>> parse(InputStream input) throws Exception {
        SAXParserFactory factory = SAXParserFactory.newInstance();
        factory.setFeature("http://xml.org/sax/features/external-general-entities", false);
        factory.setFeature("http://xml.org/sax/features/external-parameter-entities", false);
        Map<String, List<String>> entries = new HashMap<>();
        boolean[] channel = {false};
        factory.newSAXParser().parse(input, new DefaultHandler() {
            boolean item;
            String field;
            String station;
            String title;
            final StringBuilder text = new StringBuilder();

            @Override public org.xml.sax.InputSource resolveEntity(String publicId, String systemId)
                    throws org.xml.sax.SAXException {
                throw new org.xml.sax.SAXException("External entities are unsupported");
            }

            @Override public void startElement(String uri, String local, String name, Attributes attributes) {
                if (name.equals("channel")) channel[0] = true;
                if (name.equals("item")) { item = true; station = null; title = null; }
                if (item && (name.equals("hafas-nr") || name.equals("title"))) {
                    field = name;
                    text.setLength(0);
                }
            }

            @Override public void characters(char[] chars, int start, int length) {
                if (field != null) text.append(chars, start, length);
            }

            @Override public void endElement(String uri, String local, String name) {
                if (name.equals(field)) {
                    if (name.equals("hafas-nr")) station = text.toString().trim();
                    else title = text.toString().trim();
                    field = null;
                }
                if (name.equals("item")) {
                    if (station != null && supports(station) && title != null && !title.isEmpty())
                        entries.computeIfAbsent(station, key -> new ArrayList<>()).add(title);
                    item = false;
                }
            }
        });
        if (!channel[0]) throw new java.io.IOException("Lift feed channel missing");
        return entries;
    }
}
