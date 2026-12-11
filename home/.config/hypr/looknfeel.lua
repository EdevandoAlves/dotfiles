-- Change the default Omarchy look'n'feel.

-- Omacale: moldura neutra em vez do verde do tema. A cor vem do
-- general:col.active_border, que o tema define antes deste arquivo.
hl.config({
  general = {
    col = {
      active_border = "rgba(d5e0dd33)",
    },
  },
})

-- Gaming: allow tearing for fullscreen games (low latency, non-VRR monitor).
-- Pair with VSync OFF in-game + fps cap ~72 (below 75Hz) for consistent frametime.
hl.config({
  general = {
    allow_tearing = true,
  },
})

-- PiP automático (canto inferior direito, 640x360, pinado, sem roubar foco):
-- mpv aberto via Tridactyl (,m / ;m -> mpv-pip) e Picture-in-Picture do Firefox.
local pip_rules = {
  float = true,
  pin = true,
  size = { 640, 360 },
  keep_aspect_ratio = true,
  border_size = 0,
  no_initial_focus = true,
  move = { "(monitor_w-window_w-24)", "(monitor_h-window_h-24)" },
}
o.window({ class = "^mpv-pip$" }, pip_rules)
o.window({ title = "^(Picture.?in.?[Pp]icture|Imagem em imagem)$" }, pip_rules)

-- Opt another application in to Omarchy's standard transparency.
-- Find its class with: hyprctl clients
-- o.transparent_window("my-app")
-- o.transparent_window("my-app", "0.9 0.85") -- Custom active/inactive opacity.

-- https://wiki.hypr.land/Configuring/Basics/Variables/#general
-- hl.config({
--   general = {
--     -- No gaps between windows or borders.
--     gaps_in = 0,
--     gaps_out = 0,
--     border_size = 0,
--
--     -- Change to niri-like side-scrolling layout.
--     layout = "scrolling",
--   },
-- })

-- https://wiki.hypr.land/Configuring/Basics/Variables/#decoration
-- hl.config({
--   decoration = {
--     -- Use round window corners.
--     rounding = 8,
--
--     -- Dim unfocused windows (0.0 = no dim, 1.0 = fully dimmed).
--     dim_inactive = true,
--     dim_strength = 0.15,
--   },
-- })

-- https://wiki.hypr.land/Configuring/Basics/Variables/#animations
-- hl.config({
--   animations = {
--     -- Disable all animations.
--     enabled = false,
--   },
-- })

-- https://wiki.hypr.land/Configuring/Basics/Variables/#layout
-- hl.config({
--   layout = {
--     -- Avoid overly wide single-window layouts on wide screens.
--     single_window_aspect_ratio = { 1, 1 },
--   },
-- })

-- https://wiki.hypr.land/Configuring/Layouts/Scrolling-Layout/
-- hl.config({
--   scrolling = {
--     -- See only one column per screen instead of two.
--     column_width = 0.97,
--   },
-- })
