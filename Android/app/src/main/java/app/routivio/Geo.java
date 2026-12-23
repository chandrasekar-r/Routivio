package app.routivio;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/** Web Mercator world coordinates, independent of screen size and zoom. */
final class Geo {
    final double x, y;
    Geo(double x, double y) { this.x=x; this.y=y; }
    static Geo at(double lat, double lon) {
        double phi = Math.toRadians(Math.max(-85, Math.min(85,lat)));
        return new Geo((lon+180)/360, (1-Math.log(Math.tan(Math.PI/4+phi/2))/Math.PI)/2);
    }
    double lat() { return Math.toDegrees(Math.atan(Math.sinh(Math.PI*(1-2*y)))); }
    double lon() { return x*360-180; }
    String pair() { return lat()+","+lon(); }
    boolean berlin() { return lat()>=52.33 && lat()<=52.687 && lon()>=13.08 && lon()<=13.78; }
    boolean europe() { return lat()>=27 && lat()<=82 && lon()>=-32 && lon()<=70; }
    double distance(Geo q) { return Math.hypot(q.x-x,q.y-y); }
    double meters(Geo q) { return distance(q)*40075017*Math.cos(Math.toRadians(lat())); }
    Geo toward(Geo q, double t) { return new Geo(x+(q.x-x)*t,y+(q.y-y)*t); }

    static final class Path {
        final Geo[] points;
        final double[] chain;
        final double length;
        Path(Geo... points) {
            if (points.length<2) throw new IllegalArgumentException("Need two points");
            this.points=points;
            chain=new double[points.length];
            for(int i=1;i<points.length;i++) chain[i]=chain[i-1]+points[i].distance(points[i-1]);
            length=chain[chain.length-1];
        }
        Geo point(double progress) {
            if(progress<=0 || length==0) return points[0];
            if(progress>=1) return points[points.length-1];
            double d=length*progress;
            int k=Arrays.binarySearch(chain,d);
            if(k>=0) return points[k];
            int i=-k-1;
            return points[i-1].toward(points[i],(d-chain[i-1])/(chain[i]-chain[i-1]));
        }
        double nearest(Geo p) {
            double best=Double.MAX_VALUE, result=0;
            for(int i=1;i<points.length;i++) {
                Geo a=points[i-1], b=points[i];
                double dx=b.x-a.x,dy=b.y-a.y, len=dx*dx+dy*dy;
                if(len==0) continue;
                double t=Math.min(1,Math.max(0,((p.x-a.x)*dx+(p.y-a.y)*dy)/len));
                double dist=p.distance(a.toward(b,t));
                if(dist<best) { best=dist; result=(chain[i-1]+t*Math.sqrt(len))/length; }
            }
            return result;
        }
    }

    static Path decode(String encoded,double precision) {
        List<Geo> points=new ArrayList<>();
        int[] xy={0,0};
        for(int i=0;i<encoded.length();) {
            for(int axis=0;axis<2;axis++) {
                int n=0,shift=0,b;
                do {
                    if(i>=encoded.length() || shift>30) throw new IllegalArgumentException("Malformed polyline");
                    b=encoded.charAt(i++)-63;
                    if(b<0 || b>63) throw new IllegalArgumentException("Malformed polyline");
                    n|=(b&31)<<shift;
                    shift+=5;
                } while(b>=32);
                xy[axis]+=(n>>>1)^-(n&1);
            }
            points.add(at(xy[0]/precision,xy[1]/precision));
        }
        return new Path(points.toArray(new Geo[0]));
    }

    // Accelerate into the report interval and brake over one late poll.
    static double progress(double elapsed,double cadence,double speedRatio) {
        double entry=1.6, brake=7.5, end=cadence+brake;
        if(elapsed<=0) return 0;
        if(elapsed>=end) return 1;
        double v=Math.min(2,speedRatio)/end;
        double cruise=(1-entry*v/2)/(end-(entry+brake)/2);
        if(elapsed<entry) return v*elapsed+(cruise-v)*elapsed*elapsed/(2*entry);
        if(elapsed>cadence) return 1-cruise*(end-elapsed)*(end-elapsed)/(2*brake);
        return (v-cruise)*entry/2+cruise*elapsed;
    }
}
