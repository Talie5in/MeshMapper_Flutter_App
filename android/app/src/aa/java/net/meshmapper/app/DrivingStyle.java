package net.meshmapper.app;

/** Compact OpenMapTiles style for the car. Layer IDs also anchor coverage. */
final class DrivingStyle {
    static String resolve(String choice, boolean night) {
        return choice == null || "auto".equals(choice) ? (night ? "night" : "day") : choice;
    }

    static String firstRoad(String style) {
        // Match-phone uses OpenFreeMap's original styles.
        return switch (style) {
            case "liberty" -> "tunnel_motorway_link_casing";
            case "bright" -> "tunnel-service-track-casing";
            case "dark" -> "road_area_pier";
            default -> "service";
        };
    }

    static boolean usePhoneStyle(String style) {
        return "liberty".equals(style) || "bright".equals(style) || "dark".equals(style);
    }

    private static final String SATELLITE = """
        "imagery":{"type":"raster","tileSize":256,"maxzoom":17,
          "attribution":"Imagery © Esri and contributors",
          "tiles":["https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}"]},
        """;

    private static final String LAND = """
        {"id":"park","type":"fill","source":"osm","source-layer":"park",
          "paint":{"fill-color":"@park"}},
        {"id":"water","type":"fill","source":"osm","source-layer":"water",
          "paint":{"fill-color":"@water"}},
        """;

    private static String road(String id, String classes, int min, String color, double width) {
        double extra = id.endsWith("-edge") ? 1.8 : 0;
        return String.format(java.util.Locale.ROOT, """
            {"id":"%s","type":"line","source":"osm","source-layer":"transportation","minzoom":%d,
             "filter":["in","class",%s],
             "layout":{"line-join":"round","line-cap":"round"},
             "paint":{"line-color":"%s","line-width":["interpolate",["exponential",1.35],["zoom"],
               7,0.65,12,%s,14,%s,17,%s]}},
            """, id, min, classes, color, width * .55 + extra, width + extra, width * 2.3 + extra);
    }

    static String json(String style) {
        boolean satellite = "satellite".equals(style);
        boolean dark = !"day".equals(style);
        String edge = dark ? "#101d2c" : "#718295";
        String local = "\"minor\",\"living_street\",\"residential\",\"unclassified\",\"road\"";
        String main = "\"secondary\",\"tertiary\"";
        String arterial = "\"motorway\",\"trunk\",\"primary\"";
        return String.format(java.util.Locale.ROOT, """
            {"version":8,"glyphs":"https://tiles.openfreemap.org/fonts/{fontstack}/{range}.pbf",
             "sources":{%s"osm":{"type":"vector","url":"https://tiles.openfreemap.org/planet"}},
             "layers":[
              {"id":"land","type":"background","paint":{"background-color":"%s"}},
              %s
              %s
              {"id":"street-names","type":"symbol","source":"osm","source-layer":"transportation_name",
               "minzoom":12,"filter":["in","class",%s,%s,%s],
               "layout":{"symbol-placement":"line","symbol-spacing":330,"text-pitch-alignment":"viewport",
                "text-field":["coalesce",["get","name"],["get","ref"],""],
                "text-font":["Noto Sans Regular"],"text-size":["interpolate",["linear"],["zoom"],12,13,16,17]},
               "paint":{"text-color":"%s","text-halo-color":"%s","text-halo-width":2}},
              {"id":"places","type":"symbol","source":"osm","source-layer":"place","maxzoom":14,
               "filter":["in","class","city","town","village","suburb"],
               "layout":{"text-field":"{name}","text-font":["Noto Sans Regular"],"text-size":15},
               "paint":{"text-color":"%s","text-halo-color":"%s","text-halo-width":2}}
             ]}
            """, satellite ? SATELLITE : "", dark ? "#162231" : "#cbd4dd",
                satellite ? "{\"id\":\"aerial\",\"type\":\"raster\",\"source\":\"imagery\"},"
                    : LAND.replace("@park", dark ? "#1b3d38" : "#bbdcc2")
                          .replace("@water", dark ? "#124a6b" : "#93ccec"),
                road("service", "\"service\"", 14, dark ? "#667a8e" : "#b3bec7", 1.6)
                    + road("local-edge", local, 12, edge, 3.6)
                    + road("local", local, 12, dark ? "#a2b5c9" : "#ffffff", 3.6)
                    + road("main-edge", main, 10, edge, 5.5)
                    + road("main", main, 10, dark ? "#e4edf5" : "#fff9dd", 5.5)
                    + road("arterial-edge", arterial, 7, edge, 7.5)
                    + road("arterial", arterial, 7, dark ? "#ffc266" : "#ffbc50", 7.5),
                local, main, arterial, dark ? "#ffffff" : "#142437", dark ? edge : "#ffffff",
                dark ? "#f2f6fb" : "#304258", dark ? edge : "#ffffff");
    }
}
