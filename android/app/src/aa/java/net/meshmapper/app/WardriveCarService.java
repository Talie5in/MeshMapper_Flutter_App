package net.meshmapper.app;

import android.content.Intent;
import android.content.res.Configuration;
import android.graphics.*;
import android.os.Handler;
import android.os.Looper;
import android.view.Surface;
import androidx.car.app.*;
import androidx.car.app.hardware.CarHardwareManager;
import androidx.car.app.hardware.common.CarUnit;
import androidx.car.app.hardware.common.OnCarDataAvailableListener;
import androidx.car.app.hardware.info.CarInfo;
import androidx.car.app.hardware.info.Speed;
import androidx.car.app.model.*;
import androidx.car.app.navigation.NavigationManager;
import androidx.car.app.navigation.NavigationManagerCallback;
import androidx.car.app.navigation.model.Destination;
import androidx.car.app.navigation.model.MapController;
import androidx.car.app.navigation.model.MapWithContentTemplate;
import androidx.car.app.navigation.model.NavigationTemplate;
import androidx.car.app.navigation.model.RoutingInfo;
import androidx.car.app.navigation.model.Step;
import androidx.car.app.navigation.model.TravelEstimate;
import androidx.car.app.navigation.model.Trip;
import androidx.car.app.validation.HostValidator;
import androidx.core.graphics.drawable.IconCompat;
import androidx.lifecycle.DefaultLifecycleObserver;
import androidx.lifecycle.LifecycleOwner;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import org.maplibre.android.MapLibre;
import org.maplibre.android.camera.CameraPosition;
import org.maplibre.android.geometry.LatLng;
import org.maplibre.android.maps.Style;
import org.maplibre.android.snapshotter.MapSnapshot;
import org.maplibre.android.snapshotter.MapSnapshotter;
import org.maplibre.android.style.expressions.Expression;
import org.maplibre.android.style.layers.FillLayer;
import org.maplibre.android.style.layers.PropertyFactory;
import org.maplibre.android.style.sources.TileSet;
import org.maplibre.android.style.sources.VectorSource;

public final class WardriveCarService extends CarAppService {
    public interface Reply {
        void accept(Object value);
    }
    public interface Reader {
        void call(String method, Object args, Reply reply);
    }
    // Owned by the phone engine. No second Flutter engine or radio connection.
    public static Reader reader;

    @Override
    public HostValidator createHostValidator() {
        return new HostValidator.Builder(this)
            .addAllowedHosts(androidx.car.app.R.array.hosts_allowlist_sample)
            .build();
    }

    @Override
    public Session onCreateSession() {
        return new Session() {
            private DriveScreen screen;
            @Override
            public Screen onCreateScreen(Intent intent) {
                MapLibre.getInstance(getApplicationContext());
                screen = new DriveScreen(getCarContext());
                return screen;
            }
            @Override
            public void onCarConfigurationChanged(Configuration config) {
                if (screen != null)
                    screen.resetMap();
            }
        };
    }

