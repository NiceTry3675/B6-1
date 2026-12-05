#!/usr/bin/env bash
# [로컬에서 실행] SSH로 VM에 접속해 Nginx를 설치/설정하고 인스턴스 내부에서 검증한다.
set -euo pipefail
cd "$(dirname "$0")/.."
source infra/env.sh

PUBLIC_IP="${PUBLIC_IP:?PUBLIC_IP 환경변수를 지정하세요}"
SSH_OPTS=(-i "$SSH_KEY" -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10)

echo "[1/3] 설정 파일 업로드 (scp)"
scp "${SSH_OPTS[@]}" infra/web/nginx-default.conf infra/web/index.html "$ADMIN_USER@$PUBLIC_IP:/tmp/"

echo "[2/3] 원격 설치/설정 (ssh)"
ssh "${SSH_OPTS[@]}" "$ADMIN_USER@$PUBLIC_IP" 'bash -s' <<'REMOTE'
set -euo pipefail
echo "== 아웃바운드 인터넷 확인 (Route 0.0.0.0/0 → Internet) =="
curl -sS -o /dev/null -w "curl https://example.com -> HTTP %{http_code}\n" https://example.com

echo "== Nginx 설치 =="
sudo DEBIAN_FRONTEND=noninteractive apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq nginx >/dev/null

echo "== 설정 반영 =="
sudo install -m 644 /tmp/nginx-default.conf /etc/nginx/sites-available/default
sed -e "s/__HOSTNAME__/$(hostname)/" \
    -e "s/__PRIVATE_IP__/$(hostname -I | awk '{print $1}')/" \
    -e "s|__NGINX_VERSION__|$(nginx -v 2>&1 | cut -d: -f2 | xargs)|" \
    -e "s/__DEPLOYED_AT__/$(date '+%Y-%m-%d %H:%M %Z')/" /tmp/index.html \
  | sudo tee /var/www/html/index.html >/dev/null
sudo rm -f /var/www/html/index.nginx-debian.html
sudo nginx -t
sudo systemctl enable --now nginx
sudo systemctl reload nginx
REMOTE

echo "[3/3] 인스턴스 내부 검증"
ssh "${SSH_OPTS[@]}" "$ADMIN_USER@$PUBLIC_IP" 'bash -s' <<'REMOTE'
echo "\$ systemctl is-active nginx"; systemctl is-active nginx
echo "\$ curl -s -o /dev/null -w '%{http_code}' http://localhost"; curl -s -o /dev/null -w '%{http_code}\n' http://localhost
echo "\$ curl -i http://localhost/health"; curl -si http://localhost/health
REMOTE
