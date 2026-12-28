package net.meshmapper.app;
import java.util.Locale;

public class SpeedUnitsTest {
    public static void main(String[] args) {
        assert SpeedUnits.miles("system",null,Locale.UK);
        assert SpeedUnits.miles("system",null,Locale.US);
        assert !SpeedUnits.miles("system",null,Locale.forLanguageTag("en-AU"));
        assert !SpeedUnits.miles("system",null,Locale.forLanguageTag("en-US-u-ms-metric"));
        assert SpeedUnits.miles("system",true,Locale.FRANCE);
        assert !SpeedUnits.miles("system",false,Locale.US);
        assert !SpeedUnits.miles("metric",true,Locale.US);
        assert SpeedUnits.miles("imperial",false,Locale.FRANCE);
        assert SpeedUnits.fromKmh(48.28032,true)==30;
        assert SpeedUnits.fromKmh(100,true)==62;
        assert SpeedUnits.fromKmh(90,false)==90;
    }
}
