import 'dart:async';

import 'package:flutter/material.dart';

import 'app_controller.dart';
import 'dashboard_view.dart';
import 'location_service.dart';
import 'map_view.dart';
import 'models.dart';
import 'sheets.dart';

typedef HazardMapBuilder = Widget Function(
  BuildContext context,
  AppController controller,
  List<Hazard> hazards,
);

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.controller, this.mapBuilder});

  final AppController controller;
  final HazardMapBuilder? mapBuilder;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final AppLifecycleListener _lifecycle;
  StreamSubscription<String>? _messages;
  int _tab = 0;
  String? _severity;

  AppController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    // "inactive" is ignored: permission dialogs trigger it.
    _lifecycle = AppLifecycleListener(onHide: c.pause, onShow: c.resume);
    _messages = c.messages.listen((m) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(m)));
    });
    c.start();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _messages?.cancel();
    c.dispose();
    super.dispose();
  }

  Future<void> _reportHere() async {
    final fix = c.fix;
    if (fix == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Waiting for GPS. You can also long-press the map.')));
      return;
    }
    await showReportSheet(context, c, fix.lat, fix.lon);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final shown = c.hazards
            .where((h) => _severity == null || h.severity == _severity)
            .toList();
        return Scaffold(
          appBar: AppBar(
            title: const Text('Drishti'),
            actions: [
              IconButton(
                tooltip: 'Refresh',
                onPressed: c.refresh,
                icon: const Icon(Icons.refresh),
              ),
              Text(c.detectionOn ? 'Detecting' : 'Paused'),
              Switch(value: c.detectionOn, onChanged: c.setDetection),
              const SizedBox(width: 8),
            ],
          ),
          body: Column(
            children: [
              if (c.locationStatus != LocationStatus.ready)
                _Notice(
                  text: _locationText(c.locationStatus),
                  action: 'Fix',
                  onTap: c.retryLocation,
                ),
              if (c.serverError != null)
                _Notice(
                  text: '${c.serverError}. ${c.pending} report(s) waiting.',
                  action: 'Retry',
                  onTap: c.refresh,
                ),
              if (c.sensorError != null) _Notice(text: c.sensorError!),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final s in const [null, 'low', 'medium', 'high'])
                      ChoiceChip(
                        label: Text(s == null ? 'All' : '${s[0].toUpperCase()}${s.substring(1)}'),
                        avatar: s == null
                            ? null
                            : CircleAvatar(backgroundColor: severityColor(s), radius: 6),
                        showCheckmark: false,
                        selected: _severity == s,
                        onSelected: (_) => setState(() => _severity = s),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: IndexedStack(
                  index: _tab,
                  children: [
                    Stack(
                      children: [
                        (widget.mapBuilder ?? buildHazardMap)(context, c, shown),
                        Positioned(
                          left: 12,
                          top: 12,
                          child: Card(
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: ValueListenableBuilder<double>(
                                valueListenable: c.magnitude,
                                builder: (_, m, _) =>
                                    Text('${m.toStringAsFixed(1)} m/s²'),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    DashboardView(controller: c, hazards: shown),
                  ],
                ),
              ),
            ],
          ),
          floatingActionButtonLocation: FloatingActionButtonLocation.startFloat,
          floatingActionButton: FloatingActionButton.extended(
            onPressed: _reportHere,
            icon: const Icon(Icons.add_location_alt),
            label: const Text('Report'),
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: const [
              NavigationDestination(icon: Icon(Icons.map), label: 'Map'),
              NavigationDestination(icon: Icon(Icons.dashboard), label: 'Dashboard'),
            ],
          ),
        );
      },
    );
  }

  static String _locationText(LocationStatus s) => switch (s) {
        LocationStatus.serviceDisabled => 'Location is turned off.',
        LocationStatus.denied => 'Location permission is needed to report bumps.',
        LocationStatus.deniedForever => 'Allow location in system settings.',
        _ => 'Location is unavailable.',
      };
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.action, this.onTap});

  final String text;
  final String? action;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.errorContainer,
      child: ListTile(
        dense: true,
        title: Text(text),
        trailing: action == null ? null : TextButton(onPressed: onTap, child: Text(action!)),
      ),
    );
  }
}
