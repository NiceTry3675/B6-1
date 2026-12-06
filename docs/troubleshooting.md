# 트러블슈팅 보고서 — B6-1 (Azure CLI)

- 작업일: 2026-12-05 ~ 12-06 (시각은 KST, Azure 응답의 `Z` 표기는 UTC = KST−9h)
- 환경: Azure for Students 구독, 리전 `koreacentral`, 리소스 그룹 `rg-b6-1`, az CLI 2.92.0
- 인프라 구축은 최소권한 서비스 주체 `sp-b6-1-web-operator`(커스텀 역할 `B6-1 Web Infra Operator`, `rg-b6-1` 범위)로 수행했고, 구독 Owner 계정은 사전 준비와 진단에만 썼다.
- 원본 로그: [`docs/logs/`](logs/) · 스크린샷: [`docs/screenshots/`](screenshots/) (구독/객체 ID는 `<GUID>`, 개인 IP는 `121.135.x.x`로 가림)

## 요약

| # | 분류 | 증상 | 근본 원인 | 발생 경위 |
| --- | --- | --- | --- | --- |
| [TS-1](#ts-1-az-vm-create가-authorizationfailed로-실패-권한) | 권한 (IAM) | `az vm create` → `AuthorizationFailed` (`Microsoft.Resources/deployments/write`) | `az vm create`가 내부적으로 ARM 템플릿 배포를 쓰는데, 커스텀 역할에 배포 권한이 없었다. 역할을 고친 뒤에도 약 6분간 같은 오류가 이어졌다(권한 캐시) | 실제 발생 |
| [TS-2](#ts-2-외부에서-http-접속-시-타임아웃-통신) | 통신 (NSG) | 외부에서 `http://<공인IP>` 접속 시 타임아웃, SSH는 정상 | NSG HTTP 허용 규칙의 포트가 80이 아닌 8080 | 의도적 재현 |
| [TS-3](#ts-3-vnet-생성-시-missingsubscriptionregistration-구독-설정) | 구독 설정 | `az network vnet create` → `MissingSubscriptionRegistration` | 새 구독에 `Microsoft.Network`/`Compute` 공급자가 등록되어 있지 않았고, 서비스 주체는 등록 권한이 없다 | 실제 발생 |
| [TS-4](#ts-4-서비스-주체-로그인-시-no-subscriptions-found-권한-전파) | 권한 (전파) | 서비스 주체 `az login` → `No subscriptions found` | 역할 할당 직후 전파 지연 | 실제 발생 |
| [TS-5](#ts-5-정리-중-서브넷-연결-해제가-invalidresourcereference로-실패-정리) | 정리 (CLI 문법) | 정리 스크립트의 서브넷 NSG·Route Table 연결 해제 → `InvalidResourceReference`, 이어서 NSG·RT 삭제 실패 | 연결 해제 값으로 `""`을 넘겼는데, CLI가 이것을 "이름이 빈 NSG"로 해석했다(해제는 `null`) | 실제 발생 |

---

## TS-1. `az vm create`가 `AuthorizationFailed`로 실패 (권한)

근거: [`logs/08-ts-rbac-deployments.txt`](logs/08-ts-rbac-deployments.txt) · ![TS-1](screenshots/08-ts-rbac-deployments.png)

| 항목 | 내용 |
| --- | --- |
| **증상** | 19:56:17 서비스 주체로 `./infra/20-vm.sh` 실행 시 실패.<br>`(AuthorizationFailed) The client '<GUID>' ... does not have authorization to perform action 'Microsoft.Resources/deployments/write' over scope '.../resourcegroups/rg-b6-1/providers/Microsoft.Resources/deployments/vm_deploy_HtybLh9Z...'`<br>az CLI 자체 버그로 `RuntimeError: The content for this response was already consumed` 트레이스백이 함께 출력되어 원인 메시지가 묻혀 보였다. |
| **원인 가설** | ① 커스텀 역할에 VM 관련 작업(`Microsoft.Compute/virtualMachines/write` 등)이 빠졌다.<br>② `az vm create`가 리소스를 직접 PUT하지 않고 **ARM 템플릿 배포**(`Microsoft.Resources/deployments`)로 만들기 때문에 배포 권한이 필요하다.<br>③ 역할 할당이 아직 전파되지 않았다. |
| **검증** | - 오류의 action이 `Microsoft.Resources/deployments/write`이고 scope가 `.../deployments/vm_deploy_*`이다. 그래서 ①은 기각하고 ②로 좁혔다.<br>- 트레이스백 경로 `create_vm → client.begin_create_or_update(resource_group_name, deployment_name, deployment)` (`azure.mgmt.resource ... deployments`)에서 CLI가 배포 API를 호출하는 것을 확인했다.<br>- 같은 서비스 주체로 만든 VNet·NSG·Public IP·NIC는 직접 PUT이라 성공했다. 그래서 ③(할당 자체의 문제)도 기각했다.<br>- 처음 역할 설계는 리소스 타입(Network/Compute) 기준이었다. 도구가 실제로 부르는 API 기준으로 설계하지 않은 것이 근본 원인이다. |
| **조치 1** | 19:56:46 Owner 계정으로 역할에 배포 작업 **5개만** 추가했다. `deployments/read`, `deployments/write`, `deployments/validate/action`, `deployments/operations/read`, `deployments/operationStatuses/read`이고, `deployments/*`나 `delete`는 넣지 않았다. ARM 배포는 템플릿 안의 리소스마다 호출자 권한을 다시 검사하므로 `deployments/write`로 권한이 넓어지지 않는다.<br>이 과정에서 `az role definition update`가 할당 범위가 RG인 역할을 찾지 못하는 문제(`--scope` 필요)와 입력 형식 문제(`roleName` 키 필요)를 함께 해결했다. 수정 내용은 `infra/00-owner-bootstrap.sh`에 반영했다. |
| **2차 증상** | 역할을 고친 뒤에도 서비스 주체의 배포 시도가 19:57:41부터 20:02:27까지 20초 간격으로 15회 모두 `AuthorizationFailed`였다. |
| **2차 가설·검증** | - (가설 a) 역할 정의 변경이 아직 전파되지 않았다 → 20:00:25 Owner로 같은 역할 정의를 두 범위에서 GET했다. 구독 범위로 조회하면 **48개(updatedOn 10:56:43Z)**, RG 범위로 조회하면 **43개(updatedOn 10:49:47Z, 변경 전)**가 나왔다. 사본 간에 변경이 아직 퍼지지 않은 상태를 직접 확인한 것이다. 20:01:59에는 RG 범위도 48개로 바뀌었다.<br>- (가설 b) `az role definition update`가 엉뚱한 범위에 PUT했다 → 20:00:57에 RG 범위로 같은 내용을 직접 PUT해 봤지만 차이가 없었다. 20:01:59 조회의 `updatedOn`이 첫 업데이트 시각(10:56:43Z)이었으므로 첫 업데이트가 정상 저장된 것이고, 이 가설은 **기각**했다.<br>- (가설 c) 정의가 모두 갱신된 뒤에도(20:02:07, 20:02:27) 실패가 이어졌다. ARM이 기존 토큰/세션 기준으로 권한 판정을 캐시했다고 보고, 오류 메시지의 안내("If access was recently granted, please refresh your credentials")를 따랐다. |
| **조치 2** | 20:02:40 서비스 주체 세션을 `az logout` 후 `az login --service-principal`로 다시 로그인해 **토큰을 재발급**받았다(만료 20:50:51 → 21:02:43). |
| **결과** | 토큰 재발급 직후 빈 템플릿 배포가 `Succeeded`였고 백그라운드 확인 루프도 16회차(20:03:19)에 통과했다. 20:03:32 VM 생성을 다시 시도해 35초 만에 `VM running`이 되었다.<br>※ 정의 갱신이 끝난 시점(20:01:59) 뒤의 시도 2회가 실패하고 재로그인 직후 성공했으므로, 마지막 열쇠는 토큰 재발급으로 판단한다. 다만 캐시 만료 시점과 겹쳤을 가능성은 분리 검증하지 못했다. |
| **재발 방지** | 1. 역할은 리소스 타입이 아니라 **도구가 호출하는 API 기준**으로 설계한다. `az ... --debug`로 실제 REST 호출을 확인하고, `az vm create`·`az deployment` 계열은 `Microsoft.Resources/deployments/*` 중 필요한 것을 처음부터 넣는다.<br>2. 역할 정의나 할당을 바꾼 뒤에는 **가벼운 확인(빈 템플릿 배포)**으로 권한을 먼저 검증하고, 실패하면 재로그인해 토큰을 새로 받는다.<br>3. 오류 메시지 아래 트레이스백에 묻히지 않도록 `HttpResponseError`/`AuthorizationFailed` 줄을 먼저 찾는다(`grep -E 'AuthorizationFailed|Code:'`).<br>4. 역할 JSON(`infra/iam/role-web-infra-operator.json`)을 저장소에서 관리하고 변경은 스크립트로만 반영한다. |

---

## TS-2. 외부에서 HTTP 접속 시 타임아웃 (통신)

> 권한 오류는 실제로 여러 번 겪었지만 통신 오류는 자연 발생하지 않았다. 그래서 운영에서 흔한 실수인 **"보안 규칙 포트 오타"**를 일부러 만들어 재현하고, 로그를 근거로 진단했다.

근거: [`logs/07-ts-nsg-http-blocked.txt`](logs/07-ts-nsg-http-blocked.txt) · ![TS-2](screenshots/07-ts-nsg-http-blocked.png)

| 항목 | 내용 |
| --- | --- |
| **재현** | 20:07:51 `az network nsg rule update ... -n Allow-HTTP-Internet --destination-port-ranges 8080` (80 → 8080 오타) |
| **증상** | 로컬 PC에서 `curl -sv --max-time 8 http://20.249.58.78/health` → `Connection timed out after 8007 milliseconds` (exit 28). 브라우저도 무한 로딩되었다.<br>`Connection refused`(RST)가 아니라 **타임아웃**이므로 패킷이 중간에서 조용히 버려졌다고 보는 것이 맞다. 서버가 포트를 닫았다면 refused가 난다. |
| **원인 가설** | ① Nginx가 죽었거나 80 포트를 듣지 않는다.<br>② VM 안의 방화벽(ufw/iptables)이 막는다.<br>③ VM 앞단의 NSG가 80을 허용하지 않는다.<br>④ 라우팅이나 공인 IP 문제다. |
| **검증** | 1. `ssh azureuser@20.249.58.78` 접속 **성공** → VM 기동, 공인 IP, 라우팅, NSG 22번 규칙은 정상이다 → ④ 기각.<br>2. VM 내부: `systemctl is-active nginx` = `active`, `ss -tlnp`에 `0.0.0.0:80` LISTEN, `curl http://localhost/health` = `200` → ① 기각.<br>3. `sudo ufw status` = `inactive` → ② 기각.<br>4. Nginx `access.log` 확인. `/health`는 설정상 `access_log off`라서 로그가 남는 `/`로 다시 요청했다(User-Agent `b6-1-ts-probe`) → 외부는 타임아웃, access.log의 `b6-1-ts-probe`는 **0건**. 패킷이 VM에 도달하지 못했다는 근거다.<br>5. 서비스 주체로 `az network nic list-effective-nsg -n nic-web` 실행 → NIC에 실제 적용되는 규칙에서 `Allow-HTTP-Internet`의 포트가 **`8080-8080`**이었다.<br>6. Owner로 `az network watcher test-ip-flow --local 10.0.1.4:80 --remote 203.0.113.10:50000` 실행 → `"access": "Deny", "ruleName": "defaultSecurityRules/DenyAllInBound"` → ③ 확정. |
| **조치** | 20:09:24 `az network nsg rule update ... --destination-port-ranges 80` |
| **결과** | `test-ip-flow` → `"access": "Allow", "ruleName": "securityRules/Allow-HTTP-Internet"`.<br>20:09:40 외부에서 `curl -si http://20.249.58.78/health` → `HTTP/1.1 200 OK` / `OK`, `/` → `200`. access.log에 복구 후 요청(`b6-1-ts-probe-after`, 200)만 기록되었다. 차단 중 요청은 끝내 서버에 도달하지 않았다. |
| **재발 방지** | 1. 규칙 변경 후 **`test-ip-flow`(또는 `list-effective-nsg`)로 80/22 허용 여부를 자동 확인**하는 단계를 배포 체크리스트에 넣는다.<br>2. 외부 헬스체크(`curl -f http://<IP>/health`)를 배포 스크립트 마지막에 둔다.<br>3. 진단 순서를 "외부 → SSH(경로) → 서버 내부(서비스/포트/OS 방화벽) → 클라우드 방화벽(NSG)"으로 정해 범위를 반씩 줄인다.<br>4. 헬스체크 경로는 로그를 끄더라도 진단용 경로(`/`)는 접근 로그를 남긴다. |

**관찰 (보안)**: 증상을 확인하던 중 access.log에서 공인 IP를 연 지 몇 분 만에 외부 스캐너(`35.210.9.177`)가 `POST /`, `GET /downloads/`, `OPTIONS /`를 시도한 기록을 발견했다. 미션 소개의 "열린 포트 하나로 서버가 털린다"는 말이 실제로 확인된 셈이다. 그래서 NSG는 80만 전체 공개하고, 22는 내 IP/32로 제한하고, 나머지는 기본 `DenyAllInBound`로 막는 구성을 유지했다.

---

## TS-3. VNet 생성 시 `MissingSubscriptionRegistration` (구독 설정)

| 항목 | 내용 |
| --- | --- |
| **증상** | 19:51~19:54 사이(정확한 시각 미기록) 서비스 주체로 `./infra/10-network.sh`의 첫 단계 `az network vnet create` 실패:<br>`WARNING: Resource provider 'Microsoft.Network' used by this operation is not registered. We are registering for you.`<br>`WARNING: Registration failed. Please register manually.`<br>`ERROR: (MissingSubscriptionRegistration) The subscription is not registered to use namespace 'Microsoft.Network'.` |
| **원인 가설** | ① 새 구독이라 Network 리소스 공급자(Resource Provider)가 등록되지 않았다.<br>② CLI가 자동 등록을 시도했지만 서비스 주체에게 구독 범위의 `*/register/action` 권한이 없어 실패했다. |
| **검증** | Owner 계정으로 `az provider show -n Microsoft.Network` = `NotRegistered`, `Microsoft.Compute` = `NotRegistered`. 서비스 주체 역할은 RG 범위라 구독 범위 작업인 공급자 등록은 할 수 없다(정상). |
| **조치** | 공급자 등록은 구독 관리자 작업이므로, 서비스 주체에 등록 권한을 주지 않고 **Owner로 1회 등록**했다. `az provider register -n Microsoft.Network --wait`, `-n Microsoft.Compute --wait` → 19:55:15 둘 다 `Registered`. |
| **결과** | 같은 스크립트를 서비스 주체로 다시 실행해 VNet·Subnet·Route Table·NSG·Public IP·NIC 생성에 성공했다. |
| **재발 방지** | `infra/00-owner-bootstrap.sh`에 공급자 등록 단계(0단계)를 추가했다. 이후 IAM 증빙 중 `az storage account create`가 `SubscriptionNotFound`로 실패한 것도 같은 원인(Storage 공급자 미등록)이었다. 그래서 "공급자 미등록 오류는 RBAC 판정보다 먼저 날 수 있다"는 점을 기록해 두었다. 권한 테스트는 ARM에 직접 PUT해서 `AuthorizationFailed`를 확인했다([`logs/05-iam-least-privilege.txt`](logs/05-iam-least-privilege.txt)). |

---

## TS-4. 서비스 주체 로그인 시 `No subscriptions found` (권한 전파)

| 항목 | 내용 |
| --- | --- |
| **증상** | 19:49 부트스트랩 중 첫 역할 할당 시도가 실패하고 15초 뒤 재시도에서 성공했다. 19:50:35 서비스 주체 로그인 `az login --service-principal ...` → `ERROR: No subscriptions found for <GUID>.` |
| **원인 가설** | ① 역할 할당이 실제로 되지 않았다.<br>② RG 범위 할당만으로는 구독이 목록에 보이지 않는다.<br>③ 새로 만든 서비스 주체와 역할 할당이 Entra ID에서 ARM까지 아직 전파되지 않았다. |
| **검증** | - Owner로 `az role assignment list --assignee <appId> --all` → `B6-1 Web Infra Operator @ rg-b6-1`이 존재했다 → ① 기각.<br>- `az login --service-principal ... --allow-no-subscriptions`로 로그인한 뒤 `GET /subscriptions`(SP 토큰) → `Azure for Students  Enabled`로 보였다 → ② 기각.<br>- 같은 토큰으로 `GET .../resourceGroups/rg-b6-1` 성공, 다른 RG는 `AuthorizationFailed` → 범위 제한도 의도대로 동작했다. |
| **조치** | 수십 초 뒤 일반 로그인을 다시 실행했다. |
| **결과** | 19:50:53 `az 세션: servicePrincipal` 로그인 성공. |
| **재발 방지** | 부트스트랩의 역할 할당을 재시도 루프(15초 간격, 최대 6회)로 만들었다. 서비스 주체 로그인 스크립트(`infra/sp-login.sh`)는 Owner의 `~/.azure`와 분리된 `AZURE_CONFIG_DIR`을 쓰게 해서, 전파 지연 중 실패해도 개인 세션에 영향이 없게 했다.<br>※ 진단을 시작한 시점(약 10초 뒤)에는 이미 전파가 끝나 있었다. "목록에 안 보이는 상태"를 직접 캡처하지는 못했고, ③은 시점과 정황으로 추론한 결론이다. |

---

## TS-5. 정리 중 서브넷 연결 해제가 `InvalidResourceReference`로 실패 (정리)

> 원본 로그: [`logs/cleanup-20261206-012808.log`](logs/cleanup-20261206-012808.log), [`logs/cleanup-verify-20261206-013254.log`](logs/cleanup-verify-20261206-013254.log) · 스크린샷: [10-cleanup-run](screenshots/10-cleanup-run.png), [11-cleanup-verify](screenshots/11-cleanup-verify.png)

| 항목 | 내용 |
| --- | --- |
| **증상** | 2026-12-06 01:28:33 정리 스크립트 [5]단계 `az network vnet subnet update ... --network-security-group "" --route-table ""` 실패:<br>`(InvalidResourceReference) Resource /subscriptions/<GUID>/resourceGroups/RG-B6-1/providers/Microsoft.Network/networkSecurityGroups/ referenced by resource .../subnets/snet-public was not found.`<br>이어서 [6] NSG 삭제 → `InUseNetworkSecurityGroupCannotBeDeleted`, [7] Route Table 삭제 → `InUseRouteTableCannotBeDeleted`. [9]단계 조회에서 RG 안에 `nsg-web`, `rt-public` 2개가 남아 있었다. |
| **원인 가설** | ① 서브넷을 아직 다른 리소스(NIC)가 쓰고 있어서 변경이 거부됐다.<br>② 서비스 주체에 서브넷 변경 권한이 없다.<br>③ 빈 문자열 `""`이 "연결 해제"가 아니라 **"이름이 빈 NSG를 연결하라"**로 해석됐다. |
| **검증** | - NIC는 [3]단계에서 이미 지워졌다(Activity Log `networkInterfaces/delete` 01:28:29). 그리고 오류 코드가 "사용 중"이 아니라 "참조한 리소스 없음"이다 → ① 기각.<br>- 오류 코드가 `AuthorizationFailed`가 아니다. 같은 서비스 주체가 구축 때 같은 명령(`az network vnet subnet update`, [`infra/10-network.sh`](../infra/10-network.sh))으로 NSG·RT를 연결했다 → ② 기각.<br>- 오류 속 참조 ID가 `.../networkSecurityGroups/`에서 **이름 없이 끝난다.** CLI가 `""`을 NSG 이름으로 받아 리소스 ID를 조립했다는 뜻이다 → ③ 지지.<br>- 설치된 CLI(2.92.0)의 `az network vnet subnet update --help`: `--network-security-group`과 `--route-table` 모두 "**Use null to detach it.**"이라고 적혀 있고, 예시도 `--nsg null`이다 → ③ 확정. |
| **조치** | 스크립트는 일부 단계가 실패해도 다음 단계로 가도록(`set -e` 없음) 짜여 있었다. 그래서 정리는 이렇게 이어졌다.<br>1. [8] VNet 삭제 **성공**(01:28:47). 서브넷에 NSG·RT가 붙어 있어도 NIC 같은 "입주자"가 없으면 VNet은 지워진다. 연결은 서브넷과 함께 사라졌다.<br>2. 남은 `nsg-web`·`rt-public`은 [12] RG 삭제가 함께 지웠다. Activity Log 기록: `routeTables/delete` 01:29:35, `networkSecurityGroups/delete` 01:29:37, `resourcegroups/delete` 01:29:59.<br>3. 스크립트의 연결 해제 값을 `--network-security-group null --route-table null`로 고치고 주석으로 이유를 남겼다. |
| **결과** | 정리 스크립트의 3단계 확인과 Owner 계정의 독립 확인 모두 남은 리소스 **0건**이다(`rg-b6-1` 없음, `nsg-web`·`rt-public` 0개, `cleanup=required` 태그 리소스 0개). 최종 상태는 정상이다.<br>※ 고친 `null` 문법은 리소스를 이미 다 지운 뒤라 **실제로 다시 실행해 검증하지 못했다.** 근거는 설치된 CLI 도움말의 공식 예시다. |
| **재발 방지** | 1. "값 비우기"(연결 해제, 초기화)는 도구마다 문법이 다르다(`""`, `null`, `--remove`). 짐작하지 말고 **`--help`의 예시**를 먼저 확인한다.<br>2. 정리 스크립트는 한 단계가 실패해도 **멈추지 않고 끝까지 진행**한다. 중간에 멈추면 과금 리소스(공인 IP, 디스크)가 남을 수 있기 때문이다. 대신 **마지막에 조회로 0건을 확인**하는 단계를 둔다. 이번에도 RG 삭제가 남은 것을 회수했고, 확인 단계가 그것을 보여 줬다.<br>3. 개별 삭제 직후 "RG 안에 남은 리소스" 목록([9]단계)을 찍어서 실패가 바로 드러나게 한다. |

---

## 배운 점

- **NSG와 RBAC은 통제 대상이 다르다.** NSG는 VM으로 들어오는 **패킷**(data plane)을, RBAC은 리소스를 만들고 바꾸는 **API 호출**(control plane)을 통제한다. TS-2는 패킷이 막힌 문제(타임아웃)였고, TS-1·TS-4는 API 호출이 막힌 문제(`AuthorizationFailed`)였다. 증상의 모양부터 다르다.
- **최소권한은 처음부터 정확히 설계하기보다, 거부 로그로 좁혀 가며 맞추는 작업에 가깝다.** 오류 메시지가 빠진 action을 정확히 알려 주므로 그 작업만 추가한다. 와일드카드(`*`)나 Contributor로 "일단 되게" 만들고 싶은 유혹을 피했다. 최종 역할은 48개 작업, 와일드카드 0개, DataActions 0개다.
- **정리는 "지웠다"가 아니라 "조회해서 0건"으로 끝난다.** TS-5처럼 개별 삭제가 실패해도 스크립트가 끝까지 진행하고, 마지막 조회와 Activity Log가 무엇이 언제 지워졌는지 보여 줬다.
- **클라우드의 권한 변경은 즉시 반영되지 않는다(최종 일관성).** 실패가 이어지면 "설정이 틀렸다"와 "아직 반영 전이다"를 구분하는 검증(여러 범위에서 조회, 토큰 재발급)이 필요하다.
