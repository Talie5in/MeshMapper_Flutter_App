package net.meshmapper.app;

import static org.maplibre.android.style.layers.PropertyFactory.*;

import android.app.Presentation;
import android.content.Context;
import android.graphics.*;
import android.hardware.display.DisplayManager;
import android.hardware.display.VirtualDisplay;
import android.view.Surface;
import android.view.View;
import android.view.WindowManager;
import android.widget.FrameLayout;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import org.maplibre.android.camera.CameraPosition;
import org.maplibre.android.camera.CameraUpdateFactory;

import org.maplibre.android.maps.*;
import org.maplibre.android.style.expressions.Expression;
import org.maplibre.android.style.layers.*;
import org.maplibre.android.style.sources.GeoJsonSource;

// A private display targets the host surface directly. The texture and marker
// view composite in one window. Neither a screenshot nor a physical display is read.
final class CarMapDisplay {
    interface Overlay {
        void draw(Canvas canvas, Projection projection, Map<?, ?> frame);
    }
    private VirtualDisplay display;
    private Presentation window;
    private MapView view;
    private View overlay;
    private MapLibreMap map;
    private GeoJsonSource grid, line;
    private Map<?, ?> frame;
    private List<?> rows, path;
    private CameraPosition target;
    private boolean started, ready, closed;
    private final Rect safe = new Rect();

