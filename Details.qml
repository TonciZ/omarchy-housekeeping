import QtQuick
import QtQuick.Controls as QQC
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons

// The window behind the panel: everything about each issue, what is ignored, the log of every
// decision, clean up, and what is busy. It shares the panel's state and runs its actions there
// (host = Panel.qml), and reads issues.json itself, because the panel doesn't need the log.
FloatingWindow {
  id: win
  required property var host
  signal dismissed()

  title: "Housekeeping"
  color: Commons.Color.background
  implicitWidth: Style.space(860)
  implicitHeight: Style.space(720)
  minimumSize: Qt.size(Style.space(520), Style.space(420))
  onVisibleChanged: if (!visible) dismissed()

  readonly property var tabs: ["decide", "history", "clean", "system"]
  property string tab: "decide"
  property int openIssue: 0
  property bool everything: false  // Log: also what opened and closed by itself
  property var issues: []

  readonly property var ignored: issues.filter(function(i) { return i.status === "later" || i.listed })
    .sort(function(a, b) { return b.t - a.t })
  readonly property var sections: host.sectionOrder.map(function(name) {
    return { name: name, items: host.findings.filter(function(f) { return f.section === name }) }
  }).filter(function(s) { return s.items.length > 0 })
    .sort(function(a, b) { return win.worst(b) - win.worst(a) })
  // Within a section: what one event changed stays together, everything else is on its own.
  readonly property var blocks: {
    var out = []
    sections.forEach(function(s) {
      host.groups.filter(function(g) { return g.section === s.name }).forEach(function(g, i, all) { out.push({ name: s.name, first: i === 0 || all[i - 1].items.length > 1, items: g.items }) })
    })
    return out
  }
  function worst(s) { return s.items.some(function(f) { return f.level === "alert" }) ? 2 : s.items.some(function(f) { return f.level === "warn" }) ? 1 : 0 }
  readonly property int logMax: 300
  // On a wide screen the content stays a readable column in the middle.
  readonly property real side: Math.max(Style.space(20), (width - Style.space(1000)) / 2)
  property string filter: "all"
  property string query: ""
  property string openGroup: ""
  // One row per issue, with where it stands now. What happened to several in the same minute
  // (one uninstall, one Accept all) is one row; an issue that needs you is never inside one.
  readonly property var history: {
    var q = query.toLowerCase()
    var l = issues.filter(function(i) {
      if (filter === "everyday" && i.status !== "noted") return false
      if (filter === "ignored" && !(i.status === "later" || i.listed)) return false
      if (filter === "decided" && !(i.events || []).some(function(e) { return e.by !== "check" && e.status !== "asked" })) return false
      return !q || ("hk-" + i.n + " " + i.title + " " + i.detail + " " + i.why).toLowerCase().indexOf(q) >= 0
    }).sort(function(a, b) { return b.t - a.t || a.n - b.n })
    var out = [], at = {}
    l.forEach(function(i) {
      var k = [i.status, i.by, i.section, win.word(i), Math.floor(i.t / 60)].join("|")
      if (i.status === "open" || !at[k]) { var g = { key: k, items: [i] }; out.push(g); if (i.status !== "open") at[k] = g }
      else at[k].items.push(i)
    })
    return out.slice(0, logMax)
  }

  function show(which, issue) {
    win.visible = true
    win.tab = tabs.indexOf(which) >= 0 ? which : "decide"
    win.focusNumber = 0
    win.openIssue = issue
    landLater.restart()
  }
  Timer { id: searchLater; interval: 1; onTriggered: search.forceActiveFocus() }
  function word(i) { var p = String(i.title).indexOf(": "); return p > 0 ? i.title.slice(0, p) : "" }
  function rest(i) { return host.plain(word(i) ? i.title.slice(word(i).length + 2) : i.title) }
  Timer { id: landLater; interval: 80; onTriggered: win.focusContent() }
  function focusContent() { scope.forceActiveFocus(); if (!win.openIssue || !win.focusRow(win.openIssue)) win.focusFirst() }
  function focusRow(n) {
    var b = tabRow.children[win.tabs.length - 1]
    for (var i = 0; b && i < 12 * win.order.length + 12; i++) {
      b = b.nextItemInFocusChain(true)
      if (b && b.landing && win.rowOf(b) && win.rowOf(b).number === n) { b.forceActiveFocus(Qt.TabFocusReason); return true }
    }
    return false
  }
  function focusTab() { var b = tabRow.children[win.tabs.indexOf(win.tab)]; if (b) b.forceActiveFocus(Qt.TabFocusReason) }
  // Land on the first row of the tab, so a, g and x work at once.
  function focusFirst() {
    var b = tabRow.children[win.tabs.length - 1]
    for (var i = 0; b && i < 12; i++) { b = b.nextItemInFocusChain(true); if (b && b.landing) { b.forceActiveFocus(Qt.TabFocusReason); return } }
    win.focusTab()
  }
  function rowOf(item) { for (var q = item; q && q !== body; q = q.parent) if (q.number !== undefined && q.f !== undefined) return q; return null }
  // a, g and x act on the row the focus is in, and only on what is in view: a closed row opens
  // first, one that is scrolled away comes back first.
  function rowKey(key, r) {
    if (!win.inView(r.headItem)) { win.reveal(r.headItem); return }
    if (key === Qt.Key_G) { if (host.hasAgent) host.askAgent([r.number]); return }
    if (!r.f) return
    if (key === Qt.Key_X) { if (r.f.can_later) host.later(r.f); return }
    if (!r.f.can_accept) return
    if (!r.open) { win.openIssue = r.number; return }
    if (!win.inView(r.acceptItem)) { win.reveal(r.acceptItem); r.acceptItem.forceActiveFocus(Qt.TabFocusReason); return }
    host.accept(r.f, "accept|" + r.number)
  }
  // Every refresh builds the rows again: the focus returns to the same issue, or to the one that
  // took its place.
  property int focusNumber: 0
  property int focusAt: 0
  readonly property var order: tab === "decide" ? [].concat.apply([], blocks.map(function(b) { return b.items.map(function(f) { return f.issue }) })) : []
  function remember(item) {
    var r = rowOf(item)
    focusNumber = r ? r.number : 0
    if (r && order.indexOf(focusNumber) >= 0) focusAt = order.indexOf(focusNumber)
  }
  onOrderChanged: if (visible && focusNumber) refocus.restart()
  Timer {
    id: refocus
    interval: 60
    onTriggered: {
      var now = scope.Window.activeFocusItem
      if (win.tab !== "decide" || (now && win.rowOf(now))) return
      var want = win.order.indexOf(win.focusNumber) >= 0 ? win.focusNumber : win.order[Math.min(win.focusAt, win.order.length - 1)]
      if (!want || !win.focusRow(want)) win.focusTab()
    }
  }
  function issueOf(n) { return issues.filter(function(i) { return i.n === n })[0] || null }
  function day(t) { return new Date(t * 1000).toLocaleString(Qt.locale(Commons.I18n.formatLocale), "d MMM yyyy, HH:mm") }
  function statusText(i) {
    if (i.status === "later" && i.until) return host.t("status.laterUntil").arg(new Date(i.until * 1000).toLocaleDateString(Qt.locale(Commons.I18n.formatLocale), "d MMM"))
    if (i.status === "noted" && i.temp) return host.t("status.notedShort")
    return host.t(i.status === "accepted" && !i.can_later ? "accepted" : "status." + i.status)
  }
  function eventText(s) { return host.t(s === "open" ? "opened" : "status." + s) }
  function statusColor(s) {
    return s === "fixed" || s === "accepted" ? Commons.Color.accent : s === "answered" ? Commons.Color.warning : host.dim
  }
  function who(by) { return host.t("by." + by) }
  // Keeps the focused control in view; a click lands on what is already visible.
  function reveal(item) {
    for (var q = item; q && q !== body; q = q.parent) {}
    if (!q) return
    var p = item.mapToItem(body, 0, 0)
    if (p.y < flick.contentY) flick.contentY = Math.max(0, p.y - Style.space(12))
    else if (p.y + item.height > flick.contentY + flick.height)
      flick.contentY = Math.min(Math.max(0, flick.contentHeight - flick.height), p.y + item.height - flick.height + Style.space(12))
  }
  function inView(item) {
    for (var q = item; q && q !== body; q = q.parent) {}
    if (!q) return true
    var p = item.mapToItem(body, 0, 0)
    return p.y >= flick.contentY - 1 && p.y + Math.min(item.height, flick.height) <= flick.contentY + flick.height + 1
  }
  onTabChanged: { flick.contentY = 0; host.armedKey = "" }

  FileView {
    path: win.host.stateHome + "/omarchy-housekeeping/issues.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try {
        var all = JSON.parse(text()).issues
        win.issues = Object.keys(all).map(function(k) { return all[k] })
      } catch (e) {}  // half a file can't happen (it is replaced whole); a broken one keeps the last list
    }
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: win.host.fg
    font.family: win.host.fontFamily
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  // Focus is Qt's own here: Tab and the arrows walk through every control in the window.
  component Control: Rectangle {
    id: ctl
    property bool enabledNow: true
    readonly property bool hot: hover.hovered || activeFocus
    property bool landing: false
    signal pressed()
    activeFocusOnTab: enabledNow
    radius: Math.min(4, Style.cornerRadius || 0)
    color: hot && enabledNow ? win.host.hoverFill : "transparent"
    opacity: enabledNow ? 1 : 0.5
    onActiveFocusChanged: if (activeFocus) { win.reveal(ctl); win.remember(ctl) }
    HoverHandler { id: hover; cursorShape: ctl.enabledNow ? Qt.PointingHandCursor : Qt.ArrowCursor }
    TapHandler { enabled: ctl.enabledNow; onTapped: { ctl.forceActiveFocus(); ctl.pressed() } }
    // A held key is one press: its repeats never confirm what the first press armed.
    Keys.onPressed: function(event) {
      if (event.key !== Qt.Key_Return && event.key !== Qt.Key_Enter && event.key !== Qt.Key_Space) return
      event.accepted = true
      if (event.isAutoRepeat || !enabledNow) return
      // Scrolled out of view: only bring it back, so nothing is asked or confirmed off screen.
      if (win.inView(ctl)) ctl.pressed()
      else win.reveal(ctl)
    }
    Rectangle {
      anchors.fill: parent
      z: 10
      visible: ctl.activeFocus
      color: "transparent"
      radius: ctl.radius
      border.width: 2
      border.color: win.host.fg
    }
  }

  component Btn: Control {
    id: btn
    property string label: ""
    property string armedLabel: ""
    property string armKey: ""
    readonly property bool armed: armKey !== "" && win.host.armedKey === armKey
    enabledNow: !win.host.busy
    implicitWidth: Math.max(btnText.implicitWidth, probe.advanceWidth) + Style.space(20)
    implicitHeight: btnText.implicitHeight + Style.space(10)
    border.width: 1
    border.color: Qt.rgba(win.host.fg.r, win.host.fg.g, win.host.fg.b, 0.25)
    TextMetrics { id: probe; font: btnText.font; text: btn.armedLabel }
    Label {
      id: btnText
      anchors.centerIn: parent
      text: btn.armed ? btn.armedLabel : btn.label
      color: btn.armed ? Commons.Color.urgent : win.host.fg
      font.pixelSize: Style.font.bodySmall
    }
  }

  component Empty: Label {
    width: parent ? parent.width : 0
    color: win.host.dim
    wrapMode: Text.Wrap
    topPadding: Style.space(8)
  }

  // One issue: a line, and when opened everything known about it. `f` (what the last check found,
  // with its buttons) is null for one that only exists in the log or on the ignore list.
  component IssueRow: Rectangle {
    id: row
    property int number: 0
    property var f: null
    readonly property var i: win.issueOf(number) || ({ n: number, title: f ? f.title : "", status: f ? f.status : "open", t: 0, events: [] })
    readonly property bool open: win.openIssue === number || (!!f && win.host.findings.length <= 4)
    readonly property string level: f ? f.level : "info"
    readonly property bool change: win.host.isChange(f)
    property alias headItem: head
    property alias acceptItem: acceptBtn
    // The changed lines come straight from the files when the row is open; they are stored nowhere.
    readonly property string diffKey: open && f && f.key.indexOf("persist:") === 0 && f.key.indexOf("persist:guard:") !== 0 ? number + "@" + f.rev : ""
    property var diff: []
    onDiffKeyChanged: loadDiff()
    function loadDiff() { row.diff = []; differ.running = false; if (diffKey) { differ.lines = []; differ.running = true } }
    Process {
      id: differ
      property var lines: []
      environment: ({ MALLOC_CONF: null })
      command: [win.host.tool, "diff", String(row.number)]
      stdout: SplitParser { onRead: function(line) { differ.lines.push(String(line)) } }
      onExited: function(code) { row.diff = code === 0 ? differ.lines.slice() : [win.host.t("noDiff")] }
    }
    width: parent ? parent.width : 0
    height: head.height + (open ? more.implicitHeight + Style.space(14) : 0)
    radius: Math.min(6, Style.cornerRadius || 0)
    color: win.host.faint
    onOpenChanged: if (win.openIssue === number) Qt.callLater(function() { head.forceActiveFocus(); win.reveal(row) })
    Component.onCompleted: if (win.openIssue === number) Qt.callLater(function() { head.forceActiveFocus(); win.reveal(row) })

    Control {
      id: head
      landing: true
      width: parent.width
      height: Math.max(Style.space(36), headTitle.implicitHeight + Style.space(14))
      onPressed: win.openIssue = row.open ? 0 : row.number
      Label {
        id: headNumber
        x: Style.space(12)
        width: Style.space(58)
        anchors.verticalCenter: parent.verticalCenter
        text: "HK-" + row.number
        color: row.level === "info" ? win.host.dim : win.host.levelColor(row.level)
        font.pixelSize: Style.font.bodySmall
        font.bold: row.level !== "info"
      }
      Label {
        id: headTitle
        anchors.left: headNumber.right
        anchors.leftMargin: Style.space(8)
        anchors.right: headStatus.left
        anchors.rightMargin: Style.space(12)
        anchors.verticalCenter: parent.verticalCenter
        text: win.host.plain(row.i.title) + (row.change && !row.open && row.f.key.indexOf("persist:guard:") !== 0 ? "   " + win.host.entryOf(row.f) : "") + (row.f && row.f.more ? " (" + win.host.num(row.f.more + 1) + "×)" : "")
        font.bold: row.open
        wrapMode: row.open ? Text.Wrap : Text.NoWrap
      }
      Label {
        id: headStatus
        anchors.right: parent.right
        anchors.rightMargin: Style.space(12)
        anchors.verticalCenter: parent.verticalCenter
        text: win.tab === "history" ? (row.i.status === "noted" ? "" : row.i.status === "open" || row.i.status === "noted" || row.i.by === "check" ? "" : win.who(row.i.by) + ": ") + win.statusText(row.i) + "   " + win.day(row.i.t)
          : row.i.status === "open" ? (row.i.temp ? win.host.t("temporary") : "") : win.statusText(row.i)
        color: win.statusColor(row.i.status)
        font.pixelSize: Style.font.caption
      }
    }

    Column {
      id: more
      visible: row.open
      anchors.top: head.bottom
      x: Style.space(12)
      width: parent.width - 2 * x
      spacing: Style.space(8)
      Label {
        width: parent.width
        visible: text !== ""
        text: win.host.plain(row.f ? row.f.detail : row.i.detail)
        wrapMode: Text.Wrap
        font.pixelSize: Style.font.bodySmall
      }
      Label {
        width: parent.width
        visible: text !== ""
        text: row.f ? win.host.whyLine(row.f) : ""
        wrapMode: Text.Wrap
        font.pixelSize: Style.font.bodySmall
      }
      Rectangle {
        width: parent.width
        visible: row.diff.length > 0
        height: visible ? diffColumn.implicitHeight + Style.space(16) : 0
        color: win.host.faint
        Column {
          id: diffColumn
          x: Style.space(10); y: Style.space(8)
          width: parent.width - 2 * x
          Label { text: win.host.t("whatChanged"); color: win.host.dim; font.pixelSize: Style.font.caption; bottomPadding: Style.space(4) }
          Repeater {
            model: row.diff
            delegate: Label {
              required property string modelData
              width: diffColumn.width
              text: modelData  // printable already: the tool replaces control and bidi characters
              wrapMode: Text.WrapAnywhere
              elide: Text.ElideNone
              color: modelData.charAt(0) === "+" ? Commons.Color.accent : modelData.charAt(0) === "-" ? Commons.Color.urgent : win.host.fg
              font.pixelSize: Style.font.bodySmall
            }
          }
        }
      }
      Label {
        width: parent.width
        visible: text !== ""
        text: row.f ? win.host.noteLine(row.f) : row.i.why ? win.who(row.i.by) + ": " + win.host.plain(row.i.why) : ""
        color: Commons.Color.accent
        wrapMode: Text.Wrap
        font.pixelSize: Style.font.bodySmall
      }
      Label {
        width: parent.width
        wrapMode: Text.Wrap
        text: win.host.t(row.i.temp ? "kindTemporary" : "kindLasting") + "  ·  "
          + win.host.tn("seen", row.i.times || 1).arg(win.host.num(row.i.times || 1)).arg(row.i.first ? win.day(row.i.first) : "")
        color: win.host.dim
        font.pixelSize: Style.font.caption
      }
      Flow {
        width: parent.width
        spacing: Style.space(8)
        Btn {
          id: acceptBtn
          visible: !!(row.f && row.f.can_accept)
          label: win.host.t(row.change ? "mine" : "forGood")
          armedLabel: row.change ? win.host.t("confirm.mine") : ""
          armKey: "accept|" + row.number
          onPressed: win.host.accept(row.f, armKey)
        }
        Btn {
          visible: !!(row.f && row.f.can_later)
          label: win.host.t("later")
          onPressed: win.host.later(row.f)
        }
        Btn {
          visible: !row.f && (row.i.status === "later" || !!row.i.listed)
          label: win.host.t("showAgain")
          onPressed: win.host.setIssues("open", [row.number], win.host.t("shownAgain"))
        }
        Btn {
          visible: win.host.hasAgent
          label: win.host.t("askAgent")
          onPressed: win.host.askAgent([row.number])
        }
        Btn {
          visible: !!row.f && !row.change
          label: win.host.t("markFixed")
          onPressed: win.host.setIssues("fixed", [row.number], win.host.t("markedFixed"))
        }
        Repeater {
          model: row.open && row.f ? row.f.actions : []
          delegate: Btn {
            required property var modelData
            required property int index
            visible: modelData.kind !== "accept-baseline" && modelData.kind !== "accept-known"
            label: win.host.plain(modelData.label)
            armedLabel: win.host.needsConfirm(modelData.kind) ? win.host.confirmLabel(modelData.kind) : ""
            armKey: "act|" + row.number + "|" + index
            onPressed: win.host.press(armKey, row.f.id, index, modelData)
          }
        }
      }
      Column {
        width: parent.width
        spacing: Style.space(2)
        Repeater {
          model: row.open ? (row.i.events || []).slice().reverse().slice(0, 8) : []
          delegate: Label {
            required property var modelData
            width: more.width
            text: win.day(modelData.t) + "   " + win.eventText(modelData.status) + "   " + win.who(modelData.by)
              + (modelData.why ? "   " + win.host.plain(modelData.why) : "")
            color: win.host.dim
            font.pixelSize: Style.font.caption
          }
        }
      }
    }
  }

  component Head: Item {
    id: hd
    property string title: ""
    default property alias buttons: hdButtons.data
    width: parent ? parent.width : 0
    height: Math.max(hdTitle.implicitHeight, hdButtons.implicitHeight) + Style.space(6)
    Label { id: hdTitle; anchors.left: parent.left; anchors.right: hdButtons.left; anchors.rightMargin: Style.space(10); anchors.verticalCenter: parent.verticalCenter; text: hd.title; font.bold: true }
    Row { id: hdButtons; anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; spacing: Style.space(8) }
  }

  FocusScope {
    id: scope
    anchors.fill: parent
    focus: true
    Keys.onPressed: function(event) {
      var at = scope.Window.activeFocusItem, r = win.rowOf(at)
      if (event.key === Qt.Key_Escape) win.visible = false
      else if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
        var next = at ? at.nextItemInFocusChain(event.key === Qt.Key_Down) : null
        if (next) next.forceActiveFocus(Qt.TabFocusReason)
      } else if (event.key >= Qt.Key_1 && event.key <= Qt.Key_4) { win.openIssue = 0; win.tab = win.tabs[event.key - Qt.Key_1]; Qt.callLater(win.focusFirst) }
      else if (event.key === Qt.Key_Slash) { win.tab = "history"; searchLater.restart() }
      else if (event.isAutoRepeat && (event.key === Qt.Key_A || event.key === Qt.Key_G || event.key === Qt.Key_X)) {}
      else if (r && (event.key === Qt.Key_A || event.key === Qt.Key_G || event.key === Qt.Key_X)) win.rowKey(event.key, r)
      else if (event.key === Qt.Key_PageDown) flick.contentY = Math.min(Math.max(0, flick.contentHeight - flick.height), flick.contentY + flick.height * 0.9)
      else if (event.key === Qt.Key_PageUp) flick.contentY = Math.max(0, flick.contentY - flick.height * 0.9)
      else return
      event.accepted = true
    }

    Row {
      id: tabRow
      x: win.side
      y: Style.space(16)
      spacing: Style.space(6)
      Repeater {
        model: win.tabs
        delegate: Control {
          id: tabButton
          required property string modelData
          readonly property bool on: win.tab === modelData
          readonly property int count: modelData === "decide" ? win.host.groups.length : 0
          width: tabText.implicitWidth + Style.space(24)
          height: tabText.implicitHeight + Style.space(14)
          color: on ? Qt.rgba(win.host.fg.r, win.host.fg.g, win.host.fg.b, 0.14) : hot ? win.host.hoverFill : "transparent"
          onPressed: { win.tab = modelData; win.openIssue = 0 }
          Label {
            id: tabText
            anchors.centerIn: parent
            text: win.host.t("tab." + tabButton.modelData) + (tabButton.count ? "  " + win.host.num(tabButton.count) : "")
            font.bold: tabButton.on
            color: tabButton.on ? win.host.fg : win.host.dim
          }
        }
      }
    }

    Flickable {
      id: flick
      anchors { left: parent.left; right: parent.right; top: tabRow.bottom; bottom: foot.top; leftMargin: win.side; rightMargin: win.side; topMargin: Style.space(16); bottomMargin: Style.space(8) }
      contentHeight: body.implicitHeight
      clip: true
      boundsBehavior: Flickable.StopAtBounds
      readonly property bool overflows: contentHeight > height + 1
      QQC.ScrollBar.vertical: QQC.ScrollBar { id: bar; policy: flick.overflows ? QQC.ScrollBar.AlwaysOn : QQC.ScrollBar.AlwaysOff }

      Column {
        id: body
        width: flick.width - (flick.overflows ? bar.width + Style.space(8) : 0)
        spacing: Style.space(6)

        // ---- To decide
        Repeater {
          model: win.tab === "decide" ? win.blocks : []
          delegate: Column {
            id: sect
            required property var modelData
            readonly property var numbers: modelData.items.map(function(f) { return f.issue })
            readonly property var acceptable: modelData.items.filter(function(f) { return f.can_accept })
            width: body.width
            spacing: Style.space(6)
            bottomPadding: Style.space(12)
            Head {
              visible: sect.modelData.first || sect.numbers.length > 1
              title: (win.host.sectionIcons[sect.modelData.name] || "󱦡") + "  "
                + (sect.numbers.length > 1 ? win.host.t("foundTogether").arg(win.host.num(sect.numbers.length)) : win.host.sectionName(sect.modelData.name))
              Btn {
                visible: win.host.hasAgent && sect.numbers.length > 1
                label: win.host.t("askAll").arg(win.host.num(sect.numbers.length))
                onPressed: win.host.askAgent(sect.numbers)
              }
              Btn {
                visible: sect.numbers.length > 1 && sect.acceptable.length === sect.numbers.length
                label: win.host.t("acceptN").arg(win.host.num(sect.acceptable.length))
                armedLabel: win.host.t("confirm.mine")
                armKey: "all|" + sect.numbers.join(",")
                onPressed: win.host.acceptAll(sect.acceptable, armKey)
              }
            }
            Repeater {
              model: sect.modelData.items
              delegate: IssueRow { required property var modelData; number: modelData.issue; f: modelData; width: sect.width }
            }
          }
        }
        Empty { visible: win.tab === "decide" && win.blocks.length === 0; text: win.host.t("nothingToDecide"); color: win.host.fg; font.pixelSize: Style.font.subtitle }
        Empty { visible: win.tab === "decide"; text: win.host.t("everydayHint") }

        // ---- History
        Row {
          visible: win.tab === "history"
          spacing: Style.space(8)
          bottomPadding: Style.space(8)
          Rectangle {
            width: Style.space(330); height: chipAll.height
            color: win.host.faint; border.width: search.activeFocus ? 2 : 1
            border.color: search.activeFocus ? win.host.fg : win.host.dim
            Label { x: Style.space(10); anchors.verticalCenter: parent.verticalCenter; visible: !search.text; text: win.host.t("search"); color: win.host.dim; font.pixelSize: Style.font.bodySmall }
            TextInput { id: search; anchors.fill: parent; anchors.leftMargin: Style.space(10); verticalAlignment: TextInput.AlignVCenter; activeFocusOnTab: true; clip: true
              color: win.host.fg; font.family: win.host.fontFamily; font.pixelSize: Style.font.bodySmall
              onTextChanged: win.query = text
              Keys.onReturnPressed: Qt.callLater(win.focusFirst)
              Keys.onEscapePressed: { text = ""; Qt.callLater(win.focusFirst) } }
          }
          Btn { id: chipAll; enabledNow: true; label: win.host.t("filter.all"); color: win.filter === "all" ? win.host.hoverFill : "transparent"; onPressed: win.filter = "all" }
          Btn { enabledNow: true; label: win.host.t("filter.everyday"); color: win.filter === "everyday" ? win.host.hoverFill : "transparent"; onPressed: win.filter = "everyday" }
          Btn { enabledNow: true; label: win.host.t("filter.decided"); color: win.filter === "decided" ? win.host.hoverFill : "transparent"; onPressed: win.filter = "decided" }
          Btn { enabledNow: true; label: win.host.t("filter.ignored") + "  " + win.host.num(win.ignored.length); color: win.filter === "ignored" ? win.host.hoverFill : "transparent"; onPressed: win.filter = "ignored" }
        }
        Repeater {
          model: win.tab === "history" ? win.history : []
          delegate: Column {
            id: grp
            required property var modelData
            readonly property var items: modelData.items
            readonly property bool many: items.length > 2
            readonly property bool unfolded: !many || win.openGroup === modelData.key
            width: body.width
            spacing: Style.space(4)
            Control {
              id: grpHead
              landing: true
              visible: grp.many
              width: parent.width; height: Style.space(36)
              color: hot ? win.host.hoverFill : win.host.faint
              onPressed: win.openGroup = grp.unfolded ? "" : grp.modelData.key
              Label { x: Style.space(12); width: Style.space(58); anchors.verticalCenter: parent.verticalCenter; text: win.host.num(grp.items.length) + "×"; color: win.host.dim }
              Label { x: Style.space(78); width: parent.width - x - grpSide.implicitWidth - Style.space(24); anchors.verticalCenter: parent.verticalCenter
                text: grp.many ? (win.word(grp.items[0]) ? win.word(grp.items[0]) + ": " : "") + win.host.t("groupOf").arg(win.rest(grp.items[0])).arg(win.rest(grp.items[1])).arg(win.host.num(grp.items.length - 2)) : "" }
              Label { id: grpSide; anchors.right: parent.right; anchors.rightMargin: Style.space(12); anchors.verticalCenter: parent.verticalCenter; font.pixelSize: Style.font.caption; color: win.statusColor(grp.items[0].status)
                text: (grp.items[0].by === "check" ? "" : win.who(grp.items[0].by) + ": ") + win.statusText(grp.items[0]) + "   " + win.day(grp.items[0].t) }
            }
            Repeater {
              model: grp.unfolded ? grp.items : []
              delegate: IssueRow { required property var modelData; number: modelData.n; x: grp.many ? Style.space(20) : 0; width: grp.width - x }
            }
          }
        }
        Empty { visible: win.tab === "history" && win.history.length === 0; text: win.host.t("nothingFound") }

        // ---- Clean up: tick what to remove, one button, then "Freed X"
        Rectangle {
          width: body.width
          visible: win.tab === "clean" && !!win.host.lastClean
          height: freed.implicitHeight + Style.space(20)
          radius: Math.min(6, Style.cornerRadius || 0)
          readonly property color tint: win.host.cleanFailed ? Commons.Color.urgent : Commons.Color.accent
          color: Qt.rgba(tint.r, tint.g, tint.b, 0.14)
          Label {
            id: freed
            anchors.centerIn: parent
            width: Math.min(implicitWidth, parent.width - Style.space(24))
            wrapMode: Text.Wrap
            font.bold: true
            text: win.host.cleanFailed ? win.host.t("cleanedPartly")
              : win.host.lastClean && win.host.lastClean.freed > 0 ? win.host.t("freed").arg(win.host.human(win.host.lastClean.freed)) : win.host.t("cleaned")
          }
        }
        Repeater {
          model: win.tab === "clean" ? win.host.reclaim : []
          delegate: Control {
            id: pick
            required property var modelData
            readonly property bool canTick: win.host.tickable(modelData)
            readonly property bool on: win.host.picked(modelData)
            width: body.width
            height: pickText.implicitHeight + Style.space(16)
            color: hot ? win.host.hoverFill : win.host.faint
            enabledNow: !win.host.busy && canTick
            opacity: 1
            onPressed: win.host.togglePick(modelData.key)
            // A row it can't safely clean shows an info mark and can only be dismissed.
            Label { id: box; x: Style.space(12); anchors.verticalCenter: parent.verticalCenter; text: !pick.canTick ? "󰋼" : pick.on ? "󰄵" : "󰄱"; color: pick.on ? Commons.Color.accent : win.host.dim; font.pixelSize: Style.font.subtitle }
            Column {
              id: pickText
              anchors.left: box.right
              anchors.leftMargin: Style.space(12)
              anchors.right: pickSize.left
              anchors.rightMargin: Style.space(12)
              anchors.verticalCenter: parent.verticalCenter
              Label { width: parent.width; text: win.host.plain(pick.modelData.what) + (pick.modelData.sudo && pick.canTick ? "  󰌾" : ""); elide: Text.ElideMiddle }
              Label { width: parent.width; visible: !!pick.modelData.detail; text: win.host.plain(pick.modelData.detail); color: win.host.dim; font.pixelSize: Style.font.caption; elide: Text.ElideMiddle }
            }
            Label {
              id: pickSize
              anchors.right: pickHide.visible ? pickHide.left : parent.right
              anchors.rightMargin: Style.space(12)
              anchors.verticalCenter: parent.verticalCenter
              text: pick.modelData.size ? win.host.human(pick.modelData.size) : ""
              color: pick.on ? win.host.fg : win.host.dim
            }
            Btn {
              id: pickHide
              visible: !pick.canTick
              anchors.right: parent.right
              anchors.rightMargin: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              label: win.host.t("accept")
              onPressed: win.host.runTool(["ignore", pick.modelData.key], win.host.t("accepted"))
            }
          }
        }
        Row {
          visible: win.tab === "clean" && win.host.reclaim.length > 0
          topPadding: Style.space(8)
          spacing: Style.space(12)
          Btn {
            id: cleanButton
            enabledNow: win.host.chosen.length > 0 && !win.host.busy
            readonly property string amount: win.host.human(win.host.chosenSize)
            label: !win.host.chosen.length ? win.host.t("tickSomething")
              : "󱦡 " + (win.host.chosenSize > 0 ? win.host.t("cleanSize").arg(amount) : win.host.t("cleanThese"))
            armedLabel: "󰆴 " + (win.host.chosenSize > 0 ? win.host.t("deleteSize").arg(amount) : win.host.t("deleteThese"))
            armKey: "clean"
            onPressed: win.host.cleanNow()
          }
          Label { visible: win.host.chosenSudo; anchors.verticalCenter: cleanButton.verticalCenter; text: win.host.t("needsPassword"); color: win.host.dim; font.pixelSize: Style.font.caption }
        }
        Empty { visible: win.tab === "clean" && win.host.reclaim.length === 0; text: win.host.t("nothingToClean") }

        // ---- System: what is busy, the biggest folders, unused programs
        Head { visible: win.tab === "system"; title: win.host.t("busiest") }
        Repeater {
          model: win.tab === "system" && win.host.report ? (win.host.report.top_cpu || []).map(function(x) {
            return { name: x.name, value: win.host.num(x.cpu) + "% " + win.host.t("cpu") } }).concat(
            (win.host.report.top_ram || []).map(function(x) {
            return { name: x.name, value: win.host.human(x.anon) + " " + win.host.t("ram") } })) : []
          delegate: Item {
            required property var modelData
            width: body.width
            height: busyName.implicitHeight + Style.space(4)
            Label { id: busyName; x: Style.space(12); width: parent.width - busyValue.implicitWidth - Style.space(32); text: win.host.plain(modelData.name); font.pixelSize: Style.font.bodySmall }
            Label { id: busyValue; anchors.right: parent.right; anchors.rightMargin: Style.space(12); text: modelData.value; color: win.host.dim; font.pixelSize: Style.font.bodySmall }
          }
        }
        Item { visible: win.tab === "system"; width: 1; height: Style.space(8) }
        Head { visible: win.tab === "system" && win.host.space.length > 0; title: win.host.t("biggest") }
        Repeater {
          model: win.tab === "system" ? win.host.space : []
          delegate: Control {
            id: folder
            required property var modelData
            width: body.width
            height: folderPath.implicitHeight + Style.space(10)
            onPressed: win.host.openFolder(modelData.dir)
            Label { id: folderPath; x: Style.space(12); anchors.verticalCenter: parent.verticalCenter; width: parent.width - folderSize.implicitWidth - Style.space(32); text: win.host.plain(folder.modelData.path); elide: Text.ElideMiddle; font.pixelSize: Style.font.bodySmall }
            Label { id: folderSize; anchors.right: parent.right; anchors.rightMargin: Style.space(12); anchors.verticalCenter: parent.verticalCenter; text: win.host.human(folder.modelData.size); color: win.host.dim; font.pixelSize: Style.font.bodySmall }
          }
        }
        Empty { visible: win.tab === "system" && win.host.space.length > 0; text: win.host.t("measured").arg(win.host.ago(win.host.report && win.host.report.times ? win.host.report.times.daily : 0)); font.pixelSize: Style.font.caption }
        Item { visible: win.tab === "system"; width: 1; height: Style.space(8) }
        Head { visible: win.tab === "system"; title: win.host.t("unused") }
        Repeater {
          model: win.tab === "system" ? (win.unused || []) : []
          delegate: Label {
            required property string modelData
            x: Style.space(12)
            width: body.width - 2 * x
            wrapMode: Text.Wrap
            text: modelData
            font.pixelSize: Style.font.bodySmall
          }
        }
        Btn { visible: win.tab === "system"; enabledNow: true; label: "󰈙 " + win.host.t("fullReport"); onPressed: win.host.openReport() }
      }
    }

    Column {
      id: foot
      anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: win.side; rightMargin: win.side; bottomMargin: Style.space(12) }
      Label {
        width: parent.width
        text: win.host.status !== "" ? win.host.status : win.host.t("keysWindow")
        color: win.host.status !== "" && win.host.statusBad ? Commons.Color.urgent : win.host.dim
        font.pixelSize: Style.font.caption
      }
    }
  }

  readonly property var unused: {
    var u = host.report && host.report.usage ? host.report.usage : ({})
    if (u.tracked_days === undefined) return [host.t("usageSoon")]
    if (u.tracked_days < 30) return [host.t("usageIn").arg(host.num(30 - Math.floor(u.tracked_days)))]
    var out = ["never", "90", "60", "30"].filter(function(k) { return (u[k] || []).length > 0 }).map(function(k) {
      return host.t("unused." + k) + ": " + host.plain(u[k].slice(0, 40).join(", "))
    })
    return out.length ? out : [host.t("usageNone")]
  }
}
