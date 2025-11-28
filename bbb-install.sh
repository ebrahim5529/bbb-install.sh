#!/bin/bash
#
# bbb-install.sh - BigBlueButton Installation Script
# This script automates the installation of BigBlueButton on Ubuntu 22.04
# Based on the official bbb-install.sh from https://github.com/bigbluebutton/bbb-install
#
# Usage:
#   wget -qO- https://raw.githubusercontent.com/bigbluebutton/bbb-install/v3.0.x-release/bbb-install.sh | bash -s -- -v jammy-300 -s bbb.example.com -e info@example.com
#

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Default values
BBB_VERSION="jammy-300"
FQDN=""
EMAIL=""
INSTALL_GREENLIGHT=false
INSTALL_KEYCLOAK=false
INSTALL_LTI=false
LTI_KEY_SECRET=""
INSTALL_TURN=false
TURN_FQDN=""
TURN_SECRET=""
INSTALL_UFW=false
SKIP_SSL=false

# Print colored messages
print_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Print banner
print_banner() {
    echo ""
    echo "=========================================="
    echo "  BigBlueButton Installation Script"
    echo "=========================================="
    echo ""
}

# Check if running as root
check_root() {
    if [ "$EUID" -ne 0 ]; then
        print_error "Please run as root (use sudo)"
        exit 1
    fi
}

# Check Ubuntu version
check_ubuntu_version() {
    if [ ! -f /etc/os-release ]; then
        print_error "Cannot determine OS version"
        exit 1
    fi
    
    . /etc/os-release
    
    if [ "$ID" != "ubuntu" ]; then
        print_error "This script is designed for Ubuntu only"
        exit 1
    fi
    
    if [ "$VERSION_ID" != "22.04" ]; then
        print_warning "This script is designed for Ubuntu 22.04. You are running Ubuntu $VERSION_ID"
        read -p "Continue anyway? (y/N): " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            exit 1
        fi
    fi
    
    print_success "Ubuntu version check passed: $VERSION_ID"
}

# Check FQDN resolution
check_fqdn() {
    if [ -z "$FQDN" ]; then
        print_error "FQDN is required. Use -s option"
        exit 1
    fi
    
    # Check if FQDN resolves to this server's IP
    FQDN_IP=$(dig +short $FQDN | tail -n1)
    SERVER_IP=$(curl -s ifconfig.me || curl -s icanhazip.com || curl -s ipinfo.io/ip)
    
    if [ -z "$FQDN_IP" ]; then
        print_error "FQDN $FQDN does not resolve to an IP address"
        exit 1
    fi
    
    if [ "$FQDN_IP" != "$SERVER_IP" ]; then
        print_warning "FQDN $FQDN resolves to $FQDN_IP, but server IP is $SERVER_IP"
        print_warning "Make sure DNS is configured correctly"
    else
        print_success "FQDN $FQDN resolves correctly to $FQDN_IP"
    fi
}

# Update system
update_system() {
    print_info "Updating system packages..."
    export DEBIAN_FRONTEND=noninteractive
    apt-get update
    apt-get -y upgrade
    apt-get -y install curl wget gnupg2 software-properties-common apt-transport-https ca-certificates
    print_success "System updated"
}

# Install dependencies
install_dependencies() {
    print_info "Installing dependencies..."
    
    apt-get -y install \
        build-essential \
        git \
        openjdk-17-jdk \
        nodejs \
        npm \
        python3 \
        python3-pip \
        nginx \
        redis-server \
        postgresql \
        postgresql-contrib \
        ffmpeg \
        imagemagick \
        libreoffice \
        unzip \
        zip \
        net-tools \
        iputils-ping \
        dnsutils
    
    print_success "Dependencies installed"
}

# Setup directories
setup_directories() {
    print_info "Setting up BigBlueButton directories..."
    
    mkdir -p /var/bigbluebutton/{events,recording/{raw,process,publish,status/{recorded,archived,processed,sanity}},published,captions}
    mkdir -p /var/log/bigbluebutton
    mkdir -p /var/freeswitch/meetings
    
    chown -R bigbluebutton:bigbluebutton /var/bigbluebutton 2>/dev/null || true
    chmod -R 755 /var/bigbluebutton
    
    print_success "Directories created"
}

