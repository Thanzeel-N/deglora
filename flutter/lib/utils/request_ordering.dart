/// Pending work first, then newest records, with a deterministic ID tie-break.
int compareRequests(Map a, Map b,
    {bool pendingFirst = true, String dateKey = 'created_at'}) {
  const pending = {'pending', 'pending_supervisor', 'supervisor_approved'};
  if (pendingFirst) {
    final priority = (pending.contains(a['status']) ? 0 : 1)
        .compareTo(pending.contains(b['status']) ? 0 : 1);
    if (priority != 0) return priority;
  }
  for (final key in {dateKey, 'created_at'}) {
    final ad = DateTime.tryParse(a[key]?.toString() ?? '');
    final bd = DateTime.tryParse(b[key]?.toString() ?? '');
    if (ad != null && bd != null) {
      final result = bd.compareTo(ad);
      if (result != 0) return result;
    } else if (ad != null || bd != null) {
      return ad != null ? -1 : 1;
    }
  }
  return (int.tryParse(b['id'].toString()) ?? 0)
      .compareTo(int.tryParse(a['id'].toString()) ?? 0);
}
