package net.meshmapper.app;

import static androidx.car.app.navigation.model.Maneuver.*;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Typeface;
import androidx.car.app.model.CarIcon;
import androidx.car.app.navigation.model.Maneuver;
import androidx.car.app.navigation.model.Step;
import androidx.core.graphics.PathParser;
import androidx.core.graphics.drawable.IconCompat;
import java.util.Map;
import java.util.Objects;

/** Shared between the navigation template and the trip published to the cluster. */
final class CarStep {
    private String lastCue;
    private Map<?, ?> lastData;
    private Step lastStep;

    Step build(Map<?, ?> guide) {
        String cue = (String) guide.get("cue");
        Map<?, ?> data = (Map<?, ?>) guide.get("maneuver");
        // Distance and ETA change every fix. Only redraw when the instruction changes.
        if (lastStep != null && cue.equals(lastCue) && Objects.equals(data, lastData))
            return lastStep;
        Step.Builder step = new Step.Builder(cue);
        if (data != null) {
            if (data.get("road") instanceof String road && !road.trim().isEmpty()) step.setRoad(road);
            Maneuver maneuver = CarManeuver.from(data);
            if (maneuver != null) step.setManeuver(withIcon(maneuver));
        }
        lastStep = step.build();
        lastData = data;
        lastCue = cue;
        return lastStep;
    }

    private static Maneuver withIcon(Maneuver maneuver) {
        int kind = maneuver.getType();
        boolean mirror = switch (kind) {
            case TYPE_TURN_NORMAL_LEFT, TYPE_TURN_SHARP_LEFT, TYPE_TURN_SLIGHT_LEFT,
                 TYPE_ON_RAMP_NORMAL_LEFT, TYPE_ON_RAMP_SHARP_LEFT, TYPE_ON_RAMP_SLIGHT_LEFT,
                 TYPE_OFF_RAMP_NORMAL_LEFT, TYPE_OFF_RAMP_SLIGHT_LEFT, TYPE_FORK_LEFT,
                 TYPE_MERGE_LEFT, TYPE_U_TURN_LEFT, TYPE_ON_RAMP_U_TURN_LEFT,
                 TYPE_ROUNDABOUT_ENTER_CCW, TYPE_ROUNDABOUT_EXIT_CCW,
                 TYPE_ROUNDABOUT_ENTER_AND_EXIT_CCW -> true;
            default -> false;
        };
        // Draw a clockwise ring or a rightward turn. Reflect only the geometry.
        String path = switch (kind) {
            case TYPE_TURN_NORMAL_LEFT, TYPE_TURN_NORMAL_RIGHT,
                 TYPE_ON_RAMP_NORMAL_LEFT, TYPE_ON_RAMP_NORMAL_RIGHT,
                 TYPE_OFF_RAMP_NORMAL_LEFT, TYPE_OFF_RAMP_NORMAL_RIGHT ->
                "M30 112 V58 Q30 42 46 42 H107 M81 16 L107 42 L81 68";
            case TYPE_TURN_SHARP_LEFT, TYPE_TURN_SHARP_RIGHT,
                 TYPE_ON_RAMP_SHARP_LEFT, TYPE_ON_RAMP_SHARP_RIGHT ->
                "M27 112 V29 Q27 12 40 25 L103 88 M66 88 H103 V51";
            case TYPE_TURN_SLIGHT_LEFT, TYPE_TURN_SLIGHT_RIGHT,
                 TYPE_ON_RAMP_SLIGHT_LEFT, TYPE_ON_RAMP_SLIGHT_RIGHT,
                 TYPE_OFF_RAMP_SLIGHT_LEFT, TYPE_OFF_RAMP_SLIGHT_RIGHT,
                 TYPE_FORK_LEFT, TYPE_FORK_RIGHT ->
                "M36 112 V83 Q36 73 44 65 L92 17 M54 17 H92 V55";
            case TYPE_MERGE_LEFT, TYPE_MERGE_RIGHT ->
                "M81 112 V16 M55 42 L81 16 L107 42 M20 112 L81 51";
            case TYPE_STRAIGHT -> "M64 112 V16 M36 44 L64 16 L92 44";
            case TYPE_U_TURN_LEFT, TYPE_U_TURN_RIGHT,
                 TYPE_ON_RAMP_U_TURN_LEFT, TYPE_ON_RAMP_U_TURN_RIGHT ->
                "M26 113 V50 A34 34 0 0 1 94 50 V91 M71 68 L94 91 L117 68";
            case TYPE_ROUNDABOUT_ENTER_CW, TYPE_ROUNDABOUT_ENTER_CCW,
                 TYPE_ROUNDABOUT_ENTER_AND_EXIT_CW, TYPE_ROUNDABOUT_ENTER_AND_EXIT_CCW ->
                "M60 117 V103 A44 44 0 1 1 104 59 M87 44 L104 62 L119 43";
            case TYPE_ROUNDABOUT_EXIT_CW, TYPE_ROUNDABOUT_EXIT_CCW ->
                "M56 111 A36 36 0 1 1 81 50 L111 17 M77 17 H111 V51";
            case TYPE_DESTINATION, TYPE_DESTINATION_LEFT, TYPE_DESTINATION_RIGHT,
                 TYPE_DESTINATION_STRAIGHT -> "M32 114 V15 L107 40 L32 66";
            default -> null;
        };
        if (path == null) return maneuver;
        Bitmap bitmap = Bitmap.createBitmap(128, 128, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(bitmap);
        Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        paint.setColor(Color.WHITE);
        paint.setStyle(Paint.Style.STROKE);
        paint.setStrokeWidth(12);
        paint.setStrokeCap(Paint.Cap.ROUND);
        paint.setStrokeJoin(Paint.Join.ROUND);
        canvas.save();
        if (mirror) canvas.scale(-1, 1, 64, 64);
        canvas.drawPath(PathParser.createPathFromPathData(path), paint);
        canvas.restore();
        Maneuver.Builder builder = new Maneuver.Builder(kind);
        int exit = maneuver.getRoundaboutExitNumber();
        if (exit > 0) {
            builder.setRoundaboutExitNumber(exit);
            paint.setStyle(Paint.Style.FILL);
            paint.setTypeface(Typeface.DEFAULT_BOLD);
            paint.setTextSize(exit < 10 ? 48 : 35);
            paint.setTextAlign(Paint.Align.CENTER);
            String text = Integer.toString(exit);
            if (paint.measureText(text) <= 54)
                canvas.drawText(text, mirror ? 68 : 60, 59 - (paint.ascent() + paint.descent()) / 2, paint);
        }
        return builder.setIcon(new CarIcon.Builder(IconCompat.createWithBitmap(bitmap)).build()).build();
    }
}
