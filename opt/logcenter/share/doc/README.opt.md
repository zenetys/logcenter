# Early-mounting /opt for systemd unit symlinks

We usually deploy logcenter in /opt. If /opt is a dedicated mountpoint,
i.e., not on the rootfs, it is not possible, by default, to use symlinks in
/etc/systemd/system pointing to /opt/logcenter/share/systemd/[...].

When /opt is a separate mount point, systemd unit files or drop-ins
symlinked to /opt are broken at boot: PID 1 loads units right after
switch-root, before /opt is mounted. Affected units are not found, and
drop-ins are silently ignored.

To fix it, mount /opt from the initramfs:
- x-initrd.mount in fstab
- rd.lvm.lv=\<vg>/\<opt_lv> on the kernel command line
- dracut rebuild

```bash
grep /opt /etc/fstab
sed -i -re '/\s\/opt\s/s!^(\S+\s+/opt\s+\S+\s+\S+)!\1,x-initrd.mount!' /etc/fstab
grep /opt /etc/fstab
# CHECK

systemctl daemon-reload
grubby --info=ALL |grep -E '^(kernel|args)'
new_rd=rd.lvm.lv=$(lvs --noheadings -o lv_full_name $(findmnt -no SOURCE /opt) |tr -d ' ')
args=$((grubby --info=DEFAULT | grep -oE 'rd\.lvm\.lv=[^" ]+'; echo "$new_rd") |sort -u |tr '\n' ' ')
declare -p new_rd args
# CHECK

grubby --update-kernel=ALL --args="$args"
grubby --info=ALL |grep -E '^(kernel|args)'
grep -F rd.lvm /boot/loader/entries/*conf
# CHECK

fs_type_slash=$(findmnt -no FSTYPE /)
fs_type_opt=$(findmnt -no FSTYPE /opt)
declare -p fs_type_slash fs_type_opt
# CHECK

if [[ "$fs_type_slash" != "$fs_type_opt" ]]; then
    { echo "filesystems+=\" $fs_type_opt \""
      [[ -x /usr/sbin/fsck.$fs_type_opt ]] && echo "install_items+=\" /usr/sbin/fsck.$fs_type_opt \""
    } > "/etc/dracut.conf.d/90-opt-$fs_type_opt.conf"
fi
grep GRUB_CMDLINE_LINUX /etc/default/grub
if ! grep GRUB_CMDLINE_LINUX /etc/default/grub |grep -qF "$new_rd"; then
    sed -i -re "/^GRUB_CMDLINE_LINUX=/{s@(rd\.lvm\.lv=[^ \"]+\s*)+@$args@}" /etc/default/grub
fi
grep GRUB_CMDLINE_LINUX /etc/default/grub
# CHECK

dracut -f -v --regenerate-all
```

Then, reboot the system.
