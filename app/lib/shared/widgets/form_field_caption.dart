import 'package:material_ui/material_ui.dart';

/// Persistent form label outside the decorated control. The label wraps at the
/// available width, rather than floating across the outline or a neighbor.
class FormFieldCaption extends StatelessWidget {
  final String label;
  final Widget child;

  const FormFieldCaption({super.key, required this.label, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ExcludeSemantics(
          child: Text(label,
            key: ValueKey('field-caption-$label'),
            style: theme.textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
              color: theme.colorScheme.onSurface,
            ),
            softWrap: true,
          ),
        ),
        const SizedBox(height: 6),
        Semantics(label: label, child: child),
      ],
    );
  }
}
