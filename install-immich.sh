#!/bin/bash

###########################################
# Immich Installation Script
# Automated setup for multi-user family photo library
###########################################

set -e  # Exit on error

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Script directory
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

###########################################
# Helper Functions
###########################################

print_header() {
    echo -e "\n${BLUE}================================${NC}"
    echo -e "${BLUE}$1${NC}"
    echo -e "${BLUE}================================${NC}\n"
}

print_success() {
    echo -e "${GREEN}✓ $1${NC}"
}

print_error() {
    echo -e "${RED}✗ $1${NC}"
}

print_warning() {
    echo -e "${YELLOW}⚠ $1${NC}"
}

print_info() {
    echo -e "${BLUE}ℹ $1${NC}"
}

# Generate secure random password
generate_password() {
    openssl rand -base64 32 | tr -d "=+/" | cut -c1-32
}

# Generate JWT secret
generate_jwt_secret() {
    openssl rand -base64 64 | tr -d "\n"
}

# Check if command exists
command_exists() {
    command -v "$1" >/dev/null 2>&1
}

###########################################
# Prerequisites Check
###########################################

check_prerequisites() {
    print_header "Checking Prerequisites"

    local missing_deps=0

    # Check for Docker
    if command_exists docker; then
        print_success "Docker is installed ($(docker --version))"
    else
        print_error "Docker is not installed"
        missing_deps=1
    fi

    # Check for Docker Compose
    if command_exists docker-compose || docker compose version >/dev/null 2>&1; then
        if command_exists docker-compose; then
            print_success "Docker Compose is installed ($(docker-compose --version))"
        else
            print_success "Docker Compose is installed ($(docker compose version))"
        fi
    else
        print_error "Docker Compose is not installed"
        missing_deps=1
    fi

    # Check if Docker daemon is running
    if docker ps >/dev/null 2>&1; then
        print_success "Docker daemon is running"
    else
        print_error "Docker daemon is not running"
        missing_deps=1
    fi

    # Check for openssl
    if command_exists openssl; then
        print_success "OpenSSL is installed"
    else
        print_error "OpenSSL is not installed (needed for password generation)"
        missing_deps=1
    fi

    if [ $missing_deps -eq 1 ]; then
        print_error "Missing required dependencies. Please install them and try again."
        echo ""
        echo "Installation commands:"
        echo "  Ubuntu/Debian: sudo apt-get install docker.io docker-compose openssl"
        echo "  CentOS/RHEL:   sudo yum install docker docker-compose openssl"
        echo "  Arch Linux:    sudo pacman -S docker docker-compose openssl"
        exit 1
    fi

    echo ""
}

###########################################
# Environment Configuration
###########################################

