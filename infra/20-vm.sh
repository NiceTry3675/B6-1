#!/usr/bin/env bash
# [서비스 주체로 실행] Public Subnet의 NIC에 붙는 Ubuntu VM 1대 (AWS EC2 + EBS 대응)
set -euo pipefail
cd "$(dirname "$0")/.."
source infra/sp-login.sh

echo "[1/2] VM $VM 생성 ($VM_SIZE, $VM_IMAGE)"
# - NIC를 미리 만들어 --nics로 연결 → az가 NSG/Public IP를 임의로 추가 생성하지 않음
# - OS 디스크 30GiB: Ubuntu 마켓플레이스 이미지 최소 크기(더 작게 지정 불가)
# - 비밀번호 로그인 비활성화, SSH 공개키만 허용
az vm create -g "$RG" -n "$VM" -l "$LOCATION" \
  --image "$VM_IMAGE" --size "$VM_SIZE" \
  --nics "$NIC" \
  --admin-username "$ADMIN_USER" --ssh-key-values "${SSH_KEY}.pub" \
  --authentication-type ssh \
  --os-disk-name "$OS_DISK" --os-disk-size-gb 30 --storage-sku StandardSSD_LRS \
  --os-disk-delete-option Delete --nic-delete-option Detach \
  --tags $TAGS -o none

echo "[2/2] 상태 확인"
az vm show -g "$RG" -n "$VM" -d \
  --query "{name:name,size:hardwareProfile.vmSize,power:powerState,publicIp:publicIps,privateIp:privateIps}" -o table
