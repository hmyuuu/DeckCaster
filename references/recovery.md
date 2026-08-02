# Recovery and rollback

## Contents

1. Recovery checkpoint
2. Boot-order recovery
3. NTFS safety
4. Remove Windows cleanly
5. Full recovery boundaries

## 1. Recovery checkpoint

Keep two copies of the pre-change checkpoint, with at least one off-device. Include:

- GPT binary backup and readable partition listing;
- every Linux-owned or shared ESP image;
- `efibootmgr -v`, `lsblk`, `blkid`, and filesystem usage;
- checksums and a note identifying device model, disk byte size, and capture time.

Do not restore a GPT backup to a replacement disk of a different size without reviewing every boundary. Do not restore an ESP image over a partition until its PARTUUID, byte size, and role are confirmed.

## 2. Boot-order recovery

First determine the current loader paths:

```bash
efibootmgr -v
```

Restore order without deleting entries:

```bash
sudo efibootmgr --bootorder <linux>,<isolated-windows>,<windows-managed>,<fallback>
```

Use a one-time boot for testing:

```bash
sudo efibootmgr --bootnext <entry>
```

Windows updates may promote Windows again. Reordering is safer than deleting the Windows-managed entry while updates or recovery tools may rely on it.

If NVRAM entries disappear, boot the firmware fallback loader or recovery USB, mount the correct ESP, verify the loader, and recreate a disk-backed entry with `efibootmgr`.

## 3. NTFS safety

Before read-write Linux access:

- disable Windows hibernation/Fast Startup;
- perform a full Windows shutdown, not hybrid shutdown;
- ensure the partition is unmounted;
- run the fully identity-bound `scripts/deckcaster-ntfs-preflight.sh` as root;
- stop if the result indicates hibernation, dirtiness, or corruption.

Use `nofail` for optional NTFS fstab entries so an unavailable Windows volume cannot prevent Linux from booting.

On SteamOS builds that support `/etc/atomic-update.conf.d/*.conf`, preserve only `/etc/fstab` with a dedicated drop-in and prove it with `scripts/deckcaster-steamos-automount.sh audit-upgrade`. If a slot transition already removed the active entry, treat `/etc/previous/fstab` as evidence and a recovery source, not as a file to restore wholesale. Revalidate the partition and copy only the reviewed NTFS block.

Keep the pre-change `fstab` and whether the dedicated keep-rule previously existed in a persistent backup directory. Before rollback, stop Steam and unmount the NTFS volume; restore those two files from the checkpoint, reload systemd, and verify native Linux boot before deleting any library data.

## 4. Remove Windows cleanly

Only after Linux boots independently and backups are current:

1. Record loader paths and partition identifiers.
2. Remove Windows NVRAM entries that point to the Windows ESP.
3. Offline-delete only the verified Windows ESP, MSR, NTFS, and optional WinRE partitions.
4. Expand the Linux data partition rightward only if its adjacent free space and filesystem support it.
5. Boot Linux and verify GPT, filesystem, and boot state.

Never delete partitions solely because they have Microsoft-looking numbers; classify by GPT type, label, byte boundaries, PARTUUID, and contents.

## 5. Full recovery boundaries

Vendor cloud recovery and SteamOS re-imaging are destructive factory paths unless their current documentation explicitly offers a preserving repair mode. They are last resorts, not dual-boot installers.

A GPT/ESP checkpoint restores partition metadata and boot files, not personal files or an entire Linux data filesystem. Maintain separate backups for saves, documents, keys, and irreplaceable application data.
