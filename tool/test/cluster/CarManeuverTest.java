package net.meshmapper.app;

import static androidx.car.app.navigation.model.Maneuver.*;
import androidx.car.app.navigation.model.Maneuver;
import java.util.Map;

public final class CarManeuverTest {
    private static void check(String type, String modifier, int expected) {
        Maneuver result = CarManeuver.from(Map.of("type", type, "modifier", modifier));
        assert result.getType() == expected : type + " " + modifier;
    }

    public static void main(String[] args) {
        check("turn", "left", TYPE_TURN_NORMAL_LEFT);
        check("end of road", "right", TYPE_TURN_NORMAL_RIGHT);
        check("turn", "slight right", TYPE_TURN_SLIGHT_RIGHT);
        check("turn", "sharp left", TYPE_TURN_SHARP_LEFT);
        check("continue", "straight", TYPE_STRAIGHT);
        check("fork", "slight left", TYPE_FORK_LEFT);
        check("merge", "right", TYPE_MERGE_RIGHT);
        check("merge", "", TYPE_MERGE_SIDE_UNSPECIFIED);
        check("on ramp", "sharp right", TYPE_ON_RAMP_SHARP_RIGHT);
        check("off ramp", "slight left", TYPE_OFF_RAMP_SLIGHT_LEFT);
        check("arrive", "", TYPE_DESTINATION);
        check("arrive", "right", TYPE_DESTINATION_RIGHT);
        check("arrive", "left", TYPE_DESTINATION_LEFT);
        assert CarManeuver.from(Map.of("type", "turn", "modifier", "uturn",
            "drivingSide", "left")).getType() == TYPE_U_TURN_RIGHT;
        assert CarManeuver.from(Map.of("type", "continue", "modifier", "uturn",
            "drivingSide", "right")).getType() == TYPE_U_TURN_LEFT;
        for (boolean cw : new boolean[]{true, false}) {
            for (String type : new String[]{"roundabout", "rotary", "roundabout turn"}) {
                Maneuver circle = CarManeuver.from(Map.of("type", type, "clockwise", cw, "exit", 3));
                assert circle.getType() == (cw ? TYPE_ROUNDABOUT_ENTER_AND_EXIT_CW
                                                : TYPE_ROUNDABOUT_ENTER_AND_EXIT_CCW);
                assert circle.getRoundaboutExitNumber() == 3;
                Maneuver entry = CarManeuver.from(Map.of("type", type, "clockwise", cw, "exit", 0));
                assert entry.getType() == (cw ? TYPE_ROUNDABOUT_ENTER_CW : TYPE_ROUNDABOUT_ENTER_CCW);
            }
            Maneuver leave = CarManeuver.from(Map.of("type", "exit rotary", "clockwise", cw, "exit", 2));
            assert leave.getType() == (cw ? TYPE_ROUNDABOUT_EXIT_CW : TYPE_ROUNDABOUT_EXIT_CCW);
        }
        assert CarManeuver.from(Map.of("type", "turn")) == null;
        assert CarManeuver.from(Map.of("type", "roundabout")) == null;
        assert CarManeuver.from(Map.of("type", "unrecognised", "modifier", "left")) == null;
    }
}
