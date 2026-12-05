import 'package:fieldwork_app/core/config/app_config.dart';
import 'package:intl/intl.dart';

/// Formats a time string like "09:30:00" or ISO datetime to "9:30 AM".
String formatTime(String? raw) {
  if (raw == null || raw.isEmpty) return '—';
  try {
    final dt = raw.contains('T') || raw.contains('-')
        ? DateTime.parse(raw).toLocal()
        : DateTime.parse('2000-01-01T$raw').toLocal();
    return DateFormat('h:mm a').format(dt);
  } catch (_) {
    return raw;
  }
}

/// Formats an ISO date string like "2024-01-15" to "Jan 15, 2024".
String formatDate(String? raw) {
  if (raw == null || raw.isEmpty) return '—';
  try {
    final dt = DateTime.parse(raw).toLocal();
    return DateFormat('MMM d, yyyy').format(dt);
  } catch (_) {
    return raw;
  }
}

/// Formats an ISO datetime string to "Jan 15, 2024 9:30 AM".
String formatDateTime(String? raw) {
  if (raw == null || raw.isEmpty) return '—';
  try {
    final dt = DateTime.parse(raw).toLocal();
    return DateFormat('MMM d, yyyy h:mm a').format(dt);
  } catch (_) {
    return raw;
  }
}

/// Formats a number as currency, e.g. 1234.5 → "₹1,234.50".
String formatCurrency(dynamic amount, {String symbol = '₹'}) {
  if (amount == null) return '${symbol}0.00';
  final value = (amount is num) ? amount.toDouble() : double.tryParse(amount.toString()) ?? 0.0;
  return '$symbol${NumberFormat('#,##0.00').format(value)}';
}

/// Parses a dynamic value as a double safely.
double parseDouble(dynamic v) {
  if (v == null) return 0.0;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString()) ?? 0.0;
}

/// Capitalizes the first letter of a string.
String capitalize(String? s) {
  if (s == null || s.isEmpty) return '';
  return s[0].toUpperCase() + s.substring(1);
}

/// Returns today's date as a YYYY-MM-DD string.
String todayStr() => DateTime.now().toIso8601String().substring(0, 10);

/// Returns a human-readable relative time string, e.g. "2h ago".
String timeAgo(String? raw) {
  if (raw == null || raw.isEmpty) return '—';
  try {
    final dt = DateTime.parse(raw).toLocal();
    final diff = DateTime.now().difference(dt);
    if (diff.inDays > 365) return '${(diff.inDays / 365).floor()}y ago';
    if (diff.inDays > 30) return '${(diff.inDays / 30).floor()}mo ago';
    if (diff.inDays > 0) return '${diff.inDays}d ago';
    if (diff.inHours > 0) return '${diff.inHours}h ago';
    if (diff.inMinutes > 0) return '${diff.inMinutes}m ago';
    return 'Just now';
  } catch (_) {
    return '—';
  }
}

/// Prepends the base URL to a relative media path if needed.
String ensureFullUrl(String? path) {
  if (path == null || path.isEmpty) return '';
  if (path.startsWith('http')) return path;
  const baseUrl = AppConfig.serverUrl;
  return '$baseUrl${path.startsWith('/') ? '' : '/'}$path';
}

