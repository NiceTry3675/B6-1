#!/usr/bin/env bash
# 실습 리소스 정리. 의존 관계의 역순(VM → Disk → NIC → Public IP → Subnet 연결 해제 → NSG/RT → VNet → IAM → RG)으로 지운다.
#   0단계: 정리 전 목록 기록
#   1단계(서비스 주체): rg-b6-1 안의 리소스를 개별 삭제 — 무엇이 언제 지워졌는지 근거를 남기기 위함
#   2단계(Owner): 역할 할당, 커스텀 역할, 리소스 그룹, NetworkWatcherRG, 서비스 주체(앱 등록), 로컬 인증서 삭제
#   3단계: 삭제 확인 조회 (결과를 docs/cleanup-checklist.md에 기록)
# 사용법: PUBLIC_IP=<공인IP> ./infra/90-cleanup.sh
set -uo pipefail
cd "$(dirname "$0")/.."
source infra/env.sh
LOG="docs/logs/cleanup-$(date +%Y%m%d-%H%M%S).log"
mkdir -p docs/logs
MY_IP_RAW="$(curl -s --max-time 10 https://api.ipify.org || true)"; MY_IP_RAW="${MY_IP_RAW:-__none__}"
mask() {
  sed -E -e 's/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/<GUID>/g' \
         -e "s/${MY_IP_RAW//./\\.}/${MY_IP_RAW%.*.*}.x.x/g"   # 개인 IP는 앞 두 자리만 남김
}
exec > >(mask | tee "$LOG") 2>&1
ts() { date +%T; }

echo "########## 0단계: 정리 전 목록 ($(date '+%F %T %Z')) ##########"
(
  source infra/sp-login.sh >/dev/null
  echo "\$ az resource list -g $RG -o table"
  az resource list -g "$RG" --query "sort_by([].{Name:name, Type:type}, &Type)" -o table
)

echo
echo "########## 1단계: 서비스 주체로 리소스 삭제 ($(date '+%F %T %Z')) ##########"
(
  source infra/sp-login.sh >/dev/null
  echo "$(ts) [1] VM 삭제 (EC2 Terminate 대응)"
  az vm delete -g "$RG" -n "$VM" --yes -o none && echo "      → 완료"

  echo "$(ts) [2] OS 디스크 확인 (EBS 대응)"
  if [ "$(az resource list -g "$RG" --resource-type Microsoft.Compute/disks --query "length(@)" -o tsv)" != "0" ]; then
    az disk delete -g "$RG" -n "$OS_DISK" --yes -o none && echo "      → 남아 있던 디스크 삭제 완료"
  else
    echo "      → VM 삭제 옵션(Delete)으로 함께 삭제됨: RG 안 디스크 0개"
  fi

  echo "$(ts) [3] NIC 삭제"
  az network nic delete -g "$RG" -n "$NIC" -o none && echo "      → 완료"

  echo "$(ts) [4] Public IP 삭제 (Elastic IP Release 대응)"
  az network public-ip delete -g "$RG" -n "$PIP" -o none && echo "      → 완료"

  echo "$(ts) [5] Subnet에서 NSG·Route Table 연결 해제 (IGW Detach 대응)"
  # 주의: 빈 문자열("")은 '이름이 빈 리소스'로 해석되어 InvalidResourceReference가 난다(CLI 2.92). 해제는 null.
  az network vnet subnet update -g "$RG" --vnet-name "$VNET" -n "$SUBNET" \
    --network-security-group null --route-table null \
    --query "{subnet:name, nsg:networkSecurityGroup, routeTable:routeTable}" -o json

  echo "$(ts) [6] NSG 삭제"
  az network nsg delete -g "$RG" -n "$NSG" -o none && echo "      → 완료"

  echo "$(ts) [7] Route Table 삭제 (0.0.0.0/0 → Internet 경로 포함 = IGW 경로 삭제)"
  az network route-table delete -g "$RG" -n "$RT" -o none && echo "      → 완료"

  echo "$(ts) [8] VNet(+Subnet) 삭제 (VPC 대응)"
  az network vnet delete -g "$RG" -n "$VNET" -o none && echo "      → 완료"

  echo "$(ts) [9] RG 안에 남은 리소스"
  echo "\$ az resource list -g $RG -o table"
  az resource list -g "$RG" --query "[].{Name:name, Type:type}" -o table
  echo "      → 개수: $(az resource list -g "$RG" --query "length(@)" -o tsv)"
  az logout 2>/dev/null || true
)

echo
echo "########## 2단계: Owner로 IAM·리소스 그룹 삭제 ($(date '+%F %T %Z')) ##########"
unset AZURE_CONFIG_DIR
source "$SP_HOME/sp.env"
RG_SCOPE="/subscriptions/$SUB_ID/resourceGroups/$RG"

