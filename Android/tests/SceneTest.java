package app.routivio;

import java.nio.file.*;

public final class SceneTest {
    static final Geo a=Geo.at(52.52,13.41), b=Geo.at(52.5205,13.41), c=Geo.at(52.5205,13.4108);
    static final Geo.Path corner=new Geo.Path(a,b,c);
    static Transit.Ride ride(Geo fix,Geo.Path path,long start,long end){
        return new Transit.Ride("test","M44","",0,fix,path,start,end);
    }
    static void projection(){
        for(double pitch:new double[]{0,Math.toRadians(48)})for(int i=0;i<36;i++){
            Camera3D cam=new Camera3D(a,60000000,1080,1800,pitch,Math.toRadians(i*10));
            for(int x=0;x<=1080;x+=60)for(int y=0;y<=1800;y+=60){
                Geo g=cam.unproject(x,y);
                assert Math.abs(cam.x(g)-x)<.001 && Math.abs(cam.y(g)-y)<.001;
                assert g.x>=cam.min.x && g.y>=cam.min.y && g.x<=cam.max.x && g.y<=cam.max.y;
                float[] m=cam.ground;
                double u=(g.x-a.x)*cam.scale,v=(g.y-a.y)*cam.scale,w=m[6]*u+m[7]*v+1;
                assert Math.abs((m[0]*u+m[1]*v+m[2])/w-x)<.001;
                assert Math.abs((m[3]*u+m[4]*v+m[5])/w-y)<.001;
            }
        }
    }
    static double motion(int hz){
        Actor bus=new Actor(ride(a,corner,0,0),0);
        bus.accept(ride(c,corner,0,0),5000,true,null);
        double turn=0;
        for(int i=1;i<=12*hz;i++){
            long time=5000+Math.round(i*1000.0/hz);
            Geo previous=bus.position;
            double prior=bus.heading;
            bus.sample(time,0,true);
            assert previous.meters(bus.position)>0;
            assert previous.meters(bus.position)<.35;
            assert Math.abs(bus.heading-prior)<.15;
            if(i==5*hz)turn=bus.heading;
        }
        assert Math.abs(bus.heading-Math.PI/2)<.01;
        bus.sample(17500,0,true);
        assert bus.position.meters(c)<.001;
        Actor stalled=new Actor(ride(a,corner,0,0),0);
        stalled.accept(ride(c,corner,0,0),5000,true,null);
        for(int t=5010;t<=7000;t+=10)stalled.sample(t,0,true);
        Geo before=stalled.position;
        stalled.sample(8260,0,true);
        assert stalled.recovering && before.meters(stalled.position)<1;
        for(int t=8270;t<=9600;t+=10)stalled.sample(t,0,true);
        assert !stalled.recovering && stalled.position.meters(before)>10;
        Actor estimate=new Actor(ride(null,new Geo.Path(a,b),0,10000),0);
        estimate.sample(9999,9999,true);
        estimate.segment(ride(null,new Geo.Path(b,c),10000,20000),10000,10000);
        estimate.sample(10000,10000,true);
        assert estimate.position.meters(b)<.01;
        assert estimate.heading<.02;
        for(int t=10010;t<=11000;t+=10)estimate.sample(t,t,true);
        assert estimate.heading>1.5;
        return turn;
    }
    public static void main(String[] args)throws Exception{
        projection();
        double reference=motion(120);
        for(int hz:new int[]{60,90})assert Math.abs(motion(hz)-reference)<.03;
        for(String file:args){
            Buildings tile=new Buildings(Files.readAllBytes(Paths.get(file)),0,0);
            assert !tile.blocks.isEmpty();
            for(Buildings.Block block:tile.blocks)assert block.height>block.base && block.radius>0;
            System.out.println(file+" footprints "+tile.blocks.size());
        }
        System.out.println("PASS: perspective, bearings, tile alignment, 60/90/120 Hz turns, late fixes and segment handoff");
    }
}
