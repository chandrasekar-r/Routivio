package app.routivio;
import java.util.*;
import java.io.*;
public class StopCheck {
    public static void main(String[] args) throws Exception {
        Geo p=Geo.at(Double.parseDouble(args[0]),Double.parseDouble(args[1]));
        List<Boards.Stop> result=MappedStops.nearby(p,name->new FileInputStream("Routivio/Directory/"+name),
                args.length>4?java.time.Instant.parse(args[4]):java.time.Instant.now());
        if(args.length>3)assert result.stream().allMatch(stop->stop.id.contains(args[3]));
        if(args.length>5)assert result.get(0).mapped.contains(args[5]);
        assert args[2].equals(result.isEmpty()?"empty":"found");
        Set<String> ids=new HashSet<>();
        long distance=0;
        for(Boards.Stop stop:result){
            assert stop.mapped!=null && !stop.name.isEmpty() && (stop.id.startsWith("osm:") || stop.id.startsWith("local:")) && ids.add(stop.id);
            assert stop.distance>=distance && stop.distance<=2000;
            distance=stop.distance;
        }
        System.out.println(result.size());
    }
}
