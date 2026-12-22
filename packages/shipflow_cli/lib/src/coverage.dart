/// Line coverage (0 to 1) from an lcov report.
double lineCoverage(String lcov) {
  var found = 0, hit = 0;
  for (final line in lcov.split('\n')) {
    if (line.startsWith('LF:')) found += int.parse(line.substring(3).trim());
    if (line.startsWith('LH:')) hit += int.parse(line.substring(3).trim());
  }
  if (found == 0) throw const FormatException('lcov report has no lines');
  return hit / found;
}
