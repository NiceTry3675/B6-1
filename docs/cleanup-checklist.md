# 리소스 정리 체크리스트 — B6-1 (Azure)

> **상태: ✅ 정리 완료** — 2026-12-06 01:28:09 ~ 01:31:20 KST, `infra/90-cleanup.sh` 실행.
> 근거: 정리 로그 [`logs/cleanup-20261206-012808.log`](logs/cleanup-20261206-012808.log) ([스크린샷](screenshots/10-cleanup-run.png)) · Owner 독립 확인 + Activity Log [`logs/cleanup-verify-20261206-013254.log`](logs/cleanup-verify-20261206-013254.log) ([스크린샷](screenshots/11-cleanup-verify.png))
> 시각은 KST. Activity Log 원본은 UTC(KST−9h)라 변환해 적었다.

## 1. 정리 대상 (생성 시점부터 추적)

모든 실습 리소스에 `project=codyssey-b6-1`, `cleanup=required` 태그를 붙였고 리소스 그룹 `rg-b6-1` 하나에 모았다. 정리할 때는 개별 삭제로 근거를 남긴 뒤 RG를 통째로 지워 남는 것이 없게 한다.

| # | 미션 항목 (AWS) | Azure 리소스 | 과금 위험 | 정리 방법 (실행 주체) | 결과(근거) |
| --- | --- | --- | --- | --- | --- |
| 1 | EC2 → **Terminated** | VM `vm-web` (`Standard_B2ats_v2`) | 실행 시간당 컴퓨팅 요금 (프리 서비스 750h/월 한도 차감) | `az vm delete` (SP) | ☑ 01:28:12 삭제 → Activity Log `virtualMachines/delete` 01:28:18 · `az vm list`(구독 전체) **0개** |
| 2 | **EBS** 볼륨(미사용 포함) | Managed Disk `osdisk-vm-web` 30 GiB | VM을 꺼도(할당 해제) **프로비저닝 용량 기준으로 계속 과금** | VM 삭제 옵션 `--os-disk-delete-option Delete` + `az disk delete`로 재확인 (SP) | ☑ VM과 함께 삭제됨 → Activity Log `disks/delete` 01:28:14 · [2]단계 RG 안 디스크 0개 · 구독 전체 `osdisk-vm-web` **0개** |
| 3 | — (ENI) | NIC `nic-web` | 없음 (Public IP 연결 고리) | `az network nic delete` (SP) | ☑ 01:28:25 삭제 → Activity Log 01:28:29 · `az network nic list` **0개** |
| 4 | **Elastic IP** Release | Public IP `pip-web` (Standard, Static) | VM과 상관없이 **할당되어 있는 동안 시간당 과금** | `az network public-ip delete` (SP) | ☑ 01:28:30 반납 → Activity Log 01:28:35 · 구독 전체 공인 IP **0개** · `curl http://20.249.58.78/health` → 연결 실패(exit 7) |
| 5 | **Internet Gateway** Detach·삭제 | 별도 IGW 리소스 없음. Route Table `rt-public`의 `0.0.0.0/0 → Internet` 경로와 서브넷 연결이 그 역할을 한다 | 없음 | 서브넷에서 RT/NSG 연결 해제(= Detach) → `az network route-table delete` (SP) | ☑ 개별 연결 해제는 **실패**([TS-5](troubleshooting.md#ts-5-정리-중-서브넷-연결-해제가-invalidresourcereference로-실패-정리)). 연결은 [8] VNet 삭제 때 서브넷과 함께 사라졌고, `rt-public`은 RG 삭제 중 지워짐 → Activity Log `routeTables/delete` 01:29:35 · `rt-public` **0개** |
| 6 | Security Group | NSG `nsg-web` | 없음 | 연결 해제 후 `az network nsg delete` (SP) | ☑ 개별 삭제는 `InUse…`로 실패([TS-5](troubleshooting.md#ts-5-정리-중-서브넷-연결-해제가-invalidresourcereference로-실패-정리)), RG 삭제 중 지워짐 → Activity Log `networkSecurityGroups/delete` 01:29:37 · `nsg-web` **0개** |
| 7 | **VPC**, Subnet, Route Table | VNet `vnet-b6-1` + Subnet `snet-public` | 없음 | `az network vnet delete` (SP) | ☑ 01:28:41 삭제 → Activity Log 01:28:47 · 구독 전체 VNet **0개** |
| 8 | (자동 생성) | `NetworkWatcherRG` / `NetworkWatcher_koreacentral` — VNet을 만들 때 Azure가 자동 생성 | 기본 기능은 무료 (흐름 로그 등을 켜면 과금) | 다른 VNet이 없으면 `az group delete` (Owner) | ☑ 구독에 남은 VNet 0개 확인 후 01:30:00 삭제 → Activity Log `networkWatchers/delete` 01:30:45 · `az group exists -n NetworkWatcherRG` **false** · `az network watcher list` **0개** |
| 9 | (배포 기록) | `rg-b6-1`의 배포 기록 `vm_deploy_*`, `perm-probe` | 없음 | RG 삭제 시 함께 삭제 | ☑ RG와 함께 삭제(배포 기록은 RG 안에만 존재) · `az group exists -n rg-b6-1` **false** |
| 10 | 리소스 묶음 | 리소스 그룹 `rg-b6-1` | 없음 (안에 남은 리소스가 과금 대상) | `az group delete` (Owner) | ☑ 01:28:57 시작 → Activity Log `resourcegroups/delete` 01:29:59 · `az group exists` **false** · `cleanup=required` 태그 리소스 **0개** |
| 11 | IAM 사용자/Role | 역할 할당 → 커스텀 역할 `B6-1 Web Infra Operator` → 서비스 주체/앱 등록 `sp-b6-1-web-operator` | 없음 (보안상 남기지 않음) | `az role assignment delete` → `az role definition delete` → `az ad app delete` (Owner) | ☑ 역할 할당 01:28:52 · 커스텀 역할 01:28:57 삭제(Activity Log) · 앱 등록 01:31:20 삭제 · 커스텀 역할 **0개**, 활성 앱/SP **0개** (Entra 휴지통 `deletedDateTime` 16:31:20Z) |
| 12 | 키 페어 / 자격 증명 | 로컬 `~/.azure-b6-1/` (SP 인증서·세션), `~/.ssh/known_hosts`의 공인 IP 항목 | 없음 (유출 위험) | `rm -rf ~/.azure-b6-1`, `ssh-keygen -R <IP>` | ☑ `~/.azure-b6-1` 없음 · `ssh-keygen -F 20.249.58.78` 항목 없음 |
| — | NAT Gateway | 만들지 않음 | — | 0건 조회로 확인 | ☑ `az network nat gateway list` **0개** |
| — | ELB/ALB | 만들지 않음 (Load Balancer) | — | 0건 조회로 확인 | ☑ `az network lb list` **0개** |
| — | RDS | 만들지 않음 (Azure SQL/DB) | — | 해당 없음 | ☑ 해당 없음 (`project=codyssey-b6-1` 태그 리소스 0개) |
| — | Billing | Azure for Students 크레딧 (지출 한도 On) | — | 포털 **Cost Management → 비용 분석**에서 `rg-b6-1` 비용 항목 확인 (권장) | ☐ 과금 리소스는 모두 삭제됨. 비용 데이터는 반영까지 하루 이상 걸릴 수 있어 **포털에서 직접 확인 필요** (CLI로는 미확인) |

> SSH 키 `~/.ssh/codyssey-b6-1`은 과금과 무관한 로컬 파일이라 남겨 둔다. 다시 쓸 일이 없으면 지워도 된다.
> `az ad app delete`로 지운 앱 등록은 Entra ID의 "삭제된 애플리케이션"에 30일간 보관되었다가(복구 가능) 자동으로 영구 삭제된다.

## 2. 삭제 순서와 이유

```text
VM → OS Disk → NIC → Public IP → (Subnet에서 NSG·Route Table 연결 해제) → NSG → Route Table → VNet
   → 역할 할당 → 커스텀 역할 → 리소스 그룹 → NetworkWatcherRG → 서비스 주체 → 로컬 자격 증명
```

1. **VM 먼저**: NIC와 디스크는 VM에 붙어 있는 동안 지울 수 없다. VM을 지워야 컴퓨팅 과금이 멈춘다.
2. **Disk 확인**: VM을 지워도 디스크가 남는 설정(기본값이 Detach인 경우)이 있다. "미사용 디스크"가 조용히 과금되는 대표적인 사례라 따로 조회해서 확인한다.
3. **NIC → Public IP**: Public IP는 NIC에 연결된 상태로는 지울 수 없다. Standard 고정 IP는 **VM이 없어도 과금**되므로 반드시 지운다(AWS의 미연결 EIP 과금과 같다).
4. **서브넷 연결 해제 → NSG/RT → VNet**: 서브넷에 연결된 NSG·Route Table은 지울 수 없다. 서브넷이 비어야 VNet이 지워진다(AWS의 IGW Detach → 삭제 → VPC 삭제 순서와 같다).
   - 실제 실행에서는 연결 해제가 CLI 문법 문제로 실패했다([TS-5](troubleshooting.md#ts-5-정리-중-서브넷-연결-해제가-invalidresourcereference로-실패-정리)). 그래도 NIC가 없는 서브넷이라 **NSG·RT가 붙은 채로 VNet은 지워졌고**, 남은 NSG·RT는 RG 삭제가 지웠다. "비어야 한다"는 NIC 같은 입주자가 없어야 한다는 뜻이고, NSG·RT 연결은 VNet 삭제를 막지 않았다.
5. **IAM은 마지막**: 리소스 삭제를 서비스 주체로 했으므로 그 뒤에 권한을 회수한다. RG 범위 커스텀 역할은 RG가 있어야 범위 조회가 되므로 RG보다 먼저 지운다.
6. **RG 삭제로 마무리**: 개별 삭제에서 빠진 것(배포 기록 등)까지 한 번에 지운다.

## 3. 삭제 확인 결과

### 3-1. 정리 스크립트의 3단계 확인 (2026-12-06 01:31:20 KST)

```text
$ az group exists -n rg-b6-1                                    → false
$ az group exists -n NetworkWatcherRG                           → false
$ az resource list --tag cleanup=required (구독 전체)           → 0개
$ az vm list (구독 전체, 이름 vm-web)                           → 0개
$ az resource list --resource-type Microsoft.Compute/disks (이름 osdisk-vm-web) → 0개
$ az network public-ip list (구독 전체, 이름 pip-web)           → 0개
$ az network nic list (구독 전체, 이름 nic-web)                 → 0개
$ az network nsg list (구독 전체, 이름 nsg-web)                 → 0개
$ az resource list --resource-type .../routeTables (이름 rt-public) → 0개
$ az network vnet list (구독 전체, 이름 vnet-b6-1)              → 0개
$ az network nat gateway list (구독 전체, 생성 안 함)           → 0개
$ az network lb list (구독 전체, ELB/ALB 대응, 생성 안 함)      → 0개
$ az role definition list --custom-role-only (이름 B6-1 Web Infra Operator) → 0개
$ az ad app list --display-name sp-b6-1-web-operator            → 0개
$ az ad sp list --display-name sp-b6-1-web-operator             → 0개
$ ls ~/.azure-b6-1 (로컬 인증서)                                → 없음
```

### 3-2. Owner 계정으로 독립 확인 (2026-12-06 01:32:54 KST)

스크립트의 결과만 믿지 않고, 스크립트 밖에서 Owner 계정으로 다시 조회했다.

| 확인 | 결과 |
| --- | --- |
| `az group list` | 이 실습과 무관한 다른 프로젝트 RG 1개만 남음. `rg-b6-1`, `NetworkWatcherRG` 없음 |
| `az resource list --tag project=codyssey-b6-1` | 0 |
| `az network watcher list` / `public-ip list` / `vnet list` (구독 전체) | 0 / 0 / 0 |
| Entra 삭제된 애플리케이션 (`sp-b6-1-web-operator`) | `deletedDateTime 2026-12-05T16:31:20Z` (= 01:31:20 KST). 30일 뒤 자동 영구 삭제 |
| `curl -m 8 http://20.249.58.78/health` | `HTTP 000`, curl exit 7 (연결 실패) — 반납한 IP에 더 이상 서버가 없음 |
| `ssh-keygen -F 20.249.58.78` | known_hosts 항목 없음 |

### 3-3. Activity Log — 실제로 지워진 순서 (Azure 기록, KST 변환)

```text
01:28:14  Microsoft.Compute/disks/delete                           osdisk-vm-web
01:28:18  Microsoft.Compute/virtualMachines/delete                 vm-web
01:28:29  Microsoft.Network/networkInterfaces/delete               nic-web
01:28:35  Microsoft.Network/publicIPAddresses/delete               pip-web
01:28:47  Microsoft.Network/virtualNetworks/delete                 vnet-b6-1
01:28:52  Microsoft.Authorization/roleAssignments/delete           <GUID>
01:28:57  Microsoft.Authorization/roleDefinitions/delete           <GUID>
01:29:35  Microsoft.Network/routeTables/delete                     rt-public
01:29:37  Microsoft.Network/networkSecurityGroups/delete           nsg-web
01:29:59  Microsoft.Resources/subscriptions/resourcegroups/delete  rg-b6-1
01:30:45  Microsoft.Network/networkWatchers/delete                 NetworkWatcher_koreacentral
```

- 디스크 삭제 기록(01:28:14)이 VM 삭제 기록(01:28:18)보다 앞선다. VM 삭제 작업이 OS 디스크까지 지운 뒤에 완료로 기록되었기 때문으로 본다(`--os-disk-delete-option Delete`).
- NSG·Route Table은 계획한 [6]·[7]단계가 아니라 **RG 삭제 중에** 지워졌다. 서브넷 연결 해제가 실패했기 때문이다. 원인과 조치는 [TS-5](troubleshooting.md#ts-5-정리-중-서브넷-연결-해제가-invalidresourcereference로-실패-정리)에 있다.

### 3-4. 남겨 둔 것

| 항목 | 이유 |
| --- | --- |
| SSH 키 `~/.ssh/codyssey-b6-1`, `.pub` | 과금과 무관한 로컬 파일이다. 다시 쓸 일이 없으면 지워도 된다 |
| Entra "삭제된 애플리케이션"의 `sp-b6-1-web-operator` | 30일간 보관(복구 가능)되었다가 자동으로 영구 삭제된다. 로그인할 수 있는 활성 앱/SP는 0개다 |
| Billing 확인 | 비용 데이터는 늦게 반영되므로 하루 이틀 뒤 포털 **Cost Management → 비용 분석**에서 확인한다 |
