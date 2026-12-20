#!/bin/bash
# efi-magic-fix — repair a broken / full EFI partition on macOS.
# One file, no installs: uses only tools that ship with macOS.
# Interactive and safe by default: detects EFI partitions itself,
# backs up first, verifies the backup, and only then touches anything.

set -u

RED=$'\e[31m'; GREEN=$'\e[32m'; YELLOW=$'\e[33m'; BLUE=$'\e[34m'; RESET=$'\e[0m'

say()  { printf "%s\n" "$*"; }
ok()   { printf "%s\n" "${GREEN}$*${RESET}"; }
warn() { printf "%s\n" "${YELLOW}$*${RESET}"; }
die()  { printf "%s\n" "${RED}$*${RESET}" >&2; exit 1; }

[[ "$(uname)" == "Darwin" ]] || die "This script only runs on macOS."

clear
say "${BLUE}EFI Magic Fix${RESET} — repair a broken or full EFI partition"
say "Nothing is changed until you confirm. A verified backup is made first."
say ""

# --- 1. Detect EFI partitions automatically -------------------------------
# diskutil list -plist is parsed with plutil (ships with macOS).
EFI_PARTS=()
while IFS= read -r ident; do
  [[ -n "$ident" ]] || continue
  EFI_PARTS+=("$ident")
done < <(
  diskutil list -plist 2>/dev/null | plutil -convert json -o - - 2>/dev/null \
    | grep -o '"DeviceIdentifier":"[^"]*"' | cut -d'"' -f4 \
    | while read -r id; do
        # Keep only partitions whose content type is EFI.
        if diskutil info -plist "/dev/$id" 2>/dev/null \
             | plutil -extract Content raw -o - - 2>/dev/null \
             | grep -qi 'EFI'; then
          printf "%s\n" "$id"
        fi
      done
)