echo "$(ts) [10] 역할 할당 삭제 (서비스 주체 → 커스텀 역할 @ $RG)"
az role assignment delete --assignee "$APP_ID" --scope "$RG_SCOPE" -o none && echo "      → 완료"

echo "$(ts) [11] 커스텀 역할 삭제 (할당 범위가 RG라서 RG보다 먼저)"
az role definition delete --name "$ROLE_NAME" --scope "$RG_SCOPE" -o none && echo "      → 완료"

echo "$(ts) [12] 리소스 그룹 삭제 (배포 기록 vm_deploy_*·perm-probe 포함)"
az group delete -n "$RG" --yes -o none && echo "      → 완료"

echo "$(ts) [13] NetworkWatcherRG 삭제 (VNet 생성 시 Azure가 자동 생성 — 다른 VNet이 없을 때만)"
OTHER_VNETS="$(az network vnet list --query "length(@)" -o tsv)"
if [ "$OTHER_VNETS" = "0" ] && az group exists -n NetworkWatcherRG | grep -q true; then
  az group delete -n NetworkWatcherRG --yes -o none && echo "      → 완료 (구독에 남은 VNet 0개 확인 후 삭제)"
else
  echo "      → 건너뜀 (구독에 다른 VNet ${OTHER_VNETS}개 존재 또는 RG 없음)"
fi

echo "$(ts) [14] 서비스 주체·앱 등록 삭제"
az ad app delete --id "$APP_ID" && echo "      → 완료 (Entra '삭제된 애플리케이션'에 30일 보관 후 자동 영구 삭제)"

echo "$(ts) [15] 로컬 인증서·SP 세션 삭제, known_hosts 정리"
rm -rf "$SP_HOME" && echo "      → ~/.azure-b6-1 삭제: $([ -e "$SP_HOME" ] && echo 남아 있음 || echo 없음)"
ssh-keygen -R "${PUBLIC_IP:-0.0.0.0}" >/dev/null 2>&1 && echo "      → known_hosts에서 ${PUBLIC_IP:-?} 항목 제거"

echo
echo "########## 3단계: 삭제 확인 ($(date '+%F %T %Z')) ##########"
chk() { printf '%-66s → %s\n' "$1" "$2"; }
chk "\$ az group exists -n $RG"                                        "$(az group exists -n "$RG")"
chk "\$ az group exists -n NetworkWatcherRG"                             "$(az group exists -n NetworkWatcherRG)"
chk "\$ az resource list --tag cleanup=required (구독 전체)"             "$(az resource list --tag cleanup=required --query "length(@)" -o tsv)개"
chk "\$ az vm list (구독 전체, 이름 vm-web)"                             "$(az vm list --query "length([?name=='$VM'])" -o tsv)개"
chk "\$ az resource list --resource-type Microsoft.Compute/disks (이름 osdisk-vm-web)" "$(az resource list --resource-type Microsoft.Compute/disks --query "length([?name=='$OS_DISK'])" -o tsv)개"
chk "\$ az network public-ip list (구독 전체, 이름 pip-web)"             "$(az network public-ip list --query "length([?name=='$PIP'])" -o tsv)개"
chk "\$ az network nic list (구독 전체, 이름 nic-web)"                   "$(az network nic list --query "length([?name=='$NIC'])" -o tsv)개"
chk "\$ az network nsg list (구독 전체, 이름 nsg-web)"                   "$(az network nsg list --query "length([?name=='$NSG'])" -o tsv)개"
chk "\$ az resource list --resource-type .../routeTables (이름 rt-public)" "$(az resource list --resource-type Microsoft.Network/routeTables --query "length([?name=='$RT'])" -o tsv)개"
chk "\$ az network vnet list (구독 전체, 이름 vnet-b6-1)"                "$(az network vnet list --query "length([?name=='$VNET'])" -o tsv)개"
chk "\$ az network nat gateway list (구독 전체, 생성 안 함)"             "$(az network nat gateway list --query "length(@)" -o tsv)개"
chk "\$ az network lb list (구독 전체, ELB/ALB 대응, 생성 안 함)"        "$(az network lb list --query "length(@)" -o tsv)개"
chk "\$ az role definition list --custom-role-only (이름 $ROLE_NAME)"    "$(az role definition list --custom-role-only true --query "length([?roleName=='$ROLE_NAME'])" -o tsv)개"
chk "\$ az ad app list --display-name $SP_NAME"                          "$(az ad app list --display-name "$SP_NAME" --query "length(@)" -o tsv)개"
chk "\$ az ad sp list --display-name $SP_NAME"                           "$(az ad sp list --display-name "$SP_NAME" --query "length(@)" -o tsv)개"
chk "\$ ls ~/.azure-b6-1 (로컬 인증서)"                                  "$([ -e "$SP_HOME" ] && echo 있음 || echo 없음)"
echo "로그: $LOG"
