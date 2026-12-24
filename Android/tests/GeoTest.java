package app.routivio;

/** Run with java -ea after compiling Geo.java and this file. */
public class GeoTest {
    public static void main(String[] args) {
        Geo berlin=Geo.at(52.521,13.412);
        assert berlin.berlin() && berlin.validTransitPoint();
        assert !Geo.at(48.206,16.349).berlin();
        assert Math.abs(berlin.lat()-52.521)<1e-8;
        assert Math.abs(berlin.lon()-13.412)<1e-8;
        Geo.Path path=Geo.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@",1e5);
        assert path.points.length==3;
        assert Math.abs(path.point(1).lon()+126.453)<1e-6;
        for(int i=0;i<=100;i++) {
            double u=i/100.0;
            assert Math.abs(path.nearest(path.point(u))-u)<1e-7;
        }
        for(double cadence:new double[]{5,10,15}) for(double ratio:new double[]{0,.6,1,2}) {
            double last=0;
            for(int i=1;i<=(cadence+7.5)*60;i++){
                double p=Geo.progress(i/60.0,cadence,ratio);
                assert p>last && p<=1;
                last=p;
            }
            assert Geo.progress(cadence+4.46,cadence,ratio)<1;
            assert Geo.progress(cadence+20,cadence,ratio)==1;
        }
        System.out.println("PASS: projection, polyline, matching and 12 delayed-fix cases");
    }
}
