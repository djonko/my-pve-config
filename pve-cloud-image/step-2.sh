# 2_create_vm_template.sh
#
# Create a VM template
# vmid 9100 named Debian13-cloudinit-ready,
# 1 cpu core, 1GB memory and Start at boot + Qemu guest agent enabled
#
# replace 9100 with your desired template vmid
# replace "local-lvm" with your storage name (local-lvm, local-zfs, nfs-storage, etc)
#

qm create 9100 --name "Debian13-cloudinit-template" --cores 1 --memory 1024 --net0 virtio,bridge=vmbr0
qm importdisk 9100 debian-13-genericcloud-amd64-shrink.qcow2 local-lvm
qm set 9100 --description "Debian 13 cloud-init ready template"
qm set 9100 --ostype l26
qm set 9100 --scsihw virtio-scsi-pci --scsi0 local-lvm:vm-9100-disk-0,ssd=1
qm set 9100 --boot c --bootdisk scsi0
qm set 9100 --ide2 local-lvm:cloudinit
qm set 9100 --agent enabled=1
qm set 9100 --onboot 1
qm template 9100
