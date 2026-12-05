#!/usr/bin/env bash
# [관리자(Owner) 계정으로 1회 실행] 실습용 리소스 그룹 + 최소권한 커스텀 역할 + 서비스 주체 준비.
# 이후의 모든 인프라 구축은 이 스크립트가 만든 서비스 주체로만 수행한다 (루트/Owner 계정 미사용).
set -euo pipefail
cd "$(dirname "$0")/.."
source infra/env.sh

SUB_ID="$(az account show --query id -o tsv)"
TENANT_ID="$(az account show --query tenantId -o tsv)"

echo "[0/5] 리소스 공급자 등록(구독 단위, 관리자 작업) — 서비스 주체에는 register 권한을 주지 않는다"
for ns in Microsoft.Network Microsoft.Compute; do
  az provider register -n "$ns" --wait -o none
done

echo "[1/5] 리소스 그룹 생성: $RG ($LOCATION)"
az group create -n "$RG" -l "$LOCATION" --tags $TAGS -o none

echo "[2/5] 커스텀 역할 생성: $ROLE_NAME (할당 범위 = $RG 한정)"
RG_SCOPE="/subscriptions/$SUB_ID/resourceGroups/$RG"
ROLE_TMP="${TMPDIR:-/tmp}/b6-1-role.json"
sed "s/{SUBSCRIPTION_ID}/$SUB_ID/" infra/iam/role-web-infra-operator.json > "$ROLE_TMP"
# 할당 범위가 RG라서 조회/갱신 시에도 --scope를 RG로 줘야 역할이 보인다
if az role definition list --custom-role-only true --name "$ROLE_NAME" --scope "$RG_SCOPE" --query "[0].id" -o tsv | grep -q .; then
  # update는 'az role definition list' 출력 형식(roleName/permissions)을 요구 → 현재 정의에 Actions만 덮어쓴다
  az role definition list --custom-role-only true --name "$ROLE_NAME" --scope "$RG_SCOPE" --query "[0]" -o json \
    | python3 -c 'import sys,json; cur=json.load(sys.stdin); want=json.load(open(sys.argv[1])); cur["permissions"][0]["actions"]=want["Actions"]; json.dump(cur,open(sys.argv[1],"w"))' "$ROLE_TMP"
  az role definition update --role-definition "$ROLE_TMP" -o none
else
  az role definition create --role-definition "$ROLE_TMP" -o none
fi

echo "[3/5] 서비스 주체 생성(인증서 기반, 역할 없이 생성)"
mkdir -p "$SP_HOME" && chmod 700 "$SP_HOME"
SP_JSON="$(az ad sp create-for-rbac --name "$SP_NAME" --create-cert --years 1 -o json)"
APP_ID="$(echo "$SP_JSON" | python3 -c 'import sys,json;print(json.load(sys.stdin)["appId"])')"
CERT_FILE="$(echo "$SP_JSON" | python3 -c 'import sys,json;print(json.load(sys.stdin)["fileWithCertAndPrivateKey"])')"
mv "$CERT_FILE" "$SP_HOME/sp-cert.pem" && chmod 600 "$SP_HOME/sp-cert.pem"
SP_OBJ_ID="$(az ad sp show --id "$APP_ID" --query id -o tsv)"
printf 'APP_ID=%s\nTENANT_ID=%s\nSUB_ID=%s\n' "$APP_ID" "$TENANT_ID" "$SUB_ID" > "$SP_HOME/sp.env"

echo "[4/5] 역할 할당: $SP_NAME → $ROLE_NAME @ $RG"
for i in 1 2 3 4 5 6; do   # 새 역할 정의/서비스 주체가 복제될 때까지 재시도
  if az role assignment create --assignee-object-id "$SP_OBJ_ID" --assignee-principal-type ServicePrincipal \
       --role "$ROLE_NAME" --scope "/subscriptions/$SUB_ID/resourceGroups/$RG" -o none 2>/dev/null; then break; fi
  echo "  역할/주체 복제 대기 중... ($i)"; sleep 15
done

echo "[5/5] 확인"
az role assignment list --assignee "$APP_ID" --all --query "[].{role:roleDefinitionName,scope:scope}" -o table
echo "서비스 주체 정보: $SP_HOME/sp.env, 인증서: $SP_HOME/sp-cert.pem (저장소 밖)"
