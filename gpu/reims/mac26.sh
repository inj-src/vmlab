#!/usr/bin/env bash
# mac26.sh: run the macOS 26 lab VM on reims-vgpu (Metal on the RTX 4050), as a user unit. It
# counts as "a VM" for one-VM-at-a-time.
#
#   mac26.sh start [--window]             boot and wait for SSH
#                                           --window: on the user's screen, maximized (closing
#                                             it hides it at once and shuts macOS down, as
#                                             stop does; MAC26_CLOSE=poweroff: it powers
#                                             off). macOS takes the maximized
#                                             window's pixels (1920x1048 on the 1920x1080
#                                             monitor) and keeps them: a resize scales the
#                                             picture. Maximized on a screen of another scale
#                                             (the laptop's 125% panel) it takes that screen's
#                                             pixels, so the picture is sharp on both.
#                                             The title bar's round button, or Ctrl+Alt+F,
#                                             fills the screen; Ctrl+Alt+F leaves it. Text and
#                                             pictures copied on either side paste on the
#                                             other (the guest's vmlab-spice-agent,
#                                             ../../mac/spice-agent); files and folders
#                                             dragged onto the window land on the guest's
#                                             desktop (drop, below)
#                                           Without --window: the same window, made
#                                             hidden, when a desktop can be reached
#                                             (`show` puts it on the screen). Hidden,
#                                             macOS is at 1920x1080; shown, it takes the
#                                             window's pixels, as with --window. No desktop,
#                                             or MAC26_HIDDEN_WINDOW=off: no window, 1920x1080.
#                                           With a window either way: the title bar's hide
#                                             button hides it (macOS keeps running), and the
#                                             VM has an icon in the desktop's tray (show or
#                                             hide, restart, shut down; ~/.local/bin/vm-tray)
#   mac26.sh show | hide                  the window on the screen, or off it (macOS runs on)
#   mac26.sh window                       the window: shown, hidden, or none
#   mac26.sh stop                         shut macOS down
#   mac26.sh kill                         power off now
#   mac26.sh status                       running or not, and why QEMU ended if reims ended it
#   mac26.sh ssh [command...]             dev@127.0.0.1 (password vmlab, passwordless sudo)
#   mac26.sh scp SRC... DEST              copy files; the guest is dev@127.0.0.1:PATH
#   mac26.sh drop PATH...                 files and folders onto the guest's desktop, as a drag
#                                         onto the window does it
#   mac26.sh gui shot FILE.png | click X Y | type 'text' | key cmd+q ...   (qdrive.py)
#   mac26.sh reset [--discard]            back to the clean snapshot
#   mac26.sh commit                       make the disk as it is the clean snapshot
#   mac26.sh state save NAME | load NAME [--discard] | rm NAME | list
#                                         named states (`vm save`, `vm states`; ../states.sh):
#                                         snapshots in the disk file beside `clean`. A commit
#                                         leaves them as they are
#   mac26.sh state save-live NAME         the same of the running VM, which runs on (the disk
#                                         only: the state starts with a fresh boot; ../live-save.py)
#
# The VM is mac26d, port 2227, on reims' `development` branch with the lab's patches
# (/vmlab/reims-dev, ../README.md). reims' `master` does not run macOS 26.7.1 here.
# Switches:
#   MAC26_WINDOW_SIZE=first|WxH|follow   the window. first (default): above. A size such as
#                                        1920x1080: macOS's whatever the window's, scaled into
#                                        it. follow: reims' own, every resize a new resolution
#   MAC26_WINDOW_X11=1                   the window under XWayland (it is Wayland's own
#                                        otherwise): xdotool and xwininfo can measure and
#                                        resize it, and it is soft on a scaled screen (../README.md)
#   MAC26_DISK=virtio|sata               the system disk; virtio is the default and six times
#                                        faster on small reads
#   MAC26_FIRMWARE=stock                 reims' firmware as it is (TianoCore's logo at the
#                                        start); otherwise a quiet copy of it, a black screen
#   MAC26_SHARE=DIR|off                  the host folder macOS sees as smb://10.0.2.4/qemu
#                                        (in the guest: ~/share). Default /vmlab/share, the
#                                        same folder as the Windows VM's. QEMU starts a
#                                        private smbd for it (../share-smbd.sh); the host's
#                                        own Samba services are masked.
#   VMLAB_CACHE=DIR|off                  where the build cache is: a second disk, ~/cache in
#                                        the guest, that reset and commit leave alone
#                                        (checkouts, their build output, cargo's downloads).
#                                        Default ~/.local/share/vmlab/cache on the system
#                                        disk, at the user's wish (2026-11-12), not on /vmlab:
#                                        at most 25 GB, as large as what is in it. Missing, it
#                                        is made from the empty formatted one,
#                                        /vmlab/images/mac-cache-empty.qcow2 (so deleting the
#                                        file empties the cache), or blank where that is
#                                        missing too (mac/setup-cache.sh formats it)
#   MAC26_HUGE_PAGES=on, MAC26_CPU_EXTRA=+flag,...
#   MAC26_LOG, MAC26_STATS, MAC26_TRACE  for diagnosis (../README.md)
set -euo pipefail
# The system's qemu-img: the Android SDK's emulator/ (ahead of it in PATH) has one of its own,
# QEMU 2.12, which knows no extended_l2 and refused to make the working disk (2026-12-04)
qemu-img(){ /usr/bin/qemu-img "$@"; }

