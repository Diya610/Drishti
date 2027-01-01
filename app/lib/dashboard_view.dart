import 'package:flutter/material.dart';

import 'app_controller.dart';
import 'models.dart';
import 'sheets.dart';

class DashboardView extends StatelessWidget {
  const DashboardView({super.key, required this.controller, required this.hazards});

  final AppController controller;
  final List<Hazard> hazards;

  @override
  Widget build(BuildContext context) {
    final sorted = [...hazards]..sort((a, b) {
        final bySeverity = severityRank(b.severity) - severityRank(a.severity);
        return bySeverity != 0 ? bySeverity : b.confidence.compareTo(a.confidence);
      });
    final all = controller.hazards;
    Widget stat(String label, int value) => Expanded(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(children: [
                Text('$value', style: Theme.of(context).textTheme.headlineSmall),
                Text(label),
              ]),
            ),
          ),
        );
    return RefreshIndicator(
      onRefresh: controller.refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 88),
        children: [
          Row(children: [
            stat('In view', all.length),
            stat('High', all.where((h) => h.severity == 'high').length),
            stat('Pending', controller.pending),
          ]),
          if (controller.loading) const LinearProgressIndicator(),
          if (!controller.loading && sorted.isEmpty)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: Text('No hazards to show')),
            ),
          for (final h in sorted)
            ListTile(
              leading: Icon(Icons.warning_rounded, color: severityColor(h.severity)),
              title: Text('${h.typeLabel} · ${h.severity}'),
              subtitle: Text(
                  '${h.count} report(s), ${(h.confidence * 100).round()}% confidence'),
              onTap: () => showHazardSheet(context, controller, h),
            ),
        ],
      ),
    );
  }
}
