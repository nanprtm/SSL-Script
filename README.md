# SSL Installer

One-command SSL setup using Let's Encrypt.

## Docker Environment
```bash
curl -fsSL https://raw.githubusercontent.com/yourusername/docker-ssl/main/install-docker.sh | sudo bash -s -- yourdomain.com
```

## Non-Docker / Standalone
```bash
curl -fsSL https://raw.githubusercontent.com/yourusername/docker-ssl/main/install-ssl-standalone.sh | sudo bash -s -- yourdomain.com
```

## Usage
```bash
# Basic
curl -fsSL https://... | sudo bash -s -- example.com

# With email
curl -fsSL https://... | sudo bash -s -- example.com admin@example.com
```

## Requirements

### Docker version
- Docker installed
- Running container
- Domain pointing to server
- Ports 80/443 available

### Standalone version
- Ubuntu/Debian/CentOS/Rocky/AlmaLinux
- Domain pointing to server
- Ports 80/443 available

## Supported OS (Standalone)

- Ubuntu 20.04, 22.04, 24.04
- Debian 10, 11, 12
- CentOS 7, 8, 9
- Rocky Linux 8, 9
- AlmaLinux 8, 9
- Fedora

## Supported Web Servers (Standalone)

- Nginx (recommended)
- Apache
- Standalone (no web server)

## Management

### Docker
```bash
/opt/traefik/restart-app.sh
/opt/traefik/restart-traefik.sh
docker logs traefik -f
```

### Standalone
```bash
ssl-status      # Check certificate
ssl-renew       # Manual renewal
```

## License

MIT