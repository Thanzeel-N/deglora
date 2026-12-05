import 'dart:convert';

const meetingRoles = ['RM', 'ABM'];

String? jointVisitLabel(Map<String, dynamic> visit) {
  if (visit['abm_supervisor'] == null) return null;
  final staff = (visit['staff_name'] as String?)?.trim();
  final supervisor = (visit['abm_supervisor_name'] as String?)?.trim();
  return 'Joint visit: ${staff == null || staff.isEmpty ? 'Staff' : staff} '
      'with ${supervisor == null || supervisor.isEmpty ? 'Supervisor' : supervisor} (ABM)';
}

/// Read saved selections, including older records stored as JSON strings.
List<String> selectedMeetingRoles(dynamic value) {
  if (value is String) {
    value = value.trim();
    if (value.isEmpty) return [];
    try {
      value = jsonDecode(value);
    } on FormatException {
      // Older records can contain a single role as plain text.
      value = [value];
    }
  }
  if (value is String) value = [value];
  if (value is! List) return [];
  return value.whereType<String>().map((role) {
    final cleaned = role.trim();
    if (cleaned.toUpperCase() == 'MANAGER' || cleaned.toUpperCase() == 'ABM') return 'ABM';
    if (cleaned.toUpperCase() == 'RM') return 'RM';
    return cleaned;
  })
      .where((role) => role.isNotEmpty).toSet().toList();
}
