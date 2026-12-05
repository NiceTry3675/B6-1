#!/usr/bin/env bash
# 실습 리소스 정리. 의존 관계의 역순(VM → Disk → NIC → Public IP → Subnet 연결 해제 → NSG/RT → VNet → RG → IAM)으로 지운다.
#   1단계(서비스 주체): rg-b6-1 안의 리소스를 개별 삭제 — 무엇이 언제 지워졌는지 근거를 남기기 위함
#   2단계(Owner): 리소스 그룹, 역할 할당, 커스텀 역할, 서비스 주체(앱 등록), 로컬 인증서 삭제
#   3단계: 삭제 확인 조회 (결과를 docs/cleanup-checklist.md에 기록)
set -uo pipefail
cd "$(dirname "$0")/.."
source infra/env.sh
LOG="docs/logs/cleanup-$(date +%Y%m%d-%H%M%S).log"
mkdir -p docs/logs
mask() { sed -E 's/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/<GUID>/g'; }
exec > >(mask | tee "$LOG") 2>&1

echo "########## 1단계: 서비스 주체로 리소스 삭제 ($(date '+%F %T %Z')) ##########"
(
  source infra/sp-login.sh
  echo "[1] VM 삭제 (EC2 Terminate 대응)";            az vm delete -g "$RG" -n "$VM" --yes -o none
  echo "[2] OS 디스크 삭제 확인/삭제 (EBS 대응)";      az disk delete -g "$RG" -n "$OS_DISK" --yes -o none 2>/dev/null || echo "  (VM과 함께 이미 삭제됨)"
  echo "[3] NIC 삭제";                               az network nic delete -g "$RG" -n "$NIC" -o none
  echo "[4] Public IP 삭제 (Elastic IP Release 대응)"; az network public-ip delete -g "$RG" -n "$PIP" -o none
  echo "[5] Subnet에서 NSG/Route Table 연결 해제 (IGW Detach 대응)"
  az network vnet subnet update -g "$RG" --vnet-name "$VNET" -n "$SUBNET" --network-security-group "" --route-table "" -o none
  echo "[6] NSG 삭제";                               az network nsg delete -g "$RG" -n "$NSG" -o none
  echo "[7] Route Table 삭제 (0.0.0.0/0 → Internet 경로 포함)"; az network route-table delete -g "$RG" -n "$RT" -o none
  echo "[8] VNet(+Subnet) 삭제 (VPC 대응)";          az network vnet delete -g "$RG" -n "$VNET" -o none
  echo "[9] RG 내 남은 리소스:"; az resource list -g "$RG" --query "[].{type:type,name:name}" -o table
  az logout 2>/dev/null || true
)

echo "########## 2단계: Owner로 RG/IAM 삭제 ($(date '+%F %T %Z')) ##########"
unset AZURE_CONFIG_DIR
source "$SP_HOME/sp.env"
echo "[10] 역할 할당 삭제";   az role assignment delete --assignee "$APP_ID" --scope "/subscriptions/$SUB_ID/resourceGroups/$RG" -o none
echo "[11] 커스텀 역할 삭제 (할당 범위가 RG라서 RG보다 먼저)"
az role definition delete --name "$ROLE_NAME" --scope "/subscriptions/$SUB_ID/resourceGroups/$RG" -o none
echo "[12] 리소스 그룹 삭제 (배포 기록 perm-probe/vm_deploy_* 포함)"; az group delete -n "$RG" --yes -o none
echo "[13] NetworkWatcherRG 삭제 (VNet 생성 시 Azure가 자동으로 만든 것 — 다른 VNet이 없을 때만)"
OTHER_VNETS="$(az network vnet list --query "length([?resourceGroup!='$RG'])" -o tsv)"
if [ "$OTHER_VNETS" = "0" ] && az group exists -n NetworkWatcherRG | grep -q true; then
  az group delete -n NetworkWatcherRG --yes -o none
else
  echo "  (건너뜀: 다른 VNet ${OTHER_VNETS}개 존재 또는 RG 없음)"
fi
echo "[14] 서비스 주체/앱 등록 삭제"; az ad app delete --id "$APP_ID"
echo "[15] 로컬 인증서·SP 세션 삭제"; rm -rf "$SP_HOME"
ssh-keygen -R "${PUBLIC_IP:-0.0.0.0}" >/dev/null 2>&1 || true

echo "########## 3단계: 삭제 확인 ($(date '+%F %T %Z')) ##########"
echo "\$ az group exists -n $RG";                                   az group exists -n "$RG"
echo "\$ az vm list (구독 전체, b6-1)";                             az vm list --query "[?contains(name,'vm-web')].name" -o tsv | wc -l
echo "\$ az disk list (구독 전체, 미사용 포함)";                    az disk list --query "[?contains(name,'vm-web')].name" -o tsv | wc -l
echo "\$ az network public-ip list (b6-1)";                         az network public-ip list --query "[?name=='$PIP'].name" -o tsv | wc -l
echo "\$ az group exists -n NetworkWatcherRG";                       az group exists -n NetworkWatcherRG
echo "\$ az network vnet list (b6-1)";                              az network vnet list --query "[?name=='$VNET'].name" -o tsv | wc -l
echo "\$ az network nat gateway / lb / sql 사용 안 함 → 조회";     az network nat gateway list -o tsv | wc -l; az network lb list -o tsv | wc -l
echo "\$ az role definition list --custom-role-only (B6-1)";        az role definition list --custom-role-only true --query "[?roleName=='$ROLE_NAME'].roleName" -o tsv | wc -l
echo "\$ az ad sp list --display-name $SP_NAME";                    az ad sp list --display-name "$SP_NAME" --query "[].appId" -o tsv | wc -l
echo "로그: $LOG"
