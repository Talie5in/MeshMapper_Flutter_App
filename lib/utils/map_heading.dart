import 'package:geolocator/geolocator.dart';

/// Course over ground shared by the handset and the projected map.
class MapHeading {
  Position? _anchor;
  double? degrees;

  void reset() {
    _anchor = null;
    degrees = null;
  }

  void update(Position fix) {
    final anchor = _anchor;
    if (fix.speed >= 1 && fix.heading >= 0 && fix.heading <= 360) {
      degrees = fix.heading % 360;
    } else if (anchor != null) {
      // Ignore small movements while stopped. Low-speed GPS course is often
      // reported as zero even when the vehicle isn't facing north.
      if (Geolocator.distanceBetween(
              anchor.latitude, anchor.longitude, fix.latitude, fix.longitude) <
          5) {
        return;
      }
      degrees = (Geolocator.bearingBetween(anchor.latitude, anchor.longitude,
                  fix.latitude, fix.longitude) +
              360) %
          360;
    }
    _anchor = fix;
  }
}