configure_environment() {
    print_header "Configuring Environment"

    # Check if .env already exists
    if [ -f "$SCRIPT_DIR/.env" ]; then
        print_warning ".env file already exists"
        read -p "Do you want to overwrite it? (y/N): " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            print_info "Using existing .env file"
            return
        fi
    fi

    # Copy template
    if [ ! -f "$SCRIPT_DIR/.env.template" ]; then
        print_error ".env.template not found!"
        exit 1
    fi

    cp "$SCRIPT_DIR/.env.template" "$SCRIPT_DIR/.env"
    print_success "Created .env from template"

    # Generate secure passwords
    print_info "Generating secure passwords..."
    DB_PASSWORD=$(generate_password)
    JWT_SECRET=$(generate_jwt_secret)
    ADMIN_PASSWORD=$(generate_password)

    # Update .env with generated values
    if [[ "$OSTYPE" == "darwin"* ]]; then
        # macOS
        sed -i '' "s/DB_PASSWORD=.*/DB_PASSWORD=$DB_PASSWORD/" "$SCRIPT_DIR/.env"
        sed -i '' "s/JWT_SECRET=.*/JWT_SECRET=$JWT_SECRET/" "$SCRIPT_DIR/.env"
        sed -i '' "s/ADMIN_PASSWORD=.*/ADMIN_PASSWORD=$ADMIN_PASSWORD/" "$SCRIPT_DIR/.env"
    else
        # Linux
        sed -i "s/DB_PASSWORD=.*/DB_PASSWORD=$DB_PASSWORD/" "$SCRIPT_DIR/.env"
        sed -i "s/JWT_SECRET=.*/JWT_SECRET=$JWT_SECRET/" "$SCRIPT_DIR/.env"
        sed -i "s/ADMIN_PASSWORD=.*/ADMIN_PASSWORD=$ADMIN_PASSWORD/" "$SCRIPT_DIR/.env"
    fi

    print_success "Generated secure passwords"

    # Interactive configuration
    echo ""
    print_info "Please provide the following configuration details:"
    echo ""

    # Storage location
    read -p "Enter the path for Immich storage [/mnt/storage/immich]: " storage_path
    storage_path=${storage_path:-/mnt/storage/immich}

    # Update storage paths in .env
    if [[ "$OSTYPE" == "darwin"* ]]; then
        sed -i '' "s|UPLOAD_LOCATION=.*|UPLOAD_LOCATION=$storage_path/upload|" "$SCRIPT_DIR/.env"
        sed -i '' "s|THUMB_LOCATION=.*|THUMB_LOCATION=$storage_path/thumbs|" "$SCRIPT_DIR/.env"
        sed -i '' "s|PROFILE_LOCATION=.*|PROFILE_LOCATION=$storage_path/profile|" "$SCRIPT_DIR/.env"
        sed -i '' "s|VIDEO_LOCATION=.*|VIDEO_LOCATION=$storage_path/encoded-video|" "$SCRIPT_DIR/.env"
        sed -i '' "s|DB_DATA_LOCATION=.*|DB_DATA_LOCATION=$storage_path/postgres|" "$SCRIPT_DIR/.env"
        sed -i '' "s|DB_BACKUP_LOCATION=.*|DB_BACKUP_LOCATION=$storage_path/backups/database|" "$SCRIPT_DIR/.env"
        sed -i '' "s|CONFIG_BACKUP_LOCATION=.*|CONFIG_BACKUP_LOCATION=$storage_path/backups/config|" "$SCRIPT_DIR/.env"
    else
        sed -i "s|UPLOAD_LOCATION=.*|UPLOAD_LOCATION=$storage_path/upload|" "$SCRIPT_DIR/.env"
        sed -i "s|THUMB_LOCATION=.*|THUMB_LOCATION=$storage_path/thumbs|" "$SCRIPT_DIR/.env"
        sed -i "s|PROFILE_LOCATION=.*|PROFILE_LOCATION=$storage_path/profile|" "$SCRIPT_DIR/.env"
        sed -i "s|VIDEO_LOCATION=.*|VIDEO_LOCATION=$storage_path/encoded-video|" "$SCRIPT_DIR/.env"
        sed -i "s|DB_DATA_LOCATION=.*|DB_DATA_LOCATION=$storage_path/postgres|" "$SCRIPT_DIR/.env"
        sed -i "s|DB_BACKUP_LOCATION=.*|DB_BACKUP_LOCATION=$storage_path/backups/database|" "$SCRIPT_DIR/.env"
        sed -i "s|CONFIG_BACKUP_LOCATION=.*|CONFIG_BACKUP_LOCATION=$storage_path/backups/config|" "$SCRIPT_DIR/.env"
    fi

    # Timezone
    read -p "Enter timezone [America/New_York]: " timezone
    timezone=${timezone:-America/New_York}

    if [[ "$OSTYPE" == "darwin"* ]]; then
        sed -i '' "s|TZ=.*|TZ=$timezone|" "$SCRIPT_DIR/.env"
    else
        sed -i "s|TZ=.*|TZ=$timezone|" "$SCRIPT_DIR/.env"
    fi

    # Admin email
    read -p "Enter admin email address: " admin_email
    while [[ ! "$admin_email" =~ ^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$ ]]; do
        print_error "Invalid email format"
        read -p "Enter admin email address: " admin_email
    done

    if [[ "$OSTYPE" == "darwin"* ]]; then
        sed -i '' "s|ADMIN_EMAIL=.*|ADMIN_EMAIL=$admin_email|" "$SCRIPT_DIR/.env"
    else
        sed -i "s|ADMIN_EMAIL=.*|ADMIN_EMAIL=$admin_email|" "$SCRIPT_DIR/.env"
    fi

    # Port
    read -p "Enter port for Immich web interface [2283]: " immich_port
    immich_port=${immich_port:-2283}

    if [[ "$OSTYPE" == "darwin"* ]]; then
        sed -i '' "s|IMMICH_PORT=.*|IMMICH_PORT=$immich_port|" "$SCRIPT_DIR/.env"
    else
        sed -i "s|IMMICH_PORT=.*|IMMICH_PORT=$immich_port|" "$SCRIPT_DIR/.env"
    fi

    print_success "Environment configured"

    # Save credentials to a secure file
    cat > "$SCRIPT_DIR/.credentials" <<EOF
###########################################
# Immich Installation Credentials
# KEEP THIS FILE SECURE AND PRIVATE!
###########################################

Database Password: $DB_PASSWORD
JWT Secret: $JWT_SECRET
Admin Email: $admin_email
Admin Password: $ADMIN_PASSWORD

Installation Date: $(date)
EOF

    chmod 600 "$SCRIPT_DIR/.credentials"

    print_warning "Credentials saved to: $SCRIPT_DIR/.credentials"
    print_warning "Please store these credentials securely and delete this file after saving them!"

    echo ""
}

###########################################
# Directory Creation
###########################################

create_directories() {
    print_header "Creating Directory Structure"

    # Source the .env file to get paths
    source "$SCRIPT_DIR/.env"

    local dirs=(
        "$UPLOAD_LOCATION"
        "$THUMB_LOCATION"
        "$PROFILE_LOCATION"
        "$VIDEO_LOCATION"
        "$DB_DATA_LOCATION"
        "$DB_BACKUP_LOCATION"
        "$CONFIG_BACKUP_LOCATION"
    )

    for dir in "${dirs[@]}"; do
        if [ ! -d "$dir" ]; then
            mkdir -p "$dir"
            print_success "Created directory: $dir"
        else
            print_info "Directory already exists: $dir"
        fi
    done

    # Set proper permissions
    print_info "Setting directory permissions..."
    chmod -R 755 "${dirs[@]}"

    print_success "Directory structure created"
    echo ""
}

