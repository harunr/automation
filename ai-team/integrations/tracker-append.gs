/**
 * Webtricker AI team <-> Google Sheets tracker.
 *
 * Setup (once, in the tracker sheet itself):
 * 1. Open the tracker sheet > Extensions > Apps Script. Paste this whole file, Save.
 * 2. Project Settings (gear) > Script properties > Add: TRACKER_SECRET = a long random string.
 *    Put the same string in ai-team\config\.env as TRACKER_WEBHOOK_SECRET.
 * 3. Deploy > New deployment > type Web app. Execute as: Me. Who has access: Anyone. Deploy, allow access.
 *    Copy the Web app URL into ai-team\config\.env as TRACKER_WEBHOOK_URL.
 * After pasting a NEW version of this file: Deploy > Manage deployments > (pencil) Edit > Version: New version >
 * Deploy. The URL stays the same.
 *
 * Optional: Script properties > TRACKER_SHEET_ID = the tracker's id (from its URL) if this script is not
 * bound to the tracker sheet (a standalone project in Drive). Without it the script uses its own sheet.
 * Optional: TRACKER_EDIT_TABS = a comma list that narrows which of your tabs the app may update (default: EDIT_TABS).
 *
 * What it does:
 * - append: adds new rows at the bottom of its own three tabs "AI Outreach Log", "AI Decisions", "AI Daily KPIs".
 * - read: returns the rows of the tabs in READ_TABS (Plan_3_6M, Weekly_KPI, Dashboard, Leads_Final). Changes nothing.
 *   With columns: [names] it returns only those columns (by header name), up to 3000 rows.
 * - schema: returns each tab's name and header row, so the app can propose a column mapping. Changes nothing.
 * - update: changes that the app sends after you approved its mapping (Settings > Tracker): it finds the row by
 *   the given columns (for example Email), writes only the listed columns that exist in the header, and adds a row
 *   only where the change says so. It never deletes or moves a row, never writes the header row, never overwrites
 *   a cell that holds a formula, and only works on EDIT_TABS. Every written cell is logged in "AI Change Log"
 *   (old and new value), so it can be undone.
 * - undo: puts back the old value of each cell of one batch, if nobody changed that cell since.
 */
var READ_TABS = ['Plan_3_6M', 'Weekly_KPI', 'Dashboard', 'Leads_Final'];
var EDIT_TABS = ['Outreach_Log', 'Leads_Final', 'Send_Queue', 'Replies_To_Handle', 'Applications', 'Content_Calendar',
  'LinkedIn_Requests', 'Weekly_KPI', 'Plan_3_6M', 'SEO_Client_Work', 'Client_Hunt'];
var LOG_TAB = 'AI Change Log';
var LOG_HEADER = ['Batch', 'Time', 'Tab', 'Row', 'Match', 'Column', 'Old', 'New', 'Status', 'Source'];
var TABS = {
  'AI Outreach Log': ['Date', 'Name', 'Email', 'Step', 'Status', 'Logged at'],
  'AI Decisions': ['Date', 'Decision', 'Why', 'Logged at'],
  'AI Daily KPIs': ['Date', 'Emails sent', 'LinkedIn requests', 'LinkedIn posts', 'Job applications',
    'Replies', 'Positive replies', 'Calls booked', 'Notes', 'Logged at']
};

function doPost(e) {
  var lock = LockService.getScriptLock();
  lock.waitLock(20000);
  try {
    var body = JSON.parse(e.postData.contents);
    var secret = PropertiesService.getScriptProperties().getProperty('TRACKER_SECRET');
    if (!secret || body.secret !== secret) return out_({ ok: false, error: 'bad secret' });
    if (body.action === 'read') return read_(body.tab, body.columns);
    if (body.action === 'schema') return schema_();
    if (body.action === 'update') return update_(body.batch, body.changes || []);
    if (body.action === 'undo') return undo_(body.batch);
    var header = TABS[body.tab];
    if (!header) return out_({ ok: false, error: 'unknown tab' });
    var rows = (body.rows || []).slice(0, 500);
    if (!rows.length) return out_({ ok: true, added: 0 });
    var ss = book_();
    var sh = ss.getSheetByName(body.tab);
    if (!sh) {
      sh = ss.insertSheet(body.tab);
      sh.getRange(1, 1, 1, header.length).setValues([header]).setFontWeight('bold');
      sh.setFrozenRows(1);
    }
    var now = Utilities.formatDate(new Date(), 'Asia/Dhaka', 'yyyy-MM-dd HH:mm');
    var values = rows.map(function (r) {
      var row = [];
      for (var i = 0; i < header.length - 1; i++) row.push(safe_(r[i]));
      row.push(now);
      return row;
    });
    sh.getRange(sh.getLastRow() + 1, 1, values.length, header.length).setValues(values);
    return out_({ ok: true, added: values.length });
  } catch (err) {
    return out_({ ok: false, error: String(err) });
  } finally {
    lock.releaseLock();
  }
}

