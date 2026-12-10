# Tutorial: Cluster Kubernetes HA no Proxmox VE com ETCD Externo e Arquitetura Multi-SO

Este guia documenta a arquitetura, o provisionamento automatizado com **Terraform** e a orquestração com **Ansible** de um cluster **Kubernetes de Alta Disponibilidade (HA)** no **Proxmox VE**, utilizando **ETCD externo dedicado** e **três distribuições Linux distintas** na mesma topologia (branch `prod`).

---

## 1. Evolução das Branches e Arquitetura

O projeto evoluiu em três estágios isolados por branches no Git para manter cada marco reprodutível:

| Branch | Modelo de ETCD | Sistema(s) Operacional(is) | Recursos no Terraform |
| :--- | :--- | :--- | :--- |
| **`main`** | *Stacked* (pods no Control Plane) | Ubuntu (homogêneo) | 10 recursos (9 VMs + `inventory.yml`) |
| **`dev`** | Externo dedicado (`systemd`) | Debian 12 (homogêneo, template `8200`) | 13 recursos (12 VMs + `inventory.yml`) |
| **`prod`** | **Externo dedicado (`systemd`)** | **Multi-SO: Ubuntu 26 + Debian 12 + Oracle Linux 9** | **13 recursos** (12 VMs + `inventory.yml`) |

Na branch **`prod`**, cada camada crítica opera em uma distribuição específica:
* **Control Planes (`k8s_control_planes`):** Ubuntu 26 (família Debian / `apt`) — template `8000`.
* **Infraestrutura Auxiliar e ETCD (`k8s_haproxy`, `k8s_nfs`, `k8s_etcd`):** Debian 12 (família Debian / `apt`) — template `8200`.
* **Worker Nodes (`k8s_workers`):** Oracle Linux 9 (família RedHat / `dnf`) — template `8300`.

---

## 2. Topologia de Rede e Inventário (`10.0.39.0/24`)

Todos os nós utilizam a sub-rede `10.0.39.0/24` com acesso de alta disponibilidade à API do Kubernetes protegido pelo VIP **`10.0.39.50:6443`** (`k8s-api.nverse.local`).

| Hostname | VM ID | IP | Grupo Ansible | Papel / Função | Template / SO |
| :--- | :---: | :--- | :--- | :--- | :--- |
| `k8s-haproxy-01` | `9400` | `10.0.39.41/24` | `k8s_haproxy` | Load Balancer Master (Keepalived + HAProxy) | `8200` (`debian-12`) |
| `k8s-haproxy-02` | `9401` | `10.0.39.42/24` | `k8s_haproxy` | Load Balancer Backup (Keepalived + HAProxy) | `8200` (`debian-12`) |
| **VIP (Virtual IP)** | — | `10.0.39.50` | — | IP Virtual Flutuante da API (`6443`) | Keepalived VRRP |
| `k8s-control-plane-01` | `9402` | `10.0.39.43/24` | `k8s_control_planes` | Control Plane 01 (`kubeadm init`) | `8000` (`ubuntu-26`) |
| `k8s-control-plane-02` | `9403` | `10.0.39.44/24` | `k8s_control_planes` | Control Plane 02 | `8000` (`ubuntu-26`) |
| `k8s-control-plane-03` | `9404` | `10.0.39.45/24` | `k8s_control_planes` | Control Plane 03 | `8000` (`ubuntu-26`) |
| `k8s-worker-01` | `9405` | `10.0.39.61/24` | `k8s_workers` | Worker Node 01 | `8300` (`oracle-linux-9`) |
| `k8s-worker-02` | `9406` | `10.0.39.62/24` | `k8s_workers` | Worker Node 02 | `8300` (`oracle-linux-9`) |
| `k8s-worker-03` | `9407` | `10.0.39.63/24` | `k8s_workers` | Worker Node 03 | `8300` (`oracle-linux-9`) |
| `k8s-nfs-01` | `9408` | `10.0.39.70/24` | `k8s_nfs` | Servidor NFS Compartilhado | `8200` (`debian-12`) |
| `k8s-etcd-01` | `9409` | `10.0.39.71/24` | `k8s_etcd` | Nó Dedicado ETCD 01 (Membro Raft) | `8200` (`debian-12`) |
| `k8s-etcd-02` | `9410` | `10.0.39.72/24` | `k8s_etcd` | Nó Dedicado ETCD 02 (Membro Raft) | `8200` (`debian-12`) |
| `k8s-etcd-03` | `9411` | `10.0.39.73/24` | `k8s_etcd` | Nó Dedicado ETCD 03 (Membro Raft) | `8200` (`debian-12`) |
| **MetalLB Pool** | — | `10.0.39.200 - 10.0.39.250` | — | Pool L2 para serviços `LoadBalancer` | Kubernetes CRD |

