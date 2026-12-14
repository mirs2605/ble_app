import 'package:flutter/material.dart';

import '../models/schedule_dialog_host.dart';
import '../models/schedule_entry.dart';
import '../theme/app_strings.dart';

export '../models/schedule_dialog_host.dart';

/// 予定タブの本体。予定の一覧・有効切替・削除・追加・ロボットとの同期を行う。
class SchedulePanel extends StatefulWidget {
  final ScheduleDialogHost host;

  const SchedulePanel({super.key, required this.host});

  @override
  State<SchedulePanel> createState() => _SchedulePanelState();
}

class _SchedulePanelState extends State<SchedulePanel> {
  TimeOfDay _time = const TimeOfDay(hour: 9, minute: 0);
  final Set<int> _weekdays = {...ScheduleEntry.everyDay};

  ScheduleDialogHost get _host => widget.host;

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time);
    if (picked != null && mounted) {
      setState(() => _time = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _host.listenable,
      builder: (context, _) {
        final entries = _host.entries();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    AppStrings.scheduleTabTitle,
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ),
                IconButton(
                  key: const Key('schedule-sync'),
                  tooltip: AppStrings.scheduleSync,
                  onPressed: _host.canSync() ? _host.onSync : null,
                  icon: const Icon(Icons.sync),
                ),
              ],
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.only(bottom: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(AppStrings.scheduleHelp),
                    const SizedBox(height: 12),
                    if (entries.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text(AppStrings.scheduleEmpty),
                      ),
                    for (final entry in entries) ...[
                      ScheduleEntryTile(entry: entry, host: _host),
                      if (entry.receipt != null) _ScheduleTimeline(entry),
                    ],
                    const Divider(height: 24),
                    const Text(AppStrings.scheduleAddTitle),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      key: const Key('schedule-time'),
                      onPressed: _pickTime,
                      icon: const Icon(Icons.schedule),
                      label: Text(_time.format(context)),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (var i = 0; i < 7; i++)
                          FilterChip(
                            key: Key('schedule-weekday-${i + 1}'),
                            label: Text(AppStrings.weekdayLabels[i]),
                            selected: _weekdays.contains(i + 1),
                            onSelected: (on) => setState(() {
                              on
                                  ? _weekdays.add(i + 1)
                                  : _weekdays.remove(i + 1);
                            }),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: FilledButton(
                        key: const Key('schedule-add'),
                        onPressed: _host.canAdd() && _weekdays.isNotEmpty
                            ? () => _host.onAdd(_time.hour, _time.minute, {
                                ..._weekdays,
                              })
                            : null,
                        child: const Text(AppStrings.scheduleAdd),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 予定1件の行（時刻・曜日・有効切替・削除）。
class ScheduleEntryTile extends StatelessWidget {
  const ScheduleEntryTile({super.key, required this.entry, required this.host});

  final ScheduleEntry entry;
  final ScheduleDialogHost host;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      key: Key('schedule-entry-${entry.id}'),
      contentPadding: EdgeInsets.zero,
      title: Text(entry.timeText),
      subtitle: Text(AppStrings.weekdaysText(entry.weekdays)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Switch(
            key: Key('schedule-toggle-${entry.id}'),
            value: entry.enabled,
            onChanged: (on) => host.onToggle(entry.id, on),
          ),
          IconButton(
            key: Key('schedule-delete-${entry.id}'),
            tooltip: AppStrings.scheduleDeleteTooltip,
            onPressed: () => host.onDelete(entry.id),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
    );
  }
}

/// 同期時点の機体の予定と直近の開始受付結果を表示する。
class _ScheduleTimeline extends StatelessWidget {
  const _ScheduleTimeline(this.entry);
  final ScheduleEntry entry;

  @override
  Widget build(BuildContext context) {
    final receipt = entry.receipt!;
    // UTCへの自動変換を避け、機体の地方日付に日数を足す。
    final first = receipt.nextRun.length >= 10
        ? DateTime.tryParse('${receipt.nextRun.substring(0, 10)}T00:00:00Z')
        : null;
    final dates = [
      if (entry.enabled &&
          receipt.revision == entry.revision &&
          !receipt.mapChanged &&
          first != null)
        for (final offset in receipt.days) first.add(Duration(days: offset)),
    ];
    String label(DateTime day) =>
        '${day.month}/${day.day}（${AppStrings.weekdayLabels[day.weekday - 1]}） ${entry.timeText}';
    final title = receipt.mapChanged
        ? '地図が異なるか未取得のため実行保留'
        : receipt.revision != entry.revision
        ? '変更は未同期'
        : !entry.enabled
        ? '無効'
        : dates.isEmpty
        ? '次回予定なし'
        : '次回 ${label(dates.first)}';
    return ExpansionTile(
      key: PageStorageKey('timeline-${entry.id}'),
      leading: const Icon(Icons.timeline),
      title: Text(title),
      subtitle: Text(
        '同期時点の機体情報・前回の開始受付 ${receipt.lastResult.isEmpty ? "記録なし" : receipt.lastResult}',
      ),
      children: [
        for (final date in dates)
          ListTile(
            leading: const Icon(Icons.schedule),
            title: Text(label(date)),
          ),
      ],
    );
  }
}
