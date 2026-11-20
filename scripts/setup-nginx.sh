#!/bin/bash
set -e

# 스크립트 위치 기준 경로 계산
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SSL_SOURCE_DIR="$(cd "$SCRIPT_DIR/../gateway-service/src/main/resources" && pwd 2>/dev/null || true)"

FULLCHAIN_SRC="$SSL_SOURCE_DIR/fullchain.pem"
PRIVATE_KEY_SRC="$SSL_SOURCE_DIR/private.key"

echo "=== 0단계: 인증서 원본 파일 확인 ==="
if [ ! -d "$SSL_SOURCE_DIR" ]; then
    echo "오류: gateway-service 리소스 디렉토리를 찾을 수 없습니다: $SCRIPT_DIR/../gateway-service/src/main/resources"
    exit 1
fi

if [ ! -f "$FULLCHAIN_SRC" ] || [ ! -f "$PRIVATE_KEY_SRC" ]; then
    echo "오류: 인증서 파일이 존재하지 않습니다."
    echo "  확인 대상 경로: $SSL_SOURCE_DIR"
    echo "  - fullchain.pem: $([ -f "$FULLCHAIN_SRC" ] && echo '존재함' || echo '없음')"
    echo "  - private.key:   $([ -f "$PRIVATE_KEY_SRC" ] && echo '존재함' || echo '없음')"
    exit 1
fi

echo "인증서 파일 확인 완료:"
echo "  - $FULLCHAIN_SRC"
echo "  - $PRIVATE_KEY_SRC"

echo "=== 1단계: Nginx 설치 및 방화벽 설정 ==="
# 저장소 멈춤 방지를 위해 필수 저장소 우선 설치 시도
if ! command -v nginx > /dev/null 2>&1; then
    sudo dnf --noplugins --disablerepo="*" --enablerepo="ol9_baseos_latest" --enablerepo="ol9_appstream" install -y nginx -4 || sudo dnf install -y nginx
fi
sudo systemctl enable nginx

# OS 방화벽(firewalld) HTTP, HTTPS 포트 허용
if command -v firewall-cmd > /dev/null 2>&1; then
    echo "방화벽(firewalld) 80, 443 포트 개방..."
    sudo firewall-cmd --permanent --add-service=http 2>/dev/null || true
    sudo firewall-cmd --permanent --add-service=https 2>/dev/null || true
    sudo firewall-cmd --reload 2>/dev/null || true
fi

# SELinux: Nginx가 내부 포트(8080, 8081 등)로 리버스 프록시 통신 허용 (502 Bad Gateway 방지)
if command -v setsebool > /dev/null 2>&1; then
    echo "SELinux 네트워크 연결 허용 설정..."
    sudo setsebool -P httpd_can_network_connect 1 2>/dev/null || true
fi

echo "=== 2단계: SSL 디렉토리 생성 및 인증서 복사 ==="
sudo mkdir -p /etc/nginx/ssl

# 기존 파일/심링크 삭제 후 실제 파일 복사 (SELinux 권한 거부 방지)
sudo rm -f /etc/nginx/ssl/fullchain.pem /etc/nginx/ssl/private.key
sudo cp -f "$FULLCHAIN_SRC" /etc/nginx/ssl/fullchain.pem
sudo cp -f "$PRIVATE_KEY_SRC" /etc/nginx/ssl/private.key

# 권한 및 SELinux 보안 라벨 적용
sudo chmod 644 /etc/nginx/ssl/fullchain.pem
sudo chmod 600 /etc/nginx/ssl/private.key
sudo restorecon -Rv /etc/nginx/ssl 2>/dev/null || true

echo "인증서 파일 복사 완료:"
ls -l /etc/nginx/ssl/

echo "=== 3단계: Nginx 설정 파일 생성 (/etc/nginx/conf.d/blacktokki.conf) ==="
cat << 'CONF' | sudo tee /etc/nginx/conf.d/blacktokki.conf
# 1) 허용할 Origin 매핑 (gateway의 allowedOrigins 반영)
map $http_origin $cors_origin {
    default "";
    "~^https?://localhost(:[0-9]+)?$" "$http_origin";
    "https://blacktokki.github.io" "$http_origin";
}

# WebSocket 연결 처리를 위한 Connection 헤더 매핑
map $http_upgrade $connection_upgrade {
    default upgrade;
    '' close;
}

# 2) HTTP(80) 요청을 HTTPS(443)로 자동 리다이렉트
server {
    listen 80;
    server_name _;
    return 301 https://$host$request_uri;
}

