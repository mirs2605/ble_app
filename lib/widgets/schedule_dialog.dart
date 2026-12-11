import 'dart:async';

import 'package:flutter/material.dart';

import '../models/cleaning_schedule.dart';
import '../theme/app_strings.dart';

/// 機体の予定を時系列で表示し、確定した編集・削除の操作を返す。
Future<ScheduleDialogResult?> showScheduleTimeline(
  BuildContext context, {
  required Future<ScheduleView?> Function() load,
  required String mapName,
  required bool canReplaceZone,
}) => Navigator.of(context).push(
  MaterialPageRoute<ScheduleDialogResult>(
    fullscreenDialog: true,
    builder: (_) => _ScheduleTimeline(
      load: load,
      mapName: mapName,
      canReplaceZone: canReplaceZone,
    ),
  ),
);

/// 表示時点の機体と更新番号に紐づく予約操作。
sealed class ScheduleDialogResult {
  final ScheduleView expected;

  const ScheduleDialogResult(this.expected);
}

/// 時刻・曜日と、地図上で選択した範囲を使うかを返す。
class ScheduleReserve extends ScheduleDialogResult {
  final TimeOfDay time;
  final Set<int> weekdays;
  final bool replaceZone;

  const ScheduleReserve(
    super.expected, {
    required this.time,
    required this.weekdays,
    required this.replaceZone,
  });
}

/// 表示時点の予約を削除する。
class ScheduleCancel extends ScheduleDialogResult {
  const ScheduleCancel(super.expected);
}

class _ScheduleTimeline extends StatefulWidget {
  final Future<ScheduleView?> Function() load;
  final String mapName;
  final bool canReplaceZone;

  const _ScheduleTimeline({
    required this.load,
    required this.mapName,
    required this.canReplaceZone,
  });

  @override
  State<_ScheduleTimeline> createState() => _ScheduleTimelineState();
}

class _ScheduleTimelineState extends State<_ScheduleTimeline> {
  ScheduleView? _view;
  late final Timer _timer;
  bool _loading = false;
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_loading || _editing) return;
    setState(() => _loading = true);
    final view = await widget.load();
    if (!mounted) return;
    setState(() {
      _view = view;
      _loading = false;
    });
  }

  Future<void> _edit(ScheduleView view) async {
    setState(() => _editing = true);
    final result = await showDialog<ScheduleDialogResult>(
      context: context,
      builder: (_) => _ScheduleDialog(
        initialView: view,
        load: widget.load,
        mapName: widget.mapName,
        canReplaceZone: widget.canReplaceZone,
      ),
    );
    if (!mounted) return;
    if (result != null) {
      Navigator.pop(context, result);
    } else {
      setState(() => _editing = false);
      await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final state = view?.state;
    final schedule = state?.schedule;
    // 日付部分だけをUTCのカレンダー上で扱い、端末のタイムゾーン変換を避ける。
    final firstDay = state == null
        ? null
        : DateTime.tryParse('${state.nextRun.split('T').first}T00:00:00Z');
    final dates = state == null || schedule == null || firstDay == null
        ? <DateTime>[]
        : ({0, ...state.upcomingDays}.toList()..sort())
              .map((offset) => firstDay.add(Duration(days: offset)))
              .toList();
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text(AppStrings.schedulePageTitle)),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                children: [
                  if (_loading && view == null) const LinearProgressIndicator(),
                  if (view == null && !_loading)
                    const Text(AppStrings.scheduleLoadFailed),
                  if (view != null) ...[
                    if (!view.isLive)
                      Text(
                        AppStrings.scheduleLastSync(
                          MaterialLocalizations.of(context)
                              .formatShortDate(view.syncedAt),
                          TimeOfDay.fromDateTime(view.syncedAt).format(context),
                        ),
                        style: theme.textTheme.bodySmall,
                      ),
                    const SizedBox(height: 8),
                    Text(
                      view.isLive
                          ? AppStrings.scheduleUpcoming
                          : AppStrings.scheduleCachedUpcoming,
                      style: theme.textTheme.titleLarge,
                    ),
                    if (schedule == null)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: Text(AppStrings.scheduleEmpty),
                      )
                    else if (dates.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 16),
                        child: Text(AppStrings.scheduleNoUpcoming),
                      )
                    else ...[
                      Text(state!.timezone, style: theme.textTheme.bodySmall),
                      const SizedBox(height: 16),
                      for (var index = 0; index < dates.length; index++)
                        _TimelineEntry(
                          date: dates[index],
                          time: schedule.timeText,
                          isFirst: index == 0,
                          showNext: index == 0 && view.isLive,
                          isLast: index == dates.length - 1,
                        ),
                    ],
                    if (state!.lastResult.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          AppStrings.scheduleLastResult(state.lastResult),
                          style: theme.textTheme.bodySmall,
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
      bottomNavigationBar: view?.isLive == true
          ? SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Center(
                  heightFactor: 1,
                  child: FilledButton.icon(
                    key: const Key('schedule-edit'),
                    onPressed: _loading || _editing ? null : () => _edit(view!),
                    icon: Icon(
                      schedule == null ? Icons.add : Icons.edit_outlined,
                    ),
                    label: Text(
                      schedule == null
                          ? AppStrings.scheduleCreate
                          : AppStrings.scheduleEdit,
                    ),
                  ),
                ),
              ),
            )
          : null,
    );
  }
}

