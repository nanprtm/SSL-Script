#!/bin/bash

# ===========================================
# SSL Installer (Non-Docker / Standalone)
# ===========================================
# Usage: 
#   curl -fsSL https://raw.githubusercontent.com/yourusername/docker-ssl/main/install-ssl-standalone.sh | sudo bash -s -- <domain> [email]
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

# Banner
echo -e "${GREEN}"
echo "╔═══════════════════════════════════════╗"
echo "║   SSL Installer (Standalone) v$VERSION   ║"
echo "╚═══════════════════════════════════════╝"
echo -e "${NC}"

# Help
show_help() {
    echo "Usage: $0 <domain> [email]"
    echo ""
    echo "Arguments:"
    echo "  domain    Required. Your domain name"
    echo "  email     Optional. Email for SSL notifications (default: admin@domain)"
    echo ""
    echo "Examples:"
    echo "  $0 example.com"
    echo "  $0 example.com admin@example.com"
    exit 0
}

[ "$1" = "-h" ] || [ "$1" = "--help" ] && show_help

# Validate
if [ -z "$DOMAIN" ]; then
    echo -e "${RED}Error: Domain is required${NC}"
    show_help
fi

EMAIL="${EMAIL:-admin@$DOMAIN}"

echo -e "Domain: ${YELLOW}$DOMAIN${NC}"
echo -e "Email:  ${YELLOW}$EMAIL${NC}"
echo ""

# Check root
if [ "$EUID" -ne 0 ]; then
    echo -e "${RED}Error: Please run as root (use sudo)${NC}"
    exit 1
fi

# Detect OS
echo -e "${BLUE}[1/6] Detecting OS...${NC}"

if [ -f /etc/os-release ]; then
    . /etc/os-release
    OS=$ID
    OS_VERSION=$VERSION_ID
else
    echo -e "${RED}Cannot detect OS${NC}"
    exit 1
fi

echo -e "Detected: ${YELLOW}$OS $OS_VERSION${NC}"

# Detect web server
echo -e "${BLUE}[2/6] Detecting web server...${NC}"

WEBSERVER=""

if systemctl is-active --quiet nginx; then
    WEBSERVER="nginx"
elif systemctl is-active --quiet apache2; then
    WEBSERVER="apache"
elif systemctl is-active --quiet httpd; then
    WEBSERVER="apache"
fi

if [ -z "$WEBSERVER" ]; then
    echo -e "${YELLOW}No web server running.${NC}"
    echo ""
    echo "Options:"
    echo "  1) Install Nginx (recommended)"
    echo "  2) Install Apache"
    echo "  3) Standalone mode (no web server)"
    echo ""
    read -p "Choose [1-3]: " choice
    
    case $choice in
        1)
            WEBSERVER="nginx"
            INSTALL_WEBSERVER=true
            ;;
        2)
            WEBSERVER="apache"
            INSTALL_WEBSERVER=true
            ;;
        3)
            WEBSERVER="standalone"
            INSTALL_WEBSERVER=false
            ;;
        *)
            echo -e "${RED}Invalid choice${NC}"
            exit 1
            ;;
    esac
else
    echo -e "Found: ${GREEN}$WEBSERVER${NC}"
    INSTALL_WEBSERVER=false
fi

# Install packages
echo -e "${BLUE}[3/6] Installing packages...${NC}"

case $OS in
    ubuntu|debian)
        apt-get update -qq
        
        if [ "$INSTALL_WEBSERVER" = true ]; then
            if [ "$WEBSERVER" = "nginx" ]; then
                apt-get install -y nginx
            else
                apt-get install -y apache2
            fi
        fi
        
        apt-get install -y certbot
        
        if [ "$WEBSERVER" = "nginx" ]; then
            apt-get install -y python3-certbot-nginx
        elif [ "$WEBSERVER" = "apache" ]; then
            apt-get install -y python3-certbot-apache
        fi
        ;;
        
    centos|rhel|rocky|almalinux|fedora)
        if command -v dnf &> /dev/null; then
            PKG="dnf"
        else
            PKG="yum"
        fi
        
        $PKG install -y epel-release 2>/dev/null || true
        
        if [ "$INSTALL_WEBSERVER" = true ]; then
            if [ "$WEBSERVER" = "nginx" ]; then
                $PKG install -y nginx
            else
                $PKG install -y httpd mod_ssl
            fi
        fi
        
        $PKG install -y certbot
        
        if [ "$WEBSERVER" = "nginx" ]; then
            $PKG install -y python3-certbot-nginx
        elif [ "$WEBSERVER" = "apache" ]; then
            $PKG install -y python3-certbot-apache
        fi
        ;;
        
    *)
        echo -e "${RED}Unsupported OS: $OS${NC}"
        exit 1
        ;;
