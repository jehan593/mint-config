# mint-config

Personal Linux Mint Cinnamon configuration. Keep this directory in a permanent location on a Linux filesystem. Run from a regular user account inside Cinnamon.

    git clone https://github.com/jehan593/mint-config.git
    cd mint-config
    bash setup.sh

Review helpers/repo-list.sh and etc/ first. Setup installs APT packages, links home files and commands, installs system policies, merges app settings, clones personal repositories and applies desktop preferences. Existing home files get timestamped backups. Log out and back in for the profile path and desktop settings.

Run twk --list to inspect optional changes. Run twk for the picker. Cinnamon layout, GRUB and LightDM changes are separate from setup. Back up boot settings before using GRUB tweaks.

### Restoring Cinnamon applets

`twk 01` stages saved settings before enabling applets. It restores missing, reinstalled and default configurations while keeping customized active applets. To reapply bundled values even to customized applets, use `twk --restore-applets`. This runs the full Cinnamon Setup, including panel layout changes. It keeps existing grouped-window pins and saves the first changed configuration beside the original as `.json.bak`. Log out and back in if an active applet still shows its old settings.

## Shell

- inst and uinst accept package names or open an fzf picker. inst -refresh updates the package index first.
- cup checks APT, Betterfox and Git updates. upp upgrades APT packages. upall also runs upf, uprep and upc. Git updates require a checkout with an upstream.
- cleanup runs APT autoclean and interactive autoremove. up-mirrors opens Mint Software Sources.
- timer, wgm and wpm retain the original command names. WARP generation needs wgcf and proxy tunnels need wireproxy on the sudo PATH. Check DNS routing before relying on tunnels.

## Differences and reset

APT availability varies by release. See helpers/pkg-list.sh for optional packages including Starship, Topgrade and tunnel tools. On amd64, missing Starship, Topgrade, wgcf and WireProxy binaries are installed in /usr/local/bin from pinned GitHub releases after SHA-256 verification. APT and reset leave these binaries alone. Other optional programs such as qView may need separate installation. Nordic, MartianMono Nerd Font and Simp1e are downloaded into user directories when available. Papirus uses its standard folder colors. Setup leaves DNS, sudoers and existing terminals alone.

Run bash reset.sh from the same directory. Review prompts before removing clones or tunnel data. Reset restores linked home backups, removes matching policies and resets matching desktop preferences to schema defaults. It leaves packages and downloaded appearance assets installed. It does not undo all twk changes.

The GitHub Actions smoke test runs setup twice and resets it in a Mint 22.1 build container with Cinnamon schemas. It skips personal clones and appearance downloads. A graphical session, real boot, greeter and VPN connections require separate testing.
