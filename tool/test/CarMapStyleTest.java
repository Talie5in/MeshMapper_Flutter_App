package net.meshmapper.app;

import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Map;

public final class CarMapStyleTest {
    public static void main(String[] args) throws Exception {
        assert DrivingStyle.resolve("auto", true).equals("night");
        assert DrivingStyle.resolve("auto", false).equals("day");
        assert DrivingStyle.resolve("day", true).equals("day");
        assert DrivingStyle.resolve("night", false).equals("night");
        for (String style : new String[]{"night", "day", "satellite"}) {
            String json = DrivingStyle.json(style);
            assert json.contains(DrivingStyle.firstRoad(style));
            assert json.contains("World_Imagery") == style.equals("satellite");
            assert json.indexOf("local-edge") < json.indexOf("street-names");
            if (args.length > 0) Files.writeString(Path.of(args[0], style + ".json"), json);
        }

        CarZoom zoom = new CarZoom();
        assert zoom.update(0, null) == 15;
        assert zoom.update(12, null) == 14.5;
        assert zoom.update(8, null) == 14.5;
        assert zoom.update(27, null) == 13.5;
        assert zoom.update(22, null) == 13.5;
        assert zoom.update(27, Map.of("distance", 290.0)) == 15;
        assert zoom.update(27, Map.of("distance", 340.0)) == 15;
        assert zoom.update(27, Map.of("off", true)) == 13.5;
        assert zoom.adjust(13.5, 1) == 14.5;
        assert zoom.update(15, null) == 15.5;
        assert zoom.update(15, Map.of("distance", 60)) == 16;
        assert zoom.update(15, Map.of("distance", 800)) == 15.5;
        assert zoom.adjust(17, 1) == 17;
        assert zoom.adjust(7, -1) == 7;
    }
}
