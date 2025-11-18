#!/bin/bash

###########################################
# Immich Restore Script
# Restore database and configuration from backups
###########################################

set -e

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

###########################################
# Load Configuration
###########################################

load_config() {
    if [ ! -f "$SCRIPT_DIR/.env" ]; then
        print_warning ".env file not found"
        print_info "Will attempt to restore from configuration backup"
        return 1
    fi

    source "$SCRIPT_DIR/.env"
    return 0
}

###########################################
# Check Docker Status
###########################################

check_docker() {
    if ! docker ps | grep -q immich_postgres; then
        print_error "Immich PostgreSQL container is not running"
        print_info "Please start Immich first: docker-compose up -d"
        exit 1
    fi
}

###########################################
# List Available Backups
###########################################

list_database_backups() {
    local backup_dir="$1"

    print_info "Available database backups:"
    echo ""

    local backups=()
    local count=1

    # List SQL backups
    while IFS= read -r file; do
        local size=$(du -h "$file" | cut -f1)
        local date=$(basename "$file" | grep -oP '\d{8}_\d{6}')
        local formatted_date=$(echo "$date" | sed 's/\([0-9]\{4\}\)\([0-9]\{2\}\)\([0-9]\{2\}\)_\([0-9]\{2\}\)\([0-9]\{2\}\)\([0-9]\{2\}\)/\1-\2-\3 \4:\5:\6/')

        echo "  $count) $formatted_date - SQL backup ($size)"
        echo "     File: $(basename "$file")"
        backups+=("$file")
        count=$((count + 1))
    done < <(find "$backup_dir" -name "immich_db_*.sql.gz" -type f | sort -r)

    # List custom format backups
    while IFS= read -r file; do
        local size=$(du -h "$file" | cut -f1)
        local date=$(basename "$file" | grep -oP '\d{8}_\d{6}')
        local formatted_date=$(echo "$date" | sed 's/\([0-9]\{4\}\)\([0-9]\{2\}\)\([0-9]\{2\}\)_\([0-9]\{2\}\)\([0-9]\{2\}\)\([0-9]\{2\}\)/\1-\2-\3 \4:\5:\6/')

        echo "  $count) $formatted_date - Custom backup ($size)"
        echo "     File: $(basename "$file")"
        backups+=("$file")
        count=$((count + 1))
    done < <(find "$backup_dir" -name "immich_db_*.dump" -type f | sort -r)

    echo ""

    if [ ${#backups[@]} -eq 0 ]; then
        print_error "No backups found in $backup_dir"
        exit 1
    fi

    # Return the array of backup files
    printf '%s\n' "${backups[@]}"
}

list_config_backups() {
    local backup_dir="$1"

    print_info "Available configuration backups:"
    echo ""

    local backups=()
    local count=1

    while IFS= read -r file; do
        local size=$(du -h "$file" | cut -f1)
        local date=$(basename "$file" | grep -oP '\d{8}_\d{6}')
        local formatted_date=$(echo "$date" | sed 's/\([0-9]\{4\}\)\([0-9]\{2\}\)\([0-9]\{2\}\)_\([0-9]\{2\}\)\([0-9]\{2\}\)\([0-9]\{2\}\)/\1-\2-\3 \4:\5:\6/')

        echo "  $count) $formatted_date ($size)"
        echo "     File: $(basename "$file")"
        backups+=("$file")
        count=$((count + 1))
    done < <(find "$backup_dir" -name "immich_config_*.tar.gz" -type f | sort -r)

    echo ""

    if [ ${#backups[@]} -eq 0 ]; then
        print_error "No configuration backups found in $backup_dir"
        exit 1
    fi

    # Return the array of backup files
    printf '%s\n' "${backups[@]}"
}

###########################################
# Restore Configuration
###########################################

restore_configuration() {
    local backup_dir="$1"

    print_header "Restore Configuration"

    # List available backups
    local backups=($(list_config_backups "$backup_dir"))

    # Select backup
    read -p "Select backup number to restore (or 'q' to quit): " selection

    if [ "$selection" = "q" ]; then
        print_info "Restore cancelled"
        exit 0
    fi

    if ! [[ "$selection" =~ ^[0-9]+$ ]] || [ "$selection" -lt 1 ] || [ "$selection" -gt ${#backups[@]} ]; then
        print_error "Invalid selection"
        exit 1
    fi

    local selected_backup="${backups[$((selection - 1))]}"

    print_warning "This will overwrite existing configuration files!"
    read -p "Continue? (yes/NO): " confirm

    if [ "$confirm" != "yes" ]; then
        print_info "Restore cancelled"
        exit 0
    fi

    print_info "Restoring configuration from: $(basename "$selected_backup")"

    # Extract backup
    tar -xzf "$selected_backup" -C "$SCRIPT_DIR"

    print_success "Configuration restored successfully"
    print_warning "Please review .env file and restart Immich if needed"
    echo ""
}

###########################################
# Restore Database
###########################################

restore_database() {
    local backup_dir="$1"

    print_header "Restore Database"

    # List available backups
    local backups=($(list_database_backups "$backup_dir"))

    # Select backup
    read -p "Select backup number to restore (or 'q' to quit): " selection

    if [ "$selection" = "q" ]; then
        print_info "Restore cancelled"
        exit 0
    fi

    if ! [[ "$selection" =~ ^[0-9]+$ ]] || [ "$selection" -lt 1 ] || [ "$selection" -gt ${#backups[@]} ]; then
        print_error "Invalid selection"
        exit 1
    fi

    local selected_backup="${backups[$((selection - 1))]}"

    print_warning "╔════════════════════════════════════════════════╗"
    print_warning "║           DATABASE RESTORE WARNING             ║"
    print_warning "╚════════════════════════════════════════════════╝"
    echo ""
    print_warning "This will:"
    echo "  1. Stop all Immich services"
    echo "  2. Drop the existing database"
    echo "  3. Restore from backup"
    echo "  4. Restart services"
    echo ""
    print_warning "ALL CURRENT DATA WILL BE LOST!"
    echo ""
    read -p "Type 'RESTORE' to continue: " confirm

    if [ "$confirm" != "RESTORE" ]; then
        print_info "Restore cancelled"
        exit 0
    fi

    # Stop Immich services (but keep database running)
    print_info "Stopping Immich services..."
    cd "$SCRIPT_DIR"
    if command -v docker-compose >/dev/null 2>&1; then
        docker-compose stop immich-server immich-machine-learning
    else
        docker compose stop immich-server immich-machine-learning
    fi
    print_success "Services stopped"

    # Wait a moment for connections to close
    sleep 3

    # Determine backup type
    if [[ "$selected_backup" == *.sql.gz ]]; then
        # SQL backup
        print_info "Restoring from SQL backup: $(basename "$selected_backup")"

        # Drop existing database and restore
        print_info "Dropping existing database..."
        docker exec -i immich_postgres psql -U "${DB_USERNAME}" -d postgres <<EOF
SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '${DB_DATABASE_NAME}';
DROP DATABASE IF EXISTS ${DB_DATABASE_NAME};
EOF

        print_info "Restoring database..."
        gunzip -c "$selected_backup" | docker exec -i immich_postgres psql -U "${DB_USERNAME}" -d postgres

    elif [[ "$selected_backup" == *.dump ]]; then
        # Custom format backup
        print_info "Restoring from custom backup: $(basename "$selected_backup")"

        # Copy backup into container
        docker cp "$selected_backup" immich_postgres:/tmp/restore.dump

        # Drop existing database
        print_info "Dropping existing database..."
        docker exec -i immich_postgres psql -U "${DB_USERNAME}" -d postgres <<EOF
SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '${DB_DATABASE_NAME}';
DROP DATABASE IF EXISTS ${DB_DATABASE_NAME};
CREATE DATABASE ${DB_DATABASE_NAME};
EOF

        # Restore using pg_restore
        print_info "Restoring database..."
        docker exec immich_postgres pg_restore \
            -U "${DB_USERNAME}" \
            -d "${DB_DATABASE_NAME}" \
            -v \
            /tmp/restore.dump

        # Cleanup
        docker exec immich_postgres rm /tmp/restore.dump
    else
        print_error "Unknown backup format"
        exit 1
    fi

    print_success "Database restored successfully"

    # Restart all services
    print_info "Restarting Immich services..."
    if command -v docker-compose >/dev/null 2>&1; then
        docker-compose up -d
    else
        docker compose up -d
    fi

    print_success "Services restarted"
    print_success "Database restore completed!"
    echo ""
    print_info "Please verify your data by accessing Immich"
    echo ""
}

###########################################
# Restore Docker Volumes
###########################################

restore_volumes() {
    local backup_dir="$1"

    print_header "Restore Docker Volumes"

    # Find volume backups
    local backups=($(find "$backup_dir" -name "immich_volumes_*.tar.gz" -type f | sort -r))

    if [ ${#backups[@]} -eq 0 ]; then
        print_error "No volume backups found"
        return
    fi

    print_info "Available volume backups:"
    echo ""

    local count=1
    for backup in "${backups[@]}"; do
        local size=$(du -h "$backup" | cut -f1)
        local date=$(basename "$backup" | grep -oP '\d{8}_\d{6}')
        local formatted_date=$(echo "$date" | sed 's/\([0-9]\{4\}\)\([0-9]\{2\}\)\([0-9]\{2\}\)_\([0-9]\{2\}\)\([0-9]\{2\}\)\([0-9]\{2\}\)/\1-\2-\3 \4:\5:\6/')

        echo "  $count) $formatted_date ($size)"
        count=$((count + 1))
    done

    echo ""
    read -p "Select backup number to restore (or 'q' to quit): " selection

    if [ "$selection" = "q" ]; then
        return
    fi

    if ! [[ "$selection" =~ ^[0-9]+$ ]] || [ "$selection" -lt 1 ] || [ "$selection" -gt ${#backups[@]} ]; then
        print_error "Invalid selection"
        return
    fi

    local selected_backup="${backups[$((selection - 1))]}"

    print_info "Restoring volumes from: $(basename "$selected_backup")"

    # Stop ML service
    print_info "Stopping machine learning service..."
    cd "$SCRIPT_DIR"
    if command -v docker-compose >/dev/null 2>&1; then
        docker-compose stop immich-machine-learning
    else
        docker compose stop immich-machine-learning
    fi

    # Restore volume
    docker run --rm \
        -v immich_model_cache:/volume \
        -v "$backup_dir":/backup \
        alpine sh -c "rm -rf /volume/* && tar -xzf /backup/$(basename "$selected_backup") -C /volume"

    print_success "Volume restored"

    # Restart service
    print_info "Restarting machine learning service..."
    if command -v docker-compose >/dev/null 2>&1; then
        docker-compose up -d immich-machine-learning
    else
        docker compose up -d immich-machine-learning
    fi

    print_success "Volume restore completed"
    echo ""
}

###########################################
# Usage
###########################################

usage() {
    cat << EOF
Usage: $0 [OPTIONS]

Restore Immich from backups.

OPTIONS:
    -d, --database          Restore database only
    -c, --config            Restore configuration only
    -v, --volumes           Restore Docker volumes only
    -b, --backup-dir DIR    Specify backup directory
    -h, --help              Show this help message

EXAMPLES:
    # Interactive restore (select what to restore)
    $0

    # Restore database only
    $0 --database

    # Restore from custom backup directory
    $0 --backup-dir /path/to/backups

IMPORTANT:
    - Always create a backup before restoring
    - Database restore will overwrite ALL current data
    - Verify the backup before proceeding
    - Immich services will be restarted during restore

EOF
}

###########################################
# Interactive Restore
###########################################

interactive_restore() {
    load_config || true

    local db_backup_dir="${DB_BACKUP_LOCATION:-/mnt/storage/immich/backups/database}"
    local config_backup_dir="${CONFIG_BACKUP_LOCATION:-/mnt/storage/immich/backups/config}"

    # Allow override from command line
    if [ -n "$CUSTOM_BACKUP_DIR" ]; then
        db_backup_dir="$CUSTOM_BACKUP_DIR"
        config_backup_dir="$CUSTOM_BACKUP_DIR"
    fi

    echo -e "${BLUE}"
    cat << "EOF"
╔═══════════════════════════════════════════╗
║     IMMICH RESTORE SCRIPT                 ║
╚═══════════════════════════════════════════╝
EOF
    echo -e "${NC}"

    echo "What would you like to restore?"
    echo ""
    echo "  1) Database"
    echo "  2) Configuration"
    echo "  3) Docker Volumes"
    echo "  4) Everything (Database + Configuration + Volumes)"
    echo "  q) Quit"
    echo ""

    read -p "Select option: " option

    case $option in
        1)
            check_docker
            restore_database "$db_backup_dir"
            ;;
        2)
            restore_configuration "$config_backup_dir"
            ;;
        3)
            check_docker
            restore_volumes "$config_backup_dir"
            ;;
        4)
            check_docker
            restore_configuration "$config_backup_dir"
            restore_database "$db_backup_dir"
            restore_volumes "$config_backup_dir"
            ;;
        q)
            print_info "Restore cancelled"
            exit 0
            ;;
        *)
            print_error "Invalid option"
            exit 1
            ;;
    esac
}

###########################################
# Main
###########################################

main() {
    local restore_mode="interactive"
    CUSTOM_BACKUP_DIR=""

    # Parse arguments
    while [[ $# -gt 0 ]]; do
        case $1 in
            -d|--database)
                restore_mode="database"
                shift
                ;;
            -c|--config)
                restore_mode="config"
                shift
                ;;
            -v|--volumes)
                restore_mode="volumes"
                shift
                ;;
            -b|--backup-dir)
                CUSTOM_BACKUP_DIR="$2"
                shift 2
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                print_error "Unknown option: $1"
                usage
                exit 1
                ;;
        esac
    done

    # Load configuration if available
    load_config || true

    local db_backup_dir="${CUSTOM_BACKUP_DIR:-${DB_BACKUP_LOCATION:-/mnt/storage/immich/backups/database}}"
    local config_backup_dir="${CUSTOM_BACKUP_DIR:-${CONFIG_BACKUP_LOCATION:-/mnt/storage/immich/backups/config}}"

    # Execute based on mode
    case $restore_mode in
        interactive)
            interactive_restore
            ;;
        database)
            check_docker
            restore_database "$db_backup_dir"
            ;;
        config)
            restore_configuration "$config_backup_dir"
            ;;
        volumes)
            check_docker
            restore_volumes "$config_backup_dir"
            ;;
    esac
}

# Run main function
main "$@"
