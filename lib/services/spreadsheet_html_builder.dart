/// HTML generation for the in-app spreadsheet viewer
/// (SpreadsheetViewerScreen).
///
/// XLSX/XLS/ODS documents are rendered by SheetJS (bundled at
/// `assets/js/xlsx.full.min.js`); CSV is parsed in Dart. Both paths emit a
/// standalone HTML document that the screen writes to a temp file and loads
/// via `WebViewController.loadFile`.
library;

/// Rows beyond this are not rendered (keeps the WebView responsive).
const int maxSheetRows = 5000;

String escapeHtml(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// Legacy single-row splitter (kept for existing callers/tests).
List<String> parseCsvRow(String row) {
  final cells = <String>[];
  final buf = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < row.length; i++) {
    final c = row[i];
    if (c == '"') {
      inQuotes = !inQuotes;
    } else if (c == ',' && !inQuotes) {
      cells.add(buf.toString());
      buf.clear();
    } else {
      buf.write(c);
    }
  }
  cells.add(buf.toString());
  return cells;
}

/// Picks the most frequent of , ; tab | on the first non-empty line.
String detectCsvDelimiter(String raw) {
  final first = raw
      .split('\n')
      .firstWhere((l) => l.trim().isNotEmpty, orElse: () => '');
  var best = ',';
  var bestCount = 0;
  for (final d in [',', ';', '\t', '|']) {
    final n = d.allMatches(first).length;
    if (n > bestCount) {
      best = d;
      bestCount = n;
    }
  }
  return best;
}

