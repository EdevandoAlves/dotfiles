-- Keep only your personal keybinding overrides here. Add new bindings with
-- o.bind or replace defaults with o.rebind.

-- See current bindings and descriptions:
--   omarchy menu keybindings --print

-- To disable every Omarchy default binding, set this in
-- ~/.config/hypr/hyprland.lua before require("default.hypr.omarchy"), then add
-- only the bindings you want below:
--   omarchy_default_bindings = false

-- To disable all preinstalled app/webapp bindings, set:
--   omarchy_preinstalled_bindings = false

-- Add a new binding.
-- o.bind("SUPER + SHIFT + R", "SSH", "alacritty -e ssh your-server")

-- Change an existing binding. o.rebind takes the same arguments as o.bind.
-- This example replaces the default file manager with Flea.
-- o.rebind("SUPER + SHIFT + F", "File manager", { launch = "flea" })

-- Disable a default binding without replacing it.
-- hl.unbind("SUPER + SHIFT + B")

-- Logitech MX Keys examples:
-- o.bind("SUPER + H", nil, "voxtype record toggle")
-- o.bind("SUPER + PERIOD", nil, { panel = "omarchy.emojis" })
--
-- Directional focus, vim-style (replaces defaults: SUPER+J togglesplit,
-- SUPER+K keybindings menu, SUPER+L workspace layout cycle).
o.rebind("SUPER + H", "Focus on left window", hl.dsp.focus({ direction = "l" }))
o.rebind("SUPER + J", "Focus on below window", hl.dsp.focus({ direction = "d" }))
o.rebind("SUPER + K", "Focus on above window", hl.dsp.focus({ direction = "u" }))
o.rebind("SUPER + L", "Focus on right window", hl.dsp.focus({ direction = "r" }))

-- Move window directionally (same swap behavior as SUPER + SHIFT + arrows).
o.bind("SUPER + SHIFT + H", "Swap window to the left", hl.dsp.window.swap({ direction = "l" }))
o.bind("SUPER + SHIFT + J", "Swap window down", hl.dsp.window.swap({ direction = "d" }))
o.bind("SUPER + SHIFT + K", "Swap window up", hl.dsp.window.swap({ direction = "u" }))
o.bind("SUPER + SHIFT + L", "Swap window to the right", hl.dsp.window.swap({ direction = "r" }))

-- Move window / workspace to another monitor, vim-style (same as arrows).
o.bind("SUPER + SHIFT + CTRL + H", "Move window to left monitor", o.workspaces.move_window_to_monitor("l"))
o.bind("SUPER + SHIFT + CTRL + J", "Move window to down monitor", o.workspaces.move_window_to_monitor("d"))
o.bind("SUPER + SHIFT + CTRL + K", "Move window to up monitor", o.workspaces.move_window_to_monitor("u"))
o.bind("SUPER + SHIFT + CTRL + L", "Move window to right monitor", o.workspaces.move_window_to_monitor("r"))

o.bind("SUPER + SHIFT + ALT + H", "Move workspace to left monitor", o.workspaces.move_to_monitor("l"))
o.bind("SUPER + SHIFT + ALT + J", "Move workspace to down monitor", o.workspaces.move_to_monitor("d"))
o.bind("SUPER + SHIFT + ALT + K", "Move workspace to up monitor", o.workspaces.move_to_monitor("u"))
o.bind("SUPER + SHIFT + ALT + L", "Move workspace to right monitor", o.workspaces.move_to_monitor("r"))

-- Bitwarden desktop (verified: Exec=bitwarden-desktop in bitwarden.desktop).
o.rebind("SUPER + SHIFT + SLASH", "Bitwarden", { launch = "bitwarden-desktop" })

-- Salvar clip de jogo (replay buffer do gpu-screen-recorder, últimos 60s).
o.rebind("SUPER + SLASH", "Salvar clip de jogo (últimos 60s)", "gsr-clip.sh")

-- Iniciar/parar gravação de sessão (o replay buffer continua ativo).
o.rebind("SUPER + COMMA", "Iniciar/parar gravação", "gsr-record.sh")

-- Screenshot da tela cheia (salvo em /data/midia/fotos/screenshots).
o.bind("SUPER + PERIOD", "Screenshot (tela cheia)", "omarchy capture screenshot fullscreen save")

-- Popup de atalhos em SUPER + ; (SUPER + C volta a ser o universal copy padrão).
-- Usa o wrapper omarchy-menu-shortcuts: além dos binds do Hyprland, injeta o
-- cheat sheet de atalhos internos dos apps (Folio, Tridactyl, Omawrite,
-- Readest...). Digite o nome do app para filtrar tudo dele. As linhas de app
-- vêm de ~/.config/omarchy/extensions/app-shortcuts.tsv.
o.rebind("SUPER + semicolon", "Atalhos de teclado + apps", "omarchy-menu-shortcuts")

-- ZapFast (WhatsApp nativo) em SUPER + SHIFT + G.
o.rebind("SUPER + SHIFT + G", "WhatsApp (ZapFast)", { launch = "zapfast-x11", focus = "^zapfast$" })