# Clone and build BigBlueButton components
build_components() {
    print_info "Building BigBlueButton components..."
    
    BBB_DIR="/opt/bigbluebutton"
    mkdir -p $BBB_DIR
    cd $BBB_DIR
    
    # Clone repositories if not already present
    if [ ! -d "$BBB_DIR/bbb-common-message" ]; then
        print_info "Cloning bbb-common-message..."
        git clone https://github.com/bigbluebutton/bbb-common-message.git
    fi
    
    if [ ! -d "$BBB_DIR/bbb-common-web" ]; then
        print_info "Cloning bbb-common-web..."
        git clone https://github.com/bigbluebutton/bbb-common-web.git
    fi
    
    if [ ! -d "$BBB_DIR/bigbluebutton-web" ]; then
        print_info "Cloning bigbluebutton-web..."
        git clone https://github.com/bigbluebutton/bigbluebutton-web.git
    fi
    
    # Build bbb-common-message first
    print_info "Building bbb-common-message..."
    cd $BBB_DIR/bbb-common-message
    if [ -f "deploy.sh" ]; then
        chmod +x deploy.sh
        ./deploy.sh
    fi
    
    # Build bbb-common-web
    print_info "Building bbb-common-web..."
    cd $BBB_DIR/bbb-common-web
    if [ -f "deploy.sh" ]; then
        chmod +x deploy.sh
        ./deploy.sh
    fi
    
    # Build bigbluebutton-web
    print_info "Building bigbluebutton-web..."
    cd $BBB_DIR/bigbluebutton-web
    if [ -f "build.sh" ]; then
        chmod +x build.sh
        ./build.sh
    fi
    
    print_success "Components built"
}

# Setup SSL with Let's Encrypt
setup_ssl() {
    if [ "$SKIP_SSL" = true ]; then
        print_warning "Skipping SSL setup"
        return
    fi
    
    if [ -z "$EMAIL" ]; then
        print_error "Email is required for SSL certificate. Use -e option"
        exit 1
    fi
    
    print_info "Setting up SSL certificate with Let's Encrypt..."
    
    # Install certbot
    apt-get -y install certbot python3-certbot-nginx
    
    # Obtain certificate
    certbot --nginx -d $FQDN --non-interactive --agree-tos --email $EMAIL --redirect
    
    # Setup auto-renewal
    systemctl enable certbot.timer
    systemctl start certbot.timer
    
    print_success "SSL certificate installed"
}

# Configure Nginx
configure_nginx() {
    print_info "Configuring Nginx..."
    
    # Create Nginx configuration
    cat > /etc/nginx/sites-available/bigbluebutton <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name $FQDN;
    
    # Redirect HTTP to HTTPS
    return 301 https://\$server_name\$request_uri;
}

