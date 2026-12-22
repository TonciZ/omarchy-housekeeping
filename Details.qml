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

  readonly property var tabs: ["decide", "ignored", "log", "clean", "system"]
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
  function worst(s) { return s.items.some(function(f) { return f.level === "alert" }) ? 2 : s.items.some(function(f) { return f.level === "warn" }) ? 1 : 0 }
  readonly property int logMax: 300
  // On a wide screen the content stays a readable column in the middle.
  readonly property real side: Math.max(Style.space(20), (width - Style.space(1000)) / 2)
  readonly property var log: {
    var out = []
    issues.forEach(function(i) {
      (i.events || []).forEach(function(e) {
        if (win.everything || (e.by !== "check" && e.status !== "asked")) out.push({ issue: i, e: e })
      })
    })
    out.sort(function(a, b) { return b.e.t - a.e.t })
    return out.slice(0, logMax)
  }

  function show(which, issue) {
    win.visible = true
    win.tab = tabs.indexOf(which) >= 0 ? which : "decide"
    win.openIssue = issue
    Qt.callLater(win.focusContent)
  }
  function focusContent() { scope.forceActiveFocus(); if (!win.openIssue) win.focusTab() }
  function focusTab() { var b = tabRow.children[win.tabs.indexOf(win.tab)]; if (b) b.forceActiveFocus(Qt.TabFocusReason) }
  function issueOf(n) { return issues.filter(function(i) { return i.n === n })[0] || null }
  function day(t) { return new Date(t * 1000).toLocaleString(Qt.locale(Commons.I18n.formatLocale), "d MMM yyyy, HH:mm") }
  function statusText(i) {
    if (i.status === "later" && i.until) return host.t("status.laterUntil").arg(new Date(i.until * 1000).toLocaleDateString(Qt.locale(Commons.I18n.formatLocale), "d MMM"))
    return host.t("status." + i.status)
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
    signal pressed()
    activeFocusOnTab: enabledNow
    radius: Math.min(4, Style.cornerRadius || 0)
    color: hot && enabledNow ? win.host.hoverFill : "transparent"
    opacity: enabledNow ? 1 : 0.5
    onActiveFocusChanged: if (activeFocus) win.reveal(ctl)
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
    readonly property bool open: win.openIssue === number
    readonly property string level: f ? f.level : "info"
    width: parent ? parent.width : 0
    height: head.height + (open ? more.implicitHeight + Style.space(14) : 0)
    radius: Math.min(6, Style.cornerRadius || 0)
    color: win.host.faint
    onOpenChanged: if (open) Qt.callLater(function() { head.forceActiveFocus(); win.reveal(row) })
    Component.onCompleted: if (open) Qt.callLater(function() { head.forceActiveFocus(); win.reveal(row) })

    Control {
      id: head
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
        text: win.host.plain(row.i.title) + (row.f && row.f.more ? " (" + win.host.num(row.f.more + 1) + "×)" : "")
        font.bold: row.open
        wrapMode: row.open ? Text.Wrap : Text.NoWrap
      }
      Label {
        id: headStatus
        anchors.right: parent.right
        anchors.rightMargin: Style.space(12)
        anchors.verticalCenter: parent.verticalCenter
        text: row.i.status === "open" ? (row.i.temp ? win.host.t("temporary") : "") : win.statusText(row.i)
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
          visible: !!(row.f && row.f.can_accept)
          label: "󰄬 " + win.host.t("accept")
          armedLabel: win.host.t("confirm.accept-baseline")
          armKey: "accept|" + row.number
          onPressed: win.host.accept(row.f, armKey)
        }
        Btn {
          visible: !!(row.f && row.f.can_later)
          label: "󰅖 " + win.host.t("later")
          onPressed: win.host.later(row.f)
        }
        Btn {
          visible: !row.f && (row.i.status === "later" || !!row.i.listed)
          label: win.host.t("showAgain")
          onPressed: win.host.setIssues("open", [row.number], win.host.t("shownAgain"))
        }
        Btn {
          visible: win.host.hasAgent
          label: "󰚩 " + win.host.t("askAgent")
          onPressed: win.host.askAgent([row.number])
        }
        Btn {
          visible: !!row.f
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
      var at = scope.Window.activeFocusItem
      if (event.key === Qt.Key_Escape) win.visible = false
      else if (event.key === Qt.Key_Down || event.key === Qt.Key_Up) {
        var next = at ? at.nextItemInFocusChain(event.key === Qt.Key_Down) : null
        if (next) next.forceActiveFocus(Qt.TabFocusReason)
      } else if (event.key >= Qt.Key_1 && event.key <= Qt.Key_5) { win.tab = win.tabs[event.key - Qt.Key_1]; win.focusTab() }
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
          readonly property int count: modelData === "decide" ? win.host.findings.length : modelData === "ignored" ? win.ignored.length : 0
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
          model: win.tab === "decide" ? win.sections : []
          delegate: Column {
            id: sect
            required property var modelData
            readonly property var numbers: modelData.items.map(function(f) { return f.issue })
            readonly property var acceptable: modelData.items.filter(function(f) { return f.can_accept })
            width: body.width
            spacing: Style.space(6)
            bottomPadding: Style.space(12)
            Head {
              title: (win.host.sectionIcons[sect.modelData.name] || "󱦡") + "  " + win.host.sectionName(sect.modelData.name)
              Btn {
                visible: win.host.hasAgent && sect.numbers.length > 1
                label: "󰚩 " + win.host.t("askAll").arg(win.host.num(sect.numbers.length))
                onPressed: win.host.askAgent(sect.numbers)
              }
              Btn {
                visible: sect.acceptable.length > 1
                label: "󰄬 " + win.host.t("acceptN").arg(win.host.num(sect.acceptable.length))
                armedLabel: win.host.t("confirm.accept-baseline")
                armKey: "all|" + sect.modelData.name
                onPressed: win.host.acceptAll(sect.acceptable, armKey)
              }
            }
            Repeater {
              model: sect.modelData.items
              delegate: IssueRow { required property var modelData; number: modelData.issue; f: modelData; width: sect.width }
            }
          }
        }
        Empty { visible: win.tab === "decide" && win.sections.length === 0; text: win.host.t("nothingToDecide") }

        // ---- Ignored
        Head {
          visible: win.tab === "ignored" && win.ignored.length > 0
          title: win.host.t("ignoredHint")
          Btn {
            visible: win.host.hasAgent && win.ignored.length > 1
            label: "󰚩 " + win.host.t("askAll").arg(win.host.num(win.ignored.length))
            onPressed: win.host.askAgent(win.ignored.map(function(i) { return i.n }))
          }
        }
        Repeater {
          model: win.tab === "ignored" ? win.ignored : []
          delegate: IssueRow { required property var modelData; number: modelData.n; width: body.width }
        }
        Empty { visible: win.tab === "ignored" && win.ignored.length === 0; text: win.host.t("nothingIgnored") }

        // ---- Log
        Head {
          visible: win.tab === "log"
          title: win.host.t(win.everything ? "logAll" : "logDecisions")
          Btn { enabledNow: true; label: win.host.t(win.everything ? "showDecisions" : "showAll"); onPressed: win.everything = !win.everything }
        }
        Repeater {
          model: win.tab === "log" ? win.log : []
          delegate: Rectangle {
            id: entry
            required property var modelData
            width: body.width
            height: Math.max(entryColumn.implicitHeight, entrySide.implicitHeight) + Style.space(14)
            radius: Math.min(4, Style.cornerRadius || 0)
            color: win.host.faint
            Label { id: entryNumber; x: Style.space(12); y: Style.space(7); width: Style.space(58); text: "HK-" + entry.modelData.issue.n; color: win.host.dim; font.pixelSize: Style.font.bodySmall }
            Column {
              id: entryColumn
              anchors.left: entryNumber.right
              anchors.leftMargin: Style.space(8)
              anchors.right: entrySide.left
              anchors.rightMargin: Style.space(12)
              y: Style.space(7)
              spacing: Style.space(2)
              Label { width: parent.width; text: win.host.plain(entry.modelData.issue.title); font.pixelSize: Style.font.bodySmall }
              Label { width: parent.width; visible: text !== ""; text: win.host.plain(entry.modelData.e.why); color: win.host.dim; wrapMode: Text.Wrap; font.pixelSize: Style.font.caption }
            }
            Column {
              id: entrySide
              anchors.right: parent.right
              anchors.rightMargin: Style.space(12)
              y: Style.space(7)
              spacing: Style.space(2)
              Label { anchors.right: parent.right; text: win.eventText(entry.modelData.e.status); color: win.statusColor(entry.modelData.e.status); font.pixelSize: Style.font.bodySmall }
              Label { anchors.right: parent.right; text: win.who(entry.modelData.e.by) + "  ·  " + win.day(entry.modelData.e.t); color: win.host.dim; font.pixelSize: Style.font.caption }
            }
          }
        }
        Empty { visible: win.tab === "log" && win.log.length === 0; text: win.host.t("logEmpty") }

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
