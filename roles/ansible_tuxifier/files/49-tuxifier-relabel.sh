#!/bin/sh
# Relabels the files that the role has changed in the installed system, just before the pivot, with setfiles and the file_contexts of the
# installed system. It runs BEFORE 50-selinux-loadpolicy.sh, which the role removes from the initramfs: no policy is loaded in the initramfs, so
# nothing restricts the hooks, and the systemd of the installed system loads the policy itself, as at any other boot. SOURCED by dracut (so: no
# exit in the body). Installed by the role when ansible_tuxifier__strict_selinux is true and safe mode is off.
#
# The role appends the files that it has changed to /.tuxifier-relabel in the installed system at key moments of the install, one path per
# line (relabel_collect.yml). Without that file nothing is done: an installed system that the role has not changed keeps its labels, right or
# wrong. The file is removed when this script is done.
tuxifier_relabel() {
    _nr="${NEWROOT:-/sysroot}"
    _list=/.tuxifier-relabel
    _ours=""
    _ro=0
    # What is mounted in the installed system during the install and has no files of the role: the virtual filesystems and python-nest.
    # And the EFI system partition: vfat has no labels (its context is a mount option), setfiles fails on it. And /run: a tmpfs
    # at boot, whatever the install leaves there has no default label.
    _skip='^$|^/(sys|dev|proc)(/|$)|^/local/conda(/|$)|^/boot/efi(/|$)|^/run(/|$)'
    _mount() { # mount the arguments and remember the mountpoint, the last argument, for the teardown
        for _m in "$@"; do :; done
        if mount "$@" 2>&1; then _ours="$_m $_ours"; return 0; fi
        warn "tuxifier relabel: mount of $_m failed"
        return 1
    }

    [ -e "$_nr$_list" ] || return 0
    _t0=$(date +%s)
    getarg "selinux=0" > /dev/null && return 0
    SELINUX="enforcing"
    SELINUXTYPE="targeted"
    # shellcheck disable=SC1090
    [ -e "$_nr/etc/selinux/config" ] && . "$_nr/etc/selinux/config"
    [ "$SELINUX" = "disabled" ] && return 0
    _fc="/etc/selinux/$SELINUXTYPE/contexts/files/file_contexts"
    if [ ! -x "$_nr/usr/sbin/setfiles" ] && [ ! -x "$_nr/sbin/setfiles" ]; then
        warn "tuxifier relabel: setfiles is not in $_nr, nothing is relabeled"
        return 0
    fi
    if [ ! -e "$_nr$_fc" ]; then
        warn "tuxifier relabel: $_fc is not in $_nr, nothing is relabeled"
        return 0
    fi
    info "tuxifier relabel: relabeling what the role has changed in $_nr"

    # The installed system is read-only until the relabel has finished.
    case ",$(grep " $_nr " /proc/mounts | head -1 | cut -d' ' -f4)," in *,ro,*) _ro=1 ;; esac
    [ "$_ro" = 1 ] && mount -o remount,rw "$_nr" 2>&1

    _mount -t proc proc "$_nr/proc"
    _mount -o bind /sys "$_nr/sys"

    # The filesystems of the installed system below its root, as the first boot would mount them.
    while read -r _dev _mp _type _fopts _rest; do
        case "$_dev" in '' | '#'*) continue ;; esac
        case "$_mp" in / | none | swap) continue ;; esac
        case "$_type" in swap | nfs | nfs4 | cifs | tmpfs | proc | sysfs | devpts | 9p | virtiofs | overlay | fuse*) continue ;; esac
        case ",$_fopts," in *,noauto,*) continue ;; esac
        [ -d "$_nr$_mp" ] || continue
        _mount -t "$_type" -o "$_fopts" "$_dev" "$_nr$_mp"
    done < "$_nr/etc/fstab"

    # One path per line in the list. The newline becomes a NUL, so that spaces in the names are kept, and restorecon is started once
    # for all the files: one start per file takes minutes on a full install. setfiles labels without a loaded policy, restorecon does not.
    _n=$(grep -cvE "$_skip" "$_nr$_list")
    _out=$(grep -vE "$_skip" "$_nr$_list" | chroot "$_nr" tr '\n' '\0' | chroot "$_nr" setfiles -i -F -0 -f - "$_fc" 2>&1)
    _rc=$?
    [ "$_rc" = 0 ] || warn "tuxifier relabel: setfiles exited with $_rc: $(printf '%s\n' "$_out" | head -5)"

    rm -f "$_nr$_list"
    sync
    for _t in $_ours; do umount "$_t" 2>&1; done
    [ "$_ro" = 1 ] && mount -o remount,ro "$_nr" 2>&1
    info "tuxifier relabel: $_n files in $(($(date +%s) - _t0)) seconds, setfiles exit $_rc"
}

# A failure here must not stop the boot.
( tuxifier_relabel ) || :
