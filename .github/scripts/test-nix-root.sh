#!/usr/bin/env bash
# Root-side checks for Adamite's Nix setup, run by hand on a booted Adamite host:
#   sudo bash .github/scripts/test-nix-root.sh [--with-temp-user]
# CI covers what a normal user does in an offline VM; this covers what needs root.
#
# What it changes, all undone before it exits (even on Ctrl+C):
# - stops, starts and restarts nix-daemon.socket and nix-daemon.service;
# - builds a few tiny derivations and fetches hello and coreutils from cache.nixos.org;
# - runs short transient systemd units (system and your user's);
# - relabels the daemon's socket and hello's store closure the way a full SELinux
#   relabel would, then puts the original labels back;
# - with --with-temp-user, creates a throwaway user and deletes it with its home.
# It never touches your profiles or the default profile and never garbage-collects;
# the test paths it builds stay in the store until your next `nix store gc`.
set -uo pipefail
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin LC_ALL=C

[[ $EUID -eq 0 ]] || { echo "Run this with sudo." >&2; exit 2; }
U=${SUDO_USER:-}
[[ -n $U && $U != root ]] || { echo "Run this with sudo from your normal account; the user-side checks need it." >&2; exit 2; }
TEMP_USER=
case ${1:-} in
    --with-temp-user) TEMP_USER=nixtest$$ ;;
    "") ;;
    *) echo "Usage: sudo bash $0 [--with-temp-user]" >&2; exit 2 ;;
esac

T0=$(date +%s)
NONCE=$T0
W=$(mktemp -d /var/tmp/nix-root-test.XXXXXX)
chmod 755 "$W"
LOG=/var/tmp/nix-root-test-$(date +%Y%m%d-%H%M%S).log
SOCK=/nix/var/nix/daemon-socket/socket
AUDIT=/var/log/audit/audit.log
audit_mark() { if [[ -r $AUDIT ]]; then wc -l < "$AUDIT"; else date +%s; fi; }
AUDIT_START=$(audit_mark)
NIXBLD_UIDS=$(for u in $(getent group nixbld | cut -d: -f4 | tr , ' '); do id -u "$u"; done | tr '\n' ' ')
export U W NONCE SOCK AUDIT NIXBLD_UIDS TEMP_USER

# --- helpers -----------------------------------------------------------------

pass=0 fail=0 warn=0 skip=0
if [[ -t 1 ]]; then G=$'\e[32m' R=$'\e[31m' Y=$'\e[33m' B=$'\e[34m' N=$'\e[0m'; else G='' R='' Y='' B='' N=''; fi

report() { # STATUS DESCRIPTION OUTPUT
    local s=$1 d=$2 o=${3:-} c
    case $s in
        PASS) ((pass++)); c=$G ;; FAIL) ((fail++)); c=$R ;;
        WARN) ((warn++)); c=$Y ;; SKIP) ((skip++)); c=$Y ;; *) c=$B ;;
    esac
    printf '%s%-4s%s %s\n' "$c" "$s" "$N" "$d"
    printf '%-4s %s\n' "$s" "$d" >> "$LOG"
    [[ -n $o ]] || return 0
    printf '%s\n' "$o" | sed 's/^/     /' >> "$LOG"
    # Passing checks keep their output in the log only.
    [[ $s == PASS ]] || printf '%s\n' "$o" | head -n 25 | sed 's/^/     /'
}
run() { # STATUS-ON-FAILURE DESCRIPTION CODE
    local o rc
    o=$(timeout 600 bash -o pipefail -c "$3" 2>&1); rc=$?
    ((rc == 124)) && o+=$'\n(timed out)'
    if ((rc == 0)); then report PASS "$2" "$o"; else report "$1" "$2" "$o"; fi
}
check() { run FAIL "$@"; }   # must hold
soft()  { run WARN "$@"; }   # worth knowing, not a defect of the image
info()  { report INFO "$1" "$(timeout 120 bash -o pipefail -c "$2" 2>&1)"; }
ifnet() { if ((HAVE_NET)); then "$@"; else report SKIP "$2 (no network)"; fi; }
section() { printf '\n%s== %s%s\n' "$B" "$1" "$N"; printf '\n== %s\n' "$1" >> "$LOG"; }

