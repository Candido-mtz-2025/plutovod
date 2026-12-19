package com.medialite.airviewsender.tx04;

import java.nio.ByteBuffer;

/** Pixel analysis is performed on a small GPU-downsampled image, bottom row first. */
public final class CropMath {
    public static final int OFF=0,AUTO=1,MANUAL=2;
    public static final class Edges {
        public final float left,right,top,bottom;
        public Edges(float l,float r,float t,float b){
            left=bounded(l);right=bounded(r);top=bounded(t);bottom=bounded(b);
        }
        static float bounded(float x){return Math.max(0,Math.min(.24f,x));}
        public boolean near(Edges e,float eps){return Math.abs(left-e.left)<=eps&&Math.abs(right-e.right)<=eps&&Math.abs(top-e.top)<=eps&&Math.abs(bottom-e.bottom)<=eps;}
    }
    public static final Edges NONE=new Edges(0,0,0,0);
    public static int[] output(int w,int h,int side,int mode){
        if(mode==OFF)return new int[]{w,h};
        int a=side<=854?768:side<=1024?1024:1280;
        int b=a*9/16;
        return w>=h?new int[]{a,b}:new int[]{b,a};
    }
    public static int[] fit(int sw,int sh,int dw,int dh,Edges e){
        double cw=sw*(1.0-e.left-e.right),ch=sh*(1.0-e.top-e.bottom);
        double s=Math.min(dw/cw,dh/ch);
        int w=Math.min(dw,Math.max(1,(int)Math.round(cw*s))),h=Math.min(dh,Math.max(1,(int)Math.round(ch*s)));
        return new int[]{(dw-w)/2,(dh-h)/2,w,h};
    }
    static int index(int w,int h,int edge,int depth,int coord){
        int x,y;
        if(edge<2){x=edge==0?depth:w-1-depth;y=coord;}
        else{x=coord;y=edge==2?h-1-depth:depth;}
        return 4*(y*w+x);
    }
    static int v(ByteBuffer b,int at){return b.get(at)&255;}
    static boolean same(ByteBuffer b,int a,int c){
        for(int k=0;k<3;k++)if(Math.abs(v(b,a+k)-v(b,c+k))>18)return false;
        return true;
    }
    static boolean flat(ByteBuffer b,int w,int h,int edge,int depth,int ref){
        int len=edge<2?h:w,hits=0;
        for(int i=2;i<=14;i++)if(same(b,index(w,h,edge,depth,i*len/16),ref))hits++;
        return hits>=12;
    }
    static float edge(ByteBuffer b,int w,int h,int edge){
        int n=edge<2?w:h,len=edge<2?h:w;
        int ref=index(w,h,edge,0,len/2),d=0,max=n*24/100;
        while(d<max&&flat(b,w,h,edge,d,ref))d++;
        // Do not mistake an exceptionally large flat scene for a border.
        if(d<2||d>=max)return 0;
        return (d-0.4f)/n;
    }
    public static Edges detect(ByteBuffer b,int w,int h){
        if(w<32||h<32||b.capacity()<4*w*h)return null;
        int lo=765,hi=0,bright=0;
        for(int y=3;y<=7;y++)for(int x=3;x<=7;x++){
            int i=4*((h*y/10)*w+(w*x/10)),s=v(b,i)+v(b,i+1)+v(b,i+2);
            lo=Math.min(lo,s);hi=Math.max(hi,s);if(s>120)bright++;
        }
        if(bright<6||hi-lo<30)return null;
        return new Edges(edge(b,w,h,0),edge(b,w,h,1),edge(b,w,h,2),edge(b,w,h,3));
    }
    public static final class Stable {
        private Edges candidate=NONE,active=NONE; private int hits=0;
        public Edges update(Edges next){
            if(next==null){hits=0;return active;}
            if(next.near(candidate,.018f))hits++;else{candidate=next;hits=1;}
            if(hits>=3){active=candidate;hits=3;}
            return active;
        }
    }
}
