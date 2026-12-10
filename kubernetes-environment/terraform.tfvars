# =========================================================================
# Kubernetes — Terraform Variables (Branch prod - Multi-OS)
# =========================================================================

# =========================================================================
# Credenciais Proxmox
# =========================================================================
proxmox_api_url          = "https://10.0.39.5:8006/"
proxmox_api_token_id     = "terraform-prov-des@pve!terraform-token"
proxmox_api_token_secret = "d2b08444-4c81-4314-9d74-420efadfecca"

# =========================================================================
# Node e Templates (Multi-OS)
# =========================================================================
target_node            = "des"
template_vm_id_cp      = "8000" # ubuntu-server-26-template (Control Planes)
template_vm_id_etcd    = "8200" # debian-server-12-template (ETCD Externo)
template_vm_id_workers = "8300" # oracle-linux-9-template (Workers)
template_vm_id_haproxy = "8200" # debian-server-12-template (ajuste para 8000 se preferir Ubuntu)
template_vm_id_nfs     = "8200" # debian-server-12-template (ajuste para 8000 se preferir Ubuntu)

# =========================================================================
# HAProxy
# =========================================================================
k8s_haproxy             = ["k8s-haproxy-01", "k8s-haproxy-02"]
k8s_haproxy_ip_start    = 41   # .41, .42
k8s_haproxy_vm_id_start = 9400 # 9400, 9401

# =========================================================================
# Control Planes
# =========================================================================
k8s_control_planes = ["k8s-control-plane-01", "k8s-control-plane-02", "k8s-control-plane-03"]
k8s_cp_ip_start    = 43   # .43, .44, .45
k8s_cp_vm_id_start = 9402 # 9402, 9403, 9404

# =========================================================================
# Workers
# =========================================================================
k8s_workers             = ["k8s-worker-01", "k8s-worker-02", "k8s-worker-03"]
k8s_workers_ip_start    = 61   # .61, .62, .63
k8s_workers_vm_id_start = 9405 # 9405, 9406, 9407

# =========================================================================
# Etcd
# =========================================================================
k8s_etcd             = ["k8s-etcd-01", "k8s-etcd-02", "k8s-etcd-03"]
k8s_etcd_ip_start    = 71   # .71, .72, .73
k8s_etcd_vm_id_start = 9409 # 9409, 9410, 9411

# =========================================================================
# VM Config
# =========================================================================
vm_cores      = "2"
vm_memory     = "4096"
vm_storage_id = "storage-vms"
vm_disk_size  = "50"

# =========================================================================
# Rede
# =========================================================================
vm_network_cidr = "10.0.39.0/24"
vm_gateway      = "10.0.39.1"
vm_bridge       = "vmbr0"

# =========================================================================
# SSH
# =========================================================================
vm_user        = "connect"
ssh_public_key = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBojwLtvrf/o9+uQPdBUiBKACIGxMEhazCQs7VLjSf0K joel_fernandes@hotmail.com"
