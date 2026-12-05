/// Keep item descriptions and claim-level notes together in every export.
String expenseNotes(dynamic description, dynamic remarks) {
  final detail = description?.toString().trim() ?? '';
  final note = remarks?.toString().trim() ?? '';
  return [
    if (detail.isNotEmpty) detail,
    if (note.isNotEmpty) 'Claim note: $note'
  ].join('\n');
}
