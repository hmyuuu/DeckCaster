---
name: deckcaster
description: Safely plan, implement, diagnose, and roll back SteamOS or Bazzite plus Windows dual boot on handheld PCs such as Steam Deck, ROG Ally, ROG Ally X, and ROG Xbox Ally. Use for SSH inventory, GPT resizing, Ventoy/WinPE media, WIM deployment, isolated Windows ESP setup, BCDBoot and efibootmgr repair, SteamOS-first boot ordering, Windows NTFS access, SteamOS upgrades dropping an NTFS automount, Windows Steam library placement such as C:\SteamLibrary, shared Steam libraries, Content file locked errors, Decky Loader installation or recovery, and installation reports.
---

# DeckCaster

Treat every handheld as a unique storage system. Discover first, bind every mutation to verified identifiers, and preserve a bootable Linux path throughout.

## Operating contract

- Start with read-only inventory. Identify disks by model, serial, byte size, partition type, UUID/PARTUUID, filesystem, label, and mountpoint.
- Never infer an internal disk from `/dev/nvme0n1`, `disk 0`, or a partition number alone.
- Before changing GPT, filesystems, boot files, or NVRAM, create a rollback checkpoint and confirm AC power plus physical access.
- Never run `diskpart clean`, `convert gpt`, a whole-disk formatter, or a vendor factory-recovery workflow on a disk whose Linux installation must survive.
- Resize Linux only offline and only from the right edge unless the verified layout requires otherwise. Do not move its start sector.
- Keep Windows boot files on a dedicated FAT32 ESP when the existing Linux ESP is unsuitable or isolation improves rollback.
- Keep the Linux boot entry first unless the user explicitly chooses another default. Use `BootNext` for one-time tests.
- Do not delete stale or duplicate UEFI entries until both operating systems have booted natively and their loader paths are known.
- Before Linux mounts a Windows-managed NTFS volume read-write, disable Windows hibernation/Fast Startup and verify a clean full shutdown.
- Treat a shared NTFS Steam library as unsupported. Preserve Proton prefixes on a Linux filesystem and warn about filename, locking, and update risks.
- Treat Decky Loader and every Decky plugin as third-party code. Prefer stable, version-pinned upstream assets, preserve its complete state before mutation, and verify both the service and Steam frontend attachment.
- Never persist passwords, tokens, or private keys. Inventory necessarily exposes host and device identifiers; treat raw output as sensitive working data and redact hostnames, IPs, serials, UUIDs, and user paths before reports, commits, or publication.

## Multi-command interface

Route requests through one of these commands instead of loading every workflow:

- `inventory` — discover a host and bind the target disk.
- `preflight` — enforce backup, identity, capacity, and physical-layout gates.
- `prepare-media` — stage and verify Ventoy, ISO, WinPE, and WIM media.
- `deploy-windows` — apply the accepted Windows and UEFI plan.
- `steam-ntfs` — mount or diagnose the optional Windows-backed Steam library.
- `steam-ntfs automount status|install|audit-upgrade` — inspect, install, and prove reboot- and atomic-update-persistent SteamOS NTFS automount configuration.
- `decky status|preflight|backup|install-staged|rollback-loader|logs` — inspect, install, update, recover, or diagnose Decky without piping an unreviewed network response into a root shell.

## Route the request

- For inventory, sizing, or a plan: resolve the candidate disk from a whole-host inventory, run `scripts/deckcaster-inventory.sh` with an explicit `--disk`, then read `references/workflow.md`.
- Before implementation: require an accepted inventory, a verified off-device checkpoint, explicit target capacity, and user approval; then run `scripts/deckcaster-preflight.sh` with every identity assertion and read `references/recovery.md`.
- For USB, WIM, or WinPE preparation: read `references/installation-media.md` before writing any removable device.
- For WIM deployment, partition, BCDBoot, or UEFI work: read `references/workflow.md` and `references/recovery.md`.
- For NTFS mounting or Steam storage: read `references/steam-ntfs.md`, then require the identity-bound `scripts/deckcaster-ntfs-preflight.sh` check before enabling read-write access.
- When an NTFS library disappears after a SteamOS update: compare active `/etc/fstab` with `/etc/previous/fstab`, then use `scripts/deckcaster-steamos-automount.sh`; never copy the entire previous-slot `/etc` tree into the current slot.
- For replacing Steam's Windows game-content location with `C:\SteamLibrary`: read `references/steam-ntfs.md`; distinguish the Steam client installation from its game library, and use the third-party same-drive registration tool only when Steam's own Storage UI refuses the location.
- For a Steam move failure: run `scripts/deckcaster-diagnose-steam-move.sh` before retrying, deleting partial files, or changing permissions.
- For Decky Loader installation, update, a missing Quick Access tab, service recovery, or slow on-device downloads: read `references/decky-loader.md`, then use the appropriate `scripts/deckcaster-decky.sh` subcommand.
- For a comparable tested layout: read `references/rog-xbox-ally-x-case-study.md`; use its numbers only as an example.
- For source-backed guidance: read `references/sources.md` and prefer current primary documentation.

