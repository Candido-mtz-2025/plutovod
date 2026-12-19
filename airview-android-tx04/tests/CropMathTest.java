package com.medialite.airviewsender.tx04;
import java.nio.ByteBuffer;
public final class CropMathTest {
    static void check(boolean ok,String reason){if(!ok)throw new AssertionError(reason);}
    static ByteBuffer picture(int w,int h,int left,int right,int top,int bottom,boolean dark){
        ByteBuffer b=ByteBuffer.allocate(w*h*4);
        for(int y=0;y<h;y++)for(int x=0;x<w;x++){
            boolean bar=x<left||x>=w-right||y<bottom||y>=h-top;
            int val=dark?0:70+(x*19+y*23)%175;
            int c=4*(y*w+x);
            b.put(c,(byte)(bar?32:val));b.put(c+1,(byte)(bar?22:val));b.put(c+2,(byte)(bar?55:val));b.put(c+3,(byte)255);
        }
        return b;
    }
    public static void main(String[] args){
        int w=128,h=96;
        CropMath.Edges a=CropMath.detect(picture(w,h,10,0,0,0,false),w,h);
        check(a!=null&&a.left>.065&&a.left<.09&&a.right==0&&a.top==0&&a.bottom==0,"one-sided camera stripe");
        CropMath.Edges both=CropMath.detect(picture(w,h,10,10,5,7,false),w,h);
        check(both!=null&&both.left>.06&&both.right>.06&&both.top>.04&&both.bottom>.05,"four edges");
        check(CropMath.detect(picture(w,h,0,0,0,0,true),w,h)==null,"dark scene must not produce crop");
        CropMath.Stable s=new CropMath.Stable();
        check(s.update(a).left==0&&s.update(a).left==0&&s.update(a).left==a.left,"three stable observations");
        check(s.update(null).left==a.left,"preserve in dark scene");
        CropMath.Edges none=CropMath.detect(picture(w,h,0,0,0,0,false),w,h);
        check(none!=null&&none.near(CropMath.NONE,.001f),"full image remains unchanged");
        s.update(none);s.update(none);check(s.update(none).left==0,"remove stale crop");
        int[] light=CropMath.output(848,384,854,CropMath.AUTO);check(light[0]==768&&light[1]==432,"light 16:9");
        int[] rotated=CropMath.output(384,848,854,CropMath.MANUAL);check(rotated[0]==432&&rotated[1]==768,"portrait");
        int[] original=CropMath.output(848,384,854,CropMath.OFF);check(original[0]==848&&original[1]==384,"original fallback");
        int[] fit=CropMath.fit(848,384,768,432,new CropMath.Edges(.10f,.10f,0,0));
        check(fit[2]==763&&fit[3]==432,"preserve proportions around 16:9");
        for(int side:new int[]{854,1024,1280}){int[] v=CropMath.output(848,384,side,CropMath.AUTO);check(v[0]%16==0&&v[1]%16==0&&v[0]*v[1]<=1280*720,"RX03 AVX limits");}
        System.out.println("TX04 crop geometry, colored one-sided/four borders, dark scenes, rotation and RX03 limits: PASS");
    }
}
