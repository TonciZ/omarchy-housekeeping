import QtQuick
import QtQuick.Controls as QQC
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Bar broom + panel for the housekeeping report. The checks run in systemd timers
// (~/.local/bin/omarchy-housekeeping); this file only reads report.json and starts actions.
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
  property bool checking: false
  property string status: ""
  property bool statusBad: false
  property string undoKey: ""
  property string undoTitle: ""
  property real now: Date.now() / 1000
  property var expanded: ({})
  property string cursorKey: ""
  property var picks: ({})

  readonly property var findings: report && report.findings ? report.findings : []
  readonly property var urgent: findings.filter(function(f) { return f.level !== "info" })
  readonly property var notes: findings.filter(function(f) { return f.level === "info" })
  readonly property var hidden: report && report.hidden ? report.hidden : []
  readonly property var reclaim: report && report.reclaim ? report.reclaim : []
  readonly property var chosen: reclaim.filter(function(x) { return root.picked(x) })
  readonly property real chosenSize: chosen.reduce(function(a, x) { return a + Number(x.size || 0) }, 0)
  // Where the sizes end, and "up to N GB" above them: clear of the × only when a row has one.
  readonly property real sizeInset: reclaim.some(function(x) { return !root.tickable(x) })
    ? Style.space(6) + Style.space(22) + Style.space(4) : Style.space(10)
  readonly property bool chosenSudo: chosen.some(function(x) { return !!x.sudo })
  readonly property var lastClean: report && report.last_clean ? report.last_clean : null
  readonly property bool cleanFailed: !!(root.lastClean && root.lastClean.left > 0)
  readonly property int warnCount: urgent.length
  readonly property string level: report ? String(report.level) : "none"

  readonly property color fg: root.bar ? root.bar.foreground : Commons.Color.foreground
  // Faded foreground rather than darker, so it reads on light themes too.
  readonly property color dim: Qt.rgba(fg.r, fg.g, fg.b, 0.62)
  readonly property color faint: Qt.rgba(fg.r, fg.g, fg.b, 0.06)
  readonly property color hoverFill: Qt.rgba(fg.r, fg.g, fg.b, 0.11)
  readonly property string fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
  readonly property color levelTint: reportBroken ? Commons.Color.warning
    : level === "alert" ? Commons.Color.urgent
    : level === "warn" ? Commons.Color.warning : Commons.Color.accent

  readonly property var sectionOrder: ["Load", "Left running", "Services", "Disk", "Logs", "Network", "Autostart", "Security", "Housekeeping"]
  readonly property var sectionIcons: ({
    "Load": "󰓅", "Left running": "󰊠", "Services": "󱑠", "Disk": "󰋊", "Logs": "󰪷",
    "Network": "󰌗", "Autostart": "󱓞", "Security": "󰕥", "Housekeeping": "󰃢"
  })
  readonly property var notesBySection: {
    var by = {}
    notes.forEach(function(f) { (by[f.section] = by[f.section] || []).push(f) })
    return by
  }
  readonly property var noteSections: sectionOrder.filter(function(s) { return !!notesBySection[s] })

  // Biggest folders in the home folder, measured by the daily check; report only.
  readonly property var space: report && report.space ? report.space : []
  readonly property bool busyHasData: !!report && ((report.top_cpu || []).length + (report.top_ram || []).length) > 0
  readonly property int unusedCount: {
    var u = report && report.usage ? report.usage : ({})
    if (u.tracked_days === undefined || u.tracked_days < 30) return 0
    return (u.never || []).length + (u["30"] || []).length + (u["60"] || []).length + (u["90"] || []).length
  }

  // Every place the keyboard cursor can stop, in reading order: each one is a visible
  // control that does something, so Tab and the arrows reach every button.
  readonly property var stops: {
    if (needsSetup) return ["btn|setup"]
    var s = []
    urgent.forEach(function(f) {
      (f.actions || []).forEach(function(a, i) { s.push("act|" + f.id + "|" + i) })
      if (report.agent && f.ask) s.push("ask|" + f.id)
      if (f.ignorable) s.push("hide|" + f.key)
    })
    reclaim.forEach(function(r) { s.push((root.tickable(r) ? "pick|" : "hide|") + r.key) })
    if (chosen.length) s.push("btn|clean")
    if (busyHasData) s.push("fold|busy")
    if (space.length) {
      s.push("fold|space")
      if (expanded.space) space.forEach(function(x) { s.push("open|" + x.dir) })
    }
    noteSections.forEach(function(name) {
      s.push("fold|" + name)
      if (expanded[name]) notesBySection[name].forEach(function(f) {
        (f.actions || []).forEach(function(a, i) { s.push("act|" + f.id + "|" + i) })
        if (f.ignorable) s.push("hide|" + f.key)
      })
    })
    if (unusedCount > 0) s.push("fold|usage")
    if (hidden.length) {
      s.push("fold|hidden")
      if (expanded.hidden) {
        hidden.forEach(function(h) { s.push("unhide|" + h.key) })
        if (report.agent) s.push("btn|agent")
        s.push("btn|forget")
      }
    }
    if (undoKey) s.push("undo")
    s.push("btn|check", "btn|report")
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
  // A ring is tinted only when a finding is behind it, so it always agrees with the cards.
  function ringTint(resource) {
    var l = report && report.rings ? report.rings[resource] : null
    return l ? root.levelColor(l) : Commons.Color.accent
  }
  function sectionName(s) { return strings.t("section." + s) }
  function isOpen(k) { return !!root.expanded[k] }
  function toggleOpen(k) {
    var e = Object.assign({}, root.expanded)
    e[k] = !e[k]
    root.expanded = e
  }
  function openRow(k) {
    var e = Object.assign({}, root.expanded)
    e[k] = true
    root.expanded = e
    root.cursorKey = "fold|" + k
  }
  function needsConfirm(kind) {
    return kind === "kill" || kind === "stop-unit" || kind === "clear-cache" || kind === "accept-baseline" || kind === "accept-known"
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
    if (root.armedKey !== "clean") { root.armedKey = "clean"; disarm.restart(); return }
    root.armedKey = ""
    var keys = root.chosen.map(function(x) { return x.key })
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
    runner.hideKey = ""
    runner.command = [root.tool].concat(args)
    runner.running = true
  }
  function press(key, fid, index, action) {
    if (!action) return
    if (action.kind === "open") { root.openRow(action.target); return }
    if (action.kind === "log") { root.openLog(action); return }  // read-only: one press
    if (runner.running) return
    if (root.needsConfirm(action.kind) && root.armedKey !== key) {
      root.armedKey = key
      disarm.restart()
      return
    }
    root.armedKey = ""
    root.runTool(["act", fid, String(index)], strings.t("done"))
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
  function hide(key, title) {
    if (runner.running) return
    root.runTool(["ignore", key])
    runner.hideKey = key  // Undo shows only once hiding worked
    runner.hideTitle = title
  }
  // "Clear hidden": empties the list, the findings stay hidden. Two presses, like the others.
  function forgetHidden() {
    if (runner.running) return
    if (root.armedKey !== "btn|forget") {
      root.armedKey = "btn|forget"
      disarm.restart()
      return
    }
    root.armedKey = ""
    root.runTool(["forget-hidden"], strings.t("hiddenCleared"))
  }
  // Opens a floating terminal that shows the prompt built from the Hidden list, or from one card
  // (its hex "ask" token). Only there, after reading it, the user sends it to the default agent
  // (omarchy-agent) or copies it, so one press here is enough.
  function askAgent(card) {
    if (runner.running) return
    Util.execArgv(["setsid", "uwsm-app", "--", "xdg-terminal-exec", "--app-id=org.omarchy.terminal",
                   "--title=Housekeeping", "-e", root.tool, "agent"].concat(card ? ["--card", String(card)] : []))
    root.close()
  }
  function unhide(key) {
    if (runner.running) return
    if (root.undoKey === key) root.undoKey = ""
    root.runTool(["unignore", key], strings.t("shownAgain"))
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
    runner.hideKey = ""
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
  // Keys and ids can hold "|" (a leftover's command line, a path): split off only the kind
  // in front, and for "act" the action index at the end.
  function cursorKind(k) { var i = k.indexOf("|"); return i < 0 ? k : k.slice(0, i) }
  function cursorRest(k) { var i = k.indexOf("|"); return i < 0 ? "" : k.slice(i + 1) }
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

  function findById(id) {
    for (var i = 0; i < findings.length; i++) if (findings[i].id === id) return findings[i]
    return null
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
    var kind = root.cursorKind(root.cursorKey), rest = root.cursorRest(root.cursorKey)
    if (kind === "act") {
      var cut = rest.lastIndexOf("|")
      var f = root.findById(rest.slice(0, cut)), i = Number(rest.slice(cut + 1))
      if (f) root.press(root.cursorKey, f.id, i, f.actions[i])
    } else if (kind === "hide") {
      var g = root.findings.concat(root.reclaim).filter(function(x) { return x.key === rest })[0]
      root.hide(rest, g ? (g.title || g.what) : rest)
    } else if (kind === "ask") {
      var af = root.findById(rest)
      if (af && af.ask) root.askAgent(af.ask)
    } else if (kind === "fold") {
      if (rest === "usage") root.openReport()  // the report lists the unused programs by name
      else root.toggleOpen(rest)
    } else if (kind === "open") {
      root.openFolder(rest)
    } else if (kind === "pick") {
      root.togglePick(rest)
    } else if (kind === "unhide") {
      root.unhide(rest)
    } else if (kind === "undo") {
      root.unhide(root.undoKey)
    } else if (rest === "agent") {
      root.askAgent()
    } else if (rest === "forget") {
      root.forgetHidden()
    } else if (rest === "clean") {
      root.cleanNow()
    } else if (rest === "check") {
      root.checkNow()
    } else if (rest === "report") {
      root.openReport()
    } else if (rest === "setup") {
      root.runSetup()
    }
  }
  function hideCursor() {
    var kind = root.cursorKind(root.cursorKey), rest = root.cursorRest(root.cursorKey)
    if (kind === "hide") root.activateCursor()
    else if (kind === "act" || kind === "ask") {
      var f = root.findById(kind === "ask" ? rest : rest.slice(0, rest.lastIndexOf("|")))
      if (f && f.ignorable) root.hide(f.key, f.title)
    }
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
  readonly property real ramValue: report && report.memory && report.memory.total
    ? 100 * (report.memory.total - report.memory.available) / report.memory.total : -1
  readonly property real diskValue: report && report.disk && report.disk.pct !== undefined ? report.disk.pct : -1

  readonly property string usageText: {
    var u = report && report.usage ? report.usage : ({})
    if (u.tracked_days === undefined) return strings.t("usageSoon")
    if (u.tracked_days < 30) return strings.t("usageIn").arg(num(30 - Math.floor(u.tracked_days)))
    var n = (u.never || []).length + (u["30"] || []).length + (u["60"] || []).length + (u["90"] || []).length
    return n ? strings.tn("usageCount", n).arg(num(n)) : strings.t("usageNone")
  }

  FileView {
    id: reportFile
    path: root.reportPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try {
        root.report = JSON.parse(text())
        root.reportBroken = false
        root.scanFinished()
      } catch (e) {
        root.reportBroken = true
      }
    }
  }

  Process {
    id: runner
    environment: ({ MALLOC_CONF: null })
    property string doneText: ""
    property string errorText: ""
    property string hideKey: ""
    property string hideTitle: ""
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
      if (exitCode === 0 && runner.hideKey) {
        root.undoKey = runner.hideKey
        root.undoTitle = runner.hideTitle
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
  Timer { id: undoTimer; interval: 6000; onTriggered: root.undoKey = "" }

  // Keeps "checked 3 min ago" honest, only while the panel is open.
  Timer {
    interval: 30000
    repeat: true
    running: root.opened
    triggeredOnStart: true
    onTriggered: root.now = Date.now() / 1000
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.warnCount > 0 ? "󰃢 " + root.num(root.warnCount) : "󰃢"
    active: root.level === "alert"
    foreground: root.level === "warn" || root.reportBroken ? Commons.Color.warning : (root.bar ? root.bar.barForeground : Commons.Color.foreground)
    dimmed: (root.level === "ok" || root.level === "none") && !root.reportBroken
    tooltipText: root.reportBroken ? strings.t("broken")
      : root.needsSetup ? strings.t("notSetUp")
      : root.level === "none" ? strings.t("noReport")
      : root.warnCount === 0 ? strings.t("tooltipOk")
      : root.warnCount === 1 ? root.plain(root.urgent[0].title)
      : strings.t("tooltipMore").arg(root.plain(root.urgent[0].title)).arg(root.num(root.warnCount - 1))
    onPressed: function() { root.toggle() }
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

  // The small × that hides a finding (undo appears for a few seconds, and Hidden lists it).
  component Dismiss: Rectangle {
    id: dismiss
    property string findingKey: ""
    property string findingTitle: ""
    readonly property bool hasCursor: root.cursorKey === "hide|" + findingKey
    width: Style.space(22)
    height: width
    radius: Math.min(4, Style.cornerRadius || 0)
    color: dismissHover.hovered || hasCursor ? root.hoverFill : "transparent"
    onHasCursorChanged: if (hasCursor) root.reveal(dismiss)
    CursorRing { visible: dismiss.hasCursor }
    Text {
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: "󰅖"
      color: dismissHover.hovered || dismiss.hasCursor ? Commons.Color.urgent : root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.caption
    }
    HoverHandler { id: dismissHover; cursorShape: Qt.PointingHandCursor }
    TapHandler { enabled: !runner.running; onTapped: root.hide(dismiss.findingKey, dismiss.findingTitle) }
    PanelToolTip { visible: dismissHover.hovered; text: strings.t("hide") }
  }

  // A ring that fills to a percentage, the number in the middle, a short fact below.
  component Ring: Item {
    id: ring
    property real value: -1
    property string label: ""
    property string fact: ""
    property color tint: Commons.Color.accent
    width: Style.space(96)
    height: dial.height + caption.implicitHeight + factLabel.implicitHeight + Style.space(6)
    onValueChanged: dial.requestPaint()
    onTintChanged: dial.requestPaint()
    Connections { target: root; function onFgChanged() { dial.requestPaint() } }

    Canvas {
      id: dial
      width: Style.space(60)
      height: width
      anchors.horizontalCenter: parent.horizontalCenter
      onPaint: {
        var ctx = getContext("2d")
        ctx.reset()
        var c = width / 2, r = c - Style.space(4)
        ctx.lineWidth = Style.space(5)
        ctx.lineCap = "round"
        ctx.globalAlpha = 0.14
        ctx.strokeStyle = String(root.fg)
        ctx.beginPath()
        ctx.arc(c, c, r, 0, 2 * Math.PI)
        ctx.stroke()
        if (ring.value >= 0) {
          ctx.globalAlpha = 1
          ctx.strokeStyle = String(ring.tint)
          ctx.beginPath()
          ctx.arc(c, c, r, -Math.PI / 2, -Math.PI / 2 + 2 * Math.PI * Math.min(100, Math.max(1, ring.value)) / 100)
          ctx.stroke()
        }
      }
      Label {
        anchors.centerIn: parent
        text: ring.value < 0 ? "–" : root.num(Math.round(ring.value)) + "%"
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

  // One folded row: icon, name, a value on the right, opens on click or Enter.
  component FoldRow: Item {
    id: fold
    property string foldKey: ""
    property string icon: ""
    property string title: ""
    property string trailing: ""
    property bool foldable: true
    property bool tappable: foldable
    readonly property bool open: root.isOpen(foldKey)
    readonly property bool hasCursor: root.cursorKey === "fold|" + foldKey
    width: parent ? parent.width : 0
    height: Style.space(34)
    onHasCursorChanged: if (hasCursor) root.reveal(fold)

    Rectangle {
      anchors.fill: parent
      radius: Math.min(4, Style.cornerRadius || 0)
      color: (hover.hovered && fold.tappable) || fold.hasCursor ? root.hoverFill : root.faint
      CursorRing { visible: fold.hasCursor }
    }
    HoverHandler { id: hover; cursorShape: fold.tappable ? Qt.PointingHandCursor : Qt.ArrowCursor }
    TapHandler { enabled: fold.tappable; onTapped: { root.cursorKey = "fold|" + fold.foldKey; root.activateCursor() } }

    Label {
      id: foldIcon
      anchors.left: parent.left
      anchors.leftMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      text: fold.icon
      color: root.dim
    }
    Label {
      anchors.left: foldIcon.right
      anchors.leftMargin: Style.space(10)
      anchors.right: trail.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      text: fold.title
      font.pixelSize: Style.font.bodySmall
    }
    Label {
      id: trail
      anchors.right: chevron.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      width: Math.min(implicitWidth, fold.width * 0.45)
      text: fold.trailing
      color: root.dim
      font.pixelSize: Style.font.caption
    }
    Label {
      id: chevron
      anchors.right: parent.right
      anchors.rightMargin: Style.space(10)
      anchors.verticalCenter: parent.verticalCenter
      text: !fold.foldable ? "" : fold.open ? "󰅀" : (Commons.I18n.rightToLeft ? "󰅁" : "󰅂")
      color: root.dim
      font.pixelSize: Style.font.caption
    }
  }

  // The buttons of one finding, plus nothing else; shared by cards and notes.
  component ActionRow: Flow {
    id: actionRow
    property var f: null
    spacing: Style.space(6)
    // Ask agent on every warning card (not on info notes), once omarchy-agent is installed.
    readonly property bool askable: !!(f && f.ask && f.level !== "info" && root.report && root.report.agent)
    visible: !!f && ((f.actions || []).length > 0 || askable)
    Repeater {
      model: actionRow.f ? actionRow.f.actions : []
      delegate: SmallButton {
        required property var modelData
        required property int index
        readonly property string key: "act|" + actionRow.f.id + "|" + index
        normalText: root.plain(modelData.label)
        armedText: root.confirmLabel(modelData.kind)
        armed: root.armedKey === key
        hasCursor: root.cursorKey === key
        enabled: !runner.running
        onClicked: { root.cursorKey = key; root.press(key, actionRow.f.id, index, modelData) }
      }
    }
    SmallButton {
      visible: actionRow.askable
      normalText: "󰚩 " + strings.t("askAgent")
      hasCursor: !!actionRow.f && root.cursorKey === "ask|" + actionRow.f.id
      enabled: !runner.running
      onClicked: { root.cursorKey = "ask|" + actionRow.f.id; root.askAgent(actionRow.f.ask) }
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
      onDeleteRequested: { if (root.keyHeld) return; root.keyHeld = true; if (!root.bringCursorBack()) root.hideCursor() }
      Keys.onReleased: function(event) {
        if (!event.isAutoRepeat && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space
            || event.key === Qt.Key_Delete || event.key === Qt.Key_X)) root.keyHeld = false
      }
      onTextKey: function(t) {
        if (t === "r") root.checkNow()
        else if (t === "x") { if (!root.bringCursorBack()) root.hideCursor() }
        else if (t === "u" && root.undoKey) root.unhide(root.undoKey)
      }

      Column {
        id: frame
        anchors.fill: parent
        spacing: Style.space(14)

        // ---- status + three rings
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
              Label {
                anchors.centerIn: parent
                text: root.reportBroken ? "󰀨" : root.needsSetup ? "󰒓" : root.level === "ok" || root.level === "none" ? "󰗠" : (root.level === "alert" ? "󰀨" : "󰃢")
                color: root.levelTint
                font.pixelSize: Style.font.title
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
            anchors.horizontalCenter: parent.horizontalCenter
            spacing: Style.space(14)
            visible: !!root.report
            Ring {
              value: root.cpuValue
              label: strings.t("cpu")
              tint: root.ringTint("cpu")
              fact: root.report && root.report.pressure ? strings.t("waitingPct").arg(root.num(root.report.pressure.cpu || 0)) : ""
            }
            Ring {
              value: root.ramValue
              label: strings.t("ram")
              tint: root.ringTint("ram")
              fact: root.report && root.report.memory && root.report.memory.swap_used
                ? strings.t("swapUsed").arg(root.human(root.report.memory.swap_used)) : ""
            }
            Ring {
              value: root.diskValue
              label: strings.t("disk")
              tint: root.ringTint("disk")
              fact: root.report && root.report.disk ? strings.t("left").arg(root.human(root.report.disk.free)) : ""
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
              model: root.urgent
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
                    // Long titles wrap to two lines; icon and × stay beside the first one.
                    readonly property real lineTop: Math.max(0, (cardDismiss.height - cardIcon.implicitHeight) / 2)
                    height: Math.max(cardTitle.implicitHeight + lineTop, cardDismiss.height)
                    Label {
                      id: cardIcon
                      anchors.left: parent.left
                      anchors.top: parent.top
                      anchors.topMargin: parent.lineTop
                      text: card.modelData.level === "alert" ? "󰀨" : (root.sectionIcons[card.modelData.section] || "󰃢")
                      color: root.levelColor(card.modelData.level)
                    }
                    Label {
                      id: cardTitle
                      anchors.left: cardIcon.right
                      anchors.leftMargin: Style.space(8)
                      anchors.right: cardDismiss.visible ? cardDismiss.left : parent.right
                      anchors.rightMargin: Style.space(6)
                      anchors.top: parent.top
                      anchors.topMargin: parent.lineTop
                      text: root.plain(card.modelData.title)
                      font.bold: true
                      wrapMode: Text.Wrap
                      maximumLineCount: 2
                    }
                    Dismiss {
                      id: cardDismiss
                      anchors.right: parent.right
                      anchors.top: parent.top
                      visible: !!card.modelData.ignorable
                      findingKey: String(card.modelData.key)
                      findingTitle: root.plain(card.modelData.title)
                    }
                  }
                  Label {
                    width: parent.width
                    visible: text !== ""
                    text: root.plain(card.modelData.detail)
                    color: root.dim
                    font.pixelSize: Style.font.caption
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                  }
                  ActionRow { width: parent.width; topPadding: Style.space(4); f: card.modelData }
                }
              }
            }

            // ---- clean: tick what to remove, one button, then "Freed X"
            Rectangle {
              id: freedBanner
              width: column.width
              visible: !!root.lastClean
              height: visible ? freedRow.implicitHeight + Style.space(20) : 0
              radius: Math.min(6, Style.cornerRadius || 0)
              readonly property color tint: root.cleanFailed ? Commons.Color.urgent : Commons.Color.accent
              color: Qt.rgba(tint.r, tint.g, tint.b, 0.14)
              Row {
                id: freedRow
                anchors.centerIn: parent
                spacing: Style.space(10)
                Label { id: freedGlyph; text: root.cleanFailed ? "󰀨" : "󰄬"; color: freedBanner.tint; font.pixelSize: Style.font.title; anchors.verticalCenter: parent.verticalCenter }
                Label {
                  anchors.verticalCenter: parent.verticalCenter
                  // Never wider than the banner minus its padding: wraps instead of touching the edges.
                  width: Math.min(implicitWidth, freedBanner.width - 2 * Style.space(12) - freedGlyph.width - freedRow.spacing)
                  wrapMode: Text.Wrap
                  text: root.cleanFailed ? strings.t("cleanedPartly")
                    : root.lastClean && root.lastClean.freed > 0 ? strings.t("freed").arg(root.human(root.lastClean.freed))
                    : strings.t("cleaned")
                  font.pixelSize: Style.font.subtitle
                  font.bold: true
                }
              }
            }

            Column {
              width: column.width
              visible: !!root.report
              spacing: Style.space(4)

              Item {
                width: parent.width
                height: cleanTitle.implicitHeight + Style.space(4)
                Label {
                  id: cleanTitle
                  anchors.left: parent.left
                  text: root.reclaim.length ? strings.t("cleanTitle") : strings.t("nothingToClean")
                  font.pixelSize: Style.font.bodySmall
                  font.bold: true
                  color: root.reclaim.length ? root.fg : root.dim
                }
                Label {
                  anchors.right: parent.right
                  anchors.rightMargin: root.sizeInset
                  visible: root.reclaim.length > 0
                  text: strings.t("canFree").arg(root.human(root.report && root.report.reclaim_total || 0))
                  color: root.dim
                  font.pixelSize: Style.font.caption
                }
              }

              Repeater {
                model: root.reclaim
                delegate: Rectangle {
                  id: pickRow
                  required property var modelData
                  readonly property bool canTick: root.tickable(modelData)
                  readonly property string key: (canTick ? "pick|" : "hide|") + modelData.key
                  readonly property bool on: root.picked(modelData)
                  readonly property bool hasCursor: root.cursorKey === key
                  width: column.width
                  height: Math.max(Style.space(36), pickText.implicitHeight + Style.space(12))
                  radius: Math.min(4, Style.cornerRadius || 0)
                  color: pickHover.hovered || hasCursor ? root.hoverFill : root.faint
                  CursorRing { visible: pickRow.hasCursor && pickRow.canTick }  // else the × carries it, as on cards
                  onHasCursorChanged: if (hasCursor) root.reveal(pickRow)
                  HoverHandler { id: pickHover; cursorShape: pickRow.canTick ? Qt.PointingHandCursor : Qt.ArrowCursor }
                  TapHandler { enabled: !runner.running && pickRow.canTick; onTapped: { root.cursorKey = pickRow.key; root.togglePick(pickRow.modelData.key) } }

                  Label {
                    id: box
                    anchors.left: parent.left
                    anchors.leftMargin: Style.space(10)
                    anchors.verticalCenter: parent.verticalCenter
                    // A row it can't safely clean shows an info mark; × on the right dismisses it.
                    text: !pickRow.canTick ? "󰋼" : pickRow.on ? "󰄵" : "󰄱"
                    color: pickRow.on ? Commons.Color.accent : root.dim
                    font.pixelSize: Style.font.subtitle
                  }
                  Column {
                    id: pickText
                    anchors.left: box.right
                    anchors.leftMargin: Style.space(10)
                    anchors.right: pickSize.left
                    anchors.rightMargin: Style.space(8)
                    anchors.verticalCenter: parent.verticalCenter
                    Label {
                      width: parent.width
                      text: root.plain(pickRow.modelData.what) + (pickRow.modelData.sudo && pickRow.canTick ? "  󰌾" : "")
                      font.pixelSize: Style.font.bodySmall
                      elide: Text.ElideMiddle
                    }
                    Label {
                      width: parent.width
                      visible: !!pickRow.modelData.detail
                      text: root.plain(pickRow.modelData.detail)
                      color: root.dim
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideMiddle
                    }
                  }
                  Label {
                    id: pickSize
                    // Same right edge on every row, with or without the ×.
                    anchors.right: parent.right
                    anchors.rightMargin: root.sizeInset
                    anchors.verticalCenter: parent.verticalCenter
                    text: pickRow.modelData.size ? root.human(pickRow.modelData.size) : ""
                    color: pickRow.on ? root.fg : root.dim
                    font.pixelSize: Style.font.bodySmall
                    font.bold: pickRow.on
                  }
                  Dismiss {
                    id: pickDismiss
                    anchors.right: parent.right
                    anchors.rightMargin: Style.space(6)
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !pickRow.canTick
                    findingKey: String(pickRow.modelData.key)
                    findingTitle: root.plain(pickRow.modelData.what)
                  }
                }
              }

              Button {
                width: parent.width
                visible: root.reclaim.length > 0
                topPadding: Style.space(8)
                iconText: root.armedKey === "clean" ? "󰆴" : "󰃢"
                text: !root.chosen.length ? strings.t("tickSomething")
                  : root.armedKey === "clean"
                    ? (root.chosenSize > 0 ? strings.t("deleteSize").arg(root.human(root.chosenSize)) : strings.t("deleteThese"))
                    : (root.chosenSize > 0 ? strings.t("cleanSize").arg(root.human(root.chosenSize)) : strings.t("cleanThese"))
                fontSize: Style.font.body
                foreground: root.armedKey === "clean" ? Commons.Color.urgent : root.fg
                fontFamily: root.fontFamily
                bordered: true
                hasCursor: root.cursorKey === "btn|clean"
                onHasCursorChanged: if (hasCursor) root.reveal(this)
                CursorRing { visible: parent.hasCursor }
                enabled: root.chosen.length > 0 && !runner.running
                onClicked: { root.cursorKey = "btn|clean"; root.cleanNow() }
              }
              Label {
                width: parent.width
                visible: root.chosenSudo && root.reclaim.length > 0
                horizontalAlignment: Text.AlignHCenter
                text: strings.t("needsPassword")
                color: root.dim
                font.pixelSize: Style.font.caption
              }
            }

            FoldRow {
              visible: !!root.report
              foldKey: "busy"
              foldable: root.busyHasData
              icon: "󰓅"
              title: strings.t("busiest")
              trailing: root.report && root.report.top_cpu && root.report.top_cpu.length
                ? root.plain(root.report.top_cpu[0].name) + " " + root.num(root.report.top_cpu[0].cpu) + "%" : ""
            }
            Column {
              width: parent.width
              visible: root.isOpen("busy")
              leftPadding: Style.space(34)
              spacing: Style.space(2)
              Repeater {
                model: root.report && root.report.top_cpu ? root.report.top_cpu.slice(0, 3).map(function(t) {
                  return { name: t.name, value: root.num(t.cpu) + "% " + strings.t("cpu") } }).concat(
                  (root.report.top_ram || []).slice(0, 3).map(function(t) {
                  return { name: t.name, value: root.human(t.anon) + " " + strings.t("ram") } })) : []
                delegate: Item {
                  required property var modelData
                  width: column.width - Style.space(44)
                  height: busyName.implicitHeight
                  Label { id: busyName; anchors.left: parent.left; width: parent.width - busyValue.implicitWidth - Style.space(8); text: root.plain(modelData.name); font.pixelSize: Style.font.caption }
                  Label { id: busyValue; anchors.right: parent.right; text: modelData.value; color: root.dim; font.pixelSize: Style.font.caption }
                }
              }
            }

            FoldRow {
              visible: root.space.length > 0
              foldKey: "space"
              icon: "󰉋"
              title: strings.t("biggest")
              trailing: root.space.length
                ? root.plain(String(root.space[0].path).split("/").pop()) + " " + root.human(root.space[0].size) : ""
            }
            Column {
              id: spaceList
              width: parent.width
              visible: root.isOpen("space") && root.space.length > 0
              leftPadding: Style.space(28)
              spacing: Style.space(2)
              Repeater {
                model: root.isOpen("space") ? root.space : []
                delegate: Rectangle {
                  id: spaceRow
                  required property var modelData
                  readonly property string key: "open|" + modelData.dir
                  readonly property bool hasCursor: root.cursorKey === key
                  width: column.width - Style.space(28)
                  height: spacePath.implicitHeight + Style.space(10)
                  radius: Math.min(4, Style.cornerRadius || 0)
                  color: spaceHover.hovered || hasCursor ? root.hoverFill : "transparent"
                  onHasCursorChanged: if (hasCursor) root.reveal(spaceRow)
                  CursorRing { visible: spaceRow.hasCursor }
                  HoverHandler { id: spaceHover; cursorShape: Qt.PointingHandCursor }
                  TapHandler { onTapped: { root.cursorKey = spaceRow.key; root.activateCursor() } }
                  Label {
                    id: spacePath
                    anchors.left: parent.left
                    anchors.leftMargin: Style.space(6)
                    anchors.right: spaceSize.left
                    anchors.rightMargin: Style.space(8)
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.plain(spaceRow.modelData.path)
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideMiddle
                  }
                  Label {
                    id: spaceSize
                    anchors.right: parent.right
                    anchors.rightMargin: Style.space(10)
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.human(spaceRow.modelData.size)
                    color: root.dim
                    font.pixelSize: Style.font.caption
                  }
                }
              }
              Label {
                leftPadding: Style.space(6)
                text: strings.t("measured").arg(root.ago(root.report && root.report.times ? root.report.times.daily : 0))
                color: root.dim
                font.pixelSize: Style.font.caption
              }
            }

            Repeater {
              model: root.noteSections
              delegate: Column {
                id: sect
                required property string modelData
                width: column.width
                spacing: Style.space(6)
                FoldRow {
                  foldKey: sect.modelData
                  icon: root.sectionIcons[sect.modelData] || "󰃢"
                  title: root.sectionName(sect.modelData)
                  trailing: root.num((root.notesBySection[sect.modelData] || []).length)
                }
                Column {
                  width: parent.width
                  visible: root.isOpen(sect.modelData)
                  leftPadding: Style.space(34)
                  spacing: Style.space(8)
                  Repeater {
                    model: root.isOpen(sect.modelData) ? (root.notesBySection[sect.modelData] || []) : []
                    delegate: Column {
                      id: note
                      required property var modelData
                      width: sect.width - Style.space(44)
                      spacing: Style.space(2)
                      Item {
                        width: parent.width
                        height: Math.max(noteTitle.implicitHeight, noteDismiss.height)
                        Label {
                          id: noteTitle
                          anchors.left: parent.left
                          anchors.right: noteDismiss.visible ? noteDismiss.left : parent.right
                          anchors.rightMargin: Style.space(6)
                          anchors.verticalCenter: parent.verticalCenter
                          text: root.plain(note.modelData.title)
                          font.pixelSize: Style.font.bodySmall
                        }
                        Dismiss {
                          id: noteDismiss
                          anchors.right: parent.right
                          anchors.verticalCenter: parent.verticalCenter
                          visible: !!note.modelData.ignorable
                          findingKey: String(note.modelData.key)
                          findingTitle: root.plain(note.modelData.title)
                        }
                      }
                      Label {
                        width: parent.width
                        visible: text !== ""
                        text: root.plain(note.modelData.detail)
                        color: root.dim
                        font.pixelSize: Style.font.caption
                        elide: Text.ElideMiddle
                      }
                      ActionRow { width: parent.width; topPadding: Style.space(2); f: note.modelData }
                    }
                  }
                }
              }
            }

            FoldRow {
              visible: !!root.report
              foldKey: "usage"
              icon: "󰈙"
              title: strings.t("unused")
              trailing: root.usageText
              foldable: false
              tappable: root.unusedCount > 0
            }

            FoldRow {
              visible: root.hidden.length > 0
              foldKey: "hidden"
              icon: "󰈉"
              title: strings.t("hidden")
              trailing: root.num(root.hidden.length)
            }
            Column {
              width: parent.width
              visible: root.isOpen("hidden") && root.hidden.length > 0
              leftPadding: Style.space(34)
              spacing: Style.space(6)
              Repeater {
                model: root.isOpen("hidden") ? root.hidden : []
                delegate: Item {
                  id: hid
                  required property var modelData
                  width: column.width - Style.space(44)
                  height: Math.max(hidTitle.implicitHeight, hidButton.implicitHeight)
                  Label {
                    id: hidTitle
                    anchors.left: parent.left
                    anchors.right: hidButton.left
                    anchors.rightMargin: Style.space(8)
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.plain(hid.modelData.title)
                    color: root.dim
                    font.pixelSize: Style.font.caption
                  }
                  SmallButton {
                    id: hidButton
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    normalText: strings.t("showAgain")
                    hasCursor: root.cursorKey === "unhide|" + hid.modelData.key
                    enabled: !runner.running
                    onClicked: root.unhide(String(hid.modelData.key))
                  }
                }
              }
              Row {
                spacing: Style.space(8)
                SmallButton {
                  visible: !!(root.report && root.report.agent)
                  normalText: "󰚩 " + strings.t("askAgent")
                  hasCursor: root.cursorKey === "btn|agent"
                  enabled: !runner.running
                  onClicked: { root.cursorKey = "btn|agent"; root.askAgent() }
                }
                SmallButton {
                  normalText: strings.t("clearHidden")
                  armedText: strings.t("confirm.forget-hidden")
                  armed: root.armedKey === "btn|forget"
                  hasCursor: root.cursorKey === "btn|forget"
                  enabled: !runner.running
                  onClicked: { root.cursorKey = "btn|forget"; root.forgetHidden() }
                }
              }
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
            visible: root.undoKey !== ""
            height: visible ? undoRow.implicitHeight + Style.space(10) : 0
            radius: Math.min(4, Style.cornerRadius || 0)
            color: root.faint
            Label {
              anchors.left: parent.left
              anchors.leftMargin: Style.space(10)
              anchors.right: undoButton.left
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              text: strings.t("hiddenOne").arg(root.undoTitle)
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
              onClicked: root.unhide(root.undoKey)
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
              width: (parent.width - parent.spacing) * 0.65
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
            Button {
              width: (parent.width - parent.spacing) * 0.35
              iconText: "󰈙"
              text: strings.t("fullReport")
              fontSize: Style.font.bodySmall
              foreground: root.fg
              fontFamily: root.fontFamily
              bordered: true
              hasCursor: root.cursorKey === "btn|report"
              CursorRing { visible: parent.hasCursor }
              onClicked: root.openReport()
            }
          }

          Label {
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            text: root.needsSetup ? strings.t("keysSetup") : root.undoKey ? strings.t("keysUndo") : strings.t("keys")
            color: root.dim
            font.pixelSize: Style.font.caption
          }
        }
      }
    }
  }
}