    void open(Context context, Surface surface, Rect area, float scale, Style.Builder style,
        boolean satellite, Overlay painter, Runnable failed) {
        DisplayManager manager = (DisplayManager) context.getSystemService(Context.DISPLAY_SERVICE);
        display = manager.createVirtualDisplay("MeshMapper map", area.width(), area.height(),
            Math.round(160 * scale), surface,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY
                | DisplayManager.VIRTUAL_DISPLAY_FLAG_PRESENTATION);
        if (display == null)
            throw new IllegalStateException("No car display");
        window = new Presentation(context, display.getDisplay());
        window.getWindow().addFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE
            | WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE
            | WindowManager.LayoutParams.FLAG_HARDWARE_ACCELERATED);
        Context c = window.getContext();
        FrameLayout root = new FrameLayout(c);
        view = new MapView(c,
            MapLibreMapOptions.createFromAttributes(c)
                .textureMode(true)
                .pixelRatio(1f)
                .compassEnabled(false)
                .attributionEnabled(false)
                .logoEnabled(false));
        root.addView(view);
        overlay = new View(c) {
            final Paint text = new Paint(Paint.ANTI_ALIAS_FLAG);
            @Override
            protected void onDraw(Canvas canvas) {
                if (map == null || frame == null || closed)
                    return;
                if (!ready) return;
                painter.draw(canvas, map.getProjection(), frame);
                text.setTextSize(10 * scale);
                String label = satellite ? "Imagery © Esri · © OpenStreetMap · OpenFreeMap"
                    : "© OpenStreetMap contributors · OpenFreeMap · MapLibre";
                if (text.measureText(label) > safe.width() - 16 * scale)
                    text.setTextSize(text.getTextSize() * (safe.width() - 16 * scale) / text.measureText(label));
                float x = safe.left + 6 * scale, y = safe.bottom - 5 * scale;
                text.setColor(0xbd101c2c);
                canvas.drawRoundRect(
                    x - 3, y - 12 * scale, x + text.measureText(label) + 3, y + 3 * scale, 4, 4, text);
                text.setColor(Color.WHITE);
                canvas.drawText(label, x, y, text);
            }
        };
        root.addView(overlay);
        window.setContentView(root);
        view.onCreate(null);
        window.show();
        view.onStart();
        view.onResume();
        started = true;
        line = new GeoJsonSource("trip", empty());
        style.withSource(line);
        for (boolean casing : new boolean[] {true, false}) {
            style.withLayer(new LineLayer(casing ? "trip-edge" : "trip-line", "trip")
                    .withProperties(lineColor(casing ? 0xff28205a : 0xff9877ff),
                        lineWidth((casing ? 9 : 5) * scale), lineCap("round"), lineJoin("round")));
        }
        view.postDelayed(() -> {
            if (!closed && !ready)
                failed.run();
        }, 20000);
        view.getMapAsync(m -> {
            if (closed)
                return;
            map = m;
            m.addOnCameraMoveListener(() -> overlay.postInvalidateOnAnimation());
            m.addOnCameraIdleListener(overlay::invalidate);
            if (target != null)
                m.setCameraPosition(target);
            m.setStyle(style, loaded -> {
                if (closed)
                    return;
                android.util.Log.d("WardriveCar", "Continuous map ready");
                grid = loaded.getSourceAs("observations");
                ready = true;
                if (target != null)
                    m.setCameraPosition(target);
                updateLayers();
                overlay.invalidate();
            });
        });
    }

    void update(Map<?, ?> next, CameraPosition camera, Rect visible) {
        frame = next;
        safe.set(visible);
        boolean move = !camera.equals(target);
        target = camera;
        if (!ready)
            return;
        updateLayers();
        if (move)
            map.easeCamera(CameraUpdateFactory.newCameraPosition(camera), 950, false);
        overlay.invalidate();
    }

    private static String empty() {
        return "{\"type\":\"FeatureCollection\",\"features\":[]}";
    }
    private static void point(StringBuilder b, double x, double y) {
        b.append('[').append(x).append(',').append(y).append(']');
    }

    static void addGrid(Style.Builder style, List<?> cells, String anchor) {
        GeoJsonSource source = new GeoJsonSource("observations", gridJson(cells));
        style.withSource(source).withLayerBelow(new FillLayer("coverage", "observations")
                .withProperties(fillColor(Expression.toColor(Expression.get("color"))),
                    fillOpacity(Expression.get("opacity"))), anchor);
    }

    private static String gridJson(List<?> rows) {
        StringBuilder b = new StringBuilder("{\"type\":\"FeatureCollection\",\"features\":[");
        boolean first = true;
        for (Object item : rows) {
            List<?> r = (List<?>) item;
            double s = (double) r.get(0), w = (double) r.get(1);
            double n = s + (double) r.get(2), e = w + (double) r.get(3);
            int color = ((Number) r.get(4)).intValue();
            if (!first)
                b.append(',');
            first = false;
            b.append("{\"type\":\"Feature\",\"properties\":{\"color\":\"#")
                .append(Integer.toHexString(color | 0xff000000).substring(2))
                .append("\",\"opacity\":")
                .append(Color.alpha(color) / 255f)
                .append("},\"geometry\":{\"type\":\"Polygon\",\"coordinates\":[[");
            point(b, w, s);
            point(b.append(','), e, s);
            point(b.append(','), e, n);
            point(b.append(','), w, n);
            point(b.append(','), w, s);
            b.append("]]}}");
        }
        return b.append("]}").toString();
    }

    private void updateLayers() {
        if (frame == null)
            return;
        List<?> next = (List<?>) frame.get("grid");
        if (grid != null && !Objects.equals(rows, next)) {
            rows = next;
            grid.setGeoJson(gridJson(rows));
        }
        next = (List<?>) frame.get("route");
        if (!Objects.equals(path, next)) {
            path = next;
            if (path.size() < 2) {
                line.setGeoJson(empty());
                return;
            }
            StringBuilder b = new StringBuilder("{\"type\":\"LineString\",\"coordinates\":[");
            for (int i = 0; i < path.size(); i++) {
                List<?> pair = (List<?>) path.get(i);
                if (i > 0)
                    b.append(',');
                point(b, (double) pair.get(1), (double) pair.get(0));
            }
            line.setGeoJson(b.append("]}").toString());
        }
    }

    void close() {
        closed = true;
        if (started) {
            view.onPause();
            view.onStop();
            view.onDestroy();
        }
        if (window != null && window.isShowing())
            window.dismiss();
        if (display != null)
            display.release();
    }
}
