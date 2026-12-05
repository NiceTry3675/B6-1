# 리소스 정리 체크리스트 — B6-1 (Azure)

> **상태: 정리 전** — 구축 결과를 직접 확인한 뒤 `infra/90-cleanup.sh`로 정리하고, 이 문서의 "결과(근거)" 칸과 하단 로그를 채운다.

## 1. 정리 대상 (생성 시점부터 추적)

모든 실습 리소스에 `project=codyssey-b6-1`, `cleanup=required` 태그를 붙였고 리소스 그룹 `rg-b6-1` 하나에 모았다. 정리할 때는 개별 삭제로 근거를 남긴 뒤 RG를 통째로 지워 남는 것이 없게 한다.

| # | 미션 항목 (AWS) | Azure 리소스 | 과금 위험 | 정리 방법 (실행 주체) | 결과(근거) |
| --- | --- | --- | --- | --- | --- |
| 1 | EC2 → **Terminated** | VM `vm-web` (`Standard_B2ats_v2`) | 실행 시간당 컴퓨팅 요금 (프리 서비스 750h/월 한도 차감) | `az vm delete` (SP) | ☐ |
| 2 | **EBS** 볼륨(미사용 포함) | Managed Disk `osdisk-vm-web` 30 GiB | VM을 꺼도(할당 해제) **프로비저닝 용량 기준으로 계속 과금** | VM 삭제 옵션 `--os-disk-delete-option Delete` + `az disk delete`로 재확인 (SP) | ☐ |
| 3 | — (ENI) | NIC `nic-web` | 없음 (Public IP 연결 고리) | `az network nic delete` (SP) | ☐ |
| 4 | **Elastic IP** Release | Public IP `pip-web` (Standard, Static) | VM과 상관없이 **할당되어 있는 동안 시간당 과금** | `az network public-ip delete` (SP) | ☐ |
| 5 | **Internet Gateway** Detach·삭제 | 별도 IGW 리소스 없음. Route Table `rt-public`의 `0.0.0.0/0 → Internet` 경로와 서브넷 연결이 그 역할을 한다 | 없음 | 서브넷에서 RT/NSG 연결 해제(= Detach) → `az network route-table delete` (SP) | ☐ |
| 6 | Security Group | NSG `nsg-web` | 없음 | 연결 해제 후 `az network nsg delete` (SP) | ☐ |
| 7 | **VPC**, Subnet, Route Table | VNet `vnet-b6-1` + Subnet `snet-public` | 없음 | `az network vnet delete` (SP) | ☐ |
| 8 | (자동 생성) | `NetworkWatcherRG` / `NetworkWatcher_koreacentral` — VNet을 만들 때 Azure가 자동 생성 | 기본 기능은 무료 (흐름 로그 등을 켜면 과금) | 다른 VNet이 없으면 `az group delete` (Owner) | ☐ |
| 9 | (배포 기록) | `rg-b6-1`의 배포 기록 `vm_deploy_*`, `perm-probe` | 없음 | RG 삭제 시 함께 삭제 | ☐ |
| 10 | 리소스 묶음 | 리소스 그룹 `rg-b6-1` | 없음 (안에 남은 리소스가 과금 대상) | `az group delete` (Owner) | ☐ |
| 11 | IAM 사용자/Role | 역할 할당 → 커스텀 역할 `B6-1 Web Infra Operator` → 서비스 주체/앱 등록 `sp-b6-1-web-operator` | 없음 (보안상 남기지 않음) | `az role assignment delete` → `az role definition delete` → `az ad app delete` (Owner) | ☐ |
| 12 | 키 페어 / 자격 증명 | 로컬 `~/.azure-b6-1/` (SP 인증서·세션), `~/.ssh/known_hosts`의 공인 IP 항목 | 없음 (유출 위험) | `rm -rf ~/.azure-b6-1`, `ssh-keygen -R <IP>` | ☐ |
| — | NAT Gateway | 만들지 않음 | — | 0건 조회로 확인 | ☐ |
| — | ELB/ALB | 만들지 않음 (Load Balancer) | — | 0건 조회로 확인 | ☐ |
| — | RDS | 만들지 않음 (Azure SQL/DB) | — | 해당 없음 | ☐ |
| — | Billing | Azure for Students 크레딧 (지출 한도 On) | — | 포털 **Cost Management → 비용 분석**에서 `rg-b6-1` 비용 항목 확인 (권장) | ☐ |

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
5. **IAM은 마지막**: 리소스 삭제를 서비스 주체로 했으므로 그 뒤에 권한을 회수한다. RG 범위 커스텀 역할은 RG가 있어야 범위 조회가 되므로 RG보다 먼저 지운다.
6. **RG 삭제로 마무리**: 개별 삭제에서 빠진 것(배포 기록 등)까지 한 번에 지운다.

## 3. 삭제 확인 결과

_정리 실행 후 `docs/logs/cleanup-*.log`의 3단계 출력을 여기에 옮긴다._
