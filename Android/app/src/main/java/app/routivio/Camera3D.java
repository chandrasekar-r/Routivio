package app.routivio;

/** Pinhole camera. Local axes are east, south and elevation, all in pixels. */
final class Camera3D {
    final Geo center, min, max;
    final double scale, meter, cx, cy, focal, sin, cos, rise, run;
    final float[] ground;
    Camera3D(Geo center, double scale, int width, int height, double pitch, double bearing) {
        this.center=center;
        this.scale=scale;
        meter=scale/(40075017*Math.cos(Math.toRadians(center.lat())));
        cx=width*.5; cy=height*.5;
        focal=Math.max(1,Math.max(width,height)*1.85);
        sin=Math.sin(bearing); cos=Math.cos(bearing);
        rise=Math.sin(pitch); run=Math.cos(pitch);
        double p=sin*rise/focal, q=-cos*rise/focal;
        ground=new float[]{
            (float)(cos+cx*p),(float)(sin+cx*q),(float)cx,
            (float)(-sin*run+cy*p),(float)(cos*run+cy*q),(float)cy,
            (float)p,(float)q,1};
        double x0=center.x,x1=x0,y0=center.y,y1=y0;
        for(int i=0;i<4;i++){
            Geo g=unproject((i&1)*width,(i>>1)*height);
            x0=Math.min(x0,g.x); x1=Math.max(x1,g.x);
            y0=Math.min(y0,g.y); y1=Math.max(y1,g.y);
        }
        min=new Geo(x0,y0); max=new Geo(x1,y1);
    }
    Geo unproject(double x,double y){
        double south=(y-cy)/(run+(y-cy)*rise/focal);
        double east=(x-cx)*(1-south*rise/focal);
        return new Geo(center.x+(east*cos-south*sin)/scale,center.y+(east*sin+south*cos)/scale);
    }
    double depth(Geo g){return ((g.y-center.y)*cos-(g.x-center.x)*sin)*scale;}
    double across(Geo g){return ((g.x-center.x)*cos+(g.y-center.y)*sin)*scale;}
    double perspective(double y,double z){return focal/Math.max(1,focal-y*rise-z*run);}
    float x(Geo g){return (float)(cx+across(g)*perspective(depth(g),0));}
    float y(Geo g){double d=depth(g);return (float)(cy+d*run*perspective(d,0));}
}
