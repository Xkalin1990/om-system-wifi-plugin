import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

FloatingWindow {
  id: win

  property bool open: false
  property string helperPath: ""
  property string destDir: Quickshell.env("HOME") + "/Pictures/OM-System"
  property string jpgDir: Quickshell.env("HOME") + "/Pictures/OM-System/JPG"
  property string rawDir: Quickshell.env("HOME") + "/Pictures/OM-System/RAW"
  property bool splitFolders: false
  property bool cameraConnected: false
  property string cameraModel: ""
  property var strings: null

  signal closeRequested()
  signal connectionCheckRequested()
  signal splitFoldersToggled(bool enabledVal)
  signal settingsSaved(bool splitVal, string destPath, string jpgPath, string rawPath)

  visible: open
  title: strings ? strings.t("gallery.title") : "OM-SYSTEM WIFI Photo Browser"
  color: Commons.Color.background
  implicitWidth: 1040
  implicitHeight: 720
  minimumSize: Qt.size(720, 500)

  onVisibleChanged: {
    if (!visible && open) {
      closeRequested()
    }
  }

  // Internal state
  property var allPhotos: []
  property var filteredPhotos: []
  property var thumbMap: ({})
  property var downloadedNames: ({})
  property var selectedPaths: ({})
  property int selectedCount: 0
  property bool selectMode: false
  property int lastSelectedIndex: -1
  property string kindFilter: "all" // "all" | "jpg" | "raw"
  property bool loadingList: false
  property bool downloading: false
  property real downloadPct: 0
  property int downloadDone: 0
  property int downloadTotal: 0
  property string downloadFile: ""
  property string statusMessage: ""
  property string errorMessage: ""
  property string toastText: ""
  property bool toastShown: false

  // Thumbnail fetch queue
  property var thumbQueue: []
  property bool fetchingThumb: false

  // Preview overlay state
  property bool previewOpen: false
  property int previewIndex: -1
  property string previewLocalPath: ""
  property bool loadingPreview: false

  // Settings overlay state
  property bool settingsOpen: false
  property bool draftSplitFolders: false
  property string draftDestDir: ""
  property string draftJpgDir: ""
  property string draftRawDir: ""
  property string browseTargetField: "" // "dest" | "jpg" | "raw"

  readonly property var currentPhoto: (previewIndex >= 0 && previewIndex < filteredPhotos.length)
    ? filteredPhotos[previewIndex]
    : null

  function tr(key) {
    return strings ? strings.t(key) : key
  }

  function showToast(msg) {
    toastText = msg
    toastShown = true
    toastTimer.restart()
  }

  function applyFilter() {
    var out = []
    for (var i = 0; i < allPhotos.length; i++) {
      var item = allPhotos[i]
      if (kindFilter === "all" || item.kind === kindFilter) {
        out.push(item)
      }
    }
    filteredPhotos = out
  }

  function formatBytes(bytes) {
    var b = Number(bytes) || 0
    if (b >= 1024 * 1024) return Commons.I18n.formatNumber(b / (1024 * 1024), 1) + " MB"
    if (b >= 1024) return Commons.I18n.formatNumber(b / 1024, 0) + " KB"
    return Commons.I18n.formatNumber(b, 0) + " B"
  }

  function updateSelectedCount() {
    var count = 0
    for (var k in selectedPaths) {
      if (selectedPaths[k]) count++
    }
    selectedCount = count
  }

  function isSavedName(name) {
    return !!(name && downloadedNames[name])
  }

  function refreshExistingCheck(splitVal, destVal, jpgVal, rawVal) {
    if (allPhotos.length === 0 || existingProc.running) return
    var names = []
    for (var i = 0; i < allPhotos.length; i++) {
      names.push(allPhotos[i].name)
    }
    var args = ["python3", helperPath, "existing"]
    if (splitVal) args.push("--split-folders")
    args.push("--dest", destVal, "--jpg-dir", jpgVal, "--raw-dir", rawVal, "--names")
    existingProc._buf = ""
    existingProc.command = args.concat(names)
    existingProc.running = true
  }

  function toggleSelect(path, idx, name) {
    if (isSavedName(name)) return
    var next = Object.assign({}, selectedPaths)
    if (next[path]) delete next[path]
    else next[path] = true
    selectedPaths = next
    if (idx !== undefined && idx >= 0) lastSelectedIndex = idx
    updateSelectedCount()
  }

  function selectRange(toIdx) {
    if (toIdx < 0 || toIdx >= filteredPhotos.length) return
    var next = Object.assign({}, selectedPaths)
    if (lastSelectedIndex < 0 || lastSelectedIndex >= filteredPhotos.length) {
      var single = filteredPhotos[toIdx]
      if (!isSavedName(single.name)) next[single.path] = true
    } else {
      var start = Math.min(lastSelectedIndex, toIdx)
      var end = Math.max(lastSelectedIndex, toIdx)
      for (var i = start; i <= end; i++) {
        if (!isSavedName(filteredPhotos[i].name)) {
          next[filteredPhotos[i].path] = true
        }
      }
    }
    selectedPaths = next
    lastSelectedIndex = toIdx
    updateSelectedCount()
  }

  function openSettings() {
    draftSplitFolders = win.splitFolders
    draftDestDir = win.destDir
    draftJpgDir = win.jpgDir
    draftRawDir = win.rawDir
    destInput.text = win.destDir
    jpgInput.text = win.jpgDir
    rawInput.text = win.rawDir
    settingsOpen = true
  }

  function closeSettings() {
    settingsOpen = false
  }

  function browseFolder(targetKey) {
    if (folderPickerProc.running) return
    browseTargetField = targetKey
    var current = targetKey === "jpg"
      ? jpgInput.text
      : targetKey === "raw"
        ? rawInput.text
        : destInput.text
    var title = targetKey === "jpg"
      ? "Select JPG Download Folder"
      : targetKey === "raw"
        ? "Select RAW Download Folder"
        : "Select Download Folder"
    folderPickerProc._buf = ""
    folderPickerProc.command = [
      "zenity", "--file-selection", "--directory",
      "--title=" + title,
      "--filename=" + (current || (Quickshell.env("HOME") + "/Pictures/")) + "/"
    ]
    folderPickerProc.running = true
  }

  function applySettings() {
    var d = destInput.text.trim() || (Quickshell.env("HOME") + "/Pictures/OM-System")
    var j = jpgInput.text.trim() || (d + "/JPG")
    var r = rawInput.text.trim() || (d + "/RAW")
    win.settingsSaved(draftSplitFolders, d, j, r)
    win.settingsOpen = false
    win.showToast("✓  " + tr("settings.saved"))
    win.refreshExistingCheck(draftSplitFolders, d, j, r)
  }

  function resetSettingsDefaults() {
    var base = Quickshell.env("HOME") + "/Pictures/OM-System"
    draftSplitFolders = false
    destInput.text = base
    jpgInput.text = base + "/JPG"
    rawInput.text = base + "/RAW"
  }

  function selectAllFiltered() {
    var next = Object.assign({}, selectedPaths)
    for (var i = 0; i < filteredPhotos.length; i++) {
      if (!isSavedName(filteredPhotos[i].name)) {
        next[filteredPhotos[i].path] = true
      }
    }
    selectedPaths = next
    updateSelectedCount()
  }

  function clearSelection() {
    selectedPaths = ({})
    selectedCount = 0
    lastSelectedIndex = -1
    selectMode = false
  }

  function refreshPhotos() {
    if (listProc.running) return
    loadingList = true
    errorMessage = ""
    statusMessage = tr("gallery.loading")
    listProc._buf = ""
    listProc._err = ""
    listProc.command = ["python3", helperPath, "list"]
    listProc.running = true
  }

  function enqueueThumbs() {
    var q = []
    for (var i = 0; i < filteredPhotos.length && i < 160; i++) {
      var p = filteredPhotos[i].path
      if (!thumbMap[p]) q.push(p)
    }
    thumbQueue = q
    pumpThumbQueue()
  }

  function pumpThumbQueue() {
    if (fetchingThumb || thumbQueue.length === 0 || !win.open) return
    var nextPath = thumbQueue[0]
    thumbQueue = thumbQueue.slice(1)
    fetchingThumb = true
    thumbProc._target = nextPath
    thumbProc._buf = ""
    thumbProc.command = ["python3", helperPath, "thumb", "--path", nextPath]
    thumbProc.running = true
  }

  function openPreview(idx) {
    if (idx < 0 || idx >= filteredPhotos.length) return
    previewIndex = idx
    lastSelectedIndex = idx
    previewOpen = true
    previewLocalPath = ""
    loadingPreview = true
    var target = filteredPhotos[idx].path
    previewProc._target = target
    previewProc._buf = ""
    previewProc.command = ["python3", helperPath, "preview", "--path", target]
    previewProc.running = true
  }

  function closePreview() {
    previewOpen = false
    previewLocalPath = ""
    loadingPreview = false
  }

  function downloadPaths(paths) {
    if (!paths || paths.length === 0 || dlProc.running) return
    downloading = true
    downloadPct = 0
    downloadDone = 0
    downloadTotal = paths.length
    downloadFile = ""
    errorMessage = ""
    statusMessage = tr("gallery.downloading").arg(paths.length)
    dlProc._lastDone = null
    dlProc._err = ""
    var args = ["python3", helperPath, "download", "--stream"]
    if (win.splitFolders) args.push("--split-folders")
    args.push("--dest", destDir, "--jpg-dir", jpgDir, "--raw-dir", rawDir, "--paths")
    dlProc.command = args.concat(paths)
    dlProc.running = true
  }

  function downloadSelected() {
    var paths = []
    for (var k in selectedPaths) {
      if (selectedPaths[k]) paths.push(k)
    }
    downloadPaths(paths)
  }

  // Runs only briefly after a transfer completes
  Timer {
    id: toastTimer
    interval: 3200
    repeat: false
    onTriggered: win.toastShown = false
  }

  Process {
    id: listProc
    property string _buf: ""
    property string _err: ""
    stdout: SplitParser { onRead: function(line) { listProc._buf += line + "\n" } }
    stderr: SplitParser { onRead: function(line) { listProc._err += line + "\n" } }
    onExited: function(code) {
      win.loadingList = false
      var data = null
      try { data = JSON.parse(listProc._buf.trim()) } catch (e) { data = null }
      if (code !== 0 || !data || !data.ok) {
        win.statusMessage = ""
        win.errorMessage = (data && data.error) ? data.error : (listProc._err.trim() || tr("gallery.empty"))
        return
      }
      win.allPhotos = data.items || []
      var saved = {}
      for (var i = 0; i < win.allPhotos.length; i++) {
        if (win.allPhotos[i].downloaded) saved[win.allPhotos[i].name] = true
      }
      win.downloadedNames = saved
      win.applyFilter()
      win.statusMessage = strings
        ? strings.tn("gallery.photos", win.allPhotos.length).arg(Commons.I18n.formatNumber(win.allPhotos.length))
        : String(win.allPhotos.length)
      win.connectionCheckRequested()
      win.enqueueThumbs()
    }
  }

  Process {
    id: thumbProc
    property string _target: ""
    property string _buf: ""
    stdout: SplitParser { onRead: function(line) { thumbProc._buf += line + "\n" } }
    onExited: function(code) {
      win.fetchingThumb = false
      if (code === 0) {
        try {
          var data = JSON.parse(thumbProc._buf.trim())
          if (data && data.ok && data.path) {
            var next = Object.assign({}, win.thumbMap)
            next[thumbProc._target] = "file://" + data.path
            win.thumbMap = next
          }
        } catch (e) {}
      }
      win.pumpThumbQueue()
    }
  }

  Process {
    id: previewProc
    property string _target: ""
    property string _buf: ""
    stdout: SplitParser { onRead: function(line) { previewProc._buf += line + "\n" } }
    onExited: function(code) {
      win.loadingPreview = false
      if (code === 0 && win.previewOpen) {
        try {
          var data = JSON.parse(previewProc._buf.trim())
          if (data && data.ok && data.path) {
            win.previewLocalPath = "file://" + data.path
          }
        } catch (e) {}
      }
    }
  }

  Process {
    id: dlProc
    property var _lastDone: null
    property string _err: ""
    stdout: SplitParser {
      onRead: function(line) {
        var trimmed = line.trim()
        if (!trimmed) return
        try {
          var msg = JSON.parse(trimmed)
          if (msg.event === "progress") {
            win.downloadDone = Number(msg.done) || 0
            win.downloadTotal = Math.max(1, Number(msg.total) || 1)
            win.downloadPct = Math.max(0, Math.min(100, Number(msg.pct) || 0))
            win.downloadFile = msg.file || ""
          } else if (msg.event === "done" || msg.downloaded !== undefined) {
            dlProc._lastDone = msg
          }
        } catch (e) {}
      }
    }
    stderr: SplitParser { onRead: function(line) { dlProc._err += line + "\n" } }
    onExited: function(code) {
      win.downloading = false
      var data = dlProc._lastDone
      dlProc._lastDone = null
      if (code !== 0 || !data || !data.ok) {
        win.errorMessage = (data && data.error) ? data.error : (dlProc._err.trim() || "Download failed")
        return
      }
      win.downloadPct = 100
      var downloadedList = data.downloaded || []
      var skippedList = data.skipped || []
      var n = downloadedList.length
      var nextSaved = Object.assign({}, win.downloadedNames)
      for (var i = 0; i < downloadedList.length; i++) {
        var fp = String(downloadedList[i])
        var base = fp.substring(fp.lastIndexOf("/") + 1)
        if (base) nextSaved[base] = true
      }
      for (var j = 0; j < skippedList.length; j++) {
        nextSaved[String(skippedList[j])] = true
      }
      win.downloadedNames = nextSaved
      var parts = []
      if (n > 0) {
        parts.push(strings
          ? strings.tn("gallery.downloaded", n).arg(Commons.I18n.formatNumber(n))
          : ("Downloaded " + n))
      }
      if (skippedList.length > 0) {
        parts.push(strings
          ? strings.tn("gallery.skipped", skippedList.length).arg(Commons.I18n.formatNumber(skippedList.length))
          : ("Skipped " + skippedList.length + " already downloaded"))
      }
      var doneLabel = parts.length > 0 ? parts.join(" · ") : "Nothing new to download"
      win.statusMessage = doneLabel
      win.showToast("✓  " + doneLabel)
      if ((data.errors || []).length > 0) {
        win.errorMessage = data.errors.length + " failed"
      } else {
        win.clearSelection()
      }
    }
  }

  Process {
    id: existingProc
    property string _buf: ""
    stdout: SplitParser { onRead: function(line) { existingProc._buf += line } }
    onExited: function(code) {
      if (code === 0) {
        try {
          var data = JSON.parse(existingProc._buf.trim())
          if (data && data.ok && data.existing) {
            var nextSaved = {}
            for (var i = 0; i < data.existing.length; i++) {
              nextSaved[data.existing[i]] = true
            }
            win.downloadedNames = nextSaved
            var nextSel = {}
            for (var k in win.selectedPaths) {
              if (!win.selectedPaths[k]) continue
              var base = k.substring(k.lastIndexOf("/") + 1)
              if (!nextSaved[base]) nextSel[k] = true
            }
            win.selectedPaths = nextSel
            win.updateSelectedCount()
          }
        } catch (e) {}
      }
      existingProc._buf = ""
    }
  }

  Process {
    id: folderPickerProc
    property string _buf: ""
    stdout: SplitParser { onRead: function(line) { folderPickerProc._buf += line } }
    onExited: function(code) {
      if (code === 0) {
        var picked = folderPickerProc._buf.trim()
        if (picked.length > 0) {
          if (win.browseTargetField === "jpg") jpgInput.text = picked
          else if (win.browseTargetField === "raw") rawInput.text = picked
          else destInput.text = picked
        }
      }
      folderPickerProc._buf = ""
    }
  }

  FocusScope {
    anchors.fill: parent
    focus: true

    Keys.onPressed: function(event) {
      if (win.settingsOpen) {
        if (event.key === Qt.Key_Escape) {
          win.closeSettings()
          event.accepted = true
        }
      } else if (win.previewOpen) {
        if (event.key === Qt.Key_Escape) {
          win.closePreview()
          event.accepted = true
        } else if (event.key === Qt.Key_Left || event.key === Qt.Key_H) {
          if (win.previewIndex > 0) win.openPreview(win.previewIndex - 1)
          event.accepted = true
        } else if (event.key === Qt.Key_Right || event.key === Qt.Key_L) {
          if (win.previewIndex < win.filteredPhotos.length - 1) win.openPreview(win.previewIndex + 1)
          event.accepted = true
        } else if (event.key === Qt.Key_Space) {
          if (win.currentPhoto && !win.isSavedName(win.currentPhoto.name)) {
            win.toggleSelect(win.currentPhoto.path, win.previewIndex, win.currentPhoto.name)
          }
          event.accepted = true
        }
      } else if (event.key === Qt.Key_Escape) {
        if (win.selectMode || win.selectedCount > 0) {
          win.clearSelection()
        } else {
          win.closeRequested()
        }
        event.accepted = true
      }
    }

    ColumnLayout {
      anchors.fill: parent
      anchors.margins: Style.space(18)
      spacing: Style.space(12)

      // Minimal header bar
      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(10)

        RowLayout {
          spacing: Style.space(8)

          Rectangle {
            width: Style.space(8)
            height: Style.space(8)
            radius: Style.space(4)
            color: win.cameraConnected ? Commons.Color.accent : Qt.darker(Commons.Color.foreground, 1.8)
            Behavior on color { ColorAnimation { duration: Style.duration(180) } }
          }

          Text {
            textFormat: Text.PlainText
            text: win.cameraModel.length > 0 ? win.cameraModel : tr("gallery.title")
            color: Commons.Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.title
            font.bold: true
          }

          Text {
            textFormat: Text.PlainText
            visible: win.allPhotos.length > 0
            text: Commons.I18n.formatNumber(win.filteredPhotos.length)
            color: Qt.darker(Commons.Color.foreground, 1.45)
            font.family: Style.font.family
            font.pixelSize: Style.font.body
          }
        }

        Item { Layout.fillWidth: true }

        // Segmented filter pill
        Rectangle {
          radius: Style.space(8)
          color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.06)
          border.width: 1
          border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.1)
          implicitWidth: filterRow.implicitWidth + Style.space(6)
          implicitHeight: filterRow.implicitHeight + Style.space(6)

          RowLayout {
            id: filterRow
            anchors.centerIn: parent
            spacing: Style.space(2)

            Repeater {
              model: [
                { key: "all", label: tr("filter.all") },
                { key: "jpg", label: tr("filter.jpg") },
                { key: "raw", label: tr("filter.raw") }
              ]

              Rectangle {
                required property var modelData
                readonly property bool isActive: win.kindFilter === modelData.key
                radius: Style.space(6)
                color: isActive ? Commons.Color.accent : "transparent"
                implicitWidth: filterLbl.implicitWidth + Style.space(20)
                implicitHeight: filterLbl.implicitHeight + Style.space(8)
                Behavior on color { ColorAnimation { duration: Style.duration(150); easing.type: Easing.OutCubic } }

                Text {
                  id: filterLbl
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: modelData.label
                  color: isActive ? Commons.Color.background : Commons.Color.foreground
                  font.family: Style.font.family
                  font.pixelSize: Style.font.caption
                  font.bold: isActive
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    win.kindFilter = modelData.key
                    win.applyFilter()
                    win.enqueueThumbs()
                  }
                }
              }
            }
          }
        }

        Button {
          bordered: true
          iconText: "󰑐"
          tooltipText: tr("action.refresh")
          enabled: !win.loadingList
          onClicked: win.refreshPhotos()
        }

        Button {
          bordered: true
          iconText: "󰒓"
          tooltipText: tr("action.settings")
          onClicked: win.openSettings()
        }
      }

      // Secondary selection/action strip
      RowLayout {
        Layout.fillWidth: true
        spacing: Style.space(8)

        Text {
          textFormat: Text.PlainText
          Layout.fillWidth: true
          elide: Text.ElideRight
          text: win.errorMessage.length > 0
            ? win.errorMessage
            : win.selectedCount > 0
              ? (strings ? strings.tn("gallery.selected", win.selectedCount).arg(Commons.I18n.formatNumber(win.selectedCount)) : (win.selectedCount + " selected")) + "  ·  Shift+click for range"
              : win.selectMode
                ? "Click photos to select  ·  Shift+click for range"
                : win.statusMessage
          color: win.errorMessage.length > 0 ? Commons.Color.urgent : Qt.darker(Commons.Color.foreground, 1.4)
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }

        Button {
          bordered: true
          selected: win.splitFolders
          text: (win.splitFolders ? "✓ " : "") + tr("action.splitFolders")
          onClicked: win.splitFoldersToggled(!win.splitFolders)
        }
        Button {
          bordered: true
          selected: win.selectMode
          text: win.selectMode ? tr("action.done") : tr("action.select")
          enabled: win.filteredPhotos.length > 0
          onClicked: win.selectMode = !win.selectMode
        }
        Button {
          bordered: true
          text: tr("action.selectAll")
          enabled: win.filteredPhotos.length > 0
          onClicked: win.selectAllFiltered()
        }
        Button {
          bordered: true
          text: tr("action.clear")
          enabled: win.selectedCount > 0
          onClicked: win.clearSelection()
        }
        Button {
          bordered: true
          selected: win.selectedCount > 0
          text: win.selectedCount > 0
            ? tr("action.downloadSelected").arg(Commons.I18n.formatNumber(win.selectedCount))
            : tr("action.download")
          enabled: win.selectedCount > 0 && !win.downloading
          onClicked: win.downloadSelected()
        }
      }

      PanelSeparator { Layout.fillWidth: true }

      // Main photo grid
      Item {
        Layout.fillWidth: true
        Layout.fillHeight: true

        // Minimal empty state
        Column {
          anchors.centerIn: parent
          spacing: Style.space(10)
          visible: win.filteredPhotos.length === 0 && !win.loadingList

          Text {
            anchors.horizontalCenter: parent.horizontalCenter
            textFormat: Text.PlainText
            text: "󰄀"
            color: Qt.darker(Commons.Color.foreground, 1.8)
            font.family: Style.font.family
            font.pixelSize: Style.space(36)
          }
          Text {
            anchors.horizontalCenter: parent.horizontalCenter
            textFormat: Text.PlainText
            text: tr("gallery.empty")
            color: Qt.darker(Commons.Color.foreground, 1.4)
            font.family: Style.font.family
            font.pixelSize: Style.font.body
          }
        }

        GridView {
          id: grid
          anchors.fill: parent
          clip: true
          cellWidth: Math.max(176, Math.floor(width / Math.max(2, Math.floor(width / 192))))
          cellHeight: Math.round(cellWidth * 0.86)
          model: win.filteredPhotos

          ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

          delegate: Item {
            id: cellRoot
            width: grid.cellWidth
            height: grid.cellHeight

            readonly property bool isSaved: !!win.downloadedNames[modelData.name]
            readonly property bool isSel: !isSaved && !!win.selectedPaths[modelData.path]
            readonly property string thumbSrc: win.thumbMap[modelData.path] || ""
            property bool isHovered: false

            Rectangle {
              id: card
              anchors.fill: parent
              anchors.margins: Style.space(7)
              radius: Style.space(10)
              color: isSel
                ? Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.16)
                : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, cellRoot.isHovered ? 0.08 : 0.04)
              border.width: isSel ? 2 : 1
              border.color: isSel
                ? Commons.Color.accent
                : Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, cellRoot.isHovered ? 0.25 : 0.1)
              scale: cellRoot.isHovered ? 1.015 : 1.0

              Behavior on scale {
                NumberAnimation { duration: Style.duration(160); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
              }
              Behavior on border.color { ColorAnimation { duration: Style.duration(140) } }
              Behavior on color { ColorAnimation { duration: Style.duration(140) } }

              ColumnLayout {
                anchors.fill: parent
                anchors.margins: Style.space(7)
                spacing: Style.space(6)

                Rectangle {
                  Layout.fillWidth: true
                  Layout.fillHeight: true
                  radius: Style.space(7)
                  color: Qt.rgba(0, 0, 0, 0.22)
                  clip: true

                  Image {
                    id: thumbImg
                    anchors.fill: parent
                    source: thumbSrc
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: true
                    opacity: status === Image.Ready ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
                  }

                  Text {
                    anchors.centerIn: parent
                    visible: thumbImg.status !== Image.Ready
                    textFormat: Text.PlainText
                    text: modelData.kind === "raw" ? "RAW" : "󰄀"
                    color: Qt.darker(Commons.Color.foreground, 1.7)
                    font.family: Style.font.family
                    font.pixelSize: Style.font.subtitle
                  }

                  // Selection check pill (top-left) — inactive for already-downloaded photos
                  Rectangle {
                    anchors.top: parent.top
                    anchors.left: parent.left
                    anchors.margins: Style.space(6)
                    width: cellRoot.isSaved ? (savedLbl.implicitWidth + Style.space(12)) : Style.space(22)
                    height: Style.space(22)
                    radius: Style.space(11)
                    color: cellRoot.isSaved
                      ? Qt.rgba(0, 0, 0, 0.62)
                      : isSel ? Commons.Color.accent : Qt.rgba(0, 0, 0, cellRoot.isHovered ? 0.55 : 0.35)
                    border.width: 1
                    border.color: cellRoot.isSaved
                      ? Qt.rgba(1, 1, 1, 0.25)
                      : isSel ? Commons.Color.accent : Qt.rgba(1, 1, 1, 0.55)
                    opacity: cellRoot.isSaved ? 0.8 : (isSel || cellRoot.isHovered || win.selectMode ? 1 : 0.72)
                    Behavior on color { ColorAnimation { duration: Style.duration(120) } }
                    Behavior on opacity { NumberAnimation { duration: Style.duration(140) } }

                    Text {
                      id: savedLbl
                      anchors.centerIn: parent
                      textFormat: Text.PlainText
                      text: cellRoot.isSaved ? ("✓ " + tr("badge.saved")) : "✓"
                      visible: cellRoot.isSaved || isSel
                      color: cellRoot.isSaved ? Qt.rgba(1, 1, 1, 0.78) : Commons.Color.background
                      font.family: Style.font.family
                      font.pixelSize: Math.max(9, Style.font.caption - (cellRoot.isSaved ? 1 : 0))
                      font.bold: true
                    }

                    MouseArea {
                      anchors.fill: parent
                      enabled: !cellRoot.isSaved
                      cursorShape: cellRoot.isSaved ? Qt.ArrowCursor : Qt.PointingHandCursor
                      onClicked: function(mouse) {
                        mouse.accepted = true
                        if (mouse.modifiers & Qt.ShiftModifier) {
                          win.selectRange(index)
                        } else {
                          win.toggleSelect(modelData.path, index, modelData.name)
                        }
                      }
                    }
                  }

                  // Minimal kind badge (top-right)
                  Rectangle {
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.margins: Style.space(6)
                    radius: Style.space(4)
                    color: Qt.rgba(0, 0, 0, 0.58)
                    implicitWidth: kindLabel.implicitWidth + Style.space(8)
                    implicitHeight: kindLabel.implicitHeight + Style.space(3)

                    Text {
                      id: kindLabel
                      anchors.centerIn: parent
                      textFormat: Text.PlainText
                      text: modelData.kind.toUpperCase()
                      color: modelData.kind === "raw" ? Commons.Color.accent : "#ffffff"
                      font.family: Style.font.family
                      font.pixelSize: Math.max(9, Style.font.caption - 1)
                      font.bold: true
                    }
                  }
                }

                // Clean metadata row
                RowLayout {
                  Layout.fillWidth: true
                  spacing: Style.space(4)

                  Text {
                    Layout.fillWidth: true
                    textFormat: Text.PlainText
                    elide: Text.ElideRight
                    text: modelData.name
                    color: Commons.Color.foreground
                    font.family: Style.font.family
                    font.pixelSize: Style.font.caption
                  }

                  Text {
                    textFormat: Text.PlainText
                    text: win.formatBytes(modelData.size)
                    color: Qt.darker(Commons.Color.foreground, 1.55)
                    font.family: Style.font.family
                    font.pixelSize: Math.max(9, Style.font.caption - 1)
                  }
                }
              }

              MouseArea {
                anchors.fill: parent
                z: -1
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onEntered: cellRoot.isHovered = true
                onExited: cellRoot.isHovered = false
                onClicked: function(mouse) {
                  if (mouse.modifiers & Qt.ShiftModifier) {
                    win.selectRange(index)
                  } else if (win.selectMode || (mouse.modifiers & Qt.ControlModifier)) {
                    if (!cellRoot.isSaved) {
                      win.toggleSelect(modelData.path, index, modelData.name)
                    }
                  } else {
                    win.openPreview(index)
                  }
                }
              }
            }
          }
        }
      }

      // Animated transfer progress bar
      Rectangle {
        Layout.fillWidth: true
        visible: win.downloading
        implicitHeight: Style.space(44)
        radius: Style.space(8)
        color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.1)
        border.width: 1
        border.color: Qt.rgba(Commons.Color.accent.r, Commons.Color.accent.g, Commons.Color.accent.b, 0.35)
        opacity: win.downloading ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }

        ColumnLayout {
          anchors.fill: parent
          anchors.margins: Style.space(10)
          spacing: Style.space(6)

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(8)

            Rectangle {
              id: pulseDot
              width: Style.space(7)
              height: Style.space(7)
              radius: Style.space(4)
              color: Commons.Color.accent

              SequentialAnimation on opacity {
                running: win.downloading
                loops: Animation.Infinite
                NumberAnimation { to: 0.3; duration: Style.duration(550); easing.type: Easing.InOutSine }
                NumberAnimation { to: 1.0; duration: Style.duration(550); easing.type: Easing.InOutSine }
              }
            }

            Text {
              textFormat: Text.PlainText
              Layout.fillWidth: true
              elide: Text.ElideRight
              text: win.downloadFile.length > 0
                ? tr("gallery.downloading").arg(win.downloadFile)
                : tr("gallery.downloading").arg(win.downloadTotal)
              color: Commons.Color.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
            }

            Text {
              textFormat: Text.PlainText
              text: Commons.I18n.formatNumber(win.downloadDone) + " / " + Commons.I18n.formatNumber(win.downloadTotal)
              color: Commons.Color.accent
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }

          Rectangle {
            id: progressTrack
            Layout.fillWidth: true
            height: Style.space(4)
            radius: Style.space(2)
            color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.14)
            clip: true

            Rectangle {
              height: parent.height
              radius: parent.radius
              color: Commons.Color.accent
              width: Math.max(Style.space(8), parent.width * (win.downloadPct / 100))
              Behavior on width {
                NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic }
              }
            }
          }
        }
      }

      // Quiet footer path
      Text {
        textFormat: Text.PlainText
        Layout.fillWidth: true
        elide: Text.ElideMiddle
        text: win.splitFolders
          ? tr("status.destSplit").arg(win.jpgDir).arg(win.rawDir)
          : tr("status.dest").arg(win.destDir)
        color: Qt.darker(Commons.Color.foreground, 1.6)
        font.family: Style.font.family
        font.pixelSize: Math.max(10, Style.font.caption - 1)
      }
    }

    // Transfer complete toast
    Rectangle {
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: parent.bottom
      anchors.bottomMargin: Style.space(46)
      radius: Style.space(18)
      color: Commons.Color.accent
      implicitWidth: toastLabel.implicitWidth + Style.space(28)
      implicitHeight: toastLabel.implicitHeight + Style.space(14)
      opacity: win.toastShown ? 1 : 0
      scale: win.toastShown ? 1 : 0.95
      visible: opacity > 0.01

      Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
      Behavior on scale {
        NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
      }

      Text {
        id: toastLabel
        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: win.toastText
        color: Commons.Color.background
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        font.bold: true
      }
    }

    // Clean full-window preview overlay
    Rectangle {
      id: previewOverlay
      anchors.fill: parent
      color: Qt.rgba(Commons.Color.background.r, Commons.Color.background.g, Commons.Color.background.b, 0.97)
      opacity: win.previewOpen ? 1 : 0
      scale: win.previewOpen ? 1 : 0.97
      visible: opacity > 0.01

      Behavior on opacity { NumberAnimation { duration: Style.duration(170); easing.type: Easing.OutCubic } }
      Behavior on scale {
        NumberAnimation { duration: Style.duration(170); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
      }

      ColumnLayout {
        anchors.fill: parent
        anchors.margins: Style.space(18)
        spacing: Style.space(12)

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(8)

          Text {
            textFormat: Text.PlainText
            Layout.fillWidth: true
            elide: Text.ElideRight
            text: win.currentPhoto
              ? win.currentPhoto.name + "  ·  " + win.currentPhoto.kind.toUpperCase() + "  ·  " + win.formatBytes(win.currentPhoto.size) + (win.currentPhoto.date ? "  ·  " + win.currentPhoto.date : "")
              : ""
            color: Commons.Color.foreground
            font.family: Style.font.family
            font.pixelSize: Style.font.subtitle
            font.bold: true
          }

          Button {
            bordered: true
            selected: win.currentPhoto ? !!win.selectedPaths[win.currentPhoto.path] : false
            enabled: !!win.currentPhoto && !win.isSavedName(win.currentPhoto.name)
            text: (win.currentPhoto && win.isSavedName(win.currentPhoto.name))
              ? ("✓ " + tr("badge.saved"))
              : (win.currentPhoto && win.selectedPaths[win.currentPhoto.path]) ? "✓ Selected" : "Select"
            onClicked: {
              if (win.currentPhoto && !win.isSavedName(win.currentPhoto.name)) {
                win.toggleSelect(win.currentPhoto.path, win.previewIndex, win.currentPhoto.name)
              }
            }
          }

          Button {
            bordered: true
            text: (win.currentPhoto && win.isSavedName(win.currentPhoto.name))
              ? tr("action.alreadySaved")
              : tr("action.download")
            enabled: !!win.currentPhoto && !win.downloading && !win.isSavedName(win.currentPhoto.name)
            onClicked: {
              if (win.currentPhoto) win.downloadPaths([win.currentPhoto.path])
            }
          }

          Button {
            bordered: true
            text: tr("action.prev")
            enabled: win.previewIndex > 0
            onClicked: win.openPreview(win.previewIndex - 1)
          }

          Button {
            bordered: true
            text: tr("action.next")
            enabled: win.previewIndex < win.filteredPhotos.length - 1
            onClicked: win.openPreview(win.previewIndex + 1)
          }

          Button {
            bordered: true
            text: tr("action.close")
            onClicked: win.closePreview()
          }
        }

        Item {
          Layout.fillWidth: true
          Layout.fillHeight: true

          Image {
            id: previewImg
            anchors.fill: parent
            fillMode: Image.PreserveAspectFit
            source: win.previewLocalPath
            asynchronous: true
            opacity: status === Image.Ready ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: Style.duration(200); easing.type: Easing.OutCubic } }
          }

          Text {
            anchors.centerIn: parent
            visible: win.loadingPreview || previewImg.status !== Image.Ready
            textFormat: Text.PlainText
            text: win.loadingPreview ? tr("gallery.loading") : "Preview unavailable"
            color: Qt.darker(Commons.Color.foreground, 1.45)
            font.family: Style.font.family
            font.pixelSize: Style.font.subtitle
          }
        }

        Text {
          textFormat: Text.PlainText
          Layout.alignment: Qt.AlignHCenter
          text: "← → navigate  ·  Space select  ·  Esc close"
          color: Qt.darker(Commons.Color.foreground, 1.6)
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
      }
    }

    // Settings overlay modal
    Rectangle {
      id: settingsOverlay
      anchors.fill: parent
      color: Qt.rgba(Commons.Color.background.r, Commons.Color.background.g, Commons.Color.background.b, 0.92)
      opacity: win.settingsOpen ? 1 : 0
      visible: opacity > 0.01
      Behavior on opacity { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }

      MouseArea {
        anchors.fill: parent
        onClicked: win.closeSettings()
      }

      Rectangle {
        anchors.centerIn: parent
        width: Math.min(parent.width - Style.space(64), Style.space(560))
        implicitHeight: settingsCol.implicitHeight + Style.space(40)
        radius: Style.space(12)
        color: Commons.Color.background
        border.width: 1
        border.color: Qt.rgba(Commons.Color.foreground.r, Commons.Color.foreground.g, Commons.Color.foreground.b, 0.18)
        scale: win.settingsOpen ? 1 : 0.96
        Behavior on scale {
          NumberAnimation { duration: Style.duration(170); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
        }

        // Prevent clicks inside card from dismissing overlay
        MouseArea { anchors.fill: parent }

        ColumnLayout {
          id: settingsCol
          anchors.fill: parent
          anchors.margins: Style.space(20)
          spacing: Style.space(14)

          // Header
          RowLayout {
            Layout.fillWidth: true

            Text {
              textFormat: Text.PlainText
              Layout.fillWidth: true
              text: "󰒓  " + tr("settings.title")
              color: Commons.Color.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.title
              font.bold: true
            }

            Button {
              bordered: true
              text: tr("action.close")
              onClicked: win.closeSettings()
            }
          }

          PanelSeparator { Layout.fillWidth: true }

          // Mode toggle
          ColumnLayout {
            Layout.fillWidth: true
            spacing: Style.space(8)

            Text {
              textFormat: Text.PlainText
              text: tr("settings.mode")
              color: Qt.darker(Commons.Color.foreground, 1.35)
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(8)

              Button {
                Layout.fillWidth: true
                bordered: true
                selected: !win.draftSplitFolders
                text: (!win.draftSplitFolders ? "✓  " : "") + tr("settings.single")
                onClicked: win.draftSplitFolders = false
              }

              Button {
                Layout.fillWidth: true
                bordered: true
                selected: win.draftSplitFolders
                text: (win.draftSplitFolders ? "✓  " : "") + tr("settings.split")
                onClicked: win.draftSplitFolders = true
              }
            }
          }

          // Combined folder input
          ColumnLayout {
            Layout.fillWidth: true
            visible: !win.draftSplitFolders
            spacing: Style.space(6)

            Text {
              textFormat: Text.PlainText
              text: tr("settings.destDir")
              color: Commons.Color.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.body
            }

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(8)

              TextField {
                id: destInput
                Layout.fillWidth: true
                text: win.destDir
              }

              Button {
                bordered: true
                text: tr("action.browse")
                onClicked: win.browseFolder("dest")
              }
            }
          }

          // JPG folder input
          ColumnLayout {
            Layout.fillWidth: true
            visible: win.draftSplitFolders
            spacing: Style.space(6)

            Text {
              textFormat: Text.PlainText
              text: tr("settings.jpgDir")
              color: Commons.Color.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.body
            }

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(8)

              TextField {
                id: jpgInput
                Layout.fillWidth: true
                text: win.jpgDir
              }

              Button {
                bordered: true
                text: tr("action.browse")
                onClicked: win.browseFolder("jpg")
              }
            }
          }

          // RAW folder input
          ColumnLayout {
            Layout.fillWidth: true
            visible: win.draftSplitFolders
            spacing: Style.space(6)

            Text {
              textFormat: Text.PlainText
              text: tr("settings.rawDir")
              color: Commons.Color.foreground
              font.family: Style.font.family
              font.pixelSize: Style.font.body
            }

            RowLayout {
              Layout.fillWidth: true
              spacing: Style.space(8)

              TextField {
                id: rawInput
                Layout.fillWidth: true
                text: win.rawDir
              }

              Button {
                bordered: true
                text: tr("action.browse")
                onClicked: win.browseFolder("raw")
              }
            }
          }

          PanelSeparator { Layout.fillWidth: true }

          // Footer buttons
          RowLayout {
            Layout.fillWidth: true
            spacing: Style.space(8)

            Button {
              bordered: true
              text: tr("action.reset")
              onClicked: win.resetSettingsDefaults()
            }

            Item { Layout.fillWidth: true }

            Button {
              bordered: true
              text: tr("action.close")
              onClicked: win.closeSettings()
            }

            Button {
              bordered: true
              selected: true
              text: tr("action.save")
              onClicked: win.applySettings()
            }
          }
        }
      }
    }
  }
}
