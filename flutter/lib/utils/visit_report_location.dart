import 'location_utils.dart';

/// Supports both current report coordinates and older coordinate-only rows.
Future<String> visitReportLocation(Map row,
    {Future<String> Function(double, double)? lookup,
    bool resolveAddress = true}) async {
  final savedName = (row['location_name'] ?? '').toString().trim();
  final existing = savedName.isNotEmpty
      ? savedName : (row['location'] ?? '').toString().trim();
  final coordinatePair =
      RegExp(r'^\s*[+-]?\d+(?:\.\d+)?\s*,\s*[+-]?\d+(?:\.\d+)?\s*$');
  final cleaned = existing.replaceAll('📍', '').trim();
  if (cleaned.isNotEmpty &&
      cleaned != '-' &&
      cleaned.toLowerCase() != 'unknown' &&
      !coordinatePair.hasMatch(cleaned)) {
    return existing;
  }
  final parts = cleaned.split(',');
  final lat = double.tryParse(row['latitude']?.toString() ??
      (parts.length == 2 ? parts[0].trim() : ''));
  final lng = double.tryParse(row['longitude']?.toString() ??
      (parts.length == 2 ? parts[1].trim() : ''));
  if (lat == null ||
      lng == null ||
      !lat.isFinite ||
      !lng.isFinite ||
      lat.abs() > 90 ||
      lng.abs() > 180) {
    return 'Location not recorded';
  }
  if (!resolveAddress) {
    return 'Visit address pending';
  }
  try {
    final address = (await (lookup ?? LocationUtils.reverseGeocode)(lat, lng))
        .replaceAll('📍', '')
        .trim();
    if (address.isNotEmpty &&
        address != '-' &&
        address.toLowerCase() != 'unknown' &&
        !coordinatePair.hasMatch(address)) {
      return address;
    }
  } catch (_) {
    // An unavailable address must not be presented as a resolved place.
  }
  return 'Address unavailable';
}
