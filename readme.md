<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./res/branding/adamite-wordmark-dark.svg">
  <img alt="Adamite" src="./res/branding/adamite-wordmark.svg" width="480">
</picture>

# Adamite

Adamite is a custom bootable image based on Anatase. You can use the same template to make your own image with different tools or desktop environments.

Anatase is a normal container image you can download from `i.anatase.org/anatase:stable` and then add your own packages. It is based on the latest version of Fedora, so anything you would install or modify on a fedora container you can do here. In this repository, you can find a template containerfile for building your own image.

Anatase also provides a base image (`i.anatase.org/base:stable`) which is the same Anatase you know with gamemode, Nvidia drivers, and everything included, but without KDE. This way, you can add your own Desktop Environment and experiment with tiling managers, Gnome, Cosmic, or anything else. The base image is built with the same tested packages as the main image so it is a perfect environment to become your own distribution builder and learn about containers.

## Installing
On an Anatase system, switch to the published image with:
```bash
sudo bootc switch i.adamite.org/adamite
```

`i.adamite.org/adamite` is a read-only front for `ghcr.io/lutvzn/adamite`, where the image is built and signed. Both give you the same image.

## Using the template
To customize Adamite, clone this repository:
```bash
git clone https://github.com/lutvzn/adamite.git
cd adamite
```

