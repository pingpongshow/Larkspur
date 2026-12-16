#!/bin/bash
# Runs a whole image in the memory of a PC that runs from the test stick. Run on the build host.
#   memory.sh [VERSION]    from image/os/build.sh x86-64, by default the newest
# HOST as for connect.sh. The PC changes over without starting again, so the kernel is
# still that of the stick. No drive is written to, and after a restart all is as before.
# If nobody gets in within ten minutes, the PC restarts by itself, from the stick.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"; vm="$here/../dev-vm"
pc() { "$here/connect.sh" ssh "$@"; }
image=$("$vm/ssh.sh" "ls ~/x86-64/os/out/*${1:-}*.usr.raw | tail -n1" </dev/null); echo "$image"
pc '[ ! -e /run/larkspur-memory ] || { echo "It runs one already. Restart it first." >&2; exit 1; }
  [ "$(findmnt -no FSTYPE /)" = overlay ] || { echo "This does not run from the stick." >&2; exit 1; }
  ! mountpoint -q /run/nextroot || sudo umount -R /run/nextroot # From a try that stopped.
  sudo mkdir -p /run/nextroot; sudo mount -t tmpfs -o size=8G,mode=755 tmpfs /run/nextroot
  sudo install -m600 -o "$(id -u)" /dev/null /run/nextroot/.usr.raw' </dev/null
"$vm/ssh.sh" "cat $image" </dev/null | pc 'cat >/run/nextroot/.usr.raw'
sum=$("$vm/ssh.sh" "sha256sum <$image" </dev/null); [ "$(pc 'sha256sum </run/nextroot/.usr.raw' </dev/null)" = "$sum" ] || { echo "It did not arrive whole." >&2; exit 1; }
pc 'sudo bash -s' <<'E'
set -euo pipefail
n=/run/nextroot; mkdir -p $n/usr
mount -t erofs -o ro,loop $n/.usr.raw $n/usr
bash $n/usr/lib/larkspur/bin/larkspur-root $n
# What belongs to the kernel of the stick.
mkdir -p $n/.modules/{changed,work}
mount -t overlay overlay -o lowerdir=$n/usr/lib/modules:/usr/lib/modules,upperdir=$n/.modules/changed,workdir=$n/.modules/work $n/usr/lib/modules
# Somebody to log in as, here and over the network, with the key of the stick.
user=$SUDO_USER
chroot $n useradd --create-home --user-group --shell /bin/bash --comment "Larkspur" --groups sudo,lpadmin,netdev,systemd-journal "$user"
install -d -m700 -o 1000 -g 1000 $n/home/$user/.ssh
install -m600 -o 1000 -g 1000 /home/$user/.ssh/authorized_keys $n/home/$user/.ssh/
echo "$user ALL=(ALL) NOPASSWD: ALL" >$n/etc/sudoers.d/memory; chmod 440 $n/etc/sudoers.d/memory
mkdir -p $n/etc/larkspur; echo "$user" >$n/etc/larkspur/automatic-login
for key in $(sshd -T 2>/dev/null | sed -n 's/^hostkey //p'); do [ ! -e "$key" ] || install -m600 "$key" $n/etc/ssh/$(basename "$key"); done
hostname >$n/etc/hostname
mkdir -p $n/etc/systemd/system/multi-user.target.wants
ln -sf /usr/lib/systemd/system/ssh.service $n/etc/systemd/system/multi-user.target.wants/
# The way back, if nobody gets in.
cat >$n/etc/systemd/system/memory-return.service <<'U'
[Unit]
Description=Restart from the stick unless somebody got in
DefaultDependencies=no
[Service]
ExecStart=/bin/bash -c 'sleep 600; [ -e /run/larkspur-stay ] || systemctl reboot --force --force'
[Install]
WantedBy=sysinit.target
U
mkdir -p $n/etc/systemd/system/sysinit.target.wants; ln -sf ../memory-return.service $n/etc/systemd/system/sysinit.target.wants/
# /run stays, so what the stick put there must go.
rm -rf /run/systemd/system/larkspur* /run/larkspur
touch /run/larkspur-memory
systemd-run --quiet --on-active=2 systemctl soft-reboot
E
echo "It changes over."; perl -e 'select undef,undef,undef,25'
for _ in $(seq 40); do
  if pc 'sudo touch /run/larkspur-stay; . /usr/lib/os-release; echo "Larkspur $IMAGE_VERSION runs: $(systemctl is-system-running)"; systemctl --failed --no-legend' </dev/null 2>/dev/null; then exit; fi
  perl -e 'select undef,undef,undef,6'
done
echo "Nobody answers. It restarts by itself within ten minutes." >&2; exit 1
