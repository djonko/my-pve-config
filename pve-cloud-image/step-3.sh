# 3_deploy_vm.sh
#
# Create a new VM using the template
# named deb13-foo, with 8GB extra disk, dhcp ip,
# cloud-init user + password and ssh key
#
# you can also create vm from the gui using the template (clone > full) and configure
# cloud-init options there
#

qm clone 9100 601 --name deb13-foo --full
qm resize 601 scsi0 +8G
qm set 601 --ipconfig0 ip=dhcp
#qm set 601 --ciuser pveadmin --cipassword hunter2
# if you omit user/pass, then user: debian, sshkey:
qm set 601 --sshkey <(echo "ssh-ed25519 AAAAf00b4r")
qm start 601

# add vm to high availability (ha) cluster
ha-manager add 601 --max_restart 1 --max_relocate 1

# add replication job (VMID 601, job 0, node pve1, every 5mins, max 10Mbps)
pvesr create-local-job 601-0 pve1 --schedule "*/5" --rate 10

# adjust memory and cpu
#qm set 601 --memory 4096 --cores 4

# use static ip assignment
#qm set 601 --ipconfig0 ip=10.0.10.58/24,gw=10.0.10.1

# use tagged vlan 40 nic
#qm set 601 -net0 "virtio,bridge=vmbr0,tag=40"

# use serial console
qm set 601 --serial0 socket --vga serial0
