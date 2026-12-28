import QtQuick
import QtQuick.Controls as QQC
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Bar icon + the panel where things are decided: accept, ask the agent, or ignore for now.
// Everything else (details, the log, clean up, what is busy) is in the window, Details.qml.
// The checks run in systemd timers (~/.local/bin/omarchy-housekeeping); this file only reads
// report.json and starts actions.
Panel {
  id: root
  moduleName: "io.github.tonciz.housekeeping"
  ipcTarget: "io.github.tonciz.housekeeping.panel"

  readonly property string home: Quickshell.env("HOME")
  readonly property string stateHome: Quickshell.env("XDG_STATE_HOME") || (home + "/.local/state")
  readonly property string tool: home + "/.local/bin/omarchy-housekeeping"
  readonly property string reportPath: stateHome + "/omarchy-housekeeping/report.json"
  // The installer shipped with the public plugin; empty where the checker is set up by hand.
  readonly property string setupScript: String(Qt.resolvedUrl("install.sh")).replace(/^file:\/\//, "")
  readonly property bool needsSetup: !report && !reportBroken && setupScript !== ""
  // Set when Set up is pressed; the button stays, so a cancelled install can be retried.
  property bool setupStarted: false

  property var report: null
  property bool reportBroken: false
  property string armedKey: ""
  // What the armed press showed: "12@rev 13@rev". The second press acts on exactly these, and only
  // if the list still matches; a refresh or an agent reply in between asks again.
  property string armedRefs: ""
  property bool checking: false
  property string status: ""
  property bool statusBad: false
  property int undoIssue: 0
  property string undoTitle: ""
  property real now: Date.now() / 1000
  property string cursorKey: ""
  property var picks: ({})

  readonly property var findings: report && report.findings ? report.findings : []
  // One card per event: startup changes that the same check found belong together.
  readonly property var groups: {
    var out = [], at = {}
    findings.forEach(function(f) {
      if (f.group && at[f.group]) { at[f.group].items.push(f); return }
      var c = Object.assign({}, f, { items: [f] })
      if (f.group) at[f.group] = c
      out.push(c)
    })
    out.forEach(function(c) {
      c.can_accept = c.items.every(function(f) { return f.can_accept })
      if (c.items.length > 1) c.can_later = false
    })
    return out
  }
  // The panel holds a few cards; the rest are one row that opens the window.
  readonly property int maxCards: 4
  readonly property var cards: groups.slice(0, maxCards)
  readonly property int maxLines: 8  // of a grouped card; a longer one is accepted in the window, where all are listed
  readonly property bool hasAgent: !!(report && report.agent)
  readonly property bool busy: runner.running
  readonly property var reclaim: report && report.reclaim ? report.reclaim : []
  readonly property var chosen: reclaim.filter(function(x) { return root.picked(x) })
  readonly property real chosenSize: chosen.reduce(function(a, x) { return a + Number(x.size || 0) }, 0)
  readonly property bool chosenSudo: chosen.some(function(x) { return !!x.sudo })
  readonly property var lastClean: report && report.last_clean ? report.last_clean : null
  readonly property bool cleanFailed: !!(root.lastClean && root.lastClean.left > 0)
  readonly property int warnCount: groups.length
  readonly property string level: report ? String(report.level) : "none"

  // The face on the icon, in the bar and in the panel: "ok" smiles, "warn" looks at you,
  // "alert" is angry, "asleep" has its eyes closed.
  readonly property string mood: {
    if (reportBroken) return "warn"  // it can't tell, so it must not smile
    if (level === "none") return "asleep"  // not set up, or no check has finished yet
    return level === "alert" || level === "warn" ? level : "ok"
  }

  readonly property color fg: root.bar ? root.bar.foreground : Commons.Color.foreground
  // Faded foreground rather than darker, so it reads on light themes too.
  readonly property color dim: Qt.rgba(fg.r, fg.g, fg.b, 0.75)
  readonly property color faint: Qt.rgba(fg.r, fg.g, fg.b, 0.06)
  readonly property color hoverFill: Qt.rgba(fg.r, fg.g, fg.b, 0.11)
  readonly property string fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
  readonly property color levelTint: reportBroken ? Commons.Color.warning
    : level === "alert" ? Commons.Color.urgent
    : level === "warn" ? Commons.Color.warning : Commons.Color.accent

  readonly property var space: report && report.space ? report.space : []
  readonly property var sectionOrder: ["Load", "Left running", "Services", "Disk", "Logs", "Network", "Autostart", "Security", "Housekeeping"]
  readonly property var sectionIcons: ({
    "Load": "󰓅", "Left running": "󰊠", "Services": "󱑠", "Disk": "󰋊", "Logs": "󰪷",
    "Network": "󰌗", "Autostart": "󱓞", "Security": "󰕥", "Housekeeping": "󱦡"
  })
  // Every place the keyboard cursor can stop, in reading order: each one is a visible
  // control that does something, so Tab and the arrows reach every button.
  readonly property var stops: {
    if (needsSetup) return ["btn|setup"]
    var s = []
    cards.forEach(function(f) {
      s.push("open|" + f.issue)
      if (root.fixOf(f)) s.push("fix|" + f.issue)
      if (hasAgent) s.push("ask|" + f.issue)
      if (f.can_later) s.push("later|" + f.issue)
      if (root.canMine(f)) s.push("accept|" + f.issue)
    })
    if (groups.length > cards.length) s.push("row|more")
    if (reclaim.length) s.push("row|clean")
    if (undoIssue) s.push("undo")
    s.push("btn|details", "btn|check")
    return s.filter(function(k, i) { return s.indexOf(k) === i })
  }
  // The stops as they were, so when an action removes the cursor's row (a whole card at once)
  // it lands on the next control that is still there, else the nearest one before it.
  property var lastStops: []
  onCursorKeyChanged: { lastStops = stops; followCursor = true }
  // False once the user scrolls the list by mouse: a resize then leaves the list where they put it.
  property bool followCursor: true
  onStopsChanged: {
    var old = lastStops
    lastStops = stops
    if (cursorKey === "" || stops.indexOf(cursorKey) >= 0) return
    var i = old.indexOf(cursorKey), k
    for (k = i + 1; i >= 0 && k < old.length; k++) if (stops.indexOf(old[k]) >= 0) { cursorKey = old[k]; return }
    for (k = i - 1; k >= 0; k--) if (stops.indexOf(old[k]) >= 0) { cursorKey = old[k]; return }
    cursorKey = stops.length ? stops[0] : ""
  }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  // Control and bidi characters become "?" (as in the agent prompt), so a name can't disguise itself.
  function t(key) { return strings.t(key) }
  function tn(key, n) { return strings.tn(key, n) }
  function plain(s) {
    return String(s === undefined || s === null ? "" : s)
      .replace(/[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u202a-\u202e\u2066-\u2069]/g, "?")
      .replace(/[<>&]/g, "").slice(0, 300)
  }
  function num(n) { return Commons.I18n.formatNumber(n, 0) }
  function human(n) {
    n = Number(n || 0)
    var units = ["B", "KB", "MB", "GB", "TB"], i = 0
    while (n >= 1024 && i < units.length - 1) { n /= 1024; i++ }
    return Commons.I18n.formatNumber(n, i >= 3 ? 1 : 0) + " " + units[i]
  }
  function ago(t) {
    if (!t) return strings.t("never")
    var s = Math.max(0, root.now - t)
    if (s < 90) return strings.t("justNow")
    if (s < 5400) return strings.t("minutesAgo").arg(num(Math.round(s / 60)))
    if (s < 129600) return strings.t("hoursAgo").arg(num(Math.round(s / 3600)))
    return strings.t("daysAgo").arg(num(Math.round(s / 86400)))
  }
  function levelColor(l) {
    if (l === "alert") return Commons.Color.urgent
    if (l === "warn") return Commons.Color.warning
    return root.dim
  }
  function sectionName(s) { return strings.t("section." + s) }
  function needsConfirm(kind) {
    return kind === "kill" || kind === "stop-unit" || kind === "clear-cache" || kind === "accept-baseline" || kind === "accept-known"
  }
  // Where an issue stands, for the line under its text: with the agent, or what the agent said.
  function noteLine(f) {
    if (f.status === "asked") return strings.t("askedAgo").arg(root.ago(f.status_t))
    if (f.status === "answered" || (f.by === "agent" && f.why)) return strings.t("agentSays").arg(root.plain(f.why))
    if (f.by === "check" && f.why) return root.plain(f.why)
    return ""
  }
  function confirmLabel(kind) { return strings.t("confirm." + kind) }
  // Ticked or not: the user's choice if they made one, else the item's default.
  function tickable(x) { return x.pick !== null && x.pick !== undefined }
  function picked(x) {
    if (!root.tickable(x)) return false
    return root.picks[x.key] !== undefined ? !!root.picks[x.key] : !!x.pick
  }
  function togglePick(key) {
    if (runner.running) return
    var x = root.reclaim.filter(function(r) { return r.key === key })[0]
    if (!x || !root.tickable(x)) return
    var p = Object.assign({}, root.picks)
    p[key] = !root.picked(x)
    root.picks = p
    root.armedKey = ""
  }
  // Two presses, like every other delete: "Clean 20 GB", then "Delete 20 GB?".
  function cleanNow() {
    if (!root.chosen.length || runner.running) return
    var keys = root.chosen.map(function(x) { return x.key })
    if (!root.confirmed("clean", JSON.stringify(keys))) return
    root.armedKey = ""
    root.runTool(["clean"].concat(keys), root.chosenSudo ? strings.t("finishInTerminal") : "")
    root.picks = ({})
  }

  function setStatus(text, bad) {
    root.status = text
    root.statusBad = !!bad
    // Errors stay until the next action or until the panel closes; only success fades.
    if (bad) statusTimer.stop(); else statusTimer.restart()
  }
  function clearError() { if (root.statusBad) { root.status = ""; root.statusBad = false } }
  function runTool(args, doneText) {
    if (runner.running) return
    root.clearError()
    runner.doneText = doneText || ""
    runner.errorText = ""
    runner.undoIssue = 0
    runner.command = [root.tool].concat(args)
    runner.running = true
  }
  function press(key, fid, index, action) {
    if (!action) return
    if (action.kind === "log") { root.openLog(action); return }  // read-only: one press
    if (runner.running) return
    var shown = JSON.stringify(action)
    if (root.needsConfirm(action.kind) && !root.confirmed(key, fid + " " + shown)) return
    root.armedKey = ""
    root.runTool(["act", fid, String(index), shown], strings.t("done"))
  }
  // The last 300 lines of a service's log in a terminal. The command is built here from the fields,
  // never taken from report.json as a string, and each word is quoted: the launcher runs it in bash.
  function openLog(a) {
    if (!a || !a.unit || ["user", "system", "tag"].indexOf(a.scope) < 0) return
    var argv = ["journalctl"]
    if (a.scope === "user") argv.push("--user")
    argv.push((a.scope === "tag" ? "--identifier=" : "--unit=") + a.unit)
    if (a.since === "-10min") argv.push("--since=-10min")
    argv.push("-n", "300", "-e")
    Util.execArgv(["omarchy-launch-floating-terminal-with-presentation", argv.map(Util.shellQuote).join(" ")])
    root.close()
  }
  // Issues by number. Accept = ignore for good, or remember a startup change as yours.
  function setIssues(status, numbers, doneText) {
    if (runner.running || !numbers.length) return
    root.runTool(["set", status].concat(numbers.map(String)), doneText || "")
  }
  // Each issue with the version the user sees, so the tool refuses one that changed meanwhile.
  function refsOf(list) {
    return list.map(function(f) { return f.issue + "@" + f.rev }).sort().join(" ")
  }
  // Two presses on the same list. True on the second press if nothing changed; a changed list
  // arms again with the new one, so it can only be accepted after it has been seen.
  function confirmed(key, refs) {
    if (root.armedKey === key && root.armedRefs === refs) return true
    if (root.armedKey === key) root.setStatus(strings.t("listChanged"), true)
    root.arm(key, refs)
    return false
  }
  function findIssue(n) {
    for (var i = 0; i < findings.length; i++) if (findings[i].issue === Number(n)) return findings[i]
    return null
  }
  function findCard(n) {
    for (var i = 0; i < cards.length; i++) if (cards[i].issue === Number(n)) return cards[i]
    return null
  }
  function numbersOf(c) { return (c.items || [c]).map(function(f) { return f.issue }) }
  // Only what the card lists in full can be accepted here.
  function canMine(c) { return !!c && !!c.can_accept && root.isChange(c) && c.items.length <= maxLines }
  function cardTitleOf(c) {
    return c.items.length > 1 ? strings.t("startupChanges").arg(root.num(c.items.length))
      : root.plain(c.title) + (c.more ? " (" + root.num(c.more + 1) + "×)" : "")
  }
  function cardText(c) {
    if (c.items.length < 2) return root.plain(c.detail)
    var l = c.items.slice(0, maxLines).map(function(f) { return root.plain(f.title).split(": ")[0] + ": " + root.entryOf(f) })
    if (c.items.length > maxLines) l.push(strings.t("moreInWindow").arg(root.num(c.items.length - maxLines)))
    return l.join("\n")
  }
  function entryOf(f) {
    var a = (f.actions || []).filter(function(x) { return x.kind === "accept-baseline" })[0]
    return a ? root.plain(String(a.entry).split(":").slice(1).join(":")) : ""
  }
  // The one button that ends the problem: the first action that changes something, else its log.
  function fixOf(f) {
    if (/^persist:(guard:|file:~\/\.ssh\/|file:\/etc\/sudoers)/.test(f.key)) return null  // nothing of these is shown
    if (f.key.indexOf("persist:") === 0) return { kind: "look", label: strings.t(f.items && f.items.length > maxLines ? "lookAll" : "seeChange"), index: -1 }
    if (f.key.indexOf("disk:root") === 0) return reclaim.length ? { kind: "cleanup", label: strings.t("cleanTitle"), index: -1 } : null
    var a = f.actions || [], log = null
    // Stopping only the process of a service that restarts it would not last.
    for (var u = 0; u < a.length; u++) if (a[u].kind === "stop-unit") return { kind: "stop-unit", label: a[u].label, index: u }
    for (var i = 0; i < a.length; i++) {
      if (a[i].kind === "accept-baseline" || a[i].kind === "accept-known") continue
      if (a[i].kind === "log") { if (!log) log = { kind: "log", label: a[i].label, index: i }; continue }
      return { kind: a[i].kind, label: a[i].label, index: i }
    }
    return log
  }
  function pressFix(f, key) {
    var x = root.fixOf(f)
    if (!x) return
    if (x.kind === "look") { root.openWindow("decide", f.items.length > 1 ? 0 : f.issue); return }
    if (x.kind === "cleanup") { root.openWindow("clean"); return }
    root.press(key, f.id, x.index, f.actions[x.index])
  }
  // Why it matters, one sentence by kind of finding.
  function whyLine(f) {
    var k = "why." + (f.key.indexOf("persist:guard:") === 0 ? "guard" : f.key.indexOf("persist:file:~/.ssh/") === 0 ? "keys"
      : f.key.indexOf("persist:file:/etc/sudoers") === 0 ? "sudo" : f.key.indexOf("persist:shadow:") === 0 ? "shadow" : f.key.split(":")[0])
    var v = strings.t(k)
    return v === k ? "" : v
  }
  function isChange(f) {
    return !!f && (f.actions || []).some(function(a) { return a.kind === "accept-baseline" || a.kind === "accept-known" })
  }
  // A startup change or an unknown program takes two presses and has no Undo; the rest has Undo.
  function accept(f, key) {
    if (!f || !f.can_accept || runner.running) return
    var refs = root.refsOf(f.items || [f])
    if (root.isChange(f) && !root.confirmed(key, refs)) return
    root.armedKey = ""
    root.armedRefs = ""
    root.setIssues("good", refs.split(" "), root.isChange(f) ? strings.t("accepted") : "")
    if (!root.isChange(f)) { runner.undoIssue = f.issue; runner.undoTitle = strings.t("acceptedOne").arg("HK-" + f.issue) }
  }
  function later(f) {
    if (!f || !f.can_later || runner.running) return
    root.setIssues("later", [f.issue])
    runner.undoIssue = f.issue
    runner.undoTitle = strings.t("laterOne").arg("HK-" + f.issue)
  }
  function acceptAll(list, key) {
    if (runner.running || !list.length) return
    var refs = root.refsOf(list)
    if (!root.confirmed(key, refs)) return
    root.armedKey = ""
    root.armedRefs = ""
    root.setIssues("good", refs.split(" "), strings.t("accepted"))
  }
  function arm(key, refs) { root.armedKey = key; root.armedRefs = refs || ""; disarm.restart() }
  function undo() {
    var n = root.undoIssue
    root.undoIssue = 0
    if (n) root.setIssues("open", [n], strings.t("shownAgain"))
  }
  // Opens a floating terminal that shows the prompt built from these issues. Only there, after
  // reading it, the user sends it to the default agent (omarchy-agent) or copies it, so one press
  // here is enough. The agent reports each result back by number.
  function askAgent(numbers) {
    if (runner.running || !numbers.length) return
    Util.execArgv(["setsid", "uwsm-app", "--", "xdg-terminal-exec", "--app-id=org.omarchy.terminal",
                   "--title=Housekeeping", "-e", root.tool, "agent"].concat(numbers.map(function(n) { return "HK-" + Number(n) })))
    root.close()
  }
  // The window, on one of its tabs (decide, history, clean, system), at one issue if given.
  function openWindow(tab, issue) {
    root.close()
    if (details.item) details.item.show(tab, issue || 0)
    else { details.wantTab = tab; details.wantIssue = issue || 0; details.active = true }
  }
  // Through systemd, so the checks keep their low priority instead of running inside the shell.
  // --no-block: the daily check can take minutes, and the panel must stay usable meanwhile.
  // "Scanning…" ends when the daily section in report.json is newer than the click.
  property real scanStarted: 0
  function checkNow() {
    if (root.needsSetup || runner.running || root.checking) return
    root.clearError()
    root.checking = true
    root.scanStarted = Date.now() / 1000
    scanGuard.restart()
    runner.doneText = ""
    runner.errorText = ""
    runner.undoIssue = 0
    runner.command = ["systemctl", "--user", "start", "--no-block", "omarchy-housekeeping-quick.service",
                      "omarchy-housekeeping-hourly.service", "omarchy-housekeeping-daily.service"]
    runner.running = true
  }
  function scanFinished() {
    var t = root.report && root.report.times ? root.report.times : ({})
    if (root.checking && (t.daily || 0) >= root.scanStarted && (t.hourly || 0) >= root.scanStarted) {
      root.checking = false
      scanGuard.stop()
      root.setStatus(strings.t("scanDone"), false)
    }
  }
  function cursorKind(k) { return k.split("|")[0] }
  function cursorRest(k) { return k.split("|")[1] || "" }
  // Detached (stock Util.execArgv): a window left open must not block the next launch
  // or close when the shell restarts.
  function runSetup() {
    root.setupStarted = true
    Util.execArgv(["omarchy-launch-floating-terminal-with-presentation", "bash " + Util.shellQuote(root.setupScript)])
  }
  // Shows a Biggest folders row in the file manager; it never deletes anything.
  function openFolder(dir) {
    if (String(dir).charAt(0) !== "/") return
    Util.execArgv(["xdg-open", dir])
    root.close()
  }
  function openReport() {
    Util.execArgv(["xdg-open", root.stateHome + "/omarchy-housekeeping/report.txt"])
  }

  // Tab wraps from the last control to the first (and back); the arrows stop at the ends.
  function moveCursor(d, wrap) {
    var s = root.stops
    if (!s.length) return
    var i = s.indexOf(root.cursorKey)
    if (i < 0) i = d > 0 ? 0 : s.length - 1
    else if (wrap) i = (i + d + s.length) % s.length
    else i = Math.max(0, Math.min(s.length - 1, i + d))
    root.cursorKey = s[i]
    // A plain move: the layout is settled, so scroll now. While a key repeats (25 ms) the delayed
    // reveal would never fire and the cursor would leave the screen.
    root.revealNow()
  }
  function activateCursor() {
    var key = root.cursorKey, kind = root.cursorKind(key), rest = root.cursorRest(key)
    if (kind === "open") root.openCard(root.findCard(rest))
    else if (kind === "accept") root.accept(root.findCard(rest), key)
    else if (kind === "fix") root.pressFix(root.findCard(rest), key)
    else if (kind === "ask") root.askAgent(root.numbersOf(root.findCard(rest)))
    else if (kind === "later") root.later(root.findCard(rest))
    else if (kind === "undo") root.undo()
    else if (rest === "more" || rest === "details") root.openWindow("decide")
    else if (rest === "clean") root.openWindow("clean")
    else if (rest === "check") root.checkNow()
    else if (rest === "setup") root.runSetup()
  }
  function openCard(c) { if (c) root.openWindow("decide", c.items.length > 1 ? 0 : c.issue) }
  // a, g and x act on the card the cursor is on, whichever of its buttons that is.
  function cardKey(what) {
    var f = root.findCard(root.cursorRest(root.cursorKey))
    if (!f) return
    if (what === "accept" && root.canMine(f)) { root.cursorKey = "accept|" + f.issue; root.accept(f, root.cursorKey) }
    else if (what === "ask" && root.hasAgent) root.askAgent(root.numbersOf(f))
    else if (what === "later") root.later(f)
  }
  // Scrolls only once the layout has settled: right after an action a new row can still sit
  // at the top of the list, and scrolling to it there would jump the list away from the cursor.
  property Item revealItem: null
  function reveal(item) {
    root.revealItem = item
    revealLater.restart()
  }
  function revealNow() {
    var item = root.revealItem
    if (!item || !flick || !item.hasCursor) return
    for (var q = item; q && q !== column; q = q.parent) {}
    if (!q) return  // a footer button: always in view
    var p = item.mapToItem(column, 0, 0)
    var top = Math.max(0, flick.contentHeight - flick.height)
    if (p.y < flick.contentY) flick.contentY = Math.max(0, p.y - Style.space(4))
    else if (p.y + item.height > flick.contentY + flick.height)
      flick.contentY = Math.min(top, p.y + item.height - flick.height + Style.space(4))
  }

  // Enter or x on a control the mouse wheel scrolled out of view only brings it back: a question
  // such as "Stop it?" or "Delete 3.7 GB?" is never asked or confirmed off screen. Keys only:
  // a click lands on what the pointer can see, even on a row cut by the edge of the list.
  function bringCursorBack() {
    var item = root.revealItem
    if (!item || !flick || !item.hasCursor) return false
    for (var q = item; q && q !== column; q = q.parent) {}
    if (!q) return false  // a footer button: always in view
    var p = item.mapToItem(column, 0, 0)
    if (p.y >= flick.contentY - 1 && p.y + item.height <= flick.contentY + flick.height + 1) return false
    root.followCursor = true
    root.revealNow()
    return true
  }
  // One held Enter, Space or x is one press: its repeats never confirm what the first press armed.
  property bool keyHeld: false

  onOpenedChanged: if (!opened) {
    keyHeld = false
    armedKey = ""
    cursorKey = ""
    if (statusBad) { status = ""; statusBad = false }
  } else if (needsSetup) cursorKey = "btn|setup"  // so Enter sets up, as the hint says

  readonly property real cpuValue: report && report.cpu_pct !== undefined && report.cpu_pct !== null ? report.cpu_pct : -1
  readonly property real ramValue: report && report.memory && report.memory.total && report.memory.available != null
    ? 100 * (report.memory.total - report.memory.available) / report.memory.total : -1
  readonly property real diskValue: report && report.disk && report.disk.pct != null ? report.disk.pct : -1

  FileView {
    id: reportFile
    path: root.reportPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try {
        var r = JSON.parse(text())
        // A report from before an update has no versions: nothing in it can be accepted. Build a new one.
        var old = (r.findings || []).filter(function(f) { return !f.rev })
        old.forEach(function(f) { f.can_accept = false })
        root.report = r
        root.reportBroken = false
        if (old.length && !refresher.tried) { refresher.tried = true; refresher.running = true }
        else if (!old.length) refresher.tried = false
        root.scanFinished()
      } catch (e) {
        root.reportBroken = true
      }
    }
  }

  Process {
    id: refresher
    property bool tried: false
    environment: ({ MALLOC_CONF: null })
    command: [root.tool, "report"]
  }

  Process {
    id: runner
    environment: ({ MALLOC_CONF: null })
    property string doneText: ""
    property string errorText: ""
    property int undoIssue: 0
    property string undoTitle: ""
    stderr: SplitParser {
      onRead: function(line) {
        var d = String(line || "").trim()
        if (d !== "") runner.errorText = root.plain(d).slice(0, 160)
      }
    }
    onExited: function(exitCode) {
      // A scan only ends here if starting it failed; otherwise scanFinished() ends it.
      if (exitCode !== 0) root.checking = false
      if (exitCode !== 0) root.setStatus(runner.errorText || strings.t("failed").arg(exitCode), true)
      else if (runner.doneText) root.setStatus(runner.doneText, false)
      if (exitCode === 0 && runner.undoIssue) {
        root.undoIssue = runner.undoIssue
        root.undoTitle = runner.undoTitle
        undoTimer.restart()
      }
      reportFile.reload()
    }
  }

  // If a check fails or times out, stop saying "Scanning…" after 20 minutes.
  Timer {
    id: scanGuard
    interval: 20 * 60 * 1000
    onTriggered: if (root.checking) { root.checking = false; root.setStatus(strings.t("scanStuck"), true) }
  }
  Timer { id: revealLater; interval: 50; onTriggered: root.revealNow() }
  Timer { id: disarm; interval: 4000; onTriggered: root.armedKey = "" }
  Timer { id: statusTimer; interval: 4000; onTriggered: root.status = "" }
  Timer { id: undoTimer; interval: 6000; onTriggered: root.undoIssue = 0 }

  // Keeps "checked 3 min ago" honest, only while the panel is open.
  Timer {
    interval: 30000
    repeat: true
    running: root.opened || details.active
    triggeredOnStart: true
    onTriggered: root.now = Date.now() / 1000
  }

  Loader {
    id: details
    active: false
    property string wantTab: ""
    property int wantIssue: 0
    onActiveChanged: if (active) setSource("Details.qml", { host: root })
    onLoaded: item.show(wantTab, wantIssue)
    Connections { target: details.item; function onDismissed() { details.active = false } }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // The icon is drawn, not a letter, so the button's own label stays hidden behind it.
    text: root.warnCount > 0 ? root.num(root.warnCount) : " "
    labelVisible: false
    readonly property real along: root.warnCount > 0 ? (vertical ? face.implicitHeight : face.implicitWidth)
      + 2 * (vertical ? scaledVerticalPadding : scaledHorizontalMargin) : Style.bar.iconSlot
    fixedWidth: vertical ? -1 : along
    fixedHeight: vertical ? along : -1
    active: root.level === "alert"
    foreground: root.level === "warn" || root.reportBroken ? Commons.Color.warning : (root.bar ? root.bar.barForeground : Commons.Color.foreground)
    dimmed: (root.level === "ok" || root.level === "none") && !root.reportBroken
    tooltipText: root.reportBroken ? strings.t("broken")
      : root.needsSetup ? strings.t("notSetUp")
      : root.level === "none" ? strings.t("noReport")
      : root.warnCount === 0 ? strings.t("tooltipOk")
      : root.warnCount === 1 ? root.cardTitleOf(root.groups[0])
      : strings.t("tooltipMore").arg(root.cardTitleOf(root.groups[0])).arg(root.num(root.warnCount - 1))
    onPressed: function() { root.toggle() }

    Grid {
      id: face
      readonly property color ink: button.active ? button.activeColor : button.foreground
      x: Math.round((button.width - width) / 2)
      y: Math.round((button.height - height) / 2)
      columns: button.vertical ? 1 : 2
      spacing: Style.space(4)
      scale: button.pressScale
      horizontalItemAlignment: Grid.AlignHCenter
      verticalItemAlignment: Grid.AlignVCenter
      // A little larger than a letter icon: below 16 pixels the eyes blur.
      Vacuum { width: Math.round(Style.bar.iconSize * 1.25); height: width; color: face.ink; mood: root.mood }
      Text {
        visible: root.warnCount > 0
        textFormat: Text.PlainText
        text: root.num(root.warnCount)
        color: face.ink
        font.family: button.fontFamily
        font.pixelSize: button.fontSize
        renderType: Text.NativeRendering
      }
    }
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: root.fg
    font.family: root.fontFamily
    font.pixelSize: Style.font.body
    wrapMode: Text.NoWrap
    elide: Text.ElideRight
  }

  // The keyboard cursor: one solid ring drawn over a control, the same on every kind.
  // Full foreground alpha for at least 3:1 against the panel; it covers the control's edge, so nothing moves.
  component CursorRing: Rectangle {
    anchors.fill: parent
    z: 10
    color: "transparent"
    radius: parent ? parent.radius : 0
    border.width: 2
    border.color: root.fg
  }

  // A button that keeps its width when it turns into "Stop it?" and back.
  component SmallButton: Button {
    id: sb
    property string normalText: ""
    property string armedText: ""
    property bool armed: false
    text: armed ? armedText : normalText
    fontSize: Style.font.caption
    foreground: armed ? Commons.Color.urgent : root.fg
    fontFamily: root.fontFamily
    bordered: true
    horizontalPadding: Style.space(8)
    verticalPadding: Style.space(3)
    width: Math.max(implicitWidth, Math.max(tmA.advanceWidth, tmB.advanceWidth) + 2 * horizontalPadding + Style.space(4))
    TextMetrics { id: tmA; font.family: sb.fontFamily; font.pixelSize: sb.fontSize; text: sb.normalText }
    TextMetrics { id: tmB; font.family: sb.fontFamily; font.pixelSize: sb.fontSize; text: sb.armedText }
    onHasCursorChanged: if (hasCursor) root.reveal(sb)
    CursorRing { visible: sb.hasCursor }
  }

  // A ring that fills to a percentage, the number in the middle, a short fact below.
  component Ring: Item {
    id: ring
    property real value: -1
    property string label: ""
    property string fact: ""
    required property string resource
    readonly property string severity: root.report && root.report.rings && root.report.rings[resource] || ""
    readonly property color tint: severity ? root.levelColor(severity) : Commons.Color.accent
    width: Math.floor(parent.width / 3)
    height: dial.height + caption.implicitHeight + factLabel.implicitHeight + Style.space(6)
    onValueChanged: dial.requestPaint()
    onTintChanged: dial.requestPaint()
    Connections { target: root; function onFgChanged() { dial.requestPaint() } }

    Canvas {
      id: dial
      width: Math.min(ring.width, Style.space(48))
      height: width
      anchors.horizontalCenter: parent.horizontalCenter
      onPaint: {
        var ctx = getContext("2d")
        ctx.reset()
        var c = width / 2, r = c - Style.space(3)
        ctx.lineWidth = Style.space(4)
        ctx.lineCap = "round"
        ctx.globalAlpha = 0.14
        ctx.strokeStyle = String(root.fg)
        ctx.beginPath()
        ctx.arc(c, c, r, 0, 2 * Math.PI)
        ctx.stroke()
        if (ring.value > 0) {
          ctx.globalAlpha = 1
          ctx.strokeStyle = String(ring.tint)
          ctx.beginPath()
          ctx.arc(c, c, r, -Math.PI / 2, -Math.PI / 2 + 2 * Math.PI * Math.min(100, ring.value) / 100)
          ctx.stroke()
        }
      }
      Label {
        anchors.centerIn: parent
        text: ring.value < 0 ? "–" : root.num(Math.round(ring.value)) + "%"
        width: parent.width - Style.space(12)
        horizontalAlignment: Text.AlignHCenter
        fontSizeMode: Text.HorizontalFit
        minimumPixelSize: Style.space(8)
        font.bold: true
        font.pixelSize: Style.font.bodySmall
      }
    }
    Label {
      id: caption
      anchors.top: dial.bottom
      anchors.topMargin: Style.space(4)
      anchors.horizontalCenter: parent.horizontalCenter
      text: ring.label
      font.bold: true
      font.pixelSize: Style.font.caption
    }
    Label {
      id: factLabel
      anchors.top: caption.bottom
      anchors.horizontalCenter: parent.horizontalCenter
      width: ring.width
      horizontalAlignment: Text.AlignHCenter
      text: ring.fact
      color: root.dim
      font.pixelSize: Style.font.caption
    }
  }

  // One row that opens the window: icon, name, a value on the right.
  component LinkRow: Item {
    id: link
    property string key: ""
    property string icon: ""
    property string title: ""
    property string trailing: ""
    readonly property bool hasCursor: root.cursorKey === key
    width: parent ? parent.width : 0
    height: Style.space(34)
    onHasCursorChanged: if (hasCursor) root.reveal(link)

    Rectangle {
      anchors.fill: parent
      radius: Math.min(4, Style.cornerRadius || 0)
      color: hover.hovered || link.hasCursor ? root.hoverFill : root.faint
      CursorRing { visible: link.hasCursor }
    }
    HoverHandler { id: hover; cursorShape: Qt.PointingHandCursor }
    TapHandler { onTapped: { root.cursorKey = link.key; root.activateCursor() } }

    Label {
      id: linkIcon
      anchors.left: parent.left
      anchors.leftMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      text: link.icon
      color: root.dim
    }
    Label {
      anchors.left: linkIcon.right
      anchors.leftMargin: Style.space(10)
      anchors.right: trail.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      text: link.title
      font.pixelSize: Style.font.bodySmall
    }
    Label {
      id: trail
      anchors.right: chevron.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      width: Math.min(implicitWidth, link.width * 0.45)
      text: link.trailing
      color: root.dim
      font.pixelSize: Style.font.caption
    }
    Label {
      id: chevron
      anchors.right: parent.right
      anchors.rightMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      text: Commons.I18n.rightToLeft ? "󰅁" : "󰅂"
      color: root.dim
      font.pixelSize: Style.font.caption
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(400))
    contentHeight: panel.fittedContentHeight(header.implicitHeight + column.implicitHeight + footer.implicitHeight + 2 * Style.space(14))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onMoveRequested: function(dx, dy) { root.moveCursor(dy !== 0 ? dy : dx) }
      onTabRequested: function(direction) { root.moveCursor(direction, true) }
      onActivateRequested: { if (root.keyHeld) return; root.keyHeld = true; if (!root.bringCursorBack()) root.activateCursor() }
      onDeleteRequested: { if (root.keyHeld) return; root.keyHeld = true; if (!root.bringCursorBack()) root.cardKey("later") }
      Keys.onReleased: function(event) {
        if (!event.isAutoRepeat && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space
            || event.key === Qt.Key_Delete || event.key === Qt.Key_X || event.key === Qt.Key_A || event.key === Qt.Key_G)) root.keyHeld = false
      }
      onTextKey: function(t) {
        if (t === "r") root.checkNow()
        else if (t === "d") root.openWindow("decide")
        else if (t === "u" && root.undoIssue) root.undo()
        else if (t === "x" || t === "a" || t === "g") {
          if (root.keyHeld) return
          root.keyHeld = true
          if (!root.bringCursorBack()) root.cardKey(t === "x" ? "later" : t === "a" ? "accept" : "ask")
        }
      }

      Column {
        id: frame
        anchors.fill: parent
        spacing: Style.space(14)

        // ---- status + resource rings
        Column {
          id: header
          width: parent.width
          spacing: Style.space(14)

          Row {
            width: parent.width
            spacing: Style.space(12)
            Rectangle {
              id: badge
              width: Style.space(42)
              height: width
              radius: width / 2
              color: Qt.rgba(root.levelTint.r, root.levelTint.g, root.levelTint.b, 0.16)
              Vacuum {
                anchors.centerIn: parent
                width: Style.space(24)
                height: width
                color: root.levelTint
                mood: root.mood
              }
            }
            Column {
              width: parent.width - badge.width - parent.spacing
              anchors.verticalCenter: badge.verticalCenter
              spacing: Style.space(2)
              Label {
                width: parent.width
                text: root.reportBroken ? strings.t("broken")
                  : root.needsSetup ? strings.t("notSetUp")
                  : root.level === "none" ? strings.t("noReport")
                  : root.warnCount > 0 ? strings.tn("issues", root.warnCount).arg(root.num(root.warnCount))
                  : strings.t("allClear")
                font.pixelSize: Style.font.title
                font.bold: true
              }
              Label {
                width: parent.width
                visible: text !== ""
                text: root.reportBroken ? strings.t("brokenHint")
                  : root.needsSetup ? (root.setupStarted ? strings.t("firstCheck") : "")
                  : !root.report ? strings.t("firstCheck")
                  : strings.t("checked").arg(root.ago((root.report.times && root.report.times.quick) || root.report.generated))
                color: root.dim
                font.pixelSize: Style.font.caption
              }
            }
          }

          Row {
            width: parent.width
            visible: !!root.report
            Ring {
              value: root.cpuValue
              label: strings.t("cpu")
              resource: "cpu"
              fact: root.report && root.report.pressure && root.report.pressure.cpu != null ? strings.t("waitingPct").arg(root.num(root.report.pressure.cpu)) : ""
            }
            Ring {
              value: root.ramValue
              label: strings.t("ram")
              resource: "ram"
              fact: root.report && root.report.memory && root.report.memory.swap_used != null
                ? strings.t("swapUsed").arg(root.human(root.report.memory.swap_used)) : ""
            }
            Ring {
              value: root.diskValue
              label: strings.t("disk")
              resource: "disk"
              fact: root.report && root.report.disk && root.report.disk.free != null ? strings.t("left").arg(root.human(root.report.disk.free)) : ""
            }
          }
        }

        // ---- the scrolling middle: what needs you, then folded notes
        Flickable {
          id: flick
          width: parent.width
          height: Math.max(0, Math.min(column.implicitHeight, frame.height - header.height - footer.height - 2 * frame.spacing))
          contentHeight: column.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          // A status line, the Undo bar or a changed list can push the cursor out of view.
          onHeightChanged: if (root.followCursor) revealLater.restart()
          onContentHeightChanged: if (root.followCursor) revealLater.restart()
          onMovementStarted: root.followCursor = false
          readonly property bool overflows: flick.contentHeight > flick.height + 1
          QQC.ScrollBar.vertical: QQC.ScrollBar {
            id: flickBar
            onPressedChanged: if (pressed) root.followCursor = false
            policy: flick.overflows ? QQC.ScrollBar.AlwaysOn : QQC.ScrollBar.AlwaysOff
          }

          Column {
            id: column
            // Room for the scroll bar, so it never covers a size or a ×.
            width: flick.width - (flick.overflows ? flickBar.width + Style.space(4) : 0)
            spacing: Style.space(8)

            Repeater {
              model: root.cards
              delegate: Rectangle {
                id: card
                required property var modelData
                width: column.width
                height: cardBody.implicitHeight + Style.space(20)
                radius: Math.min(6, Style.cornerRadius || 0)
                color: root.faint

                Rectangle {
                  id: stripe
                  anchors.left: parent.left
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  width: Style.space(3)
                  radius: Math.min(2, Style.cornerRadius || 0)
                  color: root.levelColor(card.modelData.level)
                }
                Column {
                  id: cardBody
                  anchors.left: stripe.right
                  anchors.leftMargin: Style.space(11)
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(8)
                  anchors.top: parent.top
                  anchors.topMargin: Style.space(10)
                  spacing: Style.space(4)
                  Item {
                    width: parent.width
                    readonly property real lineTop: Style.space(2)
                    height: cardTitle.implicitHeight + lineTop
                    Label {
                      id: cardIcon
                      anchors.left: parent.left
                      anchors.top: parent.top
                      anchors.topMargin: parent.lineTop
                      text: card.modelData.level === "alert" ? "󰀨" : (root.sectionIcons[card.modelData.section] || "󱦡")
                      color: root.levelColor(card.modelData.level)
                    }
                    Label {
                      id: cardTitle
                      anchors.left: cardIcon.right
                      anchors.leftMargin: Style.space(8)
                      anchors.right: cardNumber.left
                      anchors.rightMargin: Style.space(8)
                      anchors.top: parent.top
                      anchors.topMargin: parent.lineTop
                      text: root.cardTitleOf(card.modelData)
                      font.bold: true
                      font.underline: titleHover.hovered
                      wrapMode: Text.Wrap
                      maximumLineCount: 2
                      readonly property bool hasCursor: root.cursorKey === "open|" + card.modelData.issue
                      onHasCursorChanged: if (hasCursor) root.reveal(cardTitle)
                      HoverHandler { id: titleHover; cursorShape: Qt.PointingHandCursor }
                      TapHandler { onTapped: root.openCard(card.modelData) }
                      Rectangle {
                        anchors.fill: parent
                        anchors.margins: -Style.space(3)
                        visible: cardTitle.hasCursor
                        color: "transparent"
                        radius: Math.min(4, Style.cornerRadius || 0)
                        border.width: 2
                        border.color: root.fg
                      }
                    }
                    Label {
                      id: cardNumber
                      anchors.right: parent.right
                      anchors.rightMargin: Style.space(6)
                      anchors.baseline: cardTitle.baseline
                      text: "HK-" + card.modelData.issue + (card.modelData.items.length > 1 ? " +" + root.num(card.modelData.items.length - 1) : "")
                      color: root.dim
                      font.pixelSize: Style.font.caption
                    }
                  }
                  Label {
                    width: parent.width
                    visible: text !== ""
                    text: root.whyLine(card.modelData)
                    font.pixelSize: Style.font.caption
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                  }
                  Label {
                    width: parent.width
                    visible: text !== ""
                    text: root.cardText(card.modelData)
                    color: root.dim
                    font.pixelSize: Style.font.caption
                    wrapMode: card.modelData.items.length > 1 ? Text.WrapAnywhere : Text.Wrap
                    maximumLineCount: card.modelData.items.length > 1 ? 40 : 3
                  }
                  Label {
                    width: parent.width
                    visible: text !== ""
                    text: root.noteLine(card.modelData)
                    color: Commons.Color.accent
                    font.pixelSize: Style.font.caption
                    wrapMode: Text.Wrap
                    maximumLineCount: 3
                  }
                  Flow {
                    width: parent.width
                    topPadding: Style.space(4)
                    spacing: Style.space(6)
                    SmallButton {
                      readonly property string key: "fix|" + card.modelData.issue
                      readonly property var fix: root.fixOf(card.modelData)
                      visible: !!fix
                      normalText: fix ? root.plain(fix.label) : ""
                      armedText: fix && root.needsConfirm(fix.kind) ? root.confirmLabel(fix.kind) : normalText
                      armed: root.armedKey === key
                      hasCursor: root.cursorKey === key
                      enabled: !runner.running
                      onClicked: { root.cursorKey = key; root.pressFix(card.modelData, key) }
                    }
                    SmallButton {
                      visible: root.hasAgent
                      normalText: strings.t(card.modelData.status === "open" ? "askAgent" : "askAgain")
                      hasCursor: root.cursorKey === "ask|" + card.modelData.issue
                      enabled: !runner.running
                      onClicked: { root.cursorKey = "ask|" + card.modelData.issue; root.askAgent(root.numbersOf(card.modelData)) }
                    }
                    SmallButton {
                      visible: !!card.modelData.can_later
                      normalText: strings.t("later")
                      hasCursor: root.cursorKey === "later|" + card.modelData.issue
                      enabled: !runner.running
                      onClicked: { root.cursorKey = "later|" + card.modelData.issue; root.later(card.modelData) }
                    }
                    SmallButton {
                      readonly property string key: "accept|" + card.modelData.issue
                      visible: root.canMine(card.modelData)
                      normalText: strings.t("mine")
                      armedText: strings.t("confirm.mine")
                      armed: root.armedKey === key
                      hasCursor: root.cursorKey === key
                      enabled: !runner.running
                      onClicked: { root.cursorKey = key; root.accept(card.modelData, key) }
                    }
                  }
                }
              }
            }

            LinkRow {
              visible: root.groups.length > root.cards.length
              key: "row|more"
              icon: "󰇘"
              title: strings.tn("moreIssues", root.groups.length - root.cards.length).arg(root.num(root.groups.length - root.cards.length))
            }

            LinkRow {
              visible: root.reclaim.length > 0
              key: "row|clean"
              icon: "󱦡"
              title: strings.t("cleanTitle")
              trailing: root.report && root.report.reclaim_total ? strings.t("canFree").arg(root.human(root.report.reclaim_total)) : ""
            }
          }
        }

        // ---- undo, status and buttons, always in view
        Column {
          id: footer
          width: parent.width
          spacing: Style.space(6)

          Rectangle {
            width: parent.width
            visible: root.undoIssue > 0
            height: visible ? undoRow.implicitHeight + Style.space(10) : 0
            radius: Math.min(4, Style.cornerRadius || 0)
            color: root.faint
            Label {
              anchors.left: parent.left
              anchors.leftMargin: Style.space(10)
              anchors.right: undoButton.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              text: root.undoTitle
              color: root.dim
              font.pixelSize: Style.font.caption
            }
            SmallButton {
              id: undoButton
              anchors.right: parent.right
              anchors.rightMargin: Style.space(6)
              anchors.verticalCenter: parent.verticalCenter
              normalText: strings.t("undo")
              hasCursor: root.cursorKey === "undo"
              enabled: !runner.running
              onClicked: root.undo()
            }
            Item { id: undoRow; implicitHeight: undoButton.implicitHeight }
          }

          Label {
            width: parent.width
            visible: root.status !== ""
            text: root.status
            color: root.statusBad ? Commons.Color.urgent : root.dim
            font.pixelSize: Style.font.caption
          }

          Button {
            width: parent.width
            visible: root.needsSetup
            iconText: "󰒓"
            text: strings.t("setUp")
            fontSize: Style.font.body
            foreground: root.fg
            fontFamily: root.fontFamily
            bordered: true
            hasCursor: root.cursorKey === "btn|setup"
            CursorRing { visible: parent.hasCursor }
            onClicked: { root.cursorKey = "btn|setup"; root.runSetup() }
          }
          Label {
            width: parent.width
            visible: root.needsSetup
            wrapMode: Text.Wrap
            text: strings.t("setUpHint")
            color: root.dim
            font.pixelSize: Style.font.caption
          }

          Row {
            width: parent.width
            visible: !root.needsSetup
            spacing: Style.space(6)
            Button {
              width: (parent.width - parent.spacing) / 2
              iconText: "󰍜"
              text: strings.t("details")
              fontSize: Style.font.bodySmall
              foreground: root.fg
              fontFamily: root.fontFamily
              bordered: true
              hasCursor: root.cursorKey === "btn|details"
              CursorRing { visible: parent.hasCursor }
              onClicked: root.openWindow("decide")
            }
            Button {
              width: (parent.width - parent.spacing) / 2
              iconText: "󰍉"
              text: root.checking ? strings.t("checking") : strings.t("checkNow")
              fontSize: Style.font.bodySmall
              foreground: root.fg
              fontFamily: root.fontFamily
              bordered: true
              hasCursor: root.cursorKey === "btn|check"
              CursorRing { visible: parent.hasCursor }
              enabled: !runner.running && !root.checking
              onClicked: root.checkNow()
            }
          }

          Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: root.needsSetup ? strings.t("keysSetup") : root.undoIssue ? strings.t("keysUndo") : root.cards.length ? strings.t("keys") : strings.t("keysQuiet")
            color: root.dim
            font.pixelSize: Style.font.caption
          }
        }
      }
    }
  }
}