R=/vmlab/reims-dev/bin/reims NAME=mac26d PORT=2227
V=${R%/bin/reims}/data/reims-ctl/vms/$NAME
UNIT=vmlab-$NAME
KEY=$HOME/.ssh/vmlab_ed25519
VCPUS=0-7                     # host CPUs for the guest's CPUs: the fast cores (../pin.py)
SSH_OPTS=(-i "$KEY" -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile="$V/known_hosts"
  -o ConnectTimeout=5 -o BatchMode=yes -o LogLevel=ERROR)

die(){ echo "mac26: $*" >&2; exit 1; }
alive(){ systemctl --user is-active --quiet "$UNIT"; }
guest(){ ssh "${SSH_OPTS[@]}" -p "$PORT" dev@127.0.0.1 "$@"; }
stopped(){ alive && die "stop it first (mac26.sh stop)"; return 0; }
STATES=/vmlab/images/states/mac ST_VM=mac     # the marks and notes of the named states; the states are in the disk file
. /vmlab/tools/vmlab/gpu/states.sh
. /vmlab/tools/vmlab/gpu/window.sh
# NAME, "-" (a snapshot's own size is not recorded anywhere), time saved
snapshots(){ qemu-img info -U --output=json "$V/disk.qcow2" | python3 -I -c '
import json, sys
for s in json.load(sys.stdin).get("snapshots", []):
    if s["name"] != "clean": print(s["name"], "-", s["date-sec"], sep="\t")'; }
has_snapshot(){ snapshots | cut -f1 | grep -qx -- "$1"; }

start(){
  local window=none a
  for a in "$@"; do case $a in
    --window) window=shown ;;
    *) die "usage: mac26.sh start [--window]" ;;
  esac; done
  # No --window: the window is made all the same, hidden, where a desktop can be reached, so
  # `show` (vm view) can put it on the screen later (../window.sh). macOS stays at 1920x1080.
  # A QEMU built before reims' window-shown-and-hidden-on-request.dev.patch has none of it:
  # the window as before, and no tray.
  local qemu=${R%/bin/reims}/data/reims-ctl/qemu/current/bin/qemu-system-x86_64 hideable=
  grep -aq REIMS_VGPU_WINDOW_HIDDEN "$qemu" && hideable=1
  [[ $window == none && -n $hideable && ${MAC26_HIDDEN_WINDOW:-on} != off ]] && desktop && window=hidden
  # The window was closed a moment ago and macOS is still shutting down (closed, below): the
  # start waits for it, 40 s at most.
  if alive && [[ -e $V/closing ]]; then
    for _ in $(seq 80); do alive || break; sleep 0.5; done
  fi
  alive && die "already running"
  rm -f "$V/closing"
  [[ $(virsh -c qemu:///system list --name | grep -c .) == 0 ]] || die "a libvirt VM is running: one VM at a time"
  systemctl --user is-active --quiet vmlab-win-venus && die "the Windows GPU VM is running: one VM at a time"

  # reims prints the QEMU command for the VM's current settings; some lines of it change here
  mkdir -p "$V/logs"
  "$R" command "$NAME" -o "$V/run.sh" > /dev/null
  # The system disk as virtio-blk on a thread of its own, in place of reims' emulated SATA disk:
  # small reads take 29 us, not 183, and cold app launches a fifth less time (../README.md).
  # macOS has the driver. MAC26_DISK=sata keeps reims' line.
  local disk=${MAC26_DISK:-virtio}
  if [[ $disk == virtio ]]; then
    sed -i "s|^  -device 'ide-hd,bus=sata.3,drive=disk,rotation_rate=1' \\\\\$|  -object 'iothread,id=io0' \\\\\n  -device 'virtio-blk-pci,drive=disk,iothread=io0,addr=0x8' \\\\|" "$V/run.sh"
    grep -q "virtio-blk-pci,drive=disk" "$V/run.sh" || die "could not make the disk virtio-blk in run.sh"
  fi
  # MAC26_DISK_CACHE=none (the default since 2026-11-23): both disks bypass the host's page
  # cache (O_DIRECT, io_uring), as the Windows VM's do, and the system disk passes APFS's TRIM
  # on (discard=unmap). Through the cache a disk read is cached twice, by macOS and by Linux,
  # and Linux's copy pushes host programs out of memory: after a session the system disk had
  # 3.5 GiB in it. A clean release build of ripgrep took as long either way (32-36 s, 4 runs
  # each). MAC26_DISK_CACHE=writeback: QEMU's default cache, as before.
  local dcache=${MAC26_DISK_CACHE:-none} dopts=""
  case $dcache in
    none) dopts="cache.direct=on,aio=io_uring,discard=unmap,"
      sed -i "s|^  -drive 'id=disk,if=none,format=qcow2,|&$dopts|" "$V/run.sh"
      grep -q "id=disk,if=none,format=qcow2,$dopts" "$V/run.sh" || die "could not set the disk's cache mode in run.sh" ;;
    writeback) ;;
    *) die "MAC26_DISK_CACHE is none or writeback, not $dcache" ;;
  esac
  # The firmware with a quiet start, as the Windows VM's (../win3d/firmware/make-firmware.py):
  # no TianoCore logo and no "BdsDxe: loading Boot..." lines, so the screen stays black until
  # macOS draws. reims' own OVMF_CODE.fd stays as it is; the quiet one is made from it, and
  # again when it changes. MAC26_FIRMWARE=stock keeps reims' line.
  if [[ ${MAC26_FIRMWARE:-} != stock ]]; then
    local fw=$V/OVMF_CODE.fd quiet=$V/OVMF_CODE.vmlab.fd
    if [[ ! -f $quiet || $(cat "$quiet.sha256" 2>/dev/null) != $(sha256sum "$fw" | cut -d' ' -f1) ]]; then
      python3 "$(dirname "$(readlink -f "$0")")/../win3d/firmware/make-firmware.py" "$fw" "$quiet" \
        > "$V/logs/firmware.log" 2>&1 || rm -f "$quiet"
    fi
    if [[ -f $quiet ]]; then
      sed -i "s|file=$fw'|file=$quiet'|" "$V/run.sh"
      grep -q "file=$quiet'" "$V/run.sh" || die "could not give run.sh the quiet firmware"
    else
      echo "mac26: no quiet firmware ($V/logs/firmware.log): TianoCore's logo will show" >&2
    fi
  fi
  local share=${MAC26_SHARE:-/vmlab/share}
  if [[ $share != off && -x /usr/sbin/smbd ]]; then
    mkdir -p "$share"
    # (not QEMU's own smb=: ../share-smbd.sh says why)
    local smbd="guestfwd=tcp:10.0.2.4:445-cmd:/vmlab/tools/vmlab/gpu/share-smbd.sh $share $V/smb"
    rm -rf "$V/smb"
    sed -i "s|^\(  -netdev 'user,id=net0,[^']*\)'|\1,$smbd'|" "$V/run.sh"
    grep -q ",$smbd'" "$V/run.sh" || die "could not give run.sh the shared folder"
  fi
  local cache=${VMLAB_CACHE:-$HOME/.local/share/vmlab/cache} empty=/vmlab/images/mac-cache-empty.qcow2
  if [[ $cache != off ]]; then
    mkdir -p "$cache"
    if [[ ! -f $cache/mac.qcow2 ]]; then
      if [[ -f $empty ]]; then cp "$empty" "$cache/mac.qcow2"; else qemu-img create -q -f qcow2 -o extended_l2=on "$cache/mac.qcow2" 25G; fi
    fi
    local cio=""; [[ $dcache == none && $disk == virtio ]] && cio=",iothread=io0"
    sed -i "s|^  -netdev 'user,id=net0,|  -drive 'id=cache,if=none,format=qcow2,${dopts%discard=unmap,}discard=unmap,file=$cache/mac.qcow2' \\\\\n  -device 'virtio-blk-pci,drive=cache,serial=vmlabcache$cio,addr=0xa' \\\\\n&|" "$V/run.sh"
    grep -q "virtio-blk-pci,drive=cache" "$V/run.sh" || die "could not give run.sh the build cache disk"
  fi
  # MAC26_CPU_EXTRA: more flags for the guest CPU, e.g. +sha-ni
  [[ -n ${MAC26_CPU_EXTRA:-} ]] && sed -i "s|^\(  -cpu '[^']*\),check'|\1,$MAC26_CPU_EXTRA,check'|" "$V/run.sh"
  # For diagnosis: MAC26_LOG replaces reims' log filter (its timing lines:
  # warn,reims_vgpu_vulkan::gpu::timing=debug), MAC26_STATS=1 adds a line of frame statistics a second.
  [[ -n ${MAC26_LOG:-} ]] && sed -i "s|^export REIMS_VGPU_LOG=.*|export REIMS_VGPU_LOG=$MAC26_LOG|" "$V/run.sh"
  [[ -n ${MAC26_STATS:-} ]] && sed -i 's|^export REIMS_VGPU_LOG=|export REIMS_VGPU_STATS=1\n&|' "$V/run.sh"
  # MAC26_TRACE=FILE: reims' timeline of guest doorbells, interrupts, commits and presents (large).
  [[ -n ${MAC26_TRACE:-} ]] && sed -i "s|^export REIMS_VGPU_LOG=|export REIMS_VGPU_TRACE=$MAC26_TRACE\n&|" "$V/run.sh"
  # Sound only for a window started shown, as the Windows VM has it: hidden or headless, nobody
  # listens, and PipeWire's stream overflowed into qemu.log ~190 lines a second.
  # MAC26_AUDIO=pipewire keeps sound always.
  if [[ $window != shown && ${MAC26_AUDIO:-} != pipewire ]]; then
    sed -i "s|^  -audiodev 'pipewire,id=snd0'|  -audiodev 'none,id=snd0'|" "$V/run.sh"
    grep -q "^  -audiodev 'none,id=snd0'" "$V/run.sh" || die "could not turn the sound off in run.sh"
  fi
  local env=()
  systemctl --user stop vmlab-tray-mac 2>/dev/null || true
  rm -f "$V/window.ctl" "$V/window.state"
  if [[ $window != none ]]; then
    [[ -z $hideable ]] || mkfifo -m 600 "$V/window.ctl"
    for a in WAYLAND_DISPLAY DISPLAY XDG_RUNTIME_DIR DBUS_SESSION_BUS_ADDRESS; do [[ -n ${!a:-} ]] && env+=(--setenv="$a=${!a}"); done
    # As the user asked for both VMs: the window opens maximized (our switch in reims' window
    # code, ../README.md).
    # SDL_APP_ID: the desktop's icon for the window (vmlab-macos26.desktop); _TITLE: its
    # title (also ours). VMLAB_AGENT_SOCKET: the clipboard (agent_link, below).
    # VMLAB_DROP_COMMAND: what the window gives dropped files to (drop, below).
    env+=(--setenv=REIMS_VGPU_WINDOW_MAXIMIZED=1 --setenv=SDL_APP_ID=vmlab-macos26
      --setenv="REIMS_VGPU_WINDOW_TITLE=macOS 26 Tahoe" --setenv="VMLAB_AGENT_SOCKET=$V/agent.sock"
      --setenv="VMLAB_DROP_COMMAND=$(readlink -f "$0") drop")
    # The guest keeps the resolution it starts with (our switch too, ../README.md): reims' own
    # window makes every resize a new macOS resolution.
    # While the window is hidden macOS is at 1920x1080, for an agent's run; shown, it takes the
    # window's pixels (REIMS_VGPU_WINDOW_HIDDEN_MODE, patches/window-hidden-mode.dev.patch). A
    # QEMU built before that cannot change it on showing: a hidden start keeps 1920x1080.
    [[ $window == hidden ]] && env+=(--setenv=REIMS_VGPU_WINDOW_HIDDEN=1)
    local mode=${MAC26_WINDOW_SIZE:-first}
    if grep -aq REIMS_VGPU_WINDOW_HIDDEN_MODE "$qemu"; then env+=(--setenv=REIMS_VGPU_WINDOW_HIDDEN_MODE=1920x1080)
    elif [[ $window == hidden ]]; then mode=1920x1080; fi
    env+=(--setenv="REIMS_VGPU_WINDOW_MODE=$mode")
    # `show` and `hide` reach the window through the FIFO, which the title bar's hide button
    # writes to too; the window writes shown or hidden to the file (../window.sh).
    env+=(--setenv="VMLAB_WINDOW_CONTROL=$V/window.ctl" --setenv="VMLAB_WINDOW_STATE_FILE=$V/window.state")
    # The title bar's save button runs VMLAB_SAVE_COMMAND (libdecor-vmlab), `vm save --button`.
    env+=(--setenv="VMLAB_SAVE_COMMAND=/vmlab/tools/vmlab/home/.local/bin/vm save mac --button")
    # The window's close button shuts macOS down (closed, below; our switch in reims' window
    # code, which hides the window at the click either way). Without the switch reims powers
    # the VM off, a power cut to whatever is open in macOS: MAC26_CLOSE=poweroff keeps that.
    [[ ${MAC26_CLOSE:-shutdown} == poweroff ]] ||
      env+=(--setenv="REIMS_VGPU_WINDOW_CLOSE_COMMAND=$(readlink -f "$0") closed")
    # The window is Wayland's own (SDL alone would pick XWayland here, mutter 46 having no
    # fifo-v1): on a scaled screen (the laptop's panel, 125%) mutter 46 stretches an XWayland
    # window, and only a Wayland one gets the screen's own pixels. Three things make it safe
    # (../README.md):
    # - the title bar is drawn by libdecor's cairo plugin, in the lab's build that looks like
    #   the desktop's own title bars and has the full screen button (./libdecor-cairo, built by
    #   ./libdecor-vmlab/build.sh). The GTK plugin that is installed runs GTK on reims' UI
    #   thread while QEMU's main thread runs GTK's callbacks, and QEMU ends with a segfault
    #   (in libcanberra-gtk3-module.so, 5 s after the window opens).
    # - the lab's SDL does not export its windows (xdg-foreign; ./sdl3-src-3.4.18-vmlab): with
    #   the export, a QEMU that ends without cleaning up crashes mutter 46.2, which on the
    #   real desktop ends the whole session.
    # - macOS takes the maximized window's pixels, again on a screen of another scale
    #   (REIMS_VGPU_WINDOW_MODE=first).
    # MAC26_WINDOW_X11=1: the window under XWayland (softer on a scaled screen).
    if [[ -n ${MAC26_WINDOW_X11:-} ]]; then
      env+=(--setenv=SDL_VIDEO_DRIVER=x11)
    elif [[ -n ${WAYLAND_DISPLAY:-} ]]; then
      # the title's font is the desktop's, as GTK's title bars have it
      local font aa
      font=$(gsettings get org.gnome.desktop.interface font-name 2>/dev/null | tr -d "'" || true)
      aa=$(gsettings get org.gnome.desktop.interface font-antialiasing 2>/dev/null | tr -d "'" || true)
      env+=(--setenv=SDL_VIDEO_DRIVER=wayland
        --setenv="LIBDECOR_PLUGIN_DIR=$(dirname "$(readlink -f "$0")")/libdecor-cairo"
        --setenv="VMLAB_DECOR_FONT=${font:-Ubuntu Sans 11}" --setenv="VMLAB_DECOR_FONT_AA=${aa:-rgba}")
    fi
    # MAC26_WAYLAND_DEBUG=1, for tests: libwayland's trace of the window's requests in qemu.log.
    [[ -n ${MAC26_WAYLAND_DEBUG:-} ]] && env+=(--setenv=WAYLAND_DEBUG=1)
    # MAC26_SDL_XDG_EXPORT=1, for tests in a nested compositor ONLY: SDL exports the window
    # again, to see the compositor crash it causes. Never on the real desktop.
    [[ -n ${MAC26_SDL_XDG_EXPORT:-} ]] && env+=(--setenv=VMLAB_SDL_XDG_EXPORT=1)
  else
    sed -i 's|^unset REIMS_VGPU_WINDOW.*|export REIMS_VGPU_WINDOW=0|' "$V/run.sh"
    grep -q '^export REIMS_VGPU_WINDOW=0' "$V/run.sh" || die "could not make run.sh headless"
  fi

  # No huge pages for guest RAM (prctl 41 is PR_SET_THP_DISABLE, kept across exec): with them
  # reims ends the VM at about every second boot here (../README.md). MAC26_HUGE_PAGES=on tries.
  local thp=(python3 -I -c 'import ctypes,os,sys; ctypes.CDLL(None).prctl(41,1,0,0,0); os.execv(sys.argv[1],sys.argv[1:])')
  [[ ${MAC26_HUGE_PAGES:-off} == on ]] && thp=()
  : > "$V/logs/qemu.log"
  systemctl --user reset-failed "$UNIT" 2>/dev/null || true
  st_ran
  # CPUWeight 50: the desktop comes first when both want the CPUs (win-venus.sh says why)
  systemd-run --user --quiet --collect --unit="$UNIT" -p CPUWeight=50 "${env[@]}" \
    -p StandardOutput="append:$V/logs/qemu.log" -p StandardError="append:$V/logs/qemu.log" "${thp[@]}" "$V/run.sh"
  if [[ $window != none ]]; then agent_link; [[ -z $hideable ]] || tray mac "$UNIT" "$V/window.state"; fi
  for _ in $(seq 20); do python3 -I "${0%/*}/../pin.py" "$V/qmp.sock" "$VCPUS" 2>/dev/null && break; sleep 0.5; done
  for _ in $(seq 180); do
    alive || die "QEMU ended: $(tail -3 "$V/logs/qemu.log")"
    guest true 2>/dev/null && { echo "started: ssh port $PORT, log $V/logs/qemu.log"; return; }
    sleep 1
  done
  die "no SSH after 3 min (mac26.sh gui shot FILE.png shows the screen)"
}

