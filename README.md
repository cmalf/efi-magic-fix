# 🪄 efi-magic-fix

Repair a broken or full EFI partition on macOS — one script, no installs.

`efifix.sh` uses only tools that ship with macOS (`diskutil`, `plutil`),
so there is nothing to install: no Python, no Node, no Homebrew.

## What it does

1. **Finds your EFI partitions automatically** and labels each one with its
   disk name, size, internal/external, and a **Boot Disk** marker on the
   disk your Mac actually boots from.
2. **Backs up first** — copies the current `EFI` folder to
   `~/Desktop/EFI-backup-<timestamp>` and verifies the file count.
   If the backup fails, the script stops before changing anything.
3. **Lets you choose a repair:**
   - **Clean reinstall** — erase the EFI contents and restore the backup
     (fixes a full or messy EFI).
   - **Format + restore** — reformat the partition as FAT32 and restore
     (fixes a broken filesystem).
   - **Exit** — keep the backup, change nothing.
4. **Verifies the restore** and tells you where the backup lives.

Safety: the script refuses to touch anything that is not really an EFI
partition, and formatting requires typing the partition name to confirm.

## Usage

```bash
git clone https://github.com/cmalf/efi-magic-fix.git
cd efi-magic-fix
chmod +x efifix.sh
./efifix.sh
```

Or run it without the executable bit: `bash efifix.sh`.

Your Mac password is asked only when mounting or formatting.
Delete the Desktop backup once you have rebooted successfully.

## History

Earlier versions of this tool were written in six languages (Ruby, Rust,
Java, Lua, Perl, JavaScript) — a polyglot experiment. They required
installing a runtime first, which is exactly what someone with a broken
EFI does not need. This version is a single shell script that runs
anywhere macOS does.