// Each tab's name, last row and header row (row 1, first 40 columns). Read-only.
function schema_() {
  var tabs = book_().getSheets().map(function (sh) {
    var cols = Math.min(sh.getLastColumn(), 40);
    var header = cols > 0 ? sh.getRange(1, 1, 1, cols).getDisplayValues()[0] : [];
    return { tab: sh.getName(), rows: sh.getLastRow(), header: header, editable: editTabs_().indexOf(sh.getName()) >= 0 };
  });
  return out_({ ok: true, tabs: tabs });
}

function editTabs_() {
  var p = PropertiesService.getScriptProperties().getProperty('TRACKER_EDIT_TABS');
  if (!p) return EDIT_TABS;
  var want = p.split(',').map(function (x) { return x.trim(); });
  return EDIT_TABS.filter(function (t) { return want.indexOf(t) >= 0; });
}

// Cell values as text: dates as yyyy-MM-dd (Dhaka), so "2026-12-22" matches a date cell.
function str_(v) {
  if (v === null || v === undefined) return '';
  if (Object.prototype.toString.call(v) === '[object Date]') return Utilities.formatDate(v, 'Asia/Dhaka', 'yyyy-MM-dd');
  return String(v);
}
function norm_(v) { return str_(v).trim().toLowerCase(); }

// "6-12 Dec", "28 Dec-3 Jan", "1-5 Dec 2026": true when the yyyy-MM-dd date falls inside.
var MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
function inRange_(cell, iso) {
  var m = String(cell).toLowerCase().match(/(\d{1,2})\s*([a-z]{3})?[a-z]*\s*[-\u2013]\s*(\d{1,2})\s*([a-z]{3})[a-z]*\s*(\d{4})?/);
  if (!m) return false;
  var d = iso.split('-'), y = +d[0], target = new Date(y, +d[1] - 1, +d[2]).getTime();
  var m2 = MONTHS.indexOf(m[4]); var m1 = m[2] ? MONTHS.indexOf(m[2]) : m2;
  if (m1 < 0 || m2 < 0) return false;
  var y2 = m[5] ? +m[5] : y, y1 = (m1 > m2) ? y2 - 1 : y2;
  if (!m[5] && m1 > m2 && +d[1] - 1 === m1) { y1 = y; y2 = y + 1; }
  var a = new Date(y1, m1, +m[1]).getTime(), b = new Date(y2, m2, +m[3]).getTime();
  return target >= a && target <= b;
}

function findRow_(values, header, match) {
  var cols = Object.keys(match);
  var idx = cols.map(function (c) { return header.indexOf(c); });
  if (idx.indexOf(-1) >= 0) return { error: 'column not found: ' + cols[idx.indexOf(-1)] };
  for (var r = 1; r < values.length; r++) {
    var ok = true;
    for (var i = 0; i < cols.length && ok; i++) {
      var want = String(match[cols[i]]);
      if (want.indexOf('~in:') === 0) ok = inRange_(values[r][idx[i]], want.slice(4));
      else ok = norm_(values[r][idx[i]]) === norm_(want);
    }
    if (ok) return { row: r + 1 };
  }
  return { row: 0 };
}

function logSheet_(ss) {
  var sh = ss.getSheetByName(LOG_TAB);
  if (!sh) {
    sh = ss.insertSheet(LOG_TAB);
    sh.getRange(1, 1, 1, LOG_HEADER.length).setValues([LOG_HEADER]).setFontWeight('bold');
    sh.setFrozenRows(1);
  }
  return sh;
}