asuser() { (cd / && sudo -u "$U" -H -- "$@"); }
asuser2() { (cd / && sudo -u "$TEMP_USER" -H -- "$@"); }
nixbld_procs() { ps -eo uid=,pid=,args= | awk -v u=" $NIXBLD_UIDS " 'index(u, " " $1 " ")'; }
# A probe build must run as a build user, without capabilities, network or host files.
probe_ok() {
    local f=$1 _ inside outside count p
    cat "$f"
    read -r _ inside outside count < <(grep '^map ' "$f")
    [[ $inside == 1000 && $count == 1 && " $NIXBLD_UIDS " == *" $outside "* ]] || { echo "-> not mapped to a single nixbld user"; return 1; }
    grep -qx 'CapEff: 0000000000000000' "$f" || { echo "-> has capabilities"; return 1; }
    grep -qx 'netdev_lines 3' "$f" || { echo "-> sees a network interface besides lo"; return 1; }
    for p in /var/home /home /root /etc/shadow /nix/var/nix/db /run/user; do
        grep -qx "hidden $p" "$f" || { echo "-> can see $p"; return 1; }
    done
}
# Denials since a mark from audit_mark; Nix-related ones only ("unix" contains "nix").
# systemd shows a command as "(hello)" before exec, and socket denials carry no path.
avcs_since() {
    if [[ -r $AUDIT ]]; then tail -n +"$(($1 + 1))" "$AUDIT"; else journalctl --since "@$1" -o cat _TRANSPORT=audit; fi |
        grep -E 'avc: +denied|SELINUX_ERR' |
        grep -E 'comm="\(?(nix|hello|sleep|cat)|/nix/|/var/lib/nix|nixbld|tclass=sock_file' || true
}
# Passes when CODE prints nothing; otherwise shows the first lines and fails.
none() { local o; o=$(bash -c "$1" 2>&1); [[ -z $o ]] && return 0; head -n 20 <<<"$o"; return 1; }
export -f asuser asuser2 nixbld_procs probe_ok avcs_since none

save_labels() { # NAME PATH...  (recursive, without following symlinks)
    find "${@:2}" -printf '%Z\t%p\n' > "$W/labels.$1"
}
restore_labels() {
    local f ctx p
    for f in "$W"/labels.*; do
        [[ -f $f ]] || continue
        while IFS=$'\t' read -r ctx p; do chcon -h "$ctx" "$p" 2>/dev/null; done < "$f"
        rm -f "$f"
    done
}

