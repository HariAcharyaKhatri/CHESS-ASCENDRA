import '../models/bot_model.dart';

/// Accept only a server-issued, explicit offer for the active search ticket.
Map<String, dynamic>? parseAiFallbackOffer(dynamic data, String mode, TimeControlPreset tc) {
  if (data is! Map || data['mode'] != mode ||
      data['timeCategory'] != tc.category.name ||
      data['timeControlLabel'] != tc.label ||
      data['initialSeconds'] != tc.initialSeconds ||
      data['incrementSeconds'] != tc.incrementSeconds ||
      data['offerId'] is! String || (data['offerId'] as String).isEmpty ||
      data['aiOpponent'] is! Map) {
    return null;
  }
  final opponent = Map<String, dynamic>.from(data['aiOpponent'] as Map);
  if (opponent['id'] is! String || opponent['displayName'] is! String) return null;
  return {...opponent, 'offerId': data['offerId']};
}
