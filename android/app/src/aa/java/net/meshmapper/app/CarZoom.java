package net.meshmapper.app;

import java.util.Map;

/** MapLibre zoom with separate speed, manoeuvre and manual adjustments. */
final class CarZoom {
    private double cruising = 15, automatic = 15, bias;
    private boolean approaching;

    double update(double metresPerSecond, Map<?, ?> guidance) {
        // Separate entry and exit thresholds avoid switching at every GPS fix.
        if (metresPerSecond > 23) cruising = 13.5;
        else if (metresPerSecond < 7) cruising = 15;
        else if ((cruising == 15 && metresPerSecond > 10)
                || (cruising == 13.5 && metresPerSecond < 20)) cruising = 14.5;

        Object distance = guidance == null ? null : guidance.get("distance");
        double threshold = Math.max(120, Math.min(350, metresPerSecond * 12));
        approaching = distance instanceof Number && !guidance.containsKey("off")
            && ((Number) distance).doubleValue() <= threshold + (approaching ? 45 : 0);
        automatic = approaching ? Math.max(15, cruising + .5) : cruising;
        return clamp(automatic + bias);
    }

    double adjust(double current, int delta) {
        double next = clamp(current + delta);
        if (next != current) bias = next - automatic;
        return next;
    }

    private static double clamp(double zoom) {
        return Math.max(7, Math.min(17, zoom));
    }
}