// changes: [{ tab, mode: update | append_if_missing | add, match: {Column: value}, set: {Column: value},
//             lookup: { tab, match: {Column: value}, get: {field: Column} }, if_not_found: { match, set, skip }, source }]
// Values may hold {field} or {field|fallback} placeholders filled from the lookup (for example {ID} from Leads_Final).
// mode update: only an existing row changes. append_if_missing: adds a row when none matches. add: adds numbers.
// append_only: adds a row when none matches and never changes a row that is already there (new leads).
function update_(batch, changes) {
  if (!/^[A-Za-z0-9-]{6,40}$/.test(String(batch || ''))) return out_({ ok: false, error: 'bad batch id' });
  var ss = book_(), log = logSheet_(ss), now = Utilities.formatDate(new Date(), 'Asia/Dhaka', 'yyyy-MM-dd HH:mm');
  var allowed = editTabs_(), results = [], logRows = [], cache = {};
  function data(tab) {
    if (!cache[tab]) {
      var sh = ss.getSheetByName(tab);
      if (!sh) return null;
      var v = sh.getDataRange().getValues();
      cache[tab] = { sh: sh, values: v, header: v[0].map(function (h) { return String(h).trim(); }) };
    }
    return cache[tab];
  }
  changes.slice(0, 200).forEach(function (c, n) {
    try {
      if (allowed.indexOf(c.tab) < 0) { results.push({ n: n, status: 'tab not editable' }); return; }
      var d = data(c.tab);
      if (!d) { results.push({ n: n, status: 'tab not found' }); return; }
      var fill = {}, found0 = false;
      // A lookup with an empty value (for example no email) finds nothing, instead of the first empty row.
      var lookupEmpty = c.lookup && Object.keys(c.lookup.match || {}).some(function (k) { return String(c.lookup.match[k]).trim() === ''; });
      if (c.lookup && c.lookup.tab && !lookupEmpty) {
        var ld = data(c.lookup.tab);
        if (ld) {
          var lr = findRow_(ld.values, ld.header, c.lookup.match || {});
          if (lr.row) {
            found0 = true;
            Object.keys(c.lookup.get || {}).forEach(function (f) {
              var ci = ld.header.indexOf(c.lookup.get[f]); if (ci >= 0) fill[f] = str_(ld.values[lr.row - 1][ci]);
            });
          }
        }
      }
      // {Field} or {Field|fallback}: filled from the lookup row; the fallback (or nothing) when it has no value.
      var sub = function (v) {
        return String(v).replace(/\{([A-Za-z_]+)(?:\|([^{}]*))?\}/g, function (m, k, fb) {
          return (fill[k] !== undefined && fill[k] !== '') ? fill[k] : (fb !== undefined ? fb : '');
        });
      };
      var srcMatch = c.match || {}, srcSet = c.set || {};
      // A lookup that finds no row can switch to other match/set values (for example a new lead not in Leads_Final).
      if (c.lookup && !found0 && c.if_not_found) {
        if (c.if_not_found.match) srcMatch = c.if_not_found.match;
        if (c.if_not_found.set) { srcSet = {}; Object.keys(c.set || {}).forEach(function (k) { srcSet[k] = c.set[k]; });
          Object.keys(c.if_not_found.set).forEach(function (k) { srcSet[k] = c.if_not_found.set[k]; }); }
        if (c.if_not_found.skip) { results.push({ n: n, status: 'skipped: not in ' + c.lookup.tab }); return; }
      }
      var match = {}; Object.keys(srcMatch).forEach(function (k) { match[k] = sub(srcMatch[k]); });
      var set = {}; Object.keys(srcSet).forEach(function (k) { if (d.header.indexOf(k) >= 0) set[k] = sub(srcSet[k]); });
      var found = Object.keys(match).length ? findRow_(d.values, d.header, match) : { row: 0 };
      if (found.error) { results.push({ n: n, status: found.error }); return; }
      var matchText = Object.keys(match).map(function (k) { return k + '=' + match[k]; }).join('; ');
      if (!found.row) {
        if (c.mode !== 'append_if_missing' && c.mode !== 'append_only') { results.push({ n: n, status: 'no matching row' }); return; }
        var row = d.header.map(function (h) { return set[h] !== undefined ? safe_(set[h]) : (match[h] !== undefined && String(match[h]).indexOf('~in:') !== 0 ? safe_(match[h]) : ''); });
        var at = d.sh.getLastRow() + 1;
        d.sh.getRange(at, 1, 1, row.length).setValues([row]);
        d.values.push(row);
        logRows.push([batch, now, c.tab, at, matchText, '(new row)', '', row.filter(String).join(' | ').slice(0, 300), 'appended', c.source || '']);
        results.push({ n: n, status: 'appended', row: at });
        return;
      }
      if (c.mode === 'append_only') { results.push({ n: n, status: 'already there', row: found.row }); return; }
      var r = found.row, wrote = 0;
      Object.keys(set).forEach(function (col) {
        var ci = d.header.indexOf(col), cell = d.sh.getRange(r, ci + 1);
        if (cell.getFormula()) { logRows.push([batch, now, c.tab, r, matchText, col, '', set[col], 'skipped: formula', c.source || '']); return; }
        var old = d.values[r - 1][ci], val = set[col];
        if (c.mode === 'add') {
          var add = Number(val); if (!isFinite(add) || add === 0) return;
          var base = Number(old); if (old !== '' && !isFinite(base)) { logRows.push([batch, now, c.tab, r, matchText, col, str_(old), val, 'skipped: not a number', c.source || '']); return; }
          val = (old === '' ? 0 : base) + add;
        }
        if (norm_(old) === norm_(val)) return;
        cell.setValue(typeof val === 'number' ? val : safe_(val));
        d.values[r - 1][ci] = val;
        logRows.push([batch, now, c.tab, r, matchText, col, str_(old), String(val), 'updated', c.source || '']);
        wrote++;
      });
      results.push({ n: n, status: wrote ? 'updated' : 'unchanged', row: r });
    } catch (err) { results.push({ n: n, status: 'error: ' + String(err).slice(0, 200) }); }
  });
  if (logRows.length) log.getRange(log.getLastRow() + 1, 1, logRows.length, LOG_HEADER.length).setValues(logRows.map(function (x) { return x.map(function (v) { return typeof v === 'number' ? v : safe_(v); }); }));
  return out_({ ok: true, batch: batch, results: results, logged: logRows.length });
}

