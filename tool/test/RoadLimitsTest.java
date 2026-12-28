package net.meshmapper.app;

import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Paths;

public class RoadLimitsTest {
    private static void check(boolean result) {
        if (!result) throw new AssertionError();
    }
    public static void main(String[] args) throws Exception {
        ByteBuffer b=ByteBuffer.allocate(54);
        b.putInt(0x4d4d5231).putInt(1).putInt(0).putInt(20).putInt(34);
        b.putInt(1000).putInt(0).putInt(1000).putInt(2000).put((byte)50);
        b.putInt(1100).putInt(0).putInt(1100).putInt(2000).put((byte)80);
        RoadLimits test=new RoadLimits(b);
        check(test.match(.001,.001,4)==50);
        check(test.match(.0011,.001,4)==80);
        check(test.match(.00105,.001,4)==0);
        check(test.match(.001,.001,30)==0);
        check(test.match(.002,.001,4)==0);
        check(!RoadLimits.over(50,50));
        check(!RoadLimits.over(80,0));
        check(RoadLimits.over(51,50));
        if(args.length==0)return;
        ByteBuffer index=ByteBuffer.wrap(Files.readAllBytes(Paths.get(args[0])));
        RoadLimits sa=new RoadLimits(index);
        int accepted=0, hills=0;
        for(int i=0;i<index.getInt(4);i++){
            int offset=index.getInt(12+i*12),end=offset+index.getInt(16+i*12);
            for(int p=offset;p<end;p+=17){
                int speed=index.get(p+16)&255;
                if(speed==0)continue;
                double lat=(index.getInt(p)+index.getInt(p+8))/2e6;
                double lon=(index.getInt(p+4)+index.getInt(p+12))/2e6;
                int result=sa.match(lat,lon,5);
                if(result==0)continue;
                check(result==speed);
                accepted++;
                if(lat>-35.15 && lat<-35 && lon>138.8 && lon<139)hills++;
                break;
            }
        }
        System.out.println("Matched tiles "+accepted+" including "+hills+" around Mount Barker");
        check(hills>0);
    }
}
