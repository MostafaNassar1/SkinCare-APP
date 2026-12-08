import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_images.dart';
import '../data/routine_repository.dart';

/// Pieces shared by the routine screens (19-24).

/// "Morning" / "Evening" (any other value from the server is shown as its word).
String timeOfDayLabel(String timeOfDay) => timeOfDay.isEmpty
    ? ''
    : timeOfDay[0].toUpperCase() + timeOfDay.substring(1);

/// Where a concern came from (screen 19): "From your photo", "From your quiz", or both.
String sourcesLabel(List<String> sources) {
  final photo = sources.contains('photo');
  final quiz = sources.contains('quiz');
  if (photo && quiz) return 'From your photo and quiz';
  if (photo) return 'From your photo';
  return 'From your quiz';
}

/// "Mo", "Tu"... for the day chips; the full name for screen readers.
const dayShort = {
  'mon': 'Mo',
  'tue': 'Tu',
  'wed': 'We',
  'thu': 'Th',
  'fri': 'Fr',
  'sat': 'Sa',
  'sun': 'Su',
};
const dayLong = {
  'mon': 'Monday',
  'tue': 'Tuesday',
  'wed': 'Wednesday',
  'thu': 'Thursday',
  'fri': 'Friday',
  'sat': 'Saturday',
  'sun': 'Sunday',
};

/// "Every day", or "Monday, Wednesday and Friday" (screen readers, summaries).
String daysSentence(List<String> days) {
  if (days.length == weekdays.length) return 'Every day';
  final names = [
    for (final day in weekdays)
      if (days.contains(day)) dayLong[day]!,
  ];
  if (names.length <= 1) return names.join();
  return '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

/// The 7 days of a step, the chosen ones highlighted (read-only, screen 22).
class DayChips extends StatelessWidget {
  const DayChips(this.days, {super.key});

  final List<String> days;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelMedium!;
    return Semantics(
      label: daysSentence(days),
      excludeSemantics: true,
      child: Wrap(
        spacing: 4,
        runSpacing: 4,
        children: [
          for (final day in weekdays)
            Container(
              // no `alignment` here: it makes a Container as wide as it may be (a whole line)
              constraints: const BoxConstraints(minWidth: 32, minHeight: 28),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: days.contains(day)
                    ? AppColors.mist
                    : AppColors.neutralSoft,
                borderRadius: BorderRadius.circular(14),
              ),
              // centred inside the minimum size, but only as wide as the text
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  dayShort[day]!,
                  style: style.copyWith(
                    color: days.contains(day)
                        ? AppColors.tealDark
                        : AppColors.muted,
                    fontWeight: days.contains(day)
                        ? FontWeight.w700
                        : FontWeight.w500,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A product picture on a soft leaf-shadow tile (deck v2, screen 20). Our own copy of the brand's
/// picture; a missing or failing picture shows the leaves only (never a broken image).
class ProductPicture extends StatelessWidget {
  const ProductPicture({super.key, required this.imageUrl, this.size = 96});

  final String? imageUrl;
  final double size;

  @override
  Widget build(BuildContext context) {
    final url = imageUrl;
    Widget leaves() => Center(
      child: Icon(Icons.spa_outlined, color: AppColors.teal, size: size * 0.32),
    );
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.18),
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const Image(
                image: AssetImage(AppImages.leafShadowBeige),
                fit: BoxFit.cover,
              ),
              // lightened, so the packshot stands out
              Container(color: Colors.white.withValues(alpha: 0.45)),
              if (url == null)
                leaves()
              else
                Padding(
                  padding: EdgeInsets.all(size * 0.1),
                  child: Image.network(
                    url,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => leaves(),
                    loadingBuilder: (_, child, progress) =>
                        progress == null ? child : leaves(),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A section title with its icon: "Morning" with a sun, "Evening" with a moon (screen 22).
class TimeOfDayHeader extends StatelessWidget {
  const TimeOfDayHeader(this.timeOfDay, {super.key});

  final String timeOfDay;

  @override
  Widget build(BuildContext context) {
    final morning = timeOfDay == 'morning';
    return Semantics(
      header: true,
      child: Row(
        children: [
          ExcludeSemantics(
            child: Icon(
              morning ? Icons.wb_sunny_outlined : Icons.dark_mode_outlined,
              color: morning ? AppColors.peach : AppColors.teal,
            ),
          ),
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              timeOfDayLabel(timeOfDay),
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
        ],
      ),
    );
  }
}
