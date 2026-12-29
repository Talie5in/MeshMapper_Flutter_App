# MeshMapper AA

This experimental Android Auto POI app requires Car App API 7 or later.
The standalone APK uses net.meshmapper.aa and can coexist with net.meshmapper.app.
It has its own data, permissions and sign-in. Choose MeshMapper AA for login
callbacks if Android offers both apps. Disconnect the original app from the
radio before connecting AA. Backend access depends on server approval for each installation.

## Parked test

1. Enable USB debugging on the phone and authorize the computer. In Android
   Auto developer settings start the head unit server. See Google's
   [Desktop Head Unit instructions](https://developer.android.com/training/cars/testing/dhu).
2. On this workstation run `./tool/meshmapper-dhu.sh --install` from the project
   root. Omit the flag to launch the DHU without installing. Use one phone.
3. Open MeshMapper AA on the phone, grant permissions and connect the radio.
   Open MeshMapper AA on the DHU. Check day/night, zoom and GPS loss.
4. The phone retains its map, zoom, session and controls. The head unit polls
   once per second while visible. Its action strip uses the phone's admission
   and cooldown checks. From left to right, the antenna sends a ping, opposing
   arrows start Hybrid and radar starts Discovery. A running mode uses a stop
   square in its usual position. All three actions can transmit.
   Discovery is the upstream name for the old passive mode. Test a stop from
   both screens, a new drive, screen lock and a head unit reconnect.
5. Amber markers group nearby repeaters. Names appear at zoom 13. The dots use
   the phone palette. Direct TX echoes are green, TX without echoes red,
   RX and multi-hop-only echoes purple, Discovery light blue and Trace
   darker cyan. Unanswered Discovery and Trace are grey.
   A blue arrow shows travel direction. It points up until GPS establishes a course. Online map tiles come from
   OpenFreeMap. The car view requires the phone engine and a GPS lock.

## Phone menu

Settings → Android Auto appears only during projection. It follows the AndroidX
CarConnection signal even when the car shows another app. The phone planner
requires a radio connection and a fresh stationary GPS speed. Vehicle motion,
a stale fix or disconnection closes the planner. While guiding, the same
menu offers End guidance.

## Parked planner shortcut

With the full map open, tap the magnifying glass to open Plan a wardrive on
the phone. The host must allow parked-only actions. The shortcut hides during
guidance, in the dashboard tile, when car speed indicates motion or when the
phone lacks a fresh stationary speed fix. GPS drift below 0.1 m/s is accepted
only within the reported speed uncertainty. If Android keeps the phone task
in the background, open MeshMapper AA while parked to see the planner.
Back to map dismisses the car prompt without discarding the phone draft.

## Routes

In Settings → Android Auto → Plan a wardrive, enter addresses or coordinates while parked.
Leave From blank for GPS. Preview sends places to Android geocoding and
endpoints to the public OSRM demo, even when recording offline. Direct
directions opens Google Maps without using OSRM. Do not use sensitive locations
with public demo services. The preview is the purple line on the car map.

The planner compares alternatives returned by OSRM with its first route.
Each alternative must stay within 10% and 5 km extra distance, 10 minutes
extra time and a sampled 1.5 km corridor. It scores unique 300 m cells with
no recorded observations on the current regional coverage layer. This is an
estimate and may be inaccurate near zone boundaries. Missing or coarse tiles,
ties, more than 24 tiles, routes over 100 km and offline recording fall back
to the direct route. The public server may return only one route.

Coverage also checks the first kilometre of trips from 850 m to 100 km,
even if OSRM provides no alternative. It looks for nearby clusters of
300 m cells without observations and tries one road route via a candidate
cell, preserving an initial stretch and a rejoin point. A blank cell can be
inaccessible. The planner keeps the current route if the estimated number
of unchecked cells before rejoining does not improve.

After preview, **Adapt coverage while driving** opts into sending route
coordinates, candidate points and the destination to OSRM during guidance.
It scans up to 500 m either side every 250 m of progress or speed band change.
Lookahead is 1 km through 50 km/h, 2 km through 80 km/h and 3 km above that.
The final 100 m is reserved for rejoining. Local tile caching lasts five
minutes. Adaptive requests are limited to one per minute, with extra time
and distance charged against the original trip limits. Offline recording,
GPS loss and approaching turns suppress live changes. Off-route recovery
returns to ordinary direct guidance.

Fastest uses OSRM’s first route. Coverage ranks alternatives as described above.
Explore tries three nearby loops with a 5–30 km distance budget. It sends
intermediate points to OSRM, rejects loops outside the budget and estimates
unobserved cells when regional data is available. It cannot guarantee that
a street is accessible, unmapped or safe to drive.

Preview draws the trip. Start head unit guidance enables visual directions,
remaining distance and estimated arrival in the experimental dashboard build.
Optional off-route recalculation sends a new position and destination to OSRM
after ten seconds away from the route, at most once per minute. Recalculation
uses direct routing and is disabled for Explore and offline recording.
Use End route in the car or End guidance on the phone. Guidance runs only
while this car screen is active and the phone has a radio connection and GPS.
No traffic, spoken instructions or background navigation. The public OSRM
demo is for testing. See its [usage policy](https://routing.openstreetmap.de/about.html).
The separate Google Maps handoff can recalculate the route and ignore stops.

Google requires [driving relevance for POI apps](https://developer.android.com/docs/quality-guidelines/car-app-quality).
Eligibility and the action layout on hardware are unverified.
[Physical vehicle testing](https://developer.android.com/training/cars/testing)
requires trusted distribution for Car App Library apps.

## Build

All three Flutter defines default to false. Use a full rebuild after changing them.

| Define | Effect when true |
| --- | --- |
| `AA_CLIENT` | Includes the Android Auto service, permissions, libraries, map controls and route planner. |
| `AA_STANDALONE` | Uses `net.meshmapper.aa` and the MeshMapper AA label. Requires `AA_CLIENT=true`. |
| `PERSONAL_CLIENT` | Enables upstream personal client access and the Android coverage workaround independently of projection. |

### Upstream and local configurations

| Configuration | Flutter defines set to true | Android package | Access flow |
| --- | --- | --- | --- |
| Standard phone | None | `net.meshmapper.app` | Standard |
| Integrated Android Auto | `AA_CLIENT` | `net.meshmapper.app` | Standard |
| Side-by-side Android Auto | `AA_CLIENT`, `AA_STANDALONE` | `net.meshmapper.aa` | Standard |
| Personal side-by-side | `AA_CLIENT`, `AA_STANDALONE`, `PERSONAL_CLIENT` | `net.meshmapper.aa` | Personal request available |

For an upstream Android Auto build, use only
`flutter build apk --debug --dart-define=AA_CLIENT=true`. The label stays
MeshMapper. The existing signing configuration, portal callback
(`meshmapper-auth://callback`) and grant coordinator remain in use.
A local debug build has its own signing certificate even with the original
package ID. Use a standalone build to keep the store app installed.

Use Flutter 3.47.5, JDK 21, Android SDK 36 and NDK 28.2.13676358.
Prepare the checkout before building.

```sh
flutter pub get
dart run build_runner build --delete-conflicting-outputs
```

With the Android SDK and Flutter on the build machine, run
`tool/test/android_auto_builds.sh` to check the first three configurations.
It runs the release guard, auth and car map tests and inspects the debug APKs.
By default it leaves the standalone POI APK in the build directory without installing it.
Pass `phone`, `integrated` or `standalone` to check one configuration.
For personal testing, build again with the explicit flags below.

```sh
flutter build apk --debug --dart-define=PERSONAL_CLIENT=true --dart-define=AA_CLIENT=true --dart-define=AA_STANDALONE=true
```

## Map layout

A persistent MapLibre texture renders into a private virtual display on the
host surface. Watch logcat for `WardriveCar: Continuous map ready`. If the
display cannot start or the style times out, the snapshot renderer remains
available. Rotate with Heading uses a tilted forward view. Always North keeps
the map flat. Speed controls zoom and the zoom buttons adjust its offset.
Slow, urban and highway zoom levels are 15, 14.5 and 13.5. Approaching a
manoeuvre brings the camera closer for roughly 12 seconds of travel
(120–350 m). The manual offset persists across those changes.

Settings → Android Auto → Map style defaults to Automatic, switching between
driving day and night styles with the host. Both use OpenFreeMap roads above
coverage and omit buildings. Choose a fixed driving style, Satellite (Esri
World Imagery with roads), or Match phone to follow the phone’s style button.
Match phone uses Driving – Day for Light and Driving – Night for Dark.
Liberty keeps its original basemap. Satellite keeps the road overlay and
requires online access.
The POI layout retains a one-row panel. The debug dashboard uses NavigationTemplate.
These experiments do not establish eligibility for distribution.

## Desktop Head Unit dashboard experiment

For the local split-screen test build use
`ORG_GRADLE_PROJECT_meshDashboard=true flutter build apk --debug --dart-define=PERSONAL_CLIENT=true --dart-define=AA_CLIENT=true --dart-define=AA_STANDALONE=true`.
Only debug builds honour this switch. Omit it to return to the POI category.
Install in place with the same signing key. Open MeshMapper AA in Android Auto
and tap the dashboard icon. The host controls which media and notification cards
appear. Open Waze again to make it the most recently used navigation app.
Voice destinations are unsupported. For UnknownAuto updates, transfer the APK to Downloads and install through UnknownAuto instead of using the script’s install flag.

## Instrument cluster and head-up display

During active dashboard guidance, the app sends the same AndroidX
[Step](https://developer.android.com/reference/androidx/car/app/navigation/model/Step)
to the navigation template and the vehicle through
[NavigationManager.updateTrip](https://developer.android.com/training/cars/apps/navigation).
The step carries the cue, road name when available, manoeuvre type and
roundabout exit number when supplied. The app provides a matching icon for
turns, roundabouts and arrival. Android Auto and the vehicle decide
which fields to show. The app does not access the vehicle bus.

OSRM sometimes returns a default driving side. For roundabouts the app
estimates circulation from the initial curve, falling back to the step’s
driving side when the curve is inconclusive. A missing direction or exit
number can limit the detail shown. Off-route updates switch to loading and
discard the previous turn. Arrival or ending guidance ends the trip.

1. Install the debug navigation dashboard build and start the phone’s head
   unit server. Launch `./tool/meshmapper-dhu.sh --cluster` to open the
   [DHU instrument cluster](https://developer.android.com/training/cars/testing/dhu#instrument-cluster).
2. While parked, preview a route and start guidance. Compare the next road,
   direction and distance on the cluster with the route. Test both turn
   directions and a numbered roundabout. Keep online scans off with mock GPS.
3. Check that the cluster clears stale turns off route and stops guidance at
   the destination or on cancellation. Vehicle-specific rendering and Play
   eligibility require separate checks. The navigation switch is debug-only.

After an Android Auto build, run `bash tool/test/cluster/run.sh` to exercise
the AndroidX manoeuvre builders using the cached Car App library.

## Community coverage

Standard builds use MapLibre on both screens with the original regional
vector tile URL and filters. Only Android builds with `PERSONAL_CLIENT=true`
use the app client and share a five-minute in-memory cache across screens. The phone's Layers control toggles the grid. Settings → Map controls the
grid size and phone opacity. Car opacity is independent and defaults to 30%.
The grid respects the radio preset and any recent-only filter. It includes
published community observations, not private offline recordings. Downloaded
tiles only disables the live overlay. Missing cells alone do not prove that
a road has never been driven.

## Silent speed display

Settings → Android Auto controls speed units, speed badge placement and live speed limits.
System follows the car's reported speed display unit when available, then
the phone locale and measurement preferences. Set km/h or mph manually to
override both. Current speed comes from GPS. A dash indicates unavailable
or stale speed. The speed badge turns red above the displayed mapped limit.

Live limits are opt-in. While the car map is open, a rounded area surrounding
the current position is sent to the Overpass endpoint. Sequential areas may
reveal the journey. Offline recording suppresses these requests. The phone
caches up to eight areas in memory for 15 minutes, spacing queries at least
30 seconds apart. A limit may disappear between areas or when a request fails.
There are no audible alerts.

Road data © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright).
Only explicit numeric road speeds are supported, including mph tags. Missing,
ambiguous or conditional limits are omitted. Posted signs take precedence.
Map data may be incomplete or outdated and is not a live feed of temporary
restrictions. The local test build uses the public Overpass service. For
distribution configure a dedicated endpoint with
`--dart-define=SPEED_OVERPASS_URL=https://your-host/api/interpreter`.
See [Overpass service guidance](https://dev.overpass-api.de/overpass-doc/en/preface/commons.html).
