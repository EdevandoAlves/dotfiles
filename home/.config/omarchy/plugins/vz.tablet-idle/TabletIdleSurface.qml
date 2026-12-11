import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Services.Mpris
import qs.Commons

// Braun x Omarchy Desk Instrument v4 — exclusivo do monitor TABLET.
// - Rodapé unificado e espelhado nas duas colunas (sempre):
//     Esquerda: Clima (Idle) | Relógio + Clima compactos (Modo Game / Now Playing)
//     Direita:  Mini-player MPRIS + 2 anéis circulares de Cota IA (Gemini & Z.AI)
// - Coluna direita:
//     Hardware (GPU, VRAM disponível, CPU, RAM + GPU/CPU/PC ~W + Rede sob demanda)
//     Deck / Foco: Mixer PipeWire por app + 6 teclas táteis (Mic, Som, Saída, DND, Print, Gravar)
//                  ou aba Foco (Pomodoro + Tarefas) no Idle
// - Coluna esquerda (Hero multi-jogo automático + preview manual):
//     Idle (Relógio) | Now Playing expandido (toque na capa) | PoE 2 (Atos + Price Check nativo)
//     | Backpack Battles (Receitas + Shop Odds) | Dawnwalker (Ciclo 30d/16 seg + Notas)
//     | Qualquer jogo Steam (Sessão + Notas)
// - Upgrades v4 (Hero Idle): Now Playing expandido · Modo noturno automático (scrim clicável)
//     · Faixa de clima das próximas horas · Pulso Dev/Agentes · Detalhes de cota G/Z (cartão)
//     · Cenas rápidas Foco/Jogos/Chill · Rede sob demanda · Lembrete em 1 linha + Gaveta de notificações
PanelWindow {
  id: win

  readonly property var monitor: screen ? Hyprland.monitorFor(screen) : null

  // Conta apenas janelas normais no workspace ativo do TABLET (ignora o Price Check flutuante)
  property int hyprRev: 0
  readonly property bool hasRegularWindowsOnTablet: {
    var _r = hyprRev
    var ws = monitor ? monitor.activeWorkspace : null
    if (!ws || !ws.toplevels) return false
    var vals = ws.toplevels.values
    if (!vals || vals.length === 0) return false
    for (var i = 0; i < vals.length; i++) {
      var t = vals[i]
      var ipc = t ? t.lastIpcObject : null
      var cls = ipc && ipc.class ? String(ipc.class) : ""
      if (cls === "poe2-hero-pricecheck" || cls.indexOf("chrome-127.0.0.1") === 0) continue
      return true
    }
    return false
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var n = event ? String(event.name || "") : ""
      if (n === "workspace" || n === "workspacev2" || n === "openwindow" || n === "closewindow" || n === "movewindow" || n === "movewindowv2") {
        hyprRevTimer.restart()
      }
    }
  }
  Timer {
    id: hyprRevTimer
    interval: 150
    repeat: false
    onTriggered: {
      Hyprland.refreshWorkspaces()
      Hyprland.refreshToplevels()
      win.hyprRev++
    }
  }

  color: "transparent"
  exclusionMode: ExclusionMode.Normal
  WlrLayershell.namespace: "vz-tablet-idle"
  WlrLayershell.layer: WlrLayer.Bottom
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  anchors { top: true; bottom: true; left: true; right: true }

  readonly property string stateHome: {
    var s = Quickshell.env("XDG_STATE_HOME")
    return s && s.length > 0 ? s : (Quickshell.env("HOME") + "/.local/state")
  }
  readonly property string pluginDir: Qt.resolvedUrl(".").toString().replace(/^file:\/\//, "")
  readonly property string sansFont: "IBM Plex Sans"
  readonly property string monoFont: Style.font.family

  // ------------------------------------------------------- Auto-hide barra Omacale (15s idle)
  property bool barHiddenByIdle: false

  Process {
    id: barToggleProc
    command: [win.pluginDir + "tablet-bar-toggle.sh", "show", "TABLET"]
  }

  function setTabletBar(action) {
    if (action === "hide" && barHiddenByIdle) return
    if (action === "show" && !barHiddenByIdle) return
    barHiddenByIdle = (action === "hide")
    barToggleProc.running = false
    barToggleProc.command = [win.pluginDir + "tablet-bar-toggle.sh", action, "TABLET"]
    barToggleProc.running = true
  }

  Timer {
    id: barAutoHideTimer
    interval: 15000
    repeat: false
    running: !win.hasRegularWindowsOnTablet && !win.barHiddenByIdle
    onTriggered: if (!win.hasRegularWindowsOnTablet) win.setTabletBar("hide")
  }

  onHasRegularWindowsOnTabletChanged: {
    if (hasRegularWindowsOnTablet) {
      barAutoHideTimer.stop()
      setTabletBar("show")
    } else {
      barAutoHideTimer.restart()
    }
  }

  Component.onCompleted: {
    if (!telemetryProc.running) telemetryProc.running = true
    if (!poe2Proc.running) poe2Proc.running = true
    if (!deckProc.running) deckProc.running = true
  }

  Component.onDestruction: {
    if (barHiddenByIdle) {
      Quickshell.execDetached([pluginDir + "tablet-bar-toggle.sh", "show", "TABLET"])
    }
  }

  // ------------------------------------------------------- Tema live do Omarchy
  property color bgColor: "#0E1012"
  property color fgColor: "#ECEEEB"
  property color mutedColor: "#8A9199"
  property color accentColor: "#E85D2A"
  property color greenColor: "#83AC7E"
  property color warnColor: "#D9534F"
  property color hairlineColor: Qt.rgba(fgColor.r, fgColor.g, fgColor.b, 0.11)
  property color trackColor: Qt.rgba(fgColor.r, fgColor.g, fgColor.b, 0.09)
  // Superfície opaca e ligeiramente elevada para cartões flutuantes (gaveta de notificações, detalhes de cota)
  readonly property color surfaceColor: Qt.rgba(
    bgColor.r + (fgColor.r - bgColor.r) * 0.045,
    bgColor.g + (fgColor.g - bgColor.g) * 0.045,
    bgColor.b + (fgColor.b - bgColor.b) * 0.045, 1)
  property string themeName: ""

  function parseColorsToml(raw) {
    if (!raw) return
    var map = {}
    var lines = String(raw).split("\n")
    for (var i = 0; i < lines.length; i++) {
      var m = lines[i].match(/^\s*([a-zA-Z0-9_]+)\s*=\s*"(#[0-9a-fA-F]{6})"\s*$/)
      if (m) map[m[1]] = m[2]
    }
    var baseBg = map.darker_background || map.dark_background || map.background || "#0E1012"
    var c = Qt.color(baseBg)
    bgColor = Qt.rgba(c.r * 0.72, c.g * 0.72, c.b * 0.72, 0.96)
    fgColor = Qt.color(map.bright_foreground || map.foreground || "#ECEEEB")
    mutedColor = Qt.color(map.dark_foreground || map.muted || "#8A9199")
    accentColor = Qt.color(map.accent || map.blue || "#E85D2A")
    greenColor = Qt.color(map.green || "#83AC7E")
    warnColor = Qt.color(map.red || map.orange || "#D9534F")
  }

  FileView {
    id: themeNameView
    path: win.stateHome + "/omarchy/current/theme.name"
    watchChanges: true
    printErrors: false
    onLoaded: {
      win.themeName = String(text() || "").trim()
      colorsTomlView.reload()
    }
    onFileChanged: reload()
  }

  FileView {
    id: colorsTomlView
    path: win.stateHome + "/omarchy/current/theme/colors.toml"
    watchChanges: true
    printErrors: false
    onLoaded: win.parseColorsToml(text())
    onFileChanged: reload()
  }

  // ------------------------------------------------------- Relógio & Data (PT-BR)
  property string hourText: "00"
  property string minuteText: "00"
  property string dateText: ""
  property string shortDateText: ""
  property int burnInStep: 0

  readonly property var ptDays: ["Domingo", "Segunda-feira", "Terça-feira", "Quarta-feira", "Quinta-feira", "Sexta-feira", "Sábado"]
  readonly property var ptDaysShort: ["dom", "seg", "ter", "qua", "qui", "sex", "sáb"]
  readonly property var ptMonths: ["janeiro", "fevereiro", "março", "abril", "maio", "junho", "julho", "agosto", "setembro", "outubro", "novembro", "dezembro"]
  readonly property var ptMonthsShort: ["jan", "fev", "mar", "abr", "mai", "jun", "jul", "ago", "set", "out", "nov", "dez"]

  property int minuteOfDay: 0

  function refreshClock() {
    var now = new Date()
    var hh = now.getHours()
    var mm = now.getMinutes()
    hourText = (hh < 10 ? "0" : "") + hh
    minuteText = (mm < 10 ? "0" : "") + mm
    dateText = ptDays[now.getDay()] + ", " + now.getDate() + " de " + ptMonths[now.getMonth()]
    shortDateText = ptDaysShort[now.getDay()] + ", " + now.getDate() + " " + ptMonthsShort[now.getMonth()]
    minuteOfDay = hh * 60 + mm
    rebuildWeatherHourly()
  }

  Timer {
    interval: 15000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: win.refreshClock()
  }

  // Anti-burn-in (+/- 3px a cada 5 min)
  Timer {
    interval: 300000
    running: true
    repeat: true
    onTriggered: win.burnInStep = (win.burnInStep + 1) % 4
  }
  readonly property int driftX: burnInStep === 1 ? 3 : (burnInStep === 3 ? -3 : 0)
  readonly property int driftY: burnInStep === 2 ? 3 : (burnInStep === 3 ? -2 : 0)

  // ------------------------------------------------------- Auxiliares de texto/número seguros (dados não confiáveis)
  function pad2(n) {
    return n < 10 ? "0" + n : "" + n
  }

  // Limita strings vindas de rede/arquivos/IPC antes de exibir (Plain Text sempre).
  function clipText(s, maxLen) {
    var str = String(s === null || s === undefined ? "" : s)
    return str.length > maxLen ? str.slice(0, maxLen) : str
  }

  function toBool(v) {
    return v === true || v === 1 || String(v) === "true"
  }

  function numOrNull(v) {
    if (v === null || v === undefined || v === "") return null
    var n = Number(v)
    return isFinite(n) ? n : null
  }

  // ------------------------------------------------------- Clima (São Paulo - Open-Meteo)
  property string weatherTemp: "--°"
  property string weatherDesc: "Carregando clima..."
  property string weatherRange: ""
  // Próximos 4 blocos de 3h: [{ hourLabel: "18h", temp: "24°", rainPct: 60 }]
  property var weatherHourly: []
  property var weatherHourlyRaw: []
  property string weatherHourlySig: ""
  property int sunriseMinute: -1   // minutos desde a meia-noite (fuso da API)
  property int sunsetMinute: -1

  function wmoToPt(code) {
    var c = Number(code)
    if (c === 0) return "Céu limpo"
    if (c === 1) return "Predominantemente limpo"
    if (c === 2) return "Parcialmente nublado"
    if (c === 3) return "Nublado"
    if (c === 45 || c === 48) return "Neblina"
    if (c >= 51 && c <= 57) return "Garoa"
    if (c >= 61 && c <= 65) return "Chuva"
    if (c >= 80 && c <= 82) return "Pancadas de chuva"
    if (c >= 95) return "Tempestade"
    return "Tempo estável"
  }

  // "2026-12-08T05:12" -> minutos desde a meia-noite (-1 se inválido)
  function minuteOfDayFromIso(s) {
    var m = String(s || "").match(/T(\d{2}):(\d{2})/)
    if (!m) return -1
    var v = Number(m[1]) * 60 + Number(m[2])
    return isFinite(v) ? v : -1
  }

  // Monta os próximos 4 blocos de 3h (+3h, +6h, +9h, +12h) a partir da hora local atual.
  // Só reatribui weatherHourly quando o conteúdo muda (evita recriar delegates a cada tick).
  function rebuildWeatherHourly() {
    var raw = weatherHourlyRaw
    var out = []
    if (raw && raw.length > 0) {
      var nowMs = Date.now()
      for (var k = 1; k <= 4; k++) {
        var t = new Date(nowMs + k * 3 * 3600 * 1000)
        var key = t.getFullYear() + "-" + pad2(t.getMonth() + 1) + "-" + pad2(t.getDate()) + "T" + pad2(t.getHours()) + ":00"
        for (var i = 0; i < raw.length; i++) {
          if (raw[i].t === key) {
            out.push({
              hourLabel: pad2(t.getHours()) + "h",
              temp: raw[i].temp === null ? "--°" : Math.round(raw[i].temp) + "°",
              rainPct: raw[i].rain
            })
            break
          }
        }
      }
    }
    var sig = JSON.stringify(out)
    if (sig !== weatherHourlySig) {
      weatherHourlySig = sig
      weatherHourly = out
    }
  }

  Process {
    id: weatherProc
    command: [
      "curl", "-fsS", "--max-time", "6", "--max-filesize", "65536",
      "https://api.open-meteo.com/v1/forecast?latitude=-23.5505&longitude=-46.6333&current=temperature_2m,weather_code&daily=temperature_2m_min,temperature_2m_max,sunrise,sunset&hourly=temperature_2m,precipitation_probability,weather_code&timezone=America%2FSao_Paulo&forecast_days=2"
    ]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          var d = JSON.parse(String(text || ""))
          if (!d) return
          if (d.current && typeof d.current.temperature_2m === "number") {
            win.weatherTemp = Math.round(d.current.temperature_2m) + "°"
            win.weatherDesc = win.wmoToPt(d.current.weather_code)
          }
          if (d.daily && d.daily.temperature_2m_min && d.daily.temperature_2m_max) {
            var lo = Math.round(Number(d.daily.temperature_2m_min[0]))
            var hi = Math.round(Number(d.daily.temperature_2m_max[0]))
            win.weatherRange = "mín " + lo + "° / máx " + hi + "°"
          }
          if (d.daily && Array.isArray(d.daily.sunrise) && Array.isArray(d.daily.sunset)) {
            win.sunriseMinute = win.minuteOfDayFromIso(d.daily.sunrise[0])
            win.sunsetMinute = win.minuteOfDayFromIso(d.daily.sunset[0])
          }
          var raw = []
          if (d.hourly && Array.isArray(d.hourly.time)) {
            var times = d.hourly.time
            var temps = Array.isArray(d.hourly.temperature_2m) ? d.hourly.temperature_2m : []
            var rains = Array.isArray(d.hourly.precipitation_probability) ? d.hourly.precipitation_probability : []
            var n = Math.min(times.length, 96)
            for (var i = 0; i < n; i++) {
              var t = String(times[i] || "")
              if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(t)) continue
              var tp = win.numOrNull(temps[i])
              var rn = win.numOrNull(rains[i])
              raw.push({
                t: t,
                temp: tp,
                rain: (rn === null || rn < 0) ? 0 : Math.min(100, Math.round(rn))
              })
            }
          }
          win.weatherHourlyRaw = raw
          win.rebuildWeatherHourly()
        } catch (e) {}
      }
    }
  }

  Timer {
    interval: 900000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: if (!weatherProc.running) weatherProc.running = true
  }

  // ------------------------------------------------------- Modo Noturno Automático (dim do palco) + proteção de burn-in
  // "auto" segue night light (hyprsunset) ou o sol (após o pôr do sol / antes do nascer);
  // sem dados do sol, cai para >= 20:00 ou < 06:00. O driftX/driftY do Relógio Gigante segue intacto.
  property string nightModePref: "auto"   // "auto" | "on" | "off"
  property double nightPrefManualAt: 0    // epoch ms do último toque local (evita que o status sobrescreva a escolha por ~3s)
  property bool nightLightActive: false
  readonly property bool isNightAuto: {
    if (nightLightActive) return true
    if (sunriseMinute >= 0 && sunsetMinute >= 0) {
      return minuteOfDay >= sunsetMinute || minuteOfDay < sunriseMinute
    }
    return minuteOfDay >= 20 * 60 || minuteOfDay < 6 * 60
  }
  readonly property bool nightDimActive: nightModePref === "on" || (nightModePref === "auto" && isNightAuto)

  function cycleNightMode() {
    var next = nightModePref === "auto" ? "on" : (nightModePref === "on" ? "off" : "auto")
    nightModePref = next
    nightPrefManualAt = Date.now()
    runDeckAction(["night-pref", next])
  }

  // ------------------------------------------------------- Telemetria Hardware + VRAM + Watts (2.5s)
  property int gpuPct: 0
  property int gpuTemp: 0
  property string vramUsedGb: "0.0"
  property string vramFreeGb: "8.0"
  property string vramTotalGb: "8.0"
  property int vramPct: 0
  property int gpuWatts: 0
  property int cpuPct: 0
  property int cpuTemp: 0
  property int cpuWatts: 0
  property int pcWatts: 0
  property string ramUsedGb: "0.0"
  property string ramTotalGb: "19.4"
  property int ramPct: 0
  // Rede física (só exibida quando há tráfego real >= 1 MB/s)
  property string netRxMbps: "0.0"
  property string netTxMbps: "0.0"
  property bool netActive: false

  Process {
    id: telemetryProc
    command: [win.pluginDir + "telemetry.sh"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          var t = JSON.parse(String(text || "").trim())
          if (!t) return
          win.gpuPct = Math.max(0, Math.min(100, Number(t.gpuPct) || 0))
          win.gpuTemp = Number(t.gpuTemp) || 0
          win.vramUsedGb = String(t.vramUsedGb || "0.0")
          win.vramFreeGb = String(t.vramFreeGb || "0.0")
          win.vramTotalGb = String(t.vramTotalGb || "8.0")
          win.vramPct = Math.max(0, Math.min(100, Number(t.vramPct) || 0))
          win.gpuWatts = Number(t.gpuWatts) || 0
          win.cpuPct = Math.max(0, Math.min(100, Number(t.cpuPct) || 0))
          win.cpuTemp = Number(t.cpuTemp) || 0
          win.cpuWatts = Number(t.cpuWatts) || 0
          win.pcWatts = Number(t.pcWatts) || 0
          win.ramUsedGb = String(t.ramUsedGb || "0.0")
          win.ramTotalGb = String(t.ramTotalGb || "19.4")
          win.ramPct = Math.max(0, Math.min(100, Number(t.ramPct) || 0))
          var rx = win.numOrNull(t.netRxMbps)
          var tx = win.numOrNull(t.netTxMbps)
          win.netRxMbps = (rx === null || rx < 0 ? 0 : rx).toFixed(1)
          win.netTxMbps = (tx === null || tx < 0 ? 0 : tx).toFixed(1)
          win.netActive = win.toBool(t.netActive)
        } catch (e) {}
      }
    }
  }

  Timer {
    interval: 2500
    running: !win.hasRegularWindowsOnTablet
    repeat: true
    triggeredOnStart: true
    onTriggered: if (!telemetryProc.running) telemetryProc.running = true
  }

  // ------------------------------------------------------- Deck Tátil, Mixer PipeWire, Multi-Game & Foco
  property bool micMuted: false
  property bool sinkMuted: false
  property int sinkVol: 80
  property string sinkLabel: "Fone"
  property bool dndActive: false
  property bool isRecording: false
  property var audioStreams: []
  property var focusTasks: []

  // Notificações (histórico pós-DND), lembrete, pulso Dev/Agentes, energia e cena ativa
  property bool notifDrawerOpen: false
  property var notifItems: []
  property int notifUnreadCount: 0
  property string notifSig: ""
  property var nextReminder: null   // null | { text, remaining, at, count }
  property string nextReminderSig: ""
  property var devPulse: emptyDevPulse()
  property string devPulseSig: ""
  property string powerProfile: ""
  property string activeScene: ""   // "" | "foco" | "jogos" | "chill"

  function emptyDevPulse() {
    return { visible: false, agents: [], ports: [], dockerCount: 0, git: null, alertText: "" }
  }

  readonly property bool devPulseVisible: devPulse !== null && devPulse.visible === true
  readonly property string devPulseAlert: devPulseVisible ? clipText(devPulse.alertText, 90) : ""
  readonly property var devPulsePorts: (devPulseVisible && Array.isArray(devPulse.ports)) ? devPulse.ports.slice(0, 4) : []
  readonly property int devPulseDocker: devPulseVisible ? Math.max(0, Number(devPulse.dockerCount) || 0) : 0
  readonly property string devPulseAgentsText: {
    if (!devPulseVisible || !Array.isArray(devPulse.agents)) return ""
    var names = []
    var list = devPulse.agents.slice(0, 4)
    for (var i = 0; i < list.length; i++) {
      var a = clipText(list[i], 10)
      if (a !== "" && names.indexOf(a) < 0) names.push(a)
    }
    return names.join(" · ")
  }
  readonly property var devPulseGit: (devPulseVisible && devPulse.git && typeof devPulse.git === "object") ? devPulse.git : null
  readonly property string devPulseGitText: {
    var g = devPulseGit
    if (!g) return ""
    var repo = clipText(g.repo, 28)
    var branch = clipText(g.branch, 32)
    if (repo === "" && branch === "") return ""
    if (branch === "") return repo
    return (repo === "" ? "git" : repo) + " · " + branch
  }
  readonly property int devPulseGitDirty: devPulseGit ? Math.max(0, Number(devPulseGit.dirty) || 0) : 0

  readonly property string reminderTailText: {
    if (!nextReminder) return ""
    var parts = []
    var rem = clipText(nextReminder.remaining, 24)
    var at = clipText(nextReminder.at, 10)
    if (rem !== "") parts.push(rem)
    if (at !== "") parts.push(at)
    return parts.join(" · ")
  }

  function powerProfileLabel() {
    if (powerProfile === "performance") return "Máx. desempenho"
    if (powerProfile === "balanced") return "Equilibrado"
    if (powerProfile === "power-saver") return "Economia"
    return clipText(powerProfile, 18)
  }

  // Multi-game detection + manual override
  property string detectedGameId: "none"
  property string detectedGameTitle: ""
  property string detectedGameSlug: ""
  property string genericGameNotes: ""
  property string manualMode: "" // "" = auto, "idle", "poe2", "backpack-battles"

  property int gameSessionStart: 0
  property string gameSessionText: ""

  readonly property string activeMode: {
    if (manualMode !== "") return manualMode
    if (detectedGameId !== "none") return detectedGameId
    if (poe2Running || priceCheckOpen) return "poe2"
    return "idle"
  }
  readonly property bool isGameMode: activeMode !== "idle"
  readonly property bool poe2Active: activeMode === "poe2"
  readonly property bool hasGameRightTab: activeMode === "poe2" || activeMode === "backpack-battles"

  property string rightTab: "deck" // "game" | "deck" | "foco"

  // Now Playing expandido ocupa o Hero Idle no lugar do Relógio Gigante.
  property bool nowPlayingExpanded: false

  // Ao entrar em qualquer jogo: recolhe o Now Playing e fecha a gaveta de notificações.
  onIsGameModeChanged: {
    if (isGameMode) {
      nowPlayingExpanded = false
      notifDrawerOpen = false
    }
  }
  onActiveModeChanged: {
    if (hasGameRightTab) {
      rightTab = "game"
    } else if (rightTab === "game") {
      rightTab = "deck"
    }
    if (activeMode === "poe2" && !poe2Proc.running) poe2Proc.running = true
    poe2BonusResetConfirm = false
    bpbResetConfirm = false
  }
  onNotifItemsChanged: if (notifItems.length === 0) notifDrawerOpen = false

  // Cenas rápidas (deck-action.sh scene-*): estado otimista + refresh do status em ~220ms.
  function applyScene(scene, tab) {
    runDeckAction(["scene-" + scene])
    activeScene = scene
    if (tab !== "") rightTab = tab
  }

  onDetectedGameIdChanged: {
    if (detectedGameId !== "none") {
      manualMode = ""
      gameSessionStart = Math.floor(Date.now() / 1000)
    } else {
      gameSessionStart = 0
      gameSessionText = ""
    }
  }

  function updateSessionTimer() {
    if (detectedGameId === "none" || gameSessionStart <= 0) {
      gameSessionText = ""
      return
    }
    var diff = Math.max(0, Math.floor(Date.now() / 1000) - gameSessionStart)
    var h = Math.floor(diff / 3600)
    var m = Math.floor((diff % 3600) / 60)
    var s = diff % 60
    if (h > 0) {
      gameSessionText = h + "h " + (m < 10 ? "0" : "") + m + "m"
    } else {
      gameSessionText = (m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s
    }
  }

  function runDeckAction(args) {
    var full = [win.pluginDir + "deck-action.sh"]
    for (var i = 0; i < args.length; i++) full.push(String(args[i]))
    Quickshell.execDetached(full)
    deckRefreshSoon.restart()
  }

  function runPoe2Action(args) {
    var full = [win.pluginDir + "deck-action.sh"]
    for (var i = 0; i < args.length; i++) full.push(String(args[i]))
    Quickshell.execDetached(full)
    poe2RefreshSoon.restart()
  }

  Timer {
    id: deckRefreshSoon
    interval: 220
    repeat: false
    onTriggered: if (!deckProc.running) deckProc.running = true
  }

  Timer {
    id: poe2RefreshSoon
    interval: 240
    repeat: false
    onTriggered: if (!poe2Proc.running) poe2Proc.running = true
  }

  Process {
    id: deckProc
    command: ["python3", win.pluginDir + "deck-status.py"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          var d = JSON.parse(String(text || "").trim())
          if (!d) return
          win.micMuted = !!d.micMuted
          win.sinkMuted = !!d.sinkMuted
          win.sinkVol = Math.max(0, Math.min(100, Number(d.sinkVol) || 0))
          win.sinkLabel = String(d.sinkLabel || "Fone")
          win.dndActive = !!d.dnd
          win.isRecording = !!d.recording
          win.audioStreams = Array.isArray(d.streams) ? d.streams : []
          win.focusTasks = Array.isArray(d.tasks) ? d.tasks : []
          if (d.activeGame) {
            win.detectedGameId = String(d.activeGame.id || "none")
            win.detectedGameTitle = String(d.activeGame.title || "")
            win.detectedGameSlug = String(d.activeGame.slug || "")
          }
          win.genericGameNotes = String(d.genericNotes || "")

          // ---- Estado persistido do Backpack Battles (respeita janela pós-toque) ----
          if (d.bpbState && typeof d.bpbState === "object" && (Date.now() - win.bpbManualAt) > 2500) {
            var bsSig = JSON.stringify(d.bpbState)
            if (bsSig !== win.bpbStateSig) {
              win.bpbStateSig = bsSig
              win.bpbRound = Math.max(1, Math.min(18, Math.round(Number(d.bpbState.round) || 1)))
              win.bpbPinnedIds = Array.isArray(d.bpbState.pinned) ? d.bpbState.pinned.slice(0, 3) : []
              win.bpbChecked = (d.bpbState.checked && typeof d.bpbState.checked === "object") ? d.bpbState.checked : ({})
            }
          }

          // ---- Notificações (máx. 8) ----
          var items = Array.isArray(d.notifItems) ? d.notifItems.slice(0, 8) : []
          var itemsSig = JSON.stringify(items)
          if (itemsSig !== win.notifSig) {
            win.notifSig = itemsSig
            win.notifItems = items
          }
          win.notifUnreadCount = Math.max(0, Number(d.notifUnreadCount) || 0)

          // ---- Próximo lembrete (null quando não há) ----
          var nr = d.nextReminder
          nr = (nr && typeof nr === "object" && win.clipText(nr.text, 4) !== "") ? nr : null
          var nrSig = JSON.stringify(nr)
          if (nrSig !== win.nextReminderSig) {
            win.nextReminderSig = nrSig
            win.nextReminder = nr
          }

          // ---- Pulso Dev / Agentes ----
          var dp = (d.devPulse && typeof d.devPulse === "object") ? d.devPulse : win.emptyDevPulse()
          var dpSig = JSON.stringify(dp)
          if (dpSig !== win.devPulseSig) {
            win.devPulseSig = dpSig
            win.devPulse = dp
          }

          // ---- Energia / Night light / Cena ativa ----
          win.powerProfile = win.clipText(d.powerProfile, 24)
          win.nightLightActive = win.toBool(d.nightLight)
          var scene = win.clipText(d.activeScene, 12)
          win.activeScene = (scene === "foco" || scene === "jogos" || scene === "chill") ? scene : ""
          // Preferência persistida do modo noturno (desde que não seja um toque muito recente)
          if ((d.nightModePref === "auto" || d.nightModePref === "on" || d.nightModePref === "off")
              && (Date.now() - win.nightPrefManualAt) > 3000) {
            win.nightModePref = d.nightModePref
          }
        } catch (e) {}
      }
    }
  }

  Timer {
    interval: 2500
    running: !win.hasRegularWindowsOnTablet
    repeat: true
    onTriggered: if (!deckProc.running) deckProc.running = true
  }

  // ------------------------------------------------------- Pomodoro (Aba Foco)
  property int pomoWorkMin: 25
  property int pomoBreakMin: 5
  property bool pomoIsBreak: false
  property bool pomoRunning: false
  property int pomoSecLeft: 25 * 60

  readonly property int pomoTotalSec: (pomoIsBreak ? pomoBreakMin : pomoWorkMin) * 60
  readonly property string pomoText: {
    var m = Math.floor(pomoSecLeft / 60)
    var s = pomoSecLeft % 60
    return (m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s
  }

  function setPomoPreset(workM, breakM) {
    pomoRunning = false
    pomoWorkMin = workM
    pomoBreakMin = breakM
    pomoIsBreak = false
    pomoSecLeft = workM * 60
  }

  function resetPomo() {
    pomoRunning = false
    pomoIsBreak = false
    pomoSecLeft = pomoWorkMin * 60
  }

  Timer {
    interval: 1000
    running: win.pomoRunning
    repeat: true
    onTriggered: {
      if (win.pomoSecLeft > 1) {
        win.pomoSecLeft--
      } else {
        win.pomoIsBreak = !win.pomoIsBreak
        win.pomoSecLeft = (win.pomoIsBreak ? win.pomoBreakMin : win.pomoWorkMin) * 60
        Quickshell.execDetached([
          "omarchy-notification-send",
          win.pomoIsBreak ? "Pomodoro concluído — pausa de " + win.pomoBreakMin + " min" : "Pausa encerrada — volta ao foco"
        ])
      }
    }
  }

  // ------------------------------------------------------- Dados Backpack Battles (offline + run state persistido)
  property var bpbClasses: ["Geral", "Ranger", "Reaper", "Pyromancer", "Berserker", "Mage", "Adventurer"]
  property var bpbPlayableClasses: ["Ranger", "Reaper", "Pyromancer", "Berserker", "Mage", "Adventurer"]
  property var bpbCategories: ["Todas", "Armas", "Poções", "Armaduras", "Comida/Pets", "Gemas"]
  property var bpbRecipesAll: []
  property var bpbShopOdds: []
  property var bpbSubclassesByClass: ({})
  property string bpbSelectedClass: "Geral"
  property string bpbSelectedCat: "Todas"

  property int bpbRound: 1
  property var bpbPinnedIds: []
  property var bpbChecked: ({})
  property string bpbStateSig: ""
  property double bpbManualAt: 0
  property bool bpbResetConfirm: false

  function bpbIsPinned(rid) {
    var id = String(rid || "")
    if (!id) return false
    for (var i = 0; i < bpbPinnedIds.length; i++) {
      if (String(bpbPinnedIds[i]) === id) return true
    }
    return false
  }

  function bpbIsIngChecked(rid, slot) {
    var k = String(rid || "") + ":" + String(slot || "")
    return !!(bpbChecked && bpbChecked[k])
  }

  function bpbOddsRowActive(rLabel) {
    var r = bpbRound
    if (rLabel === "R1–2" || rLabel === "R1-2") return r >= 1 && r <= 2
    if (rLabel === "R3–4" || rLabel === "R3-4") return r >= 3 && r <= 4
    if (rLabel === "R5–6" || rLabel === "R5-6") return r >= 5 && r <= 6
    if (rLabel === "R7–9" || rLabel === "R7-9") return r >= 7 && r <= 9
    if (rLabel === "R10–13" || rLabel === "R10-13") return r >= 10 && r <= 13
    if (rLabel === "R14+") return r >= 14
    return false
  }

  readonly property string bpbRoundMilestoneText: {
    if (bpbRound <= 3) return "Early · Econ & bases"
    if (bpbRound <= 7) return "Mid · Epic 10–30% · Subclasse no R8"
    if (bpbRound === 8) return "ROUND 8 · ESCOLHA DE SUBCLASSE!"
    if (bpbRound === 9) return "Pós-Subclasse · Legendary 17%"
    if (bpbRound <= 13) return "Late · Godly 10%"
    return "Sobrevivência · Godly 20%"
  }

  readonly property var bpbPinnedRecipes: {
    var out = []
    if (!bpbPinnedIds || bpbPinnedIds.length === 0 || !bpbRecipesAll) return out
    for (var i = 0; i < bpbPinnedIds.length; i++) {
      var rid = String(bpbPinnedIds[i])
      for (var j = 0; j < bpbRecipesAll.length; j++) {
        if (String(bpbRecipesAll[j].id || "") === rid) {
          out.push(bpbRecipesAll[j])
          break
        }
      }
    }
    return out
  }

  readonly property var bpbCurrentSubclasses: {
    if (bpbSelectedClass === "Geral" || !bpbSubclassesByClass) return []
    var arr = bpbSubclassesByClass[bpbSelectedClass]
    return Array.isArray(arr) ? arr : []
  }

  function bpbStepRound(dir) {
    bpbManualAt = Date.now()
    if (dir === "prev") {
      bpbRound = Math.max(1, bpbRound - 1)
      bpbResetConfirm = false
    } else if (dir === "next") {
      bpbRound = Math.min(18, bpbRound + 1)
      bpbResetConfirm = false
    } else if (dir === "reset") {
      bpbRound = 1
      bpbPinnedIds = []
      bpbChecked = ({})
      bpbResetConfirm = false
    }
    bpbStateSig = JSON.stringify({ round: bpbRound, pinned: bpbPinnedIds, checked: bpbChecked })
    runDeckAction(["bpb-round", dir])
  }

  function bpbTogglePin(rid) {
    var id = String(rid || "")
    if (!id) return
    bpbManualAt = Date.now()
    var next = bpbPinnedIds.slice(0)
    var idx = next.indexOf(id)
    var nextChecked = Object.assign({}, bpbChecked || {})
    if (idx >= 0) {
      next.splice(idx, 1)
      delete nextChecked[id + ":a"]
      delete nextChecked[id + ":b"]
    } else {
      if (next.length >= 3) {
        var dropped = next.shift()
        delete nextChecked[dropped + ":a"]
        delete nextChecked[dropped + ":b"]
      }
      next.push(id)
    }
    bpbPinnedIds = next
    bpbChecked = nextChecked
    bpbStateSig = JSON.stringify({ round: bpbRound, pinned: bpbPinnedIds, checked: bpbChecked })
    runDeckAction(["bpb-pin-toggle", id])
  }

  function bpbToggleIng(rid, slot) {
    var id = String(rid || "")
    if (!id) return
    bpbManualAt = Date.now()
    var key = id + ":" + String(slot || "a")
    var nextChecked = Object.assign({}, bpbChecked || {})
    nextChecked[key] = !nextChecked[key]
    bpbChecked = nextChecked
    bpbStateSig = JSON.stringify({ round: bpbRound, pinned: bpbPinnedIds, checked: bpbChecked })
    runDeckAction(["bpb-ing-toggle", key])
  }

  readonly property var bpbFilteredRecipes: {
    var out = []
    for (var i = 0; i < bpbRecipesAll.length; i++) {
      var r = bpbRecipesAll[i]
      if (bpbSelectedClass !== "Geral" && r.cls !== bpbSelectedClass && r.cls !== "Geral") continue
      if (bpbSelectedClass === "Geral" && r.cls !== "Geral") continue
      if (bpbSelectedCat !== "Todas" && r.cat !== bpbSelectedCat) continue
      out.push(r)
    }
    return out
  }

  FileView {
    id: bpbDataView
    path: win.pluginDir + "backpack-battles-data.json"
    printErrors: false
    onLoaded: {
      try {
        var d = JSON.parse(String(text() || "{}"))
        if (Array.isArray(d.classes)) win.bpbClasses = d.classes
        if (Array.isArray(d.categories)) win.bpbCategories = d.categories
        if (Array.isArray(d.recipes)) win.bpbRecipesAll = d.recipes
        if (Array.isArray(d.shopOdds)) win.bpbShopOdds = d.shopOdds
        if (d.subclasses && typeof d.subclasses === "object") win.bpbSubclassesByClass = d.subclasses
      } catch (e) {}
    }
  }

  // ------------------------------------------------------- Modo PoE 2 Companion + Price Check Nativo
  property bool poe2Running: false
  property bool priceCheckOpen: false
  property bool ee2Running: false
  property string poe2ZoneName: "Aguardando área"
  property string poe2ActName: "Act 1"
  property string poe2ZoneNote: ""
  property int poe2ZoneEnteredAt: 0
  property string poe2ZoneTimerText: ""
  property var poe2Whispers: []
  property var poe2Acts: []
  property int selectedActIdx: -1

  property var poe2DivineRates: ({ league: "Standard", exalted: 0, chaos: 0, ready: false })
  property var poe2SessionStats: ({ deaths: 0, zones: 0, avgZoneSec: 0 })
  property var poe2Bonuses: []
  property string poe2BonusesSig: ""
  property double poe2BonusManualAt: 0
  property string poe2BonusActFilter: ""   // "" = acompanha ato atual
  property bool poe2BonusResetConfirm: false
  property string poe2CopiedKey: ""

  readonly property var poe2BonusActsMeta: [
    { id: "Act 1", shortLabel: "A1" },
    { id: "Act 2", shortLabel: "A2" },
    { id: "Act 3", shortLabel: "A3" },
    { id: "Act 4", shortLabel: "A4" },
    { id: "Interludes", shortLabel: "Int" }
  ]

  readonly property string poe2DisplayedBonusAct: {
    if (poe2BonusActFilter !== "") return poe2BonusActFilter
    var a = String(poe2ActName || "Act 1")
    for (var i = 0; i < poe2BonusActsMeta.length; i++) {
      if (poe2BonusActsMeta[i].id === a) return a
    }
    return "Act 1"
  }

  readonly property var poe2FilteredBonuses: {
    var out = []
    var act = poe2DisplayedBonusAct
    for (var i = 0; i < poe2Bonuses.length; i++) {
      if (poe2Bonuses[i] && poe2Bonuses[i].act === act) out.push(poe2Bonuses[i])
    }
    return out
  }

  readonly property int poe2ActBonusDone: {
    var c = 0
    for (var i = 0; i < poe2FilteredBonuses.length; i++) if (poe2FilteredBonuses[i].done) c++
    return c
  }

  readonly property int poe2TotalBonusDone: {
    var c = 0
    for (var i = 0; i < poe2Bonuses.length; i++) if (poe2Bonuses[i] && poe2Bonuses[i].done) c++
    return c
  }

  function formatAvgZone(sec) {
    var s = Math.max(0, Math.round(Number(sec) || 0))
    if (s <= 0) return "—"
    var m = Math.floor(s / 60)
    var r = s % 60
    return m > 0 ? (m + "m " + (r < 10 ? "0" : "") + r + "s") : (r + "s")
  }

  function formatDivineRateChip() {
    if (!poe2DivineRates || !poe2DivineRates.ready) return ""
    var ex = Number(poe2DivineRates.exalted) || 0
    var ch = Number(poe2DivineRates.chaos) || 0
    if (ex > 0) {
      var exStr = ex >= 10 ? String(Math.round(ex)) : ex.toFixed(1)
      return "1 Div ≈ " + exStr + " Ex" + (ch > 0 ? (" · " + ch.toFixed(1) + "c") : "")
    }
    if (ch > 0) return "1 Div ≈ " + ch.toFixed(1) + "c"
    return ""
  }

  function poe2ToggleBonus(bid) {
    var id = String(bid || "")
    if (!id) return
    poe2BonusManualAt = Date.now()
    poe2BonusResetConfirm = false
    var next = []
    for (var i = 0; i < poe2Bonuses.length; i++) {
      var b = poe2Bonuses[i]
      if (b && b.id === id) {
        next.push({ id: b.id, act: b.act, zone: b.zone, boss: b.boss, reward: b.reward, done: !b.done })
      } else {
        next.push(b)
      }
    }
    poe2Bonuses = next
    poe2BonusesSig = JSON.stringify(next)
    runPoe2Action(["poe2-bonus-toggle", id])
  }

  function poe2ResetBonuses() {
    poe2BonusManualAt = Date.now()
    poe2BonusResetConfirm = false
    var next = []
    for (var i = 0; i < poe2Bonuses.length; i++) {
      var b = poe2Bonuses[i]
      if (b) next.push({ id: b.id, act: b.act, zone: b.zone, boss: b.boss, reward: b.reward, done: false })
    }
    poe2Bonuses = next
    poe2BonusesSig = JSON.stringify(next)
    runPoe2Action(["poe2-bonus-reset"])
  }

  function poe2CopyText(key, textToCopy) {
    var t = String(textToCopy || "").trim()
    if (!t) return
    poe2CopiedKey = String(key || "")
    poe2CopyFeedbackTimer.restart()
    Quickshell.execDetached([win.pluginDir + "deck-action.sh", "poe2-copy", t])
  }

  Timer {
    id: poe2CopyFeedbackTimer
    interval: 1500
    repeat: false
    onTriggered: win.poe2CopiedKey = ""
  }

  readonly property var displayedActObj: {
    if (!poe2Acts || poe2Acts.length === 0) return { actName: poe2ActName, notes: "" }
    if (selectedActIdx >= 0 && selectedActIdx < poe2Acts.length) return poe2Acts[selectedActIdx]
    for (var i = 0; i < poe2Acts.length; i++) {
      if (poe2Acts[i].actName === poe2ActName) return poe2Acts[i]
    }
    return poe2Acts[0]
  }

  function updateZoneTimer() {
    if (!poe2Running || poe2ZoneEnteredAt <= 0) {
      poe2ZoneTimerText = ""
      return
    }
    var diff = Math.max(0, Math.floor(Date.now() / 1000) - poe2ZoneEnteredAt)
    var m = Math.floor(diff / 60)
    var s = diff % 60
    poe2ZoneTimerText = (m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s
  }

  Process {
    id: poe2Proc
    command: ["python3", win.pluginDir + "poe2-status.py"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          var d = JSON.parse(String(text || "").trim())
          if (!d) return
          win.poe2Running = !!d.poe2Running
          win.priceCheckOpen = !!d.priceCheckOpen
          win.ee2Running = !!d.ee2Running
          win.poe2ZoneName = String(d.zoneName || "Aguardando área")
          win.poe2ActName = String(d.actName || "Act 1")
          win.poe2ZoneNote = String(d.zoneNote || "")
          win.poe2ZoneEnteredAt = Number(d.zoneEnteredAt) || 0
          win.poe2Whispers = Array.isArray(d.whispers) ? d.whispers : []
          if (Array.isArray(d.acts) && d.acts.length > 0) win.poe2Acts = d.acts
          if (d.divineRates && typeof d.divineRates === "object") {
            win.poe2DivineRates = d.divineRates
          }
          if (d.sessionStats && typeof d.sessionStats === "object") {
            win.poe2SessionStats = {
              deaths: Math.max(0, Math.round(Number(d.sessionStats.deaths) || 0)),
              zones: Math.max(0, Math.round(Number(d.sessionStats.zones) || 0)),
              avgZoneSec: Math.max(0, Math.round(Number(d.sessionStats.avgZoneSec) || 0))
            }
          }
          if (Array.isArray(d.bonuses) && (Date.now() - win.poe2BonusManualAt) > 2500) {
            var bSig = JSON.stringify(d.bonuses)
            if (bSig !== win.poe2BonusesSig) {
              win.poe2BonusesSig = bSig
              win.poe2Bonuses = d.bonuses
            }
          }
          win.updateZoneTimer()
        } catch (e) {}
      }
    }
  }

  Timer {
    interval: win.poe2Active ? 3000 : 9000
    running: !win.hasRegularWindowsOnTablet
    repeat: true
    onTriggered: if (!poe2Proc.running) poe2Proc.running = true
  }

  Timer {
    interval: 1000
    running: (win.poe2Running || win.detectedGameId !== "none") && !win.hasRegularWindowsOnTablet
    repeat: true
    onTriggered: {
      win.updateZoneTimer()
      win.updateSessionTimer()
    }
  }

  property string pcStatus: "waiting"
  property bool pcConnected: false
  property string pcLeague: "Standard"
  property var pcLeagues: []
  property string pcError: ""
  property var pcResult: null
  property var pcHistory: []
  property string pcSelectedHistoryKey: ""

  function recordPcHistory(res) {
    if (!res || typeof res !== "object") return
    var name = win.clipText(res.displayName, 26)
    if (!name) return
    var price = win.clipText(res.medianPrice || res.minPrice || "—", 16)
    var key = name + "|" + String(res.ilvl || 0) + "|" + price
    var next = [{
      key: key,
      name: name,
      price: price,
      rarityColor: String(res.rarityColor || ""),
      result: res
    }]
    for (var i = 0; i < pcHistory.length && next.length < 5; i++) {
      if (pcHistory[i] && pcHistory[i].key !== key) next.push(pcHistory[i])
    }
    pcHistory = next
    pcSelectedHistoryKey = key
  }

  function sendPcCmd(cmd) {
    Quickshell.execDetached([
      "sh", "-c",
      "mkdir -p \"$1\" && printf '%s' \"$2\" > \"$1/native-pc-cmd.txt\"",
      "_", win.stateHome + "/poe2-tools", cmd
    ])
  }

  Process {
    id: poe2PriceDaemon
    running: win.poe2Active && !win.priceCheckOpen
    command: ["python3", win.pluginDir + "poe2-pricecheck-daemon.py"]
    stdout: SplitParser {
      onRead: data => {
        var line = String(data || "").trim()
        if (!line) return
        try {
          var d = JSON.parse(line)
          if (!d) return
          win.pcStatus = String(d.status || "waiting")
          win.pcConnected = !!d.connected
          if (d.league) win.pcLeague = String(d.league)
          if (Array.isArray(d.leagues)) win.pcLeagues = d.leagues
          win.pcError = String(d.error || "")
          if (d.result !== undefined) {
            win.pcResult = d.result
            if (d.result !== null) win.recordPcHistory(d.result)
          }
        } catch (e) {}
      }
    }
  }

  // ------------------------------------------------------- Cotas dos Agentes IA (Anéis no rodapé + cartão de detalhes)
  property int geminiPct: 0
  property bool geminiReady: false
  property var geminiUsage: emptyUsage("Gemini")
  property int zaiPct: 0
  property bool zaiReady: false
  property var zaiUsage: emptyUsage("Z.ai")
  property string selectedQuotaId: ""   // "" | "agy" | "zai"
  property real quotaNowMs: 0           // epoch ms (real: int de 32 bits estouraria)

  function emptyUsage(fallbackName) {
    return { ready: false, pct: 0, name: fallbackName, tierLabel: "", todayPrompts: 0, totalPrompts: 0, limits: [] }
  }

  // "2026-12-09T00:13:09+00:00" | "...T00:21:01.549000+00:00" | "...Z" | "...-03:00" -> epoch ms (0 se inválido)
  function parseIsoMs(s) {
    var str = String(s || "").trim()
    if (!str) return 0
    var m = str.match(/^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?\s*(Z|[+-]\d{2}:?\d{2})?$/)
    if (!m) return 0
    var ms = Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3]), Number(m[4]), Number(m[5]), m[6] ? Number(m[6]) : 0)
    var tz = m[7]
    if (tz && tz !== "Z") {
      var clean = tz.slice(1).replace(":", "")
      var off = (tz.charAt(0) === "-" ? -1 : 1) * (Number(clean.slice(0, 2)) * 60 + Number(clean.slice(2, 4)))
      ms -= off * 60000
    }
    return isFinite(ms) ? ms : 0
  }

  // "em 4h 30m" | "em 3d 2h" | "em 12m" | "agora" (vencido) | "" (sem previsão)
  function fmtResetIn(ms) {
    if (!isFinite(ms) || ms === 0) return ""
    if (ms < 0) return "agora"
    var totalMin = Math.floor(ms / 60000)
    var d = Math.floor(totalMin / 1440)
    var h = Math.floor((totalMin % 1440) / 60)
    var m = totalMin % 60
    if (d > 0) return "em " + d + "d " + h + "h"
    if (h > 0) return "em " + h + "h " + pad2(m) + "m"
    return "em " + Math.max(1, m) + "m"
  }

  function quotaUsageFor(id) {
    if (id === "agy") return geminiUsage
    if (id === "zai") return zaiUsage
    return null
  }

  function toggleQuota(id) {
    if (selectedQuotaId === id) {
      selectedQuotaId = ""
      return
    }
    var u = quotaUsageFor(id)
    if (!u || !u.ready) return
    selectedQuotaId = id
    quotaNowMs = Date.now()
    quotaAutoCloseTimer.restart()
  }

  // Detalhes completos de um arquivo de uso: limits deduplicados (por title/label),
  // janelas vencidas zeradas e resetsAt pré-parseado para countdown ao vivo no cartão.
  function parseUsage(raw, fallbackName) {
    var out = emptyUsage(fallbackName)
    try {
      var d = JSON.parse(String(raw || ""))
      if (!d || typeof d !== "object" || !d.ready) return out
      out.ready = true
      out.name = clipText(d.name, 24) || fallbackName
      out.tierLabel = clipText(d.tierLabel, 24)
      out.todayPrompts = Math.max(0, Number(d.todayPrompts) || 0)
      out.totalPrompts = Math.max(0, Number(d.totalPrompts) || 0)
      var src = Array.isArray(d.limits) ? d.limits : []
      var seen = {}
      var nowMs = Date.now()
      for (var i = 0; i < src.length && out.limits.length < 6; i++) {
        var e = src[i]
        if (!e || typeof e !== "object") continue
        var p = Number(e.percent)
        if (!isFinite(p)) continue
        var pct = Math.max(0, Math.min(100, Math.round(p * 100)))
        var title = clipText(e.title, 28)
        var label = clipText(e.label, 28)
        var key = title !== "" ? "t:" + title : (label !== "" ? "l:" + label : "i:" + i)
        if (seen[key]) continue
        seen[key] = true
        var ms = parseIsoMs(e.resetsAt)
        if (ms > 0 && ms <= nowMs) {
          pct = 0
          ms = 0
        }
        out.limits.push({
          title: title !== "" ? title : (label !== "" ? label : "Limite"),
          percent: pct,
          resetsMs: ms
        })
      }
      out.pct = out.limits.length > 0 ? out.limits[0].percent : 0
    } catch (e) {
      return emptyUsage(fallbackName)
    }
    return out
  }

  FileView {
    id: agyUsageView
    path: win.stateHome + "/omarchy/agents/usage/agy.json"
    watchChanges: true
    printErrors: false
    onLoaded: {
      var r = win.parseUsage(text(), "Gemini")
      win.geminiUsage = r
      win.geminiReady = r.ready
      win.geminiPct = r.pct
    }
    onFileChanged: reload()
  }

  FileView {
    id: zaiUsageView
    path: win.stateHome + "/omarchy/agents/usage/zai.json"
    watchChanges: true
    printErrors: false
    onLoaded: {
      var r = win.parseUsage(text(), "Z.ai")
      win.zaiUsage = r
      win.zaiReady = r.ready
      win.zaiPct = r.pct
    }
    onFileChanged: reload()
  }

  onSelectedQuotaIdChanged: if (selectedQuotaId === "") quotaAutoCloseTimer.stop()

  // Fecha o cartão de cota após 10s sem interação
  Timer {
    id: quotaAutoCloseTimer
    interval: 10000
    repeat: false
    onTriggered: if (win.selectedQuotaId !== "") win.selectedQuotaId = ""
  }

  // Atualiza os countdowns ("em 4h 30m") só enquanto o cartão está aberto
  Timer {
    id: quotaTickTimer
    interval: 30000
    repeat: true
    running: win.selectedQuotaId !== ""
    onTriggered: win.quotaNowMs = Date.now()
  }

  // ------------------------------------------------------- Mídia MPRIS (Rodapé direito)
  readonly property var mprisPlayers: Mpris.players ? Mpris.players.values : []
  readonly property var activePlayer: {
    var list = mprisPlayers
    if (!list || list.length === 0) return null
    for (var i = 0; i < list.length; i++) {
      if (list[i] && list[i].isPlaying && (list[i].trackTitle || list[i].trackArtist)) return list[i]
    }
    for (var j = 0; j < list.length; j++) {
      if (list[j] && (list[j].trackTitle || list[j].trackArtist)) return list[j]
    }
    return null
  }
  readonly property bool hasMedia: activePlayer !== null
  readonly property bool isPlaying: activePlayer ? !!activePlayer.isPlaying : false
  readonly property string mediaTitle: activePlayer && activePlayer.trackTitle ? String(activePlayer.trackTitle) : ""
  readonly property string mediaArtist: activePlayer && activePlayer.trackArtist ? String(activePlayer.trackArtist) : ""
  readonly property string mediaArtUrl: activePlayer && activePlayer.trackArtUrl ? String(activePlayer.trackArtUrl) : ""
  readonly property string mediaAlbum: activePlayer && activePlayer.trackAlbum ? clipText(activePlayer.trackAlbum, 80) : ""
  readonly property string mediaIdentity: activePlayer && activePlayer.identity ? clipText(activePlayer.identity, 24) : ""
  readonly property bool canExpandNowPlaying: activeMode === "idle" && hasMedia
  // length é notificado pelo player; position NÃO é auto-atualizado -> sondado por mediaPollTimer.
  readonly property real mediaLength: (activePlayer && activePlayer.length > 0) ? Number(activePlayer.length) : 0
  property real mediaPos: 0

  function pollMediaPosition() {
    var p = activePlayer ? Number(activePlayer.position) : 0
    mediaPos = (isFinite(p) && p > 0) ? p : 0
  }

  // m:ss (ou h:mm:ss acima de 1h)
  function fmtMediaTime(sec) {
    var s = (isFinite(sec) && sec > 0) ? Math.floor(sec) : 0
    var m = Math.floor(s / 60)
    var r = s % 60
    if (m >= 60) return Math.floor(m / 60) + ":" + pad2(m % 60) + ":" + pad2(r)
    return m + ":" + pad2(r)
  }

  onHasMediaChanged: if (!hasMedia) nowPlayingExpanded = false
  onNowPlayingExpandedChanged: pollMediaPosition()
  onIsPlayingChanged: pollMediaPosition()

  Connections {
    target: win.activePlayer
    function onTrackChanged() { win.pollMediaPosition() }
    function onLengthChanged() { win.pollMediaPosition() }
  }

  // Barra de progresso ao vivo: 1 sondagem/s, SOMENTE enquanto expandido e tocando.
  Timer {
    id: mediaPollTimer
    interval: 1000
    repeat: true
    running: win.nowPlayingExpanded && win.isPlaying
    triggeredOnStart: true
    onTriggered: win.pollMediaPosition()
  }

  // ------------------------------------------------------- Componentes Locais (Braun Minimal)
  component PillButton: Rectangle {
    id: pbtn
    property string label: ""
    property bool active: false
    property bool accentStyle: false
    signal activated()

    implicitHeight: 32
    implicitWidth: pbtnText.implicitWidth + 24
    radius: 8
    color: {
      if (pbtnMa.pressed) return Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.35)
      if (accentStyle) return Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.20)
      if (active) return Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.13)
      return Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.045)
    }
    border.width: 1
    border.color: (accentStyle || active)
      ? Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.50)
      : win.hairlineColor

    Behavior on color { ColorAnimation { duration: Style.duration(120) } }

    Text {
      id: pbtnText
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: pbtn.label
      color: (pbtn.active || pbtn.accentStyle) ? win.fgColor : win.mutedColor
      font.family: win.sansFont
      font.pixelSize: 13
      font.weight: (pbtn.active || pbtn.accentStyle) ? Font.DemiBold : Font.Medium
    }

    MouseArea {
      id: pbtnMa
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: pbtn.activated()
    }
  }

  // Chip mono compacto e discreto (Pulso Dev/Agentes); `badge` opcional em destaque (ex.: "*3" de arquivos sujos)
  component DevChip: Rectangle {
    id: dchip
    property string label: ""
    property string badge: ""
    height: 26
    width: dchipRow.implicitWidth + 16
    radius: 6
    color: Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.035)
    border.width: 1
    border.color: win.hairlineColor

    Row {
      id: dchipRow
      anchors.centerIn: parent
      spacing: 5

      Text {
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: dchip.label
        color: win.mutedColor
        font.family: win.monoFont
        font.pixelSize: 12
        font.weight: Font.Medium
      }
      Text {
        visible: dchip.badge.length > 0
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: dchip.badge
        color: win.accentColor
        font.family: win.monoFont
        font.pixelSize: 12
        font.weight: Font.DemiBold
      }
    }
  }

  component VuMeterRow: Item {
    id: vu
    property string labelText: ""
    property string subText: ""
    property int percent: 0
    property string valueText: ""
    property bool warnHigh: false
    height: 44

    Item {
      id: vuHead
      anchors.top: parent.top
      anchors.left: parent.left
      anchors.right: parent.right
      height: 22

      Row {
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        spacing: 10
        Text {
          textFormat: Text.PlainText
          text: vu.labelText
          color: win.fgColor
          font.family: win.sansFont
          font.pixelSize: 16
          font.weight: Font.Medium
        }
        Text {
          textFormat: Text.PlainText
          text: vu.subText
          color: win.mutedColor
          font.family: win.monoFont
          font.pixelSize: 13
          anchors.verticalCenter: parent.verticalCenter
        }
      }

      Text {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: vu.valueText
        color: vu.warnHigh ? win.warnColor : win.fgColor
        font.family: win.monoFont
        font.pixelSize: 14
        font.weight: Font.Medium
      }
    }

    Rectangle {
      anchors.bottom: parent.bottom
      anchors.left: parent.left
      anchors.right: parent.right
      height: 6
      radius: 3
      color: win.trackColor

      Rectangle {
        width: parent.width * (Math.max(0, Math.min(100, vu.percent)) / 100.0)
        height: parent.height
        radius: 3
        color: (vu.warnHigh || vu.percent >= 88) ? win.warnColor : win.accentColor
        Behavior on width { NumberAnimation { duration: Style.duration(240); easing.type: Easing.OutCubic } }
      }
    }
  }

  // Anel circular minimalista para Cotas de IA no rodapé direito (tátil: abre o cartão de detalhes)
  component CircularQuotaGauge: Item {
    id: cq
    property string tag: "G"
    property int percent: 0
    property bool ready: false
    property color activeColor: win.accentColor
    property bool highlighted: false
    signal activated()
    width: 54
    height: 54

    readonly property color strokeColor: (ready && percent >= 80) ? win.warnColor : activeColor

    onPercentChanged: ringCanvas.requestPaint()
    onReadyChanged: ringCanvas.requestPaint()
    onStrokeColorChanged: ringCanvas.requestPaint()

    // Realce sutil (selecionado / toque) atrás do anel
    Rectangle {
      anchors.fill: parent
      radius: width / 2
      color: Qt.rgba(cq.activeColor.r, cq.activeColor.g, cq.activeColor.b,
                     cq.highlighted ? 0.12 : (cqMa.pressed ? 0.20 : (cqMa.containsMouse ? 0.07 : 0)))
      border.width: 1
      border.color: Qt.rgba(cq.activeColor.r, cq.activeColor.g, cq.activeColor.b, cq.highlighted ? 0.55 : 0)

      Behavior on color { ColorAnimation { duration: Style.duration(140) } }
      Behavior on border.color { ColorAnimation { duration: Style.duration(140) } }
    }

    Canvas {
      id: ringCanvas
      anchors.fill: parent
      onPaint: {
        var ctx = getContext("2d")
        ctx.clearRect(0, 0, width, height)
        var cx = width / 2
        var cy = height / 2
        var r = (Math.min(width, height) / 2) - 4
        var lw = 3.5

        ctx.beginPath()
        ctx.arc(cx, cy, r, 0, Math.PI * 2, false)
        ctx.strokeStyle = Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.12)
        ctx.lineWidth = lw
        ctx.stroke()

        if (cq.ready && cq.percent > 0) {
          var frac = Math.max(0.02, Math.min(1.0, cq.percent / 100.0))
          var start = -Math.PI / 2
          var end = start + (Math.PI * 2 * frac)
          ctx.beginPath()
          ctx.arc(cx, cy, r, start, end, false)
          ctx.strokeStyle = cq.strokeColor
          ctx.lineWidth = lw
          ctx.lineCap = "round"
          ctx.stroke()
        }
      }
    }

    Column {
      anchors.centerIn: parent
      spacing: 0
      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: cq.tag
        color: win.mutedColor
        font.family: win.sansFont
        font.pixelSize: 10
        font.weight: Font.DemiBold
      }
      Text {
        anchors.horizontalCenter: parent.horizontalCenter
        textFormat: Text.PlainText
        text: cq.ready ? (cq.percent + "%") : "--"
        color: cq.ready ? win.fgColor : win.mutedColor
        font.family: win.monoFont
        font.pixelSize: 12
        font.weight: Font.DemiBold
      }
    }

    // Alvo de toque ampliado (66x66) sem alterar o visual de 54x54
    MouseArea {
      id: cqMa
      anchors.fill: parent
      anchors.margins: -6
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: cq.activated()
    }
  }

  // Fader horizontal tátil (Mixer PipeWire)
  component MixerFaderRow: Item {
    id: mf
    property int streamId: 0
    property bool isMaster: false
    property string label: ""
    property int volume: 80
    property bool muted: false

    property int dragVol: volume
    property bool dragging: false
    onVolumeChanged: if (!dragging) dragVol = volume

    height: 44

    Timer {
      id: volThrottle
      interval: 80
      repeat: false
      onTriggered: {
        if (mf.isMaster) {
          win.runDeckAction(["sink-vol", mf.dragVol])
        } else {
          win.runDeckAction(["stream-vol", mf.streamId, mf.dragVol])
        }
      }
    }

    // Nome do app (toque para mutar)
    Item {
      id: mfNameBox
      anchors.left: parent.left
      anchors.top: parent.top
      anchors.bottom: parent.bottom
      width: 112

      Row {
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        spacing: 7
        Rectangle {
          width: 7; height: 7; radius: 4
          anchors.verticalCenter: parent.verticalCenter
          color: mf.muted ? win.warnColor : Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.25)
        }
        Text {
          width: 96
          elide: Text.ElideRight
          textFormat: Text.PlainText
          text: mf.label
          color: mf.muted ? win.mutedColor : win.fgColor
          font.family: win.sansFont
          font.pixelSize: 15
          font.weight: Font.Medium
          font.strikeout: mf.muted
        }
      }

      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        onClicked: {
          if (mf.isMaster) {
            win.runDeckAction(["sink-mute"])
          } else {
            win.runDeckAction(["stream-mute", mf.streamId])
          }
        }
      }
    }

    // Trilha arrastável por toque
    Item {
      id: mfTrackArea
      anchors.left: mfNameBox.right
      anchors.leftMargin: 8
      anchors.right: mfPctText.left
      anchors.rightMargin: 12
      anchors.top: parent.top
      anchors.bottom: parent.bottom

      Rectangle {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        height: 6
        radius: 3
        color: win.trackColor

        Rectangle {
          width: parent.width * (Math.max(0, Math.min(100, mf.dragVol)) / 100.0)
          height: parent.height
          radius: 3
          color: mf.muted ? win.mutedColor : win.accentColor
        }
      }

      Rectangle {
        width: 16; height: 16; radius: 8
        anchors.verticalCenter: parent.verticalCenter
        x: Math.max(0, Math.min(parent.width - width, (parent.width - width) * (Math.max(0, Math.min(100, mf.dragVol)) / 100.0)))
        color: mf.muted ? win.mutedColor : win.fgColor
        border.width: 2
        border.color: win.bgColor
      }

      MouseArea {
        anchors.fill: parent
        cursorShape: Qt.PointingHandCursor
        function updateFromX(mx) {
          var p = Math.round(Math.max(0, Math.min(1, mx / Math.max(1, width))) * 100)
          mf.dragVol = p
          if (!volThrottle.running) volThrottle.start()
        }
        onPressed: mouse => {
          mf.dragging = true
          updateFromX(mouse.x)
        }
        onPositionChanged: mouse => {
          if (mf.dragging) updateFromX(mouse.x)
        }
        onReleased: {
          mf.dragging = false
          if (mf.isMaster) win.runDeckAction(["sink-vol", mf.dragVol])
          else win.runDeckAction(["stream-vol", mf.streamId, mf.dragVol])
        }
      }
    }

    Text {
      id: mfPctText
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      width: 44
      horizontalAlignment: Text.AlignRight
      textFormat: Text.PlainText
      text: mf.muted ? "mudo" : (mf.dragVol + "%")
      color: mf.muted ? win.warnColor : win.mutedColor
      font.family: win.monoFont
      font.pixelSize: 13
    }
  }

  // Tecla física fosca (Deck Tátil 2x3 — monocromática com LED de estado)
  component DeckKey: Rectangle {
    id: dk
    property string title: ""
    property string subtitle: ""
    property bool active: false
    property bool alert: false
    signal activated()

    radius: 10
    color: {
      if (dkMa.pressed) return Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.14)
      if (alert) return Qt.rgba(win.warnColor.r, win.warnColor.g, win.warnColor.b, 0.13)
      if (active) return Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.13)
      return Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.04)
    }
    border.width: 1
    border.color: {
      if (alert) return Qt.rgba(win.warnColor.r, win.warnColor.g, win.warnColor.b, 0.55)
      if (active) return Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.50)
      return win.hairlineColor
    }

    Behavior on color { ColorAnimation { duration: Style.duration(130) } }

    // LED pontual no canto superior direito
    Rectangle {
      anchors.top: parent.top
      anchors.right: parent.right
      anchors.topMargin: 12
      anchors.rightMargin: 12
      width: 8; height: 8; radius: 4
      color: dk.alert ? win.warnColor
           : (dk.active ? win.accentColor : Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.16))
    }

    Column {
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      anchors.leftMargin: 14
      anchors.rightMargin: 14
      anchors.bottomMargin: 14
      spacing: 3

      Text {
        width: parent.width
        elide: Text.ElideRight
        textFormat: Text.PlainText
        text: dk.title
        color: win.fgColor
        font.family: win.sansFont
        font.pixelSize: 16
        font.weight: Font.Medium
      }
      Text {
        width: parent.width
        elide: Text.ElideRight
        textFormat: Text.PlainText
        text: dk.subtitle
        color: dk.alert ? win.warnColor : (dk.active ? win.accentColor : win.mutedColor)
        font.family: win.monoFont
        font.pixelSize: 12
      }
    }

    MouseArea {
      id: dkMa
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: dk.activated()
    }
  }

  // Botões compactos de mídia (rodapé direito) e também os controles grandes do Now Playing.
  // btnSize/glyphScale/bordered têm defaults que preservam exatamente o visual original dos mini botões.
  component MiniMediaBtn: Rectangle {
    id: mmb
    property string kind: "play" // "prev" | "play" | "pause" | "next"
    property bool primary: false
    property bool bordered: false
    property int btnSize: primary ? 38 : 32
    property real glyphScale: 1.0
    signal activated()

    width: btnSize
    height: btnSize
    radius: width / 2
    opacity: enabled ? 1 : 0.35
    color: {
      if (mmbMa.pressed) return Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.45)
      if (primary) return Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.12)
      return "transparent"
    }
    border.width: (primary || bordered) ? 1 : 0
    border.color: win.hairlineColor

    onKindChanged: mmbCanvas.requestPaint()
    onPrimaryChanged: mmbCanvas.requestPaint()
    onGlyphScaleChanged: mmbCanvas.requestPaint()

    Canvas {
      id: mmbCanvas
      anchors.fill: parent
      onWidthChanged: requestPaint()
      onHeightChanged: requestPaint()
      onPaint: {
        var ctx = getContext("2d")
        ctx.clearRect(0, 0, width, height)
        ctx.fillStyle = (mmb.primary || mmb.bordered) ? win.fgColor : win.mutedColor
        var cx = width / 2
        var cy = height / 2
        var g = mmb.glyphScale
        if (mmb.kind === "play") {
          ctx.beginPath()
          ctx.moveTo(cx - 4 * g, cy - 6 * g)
          ctx.lineTo(cx + 7 * g, cy)
          ctx.lineTo(cx - 4 * g, cy + 6 * g)
          ctx.closePath()
          ctx.fill()
        } else if (mmb.kind === "pause") {
          ctx.fillRect(cx - 5 * g, cy - 6 * g, 3.5 * g, 12 * g)
          ctx.fillRect(cx + 1.5 * g, cy - 6 * g, 3.5 * g, 12 * g)
        } else if (mmb.kind === "prev") {
          ctx.fillRect(cx - 6 * g, cy - 5 * g, 2 * g, 10 * g)
          ctx.beginPath()
          ctx.moveTo(cx + 5 * g, cy - 5 * g)
          ctx.lineTo(cx - 3 * g, cy)
          ctx.lineTo(cx + 5 * g, cy + 5 * g)
          ctx.closePath()
          ctx.fill()
        } else if (mmb.kind === "next") {
          ctx.fillRect(cx + 4 * g, cy - 5 * g, 2 * g, 10 * g)
          ctx.beginPath()
          ctx.moveTo(cx - 5 * g, cy - 5 * g)
          ctx.lineTo(cx + 3 * g, cy)
          ctx.lineTo(cx - 5 * g, cy + 5 * g)
          ctx.closePath()
          ctx.fill()
        }
      }
      Component.onCompleted: requestPaint()
    }

    MouseArea {
      id: mmbMa
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: mmb.activated()
    }
  }

  // ------------------------------------------------------- Layout Principal
  Rectangle {
    id: backdrop
    anchors.fill: parent
    color: win.bgColor

    Item {
      id: stage
      anchors.fill: parent
      anchors.leftMargin: win.driftX
      anchors.topMargin: win.driftY

      readonly property int splitX: Math.round(width * 0.54)
      readonly property int footerH: 80
      readonly property int footerMargin: 32

      // Divisória vertical principal
      Rectangle {
        x: stage.splitX
        y: 0
        width: 1
        height: parent.height
        color: win.hairlineColor
      }

      // ================== COLUNA ESQUERDA (HERO + RODAPÉ ESQUERDO) ==================
      Item {
        x: 0; y: 0
        width: stage.splitX
        height: parent.height

        // Barra superior esquerda (título do modo + timer + seletor rápido)
        Item {
          id: leftTopBar
          anchors.top: parent.top
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.topMargin: 28
          anchors.leftMargin: 44
          anchors.rightMargin: 40
          height: 40

          Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: 10

            Rectangle {
              width: 9; height: 9; radius: 5
              anchors.verticalCenter: parent.verticalCenter
              color: win.isGameMode ? win.accentColor : Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.35)
            }
            Text {
              textFormat: Text.PlainText
              text: {
                if (win.activeMode === "poe2") return "Path of Exile 2"
                if (win.activeMode === "backpack-battles") return "Backpack Battles"
                if (win.activeMode === "generic") return win.detectedGameTitle || "Em Jogo"
                if (win.nowPlayingExpanded) return "Now Playing"
                return "visao"
              }
              color: win.fgColor
              font.family: win.sansFont
              font.pixelSize: 17
              font.weight: Font.Medium
            }
            Text {
              visible: (win.poe2Active && win.poe2ZoneTimerText.length > 0) || (!win.poe2Active && win.gameSessionText.length > 0)
              textFormat: Text.PlainText
              text: win.poe2Active ? win.poe2ZoneTimerText : win.gameSessionText
              color: win.accentColor
              font.family: win.monoFont
              font.pixelSize: 15
              anchors.verticalCenter: parent.verticalCenter
            }
          }

          Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: 6

            // Histórico de notificações: realce quando há não lidas, discreto quando tudo lido
            PillButton {
              visible: win.notifItems.length > 0 || win.notifUnreadCount > 0
              label: win.notifUnreadCount > 0 ? (win.notifUnreadCount + " notif") : "Notif"
              accentStyle: win.notifUnreadCount > 0
              active: win.notifDrawerOpen
              implicitHeight: 30
              onActivated: win.notifDrawerOpen = !win.notifDrawerOpen
            }
            // Modo noturno: Auto -> Noite -> Dia (aceso enquanto o dim está ativo)
            PillButton {
              label: win.nightModePref === "auto" ? "Auto" : (win.nightModePref === "on" ? "Noite" : "Dia")
              active: win.nightDimActive
              implicitHeight: 30
              onActivated: win.cycleNightMode()
            }
            PillButton {
              visible: win.priceCheckOpen
              label: "Fechar EE2"
              accentStyle: true
              implicitHeight: 30
              onActivated: {
                Quickshell.execDetached([win.pluginDir + "poe2-pricecheck-hero.sh", "close"])
                poe2Proc.running = true
              }
            }
            PillButton {
              label: "Idle"
              active: win.activeMode === "idle"
              implicitHeight: 30
              onActivated: {
                if (win.priceCheckOpen) Quickshell.execDetached([win.pluginDir + "poe2-pricecheck-hero.sh", "close"])
                win.manualMode = "idle"
              }
            }
            PillButton {
              label: "PoE 2"
              active: win.activeMode === "poe2"
              implicitHeight: 30
              onActivated: {
                win.manualMode = "poe2"
                if (!poe2Proc.running) poe2Proc.running = true
              }
            }
            PillButton {
              label: "BPB"
              active: win.activeMode === "backpack-battles"
              implicitHeight: 30
              onActivated: win.manualMode = "backpack-battles"
            }
          }
        }

        // ---------- HERO 1: MODO IDLE (RELÓGIO GIGANTE + LEMBRETE + CENAS + PULSO DEV) ----------
        Column {
          visible: win.activeMode === "idle" && !win.nowPlayingExpanded
          anchors.verticalCenter: parent.verticalCenter
          anchors.verticalCenterOffset: -20
          anchors.left: parent.left
          anchors.leftMargin: 52
          anchors.right: parent.right
          anchors.rightMargin: 52
          spacing: 16

          Row {
            spacing: 4
            Text {
              textFormat: Text.PlainText
              text: win.hourText
              color: win.fgColor
              font.family: win.sansFont
              font.pixelSize: Math.min(244, Math.round(stage.width * 0.125))
              font.weight: Font.Light
              font.letterSpacing: -6
            }
            Text {
              textFormat: Text.PlainText
              text: ":"
              color: win.accentColor
              font.family: win.sansFont
              font.pixelSize: Math.min(244, Math.round(stage.width * 0.125))
              font.weight: Font.Normal
              y: -14
            }
            Text {
              textFormat: Text.PlainText
              text: win.minuteText
              color: win.fgColor
              font.family: win.sansFont
              font.pixelSize: Math.min(244, Math.round(stage.width * 0.125))
              font.weight: Font.Light
              font.letterSpacing: -6
            }
          }

          Text {
            textFormat: Text.PlainText
            text: win.dateText
            color: win.mutedColor
            font.family: win.sansFont
            font.pixelSize: 27
            font.weight: Font.Normal
          }

          // Lembrete em 1 linha (toque abre o painel de lembretes) — some completamente sem lembrete
          Rectangle {
            id: reminderBar
            visible: win.nextReminder !== null
            width: parent.width
            height: 42
            radius: 9
            color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.09)
            border.width: 1
            border.color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.32)

            Row {
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              anchors.leftMargin: 14
              anchors.rightMargin: 14
              spacing: 10

              Rectangle {
                width: 8; height: 8; radius: 4
                anchors.verticalCenter: parent.verticalCenter
                color: win.accentColor
              }
              Text {
                width: Math.max(0, parent.width - 8 - 10 - reminderTail.width - 10)
                anchors.verticalCenter: parent.verticalCenter
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: win.nextReminder ? win.clipText(win.nextReminder.text, 80) : ""
                color: win.fgColor
                font.family: win.sansFont
                font.pixelSize: 17
                font.weight: Font.Medium
              }
              Row {
                id: reminderTail
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                Text {
                  visible: win.reminderTailText.length > 0
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: win.reminderTailText
                  color: win.mutedColor
                  font.family: win.monoFont
                  font.pixelSize: 13
                }
                Rectangle {
                  visible: win.nextReminder && Number(win.nextReminder.count) > 1
                  width: reminderPlusText.implicitWidth + 10
                  height: 20
                  radius: 5
                  anchors.verticalCenter: parent.verticalCenter
                  color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.18)
                  Text {
                    id: reminderPlusText
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: "+" + Math.max(2, Math.round(Number(win.nextReminder ? win.nextReminder.count : 1) || 1))
                    color: win.fgColor
                    font.family: win.monoFont
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                  }
                }
              }
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: win.runDeckAction(["reminder-open"])
            }
          }

          // Cenas rápidas (Foco / Jogos / Chill) + perfil de energia
          Row {
            spacing: 8

            Text {
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: "Cenas"
              color: win.mutedColor
              font.family: win.monoFont
              font.pixelSize: 12
              font.letterSpacing: 0.6
            }
            PillButton {
              label: "Foco"
              active: win.activeScene === "foco"
              implicitHeight: 34
              onActivated: win.applyScene("foco", "foco")
            }
            PillButton {
              label: "Jogos"
              active: win.activeScene === "jogos"
              implicitHeight: 34
              onActivated: win.applyScene("jogos", "deck")
            }
            PillButton {
              label: "Chill"
              active: win.activeScene === "chill"
              implicitHeight: 34
              onActivated: win.applyScene("chill", "")
            }
            Item { width: 4; height: 1 }
            Rectangle {
              visible: win.powerProfile.length > 0
              anchors.verticalCenter: parent.verticalCenter
              width: powerBadgeRow.implicitWidth + 16
              height: 26
              radius: 6
              color: "transparent"
              border.width: 1
              border.color: win.hairlineColor

              Row {
                id: powerBadgeRow
                anchors.centerIn: parent
                spacing: 7

                Rectangle {
                  width: 6; height: 6; radius: 3
                  anchors.verticalCenter: parent.verticalCenter
                  color: win.powerProfile === "performance" ? win.accentColor
                         : (win.powerProfile === "power-saver" ? win.greenColor
                            : Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.45))
                }
                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: win.powerProfileLabel()
                  color: win.mutedColor
                  font.family: win.monoFont
                  font.pixelSize: 12
                }
              }
            }
          }

          // Pulso Dev / Agentes: faixa silenciosa (some quando não há nada rodando)
          Flow {
            visible: win.devPulseVisible
            width: parent.width
            spacing: 8

            Rectangle {
              visible: win.devPulseAlert.length > 0
              width: devAlertRow.implicitWidth + 18
              height: 26
              radius: 6
              color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.10)
              border.width: 1
              border.color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.42)
              clip: true

              Row {
                id: devAlertRow
                anchors.left: parent.left
                anchors.leftMargin: 9
                anchors.verticalCenter: parent.verticalCenter
                spacing: 7

                Rectangle {
                  width: 6; height: 6; radius: 3
                  anchors.verticalCenter: parent.verticalCenter
                  color: win.accentColor
                }
                Text {
                  width: Math.min(implicitWidth, 470)
                  anchors.verticalCenter: parent.verticalCenter
                  elide: Text.ElideRight
                  textFormat: Text.PlainText
                  text: win.devPulseAlert
                  color: win.fgColor
                  font.family: win.monoFont
                  font.pixelSize: 12
                  font.weight: Font.Medium
                }
              }
            }
            DevChip {
              visible: win.devPulseGitText.length > 0
              label: win.devPulseGitText
              badge: win.devPulseGitDirty > 0 ? ("*" + win.devPulseGitDirty) : ""
            }
            Repeater {
              model: win.devPulsePorts
              DevChip {
                required property string modelData
                label: win.clipText(modelData, 8)
              }
            }
            DevChip {
              visible: win.devPulseDocker > 0
              label: "Docker " + win.devPulseDocker
            }
            DevChip {
              visible: win.devPulseAgentsText.length > 0
              label: win.devPulseAgentsText
            }
          }
        }

        // ---------- HERO 1b: NOW PLAYING EXPANDIDO (1 toque na capa do mini-player) ----------
        Item {
          id: npHero
          visible: win.activeMode === "idle" && win.nowPlayingExpanded && win.hasMedia
          anchors.top: leftTopBar.bottom
          anchors.topMargin: 16
          anchors.bottom: leftFooter.top
          anchors.bottomMargin: 16
          anchors.left: parent.left
          anchors.leftMargin: 44
          anchors.right: parent.right
          anchors.rightMargin: 40

          Connections {
            target: win
            function onFgColorChanged() { npVinyl.requestPaint() }
            function onAccentColorChanged() { npVinyl.requestPaint() }
            function onBgColorChanged() { npVinyl.requestPaint() }
          }

          Column {
            id: npBody
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: -20
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 8
            spacing: 22

            // Capa grande (210x210, fallback de vinil) + metadados da faixa
            Row {
              spacing: 34

              Rectangle {
                id: npCover
                width: 210; height: 210; radius: 18
                color: Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.05)
                border.width: 1
                border.color: win.hairlineColor
                clip: true

                Image {
                  id: npCoverImg
                  anchors.fill: parent
                  source: win.mediaArtUrl
                  fillMode: Image.PreserveAspectCrop
                  asynchronous: true
                  visible: win.mediaArtUrl.length > 0 && status === Image.Ready
                }

                // Vinil desenhado (sem capa disponível)
                Canvas {
                  id: npVinyl
                  anchors.fill: parent
                  visible: !npCoverImg.visible
                  onPaint: {
                    var ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)
                    var cx = width / 2
                    var cy = height / 2
                    var R = Math.min(width, height) * 0.46
                    ctx.beginPath()
                    ctx.arc(cx, cy, R, 0, Math.PI * 2, false)
                    ctx.fillStyle = Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.035)
                    ctx.fill()
                    ctx.lineWidth = 1
                    ctx.strokeStyle = Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.07)
                    for (var r = R * 0.42; r < R - 3; r += 6) {
                      ctx.beginPath()
                      ctx.arc(cx, cy, r, 0, Math.PI * 2, false)
                      ctx.stroke()
                    }
                    ctx.beginPath()
                    ctx.arc(cx, cy, R * 0.33, 0, Math.PI * 2, false)
                    ctx.fillStyle = Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.20)
                    ctx.fill()
                    ctx.lineWidth = 1.5
                    ctx.strokeStyle = Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.6)
                    ctx.stroke()
                    ctx.beginPath()
                    ctx.arc(cx, cy, 4, 0, Math.PI * 2, false)
                    ctx.fillStyle = Qt.rgba(win.bgColor.r, win.bgColor.g, win.bgColor.b, 1)
                    ctx.fill()
                  }
                  Component.onCompleted: requestPaint()
                }
              }

              Column {
                id: npInfo
                anchors.verticalCenter: parent.verticalCenter
                width: npBody.width - 210 - 34
                spacing: 8

                Text {
                  width: parent.width
                  elide: Text.ElideRight
                  textFormat: Text.PlainText
                  text: (win.isPlaying ? "Tocando agora" : "Pausado") + (win.mediaIdentity.length > 0 ? " · " + win.mediaIdentity : "")
                  color: win.mutedColor
                  font.family: win.monoFont
                  font.pixelSize: 13
                  font.letterSpacing: 1.2
                }
                Text {
                  width: parent.width
                  wrapMode: Text.WordWrap
                  maximumLineCount: 2
                  elide: Text.ElideRight
                  lineHeight: 1.1
                  textFormat: Text.PlainText
                  text: win.mediaTitle
                  color: win.fgColor
                  font.family: win.sansFont
                  font.pixelSize: 42
                  font.weight: Font.DemiBold
                }
                Text {
                  width: parent.width
                  elide: Text.ElideRight
                  visible: win.mediaArtist.length > 0
                  textFormat: Text.PlainText
                  text: win.mediaArtist
                  color: win.fgColor
                  font.family: win.sansFont
                  font.pixelSize: 23
                  font.weight: Font.Normal
                }
                Text {
                  width: parent.width
                  elide: Text.ElideRight
                  visible: win.mediaAlbum.length > 0
                  textFormat: Text.PlainText
                  text: win.mediaAlbum
                  color: win.mutedColor
                  font.family: win.sansFont
                  font.pixelSize: 15
                }
              }
            }

            // Barra de progresso ao vivo (position sondado a 1s; length <= 0 => --:-- e barra vazia)
            Row {
              spacing: 14

              Text {
                id: npPosText
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: win.fmtMediaTime(win.mediaPos)
                color: win.mutedColor
                font.family: win.monoFont
                font.pixelSize: 13
              }
              Item {
                id: npTrack
                anchors.verticalCenter: parent.verticalCenter
                height: 4
                width: Math.max(0, npBody.width - npPosText.implicitWidth - npLenText.implicitWidth - 28)

                Rectangle {
                  anchors.verticalCenter: parent.verticalCenter
                  width: parent.width
                  height: 4
                  radius: 2
                  color: win.trackColor
                }
                Rectangle {
                  anchors.verticalCenter: parent.verticalCenter
                  height: 4
                  radius: 2
                  width: win.mediaLength > 0 ? parent.width * Math.max(0, Math.min(1, win.mediaPos / win.mediaLength)) : 0
                  color: win.accentColor
                  Behavior on width { NumberAnimation { duration: Style.duration(240); easing.type: Easing.OutCubic } }
                }
              }
              Text {
                id: npLenText
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: win.mediaLength > 0 ? win.fmtMediaTime(win.mediaLength) : "--:--"
                color: win.mutedColor
                font.family: win.monoFont
                font.pixelSize: 13
              }
            }

            // Controles táteis generosos + pílula para voltar ao Relógio
            Item {
              width: npBody.width
              height: 68

              Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: 14

                MiniMediaBtn {
                  kind: "prev"
                  bordered: true
                  btnSize: 56
                  glyphScale: 2.2
                  enabled: win.activePlayer ? !!win.activePlayer.canGoPrevious : false
                  onActivated: if (win.activePlayer && win.activePlayer.canGoPrevious) win.activePlayer.previous()
                }
                MiniMediaBtn {
                  kind: win.isPlaying ? "pause" : "play"
                  primary: true
                  btnSize: 68
                  glyphScale: 2.6
                  enabled: win.activePlayer ? !!win.activePlayer.canTogglePlaying : false
                  onActivated: if (win.activePlayer && win.activePlayer.canTogglePlaying) win.activePlayer.togglePlaying()
                }
                MiniMediaBtn {
                  kind: "next"
                  bordered: true
                  btnSize: 56
                  glyphScale: 2.2
                  enabled: win.activePlayer ? !!win.activePlayer.canGoNext : false
                  onActivated: if (win.activePlayer && win.activePlayer.canGoNext) win.activePlayer.next()
                }
              }
              PillButton {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                label: "Relógio"
                implicitHeight: 38
                onActivated: win.nowPlayingExpanded = false
              }
            }
          }
        }

        // ---------- HERO 2: PATH OF EXILE 2 (ATOS + PRICE CHECK NATIVO) ----------
        Item {
          visible: win.activeMode === "poe2"
          anchors.top: leftTopBar.bottom
          anchors.topMargin: 16
          anchors.bottom: leftFooter.top
          anchors.bottomMargin: 16
          anchors.left: parent.left
          anchors.leftMargin: 44
          anchors.right: parent.right
          anchors.rightMargin: 40

          Column {
            id: poeHeader
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 12

            Row {
              width: parent.width
              spacing: 12
              Text {
                textFormat: Text.PlainText
                text: win.poe2ZoneName
                color: win.fgColor
                font.family: win.sansFont
                font.pixelSize: 32
                font.weight: Font.DemiBold
                elide: Text.ElideRight
                width: Math.min(implicitWidth, parent.width - 130)
              }
              Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                height: 26
                width: actTag.implicitWidth + 16
                radius: 6
                color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.16)
                border.width: 1
                border.color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.45)
                Text {
                  id: actTag
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: win.displayedActObj.actName || win.poe2ActName
                  color: win.fgColor
                  font.family: win.monoFont
                  font.pixelSize: 12
                }
              }
            }

            Row {
              spacing: 8
              Repeater {
                model: win.poe2Acts
                PillButton {
                  required property var modelData
                  required property int index
                  label: modelData.actName.replace("Act ", "Ato ")
                  active: (win.selectedActIdx === index) || (win.selectedActIdx === -1 && modelData.actName === win.poe2ActName)
                  implicitHeight: 32
                  onActivated: win.selectedActIdx = index
                }
              }
            }
          }

          Flickable {
            id: notesScroll
            anchors.top: poeHeader.bottom
            anchors.topMargin: 14
            anchors.bottom: nativePriceSection.top
            anchors.bottomMargin: 12
            anchors.left: parent.left
            anchors.right: parent.right
            contentHeight: notesCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
              id: notesCol
              width: notesScroll.width
              spacing: 12

              Rectangle {
                visible: win.poe2ZoneNote.length > 0
                width: parent.width
                height: zNoteCol.implicitHeight + 18
                radius: 10
                color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.09)
                border.width: 1
                border.color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.28)

                Column {
                  id: zNoteCol
                  anchors.fill: parent
                  anchors.margins: 10
                  spacing: 4
                  Text {
                    textFormat: Text.PlainText
                    text: "Dica da área atual"
                    color: win.accentColor
                    font.family: win.sansFont
                    font.pixelSize: 12
                    font.weight: Font.DemiBold
                  }
                  Text {
                    width: parent.width
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                    text: win.poe2ZoneNote
                    color: win.fgColor
                    font.family: win.sansFont
                    font.pixelSize: 15
                    lineHeight: 1.32
                  }
                }
              }

              Column {
                width: parent.width
                spacing: 6
                Text {
                  textFormat: Text.PlainText
                  text: "Recompensas e checklist — " + (win.displayedActObj.actName || "Act 1")
                  color: win.mutedColor
                  font.family: win.sansFont
                  font.pixelSize: 13
                  font.weight: Font.Medium
                }
                Text {
                  width: parent.width
                  wrapMode: Text.WordWrap
                  textFormat: Text.PlainText
                  text: win.displayedActObj.notes || "Sem notas carregadas."
                  color: win.fgColor
                  font.family: win.monoFont
                  font.pixelSize: 15
                  lineHeight: 1.44
                }
              }
            }
          }

          // Price Check Nativo abaixo das Dicas de Atos
          Item {
            id: nativePriceSection
            anchors.bottom: poeFooterBar.top
            anchors.bottomMargin: 12
            anchors.left: parent.left
            anchors.right: parent.right
            height: win.pcResult ? (win.pcHistory.length > 1 ? 394 : 360) : (win.pcHistory.length > 0 ? 176 : 142)

            Behavior on height {
              NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic }
            }

            Rectangle {
              id: pcDivider
              anchors.top: parent.top
              anchors.left: parent.left
              anchors.right: parent.right
              height: 1
              color: win.hairlineColor
            }

            Item {
              id: pcHeader
              anchors.top: pcDivider.bottom
              anchors.topMargin: 10
              anchors.left: parent.left
              anchors.right: parent.right
              height: 30

              Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: 10

                Rectangle {
                  width: 8; height: 8; radius: 4
                  anchors.verticalCenter: parent.verticalCenter
                  color: win.pcStatus === "searching" ? win.accentColor
                       : (win.pcConnected ? win.greenColor : win.mutedColor)
                }
                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: "Price Check"
                  color: win.fgColor
                  font.family: win.sansFont
                  font.pixelSize: 15
                  font.weight: Font.DemiBold
                }
                PillButton {
                  label: win.pcLeague
                  implicitHeight: 26
                  onActivated: win.sendPcCmd("cycle-league")
                }
                Rectangle {
                  visible: win.formatDivineRateChip().length > 0
                  anchors.verticalCenter: parent.verticalCenter
                  height: 24
                  width: divRateTxt.implicitWidth + 16
                  radius: 6
                  color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.14)
                  border.width: 1
                  border.color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.42)
                  Text {
                    id: divRateTxt
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: win.formatDivineRateChip()
                    color: win.fgColor
                    font.family: win.monoFont
                    font.pixelSize: 11
                    font.weight: Font.Medium
                  }
                }
                Text {
                  visible: win.pcResult !== null && win.pcResult.searchNote !== undefined && String(win.pcResult.searchNote || "").length > 0
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: win.pcResult && win.pcResult.searchNote ? String(win.pcResult.searchNote) : ""
                  color: win.mutedColor
                  font.family: win.monoFont
                  font.pixelSize: 12
                }
              }

              Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                PillButton {
                  visible: win.pcResult !== null && win.pcResult.tradeUrl !== undefined && String(win.pcResult.tradeUrl || "").length > 0
                  label: "Abrir no Trade2"
                  implicitHeight: 26
                  onActivated: {
                    if (win.pcResult && win.pcResult.tradeUrl) {
                      Quickshell.execDetached(["omarchy-launch-browser", String(win.pcResult.tradeUrl)])
                    }
                  }
                }
                PillButton {
                  visible: win.pcResult !== null
                  label: "Limpar"
                  implicitHeight: 26
                  onActivated: {
                    win.pcResult = null
                    win.pcSelectedHistoryKey = ""
                    win.pcError = ""
                    win.sendPcCmd("clear")
                  }
                }
              }
            }

            // Histórico recente dos últimos Price Checks (até 5 itens)
            Item {
              id: pcHistoryStrip
              visible: win.pcHistory.length > (win.pcResult !== null ? 1 : 0)
              anchors.top: pcHeader.bottom
              anchors.topMargin: visible ? 8 : 0
              anchors.left: parent.left
              anchors.right: parent.right
              height: visible ? 28 : 0
              clip: true

              Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                Repeater {
                  model: win.pcHistory
                  Rectangle {
                    required property var modelData
                    readonly property bool isSelected: win.pcResult !== null && win.pcSelectedHistoryKey === modelData.key
                    height: 26
                    width: Math.min(200, pcHistRow.implicitWidth + 16)
                    radius: 6
                    color: isSelected
                      ? Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.20)
                      : Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.04)
                    border.width: 1
                    border.color: isSelected
                      ? Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.55)
                      : win.hairlineColor

                    Row {
                      id: pcHistRow
                      anchors.centerIn: parent
                      spacing: 6
                      Rectangle {
                        width: 6; height: 6; radius: 3
                        anchors.verticalCenter: parent.verticalCenter
                        color: modelData.rarityColor ? Qt.color(modelData.rarityColor) : win.accentColor
                      }
                      Text {
                        textFormat: Text.PlainText
                        text: modelData.name
                        color: isSelected ? win.fgColor : win.mutedColor
                        font.family: win.sansFont
                        font.pixelSize: 11
                        font.weight: isSelected ? Font.DemiBold : Font.Normal
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        width: Math.min(implicitWidth, 118)
                      }
                      Text {
                        textFormat: Text.PlainText
                        text: modelData.price
                        color: win.accentColor
                        font.family: win.monoFont
                        font.pixelSize: 11
                        font.weight: Font.Medium
                      }
                    }

                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: {
                        win.pcResult = modelData.result
                        win.pcSelectedHistoryKey = modelData.key
                        win.pcError = ""
                      }
                    }
                  }
                }
              }
            }

            Rectangle {
              visible: win.pcResult === null
              anchors.top: pcHistoryStrip.bottom
              anchors.topMargin: 10
              anchors.bottom: parent.bottom
              anchors.left: parent.left
              anchors.right: parent.right
              radius: 10
              color: Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.04)
              border.width: 1
              border.color: win.hairlineColor

              Row {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 16
                spacing: 14

                Column {
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: 4
                  width: win.pcConnected ? parent.width : parent.width - 170
                  Text {
                    width: parent.width
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    text: win.pcConnected
                          ? "Passe o mouse sobre um item no PoE 2 e aperte Ctrl+D"
                          : (win.pcStatus === "starting_ee2" ? "Iniciando Exiled Exchange 2 em X11..." : "Aguardando Exiled Exchange 2 (Ctrl+D)")
                    color: win.fgColor
                    font.family: win.sansFont
                    font.pixelSize: 15
                    font.weight: Font.Medium
                  }
                  Text {
                    width: parent.width
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    text: win.pcError.length > 0
                          ? win.pcError
                          : (win.pcConnected
                             ? "Conectado ao EE2 · resultados aparecem aqui sem abrir janela sobre o jogo"
                             : "Toque em Ativar Ctrl+D para conectar ao PoE 2 automaticamente")
                    color: win.pcError.length > 0 ? win.warnColor : win.mutedColor
                    font.family: win.sansFont
                    font.pixelSize: 13
                  }
                }

                PillButton {
                  visible: !win.pcConnected
                  anchors.verticalCenter: parent.verticalCenter
                  label: "Ativar Ctrl+D"
                  accentStyle: true
                  implicitHeight: 36
                  onActivated: win.sendPcCmd("start-ee2")
                }
              }
            }

            Rectangle {
              visible: win.pcResult !== null
              anchors.top: pcHistoryStrip.bottom
              anchors.topMargin: 10
              anchors.bottom: parent.bottom
              anchors.left: parent.left
              anchors.right: parent.right
              radius: 10
              color: Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.045)
              border.width: 1
              border.color: win.hairlineColor
              clip: true

              Rectangle {
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                width: 4
                color: win.pcResult && win.pcResult.rarityColor ? Qt.color(win.pcResult.rarityColor) : win.accentColor
              }

              Item {
                id: pcItemTop
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.topMargin: 10
                anchors.leftMargin: 18
                anchors.rightMargin: 16
                height: 58

                Column {
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  width: parent.width - 220
                  spacing: 2

                  Text {
                    width: parent.width
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    text: win.pcResult && win.pcResult.displayName ? String(win.pcResult.displayName) : ""
                    color: win.pcResult && win.pcResult.rarityColor ? Qt.color(win.pcResult.rarityColor) : win.fgColor
                    font.family: win.sansFont
                    font.pixelSize: 20
                    font.weight: Font.DemiBold
                  }
                  Row {
                    spacing: 10
                    Text {
                      textFormat: Text.PlainText
                      text: win.pcResult && win.pcResult.subtitle ? String(win.pcResult.subtitle) : ""
                      color: win.mutedColor
                      font.family: win.sansFont
                      font.pixelSize: 13
                    }
                    Text {
                      visible: win.pcResult !== null && Number(win.pcResult.ilvl || 0) > 0
                      textFormat: Text.PlainText
                      text: win.pcResult ? ("iLvl " + win.pcResult.ilvl) : ""
                      color: win.mutedColor
                      font.family: win.monoFont
                      font.pixelSize: 12
                    }
                    Text {
                      visible: win.pcResult !== null && !!win.pcResult.corrupted
                      textFormat: Text.PlainText
                      text: "Corrupted"
                      color: win.warnColor
                      font.family: win.monoFont
                      font.pixelSize: 12
                    }
                  }
                }

                Column {
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: 2

                  Text {
                    anchors.right: parent.right
                    textFormat: Text.PlainText
                    text: win.pcStatus === "searching"
                          ? "Buscando..."
                          : (win.pcResult && win.pcResult.medianPrice ? String(win.pcResult.medianPrice) : "—")
                    color: win.pcStatus === "searching" ? win.accentColor : win.fgColor
                    font.family: win.monoFont
                    font.pixelSize: 24
                    font.weight: Font.Bold
                  }
                  Text {
                    anchors.right: parent.right
                    textFormat: Text.PlainText
                    text: win.pcStatus === "searching"
                          ? "Trade API · " + win.pcLeague
                          : (win.pcResult ? ("mín " + (win.pcResult.minPrice || "—") + " · " + (win.pcResult.total || 0) + " online") : "")
                    color: win.mutedColor
                    font.family: win.monoFont
                    font.pixelSize: 12
                  }
                }
              }

              Rectangle {
                id: pcCardSep
                anchors.top: pcItemTop.bottom
                anchors.topMargin: 8
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 18
                anchors.rightMargin: 16
                height: 1
                color: win.hairlineColor
              }

              Item {
                anchors.top: pcCardSep.bottom
                anchors.topMargin: 10
                anchors.bottom: parent.bottom
                anchors.bottomMargin: 10
                anchors.left: parent.left
                anchors.leftMargin: 18
                anchors.right: parent.right
                anchors.rightMargin: 16

                Column {
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  anchors.left: parent.left
                  width: Math.round(parent.width * 0.54)
                  spacing: 5

                  Text {
                    textFormat: Text.PlainText
                    text: "Listagens ao vivo (contas únicas)"
                    color: win.mutedColor
                    font.family: win.sansFont
                    font.pixelSize: 12
                  }
                  Text {
                    visible: win.pcError.length > 0
                    width: parent.width
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                    text: win.pcError
                    color: win.warnColor
                    font.family: win.sansFont
                    font.pixelSize: 13
                  }
                  Text {
                    visible: win.pcStatus !== "searching" && win.pcError.length === 0 && (!win.pcResult || !win.pcResult.listings || win.pcResult.listings.length === 0)
                    textFormat: Text.PlainText
                    text: "Nenhum anúncio encontrado nesta liga"
                    color: win.mutedColor
                    font.family: win.sansFont
                    font.pixelSize: 14
                  }
                  Repeater {
                    model: (win.pcResult && Array.isArray(win.pcResult.listings)) ? win.pcResult.listings : []
                    Item {
                      required property var modelData
                      width: parent.width
                      height: 23

                      Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        text: modelData.amountText + " " + modelData.currency
                        color: win.fgColor
                        font.family: win.monoFont
                        font.pixelSize: 14
                        font.weight: Font.DemiBold
                      }
                      Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 108
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        text: modelData.age || ""
                        color: win.accentColor
                        font.family: win.monoFont
                        font.pixelSize: 12
                      }
                      Text {
                        anchors.left: parent.left
                        anchors.leftMargin: 158
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: modelData.account || ""
                        color: win.mutedColor
                        font.family: win.sansFont
                        font.pixelSize: 13
                      }
                    }
                  }
                }

                Rectangle {
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  x: Math.round(parent.width * 0.56)
                  width: 1
                  color: win.hairlineColor
                }

                Column {
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  anchors.right: parent.right
                  width: Math.round(parent.width * 0.41)
                  spacing: 5

                  Text {
                    textFormat: Text.PlainText
                    text: "Atributos do item"
                    color: win.mutedColor
                    font.family: win.sansFont
                    font.pixelSize: 12
                  }
                  Text {
                    visible: !win.pcResult || !win.pcResult.mods || win.pcResult.mods.length === 0
                    width: parent.width
                    wrapMode: Text.WordWrap
                    textFormat: Text.PlainText
                    text: "Item sem mods explícitos (moeda, gema ou base limpa)."
                    color: Qt.rgba(win.mutedColor.r, win.mutedColor.g, win.mutedColor.b, 0.8)
                    font.family: win.sansFont
                    font.pixelSize: 13
                  }
                  Repeater {
                    model: (win.pcResult && Array.isArray(win.pcResult.mods)) ? win.pcResult.mods : []
                    Text {
                      required property string modelData
                      width: parent.width
                      elide: Text.ElideRight
                      textFormat: Text.PlainText
                      text: "• " + modelData
                      color: win.fgColor
                      font.family: win.sansFont
                      font.pixelSize: 13
                    }
                  }
                }
              }
            }
          }

          Column {
            id: poeFooterBar
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 8

            Item {
              visible: win.poe2Whispers.length > 0
              width: parent.width
              height: 28

              Row {
                anchors.left: parent.left
                anchors.right: whisperBtns.left
                anchors.rightMargin: 10
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8
                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: "Whisper:"
                  color: win.accentColor
                  font.family: win.sansFont
                  font.pixelSize: 13
                  font.weight: Font.DemiBold
                }
                Text {
                  width: Math.max(80, parent.width - 68)
                  anchors.verticalCenter: parent.verticalCenter
                  elide: Text.ElideRight
                  textFormat: Text.PlainText
                  text: win.poe2Whispers.length > 0
                        ? ((win.poe2Whispers[0].time ? "[" + win.poe2Whispers[0].time + "] " : "") + win.poe2Whispers[0].from + ": " + win.poe2Whispers[0].text)
                        : ""
                  color: win.fgColor
                  font.family: win.sansFont
                  font.pixelSize: 13
                }
              }

              Row {
                id: whisperBtns
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                PillButton {
                  label: win.poe2CopiedKey === "invite" ? "Copiado" : "/invite"
                  accentStyle: win.poe2CopiedKey === "invite"
                  implicitHeight: 26
                  onActivated: {
                    if (win.poe2Whispers.length > 0 && win.poe2Whispers[0].from) {
                      win.poe2CopyText("invite", "/invite " + win.poe2Whispers[0].from)
                    }
                  }
                }
                PillButton {
                  label: win.poe2CopiedKey === "1min" ? "Copiado" : "1 min"
                  accentStyle: win.poe2CopiedKey === "1min"
                  implicitHeight: 26
                  onActivated: {
                    if (win.poe2Whispers.length > 0 && win.poe2Whispers[0].from) {
                      win.poe2CopyText("1min", "@" + win.poe2Whispers[0].from + " 1 min, in map")
                    }
                  }
                }
              }
            }

            Row {
              spacing: 10
              PillButton {
                label: win.priceCheckOpen ? "Voltar ao Nativo" : "EE2 Completo"
                implicitHeight: 36
                onActivated: {
                  Quickshell.execDetached([win.pluginDir + "poe2-pricecheck-hero.sh", "toggle"])
                  poe2Proc.running = true
                }
              }
              PillButton {
                label: "Path of Building"
                implicitHeight: 36
                onActivated: Quickshell.execDetached(["flatpak", "run", "community.pathofbuilding.PathOfBuilding"])
              }
              PillButton {
                label: "Trade2"
                implicitHeight: 36
                onActivated: Quickshell.execDetached(["omarchy-launch-browser", "https://www.pathofexile.com/trade2"])
              }
            }
          }
        }

        // ---------- HERO 3: BACKPACK BATTLES (BUILD ALVO + RECEITAS) ----------
        Item {
          visible: win.activeMode === "backpack-battles"
          anchors.top: leftTopBar.bottom
          anchors.topMargin: 16
          anchors.bottom: leftFooter.top
          anchors.bottomMargin: 16
          anchors.left: parent.left
          anchors.leftMargin: 44
          anchors.right: parent.right
          anchors.rightMargin: 40

          Column {
            id: bpbHeader
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 10

            Item {
              width: parent.width
              height: 34

              Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: "Receitas · " + win.bpbSelectedClass
                color: win.fgColor
                font.family: win.sansFont
                font.pixelSize: 26
                font.weight: Font.DemiBold
              }

              Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: "Round " + win.bpbRound + "  ·  " + win.bpbFilteredRecipes.length + " receitas"
                color: win.mutedColor
                font.family: win.monoFont
                font.pixelSize: 13
              }
            }

            // Classes
            Flow {
              width: parent.width
              spacing: 6
              Repeater {
                model: win.bpbClasses
                PillButton {
                  required property string modelData
                  label: modelData
                  active: win.bpbSelectedClass === modelData
                  implicitHeight: 30
                  onActivated: win.bpbSelectedClass = modelData
                }
              }
            }

            // Categorias
            Flow {
              width: parent.width
              spacing: 6
              Repeater {
                model: win.bpbCategories
                PillButton {
                  required property string modelData
                  label: modelData
                  active: win.bpbSelectedCat === modelData
                  implicitHeight: 28
                  onActivated: win.bpbSelectedCat = modelData
                }
              }
            }
          }

          // Build Alvo pinada no topo (até 3 receitas com checklist clicável de ingredientes)
          Column {
            id: bpbPinnedBox
            visible: win.bpbPinnedRecipes.length > 0
            height: visible ? implicitHeight : 0
            anchors.top: bpbHeader.bottom
            anchors.topMargin: visible ? 14 : 0
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 8

            Item {
              width: parent.width
              height: 18
              Text {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: "Build Alvo (" + win.bpbPinnedRecipes.length + "/3)"
                color: win.accentColor
                font.family: win.sansFont
                font.pixelSize: 13
                font.weight: Font.DemiBold
              }
              Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: "Clique nos ingredientes já comprados"
                color: win.mutedColor
                font.family: win.sansFont
                font.pixelSize: 12
              }
            }

            Repeater {
              model: win.bpbPinnedRecipes
              Rectangle {
                id: pinCard
                required property var modelData
                readonly property bool gotA: win.bpbIsIngChecked(modelData.id, "a")
                readonly property bool gotB: win.bpbIsIngChecked(modelData.id, "b")
                readonly property bool bothGot: gotA && gotB

                width: parent.width
                height: 68
                radius: 8
                color: bothGot
                  ? Qt.rgba(win.greenColor.r, win.greenColor.g, win.greenColor.b, 0.12)
                  : Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.08)
                border.width: 1
                border.color: bothGot
                  ? Qt.rgba(win.greenColor.r, win.greenColor.g, win.greenColor.b, 0.50)
                  : Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.40)

                Column {
                  anchors.fill: parent
                  anchors.leftMargin: 12
                  anchors.rightMargin: 12
                  anchors.topMargin: 8
                  anchors.bottomMargin: 8
                  spacing: 6

                  Item {
                    width: parent.width
                    height: 22

                    Row {
                      anchors.left: parent.left
                      anchors.right: unpinBtn.left
                      anchors.rightMargin: 8
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: 8

                      Text {
                        textFormat: Text.PlainText
                        text: pinCard.modelData.res
                        color: pinCard.bothGot ? win.greenColor : win.fgColor
                        font.family: win.sansFont
                        font.pixelSize: 15
                        font.weight: Font.DemiBold
                      }
                      Text {
                        textFormat: Text.PlainText
                        text: pinCard.bothGot ? "· PRONTO P/ CRAFTAR" : ("· " + pinCard.modelData.fx)
                        color: pinCard.bothGot ? win.greenColor : win.mutedColor
                        font.family: win.sansFont
                        font.pixelSize: 12
                        elide: Text.ElideRight
                        width: Math.max(40, parent.width - 170)
                        anchors.verticalCenter: parent.verticalCenter
                      }
                    }

                    Rectangle {
                      id: unpinBtn
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      width: 24; height: 24; radius: 6
                      color: unpinMa.pressed
                        ? Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.20)
                        : Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.06)
                      Text {
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: "×"
                        color: win.mutedColor
                        font.family: win.sansFont
                        font.pixelSize: 15
                      }
                      MouseArea {
                        id: unpinMa
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.bpbTogglePin(pinCard.modelData.id)
                      }
                    }
                  }

                  Row {
                    spacing: 8

                    Rectangle {
                      height: 24
                      width: ingARow.implicitWidth + 16
                      radius: 6
                      color: pinCard.gotA
                        ? Qt.rgba(win.greenColor.r, win.greenColor.g, win.greenColor.b, 0.18)
                        : Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.06)
                      border.width: 1
                      border.color: pinCard.gotA
                        ? Qt.rgba(win.greenColor.r, win.greenColor.g, win.greenColor.b, 0.55)
                        : win.hairlineColor

                      Row {
                        id: ingARow
                        anchors.centerIn: parent
                        spacing: 6
                        Text {
                          textFormat: Text.PlainText
                          text: pinCard.gotA ? "✓" : "○"
                          color: pinCard.gotA ? win.greenColor : win.mutedColor
                          font.family: win.monoFont
                          font.pixelSize: 12
                        }
                        Text {
                          textFormat: Text.PlainText
                          text: pinCard.modelData.a
                          color: pinCard.gotA ? win.mutedColor : win.fgColor
                          font.family: win.monoFont
                          font.pixelSize: 12
                          font.strikeout: pinCard.gotA
                        }
                      }

                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.bpbToggleIng(pinCard.modelData.id, "a")
                      }
                    }

                    Text {
                      anchors.verticalCenter: parent.verticalCenter
                      textFormat: Text.PlainText
                      text: "+"
                      color: win.mutedColor
                      font.family: win.monoFont
                      font.pixelSize: 12
                    }

                    Rectangle {
                      height: 24
                      width: ingBRow.implicitWidth + 16
                      radius: 6
                      color: pinCard.gotB
                        ? Qt.rgba(win.greenColor.r, win.greenColor.g, win.greenColor.b, 0.18)
                        : Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.06)
                      border.width: 1
                      border.color: pinCard.gotB
                        ? Qt.rgba(win.greenColor.r, win.greenColor.g, win.greenColor.b, 0.55)
                        : win.hairlineColor

                      Row {
                        id: ingBRow
                        anchors.centerIn: parent
                        spacing: 6
                        Text {
                          textFormat: Text.PlainText
                          text: pinCard.gotB ? "✓" : "○"
                          color: pinCard.gotB ? win.greenColor : win.mutedColor
                          font.family: win.monoFont
                          font.pixelSize: 12
                        }
                        Text {
                          textFormat: Text.PlainText
                          text: pinCard.modelData.b
                          color: pinCard.gotB ? win.mutedColor : win.fgColor
                          font.family: win.monoFont
                          font.pixelSize: 12
                          font.strikeout: pinCard.gotB
                        }
                      }

                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.bpbToggleIng(pinCard.modelData.id, "b")
                      }
                    }
                  }
                }
              }
            }

            Rectangle { width: parent.width; height: 1; color: win.hairlineColor }
          }

          // Lista de receitas (scrollável — agora com toda a altura livre; Shop Odds está na aba BPB à direita)
          Flickable {
            id: bpbScroll
            anchors.top: bpbPinnedBox.bottom
            anchors.topMargin: 12
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            contentHeight: bpbListCol.implicitHeight + 8
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
              id: bpbListCol
              width: bpbScroll.width
              spacing: 8

              Repeater {
                model: win.bpbFilteredRecipes
                Rectangle {
                  id: recCard
                  required property var modelData
                  readonly property bool pinned: win.bpbIsPinned(modelData.id)

                  width: parent.width
                  height: 62
                  radius: 8
                  color: pinned
                    ? Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.08)
                    : Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.035)
                  border.width: 1
                  border.color: pinned
                    ? Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.45)
                    : win.hairlineColor

                  Rectangle {
                    id: recPinBtn
                    anchors.right: parent.right
                    anchors.rightMargin: 10
                    anchors.verticalCenter: parent.verticalCenter
                    width: 32; height: 32; radius: 8
                    color: recPinMa.pressed
                      ? Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.35)
                      : (recCard.pinned
                          ? Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.22)
                          : Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.06))
                    border.width: 1
                    border.color: recCard.pinned
                      ? Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.55)
                      : win.hairlineColor

                    Text {
                      anchors.centerIn: parent
                      textFormat: Text.PlainText
                      text: recCard.pinned ? "★" : "+"
                      color: recCard.pinned ? win.accentColor : win.mutedColor
                      font.family: win.sansFont
                      font.pixelSize: 15
                      font.weight: Font.DemiBold
                    }

                    MouseArea {
                      id: recPinMa
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: win.bpbTogglePin(recCard.modelData.id)
                    }
                  }

                  Column {
                    anchors.left: parent.left
                    anchors.leftMargin: 14
                    anchors.right: recPinBtn.left
                    anchors.rightMargin: 12
                    anchors.top: parent.top
                    anchors.topMargin: 9
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: 9
                    spacing: 3

                    Item {
                      width: parent.width
                      height: 22
                      Text {
                        anchors.left: parent.left
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        text: recCard.modelData.res
                        color: win.fgColor
                        font.family: win.sansFont
                        font.pixelSize: 16
                        font.weight: Font.DemiBold
                      }
                      Text {
                        anchors.right: parent.right
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        text: recCard.modelData.a + "  +  " + recCard.modelData.b
                        color: win.accentColor
                        font.family: win.monoFont
                        font.pixelSize: 13
                      }
                    }

                    Text {
                      width: parent.width
                      elide: Text.ElideRight
                      textFormat: Text.PlainText
                      text: recCard.modelData.fx
                      color: win.mutedColor
                      font.family: win.sansFont
                      font.pixelSize: 13
                    }
                  }
                }
              }
            }
          }
        }

        // ---------- HERO 4: MODO GAME GENÉRICO (DAWNWALKER, CYBERPUNK, WITCHER 3, ETC.) ----------
        Item {
          visible: win.activeMode === "generic"
          anchors.top: leftTopBar.bottom
          anchors.topMargin: 20
          anchors.bottom: leftFooter.top
          anchors.bottomMargin: 20
          anchors.left: parent.left
          anchors.leftMargin: 44
          anchors.right: parent.right
          anchors.rightMargin: 40

          Column {
            id: genHeader
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 6
            Text {
              textFormat: Text.PlainText
              text: win.detectedGameTitle || "Sessão de Jogo"
              color: win.fgColor
              font.family: win.sansFont
              font.pixelSize: 36
              font.weight: Font.DemiBold
            }
            Text {
              textFormat: Text.PlainText
              text: win.gameSessionText.length > 0 ? ("Tempo de sessão: " + win.gameSessionText) : "Jogo ativo no monitor principal"
              color: win.mutedColor
              font.family: win.monoFont
              font.pixelSize: 15
            }
          }

          Flickable {
            anchors.top: genHeader.bottom
            anchors.topMargin: 22
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            contentHeight: genNotesTxt.implicitHeight + 16
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Text {
              id: genNotesTxt
              width: parent.width
              wrapMode: Text.WordWrap
              textFormat: Text.PlainText
              text: win.genericGameNotes.length > 0
                    ? win.genericGameNotes
                    : ("Sem arquivo de notas para este jogo.\nCrie ~/.config/omarchy/plugins/vz.tablet-idle/notes/" + (win.detectedGameSlug || "jogo") + ".md para exibir dicas aqui automaticamente.")
              color: win.fgColor
              font.family: win.monoFont
              font.pixelSize: 15
              lineHeight: 1.55
            }
          }
        }

        // ---------- GAVETA DE NOTIFICAÇÕES (overlay in-column, pós-DND; z: 40) ----------
        // Cartão opaco dimensionado pelo conteúdo, ancorado sob a barra superior; rola se exceder a zona do hero.
        Rectangle {
          id: notifDrawer
          readonly property bool shown: win.notifDrawerOpen
          // altura da lista = conteúdo, limitada à zona do hero:
          // coluna (H) - topo (68) - folga 16 - folga 16 - rodapé (112) - cromo do cartão (147)
          readonly property real listH: Math.min(notifCol.implicitHeight, Math.max(120, parent.height - 212 - 147))
          z: 40
          visible: shown || opacity > 0.001
          enabled: shown
          opacity: shown ? 1 : 0
          scale: shown ? 1 : 0.97
          transformOrigin: Item.Top
          anchors.top: leftTopBar.bottom
          anchors.topMargin: 16
          height: listH + 147
          anchors.left: parent.left
          anchors.leftMargin: 24
          anchors.right: parent.right
          anchors.rightMargin: 24
          radius: 14
          color: "transparent"
          border.width: 0

          Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
          Behavior on scale { NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }

          // Sombra suave em degraus (3 camadas)
          Rectangle { anchors.fill: parent; anchors.margins: -16; radius: 30; color: Qt.rgba(0, 0, 0, 0.12) }
          Rectangle { anchors.fill: parent; anchors.margins: -9; radius: 22; color: Qt.rgba(0, 0, 0, 0.16) }
          Rectangle { anchors.fill: parent; anchors.margins: -4; radius: 18; color: Qt.rgba(0, 0, 0, 0.22) }

          // Corpo opaco: esconde completamente o hero por baixo
          Rectangle {
            anchors.fill: parent
            radius: 14
            color: win.surfaceColor
            border.width: 1
            border.color: Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.16)
          }

          // Engole toques dentro da gaveta (não deixa alcançar os controles do hero por baixo)
          MouseArea { anchors.fill: parent }

          // Cabeçalho
          Item {
            id: notifHeader
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 22
            height: 30

            Text {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: "Notificações"
              color: win.fgColor
              font.family: win.sansFont
              font.pixelSize: 18
              font.weight: Font.DemiBold
            }
            Text {
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: win.notifUnreadCount > 0
                    ? (win.notifUnreadCount + " não lida" + (win.notifUnreadCount > 1 ? "s" : ""))
                    : "tudo lido"
              color: win.notifUnreadCount > 0 ? win.accentColor : win.mutedColor
              font.family: win.monoFont
              font.pixelSize: 13
            }
          }

          Rectangle {
            id: notifDivider
            anchors.top: notifHeader.bottom
            anchors.topMargin: 14
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 22
            anchors.rightMargin: 22
            height: 1
            color: win.hairlineColor
          }

          // Lista recente (rolável)
          Flickable {
            id: notifList
            anchors.top: notifDivider.bottom
            anchors.topMargin: 12
            anchors.bottom: notifFooter.top
            anchors.bottomMargin: 12
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.leftMargin: 22
            anchors.rightMargin: 22
            contentHeight: notifCol.implicitHeight
            clip: true
            boundsBehavior: Flickable.StopAtBounds

            Column {
              id: notifCol
              width: notifList.width
              spacing: 6

              Repeater {
                model: win.notifItems
                Item {
                  required property var modelData
                  width: parent.width
                  height: 60

                  Rectangle {
                    anchors.fill: parent
                    radius: 8
                    color: Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, modelData.unread ? 0.055 : 0.025)
                    border.width: 1
                    border.color: modelData.unread
                                 ? Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.26)
                                 : win.hairlineColor
                  }

                  Column {
                    anchors.left: parent.left
                    anchors.right: notifDot.left
                    anchors.leftMargin: 14
                    anchors.rightMargin: 12
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 3

                    Row {
                      spacing: 8

                      Text {
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        text: win.clipText(modelData.app, 28)
                        color: win.mutedColor
                        font.family: win.monoFont
                        font.pixelSize: 12
                        font.weight: Font.Medium
                      }
                      Text {
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        text: win.clipText(modelData.time, 5)
                        color: win.mutedColor
                        font.family: win.monoFont
                        font.pixelSize: 12
                      }
                      Text {
                        visible: modelData.live === true
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        text: "ao vivo"
                        color: win.accentColor
                        font.family: win.monoFont
                        font.pixelSize: 11
                        font.weight: Font.DemiBold
                      }
                    }
                    Text {
                      width: parent.width
                      elide: Text.ElideRight
                      textFormat: Text.PlainText
                      text: win.clipText(modelData.summary, 90)
                      color: win.fgColor
                      font.family: win.sansFont
                      font.pixelSize: 15
                      font.weight: Font.DemiBold
                    }
                    Text {
                      width: parent.width
                      visible: win.clipText(modelData.body, 120) !== ""
                      elide: Text.ElideRight
                      textFormat: Text.PlainText
                      text: win.clipText(modelData.body, 120)
                      color: win.mutedColor
                      font.family: win.sansFont
                      font.pixelSize: 13
                    }
                  }

                  // Indicador: ao vivo (accent) / não lida (clara) / lida (apagada)
                  Rectangle {
                    id: notifDot
                    anchors.right: parent.right
                    anchors.rightMargin: 14
                    anchors.verticalCenter: parent.verticalCenter
                    width: 8; height: 8; radius: 4
                    color: modelData.live === true ? win.accentColor
                           : (modelData.unread ? Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.6)
                              : Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.14))
                  }
                }
              }
            }
          }

          // Ações
          Row {
            id: notifFooter
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.margins: 22
            spacing: 8

            PillButton {
              id: notifMarkBtn
              label: "Marcar lidas"
              accentStyle: true
              implicitHeight: 34
              enabled: win.notifUnreadCount > 0
              opacity: enabled ? 1 : 0.5
              onActivated: win.runDeckAction(["notif-mark-read"])
            }
            PillButton {
              id: notifClearBtn
              label: "Limpar tudo"
              implicitHeight: 34
              onActivated: win.runDeckAction(["notif-clear-all"])
            }
            Item { width: Math.max(0, parent.width - notifMarkBtn.width - notifClearBtn.width - notifCloseBtn.width - 24); height: 1 }
            PillButton {
              id: notifCloseBtn
              label: "Fechar"
              implicitHeight: 34
              onActivated: win.notifDrawerOpen = false
            }
          }
        }

        // ---------- RODAPÉ ESQUERDO (CLIMA NO IDLE | RELÓGIO + CLIMA EM QUALQUER JOGO) ----------
        Item {
          id: leftFooter
          anchors.bottom: parent.bottom
          anchors.bottomMargin: stage.footerMargin
          anchors.left: parent.left
          anchors.leftMargin: 44
          anchors.right: parent.right
          anchors.rightMargin: 40
          height: stage.footerH

          Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: win.hairlineColor
          }

          // Modo Idle: Clima completo (+ faixa das próximas horas à direita)
          Row {
            visible: !win.isGameMode && !win.nowPlayingExpanded
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            spacing: 20

            Text {
              textFormat: Text.PlainText
              text: win.weatherTemp
              color: win.fgColor
              font.family: win.sansFont
              font.pixelSize: 46
              font.weight: Font.Medium
            }
            Column {
              anchors.verticalCenter: parent.verticalCenter
              spacing: 3
              Text {
                textFormat: Text.PlainText
                text: win.weatherDesc
                color: win.fgColor
                font.family: win.sansFont
                font.pixelSize: 19
              }
              Text {
                visible: win.weatherRange.length > 0
                textFormat: Text.PlainText
                text: "São Paulo — " + win.weatherRange
                color: win.mutedColor
                font.family: win.sansFont
                font.pixelSize: 15
              }
            }
          }

          // Modo Game (qualquer jogo) ou Now Playing expandido: Relógio compacto à esquerda + Clima compacto à direita
          Row {
            visible: win.isGameMode || win.nowPlayingExpanded
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            spacing: 14

            Row {
              spacing: 2
              Text {
                textFormat: Text.PlainText
                text: win.hourText
                color: win.fgColor
                font.family: win.sansFont
                font.pixelSize: 44
                font.weight: Font.Light
              }
              Text {
                textFormat: Text.PlainText
                text: ":"
                color: win.accentColor
                font.family: win.sansFont
                font.pixelSize: 44
                font.weight: Font.Normal
                y: -3
              }
              Text {
                textFormat: Text.PlainText
                text: win.minuteText
                color: win.fgColor
                font.family: win.sansFont
                font.pixelSize: 44
                font.weight: Font.Light
              }
            }
            Text {
              anchors.bottom: parent.bottom
              anchors.bottomMargin: 8
              textFormat: Text.PlainText
              text: win.shortDateText
              color: win.mutedColor
              font.family: win.sansFont
              font.pixelSize: 17
            }
          }

          Row {
            visible: win.isGameMode || win.nowPlayingExpanded
            anchors.bottom: parent.bottom
            anchors.right: parent.right
            spacing: 12
            Text {
              textFormat: Text.PlainText
              text: win.weatherTemp
              color: win.fgColor
              font.family: win.sansFont
              font.pixelSize: 34
              font.weight: Font.Medium
            }
            Column {
              anchors.verticalCenter: parent.verticalCenter
              spacing: 2
              Text {
                textFormat: Text.PlainText
                text: win.weatherDesc
                color: win.fgColor
                font.family: win.sansFont
                font.pixelSize: 15
              }
              Text {
                textFormat: Text.PlainText
                text: "São Paulo"
                color: win.mutedColor
                font.family: win.sansFont
                font.pixelSize: 12
              }
            }
          }

          // Faixa das próximas horas (Idle): hora mono suave · temperatura · chuva em accent só quando >= 25%
          Row {
            visible: !win.isGameMode && !win.nowPlayingExpanded && win.weatherHourly.length > 0
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 22
            anchors.right: parent.right
            spacing: 0

            Rectangle {
              width: 1
              height: 46
              radius: 0
              anchors.verticalCenter: parent.verticalCenter
              color: win.hairlineColor
            }
            Item { width: 22; height: 46 }
            Repeater {
              model: win.weatherHourly
              Column {
                required property var modelData
                width: 70
                anchors.verticalCenter: parent.verticalCenter
                spacing: 3

                Text {
                  textFormat: Text.PlainText
                  text: modelData.hourLabel
                  color: win.mutedColor
                  font.family: win.monoFont
                  font.pixelSize: 12
                }
                Text {
                  textFormat: Text.PlainText
                  text: modelData.temp
                  color: win.fgColor
                  font.family: win.sansFont
                  font.pixelSize: 20
                  font.weight: Font.Medium
                }
                Text {
                  height: 14
                  textFormat: Text.PlainText
                  text: modelData.rainPct >= 25 ? (modelData.rainPct + "%") : ""
                  color: win.accentColor
                  font.family: win.monoFont
                  font.pixelSize: 11
                  font.weight: Font.DemiBold
                }
              }
            }
          }
        }
      }

      // ================== COLUNA DIREITA: HARDWARE+VRAM · DECK/FOCO · RODAPÉ ==================
      Item {
        x: stage.splitX + 1
        y: 0
        width: parent.width - stage.splitX - 1
        height: parent.height

        // ---------- FAIXA 1: HARDWARE + VRAM DISPONÍVEL + WATTS ----------
        Item {
          id: hardwareBand
          anchors.top: parent.top
          anchors.left: parent.left
          anchors.right: parent.right
          height: 318

          Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: win.hairlineColor
          }

          Item {
            anchors.fill: parent
            anchors.leftMargin: 42
            anchors.rightMargin: 42
            anchors.topMargin: 28
            anchors.bottomMargin: 24

            Text {
              id: hardwareTitle
              anchors.top: parent.top
              anchors.left: parent.left
              textFormat: Text.PlainText
              text: "Hardware"
              color: win.mutedColor
              font.family: win.sansFont
              font.pixelSize: 15
            }

            // Rede sob demanda: chip mono só quando há tráfego real (>= 1 MB/s); fade e some quando ocioso
            Rectangle {
              id: netChip
              readonly property bool netShown: win.netActive
              visible: netShown || opacity > 0.001
              opacity: netShown ? 1 : 0
              anchors.horizontalCenter: parent.horizontalCenter
              anchors.verticalCenter: hardwareTitle.verticalCenter
              height: 22
              width: netChipText.implicitWidth + 16
              radius: 6
              color: Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.05)
              border.width: 1
              border.color: win.hairlineColor

              Behavior on opacity { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }

              Text {
                id: netChipText
                anchors.centerIn: parent
                textFormat: Text.PlainText
                text: "↓ " + win.netRxMbps + " · ↑ " + win.netTxMbps + " MB/s"
                color: win.fgColor
                font.family: win.monoFont
                font.pixelSize: 12
                font.weight: Font.Medium
              }
            }

            Row {
              anchors.top: parent.top
              anchors.right: parent.right
              spacing: 12
              Text {
                textFormat: Text.PlainText
                text: "GPU " + win.gpuWatts + "W"
                color: win.mutedColor
                font.family: win.monoFont
                font.pixelSize: 14
              }
              Text {
                textFormat: Text.PlainText
                text: "CPU " + win.cpuWatts + "W"
                color: win.mutedColor
                font.family: win.monoFont
                font.pixelSize: 14
              }
              Text {
                textFormat: Text.PlainText
                text: "PC ~" + win.pcWatts + "W"
                color: win.fgColor
                font.family: win.monoFont
                font.pixelSize: 14
                font.weight: Font.Medium
              }
            }

            Column {
              anchors.top: parent.top
              anchors.topMargin: 36
              anchors.left: parent.left
              anchors.right: parent.right
              spacing: 14

              VuMeterRow {
                width: parent.width
                labelText: "GPU"
                subText: win.gpuTemp + "°C"
                percent: win.gpuPct
                valueText: win.gpuPct + "%"
                warnHigh: win.gpuTemp >= 82
              }

              VuMeterRow {
                width: parent.width
                labelText: "VRAM"
                subText: win.vramUsedGb + " / " + win.vramTotalGb + " GB"
                percent: win.vramPct
                valueText: win.vramFreeGb + " GB livre"
                warnHigh: win.vramPct >= 90
              }

              VuMeterRow {
                width: parent.width
                labelText: "CPU"
                subText: win.cpuTemp > 0 ? (win.cpuTemp + "°C") : ""
                percent: win.cpuPct
                valueText: win.cpuPct + "%"
                warnHigh: win.cpuTemp >= 82
              }

              VuMeterRow {
                width: parent.width
                labelText: "RAM"
                subText: win.ramPct + "%"
                percent: win.ramPct
                valueText: win.ramUsedGb + " GB"
              }
            }
          }
        }

        // ---------- FAIXA 2+3: DECK TÁTIL + MIXER RÁPIDO  |  FOCO (POMODORO + TAREFAS) ----------
        Item {
          id: controlBand
          anchors.top: hardwareBand.bottom
          anchors.bottom: rightFooter.top
          anchors.left: parent.left
          anchors.right: parent.right

          Item {
            anchors.fill: parent
            anchors.leftMargin: 42
            anchors.rightMargin: 42
            anchors.topMargin: 22
            anchors.bottomMargin: 20

            // Sub-cabeçalho com seletor contextual [Jogo Ativo] [Deck] [Foco]
            Item {
              id: ctrlTop
              anchors.top: parent.top
              anchors.left: parent.left
              anchors.right: parent.right
              height: 32

              Row {
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8

                PillButton {
                  visible: win.hasGameRightTab
                  label: win.activeMode === "poe2" ? "PoE 2" : "BPB"
                  active: win.rightTab === "game"
                  accentStyle: win.rightTab === "game"
                  implicitHeight: 30
                  onActivated: win.rightTab = "game"
                }
                PillButton {
                  label: "Deck"
                  active: win.rightTab === "deck"
                  implicitHeight: 30
                  onActivated: win.rightTab = "deck"
                }
                PillButton {
                  label: "Foco"
                  active: win.rightTab === "foco"
                  implicitHeight: 30
                  onActivated: win.rightTab = "foco"
                }
              }

              Text {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: {
                  if (win.rightTab === "game") {
                    if (win.activeMode === "poe2") return "Campanha & sessão"
                    if (win.activeMode === "backpack-battles") return "Round, odds & subclasses"
                  }
                  if (win.rightTab === "deck") {
                    return win.audioStreams.length > 0 ? "PipeWire · clique p/ mutar" : "Áudio & captura"
                  }
                  return win.pomoIsBreak ? "Pausa" : "Pomodoro & tarefas"
                }
                color: win.mutedColor
                font.family: win.sansFont
                font.pixelSize: 13
              }
            }

            // ===== ABA JOGO: POE 2 (STATS DE SESSÃO + BÔNUS PERMANENTES DA CAMPANHA) =====
            Item {
              visible: win.rightTab === "game" && win.activeMode === "poe2"
              anchors.top: ctrlTop.bottom
              anchors.topMargin: 16
              anchors.bottom: parent.bottom
              anchors.left: parent.left
              anchors.right: parent.right

              // Faixa passiva de stats da sessão (Client.txt)
              Rectangle {
                id: poeStatsCard
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: 62
                radius: 8
                color: Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.04)
                border.width: 1
                border.color: win.hairlineColor

                Row {
                  anchors.fill: parent
                  anchors.leftMargin: 16
                  anchors.rightMargin: 16

                  Column {
                    width: parent.width / 3
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2
                    Text {
                      textFormat: Text.PlainText
                      text: "MORTES"
                      color: win.mutedColor
                      font.family: win.monoFont
                      font.pixelSize: 10
                    }
                    Text {
                      textFormat: Text.PlainText
                      text: String(win.poe2SessionStats ? win.poe2SessionStats.deaths : 0)
                      color: (win.poe2SessionStats && win.poe2SessionStats.deaths > 0) ? win.warnColor : win.fgColor
                      font.family: win.monoFont
                      font.pixelSize: 20
                      font.weight: Font.DemiBold
                    }
                  }

                  Column {
                    width: parent.width / 3
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2
                    Text {
                      textFormat: Text.PlainText
                      text: "ZONAS (SESSÃO)"
                      color: win.mutedColor
                      font.family: win.monoFont
                      font.pixelSize: 10
                    }
                    Text {
                      textFormat: Text.PlainText
                      text: String(win.poe2SessionStats ? win.poe2SessionStats.zones : 0)
                      color: win.fgColor
                      font.family: win.monoFont
                      font.pixelSize: 20
                      font.weight: Font.DemiBold
                    }
                  }

                  Column {
                    width: parent.width / 3
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2
                    Text {
                      textFormat: Text.PlainText
                      text: "MÉDIA / ZONA"
                      color: win.mutedColor
                      font.family: win.monoFont
                      font.pixelSize: 10
                    }
                    Text {
                      textFormat: Text.PlainText
                      text: win.formatAvgZone(win.poe2SessionStats ? win.poe2SessionStats.avgZoneSec : 0)
                      color: win.accentColor
                      font.family: win.monoFont
                      font.pixelSize: 20
                      font.weight: Font.DemiBold
                    }
                  }
                }
              }

              // Cabeçalho do checklist de bônus permanentes + seletor de atos + Reset 2-cliques
              Column {
                id: poeBonusHeader
                anchors.top: poeStatsCard.bottom
                anchors.topMargin: 14
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: 8

                Item {
                  width: parent.width
                  height: 28

                  Text {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: "Bônus permanentes · " + win.poe2ActBonusDone + "/" + win.poe2FilteredBonuses.length + " (" + win.poe2TotalBonusDone + "/" + win.poe2Bonuses.length + ")"
                    color: win.fgColor
                    font.family: win.sansFont
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                  }

                  PillButton {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    label: win.poe2BonusResetConfirm ? "Confirmar?" : "Resetar"
                    accentStyle: win.poe2BonusResetConfirm
                    implicitHeight: 26
                    onActivated: {
                      if (win.poe2BonusResetConfirm) {
                        win.poe2ResetBonuses()
                      } else {
                        win.poe2BonusResetConfirm = true
                      }
                    }
                  }
                }

                Row {
                  spacing: 6
                  Repeater {
                    model: win.poe2BonusActsMeta
                    PillButton {
                      required property var modelData
                      label: modelData.shortLabel
                      active: win.poe2DisplayedBonusAct === modelData.id
                      implicitHeight: 28
                      onActivated: {
                        win.poe2BonusActFilter = modelData.id
                        win.poe2BonusResetConfirm = false
                      }
                    }
                  }
                }
              }

              // Lista de bônus permanentes do Ato selecionado
              Flickable {
                id: poeBonusScroll
                anchors.top: poeBonusHeader.bottom
                anchors.topMargin: 12
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                contentHeight: poeBonusCol.implicitHeight + 8
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Column {
                  id: poeBonusCol
                  width: poeBonusScroll.width
                  spacing: 8

                  Repeater {
                    model: win.poe2FilteredBonuses
                    Rectangle {
                      required property var modelData
                      width: parent.width
                      height: 54
                      radius: 8
                      color: modelData.done
                        ? Qt.rgba(win.greenColor.r, win.greenColor.g, win.greenColor.b, 0.08)
                        : Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.035)
                      border.width: 1
                      border.color: modelData.done
                        ? Qt.rgba(win.greenColor.r, win.greenColor.g, win.greenColor.b, 0.40)
                        : win.hairlineColor

                      Row {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 12

                        Rectangle {
                          width: 20; height: 20; radius: 5
                          anchors.verticalCenter: parent.verticalCenter
                          color: modelData.done ? win.greenColor : "transparent"
                          border.width: 1.5
                          border.color: modelData.done ? win.greenColor : win.mutedColor

                          Text {
                            visible: modelData.done
                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: "✓"
                            color: win.bgColor
                            font.family: win.monoFont
                            font.pixelSize: 12
                            font.weight: Font.Bold
                          }
                        }

                        Column {
                          width: parent.width - 36
                          anchors.verticalCenter: parent.verticalCenter
                          spacing: 2

                          Text {
                            width: parent.width
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: modelData.reward
                            color: modelData.done ? win.mutedColor : win.fgColor
                            font.family: win.sansFont
                            font.pixelSize: 14
                            font.weight: Font.DemiBold
                            font.strikeout: modelData.done
                          }
                          Text {
                            width: parent.width
                            elide: Text.ElideRight
                            textFormat: Text.PlainText
                            text: modelData.zone + "  ·  " + modelData.boss
                            color: win.mutedColor
                            font.family: win.monoFont
                            font.pixelSize: 11
                          }
                        }
                      }

                      MouseArea {
                        anchors.fill: parent
                        cursorShape: Qt.PointingHandCursor
                        onClicked: win.poe2ToggleBonus(modelData.id)
                      }
                    }
                  }
                }
              }
            }

            // ===== ABA JOGO: BACKPACK BATTLES (ROUND + SHOP ODDS + 5 SUBCLASSES) =====
            Item {
              visible: win.rightTab === "game" && win.activeMode === "backpack-battles"
              anchors.top: ctrlTop.bottom
              anchors.topMargin: 16
              anchors.bottom: parent.bottom
              anchors.left: parent.left
              anchors.right: parent.right

              // Controle de Round + marco
              Rectangle {
                id: bpbRoundCard
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: 80
                radius: 8
                color: win.bpbRound === 8
                  ? Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.14)
                  : Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.04)
                border.width: 1
                border.color: win.bpbRound === 8
                  ? Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.55)
                  : win.hairlineColor

                Column {
                  anchors.fill: parent
                  anchors.leftMargin: 14
                  anchors.rightMargin: 14
                  anchors.topMargin: 10
                  anchors.bottomMargin: 10
                  spacing: 8

                  Item {
                    width: parent.width
                    height: 32

                    Row {
                      anchors.left: parent.left
                      anchors.verticalCenter: parent.verticalCenter
                      spacing: 8

                      PillButton {
                        label: "−"
                        implicitHeight: 30
                        onActivated: win.bpbStepRound("prev")
                      }
                      Text {
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        text: "Round " + win.bpbRound
                        color: win.fgColor
                        font.family: win.monoFont
                        font.pixelSize: 20
                        font.weight: Font.DemiBold
                      }
                      PillButton {
                        label: "+"
                        accentStyle: true
                        implicitHeight: 30
                        onActivated: win.bpbStepRound("next")
                      }
                    }

                    PillButton {
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      label: win.bpbResetConfirm ? "Confirmar?" : "Nova Run"
                      accentStyle: win.bpbResetConfirm
                      implicitHeight: 28
                      onActivated: {
                        if (win.bpbResetConfirm) {
                          win.bpbStepRound("reset")
                        } else {
                          win.bpbResetConfirm = true
                        }
                      }
                    }
                  }

                  Text {
                    width: parent.width
                    elide: Text.ElideRight
                    textFormat: Text.PlainText
                    text: win.bpbRoundMilestoneText
                    color: win.bpbRound === 8 ? win.accentColor : win.mutedColor
                    font.family: win.monoFont
                    font.pixelSize: 12
                    font.weight: win.bpbRound === 8 ? Font.DemiBold : Font.Normal
                  }
                }
              }

              // Tabela compacta de Shop Odds (destaca a faixa do Round atual)
              Column {
                id: bpbRightOdds
                anchors.top: bpbRoundCard.bottom
                anchors.topMargin: 12
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: 4

                Item {
                  width: parent.width
                  height: 18
                  Text {
                    anchors.left: parent.left
                    textFormat: Text.PlainText
                    text: "Shop Odds (C / R / E / L / G)"
                    color: win.mutedColor
                    font.family: win.sansFont
                    font.pixelSize: 12
                  }
                }

                Repeater {
                  model: win.bpbShopOdds
                  Rectangle {
                    required property var modelData
                    readonly property bool isCur: win.bpbOddsRowActive(modelData.r)
                    width: parent.width
                    height: 24
                    radius: 5
                    color: isCur
                      ? Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.16)
                      : "transparent"
                    border.width: isCur ? 1 : 0
                    border.color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.50)

                    Row {
                      anchors.fill: parent
                      anchors.leftMargin: 8
                      anchors.rightMargin: 8

                      Text { width: 66; anchors.verticalCenter: parent.verticalCenter; textFormat: Text.PlainText; text: modelData.r; color: isCur ? win.fgColor : win.mutedColor; font.family: win.monoFont; font.pixelSize: 12; font.weight: isCur ? Font.DemiBold : Font.Medium }
                      Text { width: (parent.width - 66) / 5; anchors.verticalCenter: parent.verticalCenter; textFormat: Text.PlainText; text: "C " + modelData.c; color: win.mutedColor; font.family: win.monoFont; font.pixelSize: 11 }
                      Text { width: (parent.width - 66) / 5; anchors.verticalCenter: parent.verticalCenter; textFormat: Text.PlainText; text: "R " + modelData.ra; color: win.mutedColor; font.family: win.monoFont; font.pixelSize: 11 }
                      Text { width: (parent.width - 66) / 5; anchors.verticalCenter: parent.verticalCenter; textFormat: Text.PlainText; text: "E " + modelData.e; color: win.fgColor; font.family: win.monoFont; font.pixelSize: 11 }
                      Text { width: (parent.width - 66) / 5; anchors.verticalCenter: parent.verticalCenter; textFormat: Text.PlainText; text: "L " + modelData.l; color: win.accentColor; font.family: win.monoFont; font.pixelSize: 11 }
                      Text { width: (parent.width - 66) / 5; anchors.verticalCenter: parent.verticalCenter; textFormat: Text.PlainText; text: "G " + modelData.g; color: win.fgColor; font.family: win.monoFont; font.pixelSize: 11; font.weight: Font.DemiBold }
                    }
                  }
                }
              }

              // 5 Subclasses de Round 8 da classe selecionada (ou seletor rápido se "Geral")
              Column {
                id: bpbSubHeader
                anchors.top: bpbRightOdds.bottom
                anchors.topMargin: 12
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: 6

                Rectangle { width: parent.width; height: 1; color: win.hairlineColor }

                Text {
                  textFormat: Text.PlainText
                  text: win.bpbSelectedClass === "Geral"
                    ? "Subclasses (Round 8) · escolha sua classe"
                    : ("Subclasses (Round 8) · " + win.bpbSelectedClass)
                  color: win.fgColor
                  font.family: win.sansFont
                  font.pixelSize: 13
                  font.weight: Font.DemiBold
                }
              }

              // Seletor rápido 2x3 quando classe está em "Geral"
              Grid {
                visible: win.bpbSelectedClass === "Geral"
                anchors.top: bpbSubHeader.bottom
                anchors.topMargin: 10
                anchors.left: parent.left
                anchors.right: parent.right
                columns: 3
                columnSpacing: 8
                rowSpacing: 8

                Repeater {
                  model: win.bpbPlayableClasses
                  PillButton {
                    required property string modelData
                    width: (parent.width - 16) / 3
                    label: modelData
                    implicitHeight: 38
                    onActivated: win.bpbSelectedClass = modelData
                  }
                }
              }

              // Lista das 5 subclasses da classe selecionada
              Flickable {
                id: bpbSubScroll
                visible: win.bpbSelectedClass !== "Geral"
                anchors.top: bpbSubHeader.bottom
                anchors.topMargin: 8
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                contentHeight: bpbSubCol.implicitHeight + 6
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Column {
                  id: bpbSubCol
                  width: bpbSubScroll.width
                  spacing: 6

                  Repeater {
                    model: win.bpbCurrentSubclasses
                    Rectangle {
                      required property var modelData
                      width: parent.width
                      height: 46
                      radius: 7
                      color: Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.035)
                      border.width: 1
                      border.color: win.hairlineColor

                      Column {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        anchors.topMargin: 6
                        anchors.bottomMargin: 6
                        spacing: 2

                        Item {
                          width: parent.width
                          height: 17
                          Text {
                            anchors.left: parent.left
                            anchors.verticalCenter: parent.verticalCenter
                            textFormat: Text.PlainText
                            text: modelData.name
                            color: win.fgColor
                            font.family: win.sansFont
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                          }
                          Text {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            textFormat: Text.PlainText
                            text: modelData.tag
                            color: win.accentColor
                            font.family: win.monoFont
                            font.pixelSize: 10
                          }
                        }

                        Text {
                          width: parent.width
                          elide: Text.ElideRight
                          textFormat: Text.PlainText
                          text: modelData.fx
                          color: win.mutedColor
                          font.family: win.sansFont
                          font.pixelSize: 11
                        }
                      }
                    }
                  }
                }
              }
            }

            // ===== ABA DECK: MIXER PIPEWIRE + 6 TECLAS TÁTEIS (2x3) =====
            Item {
              visible: win.rightTab === "deck"
              anchors.top: ctrlTop.bottom
              anchors.topMargin: 18
              anchors.bottom: parent.bottom
              anchors.left: parent.left
              anchors.right: parent.right

              // Mixer Rápido (Volume Geral + até 2–3 streams ativos)
              Column {
                id: mixerCol
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: 10

                MixerFaderRow {
                  width: parent.width
                  isMaster: true
                  label: "Geral"
                  volume: win.sinkVol
                  muted: win.sinkMuted
                }

                Repeater {
                  model: win.audioStreams
                  MixerFaderRow {
                    required property var modelData
                    width: parent.width
                    isMaster: false
                    streamId: Number(modelData.id) || 0
                    label: String(modelData.name || "App")
                    volume: Math.max(0, Math.min(100, Number(modelData.vol) || 0))
                    muted: !!modelData.muted
                  }
                }
              }

              Rectangle {
                id: deckMidSep
                anchors.bottom: deckGrid.top
                anchors.bottomMargin: 22
                anchors.left: parent.left
                anchors.right: parent.right
                height: 1
                color: win.hairlineColor
              }

              // Grade 2x3 de teclas físicas monocromáticas
              Grid {
                id: deckGrid
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                columns: 3
                rows: 2
                columnSpacing: 12
                rowSpacing: 12

                readonly property int keyW: Math.floor((width - 24) / 3)
                readonly property int keyH: 98

                DeckKey {
                  width: deckGrid.keyW; height: deckGrid.keyH
                  title: "Mic"
                  subtitle: win.micMuted ? "Mudo" : "Ativo"
                  alert: win.micMuted
                  onActivated: win.runDeckAction(["mic-toggle"])
                }
                DeckKey {
                  width: deckGrid.keyW; height: deckGrid.keyH
                  title: "Som"
                  subtitle: win.sinkMuted ? "Mudo" : (win.sinkVol + "%")
                  alert: win.sinkMuted
                  onActivated: win.runDeckAction(["sink-mute"])
                }
                DeckKey {
                  width: deckGrid.keyW; height: deckGrid.keyH
                  title: "Saída"
                  subtitle: win.sinkLabel
                  onActivated: win.runDeckAction(["sink-switch"])
                }
                DeckKey {
                  width: deckGrid.keyW; height: deckGrid.keyH
                  title: "DND"
                  subtitle: win.dndActive ? "Silenciado" : "Normal"
                  active: win.dndActive
                  onActivated: win.runDeckAction(["dnd-toggle"])
                }
                DeckKey {
                  width: deckGrid.keyW; height: deckGrid.keyH
                  title: "Print"
                  subtitle: "HDMI-A-1"
                  onActivated: win.runDeckAction(["screenshot"])
                }
                DeckKey {
                  width: deckGrid.keyW; height: deckGrid.keyH
                  title: "Gravar"
                  subtitle: win.isRecording ? "Gravando..." : "Tela + áudio"
                  alert: win.isRecording
                  onActivated: win.runDeckAction(["record-toggle"])
                }
              }
            }

            // ===== ABA FOCO: POMODORO TÁTIL + TAREFAS (tasks.md) =====
            Item {
              visible: win.rightTab === "foco"
              anchors.top: ctrlTop.bottom
              anchors.topMargin: 18
              anchors.bottom: parent.bottom
              anchors.left: parent.left
              anchors.right: parent.right

              // Pomodoro Instrument
              Column {
                id: pomoBox
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: 14

                Item {
                  width: parent.width
                  height: 76

                  Text {
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: win.pomoText
                    color: win.pomoRunning ? win.fgColor : win.mutedColor
                    font.family: win.monoFont
                    font.pixelSize: 58
                    font.weight: Font.Light
                  }

                  Column {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8
                    Row {
                      anchors.right: parent.right
                      spacing: 6
                      PillButton {
                        label: "25/5"
                        active: win.pomoWorkMin === 25
                        implicitHeight: 28
                        onActivated: win.setPomoPreset(25, 5)
                      }
                      PillButton {
                        label: "50/10"
                        active: win.pomoWorkMin === 50
                        implicitHeight: 28
                        onActivated: win.setPomoPreset(50, 10)
                      }
                    }
                    Row {
                      anchors.right: parent.right
                      spacing: 6
                      PillButton {
                        label: win.pomoRunning ? "Pausar" : "Iniciar"
                        accentStyle: true
                        implicitHeight: 32
                        onActivated: win.pomoRunning = !win.pomoRunning
                      }
                      PillButton {
                        label: "Reset"
                        implicitHeight: 32
                        onActivated: win.resetPomo()
                      }
                    }
                  }
                }

                Rectangle {
                  width: parent.width
                  height: 5
                  radius: 3
                  color: win.trackColor
                  Rectangle {
                    width: parent.width * Math.max(0, Math.min(1, 1.0 - (win.pomoSecLeft / Math.max(1, win.pomoTotalSec))))
                    height: parent.height
                    radius: 3
                    color: win.pomoIsBreak ? win.greenColor : win.accentColor
                    Behavior on width { NumberAnimation { duration: Style.duration(220) } }
                  }
                }
              }

              Rectangle {
                id: focoSep
                anchors.top: pomoBox.bottom
                anchors.topMargin: 24
                anchors.left: parent.left
                anchors.right: parent.right
                height: 1
                color: win.hairlineColor
              }

              // Checklist de Tarefas (notes/tasks.md)
              Column {
                anchors.top: focoSep.bottom
                anchors.topMargin: 18
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                spacing: 10

                Text {
                  textFormat: Text.PlainText
                  text: "Tarefas do dia (toque para concluir)"
                  color: win.mutedColor
                  font.family: win.sansFont
                  font.pixelSize: 13
                }

                Repeater {
                  model: win.focusTasks
                  Rectangle {
                    required property var modelData
                    width: parent.width
                    height: 46
                    radius: 8
                    color: Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, modelData.done ? 0.02 : 0.045)
                    border.width: 1
                    border.color: win.hairlineColor

                    Row {
                      anchors.fill: parent
                      anchors.leftMargin: 14
                      anchors.rightMargin: 14
                      spacing: 12

                      Rectangle {
                        width: 18; height: 18; radius: 5
                        anchors.verticalCenter: parent.verticalCenter
                        color: modelData.done ? win.accentColor : "transparent"
                        border.width: 1.5
                        border.color: modelData.done ? win.accentColor : win.mutedColor
                      }
                      Text {
                        width: parent.width - 36
                        anchors.verticalCenter: parent.verticalCenter
                        elide: Text.ElideRight
                        textFormat: Text.PlainText
                        text: modelData.text
                        color: modelData.done ? win.mutedColor : win.fgColor
                        font.family: win.sansFont
                        font.pixelSize: 15
                        font.strikeout: modelData.done
                      }
                    }

                    MouseArea {
                      anchors.fill: parent
                      cursorShape: Qt.PointingHandCursor
                      onClicked: win.runDeckAction(["task-toggle", modelData.line])
                    }
                  }
                }
              }
            }
          }
        }

        // ---------- RODAPÉ DIREITO (SEMPRE: MÚSICA COMPACTA + ANÉIS DE COTA IA) ----------
        Item {
          id: rightFooter
          anchors.bottom: parent.bottom
          anchors.bottomMargin: stage.footerMargin
          anchors.left: parent.left
          anchors.leftMargin: 42
          anchors.right: parent.right
          anchors.rightMargin: 42
          height: stage.footerH

          Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: 1
            color: win.hairlineColor
          }

          // Esquerda do rodapé direito: Mini-player MPRIS
          Item {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: quotaRingsRow.left
            anchors.rightMargin: 18
            height: 58

            // Mini capa — 1 toque abre/recolhe o Now Playing expandido (Hero Idle)
            Rectangle {
              id: miniCover
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              width: 48; height: 48; radius: 8
              color: Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.06)
              border.width: 1
              border.color: {
                if (miniCoverMa.pressed) return Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.75)
                if (win.canExpandNowPlaying && miniCoverMa.containsMouse) return Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.5)
                if (win.nowPlayingExpanded) return Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.34)
                return win.hairlineColor
              }
              clip: true

              Behavior on border.color { ColorAnimation { duration: Style.duration(120) } }

              Image {
                id: miniCoverImg
                anchors.fill: parent
                source: win.mediaArtUrl
                fillMode: Image.PreserveAspectCrop
                asynchronous: true
                visible: win.mediaArtUrl.length > 0 && status === Image.Ready
              }

              Rectangle {
                visible: !miniCoverImg.visible
                width: 24; height: 24; radius: 12
                anchors.centerIn: parent
                color: "transparent"
                border.width: 1.5
                border.color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.65)
                Rectangle {
                  width: 6; height: 6; radius: 3
                  anchors.centerIn: parent
                  color: win.accentColor
                }
              }

              // Affordance discreta: chevron (˄ expande / ˅ recolhe) no canto inferior direito
              Rectangle {
                visible: win.canExpandNowPlaying
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.rightMargin: 4
                anchors.bottomMargin: 4
                width: 15; height: 15; radius: 7.5
                color: Qt.rgba(win.bgColor.r, win.bgColor.g, win.bgColor.b, 0.92)
                border.width: 1
                border.color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.6)

                Canvas {
                  id: miniChevron
                  anchors.fill: parent
                  onPaint: {
                    var ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)
                    var cx = width / 2
                    var cy = height / 2
                    var up = !win.nowPlayingExpanded
                    ctx.beginPath()
                    ctx.moveTo(cx - 3.5, up ? cy + 1.5 : cy - 1.5)
                    ctx.lineTo(cx, up ? cy - 2 : cy + 2)
                    ctx.lineTo(cx + 3.5, up ? cy + 1.5 : cy - 1.5)
                    ctx.lineWidth = 1.4
                    ctx.lineCap = "round"
                    ctx.lineJoin = "round"
                    ctx.strokeStyle = Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.95)
                    ctx.stroke()
                  }
                  Component.onCompleted: requestPaint()
                }
                Connections {
                  target: win
                  function onNowPlayingExpandedChanged() { miniChevron.requestPaint() }
                  function onAccentColorChanged() { miniChevron.requestPaint() }
                }
              }

              MouseArea {
                id: miniCoverMa
                anchors.fill: parent
                anchors.margins: -6   // alvo de toque 60x60 sem alterar o visual de 48x48
                hoverEnabled: true
                cursorShape: win.canExpandNowPlaying ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: if (win.canExpandNowPlaying) win.nowPlayingExpanded = !win.nowPlayingExpanded
              }
            }

            // Título + Artista
            Column {
              anchors.left: miniCover.right
              anchors.leftMargin: 12
              anchors.right: miniBtns.left
              anchors.rightMargin: 10
              anchors.verticalCenter: parent.verticalCenter
              spacing: 2

              Text {
                width: parent.width
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: win.hasMedia ? win.mediaTitle : "Silêncio"
                color: win.hasMedia ? win.fgColor : win.mutedColor
                font.family: win.sansFont
                font.pixelSize: 16
                font.weight: Font.Medium
              }
              Text {
                width: parent.width
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: win.hasMedia ? win.mediaArtist : "Nenhum player ativo"
                color: win.mutedColor
                font.family: win.sansFont
                font.pixelSize: 13
              }
            }

            // Controles compactos
            Row {
              id: miniBtns
              visible: win.hasMedia
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: 4

              MiniMediaBtn {
                kind: "prev"
                anchors.verticalCenter: parent.verticalCenter
                onActivated: if (win.activePlayer && win.activePlayer.canGoPrevious) win.activePlayer.previous()
              }
              MiniMediaBtn {
                kind: win.isPlaying ? "pause" : "play"
                primary: true
                anchors.verticalCenter: parent.verticalCenter
                onActivated: if (win.activePlayer && win.activePlayer.canTogglePlaying) win.activePlayer.togglePlaying()
              }
              MiniMediaBtn {
                kind: "next"
                anchors.verticalCenter: parent.verticalCenter
                onActivated: if (win.activePlayer && win.activePlayer.canGoNext) win.activePlayer.next()
              }
            }
          }

          // Direita do rodapé direito: 2 Anéis circulares de Cota IA (Gemini & Z.AI) — toque abre o cartão
          Row {
            id: quotaRingsRow
            anchors.bottom: parent.bottom
            anchors.bottomMargin: 2
            anchors.right: parent.right
            spacing: 14

            CircularQuotaGauge {
              tag: "G"
              percent: win.geminiPct
              ready: win.geminiReady
              activeColor: win.accentColor
              highlighted: win.selectedQuotaId === "agy"
              onActivated: win.toggleQuota("agy")
            }
            CircularQuotaGauge {
              tag: "Z"
              percent: win.zaiPct
              ready: win.zaiReady
              activeColor: win.greenColor
              highlighted: win.selectedQuotaId === "zai"
              onActivated: win.toggleQuota("zai")
            }
          }
        }
      }

      // ===== CARTÃO FLUTUANTE DE DETALHES DE COTA (toque em G/Z; toque fora ou 10s fecha) =====
      // Toque em qualquer área fora do cartão fecha (inclui o próprio anel, que fica sob este scrim).
      MouseArea {
        id: quotaScrim
        visible: win.selectedQuotaId !== ""
        anchors.fill: parent
        z: 44
        cursorShape: Qt.ArrowCursor
        onClicked: win.selectedQuotaId = ""
      }

      Rectangle {
        id: quotaCard
        readonly property var detail: win.quotaUsageFor(win.selectedQuotaId)
        readonly property color brand: win.selectedQuotaId === "agy" ? win.accentColor : win.greenColor
        readonly property bool shown: win.selectedQuotaId !== "" && detail !== null && detail.ready === true
        z: 45
        visible: shown || opacity > 0.001
        enabled: shown
        opacity: shown ? 1 : 0
        scale: shown ? 1 : 0.97
        transformOrigin: Item.BottomRight
        anchors.right: parent.right
        anchors.rightMargin: 42
        anchors.bottom: parent.bottom
        anchors.bottomMargin: stage.footerMargin + 2 + 54 + 14
        width: 340
        height: quotaBody.implicitHeight + 36
        radius: 14
        color: win.surfaceColor
        border.width: 1
        border.color: Qt.rgba(win.fgColor.r, win.fgColor.g, win.fgColor.b, 0.16)

        Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
        Behavior on scale { NumberAnimation { duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut } }

        // Sombra suave em degraus
        Rectangle { anchors.fill: parent; anchors.margins: -14; radius: 28; color: Qt.rgba(0, 0, 0, 0.12) }
        Rectangle { anchors.fill: parent; anchors.margins: -8; radius: 21; color: Qt.rgba(0, 0, 0, 0.16) }
        Rectangle { anchors.fill: parent; anchors.margins: -3; radius: 17; color: Qt.rgba(0, 0, 0, 0.22) }

        // Engole toques no corpo do cartão (não deixa passar para o scrim de fechamento)
        MouseArea { anchors.fill: parent }

        Column {
          id: quotaBody
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          anchors.margins: 18
          spacing: 12

          // Provedor + tier + uso da janela principal
          Item {
            width: parent.width
            height: 30

            Row {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              spacing: 9

              Rectangle {
                width: 10; height: 10; radius: 5
                anchors.verticalCenter: parent.verticalCenter
                color: quotaCard.brand
              }
              Text {
                anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: quotaCard.detail ? quotaCard.detail.name : ""
                color: win.fgColor
                font.family: win.sansFont
                font.pixelSize: 17
                font.weight: Font.DemiBold
              }
              Rectangle {
                visible: quotaCard.detail !== null && quotaCard.detail.tierLabel.length > 0
                width: quotaTierText.implicitWidth + 12
                height: 20
                radius: 5
                anchors.verticalCenter: parent.verticalCenter
                color: Qt.rgba(quotaCard.brand.r, quotaCard.brand.g, quotaCard.brand.b, 0.16)
                border.width: 1
                border.color: Qt.rgba(quotaCard.brand.r, quotaCard.brand.g, quotaCard.brand.b, 0.45)
                Text {
                  id: quotaTierText
                  anchors.centerIn: parent
                  textFormat: Text.PlainText
                  text: quotaCard.detail ? quotaCard.detail.tierLabel : ""
                  color: win.fgColor
                  font.family: win.monoFont
                  font.pixelSize: 11
                }
              }
            }
            Text {
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: quotaCard.detail ? (quotaCard.detail.pct + "% em uso") : ""
              color: win.mutedColor
              font.family: win.monoFont
              font.pixelSize: 13
            }
          }

          Rectangle { width: parent.width; height: 1; color: win.hairlineColor }

          // Uma linha por janela de cota: barra fina, % e contagem regressiva ("em 4h 30m")
          Repeater {
            model: quotaCard.detail ? quotaCard.detail.limits : []
            Column {
              required property var modelData
              width: parent.width
              spacing: 7

              Item {
                width: parent.width
                height: 18

                Text {
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  width: parent.width - 48
                  elide: Text.ElideRight
                  textFormat: Text.PlainText
                  text: modelData.title
                  color: win.fgColor
                  font.family: win.sansFont
                  font.pixelSize: 13
                  font.weight: Font.Medium
                }
                Text {
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: modelData.percent + "%"
                  color: modelData.percent >= 80 ? win.warnColor : win.fgColor
                  font.family: win.monoFont
                  font.pixelSize: 13
                  font.weight: Font.DemiBold
                }
              }
              Item {
                width: parent.width
                height: 14

                Rectangle {
                  anchors.left: parent.left
                  anchors.right: quotaResetText.left
                  anchors.rightMargin: 10
                  anchors.verticalCenter: parent.verticalCenter
                  height: 4
                  radius: 2
                  color: win.trackColor

                  Rectangle {
                    width: parent.width * (Math.max(0, Math.min(100, modelData.percent)) / 100.0)
                    height: 4
                    radius: 2
                    color: modelData.percent >= 80 ? win.warnColor : quotaCard.brand
                    Behavior on width { NumberAnimation { duration: Style.duration(240); easing.type: Easing.OutCubic } }
                  }
                }
                Text {
                  id: quotaResetText
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  textFormat: Text.PlainText
                  text: win.quotaNowMs > 0 ? win.fmtResetIn(modelData.resetsMs - win.quotaNowMs) : ""
                  color: win.mutedColor
                  font.family: win.monoFont
                  font.pixelSize: 11
                }
              }
            }
          }

          Rectangle { width: parent.width; height: 1; color: win.hairlineColor }

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: quotaCard.detail
                  ? ("Hoje " + quotaCard.detail.todayPrompts + " · total " + quotaCard.detail.totalPrompts + " prompts")
                  : ""
            color: win.mutedColor
            font.family: win.monoFont
            font.pixelSize: 12
          }
        }
      }
    }

    // Escurecimento noturno em todo o palco: SEM MouseArea, todos os toques passam direto.
    Rectangle {
      anchors.fill: parent
      z: 90
      color: "#000000"
      opacity: win.nightDimActive ? 0.34 : 0
      visible: win.nightDimActive || opacity > 0.001
      Behavior on opacity { NumberAnimation { duration: Style.duration(260) } }
    }
  }
}
