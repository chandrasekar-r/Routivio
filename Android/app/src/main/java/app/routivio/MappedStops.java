package app.routivio;

import java.io.*;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.time.*;
import java.time.format.DateTimeFormatter;

final class MappedStops {
    interface Source { InputStream open(String name) throws IOException; }
    private static BufferedReader read(Source source,String name) throws IOException {
        return new BufferedReader(new InputStreamReader(source.open("Stops/"+name+".tsv"),StandardCharsets.UTF_8));
    }
    static List<Boards.Stop> nearby(Geo center,Source source) throws IOException {
        return nearby(center,source,Instant.now());
    }
    static List<Boards.Stop> nearby(Geo center,Source source,Instant now) throws IOException {
        Map<String,Boards.Stop> stops=new HashMap<>();
        List<Boards.Stop> scheduled=new ArrayList<>();
        try(BufferedReader index=read(source,"index")){
            String line;
            while((line=index.readLine())!=null){
                String[] r=line.split("\\t");
                Geo anchor=Geo.at(Double.parseDouble(r[1]),Double.parseDouble(r[2]));
                if(center.meters(anchor)>Double.parseDouble(r[3])+2100)continue;
                try(BufferedReader tile=read(source,r[0])){
                    boolean frequency=r[0].startsWith("freq");
                    boolean airport=r[0].startsWith("air");
                    int column=5;
                    if(frequency){
                        String[] header=tile.readLine().split("\t");
                        String date=now.atZone(ZoneId.of(header[0])).toLocalDate()
                                .format(DateTimeFormatter.BASIC_ISO_DATE)+"=";
                        column=-1;
                        for(String key:header)if(key.startsWith(date))column=5+Integer.parseInt(key.substring(date.length()));
                        if(column<5)continue;
                    }
                    String record;
                    while((record=tile.readLine())!=null){
                        String[] v=record.split("\\t",-1);
                        Geo point=Geo.at(Double.parseDouble(v[1]),Double.parseDouble(v[2]));
                        double distance=center.meters(point);
                        if(distance>2000)continue;
                        String id=(frequency || airport?"local:"+r[0]+":":"osm:"+r[0]+":")+v[0];
                        String description=frequency?v[column].replace(" | ","\n"):
                                (airport?"Airport":v[3])+(v[5].isEmpty()?"":" · "+v[5]);
                        Boards.Stop stop=new Boards.Stop(v[4],id,point,(long)distance,false,description);
                        if(frequency){
                            if(!description.isEmpty())scheduled.add(stop);
                        }else stops.put(id,stop);
                    }
                }
            }
        }
        List<Boards.Stop> result=scheduled.isEmpty()?new ArrayList<>(stops.values()):scheduled;
        result.sort(Comparator.comparingLong((Boards.Stop stop)->stop.distance).thenComparing(stop->stop.id));
        return result.subList(0,Math.min(result.size(),40));
    }
}