# The link to the guest's agent (vmlab-spice-agent, ../../mac/spice-agent: the clipboard). The
# agent listens on a Unix socket in the guest; SSH carries it to $V/agent.sock, which the window
# connects to (VMLAB_AGENT_SOCKET; our agent.rs in reims' window code) and tries again every
# 2 s. A unit of its own that lives and ends with the VM's: SSH ends when macOS restarts, and
# is started again until it is back. It was a virtio serial port until 2026-11-13: macOS
# stopped reading that at random, and the clipboard was dead until the guest restarted
# (../README.md).
AGENT_SOCK=/Users/dev/Library/Caches/vmlab-spice-agent.sock
agent_link(){
  systemctl --user stop "$UNIT-agent" 2>/dev/null || true
  systemctl --user reset-failed "$UNIT-agent" 2>/dev/null || true
  rm -f "$V/agent.sock"
  systemd-run --user --quiet --collect --unit="$UNIT-agent" \
    -p BindsTo="$UNIT.service" -p After="$UNIT.service" \
    -p Restart=always -p RestartSec=2 -p StartLimitIntervalSec=0 \
    -p StandardOutput=null -p StandardError=null \
    ssh "${SSH_OPTS[@]}" -p "$PORT" -N -T -o ExitOnForwardFailure=yes -o StreamLocalBindUnlink=yes \
      -o ServerAliveInterval=15 -o ServerAliveCountMax=3 -L "$V/agent.sock:$AGENT_SOCK" dev@127.0.0.1
}

