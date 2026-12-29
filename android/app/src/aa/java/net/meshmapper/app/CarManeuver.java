package net.meshmapper.app;

import static androidx.car.app.navigation.model.Maneuver.*;

import androidx.car.app.navigation.model.Maneuver;
import java.util.Map;

/** Translate the OSRM fields into AndroidX manoeuvres. */
final class CarManeuver {
    private CarManeuver() {}

    // A missing or ambiguous direction must never become a guessed turn.
    static Maneuver from(Map<?, ?> data) {
        String type = String.valueOf(data.get("type"));
        String direction = String.valueOf(data.get("modifier"));
        boolean left = direction.equals("left") || direction.endsWith(" left");
        boolean right = direction.equals("right") || direction.endsWith(" right");
        boolean slight = direction.startsWith("slight ");
        boolean sharp = direction.startsWith("sharp ");
        boolean leftTraffic = "left".equals(data.get("drivingSide"));
        boolean rightTraffic = "right".equals(data.get("drivingSide"));

        if (type.equals("roundabout") || type.equals("rotary") || type.equals("roundabout turn")
                || type.equals("exit roundabout") || type.equals("exit rotary")) {
            if (!(data.get("clockwise") instanceof Boolean) && !leftTraffic && !rightTraffic)
                return null;
            boolean cw = data.get("clockwise") instanceof Boolean value ? value : leftTraffic;
            if (type.startsWith("exit "))
                return new Maneuver.Builder(cw ? TYPE_ROUNDABOUT_EXIT_CW : TYPE_ROUNDABOUT_EXIT_CCW).build();
            if (data.get("exit") instanceof Number exit && exit.longValue() > 0
                    && exit.longValue() <= Integer.MAX_VALUE) {
                return new Maneuver.Builder(cw ? TYPE_ROUNDABOUT_ENTER_AND_EXIT_CW
                                               : TYPE_ROUNDABOUT_ENTER_AND_EXIT_CCW)
                    .setRoundaboutExitNumber(exit.intValue()).build();
            }
            return new Maneuver.Builder(cw ? TYPE_ROUNDABOUT_ENTER_CW : TYPE_ROUNDABOUT_ENTER_CCW).build();
        }

        int kind;
        if (type.equals("arrive")) {
            kind = left ? TYPE_DESTINATION_LEFT : right ? TYPE_DESTINATION_RIGHT
                : direction.equals("straight") ? TYPE_DESTINATION_STRAIGHT : TYPE_DESTINATION;
        } else if (direction.equals("uturn")) {
            if (!leftTraffic && !rightTraffic) return null;
            kind = type.equals("on ramp")
                ? (leftTraffic ? TYPE_ON_RAMP_U_TURN_RIGHT : TYPE_ON_RAMP_U_TURN_LEFT)
                : (leftTraffic ? TYPE_U_TURN_RIGHT : TYPE_U_TURN_LEFT);
        } else if (type.equals("merge")) {
            kind = left ? TYPE_MERGE_LEFT : right ? TYPE_MERGE_RIGHT : TYPE_MERGE_SIDE_UNSPECIFIED;
        } else if (type.equals("new name")) {
            kind = TYPE_NAME_CHANGE;
        } else if (direction.equals("straight")) {
            kind = TYPE_STRAIGHT;
        } else if (left || right) {
            kind = switch (type) {
                case "fork" -> left ? TYPE_FORK_LEFT : TYPE_FORK_RIGHT;
                case "off ramp" -> slight
                    ? (left ? TYPE_OFF_RAMP_SLIGHT_LEFT : TYPE_OFF_RAMP_SLIGHT_RIGHT)
                    : (left ? TYPE_OFF_RAMP_NORMAL_LEFT : TYPE_OFF_RAMP_NORMAL_RIGHT);
                case "on ramp" -> sharp
                    ? (left ? TYPE_ON_RAMP_SHARP_LEFT : TYPE_ON_RAMP_SHARP_RIGHT)
                    : slight ? (left ? TYPE_ON_RAMP_SLIGHT_LEFT : TYPE_ON_RAMP_SLIGHT_RIGHT)
                             : (left ? TYPE_ON_RAMP_NORMAL_LEFT : TYPE_ON_RAMP_NORMAL_RIGHT);
                case "turn", "end of road", "continue", "notification" -> sharp
                    ? (left ? TYPE_TURN_SHARP_LEFT : TYPE_TURN_SHARP_RIGHT)
                    : slight ? (left ? TYPE_TURN_SLIGHT_LEFT : TYPE_TURN_SLIGHT_RIGHT)
                             : (left ? TYPE_TURN_NORMAL_LEFT : TYPE_TURN_NORMAL_RIGHT);
                default -> TYPE_UNKNOWN;
            };
        } else {
            return null;
        }
        return kind == TYPE_UNKNOWN ? null : new Maneuver.Builder(kind).build();
    }
}