/// RFC-4180-style CSV parser: quoted fields, `""` escapes, embedded
/// newlines, CRLF/CR/LF row endings, BOM stripping. Blank rows are dropped.
List<List<String>> parseCsv(String raw, {String? delimiter}) {
  if (raw.startsWith('\uFEFF')) raw = raw.substring(1);
  final delim = delimiter ?? detectCsvDelimiter(raw);
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var inQuotes = false;
  for (var i = 0; i < raw.length; i++) {
    final c = raw[i];
    if (inQuotes) {
      if (c == '"') {
        if (i + 1 < raw.length && raw[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        cell.write(c);
      }
    } else if (c == '"') {
      inQuotes = true;
    } else if (c == delim) {
      row.add(cell.toString());
      cell.clear();
    } else if (c == '\n' || c == '\r') {
      if (c == '\r' && i + 1 < raw.length && raw[i + 1] == '\n') i++;
      row.add(cell.toString());
      cell.clear();
      rows.add(row);
      row = <String>[];
    } else {
      cell.write(c);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    rows.add(row);
  }
  return rows.where((r) => r.any((c) => c.trim().isNotEmpty)).toList();
}

const String _css = '''
  body { font-family: monospace; font-size: 12px;
         background: #ffffff; color: #000000; margin: 0; }
  #msg, #note { padding: 8px 12px; color: #333; }
  #note { background: #fff8e1; border-bottom: 1px solid #e6d9a8; }
  .sheet-tabs { display:flex; flex-wrap:wrap; gap:4px;
                padding: 6px 8px; background:#f5f5f5; border-bottom: 1px solid #ccc; }
  .sheet-tab  { padding: 4px 10px; border-radius: 4px; cursor: pointer;
                background:#e0e0e0; color:#333; border:none; font-size:12px; }
  .sheet-tab.active { background:#61afef; color:#fff; }
  .tbl-wrap { overflow:auto; max-height: calc(100vh - 60px); }
  table { border-collapse: collapse; width: max-content; }
  th, td { border: 1px solid #ccc; padding: 4px 8px;
           white-space: nowrap; min-width: 60px; color:#000; }
  tr:first-child td, th { background:#f0f0f0; font-weight:600;
                          position:sticky; top:0; z-index:1; }
  tr:nth-child(even) td { background:#f9f9f9; }
  tr:first-child td { background:#f0f0f0; }
''';

String wrapSheetHtml(String body, {String note = ''}) =>
    '''<!DOCTYPE html>
<html>
<head>
<meta http-equiv="Content-Security-Policy" content="default-src 'self'; script-src 'self' 'unsafe-inline'">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<style>$_css</style>
</head>
<body>${note.isEmpty ? '' : '<div id="note">${escapeHtml(note)}</div>'}<div class="tbl-wrap">$body</div></body>
</html>''';

String buildCsvViewerHtml(String raw) {
  final all = parseCsv(raw);
  final rows = all.take(maxSheetRows);
  final tableRows = rows
      .map(
        (r) => '<tr>${r.map((c) => '<td>${escapeHtml(c)}</td>').join()}</tr>',
      )
      .join('\n');
  final note = all.length > maxSheetRows
      ? 'Showing first $maxSheetRows of ${all.length} rows'
      : '';
  return wrapSheetHtml('<table>$tableRows</table>', note: note);
}

/// XLSX/XLS/ODS viewer. DOM elements come BEFORE the scripts (the old
/// version ran the script first, so getElementById returned null and the
/// viewer always failed).
String buildSheetJsViewerHtml({
  required String sheetJsSource,
  required String base64Bytes,
}) {
  // A literal "</script" inside inlined JS would end the block early.
  // Unlike an assert, this also protects release builds.
  final safeJs = sheetJsSource.replaceAll('</script', r'<\/script');
  return '''<!DOCTYPE html>
<html>
<head>
<meta http-equiv="Content-Security-Policy" content="default-src 'self'; script-src 'self' 'unsafe-inline'">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<style>$_css</style>
</head>
<body>
<div id="msg">Loading spreadsheet…</div>
<div class="sheet-tabs" id="tabs" style="display:none"></div>
<div id="note" style="display:none"></div>
<div id="tbl-wrap" class="tbl-wrap" style="display:none"></div>
<script>
$safeJs
</script>
<script>
var B64 = "$base64Bytes";
var MAX_ROWS = $maxSheetRows;

function b64ToUint8(b){
  var bin = atob(b), buf = new Uint8Array(bin.length);
  for (var i = 0; i < bin.length; i++) buf[i] = bin.charCodeAt(i);
  return buf;
}

function visibleNames(wb){
  var meta = (wb.Workbook && wb.Workbook.Sheets) || [];
  var out = wb.SheetNames.filter(function(n, i){
    return !(meta[i] && meta[i].Hidden);
  });
  return out.length ? out : wb.SheetNames;
}

function renderSheet(wb, name){
  var ws = wb.Sheets[name];
  var wrap = document.getElementById("tbl-wrap");
  var note = document.getElementById("note");
  note.style.display = "none";
  if (!ws || !ws["!ref"]) {
    wrap.innerHTML = "<p style='padding:16px'>Empty sheet</p>";
    return;
  }
  var ref = XLSX.utils.decode_range(ws["!ref"]);
  if (ref.e.r >= MAX_ROWS) {
    ws = Object.assign({}, ws);
    ws["!ref"] = XLSX.utils.encode_range(
      {s: ref.s, e: {r: MAX_ROWS - 1, c: ref.e.c}});
    note.textContent = "Showing first " + MAX_ROWS + " of " + (ref.e.r + 1) + " rows";
    note.style.display = "block";
  }
  wrap.innerHTML = XLSX.utils.sheet_to_html(ws, {editable: false});
}

function buildTabs(wb, names, active){
  var tabs = document.getElementById("tabs");
  tabs.innerHTML = "";
  names.forEach(function(n){
    var btn = document.createElement("button");
    btn.className = "sheet-tab" + (n === active ? " active" : "");
    btn.textContent = n;
    btn.onclick = function(){
      renderSheet(wb, n);
      tabs.querySelectorAll(".sheet-tab").forEach(function(b){
        b.classList.remove("active");
      });
      btn.classList.add("active");
    };
    tabs.appendChild(btn);
  });
}

try {
  var wb = XLSX.read(b64ToUint8(B64), {type: "array"});
  var names = visibleNames(wb);
  document.getElementById("msg").style.display = "none";
  document.getElementById("tabs").style.display = "flex";
  document.getElementById("tbl-wrap").style.display = "block";
  buildTabs(wb, names, names[0]);
  renderSheet(wb, names[0]);
} catch (e) {
  document.getElementById("msg").textContent = "Error: " + e;
}
</script>
</body></html>''';
}
