import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'app_controller.dart';
import 'follow_camera.dart';
import 'location_service.dart';
import 'models.dart';
import 'sheets.dart';

Widget buildHazardMap(BuildContext context, AppController c, List<Hazard> hazards) {
  final supported = kIsWeb ||
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  if (!supported) {
    return const Center(child: Text('Map is not available here. Use the Dashboard.'));
  }
  return HazardMap(controller: c, hazards: hazards);
}

class HazardMap extends StatefulWidget {
  const HazardMap({super.key, required this.controller, required this.hazards});

  final AppController controller;
  final List<Hazard> hazards;

  @override
  State<HazardMap> createState() => _HazardMapState();
}

class _HazardMapState extends State<HazardMap> {
  GoogleMapController? _map;
  final _camera = FollowCamera();

  @override
  void initState() {
    super.initState();
    widget.controller.position.addListener(_onFix);
  }

  @override
  void dispose() {
    widget.controller.position.removeListener(_onFix);
    super.dispose();
  }

  void _onFix() {
    if (_map == null) return;
    final first = !_camera.hasCentred;
    final fix = _camera.onFix(widget.controller.fix);
    if (fix != null) _moveTo(fix, zoom: first);
  }

  void _moveTo(Fix fix, {required bool zoom}) {
    final target = LatLng(fix.lat, fix.lon);
    // After the first fix, keep whatever zoom the user chose.
    _map?.animateCamera(
        zoom ? CameraUpdate.newLatLngZoom(target, 16) : CameraUpdate.newLatLng(target));
  }

  Future<void> _reportViewport() async {
    final map = _map;
    if (map == null) return;
    final r = await map.getVisibleRegion();
    if (!mounted) return;
    // Zero-sized before the platform view has been laid out.
    if (r.southwest == r.northeast) return;
    await widget.controller.setViewport(Bounds(r.southwest.latitude, r.southwest.longitude,
        r.northeast.latitude, r.northeast.longitude));
  }

  @override
  Widget build(BuildContext context) {
    final ready = widget.controller.locationStatus == LocationStatus.ready;
    return Stack(
      children: [
        Listener(
          // A drag or pinch means the user wants to look elsewhere.
          onPointerMove: (e) {
            if (e.delta.distance > 2 && _camera.stop()) setState(() {});
          },
          child: GoogleMap(
            initialCameraPosition: const CameraPosition(target: LatLng(20, 0), zoom: 2),
            onMapCreated: (m) {
              _map = m;
              _onFix();
            },
            onCameraIdle: _reportViewport,
            myLocationEnabled: ready,
            myLocationButtonEnabled: false,
            onLongPress: (p) =>
                showReportSheet(context, widget.controller, p.latitude, p.longitude),
            markers: {
              for (final h in widget.hazards)
                Marker(
                  markerId: MarkerId('${h.id}'),
                  position: LatLng(h.lat, h.lon),
                  icon: BitmapDescriptor.defaultMarkerWithHue(switch (h.severity) {
                    'high' => BitmapDescriptor.hueRed,
                    'medium' => BitmapDescriptor.hueOrange,
                    _ => BitmapDescriptor.hueGreen,
                  }),
                  onTap: () => showHazardSheet(context, widget.controller, h),
                ),
            },
          ),
        ),
        if (ready && !_camera.following)
          Positioned(
            right: 12,
            top: 12,
            child: FloatingActionButton.small(
              heroTag: 'recentre',
              tooltip: 'Follow my location',
              onPressed: () => setState(() {
                final fix = _camera.resume(widget.controller.fix);
                if (fix != null) _moveTo(fix, zoom: false);
              }),
              child: const Icon(Icons.my_location),
            ),
          ),
        if (widget.controller.truncated)
          const Positioned(
            top: 60,
            right: 12,
            child: Card(
              child: Padding(padding: EdgeInsets.all(8), child: Text('Zoom in to see all')),
            ),
          ),
      ],
    );
  }
}