# 3) HTTPS(443) 게이트웨이 (Spring Cloud Gateway 완전 복제)
server {
    listen 443 ssl;
    server_name _;

    ssl_certificate /etc/nginx/ssl/fullchain.pem;
    ssl_certificate_key /etc/nginx/ssl/private.key;

    # 파일 업로드 1MB 제한 해제 (Spring Boot 업로드 허용)
    client_max_body_size 50M;

    # HTTP/1.1 및 WebSocket / SSE 완벽 지원
    proxy_http_version 1.1;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $connection_upgrade;

    # 스프링 부트가 HTTPS 및 원래 호스트를 정확히 인식하도록 헤더 전달
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto https;
    proxy_set_header X-Forwarded-Port 443;
    proxy_set_header X-Forwarded-Host $host;

    # gateway의 DedupeResponseHeader 기능: 백엔드의 CORS 헤더를 숨겨 중복 충돌 방지
    proxy_hide_header 'Access-Control-Allow-Origin';
    proxy_hide_header 'Access-Control-Allow-Credentials';
    proxy_hide_header 'Access-Control-Allow-Methods';
    proxy_hide_header 'Access-Control-Allow-Headers';

    # -----------------------------------------------------------
    # Route 0: /account/** -> account-service (8080)
    # -----------------------------------------------------------
    location ^~ /account {
        # gateway의 RewriteResponseHeader=Location 기능: http와 도메인을 모두 https://$host/account/ 로 변환
        proxy_redirect ~^https?://[^/]+/(.*)$ https://$host/account/$1;
        proxy_redirect / /account/;
        proxy_cookie_path / /;

        # OPTIONS 프리플라이트 처리
        if ($request_method = 'OPTIONS') {
            add_header 'Access-Control-Allow-Origin' '$cors_origin' always;
            add_header 'Access-Control-Allow-Credentials' 'true' always;
            add_header 'Access-Control-Allow-Methods' 'GET, POST, PUT, DELETE, PATCH, OPTIONS' always;
            add_header 'Access-Control-Allow-Headers' 'Authorization, Content-Type, Accept, Origin, X-Requested-With, DNT, User-Agent, If-Modified-Since, Cache-Control, Range' always;
            add_header 'Access-Control-Max-Age' 3600;
            add_header 'Content-Length' 0;
            add_header 'Content-Type' 'text/plain charset=UTF-8';
            return 204;
        }

        add_header 'Access-Control-Allow-Origin' '$cors_origin' always;
        add_header 'Access-Control-Allow-Credentials' 'true' always;
        add_header 'Access-Control-Allow-Methods' 'GET, POST, PUT, DELETE, PATCH, OPTIONS' always;
        add_header 'Access-Control-Allow-Headers' 'Authorization, Content-Type, Accept, Origin, X-Requested-With, DNT, User-Agent, If-Modified-Since, Cache-Control, Range' always;

        # gateway의 RewritePath=/account/(?<remaining>.*), /${remaining} 기능
        rewrite ^/account/?(.*)$ /$1 break;
        proxy_pass http://127.0.0.1:8080;
    }

    # -----------------------------------------------------------
    # Route 1: /login -> account-service (8080)
    # -----------------------------------------------------------
    location = /login {
        proxy_redirect ~^https?://[^/]+/(.*)$ https://$host/$1;
        proxy_redirect / /;
        proxy_cookie_path / /;

        if ($request_method = 'OPTIONS') {
            add_header 'Access-Control-Allow-Origin' '$cors_origin' always;
            add_header 'Access-Control-Allow-Credentials' 'true' always;
            add_header 'Access-Control-Allow-Methods' 'GET, POST, PUT, DELETE, PATCH, OPTIONS' always;
            add_header 'Access-Control-Allow-Headers' 'Authorization, Content-Type, Accept, Origin, X-Requested-With, DNT, User-Agent, If-Modified-Since, Cache-Control, Range' always;
            add_header 'Access-Control-Max-Age' 3600;
            add_header 'Content-Length' 0;
            add_header 'Content-Type' 'text/plain charset=UTF-8';
            return 204;
        }

        add_header 'Access-Control-Allow-Origin' '$cors_origin' always;
        add_header 'Access-Control-Allow-Credentials' 'true' always;
        add_header 'Access-Control-Allow-Methods' 'GET, POST, PUT, DELETE, PATCH, OPTIONS' always;
        add_header 'Access-Control-Allow-Headers' 'Authorization, Content-Type, Accept, Origin, X-Requested-With, DNT, User-Agent, If-Modified-Since, Cache-Control, Range' always;

        proxy_pass http://127.0.0.1:8080/login;
    }

    # -----------------------------------------------------------
    # Route 3: /notebook/** -> notebook-service (8081)
    # -----------------------------------------------------------
    location ^~ /notebook {
        proxy_redirect ~^https?://[^/]+/(.*)$ https://$host/notebook/$1;
        proxy_redirect / /notebook/;
        proxy_cookie_path / /;

        if ($request_method = 'OPTIONS') {
            add_header 'Access-Control-Allow-Origin' '$cors_origin' always;
            add_header 'Access-Control-Allow-Credentials' 'true' always;
            add_header 'Access-Control-Allow-Methods' 'GET, POST, PUT, DELETE, PATCH, OPTIONS' always;
            add_header 'Access-Control-Allow-Headers' 'Authorization, Content-Type, Accept, Origin, X-Requested-With, DNT, User-Agent, If-Modified-Since, Cache-Control, Range' always;
            add_header 'Access-Control-Max-Age' 3600;
            add_header 'Content-Length' 0;
            add_header 'Content-Type' 'text/plain charset=UTF-8';
            return 204;
        }

        add_header 'Access-Control-Allow-Origin' '$cors_origin' always;
        add_header 'Access-Control-Allow-Credentials' 'true' always;
        add_header 'Access-Control-Allow-Methods' 'GET, POST, PUT, DELETE, PATCH, OPTIONS' always;
        add_header 'Access-Control-Allow-Headers' 'Authorization, Content-Type, Accept, Origin, X-Requested-With, DNT, User-Agent, If-Modified-Since, Cache-Control, Range' always;

        rewrite ^/notebook/?(.*)$ /$1 break;
        proxy_pass http://127.0.0.1:8081;
    }
}
CONF

echo "=== 4단계: Nginx 설정 검증 및 시작 ==="
sudo nginx -t
sudo systemctl restart nginx

echo "=========================================================="
echo " [완료] Nginx가 성공적으로 설정되고 실행되었습니다!"
echo "=========================================================="