stop(){
  alive || { echo "not running"; return; }
  guest 'sudo shutdown -h now' > /dev/null 2>&1 || true
  for _ in $(seq 180); do alive || { echo stopped; return; }; sleep 0.5; done
  echo "macOS did not shut down in 90 s, powering off"; systemctl --user stop "$UNIT"; echo stopped
}

# The window's close button: run by reims' window code inside QEMU's unit
# (REIMS_VGPU_WINDOW_CLOSE_COMMAND), after it has hidden the window. macOS shuts down as for
# stop. A failure here has the window code power the VM off: no SSH (macOS still starting, or
# hung), or macOS still up after 30 s. Its lines go to qemu.log.
closed(){
  : > "$V/closing"
  guest true 2>/dev/null || { echo "mac26 $(date +%T): window closed, no SSH to macOS: powering off"; exit 1; }
  echo "mac26 $(date +%T): window closed, macOS shuts down"
  guest 'sudo shutdown -h now' > /dev/null 2>&1 || true
  for _ in $(seq 60); do alive || exit 0; sleep 0.5; done
  echo "mac26 $(date +%T): macOS still up after 30 s: powering off"; exit 1
}

# Files and folders dragged onto the window: run by reims' window code inside QEMU's unit
# (VMLAB_DROP_COMMAND) with one drag's paths. They go to macOS as a tar stream over SSH into a
# folder of their own on the desktop's volume, and move onto the desktop once all of them are
# whole, each under a free name ("name 2.ext", as the Finder numbers them). Not through the
# SPICE agent: that was the way once, and macOS stopped reading the agent's serial port some
# tens of megabytes into a file (../README.md). A drag that takes more than 2 s says so in a desktop notification, which its
# end replaces; a failure always does. Its lines go to qemu.log.
#
# place.sh: what moves a drag's folder onto the desktop, read by /bin/sh in the guest.
drop_place='
s="$HOME/Library/Caches/vmlab-drop/$1"; d="$HOME/Desktop"
cd "$s" || exit 1
left=0
for n in * .[!.]* ..?*; do
  [ -e "$n" ] || [ -L "$n" ] || continue
  case $n in ?*.?*) stem=${n%.*} ext=.${n##*.} ;; *) stem=$n ext= ;; esac
  # a folder keeps its whole name before the number, but for an app
  if [ -d "$n" ] && [ ! -L "$n" ]; then case $n in *.app) ;; *) stem=$n ext= ;; esac; fi
  t=$n; i=2
  while [ -e "$d/$t" ] || [ -L "$d/$t" ]; do t="$stem $i$ext"; i=$((i + 1)); done
  if mv -n -- "./$n" "$d/$t"; then printf "%s\\n" "$t"; else left=1; fi