// Puts back the old value of each cell this batch updated, when the cell still holds the batch's new value.
// Rows the batch added are not removed (rows are never deleted); their row numbers are in the log.
function undo_(batch) {
  if (!/^[A-Za-z0-9-]{6,40}$/.test(String(batch || ''))) return out_({ ok: false, error: 'bad batch id' });
  var ss = book_(), log = logSheet_(ss), now = Utilities.formatDate(new Date(), 'Asia/Dhaka', 'yyyy-MM-dd HH:mm');
  var rows = log.getDataRange().getValues(), restored = 0, kept = 0, added = [], out = [];
  for (var i = rows.length - 1; i >= 1; i--) {
    var x = rows[i];
    if (String(x[0]) !== String(batch)) continue;
    if (x[8] === 'appended') { added.push(x[2] + ' row ' + x[3]); continue; }
    if (x[8] !== 'updated') continue;
    var sh = ss.getSheetByName(String(x[2])); if (!sh) continue;
    var header = sh.getRange(1, 1, 1, sh.getLastColumn()).getValues()[0].map(function (h) { return String(h).trim(); });
    var ci = header.indexOf(String(x[5])); if (ci < 0) continue;
    var cell = sh.getRange(Number(x[3]), ci + 1);
    if (norm_(cell.getValue()) !== norm_(x[7])) { kept++; out.push([batch, now, x[2], x[3], x[4], x[5], str_(x[7]), str_(cell.getValue()), 'undo skipped: changed since', 'undo']); continue; }
    cell.setValue(str_(x[6]) === '' ? '' : safe_(str_(x[6])));
    restored++;
    out.push([batch, now, x[2], x[3], x[4], x[5], str_(x[7]), str_(x[6]), 'undone', 'undo']);
  }
  if (out.length) log.getRange(log.getLastRow() + 1, 1, out.length, LOG_HEADER.length).setValues(out.map(function (r) { return r.map(function (v) { return typeof v === 'number' ? v : safe_(v); }); }));
  return out_({ ok: true, restored: restored, changed_since: kept, rows_added_not_removed: added });
}

function book_() {
  var id = PropertiesService.getScriptProperties().getProperty('TRACKER_SHEET_ID');
  return id ? SpreadsheetApp.openById(id) : SpreadsheetApp.getActiveSpreadsheet();
}

// Rows of one allowed tab as text (first 300 rows, 12 columns), or only the named columns (up to 3000 rows).
// Read-only.
function read_(tab, columns) {
  if (READ_TABS.indexOf(tab) < 0) return out_({ ok: false, error: 'tab not readable' });
  var sh = book_().getSheetByName(tab);
  if (!sh) return out_({ ok: false, error: 'tab not found: ' + tab });
  if (columns && columns.length) {
    var last = Math.min(sh.getLastRow(), 3000), width = sh.getLastColumn();
    if (last < 1 || width < 1) return out_({ ok: true, tab: tab, rows: [] });
    var all = sh.getRange(1, 1, last, width).getDisplayValues();
    var idx = columns.slice(0, 20).map(function (c) { return all[0].indexOf(String(c)); });
    return out_({ ok: true, tab: tab, rows: all.map(function (r) { return idx.map(function (i) { return i >= 0 ? r[i] : ''; }); }) });
  }
  var rows = Math.min(sh.getLastRow(), 300), cols = Math.min(sh.getLastColumn(), 12);
  if (rows < 1 || cols < 1) return out_({ ok: true, tab: tab, rows: [] });
  return out_({ ok: true, tab: tab, rows: sh.getRange(1, 1, rows, cols).getDisplayValues() });
}

// Text only: a value that starts with = + - @ is stored as text, not run as a formula.
function safe_(v) {
  if (v === null || v === undefined) return '';
  var s = String(v).slice(0, 2000);
  return /^[=+\-@]/.test(s) ? "'" + s : s;
}

function out_(o) {
  return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON);
}