class _TimelineEntry extends StatelessWidget {
  final DateTime date;
  final String time;
  final bool isFirst;
  final bool showNext;
  final bool isLast;

  const _TimelineEntry({
    required this.date,
    required this.time,
    required this.isFirst,
    required this.showNext,
    required this.isLast,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: MediaQuery.textScalerOf(context).scale(64),
            child: Padding(
              padding: const EdgeInsetsDirectional.only(top: 12, end: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${date.month}/${date.day}',
                    style: theme.textTheme.titleMedium,
                  ),
                  Text(
                    AppStrings.weekdayLabels[date.weekday - 1],
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
          SizedBox(
            width: 16,
            child: Stack(
              alignment: AlignmentDirectional.topCenter,
              children: [
                if (!isFirst || !isLast)
                  Positioned(
                    top: isFirst ? 21 : 0,
                    bottom: isLast ? null : 0,
                    height: isLast ? 21 : null,
                    child: ColoredBox(
                      color: colors.outlineVariant,
                      child: const SizedBox(width: 2),
                    ),
                  ),
                Positioned(
                  top: 15,
                  child: Icon(Icons.circle, size: 12, color: colors.primary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Card(
              margin: const EdgeInsets.only(bottom: 8),
              elevation: 0,
              color: showNext
                  ? colors.primaryContainer
                  : colors.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(time, style: theme.textTheme.titleMedium),
                        if (showNext)
                          Text(
                            AppStrings.scheduleNext,
                            style: theme.textTheme.labelMedium,
                          ),
                      ],
                    ),
                    const Text(AppStrings.scheduleTitle),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ScheduleDialog extends StatefulWidget {
  final ScheduleView initialView;
  final Future<ScheduleView?> Function() load;
  final String mapName;
  final bool canReplaceZone;

  const _ScheduleDialog({
    required this.initialView,
    required this.load,
    required this.mapName,
    required this.canReplaceZone,
  });

  @override
  State<_ScheduleDialog> createState() => _ScheduleDialogState();
}

class _ScheduleDialogState extends State<_ScheduleDialog> {
  TimeOfDay _time = const TimeOfDay(hour: 9, minute: 0);
  Set<int> _weekdays = {...CleaningScheduleMission.everyDay};
  ScheduleView? _view;
  Timer? _timer;
  bool _loading = false;
  bool _replaceZone = false;
  ScheduleView? _newer;

  @override
  void initState() {
    super.initState();
    _use(widget.initialView);
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_loading) return;
    setState(() => _loading = true);
    final next = await widget.load();
    if (!mounted) return;
    setState(() {
      _loading = false;
      if (next?.isLive != true ||
          next?.deviceId != _view?.deviceId ||
          next?.state.revision != _view?.state.revision ||
          next?.state.mapRevision != _view?.state.mapRevision) {
        _newer = next;
        if (next?.isLive != true) _view = _view?.cached;
      } else {
        _newer = null;
        _view = next;
      }
    });
  }

  void _use(ScheduleView? next) {
    _view = next;
    _newer = null;
    _replaceZone = false;
    final stored = next?.state.schedule;
    _time = stored == null
        ? const TimeOfDay(hour: 9, minute: 0)
        : TimeOfDay(hour: stored.hour, minute: stored.minute);
    _weekdays = {...stored?.weekdays ?? CleaningScheduleMission.everyDay};
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(context: context, initialTime: _time);
    if (picked != null && mounted) {
      setState(() => _time = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    final state = view?.state;
    final saved = state?.schedule;
    final ready = view?.isLive == true && !_loading && _newer == null;
    final matchingMap =
        state != null &&
        state.mapRevision.isNotEmpty &&
        state.reservedMapRevision == state.mapRevision;
    final canSave =
        ready &&
        state!.mapRevision.isNotEmpty &&
        _weekdays.isNotEmpty &&
        (_replaceZone || (saved != null && matchingMap));

    return AlertDialog(
      title: const Text(AppStrings.scheduleTitle),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_loading) const LinearProgressIndicator(),
            if (view == null && !_loading)
              const Text('機体の予約を取得できません。接続と予約機能の設定を確認してください'),
            if (view != null) ...[
              if (!view.isLive)
                Text(
                  '最終同期 ${MaterialLocalizations.of(context).formatShortDate(view.syncedAt)} '
                  '${TimeOfDay.fromDateTime(view.syncedAt).format(context)}',
                ),
              Text(saved == null ? '登録済みの予約はありません' : '登録済みの予約を表示中'),
              if (saved != null && !matchingMap)
                const Text('機体の地図が変更されています。範囲を選び直してください'),
              if (_newer != null)
                TextButton(
                  onPressed: () => setState(() => _use(_newer)),
                  child: const Text('機体で予約が更新されました。最新の内容を表示'),
                ),
              const SizedBox(height: 12),
              Text('${AppStrings.scheduleTimeLabel}（${state!.timezone}）'),
              OutlinedButton.icon(
                key: const Key('schedule-time'),
                onPressed: ready ? _pickTime : null,
                icon: const Icon(Icons.schedule),
                label: Text(_time.format(context)),
              ),
              const Text(AppStrings.scheduleWeekdaysLabel),
              Wrap(
                spacing: 6,
                children: [
                  for (var i = 0; i < 7; i++)
                    FilterChip(
                      key: Key('schedule-weekday-${i + 1}'),
                      label: Text(AppStrings.weekdayLabels[i]),
                      selected: _weekdays.contains(i + 1),
                      onSelected: !ready
                          ? null
                          : (on) => setState(() {
                              on
                                  ? _weekdays.add(i + 1)
                                  : _weekdays.remove(i + 1);
                            }),
                    ),
                ],
              ),
              if (widget.canReplaceZone && ready)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _replaceZone,
                  title: Text('機体と同じ地図（${widget.mapName}）の選択範囲を使う'),
                  onChanged: (value) => setState(() {
                    _replaceZone = value ?? false;
                  }),
                ),
              if (!widget.canReplaceZone &&
                  ready &&
                  (saved == null || !matchingMap))
                const Text('地図で清掃範囲を選択してください'),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text(AppStrings.cancel),
        ),
        TextButton(
          key: const Key('schedule-cancel'),
          onPressed: ready && saved != null
              ? () => Navigator.pop(context, ScheduleCancel(view!))
              : null,
          child: const Text(AppStrings.scheduleCancelAction),
        ),
        FilledButton(
          key: const Key('schedule-reserve'),
          onPressed: canSave
              ? () => Navigator.pop(
                  context,
                  ScheduleReserve(
                    view!,
                    time: _time,
                    weekdays: {..._weekdays},
                    replaceZone: _replaceZone,
                  ),
                )
              : null,
          child: Text(saved == null ? AppStrings.scheduleReserve : '変更を保存'),
        ),
      ],
    );
  }
}