done
cd / && rmdir "$s" && exit $left'
# gv TEXT: TEXT as a GVariant string, for gdbus
gv(){ local t=${1//\\/\\\\}; t=${t//\"/\\\"}; t=${t//$'\n'/ }; printf '"%s"' "$t"; }
# drop_note ID SUMMARY BODY [transient]: a desktop notification in the VM's name, in place of
# the one with that id (0: a new one). Prints its id. Silent where the desktop has none.
drop_note(){
  local hints="{'desktop-entry': <'vmlab-macos26'>"
  [[ -n ${4:-} ]] && hints+=", 'transient': <true>"
  gdbus call --session --dest org.freedesktop.Notifications --object-path /org/freedesktop/Notifications \
    --method org.freedesktop.Notifications.Notify '"macOS 26 Tahoe"' "uint32 $1" '""' "$(gv "$2")" "$(gv "$3")" \
    '[]' "$hints}" 'int32 -1' 2>/dev/null | sed -n 's/^(uint32 \([0-9]*\),)$/\1/p' || true
}
# drop_send ID [-h] PATH...: the paths into the drag's folder in the guest. -h: what a link
# points at, not the link. tar's 1 (a file changed while it was read) passes.
drop_send(){
  local id=$1 f; shift
  local -a tar=(tar -cf - --format=posix) st
  [[ $1 == -h ]] && { tar+=(-h); shift; }
  # ./NAME: a name may start with a dash, and "--" would end tar's options, -C among them
  for f in "$@"; do tar+=(-C "$(dirname -- "$f")" "./$(basename -- "$f")"); done
  # folders a drag left behind (the VM powered off in the middle) go after a day
  "${tar[@]}" | guest "mkdir -p Library/Caches/vmlab-drop/$id && cd Library/Caches/vmlab-drop &&
    find . -mindepth 1 -maxdepth 1 -mmin +1440 -exec rm -rf {} + && tar -xf - -C $id"
  st=("${PIPESTATUS[@]}"); (( st[0] <= 1 && st[1] == 0 ))
}
# drop_land ID: the drag's folder onto the desktop; the names they got are added to `landed`.
drop_land(){
  local names st=0
  names=$(guest /bin/sh -s -- "$1" <<< "$drop_place") || st=1
  landed+=$names$'\n'; return $st
}
drop(){
  (( $# )) || die "usage: mac26.sh drop PATH..."
  local f b what id t timer nid=0 why="" landed="" ok=1
  local -a main=() alone=(); local -A seen=()
  [[ $# == 1 ]] && what=$(basename -- "$1") || what="$# items"
  for f in "$@"; do
    f=$(realpath -s -- "$f"); b=${f##*/}
    # one tar for the drag, but for a link (followed) and a name the drag has twice
    if [[ -L $f || -n ${seen[$b]:-} ]]; then alone+=("$f"); else main+=("$f"); seen[$b]=1; fi
  done
  id=$(date +%s)-$$
  t=$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/vmlab-drop.XXXXXX")
  # the notification that it is under way, unless the end comes first (the lock says which)
  ( sleep 2; mkdir "$t/lock" 2>/dev/null || exit 0; drop_note 0 "Copying to the Mac" "$what" > "$t/id" ) &
  timer=$!
  if ! alive; then why="the Mac is not running"
  elif ! guest true 2>/dev/null; then why="macOS does not answer yet"
  else
    if (( ${#main[@]} )); then { drop_send "$id" "${main[@]}" && drop_land "$id"; } 2> "$t/err" || ok=0; fi
    # each of these lands by itself, so that two of one name both do
    for f in "${alone[@]}"; do
      (( ok )) || break
      if [[ -L $f ]]; then drop_send "$id" -h "$f"; else drop_send "$id" "$f"; fi 2>> "$t/err" &&
        drop_land "$id" 2>> "$t/err" || ok=0
    done
    if (( ! ok )); then
      why=$(grep -v -e '^$' -e 'due to previous errors' -e 'from previous errors' "$t/err" | tail -1 | cut -c1-200) || true
      why=${why#tar: }; why=${why#"./$what: "}; why=${why:-it did not get there}
      guest "rm -rf Library/Caches/vmlab-drop/$id" 2>/dev/null || true
    fi
  fi
  if mkdir "$t/lock" 2>/dev/null; then kill "$timer" 2>/dev/null || true
  else wait "$timer" || true; nid=$(< "$t/id"); fi
  rm -f "$t/id" "$t/err"; rmdir "$t/lock" "$t"
  landed=$(grep -v '^$' <<< "$landed" | paste -sd'|' | sed 's/|/, /g') || true
  if [[ -n $why ]]; then
    drop_note "${nid:-0}" "Not copied to the Mac" "$what: $why${landed:+ (on the desktop: $landed)}" > /dev/null
    echo "mac26 $(date +%T): drop: $what not copied: $why${landed:+ (on the desktop: $landed)}"; exit 1
  fi
  (( ${nid:-0} )) && drop_note "$nid" "On the Mac's desktop" "$landed" transient > /dev/null
  echo "mac26 $(date +%T): drop: on the desktop: $landed"
}

case ${1:-} in
  start) shift; start "$@" ;;
  stop) stop ;;
  closed) closed ;;
  drop) shift; drop "$@" ;;
  kill) systemctl --user stop "$UNIT" 2>/dev/null || true; echo killed ;;
  show|hide) alive || die "not running"; window_ask "$1" "$V/window.ctl" "$V/window.state" ;;
  window) alive && [[ -p $V/window.ctl ]] && cat "$V/window.state" 2>/dev/null || echo none ;;
  status) alive && echo running || { echo "not running"
    # QEMU ends itself where reims cannot do what the guest asked; say so (../README.md)
    grep -m1 -o 'reims-vgpu: fatal:.\{0,260\}' "$V/logs/qemu.log" 2>/dev/null || true; } ;;
  ssh) shift; guest "$@" ;;
  scp) shift; scp -q "${SSH_OPTS[@]}" -P "$PORT" "$@" ;;
  gui) shift; exec python3 -I /vmlab/tools/vmlab/gpu/reims/qdrive.py "$V/qmp.sock" "$@" ;;
  reset) stopped; st_guard "${2:-}"
    qemu-img snapshot -a clean "$V/disk.qcow2"; st_mark clean; echo "reset to the clean snapshot" ;;
  commit) stopped
    qemu-img snapshot -l "$V/disk.qcow2" | grep -qw clean && qemu-img snapshot -d clean "$V/disk.qcow2"
    qemu-img snapshot -c clean "$V/disk.qcow2"; st_mark clean; echo "the disk as it is now is the clean snapshot" ;;
  state) [[ ${2:-} == list || ${2:-} == default-size || ${2:-} == save-live ]] || stopped
    case ${2:-} in
      save) st_valid "${3:-}"
        if has_snapshot "$3"; then qemu-img snapshot -d "$3" "$V/disk.qcow2"; fi
        qemu-img snapshot -c "$3" "$V/disk.qcow2"; st_mark "$3"; echo "saved: $3" ;;
      save-live) # a snapshot of the running VM's disk, the VM running on (../live-save.py)
        st_valid "${3:-}"; alive || die "not running: 'state save' saves a stopped VM"
        # what macOS holds in memory goes to the disk first; APFS keeps itself whole either way
        timeout 30 ssh -o BatchMode=yes -o ConnectTimeout=5 mac sync < /dev/null ||
          echo "mac26.sh: macOS was not asked to write its disk first (no SSH); saved as it is" >&2
        python3 -I /vmlab/tools/vmlab/gpu/live-save.py mac "$V/qmp.sock" "$3" > /dev/null || die "not saved"
        st_mark "$3"; st_ran; echo "saved: $3 (the VM runs on)" ;;
      load) st_valid "${3:-}"; has_snapshot "$3" || die "no state '$3'"
        st_guard "${4:-}"; qemu-img snapshot -a "$3" "$V/disk.qcow2"; st_mark "$3"; echo "loaded: $3" ;;
      rm) st_valid "${3:-}"; has_snapshot "$3" || die "no state '$3'"
        qemu-img snapshot -d "$3" "$V/disk.qcow2"; st_forget "$3"; echo "deleted: $3" ;;
      list) # NAME, bytes (what it takes beside the default state: ../qcow2-sizes.py), time saved
        snapshots | sort | join -t $'\t' - <(python3 -I /vmlab/tools/vmlab/gpu/qcow2-sizes.py "$V/disk.qcow2" clean | sort) |
          awk -F'\t' -v OFS='\t' '{ print $1, $4, $3 }' ;;
      default-size) python3 -I /vmlab/tools/vmlab/gpu/qcow2-sizes.py "$V/disk.qcow2" clean | awk -F'\t' '$1 == "clean" { print $2 }' ;;
      *) die "usage: mac26.sh state save NAME | save-live NAME | load NAME [--discard] | rm NAME | list | default-size" ;;
    esac ;;
  *) sed -n '2,43p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac
