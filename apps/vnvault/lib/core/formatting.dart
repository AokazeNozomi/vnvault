/// Pure formatting helpers shared across Downloads and Settings views.
library;

String sizeLabel(Object? value, {String unknown = 'Unknown'}) {
  if (value is! num || value < 0) return unknown;
  if (value < 1024) return '$value B';
  final (divisor, unit) = switch (value) {
    >= 1099511627776 => (1099511627776, 'TiB'),
    >= 1073741824 => (1073741824, 'GiB'),
    >= 1048576 => (1048576, 'MiB'),
    _ => (1024, 'KiB'),
  };
  return '${(value / divisor).toStringAsFixed(1)} $unit';
}

String localTime(String instant) {
  final time = DateTime.tryParse(instant)?.toLocal();
  return time == null ? '' : time.toString().split('.').first;
}
