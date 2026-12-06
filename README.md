# B6-1 클라우드 인프라 구축 미션 — Azure CLI로 수행

> 미션 원문(`requirement.md`)은 AWS 기준이다. 이 저장소는 같은 요구사항을 **Azure CLI**로 구현했고, AWS 개념에 대응하는 Azure 구성 요소를 아래 표로 정리했다.

## 1. 제출물 요약

| 제출물 | 위치 |
| --- | --- |
| 아키텍처 다이어그램 | [`docs/architecture.png`](docs/architecture.png) (원본 SVG: [`docs/src/architecture.svg`](docs/src/architecture.svg)) |
| 웹 서비스 외부 접속 증빙 | 이 문서의 [4. 외부 접속 검증](#4-외부-접속-검증-방식-a--b) + [`docs/screenshots/`](docs/screenshots/) |
| 트러블슈팅 보고서 | [`docs/troubleshooting.md`](docs/troubleshooting.md) (5건: 실제 발생 4건 + 통신 오류 의도적 재현 1건) |
| 리소스 정리 체크리스트 | [`docs/cleanup-checklist.md`](docs/cleanup-checklist.md) |
| 개념 학습 가이드 (초보자용) | [`docs/study-guide.md`](docs/study-guide.md) — IP·CIDR·포트부터 VPC·보안 그룹·IAM·비용까지 이 실습 값으로 설명 |
| 평가 문항별 답변 | [`docs/explanation.md`](docs/explanation.md) — 문항마다 개념 → 이 실습에서는 → 말로 답해 보기 → 근거 |
| 재현 스크립트 | [`infra/`](infra/) (az CLI) |

## 2. AWS ↔ Azure 대응

| 미션 요구 (AWS) | 이 저장소의 구현 (Azure) | 이름 |
| --- | --- | --- |
| 리전 `ap-northeast-2` (서울) | 리전 `koreacentral` (서울) | — |
| VPC | Virtual Network (VNet) `10.0.0.0/16` | `vnet-b6-1` |
| Public Subnet | Subnet `10.0.1.0/24` | `snet-public` |
| Internet Gateway | 별도 리소스 없음. Route의 next hop `Internet`이 IGW 역할을 한다 (Azure 엣지가 처리) | — |
| Route Table `0.0.0.0/0 → IGW` | Route Table `0.0.0.0/0 → Internet` (서브넷에 연결) | `rt-public` / `default-to-internet` |
| Security Group | Network Security Group (서브넷에 연결) | `nsg-web` |
| EC2 (t2/t3.micro) | Virtual Machine `Standard_B2ats_v2` (프리 서비스 대상, 서울 리전에 B1s 없음) | `vm-web` |
| EBS | Managed Disk (OS 디스크) 30 GiB StandardSSD | `osdisk-vm-web` |
| Elastic IP / 퍼블릭 IP | Public IP (Standard, Static) | `pip-web` |
| ENI | Network Interface | `nic-web` |
| Key Pair | SSH 키 (ed25519, 로컬 `~/.ssh/codyssey-b6-1`) | — |
| IAM 사용자/Role + 정책 | Entra ID **서비스 주체** + **커스텀 RBAC 역할** (리소스 그룹 범위) | `sp-b6-1-web-operator` / `B6-1 Web Infra Operator` |
| 루트 계정 미사용 | 구독 Owner 계정은 사전 준비(역할·서비스 주체·공급자 등록)와 정리에만 사용, 인프라 구축은 전부 서비스 주체로 수행 | — |

> **OS 디스크 크기**: 미션 권장치는 8~10 GiB이지만 Azure의 Ubuntu 24.04 마켓플레이스 이미지는 최소 30 GiB라 더 작게 만들 수 없다. 이미지 최소 크기로 만들고 증설하지 않았다.

## 3. 구성 요약

![architecture](docs/architecture.png)

| 구분 | 설정 |
| --- | --- |
| 리전 / 리소스 그룹 | `koreacentral` / `rg-b6-1` (모든 리소스 태그 `project=codyssey-b6-1`, `cleanup=required`) |
| VNet / Subnet | `vnet-b6-1` `10.0.0.0/16` / `snet-public` `10.0.1.0/24` |
| Route Table | `rt-public` — `0.0.0.0/0 → Internet` (서브넷 연결) |
| NSG | `nsg-web` (서브넷 연결) — 인바운드 `100 Allow TCP 80 ← 0.0.0.0/0`, `110 Allow TCP 22 ← 내 IP/32`, 나머지는 기본 `65500 DenyAllInBound` |
| Public IP | `pip-web` **20.249.58.78** (Standard, Static) → `nic-web` (사설 `10.0.1.4`) |
| VM | `vm-web` — `Standard_B2ats_v2`, Ubuntu 24.04 LTS, SSH 공개키 인증만 허용(비밀번호 로그인 비활성화) |
| 디스크 | `osdisk-vm-web` 30 GiB StandardSSD_LRS, VM 삭제 시 함께 삭제되도록 설정 |
| 웹 서버 | Nginx 1.24 (systemd, 부팅 시 자동 시작) — `/` 고정 페이지 "Hello Cloud", `/health` → `200 "OK"` ([설정](infra/web/nginx-default.conf)) |

**트래픽 흐름**: 인터넷 → Azure 엣지(IGW 역할) → Public IP(1:1 NAT) → NSG 규칙 100 허용 → NIC `10.0.1.4` → Nginx :80. VM에서 나가는 트래픽은 서브넷의 `0.0.0.0/0 → Internet` 경로를 타고 Public IP로 SNAT되어 나간다.

### 기능 요구 사항 충족 여부

| 요구 사항 | 결과 | 근거 |
| --- | --- | --- |
| VPC(VNet) 1개, Public Subnet 1개 | ✅ | [04-azure-resources](docs/screenshots/04-azure-resources.png) |
| IGW 연결 + `0.0.0.0/0 → IGW` 경로 | ✅ `0.0.0.0/0 → Internet` (Azure에는 IGW 리소스가 없다). 경로를 None으로 바꾸면 외부 응답이 끊기는 것을 실험으로 확인 | [04-azure-resources](docs/screenshots/04-azure-resources.png), [09-route-default-experiment](docs/screenshots/09-route-default-experiment.png) |
| 인스턴스 아웃바운드 (`curl https://example.com`) | ✅ `200` | [01-ssh-instance-checks](docs/screenshots/01-ssh-instance-checks.png) |
| Public Subnet에 VM 1대, SSH 접속 | ✅ | [01-ssh-instance-checks](docs/screenshots/01-ssh-instance-checks.png) |
| 웹 서버 실행, `curl http://localhost` → 200 | ✅ `active`, `200` | [01-ssh-instance-checks](docs/screenshots/01-ssh-instance-checks.png) |
| 80은 `0.0.0.0/0`, 22는 내 IP만, 전체 포트 허용 규칙 없음 | ✅ | [04-azure-resources](docs/screenshots/04-azure-resources.png), [06-ssh-source-restriction](docs/screenshots/06-ssh-source-restriction.png) |
| IAM 1개, 필요한 범위로 제한, 관리자 권한 없음 | ✅ 서비스 주체 1개, RG 범위 커스텀 역할 48개 작업 | [05-iam-least-privilege](docs/screenshots/05-iam-least-privilege.png) |
| 외부 접속 검증 (A/B) | ✅ A + B | [4장](#4-외부-접속-검증-방식-a--b) |
| 리소스 정리 + 근거 | ✅ 2026-12-06 01:31 KST 정리 완료, 남은 리소스 0건 (Activity Log로 삭제 순서 확인) | [cleanup-checklist](docs/cleanup-checklist.md), [10-cleanup-run](docs/screenshots/10-cleanup-run.png), [11-cleanup-verify](docs/screenshots/11-cleanup-verify.png) |

## 4. 외부 접속 검증 방식 (A + B)

**선택: (A)와 (B) 둘 다 검증했다. 대표 방식은 (B)다.**

| 방식 | 접속 정보 | 결과 |
| --- | --- | --- |
| **(B) 헬스체크** | `GET http://20.249.58.78/health` | `HTTP/1.1 200 OK`, 본문 `OK` |
| (A) 브라우저 | `http://20.249.58.78` | "Hello Cloud" 페이지 (호스트 `vm-web`, 사설 IP `10.0.1.4`, nginx/1.24.0 표시) |

> 공인 IP `20.249.58.78`은 2026-12-06 01:28 KST 리소스 정리 때 반납했다. 지금은 접속되지 않는다(정리 후 `curl` → 연결 실패). 위 결과와 스크린샷은 정리 전에 기록한 것이다.

```bash
curl -i http://20.249.58.78/health
```

```text
HTTP/1.1 200 OK
Server: nginx
Content-Type: text/plain
Content-Length: 3

OK
```

**(B) 외부 → `/health` 호출 결과** (로컬 PC, 인터넷 경유)

![external health](docs/screenshots/03-external-health.png)

**(A) 브라우저 접속 화면** — headless Chrome으로 로컬 PC에서 공인 IP를 실제로 불러와 캡처했다. 헤드리스 모드에는 주소 표시줄이 없어서, 불러온 URL을 위쪽 바에 표시했다.

![browser root](docs/screenshots/02-browser-http-root.png)

![browser health](docs/screenshots/02-browser-http-health.png)

**인스턴스 내부 검증** (SSH 접속 → Nginx 상태, `curl http://localhost` 200, `/health`, 아웃바운드)

![ssh instance checks](docs/screenshots/01-ssh-instance-checks.png)

## 5. 보안 그룹(NSG)과 IAM(RBAC) 최소권한

### NSG (AWS Security Group 대응)

- 인바운드 허용은 두 개뿐이다: `80/tcp ← 0.0.0.0/0`, `22/tcp ← 내 IP/32`. 나머지는 기본 규칙 `DenyAllInBound`(65500)로 차단된다. `0.0.0.0/0` 전체 포트 허용 규칙은 없다.
- NSG는 **상태 저장(stateful)** 방식이다. 허용된 연결의 응답 패킷은 아웃바운드 규칙과 상관없이 통과하고, VM이 먼저 시작한 아웃바운드 연결(apt, curl)의 응답도 자동으로 들어온다.
- **SSH 소스 제한 실측**: VM이 자기 공인 IP로 접속하면 출발지가 `20.249.58.78`(내 IP 아님)이 된다. 이때 `80 → 200`, `22 → timed out`이 나와, 22번이 내 IP 외에는 실제로 막혀 있음을 확인했다.
  ![ssh source restriction](docs/screenshots/06-ssh-source-restriction.png)
- 공인 IP를 연 지 몇 분 만에 외부 스캐너가 접근한 기록이 Nginx 로그에 남았다([트러블슈팅 TS-2 관찰](docs/troubleshooting.md#ts-2-외부에서-http-접속-시-타임아웃-통신)). 필요한 포트만 열어야 하는 이유다.

### IAM 최소권한 (AWS IAM 대응 → Entra ID 서비스 주체 + Azure RBAC)

| 항목 | 내용 |
| --- | --- |
| 주체 | 서비스 주체 `sp-b6-1-web-operator` 1개 (인증서 로그인, 비밀번호/시크릿 없음) |
| 역할 | 커스텀 역할 `B6-1 Web Infra Operator` — [정의 JSON](infra/iam/role-web-infra-operator.json) |
| 범위 | 리소스 그룹 `rg-b6-1` 한정 (`AssignableScopes`도 이 RG로 제한해 다른 곳에 할당할 수 없다) |
| 허용 (48개, 와일드카드 0개) | Network 31개(VNet·Subnet·Route Table·NSG·Public IP·NIC의 read/write/delete/join, 유효 규칙 조회), Compute 11개(VM·Disk 생성/조회/삭제/시작/중지), Resources 6개(RG 조회, `az vm create`가 쓰는 ARM 배포) |
| 미부여 | `Owner`/`Contributor`(AWS `AdministratorAccess` 급), Storage·SQL 등 무관 서비스, 다른 RG와 구독 단위 작업(RG 생성, 공급자 등록), **역할 할당(`Microsoft.Authorization/*`)** → 스스로 권한을 올릴 수 없다 |
| 루트 계정 미사용 | 구독 Owner 계정은 ① 공급자 등록, ② RG·역할·서비스 주체 생성, ③ 진단(Network Watcher)과 정리에만 썼다. VNet부터 VM, NSG 수정까지의 **구축 작업은 전부 서비스 주체로** 했다. |

실측 결과 (서비스 주체로 실행):

| 시도 | 결과 |
| --- | --- |
| 다른 리소스 그룹 조회 | `AuthorizationFailed` (`resourcegroups/read`) |
| 새 리소스 그룹 생성 | `AuthorizationFailed` (`resourcegroups/write`) |
| 같은 RG에 Storage 계정 생성 (AWS S3 대응) | `AuthorizationFailed` (`Microsoft.Storage/storageAccounts/write`) |
| 자기 자신에게 Owner 할당 (권한 상승) | `AuthorizationFailed` (`Microsoft.Authorization/roleAssignments/write`) |

![iam least privilege](docs/screenshots/05-iam-least-privilege.png)

> **Security Group과 IAM의 차이**: NSG는 VM으로 오가는 **네트워크 패킷**(누가 어느 포트로 들어올 수 있나)을 통제한다. IAM/RBAC은 클라우드 **관리 API 호출**(누가 어떤 리소스를 만들고 바꿀 수 있나)을 통제한다. NSG가 아무리 엄격해도 RBAC 권한이 넓으면 누군가 NSG 규칙 자체를 열어 버릴 수 있다. 그래서 둘 다 최소로 잡아야 한다.

## 6. 실행 방법 (재현)

```bash
# 0) 구독 Owner로 1회: 공급자 등록, 리소스 그룹, 최소권한 커스텀 역할, 서비스 주체(인증서) 생성
./infra/00-owner-bootstrap.sh

# 1) 이후 작업은 전부 서비스 주체로 수행 (스크립트 안에서 infra/sp-login.sh로 전환)
./infra/10-network.sh                      # VNet/Subnet/Route Table/NSG/Public IP/NIC
./infra/20-vm.sh                           # Ubuntu VM
PUBLIC_IP=<공인IP> ./infra/30-web.sh       # SSH로 Nginx 설치·설정·내부 검증

# 2) 정리 (서비스 주체로 리소스 삭제 → Owner로 RG/IAM 삭제 → 삭제 확인)
PUBLIC_IP=<공인IP> ./infra/90-cleanup.sh
```

- 서비스 주체 인증서와 로그인 상태는 저장소 밖 `~/.azure-b6-1/`에 두고, `AZURE_CONFIG_DIR`을 분리해 개인 계정의 `az` 로그인과 섞이지 않게 했다.
- `.gitignore`로 `*.pem`, `*.key` 등 자격 증명 파일이 커밋되지 않게 막았다.
- 로그와 스크린샷의 구독/테넌트/객체 ID는 `<GUID>`로, 개인 공인 IP는 `121.135.x.x`로 가렸다.

## 7. 디렉터리 구조

```text
.
├── README.md
├── requirement.md
├── docs/
│   ├── architecture.png          # 아키텍처 다이어그램
│   ├── src/architecture.svg      # 다이어그램 원본
│   ├── troubleshooting.md        # 트러블슈팅 보고서
│   ├── study-guide.md            # 초보자용 개념 학습 가이드
│   ├── explanation.md            # 평가 문항별 답변 (개념부터)
│   ├── cleanup-checklist.md      # 리소스 정리 체크리스트
│   ├── screenshots/              # 증빙 스크린샷
│   └── logs/                     # 명령 실행 로그(마스킹)
├── infra/
│   ├── env.sh                    # 공통 변수
│   ├── sp-login.sh               # 서비스 주체 세션 전환
│   ├── 00-owner-bootstrap.sh     # (Owner) 공급자 등록·RG·커스텀 역할·서비스 주체
│   ├── 10-network.sh             # (SP) 네트워크
│   ├── 20-vm.sh                  # (SP) VM
│   ├── 30-web.sh                 # (SSH) Nginx 배포·검증
│   ├── 90-cleanup.sh             # 정리
│   ├── iam/role-web-infra-operator.json
│   └── web/                      # nginx 설정, index.html
└── tools/termshot.py             # 실행 결과 → 터미널 스크린샷 PNG 렌더러
```
