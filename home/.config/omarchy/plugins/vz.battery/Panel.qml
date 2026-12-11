import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Bar mark for the peripherals the AreYouLowBattery daemon watches: a tray-like
// cascade of one icon per connected device, the worst battery in front, its
// level in the corner, the others behind it and fanned out on hover. The
// daemon rewrites /dev/shm/areyoulowbattery_status.json atomically every few
// seconds; the watch picks the write up and a timer re-reads the file in case
// the atomic replace dropped the watch. No tooltip: the marks say it all.
Panel {
  id: root
  moduleName: "vz.battery"
  manageIpc: false
  ipcTarget: ""

  readonly property string statusPath: "/dev/shm/areyoulowbattery_status.json"
  // The bar draws its own font (a Nerd Font); the marks are Material Symbols
  // names, which only substitute in the Material Symbols family.
  readonly property string glyphFamily: "Material Symbols Rounded"
  readonly property color urgentColor: bar ? bar.urgent : Commons.Color.urgent
  readonly property color markForeground: bar ? bar.barForeground : Commons.Color.foreground
  readonly property color textForeground: bar ? bar.foreground : Commons.Color.foreground
  readonly property bool verticalBar: bar ? bar.vertical : false
  // The warning band is the palette read warmer, never a foreign colour: the
  // three foregrounds are blended toward the same amber, so the mark, the
  // number and their neighbours keep the host's tone and only the hue moves.
  readonly property color warningTint: "#facc15"
  readonly property color markWarning: Qt.rgba(
    markForeground.r + (warningTint.r - markForeground.r) * 0.55,
    markForeground.g + (warningTint.g - markForeground.g) * 0.55,
    markForeground.b + (warningTint.b - markForeground.b) * 0.55,
    1
  )
  readonly property color textWarning: Qt.rgba(
    textForeground.r + (warningTint.r - textForeground.r) * 0.55,
    textForeground.g + (warningTint.g - textForeground.g) * 0.55,
    textForeground.b + (warningTint.b - textForeground.b) * 0.55,
    1
  )

  // The file exists and held a JSON array; devices is the last good snapshot.
  property bool haveFile: false
  property var devices: []

  readonly property var connectedDevices: devices.filter(function (d) {
    return d.isConnected && d.supported
  })
  // Worst first, unknown levels last; the stack shows the four worst, the
  // rest are left out.
  readonly property var stackDevices: {
    var list = connectedDevices.slice(0)
    list.sort(function (a, b) {
      var pa = a.percentage === null ? 101 : a.percentage
      var pb = b.percentage === null ? 101 : b.percentage
      if (pa !== pb) return pa - pb
      return a.name.localeCompare(b.name)
    })
    return list.slice(0, 4)
  }
  // The front card speaks for stackDevices[0]; the rest sit behind it.
  readonly property var frontDevice: stackDevices.length > 0 ? stackDevices[0] : null
  readonly property var backDevices: stackDevices.slice(1)
  readonly property bool available: haveFile && stackDevices.length > 0
  // The bar's own mark size, in this widget's units: the slot draws us scaled
  // by host.pluginIconScale (4/3 of Style.bar.iconCanvas against Tk's icon
  // size), so a touch above the logical icon font reads at the size of the
  // status icons beside us and not under them.
  readonly property int glyphPixel: Math.round(Style.bar.iconFont * 1.25)

  // The host sets this while the widget is hovered (SinglePluginEntry
  // revealHeld); the pointer keeps the fan working where it does not.
  HoverHandler {
    id: pointer
  }
  readonly property bool expanded: (!!bar && bar.centerSectionRevealHeld === true) || pointer.hovered || (fanPill.visible && fanPointer.hovered)

  function categoryGlyph(category) {
    switch (String(category || "")) {
    case "mouse": return "mouse"
    case "gamepad": return "sports_esports"
    case "headset": return "headphones"
    case "keyboard": return "keyboard"
    default: return "battery_std"
    }
  }

  function deviceGlyph(device) {
    if (!device) return "battery_unknown"
    return device.isCharging ? "battery_charging_full" : categoryGlyph(device.category)
  }

  // Three bands, and only one rule: a device that is charging is never a
  // complaint, whatever its level reads.
  function deviceCritical(device) {
    return !!device && !device.isCharging && device.percentage !== null && device.percentage < 15
  }

  function deviceWarning(device) {
    return !!device && !device.isCharging && device.percentage !== null && device.percentage >= 15 && device.percentage < 50
  }

  function deviceColor(device) {
    if (deviceCritical(device)) return urgentColor
    if (deviceWarning(device)) return markWarning
    return markForeground
  }

  function deviceTextColor(device) {
    if (deviceCritical(device)) return urgentColor
    if (deviceWarning(device)) return textWarning
    return textForeground
  }

  // Device names come from the daemon, which reads them off the hardware:
  // keep one line per device and a bounded length.
  function cleanName(value) {
    var s = String(value === undefined || value === null ? "" : value)
    s = s.replace(/[\u0000-\u001f\u007f]+/g, " ").replace(/\s+/g, " ").trim()
    if (s.length > 64) s = s.slice(0, 63) + "…"
    return s !== "" ? s : "Unknown device"
  }

  function normalize(list) {
    var out = []
    var count = Math.min(list.length, 32)
    for (var i = 0; i < count; i++) {
      var raw = list[i]
      if (!raw || typeof raw !== "object") continue
      var pct = null
      if (typeof raw.percentage === "number" && isFinite(raw.percentage))
        pct = Math.max(0, Math.min(100, Math.round(raw.percentage)))
      out.push({
        name: cleanName(raw.name),
        category: String(raw.category || "other"),
        percentage: pct,
        isCharging: raw.is_charging === true,
        isConnected: raw.is_connected !== false,
        supported: raw.supported !== false
      })
    }
    return out
  }

  function applySnapshot(raw) {
    var parsed = null
    try { parsed = JSON.parse(String(raw || "")) } catch (e) { parsed = null }
    // Not an array: no usable snapshot, so the daemon reads as not running.
    if (!Array.isArray(parsed)) {
      haveFile = false
      devices = []
      return
    }
    haveFile = true
    devices = normalize(parsed)
    checkNotifications(devices)
  }

  // --- notifications ---------------------------------------------------
  //
  // The 50% and 15% warnings belong to this bar, not to the daemon: the
  // thresholds are armed while a device discharges, fire once per cycle, and
  // re-arm only after the level climbs back above them. The state survives a
  // shell restart so a notification is never repeated for the same cycle.
  PersistentProperties {
    id: notifyStore
    reloadableId: "vz-battery-notify"
    property string stateJson: "{}"
  }

  function checkNotifications(list) {
    var state = {}
    try {
      var parsed = JSON.parse(notifyStore.stateJson || "{}")
      if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) state = parsed
    } catch (e) {
      state = {}
    }
    for (var i = 0; i < list.length; i++) {
      var d = list[i]
      if (!d || !d.isConnected || !d.supported || d.percentage === null) continue
      var pct = d.percentage
      var st = state[d.name]
      if (!st || typeof st !== "object") {
        state[d.name] = {
          armed50: !d.isCharging && pct > 50,
          armed15: !d.isCharging && pct > 15
        }
        continue
      }
      if (d.isCharging) continue
      if (pct > 50) st.armed50 = true
      if (pct > 15) st.armed15 = true
      if (pct <= 15 && st.armed15) {
        st.armed15 = false
        st.armed50 = false
        Util.execArgv([
          "omarchy-notification-send",
          "-g", "󱐋",
          "-u", "critical",
          "-i", "battery-caution",
          "-t", "15000",
          d.name + " — Bateria fraca (" + pct + "%)",
          "Bateria em nível crítico (15%). Conecte o carregador."
        ])
      } else if (pct <= 50 && st.armed50) {
        st.armed50 = false
        Util.execArgv([
          "omarchy-notification-send",
          "-g", "󰁾",
          "-u", "normal",
          "-i", "battery-good",
          "-t", "8000",
          d.name + " — Bateria em " + pct + "%",
          "A bateria atingiu 50%."
        ])
      }
    }
    // The snapshot is re-read every couple of seconds; only write when the
    // armed state actually moved.
    var serialized = JSON.stringify(state)
    if (serialized !== notifyStore.stateJson) notifyStore.stateJson = serialized
  }

  // --- the fan ---------------------------------------------------------
  //
  // The host clips every widget to its slot (SinglePluginEntry clips the
  // pill, BarWidgetSlot clips the stage), and the slot is shorter than one
  // peek: a second card cannot show inside it at all. So while more than one
  // device is connected the whole stack -- replica pill, front card, the cards
  // behind it -- lives on the window's content item, above the bar and outside
  // both clips, and comes home to the slot only when the last one goes.
  property Item fanHost: null
  property bool fanOpen: false
  property bool warnedFanHost: false

  // The topmost ancestor is the window's content item: no clip on the way up.
  function clipFreeHost() {
    var node = root.parent
    var top = null
    while (node) {
      top = node
      node = node.parent
    }
    return top
  }

  // The slot draws us through the host's scale (pluginIconScale, ~1.25). A
  // layer lifted onto the window leaves that scale behind, so it has to carry
  // it itself or the cards draw a fifth smaller than the front one. The factor
  // is measured, not assumed: a step of this widget's own units, mapped into
  // the host, is the same step the host draws us with.
  function fanScale(host) {
    var a = root.mapToItem(host, 0, 0)
    var bx = root.mapToItem(host, root.width, 0)
    var by = root.mapToItem(host, 0, root.height)
    function span(u, v) { return Math.sqrt((v.x - u.x) * (v.x - u.x) + (v.y - u.y) * (v.y - u.y)) }
    var sx = root.width > 0.01 ? span(a, bx) / root.width : 1
    var sy = root.height > 0.01 ? span(a, by) / root.height : 1
    var s = (sx + sy) / 2
    return (isFinite(s) && s > 0.01) ? s : 1
  }

  property bool dbgDone: false
  function dbg(tag, extra) {
    if (dbgDone) return
    console.log("VZBDBG", tag, "root", root.width, root.height,
      "stack", stack.width, stack.height, "button", button.width, button.height,
      "fanOpen", fanOpen, "host", !!fanHost, "win", !!fanLayer.window,
      "layer", fanLayer.width, fanLayer.height, extra || "")
  }

  function placeFan() {
    if (!fanOpen) return
    // The window under us can be rebuilt (a shell restart, a bar rebuild): go
    // by the current topmost ancestor, never by the one captured earlier, and
    // do nothing at all while the layer is not in a window yet.
    var host = clipFreeHost()
    if (!host) return
    if (host !== fanHost) {
      fanHost = host
      fanLayer.parent = host
      fanLayer.z = 10000
    }
    var p = root.mapToItem(host, 0, 0)
    var s = fanScale(host)
    // Scaled about its centre, the layer's drawn box starts half the growth
    // before its own corner: shift it back so the box begins exactly where the
    // slot draws it, and the front mark does not move.
    fanLayer.scale = s
    fanLayer.x = p.x + fanLayer.width * (s - 1) / 2
    fanLayer.y = p.y + fanLayer.height * (s - 1) / 2
    dbg("placed", p.x + "," + p.y + " s=" + s)
    dbgDone = true
  }

  function openFan() {
    if (fanOpen) {
      placeFan()
      return
    }
    var host = clipFreeHost()
    if (!host) {
      if (!warnedFanHost) {
        warnedFanHost = true
        console.warn("vz.battery: no clip-free ancestor; the stack stays inside the clipped slot")
      }
      return
    }
    fanHost = host
    fanLayer.parent = host
    fanLayer.z = 10000
    fanOpen = true
    placeFan()
  }

  function closeFan() {
    if (!fanOpen) return
    fanOpen = false
    fanHost = null
    fanLayer.scale = 1
    fanLayer.x = 0
    fanLayer.y = 0
    fanLayer.z = 200
    fanLayer.parent = stack
  }

  // One device shows its mark in the slot, as it always did; two or more keep
  // the stack on the window, idle or hovered, so the peek is never clipped.
  function syncFan() {
    if (root.backDevices.length > 0) {
      openFan()
      fanFollow.running = fanOpen
    } else {
      fanFollow.running = false
      closeFan()
    }
  }

  onBackDevicesChanged: syncFan()
  // The slot may be resized under us (a new icon scale or bar breadth).
  onWidthChanged: if (fanOpen) placeFan()
  onHeightChanged: if (fanOpen) placeFan()

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // The stack below draws the marks, so the button keeps only its slot; an
    // empty custom icon tells it there is something to show. No tooltip: the
    // marks speak for themselves.
    text: ""
    iconComponent: Component { Item {} }
    dimmed: !root.available
    // The mark reads; it opens nothing in this version.
    pressable: false

    Item {
      id: stack
      anchors.fill: parent

      // Nothing on show: the daemon's own unknown mark, dimmed by the button.
      Text {
        visible: !root.available
        anchors.centerIn: parent
        textFormat: Text.PlainText
        text: "battery_unknown"
        font.family: root.glyphFamily
        font.pixelSize: root.glyphPixel
        color: root.markForeground
      }

      // The stack: the front card and the ones behind it, on one replica of
      // the host's pill. It lives in the slot only while there is nothing to
      // fan; past one device it is lifted onto the window (see syncFan).
      Item {
        id: fanLayer
        x: 0
        y: 0
        width: stack.width
        height: stack.height
        z: 200
        // Lifted onto the window it carries the host's scale (placeFan), and
        // scales about its centre so the slot's box stays where it was.
        transformOrigin: Item.Center
        // Enabled so the pill can report the pointer: the fan hangs outside the
        // bar's slot, so the slot's own hover dies the moment the pointer walks
        // onto the grown pill, and the fan would fold under the cursor. Nothing
        // here takes clicks, only hover.
        enabled: true
        smooth: true

        // The pill the cards sit on. The host's own (BarContent draws one
        // behind the whole run, in Colours.m3surfaceContainer, radius = half
        // its breadth) is static and clipped to the slot, so the peek -- let
        // alone the fan -- would hang off it. This one is the same colour and
        // breadth, covers the host's for the whole slot and reaches past it:
        // idle it backs the peek, fanned it backs the cards. With one device it
        // is hidden, so nothing doubles.
        property real spread: root.expanded && root.backDevices.length > 0 ? 1 : 0
        Behavior on spread {
          NumberAnimation {
            duration: root.expanded ? Style.duration(180) : Style.duration(120)
            easing.type: Easing.Bezier
            easing.bezierCurve: Style.easeOut
          }
        }

        Rectangle {
          id: fanPill
          // Two reaches, from the far end of the slot: across the slot and the
          // peek, then across the whole fan.
          readonly property real idleExtent: 0
          readonly property real openExtent: root.height / 2 + root.glyphPixel
            + root.backDevices.length * 19 + 2
          readonly property real extent: Math.round(idleExtent + (openExtent - idleExtent) * fanLayer.spread)
          readonly property real capRadius: (root.verticalBar ? width : height) / 2
          visible: root.backDevices.length > 0 && extent > 0.5
          // From the far end of the slot: down a column, right along a row.
          // The end that grows is the rounded one; the other ends square inside
          // the host's pill, where the two are one colour and read as one pill.
          x: root.verticalBar ? Math.round((parent.width - width) / 2) : parent.width - width
          y: root.verticalBar ? parent.height - height : Math.round((parent.height - height) / 2)
          width: root.verticalBar ? parent.width : extent
          height: root.verticalBar ? extent : parent.height
          // Rounded where it grows, square where it meets the host's pill: the
          // square end sits inside the host's own rounded shoulder, so the two
          // read as one pill that stretched, with no gap and no seam.
          topLeftRadius: capRadius
          topRightRadius: root.verticalBar ? capRadius : 0
          bottomLeftRadius: root.verticalBar ? 0 : capRadius
          bottomRightRadius: 0
          color: root.bar ? root.bar.background : "transparent"

          // The pointer landing anywhere on the grown pill keeps the fan open.
          HoverHandler {
            id: fanPointer
          }
        }

        // The front card: the worst level, its number always in the corner.
        // Above the replica pill and the cards behind it, and drawn here --
        // not in the slot -- so it shares their scale and their anchor.
        Item {
          id: frontCard
          visible: root.frontDevice !== null
          anchors.fill: parent
          z: 40

          Text {
            id: frontGlyph
            anchors.centerIn: parent
            textFormat: Text.PlainText
            text: root.frontDevice ? root.deviceGlyph(root.frontDevice) : ""
            font.family: root.glyphFamily
            font.pixelSize: root.glyphPixel
            color: root.frontDevice ? root.deviceColor(root.frontDevice) : root.markForeground
          }

          Rectangle {
            id: frontPlate
            visible: root.frontDevice !== null && root.frontDevice.percentage !== null
            anchors.left: frontGlyph.left
            anchors.bottom: frontGlyph.bottom
            // Off the mark's own corner: down and left, so the glyph reads.
            anchors.leftMargin: -Style.space(2)
            anchors.bottomMargin: -Style.space(2)
            width: frontNumber.implicitWidth + Style.space(2)
            height: frontNumber.implicitHeight
            radius: Style.space(2)
            // Only the plate is translucent: the number keeps its full contrast.
            color: root.bar
              ? Qt.rgba(root.bar.background.r, root.bar.background.g, root.bar.background.b, 0.72)
              : "transparent"

            Text {
              id: frontNumber
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: root.frontDevice && root.frontDevice.percentage !== null
                ? String(root.frontDevice.percentage) : ""
              // The glyph's own rule: the level carries the same band as the mark.
              color: root.deviceTextColor(root.frontDevice)
              font.family: "JetBrainsMono Nerd Font"
              font.pixelSize: Style.space(8)
              font.bold: true
            }
          }
        }

        Repeater {
          model: root.backDevices

          delegate: Item {
            id: cell
            required property var modelData
            required property int index
            readonly property int depth: index + 1
            readonly property real level: modelData.percentage === null ? -1 : modelData.percentage
            // 0 folded, 1 fanned out; each card follows the one before it.
            property real reveal: 0

            anchors.fill: parent
            z: 10 - index

            Connections {
              target: root
              function onExpandedChanged() { step.restart() }
            }
            Timer {
              id: step
              interval: cell.depth * 40
              onTriggered: cell.reveal = root.expanded ? 1 : 0
            }
            Behavior on reveal {
              NumberAnimation {
                duration: root.expanded ? Style.duration(180) : Style.duration(120)
                easing.type: Easing.Bezier
                easing.bezierCurve: Style.easeOut
              }
            }

            // How far this card sits from the front one along the bar: half a
            // step folded (a peek you can read as a second mark), a whole icon
            // step fanned out.
            readonly property real offset: cell.depth * (8 + 11 * cell.reveal)

            Item {
              id: shift
              anchors.centerIn: parent
              anchors.verticalCenterOffset: root.verticalBar ? -cell.offset : 0
              anchors.horizontalCenterOffset: root.verticalBar ? 0 : -cell.offset
              width: glyph.width
              height: glyph.height
              // Same size as the front card: only the offset and the opacity
              // tell the cards apart. A card that shrank read as a glitch.
              opacity: 0.7 + 0.3 * cell.reveal

              Text {
                id: glyph
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: root.deviceGlyph(cell.modelData)
                font.family: root.glyphFamily
                font.pixelSize: root.glyphPixel
                color: root.deviceColor(cell.modelData)
              }

              // The level on the mark's corner, shown as the card comes out.
              Rectangle {
                id: plate
                visible: cell.level >= 0
                opacity: cell.reveal
                anchors.left: glyph.left
                anchors.bottom: glyph.bottom
                // As on the front card: off the mark's own corner.
                anchors.leftMargin: -Style.space(2)
                anchors.bottomMargin: -Style.space(2)
                width: number.implicitWidth + Style.space(2)
                height: number.implicitHeight
                radius: Style.space(2)
                color: root.bar
                  ? Qt.rgba(root.bar.background.r, root.bar.background.g, root.bar.background.b, 0.72)
                  : "transparent"

                Text {
                  id: number
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: String(cell.level)
                  color: root.deviceTextColor(cell.modelData)
                  font.family: "JetBrainsMono Nerd Font"
                  font.pixelSize: Style.space(8)
                  font.bold: true
                }
              }
            }
          }
        }
      }
    }
  }

  // While the stack is on the window, follow the bar: it can move, fold, or
  // reflow under us, and the slot can be resized.
  Timer {
    id: fanFollow
    interval: 33
    repeat: true
    running: false
    onTriggered: root.placeFan()
  }

  property FileView statusFile: FileView {
    path: root.statusPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.applySnapshot(text())
    onLoadFailed: {
      root.haveFile = false
      root.devices = []
    }
  }

  // The atomic replace can drop the watch; this keeps the mark current.
  Timer {
    interval: 2000
    repeat: true
    running: true
    onTriggered: root.statusFile.reload()
  }

  Component.onCompleted: {
    statusFile.reload()
    syncFan()
  }
  Component.onDestruction: {
    if (fanHost) {
      try { fanLayer.parent = stack } catch (e) {}
    }
  }
}
