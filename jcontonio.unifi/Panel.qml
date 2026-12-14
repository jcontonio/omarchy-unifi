import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// UniFi VPN and UNAS drives in the bar. All the work happens in
// bin/omarchy-unifi; this file shows its state and runs its commands.
BarWidget {
  id: root
  moduleName: "jcontonio.unifi"

  // The plugin preview, or the "demo" setting for screenshots: sample data,
  // and no commands run.
  readonly property bool previewMode: moduleName === "preview" || setting("demo", false) === true
  readonly property string helper: String(Qt.resolvedUrl("bin/omarchy-unifi")).replace(/^file:\/\//, "")

  readonly property color foreground: bar ? bar.foreground : Commons.Color.popups.text
  readonly property color dim: Qt.darker(foreground, 1.4)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  // up | connecting | disconnecting | down | app | missing
  property string vpnState: previewMode ? "up" : "down"
  readonly property var sampleShares: [
    { name: "Documents", uri: "preview-1", mounted: true },
    { name: "Media", uri: "preview-2", mounted: true },
    { name: "Photos", uri: "preview-3", mounted: true },
    { name: "Backups", uri: "preview-4", mounted: false }
  ]
  property var shares: previewMode ? sampleShares : []
  property bool opened: false
  // "vpn", "all", "folio" or a share's uri while its command runs.
  property string busyKey: ""
  property string errorText: ""
  property string noticeText: ""
  property bool pendingStatus: false
  // The state asked for while a VPN change runs, so the switch doesn't follow
  // NetworkManager's in-between states.
  property bool desiredVpn: false

  readonly property bool vpnUp: vpnState === "up"
  readonly property bool vpnChanging: vpnState === "connecting" || vpnState === "disconnecting" || busyKey === "vpn"
  readonly property int mountedCount: {
    var n = 0
    for (var i = 0; i < shares.length; i++) if (shares[i].mounted) n++
    return n
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function vpnMeta() {
    switch (root.vpnState) {
      case "up": return strings.t("vpn.up")
      case "connecting": return strings.t("vpn.connecting")
      case "disconnecting": return strings.t("vpn.disconnecting")
      case "app": return strings.t("vpn.app")
      case "missing": return strings.t("vpn.missing")
      default: return strings.t("vpn.down")
    }
  }

  function open() { root.opened = true; root.refreshStatus() }
  function close() { root.opened = false }
  function toggle() { if (root.opened) root.close(); else root.open() }

  function refreshStatus() {
    if (root.previewMode) return
    if (statusProc.running) {
      root.pendingStatus = true
      return
    }
    statusProc.running = true
  }

  function applyStatus(raw) {
    var data
    try { data = JSON.parse(String(raw || "")) } catch (e) { return }
    if (!data || root.previewMode) return
    root.vpnState = String(data.vpn || "down")
    var list = []
    var incoming = Array.isArray(data.shares) ? data.shares : []
    for (var i = 0; i < incoming.length && i < 64; i++) {
      var share = incoming[i]
      if (!share || typeof share.uri !== "string") continue
      list.push({ name: String(share.name || "").slice(0, 80), uri: share.uri, mounted: share.mounted === true })
    }
    root.shares = list
  }

  // One command at a time; the key says which control shows it as busy.
  function run(key, args) {
    if (root.previewMode || actionProc.running) return
    root.errorText = ""
    root.noticeText = ""
    root.busyKey = key
    actionProc.command = [root.helper].concat(args)
    actionProc.running = true
  }

  function launch(args) {
    if (root.previewMode) return
    Quickshell.execDetached([root.helper].concat(args))
  }

  function setVpn(on) {
    root.desiredVpn = on
    root.run("vpn", ["vpn", on ? "up" : "down"])
  }

  function activateShare(share) {
    if (share.mounted) {
      root.launch(["open", share.uri])
      root.close()
    } else {
      root.run(share.uri, ["mount", share.uri])
    }
  }

  Component.onCompleted: refreshStatus()

  // The demo setting can change while the widget runs.
  onPreviewModeChanged: {
    root.errorText = ""
    root.noticeText = ""
    if (root.previewMode) {
      root.vpnState = "up"
      root.shares = root.sampleShares
    } else {
      root.refreshStatus()
    }
  }

  Process {
    id: statusProc
    command: [root.helper, "status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyStatus(text)
    }
    onExited: {
      if (root.pendingStatus) {
        root.pendingStatus = false
        root.refreshStatus()
      }
    }
  }

  // Each prints a line for every NetworkManager or mount change. They run as
  // the shell's own children so they stop with the widget.
  Process {
    id: nmWatch
    running: !root.previewMode
    command: ["nmcli", "monitor"]
    stdout: SplitParser { onRead: function(line) { statusDebounce.restart() } }
    onExited: if (!root.previewMode) watchRetry.restart()
  }

  Process {
    id: mountWatch
    running: !root.previewMode
    command: ["gio", "mount", "-o"]
    stdout: SplitParser { onRead: function(line) { statusDebounce.restart() } }
    onExited: if (!root.previewMode) watchRetry.restart()
  }

  Timer {
    id: watchRetry
    interval: 5000
    onTriggered: {
      if (!nmWatch.running) nmWatch.running = true
      if (!mountWatch.running) mountWatch.running = true
    }
  }

  Timer {
    id: statusDebounce
    interval: 300
    onTriggered: root.refreshStatus()
  }

  Process {
    id: actionProc
    property string stdoutText: ""
    property string stderrText: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: actionProc.stdoutText = String(text || "").trim() }
    stderr: StdioCollector { waitForEnd: true; onStreamFinished: actionProc.stderrText = String(text || "").trim() }
    onExited: function(code) {
      // The collectors can finish after the exit; read them on the next turn.
      Qt.callLater(function() {
        if (code !== 0) root.errorText = (actionProc.stderrText || strings.t("error.generic")).slice(0, 300)
        else if (root.busyKey === "folio") root.noticeText = actionProc.stdoutText.slice(0, 200)
        actionProc.stdoutText = ""
        actionProc.stderrText = ""
        root.busyKey = ""
        root.refreshStatus()
      })
    }
  }

  Connections {
    target: root.bar
    ignoreUnknownSignals: true
    function onActivePopoutChanged() {
      if (root.opened && root.bar && root.bar.activePopout !== root) root.opened = false
    }
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.vpnUp ? "󰦝" : "󱦛"
    dimmed: !root.vpnUp && root.mountedCount === 0
    tooltipText: strings.t("tooltip").arg(root.vpnMeta()).arg(root.mountedCount).arg(root.shares.length)
    onPressed: function(btn) {
      if (btn === Qt.LeftButton) root.toggle()
      else if (btn === Qt.RightButton && (root.vpnState === "up" || root.vpnState === "down")) root.setVpn(!root.vpnUp)
    }
  }

  component ShareRow: Item {
    id: row
    required property var modelData
    readonly property bool busy: root.busyKey === modelData.uri

    width: parent ? parent.width : Style.space(300)
    height: Math.max(nameText.implicitHeight + stateText.implicitHeight + Style.space(10), action.size + Style.space(6))

    Rectangle {
      anchors.fill: parent
      radius: Style.cornerRadius > 0 ? Style.space(6) : 0
      color: root.foreground
      opacity: rowMouse.containsMouse ? 0.08 : 0
    }

    MouseArea {
      id: rowMouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      enabled: !row.busy
      onClicked: root.activateShare(row.modelData)
    }

    Text {
      id: glyph
      textFormat: Text.PlainText
      anchors.left: parent.left
      anchors.leftMargin: Style.space(6)
      anchors.verticalCenter: parent.verticalCenter
      text: "󰡰"
      color: row.modelData.mounted ? root.foreground : root.dim
      font.family: root.fontFamily
      font.pixelSize: Style.font.icon
    }

    Column {
      anchors.left: glyph.right
      anchors.leftMargin: Style.space(10)
      anchors.right: action.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter

      Text {
        id: nameText
        width: parent.width
        textFormat: Text.PlainText
        elide: Text.ElideRight
        text: row.modelData.name
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
      }
      Text {
        id: stateText
        width: parent.width
        textFormat: Text.PlainText
        elide: Text.ElideRight
        text: row.busy ? strings.t("drive.working")
          : row.modelData.mounted ? strings.t("drive.mounted") : strings.t("drive.unmounted")
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
      }
    }

    PanelActionButton {
      id: action
      anchors.right: parent.right
      anchors.rightMargin: Style.space(4)
      anchors.verticalCenter: parent.verticalCenter
      iconText: row.modelData.mounted ? "󰇪" : "󰌘"
      tooltipText: row.modelData.mounted ? strings.t("drive.unmount") : strings.t("drive.mount")
      foreground: root.foreground
      fontFamily: root.fontFamily
      enabled: !row.busy && root.busyKey === ""
      onClicked: root.run(row.modelData.uri, [row.modelData.mounted ? "unmount" : "mount", row.modelData.uri])
    }
  }

  PopupCard {
    id: card
    anchorItem: button
    bar: root.bar
    owner: root
    open: root.opened
    contentWidth: card.fittedContentWidth(Style.space(320))
    contentHeight: card.fittedContentHeight(content.implicitHeight)

    Column {
      id: content
      width: parent.width
      spacing: Style.space(10)

      PanelHero {
        width: parent.width
        title: strings.t("title")
        meta: root.vpnMeta()
        foreground: root.foreground
        fontFamily: root.fontFamily

        iconComponent: Component {
          Text {
            textFormat: Text.PlainText
            text: root.vpnUp ? "󰦝" : "󱦛"
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.display
          }
        }

        trailingControl: Component {
          ToggleSwitch {
            checked: root.busyKey === "vpn" ? root.desiredVpn
              : root.vpnUp || root.vpnState === "connecting" || root.vpnState === "app"
            busy: root.vpnChanging
            interactive: (root.vpnState === "up" || root.vpnState === "down") && root.busyKey === ""
            foreground: root.foreground
            onToggled: root.setVpn(!root.vpnUp)
          }
        }
      }

      PanelSeparator { foreground: root.foreground }

      Item {
        width: parent.width
        height: Math.max(drivesHeader.implicitHeight, mountAllButton.size)

        PanelSectionHeader {
          id: drivesHeader
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          text: strings.t("drives")
          foreground: root.foreground
          fontFamily: root.fontFamily
        }

        Row {
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(4)
          visible: root.shares.length > 0

          PanelActionButton {
            iconText: "󰉋"
            tooltipText: strings.t("drives.folio")
            foreground: root.foreground
            fontFamily: root.fontFamily
            enabled: root.busyKey === ""
            onClicked: root.run("folio", ["folio"])
          }
          PanelActionButton {
            id: mountAllButton
            iconText: "󰌘"
            tooltipText: strings.t("drives.mountAll")
            foreground: root.foreground
            fontFamily: root.fontFamily
            enabled: root.busyKey === "" && root.mountedCount < root.shares.length
            onClicked: root.run("all", ["mount-all"])
          }
        }
      }

      Column {
        width: parent.width
        spacing: Style.space(2)
        visible: root.shares.length > 0

        Repeater {
          model: root.shares
          delegate: ShareRow {}
        }
      }

      Text {
        width: parent.width
        visible: root.shares.length === 0
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        text: strings.t("drives.empty")
        color: root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
      }

      Text {
        width: parent.width
        visible: root.errorText !== "" || root.noticeText !== ""
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        text: root.errorText !== "" ? root.errorText : root.noticeText
        color: root.errorText !== "" ? Commons.Color.urgent : root.dim
        font.family: root.fontFamily
        font.pixelSize: Style.font.bodySmall
      }

      PanelSeparator { foreground: root.foreground }

      Button {
        width: parent.width
        text: strings.t("openApp")
        iconText: "󰒓"
        leftAlign: true
        foreground: root.foreground
        fontFamily: root.fontFamily
        onClicked: {
          root.launch(["app"])
          root.close()
        }
      }
    }
  }
}
