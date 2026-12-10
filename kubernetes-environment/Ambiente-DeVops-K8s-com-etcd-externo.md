# Ambiente DevOps K8s com ETCD

Este documento consolida o planejamento arquitetural, a estratégia de versionamento, as correções aplicadas durante a execução e o registro completo de validação do cluster Kubernetes de Alta Disponibilidade (HA) no Proxmox VE com **ETCD externo e dedicado**, executando sobre **Debian 12 (Bookworm)** na branch `dev`. Todo o provisionamento de infraestrutura e a configuração do sistema operacional e do cluster permanecem automatizados por meio de Terraform e Ansible, garantindo reprodutibilidade integral a partir do repositório Git.

---

## 1. Estratégia de Versionamento e Ponto de Partida

A transição para o modelo de ETCD externo exigiu alterações estruturais tanto na camada de provisionamento (Terraform) quanto na esteira de automação (inventário e playbooks do Ansible). Para preservar integralmente o ambiente anterior que já se encontrava funcional e validado, adotou-se uma estratégia de isolamento via ramificação no Git.

* **`main` (Baseline Intacta):** Permanece congelada com o cluster anterior (modelo *stacked etcd* em Ubuntu), funcionando como ponto de restauração imediato caso seja necessário reprovisionar a topologia original.
* **`dev` (Nova Arquitetura Validada):** Criada a partir da `main` após a consolidação das reorganizações iniciais em `ansible/playbooks/00-base/`, concentrando toda a reescrita de código do Terraform (Debian 12 + 3 VMs ETCD) e dos playbooks do Ansible. Com a validação E2E concluída, todas as alterações foram consolidadas e enviadas para a branch `dev` no repositório remoto.

Como marco inicial dessa transição, optou-se pela estratégia de reconstrução do zero (*clean slate*), evitando os riscos operacionais de uma migração *in-place* dos membros do ETCD. O ambiente anterior de 10 recursos foi completamente removido via Terraform (`10 destroyed`), deixando o hipervisor Proxmox VE limpo para receber a nova topologia.

---

## 2. Evolução da Arquitetura: Stacked vs. ETCD Dedicado

Na arquitetura original do projeto, os três nós de Control Plane (`k8s-control-plane-01`, `k8s-control-plane-02` e `k8s-control-plane-03`) acumulavam as funções da camada de controle do Kubernetes (`kube-apiserver`, `kube-controller-manager`, `kube-scheduler`) e a execução dos pods do `etcd` no namespace `kube-system`. Embora funcional, esse acoplamento compartilha recursos de CPU, memória e I/O de disco entre o plano de controle e o banco de estado distribuído do cluster.

Com a separação do ETCD, o banco de chave-valor passou a operar como um serviço de sistema (`systemd`) independente em três máquinas virtuais dedicadas, comunicando-se com os nós de Control Plane por meio de certificados TLS mútuos nas portas `2379` (clientes) e `2380` (comunicação *peer* do protocolo Raft). A tabela a seguir contrasta as características operacionais entre os dois modelos no contexto deste ambiente.

| Dimensão Arquitetural | Modelo Anterior (Stacked ETCD) | Novo Modelo (ETCD Externo Dedicado) |
| :--- | :--- | :--- |
| **Recursos no Terraform** | 10 recursos (9 VMs + `ansible/inventory.yml`) | **13 recursos** (12 VMs + `ansible/inventory.yml`) |
| **Sistema Operacional Base** | Ubuntu (`template_vm_id = 8000`) | **Debian 12** (`template_vm_id = 8200`, `debian-server-12-template`) |
| **Execução do ETCD** | Pods estáticos no namespace `kube-system` dentro dos Control Planes | Serviço `systemd` nativo (`v3.5.24`) em 3 VMs dedicadas fora do cluster K8s |
| **Inicialização (`kubeadm init`)** | Flags diretas com VIP e `pod-network-cidr` | Arquivo declarativo `/tmp/kubeadm-config.yaml` com bloco `etcd.external` |
| **Isolamento de Falhas** | Perda de um Control Plane impacta simultaneamente API e quórum do ETCD | Quórum do ETCD permanece isolado de reinicializações dos Control Planes |
| **Armazenamento no Proxmox** | VMs em `storage-vms` | Mesmo `storage-vms` compartilhado entre todas as 12 VMs |

Como todas as máquinas virtuais do laboratório compartilham o mesmo datastore `storage-vms` no Proxmox VE por restrição de hardware, torna-se fundamental evitar cargas concorrentes intensas de disco (como backups simultâneos ou builds pesados no mesmo storage) durante a operação do cluster, dado que o protocolo Raft do ETCD é sensível à latência de escrita.

---

## 3. Mapeamento de Rede, Hosts e Recursos na Sub-rede 10.0.39.0/24

Toda a infraestrutura foi provisionada na sub-rede `10.0.39.0/24`, utilizando o template **Debian 12** com Cloud-Init (VM ID **`8200`** — `debian-server-12-template`) no Proxmox VE e usuário padrão de automação `connect`. O acesso de alta disponibilidade à API do Kubernetes (`kube-apiserver`) continua protegido pelo IP Virtual (VIP) `10.0.39.50` na porta `6443` (`k8s-api.nverse.local:6443`), gerenciado por Keepalived e HAProxy.

