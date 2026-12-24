package app.routivio;

import android.graphics.*;
import java.util.ArrayList;
import java.util.Comparator;

/** Static city geometry is recorded once between camera or tile changes. */
final class Scene {
    private final Paint paint=new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path face=new Path(), roof=new Path();
    private final ArrayList<Buildings.Block> blocks=new ArrayList<>();
    private final Picture city=new Picture();
    private Camera3D recorded, cam;
    private static final Comparator<Buildings.Block> ORDER=Comparator.comparingDouble(b->b.depth);

    void clear(){blocks.clear();}
    void add(Buildings tile){blocks.addAll(tile.blocks);}
    void dirty(){recorded=null;}
    boolean cached(Camera3D camera){return recorded==camera;}
    void city(Canvas c,Camera3D camera,boolean following){
        cam=camera;
        if(cam.rise==0)return;
        if(cached(cam)){c.drawPicture(city);return;}
        Canvas out=following?c:city.beginRecording((int)(cam.cx*2),(int)(cam.cy*2));
        int count=0;
        for(int i=0;i<blocks.size();i++){
            Buildings.Block b=blocks.get(i);
            double dx=(b.x-cam.center.x)*cam.scale, dy=(b.y-cam.center.y)*cam.scale;
            double x=dx*cam.cos+dy*cam.sin,y=dy*cam.cos-dx*cam.sin;
            double radius=b.radius*cam.scale, h=b.height*cam.meter;
            double margin=1+(radius-y)*cam.rise/cam.focal;
            if(radius<2 || Math.abs(x)>cam.cx*margin+radius ||
                    y*cam.run+radius < -cam.cy*margin || y*cam.run-radius-h*cam.rise>cam.cy*margin)continue;
            b.depth=y;
            blocks.set(count++,b);
        }
        blocks.subList(count,blocks.size()).clear();
        blocks.sort(ORDER);
        for(int i=0;i<count;i++)building(out,blocks.get(i));
        if(!following){city.endRecording();recorded=cam;c.drawPicture(city);}
    }

    private void building(Canvas c,Buildings.Block b){
        double x0=((b.x-cam.center.x)*cam.cos+(b.y-cam.center.y)*cam.sin)*cam.scale;
        double z=Math.min(cam.focal*.32,b.height*cam.meter);
        double base=Math.min(z,b.base*cam.meter);
        float[] p=b.xy;
        roof.rewind();
        roof.setFillType(Path.FillType.EVEN_ODD);
        int start=0;
        while(start<p.length){
            int end=start;
            while(end<p.length && !Float.isNaN(p[end]))end+=2;
            float ax=0,ay=0,bx=0,by=0;
            for(int i=start;i<=end;i+=2){
                int j=i==end?start:i;
                double x=x0+(p[j]*cam.cos+p[j+1]*cam.sin)*cam.scale;
                double y=b.depth+(p[j+1]*cam.cos-p[j]*cam.sin)*cam.scale;
                double s=cam.perspective(y,base),t=cam.perspective(y,z);
                float lx=(float)(cam.cx+x*s),ly=(float)(cam.cy+(y*cam.run-base*cam.rise)*s);
                float hx=(float)(cam.cx+x*t),hy=(float)(cam.cy+(y*cam.run-z*cam.rise)*t);
                if(i==start)roof.moveTo(hx,hy);
                else{
                    roof.lineTo(hx,hy);
                    if((lx-ax)*(by-ay)>(ly-ay)*(bx-ax)){
                        face.rewind();face.moveTo(ax,ay);face.lineTo(lx,ly);
                        face.lineTo(hx,hy);face.lineTo(bx,by);face.close();
                        paint.setColor(ly>ay?0xff263954:0xff1a2c46);
                        c.drawPath(face,paint);
                    }
                }
                ax=lx;ay=ly;bx=hx;by=hy;
            }
            roof.close(); start=end+2;
        }
        paint.setColor(b.height>20?0xff455d78:0xff364e69);
        c.drawPath(roof,paint);
    }

