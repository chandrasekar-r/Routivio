package app.routivio;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.util.List;

public class StopFallback {
    private static String body;
    private static int calls;
    public static void main(String[] args) throws Exception {
        URL.setURLStreamHandlerFactory(protocol->new URLStreamHandler(){
            @Override protected URLConnection openConnection(URL url){
                return new HttpURLConnection(url){
                    public boolean usingProxy(){return false;}
                    public void connect(){}
                    public void disconnect(){}
                    public InputStream getInputStream() throws IOException{
                        calls++;
                        if(body.equals("timeout"))throw new SocketTimeoutException();
                        return new ByteArrayInputStream(body.getBytes(StandardCharsets.UTF_8));
                    }
                };
            }
        });
        Geo point=Geo.at(35.895,14.509);
        MappedStops.Source source=name->new FileInputStream("Routivio/Directory/"+name);
        for(String response:new String[]{"[]","timeout"}){
            body=response;
            Boards.Stop stop=Boards.stops(point,source).get(0);
            assert stop.id.startsWith("osm:") && stop.mapped!=null;
            int before=calls;
            assert Boards.departures(stop).isEmpty() && calls==before;
        }
        body="[{\"stopId\":\"provider\",\"name\":\"Board\",\"lat\":35.895,\"lon\":14.509}]";
        List<Boards.Stop> stops=Boards.stops(point,source);
        assert stops.size()==1 && stops.get(0).id.equals("provider");
        body="timeout";
        try{Boards.stops(Geo.at(0,0),source);throw new AssertionError();}
        catch(SocketTimeoutException expected){}
        System.out.println("PASS Java stop fallback, provider priority, local ID isolation and outage");
    }
}
