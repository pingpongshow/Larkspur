#!/bin/bash
# The programs of others that ours start, as the source names them: what an image has to contain.
cd "$(dirname "$0")/../.."
{ grep -rhoE '(Tool\.run|Tool\.start|Launcher\.find)\(\[?"[a-z][a-zA-Z0-9_.-]+"' --include='*.swift' apps/*/Sources system/Sources shell/Sources data/Sources media/Sources | sed 's/.*("//; s/.*\["//; s/"$//'
  grep -rhoE '\["[a-z][a-z0-9_.-]+", "-' --include='*.swift' apps/*/Sources system/Sources shell/Sources | sed 's/^\["//; s/".*//'
  grep -rhoE 'Command::new\("[a-z][^"]+' server/src services/search/src | sed 's/.*"//'
  # What Disk Utility has udisks do.
  printf '%s\n' mkfs.ext4 fsck.ext4 mkfs.vfat fsck.vfat mkfs.exfat mkfs.ntfs mkfs.btrfs; } | sort -u | grep -vxE 'env|info|list|org\..*|larkspur-.*'