    // Model coordinates in local right, forward and up axes. Project every
    // vertex independently so the perspective also works at the screen edges.
    private double x,y,right,forward,unit;
    private int side,end;
    private void vertex(double r,double f,double h,boolean first){
        double u=x+unit*(right*r+forward*f),v=y+unit*(forward*r-right*f),z=h*unit;
        double s=cam.perspective(v,z);
        float px=(float)(cam.cx+u*s),py=(float)(cam.cy+(cam.run*v-cam.rise*z)*s);
        if(first){face.rewind();face.moveTo(px,py);}else face.lineTo(px,py);
    }
    private void fill(Canvas c,int color){
        face.close();paint.setColor(color);c.drawPath(face,paint);
    }
    private void deck(Canvas c,double w,double a,double b,double h,int color){
        vertex(-w,a,h,true);vertex(w,a,h,false);vertex(w,b,h,false);vertex(-w,b,h,false);fill(c,color);
    }
    private void flank(Canvas c,double w,double a,double b,double low,double high,int color){
        vertex(w,a,low,true);vertex(w,b,low,false);vertex(w,b,high,false);vertex(w,a,high,false);fill(c,color);
    }
    private void panel(Canvas c,double a,double b,double f,double low,double high,int color){
        vertex(a,f,low,true);vertex(b,f,low,false);vertex(b,f,high,false);vertex(a,f,high,false);fill(c,color);
    }
    private static int shade(int col,int amount){
        return Color.rgb(Color.red(col)*amount/100,Color.green(col)*amount/100,Color.blue(col)*amount/100);
    }
    private void orient(Geo position,double heading){
        x=cam.across(position);y=cam.depth(position);
        right=Math.cos(heading)*cam.cos+Math.sin(heading)*cam.sin;
        forward=Math.sin(heading)*cam.cos-Math.cos(heading)*cam.sin;
        double eye=cam.focal*cam.rise-y;
        side=eye*forward-x*right>0?1:-1;
        end=-eye*right-x*forward>0?1:-1;
    }

    void train(Canvas c,Rail rail,int tint){
        unit=rail.unit;
        double w=rail.width/2,l=rail.length/2,h=2.6;
        int body=rail.suburban?0xff8c3030:rail.regional?0xffcd2436:0xfff8cc17;
        int band=rail.suburban?0xffedb943:rail.regional?0xffe6ebef:0xff282527;
        int glass=0xff102034;
        // Joints sit behind both cars. At a bend their axis connects the two centers.
        for(int i=1;i<rail.visible;i++){
            Geo a=rail.centers[i-1],b=rail.centers[i];
            orient(a.toward(b,.5),Math.atan2(a.x-b.x,b.y-a.y));
            double half=rail.gap/2+.24, width=w*(rail.articulated?.8:.32);
            flank(c,side*width,-half,half,.2,h*.85,0xff26282e);
            deck(c,width,-half,half,h*.85,0xff414651);
        }
        for(int j=0;j<rail.visible;j++){
            int i=rail.order[j];
            orient(rail.centers[i],rail.headings[i]);
            double nose=i==0?w*.55:0,tail=i==rail.count-1?w*.55:0;
            double lo=-l+tail,hi=l-nose;
            double bevel=end>0?nose:tail;
            double cabWidth=w-bevel;
            double eye=cam.focal*cam.rise-y;
            double lateral=eye*forward-x*right,longitudinal=-eye*right-x*forward;
            // Each wall shares the exact endpoints of its roof edge.
            flank(c,side*w,lo,hi,0,h,shade(body,side>0?86:96));
            flank(c,side*w,lo,hi,0,.54,shade(body,62));
            flank(c,side*w,lo,hi,.54,.8,band);
            int bays=Math.max(2,(int)((hi-lo)/(rail.width*.62)));
            double step=(hi-lo)/bays;
            for(int k=0;k<bays;k++){
                double start=lo+(k+.1)*step,stop=start+.8*step;
                flank(c,side*w,start,stop,1,rail.regional?1.5:2.17,glass);
                if(rail.regional)flank(c,side*w,start,stop,1.67,2.24,glass);
            }
            panel(c,-cabWidth,cabWidth,end*l,0,h,shade(body,80));
            panel(c,-cabWidth,cabWidth,end*l,.54,.8,band);
            if(bevel>0){
                panel(c,-cabWidth*.9,cabWidth*.9,end*l,1,2.28,glass);
                for(int sign=-1;sign<=1;sign+=2){
                    panel(c,sign*cabWidth*.58,sign*cabWidth*.9,end*l,.32,.56,end>0?0xffffffe5:0xffff4242);
                }
            }
            for(int f=-1;f<=1;f+=2){
                double cut=f>0?nose:tail;
                if(cut==0)continue;
                for(int r=-1;r<=1;r+=2){
                    if(r*lateral+f*longitudinal<=unit*(w+l-cut))continue;
                    vertex(r*w,f*(l-cut),0,true);vertex(r*(w-cut),f*l,0,false);
                    vertex(r*(w-cut),f*l,h,false);vertex(r*w,f*(l-cut),h,false);
                    fill(c,shade(body,90));
                }
            }
            vertex(-w,lo,h,true);vertex(-w,hi,h,false);
            vertex(-w+nose,l,h,false);vertex(w-nose,l,h,false);
            vertex(w,hi,h,false);vertex(w,lo,h,false);
            vertex(w-tail,-l,h,false);vertex(-w+tail,-l,h,false);
            fill(c,rail.suburban?0xffa4a8ae:rail.regional?0xffbfcbda:0xffffdd64);
            deck(c,w*.45,-l*.22,l*.22,h,0xff8b929b);
            if(i==0){
                deck(c,w*.6,hi-.56,hi-.12,h,glass);
                deck(c,w*.7,lo+.12,lo+.45,h,tint);
            }
        }
    }

