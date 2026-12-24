package app.routivio;

/** Deterministic Follow replay, independent of Android UI and network services. */
public final class RailTest {
    static final Geo origin=Geo.at(52.52,13.41);
    static final double world=40075017*Math.cos(Math.toRadians(origin.lat()));
    static Geo point(double east,double north){
        return new Geo(origin.x+east/world,origin.y-north/world);
    }
    static final Geo.Path corner=new Geo.Path(point(-300,0),origin,point(0,300));

    static void turn(String line,int mode,int count,int hz,double pitch){
        Transit.Ride ride=new Transit.Ride(line,line,"",mode,null,corner,0,60000);
        Actor actor=new Actor(ride,0);
        Rail rail=actor.rail;
        assert rail.count==count;
        double bearing=Math.PI/2;
        Geo[] last=new Geo[count];
        for(int frame=0;frame<6*hz;frame++){
            long time=27000+Math.round(frame*1000.0/hz);
            actor.sample(time,time,true);
            double diff=actor.heading-bearing;
            bearing+=Math.atan2(Math.sin(diff),Math.cos(diff))*-Math.expm1(-4.0/hz);
            Camera3D cam=new Camera3D(actor.position,world*9,1080,1920,pitch,bearing);
            actor.layoutRail(cam,3,null);
            assert rail.visible==count;
            assert cam.x(rail.centers[0])==540 && cam.y(rail.centers[0])==960;
            boolean[] seen=new boolean[count];
            for(int i=0;i<count;i++){
                int k=rail.order[i];
                assert !seen[k];
                seen[k]=true;
                if(i>0)assert rail.depths[rail.order[i-1]]<=rail.depths[k];
                Geo p=rail.centers[i];
                assert Float.isFinite(cam.x(p)) && Float.isFinite(cam.y(p));
                if(frame>0)assert last[i].meters(p)<.25 : "discontinuous car "+i;
                last[i]=p;
                assert rail.hitDistance(cam,cam.x(p),cam.y(p))<.01;
            }
            if(frame==5*hz){
                assert Math.abs(rail.headings[0])<.05;
                assert Math.abs(rail.headings[count-1]-Math.PI/2)<.01;
            }
        }
    }

    static void spacing(){
        Rail s=Rail.forLine(3,"S5",true);
        assert s.count==8 && s.length==18.4;
        assert Rail.forLine(1,"M4",true).count==7;
        assert Rail.forLine(1,"12",true).count==5;
        assert Rail.forLine(2,"U2",true).count==8;
        assert Rail.forLine(2,"U5",true).count==6;
        assert Rail.forLine(3,"RE1",true).regional;
        assert Rail.forLine(3,"S1",false).count==6;
        assert Rail.forLine(0,"M44",true)==null && Rail.forLine(4,"F1",true)==null;
        for(double scale:new double[]{1,4,12}){
            Camera3D cam=new Camera3D(origin,world*scale,1080,1920,0,0);
            s.layout(cam,3,origin,Math.PI/2,null,0,1,null);
            assert Math.abs(cam.x(origin)-cam.x(s.centers[1])-19.2*s.unit)<.001;
            s.layout(cam,3,origin,-Math.PI/2,corner,.5,-1,null);
            assert s.centers[1].y<origin.y;
            s.layout(cam,3,origin,0,corner,0,1,null);
            assert s.visible==1;
        }
        Geo.Path first=new Geo.Path(point(-300,0),origin);
        Geo.Path second=new Geo.Path(origin,point(0,300));
        Actor train=new Actor(new Transit.Ride("x","S5","",3,null,first,0,30000),0);
        train.sample(29999,29999,true);
        train.segment(new Transit.Ride("x","S5","",3,null,second,30000,60000),30000,30000);
        train.sample(30000,30000,true);
        train.layoutRail(new Camera3D(origin,world*9,1080,1920,1,0),3,null);
        assert train.rail.visible==8 && train.rail.centers[7].x<origin.x;
    }

    static void radar(){
        Camera3D cam=new Camera3D(origin,world*9,1080,1920,1,0);
        Actor tram=new Actor(new Transit.Ride("r","M4","",1,origin,null,0,0),0);
        tram.layoutRail(cam,3,null);
        assert tram.rail.visible==0;
        tram.layoutRail(cam,3,corner);
        assert tram.rail.visible==7;
        tram.accept(new Transit.Ride("r","M4","",1,point(0,20),null,0,0),5000,true,corner);
        tram.sample(9000,0,true);
        tram.layoutRail(cam,3,corner);
        assert tram.rail.centers[6].x<origin.x && tram.rail.visible==7;
        tram.accept(new Transit.Ride("r","M4","",1,point(0,30),null,0,0),10000,false,null);
        tram.layoutRail(cam,3,null);
        assert tram.rail.visible==7 && tram.rail.centers[6].y>tram.position.y;
    }

    public static void main(String[] args){
        radar();
        spacing();
        for(int hz:new int[]{60,90,120})for(double pitch:new double[]{0,Math.toRadians(59),Math.toRadians(65)}){
            turn("S5",3,8,hz,pitch);
            turn("M4",1,7,hz,pitch);
        }
        System.out.println("PASS: S5/M4 turns, centered Follow, car depth, scale, selection and handoff (9720 frames)");
    }
}
