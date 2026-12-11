# Troubleshooting: acentos e dead keys (Wayland nativo + fcitx5)

Este documento registra a causa-raiz dos problemas de acentuação no Hyprland
com layout `us-intl` e a solução definitiva adotada neste repositório.

## A causa-raiz

O Omarchy sobe o `fcitx5` (`omarchy-fcitx5.service`) atendendo apps Wayland
via `text-input-v3` e XWayland via `XMODIFIERS=@im=fcitx`. Porém, se o
`/etc/vconsole.conf` estiver em `XKBLAYOUT=us` (sem `variant=intl`), o
`~/.config/fcitx5/profile` pode inicializar com `DefaultIM=keyboard-us` (US
puro, **sem dead keys**).

Quando isso acontece:
- Apps Wayland nativos que falam com o `fcitx5` (Electron/T3 Code, Chromium,
  Firefox Wayland, Qt) imprimem `'e` em vez de `é`.
- Workarounds antigos que forçavam `GTK_IM_MODULE=simple`,
  `MOZ_ENABLE_WAYLAND=0` ou `ELECTRON_OZONE_PLATFORM_HINT=x11` brigavam contra
  o `fcitx5` e jogavam o Firefox para XWayland/GLX (causando travamentos ao
  trocar de aba/workspace com NVIDIA no Hyprland).

## A solução definitiva do repositório

1. **`fcitx5` em `keyboard-us-intl` (`home/.config/fcitx5/profile`)**:
   define `Default Layout=us-intl` e `DefaultIM=keyboard-us-intl`, habilitando
   dead keys em todo o sistema via Wayland `text-input-v3` + XIM.
2. **Compose pt-BR (`home/.XCompose`)**:
   inclui `/usr/share/X11/locale/pt_BR.UTF-8/Compose` com caminho absoluto
   para garantir `dead_acute + c = ç` independente do locale do processo.
3. **Wayland nativo limpo (sem overrides conflitantes)**:
   - Sem `GTK_IM_MODULE=simple`, sem `MOZ_ENABLE_WAYLAND=0`, sem
     `ELECTRON_OZONE_PLATFORM_HINT=x11`.
   - Firefox roda nativamente em Wayland (`EGL` + `DMABUF`).
   - Chromium usa `--ozone-platform=wayland --enable-wayland-ime` em
     `home/.config/chromium-flags.conf`.
4. **Fallback XWayland**:
   - `set-xwayland-layout` + `xwayland-us-intl.service` mantêm `us-intl` em
     apps XWayland legados.
   - `zapfast-x11` permanece como fallback seguro para o ZapFast (`winit/egui`).

## Verificação rápida

```bash
busctl --user call org.fcitx.Fcitx5 /controller org.fcitx.Fcitx.Controller1 CurrentInputMethod
# Esperado: s "keyboard-us-intl"
```

Se precisar reaplicar o `~/.XCompose` após editar:

```bash
omarchy restart xcompose
```

## Outros problemas comuns

- **Bar não sobe depois de atualizar plugins**: `omarchy restart shell`.
- **Terminais sem tema após trocar de tema**: feche e reabra o Ghostty; os
  temas são lidos do `~/.local/state/omarchy/current/theme/` na inicialização.
- **gsr-replay falha no boot**: o unit espera `/data` montar por até 60 s;
  sem o mount (ou sem `/data/midia/clipes`), o serviço desiste. Veja
  `systemctl --user status gsr-replay`.
