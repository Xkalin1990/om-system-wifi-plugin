import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "io.github.xkalin1990.om-system-wifi"
  implicitWidth: root.vertical ? root.barSize : button.implicitWidth
  implicitHeight: root.vertical ? Math.max(button.implicitHeight, root.barSize) : root.barSize

  readonly property string helperPath: Qt.resolvedUrl("scripts/om_system_wifi_cli.py").toString().replace(/^file:\/\//, "")

  // UI state (avoid colliding with Item property names)
  property bool popupOpen: false
  property bool browserOpen: false
  property bool busy: false
  property bool isConnected: false
  property bool onCameraWifi: false
  property bool needPassword: false
  property string activeSsid: ""
  property string cameraSsid: ""
  property string cameraModel: ""
  property string destDir: Quickshell.env("HOME") + "/Pictures/OM-System"
  property string jpgDir: Quickshell.env("HOME") + "/Pictures/OM-System/JPG"
  property string rawDir: Quickshell.env("HOME") + "/Pictures/OM-System/RAW"
  property bool splitFolders: false
  property string errorMessage: ""
  property string statusNote: ""
  property var foundCameras: []
  property var savedSsids: []

  // Preview-friendly flags (used by `omarchy agent look plugin --set ...`)
  property bool previewConnected: false
  property bool previewFound: false

  readonly property bool effectiveConnected: isConnected || previewConnected
  readonly property bool effectiveFound: foundCameras.length > 0 || previewFound

  function close() { popupOpen = false }

  function sanitizeText(val) {
    return String(val || "").replace(/[<>]/g, "")
  }

  function runHelper(args, onDone) {
    if (helperProc.running) return
    helperProc._callback = onDone || null
    helperProc._buf = ""
    helperProc.command = ["python3", root.helperPath].concat(args)
    helperProc.running = true
  }

  function checkStatus(rescan) {
    busy = true
    errorMessage = ""
    var args = ["status"]
    if (rescan) args.push("--rescan")
    runHelper(args, function(ok, data, rawErr) {
      busy = false
      if (!ok || !data) {
        errorMessage = rawErr || strings.t("status.offline")
        return
      }
      root.activeSsid = data.activeSsid || ""
      root.onCameraWifi = !!data.onCameraWifi
      root.isConnected = !!data.connected
      root.cameraModel = data.model || ""
      root.foundCameras = data.cameras || []
      root.savedSsids = data.savedSsids || []
      if (data.destDir) root.destDir = data.destDir
      else if (data.defaultDest) root.destDir = data.defaultDest
      if (data.jpgDir) root.jpgDir = data.jpgDir
      if (data.rawDir) root.rawDir = data.rawDir
      if (data.splitFolders !== undefined) root.splitFolders = !!data.splitFolders
      if (root.foundCameras.length > 0 && !root.cameraSsid) {
        root.cameraSsid = root.foundCameras[0].ssid
      }
      if (root.isConnected) {
        root.needPassword = false
      }
    })
  }

  function connectCamera(passwordText) {
    var ssid = root.cameraSsid || (root.foundCameras.length > 0 ? root.foundCameras[0].ssid : "")
    busy = true
    errorMessage = ""
    statusNote = ""
    var args = ["connect"]
    if (ssid) {
      args.push("--ssid")
      args.push(ssid)
    }
    if (passwordText && passwordText.length > 0) {
      args.push("--password")
      args.push(passwordText)
    }
    runHelper(args, function(ok, data, rawErr) {
      busy = false
      if (!ok || !data || !data.ok) {
        root.needPassword = !!(data && data.needPassword)
        root.errorMessage = (data && data.error) ? data.error : (rawErr || "Connection failed")
        return
      }
      root.needPassword = false
      passwordField.text = ""
      root.isConnected = !!data.connected
      root.onCameraWifi = true
      root.cameraModel = data.model || "OM-System"
      root.activeSsid = data.ssid || ssid
      root.checkStatus(false)
    })
  }

  function disconnectCamera() {
    busy = true
    errorMessage = ""
    runHelper(["disconnect"], function(ok, data) {
      busy = false
      root.isConnected = false
      root.onCameraWifi = false
      if (data && data.reconnectedTo) {
        root.statusNote = strings.t("status.wifi").arg(data.reconnectedTo)
      }
      root.checkStatus(false)
    })
  }

  function setSplitFolders(enabledVal) {
    root.splitFolders = enabledVal
    runHelper(["set-config", "--split-folders", enabledVal ? "true" : "false"], null)
  }

  function saveDownloadSettings(splitVal, newDest, newJpg, newRaw) {
    root.splitFolders = !!splitVal
    if (newDest && newDest.length > 0) root.destDir = newDest
    if (newJpg && newJpg.length > 0) root.jpgDir = newJpg
    if (newRaw && newRaw.length > 0) root.rawDir = newRaw
    runHelper([
      "set-config",
      "--split-folders", root.splitFolders ? "true" : "false",
      "--dest-dir", root.destDir,
      "--jpg-dir", root.jpgDir,
      "--raw-dir", root.rawDir
    ], null)
  }

  function openBrowser() {
    root.popupOpen = false
    root.browserOpen = true
    root.checkStatus(false)
    galleryWindow.refreshPhotos()
  }

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Process {
    id: helperProc
    property var _callback: null
    property string _buf: ""
    stdout: SplitParser {
      onRead: function(line) {
        helperProc._buf += line + "\n"
      }
    }
    stderr: SplitParser {
      onRead: function(line) {
        if (!helperProc._err) helperProc._err = ""
        helperProc._err += line + "\n"
      }
    }
    property string _err: ""
    onExited: function(exitCode) {
      var parsed = null
      try {
        var trimmed = helperProc._buf.trim()
        if (trimmed.length > 0) parsed = JSON.parse(trimmed)
      } catch (e) {
        parsed = null
      }
      var cb = helperProc._callback
      var err = (helperProc._err || "").trim()
      helperProc._callback = null
      helperProc._buf = ""
      helperProc._err = ""
      if (cb) cb(exitCode === 0, parsed, err)
    }
  }

  WidgetButton {
    id: button
    width: root.vertical ? root.barSize : implicitWidth
    height: root.vertical ? Math.max(implicitHeight, root.barSize) : root.barSize
    anchors.left: !root.vertical && root.fixedEdge === "start" ? parent.left : undefined
    anchors.right: !root.vertical && root.fixedEdge === "end" ? parent.right : undefined
    anchors.top: root.vertical && root.fixedEdge === "start" ? parent.top : undefined
    anchors.bottom: root.vertical && root.fixedEdge === "end" ? parent.bottom : undefined
    anchors.horizontalCenter: root.vertical || root.fixedEdge === "center" ? parent.horizontalCenter : undefined
    anchors.verticalCenter: !root.vertical || root.fixedEdge === "center" ? parent.verticalCenter : undefined
    bar: root.bar
    text: "󰄀"
    active: root.effectiveConnected
    tooltipText: root.effectiveConnected
      ? root.sanitizeText(strings.t("tooltip.connected").arg(root.activeSsid || "OM-System"))
      : root.effectiveFound
        ? root.sanitizeText(strings.t("tooltip.found").arg(root.cameraSsid || "OM-System"))
        : strings.t("tooltip.idle")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.openBrowser()
      } else {
        root.popupOpen = !root.popupOpen
        if (root.popupOpen) {
          root.checkStatus(false)
        }
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(300))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(10)

      // Header row
      RowLayout {
        width: parent.width
        spacing: Style.space(8)

        Text {
          textFormat: Text.PlainText
          text: "󰄀"
          color: root.effectiveConnected ? Commons.Color.accent : Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.subtitle
        }

        Column {
          Layout.fillWidth: true
          spacing: Style.space(2)

          Text {
            textFormat: Text.PlainText
            text: strings.t("title")
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.subtitle
            font.bold: true
          }

          Text {
            textFormat: Text.PlainText
            text: root.busy
              ? strings.t("status.checking")
              : root.effectiveConnected
                ? strings.t("status.connected")
                : root.effectiveFound
                  ? strings.t("status.found")
                  : strings.t("status.offline")
            color: root.effectiveConnected
              ? Commons.Color.accent
              : Qt.darker(Commons.Color.popups.text, 1.35)
            font.family: Style.font.family
            font.pixelSize: Style.font.caption
          }
        }

        Button {
          iconText: "󰑐"
          tooltipText: strings.t("action.scan")
          bordered: true
          enabled: !root.busy
          onClicked: root.checkStatus(true)
        }
      }

      PanelSeparator { width: parent.width }

      // Details
      Column {
        width: parent.width
        spacing: Style.space(4)

        Text {
          textFormat: Text.PlainText
          visible: root.activeSsid.length > 0
          width: parent.width
          elide: Text.ElideRight
          text: strings.t("status.wifi").arg(root.activeSsid)
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }

        Text {
          textFormat: Text.PlainText
          visible: root.cameraSsid.length > 0 && !root.isConnected
          width: parent.width
          elide: Text.ElideRight
          text: root.cameraSsid
          color: Commons.Color.accent
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }

        Text {
          textFormat: Text.PlainText
          visible: root.cameraModel.length > 0
          width: parent.width
          elide: Text.ElideRight
          text: strings.t("status.model").arg(root.cameraModel)
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }

        Text {
          textFormat: Text.PlainText
          width: parent.width
          elide: Text.ElideMiddle
          text: root.splitFolders
            ? strings.t("status.destSplit").arg(root.jpgDir).arg(root.rawDir)
            : strings.t("status.dest").arg(root.destDir)
          color: Qt.darker(Commons.Color.popups.text, 1.4)
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
      }

      // Split RAW/JPG folder toggle right in the popup card
      RowLayout {
        width: parent.width
        spacing: Style.space(8)

        Text {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          text: strings.t("action.splitFolders")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }

        Button {
          bordered: true
          selected: root.splitFolders
          text: root.splitFolders ? "✓ On" : "Off"
          onClicked: root.setSplitFolders(!root.splitFolders)
        }
      }

      // Optional password prompt (only shown if nmcli needs a passphrase)
      TextField {
        id: passwordField
        visible: root.needPassword && !root.isConnected
        width: parent.width
        password: true
        placeholderText: strings.t("password.placeholder")
        foreground: Commons.Color.popups.text
        onAccepted: root.connectCamera(passwordField.text)
      }

      // Error / note message
      Text {
        textFormat: Text.PlainText
        visible: root.errorMessage.length > 0
        width: parent.width
        wrapMode: Text.Wrap
        text: root.errorMessage
        color: Commons.Color.urgent
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }

      Text {
        textFormat: Text.PlainText
        visible: root.statusNote.length > 0 && root.errorMessage.length === 0
        width: parent.width
        wrapMode: Text.Wrap
        text: root.statusNote
        color: Qt.darker(Commons.Color.popups.text, 1.35)
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
      }

      // Action buttons
      RowLayout {
        width: parent.width
        spacing: Style.space(8)

        Button {
          Layout.fillWidth: true
          bordered: true
          text: root.isConnected || root.onCameraWifi
            ? strings.t("action.disconnect")
            : strings.t("action.connect")
          enabled: !root.busy && (root.isConnected || root.onCameraWifi || root.foundCameras.length > 0 || root.cameraSsid.length > 0)
          onClicked: {
            if (root.isConnected || root.onCameraWifi) {
              root.disconnectCamera()
            } else {
              root.connectCamera(passwordField.text)
            }
          }
        }
      }

      Button {
        width: parent.width
        bordered: true
        selected: root.effectiveConnected
        text: strings.t("action.openBrowser")
        onClicked: root.openBrowser()
      }
    }
  }

  GalleryWindow {
    id: galleryWindow
    open: root.browserOpen
    helperPath: root.helperPath
    destDir: root.destDir
    jpgDir: root.jpgDir
    rawDir: root.rawDir
    splitFolders: root.splitFolders
    cameraConnected: root.isConnected
    cameraModel: root.cameraModel
    strings: strings
    onCloseRequested: root.browserOpen = false
    onConnectionCheckRequested: root.checkStatus(false)
    onSplitFoldersToggled: function(val) { root.setSplitFolders(val) }
    onSettingsSaved: function(splitVal, newDest, newJpg, newRaw) {
      root.saveDownloadSettings(splitVal, newDest, newJpg, newRaw)
    }
  }
}