###########################################
# Docker Setup
###########################################

setup_docker() {
    print_header "Setting Up Docker Containers"

    cd "$SCRIPT_DIR"

    # Pull images
    print_info "Pulling Docker images (this may take a few minutes)..."
    if command_exists docker-compose; then
        docker-compose pull
    else
        docker compose pull
    fi
    print_success "Docker images pulled"

    # Start services
    print_info "Starting Docker containers..."
    if command_exists docker-compose; then
        docker-compose up -d
    else
        docker compose up -d
    fi
    print_success "Docker containers started"

    echo ""
}

###########################################
# Wait for Services
###########################################

wait_for_services() {
    print_header "Waiting for Services to be Ready"

    # Wait for PostgreSQL
    print_info "Waiting for PostgreSQL..."
    local max_attempts=30
    local attempt=0

    while [ $attempt -lt $max_attempts ]; do
        if docker exec immich_postgres pg_isready -U immich >/dev/null 2>&1; then
            print_success "PostgreSQL is ready"
            break
        fi
        attempt=$((attempt + 1))
        sleep 2
    done

    if [ $attempt -eq $max_attempts ]; then
        print_error "PostgreSQL failed to start"
        exit 1
    fi

    # Wait for Redis
    print_info "Waiting for Redis..."
    attempt=0

    while [ $attempt -lt $max_attempts ]; do
        if docker exec immich_redis redis-cli ping >/dev/null 2>&1; then
            print_success "Redis is ready"
            break
        fi
        attempt=$((attempt + 1))
        sleep 2
    done

    if [ $attempt -eq $max_attempts ]; then
        print_error "Redis failed to start"
        exit 1
    fi

    # Wait for Immich server
    print_info "Waiting for Immich server (this may take a minute)..."
    source "$SCRIPT_DIR/.env"
    local immich_url="http://localhost:${IMMICH_PORT:-2283}"
    attempt=0
    max_attempts=60

    while [ $attempt -lt $max_attempts ]; do
        if curl -f -s "$immich_url/api/server-info/ping" >/dev/null 2>&1; then
            print_success "Immich server is ready"
            break
        fi
        attempt=$((attempt + 1))
        sleep 2
    done

    if [ $attempt -eq $max_attempts ]; then
        print_warning "Immich server may not be fully ready. Please check logs with: docker logs immich_server"
    fi

    echo ""
}

###########################################
# Post-Installation
###########################################

post_installation() {
    print_header "Installation Complete!"

    source "$SCRIPT_DIR/.env"

    echo -e "${GREEN}Immich has been successfully installed!${NC}\n"

    echo "Access Information:"
    echo "  URL:           http://localhost:${IMMICH_PORT:-2283}"
    if [ -n "$IMMICH_DOMAIN" ] && [ "$IMMICH_DOMAIN" != "localhost" ]; then
        echo "  Domain:        http://$IMMICH_DOMAIN"
    fi
    echo "  Admin Email:   $ADMIN_EMAIL"
    echo ""

    echo "Next Steps:"
    echo "  1. Open your browser and navigate to the URL above"
    echo "  2. Complete the initial setup wizard"
    echo "  3. Review your credentials in: $SCRIPT_DIR/.credentials"
    echo "  4. Add family members using: ./create-immich-user.sh"
    echo "  5. Configure backups (optional): ./backup-immich.sh"
    echo "  6. Set up reverse proxy for HTTPS (see nginx-config.template)"
    echo ""

    echo "Useful Commands:"
    echo "  View logs:     docker logs -f immich_server"
    echo "  Stop Immich:   docker-compose down"
    echo "  Start Immich:  docker-compose up -d"
    echo "  Restart:       docker-compose restart"
    echo "  Update:        docker-compose pull && docker-compose up -d"
    echo ""

    print_warning "Remember to:"
    echo "  - Store your credentials securely (see .credentials file)"
    echo "  - Set up regular backups"
    echo "  - Configure firewall rules if needed"
    echo "  - Set up HTTPS with a reverse proxy for production use"
    echo ""
}

###########################################
# Main Installation Flow
###########################################

main() {
    clear
    echo -e "${BLUE}"
    cat << "EOF"
╔═══════════════════════════════════════════╗
║                                           ║
║     IMMICH INSTALLATION SCRIPT            ║
║     Multi-User Family Photo Library       ║
║                                           ║
╚═══════════════════════════════════════════╝
EOF
    echo -e "${NC}"

    # Check if running as root
    if [ "$EUID" -eq 0 ]; then
        print_warning "Running as root. It's recommended to run this script as a regular user with Docker permissions."
        read -p "Continue anyway? (y/N): " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            exit 1
        fi
    fi

    check_prerequisites
    configure_environment
    create_directories
    setup_docker
    wait_for_services
    post_installation
}

# Run main function
main "$@"