cleanup() {
    trap - EXIT INT TERM
    restore_labels
    systemctl start nix-daemon.socket >/dev/null 2>&1
    if [[ -n $TEMP_USER ]] && getent passwd "$TEMP_USER" >/dev/null; then
        loginctl terminate-user "$TEMP_USER" >/dev/null 2>&1
        pkill -KILL -u "$TEMP_USER" 2>/dev/null
        sleep 1
        userdel -r -f "$TEMP_USER" >/dev/null 2>&1
        rm -rf "/nix/var/nix/profiles/per-user/$TEMP_USER" "/nix/var/nix/gcroots/per-user/$TEMP_USER"
    fi
    rm -rf "$W"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# --- test derivations --------------------------------------------------------

cat > "$W/probe.nix" <<'EOF'
# Records who the builder runs as and what it can see. The sandbox only has
# busybox's /bin/sh, without applets, so this sticks to shell builtins.
{ nonce }:
derivation {
  name = "adamite-probe-${nonce}";
  system = builtins.currentSystem;
  builder = "/bin/sh";
  args = [ "-c" ''
    exec > $out
    while read l; do echo "map $l"; done < /proc/self/uid_map
    while read k v r; do
      case $k in Uid:|Gid:|Groups:|CapEff:|CapBnd:|NoNewPrivs:|Seccomp:) echo "$k $v";; esac
    done < /proc/self/status
    read h < /proc/sys/kernel/hostname; echo "hostname $h"
    n=0; while read l; do n=$((n+1)); done < /proc/net/dev; echo "netdev_lines $n"
    read c < /proc/self/attr/current; echo "selinux $c"
    for p in /var/home /home /root /etc/shadow /nix/var/nix/db /run/user; do
      if [ -e $p ]; then echo "visible $p"; else echo "hidden $p"; fi
    done
  '' ];
}
EOF
cat > "$W/slow.nix" <<'EOF'
# Takes 20 seconds, so the daemon can be restarted mid-build.
{ nonce, cu }:
derivation {
  name = "adamite-slow-${nonce}";
  system = builtins.currentSystem;
  builder = "/bin/sh";
  args = [ "-c" "${builtins.storePath cu}/bin/sleep 20; echo ok > $out" ];
}
EOF
chmod 644 "$W"/*.nix

printf 'Nix root checks on %s, %s, for user %s\nLog: %s\n' "$(hostname)" "$(date)" "$U" "$LOG" | tee "$LOG"

# --- 1. image, packages and units --------------------------------------------
section "Image, packages and units"
info  "Deployment" 'bootc status --format=humanreadable 2>/dev/null | head -n 6; rpm -q nix-core nix-daemon nix-legacy nix-libs busybox'
check "SELinux is enforcing" '[[ $(getenforce) == Enforcing ]]'
check "The Nix packages and busybox are installed" 'rpm -q nix-core nix-daemon nix-legacy busybox'
check "The sandbox's /bin/sh is a working busybox" 'nix config show sandbox-paths; [[ $(nix config show sandbox-paths) == "/bin/sh=/usr/bin/busybox" ]] && [[ $(/usr/bin/busybox sh -c "echo ok") == ok ]]'
soft  "Fedora's nix.conf is unmodified" 'rpm -V nix-core | grep -F /etc/nix && exit 1; cat /etc/nix/nix.conf'
check "The adamite-nix SELinux module is loaded" 'semodule -l | grep -x adamite-nix'
check "The policy labels the socket var_run_t through both paths" 'matchpathcon $SOCK /var/lib$SOCK; ! matchpathcon $SOCK /var/lib$SOCK | grep -v ":var_run_t:"'
check "The policy labels the store bin_t through both paths" 'matchpathcon /nix/store/x /var/lib/nix/store/x; ! matchpathcon /nix/store/x /var/lib/nix/store/x | grep -v ":bin_t:"'
check "The store directory itself is labeled bin_t, so new paths inherit it" 'ls -Zd /nix/store; ls -Zd /nix/store | grep -q ":bin_t:"'
check "nix-daemon.socket is enabled and listening" 'systemctl is-enabled nix-daemon.socket && systemctl is-active nix-daemon.socket'
info  "nix-daemon.service state (socket-activated, so not enabled by the image)" 'systemctl is-enabled nix-daemon.service; systemctl is-active nix-daemon.service'
check "nix.mount is active and both daemon units require it" '
    systemctl is-active nix.mount
    for u in nix-daemon.socket nix-daemon.service; do
        r=$(systemctl show -p Requires --value $u); echo "$u: $r"; grep -qw nix.mount <<<"$r" || exit 1
    done'
check "systemd-analyze verify accepts the Nix units" 'systemd-analyze verify --man=no /usr/lib/systemd/system/nix.mount /usr/lib/systemd/system/nix-daemon.socket /usr/lib/systemd/system/nix-daemon.service'
check "No Nix unit has failed" 'systemctl --failed --no-legend | grep -i nix && exit 1 || true'
check "Boot ran the tmpfiles rules without errors about /nix" 'journalctl -b -o cat -u systemd-tmpfiles-setup.service | grep -E "/nix|/var/lib/nix" && exit 1 || true'
check "The tmpfiles rules apply again cleanly (idempotent)" 'systemd-tmpfiles --create --prefix=/nix --prefix=/var/lib/nix'
soft  "No warnings from the Nix units this boot" 'journalctl -b -p warning -o cat -u nix.mount -u nix-daemon.socket -u nix-daemon.service | grep . && exit 1 || true'
info  "Root's login shell" 'su - root -c "command -v nix; echo \$PATH"'
info  "nix-daemon hardening score (informational)" 'systemd-analyze security --no-pager nix-daemon.service | tail -n 1'

# --- 2. mount and on-disk layout ---------------------------------------------
section "Mount and on-disk layout"
check "/nix is a bind mount of /var/lib/nix" 'findmnt -n -o SOURCE,TARGET,OPTIONS /nix; [[ $(stat -c %d:%i /nix) == $(stat -c %d:%i /var/lib/nix) ]] && findmnt -n -o SOURCE /nix | grep -q "lib/nix\]"'
check "/var/lib/nix is on persistent storage" 'f=$(findmnt -n -o FSTYPE -T /var/lib/nix); echo $f; [[ $f != tmpfs && $f != overlay ]]'
check "The image's own /nix is read-only and holds only the expected directories" '
    out=$(unshare -m sh -c "umount -l /nix && cd /nix && find . | sort && if touch /nix/.adamite-probe 2>/dev/null; then echo WRITABLE; fi")
    echo "$out"
    ! grep -q WRITABLE <<<"$out" && grep -qx ./var/nix/daemon-socket <<<"$out" && grep -qx ./var/nix/builds <<<"$out"'
check "/nix/store is 1775 root:nixbld" 'stat -c "%a %U %G" /nix/store; [[ $(stat -c "%a %U %G" /nix/store) == "1775 root nixbld" ]]'
check "The daemon socket is 666 root:root" 'stat -c "%a %U %G %F" $SOCK; [[ $(stat -c "%a %U %G" $SOCK) == "666 root root" ]]'
check "The daemon socket is labeled var_run_t" 'ls -Z $SOCK; ls -Z $SOCK | grep -q ":var_run_t:"'
check "The database is root-owned and not group- or world-writable" 'ls -la /nix/var/nix/db; [[ $(stat -c %U /nix/var/nix/db) == root ]] && ! find /nix/var/nix/db -perm /022 ! -type l | grep .'
check "No setuid, setgid or world-writable files in the store" 'none "find /nix/store -mindepth 1 \( -perm /6000 -o \( -perm -o+w ! -type l \) \) -print"'
check "Every store path is owned by root" 'none "find /nix/store -mindepth 1 -maxdepth 1 ! -user root -print"'
check "No world-writable directories in Nix's state unless sticky" '! find /var/lib/nix/var -xdev -type d -perm -o+w ! -perm -1000 -print | grep .'
check "Build users own nothing outside the build directory" 'none "find /var/lib/nix -xdev -path /var/lib/nix/var/nix/builds -prune -o -printf \"%u %p\n\" | grep ^nixbld"'
info  "State layout" 'ls -la /nix/var/nix /nix/var/nix/profiles/per-user /nix/var/nix/gcroots/per-user; du -sh /var/lib/nix'

# --- 3. build users ----------------------------------------------------------
section "Build users"
check "The nixbld group has 10 build users" 'getent group nixbld; [[ $(wc -w <<<"$NIXBLD_UIDS") -eq 10 ]]'
check "Build users can't log in and have no password" '
    for uid in $NIXBLD_UIDS; do
        e=$(getent passwd $uid); u=${e%%:*}; p=$(getent shadow $u | cut -d: -f2)
        echo "$e  password:$p"
        [[ ${e##*:} == */nologin || ${e##*:} == */false ]] || exit 1
        [[ $p == "!"* || $p == "*"* ]] || exit 1
    done'
check "Build users are in no other group" '
    for uid in $NIXBLD_UIDS; do
        g=$(id -Gn $uid); echo "$uid: $g"; [[ $(wc -w <<<"$g") -le 2 ]] || exit 1
    done'
check "No build user processes are running while idle" '! nixbld_procs | grep .'

# --- 4. daemon and trust -----------------------------------------------------
section "Daemon and trust"
check "Your user reaches the daemon and isn't trusted" 'o=$(asuser nix store info 2>&1); echo "$o"; grep -q "daemon" <<<"$o" && grep -qi "trusted: 0" <<<"$o"'
check "nix-daemon runs as unconfined_service_t" 'ps -eo label,pid,args | grep "[n]ix-daemon"; ! ps -eo label,args | grep "[n]ix-daemon" | grep -v unconfined_service_t'
check "Only root is a trusted user" 'nix config show trusted-users; [[ $(nix config show trusted-users) == root ]]'
check "Root uses the store directly and is trusted" 'o=$(nix store info 2>&1); echo "$o"; grep -q local <<<"$o" && grep -qi "trusted: 1" <<<"$o"'
check "Root is trusted through the daemon too" 'o=$(nix store info --store daemon 2>&1); echo "$o"; grep -qi "trusted: 1" <<<"$o"'
check "Your user can't write to the store directly" 'if asuser touch /nix/store/adamite-probe 2>&1; then rm -f /nix/store/adamite-probe; exit 1; fi'
check "Your user can't turn off the sandbox" '
    o=$(asuser nix build --no-link --print-out-paths --option sandbox false -f $W/probe.nix --argstr nonce nosandbox-$NONCE 2>&1); echo "$o"
    probe_ok "$(tail -n 1 <<<"$o")"'
check "Your user can't add a substituter" '
    o=$(asuser nix build --no-link --print-out-paths --option substituters https://example.invalid -f $W/probe.nix --argstr nonce subst-$NONCE 2>&1); echo "$o"
    grep -qiE "ignoring (untrusted|the client-specified)" <<<"$o"'

HAVE_NET=0
if curl -sf --max-time 15 https://cache.nixos.org/nix-cache-info >/dev/null; then
    HAVE_NET=1
    info "Fetch hello and coreutils for the next checks" 'nix build -o $W/hello nixpkgs#hello && nix build -o $W/coreutils nixpkgs#coreutils && readlink $W/hello $W/coreutils'
    [[ -x $W/hello/bin/hello && -x $W/coreutils/bin/sleep ]] || HAVE_NET=0
fi
ifnet check "Your user can't delete a path someone else keeps" '! asuser nix store delete $(readlink -f $W/hello)'

# --- 5. sandboxed builds -----------------------------------------------------
section "Sandboxed builds"
check "Your user's builds run sandboxed as a build user" 'p=$(asuser nix build --no-link --print-out-paths -f $W/probe.nix --argstr nonce user-$NONCE) && probe_ok "$p"'
check "Root's builds run sandboxed as a build user" 'p=$(nix build --no-link --print-out-paths -f $W/probe.nix --argstr nonce root-$NONCE) && probe_ok "$p"'
check "Root's builds through the daemon are sandboxed too" 'p=$(nix build --store daemon --no-link --print-out-paths -f $W/probe.nix --argstr nonce rootd-$NONCE) && probe_ok "$p"'
info  "Root may turn the sandbox off (trusted users only)" 'p=$(nix build --no-link --print-out-paths --option sandbox false -f $W/probe.nix --argstr nonce rootnosb-$NONCE) && cat "$p"'
check "Root and your user build at the same time" '
    nix build --no-link --print-out-paths -f $W/probe.nix --argstr nonce c1-$NONCE > $W/c1 2>&1 & a=$!
    asuser nix build --no-link --print-out-paths -f $W/probe.nix --argstr nonce c2-$NONCE > $W/c2 2>&1 & b=$!
    asuser nix build --no-link --print-out-paths -f $W/probe.nix --argstr nonce c3-$NONCE > $W/c3 2>&1 & c=$!
    rc=0; for p in $a $b $c; do wait $p || rc=1; done; tail -n 1 $W/c1 $W/c2 $W/c3; exit $rc'
ifnet check "Your user rebuilds hello from source, matching the binary cache" 'asuser nix build --no-link nixpkgs#hello && asuser nix build --no-link --rebuild nixpkgs#hello 2>&1 | tail -n 3'
check "Build users are gone once builds finish" 'sleep 2; ! nixbld_procs | grep .'

# --- 6. daemon lifecycle -----------------------------------------------------
section "Daemon lifecycle"
check "Stopping the daemon, then using nix, starts it again" '
    systemctl stop nix-daemon.service; systemctl is-active nix-daemon.service && exit 1
    asuser nix store info >/dev/null && systemctl is-active nix-daemon.service'
check "Restarting the socket keeps its label and accepts clients" '
    systemctl stop nix-daemon.service nix-daemon.socket && systemctl start nix-daemon.socket &&
    ls -Z $SOCK && ls -Z $SOCK | grep -q ":var_run_t:" && asuser nix store info >/dev/null'
check "daemon-reload keeps /nix mounted" 'systemctl daemon-reload && systemctl is-active nix.mount && [[ $(stat -c %d:%i /nix) == $(stat -c %d:%i /var/lib/nix) ]]'
ifnet check "Restarting the daemon mid-build leaves a working store" '
    cu=$(readlink -f $W/coreutils)
    asuser nix build --no-link --print-out-paths --impure -f $W/slow.nix --argstr nonce $NONCE --argstr cu $cu > $W/slow1 2>&1 & bp=$!
    for i in $(seq 60); do nixbld_procs | grep -q sleep && break; sleep 1; done
    nixbld_procs | grep sleep || { echo "the build never started"; cat $W/slow1; exit 1; }
    systemctl restart nix-daemon.service
    wait $bp; echo "client exit status across the restart: $?"; tail -n 2 $W/slow1
    asuser nix build --no-link --print-out-paths --impure -f $W/slow.nix --argstr nonce $NONCE --argstr cu $cu || exit 1
    for i in $(seq 30); do nixbld_procs | grep -q . || break; sleep 1; done
    ! nixbld_procs | grep .'
check "The store database and contents verify" 'nix-store --verify --check-contents 2>&1 | tail -n 5'

# --- 7. services and SELinux -------------------------------------------------
section "Services and SELinux"
ifnet check "A system service with DynamicUser runs a Nix binary" 'o=$(systemd-run --collect --wait --pipe --quiet -p DynamicUser=yes $(readlink -f $W/hello)/bin/hello); echo "$o"; [[ $o == "Hello, world!" ]]'
ifnet check "A root system service runs a Nix binary (domain shown)" 'o=$(systemd-run --collect --wait --pipe --quiet $(readlink -f $W/coreutils)/bin/cat /proc/self/attr/current | tr -d "\0"); echo "$o"; [[ -n $o ]]'
if systemctl is-active -q "user@$(id -u "$U").service"; then
    ifnet check "Your user's systemd services run a Nix binary" 'o=$(systemd-run -M "$U@" --user --collect --wait --pipe --quiet $(readlink -f $W/hello)/bin/hello); echo "$o"; [[ $o == "Hello, world!" ]]'
else
    report SKIP "Your user's systemd services run a Nix binary (no user manager running)"
fi
info  "Store labels" 'ls -Zd /nix/store /nix/var/nix/db /nix/var/nix/daemon-socket $SOCK; [[ -e $W/hello ]] && ls -Z $(readlink -f $W/hello)/bin/hello; matchpathcon /nix/store /var/lib/nix/store'
soft  "A relabel of /nix would change nothing (dry run)" '
    a=$(restorecon -nR -v /nix 2>&1); b=$(restorecon -nR -v /var/lib/nix 2>&1)
    echo "via /nix: $(grep -c . <<<"$a") changes"; head -n 5 <<<"$a"
    echo "via /var/lib/nix: $(grep -c . <<<"$b") changes"; head -n 5 <<<"$b"
    [[ -z $a && -z $b ]]'
check "SELinux denied nothing Nix-related during these checks" 'd=$(avcs_since '"$AUDIT_START"'); echo "$d"; [[ -z $d ]]'

# What a full relabel would do: it walks both paths to the same files, so labels can
# end up from either. These run last so their denials don't count above.
AUDIT_MID=$(audit_mark)
section "Simulated SELinux relabel (labels restored afterwards)"
save_labels sock /var/lib/nix/var/nix/daemon-socket
check "After relabeling via /var/lib/nix, a restarted socket still works" '
    restorecon -RF /var/lib/nix/var/nix/daemon-socket && ls -Zd /var/lib/nix/var/nix/daemon-socket $SOCK
    systemctl stop nix-daemon.service nix-daemon.socket && systemctl start nix-daemon.socket && ls -Z $SOCK && asuser nix store info >/dev/null'
restore_labels
systemctl stop nix-daemon.service nix-daemon.socket; systemctl start nix-daemon.socket
if ((HAVE_NET)); then
    H=$(readlink -f "$W/hello")
    mapfile -t closure < <(nix-store -qR "$H")
    save_labels store "${closure[@]}"
    restorecon -RF "${closure[@]}"   # through the /nix paths
    info "hello's closure relabeled via /nix" 'ls -Z '"$H"'/bin/hello'
    check "Your user runs a Nix binary relabeled via /nix" 'asuser '"$H"'/bin/hello'
    check "A system service runs a Nix binary relabeled via /nix" 'systemd-run --collect --wait --pipe --quiet -p DynamicUser=yes '"$H"'/bin/hello'
    restore_labels
    check "Original labels restored and hello runs again" 'ls -Z '"$H"'/bin/hello; asuser '"$H"'/bin/hello'
else
    report SKIP "Relabeled store binaries (no network)"
fi
info "SELinux denials during the simulation" 'avcs_since '"$AUDIT_MID"''
check "The socket is var_run_t again and the daemon answers" 'ls -Z $SOCK | grep -q ":var_run_t:" && asuser nix store info >/dev/null'

# --- 8. second user (opt-in) -------------------------------------------------
if [[ -n $TEMP_USER ]]; then
    section "Temporary second user $TEMP_USER"
    if useradd -m -s /bin/bash "$TEMP_USER"; then
        check "The second user reaches the daemon and isn't trusted" 'o=$(asuser2 nix store info 2>&1); echo "$o"; grep -qi "trusted: 0" <<<"$o"'
        check "The second user's builds run sandboxed as a build user" 'p=$(asuser2 nix build --no-link --print-out-paths -f $W/probe.nix --argstr nonce user2-$NONCE) && probe_ok "$p"'
        check "Both users get the same output for the same derivation" '
            a=$(asuser nix build --no-link --print-out-paths -f $W/probe.nix --argstr nonce shared-$NONCE)
            b=$(asuser2 nix build --no-link --print-out-paths -f $W/probe.nix --argstr nonce shared-$NONCE); echo "$a"; echo "$b"; [[ $a == "$b" ]]'
        ifnet check "The second user installs into its own profile and a login shell finds it" '
            asuser2 nix profile add $(readlink -f $W/hello) && asuser2 bash -lc "command -v hello && hello"'
        ifnet check "The second user can't delete a path someone else keeps" '! asuser2 nix store delete $(readlink -f $W/hello)'
    else
        report FAIL "Create the temporary user"
    fi
fi

# --- summary -----------------------------------------------------------------
summary=$(printf '%d passed, %d failed, %d warnings, %d skipped, in %ds' "$pass" "$fail" "$warn" "$skip" "$(($(date +%s) - T0))")
printf '\n%s\n' "$summary" | tee -a "$LOG"
chown "$U" "$LOG"
echo "Full log: $LOG"
((fail == 0))
