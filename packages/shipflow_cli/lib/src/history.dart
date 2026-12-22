import 'dart:convert';
import 'dart:math';

import 'result.dart';
import 'stats.dart';

/// One line of `history.jsonl`: medians for a commit on main.
String historyEntry(BenchResult result, {required String commit}) =>
    jsonEncode({
      'commit': commit,
      'apk_bytes': result.head.apkBytes,
      'ms': {
        for (final MapEntry(:key, :value) in result.head.samples.entries)
          key: median(value),
      },
    });

/// Draws the last [limit] entries of a history file as an SVG line chart.
String historyChart(String jsonl, {int limit = 50}) {
  final all = [
    for (final line in const LineSplitter().convert(jsonl))
      if (line.trim().isNotEmpty) jsonDecode(line) as Map<String, dynamic>,
  ];
  final entries = all.sublist(max(0, all.length - limit));
  final metrics = {
    for (final e in entries) ...(e['ms'] as Map<String, dynamic>).keys,
  }.toList();

  const width = 760,
      height = 300,
      left = 56,
      right = 150,
      top = 40,
      bottom = 36;
  const plotWidth = width - left - right, plotHeight = height - top - bottom;
  const colors = ['#2a78d6', '#d9622b', '#1f9d6b', '#9a55c7', '#b8860b'];

  final values = [
    for (final e in entries)
      for (final v in (e['ms'] as Map<String, dynamic>).values)
        (v as num).toDouble(),
  ];
  final step = _niceStep(values.isEmpty ? 1 : values.reduce(max) / 4);
  final ceiling = step * 4;

  double x(int i) =>
      left + (entries.length < 2 ? 0 : plotWidth * i / (entries.length - 1));
  double y(double v) => top + plotHeight * (1 - v / ceiling);
  String f(double v) => v.toStringAsFixed(1);

  final svg = StringBuffer()
    ..writeln(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 $width $height" '
      'font-family="system-ui, sans-serif" font-size="12">',
    )
    ..writeln('<rect width="$width" height="$height" fill="#ffffff"/>')
    ..writeln(
      '<text x="$left" y="22" font-size="14" font-weight="600" fill="#1f2328">'
      'Median time to first frame on main (ms)</text>',
    );
  for (var i = 0; i <= 4; i++) {
    final v = step * i;
    svg
      ..writeln(
        '<line x1="$left" x2="${left + plotWidth}" y1="${f(y(v))}" '
        'y2="${f(y(v))}" stroke="#e4e7eb"/>',
      )
      ..writeln(
        '<text x="${left - 8}" y="${f(y(v) + 4)}" text-anchor="end" '
        'fill="#59636e">${v.toStringAsFixed(0)}</text>',
      );
  }

  final labels = <({double y, String text, String color})>[];
  for (final (m, metric) in metrics.indexed) {
    final color = colors[m % colors.length];
    final points = <String>[];
    double? last;
    for (final (i, e) in entries.indexed) {
      final v = (e['ms'] as Map<String, dynamic>)[metric] as num?;
      if (v == null) continue;
      last = v.toDouble();
      points.add('${f(x(i))},${f(y(last))}');
      svg.writeln(
        '<circle cx="${f(x(i))}" cy="${f(y(last))}" r="2.5" fill="$color"/>',
      );
    }
    svg.writeln(
      '<polyline points="${points.join(' ')}" fill="none" stroke="$color" '
      'stroke-width="2"/>',
    );
    labels.add((
      y: y(last!),
      text: '$metric ${last.toStringAsFixed(0)}',
      color: color,
    ));
  }

  // Push labels up from the axis so close lines stay readable.
  labels.sort((a, b) => b.y.compareTo(a.y));
  var limitY = double.infinity;
  for (final label in labels) {
    final at = min(label.y, limitY - 15);
    limitY = at;
    svg.writeln(
      '<text x="${left + plotWidth + 10}" y="${f(at + 4)}" '
      'fill="${label.color}">${const HtmlEscape().convert(label.text)}</text>',
    );
  }
  svg
    ..writeln(
      '<text x="$left" y="${height - 12}" fill="#59636e">'
      'last ${entries.length} commits, newest on the right</text>',
    )
    ..writeln('</svg>');
  return svg.toString();
}

/// Rounds [raw] up to 1, 2 or 5 times a power of ten.
double _niceStep(double raw) {
  final power = pow(10, (log(max(raw, 1)) / ln10).floor()).toDouble();
  return [1, 2, 5, 10].map((m) => m * power).firstWhere((s) => s >= raw);
}