    void vehicle(Canvas c,Geo position,double heading,int mode,int tint,float density,boolean selected){
        orient(position,heading);
        unit=Math.max(density*.8,Math.min(density*1.65,cam.meter*.46))*(selected?1.35:1);
        boolean boat=mode==4;
        int body=mode==0?0xffffc420:tint;
        double w=boat?8:5.6,l=17;
        deck(c,w+1,-l-1,l+1,0,0x64030b19);
        if(boat){
            flank(c,side*w,-l,l,0,4,tint);
            panel(c,-w,w,end*l,0,4,shade(tint,68));
            deck(c,w,-l,l,4,0xffcbf2fa);
            l=11;w=5;
        }
        double base=boat?4:1.6,top=base+9;
        if(!boat){
            deck(c,w-.6,-l,l,base,0xff07101b);
        }
        flank(c,side*w,-l,l,base,top,shade(body,side>0?83:96));
        if(!boat){
            for(int i=-1;i<=1;i+=2){
                double axle=i*(l-6);
                for(int ring=0;ring<2;ring++){
                    double radius=ring==0?2.45:1.1;
                    for(int j=0;j<10;j++){
                        double a=j*Math.PI/5;
                        vertex(side*w,axle+radius*Math.cos(a),2.45+radius*Math.sin(a),j==0);
                    }
                    fill(c,ring==0?0xff07111c:0xff9aa9bd);
                }
            }
        }
        panel(c,-w,w,end*l,base,top,shade(body,end>0?100:75));
        int glass=0xff0a1f37;
        flank(c,side*w,-l+.5,l-.5,base+3,top-.7,glass);
        for(double f=-l+1;f<l-4;f+=5)
            flank(c,side*w,f,f+4,base+3.6,top-1,0xff365a76);
        panel(c,1-w,w-1,end*l,base+3,top-.5,glass);
        panel(c,-2,2,end*l,top-2,top-1,0xfffcd34c);
        int light=end>0?0xfffffadc:0xffff475c;
        panel(c,-w+.5,-w+3,end*l,base+1,base+2.2,light);
        panel(c,w-3,w-.5,end*l,base+1,base+2.2,light);
        deck(c,w,-l,l,top,body);
        deck(c,w-.7,-l+1,l-1,top,0xfff0f5ff);
        flank(c,side*3,-9,4,top,top+1.5,0xff708299);
        panel(c,-3,3,end>0?4:-9,top,top+1.5,0xff95a6b8);
        deck(c,3,-9,4,top+1.5,0xffc7d4e4);
    }
}