## Core workflow

1. **Discover** — Capture OS/build, firmware, Secure Boot, disk bytes, GPT, mounts, free space, filesystem health, and UEFI entries.
2. **Classify** — Mark partitions as immutable Linux system state, resize candidate, planned Windows group, removable media, or unknown. Stop on unknowns that overlap the plan.
3. **Back up** — Save GPT, relevant ESP images, `efibootmgr -v`, `lsblk`, `blkid`, and hashes. Copy the checkpoint to another physical device and verify the copied hashes. Treat this as a hard gate.
4. **Design** — Size Linux from measured used bytes plus explicit headroom. Include a Windows FAT32 ESP, 16 MiB MSR, NTFS system volume, and optional WinRE reserve when the source image supports it.
5. **Prepare media** — Verify the removable-device identity before writing Ventoy or recovery media. Hash every ISO/WIM after copying to USB.
6. **Resize offline** — Use GParted Live or another offline environment. Review all pending operations and forbid edits to protected partitions.
7. **Deploy Windows** — In WinPE, assign letters by label and byte size. Apply the intended WIM index with DISM and direct BCDBoot only to the verified Windows ESP.
8. **Register UEFI** — Reboot Linux first, verify all identifiers, create a disk-backed Windows entry, preserve Linux first, and test Windows with a one-time selection.
9. **Stabilize** — Complete Windows setup, drivers, updates, activation checks, and `powercfg.exe /hibernate off`; then fully shut down and verify Linux again.
10. **Integrate optionally** — Configure the Windows content library, NTFS automount, a shared Steam library, or rEFInd only after native boot paths are stable and separately backed up.

## Mutation discipline

- Prefer a guarded script over an ad hoc destructive one-liner.
- Encode expected byte sizes, UUIDs, labels, loader paths, and current boot order as assertions immediately before mutation.
- Make scripts idempotent where possible; refuse ambiguity rather than guessing.
- Back up every edited configuration file and provide an exact rollback path.
- After each phase, verify from the installed Linux system before continuing.
- If Windows promotes itself in `BootOrder`, restore Linux first explicitly and retain the Windows-managed entry until testing completes.
- Report what changed, what was deliberately not changed, and what still requires physical confirmation.

## Stop conditions

Stop and request direction when:

- observed disk identity or partition boundaries differ from the accepted plan;
- the backup is missing, its off-device copy has not passed checksum verification, or it is stored only on the disk being modified;
- Linux is mounted from the partition proposed for formatting;
- NTFS is dirty, hibernated, read-only unexpectedly, or reports filesystem errors;
- Secure Boot or firmware behavior blocks the tested loaders;
- a command would broaden scope from one verified partition to the whole disk;
- a missing user choice materially changes capacity, data retention, or boot ownership.

## Resources

- `scripts/deckcaster-inventory.sh` — read-only host, disk, mount, and UEFI inventory.
- `scripts/deckcaster-preflight.sh` — identity-bound capacity and physical right-edge gate before Linux shrink.
- `scripts/deckcaster-ntfs-preflight.sh` — post-install identity, physical-order, and unmounted NTFS cleanliness gate.
- `scripts/deckcaster-steamos-automount.sh` — guarded SteamOS NTFS automount status, installation, reboot verification, and atomic-update preservation audit.
- `scripts/deckcaster-diagnose-steam-move.sh` — read-only diagnosis of Steam library moves and `compatdata` locking.
- `scripts/deckcaster-decky.sh` — multi-command Decky status, preflight, backup, staged installation, rollback, and log helper.
- `references/installation-media.md` — guarded macOS/Linux USB inventory, WIM staging, hashing, and handoff.
- `references/workflow.md` — detailed dual-boot implementation sequence and command templates.
- `references/recovery.md` — backup, boot-order recovery, rollback, and Windows removal.
- `references/steam-ntfs.md` — unsupported NTFS-sharing branch and Steam-specific pitfalls.
- `references/decky-loader.md` — version-pinned Decky workflow, Mac relay path, verification, and recovery.
- `references/rog-xbox-ally-x-case-study.md` — sanitized end-to-end case study from a tested 1 TB device.
- `references/sources.md` — primary and community references.