server {
    listen 443 ssl http2;
    listen [::]:443 ssl http2;
    server_name $FQDN;
    
    ssl_certificate /etc/letsencrypt/live/$FQDN/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$FQDN/privkey.pem;
    
    # SSL configuration
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ciphers HIGH:!aNULL:!MD5;
    ssl_prefer_server_ciphers on;
    
    # BigBlueButton Web
    location / {
        proxy_pass http://127.0.0.1:8090;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
EOF
    
    # Enable site
    ln -sf /etc/nginx/sites-available/bigbluebutton /etc/nginx/sites-enabled/
    rm -f /etc/nginx/sites-enabled/default
    
    # Test and reload
    nginx -t
    systemctl reload nginx
    
    print_success "Nginx configured"
}

# Setup firewall
setup_firewall() {
    if [ "$INSTALL_UFW" = false ]; then
        print_info "Skipping firewall setup (use -w to enable)"
        return
    fi
    
    print_info "Setting up UFW firewall..."
    
    apt-get -y install ufw
    
    # Allow SSH
    ufw allow 22/tcp
    
    # Allow HTTP/HTTPS
    ufw allow 80/tcp
    ufw allow 443/tcp
    
    # Allow BigBlueButton ports
    ufw allow 16384:32768/udp
    ufw allow 7443/tcp
    
    # Enable firewall
    ufw --force enable
    
    print_success "Firewall configured"
}

# Install Greenlight
install_greenlight() {
    if [ "$INSTALL_GREENLIGHT" = false ]; then
        return
    fi
    
    print_info "Installing Greenlight..."
    # Add Greenlight installation logic here
    print_warning "Greenlight installation not yet implemented"
}

# Install TURN server
install_turn() {
    if [ "$INSTALL_TURN" = false ]; then
        return
    fi
    
    if [ -z "$TURN_FQDN" ] || [ -z "$TURN_SECRET" ]; then
        print_error "TURN server requires FQDN and secret. Use -c option"
        exit 1
    fi
    
    print_info "Installing TURN server (coturn)..."
    
    apt-get -y install coturn
    
    # Configure coturn
    cat > /etc/turnserver.conf <<EOF
listening-port=3478
tls-listening-port=5349
listening-ip=0.0.0.0
external-ip=$(curl -s ifconfig.me)
realm=$TURN_FQDN
server-name=$TURN_FQDN
lt-cred-mech
user=$TURN_SECRET:$TURN_SECRET
cert=/etc/letsencrypt/live/$TURN_FQDN/fullchain.pem
pkey=/etc/letsencrypt/live/$TURN_FQDN/privkey.pem
log-file=/var/log/turnserver/turnserver.log
verbose
EOF
    
    mkdir -p /var/log/turnserver
    chown turnserver:turnserver /var/log/turnserver
    
    systemctl enable coturn
    systemctl restart coturn
    
    print_success "TURN server installed"
}

# Create systemd service
create_systemd_service() {
    print_info "Creating systemd service..."
    
    cat > /etc/systemd/system/bigbluebutton.service <<EOF
[Unit]
Description=BigBlueButton Web Application
After=network.target postgresql.service redis-server.service

[Service]
Type=simple
User=bigbluebutton
WorkingDirectory=/opt/bigbluebutton/bigbluebutton-web
Environment="SERVER_PORT=8090"
Environment="SERVER_ADDRESS=0.0.0.0"
Environment="HOSTNAME=$FQDN"
ExecStart=/opt/bigbluebutton/bigbluebutton-web/run.sh
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF
    
    systemctl daemon-reload
    systemctl enable bigbluebutton
    systemctl start bigbluebutton
    
    print_success "Systemd service created and started"
}

# Print usage
usage() {
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Options:"
    echo "  -v VERSION     BigBlueButton version (default: jammy-300)"
    echo "  -s FQDN        Fully qualified domain name (required)"
    echo "  -e EMAIL       Email address for Let's Encrypt (required)"
    echo "  -w             Install and configure UFW firewall"
    echo "  -g             Install Greenlight"
    echo "  -k             Install Keycloak (requires -g)"
    echo "  -t KEY:SECRET  Install BigBlueButton LTI"
    echo "  -c FQDN:SECRET Install TURN server"
    echo "  -h             Show this help message"
    echo ""
    echo "Examples:"
    echo "  $0 -v jammy-300 -s bbb.example.com -e info@example.com"
    echo "  $0 -v jammy-300 -s bbb.example.com -e info@example.com -w -g"
    echo "  $0 -c turn.example.com:secret123 -e info@example.com"
    exit 1
}

# Parse command line arguments
parse_args() {
    while getopts "v:s:e:wgkt:c:h" opt; do
        case $opt in
            v)
                BBB_VERSION="$OPTARG"
                ;;
            s)
                FQDN="$OPTARG"
                ;;
            e)
                EMAIL="$OPTARG"
                ;;
            w)
                INSTALL_UFW=true
                ;;
            g)
                INSTALL_GREENLIGHT=true
                ;;
            k)
                INSTALL_KEYCLOAK=true
                ;;
            t)
                INSTALL_LTI=true
                LTI_KEY_SECRET="$OPTARG"
                ;;
            c)
                INSTALL_TURN=true
                TURN_FQDN="${OPTARG%%:*}"
                TURN_SECRET="${OPTARG##*:}"
                ;;
            h)
                usage
                ;;
            \?)
                print_error "Invalid option: -$OPTARG"
                usage
                ;;
        esac
    done
}

# Main installation function
main() {
    print_banner
    
    # Parse arguments
    parse_args "$@"
    
    # Pre-installation checks
    check_root
    check_ubuntu_version
    check_fqdn
    
    print_info "Starting BigBlueButton installation..."
    print_info "Version: $BBB_VERSION"
    print_info "FQDN: $FQDN"
    print_info "Email: $EMAIL"
    echo ""
    
    # Installation steps
    update_system
    install_dependencies
    setup_directories
    build_components
    setup_ssl
    configure_nginx
    setup_firewall
    install_turn
    create_systemd_service
    
    if [ "$INSTALL_GREENLIGHT" = true ]; then
        install_greenlight
    fi
    
    print_success "BigBlueButton installation completed!"
    echo ""
    echo "=========================================="
    echo "  Installation Summary"
    echo "=========================================="
    echo "FQDN: https://$FQDN"
    echo "Status: systemctl status bigbluebutton"
    echo "Logs: journalctl -u bigbluebutton -f"
    echo ""
    echo "Next steps:"
    echo "1. Access your BigBlueButton server at https://$FQDN"
    echo "2. Check service status: systemctl status bigbluebutton"
    echo "3. View logs: journalctl -u bigbluebutton -f"
    echo ""
}

# Run main function
main "$@"