Os três nós dedicados de ETCD foram alocados na faixa `10.0.39.71` a `10.0.39.73` (VM IDs `9409` a `9411`), logo após o nó de storage `k8s-nfs-01` (`.70`, VM ID `9408`), sem conflito com as demais faixas nem com o pool Layer 2 do MetalLB (`10.0.39.200` a `10.0.39.250`).

| Hostname | VM ID | Endereço IP | Grupo Ansible | Papel / Função | Sistema Operacional |
| :--- | :---: | :--- | :--- | :--- | :--- |
| `k8s-haproxy-01` | `9400` | `10.0.39.41` | `k8s_haproxy` | Load Balancer Master (Keepalived + HAProxy) | Debian 12 (`8200`) |
| `k8s-haproxy-02` | `9401` | `10.0.39.42` | `k8s_haproxy` | Load Balancer Backup (Keepalived + HAProxy) | Debian 12 (`8200`) |
| **VIP (Virtual IP)** | — | `10.0.39.50` | — | IP Virtual Flutuante da API (Porta 6443) | Keepalived VRRP |
| `k8s-control-plane-01` | `9402` | `10.0.39.43` | `k8s_control_planes` | Control Plane 01 (Bootstrap / `kubeadm init`) | Debian 12 (`8200`) |
| `k8s-control-plane-02` | `9403` | `10.0.39.44` | `k8s_control_planes` | Control Plane 02 (Control Plane Secundário) | Debian 12 (`8200`) |
| `k8s-control-plane-03` | `9404` | `10.0.39.45` | `k8s_control_planes` | Control Plane 03 (Control Plane Secundário) | Debian 12 (`8200`) |
| `k8s-worker-01` | `9405` | `10.0.39.61` | `k8s_workers` | Worker Node 01 | Debian 12 (`8200`) |
| `k8s-worker-02` | `9406` | `10.0.39.62` | `k8s_workers` | Worker Node 02 | Debian 12 (`8200`) |
| `k8s-worker-03` | `9407` | `10.0.39.63` | `k8s_workers` | Worker Node 03 | Debian 12 (`8200`) |
| `k8s-nfs-01` | `9408` | `10.0.39.70` | `k8s_nfs` | Servidor de Storage NFS Compartilhado | Debian 12 (`8200`) |
| `k8s-etcd-01` | `9409` | `10.0.39.71` | `k8s_etcd` | Nó Dedicado ETCD 01 (Membro Raft) | Debian 12 (`8200`) |
| `k8s-etcd-02` | `9410` | `10.0.39.72` | `k8s_etcd` | Nó Dedicado ETCD 02 (Membro Raft) | Debian 12 (`8200`) |
| `k8s-etcd-03` | `9411` | `10.0.39.73` | `k8s_etcd` | Nó Dedicado ETCD 03 (Membro Raft) | Debian 12 (`8200`) |
| **MetalLB Pool** | — | `10.0.39.200 - 10.0.39.250` | — | Pool de IPs estáticos para Ingress / LoadBalancer | Kubernetes CRD |

---

## 4. Roteiro de Implementação e Correções Aplicadas

### 4.1. Provisionamento no Terraform e Inventário Dinâmico

Os arquivos `main.tf`, `variables.tf` e `terraform.tfvars` foram atualizados na branch `dev` com o `template_vm_id = 8200` (`debian-server-12-template`), a declaração do grupo `k8s_etcd` (`k8s-etcd-01` a `03`) e a geração automática do `ansible/inventory.yml` com os cinco grupos separados (`k8s_haproxy`, `k8s_nfs`, `k8s_etcd`, `k8s_control_planes` e `k8s_workers`), utilizando `ansible_user: connect`.

Manter o grupo `k8s_etcd` isolado garantiu que `00-prepara-so.yml` preparasse todas as 12 VMs enquanto os playbooks do Kubernetes (`04`, `07` e `08`) atuassem apenas sobre Control Planes e Workers.

### 4.2. Instalação do ETCD Externo (`04b-instala-etcd-externo.yml`) e Bootstrap (`05`)

Durante a implementação do ETCD externo e a inicialização do Kubernetes `v1.37.0`, foram identificados e corrigidos pontos críticos que permitiram a subida limpa do quórum e do primeiro Control Plane:

