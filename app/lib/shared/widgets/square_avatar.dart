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


/// A consistent, uppercase fallback for people without a photo.
String avatarInitial(String name) {
  final match = RegExp(r'[A-Za-z]').firstMatch(name);
  return match?.group(0)?.toUpperCase() ?? '?';
}

class InitialAvatar extends StatelessWidget {
  final String name;
  final double size;
  const InitialAvatar({super.key, required this.name, required this.size});
  @override
  Widget build(BuildContext context) => Center(child: Text(avatarInitial(name),
    style: TextStyle(fontSize: size * .48, fontWeight: FontWeight.w800,
      color: Theme.of(context).colorScheme.onPrimaryContainer)));
}
