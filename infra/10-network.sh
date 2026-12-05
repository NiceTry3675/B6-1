#!/usr/bin/env bash
# [서비스 주체로 실행] VNet / Public Subnet / Route Table(0.0.0.0/0 → Internet) / NSG / Public IP
set -euo pipefail
cd "$(dirname "$0")/.."
source infra/sp-login.sh

MY_IP="${MY_IP:-$(curl -s --max-time 10 https://api.ipify.org)}"
echo "SSH 허용 소스 IP: ${MY_IP}/32"

echo "[1/6] VNet $VNET ($VNET_CIDR) + Subnet $SUBNET ($SUBNET_CIDR)"
az network vnet create -g "$RG" -n "$VNET" -l "$LOCATION" \
  --address-prefixes "$VNET_CIDR" \
  --subnet-name "$SUBNET" --subnet-prefixes "$SUBNET_CIDR" \
  --tags $TAGS -o none

echo "[2/6] Route Table $RT: 0.0.0.0/0 → Internet (AWS의 IGW 경로에 해당)"
az network route-table create -g "$RG" -n "$RT" -l "$LOCATION" --tags $TAGS -o none
az network route-table route create -g "$RG" --route-table-name "$RT" \
  -n "default-to-internet" --address-prefix "0.0.0.0/0" --next-hop-type Internet -o none

echo "[3/6] NSG $NSG: 80은 0.0.0.0/0, 22는 내 IP/32만 허용 (그 외 인바운드는 기본 DenyAllInBound)"
az network nsg create -g "$RG" -n "$NSG" -l "$LOCATION" --tags $TAGS -o none
az network nsg rule create -g "$RG" --nsg-name "$NSG" -n "Allow-HTTP-Internet" \
  --priority 100 --direction Inbound --access Allow --protocol Tcp \
  --source-address-prefixes "0.0.0.0/0" --source-port-ranges "*" \
  --destination-address-prefixes "*" --destination-port-ranges 80 -o none
az network nsg rule create -g "$RG" --nsg-name "$NSG" -n "Allow-SSH-MyIP" \
  --priority 110 --direction Inbound --access Allow --protocol Tcp \
  --source-address-prefixes "${MY_IP}/32" --source-port-ranges "*" \
  --destination-address-prefixes "*" --destination-port-ranges 22 -o none

echo "[4/6] Subnet에 Route Table + NSG 연결"
az network vnet subnet update -g "$RG" --vnet-name "$VNET" -n "$SUBNET" \
  --route-table "$RT" --network-security-group "$NSG" -o none

echo "[5/6] 고정 Public IP $PIP (Standard, Static — AWS Elastic IP에 해당)"
az network public-ip create -g "$RG" -n "$PIP" -l "$LOCATION" \
  --sku Standard --allocation-method Static --version IPv4 --tags $TAGS -o none

echo "[6/6] NIC $NIC (Subnet + Public IP 연결)"
az network nic create -g "$RG" -n "$NIC" -l "$LOCATION" \
  --vnet-name "$VNET" --subnet "$SUBNET" --public-ip-address "$PIP" --tags $TAGS -o none

echo "완료. Public IP: $(az network public-ip show -g "$RG" -n "$PIP" --query ipAddress -o tsv)"
