import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'app_controller.dart';
import 'models.dart';

Color severityColor(String s) => switch (s) {
      'high' => Colors.red,
      'medium' => Colors.orange,
      _ => Colors.green,
    };

int severityRank(String s) => switch (s) { 'high' => 2, 'medium' => 1, _ => 0 };

Future<void> showHazardSheet(BuildContext context, AppController controller, Hazard h) {
  Widget row(String k, String v) => ListTile(dense: true, title: Text(k), trailing: Text(v));
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: Icon(Icons.warning_rounded, color: severityColor(h.severity)),
            title: Text(h.typeLabel),
            subtitle: Text('${h.lat.toStringAsFixed(5)}, ${h.lon.toStringAsFixed(5)}'),
          ),
          HazardPhotos(controller: controller, clusterId: h.id),
          row('Severity', h.severity),
          row('Confidence', '${(h.confidence * 100).round()}%'),
          row('Reports', '${h.count} from ${h.uniqueDevices} device(s)'),
          if (h.avgMagnitude > 0) row('Average impact', '${h.avgMagnitude} m/s²'),
          if (h.lastSeen != null)
            row('Last seen', h.lastSeen!.toLocal().toString().substring(0, 16)),
        ]),
      ),
    ),
  );
}

Future<void> showReportSheet(
    BuildContext context, AppController controller, double lat, double lon) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => ReportForm(controller: controller, lat: lat, lon: lon),
  );
}

class HazardPhotos extends StatefulWidget {
  const HazardPhotos({super.key, required this.controller, required this.clusterId});

  final AppController controller;
  final int clusterId;

  @override
  State<HazardPhotos> createState() => _HazardPhotosState();
}

class _HazardPhotosState extends State<HazardPhotos> {
  late final Future<List<String>> _urls =
      widget.controller.api.getPhotoUrls(widget.clusterId);

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<String>>(
      future: _urls,
      builder: (context, snapshot) {
        final urls = snapshot.data ?? const [];
        if (snapshot.hasError) return const Text('Photos could not be loaded');
        if (urls.isEmpty) return const SizedBox.shrink();
        return SizedBox(
          height: 160,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final url in urls)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Image.network(url,
                      errorBuilder: (_, _, _) => const Icon(Icons.broken_image)),
                ),
            ],
          ),
        );
      },
    );
  }
}

class ReportForm extends StatefulWidget {
  const ReportForm({super.key, required this.controller, required this.lat, required this.lon});

  final AppController controller;
  final double lat, lon;

  @override
  State<ReportForm> createState() => _ReportFormState();
}

class _ReportFormState extends State<ReportForm> {
  final _note = TextEditingController();
  String _type = 'pothole';
  String _severity = 'medium';
  Uint8List? _photo;
  String? _photoError;
  bool _picking = false;

  static const _maxPhotoBytes = 3 * 1024 * 1024;

  Future<void> _pick(ImageSource source) async {
    if (_picking) return;
    setState(() {
      _picking = true;
      _photoError = null;
    });
    Uint8List? bytes;
    String? error;
    try {
      // Resizing also converts iPhone HEIC pictures to JPEG.
      final file = await ImagePicker()
          .pickImage(source: source, maxWidth: 1600, maxHeight: 1600, imageQuality: 80);
      bytes = await file?.readAsBytes();
      if (bytes != null &&
          (bytes.length < 3 || bytes[0] != 0xFF || bytes[1] != 0xD8)) {
        error = 'Only JPEG photos are supported';
        bytes = null;
      } else if (bytes != null && bytes.length > _maxPhotoBytes) {
        error = 'Photo is too large';
        bytes = null;
      }
    } on Exception catch (e) {
      debugPrint('photo: $e');
      error = 'Could not get a photo. Check camera and photo permissions';
    }
    if (!mounted) return;
    setState(() {
      _picking = false;
      _photo = bytes ?? _photo;
      _photoError = error;
    });
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    // Close first: the upload may take seconds and the queue keeps the report.
    Navigator.pop(context);
    widget.controller.reportManual(
      lat: widget.lat,
      lon: widget.lon,
      type: _type,
      severity: _severity,
      note: _note.text,
      photo: _photo,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(context).bottom + 16),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Report a hazard', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          DropdownButton<String>(
            value: _type,
            isExpanded: true,
            items: [
              for (final e in hazardTypes.entries)
                DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) => setState(() => _type = v!),
          ),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'low', label: Text('Low')),
              ButtonSegment(value: 'medium', label: Text('Medium')),
              ButtonSegment(value: 'high', label: Text('High')),
            ],
            selected: {_severity},
            onSelectionChanged: (s) => setState(() => _severity = s.first),
          ),
          TextField(
            controller: _note,
            maxLength: 280,
            decoration: const InputDecoration(labelText: 'Note (optional)'),
          ),
          if (!kIsWeb) ...[
            if (_photo != null)
              Stack(alignment: Alignment.topRight, children: [
                Image.memory(_photo!, height: 140),
                IconButton.filled(
                  tooltip: 'Remove photo',
                  onPressed: () => setState(() => _photo = null),
                  icon: const Icon(Icons.close),
                ),
              ]),
            Wrap(spacing: 8, children: [
              TextButton.icon(
                onPressed: _picking ? null : () => _pick(ImageSource.camera),
                icon: const Icon(Icons.photo_camera),
                label: const Text('Camera'),
              ),
              TextButton.icon(
                onPressed: _picking ? null : () => _pick(ImageSource.gallery),
                icon: const Icon(Icons.photo),
                label: const Text('Gallery'),
              ),
            ]),
            if (_photoError != null)
              Text(_photoError!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error)),
            const Text('Avoid faces and number plates.'),
          ],
          FilledButton(
              onPressed: _picking ? null : _submit, child: const Text('Submit')),
        ]),
      ),
    );
  }
}
