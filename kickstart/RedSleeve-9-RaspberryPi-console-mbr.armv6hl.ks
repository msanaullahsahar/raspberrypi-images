# RedSleeve 9 Raspberry Pi ARMv6 image, MBR, console.
# The raspberrypi repository is generated locally by GitHub Actions.
url --mirrorlist="http://ftp.redsleeve.org/pub/el9/mirrors_baseos"
rootpw --plaintext --lock redsleeve
repo --name="baseos" --mirrorlist="http://ftp.redsleeve.org/pub/el9/mirrors_baseos"
repo --name="appstream" --mirrorlist="http://ftp.redsleeve.org/pub/el9/mirrors_appstream"
repo --name="raspberrypi" --baseurl="file:///work/raspberrypi-repo"
keyboard us --xlayouts=us --vckeymap=us
timezone --utc UTC
selinux --enforcing
firewall --enabled --port=22:tcp
network --bootproto=dhcp --device=link --activate --onboot=on
services --enabled=sshd,NetworkManager,chronyd,bluetooth
shutdown
bootloader --location=none
lang en_US.UTF-8
clearpart --initlabel --all
part /boot --asprimary --fstype=vfat --size=500 --label=boot --ondisk=sda
part / --asprimary --fstype=ext4 --size=3000 --label=rootfs --ondisk=sda

%packages
@core
-linux-firmware
-grubby
-iprutils
redsleeve-release
firewalld
NetworkManager-wifi
wireless-regdb
iw
bluez
chrony
cloud-init
cloud-utils-growpart
e2fsprogs
net-tools
nano
libgpiod-utils
raspberrypi-kernel
raspberrypi2-kernel
raspberrypi2-firmware
%end

%post --erroronfail
cat > /boot/README.txt <<'EOF_README'
RedSleeve Linux 9 Raspberry Pi console image
Default user: redsleeve / redsleeve (passwordless sudo).
SSH password authentication is enabled by default; change the password immediately.
First boot may relabel SELinux and reboot; cloud-init runs on the next boot.
EOF_README
: > /boot/meta-data
cat > /boot/user-data <<'EOF_USER'
#cloud-config
hostname: redsleeve
ssh_pwauth: true
users:
  - name: redsleeve
    groups: [adm, systemd-journal]
    sudo: ["ALL=(ALL) NOPASSWD:ALL"]
    lock_passwd: false
    passwd: '$6$oVTGINRP7VyfjzEb$2dSRKhibupp0cxHrUoLnjmawX51ihNGnH8M0ctr1bZzmpomya13QaUbv4XwfEqsNY3yL5cKOt9C9SHZ9LaMZx1'
EOF_USER
mkdir -p /etc/cloud/cloud.cfg.d
cat > /etc/cloud/cloud.cfg.d/90-redsleeve-raspberrypi.cfg <<'EOF_CLOUD'
datasource_list: [NoCloud, None]
ssh_deletekeys: true
ssh_genkeytypes: [rsa, ecdsa, ed25519]
system_info:
  distro: rhel
  default_user:
    name: redsleeve
    lock_passwd: true
    gecos: RedSleeve Cloud User
    groups: [adm, systemd-journal]
    sudo: ["ALL=(ALL) NOPASSWD:ALL"]
    shell: /bin/bash
  network:
    renderers: [network-manager, sysconfig, eni, netplan, networkd]
  paths:
    cloud_dir: /var/lib/cloud/
    templates_dir: /etc/cloud/templates/
  ssh_svcname: sshd
EOF_CLOUD
mkdir -p /etc/systemd/system/cloud-init.service.d
cat > /etc/systemd/system/cloud-init.service.d/10-redsleeve-networkmanager.conf <<'EOF_UNIT'
[Unit]
After=NetworkManager.service NetworkManager-wait-online.service
EOF_UNIT
mkdir -p /var/log/journal
chgrp systemd-journal /var/log/journal
chmod 2755 /var/log/journal
cat > /boot/config.txt <<'EOF_CONFIG'
# RedSleeve Raspberry Pi firmware configuration
[all]
enable_uart=1
hdmi_force_hotplug=1
EOF_CONFIG
cat > /boot/cmdline.txt <<'EOF_CMD'
console=serial0,115200 console=tty1 root=/dev/mmcblk0p2 rootfstype=ext4 rootwait selinux=0
EOF_CMD
# Upstream Raspberry Pi metadata is absent. Disable the installed repository
# rather than leaving a broken enabled repository that blocks dnf update.
cat > /etc/yum.repos.d/RedSleeve-raspberrypi.repo <<'EOF_REPO'
[Redsleeve_raspberrypi]
name=RedSleeve 9 Raspberry Pi (upstream metadata unavailable)
baseurl=https://www.mirrorservice.org/sites/ftp.redsleeve.org/pub/el9/raspberrypi/
enabled=0
gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-redsleeve-9
EOF_REPO
printf '/swapfile\tnone\tswap\tdefaults\t0\t0\n' >> /etc/fstab
rm -f /etc/sysconfig/network-scripts/ifcfg-link
mkdir -p /usr/lib/systemd/system-preset
printf 'disable *\n' > /usr/lib/systemd/system-preset/99-default-disable.preset
systemctl preset-all
systemctl enable sshd NetworkManager chronyd bluetooth firewalld auditd crond irqbalance dnf-makecache.timer logrotate.timer
systemctl enable cloud-init-local cloud-init cloud-config cloud-final
systemctl is-enabled sshd.socket || true
dnf clean all
/bin/date +%Y%m%d_%H%M > /etc/BUILDTIME
echo '%_install_langs C.utf8' > /etc/rpm/macros.image-language-conf
echo 'LANG="C.utf8"' > /etc/locale.conf
rpm --rebuilddb
rm -f /etc/machine-id
touch /etc/machine-id /.autorelabel
%end

