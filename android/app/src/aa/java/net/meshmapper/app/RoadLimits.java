package net.meshmapper.app;

import java.nio.ByteBuffer;

/** Read-only index of numeric, unconditional OSM maxspeed tags in km/h. */
final class RoadLimits {
    private final ByteBuffer roads;
    private final int count;

    RoadLimits(ByteBuffer data) {
        roads = data;
        if (roads.getInt(0) != 0x4d4d5231)
            throw new IllegalArgumentException("Unknown road format");
        count = roads.getInt(4);
    }

    int match(double lat, double lon, double accuracy) {
        if (!(accuracy > 0 && accuracy <= 15))
            return 0;
        int key = (int) Math.floor(lat * 100) * 40000 + (int) Math.floor(lon * 100);
        int low = 0, high = count;
        while (low < high) {
            int mid = (low + high) >>> 1;
            if (roads.getInt(8 + mid * 12) < key)
                low = mid + 1;
            else
                high = mid;
        }
        int index = 8 + low * 12;
        if (low == count || roads.getInt(index) != key)
            return 0;
        int start = roads.getInt(index + 4), end = start + roads.getInt(index + 8);
        double scale = .11132 * Math.cos(Math.toRadians(lat));
        double closest = Double.POSITIVE_INFINITY, conflict = Double.POSITIVE_INFINITY;
        int limit = 0;
        for (int p = start; p < end; p += 17) {
            double y = (roads.getInt(p) - lat * 1e6) * .11132;
            double x = (roads.getInt(p + 4) - lon * 1e6) * scale;
            double dy = (roads.getInt(p + 8) - roads.getInt(p)) * .11132;
            double dx = (roads.getInt(p + 12) - roads.getInt(p + 4)) * scale;
            double t = Math.max(0, Math.min(1, -(x * dx + y * dy) / (dx * dx + dy * dy)));
            double distance = Math.hypot(x + t * dx, y + t * dy);
            int speed = roads.get(p + 16) & 255;
            if (distance < closest) {
                if (speed != limit)
                    conflict = closest;
                closest = distance;
                limit = speed;
            } else if (speed != limit) {
                conflict = Math.min(distance, conflict);
            }
        }
        return closest <= 12 && conflict > closest + Math.max(6, accuracy) ? limit : 0;
    }

    static boolean over(int kmh, int limit) {
        return limit > 0 && kmh > limit;
    }
}
