-- Regras de janela para ferramentas auxiliares do Path of Exile 2
-- Carregado a partir de ~/.config/hypr/hyprland.lua (padrão Lua do Omarchy 4.6)

-- Ambos os overlays (Exiled Exchange 2 e Path of Levelling 2) rodam em XWayland
-- (--ozone-platform=x11) usando electron-overlay-window: eles criam uma janela
-- transparente do tamanho do jogo (1920x1080) e controlam click-through via X11.
-- Sem border/blur/shadow/anim/rounding e com pin=true para renderizar acima do
-- PoE 2 em borderless fullscreen sem deslocar coordenadas (-4,-4).
local function poe2_overlay_rules()
  return {
    float = true,
    pin = true,
    no_initial_focus = true,
    border_size = 0,
    no_blur = true,
    no_shadow = true,
    no_anim = true,
    rounding = 0,
    move = { 0, 0 },
  }
end

-- Path of Levelling 2 (guia de campanha / zonas / gemas)
o.window({ class = "(?i)^path[ -]of[ -]levelling[ -]2$" }, poe2_overlay_rules())

-- Exiled Exchange 2 (price check / trade overlay)
o.window({ class = "^exiled-exchange-2$" }, poe2_overlay_rules())

-- Exiled Exchange 2 (modo web encaixado no Hero esquerdo do TABLET)
-- Mantém o rodapé (Relógio + Clima) e toda a coluna direita (Mídia/Hardware/Cotas) visíveis.
o.window({ class = "^(poe2-hero-pricecheck|chrome-127\\.0\\.0\\.1.*)$" }, {
  tag = "-chromium-based-browser",
  float = true,
  no_initial_focus = true,
  border_size = 1,
  rounding = 10,
  size = { 1058, 1052 },
  move = { 24, 92 },
})
