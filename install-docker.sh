#!/bin/bash

# ===========================================
# Docker SSL Installer
# ===========================================
# Usage: 
#   curl -fsSL https://raw.githubusercontent.com/yourusername/docker-ssl/main/install-docker.sh | sudo bash -s -- <domain> [email] [port]
# ===========================================

VERSION="1.0.0"

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Arguments
DOMAIN="${1:-}"
EMAIL="${2:-}"
APP_PORT="${3:-3001}"
TRAEFIK_DIR="/opt/traefik"

# Banner
echo -e "${GREEN}"
echo "╔═══════════════════════════════════════╗"
echo "║     Docker SSL Installer v$VERSION       ║"
echo "╚═══════════════════════════════════════╝"
echo -e "${NC}"

# Help
show_help() {
    echo "Usage: $0 <domain> [email] [port]"
    echo ""
    echo "Arguments:"
    echo "  domain    Required. Your domain name"
    echo "  email     Optional. Email for SSL (default: admin@domain)"
    echo "  port      Optional. App's internal port (default: 3001)"
    echo ""
    echo "Examples:"
    echo "  $0 example.com"
    echo "  $0 example.com admin@example.com"
    echo "  $0 example.com admin@example.com 8080"
    exit 0
}

[ "$1" = "-h" ] || [ "$1" = "--help" ] && show_help

# Validate
if [ -z "$DOMAIN" ]; then
    echo -e "${RED}Error: Domain is required${NC}"
    show_help
fi

EMAIL="${EMAIL:-admin@$DOMAIN}"

echo -e "Domain:   ${YELLOW}$DOMAIN${NC}"
echo -e "Email:    ${YELLOW}$EMAIL${NC}"
echo -e "App Port: ${YELLOW}$APP_PORT${NC}"
echo ""

# Check root
if [ "$EUID" -ne 0 ]; then
    echo -e "${RED}Error: Please run as root (use sudo)${NC}"
    exit 1
fi

# Check Docker
if ! command -v docker &> /dev/null; then
    echo -e "${RED}Error: Docker is not installed${NC}"
    exit 1
fi

# Find container
echo -e "${BLUE}[1/6] Finding container on port $APP_PORT...${NC}"

CONTAINER_NAME=$(docker ps --format '{{.Names}} {{.Ports}}' | grep "$APP_PORT" | awk '{print $1}' | head -1)

if [ -z "$CONTAINER_NAME" ]; then
    echo ""
    echo "Running containers:"
    docker ps --format "  {{.Names}}\t{{.Ports}}"
    echo ""
    read -p "Enter container name: " CONTAINER_NAME
fi

if [ -z "$CONTAINER_NAME" ]; then
    echo -e "${RED}No container specified. Exiting.${NC}"
    exit 1
fi

echo -e "Found: ${GREEN}$CONTAINER_NAME${NC}"

# Extract config
echo -e "${BLUE}[2/6] Extracting container configuration...${NC}"

IMAGE=$(docker inspect --format='{{.Config.Image}}' "$CONTAINER_NAME")
INTERNAL_PORT=$(docker inspect --format='{{range $p, $conf := .Config.ExposedPorts}}{{$p}}{{end}}' "$CONTAINER_NAME" | grep -oE '[0-9]+' | head -1)
INTERNAL_PORT="${INTERNAL_PORT:-$APP_PORT}"
RESTART=$(docker inspect --format='{{.HostConfig.RestartPolicy.Name}}' "$CONTAINER_NAME")
RESTART="${RESTART:-unless-stopped}"

# Get env vars
ENV_ARGS=""
while IFS= read -r line; do
    if [ -n "$line" ] && [[ ! "$line" =~ ^(PATH|HOME|HOSTNAME)= ]]; then
        ENV_ARGS="$ENV_ARGS -e \"$line\""
    fi
done < <(docker inspect --format='{{range .Config.Env}}{{println .}}{{end}}' "$CONTAINER_NAME")

# Get volumes
VOLUME_ARGS=""
while IFS= read -r line; do
    if [ -n "$line" ]; then
        VOLUME_ARGS="$VOLUME_ARGS -v $line"
    fi
done < <(docker inspect --format='{{range .Mounts}}{{.Source}}:{{.Destination}}{{"\n"}}{{end}}' "$CONTAINER_NAME" | grep -v "^$")

echo -e "  Image: ${YELLOW}$IMAGE${NC}"
echo -e "  Port:  ${YELLOW}$INTERNAL_PORT${NC}"

# Create network
echo -e "${BLUE}[3/6] Creating Docker network...${NC}"
docker network create web 2>/dev/null || true

# Setup Traefik
echo -e "${BLUE}[4/6] Setting up Traefik...${NC}"
mkdir -p "$TRAEFIK_DIR/letsencrypt"

cat > "$TRAEFIK_DIR/traefik.yml" << EOF
api:
  dashboard: false

entryPoints:
  web:
    address: ":80"
    http:
      redirections:
        entryPoint:
          to: websecure
          scheme: https
  websecure:
    address: ":443"