---

## 3. Provisionamento com Terraform

### 3.1. Adaptação Multi-Template
Nos arquivos `variables.tf`, `terraform.tfvars` e `main.tf`, o template único foi substituído por mapeamento de `template_id` e `os_tag` por papel dentro de `locals.k8s_nodes`, permitindo clonar `8000`, `8200` e `8300` em um único `terraform apply` e gerar o arquivo `ansible/inventory.yml` com os cinco grupos separados.

### 3.2. Criação da Branch e Subida das VMs
Caso exista um ambiente anterior ocupando os mesmos VM IDs (`9400`–`9411`) e IPs, remova-o antes de aplicar a nova topologia:

```bash
git checkout -b prod
terraform destroy -auto-approve
terraform plan
terraform apply -parallelism=1 -auto-approve
```

### 3.3. Distribuição de Chaves SSH e Teste Ansible
Atualize as chaves SSH nos 12 nós (`10.0.39.{41..45}`, `{61..63}`, `{70..73}`) e valide a conectividade:

```bash
for ip in 10.0.39.{41..45} 10.0.39.{61..63} 10.0.39.{70..73}; do
  ssh-keygen -R $ip 2>/dev/null
  ssh-copy-id -i ~/.ssh/id_terraform.pub -o StrictHostKeyChecking=no connect@$ip
done

cd ansible && ansible all -i inventory.yml -m ping
```

---

## 4. Orquestração Multi-SO com Ansible

Os playbooks utilizam `ansible_facts['os_family']` (padrão compatível com `ansible-core >= 2.24`, evitando avisos de depreciação de `ansible_os_family`) para alternar entre `apt` (família `Debian`) e `dnf` (família `RedHat`).

### 4.1. Gerenciamento Unificado de Updates (`manage_updates.yml`)
Os antigos playbooks `check_update.yml`, `patch_linux.yml` e `verify_patch.yml` foram unificados em `playbooks/00-base/manage_updates.yml` com controle por tags:

* **`Debian` (Ubuntu / Debian):** usa `ansible.builtin.apt` e verifica `/var/run/reboot-required`.
* **`RedHat` (Oracle Linux 9):** garante `dnf-utils` em tarefa separada antes do upgrade (`name: "*"`, `state: latest`) para evitar conflitos de *depsolve*, e verifica reboot via `needs-restarting -r`.

```bash
# Verificar atualizações disponíveis
ansible-playbook -i inventory.yml playbooks/00-base/manage_updates.yml --tags check

# Aplicar patches
ansible-playbook -i inventory.yml playbooks/00-base/manage_updates.yml --tags patch

# Verificar pendências e necessidade de reboot
ansible-playbook -i inventory.yml playbooks/00-base/manage_updates.yml --tags verify
```

### 4.2. Preparação Base do SO (`00-prepara-so.yml`)
Executa nos 12 nós:
* Desativa SWAP (`swapoff -a` e regex genérica no `/etc/fstab` para Debian/Ubuntu e Oracle Linux 9).
* Carrega os módulos `overlay` e `br_netfilter` e configura parâmetros `sysctl` (`ip_forward = 1`, `bridge-nf-call-iptables = 1`).
* **Ajustes Oracle Linux 9 (`RedHat`):** coloca SELinux em modo `permissive` (`setenforce 0` e `/etc/selinux/config`), para e desabilita o `firewalld`, instala `nfs-utils` e `oracle-epel-release-el9` para habilitar o Fish Shell.
* Configura Fish Shell padrão e entrada `10.0.39.50 k8s-api.nverse.local k8s-api` no `/etc/hosts`.

