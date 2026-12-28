package net.meshmapper.app;

import java.util.Locale;

final class SpeedUnits {
    static boolean miles(String preference, Boolean carMiles, Locale locale) {
        if ("imperial".equals(preference))
            return true;
        if ("metric".equals(preference))
            return false;
        if (carMiles != null)
            return carMiles;
        String measurement = locale.getUnicodeLocaleType("ms");
        if ("metric".equals(measurement))
            return false;
        if ("ussystem".equals(measurement) || "uksystem".equals(measurement))
            return true;
        String override = locale.getUnicodeLocaleType("rg");
        String country = override != null && override.length() >= 2
            ? override.substring(0, 2).toUpperCase(Locale.ROOT)
            : locale.getCountry();
        // CLDR speed, default usage.
        return "GB".equals(country) || "US".equals(country);
    }

    static int fromKmh(double speed, boolean miles) {
        return (int) Math.round(miles ? speed / 1.609344 : speed);
    }
}
