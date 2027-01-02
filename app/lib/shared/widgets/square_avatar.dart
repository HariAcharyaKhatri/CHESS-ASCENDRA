import 'package:material_ui/material_ui.dart';

/// Consistent square photo frame for player images, including fallbacks.
class SquareAvatar extends StatelessWidget {
  final double radius;
  final Color? backgroundColor;
  final Widget? child;
  const SquareAvatar({super.key, required this.radius, this.backgroundColor, this.child});

  @override
  Widget build(BuildContext context) => Container(
    width: radius * 2, height: radius * 2,
    decoration: BoxDecoration(color: backgroundColor ?? Theme.of(context).colorScheme.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(radius * .16)),
    child: ClipRRect(borderRadius: BorderRadius.circular(radius * .16),
      child: Center(child: child)),
  );
}
