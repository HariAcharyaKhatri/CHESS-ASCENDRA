// Send only intentional edits so a stale form cannot overwrite another device.
export function changedProfileFields<T extends Record<string, string>>(values: T, baseline: T): Partial<T> {
  return Object.fromEntries(Object.entries(values).filter(([key, value]) => value !== baseline[key])) as Partial<T>;
}