%post --nochroot --erroronfail
set -e
: "${INSTALL_ROOT:?INSTALL_ROOT not set}"
/usr/sbin/blkid
ROOTPART=$(awk -v p="$INSTALL_ROOT" '$2 == p {print $1}' /proc/self/mounts | tail -1)
VFATPART=$(awk -v p="$INSTALL_ROOT/boot" '$2 == p {print $1}' /proc/self/mounts | tail -1)
[ -n "$ROOTPART" ] && [ -n "$VFATPART" ]
BOOTDEV=$(/usr/sbin/blkid -s PARTUUID -o value "$ROOTPART" || true)
if [ -n "$BOOTDEV" ]; then
  sed -i "s|root=/dev/mmcblk0p2|root=PARTUUID=$BOOTDEV|" "$INSTALL_ROOT/boot/cmdline.txt"
else
  echo 'WARNING: root PARTUUID unavailable, using /dev/mmcblk0p2' >&2
fi
/usr/sbin/fatlabel "$VFATPART" CIDATA

# Obtain Raspberry Pi OS Broadcom firmware with SHA256 verification.
RPI_ARCHIVE=https://archive.raspberrypi.com/debian
RPI_SUITE=bookworm
FWTMP=$(mktemp -d)
trap 'rm -rf "$FWTMP"' EXIT
curl -fSL --retry 3 "$RPI_ARCHIVE/dists/$RPI_SUITE/main/binary-armhf/Packages.gz" | gzip -dc > "$FWTMP/Packages"
mkdir -p "$INSTALL_ROOT/usr/lib/firmware"
: > "$INSTALL_ROOT/usr/lib/firmware/RASPBERRYPI-FIRMWARE-VERSIONS"
for pkg in firmware-brcm80211 bluez-firmware; do
  stanza=$(awk -v RS= -v p="$pkg" '$1 == "Package:" && $2 == p' "$FWTMP/Packages")
  filename=$(printf '%s\n' "$stanza" | sed -n 's/^Filename: //p' | head -1)
  sha256=$(printf '%s\n' "$stanza" | sed -n 's/^SHA256: //p' | head -1)
  version=$(printf '%s\n' "$stanza" | sed -n 's/^Version: //p' | head -1)
  [ -n "$filename" ] && [ -n "$sha256" ] || { echo "Missing $pkg in Packages index" >&2; exit 1; }
  curl -fSL --retry 3 -o "$FWTMP/$pkg.deb" "$RPI_ARCHIVE/$filename"
  printf '%s  %s\n' "$sha256" "$FWTMP/$pkg.deb" | sha256sum -c -
  mkdir "$FWTMP/$pkg"
  (cd "$FWTMP/$pkg" && ar x "../$pkg.deb" && tar -xf data.tar.*)
  for d in lib/firmware usr/lib/firmware; do
    if [ -d "$FWTMP/$pkg/$d" ]; then
      cp -a "$FWTMP/$pkg/$d/." "$INSTALL_ROOT/usr/lib/firmware/"
    fi
  done
  printf '%s %s\n' "$pkg" "$version" >> "$INSTALL_ROOT/usr/lib/firmware/RASPBERRYPI-FIRMWARE-VERSIONS"
done
for std in "$INSTALL_ROOT"/usr/lib/firmware/cypress/*-standard.bin; do
  [ -e "$std" ] || continue
  plain="${std%-standard.bin}.bin"
  [ -e "$plain" ] || ln -s "$(basename "$std")" "$plain"
done
if [ -n "$(find "$INSTALL_ROOT/usr/lib/firmware" -xtype l -print -quit)" ]; then
  echo 'Dangling firmware symlinks' >&2
  find "$INSTALL_ROOT/usr/lib/firmware" -xtype l >&2
  exit 1
fi
(umask 077; dd if=/dev/zero of="$INSTALL_ROOT/swapfile" bs=1M count=1024 status=none)
/usr/sbin/mkswap -p 4096 -L _swap "$INSTALL_ROOT/swapfile"
chmod 0600 "$INSTALL_ROOT/swapfile"
chown 0:0 "$INSTALL_ROOT/swapfile"
[ "$(dd if="$INSTALL_ROOT/swapfile" bs=1 skip=4086 count=10 status=none)" = SWAPSPACE2 ] || {
  echo 'Swap signature missing' >&2; exit 1;
}
# Install RTL8188EU firmware for Raspberry Pi Wi-Fi
mkdir -p /lib/firmware/rtlwifi
curl -fL --retry 3 \
  https://raw.githubusercontent.com/wkennington/linux-firmware/master/rtlwifi/rtl8188eufw.bin \
  -o /lib/firmware/rtlwifi/rtl8188eufw.bin
chmod 644 /lib/firmware/rtlwifi/rtl8188eufw.bin
test -s /lib/firmware/rtlwifi/rtl8188eufw.bin || exit 1
%end
