String fmtSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(0)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
  return '${(mb / 1024).toStringAsFixed(2)} GB';
}

String fmtDur(int ms) {
  final s = (ms / 1000).round();
  final m = s ~/ 60;
  final r = s % 60;
  if (m >= 60) {
    final h = m ~/ 60;
    return '$h:${(m % 60).toString().padLeft(2, '0')}:${r.toString().padLeft(2, '0')}';
  }
  return '$m:${r.toString().padLeft(2, '0')}';
}

const List<String> _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec'
];

String fmtDate(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.day} ${_months[d.month - 1]} ${d.year}';
}

/// "Today", "Yesterday", or "28 Nov" / "28 Nov 2024" for gallery section headers.
String dayLabel(int ms, {DateTime? now}) {
  final n = now ?? DateTime.now();
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final a = DateTime(d.year, d.month, d.day);
  final t = DateTime(n.year, n.month, n.day);
  final diff = t.difference(a).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  return d.year == n.year ? '${d.day} ${_months[d.month - 1]}' : fmtDate(ms);
}

/// Total duration as "3.1 h" / "42 min" / "0:20" style for the Videos tile.
String fmtTotalDur(int ms) {
  if (ms <= 0) return 'no clips yet';
  final h = ms / 3600000;
  if (h >= 1) return '${h.toStringAsFixed(1)} h';
  final m = ms / 60000;
  if (m >= 1) return '${m.round()} min';
  return '${(ms / 1000).round()} s';
}