1. **Compatibilidade de versão do ETCD com `kubeadm` v1.37.0:** O `kubeadm init` rejeitou a versão `3.5.17` no *preflight* exigindo `etcd >= 3.5.24-0`. O playbook `04b-instala-etcd-externo.yml` foi atualizado para `etcd_version: "v3.5.24"`, com detecção automática de versão instalada e reinício controlado do serviço.
2. **Geração da PKI OpenSSL no `k8s-etcd-01`:** A seção de extensões do OpenSSL na configuração temporária foi ajustada para gerar corretamente a Autoridade Certificadora, os certificados `server` e `peer` (com SANs para `127.0.0.1`, `localhost` e os três IPs/hostnames do grupo `k8s_etcd`) e o certificado de cliente (`apiserver-etcd-client`).
3. **Isolamento da PKI nos Control Planes:** Os certificados de cliente foram copiados para `/etc/etcd-client-pki/` nos nós `[k8s_control_planes]`, preservando-os fora de `/etc/kubernetes/pki/` contra eventuais execuções de `kubeadm reset -f`.
4. **Manifesto declarativo no `05-init-control-plane-01.yml`:** Passou a gerar `/tmp/kubeadm-config.yaml` (`kubeadm.k8s.io/v1beta4`) com o bloco `etcd.external` apontando para os três endpoints TLS (`10.0.39.71:2379`, `10.0.39.72:2379` e `10.0.39.73:2379`).

### 4.3. Ajustes de Runtime, Join de Control Planes e Validação E2E no Debian 12

Na execução da esteira sobre Debian 12, três ajustes operacionais foram decisivos para estabilizar os pods e concluir a validação E2E:

1. **Cgroup Driver do `containerd` (`SystemdCgroup = true`):** No Debian 12 (`containerd 1.6.20`), a ausência de `SystemdCgroup = true` no `/etc/containerd/config.toml` provocava conflito com o `kubelet` (`systemd`), fazendo o `kubelet` encerrar e recriar os containers em loop (`Reason: SandboxChanged`). A geração de `/etc/containerd/config.toml` com `containerd config default` e a ativação de `SystemdCgroup = true` seguida do reinício de `containerd` e `kubelet` nos 6 nós Kubernetes estabilizou imediatamente `kube-apiserver`, `kube-controller-manager`, `kube-scheduler` e `kube-proxy`.
2. **Upload de certificados com ETCD externo (`07-join-control-planes.yml`):** O join dos Control Planes secundários (`02` e `03`) falhava na etapa `download-certs` porque `kubeadm init phase upload-certs --upload-certs` era executado sem `--config /tmp/kubeadm-config.yaml`, deixando de incluir `external-etcd-ca.crt` na Secret `kubeadm-certs`. A inclusão da flag `--config /tmp/kubeadm-config.yaml` resolveu o join de `k8s-control-plane-02` e `k8s-control-plane-03`.
3. **Validação E2E adaptada para ETCD externo (`19-valida-cluster-k8s-e2e.yml`):** O playbook original buscava um pod `component=etcd` dentro do namespace `kube-system`. A tarefa foi dividida entre ETCD externo (executando `etcdctl member list` via `delegate_to` no primeiro nó `k8s_etcd` contra a porta `2379` com a PKI de `/etc/etcd/pki/`) e ETCD *stacked* como fallback, além de incluir `--kubeconfig={{ kubeconfig_path }}` na checagem do `ClusterIssuer`.

---

## 5. Resultados da Validação e Registro de Etapas

A execução final de `19-valida-cluster-k8s-e2e.yml` e a verificação direta nos nós `k8s_etcd` confirmaram a operacionalidade completa do cluster:

* **Nós Kubernetes:** 6 de 6 nós em status `Ready`.
* **Serviço e Quórum do ETCD Externo:** `systemctl is-active etcd` retornando `active` nos três nós (`k8s-etcd-01`, `k8s-etcd-02`, `k8s-etcd-03`) e 3 de 3 membros `started` no quórum.
* **Storage, Certificados e Métricas:** StorageClass `nfs-client` operacional, `ClusterIssuer` (`internal-ca-issuer`) em estado `Ready = True` e `Metrics Server` coletando métricas via `kubectl top nodes`.
* **Publicação no Git:** Alterações commitadas e enviadas com sucesso para a branch `dev` (`git push origin dev`).

| Etapa | Descrição da Ação | Status | Observações |
| :--- | :--- | :--- | :--- |
| **01** | Remoção limpa do ambiente anterior (`terraform destroy`) | **Concluído** | `10 destroyed` executados com sucesso no Proxmox VE |
| **02** | Organização inicial e criação/publicação da branch `dev` | **Concluído** | `main` preservada como baseline; `dev` publicada no GitHub |
| **03** | Provisionamento das 12 VMs Debian 12 (`8200`) + `inventory.yml` | **Concluído** | `terraform apply` concluído; 3 VMs ETCD (`.71`–`.73`, IDs `9409`–`9411`) |
| **04** | Validação de conectividade SSH/Ansible nas 12 VMs | **Concluído** | `ansible all -i inventory.yml -m ping` com 12/12 `SUCCESS` |
| **05** | Criação de `04b-instala-etcd-externo.yml` (`v3.5.24`) e ajuste de `05` | **Concluído** | PKI isolada em `/etc/etcd-client-pki/` e manifesto declarativo |
| **06** | Correção do `SystemdCgroup = true`, `07` e execução da esteira | **Concluído** | Pods do `kube-system` estabilizados e 6 nós em `Ready` |
| **07** | Ajuste e aprovação do `19-valida-cluster-k8s-e2e.yml` + `push` em `dev` | **Concluído** | Validação E2E 100% aprovada e código publicado na branch `dev` |
