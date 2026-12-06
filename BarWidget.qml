pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "io.github.e2goon.omasweep"

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  property bool popupOpen: false
  property bool scanning: false
  property bool scanned: false
  property bool failed: false
  property bool popoutSwitchClosing: false
  property real lastScanAt: 0
  property real safeBytes: 0
  property real freeBytes: 0
  property real rootFreeBytes: -1
  property var targets: []

  readonly property bool showSize: setting("showSize", false) === true
  readonly property int refreshIntervalMin: Math.max(5, Number(setting("refreshIntervalMin", 30)) || 30)
  readonly property string pluginPath: decodeURIComponent(
    Qt.resolvedUrl(".").toString().replace(/^file:\/\//, "").replace(/\/$/, ""))
  readonly property string omsPath: pluginPath + "/bin/oms"
  readonly property var readyTargets: targets.filter(function(t) { return t.status === "ready" })
  readonly property var topTargets: readyTargets.slice(0, 6)
  readonly property int safeCount: readyTargets.filter(function(t) { return t.tier === "safe" }).length
  readonly property int busyCount: targets.length - readyTargets.length
  readonly property color popupText: Commons.Color.popups.text
  readonly property color popupDim: Util.alpha(popupText, 0.65)
  readonly property string popupFont: Style.font.family
  // omarchy update refuses to run with less than 10 GiB free on /.
  readonly property real updateFloorBytes: 10 * 1073741824
  readonly property bool lowSpace: rootFreeBytes >= 0 && rootFreeBytes < updateFloorBytes
  readonly property string lowSpaceText: strings.t("lowSpace")
    .arg(humanSize(rootFreeBytes))
    .arg(humanSize(updateFloorBytes))

  readonly property bool opened: popupOpen

  function open() {
    popupOpen = true
    if (!freeProc.running) freeProc.running = true
    if (Date.now() - lastScanAt > 60000) scan()
  }
  function close() { popupOpen = false }
  function toggle() { popupOpen ? close() : open() }
  function closeForPopoutSwitch() {
    popoutSwitchClosing = true
    close()
    Qt.callLater(function() { popoutSwitchClosing = false })
  }

  function humanSize(bytes) {
    var value = Number(bytes)
    if (!isFinite(value) || value < 0) return strings.t("size.unknown")
    if (value === 0) return Commons.I18n.formatNumber(0, 0) + " B"
    var units = ["B", "KB", "MB", "GB", "TB"]
    var i = Math.min(Math.floor(Math.log(value) / Math.log(1024)), units.length - 1)
    return Commons.I18n.formatNumber(value / Math.pow(1024, i), i === 0 ? 0 : 1) + " " + units[i]
  }

  function compactSize(bytes) {
    return humanSize(bytes).replace(" ", "").replace("B", "")
  }

  function scan() {
    if (scanProc.running) return
    scanning = true
    failed = false
    scanProc.running = true
  }

  function acceptScan(text) {
    try {
      const result = JSON.parse(text)
      targets = result.targets || []
      safeBytes = Number(result.safeBytes || 0)
      freeBytes = Number(result.freeBytes || 0)
      failed = false
      scanned = true
      lastScanAt = Date.now()
    } catch (e) {
      failed = true
    }
  }

  // Omarchy's floating-terminal launcher loads the current gum theme, shows the
  // logo, and ends with its Done/Failed prompt for oms's exit code. Older
  // installs without it get a plain terminal and oms holds the window itself.
  function launch(args) {
    var command = [omsPath, "clean"].concat(args).map(Util.shellQuote).join(" ")
    var script = 'if command -v omarchy-launch-floating-terminal-with-presentation >/dev/null; then ' +
      'exec omarchy-launch-floating-terminal-with-presentation "$1"; fi; ' +
      'exec setsid uwsm-app -- xdg-terminal-exec --app-id=org.omarchy.terminal --title=omasweep -e bash -c "$1 --hold"'
    Quickshell.execDetached(["bash", "-lc", script, "bash", command])
    popupOpen = false
  }

  function statusText() {
    if (scanning && !scanned) return strings.t("status.scanning")
    if (failed) return strings.t("status.failed")
    if (safeBytes > 0) return strings.tn("status.safeItems", safeCount).arg(Commons.I18n.formatNumber(safeCount, 0))
    return strings.t("status.tidy")
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Component.onCompleted: {
    freeProc.running = true
    if (showSize) scan()
  }

  Timer {
    interval: root.refreshIntervalMin * 60000
    running: true
    repeat: true
    onTriggered: {
      if (!freeProc.running) freeProc.running = true
      if (root.showSize) root.scan()
    }
  }

  Process {
    id: freeProc
    command: ["df", "-B1", "--output=avail", "/"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var lines = text.trim().split("\n")
        var value = Number(lines[lines.length - 1])
        if (lines.length > 1 && isFinite(value)) root.rootFreeBytes = value
      }
    }
  }

  Process {
    id: scanProc
    command: ["nice", "-n", "19", "ionice", "-c", "3", root.omsPath, "scan", "--json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.acceptScan(text)
    }
    onExited: function(code) {
      root.scanning = false
      if (code !== 0) root.failed = true
    }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.showSize && !root.vertical && root.scanned && root.safeBytes > 0 ? "󰃢 " + root.compactSize(root.safeBytes) : "󰃢"
    active: root.lowSpace
    tooltipText: root.lowSpace ? root.lowSpaceText
      : root.scanned ? strings.t("tooltip.safe").arg(root.humanSize(root.safeBytes)) : strings.t("title")
    onPressed: function(b) { if (b === Qt.LeftButton) root.toggle(); else if (b === Qt.RightButton) root.scan() }
  }

  PopupCard {
    id: popup
    anchorItem: button
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(380))
    contentHeight: popup.fittedContentHeight(content.implicitHeight)

    Column {
      id: content
      anchors.fill: parent
      spacing: Style.space(12)

      Row {
        width: parent.width
        spacing: Style.space(10)

        Column {
          width: parent.width - refreshButton.width - parent.spacing
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(2)

          Text {
            textFormat: Text.PlainText
            text: strings.t("title")
            color: root.popupText
            font.family: root.popupFont
            font.pixelSize: Style.font.subtitle
            font.bold: true
          }
          Text {
            textFormat: Text.PlainText
            text: root.statusText().toUpperCase()
            color: root.popupDim
            font.family: root.popupFont
            font.pixelSize: Style.font.caption
            font.bold: true
            font.letterSpacing: 0.8
          }
        }

        Button {
          id: refreshButton
          anchors.verticalCenter: parent.verticalCenter
          iconText: "󰑐"
          iconSpinning: root.scanning
          foreground: root.popupText
          enabled: !root.scanning
          tooltipText: strings.t("refresh.tooltip")
          onClicked: root.scan()
        }
      }

      BorderSurface {
        width: parent.width
        height: hero.implicitHeight + Style.space(24)
        radius: Style.cornerRadius
        color: Style.normalFillFor(root.popupText, Commons.Color.accent)
        borderSpec: Border.controlSpec("normal", root.popupText, Commons.Color.accent)

        Column {
          id: hero
          anchors.centerIn: parent
          width: parent.width - Style.space(24)
          spacing: Style.space(2)

          Text {
            textFormat: Text.PlainText
            text: root.scanned ? root.humanSize(root.safeBytes) : "-"
            color: root.popupText
            font.family: root.popupFont
            font.pixelSize: Style.font.displayLarge
            font.bold: true
          }
          Text {
            textFormat: Text.PlainText
            text: root.scanned
              ? strings.t("hero.safePrefix") + " - " + strings.t("hero.summary").arg(root.humanSize(root.freeBytes))
              : strings.t("hero.measuring")
            color: root.popupDim
            font.family: root.popupFont
            font.pixelSize: Style.font.bodySmall
          }
        }
      }

      Text {
        visible: root.lowSpace
        width: parent.width
        textFormat: Text.PlainText
        text: root.lowSpaceText
        color: root.bar ? root.bar.urgent : Commons.Color.bar.active
        font.family: root.popupFont
        font.pixelSize: Style.font.bodySmall
        font.bold: true
        wrapMode: Text.Wrap
      }

      Column {
        width: parent.width
        spacing: Style.space(6)
        visible: root.topTargets.length > 0

        PanelSectionHeader {
          text: strings.t("section.topItems")
          color: root.popupText
          foreground: root.popupText
          fontFamily: root.popupFont
        }

        Repeater {
          model: root.topTargets

          Item {
            id: targetRow
            required property var modelData
            width: parent.width
            height: rowLabel.implicitHeight

            Text {
              id: rowLabel
              anchors.left: parent.left
              anchors.right: rowSize.left
              anchors.rightMargin: Style.space(8)
              elide: Text.ElideRight
              textFormat: Text.PlainText
              text: (targetRow.modelData.tier === "safe" ? "●  " : "○  ") + targetRow.modelData.label + (targetRow.modelData.sudo ? "  󰒃" : "")
              color: targetRow.modelData.tier === "safe" ? root.popupText : root.popupDim
              font.family: root.popupFont
              font.pixelSize: Style.font.body
            }
            Text {
              id: rowSize
              anchors.right: parent.right
              textFormat: Text.PlainText
              text: root.humanSize(targetRow.modelData.bytes)
              color: targetRow.modelData.bytes < 0 ? root.popupDim
                : targetRow.modelData.bytes >= 1073741824 ? Commons.Color.accent : root.popupText
              font.family: root.popupFont
              font.pixelSize: Style.font.body
              font.bold: targetRow.modelData.bytes >= 1073741824
            }
          }
        }

        Text {
          visible: root.busyCount > 0
          width: parent.width
          textFormat: Text.PlainText
          text: strings.tn("busy.skipped", root.busyCount).arg(Commons.I18n.formatNumber(root.busyCount, 0))
          color: root.popupDim
          font.family: root.popupFont
          font.pixelSize: Style.font.caption
          wrapMode: Text.Wrap
        }
      }

      PanelSeparator { foreground: root.popupText }

      Row {
        width: parent.width
        spacing: Style.space(8)

        Button {
          width: (parent.width - parent.spacing) * 0.6
          text: strings.t("action.sweep")
          iconText: "󰃢"
          foreground: root.popupText
          selected: true
          bordered: true
          verticalPadding: Style.space(9)
          onClicked: root.launch([])
        }
        Button {
          width: (parent.width - parent.spacing) * 0.4
          text: strings.t("action.preview")
          iconText: "󰈈"
          foreground: root.popupText
          bordered: true
          verticalPadding: Style.space(9)
          onClicked: root.launch(["--dry-run"])
        }
      }

      Column {
        width: parent.width
        spacing: Style.space(2)

        Text {
          width: parent.width
          textFormat: Text.PlainText
          text: strings.t("footer.hint")
          color: root.popupDim
          font.family: root.popupFont
          font.pixelSize: Style.font.caption
          wrapMode: Text.Wrap
        }
        Text {
          textFormat: Text.PlainText
          text: strings.t("footer.legend")
          color: root.popupDim
          font.family: root.popupFont
          font.pixelSize: Style.font.caption
        }
      }
    }
  }
}
