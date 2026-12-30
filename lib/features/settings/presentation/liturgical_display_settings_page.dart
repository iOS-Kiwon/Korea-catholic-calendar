import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liturgical_calendar/liturgical_calendar.dart';

import '../../../app/theme/liturgical_colors.dart';
import '../../calendar/application/calendar_providers.dart';
import '../../calendar/application/liturgical_display_filter.dart';
import '../../calendar/data/calendar_service.dart';

/// 전례일 표시 방식 선택 + 미리보기.
class LiturgicalDisplaySettingsPage extends ConsumerWidget {
  const LiturgicalDisplaySettingsPage({super.key});

  // 미리보기용 대표 날짜(2026): 평범한 주일 / 대축일 / 성인 축일 / 성인 기념일 / 평일.
  static final _sampleDates = <DateTime>[
    DateTime(2026, 7, 26), // 연중 제17주일
    DateTime(2026, 8, 15), // 성모 승천 대축일
    DateTime(2026, 7, 25), // 성 야고보 사도 축일
    DateTime(2026, 7, 31), // 성 이냐시오 데 로욜라 기념일
    DateTime(2026, 7, 28), // 연중 평일
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selected = ref.watch(liturgicalDisplayFilterProvider);
    final calendar = ref.watch(calendarControllerProvider).value;

    return Scaffold(
      appBar: AppBar(title: const Text('전례일 표시'), centerTitle: true),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          const _SectionLabel('미리보기'),
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
              child: calendar == null
                  ? const SizedBox(
                      height: 64,
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : _PreviewRow(calendar: calendar, filter: selected),
            ),
          ),
          const SizedBox(height: 16),
          const _SectionLabel('표시 방식'),
          Card(
            child: RadioGroup<LiturgicalDisplayFilter>(
              groupValue: selected,
              onChanged: (v) {
                if (v != null) {
                  ref.read(liturgicalDisplayFilterProvider.notifier).set(v);
                }
              },
              child: Column(
                children: [
                  for (final f in LiturgicalDisplayFilter.values)
                    RadioListTile<LiturgicalDisplayFilter>(
                      value: f,
                      title: Text(f.displayName),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewRow extends StatelessWidget {
  const _PreviewRow({required this.calendar, required this.filter});
  final CalendarService calendar;
  final LiturgicalDisplayFilter filter;

  static const _weekdays = ['주일', '월', '화', '수', '목', '금', '토'];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final columns = [
      for (var index = 0; index < _weekdays.length; index++)
        index < LiturgicalDisplaySettingsPage._sampleDates.length
            ? LiturgicalDisplaySettingsPage._sampleDates[index]
            : null,
    ];

    return Column(
      children: [
        Row(
          children: [
            for (var index = 0; index < _weekdays.length; index++)
              Expanded(
                child: Center(
                  child: Text(
                    _weekdays[index],
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: _weekdayColor(
                        index,
                        theme.colorScheme.onSurfaceVariant,
                      ),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            for (var index = 0; index < _weekdays.length; index++)
              Expanded(
                child: Center(
                  child: Text(
                    '${index + 1}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: _weekdayColor(index, theme.colorScheme.onSurface),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        const Divider(height: 1),
        SizedBox(
          height: 54,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final date in columns)
                Expanded(
                  child: date == null
                      ? const SizedBox.shrink()
                      : _PreviewLabel(
                          calendar: calendar,
                          filter: filter,
                          date: date,
                        ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  static Color _weekdayColor(int index, Color normalColor) {
    if (index == 0) return const Color(0xFFC62828);
    if (index == 6) return const Color(0xFF1565C0);
    return normalColor;
  }
}

class _PreviewLabel extends StatelessWidget {
  const _PreviewLabel({
    required this.calendar,
    required this.filter,
    required this.date,
  });
  final CalendarService calendar;
  final LiturgicalDisplayFilter filter;
  final DateTime date;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final day = calendar.day(date);
    final label = gridLiturgicalLabel(filter, calendar.shortTitleFor(day), day);
    if (label == null) return const SizedBox.shrink();
    final labelColor = day.color == LiturgicalColor.white
        ? Colors.black
        : context.liturgical.of(day.color);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 6),
      child: Text(
        label,
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: theme.textTheme.labelSmall?.copyWith(
          color: labelColor,
          height: 1.15,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
