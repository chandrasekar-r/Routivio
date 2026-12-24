package app.routivio;

import java.util.Locale;

/** Car centers and headings in route order, with a separate far-to-near draw order. */
final class Rail {
    final int count;
    final double length, width, gap;
    final boolean suburban, regional, articulated;
    final Geo[] centers;
    final double[] headings, depths;
    final int[] order;
    int visible;
    double unit;

    private Rail(int mode,int n,double length,double width,double gap,boolean suburban,boolean regional){
        count=n;
        this.length=length;
        this.width=width;
        this.gap=gap;
        this.suburban=suburban;
        this.regional=regional;
        articulated=mode==1;
        centers=new Geo[n];
        headings=new double[n];
        depths=new double[n];
        order=new int[n];
    }

    // Same dimensions in metres as RollingStock on iOS. Android groups
    // suburban and regional rail, so recognize S-Bahn by its line name.
    static Rail forLine(int mode,String line,boolean berlin){
        if(mode<1 || mode>3)return null;
        String name=line.toUpperCase(Locale.ROOT).replace(" ","");
        if(mode==1){
            if(!berlin)return new Rail(mode,5,6.6,2.4,.5,false,false);
            return name.startsWith("M")?new Rail(mode,7,40.0/7,2.4,.5,false,false)
                    :new Rail(mode,5,30.8/5,2.4,.5,false,false);
        }
        if(mode==2){
            if(berlin && name.matches("U[1-4]"))return new Rail(mode,8,12.63,2.3,.6,false,false);
            return new Rail(mode,6,berlin?16.46:16,2.65,.6,false,false);
        }
        if(name.matches("S[0-9]+[A-Z]?"))return new Rail(mode,berlin?8:6,berlin?18.4:20,3,.8,true,false);
        return new Rail(mode,5,berlin?26.8:26.4,berlin?2.784:2.8,.9,false,true);
    }

    void layout(Camera3D camera,double density,Geo lead,double heading,
                Geo.Path track,double fraction,double direction,Geo.Path previousLeg){
        // Use the very same pixels/metre for body dimensions and spacing.
        unit=Math.max(camera.meter,density*Math.max(16/length,5.5/width));
        double step=(length+gap)*unit/camera.scale;
        centers[0]=lead;
        headings[0]=heading;
        visible=1;
        if(track!=null && track.length>0){
            double f=Math.max(0,Math.min(1,fraction));
            Geo origin=track.point(f);
            double delta=Math.copySign(step/track.length,direction);
            for(int i=1;i<count;i++){
                double at=f-i*delta;
                // Don't pile multiple cars onto a single endpoint.
                Geo.Path leg=track;
                double reach=.4*delta;
                if(at<0 && previousLeg!=null && previousLeg.length>0){
                    leg=previousLeg;
                    at=1+at*track.length/leg.length;
                    reach*=track.length/leg.length;
                }
                if(at<0 || at>1)break;
                Geo p=leg.point(at), front=leg.point(at+reach), back=leg.point(at-reach);
                centers[i]=new Geo(p.x+(lead.x-origin.x),p.y+(lead.y-origin.y));
                headings[i]=Math.atan2(front.x-back.x,back.y-front.y);
                visible++;
            }
        }else{
            for(int i=1;i<count;i++){
                centers[i]=new Geo(lead.x-i*step*Math.sin(heading),lead.y+i*step*Math.cos(heading));
                headings[i]=heading;
            }
            visible=count;
        }
        for(int i=0;i<visible;i++){
            depths[i]=camera.depth(centers[i]);
            int j=i;
            while(j>0 && depths[order[j-1]]>depths[i]){
                order[j]=order[j-1];
                j--;
            }
            order[j]=i;
        }
    }

    double hitDistance(Camera3D camera,float x,float y){
        double best=Double.POSITIVE_INFINITY;
        for(int i=0;i<visible;i++)
            best=Math.min(best,Math.hypot(camera.x(centers[i])-x,camera.y(centers[i])-y));
        return best;
    }
}
