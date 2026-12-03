!/bin/bash
# 1_customize_cloudimage.sh
#
# Fetch Debian 13 generic cloudimage and customize it to our needs
# (add qemu-guest-agent, nano, htop, tmux, curl, wget)
#

# create working directory
mkdir -p /root/debian-cloudinit
cd /root/debian-cloudinit

# install required tooling
apt install libguestfs-tools -y

# get the debian 13 generic cloud image from https://cloud.debian.org/images/cloud/
wget https://cloud.debian.org/images/cloud/trixie/latest/debian-13-genericcloud-amd64.qcow2

# or alternatively, get the generic image
#wget https://cloud.debian.org/images/cloud/trixie/latest/debian-13-generic-amd64.qcow2

# pre-install selected packages
virt-customize -a debian-13-genericcloud-amd64.qcow2 --install qemu-guest-agent,nano,htop,tmux,curl,wget

# reset machine id to avoid duplicates in clones
virt-customize -a debian-13-genericcloud-amd64.qcow2 --truncate /etc/machine-id

# shrink the image to save space
qemu-img convert -O qcow2 -c -o preallocation=off debian-13-genericcloud-amd64.qcow2 debian-13-genericcloud-amd64-shrink.qcow2

# get image infos to see the differences
qemu-img info debian-13-genericcloud-amd64.qcow2
qemu-img info debian-13-genericcloud-amd64-shrink.qcow2