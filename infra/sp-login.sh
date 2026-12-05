# [source 해서 사용] 서비스 주체 전용 az 세션으로 전환한다.
#   source infra/sp-login.sh
# 개인(Owner) 계정의 ~/.azure 로그인 상태와 분리하기 위해 AZURE_CONFIG_DIR을 따로 둔다.
source "$(dirname "${BASH_SOURCE[0]:-$0}")/env.sh"
source "$SP_HOME/sp.env"
export AZURE_CONFIG_DIR="$SP_HOME/azcli"
mkdir -p "$AZURE_CONFIG_DIR"
if ! az account show -o none 2>/dev/null; then
  az login --service-principal --username "$APP_ID" --certificate "$SP_HOME/sp-cert.pem" \
    --tenant "$TENANT_ID" -o none
fi
az account set --subscription "$SUB_ID"
echo "az 세션: $(az account show --query 'user.type' -o tsv) / $APP_ID"
