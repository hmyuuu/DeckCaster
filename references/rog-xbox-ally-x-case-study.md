# Sanitized ROG Xbox Ally X case study

This is a tested example, not a universal partition recipe.

## Starting state

- Device: ROG Xbox Ally X class handheld, RC73XA.
- OS: SteamOS 3.9.
- Internal SSD: 1,024,209,543,168 bytes (953.9 GiB), GPT.
- Linux occupied partitions 1–8; partitions 1–7 were system/EFI A/B state and partition 8 was ext4 `home`.
- Initial `home` use was too large for the requested 100 GiB target. User-authorized cleanup reduced use to about 37 GiB first.
- Secure Boot was disabled; TPM2 was available.

## Final storage design

| Group | Size | Role |
|---|---:|---|
| Linux p1–p7 | unchanged | SteamOS system and EFI state |
| Linux p8 | 100 GiB ext4 | SteamOS `home` |
| Windows p9 | 300 MiB FAT32 | isolated Windows ESP |
| Windows p10 | 16 MiB | MSR |
| Windows p11 | about 841.2 GiB NTFS | Windows system and large storage |
| Tail | 1536 MiB unallocated | future WinRE reserve |

The source WIM did not contain `winre.wim`, so an empty recovery partition would not have been functional.

## Execution highlights

1. Captured GPT, three EFI images, NVRAM, disk inventory, and hashes; copied and verified the checkpoint off-device.
2. Built a GPT Ventoy USB with Windows ISO, GParted Live, and the custom WIM; verified hashes from the USB.
3. Shrunk only ext4 `home` offline to exactly 100 GiB.
4. Replaced an accidentally created empty all-space NTFS partition with the planned ESP/MSR/NTFS group after proving it was empty.
5. Applied WIM index 1 with DISM and wrote boot files only to the new Windows ESP with BCDBoot `/s`.
6. Created a disk-backed Windows UEFI entry while keeping SteamOS first.
7. Windows first boot created a standard Windows entry and promoted it; restored SteamOS first after returning to Linux.
8. Disabled hibernation, verified clean NTFS state, then added an optional persistent NTFS Steam library.
9. Registered `C:\SteamLibrary` on Windows when Steam rejected a second same-drive library, then selected and verified that location for future installs in Steam's Storage settings.
10. Updated an active but UI-invisible Decky installation through a Mac-relayed, digest-verified stable loader and same-tag service unit; preserved all plugins and verified Steam Quick Access attachment from logs.
11. After a SteamOS A/B slot update moved the custom fstab entry into `/etc/previous/fstab`, restored only the verified NTFS block and added a narrow atomic-update keep-rule for `/etc/fstab`; passed the updater dry-run, reboot, automount, Steam-path, and deck-user write tests.

## Lessons

- Copy the video's method only after reconciling capacities. Its 100 GiB Linux value became viable only after measured cleanup.
- A dedicated Windows ESP simplified rollback and avoided mixing Windows files into a small FAT16 Linux ESP.
- BCDBoot behavior and first-boot Windows NVRAM behavior are distinct; verify both.
- `BootNext` is safer than changing the permanent default for a first test.
- A persistent NTFS library can work, but remains unsupported under Proton.
- The LostDragonist tool adds a same-drive library entry; Steam's Storage settings still own default-library selection and verification.
- A running Decky backend does not prove the Quick Access tab loaded. Verify the version, digest, service, ports, frontend log, and visible tab separately.
- A broad destination `compatdata` link causes Steam Move Folder to self-copy existing Proton prefixes and emit `Content file locked` at `config_info`.
- Manual game migration must checksum the payload, move the app mapping, preserve a rollback copy, and validate Cloud saves before cleanup.
- A normal fstab automount can survive reboots yet still disappear at an atomic slot update unless `/etc/fstab` is explicitly listed in SteamOS's supported keep-list drop-in. Audit the updater and reboot-test both layers.

No passwords, host addresses, serials, user paths, or device UUIDs from the tested machine belong in a reusable implementation.
