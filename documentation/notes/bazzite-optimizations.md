# Bazzite optimizations and Adamite

Compared [Bazzite stable 45.20261125](https://github.com/ublue-os/bazzite/releases/tag/45.20261125) with Adamite on Anatase `20261123.6`. These are configuration differences, not measured performance gains.

| Difference | Adamite recommendation |
| --- | --- |
| Bazzite NVIDIA images [request fine-grained runtime D3](https://github.com/ublue-os/bazzite/blob/45.20261125/system_files/nvidia/shared/usr/lib/modprobe.d/nvidia-power.conf). | Diagnose the RTX idle-power regression first. A module option cannot repair a failed PCI probe. Do not copy Bazzite’s [USB device removal rules](https://github.com/ublue-os/bazzite/blob/45.20261125/system_files/nvidia/shared/usr/lib/udev/rules.d/80-nvidia-pm.rules). |
| Bazzite [selects Kyber on NVMe](https://github.com/ublue-os/bazzite/blob/45.20261125/system_files/desktop/shared/usr/lib/udev/rules.d/60-schedulers.rules); both local NVMe drives select `none` and offer `kyber`. | If downloads or installs cause stutter, compare frame-time tails under the same concurrent I/O load on the game drive. Keep `none` unless Kyber helps. |
| Bazzite [enables device-memory cgroup boosters](https://github.com/ublue-os/bazzite/blob/45.20261125/build_files/bazzite/12-finalize.sh), with [Plasma foreground tracking](https://github.com/ublue-os/bazzite/blob/45.20261125/build_files/bazzite/08-install-steam-lutris.sh). | Adamite exposes the RTX’s VRAM through `dmem` but does not delegate that controller to the app hierarchy. Investigate only for VRAM-pressure stutter; NVIDIA benefit and niri integration are unverified. |
| Bazzite’s [Steam wrapper](https://github.com/ublue-os/bazzite/blob/45.20261125/system_files/desktop/shared/usr/bin/bazzite-steam) sets shader precache workers to `nproc − 2`, clamped to 1–16, if unset. | Try per user only if precaching is slow. Compare completion time and desktop responsiveness, not FPS. |
| Bazzite [selects TCP BBR](https://github.com/ublue-os/bazzite/blob/45.20261125/system_files/desktop/shared/usr/lib/sysctl.d/75-networking.conf); Adamite uses CUBIC. Bazzite also offers [opt-in Btrfs deduplication](https://github.com/ublue-os/bazzite/blob/45.20261125/system_files/desktop/shared/usr/share/ublue-os/just/82-bazzite-beesd.just). | Test BBR only for a TCP throughput problem. Dedup trades background I/O for space; keep it off by default. |

Already present: Gamescope, active NTSync, zstd zram sized to half RAM (capped at 16 GiB), the same game-related `vm.max_map_count`, and `intel-lpmd`, `thermald`, and `nvidia-powerd`. Both images ship `sched_ext` tools; this host has no scheduler attached and Bazzite disables its desktop loader by default.

## RTX 4060 idle power: one-boot test

**Result: the rebind restored runtime suspend on this laptop.** With the NVIDIA services stopped but before rebinding, RTD3 still reported `Disabled by default`, the GPU stayed in `D0`, and the suspend counter was zero. After rebinding, RTD3 reported `Enabled (fine-grained)`. The first snapshot caught the GPU in `D0` but already showed 843 ms of accumulated suspend time. A later live check showed `D3cold`, VRAM `Off`, and 20,840 ms of accumulated suspend time.

On this Acer Nitro ANV15-52, Intel drives the panel and NVIDIA HDMI is disconnected. Anatase kernel `7.3.4-an12` ships [NVIDIA `620.73.04-an01` with the affected probe path](https://github.com/anatase-org/open-gpu-kernel-modules/blob/620.73.04-an01/kernel-open/nvidia/nv-pci.c#L562-L579). The result supports the boot-time probe diagnosis in [NVIDIA issue #1507](https://github.com/NVIDIA/open-gpu-kernel-modules/issues/1507); the failed open itself was not traced on this host. [PR #1512](https://github.com/NVIDIA/open-gpu-kernel-modules/pull/1512) is the candidate driver fix.

**This test stops the login manager and reprobes the GPU.** Save work, unplug displays connected to the RTX, log out of all graphical sessions, then use a text VT (for example, Ctrl+Alt+F3). Log in, `cd` to the Adamite checkout, and run this from the VT. If graphics do not recover, reboot normally; the test changes no boot or system configuration. The output is logged to `~/rtx-rtd3-test.log`.

```bash
(
    set -o pipefail
    case $(tty) in
        /dev/tty[0-9]*) ;;
        *) echo 'Run this from a Linux text VT, not a graphical terminal.' >&2; exit 1 ;;
    esac
    awk '/^```bash rtx-rebind$/{run=1; next} run && /^```$/{exit} run' \
        documentation/notes/bazzite-optimizations.md | sudo bash 2>&1 | tee "$HOME/rtx-rtd3-test.log"
)
```

The test checks idle power with NVIDIA services stopped before trying a rebind, then checks again after a synchronous rebind. Leave `NVreg_DynamicPowerManagement` unchanged and avoid `nvidia-smi` during the test. `Enabled (fine-grained)` only after the rebind supports the probe diagnosis; `D3cold` and an increasing suspend counter confirm the GPU actually powered down. If it reaches `D3cold` before rebinding, investigate service or session activity instead. If RTD3 stays disabled after rebinding, the workaround did not resolve the blocker.

```bash rtx-rebind
set -euo pipefail
slot=0000:01:00.0
gpu=/sys/bus/pci/devices/$slot
driver=/sys/bus/pci/drivers/nvidia
[[ $(<"$gpu/vendor") == 0x10de && $(<"$gpu/boot_vga") == 0 && -e "$driver/$slot" ]] || {
    echo "Expected a non-boot NVIDIA GPU bound at $slot; aborting." >&2
    exit 1
}

sessions=$(loginctl list-sessions --no-legend --no-pager)
while read -r session _; do
    [[ -n $session ]] || continue
    type=$(loginctl show-session "$session" -p Type --value)
    class=$(loginctl show-session "$session" -p Class --value)
    case "$type:$class" in
        wayland:user*|x11:user*) echo "Log out of graphical session $session first." >&2; exit 1 ;;
    esac
done <<< "$sessions"

services=() modules=()
for unit in display-manager.service nvidia-powerd.service nvidia-persistenced.service; do
    if systemctl is-active --quiet "$unit"; then services+=("$unit"); fi
done
for module in nvidia_modeset nvidia_uvm nvidia_drm; do
    if [[ -d /sys/module/$module ]]; then modules+=("$module"); fi
done

snapshot() {
    printf '\n%s\n' "$1"
    grep '^Runtime D3 status:' "/proc/driver/nvidia/gpus/$slot/power"
    for field in power_state power/runtime_status power/runtime_suspended_time; do
        printf '%s: %s\n' "$field" "$(<"$gpu/$field")"
    done
}

restore() {
    local result=$?
    trap - EXIT
    if [[ ! -e $driver/$slot ]]; then printf '%s\n' "$slot" > "$driver/bind" || result=1; fi
    for module in "${modules[@]}"; do modprobe "$module" || result=1; done
    if ((${#services[@]})); then systemctl start "${services[@]}" || result=1; fi
    exit "$result"
}

snapshot 'Baseline'
trap restore EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
if ((${#services[@]})); then systemctl stop "${services[@]}"; fi
sleep 8
snapshot 'Before rebind, with services stopped'
if [[ $(<"$gpu/power_state") == D3cold ]]; then exit 0; fi

# rmmod, not modprobe -r: keep the core nvidia module loaded for the PCI bind.
for ((i=${#modules[@]}-1; i>=0; i--)); do rmmod "${modules[i]}"; done
printf '%s\n' "$slot" > "$driver/unbind"
printf '%s\n' "$slot" > "$driver/bind"
for module in "${modules[@]}"; do modprobe "$module"; done
sleep 8
snapshot 'After rebind, before restoring services'
```

Do not ship a rebind service. For a permanent fix, ask [Anatase’s kernel maintainers](https://github.com/anatase-org/kernel-anatase/issues) to backport the probe fix so Adamite can inherit the signed, matching driver.
