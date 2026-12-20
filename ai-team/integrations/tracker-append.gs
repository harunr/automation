/**
 * Webtricker AI team -> Google Sheets tracker (append only).
 *
 * Setup (once, in the tracker sheet itself):
 * 1. Open the tracker sheet > Extensions > Apps Script. Paste this whole file, Save.
 * 2. Project Settings (gear) > Script properties > Add: TRACKER_SECRET = a long random string.
 *    Put the same string in ai-team\config\.env as TRACKER_WEBHOOK_SECRET.
 * 3. Deploy > New deployment > type Web app. Execute as: Me. Who has access: Anyone. Deploy, allow access.
 *    Copy the Web app URL into ai-team\config\.env as TRACKER_WEBHOOK_URL.
 *
 * What it does: adds new rows at the bottom of three tabs it creates if they are missing:
 * "AI Outreach Log", "AI Decisions", "AI Daily KPIs". It never edits, moves or deletes an existing row,
 * and it never touches your other tabs.
 */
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
    var header = TABS[body.tab];
    if (!header) return out_({ ok: false, error: 'unknown tab' });
    var rows = (body.rows || []).slice(0, 500);
    if (!rows.length) return out_({ ok: true, added: 0 });
    var ss = SpreadsheetApp.getActiveSpreadsheet();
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

// Text only: a value that starts with = + - @ is stored as text, not run as a formula.
function safe_(v) {
  if (v === null || v === undefined) return '';
  var s = String(v).slice(0, 2000);
  return /^[=+\-@]/.test(s) ? "'" + s : s;
}

function out_(o) {
  return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON);
}
