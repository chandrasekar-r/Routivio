package app.routivio;

import java.nio.*;
import java.nio.charset.StandardCharsets;
import java.util.*;

/** Decode just polygon footprints and elevation tags from an OpenMapTiles MVT. */
final class Buildings {
    final List<Block> blocks=new ArrayList<>();
    static final class Block {
        final float[] xy;
        final double x,y,radius,base,height;
        double depth;
        Block(float[] xy,double x,double y,double radius,double base,double height){
            this.xy=xy; this.x=x; this.y=y; this.radius=radius;
            this.base=base; this.height=height;
        }
    }

    private static long number(ByteBuffer b){
        long n=0;
        for(int shift=0;shift<64;shift+=7){
            int v=b.get()&255;
            n|=(long)(v&127)<<shift;
            if(v<128)return n;
        }
        throw new IllegalArgumentException("Invalid varint");
    }
    private static ByteBuffer field(ByteBuffer b){
        int n=Math.toIntExact(number(b));
        ByteBuffer slice=b.slice().order(ByteOrder.LITTLE_ENDIAN);
        slice.limit(n);
        b.position(b.position()+n);
        return slice;
    }
    private static void skip(ByteBuffer b,int key){
        switch(key&7){
            case 0:number(b);break;
            case 1:b.position(b.position()+8);break;
            case 2:field(b);break;
            case 5:b.position(b.position()+4);break;
            default:throw new IllegalArgumentException("Invalid wire type");
        }
    }
    private static int signed(ByteBuffer b){
        int n=(int)number(b);
        return (n>>>1)^-(n&1);
    }
    private static double value(ByteBuffer b){
        if(!b.hasRemaining())return 0;
        switch((int)number(b)){
            case 21:return b.getFloat();
            case 25:return b.getDouble();
            case 32:case 40:case 56:return number(b);
            case 48:return signed(b);
            default:return 0;
        }
    }
    Buildings(byte[] data,int x,int y){
        ByteBuffer b=ByteBuffer.wrap(data);
        while(b.hasRemaining()){
            int k=(int)number(b);
            if(k!=26){skip(b,k);continue;}
            ByteBuffer layer=field(b), scan=layer.duplicate();
            while(scan.hasRemaining()){
                int tag=(int)number(scan);
                if(tag==10){
                    if(StandardCharsets.UTF_8.decode(field(scan)).toString().equals("building")){
                        decode(layer,x,y);
                        return;
                    }
                    break;
                }
                skip(scan,tag);
            }
        }
    }
    private void decode(ByteBuffer b,int x,int y){
        List<String> keys=new ArrayList<>();
        List<Double> values=new ArrayList<>();
        int extent=4096;
        b.mark();
        while(b.hasRemaining()){
            int k=(int)number(b);
            switch(k){
                case 26:keys.add(StandardCharsets.UTF_8.decode(field(b)).toString());break;
                case 34:values.add(value(field(b)));break;
                case 40:extent=(int)number(b);break;
                default:skip(b,k);
            }
        }
        if(extent<=0)return;
        b.reset();
        while(b.hasRemaining() && blocks.size()<20000){
            int k=(int)number(b);
            if(k!=18){skip(b,k);continue;}
            ByteBuffer f=field(b), geom=null;
            double h=8,base=0;
            boolean hidden=false;
            while(f.hasRemaining()){
                int t=(int)number(f);
                if(t==34)geom=field(f);
                else if(t==18){
                    ByteBuffer tags=field(f);
                    while(tags.hasRemaining()){
                        String name=keys.get((int)number(tags));
                        double v=values.get((int)number(tags));
                        if(name.equals("render_height"))h=v;
                        if(name.equals("render_min_height"))base=v;
                        if(name.equals("hide_3d"))hidden=v!=0;
                    }
                }else skip(f,t);
            }
            if(!hidden && geom!=null && h>base && base>=0 && h<1000)
                polygon(geom,x,y,extent,base,h);
        }
    }
    // Store offsets from a double precision center. NaN separates courtyard rings.
    private void polygon(ByteBuffer b,int tx,int ty,int extent,double base,double h){
        if(b.remaining()>100000)return;
        float[] pts=new float[b.remaining()*2];
        int n=0,x=0,y=0;

        while(b.hasRemaining()){
            int op=(int)number(b),count=op>>>3;
            if((op&7)==7)continue;
            if((op&7)==1 && n>0){pts[n++]=Float.NaN;pts[n++]=Float.NaN;}
            else if((op&7)!=1 && (op&7)!=2)return;
            for(int i=0;i<count;i++){
                x+=signed(b); y+=signed(b);

                pts[n++]=x;pts[n++]=y;
            }
        }
        int first=0;
        for(int start=0;start<n;){
            int end=start;
            while(end<n && !Float.isNaN(pts[end]))end+=2;
            if(end-start<6)return;
            double area=0;
            for(int i=start,j=end-2;i<end;j=i,i+=2)
                area+=pts[j]*pts[i+1]-pts[i]*pts[j+1];
            if(area>0 && start>first){
                block(Arrays.copyOfRange(pts,first,start-2),tx,ty,extent,base,h);
                first=start;
            }
            start=end+2;
        }
        if(n-first>=6)block(Arrays.copyOfRange(pts,first,n),tx,ty,extent,base,h);
    }
    private void block(float[] pts,int tx,int ty,int extent,double base,double h){
        int n=pts.length;
        double left=Double.MAX_VALUE,right=-left,top=left,bottom=right;
        for(int i=0;i<n;i+=2){
            if(Float.isNaN(pts[i]))continue;
            left=Math.min(pts[i],left);right=Math.max(pts[i],right);
            top=Math.min(pts[i+1],top);bottom=Math.max(pts[i+1],bottom);
        }
        double mx=(left+right)*.5,my=(top+bottom)*.5,unit=1.0/(extent*16384.0);
        for(int i=0;i<n;i+=2){
            pts[i]=(float)((pts[i]-mx)*unit);pts[i+1]=(float)((pts[i+1]-my)*unit);
        }
        blocks.add(new Block(pts,(tx+mx/extent)/16384,(ty+my/extent)/16384,
                Math.hypot(right-left,bottom-top)*unit*.5,base,h));
    }
}