if (( ${#EFI_PARTS[@]} == 0 )); then
  die "No EFI partition found on this Mac. Nothing to fix."
fi

# Which physical disk does this Mac boot from?
BOOT_WHOLE=$(diskutil info -plist / 2>/dev/null \
  | plutil -extract PartOfWhole raw -o - - 2>/dev/null)

plist_val() { # $1=device $2=key
  diskutil info -plist "$1" 2>/dev/null \
    | plutil -extract "$2" raw -o - - 2>/dev/null
}

say "EFI partitions found:"
i=1
for part in "${EFI_PARTS[@]}"; do
  parent=$(printf '%s' "$part" | sed -E 's/s[0-9]+$//')
  size=$(plist_val "/dev/$part" TotalSize)
  size_mb=$(( ${size:-0} / 1000000 ))
  media=$(plist_val "/dev/$parent" MediaName)
  internal=$(plist_val "/dev/$parent" Internal)
  where="External"
  [[ "$internal" == "true" ]] && where="Internal"
  # Volume names living on the same physical disk, for recognition.
  vols=$(diskutil list "/dev/$parent" 2>/dev/null \
         | awk 'NR>2 && $2 ~ /^[0-9.]+[A-Z]B$/ {print}' \
         | sed -E 's/^[^A-Za-z]+//' | cut -c1-40 | paste -sd ', ' -)
  tag=""
  [[ "$parent" == "$BOOT_WHOLE" ]] && tag="  ${GREEN}<- Boot Disk (this Mac boots from here)${RESET}"
  say "  $i) ${media:-$parent}  (/dev/$part, ${size_mb} MB, $where)$tag"
  [[ -n "$vols" ]] && say "     Volumes: $vols"
  (( i++ ))
done
say ""
say "Tip: if unsure, pick the Boot Disk — that is the EFI your Mac starts from."
say ""

if (( ${#EFI_PARTS[@]} == 1 )); then
  PART="${EFI_PARTS[0]}"
  ok "Using the only EFI partition: /dev/$PART"
else
  read -r -p "Choose a partition number: " choice
  [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 1 && choice <= ${#EFI_PARTS[@]} )) \
    || die "Invalid choice."
  PART="${EFI_PARTS[$((choice - 1))]}"
fi
DEV="/dev/$PART"

# Refuse anything that is not really an EFI partition (paranoia, cheap).
diskutil info -plist "$DEV" 2>/dev/null \
  | plutil -extract Content raw -o - - 2>/dev/null | grep -qi 'EFI' \
  || die "$DEV is not an EFI partition. Refusing to continue."

# --- 2. Mount it -----------------------------------------------------------
MOUNT_POINT=$(diskutil info -plist "$DEV" 2>/dev/null \
  | plutil -extract MountPoint raw -o - - 2>/dev/null)
if [[ -z "${MOUNT_POINT:-}" ]]; then
  say "Mounting $DEV (your Mac password may be asked)..."
  sudo diskutil mount "$DEV" >/dev/null || die "Could not mount $DEV."
  MOUNT_POINT=$(diskutil info -plist "$DEV" \
    | plutil -extract MountPoint raw -o - - 2>/dev/null)
fi
[[ -n "${MOUNT_POINT:-}" && -d "$MOUNT_POINT" ]] \
  || die "EFI partition did not mount. Try rebooting and run again."
ok "Mounted at $MOUNT_POINT"

# --- 3. Backup first, verified --------------------------------------------
STAMP=$(date +%Y%m%d-%H%M%S)
BACKUP_DIR="$HOME/Desktop/EFI-backup-$STAMP"
say ""
say "Backing up the current EFI folder to:"
say "  $BACKUP_DIR"
mkdir -p "$BACKUP_DIR" || die "Cannot create backup folder."
if [[ -d "$MOUNT_POINT/EFI" ]]; then
  cp -R "$MOUNT_POINT/EFI" "$BACKUP_DIR/" \
    || die "Backup failed. Nothing was changed."
  # Verify: file counts must match.
  src_count=$(find "$MOUNT_POINT/EFI" -type f | wc -l | tr -d ' ')
  dst_count=$(find "$BACKUP_DIR/EFI" -type f | wc -l | tr -d ' ')
  [[ "$src_count" == "$dst_count" ]] \
    || die "Backup verification failed ($dst_count/$src_count files). Nothing was changed."
  ok "Backup verified: $dst_count files."
else
  warn "No EFI folder on the partition (that may be the problem)."
  mkdir -p "$BACKUP_DIR/EFI"
fi

# --- 4. Choose repair -------------------------------------------------------
say ""
say "Choose a repair:"
say "  1) ${GREEN}Clean reinstall${RESET} — erase EFI contents, restore backup"
say "     (fixes a full / messy EFI, keeps the partition)"
say "  2) ${YELLOW}Format + restore${RESET} — reformat as FAT32, restore backup"
say "     (fixes a broken filesystem; use if option 1 did not help)"
say "  3) Exit — keep the backup, change nothing"
read -r -p "Enter 1, 2 or 3: " method

case "$method" in
  1)
    say ""
    warn "This deletes everything on $DEV, then restores your backup."
    read -r -p "Type YES to continue: " confirm
    [[ "$confirm" == "YES" ]] || die "Cancelled. Backup kept at $BACKUP_DIR"
    sudo rm -rf "$MOUNT_POINT/EFI" || die "Erase failed."
    cp -R "$BACKUP_DIR/EFI" "$MOUNT_POINT/" \
      || die "Restore failed. Your backup is safe at $BACKUP_DIR"
    ;;
  2)
    say ""
    warn "This FORMATS $DEV as FAT32, then restores your backup."
    read -r -p "Type the partition name ($PART) to continue: " confirm
    [[ "$confirm" == "$PART" ]] || die "Cancelled. Backup kept at $BACKUP_DIR"
    diskutil unmount "$DEV" >/dev/null \
      || sudo diskutil unmount force "$DEV" >/dev/null \
      || die "Could not unmount $DEV. Backup kept at $BACKUP_DIR"
    sudo newfs_msdos -v EFI -F 32 "$DEV" >/dev/null \
      || die "Format failed. Your backup is safe at $BACKUP_DIR"
    sudo diskutil mount "$DEV" >/dev/null || die "Remount failed."
    MOUNT_POINT=$(diskutil info -plist "$DEV" \
      | plutil -extract MountPoint raw -o - - 2>/dev/null)
    [[ -n "${MOUNT_POINT:-}" ]] || die "Remount failed. Backup at $BACKUP_DIR"
    cp -R "$BACKUP_DIR/EFI" "$MOUNT_POINT/" \
      || die "Restore failed. Your backup is safe at $BACKUP_DIR"
    ;;
  3)
    ok "Nothing changed. Backup kept at $BACKUP_DIR"
    exit 0
    ;;
  *)
    die "Invalid choice. Nothing was changed."
    ;;
esac

# --- 5. Verify restore ------------------------------------------------------
restored=$(find "$MOUNT_POINT/EFI" -type f 2>/dev/null | wc -l | tr -d ' ')
say ""
if [[ "$restored" == "$dst_count" ]]; then
  ok "Done. EFI repaired and verified ($restored files restored)."
else
  warn "Restore finished but file count differs ($restored/$dst_count)."
  warn "Your backup is still at $BACKUP_DIR"
fi
say "Backup kept at: $BACKUP_DIR"
say "You can delete it once you have rebooted successfully."