To start from stock Anatase instead, use the [upstream template](https://github.com/anatase-org/template).

Then, customize `Containerfile` to your liking. When done, if on an Anatase system, you can run `./update.sh` from the terminal to update to that image and run it again periodically to access the latest versions. Do not run `./update.sh` in Spaces. If your IDE is in a Space, open the folder using a host terminal and run it there.

### On Github actions
A [build.yml](./.github/workflows/build.yml) Github workflow is provided that allows you to go to your fork, select `Actions > Build Custom Image > Run Workflow`. This will build the image and upload it under `ghcr.io/<your-username>/adamite`.

The workflow signs the image and stops if it has no key, so it never uploads an unsigned one. Create a key pair once, outside the repository, and store it as repository secrets:
```bash
umask 077; mkdir -p ~/adamite-signing && cd ~/adamite-signing
skopeo generate-sigstore-key --output-prefix adamite
gh secret set SIGNING_KEY -R <your-username>/adamite < adamite.private
gh secret set SIGNING_PASSPHRASE -R <your-username>/adamite
```
Keep an offline backup of the private key and passphrase, and never commit the private key.

Then, you can switch to it with:
```bash
sudo bootc switch ghcr.io/<your-username>/adamite
```

If you already track the previous image name, switch to this reference once the new image is published. `bootc update` does not change the image reference.

Afterwards, the automatic updater will pick it up and handle updates for you, or you can manually do `sudo bootc update`.

You can edit [build.yml](./.github/workflows/build.yml) to switch `adamite` to something else, enable build on pushes, and run the workflow on a schedule.

> [!NOTE]
> **Remember:** use `FROM i.anatase.org/base:stable` when you want to use a different Desktop Environment. To extend Anatase, use `FROM i.anatase.org/anatase:stable` 

## Examples

In the [`./examples`](./examples/) folder, you will find Containerfiles for inspiration, such as ones for Gnome and Cosmic. Feel free to experiment and then PR new examples as well!

## OS name

Adamite shows up as "Adamite" in System Settings and tools like `fastfetch`. Existing boot entries can still say Anatase. Only `NAME` and `PRETTY_NAME` in `/usr/lib/os-release` change. `ID=anatase` and the other fields stay as they are, so anything that checks for Anatase, including Steam and the updater, still works.

## Logo

Adamite uses its own logo, a faceted bipyramid, instead of Anatase's in the launcher, About System, the Plasma splash, Steam's update screen and `fastfetch`. The logo and wordmark are in [`res/branding/`](./res/branding/) as SVG and PNG, and [`files/branding/`](./files/branding/) holds the copies that go into the image, under Anatase's file names.

`fastfetch` also shows its labels in the logo's turquoise instead of yellow. To change that, copy `/etc/xdg/fastfetch/config.jsonc` to `~/.config/fastfetch/` and edit `display.color`.

The early boot splash can still show Anatase's logo, since the initramfs isn't rebuilt. Anatase's wallpapers, themes and theme previews are unchanged; Adamite's own Plasma themes come on top (see [Colours](#colours)). The wordmark's lettering is outlined from [Cantarell](https://gitlab.gnome.org/GNOME/cantarell-fonts) (OFL).

## Colours

Adamite's accent colour is the logo's turquoise, `#40e0d0`, with the darker `#0c6e66` on light backgrounds:

- **Plasma:** two global themes, Adamite and Adamite Light, with their own colour schemes based on Breeze's. Adamite (dark) is the default, in place of Anatase's gold theme and accent. Both use KDE's Scarlet Tree wallpaper, unless you've set your own, and so do the lock and login screens. Anatase's themes are still there in System Settings. If you never picked a theme yourself, Plasma switches to Adamite at your next login, and back to Anatase's if you return to stock Anatase.
- **Login screen:** the Adamite theme, set in `/etc/xdg/kdeglobals`. Settings you applied to the login screen yourself still win.
- **Hyprland, niri, Sway and labwc:** the same look in Adamite's default configs: 10 px gaps, 2 px turquoise borders around the focused window, dark grey ones around the rest, and, except in Sway, which can't draw them, 12 px rounded corners and soft shadows. Only labwc has title bars.
- **foot:** MesloLGS NF at 11 pt and Adamite's terminal colours, matching Noctalia's palette, in [`/etc/xdg/foot/foot.ini`](./files/foot/foot.ini). Your own `~/.config/foot/foot.ini` replaces it.
- **Noctalia:** a full-width bar, the Scarlet Tree wallpaper and an "Adamite" palette (dark and light). Noctalia has no system-wide config, so it's copied to `~/.config/noctalia` at login if that folder is missing or empty. If you already have one, you can switch to Adamite's with `mv ~/.config/noctalia ~/.config/noctalia.bak && cp -r /usr/share/adamite/noctalia ~/.config/noctalia`. Anything you changed in Noctalia's settings is stored in `~/.local/state/noctalia/settings.toml` and still wins.

If you pick an Adamite theme in Plasma yourself and later switch back to stock Anatase, choose another theme there, since Anatase doesn't have Adamite's.

## Default shell

Adamite keeps Bash as the default instead of automatically switching interactive sessions to zsh. To use Anatase's zsh prompt and aliases, run `zsh` or select it in your terminal profile. Adamite does not change your account's login shell.

## Homebrew (brew-proxy)

Adamite ships [Homebrew](https://brew.sh/) with [brew-proxy](https://codeberg.org/HastD/brew-proxy), set up the same way as [secureblue](https://secureblue.dev). The packages come from secureblue's COPR and are checked against its pinned signing key in [`keys/`](./keys/).

`/home/linuxbrew` belongs to a dedicated `linuxbrew` user. When you run `brew`, the command is passed to a sandboxed daemon that runs as that user, so your own processes can't change brew's binaries:

- Read-only commands (`brew list`, `brew info`, `brew search`) work for everyone.
- `brew update`, `brew upgrade` and `brew cleanup` ask for admin authentication. They don't ask if you're in the `brewadmin` group (`sudo usermod -aG brewadmin $USER`).
- `brew install` and `brew uninstall` always ask for admin authentication. For several changes in a row, use `run0 -u linuxbrew`.

Brew is set up on first boot. `brew-update.timer` and `brew-upgrade.timer` keep it updated automatically.

## Extra apps

Adamite also ships:

- [foot](https://codeberg.org/dnkl/foot), a lightweight Wayland terminal, from the Fedora repos. The Foot menu entry and Adamite's terminal shortcuts start one shared Foot server on first use per Wayland display, not at login. Use `adamite-foot` in your own shortcuts to opt in, or run `foot` for a standalone window. If the shared server crashes, all of its windows close. Plasma's default terminal is still Konsole.
- [Brave Origin](https://brave.com/origin/linux/), from Brave's RPM repo, checked against Brave's release keys in [`keys/`](./keys/). It updates with the image, not through `dnf`. It always uses KWallet, so saved passwords and logins carry over between Plasma and the Noctalia sessions.
- `ffmpeg` and `ffprobe` with H.264 and H.265 encoding (x264, x265), AV1, VP9 and Opus, and VA-API, NVENC and Vulkan hardware acceleration. Fedora's own build leaves out H.264 and H.265, so this one comes from [lutvzn/adamite-pkgs](https://github.com/lutvzn/adamite-pkgs), checked against its key in [`keys/`](./keys/). Its libraries are a private copy that only those two programs use, so Anatase's own ffmpeg libraries are unchanged.
- [NetBird](https://netbird.io/), a WireGuard mesh VPN client, from NetBird's RPM repo, checked against its key in [`keys/`](./keys/). `netbird.service` is enabled, so you only need to run `netbird up` to join your network. Settings such as a self-hosted management URL go in `/etc/sysconfig/netbird`. The GTK tray app (`netbird-ui`) is not included.

## Noctalia, Hyprland, niri, Sway and labwc

Adamite adds four sessions next to Plasma in the login screen: Hyprland, niri, Sway and labwc, all running the [Noctalia](https://noctalia.dev) shell. Plasma stays the default session.

KDE apps such as Dolphin use Adamite Dark by default in all four login sessions. If you've saved a different KDE colour scheme or set `QT_QPA_PLATFORMTHEME` yourself (for example, to `qt6ct`), your choice still wins.

- Noctalia, niri, xwayland-satellite, Sway, labwc and xdg-desktop-portal-wlr (screen sharing and screenshots under Sway and labwc) come from the Fedora repos. Sway and labwc reuse the wlroots library that's already in the image, so together they add about 2 MB.
- Hyprland, its libraries, xdg-desktop-portal-hyprland (screen sharing and screenshots under Hyprland) and hyprland-guiutils (its dialogs and run prompt) aren't in Fedora. They come from [lutvzn/adamite-pkgs](https://github.com/lutvzn/adamite-pkgs), which builds them from pinned upstream sources on GitHub Actions and publishes them at `pkgs.adamite.org`. The image checks them against that repo's key in [`keys/`](./keys/) instead of using someone else's COPR. That build leaves out hyprpm (plugins) and Hyprland's 48 MB of default wallpapers.
- `noctalia.service` starts Noctalia with Hyprland and niri, so you can keep using their own default configs. It never starts in Plasma. If your own config also starts `noctalia`, the service skips itself.
- Sway and labwc don't start a systemd session, so Adamite's default configs for them start Noctalia themselves. Keep that line if you write your own config.
- A few small Wayland tools from Fedora for these sessions: `wl-copy` and `wl-paste` (clipboard from the terminal), `wlr-randr` and `wdisplays` (set up displays from the command line or a GUI, since Plasma's display settings only work in Plasma), `kanshi` (switches display profiles when you dock; start it from your config), `wl-mirror` (mirror a display), `wtype` (type text from scripts) and `wev` (shows key names for bindings). Clipboard history, night light, idle and locking are left to Noctalia.
- For your own configs without Noctalia: `fuzzel` and `wofi` (launchers), `mako` and `dunst` (notifications), `wlogout` (logout menu), `swaybg` (wallpaper), `swaylock` and `swayidle` (locking and idle), `wlsunset` and `gammastep` (night light), `brightnessctl` and `playerctl` (brightness and media keys), `swappy` (annotate screenshots) and `qt6ct` (Qt theming, used once you set `QT_QPA_PLATFORMTHEME=qt6ct`). None of them starts by itself. mako and dunst don't start on the first notification either, so they can't take over from Plasma's or Noctalia's notifications. Start the one you want from your compositor config (e.g. `exec mako` in Sway).
- Xwayland Video Bridge (screen sharing for X11 apps) only starts in Plasma. Elsewhere its hidden window would be tiled and take up half the screen.

Each session starts with Adamite's default config: [`/etc/xdg/hypr/hyprland.lua`](./files/hypr/hyprland.lua), [`/etc/niri/config.kdl`](./files/niri/config.kdl), [`/etc/sway/config`](./files/sway/config), and [`/etc/xdg/labwc/rc.xml`](./files/labwc/rc.xml) with [`autostart`](./files/labwc/autostart). They are the upstream defaults with these changes:

- foot as the terminal (Super+Q in Hyprland, Super+T in niri, Super+Enter in Sway and labwc) and Noctalia's launcher (Super+R in Hyprland, Super+D in niri and Sway, tapping Super in labwc).
- KWallet unlocks with your login password, as in Plasma, so Brave and other apps find their saved passwords.
- Volume, brightness and media keys, screenshots and locking go through Noctalia.
- Sway has no swaybar and no default wallpaper, since Noctalia provides both. Super+Shift+E opens Noctalia's session menu instead of Sway's exit prompt.
- All four share one look that matches Noctalia (see [Colours](#colours)). In Hyprland, Sway and labwc, Noctalia's colours apply instead once you enable that compositor's template in Noctalia's settings. Sway picks them up on reload (Super+Shift+C) and labwc after `labwc -r`.

To customize them, copy them to `~/.config/hypr/hyprland.lua`, `~/.config/niri/config.kdl`, `~/.config/sway/config` or `~/.config/labwc/` and edit the copy. From then on, image updates no longer change your config. labwc looks up `rc.xml` and `autostart` separately, so copying only `rc.xml` keeps Adamite's autostart. When a compositor is updated, compare your copy with the new default, since config formats change between releases.

If you copied an older niri config and don't see borders, add `on` inside its `layout` → `border` block.

## Frequently Asked Questions
The base image does not include a "Return to Gamemode" shortcut or autologin
settings in Handheld Daemon as they are KDE specific. You can configure your Desktop Environment to autologin to "Gamemode" instead.

Gnome supports selecting a session only if you have a password set (gear on the bottom right), otherwise it automatically logs in and blocks you from accessing the button. This is a Gnome issue.

Anatase uses kwallet for secret management. When you switch desktop environments you will lose your secrets, such as various logins in browsers and your IDE credentials (VS Code uses it for your Github login). The examples use the new secret manager oo7, but it is not ready for KDE at this time. This means you can switch through them without losing your secrets.

Lightdm (the Greeter used by Cinnamon and XFCE) does not respect the panel rotation reported by the kernel, so the Steam Deck has the login screen rotated 90 degrees (other portrait panels as well). They also do not associate the touchscreen correctly, so rotating the screen breaks the touchscreen. It does not re-initialize properly when exiting gamemode so you will get a black screen (PRs welcome if you fix it). Without a virtual keyboard, you cannot log in on handhelds.

Cosmic's first boot dialog does not scale properly on handhelds, so you will not be able to complete it without an external display.

**You can rebase between desktop environments arbitrarily, without reinstalling, and face minimal issues (other than losing your secrets).** If you face any issues when rebasing back to KDE, you can open an issue in this repository.