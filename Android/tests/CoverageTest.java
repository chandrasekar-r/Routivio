package app.routivio;

import java.nio.file.Files;
import java.nio.file.Paths;
import java.time.Instant;
import org.json.JSONArray;

public class CoverageTest {
    public static void main(String[] args) throws Exception {
        for(String row:Files.readAllLines(Paths.get("Routivio/Directory/places.tsv"))){
            String[] fields=row.split("\t");
            assert Geo.at(Double.parseDouble(fields[4]),Double.parseDouble(fields[5])).validTransitPoint();
        }
        String text=Files.readString(Paths.get("Build/coverage/replay.json"));
        Instant start=Instant.parse("2026-01-01T10:00:30Z");
        Transit.Batch batch=Transit.parseEurope(new JSONArray(text),start);
        assert batch.rides.size()==32;
        for(Transit.Ride r:batch.rides){
            Actor actor=new Actor(r,0);
            Geo initial=null;
            for(int i=0;i<300;i++){
                long ms=Math.round(1000*i/60.0);
                actor.sample(ms,start.toEpochMilli()+ms,true);
                Camera3D cam=new Camera3D(actor.position,50000000,1080,1800,.84,actor.heading);
                assert cam.x(actor.position)==540 && cam.y(actor.position)==900;
                if(i==0)initial=actor.position;
                if(i==299)assert initial.distance(actor.position)>0 && Math.abs(cam.y(initial)-900)>.01;
            }
        }
        System.out.println("PASS Android • 32 segments, 9600 centered follow frames");
    }
}
