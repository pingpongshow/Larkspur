#!/bin/bash
# A file server and a disk to plug in, for tests of Files. Run in the VM.
#   places_setup.sh start|stop
set -e
work=/tmp/places
if [ "$1" = stop ]; then
  for d in $(sudo losetup -nO NAME -j $work/stick.img 2>/dev/null); do udisksctl unmount -b "$d" >/dev/null 2>&1 || true; sudo losetup -d "$d"; done
  sudo pkill -F $work/run/smbd.pid 2>/dev/null || true
  sudo pkill -x samba-dcerpcd 2>/dev/null || true
  while mountpoint -q /etc/samba/smb.conf; do sudo umount /etc/samba/smb.conf; done
  sudo rm -rf $work; exit
fi
bash "$0" stop
sudo systemctl disable --now smbd nmbd samba-ad-dc winbind >/dev/null 2>&1 || true # Ours only answers to this computer.
mkdir -p $work/share/Music $work/public $work/run; echo "for all" >$work/public/Notice.txt; echo "from the server" >$work/share/Served.txt
cat >$work/smb.conf <<C
[global]
  interfaces = 127.0.0.1
  bind interfaces only = yes
  smb ports = 445
  pid directory = $work/run
  lock directory = $work/run
  state directory = $work/run
  cache directory = $work/run
  private dir = $work/run
  log file = $work/log
  disable spoolss = yes
[Share]
  path = $work/share
  writable = yes
[Public]
  path = $work/public
C
# Samba's helper that lists the folders knows only the system's file.
sudo pkill -x samba-dcerpcd 2>/dev/null || true; sed "/^\[global\]/,/^\[Share\]/{/^\[Share\]/!d;}" $work/smb.conf | cat /etc/samba/smb.conf - >$work/listed.conf; sudo mount --bind $work/listed.conf /etc/samba/smb.conf
printf 'testing\ntesting\n' | sudo smbpasswd -c $work/smb.conf -s -a "$USER" >/dev/null
sudo mkdir -p /run/samba; sudo smbd -D -s $work/smb.conf
# Who sits at the computer may use disks; in the VM nobody does.
echo 'polkit.addRule(function(a, s) { if (a.id.indexOf("org.freedesktop.udisks2.") == 0 && s.user == "'"$USER"'") return polkit.Result.YES; });' | sudo tee /etc/polkit-1/rules.d/90-larkspur-test.rules >/dev/null
truncate -s 64M $work/stick.img; /usr/sbin/mkfs.vfat -n HOLIDAY $work/stick.img >/dev/null
