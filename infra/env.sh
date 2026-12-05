# 공통 변수 — 모든 스크립트에서 `source infra/env.sh`로 불러 쓴다.
# AWS 개념 대응: VPC→VNet, Subnet→Subnet, IGW→(Route의 Internet next hop),
#               SG→NSG, EC2→VM, EBS→Managed Disk, EIP→Static Public IP, IAM→Entra 서비스 주체 + RBAC

export LOCATION="koreacentral"            # 서울 리전 (AWS ap-northeast-2 대응)
export RG="rg-b6-1"

export VNET="vnet-b6-1"
export VNET_CIDR="10.0.0.0/16"
export SUBNET="snet-public"
export SUBNET_CIDR="10.0.1.0/24"
export RT="rt-public"
export NSG="nsg-web"
export PIP="pip-web"
export NIC="nic-web"
export VM="vm-web"
export OS_DISK="osdisk-vm-web"

export VM_SIZE="Standard_B2ats_v2"         # 프리 서비스 대상(750h/월). 서울 리전엔 B1s가 없음
export VM_IMAGE="Canonical:ubuntu-24_04-lts:server:latest"
export ADMIN_USER="azureuser"
export SSH_KEY="$HOME/.ssh/codyssey-b6-1"

export ROLE_NAME="B6-1 Web Infra Operator"
export SP_NAME="sp-b6-1-web-operator"
export SP_HOME="$HOME/.azure-b6-1"          # 서비스 주체 인증서/로그인 상태 (저장소 밖)

export TAGS="project=codyssey-b6-1 purpose=practice cleanup=required"
