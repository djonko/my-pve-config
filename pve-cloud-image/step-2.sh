!/bin/bash
# 2_create_vm_template.sh
#
# Create a VM template
# vmid 9100 named Debian13-cloudinit-ready,
# 1 cpu core, 1GB memory and Start at boot + Qemu guest agent enabled
#
# replace 9100 with your desired template vmid
# replace "sda480" with your storage name (local-lvm, local-zfs, nfs-storage, etc)
#

/usr/sbin/qm create 9100 --name "Debian13-cloudinit-template" --cores 1 --memory 1024 --net0 virtio,bridge=vmbr0
/usr/sbin/qm importdisk 9100 debian-13-genericcloud-amd64-shrink.qcow2 sda480
/usr/sbin/qm set 9100 --description "Debian 13 cloud-init ready template"
/usr/sbin/qm set 9100 --ostype l26
/usr/sbin/qm set 9100 --scsihw virtio-scsi-pci --scsi0 sda480:vm-9100-disk-0,ssd=1
/usr/sbin/qm set 9100 --boot c --bootdisk scsi0
/usr/sbin/qm set 9100 --ide2 sda480:cloudinit
/usr/sbin/qm set 9100 --agent enabled=1
/usr/sbin/qm set 9100 --onboot 1
/usr/sbin/qm template 9100