-- Limusic (YouTube Music nativo) em SUPER + SHIFT + M.
o.rebind("SUPER + SHIFT + M", "Music (Limusic)", { launch = "limusic-app", focus = "^limusic-app$" })

-- Signal herda o atalho que era do WhatsApp Web (que agora é o ZapFast).
o.rebind("SUPER + SHIFT + ALT + G", "Signal", { omarchy = "signal" })

-- ── Omacast ─────────────────────────────────────────────────────────────────
-- Launcher omacast (plugin typecraft.omacast) no lugar do launcher do Omacale:
-- SUPER + A substitui o "Selecionar tudo" do Omarchy (e o launcher do Omacale).
-- submap_universal mantém o bind ativo enquanto o omacast está aberto; o submap
-- "omacast" é o que faz Super+J/K navegarem nos resultados com o launcher aberto.
o.rebind("SUPER + A", "omacast launcher", hl.dsp.global("omacast:toggle"), { submap_universal = true })
hl.define_submap("omacast", function()
  hl.bind("SUPER + F24", hl.dsp.no_op()) -- a submap precisa de um bind para existir
end)
-- Blur atrás do launcher quando os Glassy Windows estiverem ativos.
hl.layer_rule({ match = { namespace = "^omacast$" }, blur = true, ignore_alpha = 0.3 })

-- ── Omacale ─────────────────────────────────────────────────────────────────
-- Drawers, painéis e foco da barra do shell Omacale (plugin omacale.bar).
-- O launcher dele (antes em SUPER + A) foi desativado em favor do omacast;
-- os demais atalhos continuam livres.
o.bind("SUPER + D", "Omacale dashboard", "omarchy-shell omacale dashboard")
o.bind("SUPER + N", "Omacale notifications sidebar", "omarchy-shell omacale sidebar")
o.bind("SUPER + U", "Omacale quick toggles", "omarchy-shell omacale utilities")
o.bind("SUPER + SHIFT + ESCAPE", "Omacale session menu", "omarchy-shell omacale session")
-- Settings em SUPER + CTRL + I (SUPER + SHIFT + I troca o idioma de entrada).
o.bind("SUPER + CTRL + I", "Omacale settings", "omarchy-shell omacale settings")
o.bind("SUPER + ALT + D", "Omacale media", "omarchy-shell omacale dashboardTab media")
o.bind("SUPER + ALT + P", "Omacale performance", "omarchy-shell omacale dashboardTab performance")
-- Foco da barra: j/k/setas andam, Enter/Space acionam, 1..9 trocam de workspace.
o.bind("SUPER + CTRL + code:19", "Omacale bar focus", "omarchy-shell omacale barFocus")

-- ── Files (folio) ───────────────────────────────────────────────────────────
-- O folio é o futuro file manager padrão do Omarchy (substitui o Nautilus na
-- próxima release). Até lá ele fica como padrão aqui, com o Nautilus instalado
-- de reserva. SUPER + ALT + SHIFT + F abre no diretório do terminal focado.
-- Descrições levam o nome do app pra poder filtrar digitando "folio" no menu.
o.rebind("SUPER + SHIFT + F", "Arquivos (Folio)", { launch = "folio" })
o.rebind("SUPER + ALT + SHIFT + F", "Arquivos (Folio) na pasta atual", 'setsid uwsm-app -- folio "$(omarchy-cmd-terminal-cwd)"')

-- Readest (leitor de e-books, Flatpak) em SUPER + SHIFT + D.
o.bind("SUPER + SHIFT + D", "Readest (livros)", { launch = "flatpak run com.bilingify.readest", focus = "^readest$" })

-- ── Nomes de atalhos com o nome do app ─────────────────────────────────────
-- Só troca a descrição; a ação é idêntica à padrão do Omarchy. Assim digitar
-- "firefox" ou "hey" no menu de atalhos (Super+;) filtra tudo do app.
o.rebind("SUPER + SHIFT + RETURN", "Navegador (Firefox)", { omarchy = "browser" })
o.rebind("SUPER + SHIFT + B", "Navegador (Firefox)", { omarchy = "browser" })
o.rebind("SUPER + SHIFT + ALT + B", "Navegador privado (Firefox)", { omarchy = "browser --private" })
o.rebind("SUPER + SHIFT + E", "E-mail (HEY)", { webapp = "https://app.hey.com" })
o.rebind("SUPER + SHIFT + ALT + E", "Novo e-mail (HEY)", { webapp = "https://app.hey.com/messages/new?display=standalone&new_window=true" })
o.rebind("SUPER + SHIFT + C", "Calendário (HEY)", { webapp = "https://app.hey.com/calendar/weeks/" })

-- Copia o snippet de recrutador para o clipboard (fallback quando a injeção
-- de texto longo do SnipExpand falha). Cole com Super+V.
o.bind("SUPER + SHIFT + R", "Copiar mensagem de recrutador", "snippet-copy ';recruiter'")

-- PiP manual (float + 640x360 no canto inferior direito + pin) e pin puro.
o.bind("SUPER + P", "PiP manual (float + pin no canto)", "hypr-pip-toggle")
o.bind("SUPER + ALT + T", "Fixar janela em todos os workspaces (pin)", "hypr-pip-toggle --pin-only")