providers:
  docker:
    endpoint: "unix:///var/run/docker.sock"
    exposedByDefault: false
    network: web

certificatesResolvers:
  letsencrypt:
    acme:
      email: $EMAIL
      storage: /letsencrypt/acme.json
      httpChallenge:
        entryPoint: web
EOF

touch "$TRAEFIK_DIR/letsencrypt/acme.json"
chmod 600 "$TRAEFIK_DIR/letsencrypt/acme.json"

# Start Traefik
if docker ps --format '{{.Names}}' | grep -q "^traefik$"; then
    echo "Traefik already running"
else
    docker run -d \
        --name traefik \
        --restart unless-stopped \
        --network web \
        -p 80:80 \
        -p 443:443 \
        -v /var/run/docker.sock:/var/run/docker.sock:ro \
        -v "$TRAEFIK_DIR/traefik.yml:/etc/traefik/traefik.yml:ro" \
        -v "$TRAEFIK_DIR/letsencrypt:/letsencrypt" \
        --security-opt no-new-privileges:true \
        traefik:v3.0
fi

sleep 3

# Restart app with SSL
echo -e "${BLUE}[5/6] Restarting app with SSL...${NC}"

ROUTER_NAME=$(echo "$CONTAINER_NAME" | tr '.' '-' | tr '_' '-')

docker stop "$CONTAINER_NAME" 2>/dev/null || true
docker rm "$CONTAINER_NAME" 2>/dev/null || true

# Build and run command
eval docker run -d \
    --name "$CONTAINER_NAME" \
    --restart "$RESTART" \
    --network web \
    $VOLUME_ARGS \
    $ENV_ARGS \
    --label "traefik.enable=true" \
    --label "traefik.http.routers.${ROUTER_NAME}.rule=Host\(\\\`$DOMAIN\\\`\)" \
    --label "traefik.http.routers.${ROUTER_NAME}.entrypoints=websecure" \
    --label "traefik.http.routers.${ROUTER_NAME}.tls.certresolver=letsencrypt" \
    --label "traefik.http.services.${ROUTER_NAME}.loadbalancer.server.port=$INTERNAL_PORT" \
    "$IMAGE"

sleep 5

# Create restart script
echo -e "${BLUE}[6/6] Creating management scripts...${NC}"

cat > "$TRAEFIK_DIR/restart-app.sh" << EOF
#!/bin/bash
docker stop $CONTAINER_NAME 2>/dev/null
docker rm $CONTAINER_NAME 2>/dev/null

docker run -d \\
    --name "$CONTAINER_NAME" \\
    --restart "$RESTART" \\
    --network web \\
    $VOLUME_ARGS \\
    $ENV_ARGS \\
    --label "traefik.enable=true" \\
    --label "traefik.http.routers.${ROUTER_NAME}.rule=Host(\\\`$DOMAIN\\\`)" \\
    --label "traefik.http.routers.${ROUTER_NAME}.entrypoints=websecure" \\
    --label "traefik.http.routers.${ROUTER_NAME}.tls.certresolver=letsencrypt" \\
    --label "traefik.http.services.${ROUTER_NAME}.loadbalancer.server.port=$INTERNAL_PORT" \\
    "$IMAGE"
EOF
chmod +x "$TRAEFIK_DIR/restart-app.sh"

cat > "$TRAEFIK_DIR/restart-traefik.sh" << EOF
#!/bin/bash
docker stop traefik 2>/dev/null
docker rm traefik 2>/dev/null

docker run -d \\
    --name traefik \\
    --restart unless-stopped \\
    --network web \\
    -p 80:80 \\
    -p 443:443 \\
    -v /var/run/docker.sock:/var/run/docker.sock:ro \\
    -v $TRAEFIK_DIR/traefik.yml:/etc/traefik/traefik.yml:ro \\
    -v $TRAEFIK_DIR/letsencrypt:/letsencrypt \\
    --security-opt no-new-privileges:true \\
    traefik:v3.0
EOF
chmod +x "$TRAEFIK_DIR/restart-traefik.sh"

# Verify
if docker ps | grep -q "$CONTAINER_NAME" && docker ps | grep -q "traefik"; then
    echo ""
    echo -e "${GREEN}╔═══════════════════════════════════════╗${NC}"
    echo -e "${GREEN}║         ✅ Setup Complete!            ║${NC}"
    echo -e "${GREEN}╚═══════════════════════════════════════╝${NC}"
    echo ""
    echo -e "Your app: ${GREEN}https://$DOMAIN${NC}"
    echo ""
    echo -e "${YELLOW}SSL certificate may take 1-2 minutes.${NC}"
    echo ""
    echo -e "${BLUE}Management scripts:${NC}"
    echo "  $TRAEFIK_DIR/restart-app.sh"
    echo "  $TRAEFIK_DIR/restart-traefik.sh"
    echo ""
    echo -e "${BLUE}View logs:${NC}"
    echo "  docker logs $CONTAINER_NAME -f"
    echo "  docker logs traefik -f"
    echo ""
else
    echo -e "${RED}Error: Setup failed${NC}"
    echo "Check: docker logs traefik"
    exit 1
fi