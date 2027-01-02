/// Mirrors `backend/src/auth/authService.ts::USERNAME_RULES` and `validateUsername` exactly.
/// Keep both files identical so client and server never disagree on registration rules.
class UsernameValidationResult {
  final bool valid;
  final String normalized;
  final String? error;

  const UsernameValidationResult({
    required this.valid,
    required this.normalized,
    this.error,
  });
}

class UsernameValidator {
  static const int minLength = 3;
  static const int maxLength = 24;
  static const bool spacesAllowed = false;
  static const bool caseSensitive = false;
  static const String allowedCharactersLabel = 'Letters (A–Z, a–z), numbers (0–9), and underscores (_)';

  static final RegExp _pattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*$');

  static const Set<String> reserved = {
    'admin',
    'administrator',
    'moderator',
    'support',
    'system',
    'ascendra',
    'chessascendra',
    'official',
    'staff',
  };

  static UsernameValidationResult validate(String raw) {
    final normalized = raw.trim();
    if (normalized.length < minLength) {
      return UsernameValidationResult(
        valid: false,
        normalized: normalized,
        error: 'Username must be at least $minLength characters.',
      );
    }
    if (normalized.length > maxLength) {
      return UsernameValidationResult(
        valid: false,
        normalized: normalized,
        error: 'Username must be at most $maxLength characters.',
      );
    }
    if (RegExp(r'\s').hasMatch(normalized)) {
      return UsernameValidationResult(
        valid: false,
        normalized: normalized,
        error: 'Spaces are not allowed in usernames.',
      );
    }
    if (!RegExp(r'^[a-zA-Z]').hasMatch(normalized)) {
      return UsernameValidationResult(valid: false, normalized: normalized,
        error: 'Username must start with a letter (A–Z or a–z).');
    }
    if (!_pattern.hasMatch(normalized)) {
      return UsernameValidationResult(
        valid: false,
        normalized: normalized,
        error: 'Use only letters (A-Z, a-z), numbers (0-9), and underscores (_).',
      );
    }
    if (reserved.contains(normalized.toLowerCase())) {
      return UsernameValidationResult(
        valid: false,
        normalized: normalized,
        error: 'That username is reserved.',
      );
    }
    return UsernameValidationResult(valid: true, normalized: normalized);
  }
}
