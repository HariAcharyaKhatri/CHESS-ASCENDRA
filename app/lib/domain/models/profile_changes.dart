/// Build a partial update without sending stale, untouched profile fields.
Map<String, String> changedProfileFields(
  Map<String, String> values,
  Map<String, String> baseline,
) => Map.fromEntries(values.entries.where((entry) => baseline[entry.key] != entry.value));
