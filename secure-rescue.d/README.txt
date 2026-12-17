ARCHLINUX MAINTENANCE & RESCUE SCRIPTS
======================================


POSIX-compliant /bin/sh scripts for installation, snapshot backups,
system restoration, and a bootable ArchISO rescue entry under
systemd-boot.


OVERVIEW
--------

common/                     Shared helpers (Log, Required, tools_required,
                            PromptDevice, MountTarget, etc.)

install.sh                  Setup / installation on the target system

snapshot-system.sh          Incremental backup of / and /boot to
                            /home/data/backups (rsync + --link-dest, rotation)

restore-system.sh           Restore a snapshot in a running or prepared
                            system

rescue-restore.sh           Restore from a rescue/live environment
                            (interactive partition prompts and mounts)

setup-archiso-rescue.sh     Downloads the latest ArchISO, verifies SHA-256,
                            copies kernel/initramfs to /boot/archiso, and
                            creates the systemd-boot entry


REQUIREMENTS
------------

- Root privileges (sudo or root shell) for system, boot, and backup
  operations.
- Missing tools (rsync, curl, sha256sum, blkid, findmnt, mount, umount,
  awk, mktemp, arch-chroot, etc.) are installed on demand via
  tools_required or Required tools.
- For snapshot-system.sh, /home/data (e.g. sdb1) must be mounted.


USAGE
-----

1. Installation / Setup:
   sudo ./install.sh

2. Create a snapshot (snapshot-system.sh):
   Creates a snapshot of / and /boot under
   /home/data/backups/<YYYYMMDD_HHMMSS> (excluding /archiso/* as well as
   pseudo and temporary filesystems), reuses the last complete snapshot via
   --link-dest, rotates old snapshots (default: max. 3), and updates
   /home/data/backups/latest.
   sudo ./snapshot-system.sh

3. Restore system (restore-system.sh):
   Restores the system from a snapshot.
   sudo ./restore-system.sh

4. Rescue restore (rescue-restore.sh):
   Prompts for target partitions (PromptDevice), mounts them
   (MountTarget), and restores the backup. Typical devices on this system:
   - ROOT:              /dev/sdc3 (or sdc3)
   - BOOT:              /dev/sdc1 (or sdc1)
   - DATA (/home/data): /dev/sdb1 (or sdb1)
   sudo ./rescue-restore.sh

5. Add ArchISO to systemd-boot (setup-archiso-rescue.sh):
   Verifies sha256sums.txt against /boot/archiso/archlinux-x86_64.iso,
   downloads again if missing or mismatched, copies vmlinuz-linux and
   initramfs-linux.img to /boot/archiso/, and writes
   /boot/loader/entries/archiso.conf (including copytoram).
   sudo ./setup-archiso-rescue.sh
   After rebooting, select "Arch Linux Rescue (archiso)" in the
   systemd-boot menu.


NOTES
-----

- All scripts target POSIX /bin/sh and can be checked with shellcheck
  and shfmt.
- Incomplete snapshots carry .incomplete until finished and are ignored
  when selecting the reference snapshot.
