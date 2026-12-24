package app.routivio;

final class Actor {
    Transit.Ride ride;
    Geo position,origin;
    Geo.Path path;
    final Rail rail;
    private Geo.Path track, previousLeg;
    private double fraction,direction=1;
    private boolean straight;

    void layoutRail(Camera3D camera,double density,Geo.Path cached){
        if(rail==null)return;
        if(!moving && ride.fix!=null){
            Geo.Path geometry=ride.path!=null?ride.path:cached;
            if(geometry!=null && geometry!=track)matchTrack(geometry);
        }
        if(!oriented){rail.visible=0;return;}
        rail.layout(camera,density,position,heading,track,fraction,direction,previousLeg);
    }

    private void matchTrack(Geo.Path geometry){
        double f=geometry.nearest(position);
        if(geometry.length==0 || geometry.point(f).meters(position)>50)return;
        track=geometry;
        fraction=f;
        double reach=5/(geometry.length*40075017*Math.cos(Math.toRadians(position.lat())));
        Geo from=geometry.point(f-reach), to=geometry.point(f+reach);
        double tangent=Math.atan2(to.x-from.x,from.y-to.y);
        direction=oriented && Math.cos(heading-tangent)<0?-1:1;
        if(!oriented){heading=tangent;oriented=true;}
    }
    double a,b,heading,speed,ratio,travel,cadence=5;
    long began, lastFrame;
    boolean oriented,recovering;
    long sampledAt,recoveryStart,recoveryDuration;
    Geo offset;
    double angleOffset,rawHeading;
    Geo correction;
    long correctedAt;
    void segment(Transit.Ride next,long now,long wall){
        if(ride==next)return;
        Geo target=rounded(next.path,(wall-next.start)/(double)(next.end-next.start));
        if(position!=null && position.meters(target)<75){
            correction=new Geo(position.x-target.x,position.y-target.y);
            correctedAt=now;
        }else correction=null;
        if(rail!=null && ride.end<=next.start){
            Geo.Path old=ride.path;
            previousLeg=old!=null && old.point(1).meters(next.path.point(0))<3?old:null;
        }
        recovering=false;
        ride=next;
    }
    boolean moving;
    Actor(Transit.Ride r,long now){
        ride=r;position=r.fix;began=now;
        Geo start=r.fix!=null?r.fix:r.path.point(0);
        rail=Rail.forLine(r.mode,r.line,start.berlin());
    }
    void accept(Transit.Ride r,long now,boolean animate,Geo.Path cached) {
        sample(now,0,animate);
        Geo oldFix=ride.fix;
        ride=r;
        if(oldFix.distance(r.fix)<1e-10)return;
        double seconds=(now-began)/1000.0;
        if(seconds>=2) cadence=Math.max(5,Math.min(15,Math.max(seconds,cadence*0.8+seconds*0.2)));
        began=now;
        recovering=false;
        origin=position;
        double gap=origin.meters(r.fix);
        track=null;
        if(!animate || gap>900 || gap<0.45){
            if(rail!=null && gap>=.45 && gap<=900){
                heading=Math.atan2(r.fix.x-origin.x,origin.y-r.fix.y);
                oriented=true;
            }
            position=r.fix;moving=false;speed=0;return;
        }
        path=r.path!=null?r.path:cached;
        if(path!=null){
            a=path.nearest(origin);b=path.nearest(r.fix);
            if(Math.abs(a-b)*path.length<1e-10 || path.point(a).meters(origin)>35 || path.point(b).meters(r.fix)>35 ||
                    Math.abs(b-a)*path.length>origin.distance(r.fix)*3) path=null;
        }
        straight=path==null;
        if(path==null){path=new Geo.Path(origin,r.fix);a=0;b=1;}
        travel=Math.abs(b-a)*path.length*40075017*Math.cos(Math.toRadians(origin.lat()));
        ratio=speed*(cadence+7.5)/travel;
        moving=true;
    }
    void sample(long now,long wall,boolean animate) {
        Geo previous=position;
        double angle=heading;
        long elapsed=sampledAt==0?0:now-sampledAt;
        sampledAt=now;
        if(recovering)heading=rawHeading;
        advance(now,wall,animate);
        rawHeading=heading;
        if(!animate || previous==null || elapsed>=6000){recovering=false;return;}
        if(elapsed>100 && previous.meters(position)<80 && (moving || ride.fix==null)){
            offset=new Geo(previous.x-position.x,previous.y-position.y);
            angleOffset=Math.atan2(Math.sin(angle-heading),Math.cos(angle-heading));
            recoveryDuration=Math.max(650,elapsed);
            recoveryStart=now-16;
            recovering=true;
        }
        if(recovering){
            double t=Math.min(1,Math.max(0,(now-recoveryStart)/(double)recoveryDuration));
            double blend=(1-t)*(1-t);
            position=new Geo(position.x+offset.x*blend,position.y+offset.y*blend);
            heading+=angleOffset*blend;
            recovering=t<1;
        }
    }
    private void advance(long now,long wall,boolean animate) {
        if(ride.fix==null){
            double t=(wall-ride.start)/(double)(ride.end-ride.start);
            if(!animate) t=Math.floor((wall-ride.start)/5000.0)*5000/(ride.end-ride.start);
            position=rounded(ride.path,t);
            if(animate && correction!=null){
                double weight=Math.exp(-(now-correctedAt)/650.0);
                position=new Geo(position.x+correction.x*weight,position.y+correction.y*weight);
            }
            face(ride.path,t,1,now);
            return;
        }
        if(!moving){position=ride.fix;return;}
        double dt=Math.max(0,now-began)/1000.0;
        if(!animate || dt>=cadence+7.5){moving=false;position=ride.fix;speed=0;fraction=b;return;}
        double t=Geo.progress(dt,cadence,ratio);
        double f=a+(b-a)*t;
        Geo q=rounded(path,f);
        double bias=Math.pow(Math.max(0,1-dt/2),2);
        Geo start=rounded(path,a);
        Geo finish=rounded(path,b);
        double exitBias=Math.pow(Math.max(0,1-(cadence+7.5-dt)/2),2);
        position=new Geo(q.x+(origin.x-start.x)*bias+(ride.fix.x-finish.x)*exitBias,
                q.y+(origin.y-start.y)*bias+(ride.fix.y-finish.y)*exitBias);
        speed=travel*(Geo.progress(dt+.01,cadence,ratio)-t)*100;
        face(path,f,b-a,now);
    }
    // A three-point moving average rounds corners. Shrink the window
    // near the endpoints to preserve exact arrivals.
    private Geo rounded(Geo.Path shape,double t){
        Geo q=shape.point(t);
        if(t<=0 || t>=1 || shape.points.length==2 || shape.length==0)return q;
        double meters=shape.length*40075017*Math.cos(Math.toRadians(q.lat()));
        double window=Math.min(Math.min(t,1-t),(ride.mode==0?6:10)/meters);
        Geo left=shape.point(t-window),right=shape.point(t+window);
        return new Geo(q.x*.68+(left.x+right.x)*.16,q.y*.68+(left.y+right.y)*.16);
    }
    // Look along the wheelbase and smooth the shortest turn in real time.
    void face(Geo.Path shape,double fraction,double direction,long now) {
        if(rail!=null){
            track=straight?null:shape;
            this.fraction=fraction;
            this.direction=direction;
        }
        double length=shape.length*40075017*Math.cos(Math.toRadians(position.lat()));
        if(length<.01)return;
        double half=Math.copySign((ride.mode==0?6:10)/length,direction);
        Geo from=shape.point(fraction-half),to=shape.point(fraction+half);
        if(from.distance(to)<1e-12)return;
        double delta=Math.atan2(to.x-from.x,from.y-to.y)-heading;
        double gain=oriented?-Math.expm1(-Math.max(0,now-lastFrame)/110.0):1;
        heading+=Math.atan2(Math.sin(delta),Math.cos(delta))*gain;
        oriented=true;
        lastFrame=now;
    }
}