```bash
ansible-playbook -i inventory.yml playbooks/00-base/00-prepara-so.yml
```

### 4.3. Storage NFS e Load Balancer (Debian 12)
```bash
# Executar sem --check para que o pacote nfs-kernel-server exista antes da checagem do systemd
ansible-playbook -i inventory.yml playbooks/01-storage/01-configura-nfs-server.yml
ansible-playbook -i inventory.yml playbooks/02-loadbalancer/03-configura-haproxy.yml
```
*(Dica: caso o módulo `ansible.posix.sysctl` emita aviso de depreciação no playbook do HAProxy, atualize a collection com `ansible-galaxy collection install ansible.posix --upgrade` ou grave `net.ipv4.ip_nonlocal_bind = 1` em `/etc/sysctl.d/`.)*

### 4.4. Pré-requisitos Kubernetes Multi-SO (`04-prepara-k8s-prereqs.yml`)
Executa nos Control Planes (**Ubuntu 26**) e Workers (**Oracle Linux 9**):
* **`Debian` (Ubuntu 26):** configura chaves e repositórios `apt` do `containerd` e do Kubernetes `v1.37`.
* **`RedHat` (Oracle Linux 9):** instala `conntrack-tools`, `iproute-tc`, `socat`, `tar`, `wget` e `ca-certificates` (sem `curl`, evitando conflito com `curl-minimal`), adiciona o repositório `docker-ce.repo` para o `containerd.io` e o repositório oficial RPM do Kubernetes `v1.37` (`pkgs.k8s.io/core:/stable:/v1.37/rpm/`).
* **`SystemdCgroup = true`:** verifica explicitamente a presença de `SystemdCgroup = true` em `/etc/containerd/config.toml` e regenera a configuração completa caso necessário, evitando loops de `SandboxChanged` no `kubelet`.

```bash
ansible-playbook -i inventory.yml playbooks/03-kubernetes/04-prepara-k8s-prereqs.yml
```

### 4.5. ETCD Externo, Bootstrap, Join e Validação
```bash
# 1. Subir ETCD v3.5.24 nos 3 nós Debian 12 e copiar PKI cliente para /etc/etcd-client-pki/ nos Control Planes
ansible-playbook -i inventory.yml playbooks/03-kubernetes/04b-instala-etcd-externo.yml

# 2. Inicializar Control Plane 01 com /tmp/kubeadm-config.yaml (bloco etcd.external)
ansible-playbook -i inventory.yml playbooks/03-kubernetes/05-init-control-plane-01.yml

# 3. Ingressar Control Planes secundários (Ubuntu 26) e Workers (Oracle Linux 9)
ansible-playbook -i inventory.yml playbooks/03-kubernetes/07-join-control-planes.yml
ansible-playbook -i inventory.yml playbooks/03-kubernetes/08-join-workers.yml
```

---

## 5. Validação Final e Publicação no Git

Após a execução de toda a esteira (incluindo CNI, NFS Provisioner, MetalLB, Ingress, Cert-Manager, Metrics Server, RBAC e validação E2E):

* **RBAC validado no `k8s-control-plane-01`:** namespace `desenvolvimento`, ServiceAccount `dev-user-sa`, Role `dev-pod-reader-role`, RoleBinding `dev-pod-reader-binding` (`list pods: yes`, `delete pods: no`).
* **Verificação do cluster:**
  ```bash
  kubectl get nodes -o wide
  kubectl get pods -A
  ```

Para registrar a entrega na branch `prod` sem enviar backups locais (`*.tf3`):

```bash
git status
git add main.tf terraform.tfvars variables.tf ansible/ Tutorial-Kubernetes-Proxmox-HA.md
git commit -m "feat(prod): cluster K8s HA multi-SO (Ubuntu 26, Debian 12, Oracle Linux 9)"
git push -u origin prod
```