esac

# Start web server if just installed
if [ "$INSTALL_WEBSERVER" = true ]; then
    echo -e "${BLUE}[4/6] Starting web server...${NC}"
    
    if [ "$WEBSERVER" = "nginx" ]; then
        systemctl enable nginx
        systemctl start nginx
    elif [ "$WEBSERVER" = "apache" ]; then
        if [ "$OS" = "ubuntu" ] || [ "$OS" = "debian" ]; then
            systemctl enable apache2
            systemctl start apache2
        else
            systemctl enable httpd
            systemctl start httpd
        fi
    fi
else
    echo -e "${BLUE}[4/6] Web server already running...${NC}"
fi

# Get certificate
echo -e "${BLUE}[5/6] Obtaining SSL certificate...${NC}"

case $WEBSERVER in
    nginx)
        certbot --nginx \
            -d "$DOMAIN" \
            --non-interactive \
            --agree-tos \
            --email "$EMAIL" \
            --redirect
        ;;
    apache)
        certbot --apache \
            -d "$DOMAIN" \
            --non-interactive \
            --agree-tos \
            --email "$EMAIL" \
            --redirect
        ;;
    standalone)
        certbot certonly --standalone \
            -d "$DOMAIN" \
            --non-interactive \
            --agree-tos \
            --email "$EMAIL"
        ;;
esac

if [ $? -ne 0 ]; then
    echo -e "${RED}Failed to obtain certificate${NC}"
    echo ""
    echo "Common issues:"
    echo "  - Domain not pointing to this server"
    echo "  - Port 80 blocked by firewall"
    echo "  - Another service using port 80"
    exit 1
fi

# Setup auto-renewal
echo -e "${BLUE}[6/6] Setting up auto-renewal...${NC}"

# Test renewal
certbot renew --dry-run

# Check if systemd timer exists
if systemctl list-timers | grep -q certbot; then
    echo -e "Auto-renewal: ${GREEN}systemd timer active${NC}"
else
    # Add cron job
    (crontab -l 2>/dev/null | grep -v certbot; echo "0 3 * * * certbot renew --quiet --post-hook 'systemctl reload nginx || systemctl reload apache2 || systemctl reload httpd' ") | crontab -
    echo -e "Auto-renewal: ${GREEN}cron job added${NC}"
fi

# Create management script
cat > /usr/local/bin/ssl-renew << 'EOF'
#!/bin/bash
certbot renew
EOF
chmod +x /usr/local/bin/ssl-renew

cat > /usr/local/bin/ssl-status << EOF
#!/bin/bash
echo "=== SSL Certificate Status ==="
certbot certificates
echo ""
echo "=== Expiry Check ==="
openssl s_client -connect $DOMAIN:443 -servername $DOMAIN 2>/dev/null | openssl x509 -noout -dates
EOF
chmod +x /usr/local/bin/ssl-status

# Summary
echo ""
echo -e "${GREEN}╔═══════════════════════════════════════╗${NC}"
echo -e "${GREEN}║         ✅ Setup Complete!            ║${NC}"
echo -e "${GREEN}╚═══════════════════════════════════════╝${NC}"
echo ""
echo -e "Your site: ${GREEN}https://$DOMAIN${NC}"
echo ""
echo -e "${BLUE}Certificate location:${NC}"
echo "  /etc/letsencrypt/live/$DOMAIN/"
echo ""
echo -e "${BLUE}Management commands:${NC}"
echo "  ssl-status    - Check certificate status"
echo "  ssl-renew     - Manually renew certificate"
echo ""
echo -e "${BLUE}Auto-renewal:${NC} Enabled (runs daily)"
echo ""
echo -e "${BLUE}Test your SSL:${NC}"
echo "  https://www.ssllabs.com/ssltest/analyze.html?d=$DOMAIN"
echo ""
```

---

**Updated repository structure:**
```
docker-ssl/
├── install.sh                    # Docker version
├── install-ssl-standalone.sh     # Non-Docker version
└── README.md