    private static final class DriveScreen
        extends Screen implements SurfaceCallback, DefaultLifecycleObserver {
        private final Handler handler = new Handler(Looper.getMainLooper());
        // The host reports an unobscured rectangle inside the full drawing surface.
        // Use it to position the camera, never to crop the map.
        private final Rect area = new Rect();
        private final Rect visible = new Rect();
        private final SpeedBadge speedBadge = new SpeedBadge();
        private Surface surface;
        private float scale;
        private int zoom = 14, zoomBias;
        private CarMapDisplay live;
        private boolean fallback, guiding;
        private String lastWarning;
        private NavigationManager navigation;
        private CarInfo carInfo;
        private Boolean carMiles;
        private boolean started;
        private boolean fullMap, searchVisible, phonePrompt, plannerPending, carMoving;
        private long lastFrameMs;

        private boolean stopped() {
            return started && !carMoving && status == null && data != null &&
                Boolean.TRUE.equals(data.get("canPlan")) && !data.containsKey("guidance") &&
                android.os.SystemClock.elapsedRealtime() - lastFrameMs < 2500;
        }

        private void refreshSearch() {
            boolean before = phonePrompt;
            if (!stopped()) phonePrompt = false;
            boolean show = fullMap && stopped() && !phonePrompt;
            if (show != searchVisible || before != phonePrompt) {
                searchVisible = show;
                invalidate();
            }
        }

        private void openPlanner() {
            Reader source = reader;
            if (source == null || !fullMap || !stopped() || plannerPending || phonePrompt) return;
            plannerPending = true;
            source.call("planWardrive", null, result -> {
                plannerPending = false;
                if (source != reader || !fullMap || !stopped()) return;
                if (!Boolean.TRUE.equals(result)) {
                    CarToast.makeText(getCarContext(),"Planner unavailable",CarToast.LENGTH_SHORT).show();
                    return;
                }
                phonePrompt = true;
                refreshSearch();
            });
        }

        private final OnCarDataAvailableListener<Speed> speedUnits = value -> {
            if (!started) return;
            Float movement = value.getRawSpeedMetersPerSecond().getValue();
            if (movement == null) movement = value.getDisplaySpeedMetersPerSecond().getValue();
            carMoving = movement != null && movement != 0f;
            refreshSearch();
            Integer u = value.getSpeedDisplayUnit().getValue();
            if (u != null && (u == CarUnit.MILES_PER_HOUR || u == CarUnit.KILOMETERS_PER_HOUR))
                carMiles = u == CarUnit.MILES_PER_HOUR;
        };

        private void listenForUnits() {
            carMiles = null;
            try {
                carInfo = getCarContext().getCarService(CarHardwareManager.class).getCarInfo();
                carInfo.addSpeedListener(handler::post, speedUnits);
            } catch (RuntimeException unavailable) {
                carInfo = null;
            }
        }

        private boolean dashboard() {
            return getCarContext().getResources().getBoolean(R.bool.mesh_dashboard);
        }
        private int generation;
        private int loggedGeneration;
        private int request;
        private Map<?, ?> data;
        private MapSnapshotter renderer;
        private List<?> nativeCoverage;
        private boolean busy;
        private String status = "Connect your radio on the phone only when parked.";

        DriveScreen(CarContext context) {
            super(context);
            getLifecycle().addObserver(this);
        }

        @Override
        public void onStart(LifecycleOwner owner) {
            started = true;
            carMoving = false;
            listenForUnits();
            if (dashboard()) {
                navigation = getCarContext().getCarService(NavigationManager.class);
                navigation.setNavigationManagerCallback(new NavigationManagerCallback() {
                    @Override
                    public void onStopNavigation() {
                        guiding = false;
                        if (reader != null)
                            reader.call("endGuidance", null, ignored -> {});
                    }
                });
            }
            getCarContext().getCarService(AppManager.class).setSurfaceCallback(this);
            poll();
        }

        @Override
        public void onStop(LifecycleOwner owner) {
            if (navigation != null) {
                if (guiding)
                    navigation.navigationEnded();
                guiding = false;
                navigation.clearNavigationManagerCallback();
            }
            if (carInfo != null) {
                try {
                    carInfo.removeSpeedListener(speedUnits);
                } catch (RuntimeException unavailable) {
                }
                carInfo = null;
            }
            started = false;
            phonePrompt = searchVisible = fullMap = plannerPending = false;
            request++;
            handler.removeCallbacksAndMessages(null);
            getCarContext().getCarService(AppManager.class).setSurfaceCallback(null);
            data = null;
            release();
        }

        private void poll() {
            if (!started)
                return;
            int id = ++request;
            Reader source = reader;
            handler.postDelayed(() -> {
                if (request == id) {
                    request++;
                    update(null);
                    poll();
                }
            }, 5000);
            Reply reply = value -> {
                if (id != request || !started)
                    return;
                request++;
                update(source == reader && value instanceof Map ? (Map<?, ?>) value : null);
                handler.postDelayed(this::poll, 1000);
            };
            if (source == null)
                reply.accept(null);
            else
                source.call("snapshot",
                    java.util.Arrays.asList(zoom, area.isEmpty() ? 800 : area.width(),
                        area.isEmpty() ? 400 : area.height()),
                    reply);
        }

        private void update(Map<?, ?> next) {
            String message = next == null     ? "Connect your radio on the phone only when parked."
                : next.containsKey("waiting") ? "Waiting for GPS"
                                              : null;
            if (!java.util.Objects.equals(status, message)) {
                status = message;
                invalidate();
            }
            boolean guide = message == null && next.containsKey("guidance");
            if (navigation != null && guide != guiding) {
                if (guide)
                    navigation.navigationStarted();
                else
                    navigation.navigationEnded();
                guiding = guide;
            }
            if (guiding) publishTrip((Map<?,?>)next.get("guidance"));
            if (message != null) {
                refreshSearch();
                if (data != null) {
                    data = null;
                    resetMap();
                }
                return;
            }
            boolean newDrive = data == null || !next.get("session").equals(data.get("session"));
            if (newDrive || !next.get("mode").equals(data.get("mode")))
                invalidate();
            if (data != null && !java.util.Objects.equals(next.get("guidance"), data.get("guidance")))
                invalidate();
            double speed = ((Number) next.get("speed")).doubleValue();
            zoom = Math.max(7, Math.min(17, automaticZoom(speed) + zoomBias));
            Map<Object, Object> display = new LinkedHashMap<>(next);
            boolean miles = SpeedUnits.miles(
                (String) next.get("speedUnit"), carMiles, java.util.Locale.getDefault());
            display.put("miles", miles);
            display.put(
                "reading", next.containsKey("kmh") ? SpeedUnits.fromKmh(speed * 3.6, miles) : -1);
            display.put("limit",
                next.containsKey("limitKmh") ? SpeedUnits.fromKmh((double) next.get("limitKmh"), miles)
                                             : 0);
            next = display;
            boolean changed = !next.equals(data);
            if (phonePrompt && (!Boolean.TRUE.equals(next.get("plannerOpen")) ||
                    !java.util.Objects.equals(next.get("route"),data.get("route")))) {
                phonePrompt = false;
                invalidate();
            }
            data = next;
            lastFrameMs = android.os.SystemClock.elapsedRealtime();
            refreshSearch();
            if (newDrive)
                refreshCamera();
            else if (changed || (live == null && renderer == null))
                render();
        }

        // The projection host can retain old resource IDs across APK updates.
        // Render the vector in this process so the host gets the current glyph.
        private CarIcon actionIcon(int resource) {
            android.graphics.drawable.Drawable glyph = getCarContext().getDrawable(resource);
            Bitmap bitmap = Bitmap.createBitmap(128, 128, Bitmap.Config.ARGB_8888);
            glyph.setBounds(0, 0, bitmap.getWidth(), bitmap.getHeight());
            glyph.draw(new Canvas(bitmap));
            return new CarIcon.Builder(IconCompat.createWithBitmap(bitmap)).build();
        }

        private int autoLevel = 14;
        private int automaticZoom(double speed) {
            if (speed > 23)
                autoLevel = 12;
            else if (speed < 7)
                autoLevel = 14;
            else if (speed > 10 && speed < 20 || autoLevel == 14 && speed > 10
                || autoLevel == 12 && speed < 20)
                autoLevel = 13;
            return autoLevel;
        }

        private Action zoomButton(int drawable, int delta) {
            return new Action.Builder()
                .setIcon(actionIcon(drawable))
                .setOnClickListener(() -> {
                    zoom = Math.max(7, Math.min(17, zoom + delta));
                    zoomBias = zoom - autoLevel;
                    refreshCamera();
                })
                .build();
        }

        private boolean pending;

        private Action command(int drawable, String operation, String mode) {
            Reader source = reader;
            Object session = data.get("session");
            return new Action.Builder()
                .setIcon(actionIcon(drawable))
                .setOnClickListener(() -> {
                    if (!started || pending || source == null || source != reader || data == null)
                        return;
                    pending = true;
                    Map<String, Object> args = new LinkedHashMap<>();
                    args.put("operation", operation);
                    args.put("mode", mode);
                    args.put("session", session);
                    args.put("issued", System.currentTimeMillis());
                    source.call("control", args, result -> {
                        pending = false;
                        if (!started)
                            return;
                        String text = result instanceof String ? (String) result : "Phone unavailable";
                        CarToast.makeText(getCarContext(), text, CarToast.LENGTH_SHORT).show();
                    });
                })
                .build();
        }

        private Action modeButton(String mode, int drawable) {
            boolean active = mode.equals(data.get("mode"));
            return command(active ? R.drawable.car_stop : drawable, active ? "stop" : "start", mode);
        }

        private TravelEstimate estimate(double metres, long seconds) {
            DateTimeWithZone eta = DateTimeWithZone.create(
                System.currentTimeMillis() + seconds * 1000, java.util.TimeZone.getDefault());
            return new TravelEstimate.Builder(distance(metres), eta)
                .setRemainingTimeSeconds(seconds)
                .build();
        }

        private void publishTrip(Map<?, ?> guidance) {
            Trip.Builder trip = new Trip.Builder();
            if (guidance.containsKey("off")) {
                trip.setLoading(true);
            } else {
                trip.addDestination(new Destination.Builder().setName("Destination").build(),
                    estimate((double) guidance.get("remaining"),
                        ((Number) guidance.get("seconds")).longValue()));
                trip.addStep(new Step.Builder((String) guidance.get("cue")).build(),
                    estimate((double) guidance.get("distance"),
                        ((Number) guidance.get("stepSeconds")).longValue()));
            }
            navigation.updateTrip(trip.build());
        }

        private Distance distance(double m) {
            return m < 1000 ? Distance.create(Math.round(m), Distance.UNIT_METERS)
                            : Distance.create(Math.round(m / 100) / 10.0, Distance.UNIT_KILOMETERS);
        }

        @Override
        public Template onGetTemplate() {
            if (status != null || data == null)
                return new MessageTemplate.Builder(status != null ? status : "Waiting for phone")
                    .setHeaderAction(Action.APP_ICON)
                    .build();
            if (phonePrompt && stopped()) {
                return new MessageTemplate.Builder("Plan a wardrive using your phone screen")
                    .setHeaderAction(Action.APP_ICON)
                    .addAction(new Action.Builder().setTitle("Back to map").setOnClickListener(() -> {
                        phonePrompt = false;
                        invalidate();
                    }).build()).build();
            }
            ActionStrip buttons = new ActionStrip.Builder()
                                      .addAction(zoomButton(R.drawable.car_zoom_in, 1))
                                      .addAction(zoomButton(R.drawable.car_zoom_out, -1))
                                      .build();
            ActionStrip.Builder actionsBuilder =
                new ActionStrip.Builder()
                    .addAction(command(R.drawable.car_ping, "ping", ""))
                    .addAction(modeButton("hybrid", R.drawable.car_hybrid))
                    .addAction(modeButton("passive", R.drawable.car_discovery));
            if (searchVisible && stopped() && fullMap) {
                actionsBuilder.addAction(new Action.Builder()
                    .setIcon(actionIcon(R.drawable.car_search))
                    .setOnClickListener(ParkedOnlyOnClickListener.create(this::openPlanner)).build());
            }
            if (guiding)
                actionsBuilder.addAction(new Action.Builder()
                        .setTitle("End route")
                        .setOnClickListener(() -> {
                            if (reader != null)
                                reader.call("endGuidance", null, ignored -> {});
                        })
                        .build());
            ActionStrip actions = actionsBuilder.build();
            // Local DHU experiment only. POI builds require a content panel.
            if (dashboard()) {
                NavigationTemplate.Builder template =
                    new NavigationTemplate.Builder().setActionStrip(actions).setMapActionStrip(buttons);
                Map<?,?> guide = (Map<?,?>)data.get("guidance");
                if (guide != null) {
                    String cue = (String) guide.get("cue");
                    if (guide.containsKey("off")) {
                        template.setNavigationInfo(new RoutingInfo.Builder().setLoading(true).build());
                        if (!cue.equals(lastWarning))
                            CarToast.makeText(getCarContext(), cue, CarToast.LENGTH_LONG).show();
                        lastWarning = cue;
                    } else {
                        long seconds = ((Number) guide.get("seconds")).longValue();
                        lastWarning = null;
                        template.setDestinationTravelEstimate(
                            estimate((double) guide.get("remaining"), seconds));
                        template.setNavigationInfo(new RoutingInfo.Builder()
                                .setCurrentStep(new Step.Builder(cue).build(),
                                    distance((double) guide.get("distance")))
                                .build());
                    }
                }
                return template.build();
            }
            String mode = (String) data.get("mode");
            Pane statusPane = new Pane.Builder()
                    .addRow(new Row.Builder().setTitle(data.containsKey("guidance")
                            ? (String)((Map<?,?>)data.get("guidance")).get("cue") : "Wardrive · " +
                            ("passive".equals(mode) ? "Discovery" : mode)).build()).build();
            return new MapWithContentTemplate.Builder()
                .setActionStrip(actions)
                .setContentTemplate(new PaneTemplate.Builder(statusPane).build())
                .setMapController(new MapController.Builder().setMapActionStrip(buttons).build())
                .build();
        }

        @Override
        public void onSurfaceAvailable(SurfaceContainer container) {
            release();
            if (!started) {
                if (container.getSurface() != null)
                    container.getSurface().release();
                return;
            }
            fallback = false;
            surface = container.getSurface();
            scale = Math.max(1f, container.getDpi() / 160f);
            area.set(0, 0, container.getWidth(), container.getHeight());
            visible.set(area);
            resetMap();
        }

        @Override
        public void onVisibleAreaChanged(Rect rect) {
            Rect safe = new Rect(rect);
            if (!safe.intersect(area)) return;
            // Dashboard media occupies a large side panel. Ignore small
            // transient zoom and action-strip insets in the full map.
            fullMap = safe.width() >= area.width() * .75f && panelCentred(safe);
            refreshSearch();
            if (!safe.equals(visible)) {
                float previous = panelOffset();
                visible.set(safe);
                speedBadge.observe(area.width(), safe.left - area.left, area.right - safe.right);
                if (previous != panelOffset() || live != null)
                    refreshCamera();
            }
        }

        @Override
        public void onSurfaceDestroyed(SurfaceContainer container) {
            release();
        }

        private void release() {
            fullMap = false;
            if (started) refreshSearch();
            closeLive();
            if (surface != null)
                surface.release();
            surface = null;
            resetMap();
        }

        private boolean panelCentred(Rect rect) {
            return Math.abs(rect.exactCenterX()-area.exactCenterX()) <= area.width() * .10f;
        }

        private float panelOffset() {
            // Screen coordinates increase to the right. Positive means the map tile
            // is to the right of the surface centre (media on the left).
            float dx = visible.exactCenterX() - area.exactCenterX();
            return Math.abs(dx) > area.width() * 0.10f ? dx : 0;
        }

        // Camera changes can reuse the loaded style and tile cache.
        private void refreshCamera() {
            if (busy) {
                generation++;
                renderer.cancel();
                busy = false;
            }
            render();
        }

        private void closeLive() {
            if (live != null) {
                live.close();
                live = null;
            }
        }

        private void resetMap() {
            closeLive();
            generation++;
            loggedGeneration = 0;
            if (renderer != null)
                renderer.cancel();
            renderer = null;
            busy = false;
            // A CPU canvas takes ownership of the surface producer. Leave the
            // surface untouched until the virtual display has connected.
            if (surface != null && data != null)
                render();
        }

        private Style.Builder style(List<?> coverage) {
            String style = getCarContext().isDarkMode() ? "dark" : "bright";
            Style.Builder builder =
                new Style.Builder().fromUri("https://tiles.openfreemap.org/styles/" + style);
            if (coverage != null) {
                TileSet tiles = new TileSet("2.2.0", (String) coverage.get(0));
                tiles.setMinZoom(2);
                tiles.setMaxZoom(14);
                builder.withSource(new VectorSource("mesh-grid", tiles))
                    .withLayer(new FillLayer("mesh-cells", "mesh-grid")
                            .withSourceLayer("coverage")
                            .withProperties(
                                PropertyFactory.fillColor(Expression.raw((String) coverage.get(1))),
                                PropertyFactory.fillOpacity(((Number) coverage.get(2)).floatValue())));
            }
            return builder;
        }

        private boolean continuous(Map<?, ?> frame) {
            if (fallback)
                return false;
            List<?> coverage = (List<?>) frame.get("nativeCoverage");
            if (!java.util.Objects.equals(coverage, nativeCoverage)) {
                closeLive();
                nativeCoverage = coverage;
            }
            if (live == null) {
                CarMapDisplay created = new CarMapDisplay();
                live = created;
                try {
                    created.open(getCarContext(), surface, area, scale, style(coverage),
                        coverage != null,
                        (canvas, projection, current)
                            -> drawMarkers(canvas, projection::toScreenLocation, current, true),
                        () -> {
                            if (live != created)
                                return;
                            closeLive();
                            fallback = true;
                            render();
                        });
                } catch (RuntimeException e) {
                    android.util.Log.w("WardriveCar", "Continuous map unavailable", e);
                    closeLive();
                    fallback = true;
                    return false;
                }
            }
            boolean follow = Boolean.TRUE.equals(frame.get("follow"));
            double inset = panelOffset() * 2;
            double top = follow ? area.height() * .32 : 0;
            CameraPosition position =
                new CameraPosition.Builder()
                    .target(new LatLng((double) frame.get("lat"), (double) frame.get("lon")))
                    .bearing((double) frame.get("bearing"))
                    .zoom(zoom)
                    .tilt(follow ? 36 : 0)
                    .padding(Math.max(0, inset), top, Math.max(0, -inset), 0)
                    .build();
            live.update(frame, position, visible);
            return true;
        }

        private void render() {
            if (surface == null || data == null || area.isEmpty() || busy)
                return;
            Map<?, ?> frame = data;
            if (continuous(frame))
                return;
            // Android Auto overlays the media tile on the full map surface.
            // Ignore small insets from transient zoom buttons, and follow large
            // side panels on either side without changing the map scale.
            double bearing = (double) frame.get("bearing");
            double latitude = (double) frame.get("lat");
            double longitude = (double) frame.get("lon");
            // Snapshot cameras move the world centre opposite to the marker.
            float dx = -panelOffset();
            if (dx != 0) {
                double worldPixels = 512.0 * (1 << zoom);
                // Convert the dashboard's horizontal offset to world pixels
                // along the rotated camera's right vector (east, south).
                double angle = Math.toRadians(bearing);
                longitude += dx * Math.cos(angle) * 360.0 / worldPixels;
                double mercator = Math.log(Math.tan(Math.PI / 4 + Math.toRadians(latitude) / 2));
                mercator -= dx * Math.sin(angle) * 2 * Math.PI / worldPixels;
                latitude = Math.toDegrees(Math.atan(Math.sinh(mercator)));
                longitude = (longitude + 540.0) % 360.0 - 180.0;
            }
            CameraPosition camera = new CameraPosition.Builder()
                                        .target(new LatLng(latitude, longitude))
                                        .bearing(bearing)
                                        .zoom(zoom)
                                        .build();
            List<?> coverage = (List<?>) frame.get("nativeCoverage");
            if (!java.util.Objects.equals(nativeCoverage, coverage)) {
                if (renderer != null)
                    renderer.cancel();
                renderer = null;
                nativeCoverage = coverage;
            }
            if (renderer == null) {
                Style.Builder builder = style(coverage);
                renderer = new MapSnapshotter(getCarContext(),
                    new MapSnapshotter.Options(area.width(), area.height())
                        .withStyleBuilder(builder)
                        .withCameraPosition(camera)
                        .withAttribution(true));
            } else
                renderer.setCameraPosition(camera);
            busy = true;
            int token = ++generation;
            handler.postDelayed(() -> failed(token), 12000);
            renderer.start(snapshot -> {
                if (token != generation)
                    return;
                generation++;
                busy = false;
                paint(snapshot, frame);
                if (frame != data)
                    handler.post(this::render);
            }, error -> failed(token));
        }

        private void failed(int token) {
            if (generation != token)
                return;
            generation++;
            renderer.cancel();
            renderer = null;
            busy = false;
            paint(null, null);
        }

        private void paint(MapSnapshot map, Map<?, ?> frame) {
            if (surface == null || !surface.isValid())
                return;
            try {
                Canvas canvas = surface.lockCanvas(null);
                try {
                    canvas.drawColor(0xff172332);
                    if (map != null) {
                        if (loggedGeneration == 0) {
                            loggedGeneration = generation;
                            android.util.Log.d("WardriveCar",
                                "Surface " + area + " visible " + visible + " canvas "
                                    + canvas.getWidth() + "x" + canvas.getHeight() + " map "
                                    + map.getBitmap().getWidth() + "x" + map.getBitmap().getHeight());
                        }
                        canvas.drawBitmap(map.getBitmap(), null, area, null);
                        canvas.clipRect(area);
                        canvas.translate(area.left, area.top);
                        drawMarkers(canvas, loc -> {
                            PointF p = map.pixelForLatLng(loc);
                            p.x *= (float) area.width() / map.getBitmap().getWidth();
                            p.y *= (float) area.height() / map.getBitmap().getHeight();
                            return p;
                        }, frame, false);
                    } else if (data != null) {
                        Paint text = new Paint(Paint.ANTI_ALIAS_FLAG);
                        text.setColor(Color.WHITE);
                        text.setTextAlign(Paint.Align.CENTER);
                        text.setTextSize(16 * scale);
                        canvas.drawText("Map pending", visible.centerX(), visible.centerY(), text);
                    }
                } finally {
                    surface.unlockCanvasAndPost(canvas);
                }
            } catch (
                Surface.OutOfResourcesException | IllegalArgumentException | IllegalStateException e) {
                // Host may revoke the surface while a snapshot is completing.
                android.util.Log.w("WardriveCar", "Surface unavailable", e);
            }
        }

        interface Projector {
            PointF pixelForLatLng(LatLng location);
        }
        private PointF project(Projector map, List<?> row) {
            PointF p = map.pixelForLatLng(new LatLng((double) row.get(0), (double) row.get(1)));
            return p.x >= 0 && p.y >= 0 && p.x < area.width() && p.y < area.height() ? p : null;
        }

        private static final class Group {
            final PointF point;
            final String name;
            int count = 1;
            Group(PointF point, String name) {
                this.point = point;
                this.name = name;
            }
        }

        private void drawSpeed(Canvas canvas, Map<?, ?> frame) {
            int reading = (int) frame.get("reading");
            int limit = (int) frame.get("limit");
            boolean over = limit > 0 && reading > limit;
            Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
            p.setTextAlign(Paint.Align.CENTER);
            p.setTypeface(Typeface.DEFAULT_BOLD);
            canvas.save();
            float unit = Math.min(scale, Math.min(visible.height() / 145f, visible.width() / 140f));
            float x = speedBadge.centerX((String) frame.get("speedSide"), visible.left, visible.right, unit);
            canvas.translate(x, visible.bottom - 59 * unit);
            canvas.scale(unit, unit);
            p.setColor(0xcc101926);
            canvas.drawCircle(0, 0, 34, p);
            p.setColor(Color.WHITE);
            canvas.drawCircle(0, 0, 32, p);
            p.setColor(over ? 0xffc01729 : 0xff142338);
            canvas.drawCircle(0, 0, 30, p);
            p.setColor(Color.WHITE);
            p.setTextSize(reading >= 100 ? 24 : 29);
            canvas.drawText(reading < 0 ? "–" : Integer.toString(reading), 0, 5, p);
            p.setTextSize(11);
            canvas.drawText(Boolean.TRUE.equals(frame.get("miles")) ? "mph" : "km/h", 0, 19, p);
            if (limit > 0) {
                p.setColor(0xffc01729);
                canvas.drawCircle(0, -61, 24, p);
                p.setColor(Color.WHITE);
                canvas.drawCircle(0, -61, 20, p);
                p.setColor(Color.BLACK);
                p.setTextSize(limit >= 100 ? 18 : 21);
                canvas.drawText(Integer.toString(limit), 0, -54, p);
            }
            canvas.restore();
        }

        private void drawMarkers(Canvas canvas, Projector map, Map<?, ?> frame, boolean continuous) {
            Paint ink = new Paint(Paint.ANTI_ALIAS_FLAG);
            ink.setTextSize(14 * scale);
            ink.setTextAlign(Paint.Align.CENTER);
            if (!continuous) {
                // Project every corner so coverage stays attached to roads on turns.
                Path cell = new Path();
                for (Object entry : (List<?>) frame.get("grid")) {
                    List<?> row = (List<?>) entry;
                    double south = (double) row.get(0), west = (double) row.get(1);
                    double north = south + (double) row.get(2), east = west + (double) row.get(3);
                    PointF sw = map.pixelForLatLng(new LatLng(south, west));
                    PointF se = map.pixelForLatLng(new LatLng(south, east));
                    PointF ne = map.pixelForLatLng(new LatLng(north, east));
                    PointF nw = map.pixelForLatLng(new LatLng(north, west));
                    cell.rewind();
                    cell.moveTo(sw.x, sw.y);
                    cell.lineTo(se.x, se.y);
                    cell.lineTo(ne.x, ne.y);
                    cell.lineTo(nw.x, nw.y);
                    cell.close();
                    ink.setColor(((Number) row.get(4)).intValue());
                    canvas.drawPath(cell, ink);
                }
                Path route = new Path();
                boolean first = true;
                for (Object item : (List<?>) frame.get("route")) {
                    List<?> pair = (List<?>) item;
                    PointF point =
                        map.pixelForLatLng(new LatLng((double) pair.get(0), (double) pair.get(1)));
                    float x = point.x, y = point.y;
                    if (first) {
                        route.moveTo(x, y);
                        first = false;
                    } else
                        route.lineTo(x, y);
                }
                ink.setStyle(Paint.Style.STROKE);
                ink.setStrokeWidth(5 * scale);
                ink.setColor(0xff864ce2);
                canvas.drawPath(route, ink);
                ink.setStyle(Paint.Style.FILL);
            }
            for (Object item : (List<?>) frame.get("samples")) {
                List<?> row = (List<?>) item;
                PointF p = project(map, row);
                if (p == null)
                    continue;
                // Flutter sends the phone palette as unsigned ARGB (often a Long).
                ink.setColor(((Number) row.get(2)).intValue());
                canvas.drawCircle(p.x, p.y, 4 * scale, ink);
            }
            Map<Long, Group> cells = new LinkedHashMap<>();
            float size = (zoom < 11 ? 72 : 36) * scale;
            for (Object item : (List<?>) frame.get("repeaters")) {
                List<?> row = (List<?>) item;
                PointF p = project(map, row);
                if (p == null)
                    continue;
                long key = ((long) (p.x / size) << 32) | (long) (p.y / size);
                Group group = cells.get(key);
                if (group == null)
                    cells.put(key, new Group(p, (String) row.get(2)));
                else
                    group.count++;
            }
            for (Group group : cells.values()) {
                float x = group.point.x, y = group.point.y;
                float radius = (group.count > 1 ? 15 : 8) * scale;
                ink.setColor(0xff182232);
                canvas.drawCircle(x, y, radius + 2 * scale, ink);
                ink.setColor(0xffffbd43);
                canvas.drawCircle(x, y, radius, ink);
                if (group.count > 1) {
                    ink.setColor(Color.BLACK);
                    canvas.drawText(group.count > 99 ? "99+" : "" + group.count, x, y + 5 * scale, ink);
                } else if (zoom >= 13) {
                    String label = android.text.TextUtils
                                       .ellipsize(group.name, new android.text.TextPaint(ink),
                                           128 * scale, android.text.TextUtils.TruncateAt.END)
                                       .toString();
                    ink.setColor(0xff182232);
                    float half = ink.measureText(label) / 2 + 5 * scale;
                    canvas.drawRoundRect(x - half, y - 34 * scale, x + half, y - 12 * scale, 4, 4, ink);
                    ink.setColor(Color.WHITE);
                    canvas.drawText(label, x, y - 18 * scale, ink);
                }
            }
            drawSpeed(canvas, frame);
            // Project the GPS fix with the same transform as the route and samples.
            PointF fix = project(map, java.util.Arrays.asList(frame.get("lat"), frame.get("lon")));
            if (continuous) {
                // The camera interpolates between fixes. Anchor the car to its
                // padded centre instead of jumping ahead to the newest fix.
                fix = new PointF(area.exactCenterX() + panelOffset(),
                    area.height() * (Boolean.TRUE.equals(frame.get("follow")) ? .66f : .50f));
            }
            if (fix == null)
                return;
            float x = fix.x, y = fix.y;
            Number arrow = (Number) frame.get("arrow");
            canvas.save();
            canvas.translate(x, y);
            canvas.rotate(arrow == null ? 0f : arrow.floatValue());
            canvas.scale(scale, scale);
            Path pointer = new Path();
            pointer.moveTo(0, -19);
            pointer.lineTo(13, 13);
            pointer.lineTo(0, 8);
            pointer.lineTo(-13, 13);
            pointer.close();
            ink.setStyle(Paint.Style.FILL_AND_STROKE);
            ink.setStrokeJoin(Paint.Join.ROUND);
            ink.setStrokeWidth(8);
            ink.setColor(0x99072549);
            canvas.drawPath(pointer, ink);
            ink.setStrokeWidth(5);
            ink.setColor(Color.WHITE);
            canvas.drawPath(pointer, ink);
            ink.setStyle(Paint.Style.FILL);
            ink.setColor(0xff1672f9);
            canvas.drawPath(pointer, ink);
            canvas.restore();
        }
    }
}
